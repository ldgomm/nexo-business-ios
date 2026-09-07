//
//  BusinessCommandSecurityModels.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

enum BusinessCommandAuthorityBoundary: String, Codable, Sendable {
    case backend
}

struct BusinessCommandSecurityContext: Codable, Equatable, Sendable {
    let tenantId: String
    let actorId: String
    let authenticated: Bool
    let effectivePermissions: Set<String>
    let activeCapabilities: Set<String>
    let securityRevision: String
}

struct BusinessCommandIdentity: Codable, Equatable, Sendable {
    let logicalIntentId: String
    let requestId: String
    let idempotencyKey: String
    let expectedRevision: String?

    static func issue(logicalIntentId: String, expectedRevision: String? = nil) -> Self {
        Self(
            logicalIntentId: logicalIntentId,
            requestId: UUID().uuidString.lowercased(),
            idempotencyKey: UUID().uuidString.lowercased(),
            expectedRevision: expectedRevision
        )
    }
}

struct BusinessCommandSecurityRequirement: Codable, Equatable, Sendable {
    let permission: String
    let capability: String
    let requiresExpectedRevision: Bool
    let containsSensitiveFields: Bool

    init(
        permission: String,
        capability: String,
        requiresExpectedRevision: Bool = true,
        containsSensitiveFields: Bool = false
    ) {
        self.permission = permission
        self.capability = capability
        self.requiresExpectedRevision = requiresExpectedRevision
        self.containsSensitiveFields = containsSensitiveFields
    }
}

struct BusinessCommandSecurityEnvelope: Codable, Equatable, Sendable {
    let context: BusinessCommandSecurityContext
    let identity: BusinessCommandIdentity
    let requirement: BusinessCommandSecurityRequirement
    let authorityBoundary: BusinessCommandAuthorityBoundary
}

struct BusinessCommandTransportRequest: Equatable, Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data
}

struct BusinessCommandTransportResponse: Equatable, Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
}

struct BusinessCommandExecutionResult<Value> {
    let value: Value
    let replayed: Bool
    let requestId: String
    let revision: String?
}

struct BusinessCommandSecurityBinding: Equatable, Sendable {
    let feature: String
    let requirement: BusinessCommandSecurityRequirement
    let supportsMutation: Bool
}

protocol BusinessCommandSecurityParticipant {
    static var commandSecurityBinding: BusinessCommandSecurityBinding { get }
}

enum BusinessCommandSecurityError: Error, Equatable, Sendable {
    case missingTenant
    case missingActor
    case unauthenticated
    case permissionDenied(String)
    case capabilityDenied(String)
    case unknownSecurityState
    case expectedRevisionRequired
    case invalidCommandIdentity
    case intentIdentityChanged
    case staleActorContext
    case crossTenantResponse
    case crossActorResponse
    case revisionConflict(String?)
    case ambiguousFailure
    case invalidBackendResponse
    case backendRejected(Int)
}
