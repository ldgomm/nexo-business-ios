import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSaleCartPreviewReadLifetimeTests: XCTestCase {
    private let denied = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let conflict = APIError.server(statusCode: 409, code: "business_revision_conflict", message: "Stale revision", requestId: nil)

    override func tearDown() async throws {
        await BusinessRevisionRegistry.shared.clear()
        try await super.tearDown()
    }

    private func cart(_ sales: CartPreviewSales, native: Bool = true,
        permissions: Set<String> = ["business.full_access", "*"], gate: CartPreviewGate? = nil,
        context: CartPreviewContext? = nil) -> SaleCartViewModel {
        let gate = gate ?? CartPreviewGate()
        let value = SaleCartViewModel(organizationId: "org_test", branchId: "branch_test", activityId: "activity_test",
            revisions: CartPreviewFixture.revisions, effectivePermissions: permissions,
            catalogRepository: CartPreviewCatalog(), salesRepository: sales, contextRepository: context)
        value.addToCart(CartPreviewFixture.item())
        if native {
            value.activatePreviewRead(isContextCurrent: { gate.context }, isSurfaceActive: { gate.surface })
            value.previewAppeared(sceneIsActive: true)
        }
        sales.previewHandler = { request, revisions in CartPreviewFixture.reply(request, revisions) }
        return value
    }

    private func retiredResponse(_ change: (SaleCartViewModel, CartPreviewGate) -> Void) async {
        let sales = CartPreviewSales(); let gate = CartPreviewGate(); let value = cart(sales, gate: gate)
        let held = CartPreviewHeld<SalesPreviewResponse>()
        sales.previewHandler = { _, _ in try await held.value() }
        let task = Task { await value.loadPreview() }
        await fulfillment(of: [held.entered], timeout: 2)
        let request = sales.previewRequests[0]; let revisions = sales.previewRevisions[0]
        change(value, gate)
        held.resolve(CartPreviewFixture.reply(request, revisions)); await task.value
        XCTAssertNil(value.preview)
        XCTAssertFalse(value.hasAuthorizedPreviewRead)
        XCTAssertFalse(value.isPreviewing)
        XCTAssertTrue(value.backendPreviewWarnings.isEmpty)
        XCTAssertEqual(sales.quickSaleCalls, 0)
    }

    func testOwnReadUsesExactRequestScopeAndRevisions() async {
        let sales = CartPreviewSales(); let value = cart(sales)
        await value.loadPreview()
        XCTAssertTrue(value.hasAuthorizedPreviewRead)
        XCTAssertFalse(value.isPreviewDirty)
        XCTAssertEqual(sales.previewOrganizations, ["org_test"])
        XCTAssertEqual(sales.previewRequests[0].branchId, "branch_test")
        XCTAssertEqual(sales.previewRequests[0].activityId, "activity_test")
        XCTAssertEqual(sales.previewRevisions, [CartPreviewFixture.revisions])
        XCTAssertEqual(value.backendPreviewWarnings, ["Total comprobado"])
    }

    func testBindingDiscardsLegacyPreviewAndRepeatedBindingCannotReplaceParent() async {
        let sales = CartPreviewSales(); let value = cart(sales, native: false); let gate = CartPreviewGate()
        await value.loadPreview(); XCTAssertNotNil(value.preview)
        value.activatePreviewRead(isContextCurrent: { gate.context }, isSurfaceActive: { true })
        value.previewAppeared(sceneIsActive: true)
        XCTAssertNil(value.preview)
        value.activatePreviewRead(isContextCurrent: { true }, isSurfaceActive: { true })
        gate.context = false
        await value.loadPreview()
        XCTAssertEqual(sales.previewRequests.count, 1)
    }

    func testWildcardAndUnrelatedPermissionDoNotAuthorizePreviewEndpoint() async {
        let cases: [Set<String>] = [[], ["*"], ["sales.read"]]
        for permissions in cases {
            let sales = CartPreviewSales(); let value = cart(sales, permissions: permissions)
            await value.loadPreview(); await value.createQuickSale()
            XCTAssertEqual(sales.previewRequests.count, 0)
            XCTAssertEqual(sales.quickSaleCalls, 0)
            XCTAssertFalse(value.canPreview)
            XCTAssertFalse(value.canCreateSale)
        }
    }

    func testQuantityChangeRetiresHeldRead() async {
        await retiredResponse { value, _ in value.updateQuantity(cartItemId: value.cartItems[0].id, quantity: "2") }
    }
    func testQuantityChangeAndReversalCannotResurrectOldRead() async {
        await retiredResponse { value, _ in
            let id = value.cartItems[0].id
            value.updateQuantity(cartItemId: id, quantity: "2")
            value.updateQuantity(cartItemId: id, quantity: "1")
        }
    }
    func testCustomerSelectionRetiresHeldRead() async {
        await retiredResponse { value, _ in value.selectCustomer(CartPreviewFixture.customer) }
    }
    func testCustomerSelectionAndClearCannotResurrectOldRead() async {
        await retiredResponse { value, _ in value.selectCustomer(CartPreviewFixture.customer); value.clearCustomer() }
    }
    func testNoteChangeRetiresHeldRead() async {
        await retiredResponse { value, _ in value.updateLineNote(cartItemId: value.cartItems[0].id, note: "Nueva nota") }
    }
    func testTaxTreatmentChangeRetiresHeldRead() async {
        await retiredResponse { value, _ in value.updateTaxTreatment(cartItemId: value.cartItems[0].id, taxTreatment: .exempt) }
    }
    func testDiscountChangeRetiresHeldRead() async {
        await retiredResponse { value, _ in value.updateLineDiscount(cartItemId: value.cartItems[0].id, discount: "1") }
    }
    func testClearCartRetiresHeldRead() async { await retiredResponse { value, _ in value.clearCart() } }
    func testNewOrderRetiresHeldRead() async { await retiredResponse { value, _ in value.startNewOrder() } }
    func testDisappearanceRetiresHeldRead() async { await retiredResponse { value, _ in value.previewDisappeared() } }
    func testInactiveSceneRetiresHeldRead() async { await retiredResponse { value, _ in value.previewSceneChanged(false) } }
    func testContextPredicateHidesResponseBeforeViewCallback() async { await retiredResponse { _, gate in gate.context = false } }
    func testSurfacePredicateHidesResponseBeforeViewCallback() async { await retiredResponse { _, gate in gate.surface = false } }

    func testReturningToSurfaceRequiresNewRead() async {
        let sales = CartPreviewSales(); let value = cart(sales)
        await value.loadPreview(); XCTAssertTrue(value.hasAuthorizedPreviewRead)
        value.previewDisappeared(); value.previewAppeared(sceneIsActive: true)
        XCTAssertNil(value.preview); XCTAssertEqual(sales.previewRequests.count, 1)
        await value.loadPreview(); XCTAssertTrue(value.hasAuthorizedPreviewRead)
        XCTAssertEqual(sales.previewRequests.count, 2)
    }

    func testContextInvalidationIsPermanentForThisOwner() async {
        let sales = CartPreviewSales(); let value = cart(sales)
        await value.loadPreview(); value.invalidatePreviewContext(); value.previewAppeared(sceneIsActive: true)
        await value.loadPreview(); XCTAssertNil(value.preview)
        XCTAssertEqual(sales.previewRequests.count, 1)
    }

    func testCancellationDiscardsSuccessAndCannotSubmitSale() async {
        let sales = CartPreviewSales(); let value = cart(sales); let held = CartPreviewHeld<SalesPreviewResponse>()
        sales.previewHandler = { _, _ in try await held.value() }
        let task = Task { await value.createQuickSale() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel()
        held.resolve(CartPreviewFixture.reply(sales.previewRequests[0], sales.previewRevisions[0])); await task.value
        XCTAssertNil(value.preview); XCTAssertFalse(value.isPreviewing); XCTAssertEqual(sales.quickSaleCalls, 0)
    }

    func testNewReadSurvivesOldSuccessAndOldCleanup() async {
        let sales = CartPreviewSales(); let value = cart(sales); let held = CartPreviewHeld<SalesPreviewResponse>()
        sales.previewHandler = { _, _ in try await held.value() }
        let old = Task { await value.loadPreview() }; await fulfillment(of: [held.entered], timeout: 2)
        value.previewSurfaceChanged()
        sales.previewHandler = { request, revisions in CartPreviewFixture.reply(request, revisions) }
        await value.loadPreview(); let current = value.preview
        held.resolve(CartPreviewFixture.reply(sales.previewRequests[0], sales.previewRevisions[0])); await old.value
        XCTAssertEqual(value.preview, current); XCTAssertTrue(value.hasAuthorizedPreviewRead)
    }

    func testNewReadSurvivesOldDenial() async {
        let sales = CartPreviewSales(); let value = cart(sales); let held = CartPreviewHeld<SalesPreviewResponse>()
        sales.previewHandler = { _, _ in try await held.value() }
        let old = Task { await value.loadPreview() }; await fulfillment(of: [held.entered], timeout: 2)
        value.previewSurfaceChanged(); sales.previewHandler = { request, revisions in CartPreviewFixture.reply(request, revisions) }
        await value.loadPreview(); held.fail(denied); await old.value
        XCTAssertTrue(value.hasAuthorizedPreviewRead); XCTAssertNil(value.previewReadMessage)
    }

    func testCurrentDenialRequiresFreshOwnReadToRecover() async {
        for error in [denied, APIError.missingAccessToken, APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)] {
            let sales = CartPreviewSales(); let value = cart(sales)
            await value.loadPreview(); sales.previewHandler = { _, _ in throw error }; await value.loadPreview()
            XCTAssertNil(value.preview); XCTAssertEqual(value.previewReadMessage, BusinessReadAccessState.restrictedMessage)
            value.previewDisappeared(); value.previewAppeared(sceneIsActive: true)
            XCTAssertEqual(value.previewReadMessage, BusinessReadAccessState.restrictedMessage)
            sales.previewHandler = { request, revisions in CartPreviewFixture.reply(request, revisions) }
            await value.loadPreview(); XCTAssertTrue(value.hasAuthorizedPreviewRead); XCTAssertNil(value.previewReadMessage)
        }
    }

    func testTransportFailureDoesNotPublishZeroOrAuthorizeSale() async {
        let sales = CartPreviewSales(); let value = cart(sales)
        sales.previewHandler = { _, _ in throw APIError.transport("Offline") }
        await value.createQuickSale()
        XCTAssertNil(value.preview); XCTAssertNotNil(value.previewReadMessage); XCTAssertEqual(sales.quickSaleCalls, 0)
    }

    func testLegacyInFlightReadCannotPublishAfterNativeBinding() async {
        let sales = CartPreviewSales(); let value = cart(sales, native: false); let held = CartPreviewHeld<SalesPreviewResponse>()
        sales.previewHandler = { _, _ in try await held.value() }
        let old = Task { await value.loadPreview() }; await fulfillment(of: [held.entered], timeout: 2)
        value.activatePreviewRead(isContextCurrent: { true }, isSurfaceActive: { true }); value.previewAppeared(sceneIsActive: true)
        sales.previewHandler = { request, revisions in CartPreviewFixture.reply(request, revisions) }
        await value.loadPreview(); let current = value.preview
        held.fail(denied); await old.value
        XCTAssertEqual(value.preview, current); XCTAssertTrue(value.hasAuthorizedPreviewRead); XCTAssertNil(value.errorMessage)
    }

    func testLegacySuccessCannotResetNativePendingRead() async {
        let sales = CartPreviewSales(); let value = cart(sales, native: false)
        let first = CartPreviewHeld<SalesPreviewResponse>(); let second = CartPreviewHeld<SalesPreviewResponse>()
        sales.previewHandler = { _, _ in try await first.value() }
        let old = Task { await value.loadPreview() }; await fulfillment(of: [first.entered], timeout: 2)
        value.activatePreviewRead(isContextCurrent: { true }, isSurfaceActive: { true }); value.previewAppeared(sceneIsActive: true)
        sales.previewHandler = { _, _ in try await second.value() }
        let current = Task { await value.loadPreview() }; await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(CartPreviewFixture.reply(sales.previewRequests[0], sales.previewRevisions[0])); await old.value
        XCTAssertTrue(value.isPreviewing); XCTAssertNil(value.preview)
        second.resolve(CartPreviewFixture.reply(sales.previewRequests[1], sales.previewRevisions[1])); await current.value
        XCTAssertTrue(value.hasAuthorizedPreviewRead); XCTAssertFalse(value.isPreviewing)
    }

    func testLegacyContextRefreshCannotPublishAfterNativeBinding() async {
        let sales = CartPreviewSales(); let context = CartPreviewContext(); let value = cart(sales, native: false, context: context)
        let held = CartPreviewHeld<BusinessContextResponse>(); context.handler = { try await held.value() }; let error = conflict
        sales.previewHandler = { _, _ in throw error }
        let old = Task { await value.loadPreview() }; await fulfillment(of: [held.entered], timeout: 2)
        value.activatePreviewRead(isContextCurrent: { true }, isSurfaceActive: { true }); value.previewAppeared(sceneIsActive: true)
        held.resolve(CartPreviewFixture.context()); await old.value
        XCTAssertEqual(value.revisions, CartPreviewFixture.revisions); XCTAssertEqual(sales.previewRequests.count, 1)
        sales.previewHandler = { request, revisions in CartPreviewFixture.reply(request, revisions) }
        await value.loadPreview(); XCTAssertTrue(value.hasAuthorizedPreviewRead)
    }

    func testDraftChangedDuringPreSaleReadPreventsPost() async {
        let sales = CartPreviewSales(); let value = cart(sales); let held = CartPreviewHeld<SalesPreviewResponse>()
        sales.previewHandler = { _, _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        value.updateQuantity(cartItemId: value.cartItems[0].id, quantity: "3")
        held.resolve(CartPreviewFixture.reply(sales.previewRequests[0], sales.previewRevisions[0])); await task.value
        XCTAssertEqual(sales.quickSaleCalls, 0); XCTAssertNil(value.createdSale)
    }

    func testTwoCreateIntentsWhilePreviewPendingCannotDuplicatePost() async {
        let sales = CartPreviewSales(); let value = cart(sales); let held = CartPreviewHeld<SalesPreviewResponse>()
        sales.previewHandler = { _, _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        await value.createQuickSale(); XCTAssertEqual(sales.previewRequests.count, 1)
        held.resolve(CartPreviewFixture.reply(sales.previewRequests[0], sales.previewRevisions[0])); await task.value
        XCTAssertEqual(sales.quickSaleCalls, 1); XCTAssertNotNil(sales.lastIdempotencyKey)
    }

    func testOwnPreviewAllowsSinglePostWithExactDraftAndConsumesProof() async {
        let sales = CartPreviewSales(); let value = cart(sales)
        value.selectCustomer(CartPreviewFixture.customer)
        await value.loadPreview(); await value.createQuickSale()
        XCTAssertEqual(sales.previewRequests.count, 1); XCTAssertEqual(sales.quickSaleCalls, 1)
        XCTAssertEqual(sales.lastQuickSaleRequest?.items, sales.previewRequests[0].items)
        XCTAssertEqual(sales.lastQuickSaleRequest?.customerId, "customer_test")
        XCTAssertFalse(value.hasAuthorizedPreviewRead)
    }

    func testFailedPostIsNotRetriedAndNextIntentNeedsNewPreview() async {
        let sales = CartPreviewSales(); let value = cart(sales)
        sales.quickSaleError = APIError.transport("Offline")
        await value.createQuickSale(); XCTAssertEqual(sales.quickSaleCalls, 1)
        XCTAssertFalse(value.hasAuthorizedPreviewRead)
        await value.createQuickSale()
        XCTAssertEqual(sales.previewRequests.count, 2); XCTAssertEqual(sales.quickSaleCalls, 2)
    }

    func testRevisionConflictRefreshesOwnedContextAndRetriesReadOnce() async {
        let sales = CartPreviewSales(); let context = CartPreviewContext(); let value = cart(sales, context: context)
        let error = conflict
        sales.previewHandler = { request, revisions in
            if sales.previewRequests.count == 1 { throw error }
            return CartPreviewFixture.reply(request, revisions)
        }
        await value.loadPreview()
        XCTAssertEqual(context.calls, 1); XCTAssertEqual(sales.previewRequests.count, 2)
        XCTAssertEqual(value.revisions, CartPreviewFixture.updatedRevisions)
        XCTAssertEqual(sales.previewRequests[1].catalogRevision, CartPreviewFixture.updatedRevisions.catalogRevision)
        XCTAssertTrue(value.hasAuthorizedPreviewRead); XCTAssertEqual(sales.quickSaleCalls, 0)
    }

    func testSecondRevisionConflictStopsWithoutLoopOrSale() async {
        let sales = CartPreviewSales(); let context = CartPreviewContext(); let value = cart(sales, context: context); let error = conflict
        sales.previewHandler = { _, _ in throw error }; await value.createQuickSale()
        XCTAssertEqual(context.calls, 1); XCTAssertEqual(sales.previewRequests.count, 2)
        XCTAssertFalse(value.hasAuthorizedPreviewRead); XCTAssertEqual(sales.quickSaleCalls, 0)
    }

    func testContextRefreshCannotRebindAChangedDraft() async {
        let sales = CartPreviewSales(); let context = CartPreviewContext(); let value = cart(sales, context: context)
        let held = CartPreviewHeld<BusinessContextResponse>(); context.handler = { try await held.value() }; let error = conflict
        sales.previewHandler = { _, _ in throw error }
        let task = Task { await value.loadPreview() }; await fulfillment(of: [held.entered], timeout: 2)
        value.startNewOrder(); held.resolve(CartPreviewFixture.context()); await task.value
        XCTAssertEqual(value.revisions, CartPreviewFixture.revisions)
        XCTAssertEqual(sales.previewRequests.count, 1); XCTAssertFalse(value.hasAuthorizedPreviewRead)
    }

    func testForeignOrRestrictedRefreshedContextCannotRetry() async {
        for response in [CartPreviewFixture.context(organization: "other"), CartPreviewFixture.context(branchStatus: "SUSPENDED"),
            CartPreviewFixture.context(activityStatus: "INACTIVE"), CartPreviewFixture.context(permissions: ["*"])] {
            let sales = CartPreviewSales(); let context = CartPreviewContext(); context.response = response
            let value = cart(sales, context: context); let error = conflict
            sales.previewHandler = { _, _ in throw error }; await value.loadPreview()
            XCTAssertEqual(sales.previewRequests.count, 1); XCTAssertFalse(value.previewContextIsCurrent)
            XCTAssertEqual(value.revisions, CartPreviewFixture.revisions)
        }
    }

    private func rejectJSON(_ mutation: (inout [String: Any]) -> Void) async throws {
        var object = CartPreviewFixture.object(); mutation(&object)
        let response = try JSONDecoder().decode(SalesPreviewResponse.self, from: JSONSerialization.data(withJSONObject: object))
        let sales = CartPreviewSales(); let value = cart(sales)
        sales.previewHandler = { _, _ in response }; await value.createQuickSale()
        XCTAssertNil(value.preview); XCTAssertFalse(value.hasAuthorizedPreviewRead)
        XCTAssertEqual(sales.quickSaleCalls, 0)
    }

    func testCanonicalEndpointResponseDecodesAndAuthorizesRead() async throws {
        let response = try JSONDecoder().decode(SalesPreviewResponse.self, from: JSONSerialization.data(withJSONObject: CartPreviewFixture.object()))
        let sales = CartPreviewSales(); let value = cart(sales); sales.previewHandler = { _, _ in response }
        await value.loadPreview(); XCTAssertTrue(value.hasAuthorizedPreviewRead)
        XCTAssertEqual(value.preview?.totals.total.amount, "12.00")
    }
    func testMissingTotalsCannotBecomeSuccessfulZeroPreview() async throws { try await rejectJSON { $0.removeValue(forKey: "totals") } }
    func testPartialTotalsCannotUseLegacyDefaultsAsProof() async throws {
        try await rejectJSON { object in var totals = object["totals"] as? [String: Any] ?? [:]; totals.removeValue(forKey: "taxTotal"); object["totals"] = totals }
    }
    func testMissingRevisionCannotAuthorizePreview() async throws { try await rejectJSON { $0.removeValue(forKey: "revisions") } }
    func testMismatchedRevisionCannotAuthorizePreview() async throws { try await rejectJSON { $0["revisions"] = ["catalogRevision": "other", "taxConfigurationRevision": "tax_test"] } }
    func testEmptyItemsCannotAuthorizeNonemptyDraft() async throws { try await rejectJSON { $0["items"] = [] } }
    func testForeignItemCannotAuthorizeDraft() async throws { try await rejectJSON { $0["items"] = [CartPreviewFixture.line(catalog: "other")] } }
    func testWrongQuantityCannotAuthorizeDraft() async throws { try await rejectJSON { $0["items"] = [CartPreviewFixture.line(quantity: "2")] } }
    func testMissingQuantityCannotUseDecoderFallbackAsProof() async throws {
        try await rejectJSON { var line = CartPreviewFixture.line(); line.removeValue(forKey: "quantity"); $0["items"] = [line] }
    }
    func testInvalidMoneyAndCurrencyCannotAuthorizeDraft() async throws {
        for amount in ["NaN", "12junk", "-1.00"] {
            try await rejectJSON { $0["items"] = [CartPreviewFixture.line(amount: amount)] }
        }
        try await rejectJSON { $0["items"] = [CartPreviewFixture.line(currency: "EUR")] }
        try await rejectJSON { object in
            object["items"] = [CartPreviewFixture.line(currency: "EUR")]
            var totals = object["totals"] as? [String: [String: String]] ?? [:]
            for key in Array(totals.keys) { totals[key]?["currency"] = "EUR" }
            object["totals"] = totals
        }
    }
    func testMissingCurrencyCannotUseDefaultCurrencyAsProof() async throws {
        try await rejectJSON { var line = CartPreviewFixture.line(); line["unitPrice"] = ["amount": "12.00"]; $0["items"] = [line] }
    }
}

@MainActor
private final class CartPreviewGate { var context = true; var surface = true }

@MainActor
private enum CartPreviewFixture {
    static let revisions = BusinessRevisions(catalogRevision: "catalog_test", taxConfigurationRevision: "tax_test")
    static let updatedRevisions = BusinessRevisions(catalogRevision: "catalog_new", taxConfigurationRevision: "tax_new")
    static let customer = BusinessCustomer(id: "customer_test", displayName: "Cliente", identificationType: .unknown, identificationNumber: "")
    static func item() -> BusinessCatalogItem {
        BusinessCatalogItem(id: "item_test", name: "Servicio", type: "service", status: "active", canSell: true,
            price: MoneyAmount(amount: "12.00"), taxProfileCode: "iva_0", tracksInventory: false)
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
    static func context(organization: String = "org_test", branchStatus: String = "ACTIVE", activityStatus: String = "ACTIVE",
        permissions: Set<String> = ["business.full_access"]) -> BusinessContextResponse {
        let base = PreviewData.businessContext
        return BusinessContextResponse(user: base.user,
            organization: BusinessOrganization(id: organization, commercialName: "Negocio", legalName: "Negocio", taxId: "", countryCode: "EC"),
            branches: [BusinessBranch(id: "branch_test", name: "Sucursal", code: nil, status: branchStatus)],
            activities: [BusinessActivity(id: "activity_test", code: "retail", name: "Actividad", activityType: "retail", workflowMode: "retail", status: activityStatus)],
            activeModules: base.activeModules, effectivePermissions: permissions, revisions: updatedRevisions, readiness: base.readiness)
    }
    static func line(catalog: String = "item_test", quantity: String = "1", amount: String = "12.00", currency: String = "USD") -> [String: Any] {
        ["id": "preview-line-1", "catalogItemId": catalog, "name": "Servicio", "quantity": quantity,
         "unitPrice": ["amount": amount, "currency": currency], "lineTotal": ["amount": amount, "currency": currency]]
    }
    static func object() -> [String: Any] {
        ["items": [line()], "totals": ["subtotalWithoutTaxes": ["amount": "12.00", "currency": "USD"],
            "discountTotal": ["amount": "0.00", "currency": "USD"], "taxTotal": ["amount": "0.00", "currency": "USD"],
            "grandTotal": ["amount": "12.00", "currency": "USD"]],
         "revisions": ["catalogRevision": "catalog_test", "taxConfigurationRevision": "tax_test"], "warnings": []]
    }
}

@MainActor
private final class CartPreviewContext: BusinessContextRepository {
    var calls = 0
    var response = CartPreviewFixture.context()
    var handler: (() async throws -> BusinessContextResponse)?
    func getContext(organizationId: String) async throws -> BusinessContextResponse {
        calls += 1
        if let handler { return try await handler() }
        return response
    }
}
@MainActor
private final class CartPreviewHeld<Value> {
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

private class CartPreviewCatalog: CatalogRepository, @unchecked Sendable {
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

private class CartPreviewSales: SalesRepository, @unchecked Sendable {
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
        BusinessSaleDetailResponse(sale: quickSaleResponse.sale)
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
        PreviewData.canceledSaleResponse
    }
}
