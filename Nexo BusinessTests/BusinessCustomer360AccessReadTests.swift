import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessCustomer360AccessReadTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private var denials: [APIError] { [forbidden, .server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil), .missingAccessToken] }

    private func hidden(_ model: Customer360AccessViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(model.snapshot, file: file, line: line)
        XCTAssertNil(model.visibleCustomer, file: file, line: line)
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertFalse(model.hasSelection, file: file, line: line)
    }

    func testPrefilledSeedNeverGrantsPresentation() async {
        let base = AccessData()
        base.sales.items = [base.sale()]
        await base.model.refresh()
        XCTAssertFalse(base.model.sales.isEmpty)
        let owner = Customer360AccessViewModel(seed: base.model, customersRepository: AccessCustomersRepository())
        hidden(owner)
        XCTAssertFalse(owner.select(.sale(base.sale())))
    }

    func testOwnReadPublishesFreshCustomerInsteadOfSeedFields() async {
        let f = AccessFixture()
        f.customers.items = [f.customer(name: "Nombre actualizado")]
        f.sales.items = [f.base.sale()]
        f.receivables.items = [f.base.receivable()]
        f.documents.items = [f.base.document()]
        await f.model.refresh()
        XCTAssertEqual(f.model.visibleCustomer?.displayName, "Nombre actualizado")
        XCTAssertEqual(f.model.snapshot?.sales.map(\.id), ["sale_360"])
        XCTAssertEqual(f.model.snapshot?.pendingBalanceDisplay, "USD 5.00")
        XCTAssertFalse(f.model.isAccessDenied)
    }

    func testCustomerQueryIsOrganizationScopedWithExistingLimit() async {
        let f = AccessFixture()
        await f.model.refresh()
        XCTAssertEqual(f.customers.organizations, ["org_360"])
        XCTAssertEqual(f.customers.queries, ["0000000000"])
        XCTAssertEqual(f.customers.limits, [50])
        XCTAssertTrue(f.model.hasAuthorizedRead)
    }

    func testHomonymCannotAuthorizeForeignCustomer() async {
        let f = AccessFixture()
        f.customers.items = [f.customer(id: "other")]
        await f.model.refresh()
        hidden(f.model)
        XCTAssertEqual(f.sales.calls, 0)
        XCTAssertTrue(f.receivables.customerIds.isEmpty)
    }

    func testDuplicateExactCustomerRowsAreAmbiguous() async {
        let f = AccessFixture()
        f.customers.items = [f.customer(), f.customer()]
        await f.model.refresh()
        hidden(f.model)
        XCTAssertEqual(f.sales.calls, 0)
        XCTAssertTrue(f.receivables.customerIds.isEmpty)
    }

    func testInactiveBlankAndFinalConsumerRowsCannotPublish() async {
        let f = AccessFixture()
        let rows = [f.customer(name: " "), f.customer(status: "inactive"), f.customer(status: "unknown"),
            f.customer(name: "Consumidor final"), f.customer(kind: .finalConsumer)]
        for row in rows {
            f.customers.items = [row]
            await f.model.refresh()
            hidden(f.model)
        }
        XCTAssertTrue(f.receivables.customerIds.isEmpty)
        XCTAssertEqual(f.sales.calls, 0)
    }

    func testMissingRepositoryCannotReuseSeedOrReadMovements() async {
        let base = AccessData()
        let model = Customer360AccessViewModel(seed: base.model, customersRepository: nil)
        await model.refresh()
        hidden(model)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(base.sales.calls, 0)
        XCTAssertTrue(base.receivables.customerIds.isEmpty)
    }

    func testMissingCustomerPermissionStopsAllReads() async {
        let f = AccessFixture(permissions: ["sales.view", "receivables.view", "documents.view"])
        await f.model.refresh()
        hidden(f.model)
        XCTAssertTrue(f.model.isAccessDenied)
        XCTAssertEqual(f.customers.calls, 0)
    }

    func testInvalidScopeOrCustomerIdStopsAllReads() async {
        for pair in [("", "customer_A"), (" org_360", "customer_A"), ("org_360", ""), ("org_360", "customer_A ")] {
            let base = AccessData(organizationId: pair.0, customerId: pair.1)
            let customers = AccessCustomersRepository()
            let model = Customer360AccessViewModel(seed: base.model, customersRepository: customers)
            await model.refresh()
            hidden(model)
            XCTAssertEqual(customers.calls, 0)
        }
    }

    func testCustomerOnlyPermissionDoesNotInventMovementReads() async {
        let f = AccessFixture(permissions: ["customers.view"])
        await f.model.refresh()
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertEqual(f.model.visibleCustomer?.id, "customer_A")
        XCTAssertEqual(f.model.snapshot?.canViewSales, false)
        XCTAssertEqual(f.model.snapshot?.canViewReceivables, false)
        XCTAssertEqual(f.model.snapshot?.canViewDocuments, false)
        XCTAssertEqual(f.sales.calls, 0)
        XCTAssertTrue(f.receivables.customerIds.isEmpty)
        XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
    }

    func testIdentityDenialsConcealAndPropagateOnce() async {
        for error in denials {
            var callbacks = 0
            let f = AccessFixture(onDenied: { _ in callbacks += 1 })
            f.customers.failure = error
            await f.model.refresh()
            hidden(f.model)
            XCTAssertTrue(f.model.isAccessDenied)
            XCTAssertEqual(callbacks, 1)
            XCTAssertEqual(f.sales.calls, 0)
        }
    }

    func testTransportFailureConcealsPreviousReadWithoutClaimingDenial() async {
        let f = AccessFixture()
        await f.model.refresh()
        XCTAssertTrue(f.model.hasAuthorizedRead)
        f.customers.failure = .transport("Internal diagnostic")
        await f.model.refresh()
        hidden(f.model)
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertNotNil(f.model.errorMessage)
        XCTAssertFalse(f.model.errorMessage?.contains("Internal diagnostic") ?? false)
    }

    func testRefreshImmediatelyHidesProfileAndChildren() async {
        let f = AccessFixture()
        f.sales.items = [f.base.sale()]
        await f.model.refresh()
        XCTAssertTrue(f.model.select(.sale(f.model.snapshot!.sales[0])))
        let held = AccessHeld<CustomersSearchResponse>()
        f.customers.handler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        hidden(f.model)
        XCTAssertTrue(f.model.isLoading)
        held.resolve(.init(customers: [f.customer()]))
        await task.value
        XCTAssertTrue(f.model.hasAuthorizedRead)
    }

    func testLateIdentitySuccessCannotReplaceNewRead() async {
        let f = AccessFixture()
        let held = AccessHeld<CustomersSearchResponse>()
        f.customers.handler = { try await held.value() }
        let old = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        f.customers.handler = nil
        f.customers.items = [f.customer(name: "Actual")]
        await f.model.refresh()
        let count = f.receivables.customerIds.count
        held.resolve(.init(customers: [f.customer(name: "Anterior")]))
        await old.value
        XCTAssertEqual(f.model.visibleCustomer?.displayName, "Actual")
        XCTAssertEqual(f.receivables.customerIds.count, count)
    }

    func testLateIdentityDenialCannotDenyReplacement() async {
        var callbacks = 0
        let f = AccessFixture(onDenied: { _ in callbacks += 1 })
        let held = AccessHeld<CustomersSearchResponse>()
        f.customers.handler = { try await held.value() }
        let old = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        f.customers.handler = nil
        await f.model.refresh()
        held.fail(forbidden)
        await old.value
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertEqual(callbacks, 0)
    }

    func testCancelledIdentitySuccessCannotStartMovements() async {
        let f = AccessFixture()
        let held = AccessHeld<CustomersSearchResponse>()
        f.customers.handler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        task.cancel()
        held.resolve(.init(customers: [f.customer()]))
        await task.value
        hidden(f.model)
        XCTAssertTrue(f.receivables.customerIds.isEmpty)
        XCTAssertFalse(f.model.isLoading)
    }

    func testCancelledIdentityDenialCannotNotifyParent() async {
        var callbacks = 0
        let f = AccessFixture(onDenied: { _ in callbacks += 1 })
        let held = AccessHeld<CustomersSearchResponse>()
        f.customers.handler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        task.cancel()
        held.fail(forbidden)
        await task.value
        hidden(f.model)
        XCTAssertEqual(callbacks, 0)
        XCTAssertNil(f.model.errorMessage)
    }

    func testReceivableDenialConcealsVerifiedIdentity() async {
        var callbacks = 0
        let f = AccessFixture(onDenied: { _ in callbacks += 1 })
        f.receivables.listError = forbidden
        await f.model.refresh()
        hidden(f.model)
        XCTAssertTrue(f.model.isAccessDenied)
        XCTAssertEqual(callbacks, 1)
        XCTAssertEqual(f.sales.calls, 0)
    }

    func testSalesDenialConcealsVerifiedIdentity() async {
        var callbacks = 0
        let f = AccessFixture(onDenied: { _ in callbacks += 1 })
        f.sales.searchError = forbidden
        await f.model.refresh()
        hidden(f.model)
        XCTAssertEqual(callbacks, 1)
        XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
    }

    func testDocumentDenialConcealsEntireProjection() async {
        var callbacks = 0
        let f = AccessFixture(onDenied: { _ in callbacks += 1 })
        f.sales.items = [f.base.sale()]
        f.documents.listError = forbidden
        await f.model.refresh()
        hidden(f.model)
        XCTAssertTrue(f.model.isAccessDenied)
        XCTAssertEqual(callbacks, 1)
    }

    func testAggregateTransportFailureCannotPresentEmptyHistory() async {
        let f = AccessFixture()
        f.receivables.listError = .transport("Internal diagnostic")
        await f.model.refresh()
        hidden(f.model)
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertNotNil(f.model.errorMessage)
        XCTAssertFalse(f.model.errorMessage?.contains("Internal diagnostic") ?? false)
    }

    func testIdentityIsHiddenUntilDocumentHydrationCompletes() async {
        let f = AccessFixture()
        f.sales.items = [f.base.sale()]
        let held = AccessHeld<BusinessDocumentsResponse>()
        f.documents.listHandler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        hidden(f.model)
        held.resolve(.init(documents: [f.base.document()]))
        await task.value
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertEqual(f.model.snapshot?.documents.count, 1)
    }

    func testLateReceivableReadCannotStartSalesAfterReplacement() async {
        let f = AccessFixture()
        let held = AccessHeld<ReceivablesListResponse>()
        f.receivables.handler = { try await held.value() }
        let old = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        f.receivables.handler = nil
        await f.model.refresh()
        let calls = f.sales.calls
        held.resolve(.init(receivables: [], total: 0, hasMore: false))
        await old.value
        XCTAssertEqual(f.sales.calls, calls)
        XCTAssertTrue(f.model.hasAuthorizedRead)
    }

    func testSuspensionDuringSalesStopsRemainingQueries() async {
        let f = AccessFixture()
        let held = AccessHeld<BusinessSalesHistoryResponse>()
        f.sales.readHandler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        f.model.suspend()
        held.resolve(.init(sales: [f.base.sale()], total: 1, hasMore: false))
        await task.value
        hidden(f.model)
        XCTAssertEqual(f.sales.calls, 1)
        XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
    }

    func testCancellationDuringDocumentReadDoesNotUseFallbackOrContinue() async {
        let f = AccessFixture()
        f.sales.items = [f.base.sale(id: "sale_a"), f.base.sale(id: "sale_b")]
        let held = AccessHeld<BusinessDocumentsResponse>()
        f.documents.listHandler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        task.cancel()
        held.fail(APIError.transport("Cancelled read"))
        await task.value
        hidden(f.model)
        XCTAssertEqual(f.documents.requestedSaleIds.count, 1)
        XCTAssertNil(f.model.errorMessage)
    }

    func testContextInvalidationBlocksPendingAndFutureReads() async {
        var current = true
        let f = AccessFixture(isCurrent: { current })
        let held = AccessHeld<CustomersSearchResponse>()
        f.customers.handler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        current = false
        f.model.invalidateContext()
        held.resolve(.init(customers: [f.customer()]))
        await task.value
        current = true
        await f.model.resume()
        await f.model.refresh()
        hidden(f.model)
        XCTAssertEqual(f.customers.calls, 1)
    }

    func testSuspendResumeRequiresNewIdentityDespiteRecentRead() async {
        let f = AccessFixture()
        await f.model.refresh()
        f.model.suspend()
        hidden(f.model)
        f.customers.items = [f.customer(name: "Después de volver")]
        await f.model.resume()
        XCTAssertEqual(f.customers.calls, 2)
        XCTAssertEqual(f.model.visibleCustomer?.displayName, "Después de volver")
    }

    func testResumeDoesNotDuplicateInFlightRead() async {
        let f = AccessFixture()
        let held = AccessHeld<CustomersSearchResponse>()
        f.customers.handler = { try await held.value() }
        let task = Task { await f.model.resume() }
        await fulfillment(of: [held.entered], timeout: 3)
        await f.model.resume()
        XCTAssertEqual(f.customers.calls, 1)
        held.resolve(.init(customers: [f.customer()]))
        await task.value
        XCTAssertTrue(f.model.hasAuthorizedRead)
    }

    func testOldCompletionCannotClearReplacementLoadingState() async {
        let f = AccessFixture()
        let first = AccessHeld<CustomersSearchResponse>()
        f.customers.handler = { try await first.value() }
        let old = Task { await f.model.refresh() }
        await fulfillment(of: [first.entered], timeout: 3)
        let second = AccessHeld<CustomersSearchResponse>()
        f.customers.handler = { try await second.value() }
        let current = Task { await f.model.refresh() }
        await fulfillment(of: [second.entered], timeout: 3)
        first.resolve(.init(customers: [f.customer()]))
        await old.value
        XCTAssertTrue(f.model.isLoading)
        hidden(f.model)
        second.resolve(.init(customers: [f.customer()]))
        await current.value
        XCTAssertFalse(f.model.isLoading)
        XCTAssertTrue(f.model.hasAuthorizedRead)
    }

    func testSelectionRequiresCurrentFullRowAndGeneration() async {
        let f = AccessFixture()
        f.sales.items = [f.base.sale()]
        await f.model.refresh()
        XCTAssertFalse(f.model.select(.sale(f.base.sale(customerId: "other"))))
        let row = f.model.snapshot!.sales[0]
        let epoch = f.model.generation
        XCTAssertTrue(f.model.select(.sale(row)))
        XCTAssertTrue(f.model.canPresentSelection(generation: epoch))
        XCTAssertFalse(f.model.canPresentSelection(generation: epoch + 1))
        XCTAssertFalse(f.model.select(.sale(row)))
        XCTAssertTrue(f.model.finishSelection())
        hidden(f.model)
        XCTAssertFalse(f.model.canPresentSelection(generation: epoch))
    }

    func testCollectionReceiptCannotChangeSelectedAccountOrSale() async {
        let f = AccessFixture()
        f.receivables.items = [f.base.receivable()]
        await f.model.refresh()
        XCTAssertTrue(f.model.select(.receivable(f.model.snapshot!.receivables[0])))
        let epoch = f.model.generation
        XCTAssertFalse(f.model.applyCollected(f.base.receivable(id: "other"), generation: epoch))
        XCTAssertFalse(f.model.applyCollected(f.base.receivable(saleId: "other"), generation: epoch))
        XCTAssertFalse(f.model.applyCollected(f.base.receivable(), generation: epoch + 1))
        XCTAssertTrue(f.model.applyCollected(f.base.receivable(balance: "2.00"), generation: epoch))
        XCTAssertEqual(f.model.snapshot?.pendingBalanceDisplay, "USD 2.00")
        XCTAssertTrue(f.model.canPresentSelection(generation: epoch))
    }

    func testChildDenialUsesGenerationAndTransportDoesNotDeny() async {
        var callbacks = 0
        let f = AccessFixture(onDenied: { _ in callbacks += 1 })
        await f.model.refresh()
        let old = f.model.generation
        await f.model.refresh()
        XCTAssertFalse(f.model.receiveChildDenial(forbidden, generation: old))
        XCTAssertFalse(f.model.receiveChildDenial(APIError.transport("Offline"), generation: f.model.generation))
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertTrue(f.model.receiveChildDenial(forbidden, generation: f.model.generation))
        hidden(f.model)
        XCTAssertEqual(callbacks, 1)
        await f.model.refresh()
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertFalse(f.model.isAccessDenied)
    }

    func testDetachedProjectionCannotDenyNewRead() async {
        var callbacks = 0
        let f = AccessFixture(onDenied: { _ in callbacks += 1 })
        await f.model.refresh()
        let old = f.model.snapshot!
        await f.model.refresh()
        XCTAssertTrue(old.recordAccessFailure(forbidden))
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertEqual(callbacks, 0)
    }

    func testAuthorizedEmptyReadHasVerifiedProfile() async {
        let f = AccessFixture()
        await f.model.refresh()
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertEqual(f.model.snapshot?.hasAnyData, false)
        XCTAssertNotNil(f.model.snapshot?.infoMessage)
        XCTAssertEqual(f.customers.calls, 1)
        XCTAssertFalse(f.model.isAccessDenied)
    }

    func testAlreadyCancelledTaskCannotStartIdentityRead() async {
        let f = AccessFixture()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await f.model.refresh()
        }
        await task.value
        hidden(f.model)
        XCTAssertEqual(f.customers.calls, 0)
    }

    func testDocumentSelectionAndSuspendCannotReuseOldDestination() async {
        let f = AccessFixture()
        f.sales.items = [f.base.sale()]
        f.documents.items = [f.base.document()]
        await f.model.refresh()
        XCTAssertFalse(f.model.select(.document(f.base.document(saleId: "other"))))
        XCTAssertTrue(f.model.select(.document(f.model.snapshot!.documents[0])))
        let epoch = f.model.generation
        f.model.suspend()
        hidden(f.model)
        XCTAssertFalse(f.model.canPresentSelection(generation: epoch))
        XCTAssertFalse(f.model.receiveChildDenial(forbidden, generation: epoch))
    }
}

