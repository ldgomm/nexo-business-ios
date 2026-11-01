import Observation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessTabActivationTests: XCTestCase {
    override func tearDown() async throws {
        await BusinessRevisionRegistry.shared.clear()
        try await super.tearDown()
    }

    private func cart(_ tabs: BusinessTabSelection, sales: TabCartRepository? = nil,
        catalog: TabCartCatalog? = nil,
        history: TabCartHistory? = nil, permissions: Set<String> = ["business.full_access", "*"],
        context: @escaping () -> Bool = { true }) -> SaleCartViewModel {
        let salesRepository = sales ?? TabCartRepository()
        let catalogRepository = catalog ?? TabCartCatalog()
        let value = SaleCartViewModel(organizationId: "org_test", branchId: "branch_test", activityId: "activity_test",
            revisions: TabCartFixture.revisions, effectivePermissions: permissions,
            catalogRepository: catalogRepository, salesRepository: salesRepository, salesHistoryRepository: history)
        value.activateSaleReads(isContextCurrent: context, isSurfaceActive: { [tabs] in tabs.isActive(.sales) })
        value.saleReadsAppeared(sceneIsActive: true)
        value.activateCatalogRead(isContextCurrent: context, isSurfaceActive: { [tabs] in tabs.isActive(.sales) })
        value.catalogAppeared(sceneIsActive: true)
        value.activatePreviewRead(isContextCurrent: context, isSurfaceActive: { [tabs] in tabs.isActive(.sales) })
        value.previewAppeared(sceneIsActive: true)
        return value
    }

    private func cash(_ tabs: BusinessTabSelection, probe: TabReadCash,
        context: @escaping () -> Bool = { true }) -> CashDashboardViewModel {
        CashDashboardViewModel(organizationId: "org_test", branchId: "branch_test", permissions: ["*"],
            cashRepository: probe)
            .makeNativeCashModel(isContextCurrent: context, isSurfaceActive: { [tabs] in tabs.isActive(.cash) })
    }

    private func today(_ tabs: BusinessTabSelection, probes: TabReadProbes,
        context: @escaping () -> Bool = { true }) -> DailyClosureViewModel {
        DailyClosureViewModel(organizationId: "org_test", branchId: "branch_test",
            revisions: TabReadFixture.revisions, effectivePermissions: ["*"],
            pendingRepository: probes.pending, dailyReportRepository: probes.reports,
            cashRepository: probes.cash, historyRepository: probes.history, businessDate: TabReadFixture.day)
            .makeNativeDailyModel(isContextCurrent: context, isSurfaceActive: { [tabs] in tabs.isActive(.today) })
    }

    func testInitialSalesSelectionAllowsNewCartBeforeParentAppearance() async {
        let tabs = BusinessTabSelection(availableTabs: BusinessTab.allCases)
        let sales = TabCartRepository()
        let item = TabCartFixture.item()
        let catalog = TabCartCatalog(response: CatalogSearchResponse(items: [item]))
        let value = cart(tabs, sales: sales, catalog: catalog)
        defer { value.cancelScheduledPreview() }
        XCTAssertEqual(tabs.selectedTab, .sales)
        XCTAssertTrue(value.hasNativeSaleReadBinding)
        XCTAssertTrue(value.canShowSaleCartReadContent)
        XCTAssertTrue(value.cartItems.isEmpty)
        XCTAssertTrue(value.canEditCart)
        // The empty cart is already a new order; Nueva resets existing content.
        XCTAssertFalse(value.canStartNewOrder)
        XCTAssertTrue(value.canSearchCatalog)
        value.searchQuery = "Servicio"
        await value.searchCatalog()
        XCTAssertTrue(value.hasAuthorizedCatalogRead)
        XCTAssertEqual(catalog.lastQuery, "Servicio")
        XCTAssertEqual(value.searchResults, [item])
        value.addToCart(item)
        XCTAssertEqual(value.cartItems.map(\.catalogItem.id), [item.id])
        XCTAssertTrue(value.canStartNewOrder)
        value.startNewOrder()
        XCTAssertTrue(value.cartItems.isEmpty)
        XCTAssertTrue(value.searchResults.isEmpty)
        XCTAssertTrue(value.canShowSaleCartReadContent)
        XCTAssertTrue(value.canEditCart)
        XCTAssertTrue(value.canSearchCatalog)
        XCTAssertFalse(value.canStartNewOrder)
        XCTAssertEqual(sales.quickSaleCalls, 0)
    }

    func testInitialSelectionUsesFirstAvailableOperationalTab() async {
        let tabs = BusinessTabSelection(availableTabs: [.history, .cash])
        let probe = TabReadCash()
        let value = cash(tabs, probe: probe)
        XCTAssertEqual(tabs.selectedTab, .cash)
        await value.resume()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(probe.readCalls, 1)
    }

    func testNoOperationalTabsKeepsBusinessAvailableWithoutSalesAccess() {
        let tabs = BusinessTabSelection(availableTabs: [])
        tabs.select(.sales)
        XCTAssertEqual(tabs.selectedTab, .business)
        XCTAssertTrue(tabs.isActive(.business))
        XCTAssertFalse(cart(tabs).canShowSaleCartReadContent)
    }

    func testRetainedCartTracksSelectionWithoutRebindingClosures() {
        let tabs = BusinessTabSelection(availableTabs: BusinessTab.allCases)
        let value = cart(tabs)
        tabs.select(.history)
        XCTAssertFalse(value.saleReadsSurfaceIsActive)
        XCTAssertFalse(value.canShowSaleCartReadContent)
        tabs.select(.sales)
        XCTAssertTrue(value.saleReadsSurfaceIsActive)
        XCTAssertTrue(value.canShowSaleCartReadContent)
    }

    func testReturningToSalesRestoresCartAfterViewDisappearance() {
        let tabs = BusinessTabSelection(availableTabs: BusinessTab.allCases)
        let value = cart(tabs)
        tabs.select(.cash)
        value.saleReadsDisappeared()
        tabs.select(.sales)
        value.saleReadsAppeared(sceneIsActive: true)
        XCTAssertTrue(value.canShowSaleCartReadContent)
    }

    func testObservationTracksSelectionThroughRetainedCartClosure() async {
        let tabs = BusinessTabSelection(availableTabs: BusinessTab.allCases)
        let value = cart(tabs)
        let changed = expectation(description: "Retained cart observes selection")
        withObservationTracking {
            _ = value.saleReadsSurfaceIsActive
        } onChange: {
            changed.fulfill()
        }
        tabs.select(.history)
        await fulfillment(of: [changed], timeout: 2)
        XCTAssertFalse(value.canShowSaleCartReadContent)
    }

    func testOnlySelectedSurfaceIssuesReads() async {
        let tabs = BusinessTabSelection(availableTabs: BusinessTab.allCases)
        let cashProbe = TabReadCash()
        let todayProbes = TabReadProbes()
        let cashModel = cash(tabs, probe: cashProbe)
        let todayModel = today(tabs, probes: todayProbes)
        await cashModel.resume()
        await todayModel.resume()
        XCTAssertEqual(cashProbe.readCalls, 0)
        XCTAssertEqual(todayProbes.counts, [0, 0, 0, 0, 0, 0])
        tabs.select(.cash)
        await cashModel.resume()
        await todayModel.resume()
        XCTAssertTrue(cashModel.hasAuthorizedRead)
        XCTAssertEqual(cashProbe.readCalls, 1)
        XCTAssertEqual(todayProbes.counts, [0, 0, 0, 0, 0, 0])
        tabs.select(.today)
        cashModel.suspend()
        await todayModel.resume()
        XCTAssertFalse(cashModel.hasAuthorizedRead)
        XCTAssertTrue(todayModel.hasCompleteSnapshot)
        XCTAssertEqual(todayProbes.counts, [1, 1, 1, 1, 1, 1])
        XCTAssertEqual(cashProbe.openCalls + cashProbe.movementCalls + cashProbe.closeCalls, 0)
    }

    func testCashReentryRequiresFreshRead() async {
        let tabs = BusinessTabSelection(availableTabs: [.cash, .history])
        let probe = TabReadCash()
        let value = cash(tabs, probe: probe)
        await value.resume()
        tabs.select(.history)
        value.suspend()
        XCTAssertFalse(value.hasAuthorizedRead)
        tabs.select(.cash)
        await value.resume()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(probe.readCalls, 2)
    }

    func testTodayReentryRequiresFreshAggregate() async {
        let tabs = BusinessTabSelection(availableTabs: [.today, .history])
        let probes = TabReadProbes()
        let value = today(tabs, probes: probes)
        await value.resume()
        tabs.select(.history)
        value.suspend()
        XCTAssertFalse(value.hasCompleteSnapshot)
        tabs.select(.today)
        await value.resume()
        XCTAssertTrue(value.hasCompleteSnapshot)
        XCTAssertEqual(probes.counts, [2, 2, 2, 2, 2, 2])
    }

    func testLateCashResponseAfterSwitchCannotPublish() async {
        let tabs = BusinessTabSelection(availableTabs: [.cash, .history])
        let probe = TabReadCash()
        let held = TabReadHeld<CashCurrentSessionResponse>()
        probe.readHandler = { try await held.value() }
        let value = cash(tabs, probe: probe)
        let task = Task { await value.resume() }
        await fulfillment(of: [held.entered], timeout: 2)
        tabs.select(.history)
        value.suspend()
        held.resolve(CashCurrentSessionResponse(session: TabReadFixture.session()))
        await task.value
        XCTAssertFalse(value.hasAuthorizedRead)
        XCTAssertNil(value.currentSession)
    }

    func testLateDailyAggregateAfterSwitchCannotPublish() async {
        let tabs = BusinessTabSelection(availableTabs: [.today, .history])
        let probes = TabReadProbes()
        let held = TabReadHeld<PendingDocumentsResponse>()
        probes.pending.documentsHandler = { try await held.value() }
        let value = today(tabs, probes: probes)
        let task = Task { await value.resume() }
        await fulfillment(of: [held.entered], timeout: 2)
        tabs.select(.history)
        value.suspend()
        held.resolve(PendingDocumentsResponse(documents: [TabReadFixture.document], total: 1))
        await task.value
        XCTAssertFalse(value.hasCompleteSnapshot)
        XCTAssertNil(value.report)
        XCTAssertTrue(value.pendingDocuments.isEmpty)
    }

    func testLateSalesListAfterSwitchCannotPublish() async {
        let tabs = BusinessTabSelection(availableTabs: BusinessTab.allCases)
        let history = TabCartHistory()
        let held = TabReadHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }
        let value = cart(tabs, history: history)
        let task = Task { await value.refreshPendingSales() }
        await fulfillment(of: [held.entered], timeout: 2)
        tabs.select(.history)
        value.saleReadsSurfaceChanged()
        held.resolve(BusinessSalesHistoryResponse(sales: [TabCartFixture.sale()]))
        await task.value
        XCTAssertFalse(value.hasAuthorizedPendingSalesRead)
        XCTAssertTrue(value.visiblePendingSales.isEmpty)
    }

    func testRootDeactivationRetiresEveryRetainedSurface() async {
        let tabs = BusinessTabSelection(availableTabs: BusinessTab.allCases)
        let cartModel = cart(tabs)
        let cashModel = cash(tabs, probe: TabReadCash())
        let todayModel = today(tabs, probes: TabReadProbes())
        tabs.homeDisappeared()
        XCTAssertFalse(cartModel.canShowSaleCartReadContent)
        tabs.select(.cash)
        await cashModel.resume()
        XCTAssertFalse(cashModel.hasAuthorizedRead)
        tabs.select(.today)
        await todayModel.resume()
        XCTAssertFalse(todayModel.hasCompleteSnapshot)
        tabs.homeAppeared()
        await todayModel.resume()
        XCTAssertTrue(todayModel.hasCompleteSnapshot)
        XCTAssertFalse(cartModel.canShowSaleCartReadContent)
    }

    func testRemovedCapabilityTabInvalidatesRetainedCartSurface() {
        let tabs = BusinessTabSelection(availableTabs: BusinessTab.allCases)
        let value = cart(tabs)
        tabs.updateAvailableTabs([.history])
        XCTAssertEqual(tabs.selectedTab, .history)
        XCTAssertFalse(value.canShowSaleCartReadContent)
        tabs.select(.sales)
        XCTAssertEqual(tabs.selectedTab, .history)
    }

    func testAvailabilityRefreshPreservesStillAllowedSelection() async {
        let tabs = BusinessTabSelection(availableTabs: BusinessTab.allCases)
        tabs.select(.cash)
        let probe = TabReadCash()
        let value = cash(tabs, probe: probe)
        tabs.updateAvailableTabs([.cash, .history])
        XCTAssertEqual(tabs.selectedTab, .cash)
        await value.resume()
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testSelectedTabDoesNotBypassContextChecks() async {
        let tabs = BusinessTabSelection(availableTabs: BusinessTab.allCases)
        XCTAssertFalse(cart(tabs, context: { false }).canShowSaleCartReadContent)
        tabs.select(.cash)
        let cashProbe = TabReadCash()
        let cashModel = cash(tabs, probe: cashProbe, context: { false })
        await cashModel.resume()
        XCTAssertFalse(cashModel.hasAuthorizedRead)
        XCTAssertEqual(cashProbe.readCalls, 0)
        tabs.select(.today)
        let probes = TabReadProbes()
        let todayModel = today(tabs, probes: probes, context: { false })
        await todayModel.resume()
        XCTAssertFalse(todayModel.hasCompleteSnapshot)
        XCTAssertEqual(probes.counts, [0, 0, 0, 0, 0, 0])
    }

    func testSelectedSalesTabDoesNotGrantMissingPermission() {
        let tabs = BusinessTabSelection(availableTabs: BusinessTab.allCases)
        XCTAssertFalse(cart(tabs, permissions: []).canShowSaleCartReadContent)
    }

    func testLateDisappearanceOfPreviousScreenCannotDeactivateNewTab() async {
        let tabs = BusinessTabSelection(availableTabs: BusinessTab.allCases)
        let cartModel = cart(tabs)
        let probe = TabReadCash()
        let cashModel = cash(tabs, probe: probe)
        tabs.select(.cash)
        cartModel.saleReadsDisappeared()
        await cashModel.resume()
        XCTAssertEqual(tabs.selectedTab, .cash)
        XCTAssertTrue(cashModel.hasAuthorizedRead)
        XCTAssertEqual(probe.readCalls, 1)
    }
}

