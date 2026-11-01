import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSaleCartCatalogReadLifetimeTests: XCTestCase {
    private let denied = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let revisions = BusinessRevisions(catalogRevision: "catalog_test", taxConfigurationRevision: "tax_test")

    private func make(_ repo: CartCatalogRepository, permissions: Set<String> = ["business.full_access", "catalog.local.copy_from_master"],
        gate: CartCatalogGate? = nil, native: Bool = true,
        org: String = "org_test", branch: String = "branch_test", activity: String = "activity_test") -> SaleCartViewModel {
        let model = SaleCartViewModel(organizationId: org, branchId: branch, activityId: activity,
            revisions: revisions, effectivePermissions: permissions, catalogRepository: repo,
            salesRepository: CartCatalogSalesRepository())
        if native { bind(model, gate: gate) }
        model.searchQuery = "producto"
        return model
    }

    private func bind(_ model: SaleCartViewModel, gate: CartCatalogGate? = nil) {
        let activeGate = gate ?? CartCatalogGate()
        model.activateCatalogRead(isContextCurrent: { activeGate.context }, isSurfaceActive: { activeGate.surface })
        model.catalogAppeared(sceneIsActive: true)
    }

    private func suggestions(_ repo: CartCatalogRepository) -> SaleCartViewModel {
        repo.items = []; repo.templates = [CartCatalogFixture.template()]
        return make(repo)
    }

    func testFreshSearchUsesExactContextQueryRevisionAndLimit() async {
        let repo = CartCatalogRepository(); let model = make(repo)
        model.searchQuery = "  producto  "
        await model.searchCatalog()
        XCTAssertEqual(repo.lastScope, ["org_test", "branch_test", "activity_test", "catalog_test", "producto"])
        XCTAssertEqual(repo.lastLimit, 25); XCTAssertEqual(repo.suggestionCalls, 0)
        XCTAssertEqual(model.searchResults, repo.items); XCTAssertTrue(model.hasAuthorizedCatalogRead)
    }

    func testNativeActivationDiscardsLegacySearchSeed() async {
        let repo = CartCatalogRepository(); let model = make(repo, native: false)
        await model.searchCatalog(); XCTAssertFalse(model.searchResults.isEmpty)
        bind(model)
        XCTAssertTrue(model.searchResults.isEmpty); XCTAssertFalse(model.hasAuthorizedCatalogRead)
        XCTAssertFalse(model.canAddCatalogItem(repo.items[0]))
    }

    func testLegacyFlightCannotPublishAfterNativeActivation() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<CatalogSearchResponse>()
        repo.readHandler = { try await held.value() }; let model = make(repo, native: false)
        let task = Task { await model.searchCatalog() }; await fulfillment(of: [held.entered], timeout: 2)
        bind(model); repo.readHandler = nil; model.searchQuery = "actual"
        await model.searchCatalog()
        held.resolve(CatalogSearchResponse(items: [])); await task.value
        XCTAssertEqual(model.searchResults, repo.items); XCTAssertEqual(repo.suggestionCalls, 0)
    }

    func testMissingReadPermissionMakesNoRequest() async {
        let repo = CartCatalogRepository(); let model = make(repo, permissions: ["catalog.local.copy_from_master"])
        await model.searchCatalog()
        XCTAssertEqual(repo.readCalls, 0); XCTAssertFalse(model.canSearchCatalog)
    }

    func testWildcardDoesNotInventServerReadPermission() async {
        let repo = CartCatalogRepository(); let model = make(repo, permissions: ["*"])
        await model.searchCatalog(); XCTAssertEqual(repo.readCalls, 0)
    }

    func testBlankOrganizationBranchOrActivityMakesNoRequest() async {
        for scope in [[" ", "branch", "activity"], ["org", " ", "activity"], ["org", "branch", " "]] {
            let repo = CartCatalogRepository(); let model = make(repo, org: scope[0], branch: scope[1], activity: scope[2])
            await model.searchCatalog(); XCTAssertEqual(repo.readCalls, 0)
        }
    }

    func testBlankQueryMakesNoRequestAndRetiresResults() async {
        let repo = CartCatalogRepository(); let model = make(repo)
        await model.searchCatalog(); model.searchQuery = "   "; await model.searchCatalog()
        XCTAssertEqual(repo.readCalls, 1); XCTAssertTrue(model.searchResults.isEmpty)
    }

    func testQueryEditImmediatelyRetiresSelectableProduct() async {
        let repo = CartCatalogRepository(); let model = make(repo)
        await model.searchCatalog(); let item = repo.items[0]; model.searchQuery = "otra"
        model.addToCart(item)
        XCTAssertTrue(model.searchResults.isEmpty); XCTAssertTrue(model.cartItems.isEmpty)
    }

    func testClearSearchPreventsHeldSuccessAndSuggestionFallback() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<CatalogSearchResponse>()
        repo.readHandler = { try await held.value() }; let model = make(repo)
        let task = Task { await model.searchCatalog() }; await fulfillment(of: [held.entered], timeout: 2)
        model.clearSearch(); held.resolve(CatalogSearchResponse(items: [])); await task.value
        XCTAssertTrue(model.searchResults.isEmpty); XCTAssertEqual(repo.suggestionCalls, 0)
        XCTAssertFalse(model.isSearching); XCTAssertNil(model.catalogReadMessage)
    }

    func testOldReadDeferCannotStopNewReadSpinner() async {
        let repo = CartCatalogRepository(); let first = CartCatalogHeld<CatalogSearchResponse>()
        let second = CartCatalogHeld<CatalogSearchResponse>()
        repo.readHandler = { try await first.value() }; let model = make(repo)
        let task1 = Task { await model.searchCatalog() }; await fulfillment(of: [first.entered], timeout: 2)
        model.searchQuery = "nueva"; repo.readHandler = { try await second.value() }
        let task2 = Task { await model.searchCatalog() }; await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(CatalogSearchResponse(items: [])); await task1.value
        XCTAssertTrue(model.isSearching)
        second.resolve(CatalogSearchResponse(items: repo.items)); await task2.value
        XCTAssertEqual(model.searchResults, repo.items); XCTAssertFalse(model.isSearching)
    }

    func testOldDenialCannotEraseFreshSearch() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<CatalogSearchResponse>()
        repo.readHandler = { try await held.value() }; let model = make(repo)
        let task = Task { await model.searchCatalog() }; await fulfillment(of: [held.entered], timeout: 2)
        model.searchQuery = "nueva"; repo.readHandler = nil; await model.searchCatalog()
        held.fail(denied); await task.value
        XCTAssertEqual(model.searchResults, repo.items); XCTAssertTrue(model.hasAuthorizedCatalogRead)
    }

    func testCurrentDenialRetiresProofAndBlocksHeldProduct() async {
        let repo = CartCatalogRepository(); let model = make(repo)
        await model.searchCatalog(); let item = repo.items[0]; repo.readFailure = denied
        await model.searchCatalog(); model.addToCart(item)
        XCTAssertFalse(model.hasAuthorizedCatalogRead); XCTAssertTrue(model.cartItems.isEmpty)
        XCTAssertEqual(model.catalogReadMessage, BusinessReadAccessState.restrictedMessage)
    }

    func testUnauthorizedAndMissingTokenDenySearch() async {
        for error in [APIError.missingAccessToken, APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)] {
            let repo = CartCatalogRepository(); repo.readFailure = error; let model = make(repo)
            await model.searchCatalog()
            XCTAssertEqual(model.catalogReadMessage, BusinessReadAccessState.restrictedMessage)
            XCTAssertEqual(repo.suggestionCalls, 0)
        }
    }

    func testClearAndResumeCannotLiftDenialButOwnReadCan() async {
        let repo = CartCatalogRepository(); repo.readFailure = denied; let model = make(repo)
        await model.searchCatalog(); model.clearSearch(); model.catalogDisappeared(); model.catalogAppeared(sceneIsActive: true)
        XCTAssertEqual(model.catalogReadMessage, BusinessReadAccessState.restrictedMessage)
        repo.readFailure = nil; model.searchQuery = "recuperar"; await model.searchCatalog()
        XCTAssertTrue(model.hasAuthorizedCatalogRead); XCTAssertNil(model.catalogReadMessage)
    }

    func testGenericFailureDoesNotMasqueradeAsEmptyCatalog() async {
        let repo = CartCatalogRepository(); repo.readFailure = APIError.transport("Offline"); let model = make(repo)
        await model.searchCatalog()
        XCTAssertFalse(model.hasAuthorizedCatalogRead); XCTAssertEqual(repo.suggestionCalls, 0)
        XCTAssertTrue(model.catalogReadMessage?.contains("No se pudo consultar") == true)
    }

    func testCancellationIgnoresRepositorySuccess() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<CatalogSearchResponse>()
        repo.readHandler = { try await held.value() }; let model = make(repo)
        let task = Task { await model.searchCatalog() }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(CatalogSearchResponse(items: repo.items)); await task.value
        XCTAssertTrue(model.searchResults.isEmpty); XCTAssertFalse(model.isSearching)
        XCTAssertFalse(model.hasAuthorizedCatalogRead)
    }

    func testCancellationIgnoresLateDenial() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<CatalogSearchResponse>()
        repo.readHandler = { try await held.value() }; let model = make(repo)
        let task = Task { await model.searchCatalog() }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.fail(denied); await task.value
        XCTAssertNil(model.catalogReadMessage); XCTAssertFalse(model.isSearching)
    }

    func testDisappearRequiresFreshReadOnReturn() async {
        let repo = CartCatalogRepository(); let model = make(repo)
        await model.searchCatalog(); model.catalogDisappeared(); model.catalogAppeared(sceneIsActive: true)
        XCTAssertTrue(model.searchResults.isEmpty); XCTAssertEqual(repo.readCalls, 1)
        await model.searchCatalog(); XCTAssertEqual(repo.readCalls, 2); XCTAssertTrue(model.hasAuthorizedCatalogRead)
    }

    func testSceneRetirementPreventsHeldReadAfterResume() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<CatalogSearchResponse>()
        repo.readHandler = { try await held.value() }; let model = make(repo)
        let task = Task { await model.searchCatalog() }; await fulfillment(of: [held.entered], timeout: 2)
        model.catalogSceneChanged(false); model.catalogSceneChanged(true)
        held.resolve(CatalogSearchResponse(items: repo.items)); await task.value
        XCTAssertFalse(model.hasAuthorizedCatalogRead); XCTAssertTrue(model.searchResults.isEmpty)
    }

    func testSceneActivationDoesNotReactivateDisappearedView() async {
        let repo = CartCatalogRepository(); let model = make(repo)
        model.catalogDisappeared(); model.catalogSceneChanged(false); model.catalogSceneChanged(true)
        await model.searchCatalog(); XCTAssertEqual(repo.readCalls, 0)
    }

    func testSurfaceCheckHidesResultsBeforeObserverRuns() async {
        let repo = CartCatalogRepository(); let gate = CartCatalogGate(); let model = make(repo, gate: gate)
        await model.searchCatalog(); gate.surface = false
        XCTAssertTrue(model.searchResults.isEmpty); XCTAssertFalse(model.canAddCatalogItem(repo.items[0]))
        model.catalogSurfaceChanged(); gate.surface = true; model.catalogSurfaceChanged()
        XCTAssertFalse(model.hasAuthorizedCatalogRead)
    }

    func testParentContextRevocationCannotBeReboundIntoOldModel() async {
        let repo = CartCatalogRepository(); let gate = CartCatalogGate(); let model = make(repo, gate: gate)
        await model.searchCatalog(); gate.context = false
        XCTAssertTrue(model.searchResults.isEmpty)
        model.invalidateCatalogContext(); gate.context = true; bind(model); await model.searchCatalog()
        XCTAssertEqual(repo.readCalls, 1); XCTAssertFalse(model.hasAuthorizedCatalogRead)
    }

    func testNewOrderRetiresCatalogAndSuggestions() async {
        let repo = CartCatalogRepository(); let model = suggestions(repo)
        await model.searchCatalog(); model.startNewOrder()
        XCTAssertTrue(model.suggestionResults.isEmpty); XCTAssertFalse(model.canAdoptCatalogSuggestion)
    }

    func testDuplicateAndBlankProductIdentityAreRejected() async {
        for items in [[CartCatalogFixture.item(), CartCatalogFixture.item()], [CartCatalogFixture.item(id: " ")], [CartCatalogFixture.item(name: " ")]] {
            let repo = CartCatalogRepository(); repo.items = items; let model = make(repo)
            await model.searchCatalog(); XCTAssertFalse(model.hasAuthorizedCatalogRead)
            XCTAssertEqual(repo.suggestionCalls, 0)
        }
    }

    func testConflictingResponseRevisionDoesNotAuthorizeProducts() async {
        let repo = CartCatalogRepository(); repo.responseRevision = "different"; let model = make(repo)
        await model.searchCatalog(); XCTAssertTrue(model.searchResults.isEmpty)
        XCTAssertFalse(model.hasAuthorizedCatalogRead)
    }

    func testSameIdWithDifferentPriceCannotBeAdded() async {
        let repo = CartCatalogRepository(); let model = make(repo); await model.searchCatalog()
        let forged = CartCatalogFixture.item(price: "0.01"); model.addToCart(forged)
        XCTAssertTrue(model.cartItems.isEmpty); XCTAssertFalse(model.canAddCatalogItem(forged))
        model.addToCart(repo.items[0]); XCTAssertEqual(model.cartItems.count, 1)
    }

    func testCurrentProductsPreserveBackendStockRestrictions() async {
        let repo = CartCatalogRepository()
        repo.items = [BusinessCatalogItem(id: "blocked", name: "Sin stock", type: "product", canSell: false,
            price: MoneyAmount(amount: "10.00"), tracksInventory: true, hasStockProfile: true,
            stockStatus: "out_of_stock", availableStock: "0", blockSaleWhenInsufficientStock: true)]
        let model = make(repo); await model.searchCatalog(); model.addToCart(repo.items[0])
        XCTAssertTrue(model.hasAuthorizedCatalogRead); XCTAssertTrue(model.cartItems.isEmpty)
        XCTAssertFalse(model.canAddCatalogItem(repo.items[0]))
    }

    func testEmptyLocalReadOwnsSuggestionQueryAndLimit() async {
        let repo = CartCatalogRepository(); let model = suggestions(repo); await model.searchCatalog()
        XCTAssertEqual(repo.lastSuggestionScope, ["org_test", "producto"]); XCTAssertEqual(repo.lastSuggestionLimit, 12)
        XCTAssertEqual(model.suggestionResults, repo.templates); XCTAssertTrue(model.canAdoptCatalogSuggestion)
    }

    func testEmptyLocalAndMasterReadAreVerifiedEmpty() async {
        let repo = CartCatalogRepository(); repo.items = []; let model = make(repo); await model.searchCatalog()
        XCTAssertTrue(model.hasAuthorizedCatalogRead); XCTAssertTrue(model.suggestionResults.isEmpty)
        XCTAssertTrue(model.catalogReadMessage?.contains("No encontramos productos activos ni sugerencias") == true)
    }

    func testClearDuringSuggestionsPreventsLatePublication() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<CatalogSuggestionSearchResponse>()
        let model = suggestions(repo); repo.suggestionHandler = { try await held.value() }
        let task = Task { await model.searchCatalog() }; await fulfillment(of: [held.entered], timeout: 2)
        model.clearSearch(); held.resolve(CatalogSuggestionSearchResponse(templates: repo.templates)); await task.value
        XCTAssertTrue(model.suggestionResults.isEmpty); XCTAssertFalse(model.isSearchingSuggestions)
    }

    func testSuggestionDenialRetiresEntireCatalogProof() async {
        let repo = CartCatalogRepository(); let model = suggestions(repo); repo.suggestionFailure = denied
        await model.searchCatalog()
        XCTAssertFalse(model.hasAuthorizedCatalogRead); XCTAssertTrue(model.suggestionResults.isEmpty)
        XCTAssertEqual(model.catalogReadMessage, BusinessReadAccessState.restrictedMessage)
    }

    func testMalformedSuggestionIdentitiesAreRejected() async {
        for templates in [[CartCatalogFixture.template(), CartCatalogFixture.template()], [CartCatalogFixture.template(id: " ")], [CartCatalogFixture.template(global: " ")]] {
            let repo = CartCatalogRepository(); let model = suggestions(repo); repo.templates = templates
            await model.searchCatalog(); XCTAssertFalse(model.hasAuthorizedCatalogRead)
            XCTAssertTrue(model.suggestionResults.isEmpty)
        }
    }

    func testSuggestionFromAnotherResultCannotBeCopied() async {
        let repo = CartCatalogRepository(); let model = suggestions(repo); await model.searchCatalog()
        await model.adoptSuggestion(CartCatalogFixture.template(id: "other"))
        await model.adoptSuggestion(CartCatalogFixture.template(price: "0.01"))
        XCTAssertEqual(repo.copyCalls, 0)
    }

    func testReadPermissionAloneDoesNotGrantCopy() async {
        let repo = CartCatalogRepository(); repo.items = []; repo.templates = [CartCatalogFixture.template()]
        let model = make(repo, permissions: ["business.full_access"]); await model.searchCatalog()
        await model.adoptSuggestion(repo.templates[0]); XCTAssertEqual(repo.copyCalls, 0)
    }

    func testInactiveOrIncompleteSuggestionCannotBeCopied() async {
        for template in [CartCatalogFixture.template(status: "inactive"), CartCatalogFixture.template(price: ""), CartCatalogFixture.template(tax: "")] {
            let repo = CartCatalogRepository(); let model = suggestions(repo); repo.templates = [template]
            await model.searchCatalog(); await model.adoptSuggestion(template)
            XCTAssertEqual(repo.copyCalls, 0)
        }
    }

    func testCopyUsesOwnedSuggestionAndOriginalCommandScope() async {
        let repo = CartCatalogRepository(); let model = suggestions(repo); await model.searchCatalog()
        await model.adoptSuggestion(repo.templates[0])
        XCTAssertEqual(repo.lastCopyScope, ["org_test", "branch_test", "activity_test"])
        XCTAssertEqual(repo.lastTemplate, repo.templates[0]); XCTAssertEqual(repo.lastPrice?.amount, "12.00")
        XCTAssertEqual(repo.lastTax, "iva_0"); XCTAssertEqual(repo.copyCalls, 1)
    }

    func testCommandReplyNeverBecomesSelectableProductOrCartLine() async {
        let repo = CartCatalogRepository(); let model = suggestions(repo); await model.searchCatalog()
        await model.adoptSuggestion(repo.templates[0]); model.addToCart(repo.copiedItem)
        XCTAssertTrue(model.cartItems.isEmpty); XCTAssertTrue(model.searchResults.isEmpty)
        XCTAssertFalse(model.hasAuthorizedCatalogRead)
        XCTAssertTrue(model.catalogReadMessage?.contains("Vuelve a buscarlo") == true)
    }

    func testSuccessfulCopyRequiresNewReadBeforeProductCanBeAdded() async {
        let repo = CartCatalogRepository(); let model = suggestions(repo); await model.searchCatalog()
        await model.adoptSuggestion(repo.templates[0]); repo.items = [repo.copiedItem]
        await model.searchCatalog(); model.addToCart(repo.copiedItem)
        XCTAssertEqual(model.cartItems.count, 1); XCTAssertEqual(repo.readCalls, 2)
    }

    func testPendingCopyBlocksDoubleSubmitAndSearchUntilPhysicalReturn() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<BusinessCatalogItem>()
        let model = suggestions(repo); await model.searchCatalog(); repo.copyHandler = { try await held.value() }
        let task = Task { await model.adoptSuggestion(repo.templates[0]) }; await fulfillment(of: [held.entered], timeout: 2)
        await model.adoptSuggestion(repo.templates[0]); await model.searchCatalog()
        XCTAssertTrue(model.hasPendingCatalogOperation); XCTAssertEqual(repo.copyCalls, 1); XCTAssertEqual(repo.readCalls, 1)
        held.resolve(repo.copiedItem); await task.value
        XCTAssertFalse(model.hasPendingCatalogOperation); XCTAssertTrue(model.cartItems.isEmpty)
    }

    func testPendingCopyLockSurvivesClearDisappearResumeAndCancellation() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<BusinessCatalogItem>()
        let model = suggestions(repo); await model.searchCatalog(); repo.copyHandler = { try await held.value() }
        let task = Task { await model.adoptSuggestion(repo.templates[0]) }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); model.clearSearch(); model.catalogDisappeared(); model.catalogAppeared(sceneIsActive: true)
        model.searchQuery = "nuevo"; await model.searchCatalog(); await model.adoptSuggestion(repo.templates[0])
        XCTAssertTrue(model.hasPendingCatalogOperation); XCTAssertEqual(repo.copyCalls, 1); XCTAssertEqual(repo.readCalls, 1)
        held.resolve(repo.copiedItem); await task.value
        XCTAssertFalse(model.hasPendingCatalogOperation); XCTAssertTrue(model.cartItems.isEmpty)
        XCTAssertNil(model.catalogReadMessage)
    }

    func testLateCopySuccessAfterContextRevocationDoesNotPublish() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<BusinessCatalogItem>()
        let model = suggestions(repo); await model.searchCatalog(); repo.copyHandler = { try await held.value() }
        let task = Task { await model.adoptSuggestion(repo.templates[0]) }; await fulfillment(of: [held.entered], timeout: 2)
        model.invalidateCatalogContext(); held.resolve(repo.copiedItem); await task.value
        XCTAssertFalse(model.hasPendingCatalogOperation); XCTAssertTrue(model.cartItems.isEmpty)
        XCTAssertFalse(model.hasAuthorizedCatalogRead)
    }

    func testCurrentCopyDenialRetiresSuggestionsAndCannotBeRetriedDirectly() async {
        let repo = CartCatalogRepository(); let model = suggestions(repo); await model.searchCatalog(); repo.copyFailure = denied
        await model.adoptSuggestion(repo.templates[0]); await model.adoptSuggestion(repo.templates[0])
        XCTAssertEqual(repo.copyCalls, 1); XCTAssertFalse(model.hasPendingCatalogOperation)
        XCTAssertEqual(model.catalogReadMessage, BusinessReadAccessState.restrictedMessage)
        XCTAssertTrue(model.suggestionResults.isEmpty)
    }

    func testUncertainCopyFailureRequiresSearchAndNeverAutoRetries() async {
        let repo = CartCatalogRepository(); let model = suggestions(repo); await model.searchCatalog()
        repo.copyFailure = APIError.transport("Lost acknowledgement")
        await model.adoptSuggestion(repo.templates[0]); await model.adoptSuggestion(repo.templates[0])
        XCTAssertEqual(repo.copyCalls, 1); XCTAssertEqual(repo.readCalls, 1)
        XCTAssertTrue(model.catalogReadMessage?.contains("Busca el producto antes") == true)
    }

    func testLateCopyDenialAfterQueryRetirementDoesNotDenyNewLifetime() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<BusinessCatalogItem>()
        let model = suggestions(repo); await model.searchCatalog(); repo.copyHandler = { try await held.value() }
        let task = Task { await model.adoptSuggestion(repo.templates[0]) }; await fulfillment(of: [held.entered], timeout: 2)
        model.searchQuery = "otra"; held.fail(denied); await task.value
        XCTAssertNil(model.catalogReadMessage); XCTAssertFalse(model.hasPendingCatalogOperation)
        repo.items = [CartCatalogFixture.item()]; await model.searchCatalog()
        XCTAssertTrue(model.hasAuthorizedCatalogRead)
    }

    func testLateSuggestionDenialCannotEraseNewLocalResult() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<CatalogSuggestionSearchResponse>()
        let model = suggestions(repo); repo.suggestionHandler = { try await held.value() }
        let task = Task { await model.searchCatalog() }; await fulfillment(of: [held.entered], timeout: 2)
        model.searchQuery = "local"; repo.items = [CartCatalogFixture.item()]; await model.searchCatalog()
        held.fail(denied); await task.value
        XCTAssertEqual(model.searchResults, repo.items); XCTAssertTrue(model.hasAuthorizedCatalogRead)
    }

    func testRepositoryCancellationErrorRetiresProofWithoutDenial() async {
        let repo = CartCatalogRepository(); let model = make(repo)
        repo.readHandler = { throw CancellationError() }; await model.searchCatalog()
        XCTAssertNil(model.catalogReadMessage); XCTAssertFalse(model.hasAuthorizedCatalogRead)
        XCTAssertFalse(model.isSearching); XCTAssertTrue(model.canSearchCatalog)
    }

    func testSceneRetirementKeepsCopyLockUntilHeldFailureReturns() async {
        let repo = CartCatalogRepository(); let held = CartCatalogHeld<BusinessCatalogItem>()
        let model = suggestions(repo); await model.searchCatalog(); repo.copyHandler = { try await held.value() }
        let task = Task { await model.adoptSuggestion(repo.templates[0]) }; await fulfillment(of: [held.entered], timeout: 2)
        model.catalogSceneChanged(false); model.catalogSceneChanged(true)
        XCTAssertTrue(model.hasPendingCatalogOperation); XCTAssertFalse(model.canSearchCatalog)
        held.fail(denied); await task.value
        XCTAssertFalse(model.hasPendingCatalogOperation); XCTAssertNil(model.catalogReadMessage)
    }

    func testRevisionRefreshRetiresHeldCatalogReadWithoutChangingSaleRetryPolicy() async {
        let repo = CartCatalogRepository(); let sales = CartCatalogSalesRepository()
        sales.previewError = APIError.server(statusCode: 409, code: "business_revision_conflict", message: "Revision conflict", requestId: nil)
        let context = PreviewData.businessContext
        let model = SaleCartViewModel(organizationId: context.organization.id, branchId: context.branches[0].id,
            activityId: context.activities[0].id, revisions: revisions, effectivePermissions: ["business.full_access"],
            catalogRepository: repo, salesRepository: sales, contextRepository: CartCatalogContextRepository())
        bind(model); model.searchQuery = "primera"; await model.searchCatalog(); model.addToCart(repo.items[0])
        let held = CartCatalogHeld<CatalogSearchResponse>(); repo.readHandler = { try await held.value() }
        model.searchQuery = "segunda"
        let task = Task { await model.searchCatalog() }; await fulfillment(of: [held.entered], timeout: 2)
        await model.loadPreview()
        XCTAssertEqual(model.revisions, context.revisions)
        held.resolve(CatalogSearchResponse(items: repo.items)); await task.value
        XCTAssertTrue(model.searchResults.isEmpty); XCTAssertFalse(model.hasAuthorizedCatalogRead)
        XCTAssertEqual(model.cartItems.count, 1)
        await BusinessRevisionRegistry.shared.clear()
    }
}

