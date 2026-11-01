import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSalesAccessDenialTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let unauthorized = APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)
    private let offline = APIError.transport("Offline")

    private func detail(_ repo: SalesAccessRepository, initial: BusinessSale? = nil, permissions: Set<String> = ["*"], onDenied: @escaping (APIError) -> Void = { _ in }) -> SaleDetailViewModel {
        SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test", revisions: SalesAccessFixture.revisions, initialSale: initial ?? SalesAccessFixture.sale(), effectivePermissions: permissions, salesRepository: repo, onAccessDenied: onDenied)
    }

    private func pending(_ repo: SalesAccessPendingRepository, permissions: Set<String> = ["*"], branch: String = "branch_test") -> UnpaidSalesListViewModel {
        UnpaidSalesListViewModel(organizationId: "org_test", branchId: branch, revisions: SalesAccessFixture.revisions, effectivePermissions: permissions, pendingRepository: repo)
    }

    private func history(_ repo: SalesAccessHistoryRepository, _ docs: SalesAccessDocumentsRepository) -> SalesHistoryViewModel {
        SalesHistoryViewModel(organizationId: "org_test", branchId: "branch_test", revisions: SalesAccessFixture.revisions, effectivePermissions: ["*"], historyRepository: repo, documentsRepository: docs)
    }

    func testDetailReadDenialsClearSaleAndBlockCachedActions() async {
        for denial in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = SalesAccessRepository()
            var failures = 0
            let model = detail(repo, initial: SalesAccessFixture.sale(document: SalesAccessFixture.document), onDenied: { _ in failures += 1 })
            model.cancelReason = "Previous reason"
            model.infoMessage = "Previous success"
            repo.readFailure = denial
            await model.load()
            XCTAssertTrue(model.isAccessDenied)
            XCTAssertNil(model.sale)
            XCTAssertEqual(model.cancelReason, "")
            XCTAssertNil(model.infoMessage)
            XCTAssertTrue(model.hasAttemptedLoad)
            XCTAssertFalse(model.canConfirm)
            XCTAssertFalse(model.canCancel)
            XCTAssertFalse(model.canCollect)
            XCTAssertFalse(model.canEditSale)
            XCTAssertFalse(model.canNavigateToDocuments(for: SalesAccessFixture.sale(document: SalesAccessFixture.document)))
            XCTAssertFalse(model.canViewElectronicDocumentDetail(SalesAccessFixture.document))
            XCTAssertFalse(model.canDownloadElectronicDocumentRide(SalesAccessFixture.document))
            XCTAssertFalse(model.canDownloadElectronicDocumentXml(SalesAccessFixture.document))
            XCTAssertEqual(failures, 1)
        }
    }

    func testDetailTransportErrorKeepsExistingSale() async {
        let repo = SalesAccessRepository()
        var failures = 0
        let model = detail(repo, onDenied: { _ in failures += 1 })
        repo.readFailure = offline
        await model.load()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertNotNil(model.sale)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(failures, 0)
    }

    func testDetailFreshReadRecoversWithoutOldDocumentCache() async {
        let repo = SalesAccessRepository()
        let model = detail(repo, initial: SalesAccessFixture.sale(document: SalesAccessFixture.document))
        repo.readFailure = forbidden
        await model.load()
        repo.readFailure = nil
        await model.refresh()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.sale?.id, "sale_test")
        XCTAssertNil(model.sale?.primaryElectronicDocument)
        XCTAssertNil(model.errorMessage)
        XCTAssertTrue(model.canConfirm)
    }

    func testDetailOldCallbacksStayBlockedAfterRecovery() async {
        let repo = SalesAccessRepository()
        let model = detail(repo)
        let old = model.accessGeneration
        model.recordAccessFailure(forbidden)
        XCTAssertFalse(model.applySaleUpdate(SalesAccessFixture.sale(status: "canceled"), generation: old))
        await model.load()
        XCTAssertFalse(model.applySaleUpdate(SalesAccessFixture.sale(status: "canceled"), generation: old))
        XCTAssertFalse(model.canPresentResult(from: old))
        XCTAssertEqual(model.sale?.status, "draft")
        XCTAssertTrue(model.applySaleUpdate(SalesAccessFixture.sale(status: "confirmed"), generation: model.accessGeneration))
        XCTAssertEqual(model.sale?.status, "confirmed")
    }

    func testDetailLateReadCannotUndoDownloadDenial() async {
        let repo = SalesAccessRepository()
        let docs = SalesAccessDocumentsRepository()
        let model = detail(repo)
        let held = SalesAccessHeld<BusinessSaleDetailResponse>()
        repo.readHandler = { try await held.value() }
        let read = Task { await model.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        docs.fileFailure = forbidden
        let file = await model.prepareElectronicDocumentFile(SalesAccessFixture.document, xml: false, repository: docs)
        XCTAssertNil(file)
        held.resolve(BusinessSaleDetailResponse(sale: SalesAccessFixture.sale()))
        await read.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertNil(model.sale)
        XCTAssertFalse(model.isLoading)
    }

    func testConfirmDenialClearsSaleAndNotifiesParent() async {
        let repo = SalesAccessRepository()
        var failures = 0
        let model = detail(repo, onDenied: { _ in failures += 1 })
        repo.confirmFailure = forbidden
        let result = await model.confirm()
        XCTAssertNil(result)
        XCTAssertEqual(repo.confirmCalls, 1)
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertNil(model.sale)
        XCTAssertNil(model.infoMessage)
        XCTAssertFalse(model.isConfirming)
        XCTAssertEqual(failures, 1)
    }

    func testCancelDenialClearsSaleAndReason() async {
        let repo = SalesAccessRepository()
        let model = detail(repo)
        model.cancelReason = "Previous reason"
        repo.cancelFailure = unauthorized
        await model.cancel()
        XCTAssertEqual(repo.cancelCalls, 1)
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertNil(model.sale)
        XCTAssertEqual(model.cancelReason, "")
        XCTAssertFalse(model.isCanceling)
    }

    func testLateConfirmationCannotRestoreSaleAfterReadDenial() async {
        let repo = SalesAccessRepository()
        let model = detail(repo)
        let held = SalesAccessHeld<ConfirmSaleResponse>()
        repo.confirmHandler = { try await held.value() }
        let confirm = Task { await model.confirm() }
        await fulfillment(of: [held.entered], timeout: 3)
        repo.readFailure = forbidden
        await model.load()
        held.resolve(ConfirmSaleResponse(sale: SalesAccessFixture.sale(status: "confirmed")))
        let result = await confirm.value
        XCTAssertNil(result)
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertNil(model.sale)
        XCTAssertNil(model.infoMessage)
    }

    func testLateCancellationCannotRestoreSaleAfterReadDenial() async {
        let repo = SalesAccessRepository()
        let model = detail(repo)
        let held = SalesAccessHeld<CancelSaleResponse>()
        repo.cancelHandler = { try await held.value() }
        let cancel = Task { await model.cancel() }
        await fulfillment(of: [held.entered], timeout: 3)
        repo.readFailure = forbidden
        await model.load()
        held.resolve(CancelSaleResponse(sale: SalesAccessFixture.sale(status: "canceled")))
        await cancel.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertNil(model.sale)
        XCTAssertNil(model.infoMessage)
    }

    func testConfirmationTransportErrorRetainsSale() async {
        let repo = SalesAccessRepository()
        let model = detail(repo)
        repo.confirmFailure = offline
        let result = await model.confirm()
        XCTAssertNil(result)
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.sale?.status, "draft")
        XCTAssertNotNil(model.errorMessage)
    }

    func testCancellationTransportErrorRetainsReasonAndSale() async {
        let repo = SalesAccessRepository()
        let model = detail(repo)
        repo.cancelFailure = offline
        model.cancelReason = "Retry reason"
        await model.cancel()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.sale?.status, "draft")
        XCTAssertEqual(model.cancelReason, "Retry reason")
    }

    func testDeniedDetailCannotSendNewCommands() async {
        let repo = SalesAccessRepository()
        let model = detail(repo)
        model.recordAccessFailure(forbidden)
        let result = await model.confirm()
        await model.cancel()
        XCTAssertNil(result)
        XCTAssertEqual(repo.confirmCalls, 0)
        XCTAssertEqual(repo.cancelCalls, 0)
    }

    func testRideDenialClearsSaleAndNotifiesParent() async {
        let repo = SalesAccessDocumentsRepository()
        var failures = 0
        let model = detail(SalesAccessRepository(), onDenied: { _ in failures += 1 })
        repo.fileFailure = forbidden
        let result = await model.prepareElectronicDocumentFile(SalesAccessFixture.document, xml: false, repository: repo)
        XCTAssertNil(result)
        XCTAssertEqual(repo.rideCalls, 1)
        XCTAssertNil(model.sale)
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertEqual(failures, 1)
    }

    func testXmlDenialClearsSale() async {
        let repo = SalesAccessDocumentsRepository()
        let model = detail(SalesAccessRepository())
        repo.fileFailure = unauthorized
        let result = await model.prepareElectronicDocumentFile(SalesAccessFixture.document, xml: true, repository: repo)
        XCTAssertNil(result)
        XCTAssertEqual(repo.xmlCalls, 1)
        XCTAssertNil(model.sale)
        XCTAssertTrue(model.isAccessDenied)
    }

    func testLateRideCannotBePresentedAfterReadDenial() async {
        let repo = SalesAccessRepository()
        let docs = SalesAccessDocumentsRepository()
        let model = detail(repo)
        let held = SalesAccessHeld<BusinessDocumentDownloadedFile>()
        docs.fileHandler = { try await held.value() }
        let download = Task { await model.prepareElectronicDocumentFile(SalesAccessFixture.document, xml: false, repository: docs) }
        await fulfillment(of: [held.entered], timeout: 3)
        repo.readFailure = forbidden
        await model.load()
        held.resolve(SalesAccessFixture.file)
        let result = await download.value
        XCTAssertNil(result)
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertNil(model.sale)
    }

    func testLateXmlStaysRejectedAfterFreshSaleRead() async {
        let repo = SalesAccessRepository()
        let docs = SalesAccessDocumentsRepository()
        let model = detail(repo)
        let held = SalesAccessHeld<BusinessDocumentDownloadedFile>()
        docs.fileHandler = { try await held.value() }
        let download = Task { await model.prepareElectronicDocumentFile(SalesAccessFixture.document, xml: true, repository: docs) }
        await fulfillment(of: [held.entered], timeout: 3)
        repo.readFailure = forbidden
        await model.load()
        repo.readFailure = nil
        await model.load()
        held.resolve(SalesAccessFixture.file)
        let result = await download.value
        XCTAssertNil(result)
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.sale?.id, "sale_test")
        XCTAssertNil(model.errorMessage)
    }

    func testFileTransportErrorRetainsSale() async {
        for xml in [false, true] {
            let docs = SalesAccessDocumentsRepository()
            let model = detail(SalesAccessRepository())
            docs.fileFailure = offline
            let file = await model.prepareElectronicDocumentFile(SalesAccessFixture.document, xml: xml, repository: docs)
            XCTAssertNil(file)
            XCTAssertFalse(model.isAccessDenied)
            XCTAssertNotNil(model.sale)
            XCTAssertNotNil(model.errorMessage)
        }
    }

    func testFileSuccessPreservesRequestIdentityAndAuthorizationChoice() async {
        let docs = SalesAccessDocumentsRepository()
        let model = detail(SalesAccessRepository())
        let ride = await model.prepareElectronicDocumentFile(SalesAccessFixture.document, xml: false, repository: docs)
        let xml = await model.prepareElectronicDocumentFile(SalesAccessFixture.document, xml: true, repository: docs)
        XCTAssertEqual(ride, SalesAccessFixture.file)
        XCTAssertEqual(xml, SalesAccessFixture.file)
        XCTAssertEqual(docs.rideCalls, 1)
        XCTAssertEqual(docs.xmlCalls, 1)
        XCTAssertEqual(docs.lastOrganization, "org_test")
        XCTAssertEqual(docs.lastDocumentId, "document_test")
        XCTAssertEqual(docs.lastAuthorizedOnly, true)
        XCTAssertFalse(model.isAccessDenied)
    }

    func testFilePermissionsPreventRepositoryCalls() async {
        let docs = SalesAccessDocumentsRepository()
        let model = detail(SalesAccessRepository(), permissions: ["business.sales.view"])
        let ride = await model.prepareElectronicDocumentFile(SalesAccessFixture.document, xml: false, repository: docs)
        let xml = await model.prepareElectronicDocumentFile(SalesAccessFixture.document, xml: true, repository: docs)
        XCTAssertNil(ride)
        XCTAssertNil(xml)
        XCTAssertEqual(docs.rideCalls + docs.xmlCalls, 0)
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertNotNil(model.sale)
    }

    func testDeniedDetailCannotStartDownloadOrRecoverThroughIt() async {
        let docs = SalesAccessDocumentsRepository()
        let model = detail(SalesAccessRepository())
        model.recordAccessFailure(forbidden)
        let ride = await model.prepareElectronicDocumentFile(SalesAccessFixture.document, xml: false, repository: docs)
        let xml = await model.prepareElectronicDocumentFile(SalesAccessFixture.document, xml: true, repository: docs)
        XCTAssertNil(ride)
        XCTAssertNil(xml)
        XCTAssertEqual(docs.rideCalls + docs.xmlCalls, 0)
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertNil(model.sale)
    }

    func testPendingDenialsClearRowsAndEmptyResultMessage() async {
        for denial in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = SalesAccessPendingRepository()
            let model = pending(repo)
            repo.items = [SalesAccessFixture.sale()]
            await model.refresh()
            XCTAssertEqual(model.sales.count, 1)
            model.infoMessage = "Previous result"
            repo.failure = denial
            await model.refresh()
            XCTAssertTrue(model.isAccessDenied)
            XCTAssertTrue(model.sales.isEmpty)
            XCTAssertNil(model.infoMessage)
        }
    }

    func testPendingTransportErrorRetainsRows() async {
        let repo = SalesAccessPendingRepository()
        let model = pending(repo)
        repo.items = [SalesAccessFixture.sale()]
        await model.refresh()
        repo.failure = offline
        await model.refresh()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.sales.map(\.id), ["sale_test"])
        XCTAssertNotNil(model.errorMessage)
    }

    func testPendingEmptySuccessIsNotDenial() async {
        let model = pending(SalesAccessPendingRepository())
        await model.refresh()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.infoMessage, "No hay ventas guardadas o sin cobrar.")
    }

    func testPendingFreshReadRecoversAccess() async {
        let repo = SalesAccessPendingRepository()
        let model = pending(repo)
        repo.failure = forbidden
        await model.refresh()
        repo.failure = nil
        repo.items = [SalesAccessFixture.sale()]
        await model.loadIfNeeded()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.sales.map(\.id), ["sale_test"])
        XCTAssertNil(model.errorMessage)
    }

    func testPendingLocalPermissionGatePreventsRead() async {
        let repo = SalesAccessPendingRepository()
        let model = pending(repo, permissions: [])
        await model.refresh()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertEqual(repo.calls, 0)
    }

    func testPendingMissingBranchPreventsRead() async {
        let repo = SalesAccessPendingRepository()
        let model = pending(repo, branch: " ")
        await model.refresh()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertEqual(repo.calls, 0)
        XCTAssertEqual(model.errorMessage, "Falta sucursal activa. Actualiza el contexto.")
    }

    func testPendingDetailDenialDiscardsConcurrentListRead() async {
        let repo = SalesAccessPendingRepository()
        let model = pending(repo)
        repo.items = [SalesAccessFixture.sale()]
        await model.refresh()
        let childRepo = SalesAccessRepository()
        let child = model.makeSaleDetailViewModel(for: SalesAccessFixture.sale(), salesRepository: childRepo)
        let held = SalesAccessHeld<PendingSalesResponse>()
        repo.handler = { try await held.value() }
        let read = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        await model.refresh()
        XCTAssertEqual(repo.calls, 2)
        childRepo.readFailure = forbidden
        await child.load()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.sales.isEmpty)
        held.resolve(PendingSalesResponse(sales: [SalesAccessFixture.sale()]))
        await read.value
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.sales.isEmpty)
        XCTAssertFalse(model.isLoading)
    }

    func testOldPendingDetailCannotDenyRecoveredParent() async {
        let repo = SalesAccessPendingRepository()
        let model = pending(repo)
        repo.items = [SalesAccessFixture.sale()]
        await model.refresh()
        let childRepo = SalesAccessRepository()
        let child = model.makeSaleDetailViewModel(for: SalesAccessFixture.sale(), salesRepository: childRepo)
        model.recordAccessFailure(forbidden)
        await model.refresh()
        childRepo.readFailure = forbidden
        await child.load()
        XCTAssertTrue(child.isAccessDenied)
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.sales.map(\.id), ["sale_test"])
    }

    func testHistoryDetailDenialClearsRowsDocumentsAndCounts() async {
        let repo = SalesAccessHistoryRepository()
        let docs = SalesAccessDocumentsRepository()
        let model = history(repo, docs)
        let sale = SalesAccessFixture.sale(document: SalesAccessFixture.document)
        repo.items = [sale]
        await model.load()
        XCTAssertFalse(model.primaryDocumentBySaleId.isEmpty)
        let childRepo = SalesAccessRepository()
        let child = model.makeSaleDetailViewModel(for: sale, salesRepository: childRepo)
        childRepo.readFailure = forbidden
        await child.load()
        XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.sales.isEmpty)
        XCTAssertTrue(model.primaryDocumentBySaleId.isEmpty)
        XCTAssertNil(model.total)
        XCTAssertNil(model.hasMore)
    }

    func testOldHistoryDetailCannotDenyRecoveredParent() async {
        let repo = SalesAccessHistoryRepository()
        let model = history(repo, SalesAccessDocumentsRepository())
        repo.items = [SalesAccessFixture.sale()]
        await model.load()
        let childRepo = SalesAccessRepository()
        let child = model.makeSaleDetailViewModel(for: SalesAccessFixture.sale(), salesRepository: childRepo)
        model.recordAccessFailure(forbidden)
        await model.load()
        childRepo.readFailure = forbidden
        await child.load()
        XCTAssertTrue(child.isAccessDenied)
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.sales.map(\.id), ["sale_test"])
    }

    func testHistoryChildTransportFailureKeepsParentResult() async {
        let repo = SalesAccessHistoryRepository()
        let model = history(repo, SalesAccessDocumentsRepository())
        repo.items = [SalesAccessFixture.sale()]
        await model.load()
        let childRepo = SalesAccessRepository()
        let child = model.makeSaleDetailViewModel(for: SalesAccessFixture.sale(), salesRepository: childRepo)
        childRepo.readFailure = offline
        await child.load()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertFalse(child.isAccessDenied)
        XCTAssertEqual(model.sales.map(\.id), ["sale_test"])
    }

    func testPendingChildTransportFailureKeepsParentResult() async {
        let repo = SalesAccessPendingRepository()
        let model = pending(repo)
        repo.items = [SalesAccessFixture.sale()]
        await model.refresh()
        let childRepo = SalesAccessRepository()
        let child = model.makeSaleDetailViewModel(for: SalesAccessFixture.sale(), salesRepository: childRepo)
        childRepo.readFailure = offline
        await child.load()
        XCTAssertFalse(model.isAccessDenied)
        XCTAssertFalse(child.isAccessDenied)
        XCTAssertEqual(model.sales.map(\.id), ["sale_test"])
    }
}

