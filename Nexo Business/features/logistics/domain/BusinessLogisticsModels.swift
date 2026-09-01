import Foundation

enum Business30RPGFLogisticsState: Codable, Equatable {
    case receiving
    case putaway
    case picking
    case packing
    case dispatched
    case delivered
    case reversed
    case unknown(String)

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "RECEIVING": self = .receiving
        case "PUTAWAY": self = .putaway
        case "PICKING": self = .picking
        case "PACKING": self = .packing
        case "DISPATCHED": self = .dispatched
        case "DELIVERED": self = .delivered
        case "REVERSED": self = .reversed
        default: self = .unknown(raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .receiving: try container.encode("RECEIVING")
        case .putaway: try container.encode("PUTAWAY")
        case .picking: try container.encode("PICKING")
        case .packing: try container.encode("PACKING")
        case .dispatched: try container.encode("DISPATCHED")
        case .delivered: try container.encode("DELIVERED")
        case .reversed: try container.encode("REVERSED")
        case .unknown(let raw): try container.encode(raw)
        }
    }

    var isKnown: Bool {
        if case .unknown = self { return false }
        return true
    }
}

struct Business30RPGFCommandIdentity: Codable, Equatable {
    let requestId: String
    let idempotencyKey: String
    let expectedRevision: Int
}

struct Business30RPGFQuantityProjection: Codable, Equatable {
    let sourceExact: String
    let baseExact: String
    let unitCode: String
    let conversionEvidenceId: String?
}

struct Business30RPGFEvidenceReference: Codable, Equatable {
    let evidenceId: String
    let checksum: String
    let policyCode: String
}

struct Business30RPGFWarehouseWorkProjection: Codable, Equatable, Identifiable {
    let id: String
    let tenantId: String
    let warehouseId: String
    let actorId: String?
    let orderId: String?
    let locationId: String?
    let state: Business30RPGFLogisticsState
    let requested: Business30RPGFQuantityProjection?
    let reserved: Business30RPGFQuantityProjection?
    let available: Business30RPGFQuantityProjection?
    let revision: Int
}

struct Business30RPGFDeliveryProofProjection: Codable, Equatable {
    let proofId: String
    let recipientName: String?
    let completedAt: String
    let evidence: Business30RPGFEvidenceReference
}

struct Business30RPGFLogisticsIntent: Codable, Equatable {
    let tenantId: String
    let actorId: String
    let taskId: String
    let action: String
    let quantity: Business30RPGFQuantityProjection?
    let proof: Business30RPGFDeliveryProofProjection?
    let command: Business30RPGFCommandIdentity
}

struct Business30RPGFLogisticsOutcome: Codable, Equatable {
    let operationId: String
    let taskId: String
    let state: Business30RPGFLogisticsState
    let movementId: String?
    let dispositionCode: String?
    let financeHandoffId: String?
    let revision: Int
    let replayed: Bool
}

enum Business30RPGFOperationError: Error, Equatable {
    case denied
    case staleRevision
    case unknownState(String)
    case transport(String)
}
