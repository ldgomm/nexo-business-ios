//
//  BusinessOperationsRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

protocol BusinessOperationsRepository: Sendable {
    func loadSnapshot(scope: BusinessOperationsScope) async throws -> BusinessOperationsSnapshot

    func submit(
        scope: BusinessOperationsScope,
        request: BusinessOperationCommandRequest,
        idempotencyKey: IdempotencyKey,
        correlationId: String
    ) async throws -> BusinessOperationCommandOutcome
}

enum BusinessOperationsRepositoryError: Error, LocalizedError {
    case runtimeUnavailable

    var errorDescription: String? {
        "La operación compartida no está disponible en este entorno."
    }
}

struct BusinessOperationsUnavailableRepository: BusinessOperationsRepository {
    func loadSnapshot(scope: BusinessOperationsScope) async throws -> BusinessOperationsSnapshot {
        throw BusinessOperationsRepositoryError.runtimeUnavailable
    }

    func submit(
        scope: BusinessOperationsScope,
        request: BusinessOperationCommandRequest,
        idempotencyKey: IdempotencyKey,
        correlationId: String
    ) async throws -> BusinessOperationCommandOutcome {
        throw BusinessOperationsRepositoryError.runtimeUnavailable
    }
}
