//
//  FoundationJobsRecoveryViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

@MainActor
final class FoundationJobsRecoveryViewModel {
    private let repository: any FoundationOperationsRepository
    private let context: FoundationOperationsAccessContext
    private(set) var items: [FoundationQueueItem] = []
    private(set) var outcomes: [String: FoundationRecoveryOutcome] = [:]
    private(set) var inFlightItemIds: Set<String> = []
    private(set) var error: FoundationOperationsError?

    init(repository: any FoundationOperationsRepository, context: FoundationOperationsAccessContext) {
        self.repository = repository
        self.context = context
    }

    func refresh() async {
        guard FoundationOperationsAccessPolicy.canRead(.jobs, context: context) else { items = []; error = .denied; return }
        do {
            let snapshot = try await repository.loadQueues(tenantId: context.tenantId, branchId: context.branchId, actorId: context.actorId)
            guard FoundationOperationsAccessPolicy.accepts(snapshot, context: context) else { throw FoundationOperationsError.denied }
            items = snapshot.items.filter { $0.queue == .jobs && FoundationOperationsAccessPolicy.accepts($0, context: context) }
            error = nil
        } catch { items = []; self.error = FoundationOperationsError.map(error) }
    }

    func recover(_ item: FoundationQueueItem, action: String, identity: FoundationCommandIdentity) async {
        guard !inFlightItemIds.contains(item.id), FoundationOperationsAccessPolicy.canRecover(item, action: action, context: context) else { error = .denied; return }
        inFlightItemIds.insert(item.id)
        defer { inFlightItemIds.remove(item.id) }
        do {
            outcomes[item.id] = try await repository.submitRecovery(.init(tenantId: context.tenantId, branchId: context.branchId, actorId: context.actorId, itemId: item.id, action: action, reason: nil, command: identity))
            error = nil
        } catch { self.error = FoundationOperationsError.map(error) }
    }
}