@MainActor
private enum TabCartFixture {
    static let revisions = BusinessRevisions(catalogRevision: "catalog_test", taxConfigurationRevision: "tax_test")
    static func item() -> BusinessCatalogItem {
        BusinessCatalogItem(id: "item_test", name: "Servicio", type: "service", status: "active", canSell: true,
            price: MoneyAmount(amount: "12.00"), taxProfileCode: "iva_0", tracksInventory: false)
    }
    static func sale(id: String = "sale_test", organization: String? = "org_test", branch: String = "branch_test",
        activity: String? = "activity_test", status: String = "draft", items: [BusinessSaleItem]? = nil) -> BusinessSale {
        BusinessSale(id: id, organizationId: organization, branchId: branch, activityId: activity,
            customerId: "customer_test", customerName: "Cliente", status: status, paymentStatus: "unpaid", documentStatus: "not_required",
            totals: BusinessSaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"),
                taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")),
            items: items ?? [BusinessSaleItem(id: "line_test", catalogItemId: "item_test", name: "Servicio", quantity: "1",
                unitPrice: MoneyAmount(amount: "12.00"), subtotal: MoneyAmount(amount: "12.00"), total: MoneyAmount(amount: "12.00"))])
    }
    static func context(revisions: BusinessRevisions) -> BusinessContextResponse {
        let base = PreviewData.businessContext
        return BusinessContextResponse(user: base.user,
            organization: BusinessOrganization(id: "org_test", commercialName: "Negocio", legalName: "Negocio", taxId: "", countryCode: "EC"),
            branches: [BusinessBranch(id: "branch_test", name: "Sucursal", code: nil, status: "ACTIVE")],
            activities: [BusinessActivity(id: "activity_test", code: "retail", name: "Actividad", activityType: "retail", workflowMode: "retail", status: "ACTIVE")],
            activeModules: base.activeModules, effectivePermissions: ["business.full_access", "*"], revisions: revisions, readiness: base.readiness)
    }
}

