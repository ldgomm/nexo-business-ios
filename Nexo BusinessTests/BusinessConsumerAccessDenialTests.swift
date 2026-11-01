import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessConsumerAccessDenialTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let unauthorized = APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)
    private let offline = APIError.transport("Offline")
    private let customer = BusinessCustomer(id: "access_customer", displayName: "Cliente de prueba", identificationType: .cedula, identificationNumber: "0000000000")
    private let product = BusinessProduct(id: "access_product", name: "Producto de prueba", price: MoneyAmount(amount: "12.00"))

    private func products(_ repository: AccessProductsRepository) -> ProductsListViewModel {
        ProductsListViewModel(organizationId: "org_access", branchId: "branch_access", activityId: "activity_access", catalogRevision: "cat_access", repository: repository, inventoryRepository: PreviewInventoryRepository(), effectivePermissions: ["business.full_access"])
    }

    private func directory(_ repository: AccessCustomersRepository) -> CustomerDirectoryViewModel {
        CustomerDirectoryViewModel(organizationId: "org_access", effectivePermissions: ["customers.view", "customers.create"], customersRepository: repository)
    }

    private func picker(_ repository: AccessCustomersRepository) -> CustomerPickerViewModel {
        CustomerPickerViewModel(organizationId: "org_access", effectivePermissions: ["customers.view", "customers.create"], customersRepository: repository)
    }

    private func detail(_ sales: AccessSalesRepository, _ receivables: AccessReceivablesRepository, _ documents: AccessDocumentsRepository) -> CustomerDetail360ViewModel {
        CustomerDetail360ViewModel(organizationId: "org_access", branchId: "branch_access", revisions: BusinessRevisions(catalogRevision: "cat_access", taxConfigurationRevision: "tax_access"), customer: customer, effectivePermissions: ["business.full_access"], salesHistoryRepository: sales, receivablesRepository: receivables, documentsRepository: documents)
    }

    private var sale: BusinessSale {
        BusinessSale(id: "access_sale", number: "SALE-ACCESS", organizationId: "org_access", branchId: "branch_access", customerId: customer.id, customerName: customer.displayName, status: "confirmed", paymentStatus: "paid", totals: BusinessSaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"), taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")))
    }

    private var receivable: ReceivableRecord {
        ReceivableRecord(id: "access_receivable", saleId: "access_sale", customerId: customer.id, customerName: customer.displayName, status: "open", amount: MoneyAmount(amount: "12.00"), balance: MoneyAmount(amount: "5.00"))
    }

    func testOnlyAuthorizationFailuresInvalidateAccess() {
        XCTAssertTrue(BusinessReadAccessState.isDenial(forbidden))
        XCTAssertTrue(BusinessReadAccessState.isDenial(unauthorized))
        XCTAssertTrue(BusinessReadAccessState.isDenial(APIError.missingAccessToken))
        XCTAssertFalse(BusinessReadAccessState.isDenial(offline))
        XCTAssertFalse(BusinessReadAccessState.isDenial(APIError.transport("HTTP 403 in diagnostic text")))
        XCTAssertFalse(BusinessReadAccessState.isDenial(APIError.server(statusCode: 404, code: nil, message: "Missing", requestId: nil)))
        XCTAssertFalse(BusinessReadAccessState.isDenial(APIError.decodingFailed("Invalid response")))
    }

    func testProductsForbiddenClearsProductsTaxAndEditors() async {
        let repo = AccessProductsRepository()
        let model = products(repo)
        repo.items = [product]
        await model.load()
        model.isShowingAdoption = true
        model.editingProduct = product
        model.successMessage = "Saved"
        model.query = "Previous query"
        repo.listError = forbidden
        await model.load()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.products.isEmpty)
        XCTAssertTrue(model.taxProfiles.isEmpty)
        XCTAssertNil(model.defaultProductTaxProfileCode)
        XCTAssertNil(model.editingProduct)
        XCTAssertFalse(model.isShowingAdoption)
        XCTAssertNil(model.successMessage)
        XCTAssertEqual(model.query, "")
    }

    func testProductsTaxDenialPreventsProductRequest() async {
        let repo = AccessProductsRepository()
        let model = products(repo)
        repo.taxError = unauthorized
        await model.load()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertEqual(repo.listCalls, 0)
        XCTAssertTrue(model.products.isEmpty)
    }

    func testProductsTransportFailureRetainsPreviousData() async {
        let repo = AccessProductsRepository()
        let model = products(repo)
        repo.items = [product]
        await model.load()
        repo.listError = offline
        await model.load()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.products.map(\.id), [product.id])
        XCTAssertNotNil(model.errorMessage)
    }

    func testProductsFreshReadRestoresAccess() async {
        let repo = AccessProductsRepository()
        let model = products(repo)
        repo.listError = forbidden
        await model.load()
        repo.listError = nil
        repo.items = [product]
        await model.load()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.products.map(\.id), [product.id])
        XCTAssertNil(model.errorMessage)
    }

    func testProductsOldEditorCannotWriteAfterRecovery() async {
        let repo = AccessProductsRepository()
        let model = products(repo)
        let oldGeneration = model.accessGeneration
        model.recordAccessFailure(forbidden)
        XCTAssertFalse(model.replace(product, generation: oldGeneration))
        await model.load()
        XCTAssertFalse(model.replace(product, generation: oldGeneration))
        XCTAssertTrue(model.products.isEmpty)
    }

    func testProductsDenialBlocksStatusCommand() async {
        let repo = AccessProductsRepository()
        let model = products(repo)
        model.recordAccessFailure(forbidden)
        await model.activate(product)
        XCTAssertEqual(repo.statusCalls, 0)
    }

    func testProductsLateReadCannotUndoStatusDenial() async {
        let repo = AccessProductsRepository()
        let model = products(repo)
        repo.items = [product]
        await model.load()
        let held = AccessHeldResult<BusinessProductsResponse>()
        repo.listHandler = { try await held.value() }
        let task = Task { await model.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        repo.statusError = forbidden
        await model.deactivate(product)
        held.resolve(BusinessProductsResponse(products: [product]))
        await task.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.products.isEmpty)
        XCTAssertTrue(model.taxProfiles.isEmpty)
        XCTAssertFalse(model.isLoading)
    }

    func testProductsLateTaxCannotUndoStatusDenial() async {
        let repo = AccessProductsRepository()
        let model = products(repo)
        let held = AccessHeldResult<BusinessTaxProfilesResponse>()
        repo.taxHandler = { try await held.value() }
        let task = Task { await model.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        repo.statusError = forbidden
        await model.activate(product)
        held.resolve(BusinessTaxProfilesResponse(profiles: [BusinessTaxProfile(code: "test", displayName: "Test")]))
        await task.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.taxProfiles.isEmpty)
        XCTAssertEqual(repo.listCalls, 0)
    }

    func testProductsLateStatusCannotUndoReadDenial() async {
        let repo = AccessProductsRepository()
        let model = products(repo)
        let held = AccessHeldResult<BusinessProductMutationResponse>()
        repo.statusHandler = { try await held.value() }
        let task = Task { await model.activate(self.product) }
        await fulfillment(of: [held.entered], timeout: 3)
        repo.listError = forbidden
        await model.load()
        held.resolve(BusinessProductMutationResponse(product: product, catalogRevision: nil))
        await task.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.products.isEmpty)
        XCTAssertNil(model.successMessage)
        XCTAssertFalse(model.isChangingStatus)
    }

    func testDirectoryDenialClearsPreviouslyLoadedCustomers() async {
        for denial in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = AccessCustomersRepository()
            let model = directory(repo)
            repo.items = [customer]
            await model.search()
            repo.searchError = denial
            model.query = "Previous identity"
            await model.search()
            XCTAssertTrue(model.isAccessDenied)
            XCTAssertTrue(model.customers.isEmpty)
            XCTAssertFalse(model.canCreate)
            XCTAssertNil(model.infoMessage)
            XCTAssertEqual(model.query, "")
        }
    }

    func testDirectoryTransportFailureRetainsCustomers() async {
        let repo = AccessCustomersRepository()
        let model = directory(repo)
        repo.items = [customer]
        await model.search()
        repo.searchError = offline
        await model.search()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.customers.map(\.id), [customer.id])
    }

    func testDirectoryFreshReadRestoresAccessButRejectsOldEditor() async {
        let repo = AccessCustomersRepository()
        let model = directory(repo)
        let old = model.accessGeneration
        model.recordAccessFailure(forbidden)
        XCTAssertFalse(model.addOrReplace(customer, generation: old))
        await model.search()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertTrue(model.canCreate)
        XCTAssertFalse(model.addOrReplace(customer, generation: old))
        XCTAssertTrue(model.customers.isEmpty)
    }

    func testDirectoryLateReadCannotUndoDenial() async {
        let repo = AccessCustomersRepository()
        let model = directory(repo)
        let held = AccessHeldResult<CustomersSearchResponse>()
        repo.searchHandler = { try await held.value() }
        let task = Task { await model.search() }
        await fulfillment(of: [held.entered], timeout: 3)
        model.recordAccessFailure(forbidden)
        held.resolve(CustomersSearchResponse(customers: [customer]))
        await task.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.customers.isEmpty)
    }

    func testDirectoryEmptySuccessRemainsDifferentFromDenial() async {
        let repo = AccessCustomersRepository()
        let model = directory(repo)
        await model.search()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.infoMessage, "No encontramos clientes.")
        XCTAssertNil(model.errorMessage)
    }

    func testPickerDenialClearsPreviouslyLoadedCustomers() async {
        for denial in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = AccessCustomersRepository()
            let model = picker(repo)
            repo.items = [customer]
            await model.search()
            repo.searchError = denial
            model.query = "Previous identity"
            await model.search()
            XCTAssertTrue(model.isAccessDenied)
            XCTAssertTrue(model.customers.isEmpty)
            XCTAssertFalse(model.canCreate)
            XCTAssertNil(model.infoMessage)
            XCTAssertEqual(model.query, "")
        }
    }

    func testPickerTransportFailureRetainsCustomers() async {
        let repo = AccessCustomersRepository()
        let model = picker(repo)
        repo.items = [customer]
        await model.search()
        repo.searchError = offline
        await model.search()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.customers.map(\.id), [customer.id])
    }

    func testPickerFreshReadRestoresAccessButRejectsOldEditor() async {
        let repo = AccessCustomersRepository()
        let model = picker(repo)
        let old = model.accessGeneration
        model.recordAccessFailure(forbidden)
        XCTAssertFalse(model.addOrReplace(customer, generation: old))
        await model.search()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertTrue(model.canCreate)
        XCTAssertFalse(model.addOrReplace(customer, generation: old))
        XCTAssertTrue(model.customers.isEmpty)
    }

    func testPickerLateReadCannotUndoDenial() async {
        let repo = AccessCustomersRepository()
        let model = picker(repo)
        let held = AccessHeldResult<CustomersSearchResponse>()
        repo.searchHandler = { try await held.value() }
        let task = Task { await model.search() }
        await fulfillment(of: [held.entered], timeout: 3)
        model.recordAccessFailure(forbidden)
        held.resolve(CustomersSearchResponse(customers: [customer]))
        await task.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.customers.isEmpty)
    }

    func testPickerEmptySuccessRemainsDifferentFromDenial() async {
        let repo = AccessCustomersRepository()
        let model = picker(repo)
        await model.search()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.infoMessage, "No encontramos clientes.")
        XCTAssertNil(model.errorMessage)
    }

    func testCustomer360ReceivableDenialClearsEveryProjection() async {
        let sales = AccessSalesRepository(), receivables = AccessReceivablesRepository(), documents = AccessDocumentsRepository()
        let model = detail(sales, receivables, documents)
        sales.items = [sale]
        receivables.items = [receivable]
        documents.items = [BusinessDocument(id: "access_doc", saleId: sale.id, type: "electronic_invoice", status: "AUTHORIZED")]
        await model.refresh()
        XCTAssertFalse(model.sales.isEmpty)
        XCTAssertFalse(model.documents.isEmpty)
        receivables.listError = forbidden
        await model.refresh()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.receivables.isEmpty)
        XCTAssertTrue(model.sales.isEmpty)
        XCTAssertTrue(model.documents.isEmpty)
        XCTAssertTrue(model.primaryDocumentBySaleId.isEmpty)
        XCTAssertFalse(model.canCollectReceivables)
        XCTAssertEqual(model.pendingBalanceDisplay, "Acceso restringido")
        XCTAssertEqual(model.salesTotalDisplay, "Acceso restringido")
        XCTAssertEqual(model.lastSaleDateText, "Acceso restringido")
        XCTAssertNil(model.infoMessage)
    }

    func testCustomer360SalesDenialDoesNotCommitReceivables() async {
        let sales = AccessSalesRepository(), receivables = AccessReceivablesRepository(), documents = AccessDocumentsRepository()
        let model = detail(sales, receivables, documents)
        receivables.items = [receivable]
        sales.searchError = unauthorized
        await model.refresh()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.receivables.isEmpty)
    }

    func testCustomer360DocumentDenialPropagatesInsteadOfBeingSwallowed() async {
        for denial in [forbidden, unauthorized, APIError.missingAccessToken] {
            let sales = AccessSalesRepository(), receivables = AccessReceivablesRepository(), documents = AccessDocumentsRepository()
            let model = detail(sales, receivables, documents)
            sales.items = [sale]
            receivables.items = [receivable]
            documents.listError = denial
            await model.refresh()
            XCTAssertTrue(model.isAccessDenied)
            XCTAssertTrue(model.sales.isEmpty)
            XCTAssertTrue(model.receivables.isEmpty)
            XCTAssertTrue(model.documents.isEmpty)
            XCTAssertNil(model.infoMessage)
        }
    }

    func testCustomer360DocumentTransportFailureDoesNotDenySales() async {
        let sales = AccessSalesRepository(), receivables = AccessReceivablesRepository(), documents = AccessDocumentsRepository()
        let model = detail(sales, receivables, documents)
        sales.items = [sale]
        documents.listError = offline
        await model.refresh()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.sales.map(\.id), [sale.id])
    }

    func testCustomer360TransportFailureRetainsPreviousProjection() async {
        let sales = AccessSalesRepository(), receivables = AccessReceivablesRepository(), documents = AccessDocumentsRepository()
        let model = detail(sales, receivables, documents)
        receivables.items = [receivable]
        await model.refresh()
        receivables.listError = offline
        await model.refresh()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.receivables.map(\.id), [receivable.id])
    }

    func testCustomer360OldCollectionCannotRepopulateAfterRecovery() async {
        let sales = AccessSalesRepository(), receivables = AccessReceivablesRepository(), documents = AccessDocumentsRepository()
        let model = detail(sales, receivables, documents)
        let old = model.accessGeneration
        model.recordAccessFailure(forbidden)
        XCTAssertFalse(model.applyReceivableUpdate(receivable, generation: old))
        await model.loadIfNeeded()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertFalse(model.applyReceivableUpdate(receivable, generation: old))
        XCTAssertTrue(model.receivables.isEmpty)
    }

    func testCustomer360LateDocumentCannotUndoDenial() async {
        let sales = AccessSalesRepository(), receivables = AccessReceivablesRepository(), documents = AccessDocumentsRepository()
        let model = detail(sales, receivables, documents)
        sales.items = [sale]
        let held = AccessHeldResult<BusinessDocumentsResponse>()
        documents.listHandler = { try await held.value() }
        let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        model.recordAccessFailure(forbidden)
        held.resolve(BusinessDocumentsResponse(documents: []))
        await task.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.sales.isEmpty)
        XCTAssertTrue(model.receivables.isEmpty)
        XCTAssertFalse(model.isLoading)
    }

    func testCustomer360RefreshWithoutReadCapabilityCannotLiftDenial() async {
        let model = CustomerDetail360ViewModel(organizationId: "org_access", branchId: "branch_access", revisions: BusinessRevisions(catalogRevision: "cat_access", taxConfigurationRevision: "tax_access"), customer: customer, effectivePermissions: ["customers.view"], salesHistoryRepository: AccessSalesRepository(), receivablesRepository: AccessReceivablesRepository(), documentsRepository: AccessDocumentsRepository())
        model.recordAccessFailure(forbidden)
        await model.refresh()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertFalse(model.hasAnyData)
    }
}

