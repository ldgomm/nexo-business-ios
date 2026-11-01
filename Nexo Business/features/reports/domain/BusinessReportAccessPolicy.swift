//
//  BusinessReportAccessPolicy.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//
import Foundation

enum BusinessReportsAccessError: Error, Equatable, Sendable {
    case unauthenticated
    case missingTenant
    case missingActor
    case missingSession
    case missingSecurityRevision
    case missingCapability(String)
    case missingPermission(String)
    case missingSensitiveField(String)
    case unavailableVertical(String)
    case crossTenantResponse
    case crossActorResponse
    case staleSecurityRevision
    case invalidPageSize
    case invalidIdentifier
    case unsafeExportFormula
    case backendRejected(Int)
    case malformedResponse
    case transport(String)

    var failure: BusinessReportFailure {
        switch self {
        case .unauthenticated:
            return BusinessReportFailure(category: .authentication, code: "reports.authentication.required", message: "Authenticated session required")
        case .missingTenant:
            return BusinessReportFailure(category: .tenantScope, code: "reports.tenant.required", message: "Tenant identity required")
        case .missingActor:
            return BusinessReportFailure(category: .tenantScope, code: "reports.actor.required", message: "Actor identity required")
        case .missingSession:
            return BusinessReportFailure(category: .authentication, code: "reports.session.required", message: "Session identity required")
        case .missingSecurityRevision:
            return BusinessReportFailure(category: .staleSecurityContext, code: "reports.security_revision.required", message: "Security revision required")
        case .missingCapability(let capability):
            return BusinessReportFailure(category: .authorisation, code: "reports.capability.denied", message: "Missing capability: \(capability)")
        case .missingPermission(let permission):
            return BusinessReportFailure(category: .authorisation, code: "reports.permission.denied", message: "Missing permission: \(permission)")
        case .missingSensitiveField(let field):
            return BusinessReportFailure(category: .authorisation, code: "reports.sensitive_field.denied", message: "Sensitive field denied: \(field)")
        case .unavailableVertical(let vertical):
            return BusinessReportFailure(category: .unavailable, code: "reports.vertical.unavailable", message: "Vertical unavailable: \(vertical)")
        case .crossTenantResponse:
            return BusinessReportFailure(category: .tenantScope, code: "reports.response.cross_tenant", message: "Cross-tenant response rejected")
        case .crossActorResponse:
            return BusinessReportFailure(category: .tenantScope, code: "reports.response.cross_actor", message: "Cross-actor response rejected")
        case .staleSecurityRevision:
            return BusinessReportFailure(category: .staleSecurityContext, code: "reports.response.stale_security_revision", message: "Security context changed")
        case .invalidPageSize:
            return BusinessReportFailure(category: .invalidRequest, code: "reports.page_size.invalid", message: "Page size must be between 1 and 100")
        case .invalidIdentifier:
            return BusinessReportFailure(category: .invalidRequest, code: "reports.identifier.invalid", message: "Canonical identifier required")
        case .unsafeExportFormula:
            return BusinessReportFailure(category: .authorisation, code: "reports.export.formula_unsafe", message: "Backend formula-safety approval required")
        case .backendRejected(let status):
            if status == 401 {
                return BusinessReportFailure(category: .authentication, code: "reports.authentication.required", message: "Sesión requerida.")
            }
            if status == 403 {
                return BusinessReportFailure(category: .authorisation, code: "reports.permission.denied", message: "Acceso restringido.")
            }
            return BusinessReportFailure(category: .backend, code: "reports.backend.rejected", message: "Backend rejected request with status \(status)", retryable: status >= 500)
        case .malformedResponse:
            return BusinessReportFailure(category: .decoding, code: "reports.response.malformed", message: "Malformed reporting response")
        case .transport(let message):
            return BusinessReportFailure(category: .transport, code: "reports.transport.failure", message: message, retryable: true)
        }
    }
}

