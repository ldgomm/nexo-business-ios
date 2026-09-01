import Foundation

@MainActor
final class FoundationEventsReplayViewModel {
    private let repository: any Business30RPGGFoundationOperationsRepository
    private let context: Business30RPGGAccessContext
    private(set) var items: [Business30RPGGQueueItem] = []
    private(set) var lastOutcome: Business30RPGGRecoveryOutcome?
    private(set) var error: Business30RPGGOperationError?

    init(repository: any Business30RPGGFoundationOperationsRepository, context: Business30RPGGAccessContext) {
        self.repository = repository
        self.context = context
    }

    func refresh() async {
        guard Business30RPGGAccessPolicy.canRead(.events, context: context) else { items = []; error = .denied; return }
        do {
            let snapshot = try await repository.loadQueues(tenantId: context.tenantId, actorId: context.actorId)
            guard Business30RPGGAccessPolicy.accepts(snapshot, context: context) else { throw Business30RPGGOperationError.denied }
            items = snapshot.items.filter { $0.queue == .events && Business30RPGGAccessPolicy.accepts($0, context: context) }
            error = nil
        } catch { items = []; self.error = Business30RPGGOperationError.map(error) }
    }

    func requestReplay(_ item: Business30RPGGQueueItem, identity: Business30RPGGCommandIdentity) async {
        guard Business30RPGGAccessPolicy.canRecover(item, action: "REPLAY", context: context) else { error = .denied; return }
        do {
            lastOutcome = try await repository.submitRecovery(.init(tenantId: context.tenantId, actorId: context.actorId, itemId: item.id, action: "REPLAY", reason: nil, command: identity))
            error = nil
        } catch { self.error = Business30RPGGOperationError.map(error) }
    }
}