@MainActor
private enum SalesAccessFixture {
    static let revisions = BusinessRevisions(catalogRevision: "cat_test", taxConfigurationRevision: "tax_test")

    static func sale(status: String = "draft", document: BusinessDocument? = nil) -> BusinessSale {
        BusinessSale(id: "sale_test", organizationId: "org_test", branchId: "branch_test", activityId: "activity_test", customerId: "customer_test", customerName: "Cliente de prueba", status: status, paymentStatus: "unpaid", documentStatus: document?.effectiveStatus ?? "not_required", electronicDocumentSummary: document, totals: BusinessSaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"), taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")))
    }

    static var document: BusinessDocument {
        BusinessDocument(id: "document_test", saleId: "sale_test", type: "electronic_invoice", status: "AUTHORIZED", documentId: "document_test", hasRide: true, hasXml: true, availableActions: [.downloadRide, .downloadXml])
    }

    static var file: BusinessDocumentDownloadedFile {
        BusinessDocumentDownloadedFile(localURL: URL(fileURLWithPath: "/tmp/sales-access-fixture.pdf"), fileName: "fixture.pdf", contentType: "application/pdf", sizeBytes: 1, sha256: nil, kind: .ride)
    }
}

@MainActor
private final class SalesAccessHeld<Value> {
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
private final class SalesAccessRepository: SalesRepository {
    var readFailure: APIError?
    var confirmFailure: APIError?
    var cancelFailure: APIError?
    var readCalls = 0
    var confirmCalls = 0
    var cancelCalls = 0
    var readHandler: (() async throws -> BusinessSaleDetailResponse)?
    var confirmHandler: (() async throws -> ConfirmSaleResponse)?
    var cancelHandler: (() async throws -> CancelSaleResponse)?
    func preview(
        organizationId: String,
        revisions: BusinessRevisions,
        request: SalesPreviewRequest
    ) async throws -> SalesPreviewResponse {
        throw APIError.transport("Unused test operation")
    }

