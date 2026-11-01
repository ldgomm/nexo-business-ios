import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSaleCartSalesReadLifetimeTests: XCTestCase {
    private let denied = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)

    override func tearDown() async throws {
        await BusinessRevisionRegistry.shared.clear()
        try await super.tearDown()
    }

    private func cart(_ sales: CartSalesRepository, history: CartSalesHistory? = nil,
        editing: BusinessSale? = nil, native: Bool = true, gate: CartSalesGate? = nil,
        permissions: Set<String> = ["business.full_access", "*"],
        context: CartSalesContext? = nil) -> SaleCartViewModel {
        let gate = gate ?? CartSalesGate()
        let value = SaleCartViewModel(organizationId: "org_test", branchId: "branch_test", activityId: "activity_test",
            revisions: CartSalesFixture.revisions, effectivePermissions: permissions,
            catalogRepository: CartSalesCatalog(), salesRepository: sales, salesHistoryRepository: history,
            contextRepository: context, editingSale: editing)
        if native { bind(value, gate: gate) }
        return value
    }
    private func bind(_ value: SaleCartViewModel, gate: CartSalesGate? = nil) {
        let gate = gate ?? CartSalesGate()
        value.activateSaleReads(isContextCurrent: { gate.context }, isSurfaceActive: { gate.surface })
        value.saleReadsAppeared(sceneIsActive: true)
    }
    private func assertEditingHidden(_ value: SaleCartViewModel) {
        XCTAssertNil(value.createdSale)
        XCTAssertTrue(value.cartItems.isEmpty)
        XCTAssertNil(value.selectedCustomer)
        XCTAssertFalse(value.hasAuthorizedEditingSaleRead)
        XCTAssertFalse(value.canEditCart)
        XCTAssertFalse(value.canCreateSale)
        XCTAssertFalse(value.canSaveRegisteredSaleChanges)
        XCTAssertFalse(value.canCollectCreatedSale)
        XCTAssertFalse(value.isLoadingEditingSale)
    }
    private func assertPendingHidden(_ value: SaleCartViewModel) {
        XCTAssertTrue(value.pendingSales.isEmpty)
        XCTAssertTrue(value.visiblePendingSales.isEmpty)
        XCTAssertFalse(value.hasAuthorizedPendingSalesRead)
        XCTAssertFalse(value.isLoadingPendingSales)
    }

    func testCompleteEntrySeedIsClearedUntilOwnDetailReadSucceeds() async {
        let sales = CartSalesRepository(); let value = cart(sales, editing: CartSalesFixture.sale())
        assertEditingHidden(value)
        XCTAssertTrue(value.canStartNewOrder)
        XCTAssertEqual(sales.detailIds.count, 0)
        await value.loadEditingSaleDetailIfNeeded()
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead)
        XCTAssertEqual(value.createdSale, CartSalesFixture.sale())
        XCTAssertEqual(value.cartItems.count, 1)
        XCTAssertEqual(sales.detailIds, ["sale_test"])
        XCTAssertEqual(sales.detailOrganizations, ["org_test"])
        XCTAssertEqual(sales.quickSaleCalls, 0)
    }
    func testEmptyEntrySeedAlsoRequiresOwnReadAndPreservesExactTotals() async {
        let sales = CartSalesRepository(); let value = cart(sales, editing: CartSalesFixture.sale(items: []))
        await value.loadEditingSaleDetailIfNeeded()
        XCTAssertEqual(value.createdSale?.totals, CartSalesFixture.sale().totals)
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead)
        XCTAssertFalse(value.isCreatingSale)
    }
    func testRepeatedLoadUsesCurrentEditingProofWithoutAnotherRequest() async {
        let sales = CartSalesRepository(); let value = cart(sales, editing: CartSalesFixture.sale())
        await value.loadEditingSaleDetailIfNeeded(); await value.loadEditingSaleDetailIfNeeded()
        XCTAssertEqual(sales.detailIds.count, 1)
    }
    func testNoEditingIdentityDoesNotRequestSaleDetail() async {
        let sales = CartSalesRepository(); let value = cart(sales)
        await value.loadEditingSaleDetailIfNeeded()
        XCTAssertEqual(sales.detailIds.count, 0)
        XCTAssertTrue(value.canUseSaleCartReadState)
    }
    func testWhitespaceEditingIdentityNeverStartsRequestOrNewSale() async {
        let sales = CartSalesRepository(); let value = cart(sales, editing: CartSalesFixture.sale(id: " "))
        await value.loadEditingSaleDetailIfNeeded(); await value.createQuickSale()
        assertEditingHidden(value)
        XCTAssertEqual(sales.detailIds.count, 0)
        XCTAssertEqual(sales.quickSaleCalls, 0)
    }
    func testPendingReadUsesExactOrganizationBranchStatusesAndLimit() async {
        let sales = CartSalesRepository(); let history = CartSalesHistory(); let value = cart(sales, history: history)
        await value.refreshPendingSales()
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        XCTAssertEqual(history.organizations, ["org_test"])
        XCTAssertEqual(history.requests, [SalesHistorySearchRequest(branchId: "branch_test",
            statusValues: ["draft", "pending", "confirmed", "in_progress", "ready", "delivered"], limit: 30)])
        XCTAssertEqual(value.visiblePendingSales.map(\.id), ["sale_test"])
        XCTAssertEqual(sales.quickSaleCalls, 0)
    }
    func testCanonicalPermissionRequiredForBothReads() async {
        let cases: [Set<String>] = [[], ["*"], ["business.sales.view", "sales.view"]]
        for permissions in cases {
            let sales = CartSalesRepository(); let history = CartSalesHistory()
            let value = cart(sales, history: history, editing: CartSalesFixture.sale(), permissions: permissions)
            await value.loadEditingSaleDetailIfNeeded(); await value.refreshPendingSales()
            XCTAssertEqual(sales.detailIds.count, 0); XCTAssertTrue(history.requests.isEmpty)
            assertEditingHidden(value); assertPendingHidden(value)
        }
    }
    func testBindingCannotReplaceCapturedParentPredicate() async {
        let gate = CartSalesGate(); let sales = CartSalesRepository(); let history = CartSalesHistory()
        let value = cart(sales, history: history, editing: CartSalesFixture.sale(), gate: gate)
        value.activateSaleReads(isContextCurrent: { true }, isSurfaceActive: { true })
        gate.context = false
        await value.loadEditingSaleDetailIfNeeded(); await value.refreshPendingSales()
        XCTAssertTrue(sales.detailIds.isEmpty); XCTAssertTrue(history.requests.isEmpty)
    }
    func testBindingClearsLegacyPendingSnapshotAndRequiresOwnRead() async {
        let history = CartSalesHistory(); let value = cart(CartSalesRepository(), history: history, native: false)
        await value.refreshPendingSales(); XCTAssertEqual(value.pendingSales.count, 1)
        bind(value); assertPendingHidden(value)
        await value.loadPendingSalesIfNeeded()
        XCTAssertEqual(history.requests.count, 2); XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
    }
    func testPendingSuccessIsThrottledOnlyWhileProofRemainsCurrent() async {
        let history = CartSalesHistory(); let value = cart(CartSalesRepository(), history: history)
        await value.loadPendingSalesIfNeeded(); await value.loadPendingSalesIfNeeded()
        XCTAssertEqual(history.requests.count, 1)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        await value.loadPendingSalesIfNeeded()
        XCTAssertEqual(history.requests.count, 2)
    }
    func testPendingExplicitRefreshAlwaysRequiresNewRead() async {
        let history = CartSalesHistory(); let value = cart(CartSalesRepository(), history: history)
        await value.refreshPendingSales(); await value.refreshPendingSales()
        XCTAssertEqual(history.requests.count, 2)
    }
    func testPendingEmptySuccessIsAnAuthorizedEmptyResult() async {
        let history = CartSalesHistory(); history.response = BusinessSalesHistoryResponse(sales: [])
        let value = cart(CartSalesRepository(), history: history)
        await value.loadPendingSalesIfNeeded(); await value.loadPendingSalesIfNeeded()
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead); XCTAssertTrue(value.pendingSales.isEmpty)
        XCTAssertNil(value.pendingSalesErrorMessage); XCTAssertEqual(history.requests.count, 1)
    }
    func testPendingFailureDoesNotStartSuccessThrottle() async {
        let history = CartSalesHistory(); history.error = URLError(.timedOut)
        let value = cart(CartSalesRepository(), history: history)
        await value.loadPendingSalesIfNeeded(); XCTAssertNotNil(value.pendingSalesErrorMessage)
        history.error = nil; await value.loadPendingSalesIfNeeded()
        XCTAssertEqual(history.requests.count, 2); XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        XCTAssertNil(value.pendingSalesErrorMessage)
    }
    func testPendingCancellationDoesNotStartSuccessThrottle() async {
        let history = CartSalesHistory(); history.error = CancellationError()
        let value = cart(CartSalesRepository(), history: history)
        await value.loadPendingSalesIfNeeded(); assertPendingHidden(value)
        XCTAssertNil(value.pendingSalesErrorMessage)
        history.error = nil; await value.loadPendingSalesIfNeeded()
        XCTAssertEqual(history.requests.count, 2); XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
    }
    func testDetailDenialsClearEditorUntilFreshOwnReadSucceeds() async {
        let failures: [APIError] = [denied, .missingAccessToken,
            .server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)]
        for error in failures {
            let sales = CartSalesRepository(); sales.detailError = error
            let value = cart(sales, editing: CartSalesFixture.sale())
            await value.loadEditingSaleDetailIfNeeded(); assertEditingHidden(value)
            XCTAssertEqual(value.editingSaleReadMessage, BusinessReadAccessState.restrictedMessage)
            value.updateCreatedSale(CartSalesFixture.sale()); XCTAssertNil(value.createdSale)
            sales.detailError = nil; await value.loadEditingSaleDetailIfNeeded()
            XCTAssertTrue(value.hasAuthorizedEditingSaleRead)
            XCTAssertNil(value.editingSaleReadMessage)
        }
    }
    func testPendingDenialsRequireOwnRetryAndDoNotCacheFailure() async {
        let failures: [APIError] = [denied, .missingAccessToken,
            .server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)]
        for error in failures {
            let history = CartSalesHistory(); history.error = error
            let value = cart(CartSalesRepository(), history: history)
            await value.loadPendingSalesIfNeeded(); assertPendingHidden(value)
            XCTAssertEqual(value.pendingSalesErrorMessage, BusinessReadAccessState.restrictedMessage)
            history.error = nil; await value.loadPendingSalesIfNeeded()
            XCTAssertTrue(value.hasAuthorizedPendingSalesRead); XCTAssertNil(value.pendingSalesErrorMessage)
        }
    }
    func testDetailRejectsDifferentIdentityOrganizationBranchOrActivity() async {
        let responses = [CartSalesFixture.sale(id: "other"), CartSalesFixture.sale(organization: "other"),
            CartSalesFixture.sale(branch: "other"), CartSalesFixture.sale(activity: "other")]
        for sale in responses {
            let sales = CartSalesRepository(); sales.detailResponse = BusinessSaleDetailResponse(sale: sale)
            let value = cart(sales, editing: CartSalesFixture.sale())
            await value.loadEditingSaleDetailIfNeeded(); assertEditingHidden(value)
            XCTAssertNotNil(value.editingSaleReadMessage)
        }
    }
    func testPendingRejectsDuplicateBlankAndForeignRowsWithoutPartialPublication() async {
        let rows = [[CartSalesFixture.sale(), CartSalesFixture.sale()], [CartSalesFixture.sale(id: " ")],
            [CartSalesFixture.sale(), CartSalesFixture.sale(id: "other", organization: "other")],
            [CartSalesFixture.sale(branch: "other")]]
        for sales in rows {
            let history = CartSalesHistory(); history.response = BusinessSalesHistoryResponse(sales: sales)
            let value = cart(CartSalesRepository(), history: history)
            await value.refreshPendingSales(); assertPendingHidden(value)
            XCTAssertNotNil(value.pendingSalesErrorMessage)
        }
    }
    func testAbsentOptionalOrganizationIsNotInventedAsServerEvidence() async {
        let sales = CartSalesRepository(); sales.detailResponse = BusinessSaleDetailResponse(sale: CartSalesFixture.sale(organization: nil))
        let history = CartSalesHistory(); history.response = BusinessSalesHistoryResponse(sales: [CartSalesFixture.sale(organization: nil)])
        let value = cart(sales, history: history, editing: CartSalesFixture.sale())
        await value.loadEditingSaleDetailIfNeeded(); await value.refreshPendingSales()
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead); XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        XCTAssertNil(value.createdSale?.organizationId)
    }
    func testPendingStatusFilterExcludesTerminalAndCurrentEditingSale() async {
        let history = CartSalesHistory(); history.response = BusinessSalesHistoryResponse(sales: [
            CartSalesFixture.sale(), CartSalesFixture.sale(id: "next"), CartSalesFixture.sale(id: "terminal", status: "canceled")])
        let value = cart(CartSalesRepository(), history: history, editing: CartSalesFixture.sale())
        await value.loadEditingSaleDetailIfNeeded(); await value.refreshPendingSales()
        XCTAssertEqual(value.visiblePendingSales.map(\.id), ["next"])
    }
    func testPendingReadKeepsOtherActivitiesInRequestedBranch() async {
        let history = CartSalesHistory(); history.response = BusinessSalesHistoryResponse(sales: [CartSalesFixture.sale(activity: "other")])
        let value = cart(CartSalesRepository(), history: history)
        await value.refreshPendingSales()
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead); XCTAssertEqual(value.pendingSales.count, 1)
    }
    func testCannotDeletePendingRowFromRetiredOrDifferentSnapshot() async {
        let history = CartSalesHistory(); let sales = CartSalesRepository(); let value = cart(sales, history: history)
        await value.refreshPendingSales(); XCTAssertTrue(value.canDeletePendingSale(CartSalesFixture.sale()))
        XCTAssertFalse(value.canDeletePendingSale(CartSalesFixture.sale(id: "other")))
        value.saleReadsDisappeared()
        let removed = await value.deletePendingSale(CartSalesFixture.sale())
        XCTAssertFalse(removed); XCTAssertEqual(sales.cancelCalls, 0)
    }
    func testDetailDisappearanceRetiresHeldResponse() async { await retiredDetail { $0.saleReadsDisappeared() } }
    func testDetailSceneRetirementRejectsHeldResponse() async { await retiredDetail { $0.saleReadsSceneChanged(false) } }
    func testDetailSurfaceRetirementRejectsHeldResponse() async { await retiredDetail { $0.saleReadsSurfaceChanged() } }
    func testDetailContextInvalidationRejectsHeldResponsePermanently() async { await retiredDetail { $0.invalidateSaleReadsContext() } }
    func testPendingDisappearanceRetiresHeldResponse() async { await retiredPending { $0.saleReadsDisappeared() } }
    func testPendingSceneRetirementRejectsHeldResponse() async { await retiredPending { $0.saleReadsSceneChanged(false) } }
    func testPendingSurfaceRetirementRejectsHeldResponse() async { await retiredPending { $0.saleReadsSurfaceChanged() } }
    func testPendingContextInvalidationRejectsHeldResponsePermanently() async { await retiredPending { $0.invalidateSaleReadsContext() } }

    func testParentPredicateImmediatelyHidesPublishedReadsBeforeViewCallback() async {
        let gate = CartSalesGate(); let value = cart(CartSalesRepository(), history: CartSalesHistory(), editing: CartSalesFixture.sale(), gate: gate)
        await value.loadEditingSaleDetailIfNeeded(); await value.refreshPendingSales()
        gate.context = false
        XCTAssertNil(value.createdSale); XCTAssertTrue(value.pendingSales.isEmpty)
        XCTAssertFalse(value.canUseSaleCartReadState); XCTAssertFalse(value.canEditCart)
        XCTAssertFalse(value.canCollectCreatedSale)
    }
    func testSurfacePredicateImmediatelyBlocksReadPublication() async {
        let gate = CartSalesGate(); let held = CartSalesHeld<BusinessSaleDetailResponse>(); let sales = CartSalesRepository()
        sales.detailHandler = { try await held.value() }
        let value = cart(sales, editing: CartSalesFixture.sale(), gate: gate)
        let task = Task { await value.loadEditingSaleDetailIfNeeded() }
        await fulfillment(of: [held.entered], timeout: 2)
        gate.surface = false; held.resolve(BusinessSaleDetailResponse(sale: CartSalesFixture.sale()))
        await task.value; assertEditingHidden(value)
    }
    func testNewOrderCannotBeOverwrittenByOldEditingRead() async {
        let sales = CartSalesRepository(); let held = CartSalesHeld<BusinessSaleDetailResponse>()
        sales.detailHandler = { try await held.value() }; let value = cart(sales, editing: CartSalesFixture.sale())
        let task = Task { await value.loadEditingSaleDetailIfNeeded() }; await fulfillment(of: [held.entered], timeout: 2)
        value.startNewOrder(); value.addToCart(CartSalesFixture.item())
        held.resolve(BusinessSaleDetailResponse(sale: CartSalesFixture.sale())); await task.value
        XCTAssertNil(value.createdSale); XCTAssertEqual(value.cartItems.count, 1)
        XCTAssertFalse(value.needsEditingSaleRead); XCTAssertTrue(value.canEditCart)
    }
    func testNewOrderRetiresPendingRead() async { await retiredPending { $0.startNewOrder() } }
    func testReadCancellationDiscardsSuccessfulLateDetail() async {
        let sales = CartSalesRepository(); let held = CartSalesHeld<BusinessSaleDetailResponse>()
        sales.detailHandler = { try await held.value() }; let value = cart(sales, editing: CartSalesFixture.sale())
        let task = Task { await value.loadEditingSaleDetailIfNeeded() }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(BusinessSaleDetailResponse(sale: CartSalesFixture.sale())); await task.value
        assertEditingHidden(value)
    }
    func testReadCancellationDiscardsSuccessfulLatePendingList() async {
        let history = CartSalesHistory(); let held = CartSalesHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }; let value = cart(CartSalesRepository(), history: history)
        let task = Task { await value.refreshPendingSales() }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(history.response); await task.value; assertPendingHidden(value)
    }
    func testConcurrentEditingLoadsCoalesceInSameOwner() async {
        let sales = CartSalesRepository(); let held = CartSalesHeld<BusinessSaleDetailResponse>()
        sales.detailHandler = { try await held.value() }; let value = cart(sales, editing: CartSalesFixture.sale())
        let task = Task { await value.loadEditingSaleDetailIfNeeded() }; await fulfillment(of: [held.entered], timeout: 2)
        await value.loadEditingSaleDetailIfNeeded(); XCTAssertEqual(sales.detailIds.count, 1)
        held.resolve(BusinessSaleDetailResponse(sale: CartSalesFixture.sale())); await task.value
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead)
    }
    func testConcurrentPendingLoadsCoalesceInSameOwner() async {
        let history = CartSalesHistory(); let held = CartSalesHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }; let value = cart(CartSalesRepository(), history: history)
        let task = Task { await value.refreshPendingSales() }; await fulfillment(of: [held.entered], timeout: 2)
        await value.refreshPendingSales(); XCTAssertEqual(history.requests.count, 1)
        held.resolve(history.response); await task.value; XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
    }
    func testOlderDetailFailureCannotEraseNewerSuccess() async {
        let sales = CartSalesRepository(); let held = CartSalesHeld<BusinessSaleDetailResponse>()
        sales.detailHandler = { try await held.value() }; let value = cart(sales, editing: CartSalesFixture.sale())
        let old = Task { await value.loadEditingSaleDetailIfNeeded() }; await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true); sales.detailHandler = nil
        await value.loadEditingSaleDetailIfNeeded(); held.fail(denied); await old.value
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead); XCTAssertNil(value.editingSaleReadMessage)
    }
    func testOlderPendingFailureCannotEraseNewerSuccess() async {
        let history = CartSalesHistory(); let held = CartSalesHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }; let value = cart(CartSalesRepository(), history: history)
        let old = Task { await value.refreshPendingSales() }; await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true); history.handler = nil
        await value.refreshPendingSales(); held.fail(denied); await old.value
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead); XCTAssertNil(value.pendingSalesErrorMessage)
    }
    func testOlderDetailSuccessCannotClearNewerDenial() async {
        let sales = CartSalesRepository(); let held = CartSalesHeld<BusinessSaleDetailResponse>()
        sales.detailHandler = { try await held.value() }; let value = cart(sales, editing: CartSalesFixture.sale())
        let old = Task { await value.loadEditingSaleDetailIfNeeded() }; await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true); sales.detailHandler = nil; sales.detailError = denied
        await value.loadEditingSaleDetailIfNeeded(); held.resolve(BusinessSaleDetailResponse(sale: CartSalesFixture.sale())); await old.value
        assertEditingHidden(value); XCTAssertEqual(value.editingSaleReadMessage, BusinessReadAccessState.restrictedMessage)
    }
    func testOlderPendingSuccessCannotClearNewerDenial() async {
        let history = CartSalesHistory(); let held = CartSalesHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }; let value = cart(CartSalesRepository(), history: history)
        let old = Task { await value.refreshPendingSales() }; await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true); history.handler = nil; history.error = denied
        await value.refreshPendingSales(); held.resolve(history.response); await old.value
        assertPendingHidden(value); XCTAssertEqual(value.pendingSalesErrorMessage, BusinessReadAccessState.restrictedMessage)
    }
    func testBindingDuringLegacyDetailReadReleasesOnlyLegacyReadLock() async {
        let sales = CartSalesRepository(); let held = CartSalesHeld<BusinessSaleDetailResponse>()
        sales.detailHandler = { try await held.value() }
        let value = cart(sales, editing: CartSalesFixture.sale(items: []), native: false)
        let old = Task { await value.loadEditingSaleDetailIfNeeded() }; await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(value.isCreatingSale); bind(value); XCTAssertFalse(value.isCreatingSale)
        sales.detailHandler = nil; await value.loadEditingSaleDetailIfNeeded()
        held.fail(denied); await old.value
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead); XCTAssertNil(value.errorMessage)
        XCTAssertFalse(value.isCreatingSale)
    }
    func testLegacyPendingCompletionCannotPublishAfterNativeBinding() async {
        let history = CartSalesHistory(); let held = CartSalesHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }; let value = cart(CartSalesRepository(), history: history, native: false)
        let old = Task { await value.refreshPendingSales() }; await fulfillment(of: [held.entered], timeout: 2)
        bind(value); history.handler = nil; history.response = BusinessSalesHistoryResponse(sales: [CartSalesFixture.sale(id: "new")])
        await value.refreshPendingSales(); held.resolve(BusinessSalesHistoryResponse(sales: [CartSalesFixture.sale()])); await old.value
        XCTAssertEqual(value.pendingSales.map(\.id), ["new"]); XCTAssertFalse(value.isLoadingPendingSales)
    }
    func testDetailAndPendingRequestsHaveIndependentBusyStateAndProofs() async {
        let sales = CartSalesRepository(); let held = CartSalesHeld<BusinessSaleDetailResponse>(); let history = CartSalesHistory()
        sales.detailHandler = { try await held.value() }; let value = cart(sales, history: history, editing: CartSalesFixture.sale())
        let task = Task { await value.loadEditingSaleDetailIfNeeded() }; await fulfillment(of: [held.entered], timeout: 2)
        await value.refreshPendingSales(); XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        XCTAssertTrue(value.isLoadingEditingSale); XCTAssertFalse(value.isCreatingSale)
        held.fail(denied); await task.value
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead); XCTAssertFalse(value.hasAuthorizedEditingSaleRead)
    }

    func testOldPendingDeferCannotReleaseNewOwnersBusyState() async {
        let history = CartSalesHistory(); let first = CartSalesHeld<BusinessSalesHistoryResponse>()
        let second = CartSalesHeld<BusinessSalesHistoryResponse>(); history.handler = { try await first.value() }
        let value = cart(CartSalesRepository(), history: history)
        let old = Task { await value.refreshPendingSales() }; await fulfillment(of: [first.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        history.handler = { try await second.value() }
        let current = Task { await value.refreshPendingSales() }; await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(history.response); await old.value; XCTAssertTrue(value.isLoadingPendingSales)
        second.resolve(history.response); await current.value; XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
    }
    func testOldDetailDeferCannotReleaseNewOwnersBusyState() async {
        let sales = CartSalesRepository(); let first = CartSalesHeld<BusinessSaleDetailResponse>()
        let second = CartSalesHeld<BusinessSaleDetailResponse>(); sales.detailHandler = { try await first.value() }
        let value = cart(sales, editing: CartSalesFixture.sale())
        let old = Task { await value.loadEditingSaleDetailIfNeeded() }; await fulfillment(of: [first.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        sales.detailHandler = { try await second.value() }
        let current = Task { await value.loadEditingSaleDetailIfNeeded() }; await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(sales.detailResponse); await old.value; XCTAssertTrue(value.isLoadingEditingSale)
        second.resolve(sales.detailResponse); await current.value; XCTAssertTrue(value.hasAuthorizedEditingSaleRead)
    }
    func testRevisionChangeAndReversalCannotResurrectHeldPendingRead() async {
        let sales = CartSalesRepository(); let history = CartSalesHistory(); let context = CartSalesContext()
        let held = CartSalesHeld<BusinessSalesHistoryResponse>(); history.handler = { try await held.value() }
        let value = cart(sales, history: history, context: context)
        value.addToCart(CartSalesFixture.item())
        let old = Task { await value.refreshPendingSales() }; await fulfillment(of: [held.entered], timeout: 2)
        let conflict = APIError.server(statusCode: 409, code: "business_revision_conflict", message: "Stale", requestId: nil)
        sales.previewHandler = { _, _ in
            if sales.previewRequests.count % 2 == 1 { throw conflict }
            return PreviewData.previewResponse
        }
        context.response = CartSalesFixture.context(revisions: BusinessRevisions(catalogRevision: "new", taxConfigurationRevision: "new"))
        await value.loadPreview()
        XCTAssertEqual(value.revisions.catalogRevision, "new")
        context.response = CartSalesFixture.context(revisions: CartSalesFixture.revisions)
        await value.loadPreview(); XCTAssertEqual(value.revisions, CartSalesFixture.revisions)
        held.resolve(history.response); await old.value; assertPendingHidden(value)
        history.handler = nil; await value.loadPendingSalesIfNeeded()
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead); XCTAssertEqual(history.requests.count, 2)
    }

    func testInternalChildPreservesEditingDraftAndDoesNotReloadSeedOnReturn() async {
        let sales = CartSalesRepository(); let value = cart(sales, editing: CartSalesFixture.sale())
        await value.loadEditingSaleDetailIfNeeded()
        value.updateQuantity(cartItemId: value.cartItems[0].id, quantity: "2")
        let draft = value.cartItems
        let owner = value.saleReadsGeneration
        value.saleReadsChildNavigationBegan()
        XCTAssertTrue(value.hasAuthorizedEditingSaleRead)
        XCTAssertTrue(value.canPresentSaleReadChild(from: owner))
        value.saleReadsAppeared(sceneIsActive: true); await value.loadEditingSaleDetailIfNeeded()
        XCTAssertEqual(value.cartItems, draft); XCTAssertTrue(value.registeredSaleHasUnsavedChanges)
        XCTAssertEqual(sales.detailIds.count, 1)
    }
    func testSceneRetirementDuringChildRequiresNewEditingRead() async {
        let sales = CartSalesRepository(); let value = cart(sales, editing: CartSalesFixture.sale())
        await value.loadEditingSaleDetailIfNeeded(); let owner = value.saleReadsGeneration
        value.saleReadsChildNavigationBegan(); value.saleReadsSceneChanged(false)
        value.saleReadsSceneChanged(true); value.saleReadsAppeared(sceneIsActive: true)
        XCTAssertFalse(value.canPresentSaleReadChild(from: owner)); assertEditingHidden(value)
        await value.loadEditingSaleDetailIfNeeded(); XCTAssertEqual(sales.detailIds.count, 2)
    }
    func testPendingDetailChildNeedsOwnReadAndRetiresWithOrigin() async {
        let sales = CartSalesRepository(); let value = cart(sales, history: CartSalesHistory())
        await value.refreshPendingSales()
        let child = value.makeSaleDetailViewModel(for: CartSalesFixture.sale()).makeNativeReadModel()
        XCTAssertNil(child.sale)
        value.saleReadsChildNavigationBegan(); await child.resume()
        XCTAssertTrue(child.hasAuthorizedRead); XCTAssertEqual(sales.detailIds.count, 1)
        value.startNewOrder(); XCTAssertFalse(child.contextIsCurrent); XCTAssertNil(child.sale)
    }
    func testChildCannotIgnoreChangedParentPredicate() async {
        let gate = CartSalesGate(); let value = cart(CartSalesRepository(), history: CartSalesHistory(), gate: gate)
        await value.refreshPendingSales(); let owner = value.saleReadsGeneration
        value.saleReadsChildNavigationBegan(); gate.context = false
        XCTAssertFalse(value.canPresentSaleReadChild(from: owner))
        XCTAssertFalse(value.hasAuthorizedPendingSalesRead)
    }
    func testInternalChildRetiresHeldPendingRequestAndBlocksMoreReadsUntilReturn() async {
        let history = CartSalesHistory(); let held = CartSalesHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }; let value = cart(CartSalesRepository(), history: history)
        let old = Task { await value.refreshPendingSales() }; await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsChildNavigationBegan(); await value.refreshPendingSales()
        held.resolve(history.response); await old.value
        XCTAssertEqual(history.requests.count, 1); assertPendingHidden(value)
        history.handler = nil; value.saleReadsAppeared(sceneIsActive: true)
        await value.loadPendingSalesIfNeeded(); XCTAssertEqual(history.requests.count, 2)
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
    }

    private func retiredDetail(_ retire: (SaleCartViewModel) -> Void) async {
        let sales = CartSalesRepository(); let held = CartSalesHeld<BusinessSaleDetailResponse>()
        sales.detailHandler = { try await held.value() }; let value = cart(sales, editing: CartSalesFixture.sale())
        let task = Task { await value.loadEditingSaleDetailIfNeeded() }; await fulfillment(of: [held.entered], timeout: 2)
        retire(value); held.resolve(BusinessSaleDetailResponse(sale: CartSalesFixture.sale())); await task.value
        assertEditingHidden(value)
    }
    private func retiredPending(_ retire: (SaleCartViewModel) -> Void) async {
        let history = CartSalesHistory(); let held = CartSalesHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }; let value = cart(CartSalesRepository(), history: history)
        let task = Task { await value.refreshPendingSales() }; await fulfillment(of: [held.entered], timeout: 2)
        retire(value); held.resolve(history.response); await task.value; assertPendingHidden(value)
    }
}

@MainActor
private final class CartSalesGate { var context = true; var surface = true }

@MainActor
private enum CartSalesFixture {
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
private final class CartSalesHistory: SalesHistoryRepository {
    var response = BusinessSalesHistoryResponse(sales: [CartSalesFixture.sale()])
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
private final class CartSalesContext: BusinessContextRepository {
    var response = PreviewData.businessContext
    func getContext(organizationId: String) async throws -> BusinessContextResponse { response }
}
@MainActor
private final class CartSalesHeld<Value> {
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

private class CartSalesCatalog: CatalogRepository, @unchecked Sendable {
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
private final class CartSalesRepository: SalesRepository, @unchecked Sendable {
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
        self.detailResponse = BusinessSaleDetailResponse(sale: CartSalesFixture.sale())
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
