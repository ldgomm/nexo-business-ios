//
//  BusinessAccountingReviewRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation

protocol BusinessAccountingReviewRepository: Sendable {
    func loadSnapshot(
        scope: BusinessAccountingReviewScope
    ) async throws -> BusinessAccountingReviewSnapshot

    func submitDecision(
        scope: BusinessAccountingReviewScope,
        identity: BusinessMutationIdentity,
        command: BusinessAccountingReviewDecisionCommand
    ) async throws -> BusinessAccountingReviewDecisionReceipt
}

enum BusinessAccountingReviewRepositoryError: Error, Equatable, Sendable {
    case runtimeEndpointUnavailable
    case invalidResponse
}
