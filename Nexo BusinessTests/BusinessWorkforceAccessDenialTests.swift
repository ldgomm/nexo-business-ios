import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessWorkforceAccessDenialTests: XCTestCase {
    private var context: BusinessWorkforceAccessContext {
        .init(activeCapabilities: ["platform.parties", "hr.attendance", "hr.leave"], allowedPermissions: ["*"])
    }
    private var denials: [Error] {
        [APIError.missingAccessToken, APIError.server(statusCode: 401, code: nil, message: "Expired", requestId: nil),
         APIError.server(statusCode: 403, code: nil, message: "Denied", requestId: nil),
         BusinessWorkforceRepositoryFailure.denied, BusinessWorkforcePayrollTransportFailure.unauthenticated,
         BusinessWorkforcePayrollTransportFailure.denied, BusinessWorkforcePayrollTransportFailure.server(403)]
    }
    private func model(_ repo: WorkforceAccessRepository, scope: BusinessWorkforceAccessScope? = nil,
                       access: BusinessWorkforceAccessContext? = nil) -> BusinessWorkforceSnapshotStore {
        .init(repository: repo, organizationId: "org", accessContext: access ?? context, accessScope: scope)
    }
    private func read(_ model: BusinessWorkforceSnapshotStore) async { await model.load(employeeId: "employee", destination: .myAttendance) }
    private func concealed(_ model: BusinessWorkforceSnapshotStore, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(model.snapshot, file: file, line: line)
        XCTAssertTrue(model.employeeDirectory.isEmpty, file: file, line: line)
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertFalse(model.hasDirectoryRead, file: file, line: line)
        XCTAssertNil(model.authorizationID, file: file, line: line)
        XCTAssertFalse(model.isWriting, file: file, line: line)
        XCTAssertFalse(model.isLoading, file: file, line: line)
    }
    func testRealTransportStatusMappingClassifiesOnlyAuthorizationDenials() throws {
        for code in [401, 403] {
            XCTAssertTrue(BusinessWorkforceAccessScope.isDenial(try XCTUnwrap(BusinessWorkforcePayrollTransportFailure.forStatus(code))))
        }
        for code in [400, 404, 409, 412, 422, 500, 503] {
            XCTAssertFalse(BusinessWorkforceAccessScope.isDenial(try XCTUnwrap(BusinessWorkforcePayrollTransportFailure.forStatus(code))))
        }
        XCTAssertNil(BusinessWorkforcePayrollTransportFailure.forStatus(200))
        XCTAssertNil(BusinessWorkforcePayrollTransportFailure.forStatus(204))
    }
    func testRepositoryAndMissingTokenDenialsAreRecognizedWithoutClassifyingCancellationAsDenial() {
        for error in denials { XCTAssertTrue(BusinessWorkforceAccessScope.isDenial(error)) }
        for error in [BusinessWorkforceRepositoryFailure.unavailable, .validation("Invalid"), .revisionConflict(currentRevision: "changed")] {
            XCTAssertFalse(BusinessWorkforceAccessScope.isDenial(error))
        }
        XCTAssertFalse(BusinessWorkforceAccessScope.isDenial(CancellationError()))
    }
    func testOwnSnapshotReadPreservesServerQuantitiesAndExternalUserIdentity() async {
        let repo = WorkforceAccessRepository(); repo.row = WorkforceAccessFixture.snapshot(employee: "external-user")
        let m = model(repo); await m.load(employeeId: "external-user", destination: .myAttendance)
        XCTAssertTrue(m.hasAuthorizedRead); XCTAssertEqual(m.snapshot, repo.row)
        XCTAssertEqual(m.snapshot?.attendance.first?.workedDurationMinutes, "480.000")
        XCTAssertEqual(m.snapshot?.leaveBalances.first?.availableDurationHours, "128.000")
        XCTAssertEqual(repo.employees, ["external-user"])
    }
    func testSnapshotReadRejectsForeignEmployeeOrganizationAndNestedOwners() async {
        for row in [WorkforceAccessFixture.snapshot(employee: "other"), WorkforceAccessFixture.snapshot(organization: "other"),
                    WorkforceAccessFixture.snapshot(scheduleOwner: "other"), WorkforceAccessFixture.snapshot(attendanceOwner: "other"),
                    WorkforceAccessFixture.snapshot(leaveOwner: "other"), WorkforceAccessFixture.snapshot(revision: "")] {
            let repo = WorkforceAccessRepository(); repo.row = row; let m = model(repo)
            await read(m); concealed(m); XCTAssertNotNil(m.failureMessage)
        }
    }
    func testUnsafeEmployeePathCannotSendARead() async {
        for id in ["", "../employee", "with space", "employee?other", "employee%2Fother"] {
            let repo = WorkforceAccessRepository(); let m = model(repo)
            await m.load(employeeId: id, destination: .myAttendance)
            XCTAssertTrue(repo.calls.isEmpty); concealed(m)
        }
    }
    func testNativeReadRequiresBothCapabilityAndDestinationPermission() async {
        for access in [BusinessWorkforceAccessContext(activeCapabilities: [], allowedPermissions: ["*"]),
                       .init(activeCapabilities: ["platform.parties", "hr.attendance", "hr.leave"], allowedPermissions: [])] {
            for destination in BusinessWorkforceDestination.allCases {
                let repo = WorkforceAccessRepository(); let m = model(repo, access: access)
                if destination == .employeeDirectory { await m.loadEmployeeDirectory() }
                else { await m.load(employeeId: "employee", destination: destination) }
                concealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertTrue(repo.calls.isEmpty)
            }
        }
    }
    func testAnAuthorizedEmptyDirectoryIsDistinctFromMissingRead() async {
        let repo = WorkforceAccessRepository(); repo.directory = []; let m = model(repo)
        XCTAssertFalse(m.hasDirectoryRead); await m.loadEmployeeDirectory()
        XCTAssertTrue(m.hasDirectoryRead); XCTAssertTrue(m.employeeDirectory.isEmpty); XCTAssertNil(m.failureMessage)
    }
    func testDirectoryDenialConcealsDirectoryAndAllSharedEmployeeProjections() async {
        for error in denials {
            let repo = WorkforceAccessRepository(); let scope = BusinessWorkforceAccessScope()
            let directory = model(repo, scope: scope); let attendance = model(repo, scope: scope)
            await directory.loadEmployeeDirectory(); await read(attendance)
            repo.directoryError = error; await directory.loadEmployeeDirectory()
            concealed(directory); concealed(attendance); XCTAssertTrue(scope.isDenied)
        }
    }
    func testDirectCommandCompatibilityDoesNotGrantNativeReadOrRecoverDeniedAccess() async {
        let repo = WorkforceAccessRepository(); let m = AttendanceExceptionViewModel(repository: repo)
        await m.decide(WorkforceAccessFixture.exception(), identity: WorkforceAccessFixture.identity())
        XCTAssertEqual(m.snapshot, repo.row); XCTAssertFalse(m.hasAuthorizedRead); XCTAssertNil(m.authorizationID)
        repo.readError = BusinessWorkforceRepositoryFailure.denied; await m.load(employeeId: "employee")
        repo.readError = nil; let count = repo.calls.count
        await m.decide(WorkforceAccessFixture.exception(), identity: WorkforceAccessFixture.identity())
        XCTAssertNil(m.snapshot); XCTAssertTrue(m.isAccessDenied); XCTAssertEqual(repo.calls.count, count)
    }
    func testRecoveryNeedsAFreshSuccessfulMatchingSnapshotRead() async {
        let repo = WorkforceAccessRepository(); let m = model(repo)
        repo.readError = denials[0]; await read(m); XCTAssertTrue(m.isAccessDenied)
        repo.readError = BusinessWorkforceRepositoryFailure.unavailable; await read(m); concealed(m); XCTAssertTrue(m.isAccessDenied)
        repo.readError = nil; repo.row = WorkforceAccessFixture.snapshot(employee: "foreign"); await read(m)
        concealed(m); XCTAssertTrue(m.isAccessDenied)
        repo.row = WorkforceAccessFixture.snapshot(); await read(m)
        XCTAssertFalse(m.isAccessDenied); XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testDirectoryRecoveryCannotReviveAnotherConsumersPreviousSnapshot() async {
        let repo = WorkforceAccessRepository(); let scope = BusinessWorkforceAccessScope()
        let one = model(repo, scope: scope); let two = model(repo, scope: scope)
        await read(one); scope.deny(); await two.loadEmployeeDirectory()
        XCTAssertTrue(two.hasDirectoryRead); XCTAssertFalse(scope.isDenied); concealed(one); XCTAssertTrue(one.isAccessDenied)
        await read(one); XCTAssertTrue(one.hasAuthorizedRead)
    }
    func testReadStartedBeforeSharedDenialCannotRecoverItWithALateSuccess() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); let gate = WorkforceAccessGate<BusinessWorkforceSnapshot>()
        repo.readHandler = { _ in try await gate.value() }
        let task = Task { await self.read(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        m.accessScope.deny(); gate.resolve(WorkforceAccessFixture.snapshot()); await task.value
        concealed(m); XCTAssertTrue(m.isAccessDenied)
    }
    func testSupersededReadDenialCannotEraseNewAuthorizedRead() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); let gate = WorkforceAccessGate<BusinessWorkforceSnapshot>()
        repo.readHandler = { _ in try await gate.value() }
        let task = Task { await self.read(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        repo.readHandler = nil; await read(m); gate.fail(denials[0]); await task.value
        XCTAssertTrue(m.hasAuthorizedRead); XCTAssertFalse(m.isAccessDenied)
    }
    func testChangingEmployeeDiscardsPreviousReadAndUsesNewBinding() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); let gate = WorkforceAccessGate<BusinessWorkforceSnapshot>()
        repo.readHandler = { _ in try await gate.value() }
        let task = Task { await self.read(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        repo.readHandler = nil; repo.row = WorkforceAccessFixture.snapshot(employee: "next")
        await m.load(employeeId: "next", destination: .myAttendance)
        gate.resolve(WorkforceAccessFixture.snapshot()); await task.value
        XCTAssertEqual(m.snapshot?.identity.employeeId, "next")
        XCTAssertFalse(m.canPresent(employeeId: "employee", destination: .myAttendance))
    }
    func testClosingSurfaceDiscardsLateRead() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); let gate = WorkforceAccessGate<BusinessWorkforceSnapshot>()
        repo.readHandler = { _ in try await gate.value() }
        let task = Task { await self.read(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        m.clearSensitiveProjections(); gate.resolve(WorkforceAccessFixture.snapshot()); await task.value; concealed(m)
    }
    func testCancelledReadCannotPublishEvenIfRepositoryReturnsSuccess() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); let gate = WorkforceAccessGate<BusinessWorkforceSnapshot>()
        repo.readHandler = { _ in try await gate.value() }
        let task = Task { await self.read(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        task.cancel(); gate.resolve(WorkforceAccessFixture.snapshot()); await task.value
        concealed(m); XCTAssertFalse(m.isAccessDenied)
    }
    func testCancellationErrorConcealsWithoutDisplayingARawError() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); await read(m)
        repo.readError = CancellationError(); await read(m); concealed(m); XCTAssertNil(m.failureMessage)
    }
    func testClosingDirectoryDiscardsLateRows() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); let gate = WorkforceAccessGate<[BusinessEmployeeDirectoryEntry]>()
        repo.directoryHandler = { try await gate.value() }
        let task = Task { await m.loadEmployeeDirectory() }; await fulfillment(of: [gate.entered], timeout: 2)
        m.clearSensitiveProjections(); gate.resolve(repo.directory); await task.value; concealed(m)
    }
    func testOldDirectoryDenialCannotEraseCurrentDirectoryRead() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); let gate = WorkforceAccessGate<[BusinessEmployeeDirectoryEntry]>()
        repo.directoryHandler = { try await gate.value() }
        let task = Task { await m.loadEmployeeDirectory() }; await fulfillment(of: [gate.entered], timeout: 2)
        repo.directoryHandler = nil; await m.loadEmployeeDirectory(); gate.fail(denials[0]); await task.value
        XCTAssertTrue(m.hasDirectoryRead); XCTAssertEqual(m.employeeDirectory, repo.directory); XCTAssertFalse(m.isAccessDenied)
    }
    func testEveryCommandDenialConcealsAndCannotTriggerAutomaticRecoveryRead() async {
        for command in WorkforceAccessFixture.commands() {
            for error in denials {
                let repo = WorkforceAccessRepository(); let m = model(repo); await read(m); repo.commandError = error
                await m.send(command, identity: WorkforceAccessFixture.identity())
                concealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertEqual(repo.calls.count, 2)
                XCTAssertEqual(repo.calls.first, "read")
            }
        }
    }
    func testEveryCommandRequiresPostAcknowledgementReadAndRetainsServerValues() async {
        for command in WorkforceAccessFixture.commands() {
            let repo = WorkforceAccessRepository(); let m = model(repo); await read(m)
            let oldAuthorization = m.authorizationID
            repo.commandHandler = { repo.row = WorkforceAccessFixture.snapshot(revision: "workforce-r8"); return WorkforceAccessFixture.outcome() }
            await m.send(command, identity: WorkforceAccessFixture.identity())
            XCTAssertEqual(repo.calls.count, 3); XCTAssertEqual(repo.calls.last, "read")
            XCTAssertEqual(m.snapshot?.revision, "workforce-r8"); XCTAssertTrue(m.hasAuthorizedRead)
            XCTAssertEqual(m.snapshot?.attendance.first?.workedDurationMinutes, "480.000")
            XCTAssertNotEqual(oldAuthorization, m.authorizationID)
        }
    }
    func testPostflightReadDenialConcealsAnOtherwiseSuccessfulCommand() async {
        for command in WorkforceAccessFixture.commands() {
            let repo = WorkforceAccessRepository(); let m = model(repo); await read(m)
            repo.commandHandler = { repo.readError = BusinessWorkforceRepositoryFailure.denied; return WorkforceAccessFixture.outcome() }
            await m.send(command, identity: WorkforceAccessFixture.identity())
            concealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertEqual(repo.calls.count, 3)
        }
    }
    func testPostflightTransportFailureCannotUseAcknowledgementAsReadGrant() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); await read(m)
        repo.commandHandler = { repo.readError = BusinessWorkforceRepositoryFailure.unavailable; return WorkforceAccessFixture.outcome() }
        await m.send(.exception(WorkforceAccessFixture.exception()), identity: WorkforceAccessFixture.identity())
        concealed(m); XCTAssertNotNil(m.failureMessage); XCTAssertEqual(repo.calls.count, 3)
    }
    func testCommandAcknowledgementRequiresMatchingIdentityAndRevision() async {
        for outcome in [WorkforceAccessFixture.outcome(employee: "foreign"), WorkforceAccessFixture.outcome(organization: "other"),
                        WorkforceAccessFixture.outcome(revision: "wrong"), WorkforceAccessFixture.outcome(commandId: "")] {
            let repo = WorkforceAccessRepository(); let m = model(repo); await read(m); repo.commandHandler = { outcome }
            await m.send(.exception(WorkforceAccessFixture.exception()), identity: WorkforceAccessFixture.identity())
            concealed(m); XCTAssertEqual(repo.calls.count, 2)
        }
    }
    func testPostflightReadRejectsForeignEmployee() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); await read(m)
        repo.commandHandler = { repo.row = WorkforceAccessFixture.snapshot(employee: "other"); return WorkforceAccessFixture.outcome() }
        await m.send(.exception(WorkforceAccessFixture.exception()), identity: WorkforceAccessFixture.identity())
        concealed(m); XCTAssertNotNil(m.failureMessage)
    }
    func testExplicitNativeContextCannotWriteBeforeOwnRead() async {
        for command in WorkforceAccessFixture.commands() {
            let repo = WorkforceAccessRepository(); let m = model(repo)
            await m.send(command, identity: WorkforceAccessFixture.identity()); XCTAssertTrue(repo.calls.isEmpty); concealed(m)
        }
    }
    func testSelfServiceAttendanceReadDoesNotGrantCorrectionPermission() async {
        let repo = WorkforceAccessRepository()
        let m = model(repo, access: .init(activeCapabilities: ["hr.attendance"], allowedPermissions: ["workforce.attendance.read.self"]))
        await read(m); XCTAssertTrue(m.hasAuthorizedRead)
        await m.send(.correction(WorkforceAccessFixture.correction()), identity: WorkforceAccessFixture.identity())
        concealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertEqual(repo.calls, ["read"])
    }
    func testCommandsRejectReferencesOutsideTheirOwnSnapshot() async {
        let commands: [BusinessWorkforceCommand] = [
            .correction(.init(attendanceId: "foreign", requestedClockedInAt: nil, requestedClockedOutAt: nil, reason: "Review")),
            .exception(.init(exceptionId: "foreign", decision: "approve", note: nil)),
            .request(.init(leaveTypeId: "foreign", startsOn: "2026-09-15", endsOn: "2026-09-15", requestedDurationHours: "8.000", reason: nil)),
            .decision(.init(leaveRequestId: "foreign", decision: "approve", note: nil)), .cancellation("foreign")]
        for command in commands {
            let repo = WorkforceAccessRepository(); let m = model(repo); await read(m)
            await m.send(command, identity: WorkforceAccessFixture.identity()); XCTAssertEqual(repo.calls, ["read"])
        }
    }
    func testChangedSourceRevisionCannotSendCommandWithOldRevision() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); repo.row = WorkforceAccessFixture.snapshot(revision: "new")
        await read(m); await m.send(.exception(WorkforceAccessFixture.exception()), identity: WorkforceAccessFixture.identity())
        XCTAssertEqual(repo.calls, ["read"]); XCTAssertNotNil(m.failureMessage)
    }
    func testEditorAuthorizationCannotSurviveRefresh() async throws {
        let repo = WorkforceAccessRepository(); let m = model(repo); await read(m)
        let old = try XCTUnwrap(m.authorizationID); await read(m)
        await m.send(.exception(WorkforceAccessFixture.exception()), identity: WorkforceAccessFixture.identity(), authorizationID: old)
        XCTAssertEqual(repo.calls, ["read", "read"])
    }
    func testEditorAuthorizationCannotReviveAfterSharedDenialAndRecovery() async throws {
        let repo = WorkforceAccessRepository(); let m = model(repo); await read(m)
        let old = try XCTUnwrap(m.authorizationID); m.accessScope.deny(); await read(m)
        XCTAssertTrue(m.hasAuthorizedRead)
        await m.send(.exception(WorkforceAccessFixture.exception()), identity: WorkforceAccessFixture.identity(), authorizationID: old)
        XCTAssertEqual(repo.calls, ["read", "read"])
    }
    func testClosingDuringCommandDiscardsResponseAndSkipsFollowupRead() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); await read(m); let gate = WorkforceAccessGate<BusinessWorkforceCommandOutcome>()
        repo.commandHandler = { try await gate.value() }
        let task = Task { await m.send(.exception(WorkforceAccessFixture.exception()), identity: WorkforceAccessFixture.identity()) }
        await fulfillment(of: [gate.entered], timeout: 2); m.clearSensitiveProjections()
        gate.resolve(WorkforceAccessFixture.outcome()); await task.value; concealed(m); XCTAssertEqual(repo.calls.count, 2)
    }
    func testOldCommandDenialCannotInvalidateAReplacementRead() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); await read(m); let gate = WorkforceAccessGate<BusinessWorkforceCommandOutcome>()
        repo.commandHandler = { try await gate.value() }
        let task = Task { await m.send(.exception(WorkforceAccessFixture.exception()), identity: WorkforceAccessFixture.identity()) }
        await fulfillment(of: [gate.entered], timeout: 2); await read(m)
        gate.fail(denials[0]); await task.value
        XCTAssertTrue(m.hasAuthorizedRead); XCTAssertFalse(m.isAccessDenied)
    }
    func testAnotherConsumerDenialInvalidatesInFlightCommand() async {
        let repo = WorkforceAccessRepository(); let scope = BusinessWorkforceAccessScope()
        let m = model(repo, scope: scope); let other = model(repo, scope: scope); await read(m)
        let gate = WorkforceAccessGate<BusinessWorkforceCommandOutcome>(); repo.commandHandler = { try await gate.value() }
        let task = Task { await m.send(.exception(WorkforceAccessFixture.exception()), identity: WorkforceAccessFixture.identity()) }
        await fulfillment(of: [gate.entered], timeout: 2); repo.directoryError = denials[0]; await other.loadEmployeeDirectory()
        gate.resolve(WorkforceAccessFixture.outcome()); await task.value
        concealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertEqual(repo.calls.count, 3)
    }
    func testCancelledCommandCannotPublishOrStartPostflight() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); await read(m); let gate = WorkforceAccessGate<BusinessWorkforceCommandOutcome>()
        repo.commandHandler = { try await gate.value() }
        let task = Task { await m.send(.exception(WorkforceAccessFixture.exception()), identity: WorkforceAccessFixture.identity()) }
        await fulfillment(of: [gate.entered], timeout: 2); task.cancel()
        gate.resolve(WorkforceAccessFixture.outcome()); await task.value; concealed(m); XCTAssertEqual(repo.calls.count, 2)
    }
    func testAttendanceCorrectionConsumerUsesDenialGuard() async {
        let repo = WorkforceAccessRepository()
        let m = MyAttendanceViewModel(repository: repo, organizationId: "org", accessContext: context)
        await m.load(employeeId: "employee"); repo.commandError = denials[0]
        await m.submitCorrection(WorkforceAccessFixture.correction(), identity: WorkforceAccessFixture.identity())
        XCTAssertTrue(m.isAccessDenied); XCTAssertFalse(m.hasAuthorizedRead)
        XCTAssertEqual(m.state, .failed(BusinessReadAccessState.restrictedMessage))
    }
    func testLeaveRequestDecisionAndCancellationConsumersUseDenialGuard() async {
        for action in 0..<3 {
            let repo = WorkforceAccessRepository()
            let m = MyLeaveViewModel(repository: repo, organizationId: "org", accessContext: context)
            await m.load(employeeId: "employee"); repo.commandError = denials[0]
            switch action {
            case 0: await m.submit(WorkforceAccessFixture.request(), identity: WorkforceAccessFixture.identity())
            case 1: await m.decide(.init(leaveRequestId: "leave", decision: "approve", note: nil), identity: WorkforceAccessFixture.identity())
            default: await m.cancel(id: "leave", identity: WorkforceAccessFixture.identity())
            }
            XCTAssertTrue(m.isAccessDenied); XCTAssertNil(m.snapshot); XCTAssertNil(m.authorizationID)
        }
    }
    func testExceptionConsumerRequiresReadAfterDenial() async {
        let repo = WorkforceAccessRepository()
        let m = AttendanceExceptionViewModel(repository: repo, organizationId: "org", accessContext: context)
        await m.load(employeeId: "employee"); repo.commandError = denials[0]
        await m.decide(WorkforceAccessFixture.exception(), identity: WorkforceAccessFixture.identity())
        XCTAssertTrue(m.isAccessDenied); XCTAssertNil(m.snapshot)
        repo.commandError = nil; await m.load(employeeId: "employee"); XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testAPICommandTransportRetainsCanonicalRoutesIdentityAndBackendPayloads() async throws {
        let routes = ["attendance/corrections", "attendance/exceptions/decisions", "leave/requests", "leave/requests/decisions", "leave/requests/leave/cancellations"]
        for (command, route) in zip(WorkforceAccessFixture.commands(), routes) {
            var observed: [BusinessWorkforceTransportRequest] = []
            let row = WorkforceAccessFixture.snapshot()
            let repo = BusinessWorkforceAPIRepository { request in
                observed.append(request)
                if request.method == "GET" { return try JSONEncoder().encode(row) }
                return try JSONEncoder().encode(WorkforceAccessFixture.outcome())
            }
            let m = BusinessWorkforceSnapshotStore(repository: repo, organizationId: "org", accessContext: context)
            await read(m); await m.send(command, identity: WorkforceAccessFixture.identity())
            XCTAssertEqual(observed.map(\.method), ["GET", "POST", "GET"])
            let post = try XCTUnwrap(observed.first { $0.method == "POST" })
            XCTAssertEqual(post.path, "/business/runtime/workforce/" + route)
            XCTAssertEqual(post.headers, ["Idempotency-Key": "stable-key", "X-Request-ID": "request", "If-Match": "workforce-r7"])
            XCTAssertNotNil(post.body); XCTAssertTrue(m.hasAuthorizedRead)
        }
    }
    func testRefreshingImmediatelyConcealsOldSnapshotBeforeResponse() async {
        let repo = WorkforceAccessRepository(); let m = model(repo); await read(m)
        let gate = WorkforceAccessGate<BusinessWorkforceSnapshot>(); repo.readHandler = { _ in try await gate.value() }
        let task = Task { await self.read(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        XCTAssertNil(m.snapshot); XCTAssertNil(m.authorizationID); XCTAssertTrue(m.isLoading)
        gate.resolve(WorkforceAccessFixture.snapshot()); await task.value; XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testPendingReadDoesNotPermitConcurrentCommand() async {
        let repo = WorkforceAccessRepository(); let m = model(repo)
        let gate = WorkforceAccessGate<BusinessWorkforceSnapshot>(); repo.readHandler = { _ in try await gate.value() }
        let task = Task { await self.read(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        await m.send(.exception(WorkforceAccessFixture.exception()), identity: WorkforceAccessFixture.identity())
        XCTAssertEqual(repo.calls, ["read"]); gate.resolve(WorkforceAccessFixture.snapshot()); await task.value
    }
    func testLegacyDirectContractIsPermanentlyRetiredAfterExplicitConcealment() async {
        let repo = WorkforceAccessRepository(); let m = AttendanceExceptionViewModel(repository: repo)
        m.clearSensitiveProjections()
        await m.decide(WorkforceAccessFixture.exception(), identity: WorkforceAccessFixture.identity())
        XCTAssertTrue(repo.calls.isEmpty); XCTAssertNil(m.snapshot); XCTAssertFalse(m.hasAuthorizedRead)
    }
}

@MainActor
private enum WorkforceAccessFixture {
    static func identity() -> BusinessWorkforceCommandIdentity { .init(requestId: "request", idempotencyKey: "stable-key", expectedRevision: "workforce-r7") }
    static func correction() -> BusinessAttendanceCorrectionIntent {
        .init(attendanceId: "attendance", requestedClockedInAt: "2026-09-11T08:00:00Z", requestedClockedOutAt: nil, reason: "Reviewed")
    }
    static func exception() -> BusinessAttendanceExceptionDecisionIntent { .init(exceptionId: "exception", decision: "approve", note: nil) }
    static func request() -> BusinessLeaveRequestIntent {
        .init(leaveTypeId: "annual", startsOn: "2026-09-15", endsOn: "2026-09-15", requestedDurationHours: "8.000", reason: nil)
    }
    static func commands() -> [BusinessWorkforceCommand] {
        [.correction(correction()), .exception(exception()), .request(request()),
         .decision(.init(leaveRequestId: "leave", decision: "approve", note: nil)), .cancellation("leave")]
    }
    static func snapshot(employee: String = "employee", organization: String = "org", revision: String = "workforce-r7",
                         scheduleOwner: String? = nil, attendanceOwner: String? = nil, leaveOwner: String? = nil) -> BusinessWorkforceSnapshot {
        .init(identity: .init(id: employee, employeeId: employee, employmentId: "employment", userId: employee,
                  displayName: "Employee", organisationId: organization, revision: "identity-r1"),
              schedules: [.init(id: "schedule", employeeId: scheduleOwner ?? employee, startsAt: "2026-09-11T08:00:00Z",
                  endsAt: "2026-09-11T16:00:00Z", timeZoneIdentifier: "America/Guayaquil", localStartsOn: nil, localEndsOn: nil,
                  locationId: "branch", revision: "schedule-r1")],
              attendance: [.init(id: "attendance", employeeId: attendanceOwner ?? employee, scheduleId: "schedule",
                  clockedInAt: "2026-09-11T08:00:00Z", clockedOutAt: nil, workedDurationMinutes: "480.000",
                  sourceDurationMinutes: "510.000", effectiveDurationMinutes: "480.000", lifecycle: .clockedIn, revision: "attendance-r1")],
              exceptions: [.init(id: "exception", attendanceId: "attendance", kind: "late", reason: "Review",
                  evidenceReferences: [], lifecycle: .exceptionPending, resolutionNote: nil, revision: "exception-r1")],
              leaveBalances: [.init(leaveTypeId: "annual", entitledDurationHours: "160.000", usedDurationHours: "24.000",
                  committedDurationHours: "8.000", availableDurationHours: "128.000", revision: "balance-r1")],
              leaveRequests: [.init(id: "leave", employeeId: leaveOwner ?? employee, leaveTypeId: "annual",
                  startsOn: "2026-09-15", endsOn: "2026-09-15", requestedDurationHours: "8.000", lifecycle: .exceptionPending, revision: "leave-r1")],
              pendingDecisionCount: 2, revision: revision)
    }
    static func outcome(employee: String = "employee", organization: String = "org",
                        revision: String = "workforce-r7", commandId: String = "backend-command") -> BusinessWorkforceCommandOutcome {
        .init(snapshot: snapshot(employee: employee, organization: organization), commandId: commandId, replayed: false, revision: revision)
    }
    static func directory() -> [BusinessEmployeeDirectoryEntry] {
        [.init(id: "employee", displayName: "Employee", roleLabel: "Service", branchLabel: "Matriz", isActive: true, revision: "employee-r1")]
    }
}

@MainActor
private final class WorkforceAccessGate<Value> {
    let entered = XCTestExpectation(description: "workforce response held")
    private var continuation: CheckedContinuation<Value, Error>?
    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation = $0; entered.fulfill() }
    }
    func resolve(_ value: Value) {
        guard let continuation else { XCTFail("Expected a suspended workforce request"); return }
        self.continuation = nil; continuation.resume(returning: value)
    }
    func fail(_ error: Error) {
        guard let continuation else { XCTFail("Expected a suspended workforce request"); return }
        self.continuation = nil; continuation.resume(throwing: error)
    }
}

@MainActor
private final class WorkforceAccessRepository: BusinessWorkforceRepository {
    var row = WorkforceAccessFixture.snapshot()
    var directory = WorkforceAccessFixture.directory()
    var readError: Error?
    var directoryError: Error?
    var commandError: Error?
    var readHandler: ((String) async throws -> BusinessWorkforceSnapshot)?
    var directoryHandler: (() async throws -> [BusinessEmployeeDirectoryEntry])?
    var commandHandler: (() async throws -> BusinessWorkforceCommandOutcome)?
    var calls: [String] = []
    var employees: [String] = []
    var identities: [BusinessWorkforceCommandIdentity] = []
    func loadEmployeeDirectory() async throws -> [BusinessEmployeeDirectoryEntry] {
        calls.append("directory")
        if let directoryHandler { return try await directoryHandler() }
        if let directoryError { throw directoryError }
        return directory
    }
    func loadSnapshot(employeeId: String) async throws -> BusinessWorkforceSnapshot {
        calls.append("read"); employees.append(employeeId)
        if let readHandler { return try await readHandler(employeeId) }
        if let readError { throw readError }
        return row
    }
    func submitAttendanceCorrection(_ intent: BusinessAttendanceCorrectionIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        try await command("correction", identity)
    }
    func decideAttendanceException(_ intent: BusinessAttendanceExceptionDecisionIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        try await command("exception", identity)
    }
    func submitLeaveRequest(_ intent: BusinessLeaveRequestIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        try await command("request", identity)
    }
    func decideLeaveRequest(_ intent: BusinessLeaveDecisionIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        try await command("decision", identity)
    }
    func cancelLeaveRequest(id: String, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        try await command("cancellation", identity)
    }
    private func command(_ name: String, _ identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        calls.append(name); identities.append(identity)
        if let commandHandler { return try await commandHandler() }
        if let commandError { throw commandError }
        return .init(snapshot: row, commandId: "backend-command", replayed: false, revision: row.revision)
    }
}
