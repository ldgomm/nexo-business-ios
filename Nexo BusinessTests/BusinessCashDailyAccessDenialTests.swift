import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessCashDailyAccessDenialTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let unauthorized = APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)
    private let offline = APIError.transport("Offline")

    private func cash(_ repo: ClosingAccessCash, initial: Bool = true, permissions: Set<String> = ["*"], capabilities: CashCapabilities? = nil, onDenied: @escaping (APIError) -> Void = { _ in }) -> CashDashboardViewModel {
        CashDashboardViewModel(organizationId: "org_test", branchId: "branch_test", permissions: permissions, cashCapabilities: capabilities, initialSession: initial ? ClosingAccessFixture.session() : nil, cashRepository: repo, onAccessDenied: onDenied)
    }

    private func daily(_ probes: ClosingAccessProbes, permissions: Set<String> = ["*"], history: Bool = true) -> DailyClosureViewModel {
        DailyClosureViewModel(organizationId: "org_test", branchId: "branch_test", revisions: ClosingAccessFixture.revisions, effectivePermissions: permissions, pendingRepository: probes.pending, dailyReportRepository: probes.reports, cashRepository: probes.cash, historyRepository: history ? probes.history : nil, businessDate: ClosingAccessFixture.day)
    }

    private func assertCashConcealed(_ value: CashDashboardViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(value.isAccessDenied, file: file, line: line)
        XCTAssertNil(value.currentSession, file: file, line: line)
        XCTAssertNil(value.lastMovement, file: file, line: line)
        XCTAssertNil(value.currentExpectedAmount, file: file, line: line)
        XCTAssertEqual(value.currentExpectedDisplay, "Acceso restringido", file: file, line: line)
        XCTAssertEqual(value.openingAmount, "", file: file, line: line)
        XCTAssertEqual(value.openingNote, "", file: file, line: line)
        XCTAssertEqual(value.countedAmount, "", file: file, line: line)
        XCTAssertEqual(value.closingNote, "", file: file, line: line)
        XCTAssertEqual(value.movementAmount, "", file: file, line: line)
        XCTAssertEqual(value.movementNote, "", file: file, line: line)
        XCTAssertFalse(value.showsMovementConfirmation, file: file, line: line)
        XCTAssertFalse(value.showsCloseConfirmation, file: file, line: line)
        XCTAssertFalse(value.canOpen, file: file, line: line)
        XCTAssertFalse(value.canClose, file: file, line: line)
        XCTAssertFalse(value.canRegisterMovement, file: file, line: line)
        XCTAssertFalse(value.shouldShowOpenSection, file: file, line: line)
        XCTAssertFalse(value.shouldShowCloseSection, file: file, line: line)
        XCTAssertNil(value.successMessage, file: file, line: line)
    }

    private func assertDailyConcealed(_ value: DailyClosureViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(value.isAccessDenied, file: file, line: line)
        XCTAssertNil(value.report, file: file, line: line)
        XCTAssertNil(value.currentCashSession, file: file, line: line)
        XCTAssertTrue(value.todaySales.isEmpty, file: file, line: line)
        XCTAssertTrue(value.pendingSales.isEmpty, file: file, line: line)
        XCTAssertTrue(value.pendingReceivables.isEmpty, file: file, line: line)
        XCTAssertTrue(value.pendingDocuments.isEmpty, file: file, line: line)
        XCTAssertNil(value.infoMessage, file: file, line: line)
        XCTAssertFalse(value.hasCompleteSnapshot, file: file, line: line)
        XCTAssertFalse(value.canAccessCash, file: file, line: line)
        XCTAssertFalse(value.canOpenCash, file: file, line: line)
        XCTAssertFalse(value.canCloseCash, file: file, line: line)
    }

    func testCashReadDenialsClearSessionMovementAmountsNotesAndConfirmations() async {
        for error in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = ClosingAccessCash()
            let value = cash(repo)
            value.movementAmount = "2.00"
            await value.registerMovement()
            XCTAssertNotNil(value.lastMovement)
            value.openingNote = "Opening note"
            value.closingNote = "Closing note"
            value.movementAmount = "3.00"
            value.movementNote = "Movement note"
            value.prepareMovementConfirmation()
            value.prepareCloseConfirmation()
            repo.readFailure = error
            await value.load()
            assertCashConcealed(value)
            XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
            XCTAssertFalse(value.isLoading)
        }
    }

    func testCashForbiddenPermissionMessageCannotOfferOpeningFallback() async {
        let repo = ClosingAccessCash()
        let value = cash(repo, initial: false)
        repo.readFailure = APIError.server(statusCode: 403, code: nil, message: "Missing required permission: cash.session.view_current.", requestId: nil)
        await value.load()
        assertCashConcealed(value)
        XCTAssertEqual(value.state, .failed(BusinessReadAccessState.restrictedMessage))
    }

    func testCashOpenDenialsConcealOpeningInputs() async {
        for error in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = ClosingAccessCash()
            let value = cash(repo, initial: false)
            value.openingAmount = "20.00"
            value.openingNote = "Previous note"
            repo.openFailure = error
            await value.openCash()
            assertCashConcealed(value)
            XCTAssertEqual(repo.openCalls, 1)
            XCTAssertFalse(value.isMutating)
        }
    }

    func testCashMovementDenialsConcealSessionAndDraft() async {
        for error in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = ClosingAccessCash()
            let value = cash(repo)
            value.movementAmount = "3.00"
            value.movementNote = "Previous note"
            repo.movementFailure = error
            await value.registerMovement()
            assertCashConcealed(value)
            XCTAssertEqual(repo.movementCalls, 1)
        }
    }

    func testCashCloseDenialsConcealCountAndConfirmation() async {
        for error in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = ClosingAccessCash()
            let value = cash(repo)
            value.countedAmount = "23.00"
            value.prepareCloseConfirmation()
            repo.closeFailure = error
            await value.closeCash()
            assertCashConcealed(value)
            XCTAssertEqual(repo.closeCalls, 1)
        }
    }

    func testCashReadTransportFailurePreservesVisibleSession() async {
        let repo = ClosingAccessCash()
        let value = cash(repo)
        repo.readFailure = offline
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.currentSession?.id, "cash_test")
        XCTAssertEqual(value.state, .loaded(ClosingAccessFixture.session()))
        XCTAssertNotNil(value.errorMessage)
    }

    func testCashCommandTransportFailuresPreserveDrafts() async {
        let repo = ClosingAccessCash()
        let value = cash(repo)
        value.movementAmount = "3.00"
        value.movementNote = "Note"
        repo.movementFailure = offline
        await value.registerMovement()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.movementAmount, "3.00")
        XCTAssertEqual(value.movementNote, "Note")
        repo.closeFailure = offline
        value.countedAmount = "24.00"
        await value.closeCash()
        XCTAssertEqual(value.currentSession?.id, "cash_test")
        XCTAssertEqual(value.countedAmount, "24.00")
        XCTAssertFalse(value.isAccessDenied)
        let opening = cash(repo, initial: false)
        opening.openingAmount = "11.00"
        repo.openFailure = offline
        await opening.openCash()
        XCTAssertEqual(opening.openingAmount, "11.00")
        XCTAssertFalse(opening.isAccessDenied)
    }

    func testDeniedCashCannotPrepareOrSubmitCommands() async {
        let repo = ClosingAccessCash()
        let value = cash(repo)
        value.recordAccessFailure(forbidden)
        value.prepareMovementConfirmation()
        value.prepareCloseConfirmation()
        value.useExpectedAmountForClosing()
        await value.openCash()
        await value.registerMovement()
        await value.closeCash()
        assertCashConcealed(value)
        XCTAssertEqual([repo.openCalls, repo.movementCalls, repo.closeCalls], [0, 0, 0])
        XCTAssertEqual(value.closeConfirmationMessage, BusinessReadAccessState.restrictedMessage)
        XCTAssertEqual(value.movementConfirmationMessage, BusinessReadAccessState.restrictedMessage)
    }

    func testCashFreshReadRecoversUsingOnlyFreshSession() async {
        let repo = ClosingAccessCash()
        let value = cash(repo)
        value.recordAccessFailure(forbidden)
        repo.session = ClosingAccessFixture.session(id: "fresh_cash", expected: "42.00")
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.currentSession?.id, "fresh_cash")
        XCTAssertEqual(value.countedAmount, "42.00")
        XCTAssertNil(value.lastMovement)
        XCTAssertNil(value.successMessage)
        XCTAssertNil(value.errorMessage)
        XCTAssertTrue(value.canClose)
    }

    func testCashAuthorizedEmptyReadCanRecoverWithoutInventingSession() async {
        let repo = ClosingAccessCash()
        let value = cash(repo)
        value.recordAccessFailure(forbidden)
        repo.session = nil
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNil(value.currentSession)
        XCTAssertEqual(value.state, .loaded(nil))
        XCTAssertTrue(value.canOpen)
        XCTAssertFalse(value.canClose)
        XCTAssertEqual(value.openingAmount, "")
    }

    func testCashFailedRecoveryKeepsRestrictionEvenWithOpenCapability() async {
        for error in [offline, APIError.server(statusCode: 422, code: nil, message: "Missing required permission: cash.session.view_current.", requestId: nil)] {
            let repo = ClosingAccessCash()
            let value = cash(repo)
            value.recordAccessFailure(forbidden)
            repo.readFailure = error
            await value.load()
            assertCashConcealed(value)
        }
    }

    func testOpenOnlyCapabilityCannotLiftPriorDenialWithoutARead() async {
        let repo = ClosingAccessCash()
        let value = cash(repo, initial: false, permissions: ["cash.session.open"])
        await value.load()
        XCTAssertTrue(value.shouldShowOpenSection)
        value.recordAccessFailure(forbidden)
        await value.load()
        assertCashConcealed(value)
        XCTAssertEqual(repo.readCalls, 0)
    }

    func testCashCapabilitiesCannotBypassAnObservedDenial() async {
        let repo = ClosingAccessCash()
        let value = cash(repo, permissions: [], capabilities: CashCapabilities(canViewCurrent: true, canOpen: true, canClose: true, canRegisterInflow: true, canRegisterOutflow: true, canAdjust: true))
        XCTAssertTrue(value.canClose)
        value.recordAccessFailure(forbidden)
        assertCashConcealed(value)
        value.movementType = .outflow
        XCTAssertFalse(value.canRegisterMovement)
        value.movementType = .adjustment
        XCTAssertFalse(value.canRegisterMovement)
    }

    func testLateCashReadCannotUndoAnObservedDenial() async {
        let repo = ClosingAccessCash()
        let value = cash(repo)
        let held = ClosingAccessHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        held.resolve(CashCurrentSessionResponse(session: ClosingAccessFixture.session()))
        await task.value
        assertCashConcealed(value)
        XCTAssertFalse(value.isLoading)
    }

    func testLateOpeningResponseCannotReplaceRecoveredSession() async {
        let repo = ClosingAccessCash()
        let value = cash(repo, initial: false)
        let held = ClosingAccessHeld<CashSessionResponse>()
        repo.openHandler = { try await held.value() }
        let task = Task { await value.openCash() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        repo.session = ClosingAccessFixture.session(id: "fresh_cash")
        await value.load()
        held.resolve(CashSessionResponse(session: ClosingAccessFixture.session()))
        await task.value
        XCTAssertEqual(value.currentSession?.id, "fresh_cash")
        XCTAssertNil(value.successMessage)
        XCTAssertFalse(value.isMutating)
        XCTAssertEqual(repo.openCalls, 1)
    }

    func testLateMovementResponseCannotRestoreMovementAfterRecovery() async {
        let repo = ClosingAccessCash()
        let value = cash(repo)
        value.movementAmount = "2.00"
        let held = ClosingAccessHeld<CashMovementResponse>()
        repo.movementHandler = { try await held.value() }
        let task = Task { await value.registerMovement() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        repo.session = ClosingAccessFixture.session(id: "fresh_cash")
        await value.load()
        held.resolve(CashMovementResponse(movement: ClosingAccessFixture.movement, session: ClosingAccessFixture.session()))
        await task.value
        XCTAssertEqual(value.currentSession?.id, "fresh_cash")
        XCTAssertNil(value.lastMovement)
        XCTAssertNil(value.successMessage)
        XCTAssertEqual(value.movementAmount, "")
    }

    func testLateCloseResponseCannotCloseRecoveredSession() async {
        let repo = ClosingAccessCash()
        let value = cash(repo)
        let held = ClosingAccessHeld<CashSessionResponse>()
        repo.closeHandler = { try await held.value() }
        let task = Task { await value.closeCash() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        repo.session = ClosingAccessFixture.session(id: "fresh_cash")
        await value.load()
        held.resolve(CashSessionResponse(session: ClosingAccessFixture.session(status: "closed")))
        await task.value
        XCTAssertEqual(value.currentSession?.id, "fresh_cash")
        XCTAssertTrue(value.isOpen)
        XCTAssertNil(value.successMessage)
    }

    func testLateCashCommandDenialDoesNotInvalidateRecoveredGeneration() async {
        let repo = ClosingAccessCash()
        let value = cash(repo)
        let held = ClosingAccessHeld<CashSessionResponse>()
        repo.closeHandler = { try await held.value() }
        let task = Task { await value.closeCash() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        await value.load()
        let generation = value.accessGeneration
        held.fail(forbidden)
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.accessGeneration, generation)
        XCTAssertNotNil(value.currentSession)
        XCTAssertNil(value.errorMessage)
    }

    func testCashReadIsSingleFlightAndCannotStartACommandWhileLoading() async {
        let repo = ClosingAccessCash()
        let value = cash(repo)
        let held = ClosingAccessHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.load()
        await value.closeCash()
        value.prepareCloseConfirmation()
        XCTAssertEqual(repo.readCalls, 1)
        XCTAssertEqual(repo.closeCalls, 0)
        XCTAssertFalse(value.showsCloseConfirmation)
        held.resolve(CashCurrentSessionResponse(session: ClosingAccessFixture.session()))
        await task.value
    }

    func testCashDuplicateCommandKeepsSingleMutationIdentity() async {
        let repo = ClosingAccessCash()
        let value = cash(repo, initial: false)
        let held = ClosingAccessHeld<CashSessionResponse>()
        repo.openHandler = { try await held.value() }
        let task = Task { await value.openCash() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.openCash()
        XCTAssertEqual(repo.openCalls, 1)
        XCTAssertTrue(repo.lastOpenKey?.rawValue.hasPrefix("cash-open-") == true)
        XCTAssertNotNil(repo.lastOpenRequest?.requestId)
        held.resolve(CashSessionResponse(session: ClosingAccessFixture.session()))
        await task.value
    }

    func testDailyDenialAtEverySourceClearsAggregateAndStopsLaterRequests() async {
        for area in ClosingAccessArea.allCases {
            for error in [forbidden, unauthorized, APIError.missingAccessToken] {
                let probes = ClosingAccessProbes()
                let value = daily(probes)
                await value.load()
                XCTAssertTrue(value.hasCompleteSnapshot)
                XCTAssertEqual(value.pendingSales.count, 1)
                let before = probes.counts
                probes.setFailure(error, area: area)
                await value.refresh()
                assertDailyConcealed(value)
                XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
                let delta = zip(probes.counts, before).map { $0.0 - $0.1 }
                XCTAssertEqual(delta, ClosingAccessArea.allCases.map { $0.rawValue <= area.rawValue ? 1 : 0 })
                XCTAssertFalse(value.isLoading)
            }
        }
    }

    func testDailyTransportPartialFailurePreservesOnlySuccessfulResults() async {
        let probes = ClosingAccessProbes()
        probes.pending.salesFailure = offline
        let value = daily(probes)
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNotNil(value.report)
        XCTAssertNotNil(value.currentCashSession)
        XCTAssertTrue(value.pendingSales.isEmpty)
        XCTAssertEqual(value.pendingReceivables.count, 1)
        XCTAssertEqual(value.pendingDocuments.count, 1)
        XCTAssertFalse(value.hasCompleteSnapshot)
        XCTAssertNil(value.infoMessage)
        XCTAssertNotNil(value.errorMessage)
    }

    func testDailyCompleteAuthorizedRefreshRecoversWholeAggregate() async {
        let probes = ClosingAccessProbes()
        let value = daily(probes)
        value.recordAccessFailure(forbidden)
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertTrue(value.hasCompleteSnapshot)
        XCTAssertEqual(probes.counts, [1, 1, 1, 1, 1, 1])
        XCTAssertNotNil(value.report)
        XCTAssertEqual(value.todaySales.count, 1)
        XCTAssertEqual(value.pendingSales.count, 1)
        XCTAssertEqual(value.pendingReceivables.count, 1)
        XCTAssertEqual(value.pendingDocuments.count, 1)
        XCTAssertTrue(value.canCloseCash)
    }

    func testDailyPartialRecoveryCannotPublishNewlyReadData() async {
        for area in ClosingAccessArea.allCases {
            let probes = ClosingAccessProbes()
            let value = daily(probes)
            value.recordAccessFailure(forbidden)
            probes.setFailure(offline, area: area)
            await value.load()
            assertDailyConcealed(value)
            XCTAssertNotNil(value.errorMessage)
            probes.setFailure(nil, area: area)
            await value.load()
            XCTAssertFalse(value.isAccessDenied)
            XCTAssertTrue(value.hasCompleteSnapshot)
        }
    }

    func testDailyRecoveryRemainsConcealedUntilLastReadCompletes() async {
        let probes = ClosingAccessProbes()
        let value = daily(probes)
        value.recordAccessFailure(forbidden)
        let held = ClosingAccessHeld<PendingDocumentsResponse>()
        probes.pending.documentsHandler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        assertDailyConcealed(value)
        held.resolve(PendingDocumentsResponse(documents: [ClosingAccessFixture.document]))
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertTrue(value.hasCompleteSnapshot)
    }

    func testDailyNoPermissionDoesNotReadAnySource() async {
        let probes = ClosingAccessProbes()
        let value = daily(probes, permissions: [])
        await value.load()
        assertDailyConcealed(value)
        XCTAssertEqual(probes.counts, [0, 0, 0, 0, 0, 0])
        XCTAssertEqual(value.errorMessage, "No tienes permiso para consultar pendientes y cierre diario.")
    }

    func testDailySkipsCashWithoutCapabilityWhileLoadingOtherSources() async {
        let probes = ClosingAccessProbes()
        probes.cash.readFailure = forbidden
        let value = daily(probes, permissions: ["reports.today", "sales.view", "receivables.view", "documents.view"])
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertTrue(value.hasCompleteSnapshot)
        XCTAssertFalse(value.canAccessCash)
        XCTAssertEqual(probes.counts, [1, 0, 1, 1, 1, 1])
    }

    func testDailyEmptyAuthorizedSnapshotIsDistinctFromDenial() async {
        let probes = ClosingAccessProbes()
        probes.pending.empty = true
        probes.history.empty = true
        let value = daily(probes)
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertTrue(value.hasCompleteSnapshot)
        XCTAssertFalse(value.hasPendingWork)
        XCTAssertEqual(value.infoMessage, "No hay pendientes operativos para el día.")
        value.recordAccessFailure(forbidden)
        assertDailyConcealed(value)
    }

    func testDailySameDateLoadIsSingleFlight() async {
        let probes = ClosingAccessProbes()
        let value = daily(probes)
        let held = ClosingAccessHeld<BusinessDailyReportResponse>()
        probes.reports.handler = { _ in try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.load()
        XCTAssertEqual(probes.reports.calls, 1)
        held.resolve(BusinessDailyReportResponse(report: ClosingAccessFixture.report()))
        await task.value
        XCTAssertEqual(probes.counts, [1, 1, 1, 1, 1, 1])
    }

    func testDailyChangedDateDropsOldReplyAndLoadsLatestSelectedDate() async {
        let probes = ClosingAccessProbes()
        let value = daily(probes)
        let held = ClosingAccessHeld<BusinessDailyReportResponse>()
        let first = value.selectedBusinessDateString
        let lastDate = ClosingAccessFixture.day.addingTimeInterval(2 * 86400)
        let last = BusinessDayFormatter.string(from: lastDate)
        probes.reports.handler = { date in
            if date == first { return try await held.value() }
            return BusinessDailyReportResponse(report: ClosingAccessFixture.report(date: date))
        }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.updateBusinessDate(ClosingAccessFixture.day.addingTimeInterval(86400))
        await value.load()
        value.updateBusinessDate(lastDate)
        XCTAssertFalse(value.hasCompleteSnapshot)
        XCTAssertNil(value.report)
        XCTAssertTrue(value.todaySales.isEmpty)
        held.resolve(BusinessDailyReportResponse(report: ClosingAccessFixture.report(date: first)))
        await task.value
        XCTAssertEqual(probes.reports.dates, [first, last])
        XCTAssertEqual(probes.history.dates, [lastDate])
        XCTAssertEqual(value.report?.businessDate, last)
        XCTAssertTrue(value.hasCompleteSnapshot)
        XCTAssertFalse(value.isLoading)
    }

    func testDailyOldDateDenialDoesNotDenyLatestDateResponse() async {
        let probes = ClosingAccessProbes()
        let value = daily(probes)
        let held = ClosingAccessHeld<BusinessDailyReportResponse>()
        let first = value.selectedBusinessDateString
        probes.reports.handler = { date in
            if date == first { return try await held.value() }
            return BusinessDailyReportResponse(report: ClosingAccessFixture.report(date: date))
        }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.updateBusinessDate(ClosingAccessFixture.day.addingTimeInterval(86400))
        held.fail(forbidden)
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertTrue(value.hasCompleteSnapshot)
        XCTAssertEqual(value.report?.businessDate, value.selectedBusinessDateString)
        XCTAssertNil(value.errorMessage)
    }

    func testDailyDateChangeDoesNotClearPriorAccessDenial() async {
        let probes = ClosingAccessProbes()
        let value = daily(probes)
        await value.load()
        value.recordAccessFailure(forbidden)
        value.updateBusinessDate(ClosingAccessFixture.day.addingTimeInterval(86400))
        assertDailyConcealed(value)
        XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
    }

    func testDailyLateFinalReadCannotUndoChildDenial() async {
        let probes = ClosingAccessProbes()
        let value = daily(probes)
        await value.load()
        let child = value.makeCashDashboardViewModel(cashRepository: probes.cash)
        let held = ClosingAccessHeld<PendingDocumentsResponse>()
        probes.pending.documentsHandler = { try await held.value() }
        let task = Task { await value.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        child.recordAccessFailure(forbidden)
        held.resolve(PendingDocumentsResponse(documents: [ClosingAccessFixture.document]))
        await task.value
        assertDailyConcealed(value)
        XCTAssertFalse(value.isLoading)
    }

    private func makeChildDenial(_ value: DailyClosureViewModel, kind: Int) -> (APIError) -> Void {
        switch kind {
        case 0:
            let child = value.makeCashDashboardViewModel(cashRepository: ClosingAccessCash())
            return { _ = child.recordAccessFailure($0) }
        case 1:
            let child = value.makeSaleDetailViewModel(saleId: "sale_test", initialSale: ClosingAccessFixture.sale, salesRepository: ClosingAccessSales())
            return { _ = child.recordAccessFailure($0) }
        default:
            let child = value.makeReceivableCollectionViewModel(receivable: ClosingAccessFixture.receivable, cashRepository: ClosingAccessCash(), receivablesRepository: ClosingAccessReceivables())
            return { _ = child.recordAccessFailure($0) }
        }
    }

    func testDailyCashSaleAndCollectionChildrenPropagateDenial() async {
        for kind in 0..<3 {
            let probes = ClosingAccessProbes()
            let value = daily(probes)
            await value.load()
            makeChildDenial(value, kind: kind)(forbidden)
            assertDailyConcealed(value)
        }
    }

    func testDailyOldChildrenCannotDenyRecoveredGeneration() async {
        for kind in 0..<3 {
            let probes = ClosingAccessProbes()
            let value = daily(probes)
            await value.load()
            let fail = makeChildDenial(value, kind: kind)
            value.recordAccessFailure(forbidden)
            await value.refresh()
            fail(forbidden)
            XCTAssertFalse(value.isAccessDenied)
            XCTAssertTrue(value.hasCompleteSnapshot)
        }
    }

    func testDailyOldChildrenCannotDenyAChangedDate() async {
        for kind in 0..<3 {
            let probes = ClosingAccessProbes()
            let value = daily(probes)
            await value.load()
            let fail = makeChildDenial(value, kind: kind)
            value.updateBusinessDate(ClosingAccessFixture.day.addingTimeInterval(86400))
            await value.load()
            fail(forbidden)
            XCTAssertFalse(value.isAccessDenied)
            XCTAssertTrue(value.hasCompleteSnapshot)
        }
    }

    func testDailyTransientChildErrorsDoNotClearAggregate() async {
        for kind in 0..<3 {
            let probes = ClosingAccessProbes()
            let value = daily(probes)
            await value.load()
            makeChildDenial(value, kind: kind)(offline)
            XCTAssertFalse(value.isAccessDenied)
            XCTAssertTrue(value.hasCompleteSnapshot)
            XCTAssertEqual(value.pendingSales.count, 1)
        }
    }

    func testDailyCancelledReadReturnsToReloadableState() async {
        let probes = ClosingAccessProbes()
        let value = daily(probes)
        let held = ClosingAccessHeld<BusinessDailyReportResponse>()
        probes.reports.handler = { _ in try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        task.cancel()
        held.resolve(BusinessDailyReportResponse(report: ClosingAccessFixture.report()))
        await task.value
        XCTAssertFalse(value.isLoading)
        XCTAssertEqual(value.reportState, .idle)
        XCTAssertFalse(value.hasCompleteSnapshot)
        XCTAssertEqual(probes.pending.salesCalls, 0)
        probes.reports.handler = nil
        await value.load()
        XCTAssertTrue(value.hasCompleteSnapshot)
    }
}

private enum ClosingAccessArea: Int, CaseIterable {
    case report, cash, history, sales, receivables, documents
}

@MainActor
private final class ClosingAccessProbes {
    let cash = ClosingAccessCash()
    let reports = ClosingAccessReports()
    let history = ClosingAccessHistory()
    let pending = ClosingAccessPending()
    var counts: [Int] { [reports.calls, cash.readCalls, history.calls, pending.salesCalls, pending.receivablesCalls, pending.documentsCalls] }
    func setFailure(_ error: APIError?, area: ClosingAccessArea) {
        switch area {
        case .report: reports.failure = error
        case .cash: cash.readFailure = error
        case .history: history.failure = error
        case .sales: pending.salesFailure = error
        case .receivables: pending.receivablesFailure = error
        case .documents: pending.documentsFailure = error
        }
    }
}

@MainActor
private enum ClosingAccessFixture {
    static let day = Date(timeIntervalSince1970: 1789128000)
    static let revisions = BusinessRevisions(catalogRevision: "cat_test", taxConfigurationRevision: "tax_test")
    static func session(id: String = "cash_test", status: String = "open", expected: String = "20.00") -> CashSession {
        CashSession(id: id, branchId: "branch_test", status: status, openedAt: nil, closedAt: nil, openingAmount: MoneyAmount(amount: "20.00"), countedAmount: nil, expectedAmount: MoneyAmount(amount: expected))
    }
    static var movement: CashMovement {
        CashMovement(id: "movement_test", cashSessionId: "cash_test", type: .inflow, amount: MoneyAmount(amount: "2.00"), note: "Test movement", status: "registered", createdAt: nil)
    }
    static var sale: BusinessSale {
        BusinessSale(id: "sale_test", organizationId: "org_test", branchId: "branch_test", activityId: "activity_test", status: "confirmed", paymentStatus: "unpaid", documentStatus: "not_required", totals: SaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"), taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")))
    }
    static var receivable: ReceivableRecord {
        ReceivableRecord(id: "receivable_test", saleId: "sale_test", customerId: "customer_test", customerName: "Cliente de prueba", status: "open", amount: MoneyAmount(amount: "12.00"), balance: MoneyAmount(amount: "12.00"))
    }
    static var document: BusinessDocument {
        BusinessDocument(id: "document_test", saleId: "sale_test", type: "electronic_invoice", status: "pending")
    }
    static func report(date: String? = nil) -> BusinessDailyReport {
        BusinessDailyReport(businessDate: date ?? BusinessDayFormatter.string(from: day), branchId: "branch_test", salesCount: 1, salesTotal: MoneyAmount(amount: "12.00"), paymentsCount: 0, paymentsTotal: MoneyAmount(amount: "0.00"), cashExpectedAmount: MoneyAmount(amount: "20.00"), receivablesPendingCount: 1, receivablesPendingTotal: MoneyAmount(amount: "12.00"), pendingSalesCount: 1, pendingDocumentsCount: 1, cashStatus: "open", generatedAt: nil)
    }
}

@MainActor
private final class ClosingAccessHeld<Value> {
    let entered = XCTestExpectation(description: "Repository request suspended")
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?
    func value() async throws -> Value {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending in
            continuation = pending
            entered.fulfill()
        }
    }
    func resolve(_ value: Value) { finish(.success(value)) }
    func fail(_ error: Error) { finish(.failure(error)) }
    private func finish(_ result: Result<Value, Error>) {
        self.result = result
        continuation?.resume(with: result)
        continuation = nil
    }
}

@MainActor
private final class ClosingAccessCash: CashRepository {
    var session: CashSession? = ClosingAccessFixture.session()
    var readFailure: APIError?
    var openFailure: APIError?
    var movementFailure: APIError?
    var closeFailure: APIError?
    var readCalls = 0
    var openCalls = 0
    var movementCalls = 0
    var closeCalls = 0
    var lastOpenKey: IdempotencyKey?
    var lastOpenRequest: OpenCashSessionRequest?
    var readHandler: (() async throws -> CashCurrentSessionResponse)?
    var openHandler: (() async throws -> CashSessionResponse)?
    var movementHandler: (() async throws -> CashMovementResponse)?
    var closeHandler: (() async throws -> CashSessionResponse)?
    func current(
        organizationId: String,
        branchId: String
    ) async throws -> CashCurrentSessionResponse {
        readCalls += 1
        if let readHandler { return try await readHandler() }
        if let readFailure { throw readFailure }
        return CashCurrentSessionResponse(session: session)
    }

    func open(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: OpenCashSessionRequest
    ) async throws -> CashSessionResponse {
        openCalls += 1
        lastOpenKey = idempotencyKey
        lastOpenRequest = request
        if let openHandler { return try await openHandler() }
        if let openFailure { throw openFailure }
        return CashSessionResponse(session: ClosingAccessFixture.session())
    }

    func registerMovement(
        organizationId: String,
        cashSessionId: String,
        idempotencyKey: IdempotencyKey,
        request: RegisterCashMovementRequest
    ) async throws -> CashMovementResponse {
        movementCalls += 1
        if let movementHandler { return try await movementHandler() }
        if let movementFailure { throw movementFailure }
        return CashMovementResponse(movement: ClosingAccessFixture.movement, session: ClosingAccessFixture.session())
    }

    func close(
        organizationId: String,
        cashSessionId: String,
        idempotencyKey: IdempotencyKey,
        request: CloseCashSessionRequest
    ) async throws -> CashSessionResponse {
        closeCalls += 1
        if let closeHandler { return try await closeHandler() }
        if let closeFailure { throw closeFailure }
        return CashSessionResponse(session: ClosingAccessFixture.session(status: "closed"))
    }

}

@MainActor
private final class ClosingAccessReports: BusinessDailyReportRepository {
    var calls = 0
    var dates: [String] = []
    var failure: APIError?
    var handler: ((String) async throws -> BusinessDailyReportResponse)?
    func dailyReport(
        organizationId: String,
        branchId: String,
        businessDate: String
    ) async throws -> BusinessDailyReportResponse {
        calls += 1
        dates.append(businessDate)
        if let handler { return try await handler(businessDate) }
        if let failure { throw failure }
        return BusinessDailyReportResponse(report: ClosingAccessFixture.report(date: businessDate))
    }

}

@MainActor
private final class ClosingAccessHistory: SalesHistoryRepository {
    var calls = 0
    var dates: [Date] = []
    var failure: APIError?
    var empty = false
    func searchSales(
        organizationId: String,
        request: SalesHistorySearchRequest
    ) async throws -> BusinessSalesHistoryResponse {
        calls += 1
        if let date = request.date { dates.append(date) }
        if let failure { throw failure }
        return BusinessSalesHistoryResponse(sales: empty ? [] : [ClosingAccessFixture.sale], total: empty ? 0 : 1, hasMore: false)
    }

}

@MainActor
private final class ClosingAccessPending: PendingOperationsRepository {
    var salesCalls = 0
    var receivablesCalls = 0
    var documentsCalls = 0
    var salesFailure: APIError?
    var receivablesFailure: APIError?
    var documentsFailure: APIError?
    var empty = false
    var documentsHandler: (() async throws -> PendingDocumentsResponse)?
    func pendingSales(
        organizationId: String,
        branchId: String,
        limit: Int
    ) async throws -> PendingSalesResponse {
        salesCalls += 1
        if let salesFailure { throw salesFailure }
        return PendingSalesResponse(sales: empty ? [] : [ClosingAccessFixture.sale], total: empty ? 0 : 1)
    }

    func pendingReceivables(
        organizationId: String,
        branchId: String,
        limit: Int
    ) async throws -> PendingReceivablesResponse {
        receivablesCalls += 1
        if let receivablesFailure { throw receivablesFailure }
        return PendingReceivablesResponse(receivables: empty ? [] : [ClosingAccessFixture.receivable], total: empty ? 0 : 1)
    }

    func pendingDocuments(
        organizationId: String,
        branchId: String,
        limit: Int
    ) async throws -> PendingDocumentsResponse {
        documentsCalls += 1
        if let documentsHandler { return try await documentsHandler() }
        if let documentsFailure { throw documentsFailure }
        return PendingDocumentsResponse(documents: empty ? [] : [ClosingAccessFixture.document], total: empty ? 0 : 1)
    }

}

@MainActor
private final class ClosingAccessSales: SalesRepository {

    func preview(
        organizationId: String,
        revisions: BusinessRevisions,
        request: SalesPreviewRequest
    ) async throws -> SalesPreviewResponse {
        throw APIError.transport("Unused test operation")
    }

    func quickSale(
        organizationId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: QuickSaleRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func bulkAddItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkAddSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func bulkUpdateItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkUpdateSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func bulkRemoveItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkRemoveSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func updateCustomer(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: UpdateSaleCustomerRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func getSale(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessSaleDetailResponse {
        throw APIError.transport("Unused test operation")
    }

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest
    ) async throws -> ConfirmSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func cancel(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CancelSaleRequest
    ) async throws -> CancelSaleResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
private final class ClosingAccessReceivables: ReceivablesRepository {

    func list(
        organizationId: String,
        customerId: String?,
        status: String?,
        limit: Int
    ) async throws -> ReceivablesListResponse {
        throw APIError.transport("Unused test operation")
    }

    func create(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CreateReceivableRequest
    ) async throws -> ReceivableResponse {
        throw APIError.transport("Unused test operation")
    }

    func collect(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CollectReceivableRequest
    ) async throws -> ReceivableCollectionResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
final class BusinessCashJournalTests: XCTestCase {
    private let actions = ["open", "movement", "close"]
    private let offline = APIError.transport("Prueba")

    private func journal(namespace: String = "cash-tests") throws -> (SaleCommandOutcomeStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return (SaleCommandOutcomeStore(directory: directory, namespace: namespace), directory)
    }
    private func journalFile(_ directory: URL) throws -> URL {
        try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first { $0.pathExtension == "json" })
    }
    private func record(_ directory: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journalFile(directory))) as? [String: Any])
    }
    private func cycle(_ store: SaleCommandOutcomeStore, complete: Bool = true,
                       org: String = "org", branch: String = "branch") throws {
        let snapshot = try store.cashSnapshot(organizationId: org, branchId: branch), owner = UUID()
        try store.beginCash(organizationId: org, branchId: branch, owner: owner, command: .open,
            cashSessionId: nil, idempotencyKey: .init(rawValue: UUID().uuidString),
            requestId: UUID().uuidString, expectedSnapshot: snapshot)
        if complete { try store.completeCash(organizationId: org, branchId: branch, owner: owner) }
    }
    private func model(_ repo: CashJournalRepository, org: String = "org", branch: String = "branch",
                       permissions: Set<String> = ["*"], current: @escaping () -> Bool = { true },
                       active: @escaping () -> Bool = { true }) -> CashDashboardViewModel {
        CashDashboardViewModel(organizationId: org, branchId: branch, permissions: permissions,
            cashRepository: repo, ownsReadLifetime: true, isContextCurrent: current, isSurfaceActive: active)
    }
    private func fill(_ value: CashDashboardViewModel, _ action: String) {
        switch action {
        case "open": value.openingAmount = "12.00"; value.openingNote = "Inicio"
        case "movement": value.movementAmount = "3.00"; value.movementNote = "Ajuste"; value.prepareMovementConfirmation()
        default: value.countedAmount = "20.00"; value.closingNote = "Cierre"; value.prepareCloseConfirmation()
        }
    }
    private func ready(_ action: String, _ repo: CashJournalRepository) async -> CashDashboardViewModel {
        repo.session = action == "open" ? nil : CashJournalFixture.session()
        let value = model(repo); await value.resume(); fill(value, action); return value
    }
    private func send(_ value: CashDashboardViewModel, _ action: String) async {
        switch action {
        case "open": await value.openCash()
        case "movement": await value.registerMovement()
        default: await value.closeCash()
        }
    }
    private func assertBlocked(_ value: CashDashboardViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(value.hasPendingJournal, file: file, line: line)
        XCTAssertFalse(value.canOpen, file: file, line: line)
        XCTAssertFalse(value.canClose, file: file, line: line)
        XCTAssertFalse(value.canRegisterMovement, file: file, line: line)
        XCTAssertFalse(value.hasAuthorizedRead, file: file, line: line)
        XCTAssertNil(value.currentSession, file: file, line: line)
        XCTAssertNil(value.successMessage, file: file, line: line)
    }

    func testAllThreePersistExactCommandSessionKeyAndRequestBeforeDispatch() async throws {
        for action in actions {
            let (store, directory) = try journal(), repo = CashJournalRepository()
            repo.commandOutcomeStore = store
            repo.beforeAction = { name, key, requestId in
                let entry = try self.record(directory)
                XCTAssertEqual(entry["command"] as? String, name)
                XCTAssertEqual(entry["idempotencyKey"] as? String, key.rawValue)
                XCTAssertEqual(entry["requestId"] as? String, requestId)
                XCTAssertEqual(entry["cashSessionId"] as? String, name == "open" ? nil : "cash")
                XCTAssertEqual(entry["completed"] as? Bool, false)
                XCTAssertNotNil(UUID(uuidString: try XCTUnwrap(entry["owner"] as? String)))
                XCTAssertTrue(store.isCashBlocked(organizationId: "org", branchId: "branch"))
                let attributes = try FileManager.default.attributesOfItem(atPath: self.journalFile(directory).path)
                XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
            }
            let value = await ready(action, repo); await send(value, action)
            XCTAssertEqual(repo.actions, [action]); XCTAssertNotNil(value.successMessage)
        }
    }

    func testAllThreeOwnValidResponsesCompleteOnlyTheirPersistedOwner() async throws {
        for action in actions {
            let (store, directory) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
            let value = await ready(action, repo); await send(value, action)
            let entry = try record(directory), snapshot = try store.cashSnapshot(organizationId: "org", branchId: "branch")
            XCTAssertEqual(entry["completed"] as? Bool, true); XCTAssertFalse(snapshot.isPending)
            XCTAssertEqual(snapshot.owner?.uuidString, entry["owner"] as? String)
            XCTAssertFalse(value.hasPendingOperation); XCTAssertTrue(value.hasAuthorizedRead)
            XCTAssertEqual(repo.readCalls, 1); XCTAssertEqual(repo.actions.count, 1)
        }
    }

    func testAllThreeTransportFailuresSurviveFreshModelsAndFreshStores() async throws {
        for action in actions {
            let (store, directory) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
            let value = await ready(action, repo); repo.actionFailure = offline; await send(value, action)
            assertBlocked(value); XCTAssertFalse(value.hasPendingOperation)
            let other = CashJournalRepository(); other.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "cash-tests")
            let reopened = model(other); await reopened.resume(); assertBlocked(reopened)
            for name in actions { fill(reopened, name); await send(reopened, name) }
            XCTAssertTrue(other.actions.isEmpty); XCTAssertEqual(repo.actions, [action])
        }
    }

    func testAllThreeHttpFailuresNeverRetryOrRecoverThroughCurrentGet() async throws {
        for action in actions {
            for code in [400, 401, 403, 409, 422, 429, 500] {
                let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
                let value = await ready(action, repo)
                repo.actionFailure = .server(statusCode: code, code: nil, message: "Prueba", requestId: nil)
                await send(value, action)
                XCTAssertEqual(repo.actions, [action]); XCTAssertEqual(repo.readCalls, 1)
                XCTAssertTrue(store.isCashBlocked(organizationId: "org", branchId: "branch"))
                XCTAssertNil(value.successMessage)
            }
        }
    }

    func testAllThreeReplayedProjectionsRemainPending() async throws {
        for action in actions {
            let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
            let value = await ready(action, repo); repo.replayed = true; await send(value, action)
            assertBlocked(value); XCTAssertEqual(repo.readCalls, 1)
        }
    }

    func testPendingBranchBlocksEveryActionEvenWhenCurrentSessionChanges() async throws {
        let (store, _) = try journal(); try cycle(store, complete: false)
        for action in actions {
            let repo = CashJournalRepository(); repo.commandOutcomeStore = store
            repo.session = CashJournalFixture.session(id: "different")
            let value = model(repo); await value.resume(); fill(value, action); await send(value, action)
            assertBlocked(value); XCTAssertTrue(repo.actions.isEmpty)
        }
    }

    func testOrganizationBranchAndNamespaceScopesRemainIndependent() throws {
        let (store, directory) = try journal(); try cycle(store, complete: false)
        XCTAssertFalse(store.isCashBlocked(organizationId: "other", branchId: "branch"))
        XCTAssertFalse(store.isCashBlocked(organizationId: "org", branchId: "other"))
        let other = SaleCommandOutcomeStore(directory: directory, namespace: "another-host")
        XCTAssertFalse(other.isCashBlocked(organizationId: "org", branchId: "branch"))
        try cycle(store, complete: false, branch: "other")
        XCTAssertTrue(store.isCashBlocked(organizationId: "org", branchId: "other"))
    }

    func testCashRecordCannotCollideWithSaleCreationOrProformaRecords() throws {
        let (store, _) = try journal(); try cycle(store, complete: false)
        XCTAssertFalse(store.isBlocked(organizationId: "org", saleId: "branch"))
        XCTAssertFalse(store.isCreationBlocked(organizationId: "org"))
        XCTAssertFalse(store.isProformaBlocked(organizationId: "org"))
        try store.begin(organizationId: "org", saleId: "branch", owner: UUID(), command: .confirm, idempotencyKey: .init(rawValue: "sale"))
        XCTAssertTrue(store.isCashBlocked(organizationId: "org", branchId: "branch"))
    }

    func testSharedStoreHeldCommandPreventsSecondModelDispatch() async throws {
        let (store, _) = try journal(), first = CashJournalRepository(), second = CashJournalRepository()
        first.commandOutcomeStore = store; second.commandOutcomeStore = store
        let one = await ready("movement", first), two = await ready("close", second)
        let held = CashJournalHold<Bool>(); first.actionHandler = { _ = try await held.value() }
        let task = Task { await one.registerMovement() }; await fulfillment(of: [held.entered], timeout: 2)
        assertBlocked(two); await two.closeCash(); XCTAssertTrue(second.actions.isEmpty)
        held.resolve(true); await task.value
        XCTAssertNotNil(one.successMessage); XCTAssertNil(two.currentSession)
    }

    func testDifferentStoreInstancesObserveTheSameHeldClaim() async throws {
        let (store, directory) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = await ready("open", repo), held = CashJournalHold<Bool>()
        repo.actionHandler = { _ = try await held.value() }
        let task = Task { await value.openCash() }; await fulfillment(of: [held.entered], timeout: 2)
        let other = CashJournalRepository(); other.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "cash-tests")
        let reopened = model(other); await reopened.resume(); assertBlocked(reopened)
        held.resolve(true); await task.value; XCTAssertTrue(other.actions.isEmpty)
    }

    func testAllThreeContextRetirementsKeepLateRepliesPending() async throws {
        for action in actions {
            let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
            let value = await ready(action, repo), held = CashJournalHold<Bool>()
            repo.actionHandler = { _ = try await held.value() }
            let task = Task { await self.send(value, action) }; await fulfillment(of: [held.entered], timeout: 2)
            value.invalidateContext(); held.resolve(true); await task.value
            XCTAssertTrue(store.isCashBlocked(organizationId: "org", branchId: "branch")); XCTAssertNil(value.successMessage)
        }
    }

    func testSuspendResumeDuringHeldWriteCannotDispatchOrRelease() async throws {
        let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = await ready("movement", repo), held = CashJournalHold<Bool>()
        repo.actionHandler = { _ = try await held.value() }
        let task = Task { await value.registerMovement() }; await fulfillment(of: [held.entered], timeout: 2)
        value.suspend(); await value.resume(); XCTAssertTrue(value.hasPendingOperation)
        XCTAssertEqual(repo.readCalls, 1); held.resolve(true); await task.value
        await value.load(); assertBlocked(value); XCTAssertEqual(repo.actions.count, 1)
    }

    func testCancelledHeldWriteCannotCompleteOnLateSuccess() async throws {
        let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = await ready("close", repo), held = CashJournalHold<Bool>()
        repo.actionHandler = { _ = try await held.value() }
        let task = Task { await value.closeCash() }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(true); await task.value
        assertBlocked(value); XCTAssertFalse(value.hasPendingOperation)
    }

    func testRepositoryStoreReplacementDuringWriteCannotCompleteOriginalRecord() async throws {
        let (store, directory) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = await ready("open", repo), held = CashJournalHold<Bool>()
        repo.actionHandler = { _ = try await held.value() }
        let task = Task { await value.openCash() }; await fulfillment(of: [held.entered], timeout: 2)
        repo.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "cash-tests")
        held.resolve(true); await task.value; assertBlocked(value)
        XCTAssertTrue(store.isCashBlocked(organizationId: "org", branchId: "branch"))
    }

    func testNilToStoreReplacementRequiresANewNativeModel() async throws {
        let repo = CashJournalRepository(), value = await ready("open", repo)
        let (store, _) = try journal(); repo.commandOutcomeStore = store
        await value.openCash(); assertBlocked(value); XCTAssertTrue(repo.actions.isEmpty)
    }

    func testStoreRemovalAfterReadCannotEnableLegacyDispatch() async throws {
        let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = await ready("close", repo); repo.commandOutcomeStore = nil
        await value.closeCash(); assertBlocked(value); XCTAssertTrue(repo.actions.isEmpty)
    }

    func testChangedPendingOwnerCannotBeCompletedByOriginalReply() async throws {
        let (store, directory) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = await ready("movement", repo), held = CashJournalHold<Bool>()
        repo.actionHandler = { _ = try await held.value() }
        let task = Task { await value.registerMovement() }; await fulfillment(of: [held.entered], timeout: 2)
        var entry = try record(directory); let otherOwner = UUID(); entry["owner"] = otherOwner.uuidString
        try JSONSerialization.data(withJSONObject: entry).write(to: journalFile(directory))
        held.resolve(true); await task.value; assertBlocked(value)
        XCTAssertEqual(try store.cashSnapshot(organizationId: "org", branchId: "branch").owner, otherOwner)
    }

    func testCorruptRecordBlocksReadAuthorizationAndAllCommands() async throws {
        let (store, directory) = try journal(); try cycle(store, complete: false)
        try Data("invalid".utf8).write(to: journalFile(directory))
        let repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = model(repo); await value.resume(); assertBlocked(value)
        for action in actions { fill(value, action); await send(value, action) }
        XCTAssertEqual(repo.readCalls, 0); XCTAssertTrue(repo.actions.isEmpty)
    }

    func testUnknownFormatMissingRequestKeyAndScopeNeverMeanCompleted() throws {
        for field in ["format", "requestId", "idempotencyKey", "scope", "command", "cashSessionId"] {
            let (store, directory) = try journal(); try cycle(store)
            var entry = try record(directory)
            switch field {
            case "format": entry[field] = 99
            case "command": entry[field] = "movement" // Opening record has no session ID.
            case "cashSessionId": entry[field] = "unexpected" // Opening must not invent an existing ID.
            default: entry[field] = ""
            }
            try JSONSerialization.data(withJSONObject: entry).write(to: journalFile(directory))
            XCTAssertTrue(store.isCashBlocked(organizationId: "org", branchId: "branch"), field)
        }
    }

    func testUnavailableDirectoryAndInvalidScopeCannotDispatch() async throws {
        let repo = CashJournalRepository(); repo.commandOutcomeStore = SaleCommandOutcomeStore(directory: nil, namespace: "cash-tests")
        let value = model(repo); await value.resume(); assertBlocked(value); await value.openCash()
        XCTAssertEqual(repo.readCalls, 0); XCTAssertTrue(repo.actions.isEmpty)
        let (store, _) = try journal(); let empty = SaleCommandOutcomeStore.Snapshot(owner: nil, isPending: false)
        XCTAssertThrowsError(try store.beginCash(organizationId: "org", branchId: "", owner: UUID(), command: .open,
            cashSessionId: nil, idempotencyKey: .init(rawValue: "key"), requestId: "request", expectedSnapshot: empty))
        XCTAssertThrowsError(try store.beginCash(organizationId: "org", branchId: "branch", owner: UUID(), command: .open,
            cashSessionId: nil, idempotencyKey: .init(rawValue: "key"), requestId: "", expectedSnapshot: empty))
    }

    func testHeldCurrentReadCannotPublishAcrossCompletedJournalCycle() async throws {
        let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let held = CashJournalHold<CashCurrentSessionResponse>(); repo.readHandler = { try await held.value() }
        let value = model(repo), task = Task { await value.resume() }; await fulfillment(of: [held.entered], timeout: 2)
        try cycle(store); held.resolve(.init(session: CashJournalFixture.session())); await task.value
        XCTAssertFalse(value.hasAuthorizedRead); XCTAssertNil(value.currentSession); XCTAssertFalse(value.canClose)
    }

    func testHeldReadDenialAfterCompletedCycleCannotDenyCurrentContext() async throws {
        let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let held = CashJournalHold<CashCurrentSessionResponse>(); repo.readHandler = { try await held.value() }
        let value = model(repo), task = Task { await value.resume() }; await fulfillment(of: [held.entered], timeout: 2)
        try cycle(store); held.fail(APIError.server(statusCode: 403, code: nil, message: "Prueba", requestId: nil)); await task.value
        XCTAssertFalse(value.isAccessDenied); XCTAssertNil(value.currentSession); XCTAssertFalse(value.canClose)
    }

    func testCompletedCycleInvalidatesOldInputsAndConfirmations() async throws {
        let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = await ready("movement", repo); XCTAssertTrue(value.showsMovementConfirmation)
        try cycle(store); XCTAssertFalse(value.showsMovementConfirmation); XCTAssertEqual(value.movementAmount, "")
        await value.registerMovement(); XCTAssertTrue(repo.actions.isEmpty)
        await value.load(); fill(value, "movement"); await value.registerMovement(); XCTAssertEqual(repo.actions, ["movement"])
    }

    func testReadFailureDoesNotCreateOrCompleteAJournalEntry() async throws {
        let (store, directory) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        repo.readFailure = offline; let value = model(repo); await value.resume()
        XCTAssertFalse(value.hasAuthorizedRead); XCTAssertTrue(repo.actions.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).isEmpty)
    }

    func testOpenOnlyPermissionPersistsBeforeOpenWithoutClaimingAGet() async throws {
        let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = model(repo, permissions: ["cash.session.open"]); await value.resume(); fill(value, "open")
        XCTAssertTrue(value.canOpen); await value.openCash()
        XCTAssertEqual(repo.readCalls, 0); XCTAssertEqual(repo.actions, ["open"])
        XCTAssertNotNil(value.successMessage); XCTAssertFalse(value.hasAuthorizedRead); XCTAssertNil(value.currentSession)
        XCTAssertFalse(store.isCashBlocked(organizationId: "org", branchId: "branch"))
    }

    func testOpenOnlyPermissionCannotBypassAnExistingBranchClaim() async throws {
        let (store, _) = try journal(); try cycle(store, complete: false)
        let repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = model(repo, permissions: ["cash.session.open"]); await value.resume(); fill(value, "open"); await value.openCash()
        assertBlocked(value); XCTAssertEqual(repo.readCalls, 0); XCTAssertTrue(repo.actions.isEmpty)
    }

    func testViewOnlyPermissionCannotReserveAnyCommand() async throws {
        let (store, directory) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = model(repo, permissions: ["cash.session.view_current"]); await value.resume()
        XCTAssertTrue(value.hasAuthorizedRead)
        for action in actions { fill(value, action); await send(value, action) }
        XCTAssertTrue(repo.actions.isEmpty); XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).isEmpty)
    }

    func testNoPermissionCannotReadOrReserve() async throws {
        let (store, directory) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = model(repo, permissions: []); await value.resume(); await value.openCash()
        XCTAssertTrue(value.isAccessDenied); XCTAssertEqual(repo.readCalls, 0); XCTAssertTrue(repo.actions.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).isEmpty)
    }

    func testCloseRequiresExactSessionBranchCountStatusAndCurrency() async throws {
        let wrong = [CashJournalFixture.session(id: "other", status: "closed", counted: "20.00"),
            CashJournalFixture.session(branch: "other", status: "closed", counted: "20.00"),
            CashJournalFixture.session(status: "open", counted: "20.00"),
            CashJournalFixture.session(status: "closed", counted: "21.00"),
            CashJournalFixture.session(status: "closed", counted: nil),
            CashJournalFixture.session(status: "closed", counted: "20.00", currency: "EUR")]
        for response in wrong {
            let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
            let value = await ready("close", repo); repo.replySession = response; await value.closeCash(); assertBlocked(value)
        }
    }

    func testOpenRequiresExactBranchOpeningAmountAndOpenStatus() async throws {
        let wrong = [CashJournalFixture.session(branch: "other", opening: "12.00"),
            CashJournalFixture.session(status: "closed", opening: "12.00"), CashJournalFixture.session(opening: nil),
            CashJournalFixture.session(opening: "11.00"), CashJournalFixture.session(id: "", opening: "12.00")]
        for response in wrong {
            let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
            let value = await ready("open", repo); repo.replySession = response; await value.openCash(); assertBlocked(value)
        }
    }

    func testMovementRequiresExactReceiptIdentitySessionTypeAmountAndCurrency() async throws {
        let wrong = [CashJournalFixture.movement(id: ""), CashJournalFixture.movement(session: "other"),
            CashJournalFixture.movement(type: .outflow), CashJournalFixture.movement(amount: "4.00"),
            CashJournalFixture.movement(currency: "EUR")]
        for response in wrong {
            let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
            let value = await ready("movement", repo); repo.replyMovement = response; await value.registerMovement(); assertBlocked(value)
        }
    }

    func testValidMovementWithoutSessionCompletesButCannotAuthorizeBalance() async throws {
        let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = await ready("movement", repo); repo.omitMovementSession = true; await value.registerMovement()
        XCTAssertFalse(value.hasPendingJournal); XCTAssertNotNil(value.lastMovement); XCTAssertNotNil(value.successMessage)
        XCTAssertNil(value.currentSession); XCTAssertFalse(value.hasAuthorizedRead); XCTAssertFalse(value.canClose)
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testRepeatedCurrentGetsNeverResolveAnUncertainCommand() async throws {
        let (store, directory) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = await ready("open", repo); repo.actionFailure = offline; await value.openCash()
        let pending = try Data(contentsOf: journalFile(directory)); repo.actionFailure = nil
        repo.session = CashJournalFixture.session(opening: "12.00")
        for _ in 0..<3 { await value.load(); assertBlocked(value) }
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), pending); XCTAssertEqual(repo.actions, ["open"])
    }

    func testCompletedOtherCommandConcealsPreviousSuccessAndSession() async throws {
        let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = await ready("movement", repo); await value.registerMovement(); XCTAssertNotNil(value.successMessage)
        try cycle(store); XCTAssertNil(value.successMessage); XCTAssertNil(value.lastMovement); XCTAssertNil(value.currentSession)
        XCTAssertNil(value.authorizedOpenSessionId(organizationId: "org", branchId: "branch"))
    }

    func testRefreshWhilePhysicalCommandIsHeldRetiresReplyButKeepsDiskClaim() async throws {
        let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = await ready("close", repo), held = CashJournalHold<Bool>()
        repo.actionHandler = { _ = try await held.value() }
        let task = Task { await value.closeCash() }; await fulfillment(of: [held.entered], timeout: 2)
        await value.load(); XCTAssertTrue(value.hasPendingOperation); XCTAssertEqual(repo.readCalls, 1)
        held.resolve(true); await task.value; assertBlocked(value)
    }

    func testChangedConfirmationCannotPersistOrDispatchTheOldValues() async throws {
        for action in ["movement", "close"] {
            let (store, directory) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
            let value = await ready(action, repo)
            if action == "movement" { value.movementAmount = "8.00" } else { value.countedAmount = "25.00" }
            await send(value, action); XCTAssertTrue(repo.actions.isEmpty)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).isEmpty)
        }
    }

    func testInlineCashOwnerCannotExposeSessionWhileAnotherCommandIsPending() async throws {
        let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = model(repo), owner = SaleCartCashReadLifetime(model: value)
        await owner.appear(sceneIsActive: true); XCTAssertEqual(owner.sessionId(organizationId: "org", branchId: "branch"), "cash")
        try cycle(store, complete: false)
        XCTAssertNil(owner.sessionId(organizationId: "org", branchId: "branch")); owner.beginDashboard(); XCTAssertNil(owner.dashboardId)
    }

    func testDashboardChildClaimDoesNotRevokeItsOwnParentRoute() async throws {
        let (store, _) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let parent = model(repo), owner = SaleCartCashReadLifetime(model: parent)
        await owner.appear(sceneIsActive: true); owner.beginDashboard(); let route = try XCTUnwrap(owner.dashboardId)
        let child = model(repo, current: { owner.canPresentDashboard(route) }); await child.resume(); fill(child, "movement")
        let held = CashJournalHold<Bool>(); repo.actionHandler = { _ = try await held.value() }
        let task = Task { await child.registerMovement() }; await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(owner.canPresentDashboard(route)); XCTAssertFalse(parent.hasAuthorizedRead)
        held.resolve(true); await task.value; XCTAssertNotNil(child.successMessage)
        XCTAssertTrue(owner.canPresentDashboard(route)); XCTAssertFalse(parent.hasAuthorizedRead)
        owner.finishDashboard(route); XCTAssertNil(owner.sessionId(organizationId: "org", branchId: "branch"))
        await owner.resumeVisible(); XCTAssertEqual(owner.sessionId(organizationId: "org", branchId: "branch"), "cash")
    }

    func testNilStoreLegacyCompatibilityDoesNotClaimDurability() async {
        let repo = CashJournalRepository(), value = await ready("open", repo)
        repo.replayed = true; await value.openCash()
        XCTAssertEqual(repo.actions, ["open"]); XCTAssertNotNil(value.successMessage); XCTAssertFalse(value.hasPendingJournal)
    }

    func testReconstructedModelAfterCompletionNeedsItsOwnReadAndNewIdentity() async throws {
        let (store, directory) = try journal(), repo = CashJournalRepository(); repo.commandOutcomeStore = store
        let value = await ready("open", repo); await value.openCash()
        let firstOwner = try store.cashSnapshot(organizationId: "org", branchId: "branch").owner
        let other = CashJournalRepository(); other.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "cash-tests")
        let reopened = model(other); XCTAssertFalse(reopened.canClose); XCTAssertNil(reopened.currentSession)
        await reopened.resume(); fill(reopened, "close"); await reopened.closeCash()
        XCTAssertNotNil(reopened.successMessage); XCTAssertNotEqual(repo.keys.first, other.keys.first)
        XCTAssertNotEqual(firstOwner, try store.cashSnapshot(organizationId: "org", branchId: "branch").owner)
    }
}

