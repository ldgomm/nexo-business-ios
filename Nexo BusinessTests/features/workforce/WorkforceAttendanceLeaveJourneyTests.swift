//
//  WorkforceAttendanceLeaveJourneyTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//
import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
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
        XCTAssertEqual(WorkforceStatusPresentation.label(for: lifecycle), "Desconocido (future_workforce_state)")
        XCTAssertFalse(WorkforceStatusPresentation.allowsDecision(for: lifecycle))
    }

    func testHomeOmitsEmptyWorkforceAndPayrollQueues() {
        XCTAssertTrue(BusinessWorkforceHomeComposer.cards(counts: .init(
            attendanceExceptions: 0, leaveDecisions: 0, payrollRunsForReview: 0
        )).isEmpty)
    }

    func testCanonicalAttendanceAndLeaveCapabilitiesUseCanonicalPermissions() {
        let context = BusinessWorkforceAccessContext(
            activeCapabilities: ["hr.attendance", "hr.leave"],
            allowedPermissions: ["attendance.capture", "leave.request"]
        )
        XCTAssertTrue(BusinessWorkforceAccessPolicy.canAccess(.myAttendance, context: context))
        XCTAssertTrue(BusinessWorkforceAccessPolicy.canAccess(.myLeave, context: context))
        XCTAssertFalse(BusinessWorkforceAccessPolicy.canAccess(.attendanceExceptions, context: context))
        XCTAssertFalse(BusinessWorkforceAccessPolicy.canAccess(.leaveDecisions, context: context))
    }

    func testWildcardPermissionStillRequiresAnExplicitCapability() {
        XCTAssertFalse(BusinessWorkforceAccessPolicy.canAccess(
            .employeeDirectory,
            context: .init(activeCapabilities: [], allowedPermissions: ["*"])
        ))
    }

    func testEmployeeDirectoryRequiresCanonicalPartiesCapabilityAndFieldPermission() {
        let allowed = BusinessWorkforceAccessContext(
            activeCapabilities: ["platform.parties"],
            allowedPermissions: ["workforce.employee.read"]
        )
        let legacyAlias = BusinessWorkforceAccessContext(
            activeCapabilities: ["party.parties"],
            allowedPermissions: ["workforce.employee.read"]
        )
        XCTAssertTrue(BusinessWorkforceAccessPolicy.canAccess(.employeeDirectory, context: allowed))
        XCTAssertFalse(BusinessWorkforceAccessPolicy.canAccess(.employeeDirectory, context: legacyAlias))
        XCTAssertEqual(
            BusinessWorkforceNavigationResolver.visibleDestinations(
                workforce: allowed,
                payroll: .init(activeCapabilities: [], allowedPermissions: [], employeeId: nil)
            ).first,
            .employeeDirectory
        )
    }

    func testEmployeeDirectoryProjectionContainsMinimumOperationalFieldsOnly() {
        let employee = BusinessEmployeeDirectoryEntry(
            id: "employee-1", displayName: "Employee", roleLabel: "Service",
            branchLabel: "Matriz", isActive: true, revision: "employee-r1"
        )
        let fields = Set(Mirror(reflecting: employee).children.compactMap(\.label))
        XCTAssertEqual(fields, ["id", "displayName", "roleLabel", "branchLabel", "isActive", "revision"])
        XCTAssertFalse(fields.contains("salary"))
        XCTAssertFalse(fields.contains("bankAccount"))
    }

    func testDirectoryTransportUsesReadOnlyCanonicalRoute() async throws {
        var observed: BusinessWorkforceTransportRequest?
        let payload = try JSONEncoder().encode([
            BusinessEmployeeDirectoryEntry(
                id: "employee-1", displayName: "Employee", roleLabel: "Service",
                branchLabel: nil, isActive: true, revision: "employee-r1"
            )
        ])
        let repository = BusinessWorkforceAPIRepository { request in observed = request; return payload }
        let employees = try await repository.loadEmployeeDirectory()
        XCTAssertEqual(observed?.method, "GET")
        XCTAssertEqual(observed?.path, "/business/runtime/workforce/employees")
        XCTAssertEqual(employees.count, 1)
    }

    func testWorkforceMenuDestinationsHaveDistinctSurfaceContracts() {
        XCTAssertEqual(
            BusinessWorkforceSurfaceDestination.allCases.map(\.navigationTitle),
            ["Mi asistencia", "Excepciones de asistencia", "Mis permisos", "Decisiones de permisos"]
        )
        XCTAssertEqual(Set(BusinessWorkforceSurfaceDestination.allCases.map(\.navigationTitle)).count, 4)
    }

    func testPayrollMenuDestinationsHaveDistinctSurfaceContracts() {
        XCTAssertEqual(
            BusinessPayrollSurfaceDestination.allCases.map(\.navigationTitle),
            ["Revisión de nómina", "Mi comprobante de pago"]
        )
        XCTAssertEqual(Set(BusinessPayrollSurfaceDestination.allCases.map(\.navigationTitle)).count, 2)
    }

    func testWorkforcePayrollPresentationUsesHumanReadableLocalizedValues() {
        let schedule = BusinessWorkforcePayrollPresentation.scheduleRange(
            start: "2026-09-03T13:00:00Z",
            end: "2026-09-03T21:00:00Z",
            timeZoneIdentifier: "America/Guayaquil"
        )
        let timeZone = BusinessWorkforcePayrollPresentation.timeZoneLabel("America/Guayaquil")
        let dates = BusinessWorkforcePayrollPresentation.dateRange(start: "2026-08-04", end: "2026-09-03")
        let amount = BusinessWorkforcePayrollPresentation.currency("900.0", code: "USD")
        XCTAssertNotEqual(schedule, "Horario no disponible")
        XCTAssertFalse(schedule.contains("T13:00:00Z"))
        XCTAssertFalse(timeZone.contains("America/Guayaquil"))
        XCTAssertEqual(BusinessWorkforcePayrollPresentation.durationMinutes("480.0"), "8 h")
        XCTAssertEqual(BusinessWorkforcePayrollPresentation.durationHours("320.0"), "320 h")
        XCTAssertEqual(
            BusinessWorkforcePayrollPresentation.leaveTypeLabel("8bd90541-5242-4f4a-9130-44c7ee33a40b"),
            "Permiso laboral"
        )
        XCTAssertFalse(WorkforceStatusPresentation.allowsDecision(for: .cancelled))
        XCTAssertTrue(WorkforceStatusPresentation.allowsDecision(for: .exceptionPending))
        XCTAssertNotEqual(dates, "Fecha no disponible")
        XCTAssertFalse(dates.contains("2026-"))
        XCTAssertNotEqual(amount, "Importe no disponible")
        XCTAssertNotEqual(amount, "900.0 USD")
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
    func loadEmployeeDirectory() async throws -> [BusinessEmployeeDirectoryEntry] {
        [
            BusinessEmployeeDirectoryEntry(
                id: snapshot.identity.employeeId,
                displayName: snapshot.identity.displayName,
                roleLabel: "Employee",
                branchLabel: nil,
                isActive: true,
                revision: snapshot.identity.revision
            )
        ]
    }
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