@MainActor
private final class AccessFixture {
    let base: AccessData
    let customers = AccessCustomersRepository()
    let model: Customer360AccessViewModel
    var sales: AccessSalesRepository { base.sales }
    var receivables: AccessReceivablesRepository { base.receivables }
    var documents: AccessDocumentsRepository { base.documents }
    init(permissions: Set<String> = ["business.full_access"], isCurrent: @escaping () -> Bool = { true },
         onDenied: @escaping (APIError) -> Void = { _ in }) {
        let base = AccessData(permissions: permissions)
        self.base = base
        model = Customer360AccessViewModel(seed: base.model, customersRepository: customers,
            isContextCurrent: isCurrent, onAccessDenied: onDenied)
    }
    func customer(id: String = "customer_A", name: String = "Cliente compartido", status: String? = "active",
                  kind: BusinessCustomerIdentificationType = .cedula) -> BusinessCustomer {
        BusinessCustomer(id: id, displayName: name, identificationType: kind, identificationNumber: "0000000000", status: status)
    }
}

@MainActor
private final class AccessCustomersRepository: CustomersRepository {
    var items = [BusinessCustomer(id: "customer_A", displayName: "Cliente compartido", identificationType: .cedula, identificationNumber: "0000000000")]
    var failure: APIError?
    var calls = 0
    var organizations: [String] = []
    var queries: [String] = []
    var limits: [Int] = []
    var handler: (() async throws -> CustomersSearchResponse)?
    func search(organizationId: String, query: String, limit: Int) async throws -> CustomersSearchResponse {
        calls += 1; organizations.append(organizationId); queries.append(query); limits.append(limit)
        if let handler { return try await handler() }
        if let failure { throw failure }
        return CustomersSearchResponse(customers: items)
    }
    func create(organizationId: String, idempotencyKey: IdempotencyKey, request: CreateCustomerRequest) async throws -> CustomerResponse {
        throw APIError.transport("Unused test operation")
    }
}

