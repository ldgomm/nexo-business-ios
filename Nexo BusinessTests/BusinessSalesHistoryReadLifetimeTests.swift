import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSalesHistoryReadLifetimeTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: "forbidden", message: "private response", requestId: "test")

    func testInitialStateDoesNotClaimEmptyHistoryOrAllowSelection() {
        let f = HistoryReadFixture()
        hidden(f.model)
        XCTAssertFalse(f.model.select(HistoryReadData.sale()))
        XCTAssertNil(f.model.makeSelectedSaleDetailViewModel(salesRepository: HistoryReadSaleRepository()))
    }
    func testOwnReadPreservesFiltersScopeCountsAndBackendRows() async {
        let f = HistoryReadFixture()
        f.model.query = "  cliente  "
        f.model.selectedStatus = .confirmed
        f.model.useDateFilter = true
        let date = f.model.selectedDate
        f.history.response = .init(sales: [HistoryReadData.sale()], total: 87, hasMore: true)
        await f.model.load()
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertEqual(f.history.organizations, ["org_history"])
        XCTAssertEqual(f.history.requests.first?.query, "cliente")
        XCTAssertEqual(f.history.requests.first?.branchId, "branch_history")
        XCTAssertEqual(f.history.requests.first?.status, .confirmed)
        XCTAssertEqual(f.history.requests.first?.date, date)
        XCTAssertEqual(f.history.requests.first?.limit, 25)
        XCTAssertEqual(f.model.total, 87)
        XCTAssertEqual(f.model.hasMore, true)
        XCTAssertEqual(f.model.sales.first?.totals.grandTotal.amount, "12.00")
    }
    func testAuthorizedEmptyReadIsDistinctFromUnverifiedRead() async {
        let f = HistoryReadFixture()
        f.history.response = .init(sales: [], total: 0, hasMore: false)
        await f.model.load()
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertTrue(f.model.sales.isEmpty)
        XCTAssertEqual(f.model.total, 0)
        XCTAssertNotNil(f.model.infoMessage)
    }
    func testMissingPermissionMakesNoReadAndPreservesHumanMessage() async {
        let f = HistoryReadFixture(permissions: [])
        await f.model.load()
        hidden(f.model)
        XCTAssertTrue(f.history.requests.isEmpty)
        XCTAssertEqual(f.model.errorMessage, "No tienes permiso para consultar ventas.")
    }
    func testMissingOrganizationOrBranchCannotRead() async {
        for ids in [("", "branch_history"), ("org_history", " \n ")] {
            let f = HistoryReadFixture(organization: ids.0, branch: ids.1)
            await f.model.load()
            hidden(f.model)
            XCTAssertTrue(f.history.requests.isEmpty)
        }
    }
    func testForeignScopeBlankAndDuplicateIdsCannotPublish() async {
        for rows in [[HistoryReadData.sale(organization: "foreign")],
                     [HistoryReadData.sale(branch: "foreign")], [HistoryReadData.sale(id: " ")],
                     [HistoryReadData.sale(), HistoryReadData.sale()]] {
            let f = HistoryReadFixture()
            f.history.response = .init(sales: rows)
            await f.model.load()
            hidden(f.model)
            XCTAssertNotNil(f.model.errorMessage)
            XCTAssertTrue(f.documents.electronicCalls.isEmpty)
        }
    }
    func testOptionalOrganizationRetainsExistingScopedResponseContract() async {
        let f = HistoryReadFixture()
        f.history.response = .init(sales: [HistoryReadData.sale(organization: nil)])
        await f.model.load()
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertNil(f.model.sales.first?.organizationId)
    }
    func testRefreshImmediatelyConcealsRowsDocumentsCountersAndSelection() async {
        let f = HistoryReadFixture()
        f.history.response = .init(sales: [HistoryReadData.sale(document: HistoryReadData.document)], total: 1, hasMore: false)
        await f.model.load()
        XCTAssertTrue(f.model.select(f.model.sales[0]))
        let held = HistoryReadHeld<BusinessSalesHistoryResponse>()
        f.history.handler = { try await held.value() }
        let task = Task { await f.model.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        hidden(f.model)
        XCTAssertTrue(f.model.isLoading)
        held.resolve(.init(sales: []))
        await task.value
    }
    func testEachFilterChangeRetiresVisibleReadImmediately() async {
        let f = HistoryReadFixture()
        let edits: [(SalesHistoryViewModel) -> Void] = [
            { $0.query = "next" }, { $0.selectedStatus = .closed },
            { $0.useDateFilter = true }, { $0.selectedDate = Date(timeIntervalSince1970: 123) }]
        for edit in edits {
            await f.model.load()
            let generation = f.model.accessGeneration
            edit(f.model)
            hidden(f.model)
            XCTAssertNotEqual(f.model.accessGeneration, generation)
        }
    }
    func testLateReadCannotPublishAfterFilterChange() async {
        let f = HistoryReadFixture()
        let held = HistoryReadHeld<BusinessSalesHistoryResponse>()
        f.history.handler = { try await held.value() }
        let task = Task { await f.model.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        f.model.query = "new filter"
        held.resolve(.init(sales: [HistoryReadData.sale()], total: 1))
        await task.value
        hidden(f.model)
        XCTAssertFalse(f.model.isLoading)
    }
    func testReplacementReadKeepsNewRowsAfterLateSuccess() async {
        let f = HistoryReadFixture()
        let held = HistoryReadHeld<BusinessSalesHistoryResponse>()
        f.history.handler = { try await held.value() }
        let old = Task { await f.model.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        f.history.handler = nil
        f.history.response = .init(sales: [HistoryReadData.sale(id: "new")])
        await f.model.load()
        held.resolve(.init(sales: [HistoryReadData.sale(id: "old")]))
        await old.value
        XCTAssertEqual(f.model.sales.map(\.id), ["new"])
    }
    func testLateDenialCannotRevokeReplacementOrNotifyParent() async {
        var denials = 0
        let f = HistoryReadFixture(onDenied: { _ in denials += 1 })
        let held = HistoryReadHeld<BusinessSalesHistoryResponse>()
        f.history.handler = { try await held.value() }
        let old = Task { await f.model.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        f.history.handler = nil
        await f.model.load()
        held.fail(forbidden)
        await old.value
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertEqual(denials, 0)
    }
    func testOldCompletionCannotClearReplacementLoadingState() async {
        let f = HistoryReadFixture()
        let first = HistoryReadHeld<BusinessSalesHistoryResponse>(), second = HistoryReadHeld<BusinessSalesHistoryResponse>()
        f.history.handler = { try await first.value() }
        let old = Task { await f.model.load() }
        await fulfillment(of: [first.entered], timeout: 2)
        f.history.handler = { try await second.value() }
        let next = Task { await f.model.load() }
        await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(.init(sales: []))
        await old.value
        XCTAssertTrue(f.model.isLoading)
        second.resolve(.init(sales: []))
        await next.value
        XCTAssertFalse(f.model.isLoading)
        XCTAssertTrue(f.model.hasAuthorizedRead)
    }
    func testDateFallbackUsesCapturedQueryAndUnchangedStatus() async {
        let f = HistoryReadFixture()
        f.model.query = "invoice"
        f.model.selectedStatus = .closed
        f.model.useDateFilter = true
        var calls = 0
        f.history.handler = {
            calls += 1
            return .init(sales: calls == 1 ? [] : [HistoryReadData.sale()])
        }
        await f.model.load()
        XCTAssertEqual(f.history.requests.count, 2)
        XCTAssertNotNil(f.history.requests[0].date)
        XCTAssertNil(f.history.requests[1].date)
        XCTAssertEqual(f.history.requests.map(\.query), ["invoice", "invoice"])
        XCTAssertEqual(f.history.requests.map(\.status), [.closed, .closed])
        XCTAssertTrue(f.model.infoMessage?.contains("fuera de la fecha") == true)
    }
    func testRetiredFirstReadCannotStartDateFallback() async {
        let f = HistoryReadFixture()
        f.model.query = "invoice"; f.model.useDateFilter = true
        let held = HistoryReadHeld<BusinessSalesHistoryResponse>()
        f.history.handler = { try await held.value() }
        let task = Task { await f.model.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        f.model.suspend()
        held.resolve(.init(sales: []))
        await task.value
        XCTAssertEqual(f.history.requests.count, 1)
        hidden(f.model)
    }
    func testIdentityAndCountersStayHiddenDuringDocumentHydration() async {
        let f = HistoryReadFixture(permissions: ["*"])
        f.history.response = .init(sales: [HistoryReadData.sale(documentStatus: "AUTHORIZED")], total: 9)
        let held = HistoryReadHeld<BusinessElectronicDocumentsResponse>()
        f.documents.electronicHandler = { _ in try await held.value() }
        let task = Task { await f.model.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        hidden(f.model)
        held.resolve(.init(documents: [HistoryReadData.document]))
        await task.value
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertEqual(f.model.total, 9)
        XCTAssertEqual(f.model.primaryDocument(for: f.model.sales[0])?.id, HistoryReadData.document.id)
    }
    func testEveryIdentityDenialClearsAndPropagatesOnce() async {
        for error in [forbidden, APIError.missingAccessToken,
                      APIError.server(statusCode: 401, code: "unauthorized", message: "private", requestId: nil)] {
            var callbacks = 0
            let f = HistoryReadFixture(onDenied: { _ in callbacks += 1 })
            await f.model.load()
            f.history.handler = { throw error }
            await f.model.load()
            hidden(f.model)
            XCTAssertTrue(f.model.isAccessDenied)
            XCTAssertEqual(callbacks, 1)
        }
    }
    func testDocumentDenialCannotFallbackOrPublishSales() async {
        let f = HistoryReadFixture(permissions: ["*"])
        f.history.response = .init(sales: [HistoryReadData.sale(documentStatus: "AUTHORIZED")])
        let error = forbidden
        f.documents.electronicHandler = { _ in throw error }
        await f.model.load()
        hidden(f.model)
        XCTAssertTrue(f.model.isAccessDenied)
        XCTAssertEqual(f.documents.electronicCalls, ["sale_history"])
        XCTAssertTrue(f.documents.legacyCalls.isEmpty)
    }
    func testTransportFailureDoesNotReusePreviousRowsOrExposeRawMessage() async {
        let f = HistoryReadFixture()
        await f.model.load()
        f.history.handler = { throw APIError.transport("private customer transport detail") }
        await f.model.load()
        hidden(f.model)
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertNotNil(f.model.errorMessage)
        XCTAssertFalse(f.model.errorMessage?.contains("private") == true)
    }
    func testDocumentTransportFallbackRetainsExistingWarningAndFreshRows() async {
        let f = HistoryReadFixture(permissions: ["*"])
        f.history.response = .init(sales: [HistoryReadData.sale(documentStatus: "AUTHORIZED")])
        f.documents.electronicHandler = { _ in throw APIError.transport("offline") }
        await f.model.load()
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertEqual(f.model.sales.count, 1)
        XCTAssertNotNil(f.model.infoMessage)
        XCTAssertEqual(f.documents.legacyCalls, ["sale_history"])
        XCTAssertNil(f.model.primaryDocument(for: f.model.sales[0]))
    }
    func testCancellationDuringHistoryReadCannotStartHydration() async {
        let f = HistoryReadFixture(permissions: ["*"])
        let held = HistoryReadHeld<BusinessSalesHistoryResponse>()
        f.history.handler = { try await held.value() }
        let task = Task { await f.model.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel()
        held.resolve(.init(sales: [HistoryReadData.sale(documentStatus: "AUTHORIZED")]))
        await task.value
        hidden(f.model)
        XCTAssertTrue(f.documents.electronicCalls.isEmpty)
        XCTAssertNil(f.model.errorMessage)
    }
    func testCancellationDuringDocumentReadCannotContinueOrUseFallback() async {
        let f = HistoryReadFixture(permissions: ["*"])
        f.history.response = .init(sales: [HistoryReadData.sale(documentStatus: "AUTHORIZED"), HistoryReadData.sale(id: "second", documentStatus: "AUTHORIZED")])
        let held = HistoryReadHeld<BusinessElectronicDocumentsResponse>()
        f.documents.electronicHandler = { _ in try await held.value() }
        let task = Task { await f.model.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel()
        held.resolve(.init(documents: []))
        await task.value
        hidden(f.model)
        XCTAssertEqual(f.documents.electronicCalls.count, 1)
        XCTAssertTrue(f.documents.legacyCalls.isEmpty)
    }
    func testCancellationErrorFromRepositoryCannotBecomeTransportFallback() async {
        let f = HistoryReadFixture(permissions: ["*"])
        f.history.response = .init(sales: [HistoryReadData.sale(documentStatus: "AUTHORIZED")])
        f.documents.electronicHandler = { _ in throw CancellationError() }
        await f.model.load()
        hidden(f.model)
        XCTAssertTrue(f.documents.legacyCalls.isEmpty)
        XCTAssertNil(f.model.errorMessage)
    }
    func testSuspendResumeRequiresFreshReadDespiteRecentResult() async {
        let f = HistoryReadFixture()
        await f.model.load()
        f.model.suspend()
        hidden(f.model)
        await f.model.load()
        XCTAssertEqual(f.history.requests.count, 1)
        await f.model.resume()
        XCTAssertEqual(f.history.requests.count, 2)
        XCTAssertTrue(f.model.hasAuthorizedRead)
    }
    func testSuspensionDuringHydrationStopsRemainingDocuments() async {
        let f = HistoryReadFixture(permissions: ["*"])
        f.history.response = .init(sales: [HistoryReadData.sale(documentStatus: "AUTHORIZED")])
        let held = HistoryReadHeld<BusinessElectronicDocumentsResponse>()
        f.documents.electronicHandler = { _ in try await held.value() }
        let task = Task { await f.model.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        f.model.suspend()
        held.fail(forbidden)
        await task.value
        hidden(f.model)
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertTrue(f.documents.legacyCalls.isEmpty)
    }
    func testParentContextLossConcealsSnapshotBeforeLifecycleCallback() async {
        var current = true
        let f = HistoryReadFixture(context: { current })
        await f.model.load()
        current = false
        hidden(f.model)
        XCTAssertFalse(f.model.select(HistoryReadData.sale()))
    }
    func testPermanentContextInvalidationCannotResumeOldInstance() async {
        let f = HistoryReadFixture()
        await f.model.load()
        f.model.invalidateContext()
        await f.model.resume()
        hidden(f.model)
        XCTAssertEqual(f.history.requests.count, 1)
    }
    func testRepeatedResumeDoesNotDuplicatePendingRead() async {
        let f = HistoryReadFixture()
        let held = HistoryReadHeld<BusinessSalesHistoryResponse>()
        f.history.handler = { try await held.value() }
        let task = Task { await f.model.resume() }
        await fulfillment(of: [held.entered], timeout: 2)
        await f.model.resume()
        XCTAssertEqual(f.history.requests.count, 1)
        held.resolve(.init(sales: []))
        await task.value
    }
    func testSelectionRequiresExactCurrentRowAndOnlyOneDestination() async {
        let f = HistoryReadFixture()
        await f.model.load()
        XCTAssertFalse(f.model.select(HistoryReadData.sale(status: "closed")))
        XCTAssertFalse(f.model.select(HistoryReadData.sale(id: "foreign")))
        XCTAssertTrue(f.model.select(f.model.sales[0]))
        XCTAssertFalse(f.model.select(f.model.sales[0]))
        XCTAssertTrue(f.model.canPresentSelection(generation: f.model.accessGeneration))
        XCTAssertFalse(f.model.canPresentSelection(generation: f.model.accessGeneration + 1))
    }
    func testUnknownRowsCannotRetrieveEmbeddedDocuments() async {
        let f = HistoryReadFixture()
        await f.model.load()
        XCTAssertNil(f.model.primaryDocument(for: HistoryReadData.sale(id: "foreign", document: HistoryReadData.document)))
    }
    func testChildReceiptCannotChangeSelectedSaleOrScope() async {
        let f = HistoryReadFixture()
        f.history.response = .init(sales: [HistoryReadData.sale(), HistoryReadData.sale(id: "second")])
        await f.model.load()
        XCTAssertTrue(f.model.select(f.model.sales.first(where: { $0.id == "sale_history" })!))
        let epoch = f.model.accessGeneration
        XCTAssertFalse(f.model.applySaleUpdate(HistoryReadData.sale(id: "second"), generation: epoch))
        XCTAssertFalse(f.model.applySaleUpdate(HistoryReadData.sale(organization: "foreign"), generation: epoch))
        XCTAssertFalse(f.model.applySaleUpdate(HistoryReadData.sale(branch: "foreign"), generation: epoch))
        XCTAssertFalse(f.model.applySaleUpdate(HistoryReadData.sale(), generation: epoch + 1))
        XCTAssertTrue(f.model.applySaleUpdate(HistoryReadData.sale(status: "closed"), generation: epoch))
        XCTAssertEqual(f.model.selectedSale?.status, "closed")
        XCTAssertTrue(f.model.canPresentSelection(generation: epoch))
    }
    func testReturningFromChildRequiresNewReadAndRetiresReceipts() async {
        let f = HistoryReadFixture()
        await f.model.load()
        XCTAssertTrue(f.model.select(f.model.sales[0]))
        let epoch = f.model.accessGeneration
        XCTAssertTrue(f.model.finishSelection())
        hidden(f.model)
        XCTAssertFalse(f.model.applySaleUpdate(HistoryReadData.sale(), generation: epoch))
        await f.model.resume()
        XCTAssertEqual(f.history.requests.count, 2)
    }
    func testOldChildDenialCannotRevokeNewHistoryRead() async {
        let f = HistoryReadFixture()
        await f.model.load()
        XCTAssertTrue(f.model.select(f.model.sales[0]))
        let repo = HistoryReadSaleRepository()
        let child = f.model.makeSelectedSaleDetailViewModel(salesRepository: repo)!
        await f.model.load()
        repo.readFailure = forbidden
        await child.load()
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertTrue(f.model.hasAuthorizedRead)
    }
    func testCurrentChildDenialConcealsAllHistoryState() async {
        let f = HistoryReadFixture()
        await f.model.load()
        XCTAssertTrue(f.model.select(f.model.sales[0]))
        let repo = HistoryReadSaleRepository()
        let child = f.model.makeSelectedSaleDetailViewModel(salesRepository: repo)!
        repo.readFailure = forbidden
        await child.load()
        hidden(f.model)
        XCTAssertTrue(f.model.isAccessDenied)
    }
    func testFreshRecoveryCannotReviveOldSelection() async {
        let f = HistoryReadFixture()
        await f.model.load()
        XCTAssertTrue(f.model.select(f.model.sales[0]))
        let epoch = f.model.accessGeneration
        XCTAssertTrue(f.model.recordAccessFailure(forbidden))
        await f.model.load()
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertFalse(f.model.hasSelection)
        XCTAssertFalse(f.model.canPresentSelection(generation: epoch))
    }
    func testSuspensionCancelsDebouncedSearch() async {
        let f = HistoryReadFixture()
        f.model.query = "private query"
        f.model.scheduleSearch()
        f.model.suspend()
        try? await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(f.history.requests.isEmpty)
        XCTAssertEqual(f.model.query, "")
    }
    func testAlreadyCancelledTaskCannotStartAnyRead() async {
        let f = HistoryReadFixture()
        let held = HistoryReadHeld<Bool>()
        let task = Task {
            _ = try? await held.value()
            await f.model.load()
        }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(true)
        await task.value
        XCTAssertTrue(f.history.requests.isEmpty)
        hidden(f.model)
    }

    func testLegacyTransportCacheRetainsPresentationWithoutGrantingReadOrSelection() async {
        let history = HistoryReadRepository()
        history.response = .init(sales: [HistoryReadData.sale(document: HistoryReadData.document)], total: 19, hasMore: true)
        let model = legacyHistory(history)
        await model.load()
        let row = model.sales[0], generation = model.accessGeneration
        XCTAssertTrue(model.select(row))
        let held = HistoryReadHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }
        let refresh = Task { await model.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        hidden(model)
        held.fail(APIError.transport("private transport response"))
        await refresh.value
        history.handler = { throw APIError.transport("private transport response") }
        for _ in 0..<2 {
            XCTAssertFalse(model.hasAuthorizedRead)
            XCTAssertFalse(model.isAccessDenied)
            XCTAssertEqual(model.sales, [row])
            XCTAssertEqual(model.total, 19)
            XCTAssertEqual(model.hasMore, true)
            XCTAssertEqual(model.primaryDocumentBySaleId[row.id]?.id, HistoryReadData.document.id)
            XCTAssertNotNil(model.errorMessage)
            XCTAssertFalse(model.errorMessage?.contains("private transport response") ?? false)
            XCTAssertFalse(model.select(row))
            XCTAssertFalse(model.applySaleUpdate(row, generation: generation))
            XCTAssertFalse(model.applySaleUpdate(row))
            XCTAssertNil(model.makeSelectedSaleDetailViewModel(salesRepository: HistoryReadSaleRepository()))
            await model.load()
        }
        history.handler = nil
        await model.loadIfNeeded()
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(model.hasSelection)
        XCTAssertFalse(model.canPresentSelection(generation: generation))
    }
    func testLegacyLateTransportCannotRestoreRetiredOrReplacedCache() async {
        for action in ["filter", "denial", "suspend", "invalidate", "cancel", "replace"] {
            let history = HistoryReadRepository()
            let model = legacyHistory(history)
            await model.load()
            let held = HistoryReadHeld<BusinessSalesHistoryResponse>()
            history.handler = { try await held.value() }
            let refresh = Task { await model.load() }
            await fulfillment(of: [held.entered], timeout: 2)
            switch action {
            case "filter": model.query = "another customer"
            case "denial": XCTAssertTrue(model.recordAccessFailure(forbidden))
            case "suspend": model.suspend()
            case "invalidate": model.invalidateContext()
            case "cancel": refresh.cancel()
            case "replace":
                history.handler = nil
                history.response = .init(sales: [HistoryReadData.sale(id: "replacement")], total: 1)
                await model.load()
            default: XCTFail("Unknown retirement action")
            }
            held.fail(APIError.transport("Offline"))
            await refresh.value
            XCTAssertFalse(model.isLoading)
            if action == "replace" {
                XCTAssertTrue(model.hasAuthorizedRead)
                XCTAssertEqual(model.sales.map(\.id), ["replacement"])
                XCTAssertNil(model.errorMessage)
            } else { hidden(model) }
        }
    }
    func testLegacyNonTransportFailuresCannotRestoreCacheOrCreateReadProof() async {
        let failures: [APIError] = [forbidden, .missingAccessToken,
            .server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil),
            .server(statusCode: 500, code: nil, message: "Server failure", requestId: nil),
            .server(statusCode: 409, code: nil, message: "Conflict", requestId: nil),
            .server(statusCode: 428, code: nil, message: "Revision required", requestId: nil)]
        for failure in failures {
            let history = HistoryReadRepository()
            let model = legacyHistory(history)
            await model.load()
            history.handler = { throw failure }
            await model.load()
            hidden(model)
            history.handler = { throw APIError.transport("Offline") }
            await model.load()
            hidden(model)
            history.handler = nil
            await model.load()
            XCTAssertTrue(model.hasAuthorizedRead)
        }
        let history = HistoryReadRepository()
        history.handler = { throw APIError.transport("Offline") }
        let model = legacyHistory(history)
        await model.load()
        hidden(model)
        // Scope validation failures also cannot resurrect a previously visible result.
        let scopedHistory = HistoryReadRepository()
        let scoped = legacyHistory(scopedHistory)
        await scoped.load()
        scopedHistory.response = .init(sales: [HistoryReadData.sale(branch: "foreign")])
        await scoped.load()
        hidden(scoped)
    }
    func testLegacyEmbeddedAccessorRequiresScopePermissionAndActiveAccess() {
        let row = HistoryReadData.sale(document: HistoryReadData.document)
        let model = legacyHistory(HistoryReadRepository())
        XCTAssertEqual(model.primaryDocument(for: row)?.id, HistoryReadData.document.id)
        XCTAssertFalse(model.hasAuthorizedRead)
        XCTAssertFalse(model.select(row))
        XCTAssertNil(model.primaryDocument(for: HistoryReadData.sale(branch: "foreign", document: HistoryReadData.document)))
        XCTAssertNil(model.primaryDocument(for: HistoryReadData.sale(organization: "foreign", document: HistoryReadData.document)))
        let denied = legacyHistory(HistoryReadRepository(), permissions: [])
        XCTAssertNil(denied.primaryDocument(for: row))
        model.suspend()
        XCTAssertNil(model.primaryDocument(for: row))
        let invalidated = legacyHistory(HistoryReadRepository())
        invalidated.invalidateContext()
        XCTAssertNil(invalidated.primaryDocument(for: row))
        for failure in [forbidden, APIError.missingAccessToken,
                        APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)] {
            let revoked = legacyHistory(HistoryReadRepository())
            XCTAssertTrue(revoked.recordAccessFailure(failure))
            XCTAssertNil(revoked.primaryDocument(for: row))
        }
    }

    private func legacyHistory(_ history: HistoryReadRepository,
                               permissions: Set<String> = ["business.sales.view"]) -> SalesHistoryViewModel {
        SalesHistoryViewModel(organizationId: "org_history", branchId: "branch_history",
            revisions: HistoryReadData.revisions, effectivePermissions: permissions,
            historyRepository: history, documentsRepository: HistoryReadDocumentsRepository())
    }

    private func hidden(_ model: SalesHistoryViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertTrue(model.sales.isEmpty, file: file, line: line)
        XCTAssertTrue(model.primaryDocumentBySaleId.isEmpty, file: file, line: line)
        XCTAssertNil(model.total, file: file, line: line)
        XCTAssertNil(model.hasMore, file: file, line: line)
        XCTAssertNil(model.selectedSale, file: file, line: line)
    }
}

@MainActor
private struct HistoryReadFixture {
    let history: HistoryReadRepository
    let documents: HistoryReadDocumentsRepository
    let model: SalesHistoryViewModel
    init(permissions: Set<String> = ["business.sales.view"], organization: String = "org_history",
         branch: String = "branch_history", context: @escaping () -> Bool = { true },
         onDenied: @escaping (APIError) -> Void = { _ in }) {
        let history = HistoryReadRepository()
        let documents = HistoryReadDocumentsRepository()
        self.history = history
        self.documents = documents
        model = SalesHistoryViewModel(organizationId: organization, branchId: branch,
            revisions: HistoryReadData.revisions, effectivePermissions: permissions,
            historyRepository: history, documentsRepository: documents,
            isContextCurrent: context, onAccessDenied: onDenied)
    }
}

private enum HistoryReadData {
    static let revisions = BusinessRevisions(catalogRevision: "cat", taxConfigurationRevision: "tax")
    static func sale(id: String = "sale_history", organization: String? = "org_history", branch: String = "branch_history",
                     status: String = "confirmed", documentStatus: String = "not_required", document: BusinessDocument? = nil) -> BusinessSale {
        BusinessSale(id: id, organizationId: organization, branchId: branch, activityId: "activity_history",
            customerId: "customer_history", customerName: "Cliente de prueba", status: status, paymentStatus: "unpaid",
            documentStatus: document?.effectiveStatus ?? documentStatus, electronicDocumentSummary: document,
            totals: BusinessSaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"),
                taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")))
    }
    static var document: BusinessDocument {
        BusinessDocument(id: "document_history", saleId: "sale_history", type: "electronic_invoice", status: "AUTHORIZED",
            documentId: "document_history", hasRide: true, hasXml: true, availableActions: [.downloadRide, .downloadXml])
    }
}

@MainActor
private final class HistoryReadRepository: SalesHistoryRepository {
    var response = BusinessSalesHistoryResponse(sales: [HistoryReadData.sale()], total: 1, hasMore: false)
    var requests: [SalesHistorySearchRequest] = []
    var organizations: [String] = []
    var handler: (() async throws -> BusinessSalesHistoryResponse)?
    func searchSales(organizationId: String, request: SalesHistorySearchRequest) async throws -> BusinessSalesHistoryResponse {
        requests.append(request); organizations.append(organizationId)
        if let handler { return try await handler() }
        return response
    }
}
@MainActor
private final class HistoryReadSaleRepository: SalesRepository {
    var readFailure: APIError?
    var confirmFailure: APIError?
    var cancelFailure: APIError?
    var readCalls = 0
    var confirmCalls = 0
    var cancelCalls = 0
    var readHandler: (() async throws -> BusinessSaleDetailResponse)?
    var confirmHandler: (() async throws -> ConfirmSaleResponse)?
    var cancelHandler: (() async throws -> CancelSaleResponse)?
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
        if let readHandler { return try await readHandler() }
        if let readFailure { throw readFailure }
        return BusinessSaleDetailResponse(sale: HistoryReadData.sale())
    }

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest
    ) async throws -> ConfirmSaleResponse {
        confirmCalls += 1
        if let confirmHandler { return try await confirmHandler() }
        if let confirmFailure { throw confirmFailure }
        return ConfirmSaleResponse(sale: HistoryReadData.sale(status: "confirmed"))
    }

    func cancel(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CancelSaleRequest
    ) async throws -> CancelSaleResponse {
        cancelCalls += 1
        if let cancelHandler { return try await cancelHandler() }
        if let cancelFailure { throw cancelFailure }
        return CancelSaleResponse(sale: HistoryReadData.sale(status: "canceled"))
    }

}

@MainActor
private final class HistoryReadDocumentsRepository: BusinessDocumentsRepository {
    var electronicCalls: [String] = []
    var legacyCalls: [String] = []
    var electronicHandler: ((String) async throws -> BusinessElectronicDocumentsResponse)?
    func list(organizationId: String, saleId: String) async throws -> BusinessDocumentsResponse {
        legacyCalls.append(saleId)
        return BusinessDocumentsResponse(documents: [])
    }

    func generateInternalTicket(
        organizationId: String,
        saleId: String,
        idempotencyKey: IdempotencyKey,
        request: GenerateInternalTicketRequest
    ) async throws -> BusinessDocumentResponse {
        throw APIError.transport("Unused test operation")
    }

    func registerPhysicalSaleNote(
        organizationId: String,
        saleId: String,
        idempotencyKey: IdempotencyKey,
        request: RegisterPhysicalSaleNoteRequest
    ) async throws -> BusinessDocumentResponse {
        throw APIError.transport("Unused test operation")
    }

    func issueElectronicInvoice(
        organizationId: String,
        saleId: String,
        branchId: String,
        activityId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: IssueBusinessElectronicDocumentRequest
    ) async throws -> BusinessElectronicDocumentIssueResponse {
        throw APIError.transport("Unused test operation")
    }

    func retryElectronicInvoiceReception(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RetryBusinessElectronicInvoiceReceptionRequest
    ) async throws -> BusinessElectronicDocumentIssueResponse {
        throw APIError.transport("Unused test operation")
    }

    func retryElectronicInvoiceAuthorization(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RetryBusinessElectronicInvoiceAuthorizationRequest
    ) async throws -> BusinessElectronicDocumentActionResponse {
        throw APIError.transport("Unused test operation")
    }

    func regenerateElectronicDocumentRide(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RegenerateBusinessElectronicDocumentRideRequest
    ) async throws -> BusinessElectronicDocumentActionResponse {
        throw APIError.transport("Unused test operation")
    }

    func listElectronicDocuments(
        organizationId: String,
        filters: BusinessElectronicDocumentFilters
    ) async throws -> BusinessElectronicDocumentsResponse {
        let saleId = filters.saleId ?? ""
        electronicCalls.append(saleId)
        if let electronicHandler { return try await electronicHandler(saleId) }
        return BusinessElectronicDocumentsResponse(documents: [])
    }

    func electronicDocumentDetail(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessElectronicDocumentDetailEnvelopeResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentRide(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessDocumentArtifactEnvelopeResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentXml(
        organizationId: String,
        documentId: String,
        authorizedOnly: Bool
    ) async throws -> BusinessDocumentArtifactEnvelopeResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentTimeline(
        organizationId: String,
        documentId: String,
        limit: Int
    ) async throws -> BusinessElectronicDocumentTimelineResponse {
        throw APIError.transport("Unused test operation")
    }

    func resendElectronicDocumentEmail(
        organizationId: String,
        documentId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessDocumentEmailResendRequest
    ) async throws -> BusinessDocumentEmailResendResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
private final class HistoryReadHeld<Value> {
    let entered = XCTestExpectation(description: "Repository request suspended")
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?
    func value() async throws -> Value {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending in continuation = pending; entered.fulfill() }
    }
    func resolve(_ value: Value) { finish(.success(value)) }
    func fail(_ error: Error) { finish(.failure(error)) }
    private func finish(_ result: Result<Value, Error>) { self.result = result; continuation?.resume(with: result); continuation = nil }
}
