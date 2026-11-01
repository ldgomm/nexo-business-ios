import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSaleCartEditCommandLifetimeTests: XCTestCase {
    private var journalDirectories: [URL] = []
    override func tearDown() async throws {
        await BusinessRevisionRegistry.shared.clear()
        for directory in journalDirectories { try? FileManager.default.removeItem(at: directory) }
        journalDirectories = []
        try await super.tearDown()
    }
    private func cart(_ sales: CartEditRepository, gate: CartEditGate? = nil, native: Bool = true,
        permissions: Set<String> = ["business.full_access", "*"], context: CartEditContext? = nil,
        history: CartEditHistory? = nil) -> SaleCartViewModel {
        let gate = gate ?? CartEditGate()
        let value = SaleCartViewModel(organizationId: "org_test", branchId: "branch_test", activityId: "activity_test",
            revisions: CartEditFixture.revisions, effectivePermissions: permissions,
            catalogRepository: CartEditCatalog(), salesRepository: sales, salesHistoryRepository: history,
            contextRepository: context, editingSale: sales.detailResponse.sale)
        if native {
            value.activateSaleReads(isContextCurrent: { gate.context }, isSurfaceActive: { gate.surface })
            value.saleReadsAppeared(sceneIsActive: true)
        }
        return value
    }
    private func ready(_ sales: CartEditRepository, allSteps: Bool = false, gate: CartEditGate? = nil,
        native: Bool = true, context: CartEditContext? = nil, history: CartEditHistory? = nil) async -> SaleCartViewModel {
        if allSteps {
            sales.detailResponse = BusinessSaleDetailResponse(sale: CartEditFixture.sale(items: [
                CartEditFixture.line(), CartEditFixture.line(id: "remove_line", catalog: "remove_item")]))
        }
        let value = cart(sales, gate: gate, native: native, context: context, history: history)
        if native { await value.loadEditingSaleDetailIfNeeded() }
        value.updateQuantity(cartItemId: "line_test", quantity: "2")
        if allSteps {
            value.removeFromCart(cartItemId: "remove_line")
            value.addToCart(CartEditFixture.item(id: "new_item"))
            value.clearCustomer()
        }
        XCTAssertTrue(value.canSaveRegisteredSaleChanges)
        return value
    }
    private func failed(_ error: Error = URLError(.timedOut), allSteps: Bool = false,
        context: CartEditContext? = nil) async -> (SaleCartViewModel, CartEditRepository) {
        let sales = CartEditRepository(), value = await ready(sales, allSteps: allSteps, context: context)
        sales.editHandler = { _ in throw error }
        await value.saveRegisteredSaleChanges()
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(value.isCreatingSale)
        return (value, sales)
    }
    private func stopAfter(_ kind: String, change: @MainActor (SaleCartViewModel) -> Void) async {
        let sales = CartEditRepository(), value = await ready(sales, allSteps: true)
        let held = CartEditHeld<QuickSaleResponse>()
        sales.editHandler = { step in
            if step == kind { return try await held.value() }
            return QuickSaleResponse(sale: CartEditFixture.sale())
        }
        let task = Task { await value.saveRegisteredSaleChanges() }
        await fulfillment(of: [held.entered], timeout: 2)
        let calls = sales.editKinds
        change(value)
        let before = value.createdSale, info = value.infoMessage, items = value.cartItems
        held.resolve(QuickSaleResponse(sale: CartEditFixture.sale()))
        await task.value
        XCTAssertEqual(sales.editKinds, calls)
        XCTAssertEqual(value.createdSale, before); XCTAssertEqual(value.infoMessage, info)
        XCTAssertEqual(value.cartItems, items); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(value.isCreatingSale)
    }
    private func acknowledgedStop(allSteps: Bool = false) async -> (SaleCartViewModel, CartEditRepository) {
        let sales = CartEditRepository(), value = await ready(sales, allSteps: allSteps)
        sales.editHandler = { _ in
            value.saleReadsChildNavigationBegan()
            return QuickSaleResponse(sale: CartEditFixture.sale())
        }
        await value.saveRegisteredSaleChanges()
        value.saleReadsAppeared(sceneIsActive: true)
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        return (value, sales)
    }

    func testSuccessfulSingleUpdatePublishesAndUnlocks() async {
        let sales = CartEditRepository(), value = await ready(sales)
        let receipt = CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")])
        sales.editHandler = { _ in QuickSaleResponse(sale: receipt) }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update"])
        XCTAssertEqual(value.createdSale?.id, receipt.id); XCTAssertEqual(value.quantity(for: "line_test"), "2")
        XCTAssertFalse(value.registeredSaleHasUnsavedChanges); XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(value.isCreatingSale); XCTAssertTrue(value.canEditCart)
    }
    func testFourStepSequenceFreezesTargetsRevisionsAndRequestIdentities() async throws {
        let sales = CartEditRepository(), value = await ready(sales, allSteps: true)
        let receipt = CartEditFixture.sale(customer: nil, items: [CartEditFixture.line(quantity: "2"),
            CartEditFixture.line(id: "new_line", catalog: "new_item")])
        sales.editHandler = { _ in QuickSaleResponse(sale: receipt) }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update", "add", "remove", "customer"])
        XCTAssertEqual(sales.editIds, Array(repeating: "sale_test", count: 4))
        XCTAssertEqual(sales.editOrganizations, Array(repeating: "org_test", count: 4))
        XCTAssertTrue(sales.editRevisions.allSatisfy { $0 == CartEditFixture.revisions })
        let update = try XCTUnwrap(sales.lastBulkUpdateRequest), add = try XCTUnwrap(sales.lastBulkAddRequest)
        let remove = try XCTUnwrap(sales.lastBulkRemoveRequest), customer = try XCTUnwrap(sales.lastUpdateCustomerRequest)
        XCTAssertEqual(update.items.map(\.saleItemId), ["line_test"])
        XCTAssertEqual(update.items.first?.replacement.quantity.value, "2")
        XCTAssertEqual(add.items.map(\.catalogItemId), ["new_item"])
        XCTAssertEqual(remove.saleItemIds, ["remove_line"]); XCTAssertNil(customer.customerId)
        XCTAssertEqual(Set([update.requestId, add.requestId, remove.requestId, customer.requestId]).count, 4)
        XCTAssertEqual(sales.editKeys.count, 4); XCTAssertNotEqual(sales.editKeys[0], sales.editKeys[1])
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(value.registeredSaleHasUnsavedChanges)
        XCTAssertEqual(Set(value.cartItems.map(\.id)), Set(["line_test", "new_line"]))
    }
    func testEntrySnapshotCannotDispatchBeforeOwnRead() async {
        let sales = CartEditRepository(), value = cart(sales)
        value.updateQuantity(cartItemId: "line_test", quantity: "2")
        await value.saveRegisteredSaleChanges()
        XCTAssertTrue(sales.editKinds.isEmpty); XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testUnchangedDraftDoesNotDispatch() async {
        let sales = CartEditRepository(), value = cart(sales)
        await value.loadEditingSaleDetailIfNeeded(); await value.saveRegisteredSaleChanges()
        XCTAssertTrue(sales.editKinds.isEmpty)
    }
    func testCanonicalAccessRequired() async {
        let sales = CartEditRepository(), value = cart(sales, permissions: ["*"])
        await value.loadEditingSaleDetailIfNeeded(); await value.saveRegisteredSaleChanges()
        XCTAssertTrue(sales.editKinds.isEmpty); XCTAssertTrue(sales.detailIds.isEmpty)
    }
    func testMissingScopeInOwnReadCannotAuthorizeEdit() async {
        for sale in [CartEditFixture.sale(organization: nil), CartEditFixture.sale(activity: nil)] {
            let sales = CartEditRepository(); sales.detailResponse = BusinessSaleDetailResponse(sale: sale)
            let value = await ready(sales)
            await value.saveRegisteredSaleChanges()
            XCTAssertTrue(sales.editKinds.isEmpty); XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
        }
    }
    func testInvalidQuantityCannotDispatch() async {
        let sales = CartEditRepository(), value = await ready(sales)
        value.updateQuantity(cartItemId: "line_test", quantity: "0")
        await value.saveRegisteredSaleChanges(); XCTAssertTrue(sales.editKinds.isEmpty)
    }
    func testPaidSaleCannotDispatch() async {
        let sales = CartEditRepository(); sales.detailResponse = BusinessSaleDetailResponse(sale: CartEditFixture.sale(payment: "paid"))
        let value = cart(sales); await value.loadEditingSaleDetailIfNeeded()
        value.updateQuantity(cartItemId: "line_test", quantity: "2")
        await value.saveRegisteredSaleChanges(); XCTAssertTrue(sales.editKinds.isEmpty)
    }
    func testActiveChildRouteCannotStartEdit() async throws {
        let sales = CartEditRepository(), value = await ready(sales)
        let sale = try XCTUnwrap(value.createdSale)
        let route = try XCTUnwrap(value.beginSaleChildUpdate(for: sale, source: .detail))
        await value.saveRegisteredSaleChanges(); XCTAssertTrue(sales.editKinds.isEmpty)
        value.endSaleChildUpdate(route)
    }
    func testDuplicateSaveAndRecoveryCannotOverlapPhysicalRequest() async {
        let sales = CartEditRepository(), value = await ready(sales)
        let held = CartEditHeld<QuickSaleResponse>(); sales.editHandler = { _ in try await held.value() }
        let task = Task { await value.saveRegisteredSaleChanges() }
        await fulfillment(of: [held.entered], timeout: 2)
        await value.saveRegisteredSaleChanges(); await value.checkRegisteredSaleEdit()
        XCTAssertEqual(sales.editKinds.count, 1); XCTAssertEqual(sales.detailIds.count, 1)
        XCTAssertTrue(value.isCreatingSale); XCTAssertFalse(value.canCheckRegisteredSaleEdit)
        held.fail(URLError(.timedOut)); await task.value
    }
    func testPendingOperationBlocksDraftCustomerNewOrderAndChildMutations() async {
        let (value, sales) = await failed()
        let items = value.cartItems, customer = value.selectedCustomer, sale = value.createdSale
        value.updateQuantity(cartItemId: "line_test", quantity: "9"); value.removeFromCart(cartItemId: "line_test")
        value.addToCart(CartEditFixture.item(id: "other")); value.clearCustomer(); value.startNewOrder()
        XCTAssertEqual(value.cartItems, items); XCTAssertEqual(value.selectedCustomer, customer); XCTAssertEqual(value.createdSale, sale)
        XCTAssertFalse(value.canEditCart); XCTAssertFalse(value.canStartNewOrder); XCTAssertFalse(value.canCollectCreatedSale)
        XCTAssertFalse(value.canOpenCreatedSaleDocuments); XCTAssertFalse(value.canSaveRegisteredSaleChanges)
        XCTAssertNil(value.beginSaleChildUpdate(for: CartEditFixture.sale(), source: .detail))
        await value.saveRegisteredSaleChanges(); XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testSceneRetirementAfterUpdateStopsAdd() async { await stopAfter("update") { $0.saleReadsSceneChanged(false) } }
    func testDisappearanceAfterAddStopsRemove() async { await stopAfter("add") { $0.saleReadsDisappeared() } }
    func testContextInvalidationAfterRemoveStopsCustomerUpdate() async { await stopAfter("remove") { $0.invalidateSaleReadsContext() } }
    func testLastCustomerReplyAfterSurfaceRetirementCannotPublish() async { await stopAfter("customer") { $0.saleReadsSurfaceChanged() } }
    func testChildNavigationStopsRemainingSteps() async { await stopAfter("update") { $0.saleReadsChildNavigationBegan() } }
    func testSameContextReappearanceCannotReviveOldEdit() async {
        await stopAfter("update") { $0.saleReadsDisappeared(); $0.saleReadsAppeared(sceneIsActive: true) }
    }
    func testPredicateLossAtReplyStopsSequence() async {
        for contextLoss in [true, false] {
            let gate = CartEditGate(), sales = CartEditRepository(), value = await ready(sales, allSteps: true, gate: gate)
            let held = CartEditHeld<QuickSaleResponse>(); sales.editHandler = { _ in try await held.value() }
            let task = Task { await value.saveRegisteredSaleChanges() }
            await fulfillment(of: [held.entered], timeout: 2)
            if contextLoss { gate.context = false } else { gate.surface = false }
            held.resolve(QuickSaleResponse(sale: CartEditFixture.sale())); await task.value
            XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
            XCTAssertFalse(value.canCheckRegisteredSaleEdit)
        }
    }
    func testCancelledTaskKeepsUncertaintyAndStopsSequence() async {
        let sales = CartEditRepository(), value = await ready(sales, allSteps: true)
        let held = CartEditHeld<QuickSaleResponse>(); sales.editHandler = { _ in try await held.value() }
        let task = Task { await value.saveRegisteredSaleChanges() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel()
        held.resolve(QuickSaleResponse(sale: CartEditFixture.sale())); await task.value
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertTrue(value.registeredSaleHasUnsavedChanges); XCTAssertFalse(value.isCreatingSale)
    }
    func testRetirementCannotReleasePhysicalLockOrLaunchOwnReads() async {
        let sales = CartEditRepository(), history = CartEditHistory(), value = await ready(sales, history: history)
        let held = CartEditHeld<QuickSaleResponse>(); sales.editHandler = { _ in try await held.value() }
        let task = Task { await value.saveRegisteredSaleChanges() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        await value.loadEditingSaleDetailIfNeeded(); await value.refreshPendingSales(); await value.checkRegisteredSaleEdit()
        XCTAssertTrue(value.isCreatingSale); XCTAssertEqual(sales.detailIds.count, 1); XCTAssertTrue(history.requests.isEmpty)
        held.fail(URLError(.timedOut)); await task.value
        XCTAssertFalse(value.isCreatingSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testWrongReceiptScopeStopsAllRemainingCommands() async {
        for sale in [CartEditFixture.sale(id: "other"), CartEditFixture.sale(organization: nil),
            CartEditFixture.sale(organization: "other"), CartEditFixture.sale(branch: "other"),
            CartEditFixture.sale(activity: nil), CartEditFixture.sale(activity: "other")] {
            let sales = CartEditRepository(), value = await ready(sales, allSteps: true), before = value.createdSale
            sales.editHandler = { _ in QuickSaleResponse(sale: sale) }
            await value.saveRegisteredSaleChanges()
            XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertEqual(value.createdSale, before)
            XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        }
    }
    func testDuplicateReceiptItemIdsCannotPublishOrContinue() async {
        let sales = CartEditRepository(), value = await ready(sales, allSteps: true)
        sales.editHandler = { _ in QuickSaleResponse(sale: CartEditFixture.sale(items: [CartEditFixture.line(), CartEditFixture.line()])) }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testPaidReceiptStopsRemainingCommands() async {
        let sales = CartEditRepository(), value = await ready(sales, allSteps: true)
        sales.editHandler = { _ in QuickSaleResponse(sale: CartEditFixture.sale(payment: "paid")) }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testRevisionConflictNeverRefreshesOrReplaysPartialSequence() async {
        let context = CartEditContext(), sales = CartEditRepository(), value = await ready(sales, allSteps: true, context: context)
        sales.editHandler = { step in
            if step == "add" { throw APIError.server(statusCode: 409, code: "business_revision_conflict", message: "Stale", requestId: nil) }
            return QuickSaleResponse(sale: CartEditFixture.sale())
        }
        await value.saveRegisteredSaleChanges(); await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update", "add"]); XCTAssertEqual(context.calls, 0)
        XCTAssertEqual(sales.detailIds.count, 1); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testAuthorizationDenialHidesSaleAndRequiresOwnRecoveryRead() async {
        for code in [401, 403] {
            let (value, sales) = await failed(APIError.server(statusCode: code, code: nil, message: "Denied", requestId: nil))
            XCTAssertNil(value.createdSale); XCTAssertTrue(value.cartItems.isEmpty)
            XCTAssertEqual(value.registeredSaleEditMessage, BusinessReadAccessState.restrictedMessage)
            await value.loadEditingSaleDetailIfNeeded(); XCTAssertEqual(sales.detailIds.count, 1)
            await value.checkRegisteredSaleEdit(); XCTAssertFalse(value.canUseCheckedRegisteredSale)
            XCTAssertNil(value.createdSale)
            value.useCheckedRegisteredSale(); XCTAssertNil(value.createdSale)
            XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        }
    }
    func testMissingAccessTokenRetainsOperation() async {
        let (value, _) = await failed(APIError.missingAccessToken)
        XCTAssertNil(value.createdSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testLateDenialCannotReplaceNewLifetimeMessage() async {
        let sales = CartEditRepository(), value = await ready(sales)
        let held = CartEditHeld<QuickSaleResponse>(); sales.editHandler = { _ in try await held.value() }
        let task = Task { await value.saveRegisteredSaleChanges() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        value.infoMessage = "Mensaje vigente"
        held.fail(APIError.server(statusCode: 403, code: nil, message: "Denied", requestId: nil)); await task.value
        XCTAssertEqual(value.infoMessage, "Mensaje vigente")
        XCTAssertNotEqual(value.registeredSaleEditMessage, BusinessReadAccessState.restrictedMessage)
    }
    func testRecoveryReadDoesNotAutoApplyOrReplayWrites() async {
        let (value, sales) = await acknowledgedStop(allSteps: true), before = value.cartItems
        let remote = CartEditFixture.sale(items: [CartEditFixture.line(quantity: "7")])
        sales.detailResponse = BusinessSaleDetailResponse(sale: remote)
        await value.checkRegisteredSaleEdit()
        XCTAssertEqual(value.cartItems, before); XCTAssertTrue(value.registeredSaleHasUnsavedChanges)
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit); XCTAssertTrue(value.canUseCheckedRegisteredSale)
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertEqual(sales.detailIds, ["sale_test", "sale_test"])
        value.useCheckedRegisteredSale()
        XCTAssertEqual(value.quantity(for: "line_test"), "7"); XCTAssertFalse(value.registeredSaleHasUnsavedChanges)
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit); XCTAssertTrue(value.hasAuthorizedEditingSaleRead)
        XCTAssertTrue(value.canEditCart); XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testRecoveredPaidSaleRemainsReadOnly() async {
        let (value, sales) = await acknowledgedStop(); sales.detailResponse = BusinessSaleDetailResponse(sale: CartEditFixture.sale(payment: "paid"))
        await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(value.canEditCart)
        XCTAssertEqual(value.createdSale?.paymentStatus, "paid")
    }
    func testRecoveryRequiresExplicitFreshProof() async {
        let (value, sales) = await acknowledgedStop()
        value.useCheckedRegisteredSale(); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        await value.checkRegisteredSaleEdit(); XCTAssertTrue(value.canUseCheckedRegisteredSale)
        value.saleReadsSurfaceChanged(); XCTAssertFalse(value.canUseCheckedRegisteredSale)
        value.useCheckedRegisteredSale(); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit); XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testLateRecoveryReadCannotUnlockReappearedCart() async {
        let (value, sales) = await acknowledgedStop(), held = CartEditHeld<BusinessSaleDetailResponse>()
        sales.detailHandler = { try await held.value() }
        let task = Task { await value.checkRegisteredSaleEdit() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        held.resolve(BusinessSaleDetailResponse(sale: CartEditFixture.sale())); await task.value
        XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertNil(value.createdSale); XCTAssertFalse(value.isCreatingSale)
    }
    func testCancelledRecoveryReadDoesNotGrantProof() async {
        let (value, sales) = await acknowledgedStop(), held = CartEditHeld<BusinessSaleDetailResponse>()
        sales.detailHandler = { try await held.value() }
        let task = Task { await value.checkRegisteredSaleEdit() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel()
        held.resolve(BusinessSaleDetailResponse(sale: CartEditFixture.sale())); await task.value
        XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testWrongRecoveryIdentityOrDuplicateItemsCannotUnlock() async {
        for sale in [CartEditFixture.sale(id: "other"), CartEditFixture.sale(organization: nil),
            CartEditFixture.sale(branch: "other"), CartEditFixture.sale(activity: nil),
            CartEditFixture.sale(items: [CartEditFixture.line(), CartEditFixture.line()])] {
            let (value, sales) = await acknowledgedStop(); sales.detailResponse = BusinessSaleDetailResponse(sale: sale)
            await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
            XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        }
    }
    func testFailedSecondCheckRevokesPreviousRecoveryProof() async {
        let (value, sales) = await acknowledgedStop(); await value.checkRegisteredSaleEdit()
        XCTAssertTrue(value.canUseCheckedRegisteredSale)
        sales.detailError = URLError(.timedOut); await value.checkRegisteredSaleEdit()
        XCTAssertFalse(value.canUseCheckedRegisteredSale); value.useCheckedRegisteredSale()
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testRecoveryDenialCannotBeClearedByBareUpdate() async {
        let (value, sales) = await acknowledgedStop()
        sales.detailError = APIError.server(statusCode: 403, code: nil, message: "Denied", requestId: nil)
        await value.checkRegisteredSaleEdit(); value.updateCreatedSale(CartEditFixture.sale())
        XCTAssertNil(value.createdSale); XCTAssertFalse(value.canUseCheckedRegisteredSale)
        sales.detailError = nil; await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead); XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testRepeatedRecoveryCheckCannotOverlapPhysicalRead() async {
        let (value, sales) = await acknowledgedStop(), held = CartEditHeld<BusinessSaleDetailResponse>()
        sales.detailHandler = { try await held.value() }
        let task = Task { await value.checkRegisteredSaleEdit() }
        await fulfillment(of: [held.entered], timeout: 2)
        await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale(); await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.detailIds.count, 2); XCTAssertEqual(sales.editKinds, ["update"])
        held.resolve(BusinessSaleDetailResponse(sale: CartEditFixture.sale())); await task.value
    }
    func testGetCannotResolveTimedOutWriteEvenWhenSaleLooksUpdated() async {
        let (value, sales) = await failed()
        sales.detailResponse = BusinessSaleDetailResponse(sale: CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")]))
        await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(value.canSaveRegisteredSaleChanges); XCTAssertFalse(value.canStartNewOrder)
        XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testSuccessfulEarlierStepCannotResolveLaterTimeoutByGet() async {
        let sales = CartEditRepository(), value = await ready(sales, allSteps: true)
        sales.editHandler = { kind in
            if kind == "add" { throw URLError(.timedOut) }
            return QuickSaleResponse(sale: CartEditFixture.sale())
        }
        await value.saveRegisteredSaleChanges(); await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertEqual(sales.editKinds, ["update", "add"])
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(value.canUseCheckedRegisteredSale)
    }
    func testLegacyUnboundSaveRetainsSuccessfulBehavior() async {
        let sales = CartEditRepository(), value = await ready(sales, native: false)
        sales.editHandler = { _ in QuickSaleResponse(sale: CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")])) }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertFalse(value.isCreatingSale)
        XCTAssertFalse(value.registeredSaleHasUnsavedChanges); XCTAssertEqual(value.quantity(for: "line_test"), "2")
    }
    func testNativeActivationDuringLegacyEditStopsChainAndKeepsUncertainty() async {
        let sales = CartEditRepository(), value = await ready(sales, allSteps: true, native: false)
        let held = CartEditHeld<QuickSaleResponse>(); sales.editHandler = { _ in try await held.value() }
        let task = Task { await value.saveRegisteredSaleChanges() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.activateSaleReads(isContextCurrent: { true }, isSurfaceActive: { true })
        value.saleReadsAppeared(sceneIsActive: true)
        held.resolve(QuickSaleResponse(sale: CartEditFixture.sale())); await task.value
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertNil(value.createdSale)
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(value.isCreatingSale)
        await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
    }

    private func journalSetup(directory: URL? = nil) -> (URL, SaleCommandOutcomeStore, CartEditRepository) {
        let location = directory ?? FileManager.default.temporaryDirectory.appendingPathComponent("cart-edit-read-" + UUID().uuidString)
        if directory == nil { journalDirectories.append(location) }
        let store = SaleCommandOutcomeStore(directory: location, namespace: "server-test")
        let sales = CartEditRepository(); sales.commandOutcomeStore = store
        return (location, store, sales)
    }
    @discardableResult
    private func journalCycle(_ store: SaleCommandOutcomeStore, sale: String = "sale_test", organization: String = "org_test",
        complete: Bool = true) throws -> UUID {
        let owner = UUID()
        try store.begin(organizationId: organization, saleId: sale, owner: owner, command: .confirm,
            idempotencyKey: .init(rawValue: "fixture-" + owner.uuidString))
        if complete { try store.complete(organizationId: organization, saleId: sale, owner: owner) }
        return owner
    }
    private func journalFile(_ location: URL) throws -> URL {
        let files = try FileManager.default.contentsOfDirectory(at: location, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        XCTAssertEqual(files.count, 1)
        return try XCTUnwrap(files.first)
    }
    // A foreign-process/corruption fixture, never a participating app writer.
    // App writers must fail while the edit owns the pending record.
    @discardableResult
    private func replaceJournalFixture(_ directory: URL, completed: Bool = true) throws -> UUID {
        let file = try journalFile(directory), owner = UUID()
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        record["owner"] = owner.uuidString
        record["command"] = "confirm"
        record["idempotencyKey"] = "foreign-fixture-" + owner.uuidString
        record["format"] = completed ? 2 : 1
        if completed { record["completed"] = true } else { record.removeValue(forKey: "completed") }
        try JSONSerialization.data(withJSONObject: record).write(to: file, options: .atomic)
        return owner
    }
    private func journalStopped(complete: Bool = true) async -> (URL, SaleCommandOutcomeStore, CartEditRepository, SaleCartViewModel) {
        let (location, store, sales) = journalSetup(), value = await ready(sales, allSteps: true)
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead)
        XCTAssertTrue(value.registeredSaleHasUnsavedChanges)
        XCTAssertEqual(value.quantity(for: "line_test"), "2")
        sales.editHandler = { _ in
            if !complete { throw URLError(.timedOut) }
            value.saleReadsChildNavigationBegan()
            return QuickSaleResponse(sale: CartEditFixture.sale())
        }
        await value.saveRegisteredSaleChanges()
        // Only the acknowledged branch navigated away. A timeout stays on its original surface.
        if complete { value.saleReadsAppeared(sceneIsActive: true) }
        XCTAssertEqual(sales.editKinds, ["update"])
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(value.isCreatingSale)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        return (location, store, sales, value)
    }
    func testJournalEditFreshOwnReadAllowsChangesAndPersistsCompletion() async throws {
        let (directory, store, sales) = journalSetup(), value = await ready(sales)
        XCTAssertTrue(value.canUseSaleCartReadState)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        let receipt = CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")])
        sales.editHandler = { _ in QuickSaleResponse(sale: receipt) }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update"])
        let completed = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        XCTAssertNotNil(completed.owner); XCTAssertFalse(completed.isPending)
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(value.registeredSaleHasUnsavedChanges)
        XCTAssertFalse(value.isCreatingSale)
        XCTAssertEqual(value.createdSale?.id, receipt.id)
        XCTAssertEqual(value.quantity(for: "line_test"), "2")
        XCTAssertTrue(value.canUseSaleCartReadState)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
    }
    func testJournalEditCompletedStampBeforeReadAllowsNewOwnedCompletion() async throws {
        let (directory, store, sales) = journalSetup()
        try journalCycle(store); let file = try journalFile(directory), before = try Data(contentsOf: file)
        let value = await ready(sales)
        let receipt = CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")])
        sales.editHandler = { _ in QuickSaleResponse(sale: receipt) }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update"])
        XCTAssertNotEqual(try Data(contentsOf: file), before)
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(value.registeredSaleHasUnsavedChanges)
        XCTAssertFalse(value.isCreatingSale)
        XCTAssertEqual(value.createdSale?.id, receipt.id)
        XCTAssertEqual(value.quantity(for: "line_test"), "2")
        XCTAssertTrue(value.canUseSaleCartReadState)
    }
    func testJournalEditPendingBeforeReadKeepsOwnReadButBlocksDraftAndDispatch() async throws {
        let (_, store, sales) = journalSetup(); try journalCycle(store, complete: false)
        let value = cart(sales); await value.loadEditingSaleDetailIfNeeded()
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead); XCTAssertNotNil(value.createdSale)
        XCTAssertFalse(value.canUseSaleCartReadState); XCTAssertFalse(value.canEditCart)
        XCTAssertTrue(value.needsEditingSaleRead); XCTAssertNotNil(value.editingSaleReadMessage)
        value.updateQuantity(cartItemId: "line_test", quantity: "3")
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(value.quantity(for: "line_test"), "1"); XCTAssertEqual(sales.editKinds, [])
    }
    func testJournalEditPendingAfterDraftBlocksSaveAndPreservesLocalDraft() async throws {
        let (_, store, sales) = journalSetup(), value = await ready(sales)
        let before = value.cartItems, sale = value.createdSale
        try journalCycle(store, complete: false)
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, []); XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertEqual(value.cartItems, before); XCTAssertEqual(value.createdSale, sale)
        XCTAssertTrue(value.registeredSaleHasUnsavedChanges); XCTAssertFalse(value.canSaveRegisteredSaleChanges)
    }
    func testJournalEditCompletedCycleAfterReadRequiresExplicitReload() async throws {
        let (_, store, sales) = journalSetup(), value = await ready(sales)
        try journalCycle(store)
        XCTAssertFalse(value.canSaveRegisteredSaleChanges); XCTAssertTrue(value.needsEditingSaleRead)
        await value.saveRegisteredSaleChanges(); XCTAssertEqual(sales.editKinds, [])
        await value.loadEditingSaleDetailIfNeeded()
        XCTAssertEqual(sales.detailIds.count, 1); XCTAssertEqual(value.quantity(for: "line_test"), "2")
        XCTAssertFalse(value.canUseSaleCartReadState)
        await value.reloadEditingSaleDetail()
        XCTAssertTrue(value.canUseSaleCartReadState); XCTAssertFalse(value.registeredSaleHasUnsavedChanges)
        XCTAssertEqual(value.quantity(for: "line_test"), "1"); XCTAssertEqual(sales.detailIds.count, 2)
        value.updateQuantity(cartItemId: "line_test", quantity: "4")
        XCTAssertTrue(value.canSaveRegisteredSaleChanges)
    }
    func testJournalEditCycleDuringOwnGetCannotPublishRead() async throws {
        let (_, store, sales) = journalSetup(), value = cart(sales)
        let held = CartEditHeld<BusinessSaleDetailResponse>(); sales.detailHandler = { try await held.value() }
        let task = Task { await value.loadEditingSaleDetailIfNeeded() }
        await fulfillment(of: [held.entered], timeout: 2)
        try journalCycle(store); held.resolve(sales.detailResponse); await task.value
        XCTAssertFalse(value.hasAuthorizedEditingSaleRead); XCTAssertNil(value.createdSale)
        XCTAssertTrue(value.needsEditingSaleRead); XCTAssertNotNil(value.editingSaleReadMessage)
        XCTAssertFalse(value.isLoadingEditingSale)
    }
    func testJournalEditPendingCompletionDuringOwnGetCannotPublishRead() async throws {
        let (_, store, sales) = journalSetup(); let owner = try journalCycle(store, complete: false)
        let value = cart(sales)
        sales.detailHandler = {
            try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner)
            return sales.detailResponse
        }
        await value.loadEditingSaleDetailIfNeeded()
        XCTAssertFalse(value.hasAuthorizedEditingSaleRead); XCTAssertNil(value.createdSale)
        XCTAssertFalse(value.canEditCart)
    }
    func testJournalEditOtherStoreInstanceInvalidatesOldRead() async throws {
        let (directory, _, sales) = journalSetup(), value = await ready(sales)
        let other = SaleCommandOutcomeStore(directory: directory, namespace: "server-test")
        try journalCycle(other)
        XCTAssertFalse(value.canUseSaleCartReadState)
        await value.saveRegisteredSaleChanges(); XCTAssertEqual(sales.editKinds, [])
    }
    func testJournalEditUnrelatedSaleOrganizationAndNamespaceDoNotInvalidateRead() async throws {
        let (directory, store, sales) = journalSetup(), value = await ready(sales)
        try journalCycle(store, sale: "other_sale", complete: false)
        try journalCycle(store, organization: "other_org", complete: false)
        try journalCycle(SaleCommandOutcomeStore(directory: directory, namespace: "other-server"), complete: false)
        XCTAssertTrue(value.canSaveRegisteredSaleChanges)
        let receipt = CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")])
        sales.editHandler = { _ in QuickSaleResponse(sale: receipt) }
        await value.saveRegisteredSaleChanges(); XCTAssertEqual(sales.editKinds, ["update"])
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(value.registeredSaleHasUnsavedChanges)
        XCTAssertFalse(value.isCreatingSale)
        XCTAssertEqual(value.createdSale?.id, receipt.id)
        XCTAssertEqual(value.quantity(for: "line_test"), "2")
        XCTAssertTrue(value.canUseSaleCartReadState)
    }
    func testJournalEditUnavailableStoreAllowsGetButNeverAllowsChanges() async {
        let sales = CartEditRepository(); sales.commandOutcomeStore = SaleCommandOutcomeStore(directory: nil, namespace: "server-test")
        let value = cart(sales); await value.loadEditingSaleDetailIfNeeded()
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead); XCTAssertNotNil(value.createdSale)
        XCTAssertFalse(value.canEditCart); XCTAssertFalse(value.canCollectCreatedSale)
        XCTAssertFalse(value.canOpenCreatedSaleDocuments); XCTAssertFalse(value.canIssueElectronicInvoiceForCreatedSale)
        await value.saveRegisteredSaleChanges(); XCTAssertEqual(sales.editKinds, [])
    }
    func testJournalEditCorruptRecordCannotAuthorizeOwnReadForChanges() async throws {
        let (directory, store, sales) = journalSetup(); try journalCycle(store)
        try Data("broken-fixture".utf8).write(to: journalFile(directory))
        let value = cart(sales); await value.loadEditingSaleDetailIfNeeded()
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead); XCTAssertFalse(value.canUseSaleCartReadState)
        XCTAssertNotNil(value.editingSaleReadMessage)
    }
    func testJournalEditRecordBecomingUnreadableAfterReadBlocksSave() async throws {
        let (directory, store, sales) = journalSetup(); try journalCycle(store)
        let value = await ready(sales)
        try Data("broken-fixture".utf8).write(to: journalFile(directory))
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, []); XCTAssertFalse(value.canUseSaleCartReadState)
    }
    func testJournalEditUnknownWriteStopsRemainingStepsAndPublication() async throws {
        let (directory, store, sales, value) = await journalStopped(complete: false)
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertTrue(value.registeredSaleHasUnsavedChanges); XCTAssertEqual(value.quantity(for: "line_test"), "2")
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertFalse(value.canUseSaleCartReadState)
        let file = try journalFile(directory), pendingBytes = try Data(contentsOf: file)
        XCTAssertNotNil(try store.snapshot(organizationId: "org_test", saleId: "sale_test").owner)
        XCTAssertFalse(value.canSaveRegisteredSaleChanges)
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update"])
        XCTAssertTrue(value.canCheckRegisteredSaleEdit)
        let reads = sales.detailIds.count
        await value.checkRegisteredSaleEdit()
        XCTAssertEqual(sales.detailIds.count, reads + 1)
        XCTAssertFalse(value.canUseCheckedRegisteredSale)
        value.useCheckedRegisteredSale()
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(try Data(contentsOf: file), pendingBytes)
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertTrue(value.registeredSaleHasUnsavedChanges)
        XCTAssertEqual(value.quantity(for: "line_test"), "2")
        XCTAssertEqual(sales.editKinds, ["update"])
        XCTAssertFalse(value.canUseSaleCartReadState)
    }
    func testJournalEditCompletedCycleDuringEachStepStopsNextDispatchAndPublication() async throws {
        for kind in ["update", "add", "remove", "customer"] {
            let (directory, _, sales) = journalSetup(), value = await ready(sales, allSteps: true)
            let before = value.createdSale
            sales.editHandler = { step in
                if step == kind { try self.replaceJournalFixture(directory) }
                return QuickSaleResponse(sale: CartEditFixture.sale())
            }
            await value.saveRegisteredSaleChanges()
            let index = try XCTUnwrap(["update", "add", "remove", "customer"].firstIndex(of: kind))
            XCTAssertEqual(sales.editKinds.count, index + 1)
            XCTAssertEqual(value.createdSale, before); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
            XCTAssertTrue(value.registeredSaleHasUnsavedChanges)
        }
    }
    func testJournalEditHeldResponseAfterSurfaceRetirementCannotPublish() async throws {
        let (_, store, sales) = journalSetup(), value = await ready(sales)
        let held = CartEditHeld<QuickSaleResponse>(); sales.editHandler = { _ in try await held.value() }
        let task = Task { await value.saveRegisteredSaleChanges() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertThrowsError(try journalCycle(store)); value.saleReadsDisappeared()
        held.resolve(QuickSaleResponse(sale: CartEditFixture.sale())); await task.value
        XCTAssertNil(value.createdSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(value.isCreatingSale); XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testJournalEditAcknowledgedRecoveryAdoptsFreshNonpendingReadStamp() async {
        let (_, _, sales, value) = await journalStopped()
        await value.checkRegisteredSaleEdit(); XCTAssertTrue(value.canUseCheckedRegisteredSale)
        value.useCheckedRegisteredSale()
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit); XCTAssertTrue(value.canUseSaleCartReadState)
        XCTAssertFalse(value.registeredSaleHasUnsavedChanges); XCTAssertEqual(value.quantity(for: "line_test"), "1")
        XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testJournalEditRecoveryGetDuringCycleCannotAuthorizeAdoption() async throws {
        let (directory, _, sales, value) = await journalStopped()
        sales.detailHandler = { try self.replaceJournalFixture(directory); return sales.detailResponse }
        await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertTrue(value.registeredSaleHasUnsavedChanges); XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testJournalEditRecoveryProofExpiresWhenJournalChangesAfterGet() async throws {
        let (directory, _, _, value) = await journalStopped()
        await value.checkRegisteredSaleEdit(); XCTAssertTrue(value.canUseCheckedRegisteredSale)
        try replaceJournalFixture(directory)
        XCTAssertFalse(value.canUseCheckedRegisteredSale); value.useCheckedRegisteredSale()
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(value.canUseSaleCartReadState)
    }
    func testJournalEditPendingRecoveryGetCannotCompleteOrEraseRecord() async throws {
        let (directory, _, sales, value) = await journalStopped(complete: false)
        let file = try journalFile(directory), before = try Data(contentsOf: file)
        await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertEqual(try Data(contentsOf: file), before); XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testJournalEditPendingRecoveryCompletionRequiresAnotherGetBeforeAdoption() async throws {
        let (_, store, _, value) = await journalStopped()
        await value.checkRegisteredSaleEdit(); XCTAssertTrue(value.canUseCheckedRegisteredSale)
        let owner = try XCTUnwrap(store.snapshot(organizationId: "org_test", saleId: "sale_test").owner)
        try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner)
        XCTAssertFalse(value.canUseCheckedRegisteredSale)
        await value.checkRegisteredSaleEdit(); XCTAssertTrue(value.canUseCheckedRegisteredSale)
        value.useCheckedRegisteredSale(); XCTAssertTrue(value.canUseSaleCartReadState)
    }
    func testJournalEditTimeoutPlusFreshGetDoesNotResolveUnknownWrite() async throws {
        let (_, store, sales) = journalSetup(), value = await ready(sales)
        sales.editHandler = { _ in throw URLError(.timedOut) }
        await value.saveRegisteredSaleChanges(); XCTAssertThrowsError(try journalCycle(store))
        await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testJournalEditUnreadableRecoveryGetCannotAuthorizeDiscard() async throws {
        let (directory, _, sales, value) = await journalStopped()
        try Data("broken-fixture".utf8).write(to: journalFile(directory))
        await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testJournalEditStaleParentCannotLaunchDetailPaymentOrForwardResult() async throws {
        let (_, store, sales) = journalSetup(), value = cart(sales)
        await value.loadEditingSaleDetailIfNeeded(); let sale = try XCTUnwrap(value.createdSale)
        XCTAssertTrue(value.canCollectCreatedSale)
        try journalCycle(store)
        XCTAssertNil(value.beginSaleChildUpdate(for: sale, source: .detail))
        XCTAssertNil(value.beginSaleChildUpdate(for: sale, source: .payment))
        XCTAssertFalse(value.canCollectCreatedSale); XCTAssertFalse(value.canOpenCreatedSaleDocuments)
        XCTAssertFalse(value.canIssueElectronicInvoiceForCreatedSale); XCTAssertFalse(value.canPublishCreatedSaleUpdate(sale))
        XCTAssertFalse(value.canShowSaleCartReadContent)
    }
    func testJournalEditLaunchedDetailCanFinishOwnCancelThenParentMustReread() async throws {
        let (_, store, sales) = journalSetup(), value = cart(sales)
        await value.loadEditingSaleDetailIfNeeded(); let sale = try XCTUnwrap(value.createdSale)
        let ticket = try XCTUnwrap(value.beginSaleChildUpdate(for: sale, source: .detail))
        value.saleReadsChildNavigationBegan()
        let detail = value.makeSaleDetailViewModel(for: sale, updateTicket: ticket).makeNativeReadModel()
        await detail.resume(); XCTAssertTrue(detail.canCancel)
        sales.cancelHandler = {
            XCTAssertTrue(value.saleChildUpdateIsCurrent(ticket))
            XCTAssertTrue(value.canShowSaleCartReadContent)
            XCTAssertFalse(value.canUseSaleCartReadState)
            return sales.cancelResponse
        }
        await detail.cancel()
        XCTAssertEqual(sales.cancelCalls, 1)
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertTrue(value.saleChildUpdateIsCurrent(ticket))
        XCTAssertTrue(value.acceptSaleChildUpdate(sales.cancelResponse.sale, from: ticket))
        XCTAssertFalse(value.canPublishCreatedSaleUpdate(sales.cancelResponse.sale))
        value.saleReadsAppeared(sceneIsActive: true)
        XCTAssertFalse(value.canShowSaleCartReadContent)
        XCTAssertFalse(value.canUseSaleCartReadState)
        sales.detailResponse = BusinessSaleDetailResponse(sale: sales.cancelResponse.sale)
        await value.loadEditingSaleDetailIfNeeded()
        XCTAssertTrue(value.canUseSaleCartReadState); XCTAssertFalse(value.canEditCart)
    }
    func testJournalEditChildRouteStillRetiresOnParentContextLoss() async throws {
        let (_, store, sales) = journalSetup(), gate = CartEditGate(), value = cart(sales, gate: gate)
        await value.loadEditingSaleDetailIfNeeded(); let sale = try XCTUnwrap(value.createdSale)
        let ticket = try XCTUnwrap(value.beginSaleChildUpdate(for: sale, source: .detail))
        value.saleReadsChildNavigationBegan(); try journalCycle(store, complete: false)
        XCTAssertTrue(value.saleChildUpdateIsCurrent(ticket))
        gate.context = false
        XCTAssertFalse(value.saleChildUpdateIsCurrent(ticket))
        XCTAssertFalse(value.acceptSaleChildUpdate(sale, from: ticket))
    }
    func testJournalEditReloadWhilePendingNeverChangesExistingRecord() async throws {
        let (directory, store, sales) = journalSetup(); try journalCycle(store, complete: false)
        let file = try journalFile(directory), before = try Data(contentsOf: file), value = cart(sales)
        await value.loadEditingSaleDetailIfNeeded(); await value.loadEditingSaleDetailIfNeeded()
        XCTAssertEqual(sales.detailIds.count, 2); XCTAssertFalse(value.canUseSaleCartReadState)
        XCTAssertEqual(try Data(contentsOf: file), before); XCTAssertEqual(sales.editKinds, [])
    }

    private func editRouteDetail(_ sales: CartEditRepository, native: Bool = true,
        permissions: Set<String> = ["business.full_access", "*"], context: @escaping () -> Bool = { true },
        onDenied: @escaping (APIError) -> Void = { _ in }) -> SaleDetailViewModel {
        let value = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: CartEditFixture.revisions, initialSale: sales.detailResponse.sale,
            effectivePermissions: permissions, salesRepository: sales, readBranchId: "branch_test",
            isContextCurrent: context, onAccessDenied: onDenied)
        return native ? value.makeNativeReadModel() : value
    }
    private func editRouteCart(_ sales: CartEditRepository, detail: SaleDetailViewModel,
        context: SaleDetailViewModel.SaleEditContext) -> SaleCartViewModel {
        let value = SaleCartViewModel(organizationId: detail.organizationId,
            branchId: context.sale.branchId, activityId: context.sale.activityId ?? "",
            revisions: detail.revisions, effectivePermissions: detail.effectivePermissions,
            catalogRepository: CartEditCatalog(), salesRepository: sales, editingSale: context.sale)
        value.activateSaleReads(isContextCurrent: { detail.saleEditContextIsCurrent(context) },
            isSurfaceActive: { true })
        value.saleReadsAppeared(sceneIsActive: true)
        return value
    }
    func testEditorContextRequiresNativeOwnReadAndKeepsLegacyContract() async throws {
        let sales = CartEditRepository(), legacy = editRouteDetail(sales, native: false)
        XCTAssertNil(legacy.beginSaleEdit(for: sales.detailResponse.sale))
        XCTAssertTrue(legacy.canEditSale)
        let detail = editRouteDetail(sales)
        XCTAssertNil(detail.beginSaleEdit(for: sales.detailResponse.sale))
        XCTAssertEqual(sales.detailIds.count, 0)
        await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        XCTAssertEqual(route.sale, sales.detailResponse.sale)
        XCTAssertTrue(detail.saleEditContextIsCurrent(route))
        XCTAssertEqual(sales.detailIds.count, 1)
    }
    func testEditorContextRequiresEditPermissionAndOperationallyEditableSale() async {
        let sales = CartEditRepository(), detail = editRouteDetail(sales, permissions: ["sales.view"])
        await detail.load()
        XCTAssertTrue(detail.hasAuthorizedRead)
        XCTAssertNil(detail.beginSaleEdit(for: sales.detailResponse.sale))
        for sale in [CartEditFixture.sale(status: "canceled"), CartEditFixture.sale(status: "closed"),
                     CartEditFixture.sale(payment: "paid")] {
            let repository = CartEditRepository(); repository.detailResponse = BusinessSaleDetailResponse(sale: sale)
            let parent = editRouteDetail(repository); await parent.load()
            XCTAssertNil(parent.beginSaleEdit(for: sale))
        }
    }
    func testEditorContextRejectsForeignStaleAndMalformedActivitySnapshots() async throws {
        let sales = CartEditRepository(), detail = editRouteDetail(sales); await detail.load()
        for sale in [CartEditFixture.sale(id: "other"), CartEditFixture.sale(organization: "other"),
                     CartEditFixture.sale(branch: "other"), CartEditFixture.sale(activity: "other"),
                     CartEditFixture.sale(items: [CartEditFixture.line(quantity: "9")])] {
            XCTAssertNil(detail.beginSaleEdit(for: sale))
        }
        XCTAssertNotNil(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let activities: [String?] = [nil, "", " ", " activity_test", "activity\n_test"]
        for activity in activities {
            let repository = CartEditRepository()
            repository.detailResponse = BusinessSaleDetailResponse(sale: CartEditFixture.sale(activity: activity))
            let parent = editRouteDetail(repository); await parent.load()
            XCTAssertNil(parent.beginSaleEdit(for: repository.detailResponse.sale))
        }
    }
    func testEditorContextLaunchBlocksParentCommandsAndBareCallbacks() async throws {
        let (directory, _, sales) = journalSetup(), detail = editRouteDetail(sales); await detail.load()
        let generation = detail.accessGeneration, original = sales.detailResponse.sale
        let route = try XCTUnwrap(detail.beginSaleEdit(for: original))
        XCTAssertNil(detail.beginSaleEdit(for: original))
        XCTAssertFalse(detail.canEditSale); XCTAssertFalse(detail.canConfirm)
        XCTAssertFalse(detail.canCancel); XCTAssertFalse(detail.canCollect)
        XCTAssertFalse(detail.isCurrentSale(original)); XCTAssertFalse(detail.canPresentResult(from: generation))
        XCTAssertFalse(detail.applySaleUpdate(CartEditFixture.sale(status: "canceled"), generation: generation))
        let confirmation = await detail.confirm()
        await detail.cancel()
        XCTAssertNil(confirmation); XCTAssertEqual(sales.cancelCalls, 0)
        XCTAssertEqual(detail.sale, original); XCTAssertTrue(detail.saleEditContextIsCurrent(route))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
    func testEditorContextCannotLaunchWithPendingOrCompletedStaleJournal() async throws {
        for complete in [false, true] {
            let (_, store, sales) = journalSetup(), detail = editRouteDetail(sales); await detail.load()
            try journalCycle(store, complete: complete)
            XCTAssertNil(detail.beginSaleEdit(for: sales.detailResponse.sale))
            await detail.refresh()
            XCTAssertEqual(detail.beginSaleEdit(for: sales.detailResponse.sale) != nil, complete)
        }
    }
    func testEditorContextCannotLaunchWithUnavailableOrCorruptJournal() async throws {
        let sales = CartEditRepository()
        sales.commandOutcomeStore = SaleCommandOutcomeStore(directory: nil, namespace: "server-test")
        let detail = editRouteDetail(sales); await detail.load()
        XCTAssertTrue(detail.hasAuthorizedRead); XCTAssertNil(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let (directory, store, other) = journalSetup(); try journalCycle(store)
        try Data("broken".utf8).write(to: journalFile(directory), options: .atomic)
        let parent = editRouteDetail(other); await parent.load()
        XCTAssertTrue(parent.hasAuthorizedRead); XCTAssertNil(parent.beginSaleEdit(for: other.detailResponse.sale))
    }
    func testEditorContextPendingJournalKeepsRouteButCannotAuthorizeChildMutation() async throws {
        let (directory, store, sales) = journalSetup(), detail = editRouteDetail(sales); await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        try journalCycle(store, complete: false)
        let file = try journalFile(directory), before = try Data(contentsOf: file)
        XCTAssertTrue(detail.saleEditContextIsCurrent(route))
        let child = editRouteCart(sales, detail: detail, context: route)
        XCTAssertTrue(child.saleReadsContextIsCurrent)
        await child.loadEditingSaleDetailIfNeeded()
        XCTAssertEqual(sales.detailIds.count, 2)
        XCTAssertTrue(child.hasAuthorizedEditingSaleRead); XCTAssertFalse(child.canUseSaleCartReadState)
        child.updateQuantity(cartItemId: "line_test", quantity: "2")
        await child.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, []); XCTAssertEqual(child.quantity(for: "line_test"), "1")
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertTrue(detail.saleEditContextIsCurrent(route)); XCTAssertFalse(detail.canCancel)
    }
    func testEditorContextCompletedJournalAllowsFreshChildReadWithoutRevivingParentRead() async throws {
        let (_, store, sales) = journalSetup(), detail = editRouteDetail(sales); await detail.load()
        let generation = detail.accessGeneration, route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let child = editRouteCart(sales, detail: detail, context: route)
        await child.loadEditingSaleDetailIfNeeded(); XCTAssertTrue(child.canUseSaleCartReadState)
        try journalCycle(store)
        XCTAssertTrue(detail.saleEditContextIsCurrent(route)); XCTAssertFalse(child.canUseSaleCartReadState)
        await child.reloadEditingSaleDetail()
        XCTAssertTrue(child.canUseSaleCartReadState); XCTAssertFalse(detail.canPresentResult(from: generation))
        child.updateQuantity(cartItemId: "line_test", quantity: "2")
        let receipt = CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")])
        sales.editHandler = { _ in QuickSaleResponse(sale: receipt) }
        await child.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertFalse(child.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(child.registeredSaleHasUnsavedChanges)
        XCTAssertEqual(child.quantity(for: "line_test"), "2")
        XCTAssertTrue(detail.saleEditContextIsCurrent(route)); XCTAssertEqual(detail.sale, route.sale)
        XCTAssertFalse(detail.applySaleUpdate(receipt, generation: generation))
    }
    func testEditorContextDifferentStoreInstanceDoesNotDestroyRouteOrSkipChildStamp() async throws {
        let (directory, _, sales) = journalSetup(), detail = editRouteDetail(sales); await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let child = editRouteCart(sales, detail: detail, context: route); await child.loadEditingSaleDetailIfNeeded()
        XCTAssertTrue(child.hasAuthorizedEditingSaleRead); XCTAssertTrue(child.canUseSaleCartReadState)
        XCTAssertEqual(sales.detailIds.count, 2)
        let other = SaleCommandOutcomeStore(directory: directory, namespace: "server-test")
        try journalCycle(other)
        XCTAssertTrue(detail.saleEditContextIsCurrent(route)); XCTAssertFalse(child.canUseSaleCartReadState)
        await child.reloadEditingSaleDetail()
        XCTAssertTrue(child.canUseSaleCartReadState); XCTAssertTrue(detail.saleEditContextIsCurrent(route))
    }
    func testEditorContextReturnAlwaysRetiresParentBeforeOwnGet() async throws {
        let (directory, _, sales) = journalSetup(), detail = editRouteDetail(sales); await detail.load()
        let generation = detail.accessGeneration, route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let held = CartEditHeld<BusinessSaleDetailResponse>(); sales.detailHandler = { try await held.value() }
        let task = Task { await detail.finishSaleEdit(route) }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertFalse(detail.saleEditContextIsCurrent(route)); XCTAssertNil(detail.sale)
        XCTAssertFalse(detail.canCancel); XCTAssertTrue(detail.isLoading)
        XCTAssertFalse(detail.applySaleUpdate(route.sale, generation: generation))
        let fresh = CartEditFixture.sale(items: [CartEditFixture.line(quantity: "3")])
        held.resolve(BusinessSaleDetailResponse(sale: fresh)); await task.value
        XCTAssertEqual(detail.sale, fresh); XCTAssertEqual(sales.detailIds.count, 2)
        XCTAssertTrue(detail.canEditSale); XCTAssertFalse(detail.saleEditContextIsCurrent(route))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
    func testEditorContextReturnTransportFailureCannotReuseSeedOrChildSnapshot() async throws {
        let sales = CartEditRepository(), detail = editRouteDetail(sales); await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        sales.detailError = URLError(.timedOut)
        await detail.finishSaleEdit(route)
        XCTAssertNil(detail.sale); XCTAssertFalse(detail.hasAuthorizedRead); XCTAssertFalse(detail.canEditSale)
        XCTAssertFalse(detail.saleEditContextIsCurrent(route)); XCTAssertNotNil(detail.errorMessage)
        XCTAssertEqual(sales.detailIds.count, 2)
    }
    func testEditorContextReturnGetAcrossCompletedCycleCannotPublish() async throws {
        let (_, store, sales) = journalSetup(), detail = editRouteDetail(sales); await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let held = CartEditHeld<BusinessSaleDetailResponse>(); sales.detailHandler = { try await held.value() }
        let task = Task { await detail.finishSaleEdit(route) }
        await fulfillment(of: [held.entered], timeout: 2)
        try journalCycle(store)
        held.resolve(sales.detailResponse); await task.value
        XCTAssertNil(detail.sale); XCTAssertFalse(detail.hasAuthorizedRead)
        XCTAssertFalse(detail.saleEditContextIsCurrent(route)); XCTAssertFalse(detail.canCancel)
    }
    func testEditorContextReturnPendingGetCannotCompleteOrEraseJournal() async throws {
        let (directory, store, sales) = journalSetup(), detail = editRouteDetail(sales); await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        try journalCycle(store, complete: false)
        let file = try journalFile(directory), before = try Data(contentsOf: file)
        await detail.finishSaleEdit(route)
        XCTAssertTrue(detail.hasAuthorizedRead); XCTAssertFalse(detail.canCancel); XCTAssertFalse(detail.canEditSale)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertFalse(detail.saleEditContextIsCurrent(route)); XCTAssertEqual(sales.detailIds.count, 2)
    }
    func testEditorContextOldReturnCannotRetireAReplacementEditor() async throws {
        let sales = CartEditRepository(), detail = editRouteDetail(sales); await detail.load()
        let first = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        await detail.finishSaleEdit(first)
        let second = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale)), count = sales.detailIds.count
        XCTAssertNotEqual(first.id, second.id)
        await detail.finishSaleEdit(first)
        XCTAssertTrue(detail.saleEditContextIsCurrent(second)); XCTAssertFalse(detail.saleEditContextIsCurrent(first))
        XCTAssertEqual(sales.detailIds.count, count); XCTAssertFalse(detail.canEditSale)
    }
    func testEditorContextCannotBeUsedByAnotherDetailModel() async throws {
        let sales = CartEditRepository(), first = editRouteDetail(sales), second = editRouteDetail(sales)
        await first.load(); await second.load()
        let left = try XCTUnwrap(first.beginSaleEdit(for: sales.detailResponse.sale))
        let right = try XCTUnwrap(second.beginSaleEdit(for: sales.detailResponse.sale))
        XCTAssertFalse(first.saleEditContextIsCurrent(right)); XCTAssertFalse(second.saleEditContextIsCurrent(left))
        let count = sales.detailIds.count
        await first.finishSaleEdit(right)
        XCTAssertTrue(first.saleEditContextIsCurrent(left)); XCTAssertTrue(second.saleEditContextIsCurrent(right))
        XCTAssertEqual(sales.detailIds.count, count)
    }
    func testEditorContextRefreshRetiresRouteBeforeItsGetCompletes() async throws {
        let sales = CartEditRepository(), detail = editRouteDetail(sales); await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let held = CartEditHeld<BusinessSaleDetailResponse>(); sales.detailHandler = { try await held.value() }
        let task = Task { await detail.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertFalse(detail.saleEditContextIsCurrent(route)); XCTAssertNil(detail.sale)
        await detail.finishSaleEdit(route)
        XCTAssertTrue(detail.isLoading); XCTAssertEqual(sales.detailIds.count, 2)
        held.resolve(sales.detailResponse); await task.value
        XCTAssertTrue(detail.hasAuthorizedRead); XCTAssertFalse(detail.saleEditContextIsCurrent(route))
    }
    func testEditorContextSuspensionAndInvalidationCannotReviveOldRoute() async throws {
        for invalidate in [false, true] {
            let sales = CartEditRepository(), detail = editRouteDetail(sales); await detail.load()
            let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
            if invalidate { detail.invalidateContext() } else { detail.suspend() }
            XCTAssertFalse(detail.saleEditContextIsCurrent(route))
            await detail.finishSaleEdit(route); XCTAssertEqual(sales.detailIds.count, 1)
            await detail.resume()
            XCTAssertFalse(detail.saleEditContextIsCurrent(route))
            XCTAssertEqual(sales.detailIds.count, invalidate ? 1 : 2)
        }
    }
    func testEditorContextOuterAccessLossImmediatelyBlocksEditorAndReturnRead() async throws {
        let sales = CartEditRepository(), gate = CartEditGate()
        let detail = editRouteDetail(sales, context: { gate.context }); await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let child = editRouteCart(sales, detail: detail, context: route); await child.loadEditingSaleDetailIfNeeded()
        XCTAssertTrue(child.hasAuthorizedEditingSaleRead); XCTAssertTrue(child.canUseSaleCartReadState)
        child.updateQuantity(cartItemId: "line_test", quantity: "2")
        XCTAssertTrue(child.canSaveRegisteredSaleChanges)
        gate.context = false
        XCTAssertFalse(detail.saleEditContextIsCurrent(route)); XCTAssertFalse(child.canUseSaleCartReadState)
        await child.saveRegisteredSaleChanges(); await detail.finishSaleEdit(route)
        XCTAssertEqual(sales.editKinds, []); XCTAssertEqual(sales.detailIds.count, 2)
        XCTAssertNil(detail.sale)
    }
    func testEditorContextDenialRetiresRouteAndNotifiesParentOnce() async throws {
        let sales = CartEditRepository(); var denials = 0
        let detail = editRouteDetail(sales, onDenied: { _ in denials += 1 }); await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let denied = APIError.server(statusCode: 403, code: nil, message: "Denied", requestId: nil)
        XCTAssertTrue(detail.recordAccessFailure(denied))
        XCTAssertFalse(detail.saleEditContextIsCurrent(route)); XCTAssertNil(detail.sale)
        await detail.finishSaleEdit(route)
        XCTAssertEqual(denials, 1); XCTAssertEqual(sales.detailIds.count, 1)
    }
    func testEditorContextLateChildGetCannotPublishAfterParentRetirement() async throws {
        let sales = CartEditRepository(), detail = editRouteDetail(sales); await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let child = editRouteCart(sales, detail: detail, context: route)
        let held = CartEditHeld<BusinessSaleDetailResponse>(); sales.detailHandler = { try await held.value() }
        let task = Task { await child.loadEditingSaleDetailIfNeeded() }
        await fulfillment(of: [held.entered], timeout: 2)
        detail.suspend(); held.resolve(sales.detailResponse); await task.value
        XCTAssertFalse(child.hasAuthorizedEditingSaleRead); XCTAssertNil(child.createdSale)
        XCTAssertFalse(detail.saleEditContextIsCurrent(route)); XCTAssertFalse(child.canSaveRegisteredSaleChanges)
    }
    func testEditorContextRetirementDuringEditStopsLatePublicationWithoutReplay() async throws {
        let sales = CartEditRepository(), detail = editRouteDetail(sales); await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let child = editRouteCart(sales, detail: detail, context: route); await child.loadEditingSaleDetailIfNeeded()
        XCTAssertTrue(child.hasAuthorizedEditingSaleRead)
        child.updateQuantity(cartItemId: "line_test", quantity: "2")
        XCTAssertTrue(child.canSaveRegisteredSaleChanges)
        let held = CartEditHeld<QuickSaleResponse>(); sales.editHandler = { _ in try await held.value() }
        let task = Task { await child.saveRegisteredSaleChanges() }
        await fulfillment(of: [held.entered], timeout: 2)
        detail.invalidateContext()
        held.resolve(QuickSaleResponse(sale: CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")])))
        await task.value
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertTrue(child.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(child.canUseSaleCartReadState); XCTAssertFalse(detail.saleEditContextIsCurrent(route))
        XCTAssertNil(detail.sale); XCTAssertFalse(child.isCreatingSale)
    }
    func testEditorContextCannotLaunchDuringPhysicalParentCancellation() async throws {
        let (_, store, sales) = journalSetup(), detail = editRouteDetail(sales); await detail.load()
        let held = CartEditHeld<CancelSaleResponse>(); sales.cancelHandler = { try await held.value() }
        let task = Task { await detail.cancel() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertNil(detail.beginSaleEdit(for: sales.detailResponse.sale))
        detail.suspend()
        held.resolve(sales.cancelResponse); await task.value
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        await detail.resume()
        XCTAssertNil(detail.beginSaleEdit(for: sales.detailResponse.sale))
        XCTAssertEqual(sales.cancelCalls, 1)
    }
    func testEditorContextCancelledCallerCannotAcquireAndCancelledReturnCannotRead() async throws {
        let sales = CartEditRepository(), detail = editRouteDetail(sales); await detail.load()
        let held = CartEditHeld<Bool>()
        let task = Task {
            _ = try? await held.value()
            return detail.beginSaleEdit(for: sales.detailResponse.sale)
        }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(true)
        let rejected = await task.value; XCTAssertNil(rejected)
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let ending = CartEditHeld<Bool>()
        let finish = Task {
            _ = try? await ending.value()
            await detail.finishSaleEdit(route)
        }
        await fulfillment(of: [ending.entered], timeout: 2); finish.cancel(); ending.resolve(true); await finish.value
        XCTAssertEqual(sales.detailIds.count, 1); XCTAssertNil(detail.sale)
        XCTAssertFalse(detail.saleEditContextIsCurrent(route))
    }
    func testEditorContextOrdinaryChildReturnCannotEndActiveEditor() async throws {
        let sales = CartEditRepository(), detail = editRouteDetail(sales); await detail.load()
        let generation = detail.accessGeneration, route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        await detail.finishChild(generation: generation)
        XCTAssertTrue(detail.saleEditContextIsCurrent(route)); XCTAssertEqual(sales.detailIds.count, 1)
        await detail.resume()
        XCTAssertTrue(detail.saleEditContextIsCurrent(route)); XCTAssertEqual(sales.detailIds.count, 1)
    }
    func testEditorContextChildMustReadItsOwnScopeAfterParentLaunch() async throws {
        for response in [CartEditFixture.sale(id: "foreign"), CartEditFixture.sale(organization: "foreign"),
                         CartEditFixture.sale(branch: "foreign"), CartEditFixture.sale(activity: "foreign")] {
            let sales = CartEditRepository(), detail = editRouteDetail(sales); await detail.load()
            let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
            let child = editRouteCart(sales, detail: detail, context: route)
            XCTAssertFalse(child.hasAuthorizedEditingSaleRead); XCTAssertNil(child.createdSale)
            XCTAssertTrue(child.saleReadsContextIsCurrent)
            sales.detailHandler = { BusinessSaleDetailResponse(sale: response) }
            await child.loadEditingSaleDetailIfNeeded()
            XCTAssertEqual(sales.detailIds.count, 2)
            XCTAssertFalse(child.hasAuthorizedEditingSaleRead); XCTAssertFalse(child.canSaveRegisteredSaleChanges)
            XCTAssertTrue(detail.saleEditContextIsCurrent(route))
        }
    }
    func testEditorContextOuterCartDetailEditorChainSurvivesCompletedJournalButRequiresOwnReads() async throws {
        let (_, store, sales) = journalSetup(), outer = cart(sales); await outer.loadEditingSaleDetailIfNeeded()
        let sale = try XCTUnwrap(outer.createdSale)
        let outerTicket = try XCTUnwrap(outer.beginSaleChildUpdate(for: sale, source: .detail))
        outer.saleReadsChildNavigationBegan()
        let detail = outer.makeSaleDetailViewModel(for: sale, updateTicket: outerTicket).makeNativeReadModel()
        await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let child = editRouteCart(sales, detail: detail, context: route); await child.loadEditingSaleDetailIfNeeded()
        try journalCycle(store)
        XCTAssertTrue(outer.saleChildUpdateIsCurrent(outerTicket))
        XCTAssertTrue(detail.saleEditContextIsCurrent(route)); XCTAssertFalse(child.canUseSaleCartReadState)
        XCTAssertFalse(outer.canPublishCreatedSaleUpdate(sale))
        await child.reloadEditingSaleDetail(); XCTAssertTrue(child.canUseSaleCartReadState)
        await detail.finishSaleEdit(route)
        XCTAssertTrue(detail.hasAuthorizedRead); XCTAssertFalse(outer.canPublishCreatedSaleUpdate(sale))
        XCTAssertFalse(detail.saleEditContextIsCurrent(route))
    }

    private func editJournalRecord(_ directory: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journalFile(directory))) as? [String: Any])
    }
    private func editJournalReceipt() -> QuickSaleResponse {
        QuickSaleResponse(sale: CartEditFixture.sale(customer: nil, items: [CartEditFixture.line(quantity: "2"),
            CartEditFixture.line(id: "new_line", catalog: "new_item")]))
    }
    func testEditJournalClaimExistsBeforeFirstDispatchAndUsesExactWireKey() async throws {
        let (directory, store, sales) = journalSetup(), value = await ready(sales)
        var pending: SaleCommandOutcomeStore.Snapshot?
        sales.editHandler = { _ in
            pending = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
            let record = try self.editJournalRecord(directory)
            XCTAssertEqual(record["command"] as? String, "edit")
            XCTAssertEqual(record["format"] as? Int, 1); XCTAssertNil(record["completed"])
            XCTAssertEqual(record["idempotencyKey"] as? String, sales.editKeys.first?.rawValue)
            XCTAssertEqual(record["owner"] as? String, pending?.owner?.uuidString)
            XCTAssertTrue(pending?.isPending == true)
            XCTAssertFalse(value.canUseSaleCartReadState); XCTAssertFalse(value.canEditCart)
            XCTAssertFalse(value.canCollectCreatedSale); XCTAssertFalse(value.canOpenCreatedSaleDocuments)
            return QuickSaleResponse(sale: CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")]))
        }
        await value.saveRegisteredSaleChanges()
        let completed = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        XCTAssertNotNil(pending?.owner); XCTAssertEqual(completed.owner, pending?.owner)
        XCTAssertFalse(completed.isPending); XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertTrue(value.canUseSaleCartReadState)
    }
    func testEditJournalWholeSequenceKeepsOneClaimAndFrozenDistinctStepIdentities() async throws {
        let (directory, store, sales) = journalSetup(), value = await ready(sales, allSteps: true)
        var records: [Data] = []
        sales.editHandler = { _ in
            records.append(try Data(contentsOf: self.journalFile(directory)))
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            return self.editJournalReceipt()
        }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update", "add", "remove", "customer"])
        XCTAssertEqual(records.count, 4)
        let firstRecord = try XCTUnwrap(records.first)
        XCTAssertTrue(records.allSatisfy { $0 == firstRecord })
        XCTAssertEqual(Set(sales.editKeys.map(\.rawValue)).count, 4)
        let requests = [try XCTUnwrap(sales.lastBulkUpdateRequest).requestId,
            try XCTUnwrap(sales.lastBulkAddRequest).requestId, try XCTUnwrap(sales.lastBulkRemoveRequest).requestId,
            try XCTUnwrap(sales.lastUpdateCustomerRequest).requestId]
        XCTAssertEqual(Set(requests).count, 4)
        XCTAssertTrue(sales.editRevisions.allSatisfy { $0 == CartEditFixture.revisions })
        XCTAssertEqual(sales.editOrganizations, Array(repeating: "org_test", count: 4))
        XCTAssertEqual(sales.editIds, Array(repeating: "sale_test", count: 4))
        XCTAssertEqual(try editJournalRecord(directory)["idempotencyKey"] as? String, sales.editKeys.first?.rawValue)
        XCTAssertEqual(try editJournalRecord(directory)["format"] as? Int, 2)
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(value.registeredSaleHasUnsavedChanges)
    }
    func testEditJournalCustomerOnlySequenceUsesCustomerIdentity() async throws {
        let (directory, _, sales) = journalSetup(), value = cart(sales)
        await value.loadEditingSaleDetailIfNeeded(); value.clearCustomer()
        XCTAssertTrue(value.canSaveRegisteredSaleChanges)
        sales.editHandler = { kind in
            XCTAssertEqual(kind, "customer")
            XCTAssertEqual(try self.editJournalRecord(directory)["idempotencyKey"] as? String, sales.lastUpdateCustomerIdempotencyKey?.rawValue)
            return QuickSaleResponse(sale: CartEditFixture.sale(customer: nil))
        }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["customer"]); XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testEditJournalAddOnlySequenceUsesAddIdentity() async throws {
        let (directory, _, sales) = journalSetup(), value = cart(sales)
        await value.loadEditingSaleDetailIfNeeded(); value.addToCart(CartEditFixture.item(id: "new_item"))
        XCTAssertTrue(value.canSaveRegisteredSaleChanges)
        sales.editHandler = { kind in
            XCTAssertEqual(kind, "add")
            XCTAssertEqual(try self.editJournalRecord(directory)["idempotencyKey"] as? String, sales.lastBulkIdempotencyKey?.rawValue)
            return self.editJournalReceipt()
        }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["add"]); XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testEditJournalRemoveOnlySequenceUsesRemoveIdentity() async throws {
        let (directory, _, sales) = journalSetup()
        sales.detailResponse = BusinessSaleDetailResponse(sale: CartEditFixture.sale(items: [CartEditFixture.line(),
            CartEditFixture.line(id: "remove_line", catalog: "remove_item")]))
        let value = cart(sales); await value.loadEditingSaleDetailIfNeeded(); value.removeFromCart(cartItemId: "remove_line")
        XCTAssertTrue(value.canSaveRegisteredSaleChanges)
        sales.editHandler = { kind in
            XCTAssertEqual(kind, "remove")
            XCTAssertEqual(try self.editJournalRecord(directory)["idempotencyKey"] as? String, sales.lastBulkIdempotencyKey?.rawValue)
            return QuickSaleResponse(sale: CartEditFixture.sale())
        }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["remove"]); XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testEditJournalUnchangedDraftDoesNotCreateClaim() async {
        let (directory, _, sales) = journalSetup(), value = cart(sales)
        await value.loadEditingSaleDetailIfNeeded(); await value.saveRegisteredSaleChanges()
        XCTAssertTrue(sales.editKinds.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testEditJournalFailedClaimPersistencePreventsAnyRepositoryWrite() async throws {
        let (directory, _, sales) = journalSetup(), value = await ready(sales)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        await value.saveRegisteredSaleChanges()
        XCTAssertTrue(sales.editKinds.isEmpty); XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(value.isCreatingSale); XCTAssertTrue(value.registeredSaleHasUnsavedChanges)
        XCTAssertNotNil(value.errorMessage)
    }
    func testEditJournalFailureAtEveryStepKeepsWholeSequencePendingWithoutReplay() async throws {
        let kinds = ["update", "add", "remove", "customer"]
        for (index, failedStep) in kinds.enumerated() {
            let (directory, store, sales) = journalSetup(), value = await ready(sales, allSteps: true)
            sales.editHandler = { kind in
                if kind == failedStep { throw URLError(.timedOut) }
                return self.editJournalReceipt()
            }
            await value.saveRegisteredSaleChanges()
            let before = try Data(contentsOf: journalFile(directory))
            await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale(); await value.saveRegisteredSaleChanges()
            XCTAssertEqual(sales.editKinds, Array(kinds.prefix(index + 1)))
            XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
            XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(value.canUseCheckedRegisteredSale)
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        }
    }
    func testEditJournalReconstructedStoreAndCartRemainBlockedAfterUnknownWrite() async throws {
        let (directory, _, sales) = journalSetup(), value = await ready(sales)
        sales.editHandler = { _ in throw URLError(.timedOut) }; await value.saveRegisteredSaleChanges()
        let before = try Data(contentsOf: journalFile(directory)), other = CartEditRepository()
        other.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "server-test")
        let recreated = cart(other); await recreated.loadEditingSaleDetailIfNeeded()
        XCTAssertTrue(recreated.hasAuthorizedEditingSaleRead); XCTAssertFalse(recreated.canUseSaleCartReadState)
        recreated.updateQuantity(cartItemId: "line_test", quantity: "7"); await recreated.saveRegisteredSaleChanges()
        XCTAssertEqual(other.editKinds, []); XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
    }
    func testEditJournalCompetingCartCannotOverlapHeldSequence() async {
        let (_, _, sales) = journalSetup(), first = await ready(sales), second = await ready(sales)
        let held = CartEditHeld<QuickSaleResponse>(); sales.editHandler = { _ in try await held.value() }
        let task = Task { await first.saveRegisteredSaleChanges() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertFalse(second.canUseSaleCartReadState); await second.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertFalse(second.hasUnresolvedRegisteredSaleEdit)
        held.resolve(QuickSaleResponse(sale: CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")]))); await task.value
        XCTAssertFalse(second.canUseSaleCartReadState); XCTAssertTrue(first.canUseSaleCartReadState)
        await second.reloadEditingSaleDetail(); XCTAssertTrue(second.canUseSaleCartReadState)
    }
    func testEditJournalBlocksDetailCommandsUntilFreshReadAfterCompletion() async {
        let (_, _, sales) = journalSetup(), detail = editRouteDetail(sales); await detail.load()
        XCTAssertTrue(detail.canCancel)
        let value = await ready(sales), held = CartEditHeld<QuickSaleResponse>()
        sales.editHandler = { _ in try await held.value() }
        let task = Task { await value.saveRegisteredSaleChanges() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertFalse(detail.canCancel); XCTAssertFalse(detail.canEditSale)
        await detail.cancel(); let confirmed = await detail.confirm()
        XCTAssertNil(confirmed); XCTAssertEqual(sales.cancelCalls, 0)
        held.resolve(QuickSaleResponse(sale: CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")]))); await task.value
        XCTAssertFalse(detail.canCancel); await detail.refresh(); XCTAssertTrue(detail.canCancel)
        XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testEditJournalOtherStoreInstanceCannotClaimWhileSequenceIsPending() async throws {
        let (directory, _, sales) = journalSetup(), value = await ready(sales)
        let other = SaleCommandOutcomeStore(directory: directory, namespace: "server-test")
        sales.editHandler = { _ in
            let before = try Data(contentsOf: self.journalFile(directory))
            XCTAssertThrowsError(try self.journalCycle(other))
            XCTAssertEqual(try Data(contentsOf: self.journalFile(directory)), before)
            return QuickSaleResponse(sale: CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")]))
        }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testEditJournalUnrelatedScopesDoNotInterruptOwnedSequence() async throws {
        let (directory, store, sales) = journalSetup(), value = await ready(sales, allSteps: true)
        var index = 0
        sales.editHandler = { _ in
            index += 1
            try self.journalCycle(store, sale: "other_sale_\(index)", complete: false)
            try self.journalCycle(store, organization: "other_org_\(index)", complete: false)
            try self.journalCycle(SaleCommandOutcomeStore(directory: directory, namespace: "other-server-\(index)"), complete: false)
            return self.editJournalReceipt()
        }
        await value.saveRegisteredSaleChanges()
        XCTAssertEqual(sales.editKinds, ["update", "add", "remove", "customer"])
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit); XCTAssertTrue(value.canUseSaleCartReadState)
    }
    func testEditJournalRetiredResponseCannotCompleteOrDispatchRemainingSteps() async throws {
        for index in 0..<4 {
            let (directory, store, sales) = journalSetup(), value = await ready(sales, allSteps: true)
            let held = CartEditHeld<QuickSaleResponse>()
            sales.editHandler = { _ in
                if sales.editKinds.count == index + 1 { return try await held.value() }
                return self.editJournalReceipt()
            }
            let task = Task { await value.saveRegisteredSaleChanges() }
            await fulfillment(of: [held.entered], timeout: 2)
            let before = try Data(contentsOf: journalFile(directory))
            value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
            held.resolve(editJournalReceipt()); await task.value
            XCTAssertEqual(sales.editKinds.count, index + 1)
            XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(value.isCreatingSale)
        }
    }
    func testEditJournalCancelledPhysicalTaskCannotCompleteFromLateReply() async throws {
        let (directory, store, sales) = journalSetup(), value = await ready(sales, allSteps: true)
        let held = CartEditHeld<QuickSaleResponse>(); sales.editHandler = { _ in try await held.value() }
        let task = Task { await value.saveRegisteredSaleChanges() }; await fulfillment(of: [held.entered], timeout: 2)
        let before = try Data(contentsOf: journalFile(directory)); task.cancel()
        held.resolve(editJournalReceipt()); await task.value
        XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
    }
    func testEditJournalInvalidCommandReceiptsNeverBecomeRecoveryAuthority() async throws {
        for receipt in [CartEditFixture.sale(id: "other"), CartEditFixture.sale(organization: nil),
            CartEditFixture.sale(branch: "other"), CartEditFixture.sale(activity: nil),
            CartEditFixture.sale(items: [CartEditFixture.line(), CartEditFixture.line()])] {
            let (directory, _, sales) = journalSetup(), value = await ready(sales, allSteps: true)
            sales.editHandler = { _ in QuickSaleResponse(sale: receipt) }; await value.saveRegisteredSaleChanges()
            let before = try Data(contentsOf: journalFile(directory))
            await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
            XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
            XCTAssertEqual(sales.editKinds, ["update"]); XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
        }
    }
    func testEditJournalAcknowledgedPartialSequenceRequiresExplicitDiscardAfterOwnGet() async throws {
        let (directory, store, sales, value) = await journalStopped()
        let before = try Data(contentsOf: journalFile(directory)), owner = try store.snapshot(organizationId: "org_test", saleId: "sale_test").owner
        XCTAssertFalse(value.canUseCheckedRegisteredSale)
        await value.checkRegisteredSaleEdit()
        XCTAssertTrue(value.canUseCheckedRegisteredSale)
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(value.canUseSaleCartReadState)
        value.useCheckedRegisteredSale()
        let completed = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        XCTAssertEqual(completed.owner, owner); XCTAssertFalse(completed.isPending)
        XCTAssertTrue(value.canUseSaleCartReadState); XCTAssertFalse(value.registeredSaleHasUnsavedChanges)
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit); XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testEditJournalForeignCompletedOwnerCannotAuthorizeAcknowledgedRecovery() async throws {
        let (directory, _, sales, value) = await journalStopped()
        try replaceJournalFixture(directory)
        let before = try Data(contentsOf: journalFile(directory))
        await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before); XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testEditJournalRecoveryReadFailurePreservesClaimAndDraft() async throws {
        let (directory, _, sales, value) = await journalStopped()
        let before = try Data(contentsOf: journalFile(directory)), items = value.cartItems
        sales.detailHandler = { throw URLError(.timedOut) }
        await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertEqual(value.cartItems, items); XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
        XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testEditJournalFailedCompletionPersistenceKeepsDraftUntilExplicitRecovery() async throws {
        let (directory, store, sales) = journalSetup(), value = await ready(sales)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        sales.editHandler = { _ in
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
            return QuickSaleResponse(sale: CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")]))
        }
        await value.saveRegisteredSaleChanges()
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit); XCTAssertTrue(value.registeredSaleHasUnsavedChanges)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test")); XCTAssertFalse(value.canUseSaleCartReadState)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        await value.checkRegisteredSaleEdit(); XCTAssertTrue(value.canUseCheckedRegisteredSale)
        value.useCheckedRegisteredSale()
        XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit); XCTAssertTrue(value.canUseSaleCartReadState)
        XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testEditJournalExplicitRecoveryPersistenceFailureCannotDiscardDraft() async throws {
        let (directory, store, sales, value) = await journalStopped()
        await value.checkRegisteredSaleEdit(); XCTAssertTrue(value.canUseCheckedRegisteredSale)
        let items = value.cartItems, before = try Data(contentsOf: journalFile(directory))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        value.useCheckedRegisteredSale()
        XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(value.cartItems, items); XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
        XCTAssertEqual(sales.editKinds, ["update"])
    }
    func testEditJournalCheckedRecoveryRetirementCannotReleaseClaim() async throws {
        let (directory, store, _, value) = await journalStopped()
        await value.checkRegisteredSaleEdit(); XCTAssertTrue(value.canUseCheckedRegisteredSale)
        let before = try Data(contentsOf: journalFile(directory))
        value.saleReadsSceneChanged(false); value.useCheckedRegisteredSale()
        XCTAssertFalse(value.canUseCheckedRegisteredSale); XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
    }
    func testEditJournalSecondSuccessfulEditUsesNewOwnerAndOwnCompletedRead() async throws {
        let (_, store, sales) = journalSetup(), value = await ready(sales)
        sales.editHandler = { _ in QuickSaleResponse(sale: CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")])) }
        await value.saveRegisteredSaleChanges()
        let first = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        XCTAssertFalse(first.isPending); XCTAssertNotNil(first.owner); XCTAssertTrue(value.canUseSaleCartReadState)
        value.updateQuantity(cartItemId: "line_test", quantity: "3"); XCTAssertTrue(value.canSaveRegisteredSaleChanges)
        sales.editHandler = { _ in QuickSaleResponse(sale: CartEditFixture.sale(items: [CartEditFixture.line(quantity: "3")])) }
        await value.saveRegisteredSaleChanges()
        let second = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        XCTAssertFalse(second.isPending); XCTAssertNotEqual(first.owner, second.owner)
        XCTAssertEqual(Set(sales.editKeys.map(\.rawValue)).count, 2); XCTAssertEqual(value.quantity(for: "line_test"), "3")
        XCTAssertEqual(sales.editKinds, ["update", "update"]); XCTAssertTrue(value.canUseSaleCartReadState)
    }
    func testEditJournalOwnClaimKeepsParentEditorRouteWhileParentNeedsReturnGet() async throws {
        let (_, store, sales) = journalSetup(), detail = editRouteDetail(sales); await detail.load()
        let route = try XCTUnwrap(detail.beginSaleEdit(for: sales.detailResponse.sale))
        let child = editRouteCart(sales, detail: detail, context: route); await child.loadEditingSaleDetailIfNeeded()
        child.updateQuantity(cartItemId: "line_test", quantity: "2"); XCTAssertTrue(child.canSaveRegisteredSaleChanges)
        let receipt = CartEditFixture.sale(items: [CartEditFixture.line(quantity: "2")])
        sales.editHandler = { _ in
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            XCTAssertTrue(detail.saleEditContextIsCurrent(route)); XCTAssertTrue(child.saleReadsContextIsCurrent)
            XCTAssertFalse(detail.canCancel); XCTAssertEqual(detail.sale, route.sale)
            return QuickSaleResponse(sale: receipt)
        }
        await child.saveRegisteredSaleChanges()
        XCTAssertTrue(detail.saleEditContextIsCurrent(route)); XCTAssertFalse(child.hasUnresolvedRegisteredSaleEdit)
        XCTAssertEqual(detail.sale, route.sale); sales.detailResponse = BusinessSaleDetailResponse(sale: receipt)
        await detail.finishSaleEdit(route)
        XCTAssertEqual(sales.detailIds.count, 3); XCTAssertEqual(detail.sale, receipt); XCTAssertTrue(detail.canCancel)
    }
    func testEditJournalCorruptedPendingRecordCannotCompleteFromValidResponse() async throws {
        let (directory, store, sales) = journalSetup(), value = await ready(sales, allSteps: true)
        sales.editHandler = { _ in
            try Data("broken-fixture".utf8).write(to: self.journalFile(directory))
            return self.editJournalReceipt()
        }
        await value.saveRegisteredSaleChanges(); await value.checkRegisteredSaleEdit(); value.useCheckedRegisteredSale()
        XCTAssertTrue(value.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(value.canUseCheckedRegisteredSale)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test")); XCTAssertEqual(sales.editKinds, ["update"])
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), Data("broken-fixture".utf8))
    }
    func testEditJournalLegacyWithoutStoreKeepsAcknowledgedExplicitRecovery() async {
        let (value, sales) = await acknowledgedStop(allSteps: true)
        await value.checkRegisteredSaleEdit(); XCTAssertTrue(value.canUseCheckedRegisteredSale)
        value.useCheckedRegisteredSale(); XCTAssertFalse(value.hasUnresolvedRegisteredSaleEdit)
        XCTAssertTrue(value.canUseSaleCartReadState); XCTAssertEqual(sales.editKinds, ["update"])
    }
}
@MainActor
private final class CartEditGate { var context = true; var surface = true }

@MainActor
private enum CartEditFixture {
    static let revisions = BusinessRevisions(catalogRevision: "catalog_test", taxConfigurationRevision: "tax_test")
    static func item(id: String = "item_test") -> BusinessCatalogItem {
        BusinessCatalogItem(id: id, name: "Servicio", type: "service", status: "active", canSell: true,
            price: MoneyAmount(amount: "12.00"), taxProfileCode: "iva_0", tracksInventory: false)
    }
    static func sale(id: String = "sale_test", organization: String? = "org_test", branch: String = "branch_test",
        activity: String? = "activity_test", status: String = "confirmed", payment: String = "unpaid", document: String = "not_required", customer: String? = "customer_test", items: [BusinessSaleItem]? = nil) -> BusinessSale {
        BusinessSale(id: id, organizationId: organization, branchId: branch, activityId: activity,
            customerId: customer, customerName: customer == nil ? nil : "Cliente", status: status, paymentStatus: payment, documentStatus: document,
            totals: BusinessSaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"),
                taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")),
            items: items ?? [BusinessSaleItem(id: "line_test", catalogItemId: "item_test", name: "Servicio", quantity: "1",
                unitPrice: MoneyAmount(amount: "12.00"), subtotal: MoneyAmount(amount: "12.00"), total: MoneyAmount(amount: "12.00"))])
    }
    static func line(id: String = "line_test", catalog: String = "item_test", quantity: String = "1") -> BusinessSaleItem {
        BusinessSaleItem(id: id, catalogItemId: catalog, name: "Servicio", quantity: quantity,
            unitPrice: MoneyAmount(amount: "12.00"), subtotal: MoneyAmount(amount: "12.00"), total: MoneyAmount(amount: "12.00"))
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
private final class CartEditHistory: SalesHistoryRepository {
    var response = BusinessSalesHistoryResponse(sales: [CartEditFixture.sale()])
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
private final class CartEditContext: BusinessContextRepository {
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
private final class CartEditHeld<Value> {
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

private class CartEditCatalog: CatalogRepository, @unchecked Sendable {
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
private final class CartEditRepository: SalesRepository, @unchecked Sendable {
    var commandOutcomeStore: SaleCommandOutcomeStore?
    var editHandler: (@MainActor (String) async throws -> QuickSaleResponse)?
    var editKinds: [String] = []
    var editIds: [String] = []
    var editOrganizations: [String] = []
    var editRevisions: [BusinessRevisions] = []
    var editKeys: [IdempotencyKey] = []
    private func edit(_ kind: String, organization: String, sale: String, revisions: BusinessRevisions,
        key: IdempotencyKey) async throws -> QuickSaleResponse {
        editKinds.append(kind); editIds.append(sale); editOrganizations.append(organization)
        editRevisions.append(revisions); editKeys.append(key)
        if let editHandler { return try await editHandler(kind) }
        if let quickSaleError { throw quickSaleError }
        return quickSaleResponse
    }
    func updateCustomer(organizationId: String, saleId: String, revisions: Nexo_Business.BusinessRevisions, idempotencyKey: Nexo_Business.IdempotencyKey, request: Nexo_Business.UpdateSaleCustomerRequest) async throws -> Nexo_Business.QuickSaleResponse {
        lastUpdateCustomerRequest = request
        lastUpdateCustomerIdempotencyKey = idempotencyKey
        return try await edit("customer", organization: organizationId, sale: saleId, revisions: revisions, key: idempotencyKey)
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
    var cancelResponse = CancelSaleResponse(sale: CartEditFixture.sale(status: "canceled"))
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

        return try await edit("add", organization: organizationId, sale: saleId, revisions: revisions, key: idempotencyKey)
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

        return try await edit("update", organization: organizationId, sale: saleId, revisions: revisions, key: idempotencyKey)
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

        return try await edit("remove", organization: organizationId, sale: saleId, revisions: revisions, key: idempotencyKey)
    }

    init(
        previewResponse: SalesPreviewResponse = PreviewData.previewResponse,
        quickSaleResponse: QuickSaleResponse = PreviewData.quickSaleResponse,
        previewError: Error? = nil,
        quickSaleError: Error? = nil
    ) {
        self.detailResponse = BusinessSaleDetailResponse(sale: CartEditFixture.sale())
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
