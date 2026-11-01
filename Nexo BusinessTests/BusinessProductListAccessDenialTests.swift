import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessProductListAccessDenialTests: XCTestCase {
    func testInjectedCacheCannotAuthorizePresentationOrSelection() {
        let model = list(ProductListReadRepository())
        model.products = [row()]; model.taxProfiles = [tax()]; model.successMessage = "Old success"
        hidden(model)
        XCTAssertFalse(model.canSelect(row()))
    }

    func testReadRequiresExplicitPermission() async {
        for permissions in [Set<String>(), Set(["*"]), Set(["products.view"])] {
            let repo = ProductListReadRepository(); let model = list(repo, permissions: permissions)
            await model.load(); hidden(model)
            XCTAssertTrue(model.isAccessDenied); XCTAssertEqual(repo.taxCalls, 0); XCTAssertTrue(repo.calls.isEmpty)
        }
    }

    func testReadRequiresAllFourContextValues() async {
        for index in 0..<4 {
            var ids = ["org-1", "branch-1", "activity-1", "catalog-1"]; ids[index] = " "
            let repo = ProductListReadRepository(); let model = list(repo, ids: ids)
            await model.load(); hidden(model); XCTAssertEqual(repo.taxCalls, 0)
        }
    }

    func testOwnReadUsesCapturedScopeFilterAndExistingLimit() async {
        let repo = ProductListReadRepository(); let model = list(repo)
        model.query = "cuy"; model.filter = .disabled
        await model.load()
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(repo.taxCalls, 1)
        XCTAssertEqual(repo.calls.count, 1)
        let call = repo.calls.first
        XCTAssertEqual(call?.organization, "org-1"); XCTAssertEqual(call?.branch, "branch-1")
        XCTAssertEqual(call?.activity, "activity-1"); XCTAssertEqual(call?.revision, "catalog-1")
        XCTAssertEqual(call?.query, "cuy"); XCTAssertEqual(call?.status, "disabled"); XCTAssertEqual(call?.limit, 100)
    }

    func testAuthorizedEmptyReadDiffersFromFailure() async {
        let repo = ProductListReadRepository(); repo.rows = []; let model = list(repo)
        await model.load(); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertTrue(model.visibleProducts.isEmpty)
        repo.productsError = .transport("Offline"); await model.load()
        hidden(model); XCTAssertNotNil(model.errorMessage); XCTAssertFalse(model.isAccessDenied)
    }

    func testMalformedProductRowsCannotPublish() async {
        for rows in [[row(), row()], [row(id: " ")], [row(name: " ")]] {
            let repo = ProductListReadRepository(); repo.rows = rows; let model = list(repo)
            await model.load(); hidden(model); XCTAssertNotNil(model.errorMessage)
        }
    }

    func testMalformedEligibleTaxCodesPreventProductRead() async {
        for profiles in [[tax(code: " ")], [tax(), tax()]] {
            let repo = ProductListReadRepository(); repo.profiles = profiles; let model = list(repo)
            await model.load(); hidden(model); XCTAssertTrue(repo.calls.isEmpty)
        }
    }

    func testOnlyEligibleTaxProfilesAndDefaultArePublished() async {
        let repo = ProductListReadRepository(); repo.profiles = [tax(), tax(code: "off", enabled: false),
            tax(code: "internal", internalOnly: true), tax(code: "other", canUse: false)]
        repo.defaultCode = "off"; let model = list(repo)
        await model.load(); XCTAssertEqual(model.visibleTaxProfiles.map(\.code), ["tax-1"])
        XCTAssertNil(model.defaultProductTaxProfileCode)
        repo.defaultCode = "tax-1"; await model.load(); XCTAssertEqual(model.defaultProductTaxProfileCode, "tax-1")
    }

    func testEveryReloadRevalidatesTaxAccess() async {
        let repo = ProductListReadRepository(); let model = list(repo); await model.load()
        repo.taxError = denial(403); await model.load()
        hidden(model); XCTAssertTrue(model.isAccessDenied); XCTAssertEqual(repo.taxCalls, 2)
        XCTAssertEqual(repo.calls.count, 1)
    }

    func testAuthorizationDenialAtEitherStageClearsCacheAndChildren() async {
        for error in [denial(401), denial(403), APIError.missingAccessToken] {
            for taxStage in [true, false] {
                let repo = ProductListReadRepository(); let model = list(repo); await model.load()
                model.editingProduct = row(); model.isShowingAdoption = true; model.successMessage = "Saved"
                if taxStage { repo.taxError = error } else { repo.productsError = error }
                await model.load(); hidden(model); XCTAssertTrue(model.isAccessDenied)
                XCTAssertTrue(model.products.isEmpty); XCTAssertTrue(model.taxProfiles.isEmpty)
                XCTAssertNil(model.editingProduct); XCTAssertFalse(model.isShowingAdoption)
            }
        }
    }

    func testTransportFailureRetainsLegacyCacheButHidesNativeProjection() async {
        let repo = ProductListReadRepository(); let model = list(repo); await model.load()
        repo.productsError = .transport("PRIVATE_RESPONSE_SENTINEL"); await model.load()
        XCTAssertEqual(model.products, [row()]); hidden(model)
        XCTAssertFalse(model.errorMessage?.contains("PRIVATE_RESPONSE_SENTINEL") ?? true)
    }

    func testQueryChangeImmediatelyExpiresReadAndSelections() async {
        let model = list(ProductListReadRepository()); await model.load(); let generation = model.accessGeneration
        model.editingProduct = row(); model.isShowingAdoption = true; model.query = "changed"
        hidden(model); XCTAssertTrue(model.products.isEmpty); XCTAssertNil(model.editingProduct)
        XCTAssertFalse(model.isShowingAdoption); XCTAssertFalse(model.canUseSnapshot(generation: generation))
    }

    func testFilterChangeImmediatelyExpiresRead() async {
        let model = list(ProductListReadRepository()); await model.load(); let generation = model.accessGeneration
        model.filter = .active; hidden(model); XCTAssertFalse(model.canUseSnapshot(generation: generation))
    }

    func testAssigningUnchangedFiltersPreservesCurrentRead() async {
        let model = list(ProductListReadRepository()); await model.load(); let generation = model.accessGeneration
        model.query = ""; model.filter = .all
        XCTAssertTrue(model.canUseSnapshot(generation: generation))
    }

    func testReloadConcealsDataAndExpiresEditorsWhileTaxIsPending() async {
        let repo = ProductListReadRepository(); let model = list(repo); await model.load()
        let generation = model.accessGeneration; model.editingProduct = row(); model.isShowingAdoption = true
        let gate = ProductListReadGate<BusinessTaxProfilesResponse>(); repo.pendingTax = { try await gate.value() }
        let task = Task { await model.load() }; await fulfillment(of: [gate.entered], timeout: 3)
        hidden(model); XCTAssertNil(model.editingProduct); XCTAssertFalse(model.isShowingAdoption)
        XCTAssertFalse(model.canUseSnapshot(generation: generation))
        gate.succeed(.init(profiles: [])); await task.value; XCTAssertTrue(model.hasAuthorizedRead)
    }

    func testNewReadSupersedesLateProductSuccess() async {
        let repo = ProductListReadRepository(); let model = list(repo)
        let gate = ProductListReadGate<BusinessProductsResponse>(); repo.pendingProducts = { try await gate.value() }
        let task = Task { await model.load() }; await fulfillment(of: [gate.entered], timeout: 3)
        repo.rows = [row(id: "new")]; await model.load()
        gate.succeed(.init(products: [row(id: "old")])); await task.value
        XCTAssertEqual(model.visibleProducts.map(\.id), ["new"]); XCTAssertFalse(model.isLoading)
    }

    func testLateDenialCannotRevokeReplacementRead() async {
        let repo = ProductListReadRepository(); let model = list(repo)
        let gate = ProductListReadGate<BusinessProductsResponse>(); repo.pendingProducts = { try await gate.value() }
        let task = Task { await model.load() }; await fulfillment(of: [gate.entered], timeout: 3)
        await model.load(); gate.fail(denial(403)); await task.value
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertFalse(model.isAccessDenied)
    }

    func testQueryChangeDuringTaxStopsDownstreamProductRead() async {
        let repo = ProductListReadRepository(); let model = list(repo)
        let gate = ProductListReadGate<BusinessTaxProfilesResponse>(); repo.pendingTax = { try await gate.value() }
        let task = Task { await model.load() }; await fulfillment(of: [gate.entered], timeout: 3)
        model.query = "new"; gate.succeed(.init(profiles: [])); await task.value
        hidden(model); XCTAssertTrue(repo.calls.isEmpty); XCTAssertFalse(model.isLoading)
    }

    func testFilterChangeDuringProductReadRejectsOldRows() async {
        let repo = ProductListReadRepository(); let model = list(repo)
        let gate = ProductListReadGate<BusinessProductsResponse>(); repo.pendingProducts = { try await gate.value() }
        let task = Task { await model.load() }; await fulfillment(of: [gate.entered], timeout: 3)
        model.filter = .disabled; gate.succeed(.init(products: [row()])); await task.value
        hidden(model); XCTAssertFalse(model.isLoading)
    }

    func testCancellationDuringTaxStopsProductRequest() async {
        let repo = ProductListReadRepository(); let model = list(repo)
        let gate = ProductListReadGate<BusinessTaxProfilesResponse>(); repo.pendingTax = { try await gate.value() }
        let task = Task { await model.load() }; await fulfillment(of: [gate.entered], timeout: 3)
        task.cancel(); gate.succeed(.init(profiles: [])); await task.value
        hidden(model); XCTAssertTrue(repo.calls.isEmpty); XCTAssertFalse(model.isLoading)
    }

    func testCancellationDuringProductsPreventsPublication() async {
        let repo = ProductListReadRepository(); let model = list(repo)
        let gate = ProductListReadGate<BusinessProductsResponse>(); repo.pendingProducts = { try await gate.value() }
        let task = Task { await model.load() }; await fulfillment(of: [gate.entered], timeout: 3)
        task.cancel(); gate.succeed(.init(products: [row()])); await task.value
        hidden(model); XCTAssertFalse(model.isLoading)
    }

    func testAlreadyCancelledTaskDoesNotStartRead() async {
        let repo = ProductListReadRepository(); let model = list(repo)
        let task = Task { await model.load() }; task.cancel(); await task.value
        XCTAssertEqual(repo.taxCalls, 0); hidden(model)
    }

    func testSuspensionClearsSensitiveStateAndBlocksBackgroundReads() async {
        let repo = ProductListReadRepository(); let model = list(repo); model.query = "Private query"; await model.load()
        let generation = model.accessGeneration
        model.suspend(); hidden(model); XCTAssertEqual(model.query, ""); XCTAssertTrue(model.products.isEmpty)
        await model.load(); XCTAssertEqual(repo.taxCalls, 1)
        await model.resume(); XCTAssertEqual(repo.taxCalls, 2); XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertFalse(model.canUseSnapshot(generation: generation))
    }

    func testSuspensionRejectsPendingProductResponse() async {
        let repo = ProductListReadRepository(); let model = list(repo)
        let gate = ProductListReadGate<BusinessProductsResponse>(); repo.pendingProducts = { try await gate.value() }
        let task = Task { await model.load() }; await fulfillment(of: [gate.entered], timeout: 3)
        model.suspend(); gate.succeed(.init(products: [row()])); await task.value
        hidden(model); XCTAssertTrue(model.products.isEmpty)
    }

    func testInvalidatedContextCannotResume() async {
        let repo = ProductListReadRepository(); let model = list(repo); await model.load()
        model.invalidateContext(); await model.resume(); await model.load()
        hidden(model); XCTAssertTrue(model.isAccessDenied); XCTAssertEqual(repo.taxCalls, 1)
    }

    func testLegacyReplacementCannotClaimOwnRead() async {
        let model = list(ProductListReadRepository()); await model.load()
        XCTAssertTrue(model.replace(row(id: "receipt"), generation: model.accessGeneration)); hidden(model)
    }

    func testOldEditorCannotReplaceAfterSuspendAndResume() async {
        let model = list(ProductListReadRepository()); await model.load(); let generation = model.accessGeneration
        model.suspend(); await model.resume()
        XCTAssertFalse(model.replace(row(id: "old"), generation: generation))
        XCTAssertEqual(model.visibleProducts.map(\.id), ["product-1"])
    }

    func testCurrentChildDenialClearsList() async {
        let model = list(ProductListReadRepository()); await model.load()
        model.receiveChildDenial(generation: model.accessGeneration)
        hidden(model); XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.products.isEmpty)
    }

    func testOldChildDenialCannotRevokeNewRead() async {
        let model = list(ProductListReadRepository()); await model.load(); let generation = model.accessGeneration
        await model.load(); model.receiveChildDenial(generation: generation)
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertFalse(model.isAccessDenied)
    }

    func testChildCompletionTriggersOwnReadAndExpiresItsGeneration() async {
        let repo = ProductListReadRepository(); let model = list(repo); await model.load(); let generation = model.accessGeneration
        repo.rows = [row(id: "server-current")]; await model.reloadAfterChild(generation: generation)
        XCTAssertEqual(model.visibleProducts.map(\.id), ["server-current"]); XCTAssertEqual(repo.taxCalls, 2)
        XCTAssertFalse(model.canUseSnapshot(generation: generation))
    }

    func testStaleChildCompletionDoesNotRequestOrPublish() async {
        let repo = ProductListReadRepository(); let model = list(repo); await model.load(); let generation = model.accessGeneration
        model.query = "changed"; await model.reloadAfterChild(generation: generation)
        hidden(model); XCTAssertEqual(repo.taxCalls, 1)
    }

    func testChildReloadFailureDoesNotPresentOldRowsAsCurrent() async {
        let repo = ProductListReadRepository(); let model = list(repo); await model.load()
        repo.productsError = .transport("Offline"); await model.reloadAfterChild(generation: model.accessGeneration)
        hidden(model); XCTAssertNotNil(model.errorMessage)
    }

    func testSelectionRequiresExactCurrentRow() async {
        let model = list(ProductListReadRepository()); await model.load()
        XCTAssertTrue(model.canSelect(row())); XCTAssertFalse(model.canSelect(row(name: "Stale name")))
        XCTAssertFalse(model.canSelect(row(id: "foreign")))
    }

    func testTaxAndProductsArePublishedTogetherAfterProductsComplete() async {
        let repo = ProductListReadRepository(); let model = list(repo)
        let gate = ProductListReadGate<BusinessProductsResponse>(); repo.pendingProducts = { try await gate.value() }
        let task = Task { await model.load() }; await fulfillment(of: [gate.entered], timeout: 3)
        hidden(model); gate.succeed(.init(products: [row()])); await task.value
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(model.visibleTaxProfiles, [tax()])
    }

    func testRealRepositoryRetainsExistingReadHeadersQueriesAndMethods() async {
        let client = ProductListReadClient(); let model = list(ProductsAPIRepository(apiClient: client))
        model.query = "cuy"; model.filter = .active; await model.load()
        XCTAssertTrue(model.hasAuthorizedRead)
        let calls = client.recorded(); XCTAssertEqual(calls.count, 2)
        guard calls.count == 2 else { return }
        XCTAssertEqual(calls.map(\.method), ["GET", "GET"]); XCTAssertTrue(calls.allSatisfy { $0.body == nil })
        XCTAssertEqual(calls[0].path, "/api/v1/business/tax-profiles")
        XCTAssertEqual(calls[0].headers, [BusinessHeaders.organizationId: "org-1"])
        XCTAssertEqual(calls[0].query, ["usage": "products"])
        XCTAssertEqual(calls[1].path, "/api/v1/business/products")
        XCTAssertEqual(calls[1].headers, [BusinessHeaders.organizationId: "org-1", BusinessHeaders.branchId: "branch-1",
            BusinessHeaders.activityId: "activity-1", BusinessHeaders.catalogRevision: "catalog-1"])
        XCTAssertEqual(calls[1].query, ["branchId": "branch-1", "activityId": "activity-1", "q": "cuy", "status": "active", "limit": "100"])
    }

    func testRealRepositoryDenialsAtBothStagesConcealPresentation() async {
        for path in ["/api/v1/business/tax-profiles", "/api/v1/business/products"] {
            let client = ProductListReadClient(deniedPath: path); let model = list(ProductsAPIRepository(apiClient: client))
            await model.load(); hidden(model); XCTAssertTrue(model.isAccessDenied)
            XCTAssertTrue(client.recorded().allSatisfy { $0.method == "GET" })
        }
    }

    private func list(_ repository: any ProductsRepository, permissions: Set<String> = ["business.full_access"],
        ids: [String] = ["org-1", "branch-1", "activity-1", "catalog-1"]) -> ProductsListViewModel {
        .init(organizationId: ids[0], branchId: ids[1], activityId: ids[2], catalogRevision: ids[3],
            repository: repository, inventoryRepository: PreviewInventoryRepository(), effectivePermissions: permissions)
    }
    private func row(id: String = "product-1", name: String = "Current product") -> BusinessProduct { .init(id: id, name: name) }
    private func tax(code: String = "tax-1", enabled: Bool = true, internalOnly: Bool = false, canUse: Bool = true) -> BusinessTaxProfile {
        .init(code: code, displayName: "Tax", enabled: enabled, canUseForProducts: canUse, internalOnly: internalOnly)
    }
    private func denial(_ code: Int) -> APIError { .server(statusCode: code, code: nil, message: "PRIVATE_RESPONSE_SENTINEL", requestId: nil) }
    private func hidden(_ model: ProductsListViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertTrue(model.visibleProducts.isEmpty, file: file, line: line)
        XCTAssertTrue(model.visibleTaxProfiles.isEmpty, file: file, line: line)
        XCTAssertNil(model.visibleSuccessMessage, file: file, line: line)
        XCTAssertFalse(model.canOpenChildren, file: file, line: line)
    }
}

