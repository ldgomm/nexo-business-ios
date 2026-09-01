import XCTest
@testable import Nexo_Business

final class WorkforceAttendanceLeaveJourneyTests: XCTestCase {
    func testAuthorisedSelfServiceDestinationsRequireCapabilityAndPermissionTogether() {
        let context = BusinessWorkforceAccessContext(
            activeCapabilities: ["workforce.attendance_leave"],
            allowedPermissions: ["workforce.self_service"]
        )
        XCTAssertEqual(BusinessWorkforceAccessPolicy.visibleDestinations(context: context), [.myAttendance, .myLeave])
    }

    func testDeniedAttendanceEntryFailsClosedWithoutPermission() {
        let context = BusinessWorkforceAccessContext(
            activeCapabilities: ["business.workforce.attendance"],
            allowedPermissions: []
        )
        XCTAssertFalse(BusinessWorkforceAccessPolicy.canAccess(.myAttendance, context: context))
    }

    func testAttendanceProjectionPreservesBackendWorkedDurationExactly() {
        let record = BusinessAttendanceProjection(
            id: "attendance-1", employeeId: "employee-1", scheduleId: "schedule-1",
            clockedInAt: "2026-08-27T08:00:00Z", clockedOutAt: "2026-08-27T16:30:00Z",
            workedDurationMinutes: "480.000", sourceDurationMinutes: "510.000",
            effectiveDurationMinutes: "480.000", lifecycle: .clockedOut, revision: "attendance-r4"
        )
        XCTAssertEqual(record.workedDurationMinutes, "480.000")
        XCTAssertEqual(record.revision, "attendance-r4")
    }

    func testLeaveBalancePreservesEntitledUsedAndAvailableValuesExactly() {
        let balance = BusinessLeaveBalanceProjection(
            leaveTypeId: "annual", entitledDurationHours: "160.000",
            usedDurationHours: "24.000", committedDurationHours: "8.000",
            availableDurationHours: "128.000", revision: "leave-r8"
        )
        XCTAssertEqual(balance.entitledDurationHours, "160.000")
        XCTAssertEqual(balance.usedDurationHours, "24.000")
        XCTAssertEqual(balance.committedDurationHours, "8.000")
        XCTAssertEqual(balance.availableDurationHours, "128.000")
    }

    func testCorrectionCommandRetainsRequestIdIdempotencyKeyAndRevision() {
        let first = commandIdentity()
        let retry = commandIdentity()
        XCTAssertEqual(first, retry)
        XCTAssertEqual(first.expectedRevision, "workforce-r7")
    }

    func testLeaveRequestIntentIsAdditiveAndDoesNotContainABalance() {
        let intent = BusinessLeaveRequestIntent(
            leaveTypeId: "annual", startsOn: "2026-09-01", endsOn: "2026-09-02",
            requestedDurationHours: "16.000", reason: "Family"
        )
        XCTAssertEqual(intent.requestedDurationHours, "16.000")
    }

    func testAttendanceExceptionDecisionConsumesBackendOutcome() async {
        let repository = WorkforceRepositorySpy(snapshot: snapshot())
        let model = AttendanceExceptionViewModel(repository: repository)
        await model.decide(
            .init(exceptionId: "exception-1", decision: "approve", note: "Checked"),
            identity: commandIdentity()
        )
        XCTAssertEqual(model.snapshot?.revision, "workforce-r8")
        XCTAssertNil(model.failureMessage)
    }

    func testUnknownWorkforceLifecycleIsExplicitAndFailsClosed() {
        let lifecycle = BusinessWorkforceLifecycle(serverValue: "future_workforce_state")
        XCTAssertEqual(WorkforceStatusPresentation.label(for: lifecycle), "Unknown (future_workforce_state)")
        XCTAssertFalse(WorkforceStatusPresentation.allowsDecision(for: lifecycle))
    }

    func testHomeOmitsEmptyWorkforceAndPayrollQueues() {
        XCTAssertTrue(Business30RPGEHomeComposer.cards(counts: .init(
            attendanceExceptions: 0, leaveDecisions: 0, payrollRunsForReview: 0
        )).isEmpty)
    }

    private func commandIdentity() -> BusinessWorkforceCommandIdentity {
        .init(requestId: "request-7", idempotencyKey: "idem-7", expectedRevision: "workforce-r7")
    }

    private func snapshot() -> BusinessWorkforceSnapshot {
        .init(
            identity: .init(id: "identity-1", employeeId: "employee-1", employmentId: "employment-1", userId: "user-1", displayName: "Employee", organisationId: "org-1", revision: "identity-r2"),
            schedules: [], attendance: [], exceptions: [], leaveBalances: [], leaveRequests: [],
            pendingDecisionCount: 0, revision: "workforce-r8"
        )
    }
}

private final class WorkforceRepositorySpy: BusinessWorkforceRepository {
    let snapshot: BusinessWorkforceSnapshot
    init(snapshot: BusinessWorkforceSnapshot) { self.snapshot = snapshot }
    func loadSnapshot(employeeId: String) async throws -> BusinessWorkforceSnapshot { snapshot }
    func submitAttendanceCorrection(_ intent: BusinessAttendanceCorrectionIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome { outcome(identity) }
    func decideAttendanceException(_ intent: BusinessAttendanceExceptionDecisionIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome { outcome(identity) }
    func submitLeaveRequest(_ intent: BusinessLeaveRequestIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome { outcome(identity) }
    func decideLeaveRequest(_ intent: BusinessLeaveDecisionIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome { outcome(identity) }
    func cancelLeaveRequest(id: String, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome { outcome(identity) }
    private func outcome(_ identity: BusinessWorkforceCommandIdentity) -> BusinessWorkforceCommandOutcome {
        .init(snapshot: snapshot, commandId: identity.requestId, replayed: false, revision: snapshot.revision)
    }
}