@MainActor
private final class TabCartHistory: SalesHistoryRepository {
    var response = BusinessSalesHistoryResponse(sales: [TabCartFixture.sale()])
    var error: Error?
    var handler: (@MainActor () async throws -> BusinessSalesHistoryResponse)?
    var requests: [SalesHistorySearchRequest] = []
    var organizations: [String] = []
    func searchSales(organizationId: String, request: SalesHistorySearchRequest) async throws -> BusinessSalesHistoryResponse {
        organizations.append(organizationId); requests.append(request)
        if let handler { return try await handler() }
        if let error { throw error }
        return response
    }
}

@MainActor
private final class TabCartContext: BusinessContextRepository {
    var response = PreviewData.businessContext
    func getContext(organizationId: String) async throws -> BusinessContextResponse { response }
}
@MainActor
private final class TabCartHeld<Value> {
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

private class TabCartCatalog: CatalogRepository, @unchecked Sendable {
    var response: CatalogSearchResponse
    var error: Error?
    var lastQuery: String?
    var lastCatalogRevision: String?

    init(
        response: CatalogSearchResponse = CatalogSearchResponse(items: []),
        error: Error? = nil
    ) {
        self.response = response
        self.error = error
    }

    func search(
        organizationId: String,
        branchId: String,
        activityId: String,
        catalogRevision: String,
        query: String,
        limit: Int
    ) async throws -> CatalogSearchResponse {
        lastQuery = query
        lastCatalogRevision = catalogRevision

        if let error {
            throw error
        }

        return response
    }
}

@MainActor
private final class TabCartRepository: SalesRepository, @unchecked Sendable {
    func updateCustomer(organizationId: String, saleId: String, revisions: Nexo_Business.BusinessRevisions, idempotencyKey: Nexo_Business.IdempotencyKey, request: Nexo_Business.UpdateSaleCustomerRequest) async throws -> Nexo_Business.QuickSaleResponse {
        lastUpdateCustomerRequest = request
        lastUpdateCustomerIdempotencyKey = idempotencyKey
        if let updateCustomerError {
            throw updateCustomerError
        }
        return updateCustomerResponse
    }
    
