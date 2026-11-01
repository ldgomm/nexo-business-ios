import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessOperationalReadAccessTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let unauthorized = APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)
    private let offline = APIError.transport("Offline")

    private func history(_ sales: OperationalSalesRepository, _ docs: OperationalDocumentsRepository, permissions: Set<String> = ["*"]) -> SalesHistoryViewModel {
        SalesHistoryViewModel(organizationId: "org_test", branchId: "branch_test", revisions: BusinessRevisions(catalogRevision: "cat_test", taxConfigurationRevision: "tax_test"), effectivePermissions: permissions, historyRepository: sales, documentsRepository: docs)
    }

    private func receivables(_ repo: OperationalReceivablesRepository, _ customers: OperationalCustomersRepository? = nil, permissions: Set<String> = ["*"]) -> ReceivablesListViewModel {
        ReceivablesListViewModel(organizationId: "org_test", branchId: "branch_test", effectivePermissions: permissions, receivablesRepository: repo, customersRepository: customers)
    }

    private func documents(_ repo: OperationalDocumentsRepository, permissions: Set<String> = ["*"]) -> BusinessElectronicDocumentsViewModel {
        BusinessElectronicDocumentsViewModel(organizationId: "org_test", effectivePermissions: permissions, documentsRepository: repo)
    }

    private func sale(documentStatus: String = "not_required", number: String? = nil) -> BusinessSale {
        BusinessSale(id: "sale_test", number: number, organizationId: "org_test", branchId: "branch_test", customerId: "customer_test", customerName: "Cliente de prueba", status: "confirmed", paymentStatus: "paid", documentStatus: documentStatus, totals: BusinessSaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"), taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")))
    }

    private var document: BusinessDocument {
        BusinessDocument(id: "document_test", saleId: "sale_test", type: "electronic_invoice", status: "AUTHORIZED", number: "TEST-001", customerName: "Cliente de prueba", total: "12.00")
    }

    private func debt(named: Bool = true) -> ReceivableRecord {
        ReceivableRecord(id: "debt_test", saleId: "sale_test", customerId: "customer_test", customerName: named ? "Cliente de prueba" : nil, status: "open", amount: MoneyAmount(amount: "12.00"), balance: MoneyAmount(amount: "5.00"))
    }

    func testHistoryDenialClearsSalesDocumentsAndPagination() async {
        for denial in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = OperationalSalesRepository()
            let docs = OperationalDocumentsRepository()
            let model = history(repo, docs)
            repo.items = [sale(documentStatus: "AUTHORIZED")]
            docs.items = [document]
            await model.load()
            XCTAssertFalse(model.primaryDocumentBySaleId.isEmpty)
            repo.failure = denial
            model.query = "Previous customer search"
            await model.load()
            XCTAssertTrue(model.isAccessDenied)
            XCTAssertTrue(model.sales.isEmpty)
            XCTAssertTrue(model.primaryDocumentBySaleId.isEmpty)
            XCTAssertNil(model.total)
            XCTAssertNil(model.hasMore)
            XCTAssertNil(model.infoMessage)
            XCTAssertEqual(model.query, "")
        }
    }

    func testHistoryLocalPermissionGateDoesNotCallRepository() async {
        let repo = OperationalSalesRepository()
        let model = history(repo, OperationalDocumentsRepository(), permissions: [])
        await model.load()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertEqual(repo.calls, 0)
        XCTAssertEqual(model.errorMessage, "No tienes permiso para consultar ventas.")
    }

    func testHistoryFallbackDenialDoesNotBecomeNoResults() async {
        let repo = OperationalSalesRepository()
        let model = history(repo, OperationalDocumentsRepository())
        model.query = "Previous sale"
        model.useDateFilter = true
        repo.handler = { request in
            if request.date == nil { throw self.forbidden }
            return BusinessSalesHistoryResponse(sales: [], total: 0, hasMore: false)
        }
        await model.load()
        XCTAssertEqual(repo.calls, 2)
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertNil(model.infoMessage)
        XCTAssertNil(model.total)
    }

    func testHistoryTransportFailureRetainsPreviousResult() async {
        let repo = OperationalSalesRepository()
        let model = history(repo, OperationalDocumentsRepository())
        repo.items = [sale()]
        await model.load()
        repo.failure = offline
        await model.load()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.sales.map(\.id), ["sale_test"])
        XCTAssertEqual(model.total, 1)
        XCTAssertNotNil(model.errorMessage)
    }

    func testHistoryFreshReadRestoresAccessAfterDenial() async {
        let repo = OperationalSalesRepository()
        let model = history(repo, OperationalDocumentsRepository())
        repo.failure = forbidden
        await model.load()
        repo.failure = nil
        repo.items = [sale()]
        await model.loadIfNeeded()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.sales.map(\.id), ["sale_test"])
        XCTAssertNil(model.errorMessage)
    }

    func testHistoryOldEditorCannotRepopulateAfterRecovery() async {
        let repo = OperationalSalesRepository()
        let model = history(repo, OperationalDocumentsRepository())
        let old = model.accessGeneration
        model.recordAccessFailure(forbidden)
        XCTAssertFalse(model.applySaleUpdate(sale().replacingElectronicDocument(document), generation: old))
        await model.load()
        XCTAssertFalse(model.applySaleUpdate(sale().replacingElectronicDocument(document), generation: old))
        XCTAssertTrue(model.sales.isEmpty)
        XCTAssertTrue(model.primaryDocumentBySaleId.isEmpty)
    }

    func testHistoryLateSearchCannotRestoreRevokedData() async {
        let repo = OperationalSalesRepository()
        let model = history(repo, OperationalDocumentsRepository())
        let held = OperationalHeldResult<BusinessSalesHistoryResponse>()
        repo.handler = { _ in try await held.value() }
        let task = Task { await model.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        model.recordAccessFailure(forbidden)
        held.resolve(BusinessSalesHistoryResponse(sales: [sale()], total: 1, hasMore: false))
        await task.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.sales.isEmpty)
        XCTAssertNil(model.total)
        XCTAssertFalse(model.isLoading)
    }

    func testHistoryPrimaryDocumentDenialStopsAllFallbacks() async {
        let repo = OperationalSalesRepository()
        let docs = OperationalDocumentsRepository()
        let model = history(repo, docs)
        repo.items = [sale(documentStatus: "AUTHORIZED", number: "SALE-TEST")]
        docs.failure = forbidden
        await model.load()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.sales.isEmpty)
        XCTAssertNil(model.total)
        XCTAssertEqual(docs.electronicCalls, 1)
        XCTAssertEqual(docs.legacyCalls, 0)
    }

    func testHistoryAlternateDocumentDenialStopsLegacyFallback() async {
        let repo = OperationalSalesRepository()
        let docs = OperationalDocumentsRepository()
        let model = history(repo, docs)
        repo.items = [sale(documentStatus: "AUTHORIZED", number: "SALE-TEST")]
        docs.handler = { filters in
            if filters.saleId != "sale_test" { throw self.forbidden }
            return BusinessElectronicDocumentsResponse(documents: [])
        }
        await model.load()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertEqual(docs.electronicCalls, 2)
        XCTAssertEqual(docs.legacyCalls, 0)
        XCTAssertTrue(model.primaryDocumentBySaleId.isEmpty)
    }

    func testHistoryLegacyDocumentDenialIsPropagated() async {
        let repo = OperationalSalesRepository()
        let docs = OperationalDocumentsRepository()
        let model = history(repo, docs)
        repo.items = [sale(documentStatus: "AUTHORIZED")]
        docs.legacyFailure = unauthorized
        await model.load()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertEqual(docs.legacyCalls, 1)
        XCTAssertTrue(model.sales.isEmpty)
    }

    func testHistoryDocumentTransportFailureStillAllowsLegacyRead() async {
        let repo = OperationalSalesRepository()
        let docs = OperationalDocumentsRepository()
        let model = history(repo, docs)
        repo.items = [sale(documentStatus: "AUTHORIZED")]
        docs.failure = offline
        docs.legacyItems = [document]
        await model.load()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.sales.map(\.id), ["sale_test"])
        XCTAssertEqual(model.primaryDocument(for: model.sales[0])?.id, document.id)
        XCTAssertEqual(docs.legacyCalls, 1)
    }

    func testHistoryLateDocumentCannotCommitPartialCounts() async {
        let repo = OperationalSalesRepository()
        let docs = OperationalDocumentsRepository()
        let model = history(repo, docs)
        repo.items = [sale(documentStatus: "AUTHORIZED")]
        let held = OperationalHeldResult<BusinessElectronicDocumentsResponse>()
        docs.handler = { _ in try await held.value() }
        let task = Task { await model.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        XCTAssertNil(model.total)
        model.recordAccessFailure(forbidden)
        held.resolve(BusinessElectronicDocumentsResponse(documents: [document]))
        await task.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.sales.isEmpty)
        XCTAssertTrue(model.primaryDocumentBySaleId.isEmpty)
        XCTAssertNil(model.total)
    }

    func testHistoryCachedDocumentAccessorReturnsNothingWhenDenied() {
        let model = history(OperationalSalesRepository(), OperationalDocumentsRepository())
        let enriched = sale().replacingElectronicDocument(document)
        XCTAssertNotNil(model.primaryDocument(for: enriched))
        model.recordAccessFailure(forbidden)
        XCTAssertNil(model.primaryDocument(for: enriched))
    }

    func testReceivablesDenialClearsRowsCountsAndCollectAccess() async {
        for denial in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = OperationalReceivablesRepository()
            let model = receivables(repo)
            repo.items = [debt()]
            await model.refresh()
            repo.failure = denial
            model.query = "Previous customer"
            await model.refresh()
            XCTAssertTrue(model.isAccessDenied)
            XCTAssertTrue(model.receivables.isEmpty)
            XCTAssertTrue(model.visibleReceivables.isEmpty)
            XCTAssertNil(model.total)
            XCTAssertNil(model.hasMore)
            XCTAssertFalse(model.canCollect)
            XCTAssertFalse(model.canCollect(debt()))
            XCTAssertEqual(model.activeSummaryText, "Acceso restringido")
            XCTAssertEqual(model.query, "")
            XCTAssertNil(model.infoMessage)
        }
    }

    func testReceivablesLocalPermissionGatePreventsRead() async {
        let repo = OperationalReceivablesRepository()
        let model = receivables(repo, permissions: [])
        await model.refresh()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertEqual(repo.calls, 0)
    }

    func testReceivablesTransportFailureRetainsPreviousRows() async {
        let repo = OperationalReceivablesRepository()
        let model = receivables(repo)
        repo.items = [debt()]
        await model.refresh()
        repo.failure = offline
        await model.refresh()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.receivables.map(\.id), ["debt_test"])
        XCTAssertEqual(model.total, 1)
    }

    func testReceivablesEmptySuccessIsDifferentFromDenial() async {
        let model = receivables(OperationalReceivablesRepository())
        await model.refresh()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.infoMessage, "No hay cuentas por cobrar con este filtro.")
        XCTAssertEqual(model.total, 0)
    }

    func testReceivablesFreshReadRestoresAccess() async {
        let repo = OperationalReceivablesRepository()
        let model = receivables(repo)
        repo.failure = forbidden
        await model.refresh()
        repo.failure = nil
        repo.items = [debt()]
        await model.loadIfNeeded()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.receivables.map(\.id), ["debt_test"])
        XCTAssertTrue(model.canCollect)
    }

    func testReceivablesLateReadCannotUndoDenial() async {
        let repo = OperationalReceivablesRepository()
        let model = receivables(repo)
        let held = OperationalHeldResult<ReceivablesListResponse>()
        repo.handler = { try await held.value() }
        let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        model.recordAccessFailure(forbidden)
        held.resolve(ReceivablesListResponse(receivables: [debt()], total: 1, hasMore: false))
        await task.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.receivables.isEmpty)
        XCTAssertNil(model.total)
        XCTAssertFalse(model.isLoading)
    }

    func testReceivablesCustomerNameDenialIsPropagated() async {
        let repo = OperationalReceivablesRepository()
        let customers = OperationalCustomersRepository()
        let model = receivables(repo, customers)
        repo.items = [debt(named: false)]
        customers.failure = forbidden
        await model.refresh()
        XCTAssertEqual(customers.calls, 1)
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.receivables.isEmpty)
        XCTAssertNil(model.total)
        XCTAssertNil(model.infoMessage)
    }

    func testReceivablesCustomerNameTransportFailureRetainsDebt() async {
        let repo = OperationalReceivablesRepository()
        let customers = OperationalCustomersRepository()
        let model = receivables(repo, customers)
        repo.items = [debt(named: false)]
        customers.failure = offline
        await model.refresh()
        XCTAssertEqual(customers.calls, 1)
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.receivables.map(\.id), ["debt_test"])
    }

    func testReceivablesLateCustomerNameCannotRestoreRows() async {
        let repo = OperationalReceivablesRepository()
        let customers = OperationalCustomersRepository()
        let model = receivables(repo, customers)
        repo.items = [debt(named: false)]
        let held = OperationalHeldResult<CustomersSearchResponse>()
        customers.handler = { try await held.value() }
        let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        model.recordAccessFailure(forbidden)
        held.resolve(CustomersSearchResponse(customers: [BusinessCustomer(id: "customer_test", displayName: "Cliente de prueba", identificationType: .cedula, identificationNumber: "0000000000")]))
        await task.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.receivables.isEmpty)
        XCTAssertNil(model.total)
    }

    func testReceivablesOldCollectionCannotRepopulateAfterRecovery() async {
        let model = receivables(OperationalReceivablesRepository())
        let old = model.accessGeneration
        model.recordAccessFailure(forbidden)
        XCTAssertFalse(model.applyCollectionUpdate(debt(), generation: old))
        await model.refresh()
        XCTAssertFalse(model.applyCollectionUpdate(debt(), generation: old))
        XCTAssertTrue(model.receivables.isEmpty)
    }

    func testElectronicDocumentsDenialClearsDocumentsAndSaleFilter() async {
        for denial in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = OperationalDocumentsRepository()
            let model = documents(repo)
            repo.items = [document]
            await model.load()
            model.saleIdFilter = "sale_test"
            repo.failure = denial
            await model.load()
            XCTAssertTrue(model.isAccessDenied)
            XCTAssertTrue(model.documents.isEmpty)
            XCTAssertEqual(model.saleIdFilter, "")
            XCTAssertNil(model.infoMessage)
        }
    }

    func testElectronicDocumentsLocalPermissionGatePreventsRead() async {
        let repo = OperationalDocumentsRepository()
        let model = documents(repo, permissions: [])
        await model.load()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertEqual(repo.electronicCalls, 0)
    }

    func testElectronicDocumentsTransportFailureRetainsPreviousDocuments() async {
        let repo = OperationalDocumentsRepository()
        let model = documents(repo)
        repo.items = [document]
        await model.load()
        repo.failure = offline
        await model.load()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.documents.map(\.id), [document.id])
    }

    func testElectronicDocumentsFreshReadRestoresAccess() async {
        let repo = OperationalDocumentsRepository()
        let model = documents(repo)
        repo.failure = forbidden
        await model.load()
        repo.failure = nil
        repo.items = [document]
        await model.clearFiltersAndReload()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.documents.map(\.id), [document.id])
        XCTAssertNil(model.errorMessage)
    }

    func testElectronicDocumentsLateResponseCannotUndoDenial() async {
        let repo = OperationalDocumentsRepository()
        let model = documents(repo)
        let held = OperationalHeldResult<BusinessElectronicDocumentsResponse>()
        repo.handler = { _ in try await held.value() }
        let task = Task { await model.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        model.recordAccessFailure(forbidden)
        held.resolve(BusinessElectronicDocumentsResponse(documents: [document]))
        await task.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.documents.isEmpty)
        XCTAssertFalse(model.isLoading)
    }

    func testElectronicDocumentsEmptySuccessIsNotDenial() async {
        let model = documents(OperationalDocumentsRepository())
        await model.load()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.infoMessage, "No hay comprobantes electrónicos para mostrar.")
        XCTAssertNil(model.errorMessage)
    }

    func testElectronicDocumentsRevisionFailurePreservesContextGuidance() async {
        let repo = OperationalDocumentsRepository()
        let model = documents(repo)
        repo.items = [document]
        await model.load()
        repo.failure = APIError.server(statusCode: 428, code: "missing_required_revision", message: "Precondition required", requestId: nil)
        await model.load()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.documents.map(\.id), [document.id])
        XCTAssertEqual(model.infoMessage, "Actualiza el contexto del negocio antes de continuar.")
    }

    func testElectronicDocumentsDiagnosticTextDoesNotCreateFalseDenial() async {
        let repo = OperationalDocumentsRepository()
        let model = documents(repo)
        repo.items = [document]
        await model.load()
        repo.failure = APIError.transport("Diagnostic with 401 and 403 in text")
        await model.load()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.documents.map(\.id), [document.id])
    }
}