@MainActor
private final class AccessHeldResult<Value> {
    let entered = XCTestExpectation(description: "Repository request suspended")
    private var continuation: CheckedContinuation<Value, Error>?
    private var resolved: Value?

    func value() async throws -> Value {
        if let resolved { return resolved }
        return try await withCheckedThrowingContinuation { pending in
            continuation = pending
            entered.fulfill()
        }
    }

    func resolve(_ value: Value) {
        resolved = value
        continuation?.resume(returning: value)
        continuation = nil
    }
}

@MainActor
private final class AccessProductsRepository: ProductsRepository {
    var items: [BusinessProduct] = []
    var listError: APIError?, taxError: APIError?, statusError: APIError?
    var listCalls = 0, statusCalls = 0
    var listHandler: (() async throws -> BusinessProductsResponse)?
    var taxHandler: (() async throws -> BusinessTaxProfilesResponse)?
    var statusHandler: (() async throws -> BusinessProductMutationResponse)?
    func listTaxProfiles(organizationId: String) async throws -> BusinessTaxProfilesResponse {
        if let taxHandler { return try await taxHandler() }
        if let taxError { throw taxError }
        return BusinessTaxProfilesResponse(profiles: [BusinessTaxProfile(code: "test", displayName: "Test")], defaultProductTaxProfileCode: "test")
    }

