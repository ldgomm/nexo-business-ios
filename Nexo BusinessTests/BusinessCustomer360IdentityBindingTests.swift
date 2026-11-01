import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessCustomer360IdentityBindingTests: XCTestCase {
    private func assertConcealed(_ model: CustomerDetail360ViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(model.isAccessDenied, file: file, line: line)
        XCTAssertTrue(model.receivables.isEmpty, file: file, line: line)
        XCTAssertTrue(model.sales.isEmpty, file: file, line: line)
        XCTAssertTrue(model.documents.isEmpty, file: file, line: line)
        XCTAssertTrue(model.primaryDocumentBySaleId.isEmpty, file: file, line: line)
        XCTAssertFalse(model.canCollectReceivables, file: file, line: line)
        XCTAssertEqual(model.pendingBalanceDisplay, "Acceso restringido", file: file, line: line)
        XCTAssertEqual(model.salesTotalDisplay, "Acceso restringido", file: file, line: line)
        XCTAssertNil(model.infoMessage, file: file, line: line)
        XCTAssertNotNil(model.errorMessage, file: file, line: line)
    }

    func testOwnCustomerIdentifiersPermitSalesAndRelatedData() async {
        let f = Customer360BindingFixture()
        f.sales.items = [f.sale(snapshotId: "customer_A", receivableCustomerId: "customer_A")]
        f.receivables.items = [f.receivable(snapshotId: "customer_A")]
        f.documents.items = [f.document(organizationId: "org_360", branchId: "branch_360")]
        await f.model.refresh()
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertEqual(f.model.sales.map(\.id), ["sale_360"])
        XCTAssertEqual(f.model.receivables.map(\.id), ["receivable_360"])
        XCTAssertEqual(f.model.documents.map(\.id), ["document_360"])
        XCTAssertEqual(f.model.primaryDocumentBySaleId["sale_360"]?.id, "document_360")
        XCTAssertEqual(f.model.pendingBalanceDisplay, "USD 5.00")
        XCTAssertEqual(f.model.salesTotalDisplay, "USD 12.00")
        XCTAssertEqual(Set(f.sales.organizations), ["org_360"])
        XCTAssertEqual(Set(f.sales.branches), ["branch_360"])
        XCTAssertEqual(f.receivables.customerIds, ["customer_A"])
        XCTAssertEqual(f.documents.requestedSaleIds, ["sale_360"])
    }

    func testSameNameCannotAssociateForeignSale() async {
        let f = Customer360BindingFixture()
        f.sales.items = [f.sale(customerId: "another_customer")]
        await f.model.refresh()
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertTrue(f.model.sales.isEmpty)
        XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
        XCTAssertNotNil(f.model.infoMessage)
    }

    func testNameAndIdentificationWithoutCustomerIdCannotAssociateSale() async {
        let f = Customer360BindingFixture()
        f.sales.items = [f.sale(customerId: nil)]
        await f.model.refresh()
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertTrue(f.model.sales.isEmpty)
        XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
    }

    func testConflictingSaleIdentifiersAreExcluded() async {
        for ids in [("customer_A", "other", "customer_A"), ("other", "customer_A", "customer_A"),
                    ("customer_A", "customer_A", "other"), ("customer_A", "", "customer_A")] {
            let f = Customer360BindingFixture()
            f.sales.items = [f.sale(customerId: ids.0, snapshotId: ids.1, receivableCustomerId: ids.2)]
            await f.model.refresh()
            XCTAssertFalse(f.model.isAccessDenied)
            XCTAssertTrue(f.model.sales.isEmpty)
            XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
        }
    }

    func testSaleSnapshotAndReceivableCustomerIdsCanBindIndependently() async {
        for useSnapshot in [true, false] {
            let f = Customer360BindingFixture()
            f.sales.items = [f.sale(customerId: nil, snapshotId: useSnapshot ? "customer_A" : nil,
                                   receivableCustomerId: useSnapshot ? nil : "customer_A")]
            await f.model.refresh()
            XCTAssertFalse(f.model.isAccessDenied)
            XCTAssertEqual(f.model.sales.map(\.id), ["sale_360"])
        }
    }

    func testCustomerIdentifiersAreCaseSensitiveAndNotWhitespaceAliases() async {
        for identifier in ["customer_a", " customer_A", "customer_A ", "", "\n"] {
            let f = Customer360BindingFixture()
            f.sales.items = [f.sale(customerId: identifier)]
            await f.model.refresh()
            XCTAssertTrue(f.model.sales.isEmpty)
            XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
        }
    }

    func testUnusableCustomerContextStopsAllReads() async {
        for context in [("", "customer_A"), (" org_360", "customer_A"), ("org_360", ""), ("org_360", "customer_A ")] {
            let f = Customer360BindingFixture(organizationId: context.0, customerId: context.1)
            await f.model.refresh()
            assertConcealed(f.model)
            XCTAssertEqual(f.sales.calls, 0)
            XCTAssertTrue(f.receivables.customerIds.isEmpty)
            XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
        }
    }

    func testUnusableSaleIdsAndForeignScopeBlockProjection() async {
        let f = Customer360BindingFixture()
        for sale in [f.sale(id: ""), f.sale(id: " sale_360"), f.sale(organizationId: "other_org"),
                     f.sale(organizationId: ""), f.sale(branchId: "other_branch"), f.sale(branchId: "")] {
            f.sales.items = [sale]
            await f.model.refresh()
            assertConcealed(f.model)
            XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
        }
    }

    func testMissingOptionalSaleOrganizationRetainsBoundLegacyContract() async {
        let f = Customer360BindingFixture()
        f.sales.items = [f.sale(organizationId: nil)]
        await f.model.refresh()
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertEqual(f.model.sales.map(\.id), ["sale_360"])
        XCTAssertEqual(Set(f.sales.organizations), ["org_360"])
    }

    func testCustomerBindingCannotChangeAcrossSearchResponses() async {
        for firstMatches in [true, false] {
            let f = Customer360BindingFixture()
            let own = f.sale(), foreign = f.sale(customerId: "other")
            f.sales.handler = { call in (call == 1) == firstMatches ? [own] : [foreign] }
            await f.model.refresh()
            assertConcealed(f.model)
            XCTAssertEqual(f.sales.calls, 2)
            XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
        }
    }

    func testReceivableCannotContradictItsReturnedSaleCustomer() async {
        let f = Customer360BindingFixture()
        f.receivables.items = [f.receivable()]
        f.sales.items = [f.sale(customerId: "other")]
        await f.model.refresh()
        assertConcealed(f.model)
        XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
    }

    func testForeignReceivablePreventsSalesAndDocumentReads() async {
        let f = Customer360BindingFixture()
        f.receivables.items = [f.receivable(customerId: "another_customer")]
        f.sales.items = [f.sale()]
        await f.model.refresh()
        assertConcealed(f.model)
        XCTAssertEqual(f.sales.calls, 0)
        XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
    }

    func testMissingOrConflictingReceivableCustomerIdsAreRejected() async {
        let f = Customer360BindingFixture()
        for item in [f.receivable(customerId: nil), f.receivable(snapshotId: "other"),
                     f.receivable(customerId: "other", snapshotId: "customer_A"),
                     f.receivable(customerId: "customer_a"), f.receivable(snapshotId: "")] {
            f.receivables.items = [item]
            await f.model.refresh()
            assertConcealed(f.model)
        }
    }

    func testReceivableSnapshotIdCanBindIndependently() async {
        let f = Customer360BindingFixture()
        f.receivables.items = [f.receivable(customerId: nil, snapshotId: "customer_A")]
        await f.model.refresh()
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertEqual(f.model.receivables.map(\.id), ["receivable_360"])
    }

    func testReceivablesPreserveOrganizationWideBranchContract() async {
        let f = Customer360BindingFixture()
        f.receivables.items = [f.receivable(branchId: "another_branch")]
        await f.model.refresh()
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertEqual(f.model.receivables.first?.branchId, "another_branch")
        XCTAssertEqual(f.receivables.organizations, ["org_360"])
        XCTAssertEqual(f.receivables.customerIds, ["customer_A"])
    }

    func testUnusableReceivableReferencesAreRejected() async {
        let f = Customer360BindingFixture()
        for item in [f.receivable(id: ""), f.receivable(id: " receivable_360"), f.receivable(saleId: ""),
                     f.receivable(saleId: "sale_360 ")] {
            f.receivables.items = [item]
            await f.model.refresh()
            assertConcealed(f.model)
        }
    }

    func testCollectionUpdateCannotChangeCustomerOrSale() async {
        for changeCustomer in [true, false] {
            let f = Customer360BindingFixture()
            f.receivables.items = [f.receivable()]
            await f.model.refresh()
            let update = changeCustomer ? f.receivable(customerId: "other") : f.receivable(saleId: "another_sale")
            XCTAssertFalse(f.model.applyReceivableUpdate(update, generation: f.model.accessGeneration))
            assertConcealed(f.model)
        }
    }

    func testMatchingCollectionUpdatePreservesBackendAmounts() async {
        let f = Customer360BindingFixture()
        f.receivables.items = [f.receivable()]
        await f.model.refresh()
        let updated = f.receivable(balance: "1.25")
        XCTAssertTrue(f.model.applyReceivableUpdate(updated, generation: f.model.accessGeneration))
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertEqual(f.model.receivables, [updated])
        XCTAssertEqual(f.model.pendingBalanceDisplay, "USD 1.25")
    }

    func testOldCollectionUpdateCannotInvalidateRecoveredSnapshot() async {
        let f = Customer360BindingFixture()
        f.receivables.items = [f.receivable()]
        await f.model.refresh()
        let old = f.model.accessGeneration
        XCTAssertFalse(f.model.applyReceivableUpdate(f.receivable(customerId: "other"), generation: old))
        await f.model.refresh()
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertFalse(f.model.applyReceivableUpdate(f.receivable(customerId: "other"), generation: old))
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertEqual(f.model.receivables.map(\.id), ["receivable_360"])
    }

    func testForeignDocumentSalePreventsPartialCommit() async {
        let f = Customer360BindingFixture()
        f.sales.items = [f.sale()]
        f.receivables.items = [f.receivable()]
        f.documents.items = [f.document(), f.document(id: "foreign_document", saleId: "another_sale")]
        await f.model.refresh()
        assertConcealed(f.model)
    }

    func testForeignDocumentScopeOrEmptyReferencesBlockProjection() async {
        let f = Customer360BindingFixture()
        f.sales.items = [f.sale()]
        for document in [f.document(id: ""), f.document(documentId: ""), f.document(saleId: ""),
                         f.document(organizationId: "other"), f.document(organizationId: ""),
                         f.document(branchId: "other"), f.document(branchId: "")] {
            f.documents.items = [document]
            await f.model.refresh()
            assertConcealed(f.model)
        }
    }

    func testEmbeddedDocumentCannotBypassRelationshipValidation() async {
        let f = Customer360BindingFixture()
        f.sales.items = [f.sale(document: f.document(saleId: "another_sale"))]
        await f.model.refresh()
        assertConcealed(f.model)
        XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
    }

    func testEmbeddedDocumentIsValidatedWithoutDocumentReadPermission() async {
        let f = Customer360BindingFixture(permissions: ["sales.view"])
        f.sales.items = [f.sale(document: f.document(saleId: "another_sale"))]
        await f.model.refresh()
        assertConcealed(f.model)
        XCTAssertTrue(f.documents.requestedSaleIds.isEmpty)
    }

    func testDocumentAliasesCannotBelongToDifferentSales() async {
        let f = Customer360BindingFixture()
        f.sales.items = [f.sale(), f.sale(id: "second_sale")]
        f.documents.bySaleId = [
            "sale_360": [f.document(id: "first_alias", documentId: "shared_id")],
            "second_sale": [f.document(id: "shared_id", saleId: "second_sale", documentId: "second_alias")]
        ]
        await f.model.refresh()
        assertConcealed(f.model)
        XCTAssertEqual(Set(f.documents.requestedSaleIds), ["sale_360", "second_sale"])
    }

    func testMatchingEmbeddedDocumentSurvivesDocumentTransportFailure() async {
        let f = Customer360BindingFixture()
        f.sales.items = [f.sale(document: f.document())]
        f.documents.listError = .transport("Offline")
        await f.model.refresh()
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertEqual(f.model.sales.map(\.id), ["sale_360"])
        XCTAssertEqual(f.model.documents.map(\.id), ["document_360"])
    }

    func testRelationshipFailureConcealsPreviouslyPublishedSnapshot() async {
        let f = Customer360BindingFixture()
        f.sales.items = [f.sale()]
        f.receivables.items = [f.receivable()]
        f.documents.items = [f.document()]
        await f.model.refresh()
        XCTAssertTrue(f.model.hasAnyData)
        f.documents.items = [f.document(saleId: "another_sale")]
        await f.model.refresh()
        assertConcealed(f.model)
        XCTAssertEqual(f.model.errorMessage, "No se pudo verificar la relación de estos datos con el cliente. Actualiza para volver a consultar.")
    }

    func testFreshConsistentReadRecoversAfterRelationshipFailure() async {
        let f = Customer360BindingFixture()
        f.receivables.items = [f.receivable(customerId: "other")]
        await f.model.refresh()
        assertConcealed(f.model)
        f.receivables.items = [f.receivable()]
        f.sales.items = [f.sale()]
        f.documents.items = [f.document()]
        await f.model.refresh()
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertNil(f.model.errorMessage)
        XCTAssertEqual(f.model.receivables.map(\.id), ["receivable_360"])
        XCTAssertEqual(f.model.sales.map(\.id), ["sale_360"])
        XCTAssertEqual(f.model.documents.map(\.id), ["document_360"])
    }
}

