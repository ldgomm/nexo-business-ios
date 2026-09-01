//
//  BusinessAccountingReviewDeferredRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation

struct BusinessAccountingReviewDeferredRepository: BusinessAccountingReviewRepository {
    func loadSnapshot(
        scope: BusinessAccountingReviewScope
    ) async throws -> BusinessAccountingReviewSnapshot {
        throw BusinessAccountingReviewRepositoryError.runtimeEndpointUnavailable
    }

    func submitDecision(
        scope: BusinessAccountingReviewScope,
        identity: BusinessMutationIdentity,
        command: BusinessAccountingReviewDecisionCommand
    ) async throws -> BusinessAccountingReviewDecisionReceipt {
        throw BusinessAccountingReviewRepositoryError.runtimeEndpointUnavailable
    }
}
