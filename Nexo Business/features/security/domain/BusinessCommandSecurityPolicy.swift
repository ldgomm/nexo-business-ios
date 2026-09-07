//
//  BusinessCommandSecurityPolicy.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

struct BusinessCommandSecurityPolicy: Sendable {
    static let backendAuthorityDomains: Set<String> = [
        "balances", "workflows", "approvals", "reservations", "lifecycle", "journals", "scheduling"
    ]
    static let supportsOfflineMutation = false

    func authorise(
        context: BusinessCommandSecurityContext,
        identity: BusinessCommandIdentity,
        requirement: BusinessCommandSecurityRequirement
    ) throws -> BusinessCommandSecurityEnvelope {
        let tenantId = normaliseIdentifier(context.tenantId)
        let actorId = normaliseIdentifier(context.actorId)
        let revision = normaliseIdentifier(context.securityRevision)
        guard !tenantId.isEmpty else { throw BusinessCommandSecurityError.missingTenant }
        guard !actorId.isEmpty else { throw BusinessCommandSecurityError.missingActor }
        guard context.authenticated else { throw BusinessCommandSecurityError.unauthenticated }
        guard !revision.isEmpty else { throw BusinessCommandSecurityError.unknownSecurityState }
        guard validIdentity(identity) else { throw BusinessCommandSecurityError.invalidCommandIdentity }

        let permissions = Set(context.effectivePermissions.map(normaliseScope).filter { !$0.isEmpty })
        let capabilities = Set(context.activeCapabilities.map(normaliseScope).filter { !$0.isEmpty })
        let permission = normaliseScope(requirement.permission)
        let capability = normaliseScope(requirement.capability)
        guard !permission.isEmpty, permissions.contains(permission) || permissions.contains("*") else {
            throw BusinessCommandSecurityError.permissionDenied(requirement.permission)
        }
        guard !capability.isEmpty, capabilities.contains(capability) || capabilities.contains("*") else {
            throw BusinessCommandSecurityError.capabilityDenied(requirement.capability)
        }
        if requirement.requiresExpectedRevision {
            guard let expected = identity.expectedRevision, !normaliseIdentifier(expected).isEmpty else {
                throw BusinessCommandSecurityError.expectedRevisionRequired
            }
        }
        return BusinessCommandSecurityEnvelope(
            context: context,
            identity: identity,
            requirement: requirement,
            authorityBoundary: .backend
        )
    }

    func validateResponseScope(
        tenantId: String?,
        actorId: String?,
        against context: BusinessCommandSecurityContext
    ) throws {
        guard let tenantId, normaliseIdentifier(tenantId) == normaliseIdentifier(context.tenantId) else {
            throw BusinessCommandSecurityError.crossTenantResponse
        }
        guard let actorId, normaliseIdentifier(actorId) == normaliseIdentifier(context.actorId) else {
            throw BusinessCommandSecurityError.crossActorResponse
        }
    }

    private func validIdentity(_ identity: BusinessCommandIdentity) -> Bool {
        !normaliseIdentifier(identity.logicalIntentId).isEmpty
            && !normaliseIdentifier(identity.requestId).isEmpty
            && !normaliseIdentifier(identity.idempotencyKey).isEmpty
    }

    private func normaliseIdentifier(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normaliseScope(_ value: String) -> String {
        normaliseIdentifier(value).lowercased()
    }
}
