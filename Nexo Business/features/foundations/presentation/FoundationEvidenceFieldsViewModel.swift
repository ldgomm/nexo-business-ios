import Foundation

@MainActor
final class FoundationEvidenceFieldsViewModel {
    private let repository: any Business30RPGGFoundationOperationsRepository
    private let context: Business30RPGGAccessContext
    private(set) var items: [Business30RPGGQueueItem] = []
    private(set) var error: Business30RPGGOperationError?

    init(repository: any Business30RPGGFoundationOperationsRepository, context: Business30RPGGAccessContext) {
        self.repository = repository
        self.context = context
    }

    func refresh() async {
        do {
            guard Business30RPGGAccessPolicy.canRead(.evidenceFields, context: context) else { throw Business30RPGGOperationError.denied }
            let snapshot = try await repository.loadQueues(tenantId: context.tenantId, actorId: context.actorId)
            guard Business30RPGGAccessPolicy.accepts(snapshot, context: context) else { throw Business30RPGGOperationError.denied }
            let candidates = snapshot.items.filter { $0.queue == .evidenceFields }
            if let unsupported = candidates.flatMap(\.typedFields).first(where: { $0.critical && !$0.kind.isKnown }) {
                throw Business30RPGGOperationError.unsupportedCriticalField(unsupported.id)
            }
            items = candidates.filter { Business30RPGGAccessPolicy.accepts($0, context: context) }
            error = nil
        } catch { items = []; self.error = Business30RPGGOperationError.map(error) }
    }
}