struct BusinessReportAccessPolicy: Sendable {
    static let reportsCapability = "reports"
    static let readPermission = "reports.read"
    static let drillDownPermission = "reports.drill-down"
    static let exportPermission = "reports.export"

    func validateBase(_ context: BusinessReportSecurityContext) throws {
        guard context.isAuthenticated, !context.accessToken.isEmpty else {
            throw BusinessReportsAccessError.unauthenticated
        }
        guard !context.tenantId.isEmpty else { throw BusinessReportsAccessError.missingTenant }
        guard !context.actorId.isEmpty else { throw BusinessReportsAccessError.missingActor }
        guard !context.sessionId.isEmpty else { throw BusinessReportsAccessError.missingSession }
        guard !context.securityRevision.isEmpty else { throw BusinessReportsAccessError.missingSecurityRevision }
        guard context.capabilities.contains(Self.reportsCapability) else {
            throw BusinessReportsAccessError.missingCapability(Self.reportsCapability)
        }
    }

    func authoriseRead(
        context: BusinessReportSecurityContext,
        definition: BusinessReportDefinition? = nil
    ) throws {
        try validateBase(context)
        let permission = definition?.requiredPermission ?? Self.readPermission
        guard context.permissions.contains(permission) else {
            throw BusinessReportsAccessError.missingPermission(permission)
        }
        if let requiredCapability = definition?.requiredCapability,
           !context.capabilities.contains(requiredCapability) {
            throw BusinessReportsAccessError.missingCapability(requiredCapability)
        }
        if let vertical = definition?.verticalId,
           !context.availableVerticals.contains(vertical) {
            throw BusinessReportsAccessError.unavailableVertical(vertical)
        }
        for field in definition?.requiredSensitiveFields.sorted() ?? [] where !context.sensitiveFields.contains(field) {
            throw BusinessReportsAccessError.missingSensitiveField(field)
        }
    }

    func authoriseDrillDown(context: BusinessReportSecurityContext) throws {
        try validateBase(context)
        guard context.permissions.contains(Self.readPermission) else {
            throw BusinessReportsAccessError.missingPermission(Self.readPermission)
        }
        guard context.permissions.contains(Self.drillDownPermission) else {
            throw BusinessReportsAccessError.missingPermission(Self.drillDownPermission)
        }
    }

    func authoriseExport(context: BusinessReportSecurityContext, formulaSafe: Bool) throws {
        try validateBase(context)
        guard context.permissions.contains(Self.readPermission) else {
            throw BusinessReportsAccessError.missingPermission(Self.readPermission)
        }
        guard context.permissions.contains(Self.exportPermission) else {
            throw BusinessReportsAccessError.missingPermission(Self.exportPermission)
        }
        guard formulaSafe else { throw BusinessReportsAccessError.unsafeExportFormula }
    }

    func canPresentNavigation(context: BusinessReportSecurityContext) -> Bool {
        (try? authoriseRead(context: context)) != nil
    }

    func validateResponseScope<Payload>(
        _ envelope: BusinessReportAuthorityEnvelope<Payload>,
        context: BusinessReportSecurityContext
    ) throws where Payload: Codable & Equatable & Sendable {
        guard envelope.tenantId == context.tenantId else {
            throw BusinessReportsAccessError.crossTenantResponse
        }
        guard envelope.actorId == context.actorId else {
            throw BusinessReportsAccessError.crossActorResponse
        }
        guard envelope.securityRevision == context.securityRevision else {
            throw BusinessReportsAccessError.staleSecurityRevision
        }
    }

    func validatedIdentifier(_ value: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              !trimmed.contains(".."),
              trimmed.count <= 160 else {
            throw BusinessReportsAccessError.invalidIdentifier
        }
        return trimmed
    }

    func boundedPageSize(_ value: Int) throws -> Int {
        guard (1...100).contains(value) else {
            throw BusinessReportsAccessError.invalidPageSize
        }
        return value
    }
}
