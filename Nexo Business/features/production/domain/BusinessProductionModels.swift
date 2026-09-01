import Foundation

enum Business30RPGFProductionState: Codable, Equatable {
    case planned
    case released
    case inProgress
    case completed
    case cancelled
    case unknown(String)

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "PLANNED": self = .planned
        case "RELEASED": self = .released
        case "IN_PROGRESS": self = .inProgress
        case "COMPLETED": self = .completed
        case "CANCELLED": self = .cancelled
        default: self = .unknown(raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .planned: try container.encode("PLANNED")
        case .released: try container.encode("RELEASED")
        case .inProgress: try container.encode("IN_PROGRESS")
        case .completed: try container.encode("COMPLETED")
        case .cancelled: try container.encode("CANCELLED")
        case .unknown(let raw): try container.encode(raw)
        }
    }

    var isKnown: Bool { if case .unknown = self { return false }; return true }
}

struct Business30RPGFBOMRequirementProjection: Codable, Equatable, Identifiable {
    let id: String
    let materialId: String
    let quantity: Business30RPGFQuantityProjection
    let reservationId: String?
    let availabilityState: String
}

struct Business30RPGFProductionOrderProjection: Codable, Equatable, Identifiable {
    let id: String
    let tenantId: String
    let siteId: String
    let productId: String
    let bomOrFormulaId: String
    let bomOrFormulaVersion: String
    let state: Business30RPGFProductionState
    let plannedOutput: Business30RPGFQuantityProjection
    let completedOutput: Business30RPGFQuantityProjection?
    let requirements: [Business30RPGFBOMRequirementProjection]
    let revision: Int
}

struct Business30RPGFProductionCostProjection: Codable, Equatable {
    let wipAmountExact: String
    let overheadAmountExact: String
    let actualAmountExact: String
    let varianceAmountExact: String
    let currencyCode: String
    let costingEvidenceId: String
}

struct Business30RPGFProductionIntent: Codable, Equatable {
    let tenantId: String
    let actorId: String
    let productionOrderId: String
    let action: String
    let materialId: String?
    let quantity: Business30RPGFQuantityProjection?
    let durationExact: String?
    let lossReasonCode: String?
    let evidenceId: String?
    let command: Business30RPGFCommandIdentity
}

struct Business30RPGFProductionOutcome: Codable, Equatable {
    let productionOrderId: String
    let state: Business30RPGFProductionState
    let materialMovementId: String?
    let labourEntryId: String?
    let lossEntryId: String?
    let outputMovementId: String?
    let revision: Int
    let replayed: Bool
}
