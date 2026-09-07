//
//  BusinessFoundationOperationsModels.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

enum FoundationCode: String, Codable, CaseIterable {
    case f01 = "F01"
    case f02 = "F02"
    case f03 = "F03"
    case f04 = "F04"
    case f05 = "F05"
    case f06 = "F06"
    case f07 = "F07"
    case f08 = "F08"
    case f09 = "F09"
    case f10 = "F10"
    case f11 = "F11"
}

enum FoundationQueueKind: String, Codable, CaseIterable {
    case approvals = "APPROVALS"
    case reservations = "RESERVATIONS"
    case jobs = "JOBS"
    case events = "EVENTS"
    case reconciliation = "RECONCILIATION"
    case evidenceFields = "EVIDENCE_FIELDS"
    case retention = "RETENTION"
}

enum FoundationOperationState: Codable, Equatable {
    case pending
    case running
    case succeeded
    case failed
    case deadLetter
    case blocked
    case archived
    case legalHold
    case unknown(String)

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "PENDING": self = .pending
        case "RUNNING": self = .running
        case "SUCCEEDED": self = .succeeded
        case "FAILED": self = .failed
        case "DEAD_LETTER": self = .deadLetter
        case "BLOCKED": self = .blocked
        case "ARCHIVED": self = .archived
        case "LEGAL_HOLD": self = .legalHold
        default: self = .unknown(raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .pending: try container.encode("PENDING")
        case .running: try container.encode("RUNNING")
        case .succeeded: try container.encode("SUCCEEDED")
        case .failed: try container.encode("FAILED")
        case .deadLetter: try container.encode("DEAD_LETTER")
        case .blocked: try container.encode("BLOCKED")
        case .archived: try container.encode("ARCHIVED")
        case .legalHold: try container.encode("LEGAL_HOLD")
        case .unknown(let raw): try container.encode(raw)
        }
    }

    var isKnown: Bool {
        if case .unknown = self { return false }
        return true
    }

    var isRecoverable: Bool {
        self == .failed || self == .deadLetter || self == .blocked
    }
}

struct FoundationExactQuantitySnapshot: Codable, Equatable {
    let sourceExact: String
    let baseExact: String
    let unitCode: String
    let packagingCode: String?
    let conversionEvidenceId: String?
}

struct FoundationHumanReference: Codable, Equatable {
    let value: String
    let sequenceCode: String
}

enum FoundationTypedFieldKind: Codable, Equatable {
    case text
    case number
    case date
    case boolean
    case reference
    case unknown(String)

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "TEXT": self = .text
        case "NUMBER": self = .number
        case "DATE": self = .date
        case "BOOLEAN": self = .boolean
        case "REFERENCE": self = .reference
        default: self = .unknown(raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text: try container.encode("TEXT")
        case .number: try container.encode("NUMBER")
        case .date: try container.encode("DATE")
        case .boolean: try container.encode("BOOLEAN")
        case .reference: try container.encode("REFERENCE")
        case .unknown(let raw): try container.encode(raw)
        }
    }

    var isKnown: Bool {
        if case .unknown = self { return false }
        return true
    }
}

struct FoundationTypedFieldProjection: Codable, Equatable, Identifiable {
    let id: String
    let label: String
    let kind: FoundationTypedFieldKind
    let rawValue: String?
    let critical: Bool
}

struct FoundationEvidenceProjection: Codable, Equatable, Identifiable {
    let id: String
    let checksum: String
    let policyCode: String
    let sensitive: Bool
}

struct FoundationQueueItem: Codable, Equatable, Identifiable {
    let id: String
    let tenantId: String
    let branchId: String
    let actorId: String
    let foundation: FoundationCode
    let queue: FoundationQueueKind
    let title: String
    let state: FoundationOperationState
    let revision: Int
    let assignedToActor: Bool
    let recoveryActions: [String]
    let quantity: FoundationExactQuantitySnapshot?
    let humanReference: FoundationHumanReference?
    let evidence: [FoundationEvidenceProjection]
    let typedFields: [FoundationTypedFieldProjection]
    let reservationId: String?
    let commitmentId: String?
    let checkpoint: String?
    let provenanceId: String?
    let retentionPolicyCode: String?
    let legalHold: Bool

    init(
        id: String,
        tenantId: String,
        branchId: String,
        actorId: String,
        foundation: FoundationCode,
        queue: FoundationQueueKind,
        title: String,
        state: FoundationOperationState,
        revision: Int,
        assignedToActor: Bool = true,
        recoveryActions: [String] = [],
        quantity: FoundationExactQuantitySnapshot? = nil,
        humanReference: FoundationHumanReference? = nil,
        evidence: [FoundationEvidenceProjection] = [],
        typedFields: [FoundationTypedFieldProjection] = [],
        reservationId: String? = nil,
        commitmentId: String? = nil,
        checkpoint: String? = nil,
        provenanceId: String? = nil,
        retentionPolicyCode: String? = nil,
        legalHold: Bool = false
    ) {
        self.id = id
        self.tenantId = tenantId
        self.branchId = branchId
        self.actorId = actorId
        self.foundation = foundation
        self.queue = queue
        self.title = title
        self.state = state
        self.revision = revision
        self.assignedToActor = assignedToActor
        self.recoveryActions = recoveryActions
        self.quantity = quantity
        self.humanReference = humanReference
        self.evidence = evidence
        self.typedFields = typedFields
        self.reservationId = reservationId
        self.commitmentId = commitmentId
        self.checkpoint = checkpoint
        self.provenanceId = provenanceId
        self.retentionPolicyCode = retentionPolicyCode
        self.legalHold = legalHold
    }
}

struct FoundationQueueSnapshot: Codable, Equatable {
    let tenantId: String
    let branchId: String
    let actorId: String
    let revision: Int
    let items: [FoundationQueueItem]
    let errors: [String]
}

struct FoundationCommandIdentity: Codable, Equatable {
    let requestId: String
    let idempotencyKey: String
    let expectedRevision: Int
}

struct FoundationRecoveryIntent: Codable, Equatable {
    let tenantId: String
    let branchId: String
    let actorId: String
    let itemId: String
    let action: String
    let reason: String?
    let command: FoundationCommandIdentity
}

struct FoundationRecoveryOutcome: Codable, Equatable {
    let operationId: String
    let itemId: String
    let state: FoundationOperationState
    let revision: Int
    let replayed: Bool
    let checkpoint: String?
}

enum FoundationOperationsError: Error, Equatable {
    case denied
    case tenantMismatch
    case branchMismatch
    case actorMismatch
    case staleRevision
    case unknownState(String)
    case unsupportedCriticalField(String)
    case invalidResponse
    case transport(String)

    static func map(_ error: Error) -> FoundationOperationsError {
        if let known = error as? FoundationOperationsError { return known }
        return .transport(String(describing: error))
    }
}
