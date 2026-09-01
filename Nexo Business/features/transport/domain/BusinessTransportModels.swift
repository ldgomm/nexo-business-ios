import Foundation

enum Business30RPGFTripState: Codable, Equatable {
    case assigned
    case departed
    case atStop
    case completed
    case returned
    case unknown(String)

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "ASSIGNED": self = .assigned
        case "DEPARTED": self = .departed
        case "AT_STOP": self = .atStop
        case "COMPLETED": self = .completed
        case "RETURNED": self = .returned
        default: self = .unknown(raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .assigned: try container.encode("ASSIGNED")
        case .departed: try container.encode("DEPARTED")
        case .atStop: try container.encode("AT_STOP")
        case .completed: try container.encode("COMPLETED")
        case .returned: try container.encode("RETURNED")
        case .unknown(let raw): try container.encode(raw)
        }
    }

    var isKnown: Bool { if case .unknown = self { return false }; return true }
}

struct Business30RPGFTransportStopProjection: Codable, Equatable, Identifiable {
    let id: String
    let sequence: Int
    let addressLabel: String
    let state: String
    let deliveryTaskId: String?
}

struct Business30RPGFAssignedTripProjection: Codable, Equatable, Identifiable {
    let id: String
    let tenantId: String
    let assignedActorId: String
    let routeId: String
    let vehicleId: String?
    let carrierId: String?
    let state: Business30RPGFTripState
    let stops: [Business30RPGFTransportStopProjection]
    let freightAmountExact: String?
    let freightCurrencyCode: String?
    let revision: Int
}

struct Business30RPGFTransportIntent: Codable, Equatable {
    let tenantId: String
    let actorId: String
    let tripId: String
    let stopId: String?
    let action: String
    let command: Business30RPGFCommandIdentity
}

struct Business30RPGFTransportOutcome: Codable, Equatable {
    let tripId: String
    let state: Business30RPGFTripState
    let revision: Int
    let replayed: Bool
}