private enum CashJournalFixture {
    static func session(id: String = "cash", branch: String = "branch", status: String = "open",
                        opening: String? = "0.00", counted: String? = nil, currency: String = "USD") -> CashSession {
        CashSession(id: id, branchId: branch, status: status, openedAt: nil, closedAt: nil,
            openingAmount: opening.map { MoneyAmount(amount: $0, currency: currency) },
            countedAmount: counted.map { MoneyAmount(amount: $0, currency: currency) },
            expectedAmount: MoneyAmount(amount: "10.00", currency: currency))
    }
    static func movement(id: String = "movement", session: String = "cash", type: CashMovementType = .inflow,
                         amount: String = "3.00", currency: String = "USD") -> CashMovement {
        CashMovement(id: id, cashSessionId: session, type: type, amount: MoneyAmount(amount: amount, currency: currency), note: nil)
    }
}

@MainActor
private final class CashJournalHold<Value: Sendable> {
    let entered = XCTestExpectation(description: "Solicitud de caja suspendida")
    private var continuation: CheckedContinuation<Value, Error>?
    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation = $0; entered.fulfill() }
    }
    func resolve(_ value: Value) { continuation?.resume(returning: value); continuation = nil }
    func fail(_ error: Error) { continuation?.resume(throwing: error); continuation = nil }
}

