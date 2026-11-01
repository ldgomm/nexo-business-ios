import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSaleCartChildUpdateLifetimeTests: XCTestCase {
    override func tearDown() async throws {
        await BusinessRevisionRegistry.shared.clear()
        try await super.tearDown()
    }
    private func cart(_ sales: CartChildRepository, history: CartChildHistory? = nil,
        editing: BusinessSale? = nil, gate: CartChildGate? = nil, native: Bool = true,
        permissions: Set<String> = ["business.full_access", "*"], context: CartChildContext? = nil) -> SaleCartViewModel {
        let value = SaleCartViewModel(organizationId: "org_test", branchId: "branch_test", activityId: "activity_test",
            revisions: CartChildFixture.revisions, effectivePermissions: permissions,
            catalogRepository: CartChildCatalog(), salesRepository: sales, salesHistoryRepository: history,
            contextRepository: context, editingSale: editing)
        if native {
            let gate = gate ?? CartChildGate()
            value.activateSaleReads(isContextCurrent: { gate.context }, isSurfaceActive: { gate.surface })
            value.saleReadsAppeared(sceneIsActive: true)
            value.activatePreviewRead(isContextCurrent: { gate.context }, isSurfaceActive: { gate.surface })
            value.previewAppeared(sceneIsActive: true)
        }
        return value
    }
    private func ready(_ sales: CartChildRepository, history: CartChildHistory? = nil,
        gate: CartChildGate? = nil) async -> SaleCartViewModel {
        let value = cart(sales, history: history, editing: sales.detailResponse.sale, gate: gate)
        await value.loadEditingSaleDetailIfNeeded()
        XCTAssertEqual(value.createdSale, sales.detailResponse.sale)
        return value
    }
    private func ticket(_ value: SaleCartViewModel, source: SaleCartViewModel.SaleChildUpdateSource = .detail,
        sale: BusinessSale? = nil) throws -> SaleCartViewModel.SaleChildUpdateTicket {
        try XCTUnwrap(value.beginSaleChildUpdate(for: sale ?? CartChildFixture.sale(), source: source))
    }
    private func rejectAfter(_ change: @MainActor (SaleCartViewModel) -> Void) async throws {
        let sales = CartChildRepository(), value = await ready(sales)
        let receipt = try ticket(value)
        value.saleReadsChildNavigationBegan()
        change(value)
        let before = value.createdSale, info = value.infoMessage
        XCTAssertFalse(value.acceptSaleChildUpdate(CartChildFixture.sale(status: "canceled"), from: receipt))
        XCTAssertEqual(value.createdSale, before); XCTAssertEqual(value.infoMessage, info)
        XCTAssertFalse(value.saleChildUpdateIsCurrent(receipt))
        XCTAssertEqual(sales.detailIds.count, 1); XCTAssertEqual(sales.cancelCalls, 0)
    }

    func testCompleteEntrySeedCannotOpenCallbackRouteBeforeOwnRead() {
        let value = cart(CartChildRepository(), editing: CartChildFixture.sale())
        XCTAssertNil(value.beginSaleChildUpdate(for: CartChildFixture.sale(), source: .detail))
        XCTAssertNil(value.beginSaleChildUpdate(for: CartChildFixture.sale(), source: .payment))
    }
    func testUnboundModelCannotMintNativeRouteAndRetainsLegacyUpdate() {
        let value = cart(CartChildRepository(), editing: CartChildFixture.sale(), native: false)
        XCTAssertNil(value.beginSaleChildUpdate(for: CartChildFixture.sale(), source: .detail))
        let updated = CartChildFixture.sale(status: "canceled")
        value.updateCreatedSale(updated)
        XCTAssertEqual(value.createdSale, updated)
    }
    func testLegacyUpdateCannotBypassNativeRouteEvenWithMatchingId() async {
        let value = await ready(CartChildRepository())
        let before = value.createdSale
        value.updateCreatedSale(CartChildFixture.sale(status: "canceled"))
        XCTAssertEqual(value.createdSale, before)
    }
    func testCanonicalPermissionRequiredForRouteCreation() async {
        let cases: [Set<String>] = [[], ["*"], ["business.sales.view", "payments.collect"]]
        for permissions in cases {
            let sales = CartChildRepository(), value = cart(sales, editing: CartChildFixture.sale(), permissions: permissions)
            await value.loadEditingSaleDetailIfNeeded()
            XCTAssertNil(value.beginSaleChildUpdate(for: CartChildFixture.sale(), source: .detail))
            XCTAssertTrue(sales.detailIds.isEmpty)
        }
    }
    func testCurrentDetailCallbackUpdatesOnlyCurrentSale() async throws {
        let sales = CartChildRepository(), value = await ready(sales)
        let receipt = try ticket(value), updated = CartChildFixture.sale(status: "canceled")
        value.saleReadsChildNavigationBegan()
        XCTAssertTrue(value.acceptSaleChildUpdate(updated, from: receipt))
        XCTAssertEqual(value.createdSale, updated)
        XCTAssertTrue(value.canPublishCreatedSaleUpdate(updated))
        XCTAssertFalse(value.canCollectCreatedSale)
        XCTAssertEqual(sales.detailIds.count, 1); XCTAssertEqual(sales.cancelCalls, 0)
    }
    func testCurrentPaymentCallbackAcceptsPaidReceipt() async throws {
        let value = await ready(CartChildRepository()), receipt = try ticket(value, source: .payment)
        value.saleReadsChildNavigationBegan()
        let paid = CartChildFixture.sale(payment: "paid")
        XCTAssertTrue(value.acceptSaleChildUpdate(paid, from: receipt))
        XCTAssertEqual(value.createdSale, paid); XCTAssertFalse(value.canCollectCreatedSale)
        XCTAssertTrue(value.saleChildUpdateIsCurrent(receipt))
    }
    func testSamePaymentRouteCanPropagateSubsequentDocumentUpdate() async throws {
        let value = await ready(CartChildRepository()), receipt = try ticket(value, source: .payment)
        value.saleReadsChildNavigationBegan()
        XCTAssertTrue(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
        let documented = CartChildFixture.sale(payment: "paid", document: "authorized")
        XCTAssertTrue(value.acceptSaleChildUpdate(documented, from: receipt))
        XCTAssertEqual(value.createdSale, documented)
    }
    func testDetailCanPropagateDocumentUpdateWithoutChangingIdentity() async throws {
        let value = await ready(CartChildRepository()), receipt = try ticket(value)
        let documented = CartChildFixture.sale(document: "authorized")
        XCTAssertTrue(value.acceptSaleChildUpdate(documented, from: receipt))
        XCTAssertEqual(value.createdSale, documented)
    }
    func testPendingCallbackLeavesUnregisteredCartAndCustomerUntouched() async throws {
        let sales = CartChildRepository(), history = CartChildHistory(), value = cart(sales, history: history)
        value.addToCart(CartChildFixture.item()); let items = value.cartItems, customer = value.selectedCustomer
        await value.refreshPendingSales(); let receipt = try ticket(value, source: .pending)
        value.saleReadsChildNavigationBegan()
        XCTAssertTrue(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
        XCTAssertNil(value.createdSale); XCTAssertEqual(value.cartItems, items); XCTAssertEqual(value.selectedCustomer, customer)
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        XCTAssertEqual(value.pendingSales, [CartChildFixture.sale()])
        XCTAssertEqual(history.requests.count, 1); XCTAssertTrue(sales.detailIds.isEmpty)
        value.endSaleChildUpdate(receipt)
        XCTAssertFalse(value.hasAuthorizedPendingSalesRead); XCTAssertTrue(value.pendingSales.isEmpty)
        XCTAssertFalse(value.canPublishCreatedSaleUpdate(CartChildFixture.sale(payment: "paid")))
    }
    func testPendingCallbackDoesNotReplaceAnotherRegisteredSale() async throws {
        let sales = CartChildRepository(), history = CartChildHistory()
        sales.detailResponse = BusinessSaleDetailResponse(sale: CartChildFixture.sale(id: "another_sale"))
        let value = await ready(sales, history: history), before = value.createdSale
        await value.refreshPendingSales(); let receipt = try ticket(value, source: .pending)
        XCTAssertTrue(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
        XCTAssertEqual(value.createdSale, before)
    }
    func testPendingCallbackRequiresFreshParentReadOnReturn() async throws {
        let history = CartChildHistory(), value = cart(CartChildRepository(), history: history)
        await value.refreshPendingSales(); let receipt = try ticket(value, source: .pending)
        value.saleReadsChildNavigationBegan()
        XCTAssertTrue(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
        await value.refreshPendingSales(); XCTAssertEqual(history.requests.count, 1)
        history.response = BusinessSalesHistoryResponse(sales: [])
        value.saleReadsAppeared(sceneIsActive: true); await value.loadPendingSalesIfNeeded()
        XCTAssertEqual(history.requests.count, 2); XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        XCTAssertTrue(value.pendingSales.isEmpty)
    }
    func testPendingSeedRequiresOwnListAndExactRow() async {
        let history = CartChildHistory(), value = cart(CartChildRepository(), history: history)
        XCTAssertNil(value.beginSaleChildUpdate(for: CartChildFixture.sale(), source: .pending))
        await value.refreshPendingSales()
        XCTAssertNil(value.beginSaleChildUpdate(for: CartChildFixture.sale(status: "draft"), source: .pending))
    }
    func testDetailSeedMustEqualAuthorizedSaleNotOnlyId() async {
        let value = await ready(CartChildRepository())
        XCTAssertNil(value.beginSaleChildUpdate(for: CartChildFixture.sale(status: "canceled"), source: .detail))
    }
    func testRouteRequiresExplicitOrganizationAndActivityInSeed() async {
        for seed in [CartChildFixture.sale(organization: nil), CartChildFixture.sale(activity: nil)] {
            let sales = CartChildRepository(); sales.detailResponse = BusinessSaleDetailResponse(sale: seed)
            let value = await ready(sales)
            XCTAssertNil(value.beginSaleChildUpdate(for: seed, source: .detail))
            XCTAssertNil(value.beginSaleChildUpdate(for: seed, source: .payment))
        }
    }
    func testWrongOrMissingReceiptIdentityDoesNotMutateParentOrList() async throws {
        let history = CartChildHistory(), value = await ready(CartChildRepository(), history: history)
        await value.refreshPendingSales(); let receipt = try ticket(value)
        let before = value.createdSale, info = value.infoMessage
        let invalid = [CartChildFixture.sale(id: "other"), CartChildFixture.sale(id: " sale_test "),
            CartChildFixture.sale(organization: nil), CartChildFixture.sale(organization: "other"),
            CartChildFixture.sale(branch: "other"), CartChildFixture.sale(activity: nil),
            CartChildFixture.sale(activity: "other")]
        for sale in invalid {
            XCTAssertFalse(value.acceptSaleChildUpdate(sale, from: receipt))
            XCTAssertEqual(value.createdSale, before); XCTAssertEqual(value.infoMessage, info)
            XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        }
        XCTAssertTrue(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
    }
    func testInactiveSceneRejectsLateCallback() async throws { try await rejectAfter { $0.saleReadsSceneChanged(false) } }
    func testSceneReturnDoesNotReviveSameIdCallback() async throws {
        try await rejectAfter { $0.saleReadsSceneChanged(false); $0.saleReadsSceneChanged(true) }
    }
    func testDisappearedParentRejectsLateCallback() async throws { try await rejectAfter { $0.saleReadsDisappeared() } }
    func testReappearedParentRejectsOldCallback() async throws {
        try await rejectAfter { $0.saleReadsDisappeared(); $0.saleReadsAppeared(sceneIsActive: true) }
    }
    func testInvalidatedContextRejectsLateCallback() async throws { try await rejectAfter { $0.invalidateSaleReadsContext() } }
    func testSurfaceGenerationChangeRejectsLateCallback() async throws { try await rejectAfter { $0.saleReadsSurfaceChanged() } }
    func testNewOrderRejectsLateCallback() async throws { try await rejectAfter { $0.startNewOrder() } }
    func testObservedContextLossCannotReviveTicketWhenPredicateReturns() async throws {
        let gate = CartChildGate(), value = await ready(CartChildRepository(), gate: gate), receipt = try ticket(value)
        gate.context = false
        XCTAssertFalse(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
        gate.context = true
        XCTAssertFalse(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
        XCTAssertEqual(value.createdSale, CartChildFixture.sale())
    }
    func testObservedSurfaceLossCannotReviveTicketWhenPredicateReturns() async throws {
        let gate = CartChildGate(), value = await ready(CartChildRepository(), gate: gate), receipt = try ticket(value)
        gate.surface = false
        XCTAssertFalse(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
        gate.surface = true
        XCTAssertFalse(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
    }
    func testClosingAndReopeningSameSaleRequiresNewTicket() async throws {
        let value = await ready(CartChildRepository()), old = try ticket(value)
        let owner = value.saleReadsGeneration
        value.endSaleChildUpdate(old); let fresh = try ticket(value)
        XCTAssertEqual(value.saleReadsGeneration, owner); XCTAssertNotEqual(old, fresh)
        XCTAssertFalse(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: old))
        XCTAssertTrue(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: fresh))
    }
    func testOldRouteDismissalCannotInvalidateReplacementRoute() async throws {
        let value = await ready(CartChildRepository()), old = try ticket(value), fresh = try ticket(value, source: .payment)
        value.endSaleChildUpdate(old)
        XCTAssertTrue(value.saleChildUpdateIsCurrent(fresh)); XCTAssertFalse(value.saleChildUpdateIsCurrent(old))
    }
    func testReturningFromChildEndsTicketEvenWhenOwnerIsRetained() async throws {
        let value = await ready(CartChildRepository()), receipt = try ticket(value), owner = value.saleReadsGeneration
        value.saleReadsChildNavigationBegan(); value.saleReadsAppeared(sceneIsActive: true)
        XCTAssertEqual(value.saleReadsGeneration, owner)
        XCTAssertFalse(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
    }
    func testFreshIdenticalPendingListInvalidatesOldRoute() async throws {
        let history = CartChildHistory(), value = cart(CartChildRepository(), history: history)
        await value.refreshPendingSales(); let receipt = try ticket(value, source: .pending)
        await value.refreshPendingSales()
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        XCTAssertFalse(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
    }
    func testPendingDenialAndNewSuccessDoNotReviveOldCallback() async throws {
        let history = CartChildHistory(), value = await ready(CartChildRepository(), history: history)
        let receipt = try ticket(value)
        history.error = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
        await value.refreshPendingSales(); history.error = nil; await value.refreshPendingSales()
        XCTAssertFalse(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
        XCTAssertEqual(value.createdSale, CartChildFixture.sale())
    }
    func testPaymentRouteCannotOpenWithoutCollectionPermission() async {
        let sales = CartChildRepository(), value = cart(sales, editing: CartChildFixture.sale(), permissions: ["business.full_access"])
        await value.loadEditingSaleDetailIfNeeded()
        XCTAssertNil(value.beginSaleChildUpdate(for: CartChildFixture.sale(), source: .payment))
        XCTAssertNotNil(value.beginSaleChildUpdate(for: CartChildFixture.sale(), source: .detail))
    }
    func testPaymentRouteRetiresWhenParentDraftBecomesDirty() async throws {
        let value = await ready(CartChildRepository()), receipt = try ticket(value, source: .payment)
        let item = try XCTUnwrap(value.cartItems.first)
        value.updateQuantity(cartItemId: item.id, quantity: "2")
        XCTAssertTrue(value.registeredSaleHasUnsavedChanges)
        XCTAssertFalse(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
        XCTAssertEqual(value.quantity(for: item.id), "2")
    }
    func testHeldCallbackAfterRouteReplacedDoesNotClobberFreshResult() async throws {
        let value = await ready(CartChildRepository()), old = try ticket(value), held = CartChildHeld<BusinessSale>()
        let task = Task {
            let sale = try await held.value()
            return value.acceptSaleChildUpdate(sale, from: old)
        }
        await fulfillment(of: [held.entered], timeout: 2)
        value.endSaleChildUpdate(old); let fresh = try ticket(value)
        let paid = CartChildFixture.sale(payment: "paid")
        XCTAssertTrue(value.acceptSaleChildUpdate(paid, from: fresh))
        held.resolve(CartChildFixture.sale(status: "canceled"))
        let accepted = try await task.value
        XCTAssertFalse(accepted); XCTAssertEqual(value.createdSale, paid)
        XCTAssertTrue(value.saleChildUpdateIsCurrent(fresh))
    }
    func testCancelledDeliveryTaskCannotPublishCallback() async throws {
        let value = await ready(CartChildRepository()), receipt = try ticket(value), held = CartChildHeld<BusinessSale>()
        let task = Task {
            let sale = try await held.value()
            return value.acceptSaleChildUpdate(sale, from: receipt)
        }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel()
        held.resolve(CartChildFixture.sale(payment: "paid"))
        let accepted = try await task.value
        XCTAssertFalse(accepted); XCTAssertEqual(value.createdSale, CartChildFixture.sale())
    }
    func testRevisionRefreshThroughPreviewRetiresPendingCallback() async throws {
        let sales = CartChildRepository(), history = CartChildHistory(), context = CartChildContext()
        let value = cart(sales, history: history, context: context)
        value.addToCart(CartChildFixture.item()); await value.refreshPendingSales()
        let receipt = try ticket(value, source: .pending)
        context.response = CartChildFixture.context(revisions: BusinessRevisions(catalogRevision: "new", taxConfigurationRevision: "new"))
        sales.previewHandler = { request, revisions in
            if sales.previewRequests.count == 1 {
                throw APIError.server(statusCode: 409, code: "business_revision_conflict", message: "Stale", requestId: nil)
            }
            return CartChildFixture.reply(request, revisions)
        }
        await value.loadPreview()
        XCTAssertEqual(value.revisions, context.response.revisions); XCTAssertEqual(context.calls, 1)
        XCTAssertFalse(value.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: receipt))
        XCTAssertNil(value.createdSale)
    }
    func testChildReadContextIsBoundToExactCallbackRoute() async throws {
        let sales = CartChildRepository(), value = await ready(sales), receipt = try ticket(value)
        let child = value.makeSaleDetailViewModel(for: CartChildFixture.sale(), updateTicket: receipt).makeNativeReadModel()
        value.saleReadsChildNavigationBegan(); await child.resume()
        XCTAssertEqual(sales.detailIds.count, 2)
        value.endSaleChildUpdate(receipt); await child.resume()
        XCTAssertEqual(sales.detailIds.count, 2)
        XCTAssertFalse(child.contextIsCurrent)
    }
    func testTicketFromAnotherModelWithSameScopeAndSaleIsRejected() async throws {
        let first = await ready(CartChildRepository()), second = await ready(CartChildRepository())
        let firstTicket = try ticket(first), secondTicket = try ticket(second)
        XCTAssertFalse(second.acceptSaleChildUpdate(CartChildFixture.sale(payment: "paid"), from: firstTicket))
        XCTAssertEqual(second.createdSale, CartChildFixture.sale())
        XCTAssertTrue(second.saleChildUpdateIsCurrent(secondTicket))
    }
    func testParentForwardingRequiresCurrentAuthorizedExactSale() async {
        let gate = CartChildGate(), value = await ready(CartChildRepository(), gate: gate)
        XCTAssertTrue(value.canPublishCreatedSaleUpdate(CartChildFixture.sale()))
        XCTAssertFalse(value.canPublishCreatedSaleUpdate(CartChildFixture.sale(payment: "paid")))
        gate.context = false
        XCTAssertFalse(value.canPublishCreatedSaleUpdate(CartChildFixture.sale()))
    }
}

@MainActor
private final class CartChildGate { var context = true; var surface = true }

@MainActor
private enum CartChildFixture {
    static let revisions = BusinessRevisions(catalogRevision: "catalog_test", taxConfigurationRevision: "tax_test")
    static func item() -> BusinessCatalogItem {
        BusinessCatalogItem(id: "item_test", name: "Servicio", type: "service", status: "active", canSell: true,
            price: MoneyAmount(amount: "12.00"), taxProfileCode: "iva_0", tracksInventory: false)
    }
    static func sale(id: String = "sale_test", organization: String? = "org_test", branch: String = "branch_test",
        activity: String? = "activity_test", status: String = "confirmed", payment: String = "unpaid", document: String = "not_required", items: [BusinessSaleItem]? = nil) -> BusinessSale {
        BusinessSale(id: id, organizationId: organization, branchId: branch, activityId: activity,
            customerId: "customer_test", customerName: "Cliente", status: status, paymentStatus: payment, documentStatus: document,
            totals: BusinessSaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"),
                taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")),
            items: items ?? [BusinessSaleItem(id: "line_test", catalogItemId: "item_test", name: "Servicio", quantity: "1",
                unitPrice: MoneyAmount(amount: "12.00"), subtotal: MoneyAmount(amount: "12.00"), total: MoneyAmount(amount: "12.00"))])
    }
    static func reply(_ request: SalesPreviewRequest, _ revisions: BusinessRevisions) -> SalesPreviewResponse {
        let items = request.items.enumerated().map { index, item in
            let total = NSDecimalNumber(decimal: (Decimal(string: item.quantity.value) ?? .zero) * 12).stringValue
            return BusinessSaleItem(id: "line_\(index)", catalogItemId: item.catalogItemId, name: "Servicio", quantity: item.quantity.value,
                unitPrice: MoneyAmount(amount: "12.00"), subtotal: MoneyAmount(amount: total), total: MoneyAmount(amount: total))
        }
        let total = items.reduce(Decimal.zero) { $0 + (Decimal(string: $1.total?.amount ?? "0") ?? .zero) }
        let money = MoneyAmount(amount: NSDecimalNumber(decimal: total).stringValue)
        return SalesPreviewResponse(items: items, totals: BusinessSaleTotals(subtotal: money, discount: MoneyAmount(amount: "0"), tax: MoneyAmount(amount: "0"), total: money), warnings: ["Total comprobado"], revisions: revisions)
    }
    static func receipt(_ request: QuickSaleRequest, id: String = "sale_test",
        organization: String? = "org_test", branch: String = "branch_test", activity: String? = "activity_test",
        customer: String? = nil, items: [BusinessSaleItem]? = nil, replayed: Bool = false) -> QuickSaleResponse {
        let preview = reply(SalesPreviewRequest(branchId: request.branchId, activityId: request.activityId,
            customerId: request.customerId, customerSnapshot: request.customerSnapshot,
            catalogRevision: request.catalogRevision, taxConfigurationRevision: request.taxConfigurationRevision,
            items: request.items), revisions)
        let sale = BusinessSale(id: id, organizationId: organization, branchId: branch, activityId: activity,
            customerId: customer ?? request.customerId, status: "confirmed", paymentStatus: "unpaid", documentStatus: "not_required",
            totals: preview.totals, items: items ?? preview.items)
        return QuickSaleResponse(sale: sale, idempotencyReplayed: replayed)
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
private final class CartChildHistory: SalesHistoryRepository {
    var response = BusinessSalesHistoryResponse(sales: [CartChildFixture.sale()])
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
private final class CartChildContext: BusinessContextRepository {
    var response = PreviewData.businessContext
    var calls = 0
    var handler: (@MainActor () async throws -> BusinessContextResponse)?
    func getContext(organizationId: String) async throws -> BusinessContextResponse {
        calls += 1
        if let handler { return try await handler() }
        return response
    }
}
@MainActor
private final class CartChildHeld<Value> {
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

private class CartChildCatalog: CatalogRepository, @unchecked Sendable {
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
private final class CartChildRepository: SalesRepository, @unchecked Sendable {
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
    var quickHandler: (@MainActor (QuickSaleRequest) async throws -> QuickSaleResponse)?
    var quickRequests: [QuickSaleRequest] = []
    var quickKeys: [IdempotencyKey] = []
    var quickRevisions: [BusinessRevisions] = []
    var quickOrganizations: [String] = []
    var cancelCalls = 0
    var cancelResponse = CancelSaleResponse(sale: CartChildFixture.sale(status: "canceled"))
    var cancelHandler: (@MainActor () async throws -> CancelSaleResponse)?
    var cancelIds: [String] = []
    var cancelOrganizations: [String] = []
    var cancelRevisions: [BusinessRevisions] = []
    var cancelKeys: [IdempotencyKey] = []
    var cancelRequests: [CancelSaleRequest] = []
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
        self.detailResponse = BusinessSaleDetailResponse(sale: CartChildFixture.sale())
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
        quickRequests.append(request); quickKeys.append(idempotencyKey)
        quickRevisions.append(revisions); quickOrganizations.append(organizationId)
        if let quickHandler { return try await quickHandler(request) }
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
        cancelIds.append(saleId); cancelOrganizations.append(organizationId)
        cancelRevisions.append(revisions); cancelKeys.append(idempotencyKey); cancelRequests.append(request)
        if let cancelHandler { return try await cancelHandler() }
        return cancelResponse
    }
}
