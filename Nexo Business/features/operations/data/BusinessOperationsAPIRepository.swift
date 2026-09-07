//
//  BusinessOperationsAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

enum BusinessOperationsRoutes {
    static let snapshot = "/api/v1/business/runtime/operations"
    static let commands = "/api/v1/business/runtime/operations/commands"
}

final class BusinessOperationsAPIRepository: BusinessOperationsRepository, @unchecked Sendable {
    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
    }

    func loadSnapshot(scope: BusinessOperationsScope) async throws -> BusinessOperationsSnapshot {
        try await apiClient.send(
            APIRequest(
                method: .get,
                path: BusinessOperationsRoutes.snapshot,
                headers: scopeHeaders(scope)
            )
        )
    }

    func submit(
        scope: BusinessOperationsScope,
        request: BusinessOperationCommandRequest,
        idempotencyKey: IdempotencyKey,
        correlationId: String
    ) async throws -> BusinessOperationCommandOutcome {
        try await apiClient.send(
            try APIRequest<BusinessOperationCommandOutcome>.json(
                method: .post,
                path: BusinessOperationsRoutes.commands,
                body: request,
                headers: scopeHeaders(scope).merging(
                    [
                        BusinessHeaders.idempotencyKey: idempotencyKey.rawValue,
                        BusinessHeaders.correlationId: correlationId,
                    ],
                    uniquingKeysWith: { current, _ in current }
                )
            )
        )
    }

    private func scopeHeaders(_ scope: BusinessOperationsScope) -> [String: String] {
        [
            BusinessHeaders.organizationId: scope.organizationId,
            BusinessHeaders.branchId: scope.branchId,
            BusinessHeaders.activityId: scope.activityId,
        ]
    }
}