    var lastUpdateCustomerRequest: UpdateSaleCustomerRequest?
    var lastUpdateCustomerIdempotencyKey: IdempotencyKey?
    var updateCustomerResponse: QuickSaleResponse = PreviewData.quickSaleResponse
    var updateCustomerError: Error?
    
    var previewHandler: (@MainActor (SalesPreviewRequest, BusinessRevisions) async throws -> SalesPreviewResponse)?
    var previewRequests: [SalesPreviewRequest] = []
    var previewRevisions: [BusinessRevisions] = []
    var previewOrganizations: [String] = []
    var quickSaleCalls = 0
    var cancelCalls = 0
    var detailHandler: (@MainActor () async throws -> BusinessSaleDetailResponse)?
    var detailResponse: BusinessSaleDetailResponse
    var detailError: Error?
    var detailIds: [String] = []
    var detailOrganizations: [String] = []
    var previewResponse: SalesPreviewResponse
    var quickSaleResponse: QuickSaleResponse
    var previewError: Error?
    var quickSaleError: Error?
    var lastPreviewRequest: SalesPreviewRequest?
    var lastPreviewRevisions: BusinessRevisions?
    var lastQuickSaleRequest: QuickSaleRequest?
    var lastQuickSaleRevisions: BusinessRevisions?
    var lastIdempotencyKey: IdempotencyKey?
    var lastBulkAddRequest: BulkAddSaleItemsRequest?
    var lastBulkUpdateRequest: BulkUpdateSaleItemsRequest?
    var lastBulkRemoveRequest: BulkRemoveSaleItemsRequest?
    var lastBulkRevisions: BusinessRevisions?
    var lastBulkIdempotencyKey: IdempotencyKey?
    
