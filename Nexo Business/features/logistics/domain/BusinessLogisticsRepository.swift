import Foundation

protocol Business30RPGFLogisticsRepository {
    func loadWarehouseWork(tenantId: String, actorId: String) async throws -> [Business30RPGFWarehouseWorkProjection]
    func loadDeliveryWork(tenantId: String, actorId: String) async throws -> [Business30RPGFWarehouseWorkProjection]
    func submit(_ intent: Business30RPGFLogisticsIntent) async throws -> Business30RPGFLogisticsOutcome
}
