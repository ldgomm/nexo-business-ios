import Foundation

enum Business30RPGGFoundationCode: String, Codable, CaseIterable {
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

enum Business30RPGGQueueKind: String, Codable, CaseIterable {
    case approvals = "APPROVALS"
    case reservations = "RESERVATIONS"
    case jobs = "JOBS"
    case events = "EVENTS"
    case reconciliation = "RECONCILIATION"
    case evidenceFields = "EVIDENCE_FIELDS"
    case retention = "RETENTION"
}

enum Business30RPGGFoundationState: Codable, Equatable {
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

struct Business30RPGGExactQuantitySnapshot: Codable, Equatable {
    let sourceExact: String
    let baseExact: String
    let unitCode: String
    let packagingCode: String?
    let conversionEvidenceId: String?
}

struct Business30RPGGHumanReference: Codable, Equatable {
    let value: String
    let sequenceCode: String
}

enum Business30RPGGTypedFieldKind: Codable, Equatable {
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

struct Business30RPGGTypedFieldProjection: Codable, Equatable, Identifiable {
    let id: String
    let label: String
    let kind: Business30RPGGTypedFieldKind
    let rawValue: String?
    let critical: Bool
}

struct Business30RPGGEvidenceProjection: Codable, Equatable, Identifiable {
    let id: String
    let checksum: String
    let policyCode: String
    let sensitive: Bool
}

struct Business30RPGGQueueItem: Codable, Equatable, Identifiable {
    let id: String
    let tenantId: String
    let actorId: String
    let foundation: Business30RPGGFoundationCode
    let queue: Business30RPGGQueueKind
    let title: String
    let state: Business30RPGGFoundationState
    let revision: Int
    let assignedToActor: Bool
    let recoveryActions: [String]
    let quantity: Business30RPGGExactQuantitySnapshot?
    let humanReference: Business30RPGGHumanReference?
    let evidence: [Business30RPGGEvidenceProjection]
    let typedFields: [Business30RPGGTypedFieldProjection]
    let reservationId: String?
    let commitmentId: String?
    let checkpoint: String?
    let provenanceId: String?
    let retentionPolicyCode: String?
    let legalHold: Bool

    init(
        id: String,
        tenantId: String,
        actorId: String,
        foundation: Business30RPGGFoundationCode,
        queue: Business30RPGGQueueKind,
        title: String,
        state: Business30RPGGFoundationState,
        revision: Int,
        assignedToActor: Bool = true,
        recoveryActions: [String] = [],
        quantity: Business30RPGGExactQuantitySnapshot? = nil,
        humanReference: Business30RPGGHumanReference? = nil,
        evidence: [Business30RPGGEvidenceProjection] = [],
        typedFields: [Business30RPGGTypedFieldProjection] = [],
        reservationId: String? = nil,
        commitmentId: String? = nil,
        checkpoint: String? = nil,
        provenanceId: String? = nil,
        retentionPolicyCode: String? = nil,
        legalHold: Bool = false
    ) {
        self.id = id
        self.tenantId = tenantId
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

struct Business30RPGGQueueSnapshot: Codable, Equatable {
    let tenantId: String
    let actorId: String
    let revision: Int
    let items: [Business30RPGGQueueItem]
    let errors: [String]
}

struct Business30RPGGCommandIdentity: Codable, Equatable {
    let requestId: String
    let idempotencyKey: String
    let expectedRevision: Int
}

struct Business30RPGGRecoveryIntent: Codable, Equatable {
    let tenantId: String
    let actorId: String
    let itemId: String
    let action: String
    let reason: String?
    let command: Business30RPGGCommandIdentity
}

struct Business30RPGGRecoveryOutcome: Codable, Equatable {
    let operationId: String
    let itemId: String
    let state: Business30RPGGFoundationState
    let revision: Int
    let replayed: Bool
    let checkpoint: String?
}

enum Business30RPGGOperationError: Error, Equatable {
    case denied
    case tenantMismatch
    case actorMismatch
    case staleRevision
    case unknownState(String)
    case unsupportedCriticalField(String)
    case invalidResponse
    case transport(String)

    static func map(_ error: Error) -> Business30RPGGOperationError {
        if let known = error as? Business30RPGGOperationError { return known }
        return .transport(String(describing: error))
    }
}
