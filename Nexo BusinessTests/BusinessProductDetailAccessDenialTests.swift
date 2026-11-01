import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessProductDetailAccessDenialTests: XCTestCase {
    func testCapturedProductCannotPopulateDetailOrEnableAnyAction() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        assertHidden(model)
        assertEmpty(await model.changeStatus(active: false))
        XCTAssertTrue(repo.calls.isEmpty)
    }

    func testReadRequiresExplicitPermissionAndCompleteParentContext() async {
        let values: [Set<String>] = [[], ["*"], ["business.products.update"]]
        for permissions in values {
            let repo = ProductDetailRepository()
            let model = detail(repo, permissions: permissions)
            await model.load()
            XCTAssertTrue(repo.calls.isEmpty)
            assertHidden(model)
        }
        for ids in [["", "branch-1", "activity-1"], ["org-1", " ", "activity-1"], ["org-1", "branch-1", ""]] {
            let repo = ProductDetailRepository()
            await detail(repo, ids: ids).load()
            XCTAssertTrue(repo.calls.isEmpty)
        }
        let repo = ProductDetailRepository()
        await detail(repo, context: { false }).load()
        XCTAssertTrue(repo.calls.isEmpty)
    }

    func testUnsafeProductPathCannotStartAnyRequest() async {
        for id in ["", " ", "../other", "product/other", "product?scope=all", "product#fragment"] {
            let repo = ProductDetailRepository()
            let model = detail(repo, selected: ProductDetailFixture.product(id: id))
            await model.load()
            XCTAssertTrue(repo.calls.isEmpty)
        }
    }

    func testOwnProductAndStockReadPublishTogetherAfterPendingStock() async {
        let repo = ProductDetailRepository()
        let gate = ProductDetailGate<InventoryStockLookupResponse>()
        repo.pendingStock = { try await gate.wait() }
        let model = detail(repo, selected: ProductDetailFixture.product(name: "Cached name"))
        let task = Task { await model.load() }
        await gate.waitForEntry()
        assertHidden(model)
        gate.release(.success(.init(item: repo.stock)))
        await task.value
        XCTAssertEqual(model.product?.name, "Current product")
        XCTAssertTrue(model.hasVerifiedStockLookup)
        XCTAssertEqual(repo.calls, ["products", "stock"])
    }

    func testDenialAtEitherReadStageConcealsDetailStockAndNotifiesParent() async {
        for stockStage in [false, true] {
            for error in [APIError.missingAccessToken, denial(401), denial(403)] {
                let repo = ProductDetailRepository()
                var denials = 0
                let model = detail(repo, onDenied: { denials += 1 })
                await model.load()
                if stockStage { repo.stockError = error } else { repo.productsError = error }
                await model.load()
                assertHidden(model)
                XCTAssertEqual(denials, 1)
                XCTAssertEqual(model.errorMessage, BusinessReadAccessState.restrictedMessage)
            }
        }
    }

    func testGenericProductFailureConcealsPriorDataWithoutLeakingServerText() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        await model.load()
        repo.productsError = .transport("INTERNAL_ERROR_SENTINEL")
        await model.load()
        assertHidden(model)
        XCTAssertFalse(model.errorMessage?.contains("INTERNAL_ERROR_SENTINEL") == true)
        repo.productsError = nil
        await model.loadIfNeeded()
        XCTAssertTrue(model.hasAuthorizedRead)
    }

    func testStockTransportFailureRetainsOwnProductButCannotClaimEmptyOrZeroStock() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        await model.load()
        repo.stockError = .transport("INTERNAL_ERROR_SENTINEL")
        await model.load()
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertFalse(model.hasVerifiedStockLookup)
        XCTAssertNil(model.stockSummary)
        XCTAssertNil(model.inventoryItem)
        XCTAssertFalse(model.canOpenInventory)
        XCTAssertNotNil(model.inventoryErrorMessage)
        XCTAssertFalse(model.inventoryErrorMessage?.contains("INTERNAL_ERROR_SENTINEL") == true)
    }

    func testNullStockReadIsDifferentFromFailureAndRestrictedFields() async {
        let repo = ProductDetailRepository()
        repo.stock = nil
        let model = detail(repo)
        await model.load()
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertTrue(model.hasVerifiedStockLookup)
        XCTAssertNil(model.inventoryItem)
        XCTAssertNil(model.inventoryErrorMessage)
        XCTAssertFalse(model.canOpenInventory)
    }

    func testMissingDuplicateOrMalformedProductPageCannotStartStockLookup() async {
        for rows in [[], [ProductDetailFixture.product(id: "other")], [ProductDetailFixture.product(id: " ")],
                     [ProductDetailFixture.product(), ProductDetailFixture.product()]] {
            let repo = ProductDetailRepository()
            repo.products = rows
            let model = detail(repo)
            await model.load()
            assertHidden(model)
            XCTAssertEqual(repo.calls, ["products"])
        }
    }

    func testForeignBranchCatalogItemOrBlankBalanceCannotPublishStock() async {
        for item in [ProductDetailFixture.stock(branch: "foreign"), ProductDetailFixture.stock(catalogId: "other"), ProductDetailFixture.stock(id: " ")] {
            let repo = ProductDetailRepository()
            repo.stock = item
            let model = detail(repo)
            await model.load()
            XCTAssertTrue(model.hasAuthorizedRead)
            XCTAssertFalse(model.hasVerifiedStockLookup)
            XCTAssertNil(model.inventoryItem)
            XCTAssertFalse(model.canOpenInventory)
        }
    }

    func testBranchlessLegacyStockDoesNotBroadenExplicitScopedStock() async {
        for legacy in [false, true] {
            let repo = ProductDetailRepository()
            repo.stock = ProductDetailFixture.stock(branch: nil, fields: legacy ? nil : ["stock.quantity"])
            let model = detail(repo)
            await model.load()
            XCTAssertEqual(model.hasVerifiedStockLookup, legacy)
        }
    }

    func testIdentityOnlyStockCannotExposeInjectedQuantityCostOrStockStatus() async {
        let repo = ProductDetailRepository()
        repo.stock = ProductDetailFixture.stock(fields: ["stock.identity"])
        let model = detail(repo)
        await model.load()
        XCTAssertEqual(model.stockSummary?.status, "Cantidad restringida")
        XCTAssertEqual(model.stockSummary?.available, "Restringido")
        XCTAssertEqual(model.stockSummary?.minimum, "Restringido")
        XCTAssertEqual(model.stockSummary?.policy, "Restringido")
        XCTAssertNil(model.stockSummary?.hasStockProfile)
        XCTAssertNil(model.stockSummary?.averageCost)
        XCTAssertNil(model.stockSummary?.referenceValue)
    }

    func testQuantityOnlyStockCannotExposeInjectedCostsOrFinancialValue() async {
        let repo = ProductDetailRepository()
        repo.stock = ProductDetailFixture.stock(fields: ["stock.quantity"])
        let model = detail(repo)
        await model.load()
        XCTAssertEqual(model.stockSummary?.available, repo.stock?.available.displayText)
        XCTAssertTrue(model.stockSummary?.quantityVisible == true)
        XCTAssertFalse(model.stockSummary?.costVisible == true)
        XCTAssertNil(model.stockSummary?.averageCost)
        XCTAssertNil(model.stockSummary?.referenceValue)
        XCTAssertEqual(model.inventoryItem?.name, "Inventory identity")
        XCTAssertNil(model.stockSummary?.hasStockProfile)
        XCTAssertEqual(model.stockSummary?.policy, "Restringido")
    }

    func testCostOnlyStockCannotInferQuantityProfileStatusOrReferenceValue() async {
        let repo = ProductDetailRepository()
        repo.stock = ProductDetailFixture.stock(fields: ["stock.cost"])
        let model = detail(repo)
        await model.load()
        XCTAssertEqual(model.stockSummary?.averageCost, "1.234567")
        XCTAssertEqual(model.stockSummary?.status, "Cantidad restringida")
        XCTAssertEqual(model.stockSummary?.available, "Restringido")
        XCTAssertNil(model.stockSummary?.hasStockProfile)
        XCTAssertNil(model.stockSummary?.referenceValue)
    }

    func testFullScopedStockPreservesServerAmountsAndEnrichesOnlyVisibleIdentity() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        await model.load()
        XCTAssertEqual(model.inventoryItem?.available.quantity, "5.2500")
        XCTAssertEqual(model.inventoryItem?.name, "Current product")
        XCTAssertEqual(model.stockSummary?.averageCost, "1.234567")
        XCTAssertEqual(model.stockSummary?.referenceValue, "99.987654")
        XCTAssertEqual(model.stockSummary?.available, repo.stock?.available.displayText)
        XCTAssertEqual(model.inventoryItem?.fieldAccess, repo.stock?.fieldAccess)
    }

    func testEmptyAndUnknownFieldSetsDoNotOpenInventoryOrExposeAmounts() async {
        let fields: [Set<String>] = [[], ["stock.unknown"]]
        for value in fields {
            let repo = ProductDetailRepository()
            repo.stock = ProductDetailFixture.stock(fields: value)
            let model = detail(repo)
            await model.load()
            XCTAssertTrue(model.hasVerifiedStockLookup)
            XCTAssertFalse(model.canOpenInventory)
            XCTAssertEqual(model.stockSummary?.available, "Restringido")
            XCTAssertNil(model.stockSummary?.averageCost)
        }
    }

    func testLegacyCostPresentationRetainsExistingValuationPermissionBoundary() async {
        for allowed in [false, true] {
            let repo = ProductDetailRepository()
            repo.stock = ProductDetailFixture.stock(fields: nil)
            let permissions: Set<String> = allowed ? ["business.full_access", "business.inventory.valuation.view"] : ["business.full_access"]
            let model = detail(repo, permissions: permissions)
            await model.load()
            XCTAssertEqual(model.stockSummary?.costVisible, allowed)
            XCTAssertEqual(model.stockSummary?.averageCost, allowed ? "1.234567" : nil)
        }
    }

    func testRealInventoryDecoderAndMissingQuantityRemainRestrictedOrUnknown() async throws {
        let json = #"{"item":{"id":"balance-1","branchId":"branch-1","catalogItemId":"product-1","fieldAccess":["stock.cost"],"name":"Injected identity","available":{"quantity":"555"},"averageCost":"3.4567","referenceValue":"1234"}}"#
        let response = try JSONDecoder().decode(InventoryStockLookupResponse.self, from: Data(json.utf8))
        let repo = ProductDetailRepository()
        repo.stock = response.item
        let model = detail(repo)
        await model.load()
        XCTAssertEqual(model.stockSummary?.available, "Restringido")
        XCTAssertEqual(model.stockSummary?.averageCost, "3.4567")
        XCTAssertNil(model.stockSummary?.referenceValue)
        repo.stock = ProductDetailFixture.stock(quantity: "")
        await model.load()
        XCTAssertEqual(model.stockSummary?.available, "Sin dato")
        XCTAssertEqual(model.stockSummary?.status, "Cantidad sin dato")
    }

    func testNewReadConcealsOldDetailAndSupersedesLateSuccess() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        await model.load()
        let gate = ProductDetailGate<BusinessProductsResponse>()
        repo.pendingProducts = { try await gate.wait() }
        let task = Task { await model.load() }
        await gate.waitForEntry()
        assertHidden(model)
        repo.products = [ProductDetailFixture.product(name: "New current")]
        await model.load()
        gate.release(.success(.init(products: [ProductDetailFixture.product(name: "Late old")])) )
        await task.value
        XCTAssertEqual(model.product?.name, "New current")
    }

    func testLateReadDenialCannotRevokeANewerSuccessfulRead() async {
        let repo = ProductDetailRepository()
        let gate = ProductDetailGate<InventoryStockLookupResponse>()
        repo.pendingStock = { try await gate.wait() }
        var denials = 0
        let model = detail(repo, onDenied: { denials += 1 })
        let task = Task { await model.load() }
        await gate.waitForEntry()
        await model.load()
        gate.release(.failure(denial(403)))
        await task.value
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertEqual(denials, 0)
    }

    func testCancellationRejectsLateProductWithoutStartingStockRead() async {
        let repo = ProductDetailRepository()
        let gate = ProductDetailGate<BusinessProductsResponse>()
        repo.pendingProducts = { try await gate.wait() }
        let model = detail(repo)
        let task = Task { await model.load() }
        await gate.waitForEntry()
        task.cancel()
        gate.release(.success(.init(products: repo.products)))
        await task.value
        assertHidden(model)
        XCTAssertEqual(repo.calls, ["products"])
    }

    func testClosingOrLosingParentContextRejectsPendingStock() async {
        for close in [false, true] {
            let repo = ProductDetailRepository()
            let gate = ProductDetailGate<InventoryStockLookupResponse>()
            repo.pendingStock = { try await gate.wait() }
            var context = true
            let model = detail(repo, context: { context })
            let task = Task { await model.load() }
            await gate.waitForEntry()
            if close { model.invalidateContext() } else { context = false }
            gate.release(.success(.init(item: repo.stock)))
            await task.value
            assertHidden(model)
            await model.load()
            XCTAssertEqual(repo.calls.count, 2)
        }
    }

    func testSuspensionPreventsBackgroundReadAndRequiresFreshResume() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        await model.load()
        model.suspend()
        await model.load()
        assertHidden(model)
        XCTAssertEqual(repo.calls.count, 2)
        await model.resume()
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertEqual(repo.calls.count, 4)
    }

    func testRefreshingExpiresEditorAndInventorySelectionsEvenForSameProduct() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        await model.load()
        let generation = model.accessGeneration
        XCTAssertTrue(model.canUseInventory(generation: generation, balanceId: "balance-1"))
        await model.load()
        XCTAssertFalse(model.canUseSnapshot(generation: generation))
        XCTAssertFalse(model.canUseInventory(generation: generation, balanceId: "balance-1"))
        XCTAssertTrue(model.canUseSnapshot(generation: model.accessGeneration))
    }

    func testChildDenialPropagatesToRealProductsParentAndRecoveryCannotReviveDetail() async {
        let repo = ProductDetailRepository()
        let parent = ProductsListViewModel(organizationId: "org-1", branchId: "branch-1", activityId: "activity-1",
            catalogRevision: "catalog-1", repository: repo, inventoryRepository: repo, effectivePermissions: ["business.full_access"])
        await parent.load()
        let parentGeneration = parent.accessGeneration
        let model = detail(repo, context: { parent.accessGeneration == parentGeneration && !parent.isAccessDenied },
            onDenied: { parent.recordAccessDenial() })
        await model.load()
        model.receiveChildDenial(generation: model.accessGeneration)
        assertHidden(model)
        XCTAssertTrue(parent.products.isEmpty)
        XCTAssertTrue(parent.taxProfiles.isEmpty)
        await parent.load()
        XCTAssertFalse(parent.isAccessDenied)
        XCTAssertFalse(model.contextIsCurrent)
        assertHidden(model)
    }

    func testInventoryCallbackRequiresCurrentBalanceProductAndBranch() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        await model.load()
        let generation = model.accessGeneration
        for item in [ProductDetailFixture.stock(id: "foreign"), ProductDetailFixture.stock(branch: "other"), ProductDetailFixture.stock(catalogId: "other")] {
            XCTAssertFalse(model.acceptInventoryUpdate(item, generation: generation))
        }
        let current = ProductDetailFixture.stock(quantity: "7.5000", fields: ["stock.quantity"])
        XCTAssertTrue(model.acceptInventoryUpdate(current, generation: generation))
        XCTAssertEqual(model.inventoryItem?.available.quantity, "7.5000")
        XCTAssertNil(model.stockSummary?.averageCost)
    }

    func testLateChildDenialAndUpdateCannotAlterReplacementRead() async {
        let repo = ProductDetailRepository()
        var denied = 0
        let model = detail(repo, onDenied: { denied += 1 })
        await model.load()
        let generation = model.accessGeneration
        await model.load()
        model.receiveChildDenial(generation: generation)
        XCTAssertFalse(model.acceptInventoryUpdate(ProductDetailFixture.stock(quantity: "999"), generation: generation))
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertEqual(denied, 0)
        XCTAssertEqual(model.inventoryItem?.available.quantity, "5.2500")
    }

    func testStatusCommandsRequireOwnReadAndExplicitReturnedActionFlags() async {
        for product in [ProductDetailFixture.product(flagsProvided: false), ProductDetailFixture.product(allowCommands: false)] {
            let repo = ProductDetailRepository()
            repo.products = [product]
            let model = detail(repo)
            await model.load()
            XCTAssertFalse(model.canChangeStatus(active: true))
            XCTAssertFalse(model.canChangeStatus(active: false))
            assertEmpty(await model.changeStatus(active: false))
            XCTAssertTrue(repo.statusCalls.isEmpty)
        }
    }

    func testPreflightReadDenialStopsBothStatusCommands() async {
        for active in [false, true] {
            let repo = statusRepository(active: active)
            let model = detail(repo)
            await model.load()
            repo.productsError = denial(403)
            assertEmpty(await model.changeStatus(active: active))
            assertHidden(model)
            XCTAssertTrue(repo.statusCalls.isEmpty)
        }
    }

    func testChangedPreflightProductPreventsStatusCommand() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        await model.load()
        repo.products = [ProductDetailFixture.product(name: "Changed")]
        assertEmpty(await model.changeStatus(active: false))
        XCTAssertTrue(repo.statusCalls.isEmpty)
        assertHidden(model)
    }

    func testEveryStatusCommandDenialConcealsAndNotifiesParent() async {
        for active in [false, true] {
            for error in [APIError.missingAccessToken, denial(401), denial(403)] {
                let repo = statusRepository(active: active)
                var denials = 0
                let model = detail(repo, onDenied: { denials += 1 })
                await model.load()
                repo.commandError = error
                assertEmpty(await model.changeStatus(active: active))
                assertHidden(model)
                XCTAssertEqual(denials, 1)
                XCTAssertEqual(repo.calls.count, 4)
            }
        }
    }

    func testCommandTransportErrorDoesNotLeakPayloadOrAutomaticallyRetry() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        await model.load()
        repo.commandError = .transport("INTERNAL_ERROR_SENTINEL")
        assertEmpty(await model.changeStatus(active: false))
        assertEmpty(await model.changeStatus(active: false))
        XCTAssertEqual(repo.statusCalls.count, 1)
        XCTAssertFalse(model.errorMessage?.contains("INTERNAL_ERROR_SENTINEL") == true)
        assertHidden(model)
    }

    func testBothStatusCommandsNeedMatchingOwnPostReadAndPreserveExistingIntent() async {
        for active in [false, true] {
            let repo = statusRepository(active: active)
            let model = detail(repo)
            await model.load()
            let result = await model.changeStatus(active: active)
            XCTAssertEqual(result?.localStatus, active ? "ACTIVE" : "PAUSED")
            XCTAssertTrue(model.canPublish(value(result)))
            XCTAssertEqual(repo.calls, ["products", "stock", "products", active ? "activate" : "deactivate", "products", "stock"])
            XCTAssertEqual(repo.statusCalls.first?.organization, "org-1")
            XCTAssertEqual(repo.statusCalls.first?.product, "product-1")
            XCTAssertEqual(repo.statusCalls.first?.reason, active ? "Producto activado desde detalle Business." : "Producto pausado desde detalle Business.")
        }
    }

    func testWrongCommandReceiptIdentityMasterOrStateCannotStartPostRead() async {
        for receipt in [ProductDetailFixture.product(id: "other", status: "PAUSED"),
                        ProductDetailFixture.product(status: "PAUSED", masterId: "other-master"), ProductDetailFixture.product()] {
            let repo = ProductDetailRepository()
            repo.receiptOverride = receipt
            let model = detail(repo)
            await model.load()
            assertEmpty(await model.changeStatus(active: false))
            assertHidden(model)
            XCTAssertEqual(repo.calls.count, 4)
        }
    }

    func testMissingForeignOrWrongStatePostReadCannotConfirmCommand() async {
        for rows in [[], [ProductDetailFixture.product(id: "foreign", status: "PAUSED")], [ProductDetailFixture.product()]] {
            let repo = ProductDetailRepository()
            repo.postProducts = rows
            let model = detail(repo)
            await model.load()
            assertEmpty(await model.changeStatus(active: false))
            assertHidden(model)
            XCTAssertEqual(repo.calls.count, 5)
        }
    }

    func testPostCommandProductOrStockDenialConcealsUnconfirmedReceipt() async {
        for stockStage in [false, true] {
            let repo = ProductDetailRepository()
            if stockStage { repo.stockErrorAfterCommand = denial(403) } else { repo.productsErrorAfterCommand = denial(403) }
            let model = detail(repo)
            await model.load()
            assertEmpty(await model.changeStatus(active: false))
            assertHidden(model)
            XCTAssertEqual(repo.statusCalls.count, 1)
        }
    }

    func testPostCommandStockTransportFailureDoesNotInventStockOrDiscardOwnProductRead() async {
        let repo = ProductDetailRepository()
        repo.stockErrorAfterCommand = .transport("INTERNAL_ERROR_SENTINEL")
        let model = detail(repo)
        await model.load()
        let result = await model.changeStatus(active: false)
        XCTAssertTrue(model.canPublish(value(result)))
        XCTAssertEqual(model.product?.localStatus, "PAUSED")
        XCTAssertFalse(model.hasVerifiedStockLookup)
        XCTAssertNil(model.stockSummary)
    }

    func testCloseOrCancellationDuringStatusDiscardsReceiptAndStopsPostRead() async {
        for close in [false, true] {
            let repo = ProductDetailRepository()
            let model = detail(repo)
            await model.load()
            let gate = ProductDetailGate<BusinessProductMutationResponse>()
            repo.pendingCommand = { try await gate.wait() }
            let task = Task { await model.changeStatus(active: false) }
            await gate.waitForEntry()
            if close { model.invalidateContext() } else { task.cancel() }
            gate.release(.success(.init(product: ProductDetailFixture.product(status: "PAUSED"), catalogRevision: nil)))
            assertEmpty(await task.value)
            assertHidden(model)
            XCTAssertEqual(repo.calls.count, 4)
        }
    }

    func testPendingStatusRemainsSingleFlightAfterConcealmentAndResume() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        await model.load()
        let gate = ProductDetailGate<BusinessProductMutationResponse>()
        repo.pendingCommand = { try await gate.wait() }
        let task = Task { await model.changeStatus(active: false) }
        await gate.waitForEntry()
        model.suspend()
        await model.resume()
        XCTAssertTrue(model.isChangingStatus)
        assertEmpty(await model.changeStatus(active: false))
        XCTAssertEqual(repo.statusCalls.count, 1)
        gate.release(.success(.init(product: ProductDetailFixture.product(status: "PAUSED"), catalogRevision: nil)))
        assertEmpty(await task.value)
        assertHidden(model)
    }

    func testEditorReceiptRequiresOwnReadAndCannotReplaceDetailFromCache() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        await model.load()
        let generation = model.accessGeneration
        assertEmpty(await model.reloadAfterEdit(ProductDetailFixture.product(id: "foreign"), generation: generation))
        repo.products = [ProductDetailFixture.product(name: "Own fresh name")]
        let confirmed = await model.reloadAfterEdit(ProductDetailFixture.product(name: "Cached callback"), generation: generation)
        XCTAssertEqual(confirmed?.name, "Own fresh name")
        XCTAssertTrue(model.canPublish(value(confirmed)))
        repo.productsError = denial(403)
        assertEmpty(await model.reloadAfterEdit(ProductDetailFixture.product(), generation: model.accessGeneration))
        assertHidden(model)
    }

    func testSuccessfulCallbackCannotPublishAfterParentContextChanges() async {
        let repo = ProductDetailRepository()
        var context = true
        let model = detail(repo, context: { context })
        await model.load()
        let confirmed = value(await model.changeStatus(active: false))
        XCTAssertTrue(model.canPublish(confirmed))
        context = false
        XCTAssertFalse(model.canPublish(confirmed))
        assertHidden(model)
    }

    func testRealRepositoriesRetainReadScopeAndExistingStatusRoutesHeadersAndBody() async throws {
        for active in [false, true] {
            let client = ProductDetailAPIClient(active: active)
            let model = apiDetail(client)
            await model.load()
            let confirmed = await model.changeStatus(active: active)
            XCTAssertNotNil(confirmed)
            let calls = client.recorded()
            XCTAssertEqual(calls.map(\.method), ["GET", "GET", "GET", "POST", "GET", "GET"])
            let write = try XCTUnwrap(calls.first(where: { $0.method == "POST" }))
            XCTAssertEqual(write.path, "/api/v1/business/products/product-1/" + (active ? "activate" : "deactivate"))
            XCTAssertEqual(write.headers, [BusinessHeaders.organizationId: "org-1", "Content-Type": "application/json"])
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(write.body)) as? [String: Any])
            XCTAssertEqual(Set(body.keys), ["reason"])
            XCTAssertEqual(calls[0].headers[BusinessHeaders.activityId], "activity-1")
            XCTAssertEqual(calls[0].headers[BusinessHeaders.branchId], "branch-1")
            XCTAssertEqual(calls[0].query["status"], "all")
            XCTAssertEqual(calls[1].path, "/api/v1/business/inventory/stock/product-1")
            XCTAssertEqual(calls[1].query, ["branchId": "branch-1"])
            XCTAssertEqual(calls[1].headers[BusinessHeaders.catalogRevision], "catalog-1")
        }
    }

    func testRealRepositoryStockAndCommandDenialsCannotConfirmOrShowDetail() async {
        for command in [false, true] {
            let client = ProductDetailAPIClient(active: false, deniedStage: command ? "command" : "stock")
            let model = apiDetail(client)
            await model.load()
            if command { assertEmpty(await model.changeStatus(active: false)) }
            assertHidden(model)
            XCTAssertEqual(client.recorded().count, command ? 4 : 2)
        }
    }

    func testRealInventoryChildDenialConcealsProductDetailThroughBoundCallback() async {
        let repo = ProductDetailRepository()
        let model = detail(repo)
        await model.load()
        let generation = model.accessGeneration
        var notified = false
        let child = InventoryItemDetailViewModel(organizationId: "org-1", branchId: "branch-1", catalogRevision: "catalog-1",
            item: ProductDetailFixture.stock(), effectivePermissions: ["business.full_access"], inventoryRepository: repo,
            onAccessDenied: { notified = true; model.receiveChildDenial(generation: generation) },
            onItemChanged: { _ = model.acceptInventoryUpdate($0, generation: generation) })
        repo.stockError = denial(403)
        await child.refreshStock()
        XCTAssertTrue(notified)
        XCTAssertFalse(child.isItemVisible)
        assertHidden(model)
    }

    private func detail(_ repo: ProductDetailRepository, selected: BusinessProduct? = nil,
        permissions: Set<String> = ["business.full_access"], ids: [String] = ["org-1", "branch-1", "activity-1"],
        context: @escaping () -> Bool = { true }, onDenied: @escaping () -> Void = {}) -> ProductDetailViewModel {
        .init(product: selected ?? ProductDetailFixture.product(), organizationId: ids[0], branchId: ids[1], activityId: ids[2],
            catalogRevision: "catalog-1", repository: repo, inventoryRepository: repo,
            effectivePermissions: permissions, isContextCurrent: context, onAccessDenied: onDenied)
    }
    private func statusRepository(active: Bool) -> ProductDetailRepository {
        let repo = ProductDetailRepository()
        repo.products = [ProductDetailFixture.product(status: active ? "PAUSED" : "ACTIVE")]
        return repo
    }
    private func apiDetail(_ client: ProductDetailAPIClient) -> ProductDetailViewModel {
        .init(product: ProductDetailFixture.product(), organizationId: "org-1", branchId: "branch-1", activityId: "activity-1",
            catalogRevision: "catalog-1", repository: ProductsAPIRepository(apiClient: client),
            inventoryRepository: InventoryAPIRepository(apiClient: client), effectivePermissions: ["business.full_access"],
            isContextCurrent: { true }, onAccessDenied: {})
    }
    private func denial(_ status: Int) -> APIError { .server(statusCode: status, code: nil, message: "INTERNAL_ERROR_SENTINEL", requestId: nil) }
    private func assertEmpty(_ value: BusinessProduct?, file: StaticString = #filePath, line: UInt = #line) { XCTAssertNil(value, file: file, line: line) }
    private func value(_ product: BusinessProduct?, file: StaticString = #filePath, line: UInt = #line) -> BusinessProduct {
        XCTAssertNotNil(product, file: file, line: line)
        return product ?? ProductDetailFixture.product(id: "missing-result")
    }
    private func assertHidden(_ model: ProductDetailViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertNil(model.product, file: file, line: line)
        XCTAssertNil(model.inventoryItem, file: file, line: line)
        XCTAssertNil(model.stockSummary, file: file, line: line)
        XCTAssertFalse(model.canEdit, file: file, line: line)
        XCTAssertFalse(model.canOpenInventory, file: file, line: line)
        XCTAssertFalse(model.canChangeStatus(active: true), file: file, line: line)
        XCTAssertFalse(model.canChangeStatus(active: false), file: file, line: line)
        XCTAssertNil(model.successMessage, file: file, line: line)
    }
}

