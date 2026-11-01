import XCTest
@testable import Nexo_Business

@MainActor
final class InventoryScopedReadTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: "INVENTORY_READ_ACCESS_DENIED", message: "Acceso denegado", requestId: nil)

    func testQuantityOnlyDropsInjectedIdentityCostsAndValue() throws {
        let item = try row(fields: ["stock.quantity"])
        XCTAssertEqual(item.available.quantity, "12")
        XCTAssertEqual(item.displayName, "Identidad restringida")
        XCTAssertNil(item.sku)
        XCTAssertNil(item.averageCost)
        XCTAssertNil(item.lastCost)
        XCTAssertNil(item.referenceValue)
        XCTAssertNil(item.allowNegativeStock)
    }

    func testCostOnlyDoesNotBecomeZeroOrOutOfStock() throws {
        let item = try row(fields: ["stock.cost"])
        XCTAssertEqual(item.averageCost, "4")
        XCTAssertEqual(item.lastCost, "5")
        XCTAssertEqual(item.available.quantity, "")
        XCTAssertEqual(item.availableDisplayText, "Restringido")
        XCTAssertEqual(InventoryStatusPresentation.displayName(item), "Cantidad restringida")
        XCTAssertEqual(InventoryStatusPresentation.stockSystemImage(item), "lock")
        XCTAssertNil(item.onHand)
        XCTAssertNil(item.referenceValue)
        XCTAssertNil(item.stockStatus)
        XCTAssertNil(item.updatedAt)
    }

    func testIdentityOnlyShowsIdentityAndHidesNumericFields() throws {
        let item = try row(fields: ["stock.identity"])
        XCTAssertEqual(item.displayName, "Cuy entero")
        XCTAssertEqual(item.sku, "CUY")
        XCTAssertFalse(item.canReadQuantity)
        XCTAssertFalse(item.canReadCost)
        XCTAssertNil(item.lowStockThreshold)
        XCTAssertNil(item.referenceValue)
    }

    func testReferenceValueRequiresQuantityAndCost() throws {
        for fields in [["stock.quantity"], ["stock.cost"], ["stock.identity", "stock.cost"]] {
            XCTAssertNil(try row(fields: fields).referenceValue)
        }
        XCTAssertEqual(try row(fields: ["stock.quantity", "stock.cost"]).referenceValue, "48")
    }

    func testEmptyUnknownAndNullFieldAccessFailClosed() throws {
        for fields in [[], ["future.field"]] {
            let item = try row(fields: fields)
            XCTAssertFalse(item.canReadIdentity)
            XCTAssertFalse(item.canReadQuantity)
            XCTAssertFalse(item.canReadCost)
        }
        let data = Data(#"{"id":"balance","itemId":"product","fieldAccess":null,"quantityAvailable":"30"}"#.utf8)
        let item = try JSONDecoder().decode(InventoryItem.self, from: data)
        XCTAssertFalse(item.canReadQuantity)
        XCTAssertEqual(item.available.quantity, "")
    }

    func testMalformedFieldAccessIsRejected() throws {
        let data = Data(#"{"id":"balance","fieldAccess":"stock.quantity"}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(InventoryItem.self, from: data))
    }

    func testLegacyResponseRetainsExistingInterpretation() throws {
        let data = Data(#"{"id":"balance","itemId":"product","name":"Cuy entero","quantityAvailable":"0","averageCost":"4"}"#.utf8)
        let item = try JSONDecoder().decode(InventoryItem.self, from: data)
        XCTAssertNil(item.fieldAccess)
        XCTAssertTrue(item.canReadQuantity)
        XCTAssertEqual(item.available.quantity, "0")
        XCTAssertEqual(InventoryStatusPresentation.displayName(item), "Sin stock")
        XCTAssertEqual(item.averageCost, "4")
    }

    func testMissingQuantityInExplicitProjectionIsUnknown() throws {
        let data = Data(#"{"id":"balance","fieldAccess":["stock.quantity"]}"#.utf8)
        let item = try JSONDecoder().decode(InventoryItem.self, from: data)
        XCTAssertEqual(item.availableDisplayText, "Sin dato")
        XCTAssertEqual(InventoryStatusPresentation.displayName(item), "Cantidad no disponible")
    }

    func testCatalogEnrichmentCannotRecoverHiddenIdentity() throws {
        let item = try row(fields: ["stock.quantity"])
        let enriched = item.withCatalogIdentity(name: "Nombre previo", sku: "OLD", barcode: "123")
        XCTAssertEqual(enriched, item)
        XCTAssertFalse(enriched.matchesVisibleFilter(query: "Cuy", stockStatus: .all))
    }

    func testCopyRetainsFieldAccessAndHiddenCosts() throws {
        let item = try row(fields: ["stock.identity", "stock.quantity"])
        let enriched = item.withCatalogIdentity(name: "Nombre actualizado", sku: nil, barcode: nil)
        XCTAssertEqual(enriched.fieldAccess, item.fieldAccess)
        XCTAssertNil(enriched.averageCost)
        XCTAssertEqual(enriched.displayName, "Nombre actualizado")
    }

    func testReadDiscoveryEnablesOnlyInventoryNavigation() async throws {
        let client = ScopedInventoryAPIStub(context: context(), failure: nil)
        let result = try await BusinessContextAPIRepository(apiClient: client).getContext(organizationId: "org")
        XCTAssertTrue(result.effectivePermissions.isEmpty)
        XCTAssertTrue(result.capabilities.inventory.canView)
        XCTAssertFalse(result.capabilities.inventory.canViewMovements)
        XCTAssertFalse(result.capabilities.inventory.canAdjust)
        XCTAssertFalse(result.capabilities.sales.canCreate)
        XCTAssertTrue(BusinessNavigationComposition(
            moduleGate: ModuleGate(activeModules: result.activeModules),
            capabilityGate: BusinessCapabilityGate(capabilities: result.capabilities)
        ).showsInventory)
        XCTAssertEqual(BusinessRoleCapabilityNavigation(context: result).orderedDestinations, [.inventory])
        XCTAssertEqual(client.paths, ["/api/v1/business/context", BusinessInventoryRoutes.stock])
        XCTAssertEqual(client.lastQuery.first(where: { $0.name == "limit" })?.value, "1")
    }

    func testDeniedDiscoveryDoesNotPromoteAnyPermission() async throws {
        let client = ScopedInventoryAPIStub(context: context(), failure: forbidden)
        let result = try await BusinessContextAPIRepository(apiClient: client).getContext(organizationId: "org")
        XCTAssertEqual(result, context())
        XCTAssertFalse(result.capabilities.inventory.canView)
        XCTAssertTrue(result.effectivePermissions.isEmpty)
    }

    func testDiscoverySkipsInactiveInventory() async throws {
        let client = ScopedInventoryAPIStub(context: context(modules: []), failure: nil)
        let result = try await BusinessContextAPIRepository(apiClient: client).getContext(organizationId: "org")
        XCTAssertFalse(result.capabilities.inventory.canView)
        XCTAssertEqual(client.paths.count, 1)
    }

    func testDiscoveryPreservesUnauthorizedSessionFailure() async {
        let unauthorized = APIError.server(statusCode: 401, code: nil, message: "Sesión vencida", requestId: nil)
        let client = ScopedInventoryAPIStub(context: context(), failure: unauthorized)
        do {
            _ = try await BusinessContextAPIRepository(apiClient: client).getContext(organizationId: "org")
            XCTFail("A session failure must propagate")
        } catch let error as APIError { XCTAssertEqual(error.statusCode, 401) }
        catch { XCTFail("Unexpected error") }
    }

    func testVerifiedReadLoadsWithZeroGlobalPermissions() async throws {
        let repo = ScopedInventoryRepositoryStub(pages: [.success(InventoryItemsResponse(items: [try row(fields: ["stock.quantity"])]))])
        let vm = dashboard(repo)
        await vm.load()
        XCTAssertEqual(vm.items.count, 1)
        XCTAssertTrue(vm.hasScopedProjection)
        XCTAssertNil(vm.totalCount)
        XCTAssertNil(vm.lowStockCount)
        XCTAssertNil(vm.outOfStockCount)
        XCTAssertFalse(vm.canAdjust)
        XCTAssertFalse(vm.canExportConsolidatedKardex)
    }

    func testUnverifiedReadDoesNotCallRepository() async {
        let repo = ScopedInventoryRepositoryStub(pages: [])
        let vm = dashboard(repo, verified: false)
        await vm.load()
        XCTAssertTrue(repo.cursors.isEmpty)
        XCTAssertNotNil(vm.errorMessage)
    }

    func testPagingContinuesFromPageWithoutVisibleFilterMatches() async throws {
        let hidden = try row(fields: ["stock.quantity"], id: "balance1")
        let visible = try row(fields: ["stock.identity", "stock.quantity"], id: "balance2")
        let repo = ScopedInventoryRepositoryStub(pages: [
            .success(InventoryItemsResponse(items: [hidden], nextCursor: "cursor1", hasMore: true)),
            .success(InventoryItemsResponse(items: [visible]))
        ])
        let vm = dashboard(repo)
        vm.searchQuery = "cuy"
        await vm.load()
        XCTAssertTrue(vm.items.isEmpty)
        XCTAssertTrue(vm.hasMore)
        await vm.loadMore()
        XCTAssertEqual(vm.items.map(\.id), ["balance2"])
        XCTAssertEqual(repo.cursors.last!, "cursor1")
        XCTAssertFalse(vm.hasMore)
    }

    func testStockFiltersCannotInferHiddenQuantity() throws {
        let item = try row(fields: ["stock.cost"])
        XCTAssertTrue(item.matchesVisibleFilter(query: "", stockStatus: .all))
        for status in [InventoryItemStockStatus.active, .lowStock, .outOfStock] {
            XCTAssertFalse(item.matchesVisibleFilter(query: "", stockStatus: status))
        }
    }

    func testPagingRevocationClearsRowsCountsAndCursor() async throws {
        let repo = ScopedInventoryRepositoryStub(pages: [
            .success(InventoryItemsResponse(items: [try row(fields: ["stock.quantity"])], nextCursor: "cursor", hasMore: true)),
            .failure(forbidden)
        ])
        let vm = dashboard(repo)
        await vm.load()
        await vm.loadMore()
        XCTAssertTrue(vm.items.isEmpty)
        XCTAssertNil(vm.nextCursor)
        XCTAssertFalse(vm.hasMore)
        XCTAssertNil(vm.totalCount)
        XCTAssertNotNil(vm.errorMessage)
    }

    func testRefreshReplacesPreviouslyVisibleCosts() async throws {
        let repo = ScopedInventoryRepositoryStub(pages: [
            .success(InventoryItemsResponse(items: [try row(fields: ["stock.identity", "stock.quantity", "stock.cost"])])),
            .success(InventoryItemsResponse(items: [try row(fields: ["stock.quantity"])]))
        ])
        let vm = dashboard(repo)
        await vm.load()
        XCTAssertEqual(vm.items.first?.averageCost, "4")
        await vm.refresh()
        XCTAssertNil(vm.items.first?.averageCost)
        XCTAssertEqual(vm.items.first?.displayName, "Identidad restringida")
    }

    func testDetailRevocationHidesItemAndDisablesOperations() async throws {
        let item = try row(fields: ["stock.identity", "stock.quantity", "stock.cost"])
        let repo = ScopedInventoryRepositoryStub(pages: [], lookup: .failure(forbidden))
        let vm = detail(item, repo: repo, permissions: ["*"])
        await vm.refreshStock()
        XCTAssertFalse(vm.isItemVisible)
        XCTAssertTrue(vm.isAccessDenied)
        XCTAssertFalse(vm.canAdjust)
        XCTAssertFalse(vm.canViewMovements)
        XCTAssertFalse(vm.canExportOperationalKardex)
        XCTAssertTrue(vm.movements.isEmpty)
    }

    func testDetailRefusesAnotherBalanceOrBranch() async throws {
        let item = try row(fields: ["stock.quantity"])
        for other in [try row(fields: ["stock.quantity"], id: "another"), try row(fields: ["stock.quantity"], branch: "another") ] {
            let repo = ScopedInventoryRepositoryStub(pages: [], lookup: .success(InventoryStockLookupResponse(item: other)))
            let vm = detail(item, repo: repo)
            await vm.refreshStock()
            XCTAssertFalse(vm.isItemVisible)
            XCTAssertTrue(vm.isAccessDenied)
        }
    }

    func testDetailCannotRetainStaleIdentityAfterRestriction() async throws {
        let old = try row(fields: ["stock.identity", "stock.quantity", "stock.cost"])
        let limited = try row(fields: ["stock.quantity"])
        let repo = ScopedInventoryRepositoryStub(pages: [], lookup: .success(InventoryStockLookupResponse(item: limited)))
        let vm = detail(old, repo: repo)
        await vm.refreshStock()
        XCTAssertTrue(vm.isItemVisible)
        XCTAssertEqual(vm.item.displayName, "Identidad restringida")
        XCTAssertNil(vm.item.averageCost)
        XCTAssertFalse(vm.canAdjust)
        XCTAssertEqual(repo.movementReads, 0)
    }

    func testReadHintNeverAuthorizesAdjustment() async throws {
        let item = try row(fields: ["stock.identity", "stock.quantity", "stock.cost"])
        let repo = ScopedInventoryRepositoryStub(pages: [])
        let vm = detail(item, repo: repo)
        await vm.adjust()
        XCTAssertEqual(repo.adjustments, 0)
        XCTAssertFalse(vm.canShowAdjustment)
    }

    func testFullAccessKeepsAdjustmentAndMovementControls() throws {
        let item = try row(fields: ["stock.identity", "stock.quantity", "stock.cost"])
        let vm = detail(item, repo: ScopedInventoryRepositoryStub(pages: []), permissions: ["*"])
        XCTAssertTrue(vm.canAdjust)
        XCTAssertTrue(vm.canViewMovements)
        XCTAssertTrue(vm.canShowAdjustment)
    }

    private func row(fields: [String], id: String = "balance", branch: String = "branch") throws -> InventoryItem {
        let data = try JSONSerialization.data(withJSONObject: [
            "id": id, "branchId": branch, "itemId": "product", "catalogItemId": "product",
            "name": "Cuy entero", "sku": "CUY", "status": "available",
            "quantityOnHand": "12", "quantityAvailable": "12", "stockUnit": "unit",
            "quantityReserved": "0", "lowStockThreshold": "2", "allowNegativeStock": false,
            "averageCost": "4", "lastCost": "5", "referenceValue": "48", "fieldAccess": fields
        ])
        return try JSONDecoder().decode(InventoryItem.self, from: data)
    }

    private func context(modules: Set<ModuleCode> = [.coreInventoryBasic]) -> BusinessContextResponse {
        BusinessContextResponse(
            user: BusinessUser(id: "user", displayName: "Prueba", email: ""),
            organization: BusinessOrganization(id: "org", commercialName: "Prueba", legalName: "Prueba", taxId: "", countryCode: "EC"),
            branches: [BusinessBranch(id: "branch", name: "Sucursal", code: nil, status: "active")],
            activities: [BusinessActivity(id: "activity", code: "restaurant", name: "Restaurante", activityType: "restaurant", workflowMode: "quick_sale", status: "active")],
            activeModules: modules, effectivePermissions: [],
            revisions: BusinessRevisions(catalogRevision: "revision", taxConfigurationRevision: "revision"),
            readiness: BusinessReadiness(status: "ready", score: 100, blockers: [], warnings: [])
        )
    }

    private func dashboard(_ repo: ScopedInventoryRepositoryStub, verified: Bool = true) -> InventoryDashboardViewModel {
        InventoryDashboardViewModel(
            organizationId: "org", branchId: "branch", activityId: "activity", catalogRevision: "revision",
            effectivePermissions: [], inventoryRepository: repo, verifiedReadAccess: verified
        )
    }

    private func detail(_ item: InventoryItem, repo: ScopedInventoryRepositoryStub, permissions: Set<String> = []) -> InventoryItemDetailViewModel {
        InventoryItemDetailViewModel(organizationId: "org", branchId: "branch", catalogRevision: "revision", item: item, effectivePermissions: permissions, inventoryRepository: repo)
    }
}

private final class ScopedInventoryAPIStub: APIClient, @unchecked Sendable {
    let context: BusinessContextResponse
    let failure: APIError?
    var paths: [String] = []
    var lastQuery: [URLQueryItem] = []
    init(context: BusinessContextResponse, failure: APIError?) { self.context = context; self.failure = failure }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        paths.append(request.path)
        if request.path == "/api/v1/business/context" { return context as! Response }
        lastQuery = request.queryItems
        if let failure { throw failure }
        return InventoryItemsResponse(items: []) as! Response
    }
}

private final class ScopedInventoryRepositoryStub: InventoryRepository, @unchecked Sendable {
    var pages: [Result<InventoryItemsResponse, APIError>]
    var lookup: Result<InventoryStockLookupResponse, APIError>
    var cursors: [String?] = []
    var movementReads = 0
    var adjustments = 0
    init(pages: [Result<InventoryItemsResponse, APIError>], lookup: Result<InventoryStockLookupResponse, APIError> = .success(InventoryStockLookupResponse(item: nil))) {
        self.pages = pages
        self.lookup = lookup
    }
    func listItems(organizationId: String, branchId: String, activityId: String, catalogRevision: String, query: String, stockStatus: InventoryItemStockStatus, limit: Int) async throws -> InventoryItemsResponse {
        try await listItems(organizationId: organizationId, branchId: branchId, activityId: activityId, catalogRevision: catalogRevision, query: query, stockStatus: stockStatus, cursor: nil, limit: limit)
    }
    func listItems(organizationId: String, branchId: String, activityId: String, catalogRevision: String, query: String, stockStatus: InventoryItemStockStatus, cursor: String?, limit: Int) async throws -> InventoryItemsResponse {
        cursors.append(cursor)
        guard !pages.isEmpty else { return InventoryItemsResponse(items: []) }
        return try pages.removeFirst().get()
    }
    func lookupStock(organizationId: String, branchId: String, itemId: String, catalogRevision: String) async throws -> InventoryStockLookupResponse { try lookup.get() }
    func listMovements(organizationId: String, branchId: String, catalogItemId: String, limit: Int) async throws -> InventoryMovementsResponse {
        movementReads += 1
        return InventoryMovementsResponse(movements: [])
    }
    func adjust(organizationId: String, branchId: String, catalogItemId: String, catalogRevision: String, idempotencyKey: IdempotencyKey, request: InventoryAdjustmentRequest) async throws -> InventoryAdjustmentResponse {
        adjustments += 1
        throw APIError.server(statusCode: 403, code: nil, message: "No se permite ajustar", requestId: nil)
    }
}


@MainActor
final class InventoryMovementScopedDiscoveryTests: XCTestCase {
    private func stock(branch: String? = "branch", fields: Set<String> = ["stock.identity", "stock.quantity", "stock.cost"]) -> InventoryItem {
        InventoryItem(id: "balance", branchId: branch, catalogItemId: "product", name: "Prueba",
            available: InventoryQuantity(quantity: "12"), fieldAccess: fields)
    }

    private func movement(id: String = "movement", branch: String? = "branch", item: String = "product", catalog: String? = "product") -> InventoryMovement {
        InventoryMovement(id: id, branchId: branch, inventoryItemId: item, catalogItemId: catalog,
            type: "increase", quantity: InventoryQuantity(quantity: "2"))
    }

    private func model(_ client: MovementDiscoveryAPIStub, permissions: Set<String> = []) -> InventoryItemDetailViewModel {
        InventoryItemDetailViewModel(organizationId: "org", branchId: "branch", catalogRevision: "revision",
            item: stock(), effectivePermissions: permissions, inventoryRepository: InventoryAPIRepository(apiClient: client))
    }

    private func client() -> MovementDiscoveryAPIStub {
        MovementDiscoveryAPIStub(stock: stock(), movements: [movement()])
    }

    private func denied(_ code: Int) -> APIError {
        .server(statusCode: code, code: nil, message: "Acceso denegado", requestId: nil)
    }

    func testFreshAuthorizedStockDiscoversOnlyThisItemsHistory() async {
        let api = client(); let vm = model(api)
        XCTAssertFalse(vm.canViewMovements)
        await vm.refreshStock()
        XCTAssertTrue(vm.isItemVisible)
        XCTAssertTrue(vm.canViewMovements)
        XCTAssertEqual(vm.movements, [movement()])
        XCTAssertTrue(vm.effectivePermissions.isEmpty)
        XCTAssertEqual(api.paths, [BusinessInventoryRoutes.stockItem(itemId: "product"), BusinessInventoryRoutes.movements(itemId: "product")])
        XCTAssertEqual(api.movementQuery.first(where: { $0.name == "branchId" })?.value, "branch")
        XCTAssertEqual(api.movementQuery.first(where: { $0.name == "limit" })?.value, "30")
        XCTAssertEqual(api.movementOrganization, "org")
    }

    func testPreviouslyVisibleStockDoesNotAuthorizeDiscoveryBeforeRefresh() async {
        let api = client(); let vm = model(api)
        await vm.loadMovements()
        XCTAssertEqual(api.movementReads, 0)
        XCTAssertFalse(vm.canViewMovements)
    }

    func testPartialStockProjectionNeverRequestsFullHistory() async {
        let projections: [[String]] = [["stock.quantity"], ["stock.identity", "stock.quantity"], ["stock.cost"], []]
        for fields in projections {
            let api = client(); api.stock = stock(fields: Set(fields))
            let vm = model(api)
            await vm.refreshStock()
            XCTAssertTrue(vm.isItemVisible)
            XCTAssertFalse(vm.canViewMovements)
            XCTAssertEqual(api.movementReads, 0)
        }
    }

    func testUnknownStockBranchDoesNotAuthorizeScopedHistory() async {
        let api = client(); api.stock = stock(branch: nil)
        let vm = model(api)
        await vm.refreshStock()
        XCTAssertFalse(vm.canViewMovements)
        XCTAssertEqual(api.movementReads, 0)
    }

    func testForeignOrMissingStockConcealsTheItem() async {
        for item in [stock(branch: "foreign"), nil] as [InventoryItem?] {
            let api = client(); api.stock = item
            let vm = model(api)
            await vm.refreshStock()
            XCTAssertFalse(vm.isItemVisible)
            XCTAssertTrue(vm.isAccessDenied)
            XCTAssertEqual(api.movementReads, 0)
        }
    }

    func testStockDenialNeverRequestsMovements() async {
        let api = client(); api.stockFailure = denied(403)
        let vm = model(api)
        await vm.refreshStock()
        XCTAssertFalse(vm.isItemVisible)
        XCTAssertTrue(vm.isAccessDenied)
        XCTAssertEqual(api.movementReads, 0)
    }

    func testMovementDenialKeepsSeparatelyAuthorizedStock() async {
        let api = client(); api.movementFailure = denied(403)
        let vm = model(api)
        await vm.refreshStock()
        XCTAssertTrue(vm.isItemVisible)
        XCTAssertFalse(vm.isAccessDenied)
        XCTAssertFalse(vm.canViewMovements)
        XCTAssertTrue(vm.movements.isEmpty)
        XCTAssertEqual(api.movementReads, 1)
    }

    func testExpiredSessionOrMissingTokenConcealsStockAndHistory() async {
        for error in [denied(401), .missingAccessToken] {
            let api = client(); api.movementFailure = error
            let vm = model(api)
            await vm.refreshStock()
            XCTAssertFalse(vm.isItemVisible)
            XCTAssertTrue(vm.isAccessDenied)
            XCTAssertFalse(vm.canViewMovements)
        }
    }

    func testAuthorizedEmptyHistoryIsVisibleWithoutGlobalPermissions() async {
        let api = client(); api.rows = []
        let vm = model(api)
        await vm.refreshStock()
        XCTAssertTrue(vm.canViewMovements)
        XCTAssertTrue(vm.movements.isEmpty)
        XCTAssertTrue(vm.effectivePermissions.isEmpty)
    }

    func testHistoryDiscoveryDoesNotEnableAdjustmentOrExport() async {
        let api = client(); let vm = model(api)
        await vm.refreshStock()
        await vm.adjust()
        await vm.exportOperationalKardex()
        XCTAssertTrue(vm.canViewMovements)
        XCTAssertFalse(vm.canAdjust)
        XCTAssertFalse(vm.canShowAdjustment)
        XCTAssertFalse(vm.canExportOperationalKardex)
        XCTAssertEqual(api.paths.count, 2)
        XCTAssertTrue(vm.effectivePermissions.isEmpty)
    }

    func testRefreshFailureClearsPreviouslyAuthorizedHistory() async {
        let api = client(); let vm = model(api)
        await vm.refreshStock()
        api.movementFailure = APIError.transport("Offline")
        await vm.loadMovements()
        XCTAssertTrue(vm.isItemVisible)
        XCTAssertFalse(vm.canViewMovements)
        XCTAssertTrue(vm.movements.isEmpty)
        XCTAssertNotNil(vm.errorMessage)
    }

    func testRefreshDenialClearsHistoryAndCanRecoverAfterNewAuthorization() async {
        let api = client(); let vm = model(api)
        await vm.refreshStock()
        api.movementFailure = denied(403)
        await vm.loadMovements()
        XCTAssertFalse(vm.canViewMovements)
        XCTAssertTrue(vm.movements.isEmpty)
        api.movementFailure = nil
        await vm.refreshStock()
        XCTAssertTrue(vm.canViewMovements)
        XCTAssertEqual(vm.movements, [movement()])
    }

    func testForeignUnboundOrDuplicateMovementRowsAreRejected() async {
        let invalid: [[InventoryMovement]] = [
            [movement(branch: "foreign")], [movement(branch: nil)],
            [movement(item: "foreign")], [movement(catalog: "foreign")],
            [movement(item: "balance")], [movement(id: " ")],
            [movement(), movement()], (0..<31).map { movement(id: "m\($0)") }
        ]
        for rows in invalid {
            let api = client(); api.rows = rows
            let vm = model(api)
            await vm.refreshStock()
            XCTAssertTrue(vm.isItemVisible)
            XCTAssertFalse(vm.canViewMovements)
            XCTAssertTrue(vm.movements.isEmpty)
            XCTAssertNotNil(vm.errorMessage)
        }
    }

    func testGlobalLegacyHistoryRemainsAvailable() async {
        let api = client(); let legacy = movement(branch: nil, item: "balance", catalog: nil)
        api.rows = [legacy]
        let vm = model(api, permissions: ["business.inventory.view"])
        await vm.loadMovements()
        XCTAssertTrue(vm.canViewMovements)
        XCTAssertEqual(vm.movements, [legacy])
    }

    func testExplicitMovementDenialOverridesStaleGlobalPermission() async {
        let api = client(); let vm = model(api, permissions: ["*"])
        await vm.refreshStock()
        api.movementFailure = denied(403)
        await vm.loadMovements()
        XCTAssertTrue(vm.isItemVisible)
        XCTAssertFalse(vm.canViewMovements)
        XCTAssertFalse(vm.canExportOperationalKardex)
        XCTAssertTrue(vm.movements.isEmpty)
    }

    func testCancellationDoesNotCreateAnAuthorizationHint() async {
        let api = client(); api.movementFailure = CancellationError()
        let vm = model(api)
        await vm.refreshStock()
        XCTAssertTrue(vm.isItemVisible)
        XCTAssertFalse(vm.canViewMovements)
        XCTAssertFalse(vm.isLoadingMovements)
        XCTAssertNil(vm.errorMessage)
    }

    func testLateHistoryCannotReappearAfterConceal() async {
        let api = client(); api.holdMovements = true
        let vm = model(api)
        let task = Task { await vm.refreshStock() }
        for _ in 0..<1000 { if api.isWaiting { break }; try? await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertTrue(api.isWaiting)
        vm.conceal()
        api.releaseMovements()
        await task.value
        XCTAssertFalse(vm.isItemVisible)
        XCTAssertFalse(vm.canViewMovements)
        XCTAssertTrue(vm.movements.isEmpty)
        XCTAssertFalse(vm.isLoadingMovements)
    }

    func testConcurrentMovementLoadDoesNotSendTwice() async {
        let api = client(); api.holdMovements = true
        let vm = model(api)
        let task = Task { await vm.refreshStock() }
        for _ in 0..<1000 { if api.isWaiting { break }; try? await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertTrue(api.isWaiting)
        await vm.loadMovements()
        api.releaseMovements()
        await task.value
        XCTAssertEqual(api.movementReads, 1)
        XCTAssertTrue(vm.canViewMovements)
    }
}

private final class MovementDiscoveryAPIStub: APIClient, @unchecked Sendable {
    var stock: InventoryItem?
    var rows: [InventoryMovement]
    var stockFailure: Error?
    var movementFailure: Error?
    var paths: [String] = []
    var movementReads = 0
    var movementQuery: [URLQueryItem] = []
    var movementOrganization: String?
    var holdMovements = false
    private let lock = NSLock()
    private var released = false
    private var pending: CheckedContinuation<Void, Never>?

    init(stock: InventoryItem, movements: [InventoryMovement]) { self.stock = stock; rows = movements }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    var isWaiting: Bool { locked { pending != nil } }
    func releaseMovements() {
        let continuation = locked { released = true; let value = pending; pending = nil; return value }
        continuation?.resume()
    }

    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        paths.append(request.path)
        if request.path == BusinessInventoryRoutes.stockItem(itemId: "product") {
            if let stockFailure { throw stockFailure }
            return InventoryStockLookupResponse(item: stock) as! Response
        }
        guard request.path == BusinessInventoryRoutes.movements(itemId: "product") else { throw APIError.invalidURL }
        movementReads += 1
        movementQuery = request.queryItems
        movementOrganization = request.headers[BusinessHeaders.organizationId]
        if holdMovements {
            await withCheckedContinuation { continuation in
                let resumeNow = locked { if released { return true }; pending = continuation; return false }
                if resumeNow { continuation.resume() }
            }
        }
        if let movementFailure { throw movementFailure }
        return InventoryMovementsResponse(movements: rows) as! Response
    }
}
