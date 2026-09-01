import Foundation

struct Business30RPGFHTTPRequest: Equatable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data?
}

typealias Business30RPGFHTTPTransport = (Business30RPGFHTTPRequest) async throws -> Data

final class BusinessLogisticsAPIRepository: Business30RPGFLogisticsRepository {
    private let transport: Business30RPGFHTTPTransport
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(transport: @escaping Business30RPGFHTTPTransport, decoder: JSONDecoder = JSONDecoder(), encoder: JSONEncoder = JSONEncoder()) {
        self.transport = transport
        self.decoder = decoder
        self.encoder = encoder
    }

    func loadWarehouseWork(tenantId: String, actorId: String) async throws -> [Business30RPGFWarehouseWorkProjection] {
        let request = Business30RPGFHTTPRequest(method: "GET", path: "/api/v1/business/logistics/warehouse-work?tenantId=\(tenantId)&actorId=\(actorId)", headers: [:], body: nil)
        return try decoder.decode([Business30RPGFWarehouseWorkProjection].self, from: try await transport(request))
    }

    func loadDeliveryWork(tenantId: String, actorId: String) async throws -> [Business30RPGFWarehouseWorkProjection] {
        let request = Business30RPGFHTTPRequest(method: "GET", path: "/api/v1/business/logistics/delivery-work?tenantId=\(tenantId)&actorId=\(actorId)", headers: [:], body: nil)
        return try decoder.decode([Business30RPGFWarehouseWorkProjection].self, from: try await transport(request))
    }

    func submit(_ intent: Business30RPGFLogisticsIntent) async throws -> Business30RPGFLogisticsOutcome {
        let headers = ["Idempotency-Key": intent.command.idempotencyKey, "If-Match": String(intent.command.expectedRevision), "X-Request-ID": intent.command.requestId]
        let request = Business30RPGFHTTPRequest(method: "POST", path: "/api/v1/business/logistics/tasks/\(intent.taskId)/intents", headers: headers, body: try encoder.encode(intent))
        return try decoder.decode(Business30RPGFLogisticsOutcome.self, from: try await transport(request))
    }
}
extension BusinessLogisticsAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "logistics",
        requirement: .init(permission: "logistics.mutate", capability: "logistics"),
        supportsMutation: true
    )
}