@MainActor
private final class CashJournalRepository: CashRepository {
    var commandOutcomeStore: SaleCommandOutcomeStore?
    var session: CashSession? = CashJournalFixture.session()
    var replySession: CashSession?
    var replyMovement: CashMovement?
    var omitMovementSession = false
    var replayed = false
    var readFailure: APIError?
    var actionFailure: APIError?
    var readCalls = 0
    var actions: [String] = []
    var keys: [IdempotencyKey] = []
    var beforeAction: ((String, IdempotencyKey, String?) throws -> Void)?
    var readHandler: (() async throws -> CashCurrentSessionResponse)?
    var actionHandler: (() async throws -> Void)?

    func current(organizationId: String, branchId: String) async throws -> CashCurrentSessionResponse {
        readCalls += 1
        if let readHandler { return try await readHandler() }
        if let readFailure { throw readFailure }
        return .init(session: session)
    }
    private func dispatch(_ action: String, _ key: IdempotencyKey, _ requestId: String?) async throws {
        actions.append(action); keys.append(key); try beforeAction?(action, key, requestId)
        if let actionHandler { try await actionHandler() }
        if let actionFailure { throw actionFailure }
    }
    func open(organizationId: String, idempotencyKey: IdempotencyKey, request: OpenCashSessionRequest) async throws -> CashSessionResponse {
        try await dispatch("open", idempotencyKey, request.requestId)
        return .init(session: replySession ?? CashJournalFixture.session(branch: request.branchId, opening: request.openingAmount), idempotencyReplayed: replayed)
    }
    func registerMovement(organizationId: String, cashSessionId: String, idempotencyKey: IdempotencyKey,
                          request: RegisterCashMovementRequest) async throws -> CashMovementResponse {
        try await dispatch("movement", idempotencyKey, request.requestId)
        return .init(movement: replyMovement ?? CashJournalFixture.movement(session: cashSessionId, type: request.type, amount: request.amount),
            session: omitMovementSession ? nil : replySession ?? CashJournalFixture.session(id: cashSessionId), idempotencyReplayed: replayed)
    }
    func close(organizationId: String, cashSessionId: String, idempotencyKey: IdempotencyKey,
               request: CloseCashSessionRequest) async throws -> CashSessionResponse {
        try await dispatch("close", idempotencyKey, request.requestId)
        return .init(session: replySession ?? CashJournalFixture.session(id: cashSessionId, status: "closed", counted: request.countedAmount), idempotencyReplayed: replayed)
    }
}
