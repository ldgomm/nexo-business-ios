//
//  BusinessFoundationOperationsRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

protocol FoundationOperationsRepository {
    func loadQueues(tenantId: String, branchId: String, actorId: String) async throws -> FoundationQueueSnapshot
    func loadItem(id: String, tenantId: String, branchId: String, actorId: String) async throws -> FoundationQueueItem
    func submitRecovery(_ intent: FoundationRecoveryIntent) async throws -> FoundationRecoveryOutcome
}

struct FoundationOperationsUnavailableRepository: FoundationOperationsRepository {
    func loadQueues(tenantId: String, branchId: String, actorId: String) async throws -> FoundationQueueSnapshot {
        throw FoundationOperationsError.transport("Foundation operations repository is unavailable")
    }

    func loadItem(id: String, tenantId: String, branchId: String, actorId: String) async throws -> FoundationQueueItem {
        throw FoundationOperationsError.transport("Foundation operations repository is unavailable")
    }

    func submitRecovery(_ intent: FoundationRecoveryIntent) async throws -> FoundationRecoveryOutcome {
        throw FoundationOperationsError.transport("Foundation operations repository is unavailable")
    }
}
