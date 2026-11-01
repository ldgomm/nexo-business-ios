import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSaleCartDeleteCommandLifetimeTests: XCTestCase {
    private var journalDirectories: [URL] = []
    override func tearDown() async throws {
        for directory in journalDirectories { try? FileManager.default.removeItem(at: directory) }
        journalDirectories = []
        await BusinessRevisionRegistry.shared.clear()
        try await super.tearDown()
    }
    private func cart(_ sales: CartDeleteRepository, history: CartDeleteHistory,
        gate: CartDeleteGate? = nil, native: Bool = true,
        permissions: Set<String> = ["business.full_access", "*"], context: CartDeleteContext? = nil) -> SaleCartViewModel {
        let value = SaleCartViewModel(organizationId: "org_test", branchId: "branch_test", activityId: "activity_test",
            revisions: CartDeleteFixture.revisions, effectivePermissions: permissions,
            catalogRepository: CartDeleteCatalog(), salesRepository: sales, salesHistoryRepository: history,
            contextRepository: context)
        if native { bind(value, gate: gate) }
        sales.cancelResponse = CancelSaleResponse(sale: CartDeleteFixture.sale(status: "canceled"))
        return value
    }
    private func bind(_ value: SaleCartViewModel, gate: CartDeleteGate? = nil) {
        let gate = gate ?? CartDeleteGate()
        value.activateSaleReads(isContextCurrent: { gate.context }, isSurfaceActive: { gate.surface })
        value.saleReadsAppeared(sceneIsActive: true)
        value.activatePreviewRead(isContextCurrent: { gate.context }, isSurfaceActive: { gate.surface })
        value.previewAppeared(sceneIsActive: true)
    }
    private func select(_ value: SaleCartViewModel, sale: BusinessSale? = nil) async throws -> SaleCartViewModel.PendingSaleDeletionSelection {
        await value.refreshPendingSales()
        return try XCTUnwrap(value.makePendingSaleDeletionSelection(for: sale ?? CartDeleteFixture.sale()))
    }
    private func unresolved(_ value: SaleCartViewModel) {
        XCTAssertTrue(value.hasUnresolvedPendingSaleDeletion)
        XCTAssertNil(value.deletingPendingSaleId)
        XCTAssertFalse(value.canDeletePendingSale(CartDeleteFixture.sale()))
        XCTAssertFalse(value.canCreateSale)
        XCTAssertFalse(value.canStartNewOrder)
        XCTAssertFalse(value.hasAuthorizedPendingSalesRead)
    }
    private func uncertain(_ sales: CartDeleteRepository, _ history: CartDeleteHistory) async throws -> SaleCartViewModel {
        let value = cart(sales, history: history)
        sales.cancelHandler = { throw APIError.transport("PRIVATE_RAW_ERROR") }
        let selection = try await select(value)
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result); unresolved(value)
        return value
    }
    private func retired(_ change: @MainActor (SaleCartViewModel) -> Void) async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), held = CartDeleteHeld<CancelSaleResponse>()
        let value = cart(sales, history: history), selection = try await select(value)
        sales.cancelHandler = { try await held.value() }
        let task = Task { await value.deletePendingSale(selection) }
        await fulfillment(of: [held.entered], timeout: 2)
        change(value)
        XCTAssertEqual(value.deletingPendingSaleId, "sale_test")
        XCTAssertFalse(value.canCheckPendingSaleDeletion)
        held.resolve(CancelSaleResponse(sale: CartDeleteFixture.sale(status: "canceled")))
        let result = await task.value
        XCTAssertFalse(result); unresolved(value)
        XCTAssertNil(value.infoMessage)
    }

    func testSelectionRequiresOwnSuccessfulPendingRead() async {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = cart(sales, history: history)
        XCTAssertNil(value.makePendingSaleDeletionSelection(for: CartDeleteFixture.sale()))
        XCTAssertEqual(sales.cancelCalls, 0)
    }
    func testBareNativeSnapshotCannotBypassConfirmationReceipt() async {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = cart(sales, history: history)
        await value.refreshPendingSales()
        let result = await value.deletePendingSale(CartDeleteFixture.sale())
        XCTAssertFalse(result); XCTAssertEqual(sales.cancelCalls, 0)
    }
    func testRefreshedIdenticalListCannotReviveOldConfirmation() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = cart(sales, history: history), selection = try await select(value)
        await value.refreshPendingSales()
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        XCTAssertFalse(value.canConfirmPendingSaleDeletion(selection))
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result); XCTAssertEqual(sales.cancelCalls, 0)
    }
    func testSceneReturnWithSameRowCannotReviveConfirmation() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = cart(sales, history: history), selection = try await select(value)
        value.saleReadsSceneChanged(false); value.saleReadsSceneChanged(true)
        await value.refreshPendingSales()
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result); XCTAssertEqual(sales.cancelCalls, 0)
    }
    func testChildNavigationInvalidatesCapturedConfirmationImmediately() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = cart(sales, history: history), selection = try await select(value)
        value.saleReadsChildNavigationBegan()
        XCTAssertFalse(value.canConfirmPendingSaleDeletion(selection))
        value.saleReadsAppeared(sceneIsActive: true); await value.refreshPendingSales()
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result); XCTAssertEqual(sales.cancelCalls, 0)
    }
    func testHeldRefreshMakesOldConfirmationUnavailable() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), held = CartDeleteHeld<BusinessSalesHistoryResponse>()
        let value = cart(sales, history: history), selection = try await select(value)
        history.handler = { try await held.value() }
        let task = Task { await value.refreshPendingSales() }
        await fulfillment(of: [held.entered], timeout: 2)
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result); XCTAssertEqual(sales.cancelCalls, 0)
        held.resolve(history.response); await task.value
        XCTAssertFalse(value.canConfirmPendingSaleDeletion(selection))
    }
    func testForeignOrUnscopedRowsCannotAuthorizeCancellation() async {
        for sale in [CartDeleteFixture.sale(organization: nil), CartDeleteFixture.sale(activity: nil),
            CartDeleteFixture.sale(organization: "other"), CartDeleteFixture.sale(branch: "other"),
            CartDeleteFixture.sale(activity: "other"), CartDeleteFixture.sale(status: "canceled")] {
            let sales = CartDeleteRepository(), history = CartDeleteHistory()
            history.response = BusinessSalesHistoryResponse(sales: [sale])
            let value = cart(sales, history: history)
            await value.refreshPendingSales()
            XCTAssertNil(value.makePendingSaleDeletionSelection(for: sale)); XCTAssertEqual(sales.cancelCalls, 0)
        }
    }
    func testAliasPermissionCannotReplaceNativeFullAccess() async {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = cart(sales, history: history, permissions: ["*", "sales.cancel"])
        await value.refreshPendingSales()
        XCTAssertFalse(value.canDeletePendingSale(CartDeleteFixture.sale()))
        XCTAssertEqual(history.requests.count, 0)
    }
    func testOwnCancellationUsesCapturedScopeAndReceipt() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = cart(sales, history: history), selection = try await select(value)
        let result = await value.deletePendingSale(selection)
        XCTAssertTrue(result); XCTAssertFalse(value.hasUnresolvedPendingSaleDeletion)
        XCTAssertEqual(sales.cancelIds, ["sale_test"]); XCTAssertEqual(sales.cancelOrganizations, ["org_test"])
        XCTAssertEqual(sales.cancelRevisions, [CartDeleteFixture.revisions])
        XCTAssertEqual(sales.cancelRequests, [CancelSaleRequest(reason: "Eliminada desde ventas pendientes en Nexo Business")])
        XCTAssertFalse(try XCTUnwrap(sales.cancelKeys.first).rawValue.isEmpty)
        XCTAssertFalse(value.hasAuthorizedPendingSalesRead); XCTAssertTrue(value.pendingSales.isEmpty)
        XCTAssertNil(value.createdSale); XCTAssertNotNil(value.pendingSaleDeletionMessage)
        XCTAssertEqual(sales.detailIds.count, 0)
    }
    func testSupportedCanceledStatusesConfirmWithoutAnotherWrite() async throws {
        for status in ["canceled", "cancelled", "voided", "annulled", "cancelled_internal", "canceled_internal"] {
            let sales = CartDeleteRepository(), history = CartDeleteHistory()
            let value = cart(sales, history: history), selection = try await select(value)
            sales.cancelResponse = CancelSaleResponse(sale: CartDeleteFixture.sale(status: status))
            let result = await value.deletePendingSale(selection)
            XCTAssertTrue(result); XCTAssertEqual(sales.cancelCalls, 1)
        }
    }
    func testForeignIncompleteOrNonCanceledReceiptRemainsUnresolved() async throws {
        for sale in [CartDeleteFixture.sale(id: "other", status: "canceled"), CartDeleteFixture.sale(id: " ", status: "canceled"),
            CartDeleteFixture.sale(organization: nil, status: "canceled"), CartDeleteFixture.sale(organization: "other", status: "canceled"),
            CartDeleteFixture.sale(branch: "other", status: "canceled"), CartDeleteFixture.sale(activity: nil, status: "canceled"),
            CartDeleteFixture.sale(activity: "other", status: "canceled"), CartDeleteFixture.sale(status: "draft"),
            CartDeleteFixture.sale(status: "closed"), CartDeleteFixture.sale(status: "")] {
            let sales = CartDeleteRepository(), history = CartDeleteHistory()
            let value = cart(sales, history: history), selection = try await select(value)
            sales.cancelResponse = CancelSaleResponse(sale: sale)
            let result = await value.deletePendingSale(selection)
            XCTAssertFalse(result); unresolved(value); XCTAssertEqual(sales.cancelCalls, 1)
        }
    }
    func testHeldCommandBlocksDuplicatesStatusReadsAndListRefresh() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), held = CartDeleteHeld<CancelSaleResponse>()
        let value = cart(sales, history: history), selection = try await select(value)
        sales.cancelHandler = { try await held.value() }
        let task = Task { await value.deletePendingSale(selection) }
        await fulfillment(of: [held.entered], timeout: 2)
        let duplicate = await value.deletePendingSale(selection)
        await value.refreshPendingSales(); await value.checkPendingSaleDeletion()
        XCTAssertFalse(duplicate); XCTAssertEqual(sales.cancelCalls, 1); XCTAssertEqual(history.requests.count, 1)
        XCTAssertEqual(sales.detailIds.count, 0); XCTAssertEqual(value.deletingPendingSaleId, "sale_test")
        held.resolve(sales.cancelResponse)
        let result = await task.value
        XCTAssertTrue(result); XCTAssertNil(value.deletingPendingSaleId)
    }
    func testDisappearanceRetiresHeldCancellation() async throws { try await retired { $0.saleReadsDisappeared() } }
    func testSceneSuspensionRetiresHeldCancellation() async throws { try await retired { $0.saleReadsSceneChanged(false) } }
    func testSurfaceChangeRetiresHeldCancellation() async throws { try await retired { $0.saleReadsSurfaceChanged() } }
    func testContextInvalidationRetiresHeldCancellation() async throws { try await retired { $0.invalidateSaleReadsContext() } }
    func testRevisionChangeRetiresHeldCancellation() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), context = CartDeleteContext()
        let held = CartDeleteHeld<CancelSaleResponse>()
        let value = cart(sales, history: history, context: context)
        value.addToCart(CartDeleteFixture.item())
        let selection = try await select(value)
        sales.cancelHandler = { try await held.value() }
        let task = Task { await value.deletePendingSale(selection) }
        await fulfillment(of: [held.entered], timeout: 2)
        context.response = CartDeleteFixture.context(revisions: BusinessRevisions(catalogRevision: "new", taxConfigurationRevision: "new"))
        sales.previewHandler = { request, revisions in
            if sales.previewRequests.count == 1 {
                throw APIError.server(statusCode: 409, code: "business_revision_conflict", message: "Stale", requestId: nil)
            }
            return CartDeleteFixture.reply(request, revisions)
        }
        await value.loadPreview()
        XCTAssertEqual(value.revisions, context.response.revisions)
        XCTAssertEqual(context.calls, 1); XCTAssertEqual(sales.previewRequests.count, 2)
        XCTAssertEqual(value.deletingPendingSaleId, "sale_test")
        held.resolve(sales.cancelResponse)
        let result = await task.value
        XCTAssertFalse(result); unresolved(value)
        XCTAssertEqual(sales.cancelRevisions, [CartDeleteFixture.revisions]); XCTAssertEqual(sales.cancelCalls, 1)
    }
    func testChildTransitionRetiresHeldCancellation() async throws { try await retired { $0.saleReadsChildNavigationBegan() } }
    func testObsoleteNewOrderCannotForgetPhysicalCancellation() async throws { try await retired { $0.startNewOrder() } }
    func testSameSurfaceReturnCannotPublishOldCancellation() async throws {
        try await retired { $0.saleReadsDisappeared(); $0.saleReadsAppeared(sceneIsActive: true) }
    }
    func testParentPredicateRejectsCompletionWithoutObserverDelivery() async throws {
        for context in [true, false] {
            let sales = CartDeleteRepository(), history = CartDeleteHistory(), gate = CartDeleteGate(), held = CartDeleteHeld<CancelSaleResponse>()
            let value = cart(sales, history: history, gate: gate), selection = try await select(value)
            sales.cancelHandler = { try await held.value() }
            let task = Task { await value.deletePendingSale(selection) }
            await fulfillment(of: [held.entered], timeout: 2)
            if context { gate.context = false } else { gate.surface = false }
            held.resolve(sales.cancelResponse)
            let result = await task.value
            XCTAssertFalse(result); unresolved(value); XCTAssertNil(value.pendingSaleDeletionMessage)
        }
    }
    func testTaskCancellationDoesNotReleaseLockBeforePhysicalReturn() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), held = CartDeleteHeld<CancelSaleResponse>()
        let value = cart(sales, history: history), selection = try await select(value)
        sales.cancelHandler = { try await held.value() }
        let task = Task { await value.deletePendingSale(selection) }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel()
        XCTAssertEqual(value.deletingPendingSaleId, "sale_test"); XCTAssertFalse(value.canCheckPendingSaleDeletion)
        held.resolve(sales.cancelResponse)
        let result = await task.value
        XCTAssertFalse(result); unresolved(value)
    }
    func testCanceledTaskCannotDispatchFirstMutation() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), held = CartDeleteHeld<Void>()
        let value = cart(sales, history: history), selection = try await select(value)
        let task = Task { try? await held.value(); return await value.deletePendingSale(selection) }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(())
        let result = await task.value
        XCTAssertFalse(result); XCTAssertEqual(sales.cancelCalls, 0)
    }
    func testDenialDoesNotPublishSuccessOrPermitAnotherCancellation() async throws {
        let errors: [Error] = [APIError.missingAccessToken,
            APIError.server(statusCode: 401, code: nil, message: "RAW", requestId: nil),
            APIError.server(statusCode: 403, code: nil, message: "RAW", requestId: nil)]
        for error in errors {
            let sales = CartDeleteRepository(), history = CartDeleteHistory()
            let value = cart(sales, history: history), selection = try await select(value)
            sales.cancelHandler = { throw error }
            let result = await value.deletePendingSale(selection)
            XCTAssertFalse(result); unresolved(value)
            XCTAssertEqual(value.pendingSaleDeletionMessage, BusinessReadAccessState.restrictedMessage)
            XCTAssertNil(value.infoMessage); XCTAssertEqual(sales.cancelCalls, 1)
        }
    }
    func testTransportFailureIsSanitizedAndNeverAutomaticallyRetried() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = try await uncertain(sales, history)
        XCTAssertFalse(value.pendingSaleDeletionMessage?.contains("PRIVATE_RAW_ERROR") == true)
        XCTAssertEqual(sales.cancelCalls, 1); XCTAssertEqual(sales.detailIds.count, 0)
    }
    func testRevisionConflictDoesNotRefreshContextOrRepeatMutation() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), context = CartDeleteContext()
        let value = cart(sales, history: history, context: context), selection = try await select(value)
        sales.cancelHandler = { throw APIError.server(statusCode: 409, code: "REVISION_CONFLICT", message: "RAW", requestId: nil) }
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result); unresolved(value); XCTAssertEqual(context.calls, 0); XCTAssertEqual(sales.cancelCalls, 1)
    }
    func testReadOnlyRecoveryWithoutUnresolvedCommandDoesNothing() async {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = cart(sales, history: history)
        await value.checkPendingSaleDeletion()
        XCTAssertEqual(sales.detailIds.count, 0); XCTAssertEqual(sales.cancelCalls, 0)
    }
    func testOwnCanceledDetailResolvesWithoutPublishingListOrReceiptData() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = try await uncertain(sales, history)
        sales.detailResponse = BusinessSaleDetailResponse(sale: CartDeleteFixture.sale(status: "canceled"))
        await value.checkPendingSaleDeletion()
        XCTAssertFalse(value.hasUnresolvedPendingSaleDeletion); XCTAssertFalse(value.hasAuthorizedPendingSalesRead)
        XCTAssertTrue(value.pendingSales.isEmpty); XCTAssertNil(value.createdSale)
        XCTAssertEqual(sales.detailIds, ["sale_test"]); XCTAssertEqual(sales.detailOrganizations, ["org_test"])
        XCTAssertEqual(sales.cancelCalls, 1)
    }
    func testStillPendingDetailKeepsMutationBlockedAcrossRepeatedChecks() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = try await uncertain(sales, history)
        sales.detailResponse = BusinessSaleDetailResponse(sale: CartDeleteFixture.sale())
        await value.checkPendingSaleDeletion(); await value.checkPendingSaleDeletion()
        unresolved(value); XCTAssertEqual(sales.detailIds.count, 2); XCTAssertEqual(sales.cancelCalls, 1)
        await value.refreshPendingSales()
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        XCTAssertFalse(value.canDeletePendingSale(CartDeleteFixture.sale()))
        XCTAssertNil(value.makePendingSaleDeletionSelection(for: CartDeleteFixture.sale()))
    }
    func testRecoveryRejectsForeignOrMissingScope() async throws {
        for sale in [CartDeleteFixture.sale(id: "other", status: "canceled"),
            CartDeleteFixture.sale(organization: nil, status: "canceled"), CartDeleteFixture.sale(branch: "other", status: "canceled"),
            CartDeleteFixture.sale(activity: nil, status: "canceled"), CartDeleteFixture.sale(activity: "other", status: "canceled")] {
            let sales = CartDeleteRepository(), history = CartDeleteHistory()
            let value = try await uncertain(sales, history)
            sales.detailResponse = BusinessSaleDetailResponse(sale: sale)
            await value.checkPendingSaleDeletion()
            unresolved(value); XCTAssertEqual(sales.cancelCalls, 1)
        }
    }
    func testRecoveryPhysicalReadSurvivesRetirementWithoutPublication() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), held = CartDeleteHeld<BusinessSaleDetailResponse>()
        let value = try await uncertain(sales, history)
        sales.detailHandler = { try await held.value() }
        let task = Task { await value.checkPendingSaleDeletion() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        await value.checkPendingSaleDeletion(); await value.refreshPendingSales()
        XCTAssertEqual(sales.detailIds.count, 1); XCTAssertEqual(history.requests.count, 1)
        held.resolve(BusinessSaleDetailResponse(sale: CartDeleteFixture.sale(status: "canceled"))); await task.value
        unresolved(value); XCTAssertTrue(value.canCheckPendingSaleDeletion)
    }
    func testCanceledRecoveryTaskCannotAcknowledgeCancellation() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), held = CartDeleteHeld<BusinessSaleDetailResponse>()
        let value = try await uncertain(sales, history)
        sales.detailHandler = { try await held.value() }
        let task = Task { await value.checkPendingSaleDeletion() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel()
        held.resolve(BusinessSaleDetailResponse(sale: CartDeleteFixture.sale(status: "canceled"))); await task.value
        unresolved(value); XCTAssertEqual(sales.cancelCalls, 1)
    }
    func testRecoveryDenialRequiresNewOwnReadAndDoesNotGrantListProof() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = try await uncertain(sales, history)
        sales.detailError = APIError.server(statusCode: 403, code: nil, message: "RAW", requestId: nil)
        await value.checkPendingSaleDeletion()
        XCTAssertEqual(value.pendingSaleDeletionMessage, BusinessReadAccessState.restrictedMessage)
        sales.detailError = nil
        sales.detailResponse = BusinessSaleDetailResponse(sale: CartDeleteFixture.sale(status: "canceled"))
        await value.checkPendingSaleDeletion()
        XCTAssertFalse(value.hasUnresolvedPendingSaleDeletion); XCTAssertFalse(value.hasAuthorizedPendingSalesRead)
        XCTAssertNil(value.pendingSalesErrorMessage); XCTAssertEqual(sales.cancelCalls, 1)
    }
    func testStaleRecoveryDenialDoesNotPoisonCurrentOwner() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), held = CartDeleteHeld<BusinessSaleDetailResponse>()
        let value = try await uncertain(sales, history)
        sales.detailHandler = { try await held.value() }
        let task = Task { await value.checkPendingSaleDeletion() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsSurfaceChanged()
        held.fail(APIError.server(statusCode: 403, code: nil, message: "RAW", requestId: nil)); await task.value
        XCTAssertNotEqual(value.pendingSaleDeletionMessage, BusinessReadAccessState.restrictedMessage)
        XCTAssertNil(value.pendingSalesErrorMessage); unresolved(value)
    }
    func testFreshReadCanResolveAfterRevisionChangeWithoutReplayingOldWrite() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), context = CartDeleteContext()
        let value = cart(sales, history: history, context: context)
        value.addToCart(CartDeleteFixture.item())
        let selection = try await select(value)
        sales.cancelHandler = { throw APIError.transport("Offline") }
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result); unresolved(value)
        context.response = CartDeleteFixture.context(revisions: BusinessRevisions(catalogRevision: "new", taxConfigurationRevision: "new"))
        sales.previewHandler = { request, revisions in
            if sales.previewRequests.count == 1 {
                throw APIError.server(statusCode: 409, code: "business_revision_conflict", message: "Stale", requestId: nil)
            }
            return CartDeleteFixture.reply(request, revisions)
        }
        await value.loadPreview()
        XCTAssertEqual(value.revisions, context.response.revisions)
        XCTAssertEqual(context.calls, 1); XCTAssertEqual(sales.previewRequests.count, 2)
        sales.detailResponse = BusinessSaleDetailResponse(sale: CartDeleteFixture.sale(status: "canceled"))
        await value.checkPendingSaleDeletion()
        XCTAssertFalse(value.hasUnresolvedPendingSaleDeletion)
        XCTAssertEqual(sales.cancelRevisions, [CartDeleteFixture.revisions]); XCTAssertEqual(sales.cancelCalls, 1)
    }
    func testRecoveryTransportErrorIsSanitizedAndKeepsOperation() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = try await uncertain(sales, history)
        sales.detailError = APIError.transport("PRIVATE_DETAIL_ERROR")
        await value.checkPendingSaleDeletion()
        unresolved(value); XCTAssertFalse(value.pendingSaleDeletionMessage?.contains("PRIVATE_DETAIL_ERROR") == true)
    }
    func testUnresolvedDeletionBlocksQuickCreationAndObsoleteNewOrder() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = try await uncertain(sales, history)
        value.startNewOrder(); value.addToCart(CartDeleteFixture.item())
        await value.createQuickSale(); await value.retryQuickSaleRegistration()
        XCTAssertTrue(value.hasUnresolvedPendingSaleDeletion); XCTAssertEqual(sales.quickSaleCalls, 0)
        XCTAssertEqual(sales.cancelCalls, 1)
    }
    func testSuccessRetiresMessageOnExitAndRequiresFreshListForAnotherSale() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = cart(sales, history: history), selection = try await select(value)
        let first = await value.deletePendingSale(selection)
        XCTAssertTrue(first); XCTAssertFalse(value.canConfirmPendingSaleDeletion(selection))
        value.saleReadsDisappeared(); XCTAssertNil(value.pendingSaleDeletionMessage)
        value.saleReadsAppeared(sceneIsActive: true); XCTAssertNil(value.pendingSaleDeletionMessage)
        history.response = BusinessSalesHistoryResponse(sales: [CartDeleteFixture.sale(id: "another")])
        let next = try await select(value, sale: CartDeleteFixture.sale(id: "another"))
        sales.cancelResponse = CancelSaleResponse(sale: CartDeleteFixture.sale(id: "another", status: "canceled"))
        let second = await value.deletePendingSale(next)
        XCTAssertTrue(second); XCTAssertEqual(sales.cancelIds, ["sale_test", "another"])
        XCTAssertNotEqual(sales.cancelKeys[0], sales.cancelKeys[1])
    }
    func testLegacyCompletionCrossingNativeBindingCannotPublish() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), held = CartDeleteHeld<CancelSaleResponse>()
        let value = cart(sales, history: history, native: false)
        sales.cancelHandler = { try await held.value() }
        let task = Task { await value.deletePendingSale(CartDeleteFixture.sale()) }
        await fulfillment(of: [held.entered], timeout: 2); bind(value)
        XCTAssertEqual(value.deletingPendingSaleId, "sale_test")
        held.resolve(sales.cancelResponse)
        let result = await task.value
        XCTAssertFalse(result); unresolved(value); XCTAssertNil(value.infoMessage)
        sales.detailResponse = BusinessSaleDetailResponse(sale: CartDeleteFixture.sale(status: "canceled"))
        await value.checkPendingSaleDeletion()
        XCTAssertFalse(value.hasUnresolvedPendingSaleDeletion); XCTAssertEqual(sales.cancelCalls, 1)
    }
    func testLegacyErrorCrossingNativeBindingKeepsUncertainOperation() async throws {
        let sales = CartDeleteRepository(), history = CartDeleteHistory(), held = CartDeleteHeld<CancelSaleResponse>()
        let value = cart(sales, history: history, native: false)
        sales.cancelHandler = { try await held.value() }
        let task = Task { await value.deletePendingSale(CartDeleteFixture.sale()) }
        await fulfillment(of: [held.entered], timeout: 2); bind(value)
        held.fail(APIError.server(statusCode: 403, code: nil, message: "RAW", requestId: nil))
        let result = await task.value
        XCTAssertFalse(result); unresolved(value); XCTAssertNil(value.pendingSalesErrorMessage)
    }
    func testLegacyUnboundOverloadRetainsExistingBehavior() async {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        let value = cart(sales, history: history, native: false)
        let result = await value.deletePendingSale(CartDeleteFixture.sale())
        XCTAssertTrue(result); XCTAssertEqual(value.infoMessage, "Venta eliminada de pendientes.")
        XCTAssertEqual(sales.cancelCalls, 1); XCTAssertNil(value.deletingPendingSaleId)
    }

    private func journalCart(namespace: String = "server-test", directory: URL? = nil)
        -> (URL, SaleCommandOutcomeStore, CartDeleteRepository, CartDeleteHistory, SaleCartViewModel) {
        let location = directory ?? FileManager.default.temporaryDirectory.appendingPathComponent("cart-journal-" + UUID().uuidString)
        if directory == nil { journalDirectories.append(location) }
        let store = SaleCommandOutcomeStore(directory: location, namespace: namespace)
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        sales.commandOutcomeStore = store
        sales.detailResponse = BusinessSaleDetailResponse(sale: CartDeleteFixture.sale())
        return (location, store, sales, history, cart(sales, history: history))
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
    private func journalDetail(_ sales: CartDeleteRepository) async -> SaleDetailViewModel {
        let model = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test", revisions: CartDeleteFixture.revisions,
            effectivePermissions: ["*"], salesRepository: sales, readBranchId: "branch_test").makeNativeReadModel()
        await model.resume()
        return model
    }
    func testJournalCartPersistsExactCancellationBeforeRepositoryDispatch() async throws {
        let (directory, store, sales, _, value) = journalCart()
        let selection = try await select(value)
        sales.cancelHandler = {
            let snapshot = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
            XCTAssertTrue(snapshot.isPending); XCTAssertNotNil(snapshot.owner)
            let data = try Data(contentsOf: self.journalFile(directory))
            let record = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(record["command"] as? String, "cancel")
            XCTAssertEqual(record["idempotencyKey"] as? String, sales.cancelKeys.last?.rawValue)
            XCTAssertEqual(record["format"] as? Int, 1)
            return sales.cancelResponse
        }
        let result = await value.deletePendingSale(selection)
        XCTAssertTrue(result); XCTAssertEqual(sales.cancelCalls, 1)
        let stamp = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        XCTAssertFalse(stamp.isPending); XCTAssertNotNil(stamp.owner)
    }
    func testJournalCartCompletionInvalidatesOtherCartConfirmationUntilNewList() async throws {
        let (_, store, sales, _, value) = journalCart()
        let other = cart(sales, history: CartDeleteHistory())
        let selection = try await select(value), old = try await select(other)
        let result = await value.deletePendingSale(selection)
        XCTAssertTrue(result); XCTAssertFalse(other.canConfirmPendingSaleDeletion(old))
        XCTAssertFalse(other.canDeletePendingSale(CartDeleteFixture.sale()))
        XCTAssertNotNil(other.pendingSalesErrorMessage)
        let rejected = await other.deletePendingSale(old)
        XCTAssertFalse(rejected); XCTAssertEqual(sales.cancelCalls, 1)
        await other.refreshPendingSales()
        XCTAssertTrue(other.canDeletePendingSale(CartDeleteFixture.sale()))
        XCTAssertFalse(other.canConfirmPendingSaleDeletion(old))
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }
    func testJournalCartHeldCancellationBlocksAnAlreadyOpenNativeDetail() async throws {
        let (_, store, sales, _, value) = journalCart()
        let detail = await journalDetail(sales), selection = try await select(value)
        XCTAssertTrue(detail.canCancel)
        let held = CartDeleteHeld<CancelSaleResponse>()
        sales.cancelHandler = { try await held.value() }
        let task = Task { await value.deletePendingSale(selection) }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertFalse(detail.canCancel); XCTAssertFalse(detail.canConfirm)
        await detail.cancel()
        XCTAssertEqual(sales.cancelCalls, 1)
        held.resolve(sales.cancelResponse)
        let result = await task.value
        XCTAssertTrue(result); XCTAssertFalse(detail.canCancel)
        XCTAssertFalse(detail.canPresentResult(from: detail.accessGeneration))
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        sales.detailResponse = BusinessSaleDetailResponse(sale: CartDeleteFixture.sale(status: "canceled"))
        await detail.refresh()
        XCTAssertTrue(detail.hasAuthorizedRead); XCTAssertFalse(detail.canCancel)
    }
    func testJournalCartNativeDetailCompletionInvalidatesOldListSelection() async throws {
        let (_, _, sales, _, value) = journalCart()
        let selection = try await select(value), detail = await journalDetail(sales)
        await detail.cancel()
        XCTAssertEqual(sales.cancelCalls, 1)
        XCTAssertFalse(value.canConfirmPendingSaleDeletion(selection))
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result); XCTAssertEqual(sales.cancelCalls, 1)
    }
    func testJournalCartUncertainResultSurvivesModelAndStoreRecreation() async throws {
        let (directory, store, sales, _, value) = journalCart()
        let selection = try await select(value)
        sales.cancelHandler = { throw APIError.transport("PRIVATE_UNCERTAIN_DETAIL") }
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result); unresolved(value)
        let (_, recreated, freshSales, _, fresh) = journalCart(directory: directory)
        await fresh.refreshPendingSales()
        XCTAssertTrue(fresh.hasAuthorizedPendingSalesRead)
        XCTAssertFalse(fresh.canDeletePendingSale(CartDeleteFixture.sale()))
        XCTAssertEqual(freshSales.cancelCalls, 0)
        XCTAssertEqual(try store.snapshot(organizationId: "org_test", saleId: "sale_test"),
            try recreated.snapshot(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertFalse(value.pendingSaleDeletionMessage?.contains("PRIVATE_UNCERTAIN_DETAIL") == true)
    }
    func testJournalCartCanceledStatusGetCannotCompleteOrReplayUncertainCommand() async throws {
        let (directory, store, sales, _, value) = journalCart()
        let selection = try await select(value)
        sales.cancelHandler = { throw APIError.transport("Offline") }
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result)
        let before = try Data(contentsOf: journalFile(directory))
        sales.detailResponse = BusinessSaleDetailResponse(sale: CartDeleteFixture.sale(status: "canceled"))
        await value.checkPendingSaleDeletion(); await value.checkPendingSaleDeletion()
        unresolved(value); XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
        XCTAssertEqual(sales.cancelCalls, 1); XCTAssertEqual(sales.detailIds.count, 2)
        XCTAssertTrue(value.pendingSaleDeletionMessage?.contains("sigue sin confirmar") == true)
    }
    func testJournalCartForeignOrNonCanceledResponseRetainsPersistentQuarantine() async throws {
        for sale in [CartDeleteFixture.sale(organization: nil, status: "canceled"),
            CartDeleteFixture.sale(activity: "other", status: "canceled"), CartDeleteFixture.sale(status: "draft")] {
            let (_, store, sales, _, value) = journalCart()
            let selection = try await select(value)
            sales.cancelResponse = CancelSaleResponse(sale: sale)
            let result = await value.deletePendingSale(selection)
            XCTAssertFalse(result); unresolved(value)
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        }
    }
    func testJournalCartRetiredResponseCannotCompletePersistentCommand() async throws {
        let (_, store, sales, _, value) = journalCart()
        let selection = try await select(value), held = CartDeleteHeld<CancelSaleResponse>()
        sales.cancelHandler = { try await held.value() }
        let task = Task { await value.deletePendingSale(selection) }
        await fulfillment(of: [held.entered], timeout: 2)
        value.saleReadsDisappeared(); value.saleReadsAppeared(sceneIsActive: true)
        held.resolve(sales.cancelResponse)
        let result = await task.value
        XCTAssertFalse(result); unresolved(value)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }
    func testJournalCartCanceledTaskKeepsClaimUntilAndAfterPhysicalReturn() async throws {
        let (_, store, sales, _, value) = journalCart()
        let selection = try await select(value), held = CartDeleteHeld<CancelSaleResponse>()
        sales.cancelHandler = { try await held.value() }
        let task = Task { await value.deletePendingSale(selection) }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel()
        XCTAssertEqual(value.deletingPendingSaleId, "sale_test")
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        held.resolve(sales.cancelResponse)
        let result = await task.value
        XCTAssertFalse(result); unresolved(value)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }
    func testJournalCartAnotherOwnerCannotBeCompletedByOldResponse() async throws {
        let (_, store, sales, _, value) = journalCart()
        let selection = try await select(value), held = CartDeleteHeld<CancelSaleResponse>()
        sales.cancelHandler = { try await held.value() }
        let task = Task { await value.deletePendingSale(selection) }
        await fulfillment(of: [held.entered], timeout: 2)
        let old = try XCTUnwrap(store.snapshot(organizationId: "org_test", saleId: "sale_test").owner)
        try store.complete(organizationId: "org_test", saleId: "sale_test", owner: old)
        let next = try journalCycle(store, complete: false)
        held.resolve(sales.cancelResponse)
        let result = await task.value
        XCTAssertFalse(result); unresolved(value)
        XCTAssertEqual(try store.snapshot(organizationId: "org_test", saleId: "sale_test"),
            SaleCommandOutcomeStore.Snapshot(owner: next, isPending: true))
    }
    func testJournalCartUnavailableDirectoryAllowsReadingButNoCancellation() async {
        let sales = CartDeleteRepository(), history = CartDeleteHistory()
        sales.commandOutcomeStore = SaleCommandOutcomeStore(directory: nil, namespace: "server-test")
        let value = cart(sales, history: history)
        await value.refreshPendingSales()
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead); XCTAssertEqual(value.pendingSales.count, 1)
        XCTAssertNil(value.makePendingSaleDeletionSelection(for: CartDeleteFixture.sale()))
        XCTAssertNotNil(value.pendingSalesErrorMessage); XCTAssertEqual(sales.cancelCalls, 0)
    }
    func testJournalCartStoreBecomingUnreadableRetiresConfirmationWithoutDispatch() async throws {
        let (directory, _, sales, _, value) = journalCart()
        let selection = try await select(value)
        try Data("unavailable".utf8).write(to: directory)
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result); XCTAssertEqual(sales.cancelCalls, 0)
        XCTAssertFalse(value.canConfirmPendingSaleDeletion(selection))
    }
    func testJournalCartCorruptMatchingRecordDoesNotAuthorizeMutation() async throws {
        let (directory, store, sales, _, value) = journalCart()
        try journalCycle(store)
        try Data("invalid-journal".utf8).write(to: journalFile(directory))
        await value.refreshPendingSales()
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        XCTAssertFalse(value.canDeletePendingSale(CartDeleteFixture.sale()))
        XCTAssertEqual(sales.cancelCalls, 0); XCTAssertNotNil(value.pendingSalesErrorMessage)
    }
    func testJournalCartListSpanningCompletedCycleCannotPublish() async throws {
        let (_, store, _, history, value) = journalCart()
        let held = CartDeleteHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }
        let task = Task { await value.refreshPendingSales() }
        await fulfillment(of: [held.entered], timeout: 2)
        try journalCycle(store)
        held.resolve(history.response); await task.value
        XCTAssertFalse(value.hasAuthorizedPendingSalesRead); XCTAssertTrue(value.pendingSales.isEmpty)
        XCTAssertNotNil(value.pendingSalesErrorMessage)
    }
    func testJournalCartListSpanningPendingCompletionCannotPublish() async throws {
        let (_, store, _, history, value) = journalCart()
        let owner = try journalCycle(store, complete: false), held = CartDeleteHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }
        let task = Task { await value.refreshPendingSales() }
        await fulfillment(of: [held.entered], timeout: 2)
        try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner)
        held.resolve(history.response); await task.value
        XCTAssertFalse(value.hasAuthorizedPendingSalesRead); XCTAssertTrue(value.pendingSales.isEmpty)
    }
    func testJournalCartStablePendingRecordPermitsReadWithoutDeletion() async throws {
        let (_, store, sales, _, value) = journalCart()
        try journalCycle(store, complete: false)
        await value.refreshPendingSales()
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead); XCTAssertEqual(value.pendingSales.count, 1)
        XCTAssertFalse(value.canDeletePendingSale(CartDeleteFixture.sale())); XCTAssertEqual(sales.cancelCalls, 0)
    }
    func testJournalCartFreshListAfterCompletedStampCanClaim() async throws {
        let (_, store, sales, _, value) = journalCart()
        let earlier = try journalCycle(store)
        let selection = try await select(value)
        let result = await value.deletePendingSale(selection)
        XCTAssertTrue(result); XCTAssertEqual(sales.cancelCalls, 1)
        XCTAssertNotEqual(try store.snapshot(organizationId: "org_test", saleId: "sale_test").owner, earlier)
    }
    func testJournalCartUnrelatedSaleCycleDoesNotInvalidateList() async throws {
        let (_, store, _, history, value) = journalCart()
        let held = CartDeleteHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }
        let task = Task { await value.refreshPendingSales() }
        await fulfillment(of: [held.entered], timeout: 2)
        try journalCycle(store, sale: "different-sale")
        held.resolve(history.response); await task.value
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        XCTAssertTrue(value.canDeletePendingSale(CartDeleteFixture.sale()))
    }
    func testJournalCartOtherOrganizationDoesNotInvalidateConfirmation() async throws {
        let (_, store, _, _, value) = journalCart()
        let selection = try await select(value)
        try journalCycle(store, organization: "another-org", complete: false)
        XCTAssertTrue(value.canConfirmPendingSaleDeletion(selection))
    }
    func testJournalCartOtherServerNamespaceDoesNotBlockSameSaleIdentifier() async throws {
        let (directory, _, _, _, value) = journalCart()
        let other = SaleCommandOutcomeStore(directory: directory, namespace: "other-server")
        try journalCycle(other, complete: false)
        await value.refreshPendingSales()
        XCTAssertTrue(value.canDeletePendingSale(CartDeleteFixture.sale()))
    }
    func testJournalCartOtherStoreInstanceInvalidatesPendingConfirmation() async throws {
        let (directory, _, sales, _, value) = journalCart()
        let selection = try await select(value)
        try journalCycle(SaleCommandOutcomeStore(directory: directory, namespace: "server-test"))
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result); XCTAssertEqual(sales.cancelCalls, 0)
        XCTAssertFalse(value.canConfirmPendingSaleDeletion(selection))
    }
    func testJournalCartOtherStoreCycleDuringListCannotPublish() async throws {
        let (directory, _, _, history, value) = journalCart()
        let held = CartDeleteHeld<BusinessSalesHistoryResponse>()
        history.handler = { try await held.value() }
        let task = Task { await value.refreshPendingSales() }
        await fulfillment(of: [held.entered], timeout: 2)
        try journalCycle(SaleCommandOutcomeStore(directory: directory, namespace: "server-test"))
        held.resolve(history.response); await task.value
        XCTAssertFalse(value.hasAuthorizedPendingSalesRead)
    }
    func testJournalCartDenialThenSuccessfulStatusReadKeepsPersistentClaim() async throws {
        let (_, store, sales, _, value) = journalCart()
        let selection = try await select(value)
        sales.cancelHandler = { throw APIError.server(statusCode: 403, code: nil, message: "RAW", requestId: nil) }
        let result = await value.deletePendingSale(selection)
        XCTAssertFalse(result)
        XCTAssertEqual(value.pendingSaleDeletionMessage, BusinessReadAccessState.restrictedMessage)
        sales.detailResponse = BusinessSaleDetailResponse(sale: CartDeleteFixture.sale(status: "canceled"))
        await value.checkPendingSaleDeletion()
        XCTAssertTrue(value.hasUnresolvedPendingSaleDeletion)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertNotEqual(value.pendingSaleDeletionMessage, BusinessReadAccessState.restrictedMessage)
        XCTAssertEqual(sales.cancelCalls, 1)
    }
    func testJournalCartSnapshotBoundaryFreezesExistingAndAbsentScopes() throws {
        let (_, store, _, _, _) = journalCart()
        try journalCycle(store)
        let boundary = try store.readBoundary()
        let before = try store.snapshot(organizationId: "org_test", saleId: "sale_test", boundary: boundary)
        let empty = try store.snapshot(organizationId: "org_test", saleId: "new-sale", boundary: boundary)
        try journalCycle(store); try journalCycle(store, sale: "new-sale")
        XCTAssertEqual(try store.snapshot(organizationId: "org_test", saleId: "sale_test", boundary: boundary), before)
        XCTAssertEqual(try store.snapshot(organizationId: "org_test", saleId: "new-sale", boundary: boundary), empty)
        XCTAssertNotEqual(try store.snapshot(organizationId: "org_test", saleId: "sale_test"), before)
        XCTAssertNotEqual(try store.snapshot(organizationId: "org_test", saleId: "new-sale"), empty)
    }
    func testJournalCartCorruptUnrelatedScopeDoesNotBlockReturnedSale() async throws {
        let (directory, store, _, _, value) = journalCart()
        try journalCycle(store, sale: "unrelated")
        try Data("corrupt-unrelated".utf8).write(to: journalFile(directory))
        await value.refreshPendingSales()
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead)
        XCTAssertTrue(value.canDeletePendingSale(CartDeleteFixture.sale()))
    }
    func testJournalCartEditingSaleIsExcludedEvenBeforeEditingGetCompletes() async {
        let (_, _, sales, history, _) = journalCart()
        let value = SaleCartViewModel(organizationId: "org_test", branchId: "branch_test", activityId: "activity_test",
            revisions: CartDeleteFixture.revisions, effectivePermissions: ["business.full_access", "*"],
            catalogRepository: CartDeleteCatalog(), salesRepository: sales, salesHistoryRepository: history,
            editingSale: CartDeleteFixture.sale())
        bind(value)
        await value.refreshPendingSales()
        XCTAssertTrue(value.hasAuthorizedPendingSalesRead); XCTAssertNil(value.createdSale)
        XCTAssertNil(value.makePendingSaleDeletionSelection(for: CartDeleteFixture.sale()))
        XCTAssertEqual(sales.cancelCalls, 0)
    }
}

@MainActor
private final class CartDeleteGate { var context = true; var surface = true }

@MainActor
private enum CartDeleteFixture {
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
private final class CartDeleteHistory: SalesHistoryRepository {
    var response = BusinessSalesHistoryResponse(sales: [CartDeleteFixture.sale()])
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
private final class CartDeleteContext: BusinessContextRepository {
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
private final class CartDeleteHeld<Value> {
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

private class CartDeleteCatalog: CatalogRepository, @unchecked Sendable {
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
private final class CartDeleteRepository: SalesRepository, @unchecked Sendable {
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
    var cancelResponse = CancelSaleResponse(sale: CartDeleteFixture.sale(status: "canceled"))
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
        self.detailResponse = BusinessSaleDetailResponse(sale: CartDeleteFixture.sale())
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
