import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSaleDetailReadLifetimeTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "private response", requestId: nil)

    func testNativeCopyConcealsSeedWithoutChangingLegacyOwner() {
        let repo = DetailReadRepository()
        let legacy = legacyModel(repo, seed: DetailReadData.sale(document: DetailReadData.document))
        let native = legacy.makeNativeReadModel()
        hidden(native)
        XCTAssertNotNil(legacy.sale)
        XCTAssertTrue(legacy.canConfirm)
        XCTAssertFalse(native.canConfirm)
        XCTAssertFalse(native.canCancel)
        XCTAssertFalse(native.canCollect)
        XCTAssertFalse(native.canEditSale)
        XCTAssertEqual(repo.readCalls, 0)
    }
    func testNativeCopyCannotRetainAnAlreadyVerifiedParentSnapshot() async {
        let repo = DetailReadRepository(), model = makeModel(DetailReadRepository())
        await model.load()
        let copy = model.makeNativeReadModel()
        hidden(copy)
        XCTAssertTrue(model.hasAuthorizedRead)
        let second = makeModel(repo)
        await second.load()
        XCTAssertEqual(repo.readCalls, 1)
    }
    func testOwnReadUsesRequestedIdentityAndPublishesBackendSnapshot() async {
        let repo = DetailReadRepository(), model = makeModel(DetailReadRepository())
        hidden(model)
        let bound = makeModel(repo)
        await bound.load()
        XCTAssertTrue(bound.hasAuthorizedRead)
        XCTAssertEqual(bound.sale?.id, "sale_test")
        XCTAssertEqual(bound.sale?.totals.grandTotal.amount, "12.00")
        XCTAssertEqual(repo.readOrganizations, ["org_test"])
        XCTAssertEqual(repo.readSaleIds, ["sale_test"])
        XCTAssertTrue(bound.canConfirm)
    }
    func testNativeReadRejectsForeignIdentityScopeAndBlankBranch() async {
        for sale in [DetailReadData.sale(id: "foreign"), DetailReadData.sale(organization: "foreign"),
                     DetailReadData.sale(branch: "foreign"), DetailReadData.sale(branch: " ")] {
            let repo = DetailReadRepository()
            repo.readHandler = { BusinessSaleDetailResponse(sale: sale) }
            let model = makeModel(repo)
            await model.load()
            hidden(model)
            XCTAssertNotNil(model.errorMessage)
        }
    }
    func testOrganizationScopedResponseMayRetainNilOrganization() async {
        let repo = DetailReadRepository()
        repo.readHandler = { BusinessSaleDetailResponse(sale: DetailReadData.sale(organization: nil)) }
        let model = makeModel(repo)
        await model.load()
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertNil(model.sale?.organizationId)
    }
    func testMissingReadPermissionDoesNotCallRepository() async {
        let repo = DetailReadRepository(), model = makeModel(DetailReadRepository())
        hidden(model)
        let denied = makeModel(repo, permissions: [])
        await denied.load()
        hidden(denied)
        XCTAssertTrue(denied.isAccessDenied)
        XCTAssertEqual(repo.readCalls, 0)
    }
    func testMissingIdentityOrBoundBranchCannotRead() async {
        for fields in [("", "sale_test", "branch_test"), ("org_test", "", "branch_test"), ("org_test", "sale_test", " ")] {
            let repo = DetailReadRepository()
            let model = SaleDetailViewModel(organizationId: fields.0, saleId: fields.1,
                revisions: DetailReadData.revisions, effectivePermissions: ["*"], salesRepository: repo,
                readBranchId: fields.2).makeNativeReadModel()
            await model.load()
            hidden(model)
            XCTAssertEqual(repo.readCalls, 0)
        }
    }
    func testFreshReadDoesNotMergeDocumentFromSeed() async {
        let repo = DetailReadRepository()
        let model = legacyModel(repo, seed: DetailReadData.sale(document: DetailReadData.document)).makeNativeReadModel()
        await model.load()
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertNil(model.sale?.primaryElectronicDocument)
        XCTAssertFalse(model.canDownloadElectronicDocumentRide(DetailReadData.document))
    }
    func testRefreshImmediatelyConcealsOldReadAndChildren() async {
        let repo = DetailReadRepository(), held = DetailReadHeld<BusinessSaleDetailResponse>()
        let model = makeModel(repo)
        await model.load()
        let generation = model.accessGeneration
        repo.readHandler = { try await held.value() }
        let refresh = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        hidden(model)
        XCTAssertTrue(model.isLoading)
        XCTAssertFalse(model.canPresentResult(from: generation))
        XCTAssertNil(model.makeBusinessDocumentsViewModel(documentsRepository: DetailReadDocumentsRepository()))
        held.resolve(BusinessSaleDetailResponse(sale: DetailReadData.sale()))
        await refresh.value
        XCTAssertTrue(model.hasAuthorizedRead)
    }
    func testTransportFailureCannotRestoreNativeRowsOrRawError() async {
        let repo = DetailReadRepository(), model = makeModel(DetailReadRepository())
        hidden(model)
        let detail = makeModel(repo)
        await detail.load()
        repo.readFailure = .transport("private response")
        await detail.refresh()
        hidden(detail)
        XCTAssertNotNil(detail.errorMessage)
        XCTAssertFalse(detail.errorMessage?.contains("private response") ?? false)
    }
    func testDenialsClearNativeReadAndPropagateOriginalError() async {
        for error in [forbidden, APIError.missingAccessToken,
                      APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)] {
            let repo = DetailReadRepository()
            var failures: [APIError] = []
            let model = makeModel(repo, onDenied: { failures.append($0) })
            await model.load()
            repo.readFailure = error
            await model.refresh()
            hidden(model)
            XCTAssertTrue(model.isAccessDenied)
            XCTAssertEqual(failures.count, 1)
            XCTAssertEqual(failures.first?.statusCode, error.statusCode)
        }
    }
    func testLateReadCannotReplaceNewRead() async {
        let repo = DetailReadRepository(), held = DetailReadHeld<BusinessSaleDetailResponse>()
        let model = makeModel(repo)
        repo.readHandler = { try await held.value() }
        let old = Task { await model.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        repo.readHandler = { BusinessSaleDetailResponse(sale: DetailReadData.sale(status: "confirmed")) }
        await model.refresh()
        held.resolve(BusinessSaleDetailResponse(sale: DetailReadData.sale(status: "canceled")))
        await old.value
        XCTAssertEqual(model.sale?.status, "confirmed")
    }
    func testLateDenialCannotRevokeReplacementOrNotifyParent() async {
        let repo = DetailReadRepository(), held = DetailReadHeld<BusinessSaleDetailResponse>()
        var denials = 0
        let model = makeModel(repo, onDenied: { _ in denials += 1 })
        repo.readHandler = { try await held.value() }
        let old = Task { await model.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        repo.readHandler = nil
        await model.refresh()
        held.fail(forbidden)
        await old.value
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertEqual(denials, 0)
    }
    func testOldCompletionCannotClearReplacementLoadingFlag() async {
        let repo = DetailReadRepository(), first = DetailReadHeld<BusinessSaleDetailResponse>(), second = DetailReadHeld<BusinessSaleDetailResponse>()
        let model = makeModel(repo)
        repo.readHandler = { try await first.value() }
        let old = Task { await model.load() }
        await fulfillment(of: [first.entered], timeout: 2)
        repo.readHandler = { try await second.value() }
        let replacement = Task { await model.refresh() }
        await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(BusinessSaleDetailResponse(sale: DetailReadData.sale()))
        await old.value
        XCTAssertTrue(model.isLoading)
        second.resolve(BusinessSaleDetailResponse(sale: DetailReadData.sale()))
        await replacement.value
        XCTAssertTrue(model.hasAuthorizedRead)
    }
    func testCancellationAndSuspensionRejectLateRead() async {
        for cancel in [true, false] {
            let repo = DetailReadRepository(), held = DetailReadHeld<BusinessSaleDetailResponse>()
            let model = makeModel(repo)
            repo.readHandler = { try await held.value() }
            let task = Task { await model.load() }
            await fulfillment(of: [held.entered], timeout: 2)
            if cancel { task.cancel() } else { model.suspend() }
            held.resolve(BusinessSaleDetailResponse(sale: DetailReadData.sale()))
            await task.value
            hidden(model)
            XCTAssertFalse(model.isLoading)
            XCTAssertNil(model.errorMessage)
        }
    }
    func testRepositoryCancellationDoesNotBecomeTransportFailure() async {
        let repo = DetailReadRepository()
        repo.readHandler = { throw CancellationError() }
        let model = makeModel(repo)
        await model.load()
        hidden(model)
        XCTAssertFalse(model.isLoading)
        XCTAssertNil(model.errorMessage)
    }
    func testResumeRequiresFreshReadAndDoesNotDuplicatePendingRead() async {
        let repo = DetailReadRepository(), held = DetailReadHeld<BusinessSaleDetailResponse>()
        let model = makeModel(repo)
        await model.load()
        model.suspend()
        hidden(model)
        repo.readHandler = { try await held.value() }
        let resume = Task { await model.resume() }
        await fulfillment(of: [held.entered], timeout: 2)
        await model.resume()
        XCTAssertEqual(repo.readCalls, 2)
        held.resolve(BusinessSaleDetailResponse(sale: DetailReadData.sale()))
        await resume.value
        XCTAssertTrue(model.hasAuthorizedRead)
    }
    func testParentContextLossConcealsReadBeforeLifecycleCallback() async {
        var current = true
        let repo = DetailReadRepository()
        let model = makeModel(repo, context: { current })
        await model.load()
        let generation = model.accessGeneration
        current = false
        hidden(model)
        XCTAssertFalse(model.canPresentResult(from: generation))
        let result = await model.confirm()
        XCTAssertNil(result)
        XCTAssertEqual(repo.confirmCalls, 0)
        model.invalidateContext()
        current = true
        await model.resume()
        hidden(model)
        XCTAssertEqual(repo.readCalls, 1)
    }
    func testReceiptsRequireCurrentGenerationAndSameSaleAndScope() async {
        let model = makeModel(DetailReadRepository())
        await model.load()
        let generation = model.accessGeneration
        XCTAssertFalse(model.applySaleUpdate(DetailReadData.sale()))
        for row in [DetailReadData.sale(id: "foreign"), DetailReadData.sale(branch: "foreign"), DetailReadData.sale(organization: "foreign")] {
            XCTAssertFalse(model.applySaleUpdate(row, generation: generation))
        }
        XCTAssertTrue(model.applySaleUpdate(DetailReadData.sale(status: "confirmed"), generation: generation))
        XCTAssertEqual(model.sale?.status, "confirmed")
        await model.refresh()
        XCTAssertFalse(model.applySaleUpdate(DetailReadData.sale(status: "canceled"), generation: generation))
    }
    func testReturningFromChildRetiresReceiptsAndRequiresFreshRead() async {
        let repo = DetailReadRepository(), held = DetailReadHeld<BusinessSaleDetailResponse>()
        let model = makeModel(repo)
        await model.load()
        let generation = model.accessGeneration
        repo.readHandler = { try await held.value() }
        let task = Task { await model.finishChild(generation: generation) }
        await fulfillment(of: [held.entered], timeout: 2)
        hidden(model)
        XCTAssertFalse(model.applySaleUpdate(DetailReadData.sale(), generation: generation))
        held.resolve(BusinessSaleDetailResponse(sale: DetailReadData.sale()))
        await task.value
        await model.finishChild(generation: generation)
        XCTAssertEqual(repo.readCalls, 2)
    }
    func testCommandsCannotUseSeedOrMissingOperationPermission() async {
        let repo = DetailReadRepository(), model = makeModel(DetailReadRepository())
        hidden(model)
        let detail = makeModel(repo, permissions: ["business.sales.view"])
        let before = await detail.confirm()
        await detail.cancel()
        XCTAssertNil(before)
        await detail.load()
        let after = await detail.confirm()
        await detail.cancel()
        XCTAssertNil(after)
        XCTAssertEqual(repo.confirmCalls + repo.cancelCalls, 0)
    }
    func testConfirmationAndCancellationRetainRequestIdentityRevisionsAndReason() async {
        let repo = DetailReadRepository()
        let model = makeModel(repo)
        await model.load()
        let confirmed = await model.confirm()
        XCTAssertEqual(confirmed?.status, "confirmed")
        XCTAssertEqual(repo.commandOrganizations, ["org_test"])
        XCTAssertEqual(repo.commandSaleIds, ["sale_test"])
        XCTAssertEqual(repo.commandCatalogRevisions, ["cat_test"])
        XCTAssertEqual(repo.commandTaxRevisions, ["tax_test"])
        XCTAssertEqual(repo.commandKeys.count, 1)
        model.cancelReason = "  requested reason  "
        await model.cancel()
        XCTAssertEqual(model.sale?.status, "canceled")
        XCTAssertEqual(repo.cancelReasons, ["requested reason"])
        XCTAssertEqual(repo.commandKeys.count, 2)
    }
    func testLateConfirmationAndCancellationCannotReplaceFreshRead() async {
        for cancel in [true, false] {
            let repo = DetailReadRepository(), confirm = DetailReadHeld<ConfirmSaleResponse>(), cancellation = DetailReadHeld<CancelSaleResponse>()
            let model = makeModel(repo)
            await model.load()
            repo.confirmHandler = { try await confirm.value() }
            repo.cancelHandler = { try await cancellation.value() }
            let task = Task {
                if cancel { await model.cancel() } else { _ = await model.confirm() }
            }
            await fulfillment(of: [cancel ? cancellation.entered : confirm.entered], timeout: 2)
            await model.refresh()
            if cancel { cancellation.resolve(CancelSaleResponse(sale: DetailReadData.sale(status: "canceled"))) }
            else { confirm.resolve(ConfirmSaleResponse(sale: DetailReadData.sale(status: "confirmed"))) }
            await task.value
            XCTAssertEqual(model.sale?.status, "draft")
            XCTAssertFalse(model.isConfirming)
            XCTAssertFalse(model.isCanceling)
        }
    }
    func testMutationTransportFailureRetiresUncertainRead() async {
        for cancel in [true, false] {
            let repo = DetailReadRepository(), model = makeModel(DetailReadRepository())
            hidden(model)
            let detail = makeModel(repo)
            await detail.load()
            repo.confirmFailure = .transport("private response")
            repo.cancelFailure = .transport("private response")
            if cancel { await detail.cancel() } else { _ = await detail.confirm() }
            hidden(detail)
            XCTAssertFalse(detail.isConfirming)
            XCTAssertFalse(detail.isCanceling)
            XCTAssertNotNil(detail.errorMessage)
        }
    }
    func testForeignMutationResponseCannotPublish() async {
        let repo = DetailReadRepository(), model = makeModel(DetailReadRepository())
        hidden(model)
        repo.confirmHandler = { ConfirmSaleResponse(sale: DetailReadData.sale(id: "foreign")) }
        let detail = makeModel(repo)
        await detail.load()
        let result = await detail.confirm()
        XCTAssertNil(result)
        hidden(detail)
    }
    func testUnboundDocumentCannotStartDownloadOrDocumentActions() async {
        let repo = DetailReadRepository(), docs = DetailReadDocumentsRepository()
        let model = makeModel(repo)
        await model.load()
        let result = await model.prepareElectronicDocumentFile(DetailReadData.document, xml: false, repository: docs)
        XCTAssertNil(result)
        XCTAssertFalse(model.canViewElectronicDocumentDetail(DetailReadData.document))
        XCTAssertEqual(docs.rideCalls, 0)
    }
    func testCurrentDocumentDownloadUsesCanonicalIdentity() async {
        let repo = DetailReadRepository(), docs = DetailReadDocumentsRepository()
        repo.readHandler = { BusinessSaleDetailResponse(sale: DetailReadData.sale(document: DetailReadData.document)) }
        let model = makeModel(repo)
        await model.load()
        let result = await model.prepareElectronicDocumentFile(DetailReadData.document, xml: true, repository: docs)
        XCTAssertNotNil(result)
        XCTAssertEqual(docs.lastDocumentId, "document_test")
        XCTAssertEqual(docs.lastOrganization, "org_test")
        XCTAssertEqual(docs.lastAuthorizedOnly, true)
    }
    func testRetirementOrCancellationCannotPresentLateFile() async {
        for cancel in [true, false] {
            let repo = DetailReadRepository(), docs = DetailReadDocumentsRepository(), held = DetailReadHeld<BusinessDocumentDownloadedFile>()
            repo.readHandler = { BusinessSaleDetailResponse(sale: DetailReadData.sale(document: DetailReadData.document)) }
            let model = makeModel(repo)
            await model.load()
            docs.fileHandler = { try await held.value() }
            let task = Task { await model.prepareElectronicDocumentFile(DetailReadData.document, xml: false, repository: docs) }
            await fulfillment(of: [held.entered], timeout: 2)
            if cancel { task.cancel() } else { model.suspend() }
            held.resolve(DetailReadData.file)
            let result = await task.value
            XCTAssertNil(result)
        }
    }
    func testOldChildDenialCannotRevokeFreshRead() async {
        let repo = DetailReadRepository(), docs = DetailReadDocumentsRepository()
        let model = makeModel(repo)
        await model.load()
        let child = model.makeBusinessDocumentsViewModel(documentsRepository: docs)!
        await model.refresh()
        _ = child.recordAccessFailure(forbidden)
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertFalse(model.isAccessDenied)
    }
    func testCurrentChildDenialConcealsAllNativeState() async {
        let model = makeModel(DetailReadRepository())
        await model.load()
        let child = model.makeBusinessDocumentsViewModel(documentsRepository: DetailReadDocumentsRepository())!
        _ = child.recordAccessFailure(forbidden)
        hidden(model)
        XCTAssertTrue(model.isAccessDenied)
    }
    func testCancelledTaskCannotStartReadOrCommands() async {
        let repo = DetailReadRepository(), held = DetailReadHeld<Bool>()
        let model = makeModel(repo)
        let task = Task {
            _ = try? await held.value()
            await model.load()
            _ = await model.confirm()
            await model.cancel()
        }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel()
        held.resolve(true)
        await task.value
        XCTAssertEqual(repo.readCalls + repo.confirmCalls + repo.cancelCalls, 0)
        hidden(model)
    }

    private func legacyModel(_ repo: DetailReadRepository, seed: BusinessSale? = nil,
                             permissions: Set<String> = ["*"], context: @escaping () -> Bool = { true },
                             onDenied: @escaping (APIError) -> Void = { _ in }) -> SaleDetailViewModel {
        SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test", revisions: DetailReadData.revisions,
            initialSale: seed ?? DetailReadData.sale(), effectivePermissions: permissions, salesRepository: repo,
            readBranchId: "branch_test", isContextCurrent: context, onAccessDenied: onDenied)
    }
    private func makeModel(_ repo: DetailReadRepository, permissions: Set<String> = ["*"],
                           context: @escaping () -> Bool = { true },
                           onDenied: @escaping (APIError) -> Void = { _ in }) -> SaleDetailViewModel {
        legacyModel(repo, permissions: permissions, context: context, onDenied: onDenied).makeNativeReadModel()
    }
    private func hidden(_ model: SaleDetailViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertNil(model.sale, file: file, line: line)
        XCTAssertFalse(model.canConfirm, file: file, line: line)
        XCTAssertFalse(model.canCancel, file: file, line: line)
        XCTAssertFalse(model.canCollect, file: file, line: line)
        XCTAssertFalse(model.canEditSale, file: file, line: line)
        XCTAssertFalse(model.canViewDocuments, file: file, line: line)
    }
}