    func quickSale(
        organizationId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: QuickSaleRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func bulkAddItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkAddSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func bulkUpdateItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkUpdateSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func bulkRemoveItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkRemoveSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func updateCustomer(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: UpdateSaleCustomerRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func getSale(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessSaleDetailResponse {
        readCalls += 1
        if let readHandler { return try await readHandler() }
        if let readFailure { throw readFailure }
        return BusinessSaleDetailResponse(sale: SalesAccessFixture.sale())
    }

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest
    ) async throws -> ConfirmSaleResponse {
        confirmCalls += 1
        if let confirmHandler { return try await confirmHandler() }
        if let confirmFailure { throw confirmFailure }
        return ConfirmSaleResponse(sale: SalesAccessFixture.sale(status: "confirmed"))
    }

    func cancel(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CancelSaleRequest
    ) async throws -> CancelSaleResponse {
        cancelCalls += 1
        if let cancelHandler { return try await cancelHandler() }
        if let cancelFailure { throw cancelFailure }
        return CancelSaleResponse(sale: SalesAccessFixture.sale(status: "canceled"))
    }

}

@MainActor
private final class SalesAccessPendingRepository: PendingOperationsRepository {
    var items: [BusinessSale] = []
    var failure: APIError?
    var calls = 0
    var handler: (() async throws -> PendingSalesResponse)?
    func pendingSales(
        organizationId: String,
        branchId: String,
        limit: Int
    ) async throws -> PendingSalesResponse {
        calls += 1
        if let handler { return try await handler() }
        if let failure { throw failure }
        return PendingSalesResponse(sales: items, total: items.count)
    }

    func pendingReceivables(
        organizationId: String,
        branchId: String,
        limit: Int
    ) async throws -> PendingReceivablesResponse {
        throw APIError.transport("Unused test operation")
    }

    func pendingDocuments(
        organizationId: String,
        branchId: String,
        limit: Int
    ) async throws -> PendingDocumentsResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
private final class SalesAccessHistoryRepository: SalesHistoryRepository {
    var items: [BusinessSale] = []
    func searchSales(
        organizationId: String,
        request: SalesHistorySearchRequest
    ) async throws -> BusinessSalesHistoryResponse {
        return BusinessSalesHistoryResponse(sales: items, total: items.count, hasMore: false)
    }

}

@MainActor
private final class SalesAccessDocumentsRepository: BusinessDocumentFileDownloadingRepository {
    var fileFailure: APIError?
    var rideCalls = 0
    var xmlCalls = 0
    var lastDocumentId: String?
    var lastOrganization: String?
    var lastAuthorizedOnly: Bool?
    var fileHandler: (() async throws -> BusinessDocumentDownloadedFile)?
    func list(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessDocumentsResponse {
        return BusinessDocumentsResponse(documents: [])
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
        return BusinessElectronicDocumentsResponse(documents: [])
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

    func downloadElectronicDocumentRideFile(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessDocumentDownloadedFile {
        rideCalls += 1
        lastDocumentId = documentId
        lastOrganization = organizationId
        if let fileHandler { return try await fileHandler() }
        if let fileFailure { throw fileFailure }
        return SalesAccessFixture.file
    }

    func downloadElectronicDocumentXmlFile(
        organizationId: String,
        documentId: String,
        authorizedOnly: Bool
    ) async throws -> BusinessDocumentDownloadedFile {
        xmlCalls += 1
        lastDocumentId = documentId
        lastOrganization = organizationId
        lastAuthorizedOnly = authorizedOnly
        if let fileHandler { return try await fileHandler() }
        if let fileFailure { throw fileFailure }
        return SalesAccessFixture.file
    }

}
