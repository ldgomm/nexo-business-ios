import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessProductFormAccessDenialTests: XCTestCase {
    func testCapturedProductAndTaxHintsDoNotAuthorizeOrPopulateForm() async {
        for adopt in [false, true] {
            let repo = ProductFormAccessRepository()
            let model = form(repo, adopt: adopt)
            assertHidden(model)
            XCTAssertTrue(model.name.isEmpty)
            XCTAssertTrue(model.price.isEmpty)
            assertNoProduct(await model.save())
            XCTAssertTrue(repo.calls.isEmpty)
        }
    }

    func testOwnReadPopulatesBothModesUsingFreshProductAndEligibleProfiles() async {
        for adopt in [false, true] {
            let repo = ProductFormAccessRepository()
            repo.profiles += [ProductFormFixture.tax(code: "disabled", enabled: false), ProductFormFixture.tax(code: "internal", internalOnly: true)]
            let model = form(repo, adopt: adopt)
            await model.load()
            XCTAssertTrue(model.hasAuthorizedRead)
            XCTAssertEqual(model.taxProfiles.map(\.code), ["tax-main"])
            XCTAssertEqual(model.selectedTaxProfileCode, "tax-main")
            XCTAssertEqual(model.productTitle, adopt ? "Master product" : "Current product")
            XCTAssertEqual(model.name, adopt ? "" : "Current product")
            XCTAssertEqual(model.price, adopt ? "" : "10.00")
        }
    }

    func testExplicitPermissionAndNonblankContextAreRequiredBeforeRequests() async {
        let permissions: [Set<String>] = [[], ["*"], ["business.products.update"]]
        for value in permissions {
            let repo = ProductFormAccessRepository()
            let model = form(repo, permissions: value)
            await model.load()
            XCTAssertTrue(repo.calls.isEmpty)
            assertHidden(model)
        }
        for ids in [["", "branch", "activity"], ["org", " ", "activity"], ["org", "branch", ""]] {
            let repo = ProductFormAccessRepository()
            let model = form(repo, ids: ids)
            await model.load()
            XCTAssertTrue(repo.calls.isEmpty)
        }
    }

    func testDenialAtEitherReadStageConcealsBothFormModesAndNotifiesParent() async {
        for adopt in [false, true] {
            for taxStage in [false, true] {
                for error in [APIError.missingAccessToken, denial(401), denial(403)] {
                    let repo = ProductFormAccessRepository()
                    var denied = 0
                    let model = form(repo, adopt: adopt, onDenied: { _ in denied += 1 })
                    await model.load()
                    if taxStage { repo.taxError = error }
                    else if adopt { repo.masterError = error }
                    else { repo.productsError = error }
                    await model.load()
                    assertHidden(model)
                    XCTAssertEqual(denied, 1)
                    XCTAssertEqual(model.errorMessage, BusinessReadAccessState.restrictedMessage)
                    XCTAssertTrue(model.name.isEmpty)
                    XCTAssertTrue(model.price.isEmpty)
                }
            }
        }
    }

    func testGenericReadFailureDoesNotRetainDraftOrExposeInternalMessage() async {
        let repo = ProductFormAccessRepository()
        let model = form(repo)
        await model.load()
        repo.productsError = .transport("INTERNAL_ERROR_SENTINEL")
        await model.load()
        assertHidden(model)
        XCTAssertTrue(model.name.isEmpty)
        XCTAssertFalse(model.errorMessage?.contains("INTERNAL_ERROR_SENTINEL") == true)
        repo.productsError = nil
        await model.loadIfNeeded()
        XCTAssertTrue(model.hasAuthorizedRead)
    }

    func testMissingAndMalformedResourceRowsCannotAuthorizeForm() async {
        for rows in [[], [ProductFormFixture.product(id: " ")], [ProductFormFixture.product(), ProductFormFixture.product()], [ProductFormFixture.product(id: "other")]] {
            let repo = ProductFormAccessRepository()
            repo.products = rows
            let model = form(repo)
            await model.load()
            assertHidden(model)
        }
        let repo = ProductFormAccessRepository()
        repo.masters = [ProductFormFixture.master(), ProductFormFixture.master()]
        let model = form(repo, adopt: true)
        await model.load()
        assertHidden(model)
    }

    func testBlockedOrAlreadyAdoptedMasterCannotAuthorizeAdoption() async {
        let rows = [ProductFormFixture.master(canAdopt: false), ProductFormFixture.master(status: "BLOCKED"),
            ProductFormFixture.master(adopted: true), ProductFormFixture.master(existingId: "existing")]
        for row in rows {
            let repo = ProductFormAccessRepository()
            repo.masters = [row]
            let model = form(repo, adopt: true)
            await model.load()
            assertHidden(model)
            assertNoProduct(await model.save())
            XCTAssertTrue(repo.adoptions.isEmpty)
        }
    }

    func testUnavailableOrDuplicateTaxProfilesCannotAuthorizeSave() async {
        for profiles in [[], [ProductFormFixture.tax(enabled: false)], [ProductFormFixture.tax(), ProductFormFixture.tax()]] {
            let repo = ProductFormAccessRepository()
            repo.profiles = profiles
            let model = form(repo)
            await model.load()
            XCTAssertFalse(model.canSave)
            assertNoProduct(await model.save())
            XCTAssertTrue(repo.updates.isEmpty)
        }
    }

    func testSaveRequiresOwnReadAndValidDraft() async {
        let repo = ProductFormAccessRepository()
        let model = form(repo, adopt: true)
        model.price = "12.00"
        assertNoProduct(await model.save())
        await model.load()
        XCTAssertFalse(model.canSave)
        model.price = "12,00"
        XCTAssertTrue(model.canSave)
        XCTAssertEqual(model.normalizedPrice, "12.00")
    }

    func testPreflightDenialStopsAdoptAndUpdateBeforeCommand() async {
        for adopt in [false, true] {
            for taxStage in [false, true] {
                let repo = ProductFormAccessRepository()
                let model = form(repo, adopt: adopt)
                await model.load()
                model.price = "12.00"
                if taxStage { repo.taxError = denial(403) }
                else if adopt { repo.masterError = denial(403) }
                else { repo.productsError = denial(403) }
                assertNoProduct(await model.save())
                XCTAssertTrue(repo.adoptions.isEmpty)
                XCTAssertTrue(repo.updates.isEmpty)
                assertHidden(model)
            }
        }
    }

    func testChangedSourceBeforeWriteRequiresAnotherReview() async {
        for adopt in [false, true] {
            let repo = ProductFormAccessRepository()
            let model = form(repo, adopt: adopt)
            await model.load()
            model.price = "12.00"
            if adopt { repo.masters = [ProductFormFixture.master(name: "Changed master")] }
            else { repo.products = [ProductFormFixture.product(amount: "99.00")] }
            assertNoProduct(await model.save())
            XCTAssertTrue(repo.adoptions.isEmpty)
            XCTAssertTrue(repo.updates.isEmpty)
            assertHidden(model)
        }
    }

    func testChangedOrRemovedSelectedTaxProfilePreventsCommand() async {
        for profiles in [[], [ProductFormFixture.tax(label: "Changed profile")], [ProductFormFixture.tax(internalOnly: true)]] {
            let repo = ProductFormAccessRepository()
            let model = form(repo)
            await model.load()
            repo.profiles = profiles
            assertNoProduct(await model.save())
            XCTAssertTrue(repo.updates.isEmpty)
            assertHidden(model)
        }
    }

    func testSuccessfulCommandsPublishOnlyMatchingPostReadAndPreserveBodies() async {
        for adopt in [false, true] {
            let repo = ProductFormAccessRepository()
            let model = form(repo, adopt: adopt)
            await model.load()
            model.price = "12,50"
            model.name = " Local name "
            model.code = " LOCAL "
            model.description = " Note "
            let result = await model.save()
            XCTAssertEqual(result, repo.products.first)
            XCTAssertTrue(model.canPublish(tryUnwrapProduct(result)))
            XCTAssertEqual(repo.calls.last, "products")
            if adopt {
                XCTAssertEqual(repo.adoptions.first?.masterCatalogItemId, "master-1")
                XCTAssertEqual(repo.adoptions.first?.branchId, "branch-1")
                XCTAssertEqual(repo.adoptions.first?.activityId, "activity-1")
                XCTAssertEqual(repo.adoptions.first?.localName, "Local name")
                XCTAssertEqual(repo.adoptions.first?.localCode, "LOCAL")
                XCTAssertEqual(repo.adoptions.first?.price.amount, "12.50")
            } else {
                XCTAssertEqual(repo.updates.first?.name, "Local name")
                XCTAssertEqual(repo.updates.first?.description, "Note")
                XCTAssertEqual(repo.updates.first?.code, "LOCAL")
                XCTAssertEqual(repo.updates.first?.price?.amount, "12.50")
                XCTAssertNil(repo.updates.first?.category)
            }
        }
    }

    func testWrongReceiptIdentityOrMasterCannotConfirmCommand() async {
        for adopt in [false, true] {
            let repo = ProductFormAccessRepository()
            let model = form(repo, adopt: adopt)
            await model.load()
            model.price = "12.00"
            repo.receiptOverride = ProductFormFixture.product(id: "wrong", masterId: "wrong-master")
            let reads = repo.calls.filter { $0 == "products" }.count
            assertNoProduct(await model.save())
            XCTAssertEqual(repo.calls.filter { $0 == "products" }.count, reads + (adopt ? 0 : 1))
            assertHidden(model)
        }
    }

    func testPostReadFailureOrMissingProductLeavesCommandUnconfirmed() async {
        for denied in [false, true] {
            let repo = ProductFormAccessRepository()
            let model = form(repo)
            await model.load()
            if denied { repo.errorAfterCommand = denial(403) }
            else { repo.postProducts = [] }
            assertNoProduct(await model.save())
            XCTAssertEqual(repo.updates.count, 1)
            assertHidden(model)
            assertNoProduct(await model.save())
            XCTAssertEqual(repo.updates.count, 1)
        }
    }

    func testCommandDenialsConcealBothModesAndNotifyParent() async {
        for adopt in [false, true] {
            for error in [APIError.missingAccessToken, denial(401), denial(403)] {
                let repo = ProductFormAccessRepository()
                var denials = 0
                let model = form(repo, adopt: adopt, onDenied: { _ in denials += 1 })
                await model.load()
                model.price = "12.00"
                repo.commandError = error
                assertNoProduct(await model.save())
                XCTAssertEqual(denials, 1)
                assertHidden(model)
            }
        }
    }

    func testGenericCommandFailureDoesNotLeakDetailsOrAutomaticallyRetry() async {
        let repo = ProductFormAccessRepository()
        let model = form(repo)
        await model.load()
        repo.commandError = .transport("INTERNAL_ERROR_SENTINEL")
        assertNoProduct(await model.save())
        assertHidden(model)
        XCTAssertFalse(model.errorMessage?.contains("INTERNAL_ERROR_SENTINEL") == true)
        XCTAssertEqual(repo.updates.count, 1)
    }

    func testCancelledLoadCannotPublishEvenIfRepositoryReturnsSuccessfully() async {
        let repo = ProductFormAccessRepository()
        let gate = ProductFormGate<BusinessTaxProfilesResponse>()
        repo.pendingTax = { try await gate.wait() }
        let model = form(repo)
        let task = Task { await model.load() }
        await gate.waitForEntry()
        task.cancel()
        gate.release(.success(.init(profiles: repo.profiles)))
        await task.value
        assertHidden(model)
        XCTAssertEqual(repo.calls, ["tax"])
    }

    func testLateLoadSuccessCannotReplaceNewerOwnRead() async {
        let repo = ProductFormAccessRepository()
        let gate = ProductFormGate<BusinessProductsResponse>()
        repo.pendingProducts = { try await gate.wait() }
        let model = form(repo)
        let task = Task { await model.load() }
        await gate.waitForEntry()
        await model.load()
        gate.release(.success(.init(products: [ProductFormFixture.product(name: "Late product")])) )
        await task.value
        XCTAssertEqual(model.productTitle, "Current product")
    }

    func testLateLoadDenialCannotRevokeNewerSuccessfulRead() async {
        let repo = ProductFormAccessRepository()
        let gate = ProductFormGate<BusinessProductsResponse>()
        repo.pendingProducts = { try await gate.wait() }
        var denials = 0
        let model = form(repo, onDenied: { _ in denials += 1 })
        let task = Task { await model.load() }
        await gate.waitForEntry()
        await model.load()
        gate.release(.failure(denial(403)))
        await task.value
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertEqual(denials, 0)
    }

    func testDraftEditDuringPreflightPreventsCommand() async {
        let repo = ProductFormAccessRepository()
        let model = form(repo)
        await model.load()
        let gate = ProductFormGate<BusinessTaxProfilesResponse>()
        repo.pendingTax = { try await gate.wait() }
        let task = Task { await model.save() }
        await gate.waitForEntry()
        model.name = "New draft"
        gate.release(.success(.init(profiles: repo.profiles)))
        assertNoProduct(await task.value)
        XCTAssertTrue(repo.updates.isEmpty)
        assertHidden(model)
    }

    func testCloseOrParentContextChangeRejectsInFlightRead() async {
        for close in [false, true] {
            let repo = ProductFormAccessRepository()
            let gate = ProductFormGate<BusinessProductsResponse>()
            repo.pendingProducts = { try await gate.wait() }
            var contextCurrent = true
            let model = form(repo, context: { contextCurrent })
            let task = Task { await model.load() }
            await gate.waitForEntry()
            if close { model.invalidateContext() } else { contextCurrent = false }
            gate.release(.success(.init(products: repo.products)))
            await task.value
            assertHidden(model)
        }
    }

    func testCloseOrCancellationDuringCommandCannotStartPostReadOrPublish() async {
        for close in [false, true] {
            let repo = ProductFormAccessRepository()
            let model = form(repo)
            await model.load()
            let gate = ProductFormGate<BusinessProductMutationResponse>()
            repo.pendingCommand = { try await gate.wait() }
            let task = Task { await model.save() }
            await gate.waitForEntry()
            let calls = repo.calls.count
            if close { model.invalidateContext() } else { task.cancel() }
            gate.release(.success(.init(product: ProductFormFixture.product(), catalogRevision: nil)))
            assertNoProduct(await task.value)
            XCTAssertEqual(repo.calls.count, calls)
            assertHidden(model)
        }
    }

    func testPendingSaveCannotBeDuplicatedAfterClearingForm() async {
        let repo = ProductFormAccessRepository()
        let model = form(repo)
        await model.load()
        let gate = ProductFormGate<BusinessProductMutationResponse>()
        repo.pendingCommand = { try await gate.wait() }
        let task = Task { await model.save() }
        await gate.waitForEntry()
        model.clearSensitiveProjections()
        XCTAssertTrue(model.isSaving)
        assertNoProduct(await model.save())
        await model.load()
        XCTAssertEqual(repo.updates.count, 1)
        gate.release(.success(.init(product: ProductFormFixture.product(), catalogRevision: nil)))
        assertNoProduct(await task.value)
    }

    func testSuccessfulFormCannotSendSameCommandAgain() async {
        let repo = ProductFormAccessRepository()
        let model = form(repo)
        await model.load()
        _ = await model.save()
        assertNoProduct(await model.save())
        XCTAssertEqual(repo.updates.count, 1)
    }

    func testCallbackCannotPublishAfterParentContextIsLost() async {
        let repo = ProductFormAccessRepository()
        var contextCurrent = true
        let model = form(repo, context: { contextCurrent })
        await model.load()
        let saved = tryUnwrapProduct(await model.save())
        XCTAssertTrue(model.canPublish(saved))
        contextCurrent = false
        XCTAssertFalse(model.canPublish(saved))
        assertHidden(model)
    }

    func testRealRepositoryPreservesRoutesHeadersBodiesAndPostRead() async throws {
        for adopt in [false, true] {
            let client = ProductFormAPIClient()
            let model = apiForm(client, adopt: adopt)
            await model.load()
            model.price = "12,50"
            model.name = "Updated name"
            let saved = await model.save()
            XCTAssertNotNil(saved)
            let calls = client.recorded()
            XCTAssertEqual(calls.map(\.method), ["GET", "GET", "GET", "GET", adopt ? "POST" : "PATCH", "GET"])
            XCTAssertTrue(calls.allSatisfy { $0.headers[BusinessHeaders.organizationId] == "org-1" })
            let command = try XCTUnwrap(calls.first(where: { $0.method != "GET" }))
            XCTAssertEqual(command.path, adopt ? "/api/v1/business/products/adopt" : "/api/v1/business/products/product-1")
            XCTAssertEqual(command.headers[BusinessHeaders.branchId], "branch-1")
            XCTAssertEqual(command.headers[BusinessHeaders.activityId], "activity-1")
            XCTAssertNil(command.headers[BusinessHeaders.catalogRevision])
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(command.body)) as? [String: Any])
            XCTAssertEqual((body["price"] as? [String: Any])?["amount"] as? String, "12.50")
            XCTAssertEqual(body["taxProfileCode"] as? String, "tax-main")
            XCTAssertEqual(calls.last?.path, "/api/v1/business/products")
            XCTAssertEqual(calls.last?.query["status"], "all")
            XCTAssertEqual(calls.last?.headers[BusinessHeaders.catalogRevision], "catalog-1")
        }
    }

    func testRealRepositoryCommandDenialsCannotConfirmEitherMode() async {
        for adopt in [false, true] {
            let client = ProductFormAPIClient(errorMethod: adopt ? "POST" : "PATCH", error: denial(403))
            let model = apiForm(client, adopt: adopt)
            await model.load()
            model.price = "12.00"
            assertNoProduct(await model.save())
            assertHidden(model)
            XCTAssertEqual(client.recorded().count, 5)
        }
    }

    func testMasterStartsWithoutCachedProfilesRowsOrCounts() async {
        let model = master(ProductFormAccessRepository())
        XCTAssertFalse(model.hasLoaded)
        XCTAssertTrue(model.taxProfiles.isEmpty)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertEqual(model.adoptableCount, 0)
        XCTAssertFalse(model.canAdopt("master-1", generation: model.accessGeneration))
    }

    func testMasterPublishesCollectionsAndCountsOnlyAfterBothReads() async {
        let repo = ProductFormAccessRepository()
        repo.masters = [ProductFormFixture.master(), ProductFormFixture.master(id: "adopted", adopted: true), ProductFormFixture.master(id: "blocked", status: "BLOCKED")]
        let model = master(repo)
        await model.search()
        XCTAssertTrue(model.hasLoaded)
        XCTAssertEqual(model.adoptableCount, 1)
        XCTAssertEqual(model.alreadyAdoptedCount, 1)
        XCTAssertEqual(model.blockedCount, 1)
        XCTAssertEqual(model.taxProfiles.count, 1)
        XCTAssertTrue(model.canAdopt("master-1", generation: model.accessGeneration))
    }

    func testMasterDenialAtEitherReadConcealsRowsAndNotifiesParent() async {
        for taxStage in [false, true] {
            let repo = ProductFormAccessRepository()
            var denials = 0
            let model = master(repo, onDenied: { _ in denials += 1 })
            await model.search()
            if taxStage { repo.taxError = denial(403) } else { repo.masterError = denial(403) }
            await model.search()
            XCTAssertFalse(model.hasLoaded)
            XCTAssertTrue(model.items.isEmpty)
            XCTAssertTrue(model.taxProfiles.isEmpty)
            XCTAssertEqual(model.adoptableCount, 0)
            XCTAssertEqual(denials, 1)
        }
    }

    func testMasterFailedReadIsRetriedByLoadIfNeeded() async {
        let repo = ProductFormAccessRepository()
        repo.masterError = .transport("INTERNAL_ERROR_SENTINEL")
        let model = master(repo)
        await model.loadIfNeeded()
        XCTAssertFalse(model.hasLoaded)
        XCTAssertFalse(model.errorMessage?.contains("INTERNAL_ERROR_SENTINEL") == true)
        repo.masterError = nil
        await model.loadIfNeeded()
        XCTAssertTrue(model.hasLoaded)
        XCTAssertEqual(repo.calls, ["tax", "master", "tax", "master"])
    }

    func testMasterNewSearchConcealsOldRowsWithoutPartialTaxPublication() async {
        let repo = ProductFormAccessRepository()
        let model = master(repo)
        await model.search()
        let gate = ProductFormGate<BusinessMasterCatalogItemsResponse>()
        repo.pendingMaster = { try await gate.wait() }
        let task = Task { await model.search() }
        await gate.waitForEntry()
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertTrue(model.taxProfiles.isEmpty)
        XCTAssertFalse(model.hasLoaded)
        gate.release(.success(.init(items: repo.masters)))
        await task.value
        XCTAssertTrue(model.hasLoaded)
    }

    func testMasterChangedQueryRejectsLateSuccessAndDenial() async {
        for denied in [false, true] {
            let repo = ProductFormAccessRepository()
            let gate = ProductFormGate<BusinessMasterCatalogItemsResponse>()
            repo.pendingMaster = { try await gate.wait() }
            var denials = 0
            let model = master(repo, onDenied: { _ in denials += 1 })
            let task = Task { await model.search() }
            await gate.waitForEntry()
            model.query = "new query"
            repo.masters = [ProductFormFixture.master(id: "new-master")]
            await model.search()
            gate.release(denied ? .failure(denial(403)) : .success(.init(items: [ProductFormFixture.master()])))
            await task.value
            XCTAssertEqual(model.items.map(\.id), ["new-master"])
            XCTAssertEqual(denials, 0)
        }
    }

    func testMasterSuspensionDiscardsPendingReadAndPreventsBackgroundRequests() async {
        let repo = ProductFormAccessRepository()
        let gate = ProductFormGate<BusinessMasterCatalogItemsResponse>()
        repo.pendingMaster = { try await gate.wait() }
        let model = master(repo)
        let task = Task { await model.search() }
        await gate.waitForEntry()
        model.suspend()
        await model.search()
        XCTAssertEqual(repo.calls.count, 2)
        gate.release(.success(.init(items: repo.masters)))
        await task.value
        XCTAssertFalse(model.hasLoaded)
        await model.resume()
        XCTAssertTrue(model.hasLoaded)
    }

    func testMasterInvalidatedContextCannotRebindAndRecoverOldInstance() async {
        let repo = ProductFormAccessRepository()
        let model = master(repo)
        await model.search()
        model.invalidateContext()
        await model.search()
        await model.resume()
        XCTAssertEqual(repo.calls.count, 2)
        XCTAssertFalse(model.hasLoaded)
        XCTAssertTrue(model.items.isEmpty)
    }

    func testMasterSelectionGenerationExpiresAfterFilterChangeOrNewRead() async {
        let repo = ProductFormAccessRepository()
        let model = master(repo)
        await model.search()
        let generation = model.accessGeneration
        model.selectedType = "SERVICE"
        XCTAssertFalse(model.canAdopt("master-1", generation: generation))
        await model.search()
        XCTAssertFalse(model.canAdopt("master-1", generation: generation))
        XCTAssertTrue(model.canAdopt("master-1", generation: model.accessGeneration))
    }

    func testFormDenialPropagatesThroughMasterToRealProductsParent() async {
        let repo = ProductFormAccessRepository()
        let parent = ProductsListViewModel(organizationId: "org-1", branchId: "branch-1", activityId: "activity-1",
            catalogRevision: "catalog-1", repository: repo, inventoryRepository: PreviewInventoryRepository(), effectivePermissions: ["business.full_access"])
        await parent.load()
        let parentGeneration = parent.accessGeneration
        let catalog = master(repo, context: { parent.accessGeneration == parentGeneration && !parent.isAccessDenied },
            onDenied: { _ = parent.recordAccessFailure($0) })
        await catalog.search()
        let generation = catalog.accessGeneration
        let model = form(repo, adopt: true, context: { catalog.canAdopt("master-1", generation: generation) },
            onDenied: { _ = catalog.recordAccessFailure($0) })
        await model.load()
        model.price = "12.00"
        repo.commandError = denial(403)
        assertNoProduct(await model.save())
        XCTAssertTrue(parent.products.isEmpty)
        XCTAssertTrue(parent.taxProfiles.isEmpty)
        XCTAssertTrue(catalog.items.isEmpty)
        assertHidden(model)
        repo.commandError = nil
        await parent.load()
        XCTAssertFalse(catalog.contextIsCurrent)
        XCTAssertFalse(model.contextIsCurrent)
    }

    func testMalformedMasterRowsOrTaxCodesCannotCountAsLoaded() async {
        let repo = ProductFormAccessRepository()
        let model = master(repo)
        repo.masters = [ProductFormFixture.master(), ProductFormFixture.master()]
        await model.search()
        XCTAssertFalse(model.hasLoaded)
        repo.masters = [ProductFormFixture.master()]
        repo.profiles = [ProductFormFixture.tax(code: " ")]
        await model.search()
        XCTAssertFalse(model.hasLoaded)
        XCTAssertTrue(model.items.isEmpty)
    }

    func testMasterEmptySuccessfulReadDiffersFromDeniedRead() async {
        let repo = ProductFormAccessRepository()
        repo.masters = []
        let model = master(repo)
        await model.search()
        XCTAssertTrue(model.hasLoaded)
        XCTAssertTrue(model.items.isEmpty)
        repo.masterError = .missingAccessToken
        await model.search()
        XCTAssertFalse(model.hasLoaded)
        XCTAssertTrue(model.items.isEmpty)
    }

    private func form(_ repo: ProductFormAccessRepository, adopt: Bool = false, permissions: Set<String> = ["business.full_access"],
        ids: [String] = ["org-1", "branch-1", "activity-1"], context: @escaping () -> Bool = { true }, onDenied: @escaping (APIError) -> Void = { _ in }) -> ProductFormViewModel {
        .init(mode: adopt ? .adopt(ProductFormFixture.master()) : .edit(ProductFormFixture.product()),
            organizationId: ids[0], branchId: ids[1], activityId: ids[2], repository: repo, taxProfiles: [ProductFormFixture.tax()],
            effectivePermissions: permissions, catalogRevision: "catalog-1", isContextCurrent: context, onAccessDenied: onDenied)
    }
    private func master(_ repo: ProductFormAccessRepository, context: @escaping () -> Bool = { true }, onDenied: @escaping (APIError) -> Void = { _ in }) -> MasterCatalogAdoptionViewModel {
        .init(organizationId: "org-1", branchId: "branch-1", activityId: "activity-1", repository: repo, taxProfiles: [ProductFormFixture.tax()],
            effectivePermissions: ["business.full_access"], catalogRevision: "catalog-1", isContextCurrent: context, onAccessDenied: onDenied)
    }
    private func apiForm(_ client: ProductFormAPIClient, adopt: Bool) -> ProductFormViewModel {
        .init(mode: adopt ? .adopt(ProductFormFixture.master()) : .edit(ProductFormFixture.product()), organizationId: "org-1", branchId: "branch-1",
            activityId: "activity-1", repository: ProductsAPIRepository(apiClient: client), taxProfiles: [], effectivePermissions: ["business.full_access"],
            catalogRevision: "catalog-1", isContextCurrent: { true }, onAccessDenied: { _ in })
    }
    private func denial(_ status: Int) -> APIError { .server(statusCode: status, code: nil, message: "INTERNAL_ERROR_SENTINEL", requestId: nil) }
    private func assertNoProduct(_ value: BusinessProduct?, file: StaticString = #filePath, line: UInt = #line) { XCTAssertNil(value, file: file, line: line) }
    private func tryUnwrapProduct(_ value: BusinessProduct?, file: StaticString = #filePath, line: UInt = #line) -> BusinessProduct {
        XCTAssertNotNil(value, file: file, line: line)
        return value ?? ProductFormFixture.product(id: "missing-result")
    }
    private func assertHidden(_ model: ProductFormViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertFalse(model.canSave, file: file, line: line)
        XCTAssertNil(model.productTitle, file: file, line: line)
        XCTAssertNil(model.masterName, file: file, line: line)
        XCTAssertNil(model.masterSubtitle, file: file, line: line)
        XCTAssertTrue(model.taxProfiles.isEmpty, file: file, line: line)
    }
}

