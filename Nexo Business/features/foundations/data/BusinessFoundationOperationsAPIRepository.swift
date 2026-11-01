import Foundation

final class BusinessFoundationOperationsAPIRepository: FoundationOperationsRepository {
    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
    }

    func loadQueues(tenantId: String, branchId: String, actorId: String) async throws -> FoundationQueueSnapshot {
        let snapshot: FoundationQueueSnapshot = try await apiClient.send(
            APIRequest(
                method: .get,
                path: "/api/v1/business/foundations/queues",
                headers: scopeHeaders(tenantId: tenantId, branchId: branchId, actorId: actorId)
            )
        )
        guard snapshot.tenantId == tenantId else { throw FoundationOperationsError.tenantMismatch }
        guard snapshot.branchId == branchId else { throw FoundationOperationsError.branchMismatch }
        guard snapshot.actorId == actorId else { throw FoundationOperationsError.actorMismatch }
        guard snapshot.items.allSatisfy({ $0.tenantId == tenantId }) else { throw FoundationOperationsError.tenantMismatch }
        guard snapshot.items.allSatisfy({ $0.branchId == branchId }) else { throw FoundationOperationsError.branchMismatch }
        guard snapshot.items.allSatisfy({ $0.actorId == actorId }) else { throw FoundationOperationsError.actorMismatch }
        return snapshot
    }

    func loadItem(id: String, tenantId: String, branchId: String, actorId: String) async throws -> FoundationQueueItem {
        let item: FoundationQueueItem = try await apiClient.send(
            APIRequest(
                method: .get,
                path: "/api/v1/business/foundations/items/\(id)",
                headers: scopeHeaders(tenantId: tenantId, branchId: branchId, actorId: actorId)
            )
        )
        guard item.tenantId == tenantId else { throw FoundationOperationsError.tenantMismatch }
        guard item.branchId == branchId else { throw FoundationOperationsError.branchMismatch }
        guard item.actorId == actorId else { throw FoundationOperationsError.actorMismatch }
        guard item.state.isKnown else { throw FoundationOperationsError.unknownState(String(describing: item.state)) }
        return item
    }

    func submitRecovery(_ intent: FoundationRecoveryIntent) async throws -> FoundationRecoveryOutcome {
        let outcome: FoundationRecoveryOutcome = try await apiClient.send(
            try APIRequest<FoundationRecoveryOutcome>.json(
                method: .post,
                path: "/api/v1/business/foundations/items/\(intent.itemId)/recovery-intents",
                body: intent,
                headers: scopeHeaders(
                    tenantId: intent.tenantId,
                    branchId: intent.branchId,
                    actorId: intent.actorId
                ).merging(
                    [
                        BusinessHeaders.idempotencyKey: intent.command.idempotencyKey,
                        BusinessHeaders.correlationId: intent.command.requestId,
                        "If-Match": String(intent.command.expectedRevision),
                    ],
                    uniquingKeysWith: { current, _ in current }
                )
            )
        )
        guard outcome.itemId == intent.itemId else { throw FoundationOperationsError.invalidResponse }
        guard outcome.state.isKnown else { throw FoundationOperationsError.unknownState(String(describing: outcome.state)) }
        return outcome
    }

    private func scopeHeaders(tenantId: String, branchId: String, actorId: String) -> [String: String] {
        [
            BusinessHeaders.organizationId: tenantId,
            BusinessHeaders.branchId: branchId,
            "X-Nexo-Actor-ID": actorId,
        ]
    }
}
extension BusinessFoundationOperationsAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "foundations_recovery",
        requirement: .init(permission: "foundations.recovery.mutate", capability: "foundations"),
        supportsMutation: true
    )
}
