import Foundation
import Observation

@MainActor
@Observable
final class FoundationEventsReplayViewModel {
    private let store: FoundationOperationsAccessStore
    var items: [FoundationQueueItem] { store.items }
    var error: FoundationOperationsError? { store.error }
    var hasAuthorizedRead: Bool { store.hasAuthorizedRead }
    var accessScope: FoundationReadAccessScope { store.accessScope }

    init(repository: any FoundationOperationsRepository, context: FoundationOperationsAccessContext,
         accessScope: FoundationReadAccessScope? = nil) {
        store = FoundationOperationsAccessStore(repository: repository, context: context,
            queues: [.events], accessScope: accessScope)
    }
    func refresh() async { await store.load() }
    func clearSensitiveProjections() { store.clearSensitiveProjections() }
    var lastOutcome: FoundationRecoveryOutcome? { store.lastOutcome }
    func requestReplay(_ item: FoundationQueueItem, identity: FoundationCommandIdentity) async {
        await store.recover(item, action: "REPLAY", identity: identity)
    }
}
