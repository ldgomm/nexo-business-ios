import Foundation

final class BusinessFoundationOperationsAPIRepository: Business30RPGGFoundationOperationsRepository {
    private let transport: Business30RPGFHTTPTransport
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(transport: @escaping Business30RPGFHTTPTransport, decoder: JSONDecoder = JSONDecoder(), encoder: JSONEncoder = JSONEncoder()) {
        self.transport = transport
        self.decoder = decoder
        self.encoder = encoder
    }

    func loadQueues(tenantId: String, actorId: String) async throws -> Business30RPGGQueueSnapshot {
        let request = Business30RPGFHTTPRequest(
            method: "GET",
            path: "/api/v1/business/foundations/queues?tenantId=\(tenantId)&actorId=\(actorId)",
            headers: [:],
            body: nil
        )
        let snapshot = try decoder.decode(Business30RPGGQueueSnapshot.self, from: try await transport(request))
        guard snapshot.tenantId == tenantId else { throw Business30RPGGOperationError.tenantMismatch }
        guard snapshot.actorId == actorId else { throw Business30RPGGOperationError.actorMismatch }
        guard snapshot.items.allSatisfy({ $0.tenantId == tenantId && $0.actorId == actorId }) else {
            throw Business30RPGGOperationError.invalidResponse
        }
        return snapshot
    }

    func loadItem(id: String, tenantId: String, actorId: String) async throws -> Business30RPGGQueueItem {
        let request = Business30RPGFHTTPRequest(
            method: "GET",
            path: "/api/v1/business/foundations/items/\(id)?tenantId=\(tenantId)&actorId=\(actorId)",
            headers: [:],
            body: nil
        )
        let item = try decoder.decode(Business30RPGGQueueItem.self, from: try await transport(request))
        guard item.tenantId == tenantId else { throw Business30RPGGOperationError.tenantMismatch }
        guard item.actorId == actorId else { throw Business30RPGGOperationError.actorMismatch }
        guard item.state.isKnown else { throw Business30RPGGOperationError.unknownState(String(describing: item.state)) }
        return item
    }

    func submitRecovery(_ intent: Business30RPGGRecoveryIntent) async throws -> Business30RPGGRecoveryOutcome {
        let request = Business30RPGFHTTPRequest(
            method: "POST",
            path: "/api/v1/business/foundations/items/\(intent.itemId)/recovery-intents",
            headers: [
                "Idempotency-Key": intent.command.idempotencyKey,
                "If-Match": String(intent.command.expectedRevision),
                "X-Request-ID": intent.command.requestId,
            ],
            body: try encoder.encode(intent)
        )
        let outcome = try decoder.decode(Business30RPGGRecoveryOutcome.self, from: try await transport(request))
        guard outcome.itemId == intent.itemId else { throw Business30RPGGOperationError.invalidResponse }
        guard outcome.state.isKnown else { throw Business30RPGGOperationError.unknownState(String(describing: outcome.state)) }
        return outcome
    }
}
extension BusinessFoundationOperationsAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "foundations_recovery",
        requirement: .init(permission: "foundations.recovery.mutate", capability: "foundations"),
        supportsMutation: true
    )
}
