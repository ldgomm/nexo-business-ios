import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessCustomer360EntryBindingTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private var denials: [APIError] { [forbidden, .server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil), .missingAccessToken] }

    private func assertNoEntry(_ model: BusinessElectronicDocumentDetailViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(model.customerForNavigation, file: file, line: line)
        XCTAssertFalse(model.canPresentCustomerNavigation(EntryBindingData.customer, generation: model.customerNavigationGeneration), file: file, line: line)
        XCTAssertNil(model.takeCustomerForNavigation(EntryBindingData.customer, generation: model.customerNavigationGeneration), file: file, line: line)
    }

    func testSaleSeedRequiresCoherentExactIdentifiers() {
        let sale = EntryBindingData.sale(snapshotId: "customer_test", receivableCustomerId: "customer_test")
        XCTAssertEqual(sale.customer360Seed?.id, "customer_test")
        XCTAssertEqual(EntryBindingData.sale(customerId: nil, snapshotId: "customer_test").customer360Seed?.id, "customer_test")
        XCTAssertEqual(EntryBindingData.sale(customerId: nil, receivableCustomerId: "customer_test").customer360Seed?.id, "customer_test")
        for ids in [("customer_test", "other", "customer_test"), ("other", "customer_test", "customer_test"),
                    ("customer_test", "customer_test", "other"), ("customer_test", "", "customer_test"),
                    ("customer_test", "CUSTOMER_TEST", "customer_test")] {
            XCTAssertNil(EntryBindingData.sale(customerId: ids.0, snapshotId: ids.1, receivableCustomerId: ids.2).customer360Seed)
        }
        XCTAssertNil(EntryBindingData.sale(customerId: " customer_test").customer360Seed)
        XCTAssertNil(EntryBindingData.sale(customerId: nil).customer360Seed)
    }

    func testReceivableSeedCannotSelectFirstOfContradictoryIds() {
        func item(_ id: String?, _ snapshot: String?) -> ReceivableRecord {
            ReceivableRecord(id: "receivable_test", saleId: "sale_test", customerId: id,
                customerSnapshot: ReceivableCustomerSnapshot(id: snapshot, displayName: "Cliente de prueba"),
                status: "open", amount: MoneyAmount(amount: "5.00"))
        }
        XCTAssertEqual(item(nil, "customer_test").customer360Seed?.id, "customer_test")
        XCTAssertEqual(item("customer_test", "customer_test").customer360Seed?.id, "customer_test")
        for ids in [("customer_test", "other"), ("other", "customer_test"), ("", "customer_test"), ("customer_test", "CUSTOMER_TEST")] {
            XCTAssertNil(item(ids.0, ids.1).customer360Seed)
        }
        XCTAssertNil(item("customer_test ", nil).customer360Seed)
    }

    func testDocumentSeedRequiresVerifiedSaleWithMatchingCustomer() throws {
        let document = try EntryBindingData.detail()
        XCTAssertNil(Customer360SeedFactory.customer(from: document, resolvedCustomer: EntryBindingData.customer))
        XCTAssertEqual(Customer360SeedFactory.customer(from: document, resolvedCustomer: EntryBindingData.customer,
                                                       verifiedSale: EntryBindingData.sale())?.id, "customer_test")
        for sale in [EntryBindingData.sale(id: "other_sale"), EntryBindingData.sale(organizationId: "other_org"),
                     EntryBindingData.sale(customerId: "other"), EntryBindingData.sale(snapshotId: "other")] {
            XCTAssertNil(Customer360SeedFactory.customer(from: document, resolvedCustomer: EntryBindingData.customer, verifiedSale: sale))
        }
    }

    func testInitialDetailAndLegacyLookupCannotAuthorizeNativeEntry() async throws {
        let f = try EntryBindingEnvironment(initial: EntryBindingData.detail())
        await f.model.resolveCustomer(using: f.customers)
        XCTAssertNotNil(f.model.resolvedCustomer)
        await f.resolve()
        assertNoEntry(f.model)
        XCTAssertEqual(f.sales.calls, 0)
    }

    func testFreshReadsChooseExactIdRatherThanHomonymOrIdentification() async throws {
        let f = try EntryBindingEnvironment()
        let renamed = BusinessCustomer(id: "customer_test", displayName: "Nombre actual", identificationType: .cedula, identificationNumber: "new_identification")
        f.customers.customers = [BusinessCustomer(id: "other", displayName: "Cliente de prueba", identificationType: .cedula, identificationNumber: "test_identification"), renamed]
        await f.prepare()
        XCTAssertEqual(f.model.customerForNavigation, renamed)
        XCTAssertEqual(f.sales.lastSaleId, "sale_test")
        XCTAssertEqual(f.sales.lastOrganization, "org_test")
        XCTAssertEqual(f.customers.lastOrganization, "org_test")
        XCTAssertEqual(f.customers.lastLimit, 50)
        XCTAssertEqual(f.customers.lastQuery, "test_identification")
        XCTAssertEqual(f.documents.commandCalls, 0)
    }

    func testHomonymOrIdentificationWithoutExactCustomerIdCannotOpen() async throws {
        let f = try EntryBindingEnvironment()
        f.customers.customers = [BusinessCustomer(id: "other", displayName: "Cliente de prueba", identificationType: .cedula, identificationNumber: "test_identification")]
        await f.prepare()
        assertNoEntry(f.model)
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertNotNil(f.model.detail)
        XCTAssertNotNil(f.model.customerNavigationMessage)
    }

    func testDuplicateExactCustomerResultsDoNotAuthorizeEntry() async throws {
        let f = try EntryBindingEnvironment()
        f.customers.customers = [EntryBindingData.customer, EntryBindingData.customer]
        await f.prepare()
        assertNoEntry(f.model)
        XCTAssertFalse(f.model.isAccessDenied)
    }

    func testMalformedInactiveAndFinalConsumerResultsCannotOpen() async throws {
        let f = try EntryBindingEnvironment()
        await f.model.load()
        let rows = [
            BusinessCustomer(id: "customer_test", displayName: "", identificationType: .cedula, identificationNumber: "test_identification"),
            BusinessCustomer(id: "customer_test", displayName: "Cliente", identificationType: .cedula, identificationNumber: "test_identification", status: "inactive"),
            BusinessCustomer(id: "customer_test", displayName: "Cliente", identificationType: .finalConsumer, identificationNumber: "9999999999999"),
            BusinessCustomer(id: "customer_test", displayName: "Consumidor final", identificationType: .cedula, identificationNumber: "test_identification")
        ]
        for row in rows {
            f.customers.customers = [row]
            await f.resolve()
            assertNoEntry(f.model)
        }
    }

    func testForeignSaleScopeAndContradictoryCustomerStopDirectoryQuery() async throws {
        let f = try EntryBindingEnvironment()
        await f.model.load()
        for sale in [EntryBindingData.sale(id: "other"), EntryBindingData.sale(organizationId: "other"),
                     EntryBindingData.sale(branchId: "other"), EntryBindingData.sale(customerId: nil),
                     EntryBindingData.sale(snapshotId: "other")] {
            f.sales.sale = sale
            await f.resolve()
            assertNoEntry(f.model)
            XCTAssertEqual(f.customers.calls, 0)
        }
    }

    func testMissingOrUnsafeSaleReferenceCannotSendARequest() async throws {
        // These values survive DTO decoding without becoming valid route identifiers.
        for saleId in [nil, "../sale", "sale/test", "sale?org=other", "sale%2ftest", "sale_\ntest", "sale test"] as [String?] {
            let f = try EntryBindingEnvironment()
            let detail = try EntryBindingData.detail(saleId: saleId)
            XCTAssertEqual(detail.saleId, saleId)
            f.documents.detail = detail
            await f.prepare()
            assertNoEntry(f.model)
            XCTAssertEqual(f.documents.detailCalls, 1)
            XCTAssertEqual(f.sales.calls, 0)
            XCTAssertEqual(f.customers.calls, 0)
        }

        // Blank JSON strings fail in the existing decoder during the document read.
        for saleId in ["", " \t\n "] {
            let f = try EntryBindingEnvironment()
            f.documents.detailHandler = {
                BusinessElectronicDocumentDetailEnvelopeResponse(document: try EntryBindingData.detail(saleId: saleId))
            }
            await f.prepare()
            assertNoEntry(f.model)
            XCTAssertNil(f.model.detail)
            XCTAssertNotNil(f.model.errorMessage)
            XCTAssertFalse(f.model.isAccessDenied)
            XCTAssertEqual(f.documents.detailCalls, 1)
            XCTAssertEqual(f.sales.calls, 0)
            XCTAssertEqual(f.customers.calls, 0)
        }

        // Outer whitespace is normalized by the existing DTO, before navigation.
        for rawSaleId in ["sale_test\n", " sale_test"] {
            let f = try EntryBindingEnvironment()
            let detail = try EntryBindingData.detail(saleId: rawSaleId)
            XCTAssertEqual(detail.saleId, "sale_test")
            XCTAssertEqual(detail.summary.saleId, "sale_test")
            f.documents.detail = detail
            await f.prepare()
            XCTAssertEqual(f.model.customerForNavigation, EntryBindingData.customer)
            XCTAssertEqual(f.sales.lastSaleId, "sale_test")
            XCTAssertEqual(f.sales.calls, 1)
            XCTAssertEqual(f.customers.calls, 1)
        }
    }

    func testContradictoryDocumentSummaryStopsSaleRequest() async throws {
        for extra in [["saleId": "other"], ["organizationId": "other"], ["branchId": "other"]] {
            let f = try EntryBindingEnvironment()
            var summary = ["id": "document_test", "saleId": "sale_test", "organizationId": "org_test", "branchId": "branch_test", "type": "electronic_invoice", "status": "authorized"]
            summary.merge(extra) { _, new in new }
            f.documents.detail = try EntryBindingData.detail(summary: summary)
            await f.prepare()
            assertNoEntry(f.model)
            XCTAssertEqual(f.sales.calls, 0)
        }
    }

    func testMissingSalesOrCustomerPermissionCannotSendReads() async throws {
        let permissionSets: [Set<String>] = [["documents.view"], ["documents.view", "sales.view"], ["documents.view", "customers.view"]]
        for permissions in permissionSets {
            let f = try EntryBindingEnvironment(permissions: permissions)
            await f.prepare()
            assertNoEntry(f.model)
            XCTAssertEqual(f.sales.calls, 0)
            XCTAssertEqual(f.customers.calls, 0)
        }
    }

    func testExplicitReadPermissionsPermitBoundNavigation() async throws {
        let f = try EntryBindingEnvironment(permissions: ["documents.view", "sales.view", "customers.view"])
        await f.prepare()
        XCTAssertEqual(f.model.customerForNavigation?.id, "customer_test")
    }

    func testMissingCustomerRepositoryDoesNotFetchSale() async throws {
        let f = try EntryBindingEnvironment()
        await f.model.load()
        await f.model.resolveCustomerForNavigation(using: nil, salesRepository: f.sales, branchId: "branch_test")
        assertNoEntry(f.model)
        XCTAssertEqual(f.sales.calls, 0)
        XCTAssertNotNil(f.model.customerNavigationMessage)
    }

    func testSaleAuthorizationDenialsConcealDocumentAndPropagate() async throws {
        for error in denials {
            var callbacks = 0
            let f = try EntryBindingEnvironment(onDenied: { _ in callbacks += 1 })
            f.sales.failure = error
            await f.prepare()
            assertNoEntry(f.model)
            XCTAssertTrue(f.model.isAccessDenied)
            XCTAssertNil(f.model.detail)
            XCTAssertEqual(callbacks, 1)
            XCTAssertEqual(f.customers.calls, 0)
            XCTAssertFalse(f.model.isVerifyingCustomerNavigation)
        }
    }

    func testCustomerAuthorizationDenialsConcealDocumentAndPropagate() async throws {
        for error in denials {
            var callbacks = 0
            let f = try EntryBindingEnvironment(onDenied: { _ in callbacks += 1 })
            f.customers.failure = error
            await f.prepare()
            assertNoEntry(f.model)
            XCTAssertTrue(f.model.isAccessDenied)
            XCTAssertNil(f.model.detail)
            XCTAssertEqual(callbacks, 1)
        }
    }

    func testTransportFailureHidesPriorEntryWithoutDenyingDocument() async throws {
        for failSale in [true, false] {
            let f = try EntryBindingEnvironment()
            await f.prepare()
            XCTAssertNotNil(f.model.customerForNavigation)
            if failSale { f.sales.failure = .transport("private diagnostic") }
            else { f.customers.failure = .transport("private diagnostic") }
            await f.resolve()
            assertNoEntry(f.model)
            XCTAssertFalse(f.model.isAccessDenied)
            XCTAssertNotNil(f.model.detail)
            XCTAssertEqual(f.model.customerNavigationMessage, "No se pudo verificar el cliente de esta venta. Actualiza para volver a consultar.")
        }
    }

    func testRefreshConcealsEntryBeforeIdenticalDocumentReturns() async throws {
        let f = try EntryBindingEnvironment()
        await f.prepare()
        let old = f.model.customerNavigationGeneration
        let held = EntryBindingHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        f.documents.detailHandler = { try await held.value() }
        let task = Task { await f.model.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        assertNoEntry(f.model)
        held.resolve(.init(document: f.documents.detail))
        await task.value
        assertNoEntry(f.model)
        await f.resolve()
        XCTAssertNotNil(f.model.customerForNavigation)
        XCTAssertFalse(f.model.canPresentCustomerNavigation(EntryBindingData.customer, generation: old))
    }

    func testLateSaleAfterRefreshCannotStartCustomerRead() async throws {
        let f = try EntryBindingEnvironment()
        await f.model.load()
        let held = EntryBindingHeld<BusinessSaleDetailResponse>()
        f.sales.handler = { try await held.value() }
        let task = Task { await f.resolve() }
        await fulfillment(of: [held.entered], timeout: 3)
        await f.model.load()
        held.resolve(.init(sale: EntryBindingData.sale()))
        await task.value
        assertNoEntry(f.model)
        XCTAssertEqual(f.customers.calls, 0)
    }

    func testLateCustomerAfterSuspensionCannotPublish() async throws {
        let f = try EntryBindingEnvironment()
        await f.model.load()
        let held = EntryBindingHeld<CustomersSearchResponse>()
        f.customers.handler = { try await held.value() }
        let task = Task { await f.resolve() }
        await fulfillment(of: [held.entered], timeout: 3)
        f.model.suspendCustomerNavigation()
        held.resolve(.init(customers: [EntryBindingData.customer]))
        await task.value
        assertNoEntry(f.model)
        XCTAssertFalse(f.model.isVerifyingCustomerNavigation)
        await f.resolve()
        assertNoEntry(f.model)
        XCTAssertEqual(f.customers.calls, 1)
    }

    func testLateCustomerDenialCannotEraseReplacementProof() async throws {
        var callbacks = 0
        let f = try EntryBindingEnvironment(onDenied: { _ in callbacks += 1 })
        await f.model.load()
        let held = EntryBindingHeld<CustomersSearchResponse>()
        f.customers.handler = { try await held.value() }
        let task = Task { await f.resolve() }
        await fulfillment(of: [held.entered], timeout: 3)
        f.model.suspendCustomerNavigation()
        f.customers.handler = nil
        await f.prepare()
        XCTAssertNotNil(f.model.customerForNavigation)
        held.fail(forbidden)
        await task.value
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertNotNil(f.model.customerForNavigation)
        XCTAssertEqual(callbacks, 0)
    }

    func testSelectionRequiresCurrentGenerationAndFullVerifiedRecord() async throws {
        let f = try EntryBindingEnvironment()
        await f.prepare()
        let generation = f.model.customerNavigationGeneration
        XCTAssertEqual(f.model.takeCustomerForNavigation(EntryBindingData.customer, generation: generation), EntryBindingData.customer)
        let forged = BusinessCustomer(id: "customer_test", displayName: "Forged", identificationType: .cedula, identificationNumber: "test_identification")
        XCTAssertNil(f.model.takeCustomerForNavigation(forged, generation: generation))
        f.model.invalidateCustomerNavigation()
        XCTAssertNil(f.model.takeCustomerForNavigation(EntryBindingData.customer, generation: generation))
        await f.resolve()
        XCTAssertNotNil(f.model.customerForNavigation)
        XCTAssertNil(f.model.takeCustomerForNavigation(EntryBindingData.customer, generation: generation))
    }

    func testCancellationDuringSaleReadCannotRequestCustomer() async throws {
        let f = try EntryBindingEnvironment()
        await f.model.load()
        let held = EntryBindingHeld<BusinessSaleDetailResponse>()
        f.sales.handler = { try await held.value() }
        let task = Task { await f.resolve() }
        await fulfillment(of: [held.entered], timeout: 3)
        task.cancel()
        held.resolve(.init(sale: EntryBindingData.sale()))
        await task.value
        assertNoEntry(f.model)
        XCTAssertEqual(f.customers.calls, 0)
        XCTAssertNil(f.model.customerNavigationMessage)
        XCTAssertFalse(f.model.isVerifyingCustomerNavigation)
    }

    func testCancellationDuringCustomerReadCannotPublishOrExposeError() async throws {
        let f = try EntryBindingEnvironment()
        await f.model.load()
        let held = EntryBindingHeld<CustomersSearchResponse>()
        f.customers.handler = { try await held.value() }
        let task = Task { await f.resolve() }
        await fulfillment(of: [held.entered], timeout: 3)
        task.cancel()
        held.fail(APIError.transport("private diagnostic"))
        await task.value
        assertNoEntry(f.model)
        XCTAssertNil(f.model.customerNavigationMessage)
        XCTAssertFalse(f.model.isAccessDenied)
    }

    func testNativeVerificationIsSingleFlight() async throws {
        let f = try EntryBindingEnvironment()
        await f.model.load()
        let held = EntryBindingHeld<BusinessSaleDetailResponse>()
        f.sales.handler = { try await held.value() }
        let task = Task { await f.resolve() }
        await fulfillment(of: [held.entered], timeout: 3)
        await f.resolve()
        XCTAssertEqual(f.sales.calls, 1)
        held.resolve(.init(sale: EntryBindingData.sale()))
        await task.value
        XCTAssertNotNil(f.model.customerForNavigation)
    }

    func testOldCompletionCannotFinishReplacementRequest() async throws {
        let f = try EntryBindingEnvironment()
        await f.model.load()
        let first = EntryBindingHeld<CustomersSearchResponse>()
        f.customers.handler = { try await first.value() }
        let oldTask = Task { await f.resolve() }
        await fulfillment(of: [first.entered], timeout: 3)
        f.model.invalidateCustomerNavigation()
        let second = EntryBindingHeld<CustomersSearchResponse>()
        f.customers.handler = { try await second.value() }
        let newTask = Task { await f.resolve() }
        await fulfillment(of: [second.entered], timeout: 3)
        first.resolve(.init(customers: [EntryBindingData.customer]))
        await oldTask.value
        XCTAssertTrue(f.model.isVerifyingCustomerNavigation)
        assertNoEntry(f.model)
        second.resolve(.init(customers: [EntryBindingData.customer]))
        await newTask.value
        XCTAssertFalse(f.model.isVerifyingCustomerNavigation)
        XCTAssertNotNil(f.model.customerForNavigation)
    }

    func testFailedDocumentRefreshCannotReusePreviousProofOrRead() async throws {
        let f = try EntryBindingEnvironment()
        await f.prepare()
        XCTAssertNotNil(f.model.customerForNavigation)
        f.documents.detailFailure = .transport("Offline")
        await f.model.load()
        await f.resolve()
        assertNoEntry(f.model)
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertNotNil(f.model.detail)
        XCTAssertEqual(f.sales.calls, 1)
    }

    func testFreshDocumentSaleAndCustomerReadsRecoverAfterDenial() async throws {
        let f = try EntryBindingEnvironment()
        f.sales.failure = forbidden
        await f.prepare()
        XCTAssertTrue(f.model.isAccessDenied)
        f.sales.failure = nil
        await f.prepare()
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertEqual(f.model.customerForNavigation, EntryBindingData.customer)
        XCTAssertNil(f.model.customerNavigationMessage)
    }
}

