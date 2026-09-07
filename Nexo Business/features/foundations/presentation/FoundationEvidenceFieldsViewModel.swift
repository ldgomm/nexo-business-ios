//
//  FoundationEvidenceFieldsViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

@MainActor
final class FoundationEvidenceFieldsViewModel {
    private let repository: any FoundationOperationsRepository
    private let context: FoundationOperationsAccessContext
    private(set) var items: [FoundationQueueItem] = []
    private(set) var error: FoundationOperationsError?

    init(repository: any FoundationOperationsRepository, context: FoundationOperationsAccessContext) {
        self.repository = repository
        self.context = context
    }

    func refresh() async {
        do {
            guard FoundationOperationsAccessPolicy.canRead(.evidenceFields, context: context) else { throw FoundationOperationsError.denied }
            let snapshot = try await repository.loadQueues(tenantId: context.tenantId, branchId: context.branchId, actorId: context.actorId)
            guard FoundationOperationsAccessPolicy.accepts(snapshot, context: context) else { throw FoundationOperationsError.denied }
            let candidates = snapshot.items.filter { $0.queue == .evidenceFields }
            if let unsupported = candidates.flatMap(\.typedFields).first(where: { $0.critical && !$0.kind.isKnown }) {
                throw FoundationOperationsError.unsupportedCriticalField(unsupported.id)
            }
            items = candidates.filter { FoundationOperationsAccessPolicy.accepts($0, context: context) }
            error = nil
        } catch { items = []; self.error = FoundationOperationsError.map(error) }
    }
}
