import Foundation
import Observation

@MainActor
@Observable
final class FoundationEvidenceFieldsViewModel {
    private let store: FoundationOperationsAccessStore
    var items: [FoundationQueueItem] { store.items }
    var error: FoundationOperationsError? { store.error }
    var hasAuthorizedRead: Bool { store.hasAuthorizedRead }
    var accessScope: FoundationReadAccessScope { store.accessScope }

    init(repository: any FoundationOperationsRepository, context: FoundationOperationsAccessContext,
         accessScope: FoundationReadAccessScope? = nil) {
        store = FoundationOperationsAccessStore(repository: repository, context: context,
            queues: [.evidenceFields], accessScope: accessScope)
    }
    func refresh() async { await store.load() }
    func clearSensitiveProjections() { store.clearSensitiveProjections() }
}
