//
//  FoundationReservationsViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

@MainActor
final class FoundationReservationsViewModel {
    private let repository: any FoundationOperationsRepository
    private let context: FoundationOperationsAccessContext
    private(set) var items: [FoundationQueueItem] = []
    private(set) var error: FoundationOperationsError?

    init(repository: any FoundationOperationsRepository, context: FoundationOperationsAccessContext) {
        self.repository = repository
        self.context = context
    }

    func refresh() async {
        guard FoundationOperationsAccessPolicy.canRead(.reservations, context: context) else { items = []; error = .denied; return }
        do {
            let snapshot = try await repository.loadQueues(tenantId: context.tenantId, branchId: context.branchId, actorId: context.actorId)
            guard FoundationOperationsAccessPolicy.accepts(snapshot, context: context) else { throw FoundationOperationsError.denied }
            items = snapshot.items.filter { $0.queue == .reservations && FoundationOperationsAccessPolicy.accepts($0, context: context) }
            error = nil
        } catch { items = []; self.error = FoundationOperationsError.map(error) }
    }
}
