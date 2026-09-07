//
//  FoundationEventsReplayViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

@MainActor
final class FoundationEventsReplayViewModel {
    private let repository: any FoundationOperationsRepository
    private let context: FoundationOperationsAccessContext
    private(set) var items: [FoundationQueueItem] = []
    private(set) var lastOutcome: FoundationRecoveryOutcome?
    private(set) var error: FoundationOperationsError?

    init(repository: any FoundationOperationsRepository, context: FoundationOperationsAccessContext) {
        self.repository = repository
        self.context = context
    }

    func refresh() async {
        guard FoundationOperationsAccessPolicy.canRead(.events, context: context) else { items = []; error = .denied; return }
        do {
            let snapshot = try await repository.loadQueues(tenantId: context.tenantId, branchId: context.branchId, actorId: context.actorId)
            guard FoundationOperationsAccessPolicy.accepts(snapshot, context: context) else { throw FoundationOperationsError.denied }
            items = snapshot.items.filter { $0.queue == .events && FoundationOperationsAccessPolicy.accepts($0, context: context) }
            error = nil
        } catch { items = []; self.error = FoundationOperationsError.map(error) }
    }

    func requestReplay(_ item: FoundationQueueItem, identity: FoundationCommandIdentity) async {
        guard FoundationOperationsAccessPolicy.canRecover(item, action: "REPLAY", context: context) else { error = .denied; return }
        do {
            lastOutcome = try await repository.submitRecovery(.init(tenantId: context.tenantId, branchId: context.branchId, actorId: context.actorId, itemId: item.id, action: "REPLAY", reason: nil, command: identity))
            error = nil
        } catch { self.error = FoundationOperationsError.map(error) }
    }
}
