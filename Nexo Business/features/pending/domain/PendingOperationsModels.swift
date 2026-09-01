//
//  PendingOperationsModels.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

struct PendingSalesResponse: Decodable, Equatable, Sendable {
    let sales: [BusinessSale]
    let total: Int?

    init(
        sales: [BusinessSale],
        total: Int? = nil
    ) {
        self.sales = sales
        self.total = total
    }

    private enum CodingKeys: String, CodingKey {
        case sales
        case items
        case results
        case data
        case total
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        sales = try container.decodeIfPresent([BusinessSale].self, forKey: .sales)
            ?? container.decodeIfPresent([BusinessSale].self, forKey: .items)
            ?? container.decodeIfPresent([BusinessSale].self, forKey: .results)
            ?? container.decodeIfPresent([BusinessSale].self, forKey: .data)
            ?? []
        total = try container.decodeIfPresent(Int.self, forKey: .total)
    }
}

struct PendingReceivablesResponse: Decodable, Equatable, Sendable {
    let receivables: [ReceivableRecord]
    let total: Int?

    init(
        receivables: [ReceivableRecord],
        total: Int? = nil
    ) {
        self.receivables = receivables
        self.total = total
    }

    private enum CodingKeys: String, CodingKey {
        case receivables
        case items
        case results
        case data
        case total
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        receivables = try container.decodeIfPresent([ReceivableRecord].self, forKey: .receivables)
            ?? container.decodeIfPresent([ReceivableRecord].self, forKey: .items)
            ?? container.decodeIfPresent([ReceivableRecord].self, forKey: .results)
            ?? container.decodeIfPresent([ReceivableRecord].self, forKey: .data)
            ?? []
        total = try container.decodeIfPresent(Int.self, forKey: .total)
    }
}

struct PendingDocumentsResponse: Decodable, Equatable, Sendable {
    let documents: [BusinessDocument]
    let total: Int?

    init(
        documents: [BusinessDocument],
        total: Int? = nil
    ) {
        self.documents = documents
        self.total = total
    }

    private enum CodingKeys: String, CodingKey {
        case documents
        case items
        case results
        case data
        case total
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        documents = try container.decodeIfPresent([BusinessDocument].self, forKey: .documents)
            ?? container.decodeIfPresent([BusinessDocument].self, forKey: .items)
            ?? container.decodeIfPresent([BusinessDocument].self, forKey: .results)
            ?? container.decodeIfPresent([BusinessDocument].self, forKey: .data)
            ?? []
        total = try container.decodeIfPresent(Int.self, forKey: .total)
    }
}

struct Business30RPGEPendingWorkSnapshot: Codable, Equatable {
    let attendanceExceptionCount: Int
    let leaveDecisionCount: Int
    let payrollReviewCount: Int
    let revision: String

    var totalCount: Int { attendanceExceptionCount + leaveDecisionCount + payrollReviewCount }
}

struct Business30RPGFPendingOperationsProjection: Codable, Equatable {
    let tenantId: String
    let actorId: String
    let warehouseWork: Int
    let deliveryWork: Int
    let assignedTrips: Int
    let importReceipts: Int
    let landedCostReviews: Int
    let productionOrders: Int
    let revision: Int

    func navigationContext(activeCapabilities: Set<String>, permissions: Set<String>) -> Business30RPGFNavigationContext {
        Business30RPGFNavigationContext(
            activeCapabilities: activeCapabilities,
            permissions: permissions,
            warehouseWorkCount: max(0, warehouseWork),
            deliveryWorkCount: max(0, deliveryWork),
            assignedTripCount: max(0, assignedTrips),
            commercialImportCount: max(0, importReceipts),
            landedCostReviewCount: max(0, landedCostReviews),
            productionOrderCount: max(0, productionOrders)
        )
    }
}

struct Business30RPGGFoundationPendingProjection: Codable, Equatable {
    let tenantId: String
    let actorId: String
    let knownState: Bool
    let approvals: Int
    let reservations: Int
    let jobs: Int
    let events: Int
    let reconciliation: Int
    let evidenceFields: Int
    let retention: Int
    let explicitErrors: Int
    let revision: Int

    func navigationContext(activeCapabilities: Set<String>, permissions: Set<String>) -> Business30RPGGNavigationContext {
        Business30RPGGNavigationContext(
            tenantId: tenantId,
            actorId: actorId,
            activeCapabilities: activeCapabilities,
            permissions: permissions,
            knownState: knownState,
            approvalCount: max(0, approvals),
            reservationCount: max(0, reservations),
            jobCount: max(0, jobs),
            eventCount: max(0, events),
            reconciliationCount: max(0, reconciliation),
            evidenceFieldCount: max(0, evidenceFields),
            retentionCount: max(0, retention)
        )
    }

    func homeState(activeCapabilities: Set<String>, permissions: Set<String>) -> Business30RPGGHomeState {
        Business30RPGGHomeComposer.composeState(
            navigationContext(activeCapabilities: activeCapabilities, permissions: permissions),
            explicitErrorCount: explicitErrors
        )
    }
}
