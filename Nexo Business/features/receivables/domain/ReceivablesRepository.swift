//
//  ReceivablesRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

protocol ReceivablesRepository: Sendable {
    @MainActor var commandOutcomeStore: SaleCommandOutcomeStore? { get }
    func list(
        organizationId: String,
        customerId: String?,
        status: String?,
        limit: Int
    ) async throws -> ReceivablesListResponse

    func create(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CreateReceivableRequest
    ) async throws -> ReceivableResponse

    func collect(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CollectReceivableRequest
    ) async throws -> ReceivableCollectionResponse
}

extension ReceivablesRepository {
    @MainActor var commandOutcomeStore: SaleCommandOutcomeStore? { nil }
}

// Read-only addition; the existing command contract and its implementations remain compatible.
protocol ReceivablesScopedReadRepository: Sendable {
    func listScoped(organizationId: String, branchId: String, customerId: String?, status: String?, limit: Int) async throws -> ReceivablesListResponse
}
