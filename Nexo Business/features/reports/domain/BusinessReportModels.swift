//
//  BusinessReportModels.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

nonisolated enum BusinessReportLoadState<Value: Equatable & Sendable>: Equatable, Sendable {
    case idle
    case loading
    case empty
    case loaded(Value)
    case stale(Value, reason: String)
    case partial(Value, missingSections: [String])
    case failed(BusinessReportFailure)
}

nonisolated enum BusinessReportFailureCategory: String, Codable, Equatable, Sendable {
    case authentication
    case authorisation
    case tenantScope
    case staleSecurityContext
    case backend
    case transport
    case decoding
    case invalidRequest
    case unavailable
}

nonisolated struct BusinessReportFailure: Error, Codable, Equatable, Sendable {
    let category: BusinessReportFailureCategory
    let code: String
    let message: String
    let retryable: Bool

    init(
        category: BusinessReportFailureCategory,
        code: String,
        message: String,
        retryable: Bool = false
    ) {
        self.category = category
        self.code = code
        self.message = message
        self.retryable = retryable
    }
}

nonisolated struct BusinessReportSecurityContext: Codable, Equatable, Sendable {
    let isAuthenticated: Bool
    let accessToken: String
    let tenantId: String
    let actorId: String
    let sessionId: String
    let securityRevision: String
    let capabilities: Set<String>
    let permissions: Set<String>
    let sensitiveFields: Set<String>
    let availableVerticals: Set<String>

    init(
        isAuthenticated: Bool,
        accessToken: String,
        tenantId: String,
        actorId: String,
        sessionId: String,
        securityRevision: String,
        capabilities: Set<String> = [],
        permissions: Set<String> = [],
        sensitiveFields: Set<String> = [],
        availableVerticals: Set<String> = []
    ) {
        self.isAuthenticated = isAuthenticated
        self.accessToken = accessToken
        self.tenantId = tenantId
        self.actorId = actorId
        self.sessionId = sessionId
        self.securityRevision = securityRevision
        self.capabilities = capabilities
        self.permissions = permissions
        self.sensitiveFields = sensitiveFields
        self.availableVerticals = availableVerticals
    }
}

nonisolated enum BusinessReportParameterKind: String, Codable, Equatable, Sendable {
    case text
    case date
    case dateRange
    case identifier
    case currency
    case enumeration
}

nonisolated struct BusinessReportParameterDefinition: Codable, Equatable, Sendable {
    let key: String
    let label: String
    let kind: BusinessReportParameterKind
    let required: Bool
    let allowedValues: [String]
}

nonisolated struct BusinessReportDefinition: Codable, Equatable, Sendable {
    let id: String
    let version: String
    let title: String
    let summary: String
    let canonicalModule: String
    let sourceOwner: String
    let requiredCapability: String
    let requiredPermission: String
    let requiredSensitiveFields: Set<String>
    let verticalId: String?
    let parameters: [BusinessReportParameterDefinition]
    let supportsDrillDown: Bool
    let supportsExport: Bool

    init(
        id: String,
        version: String,
        title: String,
        summary: String = "",
        canonicalModule: String,
        sourceOwner: String,
        requiredCapability: String = "reports",
        requiredPermission: String = "reports.read",
        requiredSensitiveFields: Set<String> = [],
        verticalId: String? = nil,
        parameters: [BusinessReportParameterDefinition] = [],
        supportsDrillDown: Bool = false,
        supportsExport: Bool = false
    ) {
        self.id = id
        self.version = version
        self.title = title
        self.summary = summary
        self.canonicalModule = canonicalModule
        self.sourceOwner = sourceOwner
        self.requiredCapability = requiredCapability
        self.requiredPermission = requiredPermission
        self.requiredSensitiveFields = requiredSensitiveFields
        self.verticalId = verticalId
        self.parameters = parameters
        self.supportsDrillDown = supportsDrillDown
        self.supportsExport = supportsExport
    }
}

nonisolated struct BusinessReportCatalogue: Codable, Equatable, Sendable {
    let catalogueVersion: String
    let definitions: [BusinessReportDefinition]
    let nextCursor: String?
    let pageSize: Int
    let retainedUntil: String?
}

