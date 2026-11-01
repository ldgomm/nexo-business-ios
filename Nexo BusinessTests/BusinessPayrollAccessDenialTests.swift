import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessPayrollAccessDenialTests: XCTestCase {
    private var context: BusinessPayrollReviewAccessContext {
        .init(activeCapabilities: ["payroll.sme_v1"], allowedPermissions: ["payroll.review", "payroll.payslip.read.self"], employeeId: "employee")
    }
    private var denials: [Error] {
        [APIError.missingAccessToken, APIError.server(statusCode: 401, code: nil, message: "Expired", requestId: nil),
         APIError.server(statusCode: 403, code: nil, message: "Denied", requestId: nil),
         BusinessPayrollReviewRepositoryFailure.denied, BusinessWorkforcePayrollTransportFailure.unauthenticated,
         BusinessWorkforcePayrollTransportFailure.denied, BusinessWorkforcePayrollTransportFailure.server(403)]
    }
    private func model(_ repo: PayrollAccessRepository, scope: BusinessWorkforceAccessScope? = nil,
                       access: BusinessPayrollReviewAccessContext? = nil) -> PayrollReviewViewModel {
        .init(repository: repo, accessContext: access ?? context, accessScope: scope)
    }
    private func concealed(_ model: PayrollReviewViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        if case .loaded = model.state { XCTFail("Payroll rows must be concealed", file: file, line: line) }
        if case .payslips = model.state { XCTFail("Personal rows must be concealed", file: file, line: line) }
    }
    private func own(_ model: PayrollReviewViewModel) async { await model.load(destination: .myPayslip) }

    func testAuthorizationFailuresIncludeRealTransportAndPayrollRepository() {
        for error in denials { XCTAssertTrue(PayrollReviewViewModel.isDenial(error)) }
        for error in [BusinessPayrollReviewRepositoryFailure.unavailable, .notFound] {
            XCTAssertFalse(PayrollReviewViewModel.isDenial(error))
        }
        XCTAssertFalse(PayrollReviewViewModel.isDenial(BusinessWorkforcePayrollTransportFailure.conflict))
        XCTAssertFalse(PayrollReviewViewModel.isDenial(CancellationError()))
    }
    func testReviewRequiresCapabilityAndPermissionBeforeCallingRepository() async {
        for access in [BusinessPayrollReviewAccessContext(activeCapabilities: [], allowedPermissions: ["*"], employeeId: "employee"),
                       .init(activeCapabilities: ["payroll.sme_v1"], allowedPermissions: [], employeeId: "employee")] {
            let repo = PayrollAccessRepository(); let m = model(repo, access: access)
            await m.load(); concealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertTrue(repo.calls.isEmpty)
        }
    }
    func testLegacyRepositoryReadKeepsExistingContractWithoutNativeContextGrant() async {
        let repo = PayrollAccessRepository(); let m = PayrollReviewViewModel(repository: repo)
        await m.load()
        XCTAssertEqual(m.state, .loaded(repo.runs))
        XCTAssertFalse(m.canPresent(destination: .payrollReview, context: context))
        await own(m); concealed(m); XCTAssertTrue(m.isAccessDenied)
    }
    func testReviewPreservesBackendAmountsRulesAndClosedStateExactly() async {
        let repo = PayrollAccessRepository(); let m = model(repo); await m.load()
        XCTAssertEqual(m.state, .loaded(repo.runs)); XCTAssertTrue(m.hasAuthorizedRead)
        XCTAssertTrue(m.canPresent(destination: .payrollReview, context: context))
        XCTAssertEqual(repo.runs[0].netAmount, "9600.000")
        XCTAssertEqual(repo.runs[0].accountingHandoff?.revision, "handoff-r4")
        XCTAssertFalse(BusinessPayrollReviewAccessPolicy.permitsProfessionalCompletion(repo.runs[0]))
        XCTAssertTrue(BusinessPayrollReviewAccessPolicy.isClosed(repo.runs[0]))
    }
    func testAuthorizedEmptyReviewIsDifferentFromMissingRead() async {
        let repo = PayrollAccessRepository(); repo.runs = []; let m = model(repo)
        XCTAssertFalse(m.hasAuthorizedRead); await m.load()
        XCTAssertEqual(m.state, .loaded([])); XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testRunAndNestedBindingsRejectDuplicateOrForeignReferences() async {
        let slip = PayrollAccessFixture.slip()
        for runs in [[PayrollAccessFixture.run(), PayrollAccessFixture.run()],
                     [PayrollAccessFixture.run(id: "")], [PayrollAccessFixture.run(id: "run?other")],
                     [PayrollAccessFixture.run(revision: "")], [PayrollAccessFixture.run(slips: [slip, slip])],
                     [PayrollAccessFixture.run(slips: [PayrollAccessFixture.slip(runId: "other")])],
                     [PayrollAccessFixture.run(slips: [PayrollAccessFixture.slip(starts: "2026-07-01")])],
                     [PayrollAccessFixture.run(slips: [PayrollAccessFixture.slip(currency: "EUR")])],
                     [PayrollAccessFixture.run(slips: [PayrollAccessFixture.slip(employee: "")])]] {
            let repo = PayrollAccessRepository(); repo.runs = runs; let m = model(repo)
            await m.load(); concealed(m); XCTAssertFalse(m.accessScope.isDenied)
        }
    }
    func testReviewReadCannotBePresentedAsAnOwnPayslipRead() async {
        let repo = PayrollAccessRepository(); let m = model(repo); await m.load()
        XCTAssertFalse(m.canPresent(destination: .myPayslip, context: context))
    }
    func testOwnPayslipRequiresNonemptyEmployeeAndSelfPermission() async {
        for access in [BusinessPayrollReviewAccessContext(activeCapabilities: ["payroll.sme_v1"], allowedPermissions: ["*"], employeeId: nil),
                       .init(activeCapabilities: ["payroll.sme_v1"], allowedPermissions: ["*"], employeeId: " "),
                       .init(activeCapabilities: ["payroll.sme_v1"], allowedPermissions: ["payroll.review"], employeeId: "employee")] {
            let repo = PayrollAccessRepository(); let m = model(repo, access: access); await own(m)
            concealed(m); XCTAssertTrue(repo.calls.isEmpty)
        }
    }
    func testSelfReadPermissionDoesNotPromoteAccessToAggregateDiscovery() async {
        let access = BusinessPayrollReviewAccessContext(activeCapabilities: ["payroll.sme_v1"],
            allowedPermissions: ["payroll.payslip.read.self"], employeeId: "employee")
        let repo = PayrollAccessRepository(); let m = model(repo, access: access); await own(m)
        concealed(m); XCTAssertTrue(repo.calls.isEmpty); XCTAssertFalse(m.accessScope.isDenied)
        if case .failed = m.state {} else { XCTFail("Unavailable discovery must not appear as an authorized empty result") }
    }
    func testOwnPayslipPublishesOnlyFreshOwnedRowsAndNeverAggregateSnapshot() async {
        let repo = PayrollAccessRepository()
        repo.runs = [PayrollAccessFixture.run(slips: [PayrollAccessFixture.slip(), PayrollAccessFixture.slip(id: "foreign", employee: "other")])]
        let fresh = PayrollAccessFixture.slip(net: "970.123", revision: "new-r9")
        repo.slipHandler = { _ in fresh }
        let m = model(repo); await own(m)
        XCTAssertEqual(m.state, .payslips([fresh])); XCTAssertEqual(repo.calls, ["list", "slip:slip"])
        XCTAssertTrue(m.canPresent(destination: .myPayslip, context: context))
        XCTAssertFalse(m.canPresent(destination: .payrollReview, context: context))
    }
    func testEmbeddedPayslipCannotReplaceItsOwnRead() async {
        let repo = PayrollAccessRepository(); let gate = PayrollAccessGate<BusinessPayslipProjection>()
        repo.slipHandler = { _ in try await gate.value() }; let m = model(repo)
        let task = Task { await self.own(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        concealed(m); XCTAssertEqual(m.state, .loading)
        gate.resolve(PayrollAccessFixture.slip()); await task.value
        XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testOneDeniedOwnReadConcealsEveryPartialResultAndSharedReview() async {
        for error in denials {
            let repo = PayrollAccessRepository(); let scope = BusinessWorkforceAccessScope()
            repo.runs = [PayrollAccessFixture.run(slips: [PayrollAccessFixture.slip(), PayrollAccessFixture.slip(id: "second")])]
            repo.slipHandler = { id in if id == "second" { throw error }; return PayrollAccessFixture.slip() }
            let review = model(repo, scope: scope); let slips = model(repo, scope: scope)
            await review.load(); await own(slips)
            concealed(review); concealed(slips); XCTAssertTrue(scope.isDenied)
            XCTAssertEqual(repo.calls, ["list", "list", "slip:slip", "slip:second"])
        }
    }
    func testOwnReadRequiresExactIdOwnerRunPeriodCurrencyAndRevision() async {
        for value in [PayrollAccessFixture.slip(id: "wrong"), PayrollAccessFixture.slip(employee: "other"),
                      PayrollAccessFixture.slip(runId: "other"), PayrollAccessFixture.slip(starts: "2026-07-01"),
                      PayrollAccessFixture.slip(ends: "2026-09-30"), PayrollAccessFixture.slip(currency: "EUR"),
                      PayrollAccessFixture.slip(revision: "")] {
            let repo = PayrollAccessRepository(); repo.slipHandler = { _ in value }
            let m = model(repo); await own(m); concealed(m)
        }
    }
    func testUnsafeEmbeddedReferenceCannotDispatchPayslipRequest() async {
        for id in ["", "../slip", "slip/other", "slip%2Fother", "slip#other", "slip\\other", "slip with space"] {
            let repo = PayrollAccessRepository(); repo.runs = [PayrollAccessFixture.run(slips: [PayrollAccessFixture.slip(id: id)])]
            let m = model(repo); await own(m); concealed(m); XCTAssertEqual(repo.calls, ["list"])
        }
    }
    func testAuthorizedReviewWithNoOwnPayslipsProducesAnAuthorizedEmptyPersonalRead() async {
        let repo = PayrollAccessRepository(); repo.runs = [PayrollAccessFixture.run(slips: [PayrollAccessFixture.slip(employee: "other")])]
        let m = model(repo); await own(m)
        XCTAssertEqual(m.state, .payslips([])); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertEqual(repo.calls, ["list"])
    }
    func testListDenialConcealsReviewAndPersonalConsumersTogether() async {
        for error in denials {
            let repo = PayrollAccessRepository(); let scope = BusinessWorkforceAccessScope()
            let one = model(repo, scope: scope); let two = model(repo, scope: scope)
            await one.load(); await own(two); repo.listError = error; await one.load()
            concealed(one); concealed(two); XCTAssertTrue(scope.isDenied)
        }
    }
    func testPayrollDenialAlsoConcealsTheSharedWorkforceDirectory() async {
        let scope = BusinessWorkforceAccessScope()
        let workforce = MyAttendanceViewModel(repository: PayrollSiblingWorkforceRepository(), accessScope: scope)
        await workforce.loadEmployeeDirectory(); XCTAssertTrue(workforce.hasDirectoryRead)
        let repo = PayrollAccessRepository(); repo.listError = BusinessPayrollReviewRepositoryFailure.denied
        await model(repo, scope: scope).load()
        XCTAssertFalse(workforce.hasDirectoryRead); XCTAssertTrue(workforce.employeeDirectory.isEmpty)
    }
    func testWorkforceDenialAlsoConcealsSharedPayroll() async {
        let scope = BusinessWorkforceAccessScope(); let repo = PayrollAccessRepository(); let m = model(repo, scope: scope)
        await m.load(); let sibling = PayrollSiblingWorkforceRepository(); sibling.directoryDenied = true
        let workforce = MyAttendanceViewModel(repository: sibling, accessScope: scope)
        await workforce.loadEmployeeDirectory(); concealed(m); XCTAssertTrue(m.isAccessDenied)
    }
    func testAnotherConsumerRecoveryCannotRevivePreviousPayrollRows() async {
        let repo = PayrollAccessRepository(); let scope = BusinessWorkforceAccessScope()
        let one = model(repo, scope: scope); let two = model(repo, scope: scope)
        await one.load(); scope.deny(); await own(two)
        XCTAssertFalse(scope.isDenied); concealed(one); XCTAssertTrue(two.hasAuthorizedRead)
        await one.load(); XCTAssertTrue(one.hasAuthorizedRead)
    }
    func testOwnRecoveryWaitsForTheAuthorizedPayslipRead() async {
        let repo = PayrollAccessRepository(); let m = model(repo); await own(m); m.accessScope.deny()
        let gate = PayrollAccessGate<BusinessPayslipProjection>(); repo.slipHandler = { _ in try await gate.value() }
        let task = Task { await self.own(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        concealed(m); XCTAssertTrue(m.accessScope.isDenied)
        gate.resolve(PayrollAccessFixture.slip()); await task.value
        XCTAssertTrue(m.hasAuthorizedRead); XCTAssertFalse(m.isAccessDenied)
    }
    func testUnavailableOrMismatchedReadCannotRecoverDenial() async {
        let repo = PayrollAccessRepository(); let m = model(repo); m.accessScope.deny()
        repo.listError = BusinessPayrollReviewRepositoryFailure.unavailable; await m.load(); concealed(m)
        XCTAssertTrue(m.isAccessDenied); repo.listError = nil
        repo.slipHandler = { _ in PayrollAccessFixture.slip(employee: "other") }; await own(m)
        concealed(m); XCTAssertTrue(m.isAccessDenied)
        repo.slipHandler = nil; await own(m); XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testRefreshConcealsOldAmountsBeforeResponse() async {
        let repo = PayrollAccessRepository(); let m = model(repo); await m.load()
        let gate = PayrollAccessGate<[BusinessPayrollReviewSnapshot]>(); repo.listHandler = { try await gate.value() }
        let task = Task { await m.load() }; await fulfillment(of: [gate.entered], timeout: 2)
        concealed(m); XCTAssertEqual(m.state, .loading)
        gate.resolve([]); await task.value; XCTAssertEqual(m.state, .loaded([]))
    }
    func testClosingSurfaceDiscardsLateListRead() async {
        let repo = PayrollAccessRepository(); let m = model(repo)
        let gate = PayrollAccessGate<[BusinessPayrollReviewSnapshot]>(); repo.listHandler = { try await gate.value() }
        let task = Task { await m.load() }; await fulfillment(of: [gate.entered], timeout: 2)
        m.clearSensitiveProjections(); gate.resolve(repo.runs); await task.value
        concealed(m); XCTAssertEqual(m.state, .idle)
    }
    func testClosingDuringOwnReadDiscardsResponseAndStopsRemainingReads() async {
        let repo = PayrollAccessRepository(); repo.runs = [PayrollAccessFixture.run(slips: [PayrollAccessFixture.slip(), PayrollAccessFixture.slip(id: "second")])]
        let gate = PayrollAccessGate<BusinessPayslipProjection>(); repo.slipHandler = { _ in try await gate.value() }
        let m = model(repo); let task = Task { await self.own(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        m.clearSensitiveProjections(); gate.resolve(PayrollAccessFixture.slip()); await task.value
        concealed(m); XCTAssertEqual(repo.calls, ["list", "slip:slip"])
    }
    func testOldListDenialCannotInvalidateReplacementRead() async {
        let repo = PayrollAccessRepository(); let m = model(repo)
        let gate = PayrollAccessGate<[BusinessPayrollReviewSnapshot]>(); repo.listHandler = { try await gate.value() }
        let task = Task { await m.load() }; await fulfillment(of: [gate.entered], timeout: 2)
        repo.listHandler = nil; await m.load(); gate.fail(denials[0]); await task.value
        XCTAssertEqual(m.state, .loaded(repo.runs)); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertFalse(m.isAccessDenied)
    }
    func testOldListSuccessCannotReplaceNewAuthorizedEmptyRead() async {
        let repo = PayrollAccessRepository(); let m = model(repo)
        let gate = PayrollAccessGate<[BusinessPayrollReviewSnapshot]>(); repo.listHandler = { try await gate.value() }
        let task = Task { await m.load() }; await fulfillment(of: [gate.entered], timeout: 2)
        repo.listHandler = nil; repo.runs = []; await m.load()
        gate.resolve([PayrollAccessFixture.run()]); await task.value
        XCTAssertEqual(m.state, .loaded([])); XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testReadStartedBeforeSharedDenialCannotRecoverWithLateSuccess() async {
        let repo = PayrollAccessRepository(); let m = model(repo)
        let gate = PayrollAccessGate<[BusinessPayrollReviewSnapshot]>(); repo.listHandler = { try await gate.value() }
        let task = Task { await m.load() }; await fulfillment(of: [gate.entered], timeout: 2)
        m.accessScope.deny(); gate.resolve(repo.runs); await task.value
        concealed(m); XCTAssertTrue(m.isAccessDenied)
    }
    func testSharedDenialWhileOwnReadWaitsCannotPublishOrContinue() async {
        let repo = PayrollAccessRepository(); repo.runs = [PayrollAccessFixture.run(slips: [PayrollAccessFixture.slip(), PayrollAccessFixture.slip(id: "second")])]
        let gate = PayrollAccessGate<BusinessPayslipProjection>(); repo.slipHandler = { _ in try await gate.value() }
        let m = model(repo); let task = Task { await self.own(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        m.accessScope.deny(); gate.resolve(PayrollAccessFixture.slip()); await task.value
        concealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertEqual(repo.calls, ["list", "slip:slip"])
    }
    func testCancelledTaskCannotPublishEvenWhenTransportReturnsSuccess() async {
        let repo = PayrollAccessRepository(); let m = model(repo)
        let gate = PayrollAccessGate<[BusinessPayrollReviewSnapshot]>(); repo.listHandler = { try await gate.value() }
        let task = Task { await m.load() }; await fulfillment(of: [gate.entered], timeout: 2)
        task.cancel(); gate.resolve(repo.runs); await task.value
        concealed(m); XCTAssertEqual(m.state, .idle); XCTAssertFalse(m.isAccessDenied)
    }
    func testCancellationErrorDoesNotBecomeAuthorizationDenialOrRawError() async {
        let repo = PayrollAccessRepository(); let m = model(repo); await m.load()
        repo.listError = CancellationError(); await m.load()
        concealed(m); XCTAssertEqual(m.state, .idle); XCTAssertFalse(m.isAccessDenied)
    }
    func testSwitchingDestinationRejectsLatePersonalDenial() async {
        let repo = PayrollAccessRepository(); let m = model(repo)
        let gate = PayrollAccessGate<BusinessPayslipProjection>(); repo.slipHandler = { _ in try await gate.value() }
        let task = Task { await self.own(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        await m.load(); gate.fail(denials[0]); await task.value
        XCTAssertEqual(m.state, .loaded(repo.runs)); XCTAssertTrue(m.canPresent(destination: .payrollReview, context: context))
    }
    func testChangedPresentationContextInvalidatesPendingResponseAndCannotReadOldScope() async {
        let repo = PayrollAccessRepository(); let m = model(repo)
        let gate = PayrollAccessGate<[BusinessPayrollReviewSnapshot]>(); repo.listHandler = { try await gate.value() }
        let task = Task { await m.load() }; await fulfillment(of: [gate.entered], timeout: 2)
        let other = BusinessPayrollReviewAccessContext(activeCapabilities: context.activeCapabilities,
            allowedPermissions: context.allowedPermissions, employeeId: "other")
        await m.load(destination: .payrollReview, context: other)
        gate.resolve(repo.runs); await task.value; concealed(m); XCTAssertEqual(repo.calls, ["list"])
    }
    func testPresentationRequiresExactCapabilitiesPermissionsAndEmployee() async {
        let repo = PayrollAccessRepository(); let m = model(repo); await m.load()
        for changed in [BusinessPayrollReviewAccessContext(activeCapabilities: [], allowedPermissions: context.allowedPermissions, employeeId: "employee"),
                        .init(activeCapabilities: context.activeCapabilities, allowedPermissions: [], employeeId: "employee"),
                        .init(activeCapabilities: context.activeCapabilities, allowedPermissions: context.allowedPermissions, employeeId: "other")] {
            XCTAssertFalse(m.canPresent(destination: .payrollReview, context: changed))
        }
    }
    func testNonAuthorizationFailureRemovesRowsWithoutExposingItsPayload() async {
        let repo = PayrollAccessRepository(); let m = model(repo); await own(m)
        repo.listError = NSError(domain: "PRIVATE_PAYROLL_PAYLOAD", code: 500, userInfo: [NSLocalizedDescriptionKey: "PRIVATE_PAYROLL_PAYLOAD"])
        await own(m); concealed(m); XCTAssertFalse(m.isAccessDenied)
        if case .failed(let message) = m.state { XCTAssertFalse(message.contains("PRIVATE_PAYROLL_PAYLOAD")) }
        else { XCTFail("Expected safe failure presentation") }
    }
    func testRepositoryRetainsThreeCanonicalReadOnlyRoutesAndBackendPayloads() async throws {
        var requests: [BusinessPayrollReviewTransportRequest] = []
        let run = PayrollAccessFixture.run(); let slip = PayrollAccessFixture.slip()
        let listData = try JSONEncoder().encode([run]); let runData = try JSONEncoder().encode(run); let slipData = try JSONEncoder().encode(slip)
        let repository = BusinessPayrollReviewAPIRepository { request in
            requests.append(request)
            if request.path.hasSuffix("/payslips/slip") { return slipData }
            if request.path.hasSuffix("/runs/run") { return runData }
            return listData
        }
        let runs = try await repository.loadPayrollRuns(); let single = try await repository.loadPayrollRun(id: "run")
        let detail = try await repository.loadPayslip(id: "slip")
        XCTAssertEqual(runs, [run]); XCTAssertEqual(single, run); XCTAssertEqual(detail, slip)
        XCTAssertEqual(requests.map(\.method), ["GET", "GET", "GET"])
        XCTAssertEqual(requests.map(\.path), ["/business/runtime/payroll-review/runs", "/business/runtime/payroll-review/runs/run", "/business/runtime/payroll-review/payslips/slip"])
        XCTAssertTrue(requests.allSatisfy { $0.headers.isEmpty })
    }
}

@MainActor
private enum PayrollAccessFixture {
    static func slip(id: String = "slip", employee: String = "employee", runId: String = "run",
                     starts: String = "2026-08-01", ends: String = "2026-08-31", currency: String = "USD",
                     net: String = "960.123", revision: String = "slip-r4") -> BusinessPayslipProjection {
        .init(id: id, employeeId: employee, payrollRunId: runId, periodStartsOn: starts, periodEndsOn: ends,
            earnings: [.init(id: "earning", code: "salary", label: "Salary", quantity: "8.000", rate: "150.000", amount: "1200.123", currencyCode: currency)],
            deductions: [.init(id: "deduction", code: "tax", label: "Tax", quantity: nil, rate: nil, amount: "240.000", currencyCode: currency)],
            grossAmount: "1200.123", netAmount: net, currencyCode: currency, lifecycle: .posted,
            document: .init(version: "4", checksum: "document-checksum", secureDeliveryState: "ready", expiresAt: nil), revision: revision)
    }
    static func run(id: String = "run", slips: [BusinessPayslipProjection]? = nil, revision: String = "run-r9") -> BusinessPayrollReviewSnapshot {
        .init(payrollRunId: id, periodStartsOn: "2026-08-01", periodEndsOn: "2026-08-31", lifecycle: .posted,
            employeeCount: 10, grossAmount: "12000.000", deductionAmount: "2400.000", netAmount: "9600.000", employerCostAmount: "13800.000", currencyCode: "USD",
            rulePack: .init(id: "rules", countryCode: "EC", version: "2026.08", effectiveOn: "2026-08-01", professionalReviewStatus: "pending", checksum: "rules-checksum"),
            payslips: slips ?? [slip()], obligations: [.init(id: "obligation", authorityCode: "authority", amount: "12.123", dueOn: "2026-09-15", currencyCode: "USD", status: "pending", paymentId: nil, cashSessionId: nil, payableAllocationId: nil)],
            accountingHandoff: .init(journalReference: "journal", postedAt: nil, status: "pending", sourceFactReferences: ["source"], costAllocationReferences: ["cost"], revision: "handoff-r4"),
            professionalReview: .init(required: true, completed: false, reviewerReference: nil, evidenceReference: nil), revision: revision)
    }
}

@MainActor
private final class PayrollAccessGate<Value> {
    let entered = XCTestExpectation(description: "payroll response held")
    private var continuation: CheckedContinuation<Value, Error>?
    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation = $0; entered.fulfill() }
    }
    func resolve(_ value: Value) {
        guard let continuation else { XCTFail("Expected a suspended payroll request"); return }
        self.continuation = nil; continuation.resume(returning: value)
    }
    func fail(_ error: Error) {
        guard let continuation else { XCTFail("Expected a suspended payroll request"); return }
        self.continuation = nil; continuation.resume(throwing: error)
    }
}

@MainActor
private final class PayrollAccessRepository: BusinessPayrollReviewRepository {
    var runs = [PayrollAccessFixture.run()]
    var calls: [String] = []
    var listError: Error?
    var listHandler: (() async throws -> [BusinessPayrollReviewSnapshot])?
    var slipHandler: ((String) async throws -> BusinessPayslipProjection)?
    func loadPayrollRuns() async throws -> [BusinessPayrollReviewSnapshot] {
        calls.append("list")
        if let listHandler { return try await listHandler() }
        if let listError { throw listError }
        return runs
    }
    func loadPayrollRun(id: String) async throws -> BusinessPayrollReviewSnapshot {
        calls.append("run:" + id)
        guard let run = runs.first(where: { $0.payrollRunId == id }) else { throw BusinessPayrollReviewRepositoryFailure.notFound }
        return run
    }
    func loadPayslip(id: String) async throws -> BusinessPayslipProjection {
        calls.append("slip:" + id)
        if let slipHandler { return try await slipHandler(id) }
        guard let slip = runs.flatMap(\.payslips).first(where: { $0.id == id }) else { throw BusinessPayrollReviewRepositoryFailure.notFound }
        return slip
    }
}

@MainActor
private final class PayrollSiblingWorkforceRepository: BusinessWorkforceRepository {
    var directoryDenied = false
    func loadEmployeeDirectory() async throws -> [BusinessEmployeeDirectoryEntry] {
        if directoryDenied { throw BusinessWorkforceRepositoryFailure.denied }
        return [.init(id: "employee", displayName: "Employee", roleLabel: "Operador", branchLabel: nil, isActive: true, revision: "r1")]
    }
    func loadSnapshot(employeeId: String) async throws -> BusinessWorkforceSnapshot { throw BusinessWorkforceRepositoryFailure.unavailable }
    func submitAttendanceCorrection(_ intent: BusinessAttendanceCorrectionIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome { throw BusinessWorkforceRepositoryFailure.unavailable }
    func decideAttendanceException(_ intent: BusinessAttendanceExceptionDecisionIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome { throw BusinessWorkforceRepositoryFailure.unavailable }
    func submitLeaveRequest(_ intent: BusinessLeaveRequestIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome { throw BusinessWorkforceRepositoryFailure.unavailable }
    func decideLeaveRequest(_ intent: BusinessLeaveDecisionIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome { throw BusinessWorkforceRepositoryFailure.unavailable }
    func cancelLeaveRequest(id: String, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome { throw BusinessWorkforceRepositoryFailure.unavailable }
}