@MainActor
private final class Customer360BindingFixture {
    let sales: Customer360BindingSalesRepository
    let receivables: Customer360BindingReceivablesRepository
    let documents: Customer360BindingDocumentsRepository
    let model: CustomerDetail360ViewModel

    init(organizationId: String = "org_360", customerId: String = "customer_A", permissions: Set<String> = ["business.full_access"]) {
        let sales = Customer360BindingSalesRepository()
        let receivables = Customer360BindingReceivablesRepository()
        let documents = Customer360BindingDocumentsRepository()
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
private final class Customer360BindingSalesRepository: SalesHistoryRepository {
    var items: [BusinessSale] = []
    var searchError: APIError?
    var calls = 0
    var organizations: [String] = []
    var branches: [String] = []
    var handler: ((Int) -> [BusinessSale])?
    func searchSales(
        organizationId: String,
        request: SalesHistorySearchRequest
    ) async throws -> BusinessSalesHistoryResponse {
        calls += 1
        organizations.append(organizationId)
        branches.append(request.branchId)
        if let searchError { throw searchError }
        let result = handler?(calls) ?? items
        return BusinessSalesHistoryResponse(sales: result, total: result.count, hasMore: false)
    }

}

@MainActor
private final class Customer360BindingReceivablesRepository: ReceivablesRepository {
    var items: [ReceivableRecord] = []
    var organizations: [String] = []
    var customerIds: [String?] = []
    var listError: APIError?
    func list(
        organizationId: String,
        customerId: String?,
        status: String?,
        limit: Int
    ) async throws -> ReceivablesListResponse {
        organizations.append(organizationId)
        customerIds.append(customerId)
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
private final class Customer360BindingDocumentsRepository: BusinessDocumentsRepository {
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
