import Foundation
import Observation

@MainActor
@Observable
final class FoundationJobsRecoveryViewModel {
    private let store: FoundationOperationsAccessStore
    var items: [FoundationQueueItem] { store.items }
    var error: FoundationOperationsError? { store.error }
    var hasAuthorizedRead: Bool { store.hasAuthorizedRead }
    var accessScope: FoundationReadAccessScope { store.accessScope }

    init(repository: any FoundationOperationsRepository, context: FoundationOperationsAccessContext,
         accessScope: FoundationReadAccessScope? = nil) {
        store = FoundationOperationsAccessStore(repository: repository, context: context,
            queues: [.jobs], accessScope: accessScope)
    }
    func refresh() async { await store.load() }
    func clearSensitiveProjections() { store.clearSensitiveProjections() }
    var outcomes: [String: FoundationRecoveryOutcome] {
        guard let outcome = store.lastOutcome else { return [:] }
        return [outcome.itemId: outcome]
    }
    var inFlightItemIds: Set<String> { store.recoveringItemIds }
    func recover(_ item: FoundationQueueItem, action: String, identity: FoundationCommandIdentity) async {
        await store.recover(item, action: action, identity: identity)
    }
}