private enum ProductDetailFixture {
    static func product(id: String = "product-1", name: String = "Current product", status: String = "ACTIVE",
        masterId: String = "master-1", flagsProvided: Bool = true, allowCommands: Bool = true) -> BusinessProduct {
        .init(id: id, name: name, sku: "SKU-1", type: "PRODUCT", status: status, localStatus: status,
            masterCatalogItemId: masterId, canActivate: flagsProvided ? allowCommands && status != "ACTIVE" : nil,
            canDeactivate: flagsProvided ? allowCommands && status == "ACTIVE" : nil,
            price: .init(amount: "10.1234", currency: "USD"))
    }
    static func stock(id: String = "balance-1", branch: String? = "branch-1", catalogId: String = "product-1", quantity: String = "5.2500",
        fields: Set<String>? = ["stock.identity", "stock.quantity", "stock.cost"]) -> InventoryItem {
        .init(id: id, branchId: branch, catalogItemId: catalogId, name: "Inventory identity", sku: "INVENTORY-SKU",
            stockStatus: "active", onHand: .init(quantity: "6.0000"), available: .init(quantity: quantity, unitCode: "unit"),
            reserved: .init(quantity: "0.7500"), lowStockThreshold: .init(quantity: "1.0000"),
            blockSaleWhenInsufficientStock: true, averageCost: "1.234567", referenceValue: "99.987654", fieldAccess: fields)
    }
}