@MainActor
private final class AccessData {
    let sales: AccessSalesRepository
    let receivables: AccessReceivablesRepository
    let documents: AccessDocumentsRepository
    let model: CustomerDetail360ViewModel

    init(organizationId: String = "org_360", customerId: String = "customer_A", permissions: Set<String> = ["business.full_access"]) {
        let sales = AccessSalesRepository()
        let receivables = AccessReceivablesRepository()
        let documents = AccessDocumentsRepository()
        self.sales = sales
        self.receivables = receivables
        self.documents = documents
        model = CustomerDetail360ViewModel(
            organizationId: organizationId, branchId: "branch_360",
            revisions: BusinessRevisions(catalogRevision: "catalog_360", taxConfigurationRevision: "tax_360"),
            customer: BusinessCustomer(id: customerId, displayName: "Cliente compartido", identificationType: .cedula, identificationNumber: "0000000000"),
            effectivePermissions: permissions, salesHistoryRepository: sales, receivablesRepository: receivables, documentsRepository: documents)
    }

    func sale(id: String = "sale_360", organizationId: String? = "org_360", branchId: String = "branch_360",
              customerId: String? = "customer_A", snapshotId: String? = nil, receivableCustomerId: String? = nil,
              document: BusinessDocument? = nil) -> BusinessSale {
        BusinessSale(id: id, organizationId: organizationId, branchId: branchId, customerId: customerId,
            customerName: "Cliente compartido",
            customer: BusinessSaleCustomer(id: snapshotId, displayName: "Cliente compartido", identification: "0000000000"),
            status: "confirmed", electronicDocumentSummary: document, receivableCustomerId: receivableCustomerId,
            totals: BusinessSaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"),
                taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")))
    }

    func receivable(id: String = "receivable_360", saleId: String = "sale_360", customerId: String? = "customer_A",
                    snapshotId: String? = nil, branchId: String? = nil, balance: String = "5.00") -> ReceivableRecord {
        ReceivableRecord(id: id, saleId: saleId, customerId: customerId, customerName: "Cliente compartido",
            customerSnapshot: ReceivableCustomerSnapshot(id: snapshotId, displayName: "Cliente compartido"), branchId: branchId,
            status: "open", amount: MoneyAmount(amount: "12.00"), balance: MoneyAmount(amount: balance))
    }

    func document(id: String = "document_360", saleId: String = "sale_360", documentId: String? = nil,
                  organizationId: String? = nil, branchId: String? = nil) -> BusinessDocument {
        BusinessDocument(id: id, saleId: saleId, type: "electronic_invoice", status: "AUTHORIZED",
            documentId: documentId, organizationId: organizationId, branchId: branchId)
    }
}

@MainActor
private final class AccessSalesRepository: SalesHistoryRepository {
    var items: [BusinessSale] = []
    var searchError: APIError?
    var calls = 0
    var organizations: [String] = []
    var branches: [String] = []
    var handler: ((Int) -> [BusinessSale])?
    var readHandler: (() async throws -> BusinessSalesHistoryResponse)?
    func searchSales(
        organizationId: String,
        request: SalesHistorySearchRequest
    ) async throws -> BusinessSalesHistoryResponse {
        calls += 1
        organizations.append(organizationId)
        branches.append(request.branchId)
        if let readHandler { return try await readHandler() }
        if let searchError { throw searchError }
        let result = handler?(calls) ?? items
        return BusinessSalesHistoryResponse(sales: result, total: result.count, hasMore: false)
    }

}

@MainActor
private final class AccessReceivablesRepository: ReceivablesRepository {
    var items: [ReceivableRecord] = []
    var organizations: [String] = []
    var customerIds: [String?] = []
    var listError: APIError?
    var handler: (() async throws -> ReceivablesListResponse)?
    func list(
        organizationId: String,
        customerId: String?,
        status: String?,
        limit: Int
    ) async throws -> ReceivablesListResponse {
        organizations.append(organizationId)
        customerIds.append(customerId)
        if let handler { return try await handler() }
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
    var bySaleId: [String: [BusinessDocument]]?
    var requestedSaleIds: [String] = []
    var listError: APIError?
    var listHandler: (() async throws -> BusinessDocumentsResponse)?
    func list(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessDocumentsResponse {
        requestedSaleIds.append(saleId)
        if let listHandler { return try await listHandler() }
        if let listError { throw listError }
        return BusinessDocumentsResponse(documents: bySaleId?[saleId] ?? items)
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

@MainActor
private final class AccessHeld<Value> {
    let entered = XCTestExpectation(description: "Repository request suspended")
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?
    func value() async throws -> Value {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending in continuation = pending; entered.fulfill() }
    }
    func resolve(_ value: Value) { finish(.success(value)) }
    func fail(_ error: Error) { finish(.failure(error)) }
    private func finish(_ result: Result<Value, Error>) { self.result = result; continuation?.resume(with: result); continuation = nil }
}