    func bulkAddItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkAddSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        lastBulkAddRequest = request
        lastBulkRevisions = revisions
        lastBulkIdempotencyKey = idempotencyKey

        if let quickSaleError {
            throw quickSaleError
        }

        return quickSaleResponse
    }

    func bulkUpdateItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkUpdateSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        lastBulkUpdateRequest = request
        lastBulkRevisions = revisions
        lastBulkIdempotencyKey = idempotencyKey

        if let quickSaleError {
            throw quickSaleError
        }

        return quickSaleResponse
    }

    func bulkRemoveItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkRemoveSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        lastBulkRemoveRequest = request
        lastBulkRevisions = revisions
        lastBulkIdempotencyKey = idempotencyKey

        if let quickSaleError {
            throw quickSaleError
        }

        return quickSaleResponse
    }

    init(
        previewResponse: SalesPreviewResponse = PreviewData.previewResponse,
        quickSaleResponse: QuickSaleResponse = PreviewData.quickSaleResponse,
        previewError: Error? = nil,
        quickSaleError: Error? = nil
    ) {
        self.detailResponse = BusinessSaleDetailResponse(sale: TabCartFixture.sale())
        self.previewResponse = previewResponse
        self.quickSaleResponse = quickSaleResponse
        self.previewError = previewError
        self.quickSaleError = quickSaleError
    }

    func preview(
        organizationId: String,
        revisions: BusinessRevisions,
        request: SalesPreviewRequest
    ) async throws -> SalesPreviewResponse {
        previewRequests.append(request)
        previewRevisions.append(revisions)
        previewOrganizations.append(organizationId)
        if let previewHandler { return try await previewHandler(request, revisions) }
        lastPreviewRequest = request
        lastPreviewRevisions = revisions

        if let previewError {
            throw previewError
        }

        return previewResponse
    }

    func quickSale(
        organizationId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: QuickSaleRequest
    ) async throws -> QuickSaleResponse {
        quickSaleCalls += 1
        lastQuickSaleRequest = request
        lastQuickSaleRevisions = revisions
        lastIdempotencyKey = idempotencyKey

        if let quickSaleError {
            throw quickSaleError
        }

        return quickSaleResponse
    }

    func getSale(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessSaleDetailResponse {
        detailIds.append(saleId); detailOrganizations.append(organizationId)
        if let detailHandler { return try await detailHandler() }
        if let detailError { throw detailError }
        return detailResponse
    }

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest
    ) async throws -> ConfirmSaleResponse {
        PreviewData.confirmedSaleResponse
    }

    func cancel(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CancelSaleRequest
    ) async throws -> CancelSaleResponse {
        cancelCalls += 1
        return PreviewData.canceledSaleResponse
    }
}

