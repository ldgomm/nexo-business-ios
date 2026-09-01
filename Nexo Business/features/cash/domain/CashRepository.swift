//
//  CashRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

protocol CashRepository: Sendable {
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

protocol BusinessCashAuthorityRepository: Sendable {
    func loadWorkspace() async throws -> BusinessCashWorkspaceProjection
    func selectRegister(id: String) async throws -> BusinessCashWorkspaceProjection
    func submit(
        intent: BusinessCashCommandIntent,
        identity: BusinessCashCommandIdentity
    ) async throws -> BusinessCashWorkspaceProjection
}
