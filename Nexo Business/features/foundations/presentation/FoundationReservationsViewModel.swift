import Foundation

@MainActor
final class FoundationReservationsViewModel {
    private let repository: any Business30RPGGFoundationOperationsRepository
    private let context: Business30RPGGAccessContext
    private(set) var items: [Business30RPGGQueueItem] = []
    private(set) var error: Business30RPGGOperationError?

    init(repository: any Business30RPGGFoundationOperationsRepository, context: Business30RPGGAccessContext) {
        self.repository = repository
        self.context = context
    }

    func refresh() async {
        guard Business30RPGGAccessPolicy.canRead(.reservations, context: context) else { items = []; error = .denied; return }
        do {
            let snapshot = try await repository.loadQueues(tenantId: context.tenantId, actorId: context.actorId)
            guard Business30RPGGAccessPolicy.accepts(snapshot, context: context) else { throw Business30RPGGOperationError.denied }
            items = snapshot.items.filter { $0.queue == .reservations && Business30RPGGAccessPolicy.accepts($0, context: context) }
            error = nil
        } catch { items = []; self.error = Business30RPGGOperationError.map(error) }
    }
}