private enum ProductFormFixture {
    static func product(id: String = "product-1", name: String = "Current product", amount: String = "10.00", masterId: String = "master-1") -> BusinessProduct {
        .init(id: id, name: name, sku: "SKU-1", type: "PRODUCT", status: "ACTIVE", masterCatalogItemId: masterId,
            price: .init(amount: amount, currency: "USD"), taxProfileCode: "tax-main")
    }
    static func master(id: String = "master-1", name: String = "Master product", status: String = "ACTIVE", adopted: Bool = false,
        existingId: String? = nil, canAdopt: Bool = true) -> BusinessMasterCatalogItem {
        .init(id: id, name: name, defaultTaxProfileCode: "tax-main", masterStatus: status, alreadyAdopted: adopted,
            existingBusinessProductId: existingId, canAdopt: canAdopt)
    }
    static func tax(code: String = "tax-main", label: String = "Server profile", enabled: Bool = true, internalOnly: Bool = false) -> BusinessTaxProfile {
        .init(code: code, displayName: label, enabled: enabled, defaultForProducts: true, internalOnly: internalOnly)
    }
}

@MainActor
private final class ProductFormAccessRepository: ProductsRepository {
    var calls: [String] = []
    var profiles = [ProductFormFixture.tax()]
    var products = [ProductFormFixture.product()]
    var masters = [ProductFormFixture.master()]
    var adoptions: [BusinessProductAdoptRequest] = []
    var updates: [BusinessProductPatchRequest] = []
    var taxError: APIError?
    var productsError: APIError?
    var masterError: APIError?
    var commandError: APIError?
    var errorAfterCommand: APIError?
    var postProducts: [BusinessProduct]?
    var receiptOverride: BusinessProduct?
    var pendingTax: (() async throws -> BusinessTaxProfilesResponse)?
    var pendingProducts: (() async throws -> BusinessProductsResponse)?
    var pendingMaster: (() async throws -> BusinessMasterCatalogItemsResponse)?
    var pendingCommand: (() async throws -> BusinessProductMutationResponse)?
    func listTaxProfiles(organizationId: String) async throws -> BusinessTaxProfilesResponse {
        calls.append("tax")
        if let pendingTax { self.pendingTax = nil; return try await pendingTax() }
        if let taxError { throw taxError }
        return .init(profiles: profiles, defaultProductTaxProfileCode: "tax-main")
    }
    func listProducts(organizationId: String, branchId: String, activityId: String, catalogRevision: String, query: String, status: String?, limit: Int) async throws -> BusinessProductsResponse {
        calls.append("products")
        if let pendingProducts { self.pendingProducts = nil; return try await pendingProducts() }
        if let productsError { throw productsError }
        return .init(products: products)
    }
    func searchMasterCatalogItems(organizationId: String, branchId: String, activityId: String, query: String, type: String?, limit: Int) async throws -> BusinessMasterCatalogItemsResponse {
        calls.append("master")
        if let pendingMaster { self.pendingMaster = nil; return try await pendingMaster() }
        if let masterError { throw masterError }
        return .init(items: masters)
    }
    func adoptProduct(organizationId: String, branchId: String, activityId: String, request: BusinessProductAdoptRequest) async throws -> BusinessProductMutationResponse {
        calls.append("adopt"); adoptions.append(request)
        return try await command(ProductFormFixture.product(id: "created-1", name: request.localName ?? "Master product", amount: request.price.amount))
    }
    func updateProduct(organizationId: String, branchId: String, activityId: String, productId: String, request: BusinessProductPatchRequest) async throws -> BusinessProductMutationResponse {
        calls.append("update"); updates.append(request)
        return try await command(ProductFormFixture.product(id: productId, name: request.name ?? "Current product", amount: request.price?.amount ?? "10.00"))
    }
    private func command(_ value: BusinessProduct) async throws -> BusinessProductMutationResponse {
        if let pendingCommand { self.pendingCommand = nil; return try await pendingCommand() }
        if let commandError { throw commandError }
        let result = receiptOverride ?? value
        products = postProducts ?? [result]
        productsError = errorAfterCommand
        return .init(product: result, catalogRevision: nil)
    }
    func deactivateProduct(organizationId: String, productId: String, reason: String) async throws -> BusinessProductMutationResponse {
        throw APIError.transport("Unexpected status command")
    }
    func activateProduct(organizationId: String, productId: String, reason: String) async throws -> BusinessProductMutationResponse {
        throw APIError.transport("Unexpected status command")
    }
}

