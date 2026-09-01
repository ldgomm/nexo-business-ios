import Foundation

protocol Business30RPGFCommercialImportRepository {
    func loadImports(tenantId: String, actorId: String) async throws -> [Business30RPGFCommercialImportProjection]
    func loadLandedCost(importId: String) async throws -> [Business30RPGFLandedCostAllocationProjection]
    func submitReceipt(_ intent: Business30RPGFImportReceiptIntent) async throws -> Business30RPGFImportReceiptOutcome
}
