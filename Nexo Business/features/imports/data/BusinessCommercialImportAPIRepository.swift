//
//  BusinessCommercialImportAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

final class BusinessCommercialImportAPIRepository: BusinessOperationsRepository, @unchecked Sendable {
    private let sharedRepository: any BusinessOperationsRepository

    init(apiClient: APIClient) {
        self.sharedRepository = BusinessOperationsAPIRepository(apiClient: apiClient)
    }

    init(sharedRepository: any BusinessOperationsRepository) {
        self.sharedRepository = sharedRepository
    }

    func loadSnapshot(scope: BusinessOperationsScope) async throws -> BusinessOperationsSnapshot {
        let snapshot = try await sharedRepository.loadSnapshot(scope: scope)
        return BusinessOperationsSnapshot(
            organizationId: snapshot.organizationId,
            branchId: snapshot.branchId,
            activityId: snapshot.activityId,
            generatedAt: snapshot.generatedAt,
            modules: snapshot.modules.filter { $0 == .commercialImports },
            items: snapshot.items.filter { $0.module == .commercialImports },
            authoritativeSource: snapshot.authoritativeSource,
            clientCalculationAllowed: snapshot.clientCalculationAllowed
        )
    }

    func submit(
        scope: BusinessOperationsScope,
        request: BusinessOperationCommandRequest,
        idempotencyKey: IdempotencyKey,
        correlationId: String
    ) async throws -> BusinessOperationCommandOutcome {
        guard request.action == .allocateLandedCost else {
            throw BusinessOperationsRepositoryError.runtimeUnavailable
        }
        return try await sharedRepository.submit(
            scope: scope,
            request: request,
            idempotencyKey: idempotencyKey,
            correlationId: correlationId
        )
    }
}
extension BusinessCommercialImportAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "commercial_imports",
        requirement: .init(permission: "imports.mutate", capability: "imports"),
        supportsMutation: true
    )
}