@MainActor
private final class ProductDetailRepository: ProductsRepository, InventoryRepository {
    struct StatusCall { let organization: String; let product: String; let reason: String }
    var calls: [String] = []
    var products = [ProductDetailFixture.product()]
    var stock: InventoryItem? = ProductDetailFixture.stock()
    var productsError: APIError?
    var stockError: APIError?
    var commandError: APIError?
    var productsErrorAfterCommand: APIError?
    var stockErrorAfterCommand: APIError?
    var receiptOverride: BusinessProduct?
    var postProducts: [BusinessProduct]?
    var statusCalls: [StatusCall] = []
    var pendingProducts: (() async throws -> BusinessProductsResponse)?
    var pendingStock: (() async throws -> InventoryStockLookupResponse)?
    var pendingCommand: (() async throws -> BusinessProductMutationResponse)?
    func listProducts(organizationId: String, branchId: String, activityId: String, catalogRevision: String, query: String, status: String?, limit: Int) async throws -> BusinessProductsResponse {
        calls.append("products")
        if let pendingProducts { self.pendingProducts = nil; return try await pendingProducts() }
        if let productsError { throw productsError }
        return .init(products: products)
    }
    func lookupStock(organizationId: String, branchId: String, itemId: String, catalogRevision: String) async throws -> InventoryStockLookupResponse {
        calls.append("stock")
        if let pendingStock { self.pendingStock = nil; return try await pendingStock() }
        if let stockError { throw stockError }
        return .init(item: stock)
    }
    func activateProduct(organizationId: String, productId: String, reason: String) async throws -> BusinessProductMutationResponse {
        try await change(active: true, organizationId: organizationId, productId: productId, reason: reason)
    }
    func deactivateProduct(organizationId: String, productId: String, reason: String) async throws -> BusinessProductMutationResponse {
        try await change(active: false, organizationId: organizationId, productId: productId, reason: reason)
    }
    private func change(active: Bool, organizationId: String, productId: String, reason: String) async throws -> BusinessProductMutationResponse {
        calls.append(active ? "activate" : "deactivate")
        statusCalls.append(.init(organization: organizationId, product: productId, reason: reason))
        if let pendingCommand { self.pendingCommand = nil; return try await pendingCommand() }
        if let commandError { throw commandError }
        let result = receiptOverride ?? ProductDetailFixture.product(status: active ? "ACTIVE" : "PAUSED")
        products = postProducts ?? [result]
        productsError = productsErrorAfterCommand
        stockError = stockErrorAfterCommand
        return .init(product: result, catalogRevision: nil)
    }
    func listTaxProfiles(organizationId: String) async throws -> BusinessTaxProfilesResponse { .init(profiles: []) }
    func searchMasterCatalogItems(organizationId: String, branchId: String, activityId: String, query: String, type: String?, limit: Int) async throws -> BusinessMasterCatalogItemsResponse { throw APIError.transport("Unexpected master read") }
    func adoptProduct(organizationId: String, branchId: String, activityId: String, request: BusinessProductAdoptRequest) async throws -> BusinessProductMutationResponse { throw APIError.transport("Unexpected adoption") }
    func updateProduct(organizationId: String, branchId: String, activityId: String, productId: String, request: BusinessProductPatchRequest) async throws -> BusinessProductMutationResponse { throw APIError.transport("Unexpected update") }
    func listItems(organizationId: String, branchId: String, activityId: String, catalogRevision: String, query: String, stockStatus: InventoryItemStockStatus, limit: Int) async throws -> InventoryItemsResponse { throw APIError.transport("Unexpected stock list") }
    func listMovements(organizationId: String, branchId: String, catalogItemId: String, limit: Int) async throws -> InventoryMovementsResponse { .init(movements: []) }
    func adjust(organizationId: String, branchId: String, catalogItemId: String, catalogRevision: String, idempotencyKey: IdempotencyKey, request: InventoryAdjustmentRequest) async throws -> InventoryAdjustmentResponse { throw APIError.transport("Unexpected adjustment") }
}

