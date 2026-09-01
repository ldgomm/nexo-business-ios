import Foundation

protocol Business30RPGFProductionRepository {
    func loadOrders(tenantId: String, actorId: String) async throws -> [Business30RPGFProductionOrderProjection]
    func loadCost(orderId: String) async throws -> Business30RPGFProductionCostProjection
    func submit(_ intent: Business30RPGFProductionIntent) async throws -> Business30RPGFProductionOutcome
}