@MainActor
private final class OperationalHeldResult<Value> {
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
private final class OperationalSalesRepository: SalesHistoryRepository {
    var items: [BusinessSale] = []
    var failure: APIError?
    var calls = 0
    var handler: ((SalesHistorySearchRequest) async throws -> BusinessSalesHistoryResponse)?
    func searchSales(
        organizationId: String,
        request: SalesHistorySearchRequest
    ) async throws -> BusinessSalesHistoryResponse {
        calls += 1
        if let handler { return try await handler(request) }
        if let failure { throw failure }
        return BusinessSalesHistoryResponse(sales: items, total: items.count, hasMore: false)
    }

}

@MainActor
private final class OperationalReceivablesRepository: ReceivablesRepository {
    var items: [ReceivableRecord] = []
    var failure: APIError?
    var calls = 0
    var handler: (() async throws -> ReceivablesListResponse)?
    func list(
        organizationId: String,
        customerId: String?,
        status: String?,
        limit: Int
    ) async throws -> ReceivablesListResponse {
        calls += 1
        if let handler { return try await handler() }
        if let failure { throw failure }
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
private final class OperationalCustomersRepository: CustomersRepository {
    var failure: APIError?
    var calls = 0
    var handler: (() async throws -> CustomersSearchResponse)?
    func search(
        organizationId: String,
        query: String,
        limit: Int
    ) async throws -> CustomersSearchResponse {
        calls += 1
        if let handler { return try await handler() }
        if let failure { throw failure }
        return CustomersSearchResponse(customers: [])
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
private final class OperationalDocumentsRepository: BusinessDocumentsRepository {
    var items: [BusinessDocument] = []
    var legacyItems: [BusinessDocument] = []
    var failure: APIError?
    var legacyFailure: APIError?
    var electronicCalls = 0
    var legacyCalls = 0
    var handler: ((BusinessElectronicDocumentFilters) async throws -> BusinessElectronicDocumentsResponse)?
    func list(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessDocumentsResponse {
        legacyCalls += 1
        if let legacyFailure { throw legacyFailure }
        return BusinessDocumentsResponse(documents: legacyItems)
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
        electronicCalls += 1
        if let handler { return try await handler(filters) }
        if let failure { throw failure }
        return BusinessElectronicDocumentsResponse(documents: items)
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