@MainActor
private final class ProductDetailGate<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Error>?
    private var pending: Result<Value, Error>?
    private var entered = false
    func wait() async throws -> Value {
        entered = true
        if let pending { return try pending.get() }
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }
    func release(_ result: Result<Value, Error>) {
        if let continuation { self.continuation = nil; continuation.resume(with: result) }
        else { pending = result }
    }
    func waitForEntry(file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2000 { if entered { return }; await Task.yield() }
        XCTFail("Product detail request did not start", file: file, line: line)
    }
}

private final class ProductDetailAPIClient: APIClient, @unchecked Sendable {
    struct Call: Sendable { let method: String; let path: String; let headers: [String: String]; let query: [String: String]; let body: Data? }
    private let lock = NSLock()
    private var calls: [Call] = []
    private var product: BusinessProduct
    private let deniedStage: String?
    init(active: Bool, deniedStage: String? = nil) {
        product = ProductDetailFixture.product(status: active ? "PAUSED" : "ACTIVE")
        self.deniedStage = deniedStage
    }
    func recorded() -> [Call] { lock.lock(); defer { lock.unlock() }; return calls }
    private func response(for call: Call) throws -> Any {
        lock.lock(); defer { lock.unlock() }
        calls.append(call)
        if deniedStage == "stock" && call.path.contains("/inventory/stock/") || deniedStage == "command" && call.method == "POST" {
            throw APIError.server(statusCode: 403, code: nil, message: "INTERNAL_ERROR_SENTINEL", requestId: nil)
        }
        if call.path.contains("/inventory/stock/") { return InventoryStockLookupResponse(item: ProductDetailFixture.stock()) }
        if call.method == "GET" { return BusinessProductsResponse(products: [product]) }
        product = ProductDetailFixture.product(status: call.path.hasSuffix("/activate") ? "ACTIVE" : "PAUSED")
        return BusinessProductMutationResponse(product: product, catalogRevision: nil)
    }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        let call = Call(method: request.method.rawValue, path: request.path, headers: request.headers,
            query: Dictionary(uniqueKeysWithValues: request.queryItems.compactMap { item in item.value.map { (item.name, $0) } }), body: request.body)
        guard let result = try response(for: call) as? Response else { throw APIError.decodingFailed("Controlled response type mismatch") }
        return result
    }
}