    func listProducts(
        organizationId: String,
        branchId: String,
        activityId: String,
        catalogRevision: String,
        query: String,
        status: String?,
        limit: Int
    ) async throws -> BusinessProductsResponse {
        listCalls += 1
        if let listHandler { return try await listHandler() }
        if let listError { throw listError }
        return BusinessProductsResponse(products: items)
    }

    func searchMasterCatalogItems(
        organizationId: String,
        branchId: String,
        activityId: String,
        query: String,
        type: String?,
        limit: Int
    ) async throws -> BusinessMasterCatalogItemsResponse {
        throw APIError.transport("Unused test operation")
    }

    func adoptProduct(
        organizationId: String,
        branchId: String,
        activityId: String,
        request: BusinessProductAdoptRequest
    ) async throws -> BusinessProductMutationResponse {
        throw APIError.transport("Unused test operation")
    }

    func updateProduct(
        organizationId: String,
        branchId: String,
        activityId: String,
        productId: String,
        request: BusinessProductPatchRequest
    ) async throws -> BusinessProductMutationResponse {
        throw APIError.transport("Unused test operation")
    }

    func deactivateProduct(
        organizationId: String,
        productId: String,
        reason: String
    ) async throws -> BusinessProductMutationResponse {
        statusCalls += 1
        if let statusHandler { return try await statusHandler() }
        if let statusError { throw statusError }
        return BusinessProductMutationResponse(product: BusinessProduct(id: productId, name: "Updated"), catalogRevision: nil)
    }

