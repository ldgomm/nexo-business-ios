import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessDailyClosureReadLifetimeTests: XCTestCase {
    private let denied = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let offline = APIError.transport("Offline")

    private func makeModel(_ probes: DailyLifetimeProbes, permissions: Set<String> = ["*"], history: Bool = true,
        organization: String = "org_test", branch: String = "branch_test",
        context: @escaping () -> Bool = { true }, surface: @escaping () -> Bool = { true }) -> DailyClosureViewModel {
        DailyClosureViewModel(organizationId: organization, branchId: branch,
            revisions: DailyLifetimeFixture.revisions, effectivePermissions: permissions,
            pendingRepository: probes.pending, dailyReportRepository: probes.reports,
            cashRepository: probes.cash, historyRepository: history ? probes.history : nil,
            businessDate: DailyLifetimeFixture.day)
            .makeNativeDailyModel(isContextCurrent: context, isSurfaceActive: surface)
    }

    private func assertHidden(_ value: DailyClosureViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(value.hasAuthorizedRead, file: file, line: line)
        XCTAssertFalse(value.hasCompleteSnapshot, file: file, line: line)
        XCTAssertNil(value.report, file: file, line: line)
        XCTAssertNil(value.currentCashSession, file: file, line: line)
        XCTAssertTrue(value.todaySales.isEmpty, file: file, line: line)
        XCTAssertTrue(value.pendingSales.isEmpty, file: file, line: line)
        XCTAssertTrue(value.pendingReceivables.isEmpty, file: file, line: line)
        XCTAssertTrue(value.pendingDocuments.isEmpty, file: file, line: line)
        XCTAssertNil(value.infoMessage, file: file, line: line)
        XCTAssertFalse(value.canPresentResult(from: value.accessGeneration), file: file, line: line)
    }

    private func hold(_ probes: DailyLifetimeProbes, area: DailyLifetimeArea, gate: DailyLifetimeHeld<Void>) {
        switch area {
        case .report:
            probes.reports.handler = { date in
                try await gate.value()
                return BusinessDailyReportResponse(report: DailyLifetimeFixture.report(date: date))
            }
        case .cash:
            probes.cash.readHandler = {
                try await gate.value()
                return CashCurrentSessionResponse(session: DailyLifetimeFixture.session())
            }
        case .history:
            probes.history.handler = {
                try await gate.value()
                return BusinessSalesHistoryResponse(sales: [DailyLifetimeFixture.sale], total: 1, hasMore: false)
            }
        case .sales:
            probes.pending.salesHandler = {
                try await gate.value()
                return PendingSalesResponse(sales: [DailyLifetimeFixture.sale], total: 1)
            }
        case .receivables:
            probes.pending.receivablesHandler = {
                try await gate.value()
                return PendingReceivablesResponse(receivables: [DailyLifetimeFixture.receivable], total: 1)
            }
        case .documents:
            probes.pending.documentsHandler = {
                try await gate.value()
                return PendingDocumentsResponse(documents: [DailyLifetimeFixture.document], total: 1)
            }
        }
    }

    private func sale(id: String = "sale_test", organization: String? = "org_test", branch: String = "branch_test") -> BusinessSale {
        BusinessSale(id: id, organizationId: organization, branchId: branch, activityId: "activity_test",
            status: "confirmed", paymentStatus: "unpaid", documentStatus: "not_required",
            totals: SaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"),
                taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")))
    }

    func testNativeCopyStartsWithoutPreviouslyLoadedData() async {
        let probes = DailyLifetimeProbes()
        let old = DailyClosureViewModel(organizationId: "org_test", branchId: "branch_test",
            revisions: DailyLifetimeFixture.revisions, effectivePermissions: ["*"],
            pendingRepository: probes.pending, dailyReportRepository: probes.reports, cashRepository: probes.cash,
            historyRepository: probes.history, businessDate: DailyLifetimeFixture.day)
        await old.load()
        XCTAssertNotNil(old.report)
        let native = old.makeNativeDailyModel()
        assertHidden(native)
        await native.resume()
        XCTAssertEqual(probes.counts, [2, 2, 2, 2, 2, 2])
        XCTAssertTrue(native.hasCompleteSnapshot)
    }

    func testEveryRequestedReadCompletesBeforePublishingAggregate() async {
        let probes = DailyLifetimeProbes()
        let gate = DailyLifetimeHeld<Void>()
        hold(probes, area: .documents, gate: gate)
        let value = makeModel(probes)
        let task = Task { await value.load() }
        await fulfillment(of: [gate.entered], timeout: 2)
        assertHidden(value)
        XCTAssertTrue(value.isLoading)
        gate.resolve(())
        await task.value
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertTrue(value.hasCompleteSnapshot)
        XCTAssertEqual(value.pendingDocuments.count, 1)
        XCTAssertEqual(value.pendingReceivables.count, 1)
        XCTAssertEqual(value.pendingSales.count, 1)
        XCTAssertTrue(value.infoMessage?.contains("Tienes pendientes") == true)
    }

    func testConcurrentSameDateLoadRemainsSingleFlight() async {
        let probes = DailyLifetimeProbes()
        let gate = DailyLifetimeHeld<Void>()
        hold(probes, area: .report, gate: gate)
        let value = makeModel(probes)
        let task = Task { await value.load() }
        await fulfillment(of: [gate.entered], timeout: 2)
        await value.load()
        await value.resume()
        XCTAssertEqual(probes.reports.calls, 1)
        gate.resolve(())
        await task.value
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testRefreshRetiresOldReadAndRejectsItsLaterReply() async {
        let probes = DailyLifetimeProbes()
        let gate = DailyLifetimeHeld<Void>()
        hold(probes, area: .report, gate: gate)
        let value = makeModel(probes)
        let task = Task { await value.load() }
        await fulfillment(of: [gate.entered], timeout: 2)
        let oldGeneration = value.accessGeneration
        probes.reports.handler = nil
        await value.refresh()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.canPresentResult(from: oldGeneration))
        gate.resolve(())
        await task.value
        XCTAssertEqual(probes.counts, [2, 1, 1, 1, 1, 1])
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testOldDeferDoesNotClearReplacementLoadingState() async {
        let probes = DailyLifetimeProbes()
        let first = DailyLifetimeHeld<Void>()
        let second = DailyLifetimeHeld<Void>()
        hold(probes, area: .report, gate: first)
        let value = makeModel(probes)
        let old = Task { await value.load() }
        await fulfillment(of: [first.entered], timeout: 2)
        hold(probes, area: .report, gate: second)
        let current = Task { await value.refresh() }
        await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(())
        await old.value
        XCTAssertTrue(value.isLoading)
        assertHidden(value)
        second.resolve(())
        await current.value
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testDateChangeImmediatelyConcealsAllPreviousResults() async {
        let probes = DailyLifetimeProbes()
        let value = makeModel(probes)
        await value.load()
        let generation = value.accessGeneration
        value.updateBusinessDate(DailyLifetimeFixture.day.addingTimeInterval(86_400))
        assertHidden(value)
        XCTAssertFalse(value.canPresentResult(from: generation))
        await value.load()
        XCTAssertEqual(value.report?.businessDate, value.selectedBusinessDateString)
    }

    func testOldDateReplyCannotStartLaterQueriesOrReplaceNewDate() async {
        let probes = DailyLifetimeProbes()
        let gate = DailyLifetimeHeld<Void>()
        hold(probes, area: .report, gate: gate)
        let value = makeModel(probes)
        let task = Task { await value.load() }
        await fulfillment(of: [gate.entered], timeout: 2)
        value.updateBusinessDate(DailyLifetimeFixture.day.addingTimeInterval(86_400))
        probes.reports.handler = nil
        await value.load()
        gate.resolve(())
        await task.value
        XCTAssertEqual(value.report?.businessDate, value.selectedBusinessDateString)
        XCTAssertEqual(probes.counts, [2, 1, 1, 1, 1, 1])
    }

    func testCancellationAtEverySourceStopsLaterRequestsAndPublication() async {
        for area in DailyLifetimeArea.allCases {
            let probes = DailyLifetimeProbes()
            let gate = DailyLifetimeHeld<Void>()
            hold(probes, area: area, gate: gate)
            let value = makeModel(probes)
            let task = Task { await value.load() }
            await fulfillment(of: [gate.entered], timeout: 2)
            task.cancel()
            gate.resolve(())
            await task.value
            assertHidden(value)
            XCTAssertFalse(value.isLoading)
            XCTAssertEqual(probes.counts, (0..<6).map { $0 <= area.rawValue ? 1 : 0 })
        }
    }

    func testDenialAtEverySourceRetiresWholeSnapshot() async {
        for area in DailyLifetimeArea.allCases {
            let probes = DailyLifetimeProbes()
            let value = makeModel(probes)
            await value.load()
            probes.setFailure(denied, area: area)
            await value.refresh()
            assertHidden(value)
            XCTAssertTrue(value.isAccessDenied)
            XCTAssertEqual(probes.counts, (0..<6).map { $0 <= area.rawValue ? 2 : 1 })
        }
    }

    func testTransportFailureAtEverySourceCannotRetainOldOrPartialData() async {
        for area in DailyLifetimeArea.allCases {
            let probes = DailyLifetimeProbes()
            let value = makeModel(probes)
            await value.load()
            probes.setFailure(offline, area: area)
            await value.refresh()
            assertHidden(value)
            XCTAssertFalse(value.isAccessDenied)
            XCTAssertNotNil(value.errorMessage)
            XCTAssertEqual(probes.counts, (0..<6).map { $0 <= area.rawValue ? 2 : 1 })
        }
    }

    func testRecoveryRemainsHiddenUntilFinalFreshReadCompletes() async {
        let probes = DailyLifetimeProbes()
        let value = makeModel(probes)
        value.recordAccessFailure(denied)
        let gate = DailyLifetimeHeld<Void>()
        hold(probes, area: .documents, gate: gate)
        let task = Task { await value.load() }
        await fulfillment(of: [gate.entered], timeout: 2)
        assertHidden(value)
        XCTAssertTrue(value.isAccessDenied)
        gate.resolve(())
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testFailedRecoveryDoesNotLiftPriorDenial() async {
        let probes = DailyLifetimeProbes()
        let value = makeModel(probes)
        value.recordAccessFailure(denied)
        probes.pending.documentsFailure = offline
        await value.load()
        assertHidden(value)
        XCTAssertTrue(value.isAccessDenied)
    }

    func testLateDenialCannotPoisonReplacementRead() async {
        let probes = DailyLifetimeProbes()
        let gate = DailyLifetimeHeld<Void>()
        hold(probes, area: .documents, gate: gate)
        let value = makeModel(probes)
        let task = Task { await value.load() }
        await fulfillment(of: [gate.entered], timeout: 2)
        probes.pending.documentsHandler = nil
        await value.refresh()
        gate.fail(denied)
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertTrue(value.hasCompleteSnapshot)
    }

    func testSuspendImmediatelyRetiresReadAndResumeFetchesAgain() async {
        let probes = DailyLifetimeProbes()
        let value = makeModel(probes)
        await value.resume()
        value.suspend()
        assertHidden(value)
        await value.load()
        XCTAssertEqual(probes.reports.calls, 1)
        await value.resume()
        XCTAssertEqual(probes.reports.calls, 2)
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testSurfaceLossConcealsPublishedDataBeforeLifecycleCallback() async {
        let probes = DailyLifetimeProbes()
        var active = true
        let value = makeModel(probes, surface: { active })
        await value.load()
        active = false
        assertHidden(value)
        await value.refresh()
        XCTAssertEqual(probes.reports.calls, 1)
        value.suspend()
        active = true
        await value.resume()
        XCTAssertEqual(probes.reports.calls, 2)
    }

    func testSurfaceLossDuringReadStopsRemainingSources() async {
        let probes = DailyLifetimeProbes()
        var active = true
        let gate = DailyLifetimeHeld<Void>()
        hold(probes, area: .report, gate: gate)
        let value = makeModel(probes, surface: { active })
        let task = Task { await value.load() }
        await fulfillment(of: [gate.entered], timeout: 2)
        active = false
        gate.resolve(())
        await task.value
        assertHidden(value)
        XCTAssertEqual(probes.counts, [1, 0, 0, 0, 0, 0])
    }

    func testContextLossHidesDataBeforeCallbackAndInvalidationCannotBeReversed() async {
        let probes = DailyLifetimeProbes()
        var current = true
        let value = makeModel(probes, context: { current })
        await value.load()
        current = false
        assertHidden(value)
        XCTAssertTrue(value.isAccessDenied)
        value.invalidateContext()
        current = true
        await value.resume()
        await value.refresh()
        assertHidden(value)
        XCTAssertEqual(probes.reports.calls, 1)
    }

    func testInvalidContextAndEmptyScopeDoNotQueryRepositories() async {
        let probes = DailyLifetimeProbes()
        await makeModel(probes, context: { false }).load()
        await makeModel(probes, organization: " ").load()
        await makeModel(probes, branch: " ").load()
        await makeModel(probes, surface: { false }).load()
        XCTAssertEqual(probes.counts, [0, 0, 0, 0, 0, 0])
    }

    func testMissingPermissionDoesNotQueryAnySource() async {
        let probes = DailyLifetimeProbes()
        let value = makeModel(probes, permissions: [])
        await value.load()
        assertHidden(value)
        XCTAssertTrue(value.isAccessDenied)
        XCTAssertEqual(probes.counts, [0, 0, 0, 0, 0, 0])
    }

    func testCashReadIsSkippedWithoutPermission() async {
        let probes = DailyLifetimeProbes()
        let value = makeModel(probes, permissions: ["reports.today", "sales.view", "receivables.view", "documents.view"])
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertNil(value.currentCashSession)
        XCTAssertFalse(value.canAccessCash)
        XCTAssertEqual(probes.counts, [1, 0, 1, 1, 1, 1])
    }

    func testWrongReportDateOrExplicitBranchStopsBeforeCashRead() async {
        for report in [BusinessDailyReport(businessDate: "2000-01-01", branchId: "branch_test"),
            BusinessDailyReport(businessDate: BusinessDayFormatter.string(from: DailyLifetimeFixture.day), branchId: "foreign"),
            BusinessDailyReport(businessDate: BusinessDayFormatter.string(from: DailyLifetimeFixture.day), branchId: "")] {
            let probes = DailyLifetimeProbes()
            probes.reports.response = report
            let value = makeModel(probes)
            await value.load()
            assertHidden(value)
            XCTAssertEqual(probes.counts, [1, 0, 0, 0, 0, 0])
        }
    }

    func testOmittedReportBranchAndSaleOrganizationKeepDTOCompatibility() async {
        let probes = DailyLifetimeProbes()
        probes.reports.response = BusinessDailyReport(businessDate: BusinessDayFormatter.string(from: DailyLifetimeFixture.day))
        probes.history.response = BusinessSalesHistoryResponse(sales: [sale(organization: nil)], total: 1, hasMore: false)
        let value = makeModel(probes)
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.todaySales.count, 1)
        XCTAssertEqual(value.pendingReceivables.first?.branchId, nil)
    }

    func testEmptyOrForeignCashSessionCannotEnterAggregate() async {
        for session in [DailyLifetimeFixture.session(id: " "), DailyLifetimeFixture.session(branch: "foreign")] {
            let probes = DailyLifetimeProbes()
            probes.cash.session = session
            let value = makeModel(probes)
            await value.load()
            assertHidden(value)
            XCTAssertEqual(probes.counts, [1, 1, 0, 0, 0, 0])
        }
    }

    func testAuthorizedAbsentCashIsDistinctFromAnUnverifiedSnapshot() async {
        let probes = DailyLifetimeProbes()
        probes.cash.session = nil
        let value = makeModel(probes)
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.cashState, .loaded(nil))
        XCTAssertNil(value.currentCashSession)
    }

    func testHistoryRejectsForeignScopeBlankIDsAndDuplicateRows() async {
        for rows in [[sale(organization: "foreign")], [sale(branch: "foreign")], [sale(id: " ")], [sale(), sale()]] {
            let probes = DailyLifetimeProbes()
            probes.history.response = BusinessSalesHistoryResponse(sales: rows, total: rows.count, hasMore: false)
            let value = makeModel(probes)
            await value.load()
            assertHidden(value)
            XCTAssertEqual(probes.pending.salesCalls, 0)
        }
    }

    func testPendingSalesRejectForeignScopeAndDuplicateIDs() async {
        for rows in [[sale(organization: "foreign")], [sale(branch: "foreign")], [sale(id: "")], [sale(), sale()]] {
            let probes = DailyLifetimeProbes()
            probes.pending.salesResponse = PendingSalesResponse(sales: rows, total: rows.count)
            let value = makeModel(probes)
            await value.load()
            assertHidden(value)
            XCTAssertEqual(probes.pending.receivablesCalls, 0)
        }
    }

    func testReceivablesRejectForeignBranchBlankIdentityAndDuplicateIDs() async {
        let foreign = ReceivableRecord(id: "r", saleId: "s", customerId: "c", customerName: "Cliente", branchId: "foreign",
            status: "open", amount: MoneyAmount(amount: "12.00"), balance: MoneyAmount(amount: "12.00"))
        let blank = ReceivableRecord(id: "r", saleId: "", customerId: "c", customerName: "Cliente",
            status: "open", amount: MoneyAmount(amount: "12.00"), balance: MoneyAmount(amount: "12.00"))
        for rows in [[foreign], [blank], [DailyLifetimeFixture.receivable, DailyLifetimeFixture.receivable]] {
            let probes = DailyLifetimeProbes()
            probes.pending.receivablesResponse = PendingReceivablesResponse(receivables: rows, total: rows.count)
            let value = makeModel(probes)
            await value.load()
            assertHidden(value)
            XCTAssertEqual(probes.pending.documentsCalls, 0)
        }
    }

    func testDocumentsRejectForeignScopeEmptySaleIDsAndDuplicateIdentities() async {
        for rows in [[BusinessDocument(id: "", saleId: "s", type: "internal_ticket", status: "pending")],
            [BusinessDocument(id: "d", saleId: " ", type: "internal_ticket", status: "pending")],
            [BusinessDocument(id: "d", saleId: "s", type: "internal_ticket", status: "pending", organizationId: "foreign")],
            [BusinessDocument(id: "d", saleId: "s", type: "internal_ticket", status: "pending", branchId: "foreign")],
            [DailyLifetimeFixture.document, DailyLifetimeFixture.document]] {
            let probes = DailyLifetimeProbes()
            probes.pending.documentsResponse = PendingDocumentsResponse(documents: rows, total: rows.count)
            let value = makeModel(probes)
            await value.load()
            assertHidden(value)
        }
    }

    func testMissingOrLargerPendingTotalsDoNotClaimCompleteDay() async {
        for total in [nil, 80] as [Int?] {
            let probes = DailyLifetimeProbes()
            probes.pending.salesResponse = PendingSalesResponse(sales: [sale()], total: total)
            let value = makeModel(probes)
            await value.load()
            XCTAssertTrue(value.hasAuthorizedRead)
            XCTAssertFalse(value.hasCompleteSnapshot)
            XCTAssertTrue(value.infoMessage?.contains("no confirma todos") == true)
            XCTAssertEqual(value.pendingSales.count, 1)
        }
    }

    func testHistoryPaginationAndUnknownTotalsCannotClaimCompleteDay() async {
        for response in [BusinessSalesHistoryResponse(sales: [sale()], total: 1, hasMore: true),
            BusinessSalesHistoryResponse(sales: [sale()], total: 120, hasMore: false),
            BusinessSalesHistoryResponse(sales: [sale()], total: nil, hasMore: nil)] {
            let probes = DailyLifetimeProbes()
            probes.history.response = response
            let value = makeModel(probes)
            await value.load()
            XCTAssertTrue(value.hasAuthorizedRead)
            XCTAssertFalse(value.hasCompleteSnapshot)
        }
    }

    func testInvalidTotalsCannotCertifyAggregate() async {
        for area in [DailyLifetimeArea.history, .sales, .receivables, .documents] {
            let probes = DailyLifetimeProbes()
            switch area {
            case .history: probes.history.response = BusinessSalesHistoryResponse(sales: [sale()], total: -1, hasMore: false)
            case .sales: probes.pending.salesResponse = PendingSalesResponse(sales: [sale()], total: 0)
            case .receivables: probes.pending.receivablesResponse = PendingReceivablesResponse(receivables: [DailyLifetimeFixture.receivable], total: -1)
            case .documents: probes.pending.documentsResponse = PendingDocumentsResponse(documents: [DailyLifetimeFixture.document], total: 0)
            default: XCTFail("Unexpected source")
            }
            let value = makeModel(probes)
            await value.load()
            assertHidden(value)
        }
    }

    func testMissingHistoryDoesNotInventCompleteEmptyTodaySales() async {
        let probes = DailyLifetimeProbes()
        let value = makeModel(probes, history: false)
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.hasCompleteSnapshot)
        XCTAssertEqual(probes.history.calls, 0)
    }

    func testVerifiedEmptyAggregateIsNotAnAccessDenial() async {
        let probes = DailyLifetimeProbes()
        probes.pending.empty = true
        probes.history.empty = true
        probes.cash.session = nil
        probes.reports.response = BusinessDailyReport(businessDate: BusinessDayFormatter.string(from: DailyLifetimeFixture.day),
            branchId: "branch_test", salesCount: 0, pendingSalesCount: 0, pendingDocumentsCount: 0)
        let value = makeModel(probes)
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertTrue(value.hasCompleteSnapshot)
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertFalse(value.hasPendingWork)
        XCTAssertTrue(value.infoMessage?.contains("No hay pendientes") == true)
    }

    func testCurrentChildDenialRetiresParentAndStaleChildCannotDenyRecovery() async {
        let probes = DailyLifetimeProbes()
        let value = makeModel(probes)
        await value.load()
        let child = value.makeCashDashboardViewModel(cashRepository: probes.cash)
        child.recordAccessFailure(denied)
        assertHidden(value)
        XCTAssertTrue(value.isAccessDenied)
        await value.load()
        child.recordAccessFailure(denied)
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.isAccessDenied)
    }

    func testSaleChildCannotReadAfterParentGenerationRetires() async {
        let probes = DailyLifetimeProbes()
        let sales = DailyLifetimeSales()
        let value = makeModel(probes)
        await value.load()
        let child = value.makeSaleDetailViewModel(saleId: "sale_test", initialSale: DailyLifetimeFixture.sale,
            salesRepository: sales).makeNativeReadModel()
        value.suspend()
        await child.load()
        XCTAssertEqual(sales.readCalls, 0)
        XCTAssertNil(child.sale)
    }

    func testCancelledChildDenialCannotRetireCurrentParentRead() async {
        let probes = DailyLifetimeProbes()
        let value = makeModel(probes)
        await value.load()
        let child = value.makeCashDashboardViewModel(cashRepository: probes.cash)
        let failure = denied
        let task = Task { child.recordAccessFailure(failure) }
        task.cancel()
        _ = await task.value
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.isAccessDenied)
    }

    func testUnknownSaleChildCannotReadOutsideCurrentRows() async {
        let probes = DailyLifetimeProbes()
        let sales = DailyLifetimeSales()
        let value = makeModel(probes)
        await value.load()
        let child = value.makeSaleDetailViewModel(saleId: "unknown", salesRepository: sales).makeNativeReadModel()
        await child.load()
        XCTAssertEqual(sales.readCalls, 0)
        XCTAssertNil(child.sale)
    }

    func testSaleChildUsesExpectedBranchAndRejectsForeignDetail() async {
        let probes = DailyLifetimeProbes()
        let sales = DailyLifetimeSales()
        sales.response = sale(branch: "foreign")
        let value = makeModel(probes)
        await value.load()
        let child = value.makeSaleDetailViewModel(saleId: "sale_test", salesRepository: sales).makeNativeReadModel()
        await child.load()
        XCTAssertEqual(sales.readCalls, 1)
        XCTAssertNil(child.sale)
    }

    func testReturningFromCurrentChildRequiresAnotherCompleteRead() async {
        let probes = DailyLifetimeProbes()
        let value = makeModel(probes)
        await value.load()
        let generation = value.accessGeneration
        await value.finishChild(generation: generation)
        XCTAssertEqual(probes.counts, [2, 2, 2, 2, 2, 2])
        XCTAssertFalse(value.canPresentResult(from: generation))
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testRetiredChildReturnCannotRestartOrRetireCurrentRead() async {
        let probes = DailyLifetimeProbes()
        let value = makeModel(probes)
        await value.load()
        let old = value.accessGeneration
        await value.refresh()
        let current = value.accessGeneration
        await value.finishChild(generation: old)
        XCTAssertEqual(probes.reports.calls, 2)
        XCTAssertTrue(value.canPresentResult(from: current))
    }
}

private enum DailyLifetimeArea: Int, CaseIterable {
    case report, cash, history, sales, receivables, documents
}

@MainActor
private final class DailyLifetimeProbes {
    let cash = DailyLifetimeCash()
    let reports = DailyLifetimeReports()
    let history = DailyLifetimeHistory()
    let pending = DailyLifetimePending()
    var counts: [Int] { [reports.calls, cash.readCalls, history.calls, pending.salesCalls, pending.receivablesCalls, pending.documentsCalls] }
    func setFailure(_ error: APIError?, area: DailyLifetimeArea) {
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
private enum DailyLifetimeFixture {
    static let day = Date(timeIntervalSince1970: 1789128000)
    static let revisions = BusinessRevisions(catalogRevision: "cat_test", taxConfigurationRevision: "tax_test")
    static func session(id: String = "cash_test", branch: String = "branch_test", status: String = "open", expected: String = "20.00") -> CashSession {
        CashSession(id: id, branchId: branch, status: status, openedAt: nil, closedAt: nil, openingAmount: MoneyAmount(amount: "20.00"), countedAmount: nil, expectedAmount: MoneyAmount(amount: expected))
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
private final class DailyLifetimeHeld<Value> {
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
private final class DailyLifetimeCash: CashRepository {
    var session: CashSession? = DailyLifetimeFixture.session()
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
        return CashSessionResponse(session: DailyLifetimeFixture.session())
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
        return CashMovementResponse(movement: DailyLifetimeFixture.movement, session: DailyLifetimeFixture.session())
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
        return CashSessionResponse(session: DailyLifetimeFixture.session(status: "closed"))
    }

}

@MainActor
private final class DailyLifetimeReports: BusinessDailyReportRepository {
    var calls = 0
    var dates: [String] = []
    var response: BusinessDailyReport?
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
        return BusinessDailyReportResponse(report: response ?? DailyLifetimeFixture.report(date: businessDate))
    }

}

@MainActor
private final class DailyLifetimeHistory: SalesHistoryRepository {
    var calls = 0
    var dates: [Date] = []
    var response: BusinessSalesHistoryResponse?
    var handler: (() async throws -> BusinessSalesHistoryResponse)?
    var failure: APIError?
    var empty = false
    func searchSales(
        organizationId: String,
        request: SalesHistorySearchRequest
    ) async throws -> BusinessSalesHistoryResponse {
        calls += 1
        if let date = request.date { dates.append(date) }
        if let handler { return try await handler() }
        if let response { return response }
        if let failure { throw failure }
        return BusinessSalesHistoryResponse(sales: empty ? [] : [DailyLifetimeFixture.sale], total: empty ? 0 : 1, hasMore: false)
    }

}

@MainActor
private final class DailyLifetimePending: PendingOperationsRepository {
    var salesCalls = 0
    var receivablesCalls = 0
    var documentsCalls = 0
    var salesFailure: APIError?
    var receivablesFailure: APIError?
    var documentsFailure: APIError?
    var empty = false
    var documentsHandler: (() async throws -> PendingDocumentsResponse)?
    var salesHandler: (() async throws -> PendingSalesResponse)?
    var receivablesHandler: (() async throws -> PendingReceivablesResponse)?
    var salesResponse: PendingSalesResponse?
    var receivablesResponse: PendingReceivablesResponse?
    var documentsResponse: PendingDocumentsResponse?
    func pendingSales(
        organizationId: String,
        branchId: String,
        limit: Int
    ) async throws -> PendingSalesResponse {
        salesCalls += 1
        if let salesHandler { return try await salesHandler() }
        if let salesResponse { return salesResponse }
        if let salesFailure { throw salesFailure }
        return PendingSalesResponse(sales: empty ? [] : [DailyLifetimeFixture.sale], total: empty ? 0 : 1)
    }

    func pendingReceivables(
        organizationId: String,
        branchId: String,
        limit: Int
    ) async throws -> PendingReceivablesResponse {
        receivablesCalls += 1
        if let receivablesHandler { return try await receivablesHandler() }
        if let receivablesResponse { return receivablesResponse }
        if let receivablesFailure { throw receivablesFailure }
        return PendingReceivablesResponse(receivables: empty ? [] : [DailyLifetimeFixture.receivable], total: empty ? 0 : 1)
    }

    func pendingDocuments(
        organizationId: String,
        branchId: String,
        limit: Int
    ) async throws -> PendingDocumentsResponse {
        documentsCalls += 1
        if let documentsResponse { return documentsResponse }
        if let documentsHandler { return try await documentsHandler() }
        if let documentsFailure { throw documentsFailure }
        return PendingDocumentsResponse(documents: empty ? [] : [DailyLifetimeFixture.document], total: empty ? 0 : 1)
    }

}

@MainActor
private final class DailyLifetimeSales: SalesRepository {
    var readCalls = 0
    var response = DailyLifetimeFixture.sale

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
        readCalls += 1
        return BusinessSaleDetailResponse(sale: response)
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
private final class DailyLifetimeReceivables: ReceivablesRepository {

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
final class BusinessDailyCashReadBoundaryTests: XCTestCase {
    private var directories: [URL] = []
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    override func tearDown() async throws {
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
        directories = []
        try await super.tearDown()
    }
    private func setup() throws -> (DailyLifetimeProbes, CashReadBoundaryRepository, SaleCommandOutcomeStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.append(directory)
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "cash-read-test")
        let probes = DailyLifetimeProbes()
        return (probes, CashReadBoundaryRepository(base: probes.cash, store: store), store, directory)
    }
    private func model(_ probes: DailyLifetimeProbes, _ cash: CashReadBoundaryRepository,
                       permissions: Set<String> = ["*"], context: @escaping () -> Bool = { true },
                       surface: @escaping () -> Bool = { true }) -> DailyClosureViewModel {
        DailyClosureViewModel(organizationId: "org_test", branchId: "branch_test",
            revisions: DailyLifetimeFixture.revisions, effectivePermissions: permissions,
            pendingRepository: probes.pending, dailyReportRepository: probes.reports, cashRepository: cash,
            historyRepository: probes.history, businessDate: DailyLifetimeFixture.day)
            .makeNativeDailyModel(isContextCurrent: context, isSurfaceActive: surface)
    }
    private func hidden(_ value: DailyClosureViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(value.hasAuthorizedRead, file: file, line: line)
        XCTAssertFalse(value.hasCompleteSnapshot, file: file, line: line)
        XCTAssertNil(value.report, file: file, line: line); XCTAssertNil(value.currentCashSession, file: file, line: line)
        XCTAssertTrue(value.todaySales.isEmpty, file: file, line: line)
        XCTAssertTrue(value.pendingSales.isEmpty, file: file, line: line)
        XCTAssertTrue(value.pendingReceivables.isEmpty, file: file, line: line)
        XCTAssertTrue(value.pendingDocuments.isEmpty, file: file, line: line)
        XCTAssertNil(value.infoMessage, file: file, line: line)
        XCTAssertFalse(value.canPresentResult(from: value.accessGeneration), file: file, line: line)
    }
    private func hold(_ probes: DailyLifetimeProbes, area: DailyLifetimeArea, gate: DailyLifetimeHeld<Void>) {
        switch area {
        case .report: probes.reports.handler = { date in
            try await gate.value(); return .init(report: DailyLifetimeFixture.report(date: date)) }
        case .cash: probes.cash.readHandler = {
            try await gate.value(); return .init(session: DailyLifetimeFixture.session()) }
        case .history: probes.history.handler = {
            try await gate.value(); return .init(sales: [DailyLifetimeFixture.sale], total: 1, hasMore: false) }
        case .sales: probes.pending.salesHandler = {
            try await gate.value(); return .init(sales: [DailyLifetimeFixture.sale], total: 1) }
        case .receivables: probes.pending.receivablesHandler = {
            try await gate.value(); return .init(receivables: [DailyLifetimeFixture.receivable], total: 1) }
        case .documents: probes.pending.documentsHandler = {
            try await gate.value(); return .init(documents: [DailyLifetimeFixture.document], total: 1) }
        }
    }

    func testStableCashBoundaryPublishesWholeDayWithoutWritingJournal() async throws {
        let (probes, cash, store, _) = try setup(); let value = model(probes, cash)
        hidden(value); XCTAssertEqual(probes.counts, [0, 0, 0, 0, 0, 0])
        let snapshot = try store.cashSnapshot(organizationId: "org_test", branchId: "branch_test")
        await value.resume()
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.hasCompleteSnapshot)
        XCTAssertNotNil(value.report); XCTAssertNotNil(value.currentCashSession)
        XCTAssertEqual(probes.counts, [1, 1, 1, 1, 1, 1]); XCTAssertEqual(cash.mutationCalls, 0)
        XCTAssertEqual(try store.cashSnapshot(organizationId: "org_test", branchId: "branch_test"), snapshot)
    }

    func testPendingCashCannotCertifyDayOrBeClearedByRefreshAndReconstruction() async throws {
        let (probes, cash, store, directory) = try setup(); try cashBoundaryCycle(store, completed: false)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let bytes = try Data(contentsOf: file)
        for _ in 0..<2 {
            cash.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "cash-read-test")
            let value = model(probes, cash); await value.resume(); await value.refresh()
            hidden(value); XCTAssertNotNil(value.cashOutcomeReadMessage); XCTAssertFalse(value.isAccessDenied)
        }
        XCTAssertEqual(probes.counts, [0, 0, 0, 0, 0, 0]); XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testCompletedCashCycleHidesEveryAggregateUntilFreshRead() async throws {
        let (probes, cash, store, _) = try setup(); let value = model(probes, cash); await value.resume()
        let generation = value.accessGeneration
        try cashBoundaryCycle(store); hidden(value); XCTAssertNotNil(value.cashOutcomeReadMessage)
        XCTAssertTrue(value.canKeepChildContext(from: generation))
        await value.refresh()
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.hasCompleteSnapshot)
        XCTAssertFalse(value.canKeepChildContext(from: generation)); XCTAssertEqual(probes.counts, [2, 2, 2, 2, 2, 2])
    }

    func testCashChangeAtEachAggregateAwaitRejectsSuccessAndStopsFollowingReads() async throws {
        for area in DailyLifetimeArea.allCases {
            let (probes, cash, store, _) = try setup(); let value = model(probes, cash)
            let gate = DailyLifetimeHeld<Void>(); hold(probes, area: area, gate: gate)
            let task = Task { await value.resume() }; await fulfillment(of: [gate.entered], timeout: 2)
            try cashBoundaryCycle(store); gate.resolve(()); await task.value
            hidden(value); XCTAssertFalse(value.isLoading); XCTAssertFalse(value.isAccessDenied)
            XCTAssertEqual(probes.counts, (0..<6).map { $0 <= area.rawValue ? 1 : 0 })
        }
    }

    func testCashChangeAtEachAggregateAwaitDiscardsOldDenial() async throws {
        for area in DailyLifetimeArea.allCases {
            let (probes, cash, store, _) = try setup(); let value = model(probes, cash)
            let gate = DailyLifetimeHeld<Void>(); hold(probes, area: area, gate: gate)
            let task = Task { await value.resume() }; await fulfillment(of: [gate.entered], timeout: 2)
            try cashBoundaryCycle(store); gate.fail(forbidden); await task.value
            hidden(value); XCTAssertFalse(value.isAccessDenied); XCTAssertFalse(value.isLoading)
            XCTAssertEqual(probes.counts, (0..<6).map { $0 <= area.rawValue ? 1 : 0 })
        }
    }

    func testCurrentDenialStillRevokesDailyAccess() async throws {
        for area in DailyLifetimeArea.allCases {
            let (probes, cash, _, _) = try setup(); probes.setFailure(forbidden, area: area)
            let value = model(probes, cash); await value.resume()
            hidden(value); XCTAssertTrue(value.isAccessDenied)
        }
    }

    func testCashStoreReplacementDuringAggregateCannotPublishOrDeny() async throws {
        for error in [false, true] {
            let (probes, cash, _, directory) = try setup(); let value = model(probes, cash)
            let gate = DailyLifetimeHeld<Void>(); hold(probes, area: .documents, gate: gate)
            let task = Task { await value.resume() }; await fulfillment(of: [gate.entered], timeout: 2)
            cash.commandOutcomeStore = error ? nil : SaleCommandOutcomeStore(directory: directory, namespace: "cash-read-test")
            if error { gate.fail(forbidden) } else { gate.resolve(()) }; await task.value
            hidden(value); XCTAssertFalse(value.isAccessDenied)
        }
    }

    func testNilCashStoreUpgradeRequiresNewNativeModel() async throws {
        let (probes, cash, store, _) = try setup(); cash.commandOutcomeStore = nil
        let value = model(probes, cash); await value.resume(); XCTAssertTrue(value.hasAuthorizedRead)
        cash.commandOutcomeStore = store; hidden(value); await value.refresh(); hidden(value)
        let replacement = model(probes, cash); await replacement.resume(); XCTAssertTrue(replacement.hasAuthorizedRead)
    }

    func testUnavailableOrCorruptCashRecordFailsBeforeFirstRead() async throws {
        for corrupt in [false, true] {
            let (probes, cash, store, directory) = try setup()
            if corrupt {
                try cashBoundaryCycle(store)
                let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
                try Data("invalid record".utf8).write(to: file)
            } else { cash.commandOutcomeStore = SaleCommandOutcomeStore(directory: nil, namespace: "cash-read-test") }
            let value = model(probes, cash); await value.resume(); hidden(value)
            XCTAssertEqual(probes.counts, [0, 0, 0, 0, 0, 0]); XCTAssertNotNil(value.cashOutcomeReadMessage)
        }
    }

    func testOtherCashScopesDoNotInvalidateVerifiedDay() async throws {
        let (probes, cash, store, directory) = try setup(); let value = model(probes, cash); await value.resume()
        try cashBoundaryCycle(store, completed: false, organization: "other_org")
        try cashBoundaryCycle(store, completed: false, branch: "other_branch")
        try cashBoundaryCycle(SaleCommandOutcomeStore(directory: directory, namespace: "other_namespace"), completed: false)
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.hasCompleteSnapshot)
        XCTAssertEqual(probes.counts, [1, 1, 1, 1, 1, 1])
    }

    func testDailyWithoutCashReadPermissionDoesNotDependOnCashJournal() async throws {
        let (probes, cash, store, _) = try setup(); try cashBoundaryCycle(store, completed: false)
        let value = model(probes, cash, permissions: ["reports.today"]); await value.resume()
        XCTAssertFalse(value.canViewCash); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.hasCompleteSnapshot)
        XCTAssertEqual(cash.readCalls, 0); XCTAssertNotNil(value.report); XCTAssertNil(value.cashOutcomeReadMessage)
        cash.commandOutcomeStore = nil; XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testEnteredCashChildKeepsItsOwnerWhileParentSummaryIsHiddenAndReloadsOnReturn() async throws {
        let (probes, cash, store, _) = try setup(); let value = model(probes, cash); await value.resume()
        let generation = value.accessGeneration
        let child = value.makeCashDashboardViewModel(cashRepository: cash).makeNativeCashModel(); await child.resume()
        child.movementAmount = "2.00"; child.movementNote = "Test movement"; child.prepareMovementConfirmation()
        let held = DailyLifetimeHeld<CashMovementResponse>(); probes.cash.movementHandler = { try await held.value() }
        let task = Task { await child.registerMovement() }; await fulfillment(of: [held.entered], timeout: 2)
        hidden(value); XCTAssertTrue(value.canKeepChildContext(from: generation)); XCTAssertTrue(child.contextIsCurrent)
        XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        held.resolve(.init(movement: DailyLifetimeFixture.movement, session: DailyLifetimeFixture.session()))
        await task.value
        XCTAssertNotNil(child.lastMovement); XCTAssertFalse(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        hidden(value); await value.finishChild(generation: generation)
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(probes.reports.calls, 2)
        XCTAssertFalse(child.contextIsCurrent)
    }

    func testEnteredCashChildCanOpenAndCloseWithoutSelfRevoking() async throws {
        for opening in [true, false] {
            let (probes, cash, store, _) = try setup()
            if opening { probes.cash.session = nil }
            probes.cash.closeHandler = { .init(session: CashSession(id: "cash_test", branchId: "branch_test", status: "closed",
                openedAt: nil, closedAt: nil, openingAmount: MoneyAmount(amount: "20.00"), countedAmount: MoneyAmount(amount: "20.00"))) }
            let value = model(probes, cash); await value.resume(); let generation = value.accessGeneration
            let child = value.makeCashDashboardViewModel(cashRepository: cash).makeNativeCashModel(); await child.resume()
            if opening { child.openingAmount = "20.00"; await child.openCash() }
            else { child.countedAmount = "20.00"; child.prepareCloseConfirmation(); await child.closeCash() }
            XCTAssertEqual(cash.mutationCalls, 1); XCTAssertNotNil(child.successMessage)
            XCTAssertFalse(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
            hidden(value); XCTAssertTrue(value.canKeepChildContext(from: generation))
            await value.finishChild(generation: generation); XCTAssertTrue(value.hasAuthorizedRead)
        }
    }

    func testNewChildCannotEnterFromStaleAggregateOrUnknownReceivable() async throws {
        let (probes, cash, store, _) = try setup(); let value = model(probes, cash); await value.resume()
        let repo = DailyLifetimeReceivables()
        let unknown = ReceivableRecord(id: "unknown", saleId: "sale_test", customerId: "customer_test", status: "open", amount: MoneyAmount(amount: "12.00"))
        let collection = value.makeReceivableCollectionViewModel(receivable: unknown, cashRepository: cash,
            receivablesRepository: repo).makeNativeCollectionModel()
        await collection.resume(); XCTAssertNil(collection.currentReceivable)
        try cashBoundaryCycle(store)
        let reads = cash.readCalls
        let child = value.makeCashDashboardViewModel(cashRepository: cash).makeNativeCashModel(); await child.resume()
        XCTAssertFalse(child.contextIsCurrent); XCTAssertEqual(cash.readCalls, reads)
        child.openingAmount = "0.00"; await child.openCash(); XCTAssertEqual(cash.mutationCalls, 0)
    }

    func testRetirementAndContextChangeRevokeEnteredChildAndIgnoreOldReturn() async throws {
        for action in [0, 1, 2, 3] {
            let (probes, cash, _, _) = try setup(); var context = true, surface = true
            let value = model(probes, cash, context: { context }, surface: { surface }); await value.resume()
            let generation = value.accessGeneration
            let child = value.makeCashDashboardViewModel(cashRepository: cash).makeNativeCashModel()
            switch action { case 0: value.suspend(); case 1: value.invalidateContext(); case 2: context = false; default: surface = false }
            XCTAssertFalse(value.canKeepChildContext(from: generation)); XCTAssertFalse(child.contextIsCurrent)
            await value.finishChild(generation: generation); XCTAssertEqual(probes.reports.calls, 1)
            hidden(value)
        }
    }

    func testUncertainChildOperationStaysPendingAfterReturningToDaily() async throws {
        let (probes, cash, store, _) = try setup(); let value = model(probes, cash); await value.resume()
        let generation = value.accessGeneration
        let child = value.makeCashDashboardViewModel(cashRepository: cash).makeNativeCashModel(); await child.resume()
        probes.cash.movementFailure = APIError.transport("Offline")
        child.movementAmount = "2.00"; child.movementNote = "Test movement"; child.prepareMovementConfirmation()
        await child.registerMovement(); hidden(value)
        await value.finishChild(generation: generation); await value.refresh(); hidden(value)
        XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        XCTAssertEqual(cash.mutationCalls, 1); XCTAssertEqual(probes.reports.calls, 1)
    }
}
