import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSaleCartPaymentRouteTests: XCTestCase {
    override func tearDown() async throws {
        await BusinessRevisionRegistry.shared.clear()
        try await super.tearDown()
    }

    private func cart(_ sales: PaymentRouteRepository, editing: BusinessSale? = nil,
        gate: PaymentRouteGate? = nil,
        permissions: Set<String> = ["business.full_access", "*"]) -> SaleCartViewModel {
        let gate = gate ?? PaymentRouteGate()
        let value = SaleCartViewModel(organizationId: "org_test", branchId: "branch_test", activityId: "activity_test",
            revisions: PaymentRouteFixture.revisions, effectivePermissions: permissions,
            catalogRepository: PaymentRouteCatalog(), salesRepository: sales, editingSale: editing)
        value.activateSaleReads(isContextCurrent: { gate.context }, isSurfaceActive: { gate.surface })
        value.saleReadsAppeared(sceneIsActive: true)
        value.activatePreviewRead(isContextCurrent: { gate.context }, isSurfaceActive: { gate.surface })
        value.previewAppeared(sceneIsActive: true)
        return value
    }

    private func ready(_ sales: PaymentRouteRepository, gate: PaymentRouteGate? = nil) async -> SaleCartViewModel {
        let value = cart(sales, editing: sales.detailResponse.sale, gate: gate)
        await value.loadEditingSaleDetailIfNeeded()
        XCTAssertEqual(value.createdSale, sales.detailResponse.sale)
        return value
    }

    private func route(_ cart: SaleCartViewModel, sale: BusinessSale? = nil) -> SaleCartPaymentRoute? {
        guard let sale = sale ?? cart.createdSale else { return nil }
        return SaleCartPaymentRoute(cart: cart, sale: sale) { context in
            PaymentRegisterViewModel(organizationId: cart.organizationId, branchId: sale.branchId,
                sale: sale, effectivePermissions: cart.effectivePermissions,
                cashRepository: PreviewCashRepository(), paymentsRepository: PreviewPaymentsRepository(),
                receivablesRepository: PreviewReceivablesRepository(), documentsRepository: PreviewBusinessDocumentsRepository(),
                salesRepository: cart.salesRepositoryForPaymentReadiness,
                activityId: cart.activityId, revisions: cart.revisions,
                isContextCurrent: { [context] in context.isCurrent })
        }
    }

    func testVerifiedSaleCreatesCompleteRouteAndChildRequiresOwnRead() async throws {
        let sales = PaymentRouteRepository(), cart = await ready(sales)
        let route = try XCTUnwrap(route(cart))
        XCTAssertTrue(route.isCurrent)
        let child = route.viewModel.makeNativePaymentModel()
        XCTAssertNil(child.sale)
        XCTAssertFalse(child.hasAuthorizedRead)
        cart.saleReadsChildNavigationBegan()
        await child.resume()
        XCTAssertTrue(child.hasAuthorizedRead)
        XCTAssertEqual(child.sale, cart.createdSale)
        XCTAssertEqual(sales.detailIds, ["sale_test", "sale_test"])
        XCTAssertEqual(sales.quickSaleCalls, 0)
    }

    func testPushLifecycleKeepsPaymentContextAndReadAvailable() async throws {
        let sales = PaymentRouteRepository(), cart = await ready(sales)
        let route = try XCTUnwrap(route(cart))
        cart.saleReadsChildNavigationBegan()
        cart.previewDisappeared()
        cart.catalogDisappeared()
        cart.cancelScheduledPreview()
        XCTAssertTrue(route.isCurrent)
        let child = route.viewModel.makeNativePaymentModel()
        await child.resume()
        XCTAssertTrue(child.hasAuthorizedRead)
        XCTAssertTrue(route.isCurrent)
    }

    func testEntrySeedCannotCreatePaymentRouteBeforeOwnRead() {
        let cart = cart(PaymentRouteRepository(), editing: PaymentRouteFixture.sale())
        XCTAssertNil(route(cart, sale: PaymentRouteFixture.sale()))
    }

    func testCanonicalFullAccessCannotBeReplacedByWildcard() async {
        let cases: [Set<String>] = [[], ["*"], ["business.sales.view", "payments.collect"]]
        for permissions in cases {
            let sales = PaymentRouteRepository()
            let cart = cart(sales, editing: PaymentRouteFixture.sale(), permissions: permissions)
            await cart.loadEditingSaleDetailIfNeeded()
            XCTAssertNil(route(cart, sale: PaymentRouteFixture.sale()))
            XCTAssertTrue(sales.detailIds.isEmpty)
        }
    }

    func testRouteRejectsDifferentSaleOrScopeBeforeFactoryRuns() async {
        let cart = await ready(PaymentRouteRepository())
        let invalid = [PaymentRouteFixture.sale(id: "another"), PaymentRouteFixture.sale(organization: "another"),
            PaymentRouteFixture.sale(branch: "another"), PaymentRouteFixture.sale(activity: "another"),
            PaymentRouteFixture.sale(payment: "paid")]
        for sale in invalid { XCTAssertNil(route(cart, sale: sale)) }
        XCTAssertNotNil(route(cart))
    }

    func testFinishInvalidatesCapturedContextAndPreventsChildRead() async throws {
        let sales = PaymentRouteRepository(), cart = await ready(sales)
        let route = try XCTUnwrap(route(cart))
        let child = route.viewModel.makeNativePaymentModel()
        route.finish()
        route.finish()
        XCTAssertFalse(route.isCurrent)
        XCTAssertFalse(child.contextIsCurrent)
        await child.resume()
        XCTAssertFalse(child.hasAuthorizedRead)
        XCTAssertEqual(sales.detailIds.count, 1)
    }

    func testLateOwnReadCannotPublishAfterRouteFinishes() async throws {
        let sales = PaymentRouteRepository(), cart = await ready(sales)
        let route = try XCTUnwrap(route(cart)), held = PaymentRouteHeld<BusinessSaleDetailResponse>()
        let child = route.viewModel.makeNativePaymentModel()
        sales.detailHandler = { try await held.value() }
        cart.saleReadsChildNavigationBegan()
        let task = Task { await child.resume() }
        await fulfillment(of: [held.entered], timeout: 2)
        route.finish()
        held.resolve(sales.detailResponse)
        await task.value
        XCTAssertFalse(child.hasAuthorizedRead)
        XCTAssertNil(child.sale)
        XCTAssertFalse(child.canSubmitPayment)
    }

    func testReturningToCartRetiresPreviousPaymentContext() async throws {
        let cart = await ready(PaymentRouteRepository()), route = try XCTUnwrap(route(cart))
        cart.saleReadsChildNavigationBegan()
        cart.saleReadsAppeared(sceneIsActive: true)
        XCTAssertFalse(route.isCurrent)
        XCTAssertFalse(route.viewModel.contextIsCurrent)
    }

    func testBackgroundCannotKeepPaymentContextAuthorized() async throws {
        let cart = await ready(PaymentRouteRepository()), route = try XCTUnwrap(route(cart))
        cart.saleReadsChildNavigationBegan()
        cart.saleReadsSceneChanged(false)
        XCTAssertFalse(route.isCurrent)
        cart.saleReadsSceneChanged(true)
        XCTAssertFalse(route.isCurrent)
    }

    func testTabChangeRetiresPaymentContext() async throws {
        let gate = PaymentRouteGate(), cart = await ready(PaymentRouteRepository(), gate: gate)
        let route = try XCTUnwrap(route(cart))
        cart.saleReadsChildNavigationBegan()
        gate.surface = false
        cart.saleReadsSurfaceChanged()
        XCTAssertFalse(route.isCurrent)
        gate.surface = true
        XCTAssertFalse(route.isCurrent)
    }

    func testContextChangePreventsPaymentReadAndCallback() async throws {
        let sales = PaymentRouteRepository(), gate = PaymentRouteGate(), cart = await ready(sales, gate: gate)
        let route = try XCTUnwrap(route(cart)), child = route.viewModel.makeNativePaymentModel()
        gate.context = false
        XCTAssertFalse(route.isCurrent)
        await child.resume()
        XCTAssertEqual(sales.detailIds.count, 1)
        XCTAssertFalse(cart.acceptSaleChildUpdate(PaymentRouteFixture.sale(payment: "paid"), from: route.context.ticket))
    }

    func testDirtyDraftInvalidatesExistingRoute() async throws {
        let cart = await ready(PaymentRouteRepository()), route = try XCTUnwrap(route(cart))
        let item = try XCTUnwrap(cart.cartItems.first)
        cart.updateQuantity(cartItemId: item.id, quantity: "2")
        XCTAssertTrue(cart.registeredSaleHasUnsavedChanges)
        XCTAssertFalse(route.isCurrent)
        XCTAssertFalse(cart.acceptSaleChildUpdate(PaymentRouteFixture.sale(payment: "paid"), from: route.context.ticket))
    }

    func testFinishingOldRouteDoesNotInvalidateReplacement() async throws {
        let cart = await ready(PaymentRouteRepository()), old = try XCTUnwrap(route(cart))
        cart.endSaleChildUpdate(old.context.ticket)
        let fresh = try XCTUnwrap(route(cart))
        XCTAssertNotEqual(old.id, fresh.id)
        old.finish()
        XCTAssertFalse(old.isCurrent)
        XCTAssertTrue(fresh.isCurrent)
    }

    func testRoutePreservesPaidAndDocumentedCallbacksWithoutAnotherSale() async throws {
        let sales = PaymentRouteRepository(), cart = await ready(sales), route = try XCTUnwrap(route(cart))
        cart.saleReadsChildNavigationBegan()
        XCTAssertTrue(cart.acceptSaleChildUpdate(PaymentRouteFixture.sale(payment: "paid"), from: route.context.ticket))
        XCTAssertTrue(route.isCurrent)
        let documented = PaymentRouteFixture.sale(payment: "paid", document: "authorized")
        XCTAssertTrue(cart.acceptSaleChildUpdate(documented, from: route.context.ticket))
        XCTAssertEqual(cart.createdSale, documented)
        XCTAssertTrue(route.isCurrent)
        XCTAssertEqual(sales.quickSaleCalls, 0)
    }

    func testNewlyCreatedSaleOpensPaymentWithoutDuplicateRegistration() async throws {
        let sales = PaymentRouteRepository(), cart = cart(sales)
        sales.previewHandler = { PaymentRouteFixture.reply($0, $1) }
        sales.quickHandler = { PaymentRouteFixture.receipt($0) }
        cart.addToCart(PaymentRouteFixture.item())
        await cart.createQuickSale()
        let sale = try XCTUnwrap(cart.createdSale)
        sales.detailResponse = BusinessSaleDetailResponse(sale: sale)
        let route = try XCTUnwrap(route(cart))
        cart.saleReadsChildNavigationBegan()
        cart.previewDisappeared()
        cart.catalogDisappeared()
        let child = route.viewModel.makeNativePaymentModel()
        await child.resume()
        XCTAssertTrue(route.isCurrent)
        XCTAssertTrue(child.hasAuthorizedRead)
        XCTAssertEqual(child.sale, sale)
        XCTAssertEqual(sales.quickSaleCalls, 1)
        XCTAssertEqual(sales.detailIds, [sale.id])
    }

    func testRouteCopiesKeepIdentityAndSharedRevocation() async throws {
        let cart = await ready(PaymentRouteRepository()), route = try XCTUnwrap(route(cart)), copy = route
        XCTAssertEqual(route, copy)
        XCTAssertEqual(Set([route, copy]).count, 1)
        copy.finish()
        XCTAssertFalse(route.isCurrent)
        XCTAssertFalse(copy.viewModel.contextIsCurrent)
    }
}

@MainActor
private final class PaymentRouteGate { var context = true; var surface = true }

@MainActor
private enum PaymentRouteFixture {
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
private final class PaymentRouteHistory: SalesHistoryRepository {
    var response = BusinessSalesHistoryResponse(sales: [PaymentRouteFixture.sale()])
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
private final class PaymentRouteContext: BusinessContextRepository {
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
private final class PaymentRouteHeld<Value> {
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

private class PaymentRouteCatalog: CatalogRepository, @unchecked Sendable {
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
private final class PaymentRouteRepository: SalesRepository, @unchecked Sendable {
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
    var cancelResponse = CancelSaleResponse(sale: PaymentRouteFixture.sale(status: "canceled"))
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
        self.detailResponse = BusinessSaleDetailResponse(sale: PaymentRouteFixture.sale())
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
