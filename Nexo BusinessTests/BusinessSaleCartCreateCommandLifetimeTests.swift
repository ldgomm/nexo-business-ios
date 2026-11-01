import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSaleCartCreateCommandLifetimeTests: XCTestCase {
    override func tearDown() async throws {
        await BusinessRevisionRegistry.shared.clear()
        try await super.tearDown()
    }
    private func cart(_ sales: CartCommandRepository, native: Bool = true,
        gate: CartCommandGate? = nil, permissions: Set<String> = ["business.full_access", "*"],
        context: CartCommandContext? = nil) -> SaleCartViewModel {
        let gate = gate ?? CartCommandGate()
        let value = SaleCartViewModel(organizationId: "org_test", branchId: "branch_test", activityId: "activity_test",
            revisions: CartCommandFixture.revisions, effectivePermissions: permissions,
            catalogRepository: CartCommandCatalog(), salesRepository: sales, contextRepository: context)
        value.addToCart(CartCommandFixture.item())
        if native { bind(value, gate: gate) }
        sales.previewHandler = { request, revisions in CartCommandFixture.reply(request, revisions) }
        sales.quickHandler = { request in CartCommandFixture.receipt(request) }
        return value
    }
    private func bind(_ value: SaleCartViewModel, gate: CartCommandGate? = nil) {
        let gate = gate ?? CartCommandGate()
        value.activateSaleReads(isContextCurrent: { gate.context }, isSurfaceActive: { gate.surface })
        value.saleReadsAppeared(sceneIsActive: true)
        value.activatePreviewRead(isContextCurrent: { gate.context }, isSurfaceActive: { gate.surface })
        value.previewAppeared(sceneIsActive: true)
    }
    private func assertUnresolved(_ value: SaleCartViewModel) {
        XCTAssertNil(value.createdSale)
        XCTAssertTrue(value.hasUnresolvedQuickSale)
        XCTAssertFalse(value.isCreatingSale)
        XCTAssertFalse(value.canCreateSale)
        XCTAssertFalse(value.canEditCart)
        XCTAssertFalse(value.canStartNewOrder)
        XCTAssertFalse(value.canCollectCreatedSale)
        XCTAssertFalse(value.canSaveRegisteredSaleChanges)
        XCTAssertFalse(value.canOpenCreatedSaleDocuments)
    }
    private func assertDraftLocked(_ value: SaleCartViewModel) {
        let before = value.cartItems
        let customer = value.selectedCustomer
        value.updateQuantity(cartItemId: before[0].id, quantity: "8")
        value.removeFromCart(cartItemId: before[0].id)
        value.clearCart()
        value.selectCustomer(BusinessCustomer(id: "another", displayName: "Otro", identificationType: .unknown, identificationNumber: ""))
        value.clearCustomer(); value.addToCart(CartCommandFixture.item())
        XCTAssertEqual(value.cartItems, before); XCTAssertEqual(value.selectedCustomer, customer)
        XCTAssertFalse(value.canEditCart); XCTAssertFalse(value.canSearchCatalog)
        XCTAssertFalse(value.canClearCart); XCTAssertFalse(value.canStartNewOrder)
    }

    func testOwnSuccessUsesFrozenScopeIdentityAndAuthoritativeReceipt() async throws {
        let sales = CartCommandRepository(); let value = cart(sales)
        await value.createQuickSale()
        let request = try XCTUnwrap(sales.quickRequests.first)
        XCTAssertEqual(sales.quickOrganizations, ["org_test"])
        XCTAssertEqual(sales.quickRevisions, [CartCommandFixture.revisions])
        XCTAssertEqual(request.branchId, "branch_test"); XCTAssertEqual(request.activityId, "activity_test")
        XCTAssertEqual(request.requestId, sales.quickKeys.first?.rawValue)
        XCTAssertEqual(request.items.first?.catalogItemId, "item_test")
        XCTAssertEqual(sales.previewRequests.count, 1); XCTAssertEqual(sales.quickSaleCalls, 1)
        XCTAssertEqual(value.createdSale?.id, "sale_test")
        XCTAssertEqual(value.orderState, .created); XCTAssertFalse(value.isCreatingSale)
        XCTAssertFalse(value.hasUnresolvedQuickSale); XCTAssertFalse(value.hasAuthorizedPreviewRead)
    }
    func testSecondTapAfterSuccessDoesNotSendAnotherSale() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        await value.createQuickSale(); await value.createQuickSale()
        XCTAssertEqual(sales.quickSaleCalls, 1)
    }
    func testNoNativePreviewBindingCannotIssueCommand() async {
        let sales = CartCommandRepository(); let value = cart(sales, native: false)
        value.activateSaleReads(isContextCurrent: { true }, isSurfaceActive: { true })
        value.saleReadsAppeared(sceneIsActive: true)
        await value.createQuickSale(); XCTAssertEqual(sales.quickSaleCalls, 0)
    }
    func testPermissionAliasCannotReplaceLiteralServerPermission() async {
        let sales = CartCommandRepository(); let value = cart(sales, permissions: ["*", "sales.create"])
        await value.createQuickSale(); XCTAssertEqual(sales.quickSaleCalls, 0)
    }
    func testInactiveSceneCannotIssueCommand() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        value.saleReadsSceneChanged(false)
        await value.createQuickSale(); XCTAssertEqual(sales.quickSaleCalls, 0)
    }
    func testInternalChildCannotIssueCommand() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        value.saleReadsChildNavigationBegan()
        await value.createQuickSale(); XCTAssertEqual(sales.quickSaleCalls, 0)
    }
    func testEmptyDraftCannotIssueCommand() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        value.clearCart(); await value.createQuickSale(); XCTAssertEqual(sales.quickSaleCalls, 0)
    }
    func testCancelledCallerCannotIssueCommand() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        let held = CartCommandHeld<Void>()
        let task = Task { try? await held.value(); await value.createQuickSale() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(())
        await task.value; XCTAssertEqual(sales.quickSaleCalls, 0)
    }
    func testConcurrentTapAndDraftMutationsBlockedWhilePostIsHeld() async {
        let sales = CartCommandRepository(); let value = cart(sales); let held = CartCommandHeld<QuickSaleResponse>()
        sales.quickHandler = { _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(value.isCreatingSale); assertDraftLocked(value)
        await value.createQuickSale(); await value.retryQuickSaleRegistration()
        XCTAssertEqual(sales.quickSaleCalls, 1)
        held.resolve(CartCommandFixture.receipt(sales.quickRequests[0])); await task.value
        XCTAssertNotNil(value.createdSale); XCTAssertFalse(value.isCreatingSale)
    }
    func testTransportFailureKeepsUnresolvedDraftAndDoesNotAutoRetry() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        sales.quickHandler = { _ in throw APIError.transport("private transport payload") }
        await value.createQuickSale(); assertUnresolved(value); assertDraftLocked(value)
        await value.createQuickSale(); XCTAssertEqual(sales.quickSaleCalls, 1)
        XCTAssertNotNil(value.quickSaleRegistrationMessage)
        XCTAssertFalse(value.quickSaleRegistrationMessage?.contains("private transport payload") == true)
    }
    func testServerErrorsRemainUnresolvedWithoutAutomaticContextRefresh() async {
        for code in [400, 409, 429, 500, 503] {
            let sales = CartCommandRepository(); let context = CartCommandContext(); let value = cart(sales, context: context)
            sales.quickHandler = { _ in throw APIError.server(statusCode: code, code: "business_revision_conflict", message: "internal", requestId: nil) }
            await value.createQuickSale(); assertUnresolved(value)
            XCTAssertEqual(context.calls, 0); XCTAssertEqual(sales.quickSaleCalls, 1)
        }
    }
    func testAccessDenialCannotPublishSaleAndRequiresFreshPreviewOnExplicitRetry() async {
        for error in [APIError.missingAccessToken, APIError.server(statusCode: 401, code: nil, message: "secret", requestId: nil),
            APIError.server(statusCode: 403, code: nil, message: "secret", requestId: nil)] {
            let sales = CartCommandRepository(); let value = cart(sales)
            sales.quickHandler = { _ in throw error }
            await value.createQuickSale(); assertUnresolved(value)
            XCTAssertEqual(value.quickSaleRegistrationMessage, BusinessReadAccessState.restrictedMessage)
            sales.quickHandler = { CartCommandFixture.receipt($0, replayed: true) }
            await value.retryQuickSaleRegistration()
            XCTAssertEqual(sales.previewRequests.count, 2); XCTAssertEqual(sales.quickKeys.first, sales.quickKeys.last)
            XCTAssertNotNil(value.createdSale)
        }
    }
    func testExplicitRetryPreservesEveryRequestFieldAndIdentity() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        sales.quickHandler = { _ in throw APIError.transport("Offline") }
        await value.createQuickSale(); let request = sales.quickRequests[0]; let key = sales.quickKeys[0]
        sales.quickHandler = { CartCommandFixture.receipt($0, replayed: true) }
        await value.retryQuickSaleRegistration()
        XCTAssertEqual(sales.quickRequests, [request, request]); XCTAssertEqual(sales.quickKeys, [key, key])
        XCTAssertEqual(sales.quickRevisions, [CartCommandFixture.revisions, CartCommandFixture.revisions])
        XCTAssertFalse(value.hasUnresolvedQuickSale); XCTAssertNotNil(value.createdSale)
        XCTAssertTrue(value.infoMessage?.contains("recuperada") == true)
    }
    func testRetryPreviewFailureDoesNotDispatchPost() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        sales.quickHandler = { _ in throw APIError.transport("Offline") }; await value.createQuickSale()
        sales.previewHandler = { _, _ in throw APIError.server(statusCode: 403, code: nil, message: "Denied", requestId: nil) }
        await value.retryQuickSaleRegistration(); assertUnresolved(value)
        XCTAssertEqual(sales.quickSaleCalls, 1); XCTAssertFalse(value.hasAuthorizedPreviewRead)
    }
    func testRetirementDuringRetryPreviewCannotDispatchPost() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        sales.quickHandler = { _ in throw APIError.transport("Offline") }; await value.createQuickSale()
        let held = CartCommandHeld<SalesPreviewResponse>(); sales.previewHandler = { _, _ in try await held.value() }
        let task = Task { await value.retryQuickSaleRegistration() }; await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        held.resolve(CartCommandFixture.reply(sales.previewRequests.last!, sales.previewRevisions.last!)); await task.value
        assertUnresolved(value); XCTAssertEqual(sales.quickSaleCalls, 1)
    }
    func testOwnerRetirementDuringInitialPreviewCannotDispatchPost() async {
        let sales = CartCommandRepository(); let value = cart(sales); let held = CartCommandHeld<SalesPreviewResponse>()
        sales.previewHandler = { _, _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        held.resolve(CartCommandFixture.reply(sales.previewRequests[0], sales.previewRevisions[0])); await task.value
        XCTAssertEqual(sales.quickSaleCalls, 0); XCTAssertFalse(value.hasUnresolvedQuickSale)
    }
    func testHiddenSuccessCannotPublishOrReleaseLockBeforeCompletion() async {
        await retireHeld { $0.saleReadsDisappeared() }
    }
    func testSceneChangeAndReversalCannotResurrectHeldSuccess() async {
        await retireHeld { $0.saleReadsSceneChanged(false); $0.saleReadsSceneChanged(true) }
    }
    func testSurfaceChangeAndReversalCannotResurrectHeldSuccess() async {
        await retireHeld { $0.saleReadsSurfaceChanged(); $0.saleReadsSurfaceChanged() }
    }
    func testInvalidatedContextCannotResurrectHeldSuccess() async {
        await retireHeld { $0.invalidateSaleReadsContext() }
    }
    func testInternalChildAndReturnCannotResurrectHeldSuccess() async {
        await retireHeld { $0.saleReadsChildNavigationBegan(); $0.saleReadsAppeared(sceneIsActive: true) }
    }
    func testChangedContextPredicateImmediatelyRejectsHeldSuccess() async {
        let gate = CartCommandGate(); await retireHeld(gate: gate) { _ in gate.context = false }
    }
    func testChangedSurfacePredicateImmediatelyRejectsHeldSuccess() async {
        let gate = CartCommandGate(); await retireHeld(gate: gate) { _ in gate.surface = false }
    }
    func testCancelledPostRemainsUnresolvedEvenWhenRepositoryReturnsSuccess() async {
        let sales = CartCommandRepository(); let value = cart(sales); let held = CartCommandHeld<QuickSaleResponse>()
        sales.quickHandler = { _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(CartCommandFixture.receipt(sales.quickRequests[0])); await task.value
        assertUnresolved(value)
    }
    func testCancellationErrorDoesNotClearUnknownOperation() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        sales.quickHandler = { _ in throw CancellationError() }; await value.createQuickSale()
        assertUnresolved(value); XCTAssertEqual(sales.quickSaleCalls, 1)
    }
    func testStaleDenialCannotOverwriteCurrentReadOrError() async {
        let sales = CartCommandRepository(); let value = cart(sales); let held = CartCommandHeld<QuickSaleResponse>()
        sales.quickHandler = { _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        value.errorMessage = "Mensaje actual"
        held.fail(APIError.server(statusCode: 403, code: nil, message: "Retired", requestId: nil)); await task.value
        assertUnresolved(value); XCTAssertEqual(value.errorMessage, "Mensaje actual")
        XCTAssertNotEqual(value.quickSaleRegistrationMessage, BusinessReadAccessState.restrictedMessage)
    }
    func testExplicitRetryAfterReappearanceUsesOriginalIdentity() async {
        let sales = CartCommandRepository(); let value = cart(sales); let held = CartCommandHeld<QuickSaleResponse>()
        sales.quickHandler = { _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        await value.retryQuickSaleRegistration(); XCTAssertEqual(sales.quickSaleCalls, 1)
        held.resolve(CartCommandFixture.receipt(sales.quickRequests[0])); await task.value
        sales.quickHandler = { CartCommandFixture.receipt($0, replayed: true) }
        await value.retryQuickSaleRegistration()
        XCTAssertEqual(sales.quickSaleCalls, 2); XCTAssertEqual(sales.quickRequests[0], sales.quickRequests[1])
        XCTAssertEqual(sales.quickKeys[0], sales.quickKeys[1]); XCTAssertNotNil(value.createdSale)
    }
    func testConcurrentRecoveryCannotReleaseNewPhysicalRequestEarly() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        sales.quickHandler = { _ in throw APIError.transport("Offline") }; await value.createQuickSale()
        let held = CartCommandHeld<QuickSaleResponse>(); sales.quickHandler = { _ in try await held.value() }
        let retry = Task { await value.retryQuickSaleRegistration() }; await fulfillment(of: [held.entered], timeout: 2)
        await value.retryQuickSaleRegistration(); await value.createQuickSale()
        XCTAssertEqual(sales.quickSaleCalls, 2); XCTAssertTrue(value.isCreatingSale)
        held.resolve(CartCommandFixture.receipt(sales.quickRequests[1], replayed: true)); await retry.value
        XCTAssertNotNil(value.createdSale); XCTAssertFalse(value.isCreatingSale)
    }
    func testInvalidReceiptIdentityAndScopeRemainUnresolved() async {
        for kind in ["id", "organization", "branch", "activity", "missing-organization", "missing-activity", "customer"] {
            let sales = CartCommandRepository(); let value = cart(sales)
            sales.quickHandler = { request in
                CartCommandFixture.receipt(request, id: kind == "id" ? " " : "sale_test",
                    organization: kind == "organization" ? "foreign" : (kind == "missing-organization" ? nil : "org_test"),
                    branch: kind == "branch" ? "foreign" : "branch_test",
                    activity: kind == "activity" ? "foreign" : (kind == "missing-activity" ? nil : "activity_test"),
                    customer: kind == "customer" ? "foreign" : nil)
            }
            await value.createQuickSale(); assertUnresolved(value)
        }
    }
    func testLateNewConfirmationRetiresPublicationButPreservesUnresolvedCommand() async {
        let sales = CartCommandRepository(); let value = cart(sales); let held = CartCommandHeld<QuickSaleResponse>()
        sales.quickHandler = { _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        let draft = value.cartItems
        value.startNewOrder()
        XCTAssertEqual(value.cartItems, draft); XCTAssertTrue(value.isCreatingSale)
        await value.createQuickSale(); XCTAssertEqual(sales.quickSaleCalls, 1)
        held.resolve(CartCommandFixture.receipt(sales.quickRequests[0])); await task.value
        assertUnresolved(value); XCTAssertEqual(value.cartItems, draft)
        sales.quickHandler = { CartCommandFixture.receipt($0, replayed: true) }
        await value.retryQuickSaleRegistration()
        XCTAssertEqual(sales.quickKeys[0], sales.quickKeys[1]); XCTAssertNotNil(value.createdSale)
    }
    func testInvalidReceiptItemsAndAmountsRemainUnresolved() async {
        for kind in ["empty", "duplicate", "catalog", "quantity", "currency", "amount"] {
            let sales = CartCommandRepository(); let value = cart(sales)
            sales.quickHandler = { request in
                let line = BusinessSaleItem(id: "line_test", catalogItemId: kind == "catalog" ? "foreign" : "item_test", name: "Servicio",
                    quantity: kind == "quantity" ? "9" : "1", unitPrice: MoneyAmount(amount: kind == "amount" ? "NaN" : "12.00", currency: kind == "currency" ? "EUR" : "USD"), total: MoneyAmount(amount: "12.00"))
                return CartCommandFixture.receipt(request, items: kind == "empty" ? [] : (kind == "duplicate" ? [line, line] : [line]))
            }
            await value.createQuickSale(); assertUnresolved(value)
        }
    }
    func testSelectedCustomerMatchesRequestAndReceipt() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        value.selectCustomer(BusinessCustomer(id: "customer_test", displayName: "Cliente", identificationType: .unknown, identificationNumber: ""))
        await value.createQuickSale()
        XCTAssertEqual(sales.quickRequests.first?.customerId, "customer_test"); XCTAssertEqual(value.createdSale?.customerId, "customer_test")
    }
    func testSuccessfulReceiptBecomesIdentifierOnlyAfterRetirement() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        await value.createQuickSale(); let saved = value.createdSale
        value.saleReadsDisappeared(); XCTAssertNil(value.createdSale)
        value.saleReadsAppeared(sceneIsActive: true)
        XCTAssertTrue(value.needsEditingSaleRead); XCTAssertNil(value.createdSale); XCTAssertTrue(value.cartItems.isEmpty)
        sales.detailResponse = BusinessSaleDetailResponse(sale: saved!)
        await value.loadEditingSaleDetailIfNeeded()
        XCTAssertEqual(sales.detailIds, ["sale_test"]); XCTAssertTrue(value.hasAuthorizedEditingSaleRead)
        XCTAssertNotNil(value.createdSale)
    }
    func testApprovedReceiptRemainsAvailableDuringAuthorizedChildNavigation() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        await value.createQuickSale(); let saved = value.createdSale; let owner = value.saleReadsGeneration
        value.saleReadsChildNavigationBegan()
        XCTAssertEqual(value.createdSale, saved); XCTAssertTrue(value.canPresentSaleReadChild(from: owner))
        value.saleReadsAppeared(sceneIsActive: true); XCTAssertEqual(value.createdSale, saved)
    }
    func testNewOrderAfterVerifiedSuccessCanCreateDifferentIdentity() async {
        let sales = CartCommandRepository(); let value = cart(sales)
        await value.createQuickSale(); XCTAssertTrue(value.canStartNewOrder)
        value.startNewOrder(); value.addToCart(CartCommandFixture.item()); await value.createQuickSale()
        XCTAssertEqual(sales.quickSaleCalls, 2); XCTAssertNotEqual(sales.quickKeys[0], sales.quickKeys[1])
    }
    func testLegacyCommandCompletingAfterNativeBindingCannotPublish() async {
        let sales = CartCommandRepository(); let value = cart(sales, native: false); let held = CartCommandHeld<QuickSaleResponse>()
        sales.quickHandler = { _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        bind(value); XCTAssertTrue(value.isCreatingSale)
        await value.createQuickSale()
        held.resolve(CartCommandFixture.receipt(sales.quickRequests[0])); await task.value
        assertUnresolved(value); XCTAssertEqual(sales.quickSaleCalls, 1)
        sales.quickHandler = { CartCommandFixture.receipt($0, replayed: true) }
        await value.retryQuickSaleRegistration(); XCTAssertEqual(sales.quickKeys[0], sales.quickKeys[1])
        XCTAssertNotNil(value.createdSale)
    }
    func testLegacyErrorAfterNativeBindingCannotChangeCurrentMessages() async {
        let sales = CartCommandRepository(); let value = cart(sales, native: false); let held = CartCommandHeld<QuickSaleResponse>()
        sales.quickHandler = { _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        bind(value); value.errorMessage = "Actual"
        held.fail(APIError.transport("Retired")); await task.value
        assertUnresolved(value); XCTAssertEqual(value.errorMessage, "Actual")
    }
    func testLegacyPreviewCrossingNativeBindingCannotDispatchPost() async {
        let sales = CartCommandRepository(); let value = cart(sales, native: false); let held = CartCommandHeld<SalesPreviewResponse>()
        sales.previewHandler = { _, _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        bind(value); held.resolve(CartCommandFixture.reply(sales.previewRequests[0], sales.previewRevisions[0])); await task.value
        XCTAssertEqual(sales.quickSaleCalls, 0); XCTAssertFalse(value.hasUnresolvedQuickSale)
    }
    func testLegacyAcceptedSnapshotRequiresOwnReadAfterNativeBinding() async {
        let sales = CartCommandRepository(); let value = cart(sales, native: false)
        await value.createQuickSale(); XCTAssertNotNil(value.createdSale)
        bind(value); XCTAssertNil(value.createdSale); XCTAssertTrue(value.needsEditingSaleRead)
    }
    func testRevisionRefreshDuringRecoveryDoesNotRewriteFrozenCommand() async {
        let sales = CartCommandRepository(); let context = CartCommandContext(); let value = cart(sales, context: context)
        sales.quickHandler = { _ in throw APIError.transport("Offline") }; await value.createQuickSale()
        let original = sales.quickRequests[0]
        context.response = CartCommandFixture.context(revisions: BusinessRevisions(catalogRevision: "new", taxConfigurationRevision: "new"))
        sales.previewHandler = { request, revisions in
            if sales.previewRequests.count == 2 { throw APIError.server(statusCode: 409, code: "business_revision_conflict", message: "Stale", requestId: nil) }
            return CartCommandFixture.reply(request, revisions)
        }
        await value.retryQuickSaleRegistration()
        XCTAssertEqual(value.revisions.catalogRevision, "new"); XCTAssertFalse(value.canRetryQuickSaleRegistration)
        XCTAssertEqual(sales.quickRequests, [original]); assertUnresolved(value)
    }
    func testLegacyContextRefreshCrossingBindingCannotPublish() async {
        let sales = CartCommandRepository(); let context = CartCommandContext(); let value = cart(sales, native: false, context: context)
        let held = CartCommandHeld<BusinessContextResponse>(); context.handler = { try await held.value() }
        sales.quickHandler = { _ in throw APIError.server(statusCode: 409, code: "business_revision_conflict", message: "Stale", requestId: nil) }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        bind(value); value.infoMessage = "Actual"
        held.resolve(CartCommandFixture.context(revisions: BusinessRevisions(catalogRevision: "foreign", taxConfigurationRevision: "foreign")))
        await task.value
        XCTAssertEqual(value.revisions, CartCommandFixture.revisions); XCTAssertEqual(value.infoMessage, "Actual")
        XCTAssertNil(value.createdSale)
    }

    private func creationJournal() throws -> (SaleCommandOutcomeStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return (SaleCommandOutcomeStore(directory: directory, namespace: "creation_tests"), directory)
    }
    private func creationFile(_ directory: URL) throws -> URL {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return try XCTUnwrap(files.first { $0.pathExtension == "json" })
    }
    private func creationRecord(_ directory: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: creationFile(directory))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    private func creationCycle(_ store: SaleCommandOutcomeStore, organization: String = "org_test") throws {
        let snapshot = try store.creationSnapshot(organizationId: organization), owner = UUID()
        try store.beginCreation(organizationId: organization, owner: owner,
            idempotencyKey: BusinessMutationIdentity.generate(prefix: "creation-test").idempotencyKey, expectedSnapshot: snapshot)
        try store.completeCreation(organizationId: organization, owner: owner)
    }

    func testCreationJournalPersistsExactOwnerAndKeyBeforeDispatchThenCompletes() async throws {
        let (store, directory) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store
        let value = cart(sales)
        var dispatchedOwner: UUID?
        sales.quickHandler = { request in
            let snapshot = try store.creationSnapshot(organizationId: "org_test")
            XCTAssertTrue(snapshot.isPending); dispatchedOwner = snapshot.owner
            let entry = try self.creationRecord(directory)
            XCTAssertEqual(entry["idempotencyKey"] as? String, request.requestId)
            XCTAssertEqual(entry["completed"] as? Bool, false)
            return CartCommandFixture.receipt(request)
        }
        await value.createQuickSale()
        let complete = try store.creationSnapshot(organizationId: "org_test")
        XCTAssertNotNil(dispatchedOwner); XCTAssertEqual(complete.owner, dispatchedOwner); XCTAssertFalse(complete.isPending)
        XCTAssertNotNil(value.createdSale); XCTAssertEqual(sales.quickSaleCalls, 1)
        XCTAssertFalse(value.hasUnresolvedQuickSale)
    }
    func testCreationJournalSecondModelAndStoreCannotDispatchWhilePostIsHeld() async throws {
        let (store, directory) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store
        let value = cart(sales), held = CartCommandHeld<QuickSaleResponse>()
        sales.quickHandler = { _ in try await held.value() }
        let task = Task { await value.createQuickSale() }
        await fulfillment(of: [held.entered], timeout: 2)
        let other = CartCommandRepository()
        other.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "creation_tests")
        let next = cart(other)
        await next.createQuickSale(); await next.retryQuickSaleRegistration()
        XCTAssertTrue(next.hasUnresolvedQuickSale); XCTAssertNotNil(next.quickSaleRegistrationMessage)
        XCTAssertEqual(other.quickSaleCalls, 0); XCTAssertEqual(other.previewRequests.count, 0)
        XCTAssertTrue(value.isCreatingSale)
        held.resolve(CartCommandFixture.receipt(sales.quickRequests[0])); await task.value
        XCTAssertNotNil(value.createdSale); XCTAssertFalse(next.hasUnresolvedQuickSale)
    }
    func testCreationJournalTransportFailureSurvivesReconstructionWithoutReplay() async throws {
        let (store, directory) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let value = cart(sales)
        sales.quickHandler = { _ in throw APIError.transport("private body") }
        await value.createQuickSale(); assertUnresolved(value); assertDraftLocked(value)
        await value.retryQuickSaleRegistration(); await value.createQuickSale()
        XCTAssertFalse(value.canRetryQuickSaleRegistration); XCTAssertEqual(sales.quickSaleCalls, 1)
        XCTAssertEqual(sales.previewRequests.count, 1)
        let other = CartCommandRepository()
        other.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "creation_tests")
        let restored = cart(other); await restored.createQuickSale()
        XCTAssertTrue(restored.hasUnresolvedQuickSale); XCTAssertNotNil(restored.quickSaleRegistrationMessage)
        XCTAssertFalse(restored.canRetryQuickSaleRegistration); XCTAssertEqual(other.quickSaleCalls, 0)
        XCTAssertFalse(restored.quickSaleRegistrationMessage?.contains("private body") == true)
    }
    func testCreationJournalErrorsAndDenialsNeverRetryOrComplete() async throws {
        for code in [400, 401, 403, 409, 429, 500, 503] {
            let (store, _) = try creationJournal(), sales = CartCommandRepository()
            sales.commandOutcomeStore = store; let value = cart(sales)
            sales.quickHandler = { _ in throw APIError.server(statusCode: code, code: nil, message: "private", requestId: nil) }
            await value.createQuickSale(); await value.retryQuickSaleRegistration()
            XCTAssertEqual(sales.quickSaleCalls, 1); XCTAssertTrue(store.isCreationBlocked(organizationId: "org_test"))
            assertUnresolved(value); XCTAssertFalse(value.canRetryQuickSaleRegistration)
        }
    }
    func testCreationJournalRetiredSuccessKeepsDurableClaimAndPhysicalOwner() async throws {
        let (store, _) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let value = cart(sales), held = CartCommandHeld<QuickSaleResponse>()
        sales.quickHandler = { _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        let before = try store.creationSnapshot(organizationId: "org_test")
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        XCTAssertTrue(value.isCreatingSale); await value.retryQuickSaleRegistration()
        held.resolve(CartCommandFixture.receipt(sales.quickRequests[0])); await task.value
        XCTAssertEqual(try store.creationSnapshot(organizationId: "org_test"), before)
        assertUnresolved(value); XCTAssertEqual(sales.quickSaleCalls, 1)
    }
    func testCreationJournalCancelledTaskCannotCompleteEvenWithSuccess() async throws {
        let (store, _) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let value = cart(sales), held = CartCommandHeld<QuickSaleResponse>()
        sales.quickHandler = { _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(CartCommandFixture.receipt(sales.quickRequests[0])); await task.value
        XCTAssertTrue(store.isCreationBlocked(organizationId: "org_test")); assertUnresolved(value)
    }
    func testCreationJournalCancellationErrorRemainsPending() async throws {
        let (store, _) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let value = cart(sales)
        sales.quickHandler = { _ in throw CancellationError() }; await value.createQuickSale()
        XCTAssertTrue(store.isCreationBlocked(organizationId: "org_test")); assertUnresolved(value)
    }
    func testCreationJournalForeignScopeResponseCannotComplete() async throws {
        let (store, _) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let value = cart(sales)
        sales.quickHandler = { CartCommandFixture.receipt($0, organization: "foreign") }
        await value.createQuickSale(); XCTAssertTrue(store.isCreationBlocked(organizationId: "org_test"))
        assertUnresolved(value)
    }
    func testCreationJournalReplayProjectionCannotResolveCreation() async throws {
        let (store, _) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let value = cart(sales)
        sales.quickHandler = { CartCommandFixture.receipt($0, replayed: true) }
        await value.createQuickSale(); XCTAssertTrue(store.isCreationBlocked(organizationId: "org_test"))
        assertUnresolved(value); XCTAssertFalse(value.canRetryQuickSaleRegistration)
    }
    func testCreationJournalUnreadableRecordBlocksBeforePreviewAndPost() async throws {
        let (store, directory) = try creationJournal(); try creationCycle(store)
        try Data("broken".utf8).write(to: creationFile(directory), options: .atomic)
        let sales = CartCommandRepository(); sales.commandOutcomeStore = store; let value = cart(sales)
        await value.createQuickSale()
        XCTAssertEqual(sales.previewRequests.count, 0); XCTAssertEqual(sales.quickSaleCalls, 0)
        XCTAssertTrue(value.hasUnresolvedQuickSale); XCTAssertNotNil(value.quickSaleRegistrationMessage)
    }
    func testCreationJournalUnavailableStorageCannotDispatch() async {
        let sales = CartCommandRepository()
        sales.commandOutcomeStore = SaleCommandOutcomeStore(directory: nil, namespace: "creation_tests")
        let value = cart(sales); await value.createQuickSale()
        XCTAssertTrue(value.hasUnresolvedQuickSale); XCTAssertEqual(sales.quickSaleCalls, 0)
    }
    func testCreationJournalStorageFailureAfterPreviewCannotDispatch() async throws {
        let (store, directory) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let value = cart(sales)
        sales.previewHandler = { request, revisions in
            try FileManager.default.removeItem(at: directory)
            try Data("not a directory".utf8).write(to: directory)
            return CartCommandFixture.reply(request, revisions)
        }
        await value.createQuickSale(); XCTAssertEqual(sales.previewRequests.count, 1)
        XCTAssertEqual(sales.quickSaleCalls, 0); XCTAssertTrue(value.hasUnresolvedQuickSale)
    }
    func testCreationJournalCorruptionDuringPostPreventsCompletionAndPublication() async throws {
        let (store, directory) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let value = cart(sales)
        sales.quickHandler = { request in
            try Data("broken".utf8).write(to: self.creationFile(directory), options: .atomic)
            return CartCommandFixture.receipt(request)
        }
        await value.createQuickSale(); assertUnresolved(value)
        XCTAssertTrue(store.isCreationBlocked(organizationId: "org_test"))
    }
    func testCreationJournalForeignOwnerCannotBeCompletedByLateResponse() async throws {
        let (store, directory) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let value = cart(sales); let foreign = UUID()
        sales.quickHandler = { request in
            var entry = try self.creationRecord(directory); entry["owner"] = foreign.uuidString
            try JSONSerialization.data(withJSONObject: entry).write(to: self.creationFile(directory), options: .atomic)
            return CartCommandFixture.receipt(request)
        }
        await value.createQuickSale(); assertUnresolved(value)
        XCTAssertEqual(try store.creationSnapshot(organizationId: "org_test").owner, foreign)
        XCTAssertTrue(store.isCreationBlocked(organizationId: "org_test"))
    }
    func testCreationJournalCompletedCycleDuringPreviewRequiresFreshAttempt() async throws {
        let (store, _) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let value = cart(sales)
        sales.previewHandler = { request, revisions in
            try self.creationCycle(store)
            return CartCommandFixture.reply(request, revisions)
        }
        await value.createQuickSale(); XCTAssertEqual(sales.quickSaleCalls, 0)
        XCTAssertFalse(value.hasAuthorizedPreviewRead); XCTAssertNil(value.createdSale)
        sales.previewHandler = { CartCommandFixture.reply($0, $1) }
        await value.createQuickSale(); XCTAssertEqual(sales.quickSaleCalls, 1); XCTAssertNotNil(value.createdSale)
    }
    func testCreationJournalPendingClaimDuringPreviewCannotBeOverwritten() async throws {
        let (store, _) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let value = cart(sales); let other = UUID()
        sales.previewHandler = { request, revisions in
            try store.beginCreation(organizationId: "org_test", owner: other,
                idempotencyKey: BusinessMutationIdentity.generate(prefix: "other").idempotencyKey,
                expectedSnapshot: store.creationSnapshot(organizationId: "org_test"))
            return CartCommandFixture.reply(request, revisions)
        }
        await value.createQuickSale(); XCTAssertEqual(sales.quickSaleCalls, 0)
        XCTAssertEqual(try store.creationSnapshot(organizationId: "org_test").owner, other)
        XCTAssertTrue(value.hasUnresolvedQuickSale)
    }
    func testCreationJournalStoreReplacementDuringPostCannotPublish() async throws {
        let (store, _) = try creationJournal(), (other, _) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let value = cart(sales)
        sales.quickHandler = { request in sales.commandOutcomeStore = other; return CartCommandFixture.receipt(request) }
        await value.createQuickSale(); assertUnresolved(value)
        XCTAssertTrue(store.isCreationBlocked(organizationId: "org_test")); XCTAssertFalse(other.isCreationBlocked(organizationId: "org_test"))
    }
    func testCreationJournalSuccessAllowsAnotherIndependentCreation() async throws {
        let (store, directory) = try creationJournal(), sales = CartCommandRepository()
        sales.commandOutcomeStore = store; let first = cart(sales); await first.createQuickSale()
        let firstOwner = try store.creationSnapshot(organizationId: "org_test").owner
        let nextSales = CartCommandRepository()
        nextSales.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "creation_tests")
        let next = cart(nextSales); await next.createQuickSale()
        XCTAssertNotNil(next.createdSale); XCTAssertEqual(nextSales.quickSaleCalls, 1)
        XCTAssertNotEqual(try store.creationSnapshot(organizationId: "org_test").owner, firstOwner)
        XCTAssertNotEqual(sales.quickKeys.first, nextSales.quickKeys.first)
    }
    func testCreationJournalScopeSeparatesOrganizationsAndNamespaces() throws {
        let (store, directory) = try creationJournal(); let owner = UUID()
        try store.beginCreation(organizationId: "org_test", owner: owner,
            idempotencyKey: BusinessMutationIdentity.generate(prefix: "creation-test").idempotencyKey,
            expectedSnapshot: store.creationSnapshot(organizationId: "org_test"))
        XCTAssertFalse(store.isCreationBlocked(organizationId: "other_org"))
        XCTAssertFalse(SaleCommandOutcomeStore(directory: directory, namespace: "other").isCreationBlocked(organizationId: "org_test"))
        XCTAssertTrue(SaleCommandOutcomeStore(directory: directory, namespace: "creation_tests").isCreationBlocked(organizationId: "org_test"))
        XCTAssertThrowsError(try store.completeCreation(organizationId: "org_test", owner: UUID()))
        XCTAssertEqual(try store.creationSnapshot(organizationId: "org_test").owner, owner)
    }
    func testCreationJournalDoesNotUseOrAlterExistingSaleScopes() throws {
        let (store, _) = try creationJournal(); let creationOwner = UUID()
        try store.beginCreation(organizationId: "org_test", owner: creationOwner,
            idempotencyKey: BusinessMutationIdentity.generate(prefix: "creation-test").idempotencyKey,
            expectedSnapshot: store.creationSnapshot(organizationId: "org_test"))
        for saleId in ["creation", "quickSale", "sale_test"] {
            let owner = UUID()
            try store.begin(organizationId: "org_test", saleId: saleId, owner: owner, command: .confirm,
                idempotencyKey: BusinessMutationIdentity.generate(prefix: "sale-test").idempotencyKey)
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: saleId))
            try store.complete(organizationId: "org_test", saleId: saleId, owner: owner)
            XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: saleId))
        }
        XCTAssertEqual(try store.creationSnapshot(organizationId: "org_test"), .init(owner: creationOwner, isPending: true))
    }
    func testCreationJournalUnknownOrIncompleteFormatsFailClosed() throws {
        let (store, directory) = try creationJournal(); try creationCycle(store)
        let original = try creationRecord(directory), file = try creationFile(directory)
        for field in ["format", "scope", "owner", "idempotencyKey", "completed"] {
            var entry = original; entry.removeValue(forKey: field)
            try JSONSerialization.data(withJSONObject: entry).write(to: file, options: .atomic)
            XCTAssertTrue(store.isCreationBlocked(organizationId: "org_test"))
        }
        let variants: [[String: Any]] = [["format": 99], ["scope": "foreign"], ["idempotencyKey": " "], ["completed": "false"]]
        for changes in variants {
            var entry = original; entry.merge(changes) { _, new in new }
            try JSONSerialization.data(withJSONObject: entry).write(to: file, options: .atomic)
            XCTAssertTrue(store.isCreationBlocked(organizationId: "org_test"))
        }
    }
    func testCreationJournalInvalidScopeFailsClosedAndPendingClaimCannotBeReplaced() throws {
        let (store, _) = try creationJournal(), owner = UUID()
        for organization in ["", " org_test", "org_test\n"] { XCTAssertTrue(store.isCreationBlocked(organizationId: organization)) }
        let empty = try store.creationSnapshot(organizationId: "org_test")
        try store.beginCreation(organizationId: "org_test", owner: owner,
            idempotencyKey: BusinessMutationIdentity.generate(prefix: "creation-test").idempotencyKey, expectedSnapshot: empty)
        XCTAssertThrowsError(try store.beginCreation(organizationId: "org_test", owner: UUID(),
            idempotencyKey: BusinessMutationIdentity.generate(prefix: "other").idempotencyKey, expectedSnapshot: empty))
        XCTAssertEqual(try store.creationSnapshot(organizationId: "org_test").owner, owner)
    }

    private func retireHeld(gate: CartCommandGate? = nil, change: (SaleCartViewModel) -> Void) async {
        let sales = CartCommandRepository(); let value = cart(sales, gate: gate); let held = CartCommandHeld<QuickSaleResponse>()
        sales.quickHandler = { _ in try await held.value() }
        let task = Task { await value.createQuickSale() }; await fulfillment(of: [held.entered], timeout: 2)
        change(value); XCTAssertTrue(value.isCreatingSale); XCTAssertFalse(value.canCreateSale)
        await value.createQuickSale(); await value.retryQuickSaleRegistration(); XCTAssertEqual(sales.quickSaleCalls, 1)
        held.resolve(CartCommandFixture.receipt(sales.quickRequests[0])); await task.value
        assertUnresolved(value)
    }
}

@MainActor
private final class CartCommandGate { var context = true; var surface = true }

@MainActor
private enum CartCommandFixture {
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
private final class CartCommandHistory: SalesHistoryRepository {
    var response = BusinessSalesHistoryResponse(sales: [CartCommandFixture.sale()])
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
private final class CartCommandContext: BusinessContextRepository {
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
private final class CartCommandHeld<Value> {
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

private class CartCommandCatalog: CatalogRepository, @unchecked Sendable {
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
private final class CartCommandRepository: SalesRepository, @unchecked Sendable {
    var commandOutcomeStore: SaleCommandOutcomeStore?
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
        self.detailResponse = BusinessSaleDetailResponse(sale: CartCommandFixture.sale())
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
        return PreviewData.canceledSaleResponse
    }
}
