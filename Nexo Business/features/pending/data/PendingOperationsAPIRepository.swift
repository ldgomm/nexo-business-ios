//
//  PendingOperationsAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

enum BusinessPendingRoutes {
    static let sales = "/api/v1/business/sales"
    static let receivables = "/api/v1/business/receivables"
    static let documents = "/api/v1/business/documents"
}

class PendingOperationsAPIRepository: PendingOperationsRepository, @unchecked Sendable {
    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
    }

    func pendingSales(
        organizationId: String,
        branchId: String,
        limit: Int = 50
    ) async throws -> PendingSalesResponse {
        try await apiClient.send(
            APIRequest(
                method: .get,
                path: BusinessPendingRoutes.sales,
                queryItems: [
                    URLQueryItem(name: "branchId", value: branchId),
                    URLQueryItem(name: "status", value: "pending,confirmed,in_progress,ready"),
                    URLQueryItem(name: "paymentStatus", value: "unpaid,partially_paid"),
                    URLQueryItem(name: "limit", value: String(limit))
                ],
                headers: [
                    BusinessHeaders.organizationId: organizationId
                ]
            )
        )
    }

    func pendingReceivables(
        organizationId: String,
        branchId: String,
        limit: Int = 50
    ) async throws -> PendingReceivablesResponse {
        try await apiClient.send(
            APIRequest(
                method: .get,
                path: BusinessPendingRoutes.receivables,
                queryItems: [
                    URLQueryItem(name: "branchId", value: branchId),
                    URLQueryItem(name: "status", value: "open,partially_paid,partially_collected,overdue"),
                    URLQueryItem(name: "limit", value: String(limit))
                ],
                headers: [
                    BusinessHeaders.organizationId: organizationId
                ]
            )
        )
    }

    func pendingDocuments(
        organizationId: String,
        branchId: String,
        limit: Int = 50
    ) async throws -> PendingDocumentsResponse {
        try await apiClient.send(
            APIRequest(
                method: .get,
                path: BusinessPendingRoutes.documents,
                queryItems: [
                    URLQueryItem(name: "branchId", value: branchId),
                    URLQueryItem(name: "status", value: "draft,generated,sent,received,rejected,returned,error,pending_cancellation"),
                    URLQueryItem(name: "limit", value: String(limit))
                ],
                headers: [
                    BusinessHeaders.organizationId: organizationId
                ]
            )
        )
    }
}

protocol BusinessWorkforcePendingWorkRepository {
    func loadWorkforceAndPayrollPendingWork() async throws -> BusinessWorkforcePendingWorkSnapshot
}

enum BusinessWorkforcePendingWorkFilter {
    static func visibleCounts(
        _ snapshot: BusinessWorkforcePendingWorkSnapshot,
        workforce: BusinessWorkforceAccessContext,
        payroll: BusinessPayrollReviewAccessContext
    ) -> BusinessWorkforcePendingWorkSnapshot {
        .init(
            attendanceExceptionCount: BusinessWorkforceAccessPolicy.canAccess(.attendanceExceptions, context: workforce) ? snapshot.attendanceExceptionCount : 0,
            leaveDecisionCount: BusinessWorkforceAccessPolicy.canAccess(.leaveDecisions, context: workforce) ? snapshot.leaveDecisionCount : 0,
            payrollReviewCount: BusinessPayrollReviewAccessPolicy.canAccess(.payrollRunReview, context: payroll) ? snapshot.payrollReviewCount : 0,
            revision: snapshot.revision
        )
    }
}

protocol FoundationPendingRepository {
    func loadFoundationPending(tenantId: String, branchId: String, actorId: String) async throws -> FoundationPendingProjection
}

final class FoundationPendingAPIRepository: FoundationPendingRepository {
    private let apiClient: APIClient

    init(apiClient: APIClient) { self.apiClient = apiClient }

    func loadFoundationPending(tenantId: String, branchId: String, actorId: String) async throws -> FoundationPendingProjection {
        let projection: FoundationPendingProjection = try await apiClient.send(
            APIRequest(
                method: .get,
                path: "/api/v1/business/pending/foundations",
                headers: [
                    BusinessHeaders.organizationId: tenantId,
                    BusinessHeaders.branchId: branchId,
                    "X-Nexo-Actor-ID": actorId,
                ]
            )
        )
        guard projection.tenantId == tenantId else { throw FoundationOperationsError.tenantMismatch }
        guard projection.branchId == branchId else { throw FoundationOperationsError.branchMismatch }
        guard projection.actorId == actorId else { throw FoundationOperationsError.actorMismatch }
        guard projection.knownState else { throw FoundationOperationsError.unknownState("PENDING_PROJECTION") }
        return projection
    }
}