@MainActor
private final class ProductListReadRepository: ProductsRepository {
    struct Call { let organization: String; let branch: String; let activity: String; let revision: String; let query: String; let status: String?; let limit: Int }
    var rows: [BusinessProduct] = [.init(id: "product-1", name: "Current product")]
    var profiles: [BusinessTaxProfile] = [.init(code: "tax-1", displayName: "Tax")]
    var defaultCode: String?
    var taxCalls = 0
    var calls: [Call] = []
    var taxError: APIError?
    var productsError: APIError?
    var pendingTax: (() async throws -> BusinessTaxProfilesResponse)?
    var pendingProducts: (() async throws -> BusinessProductsResponse)?
    func listTaxProfiles(organizationId: String) async throws -> BusinessTaxProfilesResponse {
        taxCalls += 1
        if let pendingTax { self.pendingTax = nil; return try await pendingTax() }
        if let taxError { throw taxError }
        return .init(profiles: profiles, defaultProductTaxProfileCode: defaultCode)
    }
    func listProducts(organizationId: String, branchId: String, activityId: String, catalogRevision: String, query: String, status: String?, limit: Int) async throws -> BusinessProductsResponse {
        calls.append(.init(organization: organizationId, branch: branchId, activity: activityId, revision: catalogRevision, query: query, status: status, limit: limit))
        if let pendingProducts { self.pendingProducts = nil; return try await pendingProducts() }
        if let productsError { throw productsError }
        return .init(products: rows)
    }
    func searchMasterCatalogItems(organizationId: String, branchId: String, activityId: String, query: String, type: String?, limit: Int) async throws -> BusinessMasterCatalogItemsResponse { throw APIError.transport("Unexpected read") }
    func adoptProduct(organizationId: String, branchId: String, activityId: String, request: BusinessProductAdoptRequest) async throws -> BusinessProductMutationResponse { throw APIError.transport("Unexpected write") }
    func updateProduct(organizationId: String, branchId: String, activityId: String, productId: String, request: BusinessProductPatchRequest) async throws -> BusinessProductMutationResponse { throw APIError.transport("Unexpected write") }
    func activateProduct(organizationId: String, productId: String, reason: String) async throws -> BusinessProductMutationResponse { throw APIError.transport("Unexpected write") }
    func deactivateProduct(organizationId: String, productId: String, reason: String) async throws -> BusinessProductMutationResponse { throw APIError.transport("Unexpected write") }
}