@MainActor
private enum DetailReadData {
    static let revisions = BusinessRevisions(catalogRevision: "cat_test", taxConfigurationRevision: "tax_test")

    static func sale(id: String = "sale_test", organization: String? = "org_test", branch: String = "branch_test", status: String = "draft", document: BusinessDocument? = nil) -> BusinessSale {
        BusinessSale(id: id, organizationId: organization, branchId: branch, activityId: "activity_test", customerId: "customer_test", customerName: "Cliente de prueba", status: status, paymentStatus: "unpaid", documentStatus: document?.effectiveStatus ?? "not_required", electronicDocumentSummary: document, totals: BusinessSaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"), taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")))
    }

    static var document: BusinessDocument {
        BusinessDocument(id: "document_test", saleId: "sale_test", type: "electronic_invoice", status: "AUTHORIZED", documentId: "document_test", hasRide: true, hasXml: true, availableActions: [.downloadRide, .downloadXml])
    }

    static var file: BusinessDocumentDownloadedFile {
        BusinessDocumentDownloadedFile(localURL: URL(fileURLWithPath: "/tmp/sales-access-fixture.pdf"), fileName: "fixture.pdf", contentType: "application/pdf", sizeBytes: 1, sha256: nil, kind: .ride)
    }
}

@MainActor
private final class DetailReadRepository: SalesRepository {
    var readOrganizations: [String] = []
    var readSaleIds: [String] = []
    var commandOrganizations: [String] = []
    var commandSaleIds: [String] = []
    var commandCatalogRevisions: [String] = []
    var commandTaxRevisions: [String] = []
    var commandKeys: [IdempotencyKey] = []
    var cancelReasons: [String] = []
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
        readOrganizations.append(organizationId)
        readSaleIds.append(saleId)
        if let readHandler { return try await readHandler() }
        if let readFailure { throw readFailure }
        return BusinessSaleDetailResponse(sale: DetailReadData.sale())
    }

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest
    ) async throws -> ConfirmSaleResponse {
        confirmCalls += 1
        commandOrganizations.append(organizationId)
        commandSaleIds.append(saleId)
        commandCatalogRevisions.append(revisions.catalogRevision)
        commandTaxRevisions.append(revisions.taxConfigurationRevision)
        commandKeys.append(idempotencyKey)
        if let confirmHandler { return try await confirmHandler() }
        if let confirmFailure { throw confirmFailure }
        return ConfirmSaleResponse(sale: DetailReadData.sale(status: "confirmed"))
    }

    func cancel(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CancelSaleRequest
    ) async throws -> CancelSaleResponse {
        cancelCalls += 1
        commandOrganizations.append(organizationId)
        commandSaleIds.append(saleId)
        commandCatalogRevisions.append(revisions.catalogRevision)
        commandTaxRevisions.append(revisions.taxConfigurationRevision)
        commandKeys.append(idempotencyKey)
        cancelReasons.append(request.reason)
        if let cancelHandler { return try await cancelHandler() }
        if let cancelFailure { throw cancelFailure }
        return CancelSaleResponse(sale: DetailReadData.sale(status: "canceled"))
    }

}

@MainActor
private final class DetailReadDocumentsRepository: BusinessDocumentFileDownloadingRepository {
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
        return DetailReadData.file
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
        return DetailReadData.file
    }

}

@MainActor
private final class DetailReadHeld<Value> {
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
