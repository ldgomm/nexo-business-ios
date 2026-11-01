import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSaleCartCashReadLifetimeTests: XCTestCase {
    private let denied = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let offline = APIError.transport("Offline")

    private func makeOwner(_ repo: CartCashRepository, permissions: Set<String> = ["*"],
        context: @escaping () -> Bool = { true }, surface: @escaping () -> Bool = { true },
        onDenied: @escaping (APIError) -> Void = { _ in }) -> SaleCartCashReadLifetime {
        SaleCartCashReadLifetime(model: CashDashboardViewModel(
            organizationId: "org_test", branchId: "branch_test", permissions: permissions,
            cashRepository: repo, ownsReadLifetime: true, isContextCurrent: context,
            isSurfaceActive: surface, onAccessDenied: onDenied))
    }

    private func cart(_ sales: CartCashSales = CartCashSales(), organization: String = "org_test",
        branch: String = "branch_test", seed: String? = nil) -> SaleCartViewModel {
        SaleCartViewModel(organizationId: organization, branchId: branch, activityId: "activity_test",
            revisions: BusinessRevisions(catalogRevision: "catalog_test", taxConfigurationRevision: "tax_test"),
            effectivePermissions: ["*"], cashSessionId: seed, catalogRepository: CartCashCatalog(),
            salesRepository: sales)
    }

    private func selection(_ owner: SaleCartCashReadLifetime) -> String? {
        owner.sessionId(organizationId: "org_test", branchId: "branch_test")
    }

    private func addItem(_ value: SaleCartViewModel) {
        value.addToCart(BusinessCatalogItem(id: "item_test", name: "Servicio", type: "service",
            status: "active", price: MoneyAmount(amount: "24.00")))
        value.cancelScheduledPreview()
    }

    func testNativeInitializerDiscardsSeedAndRequiresItsOwnRead() async {
        let repo = CartCashRepository()
        let model = CashDashboardViewModel(organizationId: "org_test", branchId: "branch_test",
            permissions: ["*"], initialSession: CartCashFixture.session(id: "old_cash"),
            cashRepository: repo, ownsReadLifetime: true)
        XCTAssertNil(model.currentSession)
        XCTAssertFalse(model.hasAuthorizedRead)
        let owner = SaleCartCashReadLifetime(model: model)
        XCTAssertNil(selection(owner))
        await owner.appear(sceneIsActive: true)
        XCTAssertEqual(selection(owner), "cash_test")
        XCTAssertEqual(repo.readCalls, 1)
    }

    func testBindingDiscardsLegacySelectionAndRejectsLaterManualAssignment() async {
        let owner = makeOwner(CartCashRepository())
        let value = cart(seed: "seed_cash")
        value.bindCashRead(owner)
        value.cashSessionId = "injected_cash"
        XCTAssertNil(value.cashSessionId)
        await owner.appear(sceneIsActive: true)
        value.cashSessionId = "other_cash"
        XCTAssertEqual(value.cashSessionId, "cash_test")
        owner.disappear()
        value.cashSessionId = "seed_cash"
        XCTAssertNil(value.cashSessionId)
    }

    func testLegacyCartSelectionRemainsCompatibleBeforeNativeBinding() {
        let value = cart(seed: "legacy_cash")
        XCTAssertEqual(value.cashSessionId, "legacy_cash")
        value.cashSessionId = "legacy_update"
        XCTAssertEqual(value.cashSessionId, "legacy_update")
    }

    func testLegacyCashModelCannotAuthorizeInlineSelectionOrDashboard() async {
        let model = CashDashboardViewModel(organizationId: "org_test", branchId: "branch_test",
            permissions: ["*"], initialSession: CartCashFixture.session(), cashRepository: CartCashRepository())
        let owner = SaleCartCashReadLifetime(model: model)
        await owner.appear(sceneIsActive: true)
        owner.beginDashboard()
        XCTAssertNil(selection(owner))
        XCTAssertNil(owner.dashboardId)
        XCTAssertTrue(model.isOpen)
    }

    func testCartSelectionRequiresExactOrganizationAndBranch() async {
        let owner = makeOwner(CartCashRepository())
        await owner.appear(sceneIsActive: true)
        for value in [cart(organization: "other_org"), cart(branch: "other_branch")] {
            value.bindCashRead(owner)
            XCTAssertNil(value.cashSessionId)
        }
        let value = cart(); value.bindCashRead(owner)
        XCTAssertEqual(value.cashSessionId, "cash_test")
    }

    func testSuccessfulEmptyReadIsKnownButNotAnOpenSelection() async {
        let repo = CartCashRepository(); repo.session = nil
        let owner = makeOwner(repo)
        await owner.appear(sceneIsActive: true)
        XCTAssertTrue(owner.model.hasAuthorizedRead)
        XCTAssertEqual(owner.model.state, .loaded(nil))
        XCTAssertNil(selection(owner))
        XCTAssertTrue(owner.model.canOpen)
    }

    func testSuccessfulClosedReadDoesNotSelectClosedSession() async {
        let repo = CartCashRepository(); repo.session = CartCashFixture.session(status: "closed")
        let owner = makeOwner(repo)
        await owner.appear(sceneIsActive: true)
        XCTAssertTrue(owner.model.hasAuthorizedRead)
        XCTAssertEqual(owner.model.currentSession?.status, "closed")
        XCTAssertNil(selection(owner))
    }

    func testFailedReadDoesNotClaimClosedCashOrEnableOpening() async {
        let repo = CartCashRepository(); repo.readFailure = offline
        let owner = makeOwner(repo)
        await owner.appear(sceneIsActive: true)
        XCTAssertFalse(owner.model.hasAuthorizedRead)
        XCTAssertNotEqual(owner.model.state, .loaded(nil))
        XCTAssertFalse(owner.model.canOpen)
        XCTAssertNil(selection(owner))
        await owner.openCash()
        XCTAssertEqual(repo.openCalls, 0)
    }

    func testDenialAfterReadImmediatelyRemovesCartSelection() async {
        let repo = CartCashRepository(); let owner = makeOwner(repo)
        let value = cart(); value.bindCashRead(owner)
        await owner.appear(sceneIsActive: true)
        XCTAssertEqual(value.cashSessionId, "cash_test")
        repo.readFailure = denied
        await owner.refresh()
        XCTAssertTrue(owner.model.isAccessDenied)
        XCTAssertNil(value.cashSessionId)
        owner.beginDashboard()
        XCTAssertNil(owner.dashboardId)
    }

    func testOpenOnlyPermissionDoesNotClaimAReadOrPublishAnOpenSelection() async {
        let repo = CartCashRepository()
        repo.openHandler = { CashSessionResponse(session: CartCashFixture.session(opening: "0.00")) }
        let owner = makeOwner(repo, permissions: ["cash.session.open"])
        await owner.appear(sceneIsActive: true)
        XCTAssertFalse(owner.model.hasAuthorizedRead)
        XCTAssertEqual(repo.readCalls, 0)
        XCTAssertTrue(owner.model.canOpen)
        await owner.openCash()
        XCTAssertEqual(repo.openCalls, 1)
        XCTAssertNil(selection(owner))
        XCTAssertFalse(owner.model.hasAuthorizedRead)
    }

    func testMalformedAndForeignResponsesCannotBecomeCartSelections() async {
        for session in [CartCashFixture.session(id: " "), CartCashFixture.session(branch: "other"),
            CartCashFixture.session(status: "unknown"), CartCashFixture.session(expected: "NaN")] {
            let repo = CartCashRepository(); repo.session = session
            let owner = makeOwner(repo)
            await owner.appear(sceneIsActive: true)
            XCTAssertNil(selection(owner))
            XCTAssertFalse(owner.model.hasAuthorizedRead)
        }
    }

    func testRefreshWithdrawsSelectionWhileReplacementReadIsPending() async {
        let repo = CartCashRepository(); let owner = makeOwner(repo)
        let value = cart(); value.bindCashRead(owner)
        await owner.appear(sceneIsActive: true)
        let held = CartCashHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }
        let task = Task { await owner.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertNil(value.cashSessionId)
        held.resolve(CashCurrentSessionResponse(session: CartCashFixture.session(id: "fresh_cash")))
        await task.value
        XCTAssertEqual(value.cashSessionId, "fresh_cash")
    }

    func testLateSupersededReadCannotReplaceNewSelection() async {
        let repo = CartCashRepository(); let held = CartCashHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }; let owner = makeOwner(repo)
        let task = Task { await owner.appear(sceneIsActive: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        repo.readHandler = nil; repo.session = CartCashFixture.session(id: "fresh_cash")
        await owner.refresh()
        held.resolve(CashCurrentSessionResponse(session: CartCashFixture.session(id: "stale_cash")))
        await task.value
        XCTAssertEqual(selection(owner), "fresh_cash")
    }

    func testLateSupersededDenialCannotClearNewSelectionOrNotifyParent() async {
        let repo = CartCashRepository(); let held = CartCashHeld<CashCurrentSessionResponse>()
        var callbacks = 0
        repo.readHandler = { try await held.value() }
        let owner = makeOwner(repo, onDenied: { _ in callbacks += 1 })
        let task = Task { await owner.appear(sceneIsActive: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        repo.readHandler = nil
        await owner.refresh()
        held.fail(denied); await task.value
        XCTAssertEqual(selection(owner), "cash_test")
        XCTAssertEqual(callbacks, 0)
    }

    func testDisappearanceRetiresPendingReadAndLateSuccess() async {
        let repo = CartCashRepository(); let held = CartCashHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }; let owner = makeOwner(repo)
        let task = Task { await owner.appear(sceneIsActive: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        owner.disappear()
        held.resolve(CashCurrentSessionResponse(session: CartCashFixture.session()))
        await task.value
        XCTAssertNil(selection(owner))
        XCTAssertNil(owner.model.currentSession)
    }

    func testBackgroundRetiresPendingReadAndRequiresFreshForegroundRead() async {
        let repo = CartCashRepository(); let held = CartCashHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }; let owner = makeOwner(repo)
        let task = Task { await owner.appear(sceneIsActive: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        owner.setSceneActive(false)
        held.resolve(CashCurrentSessionResponse(session: CartCashFixture.session(id: "old_cash")))
        await task.value
        XCTAssertNil(selection(owner))
        repo.readHandler = nil
        owner.setSceneActive(true)
        XCTAssertNil(selection(owner))
        await owner.resumeVisible()
        XCTAssertEqual(selection(owner), "cash_test")
        XCTAssertEqual(repo.readCalls, 2)
    }

    func testInactiveInitialSceneDoesNotQueryCash() async {
        let repo = CartCashRepository(); let owner = makeOwner(repo)
        await owner.appear(sceneIsActive: false)
        await owner.openCash(); owner.beginDashboard()
        XCTAssertEqual(repo.readCalls + repo.openCalls, 0)
        XCTAssertNil(owner.dashboardId)
        XCTAssertNil(selection(owner))
    }

    func testParentContextChangeHidesSelectionBeforeLifecycleCallback() async {
        var current = true
        let owner = makeOwner(CartCashRepository(), context: { current })
        let value = cart(); value.bindCashRead(owner)
        await owner.appear(sceneIsActive: true)
        current = false
        XCTAssertNil(value.cashSessionId)
        XCTAssertNil(owner.model.currentSession)
        owner.invalidateContext(); current = true
        await owner.resumeVisible()
        XCTAssertNil(value.cashSessionId)
    }

    func testSurfaceChangeHidesSelectionImmediatelyAndReentryReadsAgain() async {
        var active = true
        let repo = CartCashRepository(); let owner = makeOwner(repo, surface: { active })
        await owner.appear(sceneIsActive: true)
        active = false
        XCTAssertNil(selection(owner))
        owner.retireSurface(); active = true
        XCTAssertNil(selection(owner))
        await owner.resumeVisible()
        XCTAssertEqual(selection(owner), "cash_test")
        XCTAssertEqual(repo.readCalls, 2)
    }

    func testCancelledInitialReadCannotPublishAndResumeCanRecover() async {
        let repo = CartCashRepository(); let held = CartCashHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }; let owner = makeOwner(repo)
        let task = Task { await owner.appear(sceneIsActive: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel()
        held.resolve(CashCurrentSessionResponse(session: CartCashFixture.session()))
        await task.value
        XCTAssertNil(selection(owner))
        repo.readHandler = nil
        await owner.resumeVisible()
        XCTAssertEqual(selection(owner), "cash_test")
    }

    func testAlreadyCancelledTaskCannotReadOpenOrNavigate() async {
        let repo = CartCashRepository(); let owner = makeOwner(repo)
        let task = Task {
            await owner.appear(sceneIsActive: true)
            await owner.openCash(); owner.beginDashboard()
        }
        task.cancel(); await task.value
        XCTAssertEqual(repo.readCalls + repo.openCalls, 0)
        XCTAssertNil(owner.dashboardId)
    }

    func testReplacingOwnerPreventsOldLifetimeFromChangingCartSelection() async {
        let repo = CartCashRepository(); let held = CartCashHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }; let old = makeOwner(repo)
        let value = cart(); value.bindCashRead(old)
        let task = Task { await old.appear(sceneIsActive: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        let newRepo = CartCashRepository(); newRepo.session = CartCashFixture.session(id: "fresh_cash")
        let fresh = makeOwner(newRepo); value.bindCashRead(fresh)
        await fresh.appear(sceneIsActive: true)
        held.resolve(CashCurrentSessionResponse(session: CartCashFixture.session(id: "old_cash")))
        await task.value; old.disappear()
        XCTAssertEqual(value.cashSessionId, "fresh_cash")
    }

    func testQuickSaleUsesVerifiedOpenSessionAtSubmission() async {
        let sales = CartCashSales(); let value = cart(sales)
        let owner = makeOwner(CartCashRepository()); value.bindCashRead(owner)
        await owner.appear(sceneIsActive: true)
        addItem(value)
        await value.createQuickSale()
        XCTAssertNotNil(sales.lastQuickSaleRequest)
        XCTAssertEqual(sales.lastQuickSaleRequest?.cashSessionId, "cash_test")
        XCTAssertNotNil(sales.lastIdempotencyKey)
    }

    func testQuickSaleDoesNotReuseCashRetiredWhilePreviewWasAwaiting() async {
        let sales = CartCashSales(); let value = cart(sales)
        let owner = makeOwner(CartCashRepository()); value.bindCashRead(owner)
        await owner.appear(sceneIsActive: true)
        addItem(value)
        let held = CartCashHeld<SalesPreviewResponse>()
        sales.previewHandler = { try await held.value() }
        let task = Task { await value.createQuickSale() }
        await fulfillment(of: [held.entered], timeout: 2)
        owner.disappear()
        held.resolve(PreviewData.previewResponse); await task.value
        XCTAssertNotNil(sales.lastQuickSaleRequest)
        XCTAssertNil(sales.lastQuickSaleRequest?.cashSessionId)
    }

    func testQuickSaleReadsReplacementOwnerAfterAwaitingPreview() async {
        let sales = CartCashSales(); let value = cart(sales)
        let old = makeOwner(CartCashRepository()); value.bindCashRead(old)
        await old.appear(sceneIsActive: true); addItem(value)
        let held = CartCashHeld<SalesPreviewResponse>()
        sales.previewHandler = { try await held.value() }
        let task = Task { await value.createQuickSale() }
        await fulfillment(of: [held.entered], timeout: 2)
        let repo = CartCashRepository(); repo.session = CartCashFixture.session(id: "replacement")
        let fresh = makeOwner(repo); value.bindCashRead(fresh)
        await fresh.appear(sceneIsActive: true)
        held.resolve(PreviewData.previewResponse); await task.value
        XCTAssertEqual(sales.lastQuickSaleRequest?.cashSessionId, "replacement")
    }

    func testDashboardCannotStartBeforeOwnRead() {
        let owner = makeOwner(CartCashRepository())
        owner.beginDashboard()
        XCTAssertNil(owner.dashboardId)
    }

    func testDashboardKeepsParentAuthorityButWithdrawsSaleSelection() async throws {
        let owner = makeOwner(CartCashRepository())
        await owner.appear(sceneIsActive: true)
        owner.beginDashboard()
        let id = try XCTUnwrap(owner.dashboardId)
        XCTAssertNil(selection(owner))
        owner.disappear()
        XCTAssertTrue(owner.canPresentDashboard(id))
        let repo = CartCashRepository()
        let child = CashDashboardViewModel(organizationId: "org_test", branchId: "branch_test", permissions: ["*"],
            cashRepository: repo, isContextCurrent: { owner.canPresentDashboard(id) }).makeNativeCashModel()
        XCTAssertNil(child.currentSession)
        await child.resume()
        XCTAssertTrue(child.hasAuthorizedRead)
        XCTAssertEqual(repo.readCalls, 1)
        owner.finishDashboard(id)
        XCTAssertFalse(child.contextIsCurrent)
        XCTAssertNil(child.currentSession)
    }

    func testDashboardReturnRequiresNewReadBeforeReselectingCash() async throws {
        let repo = CartCashRepository(); let owner = makeOwner(repo)
        await owner.appear(sceneIsActive: true)
        owner.beginDashboard(); let id = try XCTUnwrap(owner.dashboardId)
        owner.disappear(); owner.finishDashboard(id)
        XCTAssertFalse(owner.model.hasAuthorizedRead)
        let held = CartCashHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }
        let task = Task { await owner.appear(sceneIsActive: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertNil(selection(owner))
        held.resolve(CashCurrentSessionResponse(session: nil)); await task.value
        XCTAssertTrue(owner.model.hasAuthorizedRead)
        XCTAssertNil(selection(owner))
        XCTAssertEqual(repo.readCalls, 2)
    }

    func testObsoleteDashboardReturnCannotRetireNewRoute() async throws {
        let owner = makeOwner(CartCashRepository())
        await owner.appear(sceneIsActive: true)
        owner.beginDashboard(); let old = try XCTUnwrap(owner.dashboardId)
        owner.finishDashboard(old); await owner.resumeVisible()
        owner.beginDashboard(); let fresh = try XCTUnwrap(owner.dashboardId)
        owner.finishDashboard(old)
        XCTAssertNotEqual(old, fresh)
        XCTAssertTrue(owner.canPresentDashboard(fresh))
        XCTAssertFalse(owner.canPresentDashboard(old))
    }

    func testBackgroundInvalidatesDashboardAndDoesNotReviveOldRoute() async throws {
        let owner = makeOwner(CartCashRepository())
        await owner.appear(sceneIsActive: true)
        owner.beginDashboard(); let id = try XCTUnwrap(owner.dashboardId)
        owner.disappear(); owner.setSceneActive(false); owner.setSceneActive(true)
        XCTAssertNil(owner.dashboardId)
        XCTAssertFalse(owner.canPresentDashboard(id))
        XCTAssertNil(selection(owner))
    }

    func testParentContextLossImmediatelyInvalidatesDashboard() async throws {
        var current = true
        let owner = makeOwner(CartCashRepository(), context: { current })
        await owner.appear(sceneIsActive: true)
        owner.beginDashboard(); let id = try XCTUnwrap(owner.dashboardId)
        owner.disappear(); current = false
        XCTAssertFalse(owner.canPresentDashboard(id))
        owner.invalidateContext(); current = true
        XCTAssertFalse(owner.canPresentDashboard(id))
    }

    func testCardCannotQueryOrOpenWhileItsDashboardIsPresented() async {
        let repo = CartCashRepository(); repo.session = nil
        let owner = makeOwner(repo)
        await owner.appear(sceneIsActive: true); owner.beginDashboard()
        XCTAssertNotNil(owner.dashboardId)
        await owner.refresh(); await owner.openCash(); await owner.resumeVisible()
        XCTAssertEqual(repo.readCalls, 1)
        XCTAssertEqual(repo.openCalls, 0)
    }

    func testQuickOpeningUsesZeroAmountExistingEndpointAndVerifiedResponse() async {
        let repo = CartCashRepository(); repo.session = nil
        repo.openHandler = { CashSessionResponse(session: CartCashFixture.session(opening: "0.00")) }
        let owner = makeOwner(repo)
        await owner.appear(sceneIsActive: true); await owner.openCash()
        XCTAssertEqual(repo.openCalls, 1)
        XCTAssertEqual(repo.lastOpenRequest?.openingAmount, "0.00")
        XCTAssertNotNil(repo.lastOpenKey)
        XCTAssertEqual(selection(owner), "cash_test")
    }

    func testPendingOpeningBlocksDuplicateOpenReadAndDashboard() async {
        let repo = CartCashRepository(); repo.session = nil
        let held = CartCashHeld<CashSessionResponse>(); repo.openHandler = { try await held.value() }
        let owner = makeOwner(repo); await owner.appear(sceneIsActive: true)
        let task = Task { await owner.openCash() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertNil(selection(owner))
        await owner.openCash(); await owner.refresh(); owner.beginDashboard()
        XCTAssertEqual(repo.openCalls, 1)
        XCTAssertEqual(repo.readCalls, 1)
        XCTAssertNil(owner.dashboardId)
        XCTAssertTrue(owner.model.hasPendingOperation)
        held.resolve(CashSessionResponse(session: CartCashFixture.session(opening: "0.00")))
        await task.value
        XCTAssertFalse(owner.model.hasPendingOperation)
        // Refresh retired the pending command's publication, but not its physical lock.
        XCTAssertNil(selection(owner))
    }

    func testLateOpeningAfterDisappearanceCannotRepopulateOrReleaseLockEarly() async {
        let repo = CartCashRepository(); repo.session = nil
        let held = CartCashHeld<CashSessionResponse>(); repo.openHandler = { try await held.value() }
        let owner = makeOwner(repo); await owner.appear(sceneIsActive: true)
        let task = Task { await owner.openCash() }
        await fulfillment(of: [held.entered], timeout: 2)
        owner.disappear(); await owner.appear(sceneIsActive: true); await owner.openCash()
        XCTAssertTrue(owner.model.hasPendingOperation)
        XCTAssertEqual(repo.openCalls, 1)
        held.resolve(CashSessionResponse(session: CartCashFixture.session(opening: "0.00")))
        await task.value
        XCTAssertNil(selection(owner))
        XCTAssertFalse(owner.model.hasPendingOperation)
        repo.session = CartCashFixture.session(id: "fresh_cash")
        await owner.resumeVisible()
        XCTAssertEqual(selection(owner), "fresh_cash")
    }

    func testCancelledOpeningKeepsPhysicalLockUntilRepositoryReturns() async {
        let repo = CartCashRepository(); repo.session = nil
        let held = CartCashHeld<CashSessionResponse>(); repo.openHandler = { try await held.value() }
        let owner = makeOwner(repo); await owner.appear(sceneIsActive: true)
        let task = Task { await owner.openCash() }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); await owner.openCash()
        XCTAssertTrue(owner.model.hasPendingOperation)
        XCTAssertEqual(repo.openCalls, 1)
        held.resolve(CashSessionResponse(session: CartCashFixture.session(opening: "0.00")))
        await task.value
        XCTAssertNil(selection(owner))
        XCTAssertFalse(owner.model.hasPendingOperation)
    }

    func testOpeningDenialRequiresFreshReadBeforeRecovery() async {
        let repo = CartCashRepository(); repo.session = nil; repo.openFailure = denied
        let owner = makeOwner(repo); await owner.appear(sceneIsActive: true)
        await owner.openCash()
        XCTAssertTrue(owner.model.isAccessDenied)
        XCTAssertNil(selection(owner))
        await owner.openCash()
        XCTAssertEqual(repo.openCalls, 1)
        repo.session = CartCashFixture.session()
        await owner.refresh()
        XCTAssertFalse(owner.model.isAccessDenied)
        XCTAssertEqual(selection(owner), "cash_test")
    }

    func testForeignOpeningResponseCannotBeSelectedForSale() async {
        let repo = CartCashRepository(); repo.session = nil
        repo.openHandler = { CashSessionResponse(session: CartCashFixture.session(branch: "other", opening: "0.00")) }
        let owner = makeOwner(repo); await owner.appear(sceneIsActive: true)
        await owner.openCash()
        XCTAssertFalse(owner.model.hasAuthorizedRead)
        XCTAssertNil(selection(owner))
        XCTAssertNotNil(owner.model.errorMessage)
    }

    func testReadOnlyPermissionAllowsSelectionButCannotOpenCash() async {
        let repo = CartCashRepository(); let owner = makeOwner(repo, permissions: ["cash.session.view_current"])
        await owner.appear(sceneIsActive: true)
        XCTAssertEqual(selection(owner), "cash_test")
        await owner.openCash()
        XCTAssertEqual(repo.openCalls, 0)
    }

    func testDashboardGenerationDoesNotSurviveRetiredParentRead() async throws {
        let owner = makeOwner(CartCashRepository())
        await owner.appear(sceneIsActive: true)
        owner.beginDashboard(); let id = try XCTUnwrap(owner.dashboardId)
        owner.model.suspend(); await owner.model.resume()
        XCTAssertFalse(owner.canPresentDashboard(id))
        XCTAssertNil(selection(owner))
    }
}

private enum CartCashFixture {
    static func session(id: String = "cash_test", branch: String = "branch_test", status: String = "open",
        opening: String = "20.00", expected: String = "20.00", counted: String? = nil, currency: String = "USD") -> CashSession {
        CashSession(id: id, branchId: branch, status: status, openedAt: nil, closedAt: nil,
            openingAmount: MoneyAmount(amount: opening, currency: currency),
            countedAmount: counted.map { MoneyAmount(amount: $0, currency: currency) },
            expectedAmount: MoneyAmount(amount: expected, currency: currency))
    }
    static func movement(id: String = "movement_test", session: String = "cash_test", type: CashMovementType = .inflow,
        amount: String = "2.00", currency: String = "USD") -> CashMovement {
        CashMovement(id: id, cashSessionId: session, type: type, amount: MoneyAmount(amount: amount, currency: currency),
            note: "Ajuste contado", status: "registered", createdAt: nil)
    }
}

@MainActor
private final class CartCashHeld<Value> {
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
private final class CartCashRepository: CashRepository {
    var session: CashSession? = CartCashFixture.session()
    var readFailure: APIError?
    var openFailure: APIError?
    var movementFailure: APIError?
    var closeFailure: APIError?
    var readCalls = 0
    var openCalls = 0
    var movementCalls = 0
    var closeCalls = 0
    var lastReadOrganization: String?
    var lastReadBranch: String?
    var lastMovementKey: IdempotencyKey?
    var lastMovementRequest: RegisterCashMovementRequest?
    var lastMovementSession: String?
    var lastCloseKey: IdempotencyKey?
    var lastCloseRequest: CloseCashSessionRequest?
    var lastCloseSession: String?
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
        lastReadOrganization = organizationId
        lastReadBranch = branchId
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
        return CashSessionResponse(session: CartCashFixture.session())
    }

    func registerMovement(
        organizationId: String,
        cashSessionId: String,
        idempotencyKey: IdempotencyKey,
        request: RegisterCashMovementRequest
    ) async throws -> CashMovementResponse {
        movementCalls += 1
        lastMovementKey = idempotencyKey
        lastMovementRequest = request
        lastMovementSession = cashSessionId
        if let movementHandler { return try await movementHandler() }
        if let movementFailure { throw movementFailure }
        return CashMovementResponse(movement: CartCashFixture.movement(), session: CartCashFixture.session())
    }

    func close(
        organizationId: String,
        cashSessionId: String,
        idempotencyKey: IdempotencyKey,
        request: CloseCashSessionRequest
    ) async throws -> CashSessionResponse {
        closeCalls += 1
        lastCloseKey = idempotencyKey
        lastCloseRequest = request
        lastCloseSession = cashSessionId
        if let closeHandler { return try await closeHandler() }
        if let closeFailure { throw closeFailure }
        return CashSessionResponse(session: CartCashFixture.session(status: "closed"))
    }

}


private class CartCashCatalog: CatalogRepository, @unchecked Sendable {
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

private class CartCashSales: SalesRepository, @unchecked Sendable {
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
    
    var previewHandler: (@MainActor () async throws -> SalesPreviewResponse)?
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
        if let previewHandler { return try await previewHandler() }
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