@MainActor
private final class EntryBindingEnvironment {
    let documents: EntryBindingDocuments
    let sales: EntryBindingSales
    let customers: EntryBindingCustomers
    let model: BusinessElectronicDocumentDetailViewModel
    init(initial: BusinessElectronicDocumentDetail? = nil, permissions: Set<String> = ["*"], onDenied: @escaping (APIError) -> Void = { _ in }) throws {
        let documents = try EntryBindingDocuments()
        let sales = EntryBindingSales()
        let customers = EntryBindingCustomers()
        self.documents = documents; self.sales = sales; self.customers = customers
        model = BusinessElectronicDocumentDetailViewModel(organizationId: "org_test", documentId: "document_test", effectivePermissions: permissions,
            documentsRepository: documents, initialDetail: initial, onAccessDenied: onDenied)
    }
    func resolve() async {
        await model.resolveCustomerForNavigation(using: customers, salesRepository: sales, branchId: "branch_test")
    }
    func prepare() async {
        await model.load()
        await resolve()
    }
}

@MainActor
private enum EntryBindingData {
    static let customer = BusinessCustomer(id: "customer_test", displayName: "Cliente de prueba", identificationType: .cedula, identificationNumber: "test_identification")
    static func detail(id: String = "document_test", org: String = "org_test", total: String = "11.50", actions: Bool = true, identification: String? = "test_identification", saleId: String? = "sale_test", summary: [String: String]? = nil) throws -> BusinessElectronicDocumentDetail {
        var object: [String: Any] = ["id": id, "documentId": id, "organizationId": org, "saleId": "sale_test", "total": total, "status": "authorized", "sriStatus": "authorized", "customerName": "Cliente de prueba", "customerEmail": "destino de prueba", "timeline": [["id": "fresh_event", "type": "issued"]]]
        object["saleId"] = saleId
        if let summary { object["summary"] = summary }
        if let identification { object["customerIdentification"] = identification }
        if actions {
            let available: [BusinessElectronicDocumentAction] = [.downloadRide, .downloadXml, .resendEmail, .retryReception, .retryAuthorization, .regenerateRide]
            object["availableActions"] = available.map(\.publicRawValue)
            object["artifacts"] = ["ride": ["kind": "ride", "fileName": "test.pdf"], "authorizedXml": ["kind": "authorizedXml", "fileName": "test.xml"], "signedXml": ["kind": "signedXml", "fileName": "signed.xml"]]
        }
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder.nexoDefault.decode(BusinessElectronicDocumentDetail.self, from: data)
    }
    static func file(kind: BusinessDocumentArtifactKind = .ride) -> BusinessDocumentDownloadedFile {
        BusinessDocumentDownloadedFile(localURL: URL(fileURLWithPath: "/tmp/denial-test-" + UUID().uuidString), fileName: "test.document", contentType: "application/octet-stream", sizeBytes: 0, sha256: nil, kind: kind)
    }
    static func document(_ id: String = "document_test") -> BusinessDocument {
        BusinessDocument(id: id, saleId: "sale_test", type: "electronic_invoice", status: "authorized", number: "TEST-001")
    }
    static func sale(id: String = "sale_test", organizationId: String? = "org_test", branchId: String = "branch_test", customerId: String? = "customer_test", snapshotId: String? = nil, receivableCustomerId: String? = nil) -> BusinessSale {
        BusinessSale(id: id, organizationId: organizationId, branchId: branchId, customerId: customerId, customerName: "Cliente de prueba",
            customer: BusinessSaleCustomer(id: snapshotId, displayName: "Cliente de prueba", identification: "test_identification"),
            status: "confirmed", receivableCustomerId: receivableCustomerId,
            totals: SaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "10.00"), discountTotal: MoneyAmount(amount: "0.00"), taxTotal: MoneyAmount(amount: "1.50"), grandTotal: MoneyAmount(amount: "11.50")))
    }
}