@MainActor
private final class ProductListReadGate<Value: Sendable> {
    let entered = XCTestExpectation(description: "Product list request entered")
    private var continuation: CheckedContinuation<Value, Error>?
    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation = $0; entered.fulfill() }
    }
    func succeed(_ value: Value) { let saved = continuation; continuation = nil; saved?.resume(returning: value) }
    func fail(_ error: Error) { let saved = continuation; continuation = nil; saved?.resume(throwing: error) }
}

private final class ProductListReadClient: APIClient, @unchecked Sendable {
    struct Call: Sendable { let method: String; let path: String; let headers: [String: String]; let query: [String: String]; let body: Data? }
    private let lock = NSLock()
    private var calls: [Call] = []
    private let deniedPath: String?
    init(deniedPath: String? = nil) { self.deniedPath = deniedPath }
    func recorded() -> [Call] { lock.lock(); defer { lock.unlock() }; return calls }
    private func response(_ call: Call) throws -> Any {
        lock.lock(); defer { lock.unlock() }; calls.append(call)
        if call.path == deniedPath { throw APIError.server(statusCode: 403, code: nil, message: "PRIVATE_RESPONSE_SENTINEL", requestId: nil) }
        if call.path.hasSuffix("tax-profiles") { return BusinessTaxProfilesResponse(profiles: []) }
        return BusinessProductsResponse(products: [.init(id: "product-1", name: "Current product")])
    }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        let call = Call(method: request.method.rawValue, path: request.path, headers: request.headers,
            query: Dictionary(uniqueKeysWithValues: request.queryItems.compactMap { item in item.value.map { (item.name, $0) } }), body: request.body)
        guard let result = try response(call) as? Response else { throw APIError.decodingFailed("Controlled response mismatch") }
        return result
    }
}
