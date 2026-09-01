import Foundation

final class BusinessCommercialImportAPIRepository: Business30RPGFCommercialImportRepository {
    private let transport: Business30RPGFHTTPTransport
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    init(transport: @escaping Business30RPGFHTTPTransport) { self.transport = transport }

    func loadImports(tenantId: String, actorId: String) async throws -> [Business30RPGFCommercialImportProjection] {
        let request = Business30RPGFHTTPRequest(method: "GET", path: "/api/v1/business/commercial-imports?tenantId=\(tenantId)&actorId=\(actorId)", headers: [:], body: nil)
        return try decoder.decode([Business30RPGFCommercialImportProjection].self, from: try await transport(request))
    }

    func loadLandedCost(importId: String) async throws -> [Business30RPGFLandedCostAllocationProjection] {
        let request = Business30RPGFHTTPRequest(method: "GET", path: "/api/v1/business/commercial-imports/\(importId)/landed-cost", headers: [:], body: nil)
        return try decoder.decode([Business30RPGFLandedCostAllocationProjection].self, from: try await transport(request))
    }

    func submitReceipt(_ intent: Business30RPGFImportReceiptIntent) async throws -> Business30RPGFImportReceiptOutcome {
        let headers = ["Idempotency-Key": intent.command.idempotencyKey, "If-Match": String(intent.command.expectedRevision), "X-Request-ID": intent.command.requestId]
        let request = Business30RPGFHTTPRequest(method: "POST", path: "/api/v1/business/commercial-imports/\(intent.importId)/receipts", headers: headers, body: try encoder.encode(intent))
        return try decoder.decode(Business30RPGFImportReceiptOutcome.self, from: try await transport(request))
    }
}
extension BusinessCommercialImportAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "commercial_imports",
        requirement: .init(permission: "imports.mutate", capability: "imports"),
        supportsMutation: true
    )
}
