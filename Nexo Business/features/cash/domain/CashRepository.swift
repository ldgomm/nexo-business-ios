//
//  CashRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

protocol CashRepository: Sendable {
    @MainActor var commandOutcomeStore: SaleCommandOutcomeStore? { get }

    func current(
        organizationId: String,
        branchId: String
    ) async throws -> CashCurrentSessionResponse

    func open(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: OpenCashSessionRequest
    ) async throws -> CashSessionResponse

    func registerMovement(
        organizationId: String,
        cashSessionId: String,
        idempotencyKey: IdempotencyKey,
        request: RegisterCashMovementRequest
    ) async throws -> CashMovementResponse

    func close(
        organizationId: String,
        cashSessionId: String,
        idempotencyKey: IdempotencyKey,
        request: CloseCashSessionRequest
    ) async throws -> CashSessionResponse
}

extension CashRepository {
    @MainActor var commandOutcomeStore: SaleCommandOutcomeStore? { nil }
}

// Separate read contract; existing command repositories keep their original requirements.
protocol CashHistoryReadRepository: Sendable {
    func listSessions(organizationId: String, branchId: String, limit: Int) async throws -> CashSessionsResponse
    func listMovements(organizationId: String, cashSessionId: String, limit: Int) async throws -> CashMovementsResponse
}