@MainActor
private final class ProductFormGate<Value: Sendable> {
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
        XCTFail("Product request did not start", file: file, line: line)
    }
}

private final class ProductFormAPIClient: APIClient, @unchecked Sendable {
    struct Call: Sendable {
        let method: String; let path: String; let headers: [String: String]; let query: [String: String]; let body: Data?
    }
    private let lock = NSLock()
    private var calls: [Call] = []
    private var product = ProductFormFixture.product()
    private let errorMethod: String?
    private let error: APIError?
    init(errorMethod: String? = nil, error: APIError? = nil) { self.errorMethod = errorMethod; self.error = error }
    func recorded() -> [Call] { lock.lock(); defer { lock.unlock() }; return calls }
    private func response(for call: Call) throws -> Any {
        lock.lock(); defer { lock.unlock() }
        calls.append(call)
        if call.method == errorMethod, let error { throw error }
        if call.path == BusinessProductsRoutes.taxProfiles { return BusinessTaxProfilesResponse(profiles: [ProductFormFixture.tax()]) }
        if call.path == BusinessProductsRoutes.masterItems { return BusinessMasterCatalogItemsResponse(items: [ProductFormFixture.master()]) }
        if call.method == "GET" { return BusinessProductsResponse(products: [product]) }
        product = ProductFormFixture.product(id: call.method == "POST" ? "created-1" : "product-1", name: "Updated name", amount: "12.50")
        return BusinessProductMutationResponse(product: product, catalogRevision: nil)
    }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        let call = Call(method: request.method.rawValue, path: request.path, headers: request.headers,
            query: Dictionary(uniqueKeysWithValues: request.queryItems.compactMap { item in item.value.map { (item.name, $0) } }), body: request.body)
        guard let result = try response(for: call) as? Response else { throw APIError.decodingFailed("Controlled response type mismatch") }
        return result
    }
}
