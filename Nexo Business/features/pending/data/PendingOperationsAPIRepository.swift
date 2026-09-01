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

protocol Business30RPGEPendingWorkRepository {
    func loadWorkforceAndPayrollPendingWork() async throws -> Business30RPGEPendingWorkSnapshot
}

enum Business30RPGEPendingWorkFilter {
    static func visibleCounts(
        _ snapshot: Business30RPGEPendingWorkSnapshot,
        workforce: BusinessWorkforceAccessContext,
        payroll: BusinessPayrollReviewAccessContext
    ) -> Business30RPGEPendingWorkSnapshot {
        .init(
            attendanceExceptionCount: BusinessWorkforceAccessPolicy.canAccess(.attendanceExceptions, context: workforce) ? snapshot.attendanceExceptionCount : 0,
            leaveDecisionCount: BusinessWorkforceAccessPolicy.canAccess(.leaveDecisions, context: workforce) ? snapshot.leaveDecisionCount : 0,
            payrollReviewCount: BusinessPayrollReviewAccessPolicy.canAccess(.payrollRunReview, context: payroll) ? snapshot.payrollReviewCount : 0,
            revision: snapshot.revision
        )
    }
}

protocol Business30RPGFPendingOperationsRepository {
    func loadOperationalPending(tenantId: String, actorId: String) async throws -> Business30RPGFPendingOperationsProjection
}

final class Business30RPGFPendingOperationsAPIRepository: Business30RPGFPendingOperationsRepository {
    private let transport: Business30RPGFHTTPTransport
    private let decoder = JSONDecoder()

    init(transport: @escaping Business30RPGFHTTPTransport) { self.transport = transport }

    func loadOperationalPending(tenantId: String, actorId: String) async throws -> Business30RPGFPendingOperationsProjection {
        let request = Business30RPGFHTTPRequest(method: "GET", path: "/api/v1/business/pending/operational?tenantId=\(tenantId)&actorId=\(actorId)", headers: [:], body: nil)
        let projection = try decoder.decode(Business30RPGFPendingOperationsProjection.self, from: try await transport(request))
        guard projection.tenantId == tenantId, projection.actorId == actorId else { throw Business30RPGFOperationError.denied }
        return projection
    }
}

protocol Business30RPGGFoundationPendingRepository {
    func loadFoundationPending(tenantId: String, actorId: String) async throws -> Business30RPGGFoundationPendingProjection
}

final class Business30RPGGFoundationPendingAPIRepository: Business30RPGGFoundationPendingRepository {
    private let transport: Business30RPGFHTTPTransport
    private let decoder = JSONDecoder()

    init(transport: @escaping Business30RPGFHTTPTransport) { self.transport = transport }

    func loadFoundationPending(tenantId: String, actorId: String) async throws -> Business30RPGGFoundationPendingProjection {
        let request = Business30RPGFHTTPRequest(method: "GET", path: "/api/v1/business/pending/foundations?tenantId=\(tenantId)&actorId=\(actorId)", headers: [:], body: nil)
        let projection = try decoder.decode(Business30RPGGFoundationPendingProjection.self, from: try await transport(request))
        guard projection.tenantId == tenantId else { throw Business30RPGGOperationError.tenantMismatch }
        guard projection.actorId == actorId else { throw Business30RPGGOperationError.actorMismatch }
        guard projection.knownState else { throw Business30RPGGOperationError.unknownState("PENDING_PROJECTION") }
        return projection
    }
}