@MainActor
private final class CartCatalogContextRepository: BusinessContextRepository {
    func getContext(organizationId: String) async throws -> BusinessContextResponse { PreviewData.businessContext }
}

@MainActor
private final class CartCatalogGate { var context = true; var surface = true }

private enum CartCatalogFixture {
    static func item(id: String = "item_test", name: String = "Servicio", price: String = "12.00") -> BusinessCatalogItem {
        BusinessCatalogItem(id: id, name: name, type: "service", status: "active", canSell: true,
            price: MoneyAmount(amount: price), taxProfileCode: "iva_0", tracksInventory: false)
    }
    static func template(id: String = "template_test", global: String = "global_test", status: String = "active",
        price: String = "12.00", tax: String = "iva_0") -> PlatformCatalogTemplateSuggestion {
        PlatformCatalogTemplateSuggestion(id: id, globalCatalogId: global, canonicalName: "Servicio", normalizedName: nil,
            type: "service", status: status, productFamilyId: nil, variantAttributes: [:], identifiers: [],
            attributes: ["suggestedPrice": price, "defaultTaxProfileCode": tax])
    }
}

@MainActor
private final class CartCatalogRepository: CatalogRepository {
    var items = [CartCatalogFixture.item()]
    var templates: [PlatformCatalogTemplateSuggestion] = []
    var copiedItem = CartCatalogFixture.item(id: "copied_test")
    var responseRevision: String?
    var readFailure: APIError?
    var suggestionFailure: APIError?
    var copyFailure: APIError?
    var readCalls = 0; var suggestionCalls = 0; var copyCalls = 0
    var lastScope: [String] = []; var lastLimit: Int?
    var lastSuggestionScope: [String] = []; var lastSuggestionLimit: Int?
    var lastCopyScope: [String] = []; var lastTemplate: PlatformCatalogTemplateSuggestion?
    var lastPrice: MoneyAmount?; var lastTax: String?
    var readHandler: (() async throws -> CatalogSearchResponse)?
    var suggestionHandler: (() async throws -> CatalogSuggestionSearchResponse)?
    var copyHandler: (() async throws -> BusinessCatalogItem)?
    func search(organizationId: String, branchId: String, activityId: String, catalogRevision: String, query: String, limit: Int) async throws -> CatalogSearchResponse {
        readCalls += 1; lastScope = [organizationId, branchId, activityId, catalogRevision, query]; lastLimit = limit
        if let readHandler { return try await readHandler() }
        if let readFailure { throw readFailure }
        return CatalogSearchResponse(items: items, catalogRevision: responseRevision)
    }
    func searchSuggestions(organizationId: String, query: String, limit: Int) async throws -> CatalogSuggestionSearchResponse {
        suggestionCalls += 1; lastSuggestionScope = [organizationId, query]; lastSuggestionLimit = limit
        if let suggestionHandler { return try await suggestionHandler() }
        if let suggestionFailure { throw suggestionFailure }
        return CatalogSuggestionSearchResponse(templates: templates)
    }
    func adoptSuggestion(organizationId: String, branchId: String?, activityId: String,
        template: PlatformCatalogTemplateSuggestion, localPrice: MoneyAmount, taxProfileCode: String, reason: String) async throws -> BusinessCatalogItem {
        copyCalls += 1; lastCopyScope = [organizationId, branchId ?? "", activityId]
        lastTemplate = template; lastPrice = localPrice; lastTax = taxProfileCode
        if let copyHandler { return try await copyHandler() }
        if let copyFailure { throw copyFailure }
        return copiedItem
    }
}

@MainActor
private final class CartCatalogHeld<Value> {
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


private class CartCatalogSalesRepository: SalesRepository, @unchecked Sendable {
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
