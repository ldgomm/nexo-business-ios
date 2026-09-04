//
//  WorkforcePayrollAuthorityPrivacyTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation
import XCTest
@testable import Nexo_Business

final class WorkforcePayrollAuthorityPrivacyTests: XCTestCase {
    func testPendingSnapshotCarriesCountsOnly() {
        let pending = BusinessWorkforcePendingWorkSnapshot(
            attendanceExceptionCount: 2, leaveDecisionCount: 1, payrollReviewCount: 3, revision: "pending-r4"
        )
        XCTAssertEqual(pending.totalCount, 6)
        XCTAssertEqual(Mirror(reflecting: pending).children.count, 4)
    }

    func testPendingCountsAreRemovedWhenActorIsDenied() {
        let snapshot = BusinessWorkforcePendingWorkSnapshot(
            attendanceExceptionCount: 2, leaveDecisionCount: 1, payrollReviewCount: 3, revision: "pending-r4"
        )
        let filtered = BusinessWorkforcePendingWorkFilter.visibleCounts(
            snapshot,
            workforce: .init(activeCapabilities: [], allowedPermissions: []),
            payroll: .init(activeCapabilities: [], allowedPermissions: [], employeeId: nil)
        )
        XCTAssertEqual(filtered.totalCount, 0)
    }

    func testPayrollTransportContractExposesGetOnly() async throws {
        var observedMethods: [String] = []
        let payload = try JSONEncoder().encode([payrollRun()])
        let repository = BusinessPayrollReviewAPIRepository { request in
            observedMethods.append(request.method)
            return payload
        }
        _ = try await repository.loadPayrollRuns()
        XCTAssertEqual(observedMethods, ["GET"])
    }

    func testWorkforceTransportSendsIdempotencyAndRevisionHeaders() async throws {
        var observed: BusinessWorkforceTransportRequest?
        let snapshot = workforceSnapshot()
        let payload = try JSONEncoder().encode(BusinessWorkforceCommandOutcome(
            snapshot: snapshot, commandId: "command-1", replayed: false, revision: "workforce-r2"
        ))
        let repository = BusinessWorkforceAPIRepository { request in observed = request; return payload }
        _ = try await repository.submitLeaveRequest(
            .init(leaveTypeId: "annual", startsOn: "2026-09-01", endsOn: "2026-09-01", requestedDurationHours: "8.000", reason: nil),
            identity: .init(requestId: "request-1", idempotencyKey: "idem-1", expectedRevision: "workforce-r1")
        )
        XCTAssertEqual(observed?.headers["Idempotency-Key"], "idem-1")
        XCTAssertEqual(observed?.headers["If-Match"], "workforce-r1")
    }

    func testUnknownStatesNeverGrantDecisionAuthority() {
        XCTAssertFalse(WorkforceStatusPresentation.allowsDecision(for: .unknown("future")))
        XCTAssertFalse(BusinessPayrollReviewAccessPolicy.permitsProfessionalCompletion(payrollRun(required: true, completed: false)))
    }

    private func workforceSnapshot() -> BusinessWorkforceSnapshot {
        .init(
            identity: .init(id: "identity-1", employeeId: "employee-1", employmentId: "employment-1", userId: nil, displayName: "Employee", organisationId: "org-1", revision: "identity-r1"),
            schedules: [], attendance: [], exceptions: [], leaveBalances: [], leaveRequests: [],
            pendingDecisionCount: 0, revision: "workforce-r2"
        )
    }

    private func payrollRun(required: Bool = false, completed: Bool = false) -> BusinessPayrollReviewSnapshot {
        .init(
            payrollRunId: "payroll-1", periodStartsOn: "2026-08-01", periodEndsOn: "2026-08-31",
            lifecycle: .readyForReview, employeeCount: 1, grossAmount: "100.00", deductionAmount: "10.00",
            netAmount: "90.00", employerCostAmount: "110.00", currencyCode: "USD",
            rulePack: .init(id: "rules-us", countryCode: "US", version: "2026.08", effectiveOn: "2026-08-01", professionalReviewStatus: completed ? "reviewed" : "pending", checksum: "rules-checksum-1"),
            payslips: [], obligations: [], accountingHandoff: nil,
            professionalReview: .init(required: required, completed: completed, reviewerReference: nil, evidenceReference: nil), revision: "payroll-r1"
        )
    }
}