@MainActor
private final class EntryBindingHeld<Value> {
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

@MainActor
private final class EntryBindingDocuments: BusinessDocumentFileDownloadingRepository {
    var detail: BusinessElectronicDocumentDetail
    init() throws { detail = try EntryBindingData.detail() }
    var detailFailure: APIError?
    var timelineFailure: APIError?
    var commandFailure: APIError?
    var fileFailure: APIError?
    var detailCalls = 0
    var timelineCalls = 0
    var commandCalls = 0
    var fileCalls = 0
    var listCalls = 0
    var lastOrganization: String?
    var lastDocument: String?
    var lastKey: IdempotencyKey?
    var lastReason: String?
    var lastFlag: Bool?
    var lastAuthorizedOnly: Bool?
    var emailRequest: BusinessDocumentEmailResendRequest?
    var responseDocument = "document_test"
    var timelineDocument = "document_test"
    var detailHandler: (() async throws -> BusinessElectronicDocumentDetailEnvelopeResponse)?
    var timelineHandler: (() async throws -> BusinessElectronicDocumentTimelineResponse)?
    var commandHandler: (() async throws -> Void)?
    var fileHandler: (() async throws -> BusinessDocumentDownloadedFile)?
    func list(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessDocumentsResponse {
        throw APIError.transport("Unused test operation")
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
        commandCalls += 1
        lastOrganization = organizationId; lastDocument = documentId; lastKey = idempotencyKey
        if let commandFailure { throw commandFailure }
        if let commandHandler { try await commandHandler() }
        lastReason = request.reason; lastFlag = request.queryAuthorizationImmediately
        return BusinessElectronicDocumentIssueResponse(document: EntryBindingData.document(responseDocument), authorized: true, stoppedBeforeSri: false)
    }

    func retryElectronicInvoiceAuthorization(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RetryBusinessElectronicInvoiceAuthorizationRequest
    ) async throws -> BusinessElectronicDocumentActionResponse {
        commandCalls += 1
        lastOrganization = organizationId; lastDocument = documentId; lastKey = idempotencyKey
        if let commandFailure { throw commandFailure }
        if let commandHandler { try await commandHandler() }
        lastReason = request.reason
        return BusinessElectronicDocumentActionResponse(documentId: responseDocument, message: "Solicitado")
    }

    func regenerateElectronicDocumentRide(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RegenerateBusinessElectronicDocumentRideRequest
    ) async throws -> BusinessElectronicDocumentActionResponse {
        commandCalls += 1
        lastOrganization = organizationId; lastDocument = documentId; lastKey = idempotencyKey
        if let commandFailure { throw commandFailure }
        if let commandHandler { try await commandHandler() }
        lastReason = request.reason; lastFlag = request.forceRegenerateRide
        return BusinessElectronicDocumentActionResponse(documentId: responseDocument, message: "Solicitado")
    }

    func listElectronicDocuments(
        organizationId: String,
        filters: BusinessElectronicDocumentFilters
    ) async throws -> BusinessElectronicDocumentsResponse {
        listCalls += 1
        return BusinessElectronicDocumentsResponse(documents: [EntryBindingData.document()])
    }

    func electronicDocumentDetail(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessElectronicDocumentDetailEnvelopeResponse {
        detailCalls += 1
        if let detailHandler { return try await detailHandler() }
        if let detailFailure { throw detailFailure }
        return BusinessElectronicDocumentDetailEnvelopeResponse(document: detail)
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
        timelineCalls += 1
        if let timelineHandler { return try await timelineHandler() }
        if let timelineFailure { throw timelineFailure }
        return BusinessElectronicDocumentTimelineResponse(documentId: timelineDocument, events: [.init(id: "timeline_event", type: "read")])
    }

    func resendElectronicDocumentEmail(
        organizationId: String,
        documentId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessDocumentEmailResendRequest
    ) async throws -> BusinessDocumentEmailResendResponse {
        commandCalls += 1
        lastOrganization = organizationId; lastDocument = documentId; lastKey = idempotencyKey
        if let commandFailure { throw commandFailure }
        if let commandHandler { try await commandHandler() }
        emailRequest = request
        return BusinessDocumentEmailResendResponse(documentId: responseDocument, accepted: true, recipient: request.recipientOverride, message: "Enviado", requestedAt: nil)
    }

    func downloadElectronicDocumentRideFile(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessDocumentDownloadedFile {
        fileCalls += 1
        if let fileFailure { throw fileFailure }
        if let fileHandler { return try await fileHandler() }
        return EntryBindingData.file()
    }

    func downloadElectronicDocumentXmlFile(
        organizationId: String,
        documentId: String,
        authorizedOnly: Bool
    ) async throws -> BusinessDocumentDownloadedFile {
        lastAuthorizedOnly = authorizedOnly
        fileCalls += 1
        if let fileFailure { throw fileFailure }
        if let fileHandler { return try await fileHandler() }
        return EntryBindingData.file(kind: authorizedOnly ? .authorizedXml : .signedXml)
    }

}

@MainActor
private final class EntryBindingCustomers: CustomersRepository {
    var customers = [EntryBindingData.customer]
    var failure: APIError?
    var calls = 0
    var lastQuery: String?
    var lastLimit: Int?
    var lastOrganization: String?
    var handler: (() async throws -> CustomersSearchResponse)?
    func search(
        organizationId: String,
        query: String,
        limit: Int
    ) async throws -> CustomersSearchResponse {
        calls += 1; lastLimit = limit; lastOrganization = organizationId; lastQuery = query
        if let handler { return try await handler() }
        if let failure { throw failure }
        return CustomersSearchResponse(customers: customers)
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
private final class EntryBindingSales: SalesRepository {
    var sale = EntryBindingData.sale()
    var calls = 0
    var failure: APIError?
    var handler: (() async throws -> BusinessSaleDetailResponse)?
    var lastOrganization: String?
    var lastSaleId: String?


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
        calls += 1; lastOrganization = organizationId; lastSaleId = saleId
        if let handler { return try await handler() }
        if let failure { throw failure }
        return BusinessSaleDetailResponse(sale: sale)
    }

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest
    ) async throws -> ConfirmSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func cancel(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CancelSaleRequest
    ) async throws -> CancelSaleResponse {
        throw APIError.transport("Unused test operation")
    }

}