    func activateProduct(
        organizationId: String,
        productId: String,
        reason: String
    ) async throws -> BusinessProductMutationResponse {
        statusCalls += 1
        if let statusHandler { return try await statusHandler() }
        if let statusError { throw statusError }
        return BusinessProductMutationResponse(product: BusinessProduct(id: productId, name: "Updated"), catalogRevision: nil)
    }

}

@MainActor
private final class AccessCustomersRepository: CustomersRepository {
    var items: [BusinessCustomer] = []
    var searchError: APIError?
    var searchHandler: (() async throws -> CustomersSearchResponse)?
    func search(
        organizationId: String,
        query: String,
        limit: Int
    ) async throws -> CustomersSearchResponse {
        if let searchHandler { return try await searchHandler() }
        if let searchError { throw searchError }
        return CustomersSearchResponse(customers: items)
    }

    func create(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CreateCustomerRequest
    ) async throws -> CustomerResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
private final class AccessSalesRepository: SalesHistoryRepository {
    var items: [BusinessSale] = []
    var searchError: APIError?
    func searchSales(
        organizationId: String,
        request: SalesHistorySearchRequest
    ) async throws -> BusinessSalesHistoryResponse {
        if let searchError { throw searchError }
        return BusinessSalesHistoryResponse(sales: items, total: items.count, hasMore: false)
    }

}

@MainActor
private final class AccessReceivablesRepository: ReceivablesRepository {
    var items: [ReceivableRecord] = []
    var listError: APIError?
    func list(
        organizationId: String,
        customerId: String?,
        status: String?,
        limit: Int
    ) async throws -> ReceivablesListResponse {
        if let listError { throw listError }
        return ReceivablesListResponse(receivables: items, total: items.count, hasMore: false)
    }

