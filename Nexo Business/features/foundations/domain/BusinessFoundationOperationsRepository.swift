import Foundation

protocol Business30RPGGFoundationOperationsRepository {
    func loadQueues(tenantId: String, actorId: String) async throws -> Business30RPGGQueueSnapshot
    func loadItem(id: String, tenantId: String, actorId: String) async throws -> Business30RPGGQueueItem
    func submitRecovery(_ intent: Business30RPGGRecoveryIntent) async throws -> Business30RPGGRecoveryOutcome
}