private enum TabReadArea: Int, CaseIterable {
    case report, cash, history, sales, receivables, documents
}

@MainActor
private final class TabReadProbes {
    let cash = TabReadCash()
    let reports = TabReadReports()
    let history = TabReadHistory()
    let pending = TabReadPending()
    var counts: [Int] { [reports.calls, cash.readCalls, history.calls, pending.salesCalls, pending.receivablesCalls, pending.documentsCalls] }
    func setFailure(_ error: APIError?, area: TabReadArea) {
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
private enum TabReadFixture {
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
private final class TabReadHeld<Value> {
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
private final class TabReadCash: CashRepository {
    var session: CashSession? = TabReadFixture.session()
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
        return CashSessionResponse(session: TabReadFixture.session())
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
        return CashMovementResponse(movement: TabReadFixture.movement, session: TabReadFixture.session())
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
        return CashSessionResponse(session: TabReadFixture.session(status: "closed"))
    }

}

@MainActor
private final class TabReadReports: BusinessDailyReportRepository {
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
        return BusinessDailyReportResponse(report: response ?? TabReadFixture.report(date: businessDate))
    }

}

@MainActor
private final class TabReadHistory: SalesHistoryRepository {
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
        return BusinessSalesHistoryResponse(sales: empty ? [] : [TabReadFixture.sale], total: empty ? 0 : 1, hasMore: false)
    }

}

@MainActor
private final class TabReadPending: PendingOperationsRepository {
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
        return PendingSalesResponse(sales: empty ? [] : [TabReadFixture.sale], total: empty ? 0 : 1)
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
        return PendingReceivablesResponse(receivables: empty ? [] : [TabReadFixture.receivable], total: empty ? 0 : 1)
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
        return PendingDocumentsResponse(documents: empty ? [] : [TabReadFixture.document], total: empty ? 0 : 1)
    }

}