    func create(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CreateReceivableRequest
    ) async throws -> ReceivableResponse {
        throw APIError.transport("Unused test operation")
    }

    func collect(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CollectReceivableRequest
    ) async throws -> ReceivableCollectionResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
private final class AccessDocumentsRepository: BusinessDocumentsRepository {
    var items: [BusinessDocument] = []
    var listError: APIError?
    var listHandler: (() async throws -> BusinessDocumentsResponse)?
    func list(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessDocumentsResponse {
        if let listHandler { return try await listHandler() }
        if let listError { throw listError }
        return BusinessDocumentsResponse(documents: items)
    }

    func generateInternalTicket(
        organizationId: String,
        saleId: String,
        idempotencyKey: IdempotencyKey,
        request: GenerateInternalTicketRequest
    ) async throws -> BusinessDocumentResponse {
        throw APIError.transport("Unused test operation")
    }

    func registerPhysicalSaleNote(
        organizationId: String,
        saleId: String,
        idempotencyKey: IdempotencyKey,
        request: RegisterPhysicalSaleNoteRequest
    ) async throws -> BusinessDocumentResponse {
        throw APIError.transport("Unused test operation")
    }

    func issueElectronicInvoice(
        organizationId: String,
        saleId: String,
        branchId: String,
        activityId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: IssueBusinessElectronicDocumentRequest
    ) async throws -> BusinessElectronicDocumentIssueResponse {
        throw APIError.transport("Unused test operation")
    }

    func retryElectronicInvoiceReception(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RetryBusinessElectronicInvoiceReceptionRequest
    ) async throws -> BusinessElectronicDocumentIssueResponse {
        throw APIError.transport("Unused test operation")
    }

    func retryElectronicInvoiceAuthorization(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RetryBusinessElectronicInvoiceAuthorizationRequest
    ) async throws -> BusinessElectronicDocumentActionResponse {
        throw APIError.transport("Unused test operation")
    }

    func regenerateElectronicDocumentRide(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RegenerateBusinessElectronicDocumentRideRequest
    ) async throws -> BusinessElectronicDocumentActionResponse {
        throw APIError.transport("Unused test operation")
    }

    func listElectronicDocuments(
        organizationId: String,
        filters: BusinessElectronicDocumentFilters
    ) async throws -> BusinessElectronicDocumentsResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentDetail(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessElectronicDocumentDetailEnvelopeResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentRide(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessDocumentArtifactEnvelopeResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentXml(
        organizationId: String,
        documentId: String,
        authorizedOnly: Bool
    ) async throws -> BusinessDocumentArtifactEnvelopeResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentTimeline(
        organizationId: String,
        documentId: String,
        limit: Int
    ) async throws -> BusinessElectronicDocumentTimelineResponse {
        throw APIError.transport("Unused test operation")
    }

    func resendElectronicDocumentEmail(
        organizationId: String,
        documentId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessDocumentEmailResendRequest
    ) async throws -> BusinessDocumentEmailResendResponse {
        throw APIError.transport("Unused test operation")
    }

}
