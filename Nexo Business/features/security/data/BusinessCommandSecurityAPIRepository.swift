//
//  BusinessCommandSecurityAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

typealias BusinessCommandSecurityTransport = (BusinessCommandTransportRequest) async throws -> BusinessCommandTransportResponse

final class BusinessCommandSecurityAPIRepository: BusinessCommandSecurityRepository {
    static let authorityBoundary: BusinessCommandAuthorityBoundary = .backend
    static let directDatabaseAccessSupported = false
    static let directJournalWriteSupported = false
    static let offlineMutationSupported = false

    private let transport: BusinessCommandSecurityTransport
    private let policy: BusinessCommandSecurityPolicy
    private let registry: BusinessCommandIdentityRegistry
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(
        transport: @escaping BusinessCommandSecurityTransport,
        policy: BusinessCommandSecurityPolicy = BusinessCommandSecurityPolicy(),
        registry: BusinessCommandIdentityRegistry = BusinessCommandIdentityRegistry()
    ) {
        self.transport = transport
        self.policy = policy
        self.registry = registry
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
    }

    func execute<Payload: Encodable, Output: Decodable>(
        path: String,
        payload: Payload,
        context: BusinessCommandSecurityContext,
        identity proposedIdentity: BusinessCommandIdentity,
        requirement: BusinessCommandSecurityRequirement,
        responseType: Output.Type
    ) async throws -> BusinessCommandExecutionResult<Output> {
        let authorised = try policy.authorise(
            context: context,
            identity: proposedIdentity,
            requirement: requirement
        )
        let identity = try await registry.resolve(proposed: authorised.identity, context: context)
        let body: Data
        do {
            body = try encoder.encode(payload)
        } catch {
            await registry.release(logicalIntentId: identity.logicalIntentId)
            throw BusinessCommandSecurityError.invalidCommandIdentity
        }
        var headers = [
            "Content-Type": "application/json",
            "X-Nexo-Tenant": context.tenantId,
            "X-Nexo-Actor": context.actorId,
            "X-Nexo-Security-Revision": context.securityRevision,
            "X-Nexo-Required-Permission": requirement.permission,
            "X-Nexo-Required-Capability": requirement.capability,
            "Idempotency-Key": identity.idempotencyKey,
            "X-Request-Id": identity.requestId
        ]
        if let expectedRevision = identity.expectedRevision {
            headers["If-Match"] = expectedRevision
        }
        let request = BusinessCommandTransportRequest(method: "POST", path: path, headers: headers, body: body)
        let response: BusinessCommandTransportResponse
        do {
            response = try await transport(request)
        } catch {
            throw BusinessCommandSecurityError.ambiguousFailure
        }
        do {
            try policy.validateResponseScope(
                tenantId: header("X-Nexo-Tenant", in: response.headers),
                actorId: header("X-Nexo-Actor", in: response.headers),
                against: context
            )
        } catch {
            await registry.release(logicalIntentId: identity.logicalIntentId)
            throw error
        }
        switch response.statusCode {
        case 200...299:
            do {
                let value = try decoder.decode(responseType, from: response.body)
                let replayed = header("X-Nexo-Replayed", in: response.headers)?.lowercased() == "true"
                let revision = header("ETag", in: response.headers)
                await registry.release(logicalIntentId: identity.logicalIntentId)
                return BusinessCommandExecutionResult(
                    value: value,
                    replayed: replayed,
                    requestId: identity.requestId,
                    revision: revision
                )
            } catch {
                await registry.release(logicalIntentId: identity.logicalIntentId)
                throw BusinessCommandSecurityError.invalidBackendResponse
            }
        case 401:
            await registry.release(logicalIntentId: identity.logicalIntentId)
            throw BusinessCommandSecurityError.unauthenticated
        case 403:
            await registry.release(logicalIntentId: identity.logicalIntentId)
            throw BusinessCommandSecurityError.permissionDenied(requirement.permission)
        case 409, 412:
            await registry.release(logicalIntentId: identity.logicalIntentId)
            throw BusinessCommandSecurityError.revisionConflict(header("ETag", in: response.headers))
        case 428:
            await registry.release(logicalIntentId: identity.logicalIntentId)
            throw BusinessCommandSecurityError.expectedRevisionRequired
        case 500...599:
            throw BusinessCommandSecurityError.ambiguousFailure
        default:
            await registry.release(logicalIntentId: identity.logicalIntentId)
            throw BusinessCommandSecurityError.backendRejected(response.statusCode)
        }
    }

    private func header(_ name: String, in headers: [String: String]) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}
