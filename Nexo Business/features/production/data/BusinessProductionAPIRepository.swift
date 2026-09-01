import Foundation

final class BusinessProductionAPIRepository: Business30RPGFProductionRepository {
    private let transport: Business30RPGFHTTPTransport
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    init(transport: @escaping Business30RPGFHTTPTransport) { self.transport = transport }

    func loadOrders(tenantId: String, actorId: String) async throws -> [Business30RPGFProductionOrderProjection] {
        let request = Business30RPGFHTTPRequest(method: "GET", path: "/api/v1/business/production/orders?tenantId=\(tenantId)&actorId=\(actorId)", headers: [:], body: nil)
        return try decoder.decode([Business30RPGFProductionOrderProjection].self, from: try await transport(request))
    }

    func loadCost(orderId: String) async throws -> Business30RPGFProductionCostProjection {
        let request = Business30RPGFHTTPRequest(method: "GET", path: "/api/v1/business/production/orders/\(orderId)/cost-projection", headers: [:], body: nil)
        return try decoder.decode(Business30RPGFProductionCostProjection.self, from: try await transport(request))
    }

    func submit(_ intent: Business30RPGFProductionIntent) async throws -> Business30RPGFProductionOutcome {
        let headers = ["Idempotency-Key": intent.command.idempotencyKey, "If-Match": String(intent.command.expectedRevision), "X-Request-ID": intent.command.requestId]
        let request = Business30RPGFHTTPRequest(method: "POST", path: "/api/v1/business/production/orders/\(intent.productionOrderId)/intents", headers: headers, body: try encoder.encode(intent))
        return try decoder.decode(Business30RPGFProductionOutcome.self, from: try await transport(request))
    }
}
extension BusinessProductionAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "production",
        requirement: .init(permission: "production.mutate", capability: "production"),
        supportsMutation: true
    )
}
