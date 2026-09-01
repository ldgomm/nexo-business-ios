//
//  BusinessAccountingReviewAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation

final class BusinessAccountingReviewAPIRepository:
    BusinessAccountingReviewRepository,
    @unchecked Sendable
{
    private enum Route {
        static let snapshot = "/api/v1/business/accounting/review/snapshot"
        static let decisions = "/api/v1/business/accounting/review/decisions"
    }

    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
    }

    func loadSnapshot(
        scope: BusinessAccountingReviewScope
    ) async throws -> BusinessAccountingReviewSnapshot {
        var queryItems: [URLQueryItem] = []
        queryItems.appendTrimmed(name: "branchId", value: scope.branchId)
        queryItems.appendTrimmed(name: "activityId", value: scope.activityId)
        queryItems.appendTrimmed(name: "periodId", value: scope.periodId)

        return try await apiClient.send(
            APIRequest(
                method: .get,
                path: Route.snapshot,
                queryItems: queryItems,
                headers: contextHeaders(scope: scope)
            )
        )
    }

    func submitDecision(
        scope: BusinessAccountingReviewScope,
        identity: BusinessMutationIdentity,
        command: BusinessAccountingReviewDecisionCommand
    ) async throws -> BusinessAccountingReviewDecisionReceipt {
        var headers = contextHeaders(scope: scope)
        headers[BusinessHeaders.requestId] = identity.requestId
        headers[BusinessHeaders.idempotencyKey] = identity.idempotencyKey.rawValue

        return try await apiClient.send(
            try APIRequest<BusinessAccountingReviewDecisionReceipt>.json(
                method: .post,
                path: Route.decisions,
                body: command,
                headers: headers
            )
        )
    }

    private func contextHeaders(
        scope: BusinessAccountingReviewScope
    ) -> [String: String] {
        var headers = [
            BusinessHeaders.organizationId: scope.organizationId
        ]
        if let branchId = scope.branchId?.trimmedNonEmpty {
            headers[BusinessHeaders.branchId] = branchId
        }
        if let activityId = scope.activityId?.trimmedNonEmpty {
            headers[BusinessHeaders.activityId] = activityId
        }
        return headers
    }
}

private extension Array where Element == URLQueryItem {
    mutating func appendTrimmed(name: String, value: String?) {
        guard let value = value?.trimmedNonEmpty else { return }
        append(URLQueryItem(name: name, value: value))
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
