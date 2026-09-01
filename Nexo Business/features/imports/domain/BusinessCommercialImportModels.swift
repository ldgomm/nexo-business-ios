import Foundation

enum Business30RPGFCommercialImportState: Codable, Equatable {
    case ordered
    case shipped
    case inTransit
    case receiving
    case received
    case reviewed
    case unknown(String)

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "ORDERED": self = .ordered
        case "SHIPPED": self = .shipped
        case "IN_TRANSIT": self = .inTransit
        case "RECEIVING": self = .receiving
        case "RECEIVED": self = .received
        case "REVIEWED": self = .reviewed
        default: self = .unknown(raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .ordered: try container.encode("ORDERED")
        case .shipped: try container.encode("SHIPPED")
        case .inTransit: try container.encode("IN_TRANSIT")
        case .receiving: try container.encode("RECEIVING")
        case .received: try container.encode("RECEIVED")
        case .reviewed: try container.encode("REVIEWED")
        case .unknown(let raw): try container.encode(raw)
        }
    }

    var isKnown: Bool { if case .unknown = self { return false }; return true }
}

struct Business30RPGFTradeDocumentProjection: Codable, Equatable, Identifiable {
    let id: String
    let kind: String
    let provenanceId: String
    let validationState: String
    let evidence: Business30RPGFEvidenceReference?
}

struct Business30RPGFImportExpenseProjection: Codable, Equatable, Identifiable {
    let id: String
    let expenseType: String
    let amountExact: String
    let currencyCode: String
    let allocationBasis: String
}

struct Business30RPGFCommercialImportProjection: Codable, Equatable, Identifiable {
    let id: String
    let tenantId: String
    let supplierId: String
    let shipmentId: String
    let originCountryCode: String?
    let destinationCountryCode: String?
    let state: Business30RPGFCommercialImportState
    let sourceCurrencyCode: String
    let documents: [Business30RPGFTradeDocumentProjection]
    let expenses: [Business30RPGFImportExpenseProjection]
    let goodsInTransitReference: String?
    let revision: Int
}

struct Business30RPGFImportReceiptIntent: Codable, Equatable {
    let tenantId: String
    let actorId: String
    let importId: String
    let shipmentId: String
    let receiptLinesEvidenceId: String
    let command: Business30RPGFCommandIdentity
}

struct Business30RPGFImportReceiptOutcome: Codable, Equatable {
    let receiptId: String
    let importId: String
    let discrepancyState: String
    let inventoryMovementId: String?
    let payableHandoffId: String?
    let provenanceId: String
    let revision: Int
    let replayed: Bool
}

struct Business30RPGFLandedCostAllocationProjection: Codable, Equatable, Identifiable {
    let id: String
    let importId: String
    let lineId: String
    let allocationBasis: String
    let sourceAmountExact: String
    let sourceCurrencyCode: String
    let functionalAmountExact: String
    let functionalCurrencyCode: String
    let valuationHandoffId: String?
    let payableHandoffId: String?
    let taxHandoffId: String?
    let reviewEvidenceId: String
}