nonisolated struct BusinessReportLine: Codable, Equatable, Sendable {
    let id: String
    let label: String
    let authoritativeValue: String
    let displayValue: String
    let currencyCode: String?
    let unitOfMeasureCode: String?
    let sourceReference: String
    let evidenceReferenceId: String?
    let sensitive: Bool
    let drillDownAvailable: Bool
}

nonisolated struct BusinessReportMetric: Codable, Equatable, Sendable {
    let id: String
    let label: String
    let authoritativeValue: String
    let displayValue: String
    let equationLabel: String?
    let currencyCode: String?
    let unitOfMeasureCode: String?
    let sourceReference: String
}

nonisolated struct BusinessBudgetActualForecast: Codable, Equatable, Sendable {
    let budgetVersion: String
    let forecastVersion: String
    let actualSnapshotId: String
    let budgetDisplayValue: String
    let actualDisplayValue: String
    let forecastDisplayValue: String
    let varianceDisplayValue: String
    let currencyCode: String
    let immutableActual: Bool
}

nonisolated struct BusinessReportSnapshot: Codable, Equatable, Sendable {
    let reportDefinitionId: String
    let reportDefinitionVersion: String
    let snapshotId: String
    let snapshotVersion: String
    let asOf: String
    let timezoneId: String
    let localeTag: String
    let currencyCode: String?
    let parameters: [String: String]
    let immutable: Bool
    let checksum: String
    let lines: [BusinessReportLine]
    let metrics: [BusinessReportMetric]
    let budgetActualForecast: [BusinessBudgetActualForecast]
    let stale: Bool
    let partial: Bool
    let missingSections: [String]
}

nonisolated enum BusinessReportEvidenceKind: String, Codable, Equatable, Sendable {
    case sourceFact
    case ledgerLine
    case evidenceRecord
    case immutableDocument
}

nonisolated struct BusinessReportEvidenceReference: Codable, Equatable, Sendable {
    let id: String
    let kind: BusinessReportEvidenceKind
    let canonicalOwner: String
    let canonicalReference: String
    let checksum: String?
    let retainedUntil: String?
}

nonisolated struct BusinessReportDrillDown: Codable, Equatable, Sendable {
    let snapshotId: String
    let lineId: String
    let sourceOwner: String
    let canonicalSource: String
    let asOf: String
    let timezoneId: String
    let lines: [BusinessReportLine]
    let evidence: [BusinessReportEvidenceReference]
    let complete: Bool
    let missingReason: String?
}

nonisolated enum BusinessReportExportFormat: String, Codable, Equatable, Sendable {
    case csv
    case xlsx
    case pdf
}

nonisolated enum BusinessReportExportState: String, Codable, Equatable, Sendable {
    case requested
    case queued
    case generating
    case available
    case failed
    case expired
}

nonisolated struct BusinessReportExportRequest: Codable, Equatable, Sendable {
    let logicalIntentId: String
    let reportDefinitionId: String
    let snapshotId: String
    let format: BusinessReportExportFormat
    let parameters: [String: String]
    let formulaSafeRequired: Bool
}

nonisolated struct BusinessReportExportManifest: Codable, Equatable, Sendable {
    let format: BusinessReportExportFormat
    let checksum: String
    let rowCount: Int
    let byteCount: Int
    let partCount: Int
    let formulaSafe: Bool
    let generatedAt: String
    let expiresAt: String
}

nonisolated struct BusinessReportExportJob: Codable, Equatable, Sendable {
    let id: String
    let logicalIntentId: String
    let state: BusinessReportExportState
    let manifest: BusinessReportExportManifest?
    let deliveryURL: String?
    let failureCode: String?
    let failureMessage: String?
}

nonisolated struct BusinessReportAuthorityEnvelope<Payload: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    let tenantId: String
    let actorId: String
    let securityRevision: String
    let generatedAt: String
    let payload: Payload
}

extension BusinessReportFailure {
    static func presentation(from error: Error) -> BusinessReportFailure {
        if let failure = error as? BusinessReportFailure {
            return failure
        }
        if let access = error as? BusinessReportsAccessError {
            return access.failure
        }
        return BusinessReportFailure(
            category: .transport,
            code: "reports.transport.failure",
            message: String(describing: error),
            retryable: true
        )
    }
}
