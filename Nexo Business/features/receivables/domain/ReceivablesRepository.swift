//
//  ReceivablesRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

protocol ReceivablesRepository: Sendable {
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

protocol Business30RPGDReceivablesAuthorityRepository {
    func loadReceivables() async throws -> [Business30RPGDReceivableProjection]
    func loadReceivable(id: String) async throws -> Business30RPGDReceivableProjection
    func submitCollection(
        _ intent: Business30RPGDReceivableCollectionIntent,
        identity: Business30RPGDCommandIdentity
    ) async throws -> Business30RPGDReceivableCollectionOutcome
}
