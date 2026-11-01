import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSalesPaymentsCommandTransportTests: XCTestCase {
    private let organization = "command-transport-\(UUID().uuidString)"
    private let revisions = BusinessRevisions(catalogRevision: "catrev_fixture", taxConfigurationRevision: "taxrev_fixture")
    private let identity = IdempotencyKey(rawValue: "daily-command-identity")
    private let offline = APIError.transport("Transporte de prueba interrumpido")
    private var policy: RetryPolicy {
        .init(maxAttempts: 3, baseDelayNanoseconds: 0, retryableStatusCodes: [408, 429, 500, 502, 503, 504])
    }
    private enum Command: CaseIterable, Equatable {
        case quick, add, update, remove, customer, confirm, cancel, payment, receivable, collect
        var path: String {
            switch self {
            case .quick: return "/api/v1/business/sales/quick"
            case .add: return "/api/v1/business/sales/sale/items/bulk-add"
            case .update: return "/api/v1/business/sales/sale/items/bulk-update"
            case .remove: return "/api/v1/business/sales/sale/items/bulk-remove"
            case .customer: return "/api/v1/business/sales/sale/customer"
            case .confirm: return "/api/v1/business/sales/sale/confirm"
            case .cancel: return "/api/v1/business/sales/sale/cancel"
            case .payment: return "/api/v1/business/payments"
            case .receivable: return "/api/v1/business/receivables"
            case .collect: return "/api/v1/business/receivables/collect"
            }
        }
        var resultID: String {
            switch self {
            case .payment: return "payment"
            case .receivable, .collect: return "receivable"
            default: return "sale"
            }
        }
        var isSale: Bool {
            switch self { case .payment, .receivable, .collect: return false; default: return true }
        }
    }
    private var item: BusinessSaleItemRequest {
        .init(catalogItemId: "item", quantity: .init(value: "1"), unitPrice: .init(amount: "12.00"),
              discount: .init(amount: "0.00"), taxProfileCode: "iva_0", notes: "Línea de prueba")
    }
    private var customer: BusinessSaleCustomerSnapshot {
        .init(id: "customer", displayName: "Cliente", identificationType: "CEDULA", identificationNumber: "fixture")
    }
    private func previewBody(_ revision: BusinessRevisions? = nil) -> SalesPreviewRequest {
        let revision = revision ?? revisions
        return .init(branchId: "branch", activityId: "activity", customerId: "customer", customerSnapshot: customer,
            catalogRevision: revision.catalogRevision, taxConfigurationRevision: revision.taxConfigurationRevision, items: [item])
    }
    private func quickBody(_ revision: BusinessRevisions? = nil) -> QuickSaleRequest {
        let revision = revision ?? revisions
        return .init(requestId: "request-quick", branchId: "branch", activityId: "activity", customerId: "customer",
            customerSnapshot: customer, cashSessionId: "cash", autoConfirm: true, catalogRevision: revision.catalogRevision,
            taxConfigurationRevision: revision.taxConfigurationRevision, items: [item], notes: "Venta de prueba")
    }
    private func addBody(_ revision: BusinessRevisions? = nil) -> BulkAddSaleItemsRequest {
        let revision = revision ?? revisions
        return .init(requestId: "request-add", catalogRevision: revision.catalogRevision,
            taxConfigurationRevision: revision.taxConfigurationRevision, items: [item])
    }
    private func updateBody(_ revision: BusinessRevisions? = nil) -> BulkUpdateSaleItemsRequest {
        let revision = revision ?? revisions
        return .init(requestId: "request-update", reason: "Corregir", catalogRevision: revision.catalogRevision,
            taxConfigurationRevision: revision.taxConfigurationRevision, items: [.init(saleItemId: "line", replacement: item)])
    }
    private func removeBody(_ revision: BusinessRevisions? = nil) -> BulkRemoveSaleItemsRequest {
        let revision = revision ?? revisions
        return .init(requestId: "request-remove", reason: "Retirar", catalogRevision: revision.catalogRevision,
            taxConfigurationRevision: revision.taxConfigurationRevision, saleItemIds: ["line"])
    }
    private var customerBody: UpdateSaleCustomerRequest {
        .init(requestId: "request-customer", customerId: "customer", customerSnapshot: customer, reason: "Actualizar")
    }
    private var paymentBody: RegisterPaymentRequest {
        .init(saleId: "sale", cashSessionId: "cash", method: "BANK_TRANSFER", amount: "12.00", reference: "reference",
            note: "Pago", paidAt: Date(timeIntervalSince1970: 1_789_286_400), markRemainingAsReceivable: true,
            receivableDueAt: Date(timeIntervalSince1970: 1_789_372_800), requestId: "request-payment")
    }
    private var receivableBody: CreateReceivableRequest {
        .init(saleId: "sale", dueAt: Date(timeIntervalSince1970: 1_789_372_800), reason: "Crédito", requestId: "request-receivable")
    }
    private var collectBody: CollectReceivableRequest {
        .init(receivableId: "receivable", saleId: "sale", cashSessionId: "cash", method: "CASH", amount: "12.00",
            reference: "reference", note: "Cobro", collectedAt: Date(timeIntervalSince1970: 1_789_286_400), requestId: "request-collect")
    }
    private func invoke(_ command: Command, client: APIClient) async throws -> String {
        let sales = SalesAPIRepository(apiClient: client)
        switch command {
        case .quick: return try await sales.quickSale(organizationId: organization, revisions: revisions, idempotencyKey: identity, request: quickBody()).sale.id
        case .add: return try await sales.bulkAddItems(organizationId: organization, saleId: "sale", revisions: revisions, idempotencyKey: identity, request: addBody()).sale.id
        case .update: return try await sales.bulkUpdateItems(organizationId: organization, saleId: "sale", revisions: revisions, idempotencyKey: identity, request: updateBody()).sale.id
        case .remove: return try await sales.bulkRemoveItems(organizationId: organization, saleId: "sale", revisions: revisions, idempotencyKey: identity, request: removeBody()).sale.id
        case .customer: return try await sales.updateCustomer(organizationId: organization, saleId: "sale", revisions: revisions, idempotencyKey: identity, request: customerBody).sale.id
        case .confirm: return try await sales.confirm(organizationId: organization, saleId: "sale", revisions: revisions, idempotencyKey: identity, request: .init(notes: "Confirmar")).sale.id
        case .cancel: return try await sales.cancel(organizationId: organization, saleId: "sale", revisions: revisions, idempotencyKey: identity, request: .init(reason: "Cancelar", notes: "Nota")).sale.id
        case .payment: return try await PaymentsAPIRepository(apiClient: client).register(organizationId: organization, idempotencyKey: identity, request: paymentBody).payment.id
        case .receivable: return try await ReceivablesAPIRepository(apiClient: client).create(organizationId: organization, idempotencyKey: identity, request: receivableBody).receivable.id
        case .collect: return try await ReceivablesAPIRepository(apiClient: client).collect(organizationId: organization, idempotencyKey: identity, request: collectBody).receivable.id
        }
    }
    private func client(_ transport: DailyCommandTransport) -> RetryingAPIClient {
        .init(wrapping: transport, policy: policy)
    }
    private func transport(_ command: Command, _ outcomes: [Result<Data, Error>]) throws -> DailyCommandTransport {
        let prefix: [Result<Data, Error>] = command == .confirm ? [.success(try saleData())] : []
        return .init(prefix + outcomes)
    }
    private func lineObject() -> [String: Any] {
        ["id": "line", "catalogItemId": "item", "name": "Servicio", "quantity": "1",
         "unitPrice": ["amount": "12.00", "currency": "USD"], "lineTotal": ["amount": "12.00", "currency": "USD"]]
    }
    private func totalsObject() -> [String: Any] {
        ["subtotalWithoutTaxes": ["amount": "12.00", "currency": "USD"], "discountTotal": ["amount": "0.00", "currency": "USD"],
         "taxTotal": ["amount": "0.00", "currency": "USD"], "grandTotal": ["amount": "12.00", "currency": "USD"]]
    }
    private func saleData() throws -> Data {
        try JSONSerialization.data(withJSONObject: ["sale": ["id": "sale", "organizationId": organization,
            "branchId": "branch", "activityId": "activity", "customerId": "customer", "status": "confirmed",
            "paymentStatus": "unpaid", "documentStatus": "not_required", "items": [lineObject()], "totals": totalsObject()]])
    }
    private func previewData() throws -> Data {
        try JSONSerialization.data(withJSONObject: ["items": [lineObject()], "totals": totalsObject(), "warnings": [],
            "revisions": ["catalogRevision": revisions.catalogRevision, "taxConfigurationRevision": revisions.taxConfigurationRevision]])
    }
    private func response(_ command: Command) throws -> Data {
        switch command {
        case .payment:
            return Data(#"{"payment":{"id":"payment","saleId":"sale","status":"registered","method":"BANK_TRANSFER","amount":{"amount":"12.00","currency":"USD"}}}"#.utf8)
        case .receivable, .collect:
            return Data(#"{"receivable":{"id":"receivable","saleId":"sale","status":"open","amount":{"amount":"12.00","currency":"USD"}}}"#.utf8)
        default: return try saleData()
        }
    }
    private func encodedBody(_ command: Command, revisions: BusinessRevisions? = nil) throws -> Data {
        switch command {
        case .quick: return try JSONEncoder.nexoDefault.encode(quickBody(revisions))
        case .add: return try JSONEncoder.nexoDefault.encode(addBody(revisions))
        case .update: return try JSONEncoder.nexoDefault.encode(updateBody(revisions))
        case .remove: return try JSONEncoder.nexoDefault.encode(removeBody(revisions))
        case .customer: return try JSONEncoder.nexoDefault.encode(customerBody)
        case .confirm: return try JSONEncoder.nexoDefault.encode(ConfirmSaleRequest(notes: "Confirmar"))
        case .cancel: return try JSONEncoder.nexoDefault.encode(CancelSaleRequest(reason: "Cancelar", notes: "Nota"))
        case .payment: return try JSONEncoder.nexoDefault.encode(paymentBody)
        case .receivable: return try JSONEncoder.nexoDefault.encode(receivableBody)
        case .collect: return try JSONEncoder.nexoDefault.encode(collectBody)
        }
    }
    private func object(_ data: Data?) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? NSDictionary)
    }
    private func assertRequest(_ request: DailyCommandTransport.Request, command: Command,
                               revision: BusinessRevisions? = nil, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(request.path, command.path, file: file, line: line)
        XCTAssertEqual(request.method, command == .update || command == .customer ? "PUT" : "POST", file: file, line: line)
        XCTAssertTrue(request.requiresAuth, file: file, line: line); XCTAssertTrue(request.query.isEmpty, file: file, line: line)
        XCTAssertFalse(request.allowsAutomaticRetry, file: file, line: line)
        var expected: [String: String] = command.isSale ? (revision ?? revisions).headers : [:]
        expected[BusinessHeaders.organizationId] = organization; expected[BusinessHeaders.idempotencyKey] = identity.rawValue
        expected["Content-Type"] = "application/json"
        if command == .quick || command == .confirm {
            expected[BusinessHeaders.branchId] = "branch"; expected[BusinessHeaders.activityId] = "activity"
        }
        XCTAssertEqual(request.headers, expected, file: file, line: line)
        XCTAssertEqual(try object(request.body), try object(encodedBody(command, revisions: revision)), file: file, line: line)
    }
    private func assertNoReplay(_ command: Command, file: StaticString = #filePath, line: UInt = #line) async throws {
        let failures = [offline] + [408, 429, 500, 502, 503, 504].map {
            APIError.server(statusCode: $0, code: "TEMPORARY_FAILURE", message: "Interrumpido", requestId: nil)
        }
        for failure in failures {
            let transport = try self.transport(command, [.failure(failure), .success(try response(command))])
            do { _ = try await invoke(command, client: client(transport)); XCTFail("Escritura repetida", file: file, line: line) }
            catch { XCTAssertEqual(error as? APIError, failure, file: file, line: line) }
            XCTAssertEqual(transport.writes.count, 1, file: file, line: line)
            try assertRequest(XCTUnwrap(transport.writes.first), command: command, file: file, line: line)
        }
    }

    func testQuickSaleDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.quick) }
    func testBulkAddDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.add) }
    func testBulkUpdateDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.update) }
    func testBulkRemoveDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.remove) }
    func testCustomerUpdateDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.customer) }
    func testConfirmationDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.confirm) }
    func testCancellationDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.cancel) }
    func testPaymentDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.payment) }
    func testReceivableCreationDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.receivable) }
    func testCollectionDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.collect) }

    func testSuccessfulCommandsPreservePathsHeadersPayloadsAndIdentity() async throws {
        for command in Command.allCases {
            let transport = try self.transport(command, [.success(try response(command))])
            let result = try await invoke(command, client: client(transport))
            XCTAssertEqual(result, command.resultID); XCTAssertEqual(transport.writes.count, 1)
            try assertRequest(XCTUnwrap(transport.writes.first), command: command)
        }
    }
    func testAuthorizationAndValidationFailuresReachCallerWithoutReplay() async throws {
        for command in Command.allCases {
            for status in [401, 403, 422] {
                let failure = APIError.server(statusCode: status, code: "REJECTED", message: "Restringido", requestId: nil)
                let transport = try self.transport(command, [.failure(failure), .success(try response(command))])
                do { _ = try await invoke(command, client: client(transport)); XCTFail("Escritura repetida") }
                catch { XCTAssertEqual(error as? APIError, failure) }
                XCTAssertEqual(transport.writes.count, 1)
            }
        }
    }
    func testEmptyAndDecodingFailuresRemainFailuresWithoutReplay() async throws {
        for command in Command.allCases {
            for failure in [APIError.emptyResponse, .decodingFailed("Respuesta incompleta")] {
                let transport = try self.transport(command, [.failure(failure), .success(try response(command))])
                do { _ = try await invoke(command, client: client(transport)); XCTFail("Escritura repetida") }
                catch { XCTAssertEqual(error as? APIError, failure) }
                XCTAssertEqual(transport.writes.count, 1)
            }
        }
    }
    func testCancellationErrorReachesCallerWithoutReplay() async throws {
        for command in Command.allCases {
            let transport = try self.transport(command, [.failure(CancellationError()), .success(try response(command))])
            do { _ = try await invoke(command, client: client(transport)); XCTFail("Escritura repetida") }
            catch { XCTAssertTrue(error is CancellationError) }
            XCTAssertEqual(transport.writes.count, 1)
        }
    }
    func testMalformedJsonIsNotReplacedByASuccessfulSecondWrite() async throws {
        for command in Command.allCases {
            let transport = try self.transport(command, [.success(Data("[".utf8)), .success(try response(command))])
            do { _ = try await invoke(command, client: client(transport)); XCTFail("Escritura repetida") }
            catch { XCTAssertTrue(error is DecodingError) }
            XCTAssertEqual(transport.writes.count, 1)
        }
    }
    func testSaleDetailReadKeepsItsRetryPolicyAndScope() async throws {
        let transport = DailyCommandTransport([.failure(offline), .success(try saleData())])
        let result = try await SalesAPIRepository(apiClient: client(transport)).getSale(organizationId: organization, saleId: "sale")
        XCTAssertEqual(result.sale.id, "sale"); XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(transport.requests.first, transport.requests.last)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.method, "GET"); XCTAssertEqual(request.path, "/api/v1/business/sales/sale")
        XCTAssertEqual(request.headers, [BusinessHeaders.organizationId: organization]); XCTAssertTrue(request.allowsAutomaticRetry)
    }
    func testPreviewPostKeepsItsReadRetryPolicyAndPayload() async throws {
        let transport = DailyCommandTransport([.failure(offline), .success(try previewData())])
        let result = try await SalesAPIRepository(apiClient: client(transport)).preview(organizationId: organization, revisions: revisions, request: previewBody())
        XCTAssertTrue(result.readContractComplete); XCTAssertEqual(result.items.count, 1); XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(transport.requests.first, transport.requests.last)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.method, "POST"); XCTAssertEqual(request.path, "/api/v1/business/sales/preview")
        XCTAssertTrue(request.allowsAutomaticRetry); XCTAssertNil(request.headers[BusinessHeaders.idempotencyKey])
        XCTAssertEqual(request.headers[BusinessHeaders.organizationId], organization)
        XCTAssertEqual(request.headers[BusinessHeaders.branchId], "branch"); XCTAssertEqual(request.headers[BusinessHeaders.activityId], "activity")
        XCTAssertEqual(try object(request.body), try object(JSONEncoder.nexoDefault.encode(previewBody())))
    }
    func testPaymentsReadKeepsRetryBranchAndLimit() async throws {
        let transport = DailyCommandTransport([.failure(offline), .success(Data(#"{"payments":[],"totalCount":0}"#.utf8))])
        let result = try await PaymentsAPIRepository(apiClient: client(transport)).list(organizationId: organization, branchId: "branch", limit: 17)
        XCTAssertTrue(result.payments.isEmpty); XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(transport.requests.first, transport.requests.last)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.method, "GET"); XCTAssertEqual(request.path, "/api/v1/business/payments")
        XCTAssertTrue(request.allowsAutomaticRetry); XCTAssertTrue(request.requiresAuth)
        XCTAssertEqual(request.query, [.init(name: "limit", value: "17"), .init(name: "branchId", value: "branch")])
        XCTAssertEqual(request.headers, [BusinessHeaders.organizationId: organization, BusinessHeaders.branchId: "branch"])
    }
    func testReceivablesReadKeepsRetryCustomerStatusAndLimit() async throws {
        let transport = DailyCommandTransport([.failure(offline), .success(Data(#"{"receivables":[],"total":0}"#.utf8))])
        let result = try await ReceivablesAPIRepository(apiClient: client(transport)).list(organizationId: organization, customerId: " customer ", status: " open ", limit: 17)
        XCTAssertTrue(result.receivables.isEmpty); XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(transport.requests.first, transport.requests.last)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.method, "GET"); XCTAssertEqual(request.path, "/api/v1/business/receivables")
        XCTAssertTrue(request.allowsAutomaticRetry); XCTAssertTrue(request.requiresAuth)
        XCTAssertEqual(request.query, [.init(name: "limit", value: "17"), .init(name: "customerId", value: "customer"), .init(name: "status", value: "open")])
        XCTAssertEqual(request.headers, [BusinessHeaders.organizationId: organization])
    }
    func testFailedCommandDoesNotDisableReadsOnTheSharedClient() async throws {
        let transport = DailyCommandTransport([.failure(offline), .failure(offline), .success(try saleData())])
        let shared = client(transport)
        do { _ = try await invoke(.payment, client: shared); XCTFail("Escritura repetida") }
        catch { XCTAssertEqual(error as? APIError, offline) }
        _ = try await SalesAPIRepository(apiClient: shared).getSale(organizationId: organization, saleId: "sale")
        XCTAssertEqual(transport.requests.map(\.method), ["POST", "GET", "GET"])
        XCTAssertEqual(transport.requests.map(\.allowsAutomaticRetry), [false, true, true])
    }
    func testNestedRetryClientsCannotReplayAnyCommand() async throws {
        for command in Command.allCases {
            let transport = try self.transport(command, [.failure(offline), .success(try response(command))])
            let outer = RetryingAPIClient(wrapping: client(transport), policy: policy)
            do { _ = try await invoke(command, client: outer); XCTFail("Escritura repetida") }
            catch { XCTAssertEqual(error as? APIError, offline) }
            XCTAssertEqual(transport.writes.count, 1)
        }
    }
    func testExplicitCallerRetryRetainsTheSameIdentityAndPayload() async throws {
        // Characterises caller control only; this does not prove server replay safety.
        for command in Command.allCases {
            let secondRead: [Result<Data, Error>] = command == .confirm ? [.success(try saleData())] : []
            let transport = try self.transport(command, [.failure(offline)] + secondRead + [.success(try response(command))])
            let shared = client(transport)
            do { _ = try await invoke(command, client: shared); XCTFail("Escritura repetida") }
            catch { XCTAssertEqual(error as? APIError, offline) }
            XCTAssertEqual(transport.writes.count, 1)
            let result = try await invoke(command, client: shared)
            XCTAssertEqual(result, command.resultID); XCTAssertEqual(transport.writes.count, 2)
            let first = try XCTUnwrap(transport.writes.first), last = try XCTUnwrap(transport.writes.last)
            try assertRequest(first, command: command); try assertRequest(last, command: command)
            XCTAssertEqual(try object(first.body), try object(last.body)); XCTAssertEqual(first.headers, last.headers)
        }
    }
    func testDefaultBusinessPolicyAlsoLeavesOneTransportAttempt() async throws {
        for command in Command.allCases {
            let transport = try self.transport(command, [.failure(offline), .success(try response(command))])
            do { _ = try await invoke(command, client: RetryingAPIClient(wrapping: transport)); XCTFail("Escritura repetida") }
            catch { XCTAssertEqual(error as? APIError, offline) }
            XCTAssertEqual(transport.writes.count, 1)
        }
    }
    func testExistingRevisionRecoveryIsSeparateFromGenericTransportRetries() async throws {
        // Retained regression name: revision conflicts now propagate without any repository recovery request.
        for status in [409, 428] {
            for command in [Command.add, .update, .remove, .customer, .confirm] {
                let conflict = APIError.server(statusCode: status, code: "CATALOG_REVISION_CONFLICT", message: "Current revision is catrev_recovered.", requestId: nil)
                let transport = try self.transport(command, [.failure(conflict), .success(try response(command))])
                do { _ = try await invoke(command, client: client(transport)); XCTFail("Conflicto reenviado") }
                catch { XCTAssertEqual(error as? APIError, conflict) }
                XCTAssertEqual(transport.writes.count, 1)
                try assertRequest(XCTUnwrap(transport.writes.first), command: command)
            }
        }
    }

    func testRecoveryAttemptCannotReplayItsOwnTransportFailure() async throws {
        // The queued transport failure must remain unreachable because recovery no longer sends a second request.
        for command in [Command.add, .update, .remove, .customer, .confirm] {
            let conflict = APIError.server(statusCode: 409, code: "CATALOG_REVISION_CONFLICT", message: "Current revision is catrev_recovered.", requestId: nil)
            let transport = try self.transport(command, [.failure(conflict), .failure(offline), .success(try response(command))])
            do { _ = try await invoke(command, client: client(transport)); XCTFail("Recuperación reenviada") }
            catch { XCTAssertEqual(error as? APIError, conflict) }
            XCTAssertEqual(transport.writes.count, 1)
            try assertRequest(XCTUnwrap(transport.writes.first), command: command)
        }
    }

    func testUnstructuredConflictsAreNotRetriedEvenByAnAggressiveTransportPolicy() async throws {
        for command in Command.allCases {
            for status in [409, 428] {
                let conflict = APIError.server(statusCode: status, code: "CONFLICT", message: "Conflicto sin revisión verificable", requestId: nil)
                let transport = try self.transport(command, [.failure(conflict), .success(try response(command))])
                let aggressive = RetryingAPIClient(wrapping: transport, policy: .init(maxAttempts: 3, baseDelayNanoseconds: 0, retryableStatusCodes: [409, 428]))
                do { _ = try await invoke(command, client: aggressive); XCTFail("Escritura repetida") }
                catch { XCTAssertEqual(error as? APIError, conflict) }
                XCTAssertEqual(transport.writes.count, 1)
            }
        }
    }
    func testObservedRevisionsStillReachQuickSaleAndConfirmation() async throws {
        let observed = BusinessRevisions(catalogRevision: "catrev_observed", taxConfigurationRevision: "taxrev_observed")
        await BusinessRevisionRegistry.shared.observeRevisions(organizationId: organization, branchId: "branch", activityId: "activity", revisions: observed)
        for command in [Command.quick, .confirm] {
            let transport = try self.transport(command, [.success(try response(command))])
            _ = try await invoke(command, client: client(transport))
            // Retained regression name: observations no longer override the caller snapshot.
            try assertRequest(XCTUnwrap(transport.writes.first), command: command)
        }
    }
    func testConfirmationPrefetchCanRetryWithoutRepeatingItsPost() async throws {
        let transport = DailyCommandTransport([.failure(offline), .success(try saleData()), .failure(offline), .success(try saleData())])
        do { _ = try await invoke(.confirm, client: client(transport)); XCTFail("Confirmación repetida") }
        catch { XCTAssertEqual(error as? APIError, offline) }
        XCTAssertEqual(transport.requests.map(\.method), ["GET", "GET", "POST"])
        XCTAssertEqual(transport.requests.map(\.allowsAutomaticRetry), [true, true, false])
        try assertRequest(XCTUnwrap(transport.writes.first), command: .confirm)
    }
    private func cart(_ transport: DailyCommandTransport) -> SaleCartViewModel {
        let model = SaleCartViewModel(organizationId: organization, branchId: "branch", activityId: "activity", revisions: revisions,
            effectivePermissions: ["business.full_access", "*"], catalogRepository: DailyCommandCatalog(),
            salesRepository: SalesAPIRepository(apiClient: client(transport)))
        model.addToCart(.init(id: "item", name: "Servicio", type: "service", status: "active", canSell: true,
            price: .init(amount: "12.00"), taxProfileCode: "iva_0", tracksInventory: false))
        model.selectCustomer(.init(id: "customer", displayName: "Cliente", identificationType: .cedula, identificationNumber: "fixture"))
        model.activateSaleReads(isContextCurrent: { true }, isSurfaceActive: { true }); model.saleReadsAppeared(sceneIsActive: true)
        model.activatePreviewRead(isContextCurrent: { true }, isSurfaceActive: { true }); model.previewAppeared(sceneIsActive: true)
        return model
    }
    func testNativeCartKeepsUncertaintyAfterOneRealRepositoryTransportAttempt() async throws {
        let transport = DailyCommandTransport([.success(try previewData()), .failure(offline), .success(try saleData())])
        let model = cart(transport)
        await model.createQuickSale()
        XCTAssertTrue(model.hasUnresolvedQuickSale); XCTAssertNil(model.createdSale)
        XCTAssertFalse(model.canCreateSale); XCTAssertFalse(model.canEditCart)
        XCTAssertFalse(model.isCreatingSale); XCTAssertEqual(transport.writes.count, 1)
        await model.createQuickSale(); XCTAssertEqual(transport.writes.count, 1)
        XCTAssertEqual(transport.requests.map(\.path), ["/api/v1/business/sales/preview", "/api/v1/business/sales/quick"])
    }
    func testNativeCartExplicitRetryKeepsFrozenRequestAndRequiresAnotherPreview() async throws {
        let transport = DailyCommandTransport([.success(try previewData()), .failure(offline), .success(try previewData()), .success(try saleData())])
        let model = cart(transport)
        await model.createQuickSale(); XCTAssertTrue(model.hasUnresolvedQuickSale)
        await model.retryQuickSaleRegistration()
        XCTAssertEqual(model.createdSale?.id, "sale"); XCTAssertFalse(model.hasUnresolvedQuickSale)
        XCTAssertEqual(transport.requests.map(\.path), ["/api/v1/business/sales/preview", "/api/v1/business/sales/quick",
            "/api/v1/business/sales/preview", "/api/v1/business/sales/quick"])
        XCTAssertEqual(transport.writes.count, 2)
        let first = try XCTUnwrap(transport.writes.first), last = try XCTUnwrap(transport.writes.last)
        XCTAssertEqual(first.headers, last.headers); XCTAssertEqual(try object(first.body), try object(last.body))
        XCTAssertFalse(first.allowsAutomaticRetry); XCTAssertFalse(last.allowsAutomaticRetry)
    }
    private func revisionConflict(_ status: Int = 409, message: String = "Current revision is catrev_recovered.") -> APIError {
        .server(statusCode: status, code: "CATALOG_REVISION_CONFLICT", message: message, requestId: "revision-fixture-request")
    }
    private func assertRevisionConflictIsReturned(_ command: Command,
        file: StaticString = #filePath, line: UInt = #line) async throws {
        let messages = ["Current revision is catrev_recovered.", "currentRevision=catrev_recovered",
            "catalogRevision=catrev_recovered", "current catalog revision is catrev_recovered",
            "Diagnostic only: catalogRevision=catrev_unrelated; command outcome is unknown"]
        for status in [409, 428] {
            for message in messages {
                let failure = revisionConflict(status, message: message)
                let transport = try self.transport(command, [.failure(failure), .success(try response(command))])
                do { _ = try await invoke(command, client: client(transport)); XCTFail("Conflicto reenviado", file: file, line: line) }
                catch { XCTAssertEqual(error as? APIError, failure, file: file, line: line) }
                XCTAssertEqual(transport.writes.count, 1, file: file, line: line)
                try assertRequest(XCTUnwrap(transport.writes.first), command: command, file: file, line: line)
            }
        }
    }
    func testBulkAddReturnsEveryRecognizedRevisionConflictWithoutResending() async throws { try await assertRevisionConflictIsReturned(.add) }
    func testBulkUpdateReturnsEveryRecognizedRevisionConflictWithoutResending() async throws { try await assertRevisionConflictIsReturned(.update) }
    func testBulkRemoveReturnsEveryRecognizedRevisionConflictWithoutResending() async throws { try await assertRevisionConflictIsReturned(.remove) }
    func testCustomerUpdateReturnsEveryRecognizedRevisionConflictWithoutResending() async throws { try await assertRevisionConflictIsReturned(.customer) }
    func testConfirmationReturnsEveryRecognizedRevisionConflictWithoutResending() async throws { try await assertRevisionConflictIsReturned(.confirm) }

    func testFailedConfirmationCannotPublishARevisionIntoTheSharedRegistry() async throws {
        let failure = revisionConflict()
        let transport = try self.transport(.confirm, [.failure(failure), .success(try saleData())])
        do { _ = try await invoke(.confirm, client: client(transport)); XCTFail("Conflicto reenviado") }
        catch { XCTAssertEqual(error as? APIError, failure) }
        let current = await BusinessRevisionRegistry.shared.latestRevisions(organizationId: organization,
            branchId: "branch", activityId: "activity", fallback: revisions)
        XCTAssertEqual(current, revisions); XCTAssertEqual(transport.writes.count, 1)
    }
    func testFailedConfirmationPreservesAnAlreadyObservedRevision() async throws {
        let observed = BusinessRevisions(catalogRevision: "catrev_observed", taxConfigurationRevision: "taxrev_observed")
        await BusinessRevisionRegistry.shared.observeRevisions(organizationId: organization,
            branchId: "branch", activityId: "activity", revisions: observed)
        let failure = revisionConflict(428)
        let transport = try self.transport(.confirm, [.failure(failure), .success(try saleData())])
        do { _ = try await invoke(.confirm, client: client(transport)); XCTFail("Conflicto reenviado") }
        catch { XCTAssertEqual(error as? APIError, failure) }
        XCTAssertEqual(transport.writes.count, 1)
        try assertRequest(XCTUnwrap(transport.writes.first), command: .confirm)
        let current = await BusinessRevisionRegistry.shared.latestRevisions(organizationId: organization,
            branchId: "branch", activityId: "activity", fallback: revisions)
        XCTAssertEqual(current, observed)
    }
    func testNestedAggressiveTransportsCannotResendRecognizedRevisionConflicts() async throws {
        let aggressive = RetryPolicy(maxAttempts: 3, baseDelayNanoseconds: 0, retryableStatusCodes: [409, 428])
        for command in [Command.add, .update, .remove, .customer, .confirm] {
            let failure = revisionConflict()
            let transport = try self.transport(command, [.failure(failure), .success(try response(command))])
            let inner = RetryingAPIClient(wrapping: transport, policy: aggressive)
            let outer = RetryingAPIClient(wrapping: inner, policy: aggressive)
            do { _ = try await invoke(command, client: outer); XCTFail("Conflicto reenviado") }
            catch { XCTAssertEqual(error as? APIError, failure) }
            XCTAssertEqual(transport.writes.count, 1)
        }
    }
    func testASecondWriteAfterConflictRequiresAnotherCallerInvocation() async throws {
        // A second explicit invocation remains possible; this test does not establish server replay safety.
        let failure = revisionConflict()
        let transport = try self.transport(.add, [.failure(failure), .success(try response(.add))])
        let shared = client(transport)
        do { _ = try await invoke(.add, client: shared); XCTFail("Conflicto reenviado") }
        catch { XCTAssertEqual(error as? APIError, failure) }
        XCTAssertEqual(transport.writes.count, 1)
        let value = try await invoke(.add, client: shared)
        XCTAssertEqual(value, "sale"); XCTAssertEqual(transport.writes.count, 2)
        try assertRequest(XCTUnwrap(transport.writes.first), command: .add)
        try assertRequest(XCTUnwrap(transport.writes.last), command: .add)
    }
    private func editData(quantity: Int = 1, allSteps: Bool = false) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: saleData()) as? [String: Any])
        var sale = try XCTUnwrap(object["sale"] as? [String: Any])
        var line = lineObject(); line["quantity"] = String(quantity)
        line["lineTotal"] = ["amount": String(quantity * 12), "currency": "USD"]
        var lines = [line]
        if allSteps {
            var other = lineObject(); other["id"] = "remove_line"; other["catalogItemId"] = "remove_item"; lines.append(other)
        }
        let total = String((quantity + (allSteps ? 1 : 0)) * 12)
        var totals = totalsObject()
        totals["subtotalWithoutTaxes"] = ["amount": total, "currency": "USD"]
        totals["grandTotal"] = ["amount": total, "currency": "USD"]
        sale["items"] = lines; sale["totals"] = totals; object["sale"] = sale
        return try JSONSerialization.data(withJSONObject: object)
    }
    private func editingCart(_ client: APIClient, allSteps: Bool = false) async throws -> SaleCartViewModel {
        let sale = try JSONDecoder.nexoDefault.decode(BusinessSaleDetailResponse.self, from: editData(allSteps: allSteps)).sale
        let model = SaleCartViewModel(organizationId: organization, branchId: "branch", activityId: "activity", revisions: revisions,
            effectivePermissions: ["business.full_access", "*"], catalogRepository: DailyCommandCatalog(),
            salesRepository: SalesAPIRepository(apiClient: client), editingSale: sale)
        model.activateSaleReads(isContextCurrent: { true }, isSurfaceActive: { true }); model.saleReadsAppeared(sceneIsActive: true)
        await model.loadEditingSaleDetailIfNeeded()
        model.updateQuantity(cartItemId: "line", quantity: "2")
        if allSteps {
            model.removeFromCart(cartItemId: "remove_line")
            model.addToCart(.init(id: "new_item", name: "Servicio nuevo", type: "service", status: "active", canSell: true,
                price: .init(amount: "12.00"), taxProfileCode: "iva_0", tracksInventory: false))
            model.clearCustomer()
        }
        XCTAssertTrue(model.canSaveRegisteredSaleChanges)
        return model
    }
    func testNativeMultiEditStopsAtFirstRevisionConflictWithoutStartingLaterSteps() async throws {
        let transport = DailyCommandTransport([.success(try editData(allSteps: true)), .failure(revisionConflict()), .success(try editData(allSteps: true))])
        let model = try await editingCart(client(transport), allSteps: true)
        await model.saveRegisteredSaleChanges()
        XCTAssertEqual(transport.writes.map(\.path), ["/api/v1/business/sales/sale/items/bulk-update"])
        XCTAssertTrue(model.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(model.isCreatingSale)
        XCTAssertFalse(model.canSaveRegisteredSaleChanges); XCTAssertFalse(model.canEditCart)
    }
    func testNativeRevisionConflictKeepsDraftLockedAndBlocksAnotherSave() async throws {
        let transport = DailyCommandTransport([.success(try editData()), .failure(revisionConflict(428)), .success(try editData())])
        let model = try await editingCart(client(transport)); let draft = model.cartItems
        await model.saveRegisteredSaleChanges(); await model.saveRegisteredSaleChanges()
        model.updateQuantity(cartItemId: "line", quantity: "3"); model.clearCart()
        XCTAssertEqual(model.cartItems, draft); XCTAssertEqual(transport.writes.count, 1)
        XCTAssertTrue(model.hasUnresolvedRegisteredSaleEdit); XCTAssertFalse(model.canEditCart)
    }
    func testNativeGetAfterRevisionConflictCannotConfirmTheEarlierWrite() async throws {
        let transport = DailyCommandTransport([.success(try editData()), .failure(revisionConflict()), .success(try editData(quantity: 2))])
        let model = try await editingCart(client(transport)); await model.saveRegisteredSaleChanges()
        XCTAssertTrue(model.canCheckRegisteredSaleEdit)
        await model.checkRegisteredSaleEdit(); XCTAssertFalse(model.canUseCheckedRegisteredSale)
        model.useCheckedRegisteredSale(); XCTAssertTrue(model.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(model.canEditCart); XCTAssertEqual(transport.requests.map(\.method), ["GET", "PUT", "GET"])
        XCTAssertEqual(transport.writes.count, 1)
    }
    func testLateRevisionConflictAfterRetirementCannotResendOrPublish() async throws {
        let held = SalesRevisionConflictHeld()
        let transport = SalesRevisionHeldTransport(read: try editData()) { try await held.value() }
        let model = try await editingCart(RetryingAPIClient(wrapping: transport, policy: policy))
        let task = Task { await model.saveRegisteredSaleChanges() }
        await fulfillment(of: [held.entered], timeout: 3)
        model.saleReadsDisappeared(); held.fail(revisionConflict()); await task.value
        XCTAssertEqual(transport.writeCount, 1); XCTAssertTrue(model.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(model.isCreatingSale); XCTAssertNil(model.createdSale); XCTAssertNil(model.registeredSaleEditMessage)
    }
    func testCancelledNativeEditCannotResendOnALateRevisionConflict() async throws {
        let held = SalesRevisionConflictHeld()
        let transport = SalesRevisionHeldTransport(read: try editData()) { try await held.value() }
        let model = try await editingCart(RetryingAPIClient(wrapping: transport, policy: policy))
        let task = Task { await model.saveRegisteredSaleChanges() }
        await fulfillment(of: [held.entered], timeout: 3)
        task.cancel(); held.fail(revisionConflict(428)); await task.value
        XCTAssertEqual(transport.writeCount, 1); XCTAssertTrue(model.hasUnresolvedRegisteredSaleEdit)
        XCTAssertFalse(model.isCreatingSale); XCTAssertFalse(model.canSaveRegisteredSaleChanges)
    }
    private var externalRevisions: BusinessRevisions {
        .init(catalogRevision: "catrev_external", taxConfigurationRevision: "taxrev_external")
    }
    private func observeExternalRevisions(organizationOnly: Bool = false) async {
        await BusinessRevisionRegistry.shared.observeRevisions(organizationId: organization,
            branchId: organizationOnly ? "" : "branch", activityId: organizationOnly ? "" : "activity",
            revisions: externalRevisions)
    }
    private func assertCallerSnapshot(_ command: Command, organizationOnly: Bool = false,
        file: StaticString = #filePath, line: UInt = #line) async throws {
        await observeExternalRevisions(organizationOnly: organizationOnly)
        let transport = try self.transport(command, [.success(try response(command))])
        _ = try await invoke(command, client: client(transport))
        XCTAssertEqual(transport.writes.count, 1, file: file, line: line)
        try assertRequest(XCTUnwrap(transport.writes.first), command: command, file: file, line: line)
    }
    func testPreviewUsesCallerRevisionsWhenSharedRegistryHasNewerValues() async throws {
        await observeExternalRevisions()
        let transport = DailyCommandTransport([.success(try previewData())])
        _ = try await SalesAPIRepository(apiClient: client(transport)).preview(organizationId: organization,
            revisions: revisions, request: previewBody())
        let sent = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(sent.headers[BusinessHeaders.catalogRevision], revisions.catalogRevision)
        XCTAssertEqual(sent.headers[BusinessHeaders.taxConfigurationRevision], revisions.taxConfigurationRevision)
        XCTAssertEqual(try object(sent.body), try object(JSONEncoder.nexoDefault.encode(previewBody())))
    }
    func testQuickSaleUsesCallerRevisionsWhenSharedRegistryHasNewerValues() async throws {
        try await assertCallerSnapshot(.quick)
    }
    func testBulkAddUsesCallerRevisionsWithOrganizationOnlyRegistryEntry() async throws {
        try await assertCallerSnapshot(.add, organizationOnly: true)
    }
    func testBulkUpdateUsesCallerRevisionsWithOrganizationOnlyRegistryEntry() async throws {
        try await assertCallerSnapshot(.update, organizationOnly: true)
    }
    func testBulkRemoveUsesCallerRevisionsWithOrganizationOnlyRegistryEntry() async throws {
        try await assertCallerSnapshot(.remove, organizationOnly: true)
    }
    func testConfirmationKeepsCallerRevisionsAcrossItsContextGet() async throws {
        let transport = try self.transport(.confirm, [.success(try saleData())])
        let org = organization, observed = externalRevisions
        let hooked = SalesSnapshotInterceptingTransport(transport) { method, _ in
            if method == "GET" {
                await BusinessRevisionRegistry.shared.observeRevisions(organizationId: org,
                    branchId: "branch", activityId: "activity", revisions: observed)
            }
        }
        _ = try await invoke(.confirm, client: RetryingAPIClient(wrapping: hooked, policy: policy))
        XCTAssertEqual(transport.requests.map(\.method), ["GET", "POST"])
        try assertRequest(XCTUnwrap(transport.writes.first), command: .confirm)
        let current = await BusinessRevisionRegistry.shared.latestRevisions(organizationId: org,
            branchId: "branch", activityId: "activity", fallback: revisions)
        XCTAssertEqual(current, observed)
    }
    func testSharedRegistryUpdateBetweenCallerInvocationsCannotChangeRevisionFields() async throws {
        // Explicit invocations remain caller-controlled; no server replay guarantee is inferred.
        for command in [Command.quick, .add, .update, .remove, .customer, .confirm, .cancel] {
            let secondRead: [Result<Data, Error>] = command == .confirm ? [.success(try saleData())] : []
            let transport = try self.transport(command, [.failure(offline)] + secondRead + [.success(try response(command))])
            let shared = client(transport)
            do { _ = try await invoke(command, client: shared); XCTFail("Resultado no confirmado") }
            catch { XCTAssertEqual(error as? APIError, offline) }
            await observeExternalRevisions(); await observeExternalRevisions(organizationOnly: true)
            _ = try await invoke(command, client: shared)
            XCTAssertEqual(transport.writes.count, 2)
            let first = try XCTUnwrap(transport.writes.first), last = try XCTUnwrap(transport.writes.last)
            try assertRequest(first, command: command); try assertRequest(last, command: command)
            XCTAssertEqual(first.headers, last.headers); XCTAssertEqual(try object(first.body), try object(last.body))
        }
    }
    func testPreviewPreservesItsOriginalBodyAndRetryPolicyAfterRegistryChanges() async throws {
        await observeExternalRevisions()
        let transport = DailyCommandTransport([.failure(offline), .success(try previewData())])
        _ = try await SalesAPIRepository(apiClient: client(transport)).preview(organizationId: organization,
            revisions: revisions, request: previewBody())
        XCTAssertEqual(transport.requests.count, 2)
        for sent in transport.requests {
            XCTAssertTrue(sent.allowsAutomaticRetry); XCTAssertTrue(sent.requiresAuth)
            XCTAssertEqual(sent.path, "/api/v1/business/sales/preview"); XCTAssertEqual(sent.method, "POST")
            XCTAssertEqual(sent.headers[BusinessHeaders.catalogRevision], revisions.catalogRevision)
            XCTAssertEqual(sent.headers[BusinessHeaders.taxConfigurationRevision], revisions.taxConfigurationRevision)
            XCTAssertEqual(try object(sent.body), try object(JSONEncoder.nexoDefault.encode(previewBody())))
        }
    }
    private func assertLocalMismatch(_ command: Command?, nested: Bool = false,
        file: StaticString = #filePath, line: UInt = #line) async throws {
        let mismatches = [BusinessRevisions(catalogRevision: "catrev_other", taxConfigurationRevision: revisions.taxConfigurationRevision),
            BusinessRevisions(catalogRevision: revisions.catalogRevision, taxConfigurationRevision: "taxrev_other"),
            BusinessRevisions(catalogRevision: " "+revisions.catalogRevision, taxConfigurationRevision: revisions.taxConfigurationRevision)]
        for mismatch in mismatches {
            let transport = DailyCommandTransport([.success(try saleData())])
            let inner = client(transport)
            let shared: APIClient = nested ? RetryingAPIClient(wrapping: inner, policy: policy) : inner
            let repository = SalesAPIRepository(apiClient: shared)
            do {
                switch command {
                case .none:
                    _ = try await repository.preview(organizationId: organization, revisions: revisions, request: previewBody(mismatch))
                case .some(.quick):
                    _ = try await repository.quickSale(organizationId: organization, revisions: revisions, idempotencyKey: identity, request: quickBody(mismatch))
                case .some(.add):
                    _ = try await repository.bulkAddItems(organizationId: organization, saleId: "sale", revisions: revisions, idempotencyKey: identity, request: addBody(mismatch))
                case .some(.update):
                    _ = try await repository.bulkUpdateItems(organizationId: organization, saleId: "sale", revisions: revisions, idempotencyKey: identity, request: updateBody(mismatch))
                case .some(.remove):
                    _ = try await repository.bulkRemoveItems(organizationId: organization, saleId: "sale", revisions: revisions, idempotencyKey: identity, request: removeBody(mismatch))
                default: XCTFail("Comando de fixture no compatible", file: file, line: line); return
                }
                XCTFail("Se envió un cuerpo incompatible", file: file, line: line)
            } catch {
                XCTAssertEqual(error as? APIError, .encodingFailed("Las revisiones de la solicitud no coinciden con su contexto."), file: file, line: line)
            }
            XCTAssertTrue(transport.requests.isEmpty, file: file, line: line)
        }
    }
    func testPreviewRejectsBodyAndHeaderRevisionMismatchBeforeTransport() async throws { try await assertLocalMismatch(nil) }
    func testQuickSaleRejectsBodyAndHeaderRevisionMismatchBeforeTransport() async throws { try await assertLocalMismatch(.quick) }
    func testBulkAddRejectsBodyAndHeaderRevisionMismatchBeforeTransport() async throws { try await assertLocalMismatch(.add) }
    func testBulkUpdateRejectsBodyAndHeaderRevisionMismatchBeforeTransport() async throws { try await assertLocalMismatch(.update) }
    func testBulkRemoveRejectsBodyAndHeaderRevisionMismatchBeforeTransport() async throws { try await assertLocalMismatch(.remove) }
    func testNestedTransportCannotRetryALocalRevisionMismatch() async throws {
        for command in [Command.quick, .add, .update, .remove] { try await assertLocalMismatch(command, nested: true) }
        try await assertLocalMismatch(nil, nested: true)
    }
    func testNativeQuickSaleKeepsFrozenWireRevisionsAfterSharedRegistryChanges() async throws {
        let transport = DailyCommandTransport([.success(try previewData()), .failure(offline), .success(try previewData()), .success(try saleData())])
        let model = cart(transport); await model.createQuickSale()
        XCTAssertTrue(model.hasUnresolvedQuickSale)
        await observeExternalRevisions(); await model.retryQuickSaleRegistration()
        XCTAssertEqual(transport.writes.count, 2); XCTAssertFalse(model.hasUnresolvedQuickSale)
        XCTAssertEqual(model.createdSale?.id, "sale")
        for sent in transport.requests {
            XCTAssertEqual(sent.headers[BusinessHeaders.catalogRevision], revisions.catalogRevision)
            XCTAssertEqual(sent.headers[BusinessHeaders.taxConfigurationRevision], revisions.taxConfigurationRevision)
        }
        let first = try XCTUnwrap(transport.writes.first), last = try XCTUnwrap(transport.writes.last)
        XCTAssertEqual(first.headers, last.headers); XCTAssertEqual(try object(first.body), try object(last.body))
    }
    func testNativePreviewAndWriteUseTheSameSnapshotDespiteAnExternalRegistryUpdate() async throws {
        await observeExternalRevisions()
        let transport = DailyCommandTransport([.success(try previewData()), .success(try saleData())])
        let model = cart(transport); await model.createQuickSale()
        XCTAssertEqual(model.createdSale?.id, "sale"); XCTAssertEqual(transport.requests.count, 2)
        for sent in transport.requests {
            let body = try object(sent.body)
            XCTAssertEqual(body["catalogRevision"] as? String, revisions.catalogRevision)
            XCTAssertEqual(body["taxConfigurationRevision"] as? String, revisions.taxConfigurationRevision)
            XCTAssertEqual(sent.headers[BusinessHeaders.catalogRevision], revisions.catalogRevision)
            XCTAssertEqual(sent.headers[BusinessHeaders.taxConfigurationRevision], revisions.taxConfigurationRevision)
        }
    }
    func testNativeMultiEditKeepsOneRevisionSnapshotAcrossFourCommands() async throws {
        var receipts: [Result<Data, Error>] = [.success(try editData(allSteps: true))]
        for step in 1...4 {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: editData(quantity: 2, allSteps: true)) as? [String: Any])
            var sale = try XCTUnwrap(object["sale"] as? [String: Any])
            var lines = try XCTUnwrap(sale["items"] as? [[String: Any]])
            if step >= 2 {
                var added = lineObject(); added["id"] = "new_line"; added["catalogItemId"] = "new_item"; lines.append(added)
            }
            if step >= 3 { lines.removeAll { $0["id"] as? String == "remove_line" } }
            if step == 4 { sale.removeValue(forKey: "customerId") }
            let total = String((step == 2 ? 4 : 3) * 12)
            var totals = totalsObject()
            totals["subtotalWithoutTaxes"] = ["amount": total, "currency": "USD"]
            totals["grandTotal"] = ["amount": total, "currency": "USD"]
            sale["items"] = lines; sale["totals"] = totals; object["sale"] = sale
            receipts.append(.success(try JSONSerialization.data(withJSONObject: object)))
        }
        let transport = DailyCommandTransport(receipts)
        let org = organization, observed = externalRevisions
        let hooked = SalesSnapshotInterceptingTransport(transport) { method, _ in
            if method != "GET" {
                await BusinessRevisionRegistry.shared.observeRevisions(organizationId: org, branchId: "", activityId: "", revisions: observed)
            }
        }
        let model = try await editingCart(RetryingAPIClient(wrapping: hooked, policy: policy), allSteps: true)
        await model.saveRegisteredSaleChanges()
        XCTAssertEqual(transport.writes.map(\.path), ["/api/v1/business/sales/sale/items/bulk-update",
            "/api/v1/business/sales/sale/items/bulk-add", "/api/v1/business/sales/sale/items/bulk-remove", "/api/v1/business/sales/sale/customer"])
        for sent in transport.writes {
            XCTAssertEqual(sent.headers[BusinessHeaders.catalogRevision], revisions.catalogRevision)
            XCTAssertEqual(sent.headers[BusinessHeaders.taxConfigurationRevision], revisions.taxConfigurationRevision)
            XCTAssertFalse(sent.allowsAutomaticRetry)
            if !sent.path.hasSuffix("/customer") {
                let body = try object(sent.body)
                XCTAssertEqual(body["catalogRevision"] as? String, revisions.catalogRevision)
                XCTAssertEqual(body["taxConfigurationRevision"] as? String, revisions.taxConfigurationRevision)
            }
        }
    }
    func testPreviewOmittedRevisionsAreFilledFromCallerContext() async throws {
        await observeExternalRevisions()
        let optionalPairs: [(String?, String?)] = [(nil,nil), (revisions.catalogRevision,nil), (nil,revisions.taxConfigurationRevision)]
        for values in optionalPairs {
            let transport = DailyCommandTransport([.success(try previewData())])
            let request = SalesPreviewRequest(branchId: "branch", activityId: "activity", customerId: "customer", customerSnapshot: customer,
                catalogRevision: values.0, taxConfigurationRevision: values.1, items: [item])
            _ = try await SalesAPIRepository(apiClient: client(transport)).preview(organizationId: organization, revisions: revisions, request: request)
            XCTAssertEqual(try object(XCTUnwrap(transport.requests.first).body), try object(JSONEncoder.nexoDefault.encode(previewBody())))
        }
    }
    func testBulkCommandsOmittedRevisionsAreFilledFromCallerContext() async throws {
        await observeExternalRevisions(organizationOnly: true)
        for command in [Command.add, .update, .remove] {
            let optionalPairs: [(String?, String?)] = [(nil,nil), (revisions.catalogRevision,nil), (nil,revisions.taxConfigurationRevision)]
            for values in optionalPairs {
                let transport = try self.transport(command, [.success(try response(command))])
                let repository = SalesAPIRepository(apiClient: client(transport))
                switch command {
                case .add:
                    _ = try await repository.bulkAddItems(organizationId: organization, saleId: "sale", revisions: revisions, idempotencyKey: identity,
                        request: .init(requestId: "request-add", catalogRevision: values.0, taxConfigurationRevision: values.1, items: [item]))
                case .update:
                    _ = try await repository.bulkUpdateItems(organizationId: organization, saleId: "sale", revisions: revisions, idempotencyKey: identity,
                        request: .init(requestId: "request-update", reason: "Corregir", catalogRevision: values.0, taxConfigurationRevision: values.1,
                            items: [.init(saleItemId: "line", replacement: item)]))
                case .remove:
                    _ = try await repository.bulkRemoveItems(organizationId: organization, saleId: "sale", revisions: revisions, idempotencyKey: identity,
                        request: .init(requestId: "request-remove", reason: "Retirar", catalogRevision: values.0, taxConfigurationRevision: values.1, saleItemIds: ["line"]))
                default: XCTFail("Comando de fixture no compatible")
                }
                try assertRequest(XCTUnwrap(transport.writes.first), command: command)
            }
        }
    }
    private var confirmationScopeFailure: APIError {
        .decodingFailed("No se pudo verificar el contexto de la venta para confirmarla.")
    }
    private func assertPrefetchFailure(_ failure: APIError, attempts: Int = 1,
        file: StaticString = #filePath, line: UInt = #line) async throws {
        let outcomes: [Result<Data, Error>] = Array(repeating: .failure(failure), count: attempts) + [.success(try saleData())]
        let transport = DailyCommandTransport(outcomes)
        do { _ = try await invoke(.confirm, client: client(transport)); XCTFail("Confirmación enviada sin contexto", file: file, line: line) }
        catch { XCTAssertEqual(error as? APIError, failure, file: file, line: line) }
        XCTAssertEqual(transport.requests.count, attempts, file: file, line: line)
        XCTAssertTrue(transport.requests.allSatisfy { $0.method == "GET" }, file: file, line: line)
        XCTAssertTrue(transport.writes.isEmpty, file: file, line: line)
    }
    func testConfirmationStopsOnPrefetchAccessDenials() async throws {
        for failure in [APIError.missingAccessToken,
            .server(statusCode: 401, code: "AUTH_REQUIRED", message: "No autorizado", requestId: "read-denied"),
            .server(statusCode: 403, code: "ACCESS_DENIED", message: "Restringido", requestId: "read-denied")] {
            try await assertPrefetchFailure(failure)
        }
    }
    func testConfirmationStopsAfterPrefetchTransportRetryExhaustion() async throws {
        try await assertPrefetchFailure(offline, attempts: 3)
    }
    func testConfirmationStopsAfterRetryablePrefetchHttpExhaustion() async throws {
        for status in [408, 429, 500, 502, 503, 504] {
            try await assertPrefetchFailure(.server(statusCode: status, code: "TEMPORARY_FAILURE", message: "Interrumpido", requestId: "read-failed"), attempts: 3)
        }
    }
    func testConfirmationPropagatesNonRetryablePrefetchErrors() async throws {
        let failures: [APIError] = [.emptyResponse, .decodingFailed("Respuesta no legible"), .invalidURL,
            .server(statusCode: 404, code: "SALE_NOT_FOUND", message: "No encontrada", requestId: "read-failed"),
            .server(statusCode: 409, code: "CONFLICT", message: "Conflicto", requestId: "read-failed"),
            .server(statusCode: 428, code: "REVISION_REQUIRED", message: "Revisión requerida", requestId: "read-failed")]
        for failure in failures { try await assertPrefetchFailure(failure) }
    }
    func testConfirmationRejectsMalformedPrefetchDataWithoutPosting() async throws {
        for data in [Data(), Data("not-json".utf8), Data("{}".utf8), Data("{\"sale\":{}}".utf8)] {
            let transport = DailyCommandTransport([.success(data), .success(try saleData())])
            do { _ = try await invoke(.confirm, client: client(transport)); XCTFail("Confirmación enviada sin contexto") }
            catch { XCTAssertTrue(error is DecodingError || error as? APIError == confirmationScopeFailure) }
            XCTAssertEqual(transport.requests.count, 1); XCTAssertTrue(transport.writes.isEmpty)
        }
    }
    private func confirmationReadData(changes: [String: Any] = [:], removing: [String] = []) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: saleData()) as? [String: Any])
        var sale = try XCTUnwrap(object["sale"] as? [String: Any])
        for key in removing { sale.removeValue(forKey: key) }
        for (key, value) in changes { sale[key] = value }
        object["sale"] = sale
        return try JSONSerialization.data(withJSONObject: object)
    }
    private func assertInvalidConfirmationRead(_ data: Data, file: StaticString = #filePath, line: UInt = #line) async throws {
        let transport = DailyCommandTransport([.success(data), .success(try saleData())])
        do { _ = try await invoke(.confirm, client: client(transport)); XCTFail("Confirmación enviada fuera de contexto", file: file, line: line) }
        catch { XCTAssertEqual(error as? APIError, confirmationScopeFailure, file: file, line: line) }
        XCTAssertEqual(transport.requests.count, 1, file: file, line: line); XCTAssertTrue(transport.writes.isEmpty, file: file, line: line)
    }
    func testConfirmationRejectsForeignSaleIdentity() async throws {
        for id in ["another-sale", "", " sale", "sale\n"] { try await assertInvalidConfirmationRead(confirmationReadData(changes: ["id": id])) }
    }
    func testConfirmationRejectsForeignOrganization() async throws {
        for org in ["another-organization", "", " "+organization] { try await assertInvalidConfirmationRead(confirmationReadData(changes: ["organizationId": org])) }
    }
    func testConfirmationRejectsMissingOrInvalidBranch() async throws {
        try await assertInvalidConfirmationRead(confirmationReadData(removing: ["branchId"]))
        for branch in ["", " ", " branch", "branch ", "br\nanch", "br\tanch"] {
            try await assertInvalidConfirmationRead(confirmationReadData(changes: ["branchId": branch]))
        }
    }
    func testConfirmationRejectsInvalidPresentActivity() async throws {
        for activity in ["", " ", " activity", "activity ", "act\nivity", "act\tivity"] {
            try await assertInvalidConfirmationRead(confirmationReadData(changes: ["activityId": activity]))
        }
    }
    func testConfirmationRetainsOptionalOrganizationAndActivityReadContract() async throws {
        // Existing decoded projection contract: organization/activity can be omitted; this is not raw-wire completeness proof.
        for removed in [["organizationId"], ["activityId"], ["organizationId", "activityId"]] {
            let transport = DailyCommandTransport([.success(try confirmationReadData(removing: removed)), .success(try saleData())])
            _ = try await invoke(.confirm, client: client(transport))
            XCTAssertEqual(transport.requests.map(\.method), ["GET", "POST"])
            let sent = try XCTUnwrap(transport.writes.first)
            XCTAssertEqual(sent.headers[BusinessHeaders.organizationId], organization)
            XCTAssertEqual(sent.headers[BusinessHeaders.branchId], "branch")
            XCTAssertEqual(sent.headers[BusinessHeaders.activityId], removed.contains("activityId") ? nil : "activity")
            XCTAssertEqual(sent.headers[BusinessHeaders.catalogRevision], revisions.catalogRevision)
            XCTAssertEqual(sent.headers[BusinessHeaders.taxConfigurationRevision], revisions.taxConfigurationRevision)
            XCTAssertEqual(sent.headers[BusinessHeaders.idempotencyKey], identity.rawValue)
            XCTAssertEqual(try object(sent.body), try object(encodedBody(.confirm)))
            XCTAssertFalse(sent.allowsAutomaticRetry)
        }
    }
    func testConfirmationRejectsInvalidRequestedIdentifiersBeforeReading() async throws {
        for (org, sale) in [("", "sale"), (" ", "sale"), (organization, ""), (organization, " sale"),
            ("org\nvalue", "sale"), (organization, "sa\tle")] {
            let transport = DailyCommandTransport([.success(try saleData())])
            do {
                _ = try await SalesAPIRepository(apiClient: client(transport)).confirm(organizationId: org, saleId: sale,
                    revisions: revisions, idempotencyKey: identity, request: .init(notes: "Confirmar"))
                XCTFail("Se leyó un identificador inválido")
            } catch { XCTAssertEqual(error as? APIError, .encodingFailed("No se pudo preparar la confirmación de la venta.")) }
            XCTAssertTrue(transport.requests.isEmpty)
        }
    }
    func testCancelledConfirmationCannotStartItsPrefetch() async throws {
        let transport = DailyCommandTransport([.success(try saleData()), .success(try saleData())])
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try await invoke(.confirm, client: client(transport)); XCTFail("Confirmación iniciada tras cancelar") }
            catch { XCTAssertTrue(error is CancellationError) }
        }
        await task.value; XCTAssertTrue(transport.requests.isEmpty)
    }
    func testCancellationDuringPrefetchCannotDispatchConfirmation() async throws {
        let held = SalesConfirmationHeldRead()
        let transport = SalesConfirmationPrefetchTransport(writeResponse: try saleData()) { try await held.value() }
        let task = Task {
            do { _ = try await invoke(.confirm, client: RetryingAPIClient(wrapping: transport, policy: policy)); XCTFail("Confirmación enviada tras cancelar") }
            catch { XCTAssertTrue(error is CancellationError) }
        }
        await fulfillment(of: [held.entered], timeout: 3)
        task.cancel(); held.resolve(.success(try saleData())); await task.value
        XCTAssertEqual(transport.readCount, 1); XCTAssertEqual(transport.writeCount, 0)
    }
    func testCancelledPrefetchFailureCannotDispatchConfirmation() async throws {
        let held = SalesConfirmationHeldRead()
        let failure = APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Restringido", requestId: "late-read")
        let transport = SalesConfirmationPrefetchTransport(writeResponse: try saleData()) { try await held.value() }
        let task = Task {
            do { _ = try await invoke(.confirm, client: RetryingAPIClient(wrapping: transport, policy: policy)); XCTFail("Confirmación enviada tras fallo") }
            catch { XCTAssertEqual(error as? APIError, failure) }
        }
        await fulfillment(of: [held.entered], timeout: 3)
        task.cancel(); held.resolve(.failure(failure)); await task.value
        XCTAssertEqual(transport.readCount, 1); XCTAssertEqual(transport.writeCount, 0)
    }
    private func confirmationDetail(_ apiClient: APIClient, onDenied: @escaping (APIError) -> Void = { _ in }) async -> SaleDetailViewModel {
        let model = SaleDetailViewModel(organizationId: organization, saleId: "sale", revisions: revisions,
            effectivePermissions: ["*"], salesRepository: SalesAPIRepository(apiClient: apiClient),
            readBranchId: "branch", onAccessDenied: onDenied).makeNativeReadModel()
        await model.load(); XCTAssertTrue(model.canConfirm)
        return model
    }
    func testNativePrefetchDenialRetiresReadAndNotifiesParent() async throws {
        let denied = APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Restringido", requestId: "prefetch-denied")
        let transport = DailyCommandTransport([.success(try confirmationReadData(changes: ["status": "draft"])), .failure(denied), .success(try saleData())])
        var failures: [APIError] = []
        let model = await confirmationDetail(client(transport), onDenied: { failures.append($0) })
        let result = await model.confirm()
        XCTAssertNil(result); XCTAssertNil(model.sale); XCTAssertTrue(model.isAccessDenied)
        XCTAssertFalse(model.isConfirming); XCTAssertEqual(failures, [denied])
        XCTAssertEqual(transport.requests.count, 2); XCTAssertTrue(transport.writes.isEmpty)
    }
    func testNativePrefetchScopeMismatchRetiresReadWithoutPosting() async throws {
        let transport = DailyCommandTransport([.success(try confirmationReadData(changes: ["status": "draft"])),
            .success(try confirmationReadData(changes: ["organizationId": "foreign"])), .success(try saleData())])
        let model = await confirmationDetail(client(transport)); let result = await model.confirm()
        XCTAssertNil(result); XCTAssertNil(model.sale); XCTAssertFalse(model.hasAuthorizedRead)
        XCTAssertFalse(model.isConfirming); XCTAssertEqual(transport.requests.count, 2); XCTAssertTrue(transport.writes.isEmpty)
    }
    func testNativeCancellationDuringPrefetchCannotDispatchOrPublish() async throws {
        let held = SalesConfirmationHeldRead(initial: try confirmationReadData(changes: ["status": "draft"]))
        let transport = SalesConfirmationPrefetchTransport(writeResponse: try saleData()) { try await held.value() }
        let model = await confirmationDetail(RetryingAPIClient(wrapping: transport, policy: policy))
        let task = Task { await model.confirm() }
        await fulfillment(of: [held.entered], timeout: 3)
        task.cancel(); held.resolve(.success(try saleData())); let result = await task.value
        XCTAssertNil(result); XCTAssertNil(model.sale); XCTAssertFalse(model.isConfirming)
        XCTAssertEqual(transport.readCount, 2); XCTAssertEqual(transport.writeCount, 0)
    }
    func testLatePrefetchDenialAfterSuspensionCannotPostOrNotifyParent() async throws {
        let held = SalesConfirmationHeldRead(initial: try confirmationReadData(changes: ["status": "draft"]))
        let transport = SalesConfirmationPrefetchTransport(writeResponse: try saleData()) { try await held.value() }
        var failures: [APIError] = []
        let model = await confirmationDetail(RetryingAPIClient(wrapping: transport, policy: policy), onDenied: { failures.append($0) })
        let task = Task { await model.confirm() }
        await fulfillment(of: [held.entered], timeout: 3)
        model.suspend(); held.resolve(.failure(APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Restringido", requestId: "late-denied")))
        let result = await task.value
        XCTAssertNil(result); XCTAssertNil(model.sale); XCTAssertFalse(model.isConfirming); XCTAssertTrue(failures.isEmpty)
        XCTAssertEqual(transport.readCount, 2); XCTAssertEqual(transport.writeCount, 0)
    }
    private func ownedCommandScenario(_ hold: SalesOwnedCommandScenario.Hold, cancel: Bool = false) throws -> SalesOwnedCommandScenario {
        .init(draft: try confirmationReadData(changes: ["status": "draft"]),
            receipt: try confirmationReadData(changes: ["status": cancel ? "canceled" : "confirmed"]), hold: hold)
    }
    private func ownedCommandTransport(_ scenario: SalesOwnedCommandScenario) -> SalesOwnedCommandTransport {
        .init(onRead: { try await scenario.read() }, onWrite: { try await scenario.write() })
    }
    private func ownedCommandDetail(_ transport: SalesOwnedCommandTransport,
        onDenied: @escaping (APIError) -> Void = { _ in }) async -> SaleDetailViewModel {
        await confirmationDetail(RetryingAPIClient(wrapping: transport, policy: policy), onDenied: onDenied)
    }
    func testNativeSuspensionCancelsOwnedConfirmationBeforePost() async throws {
        let scenario = try ownedCommandScenario(.contextRead), transport = ownedCommandTransport(scenario)
        let model = await ownedCommandDetail(transport), task = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        model.suspend(); scenario.held.resolve(.success(scenario.draft)); let result = await task.value
        XCTAssertNil(result); XCTAssertNil(model.sale); XCTAssertFalse(model.isConfirming)
        XCTAssertTrue(scenario.held.completedWhileCancelled); XCTAssertTrue(transport.writes.isEmpty)
        XCTAssertEqual(transport.requests.count, 2)
    }
    func testNativeInvalidationCancelsOwnedConfirmationBeforePost() async throws {
        let scenario = try ownedCommandScenario(.contextRead), transport = ownedCommandTransport(scenario)
        let model = await ownedCommandDetail(transport), task = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        model.invalidateContext(); scenario.held.resolve(.success(scenario.draft)); let result = await task.value
        await model.resume()
        XCTAssertNil(result); XCTAssertNil(model.sale); XCTAssertFalse(model.contextIsCurrent)
        XCTAssertTrue(scenario.held.completedWhileCancelled); XCTAssertTrue(transport.writes.isEmpty)
        XCTAssertEqual(transport.requests.count, 2)
    }
    func testNativeRefreshCancelsOldConfirmationAndPreservesFreshRead() async throws {
        let scenario = try ownedCommandScenario(.contextRead), transport = ownedCommandTransport(scenario)
        let model = await ownedCommandDetail(transport), task = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        await model.refresh(); let fresh = try XCTUnwrap(model.sale)
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertFalse(model.canConfirm); XCTAssertFalse(model.canCancel)
        scenario.held.resolve(.success(scenario.draft)); let result = await task.value
        XCTAssertNil(result); XCTAssertEqual(model.sale, fresh); XCTAssertTrue(model.canConfirm)
        XCTAssertTrue(scenario.held.completedWhileCancelled); XCTAssertTrue(transport.writes.isEmpty)
        XCTAssertEqual(transport.requests.count, 3)
    }
    func testResumedDetailBlocksBothCommandsUntilRetiredPrefetchCompletes() async throws {
        let scenario = try ownedCommandScenario(.contextRead), transport = ownedCommandTransport(scenario)
        let model = await ownedCommandDetail(transport), task = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        model.suspend(); await model.resume(); let fresh = try XCTUnwrap(model.sale)
        let blocked = await model.confirm(); await model.cancel()
        XCTAssertNil(blocked); XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertFalse(model.canConfirm); XCTAssertFalse(model.canCancel); XCTAssertFalse(model.isCurrentSale(fresh))
        XCTAssertEqual(transport.requests.count, 3); XCTAssertTrue(transport.writes.isEmpty)
        scenario.held.resolve(.success(scenario.draft)); let result = await task.value
        XCTAssertNil(result); XCTAssertEqual(model.sale, fresh); XCTAssertTrue(model.canConfirm)
        XCTAssertTrue(scenario.held.completedWhileCancelled); XCTAssertTrue(transport.writes.isEmpty)
    }
    func testCancelledCallerKeepsNativeLockUntilPrefetchPhysicallyReturns() async throws {
        let scenario = try ownedCommandScenario(.contextRead), transport = ownedCommandTransport(scenario)
        let model = await ownedCommandDetail(transport), task = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        task.cancel(); await model.refresh(); let fresh = try XCTUnwrap(model.sale)
        let blocked = await model.confirm(); await model.cancel()
        XCTAssertNil(blocked); XCTAssertFalse(model.canConfirm); XCTAssertFalse(model.canCancel)
        XCTAssertEqual(transport.requests.count, 3); XCTAssertTrue(transport.writes.isEmpty)
        scenario.held.resolve(.success(scenario.draft)); let result = await task.value
        XCTAssertNil(result); XCTAssertEqual(model.sale, fresh); XCTAssertTrue(model.canConfirm)
        XCTAssertTrue(scenario.held.completedWhileCancelled); XCTAssertTrue(transport.writes.isEmpty)
    }
    func testRetiredPrefetchDenialCannotRevokeResumedDetail() async throws {
        let scenario = try ownedCommandScenario(.contextRead), transport = ownedCommandTransport(scenario)
        var denials: [APIError] = []
        let model = await ownedCommandDetail(transport, onDenied: { denials.append($0) })
        let task = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        model.suspend(); await model.resume(); let fresh = try XCTUnwrap(model.sale)
        scenario.held.resolve(.failure(APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Restringido", requestId: "retired-read")))
        let result = await task.value
        XCTAssertNil(result); XCTAssertEqual(model.sale, fresh); XCTAssertFalse(model.isAccessDenied)
        XCTAssertTrue(denials.isEmpty); XCTAssertTrue(model.canConfirm)
        XCTAssertTrue(scenario.held.completedWhileCancelled); XCTAssertTrue(transport.writes.isEmpty)
    }
    private func assertRetiredNativeWriteRemainsExclusive(cancel: Bool, failure: APIError? = nil) async throws {
        let scenario = try ownedCommandScenario(.commandWrite, cancel: cancel), transport = ownedCommandTransport(scenario)
        var denials: [APIError] = []
        let model = await ownedCommandDetail(transport, onDenied: { denials.append($0) })
        let task = Task { () -> BusinessSale? in
            if cancel { await model.cancel(); return nil }
            return await model.confirm()
        }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        XCTAssertEqual(transport.writes.count, 1)
        model.suspend(); await model.resume(); let fresh = try XCTUnwrap(model.sale)
        let count = transport.requests.count
        let blocked = await model.confirm(); await model.cancel()
        XCTAssertNil(blocked); XCTAssertFalse(model.canConfirm); XCTAssertFalse(model.canCancel)
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(transport.requests.count, count)
        XCTAssertEqual(transport.writes.count, 1)
        if let failure { scenario.held.resolve(.failure(failure)) }
        else { scenario.held.resolve(.success(scenario.receipt)) }
        let result = await task.value
        XCTAssertNil(result); XCTAssertEqual(model.sale, fresh); XCTAssertTrue(denials.isEmpty)
        XCTAssertFalse(model.isConfirming); XCTAssertFalse(model.isCanceling)
        XCTAssertTrue(scenario.held.completedWhileCancelled); XCTAssertEqual(transport.writes.count, 1)
    }
    func testSuspendedConfirmationRetainsPhysicalLockAfterPostStarted() async throws {
        try await assertRetiredNativeWriteRemainsExclusive(cancel: false)
    }
    func testSuspendedCancellationRetainsPhysicalLockAfterPostStarted() async throws {
        try await assertRetiredNativeWriteRemainsExclusive(cancel: true)
    }
    func testLateNativeWriteDenialCannotRevokeReplacementReadOrReplay() async throws {
        let denied = APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Restringido", requestId: "retired-write")
        for cancel in [false, true] { try await assertRetiredNativeWriteRemainsExclusive(cancel: cancel, failure: denied) }
    }
    func testCurrentNativeConfirmationPreservesSuccessfulWireAndPublication() async throws {
        let scenario = try ownedCommandScenario(.none), transport = ownedCommandTransport(scenario)
        let model = await ownedCommandDetail(transport); let result = await model.confirm()
        XCTAssertEqual(result?.status, "confirmed"); XCTAssertEqual(model.sale, result)
        XCTAssertEqual(transport.requests.map(\.method), ["GET", "GET", "POST"])
        let sent = try XCTUnwrap(transport.writes.first)
        XCTAssertEqual(sent.path, Command.confirm.path); XCTAssertEqual(sent.headers[BusinessHeaders.organizationId], organization)
        XCTAssertEqual(sent.headers[BusinessHeaders.catalogRevision], revisions.catalogRevision)
        XCTAssertEqual(sent.headers[BusinessHeaders.taxConfigurationRevision], revisions.taxConfigurationRevision)
        XCTAssertFalse(try XCTUnwrap(sent.headers[BusinessHeaders.idempotencyKey]).isEmpty)
        XCTAssertEqual(try object(sent.body), try object(JSONEncoder.nexoDefault.encode(ConfirmSaleRequest())))
        XCTAssertFalse(sent.allowsAutomaticRetry); XCTAssertTrue(sent.requiresAuth); XCTAssertFalse(model.isConfirming)
    }
    func testCurrentNativeCancellationPreservesReasonAndPublication() async throws {
        let scenario = try ownedCommandScenario(.none, cancel: true), transport = ownedCommandTransport(scenario)
        let model = await ownedCommandDetail(transport); model.cancelReason = "  Motivo operativo  "
        await model.cancel()
        XCTAssertEqual(model.sale?.status, "canceled"); XCTAssertEqual(transport.requests.map(\.method), ["GET", "POST"])
        let sent = try XCTUnwrap(transport.writes.first)
        XCTAssertEqual(sent.path, Command.cancel.path)
        XCTAssertEqual(try object(sent.body), try object(JSONEncoder.nexoDefault.encode(CancelSaleRequest(reason: "Motivo operativo"))))
        XCTAssertFalse(try XCTUnwrap(sent.headers[BusinessHeaders.idempotencyKey]).isEmpty)
        XCTAssertFalse(sent.allowsAutomaticRetry); XCTAssertFalse(model.isCanceling)
    }
    func testAccessRetirementCancelsPrefetchWithoutAnotherParentNotification() async throws {
        let scenario = try ownedCommandScenario(.contextRead), transport = ownedCommandTransport(scenario)
        var denials: [APIError] = []
        let model = await ownedCommandDetail(transport, onDenied: { denials.append($0) })
        let task = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        let denied = APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Restringido", requestId: "owner-denied")
        XCTAssertTrue(model.recordAccessFailure(denied))
        scenario.held.resolve(.success(scenario.draft)); let result = await task.value
        XCTAssertNil(result); XCTAssertNil(model.sale); XCTAssertTrue(model.isAccessDenied)
        XCTAssertEqual(denials, [denied]); XCTAssertTrue(transport.writes.isEmpty)
        XCTAssertTrue(scenario.held.completedWhileCancelled)
    }
    private func scopedConfirmationContext(organizationId: String? = nil, saleId: String = "sale",
        branchId: String = "branch", activityId: String? = "activity",
        isCurrent: @escaping @MainActor @Sendable () -> Bool = { true }) -> SaleConfirmationContext {
        .init(organizationId: organizationId ?? organization, saleId: saleId, branchId: branchId,
            activityId: activityId, isCurrent: isCurrent)
    }
    private func invokeScopedConfirmation(_ apiClient: APIClient, context: SaleConfirmationContext,
        body: ConfirmSaleRequest = .init(notes: "Confirmar")) async throws -> ConfirmSaleResponse {
        let repository: SalesRepository = SalesAPIRepository(apiClient: apiClient)
        return try await repository.confirm(organizationId: organization, saleId: "sale", revisions: revisions,
            idempotencyKey: identity, request: body, context: context)
    }
    private func assertScopedContextRejected(_ data: Data, context: SaleConfirmationContext,
        file: StaticString = #filePath, line: UInt = #line) async throws {
        let transport = DailyCommandTransport([.success(data), .success(try saleData())])
        do { _ = try await invokeScopedConfirmation(client(transport), context: context); XCTFail("Ámbito sustituido", file: file, line: line) }
        catch {
            XCTAssertEqual(error as? APIError, .decodingFailed("El contexto de la venta cambió. Actualiza antes de confirmarla."), file: file, line: line)
        }
        XCTAssertEqual(transport.requests.map(\.method), ["GET"], file: file, line: line)
        XCTAssertTrue(transport.writes.isEmpty, file: file, line: line)
    }

    func testScopedConfirmationRejectsAnotherBranch() async throws {
        try await assertScopedContextRejected(confirmationReadData(changes: ["branchId": "another-branch"]), context: scopedConfirmationContext())
    }
    func testScopedConfirmationRejectsAnotherActivity() async throws {
        try await assertScopedContextRejected(confirmationReadData(changes: ["activityId": "another-activity"]), context: scopedConfirmationContext())
    }
    func testScopedConfirmationRejectsChangedActivityPresence() async throws {
        try await assertScopedContextRejected(confirmationReadData(removing: ["activityId"]), context: scopedConfirmationContext())
        try await assertScopedContextRejected(saleData(), context: scopedConfirmationContext(activityId: nil))
    }
    func testScopedConfirmationRejectsMismatchedRequestIdentity() async throws {
        for context in [scopedConfirmationContext(organizationId: "another-organization"), scopedConfirmationContext(saleId: "another-sale")] {
            let transport = DailyCommandTransport([.success(try saleData())])
            do { _ = try await invokeScopedConfirmation(client(transport), context: context); XCTFail("Identidad ajena aceptada") }
            catch {
                XCTAssertEqual(error as? APIError, .encodingFailed("No se pudo preparar el contexto de confirmación de la venta."))
            }
            XCTAssertTrue(transport.requests.isEmpty)
        }
    }
    func testScopedConfirmationRejectsInvalidCapturedScopeBeforeReading() async throws {
        for value in ["", " branch", "branch ", "branch\n", "branch\tvalue"] {
            for context in [scopedConfirmationContext(branchId: value), scopedConfirmationContext(activityId: value)] {
                let transport = DailyCommandTransport([.success(try saleData())])
                do { _ = try await invokeScopedConfirmation(client(transport), context: context); XCTFail("Ámbito no canónico") }
                catch {
                    XCTAssertEqual(error as? APIError, .encodingFailed("No se pudo preparar el contexto de confirmación de la venta."))
                }
                XCTAssertTrue(transport.requests.isEmpty)
            }
        }
    }
    func testScopedConfirmationStopsWhenOwnerIsAlreadyRetired() async throws {
        let transport = DailyCommandTransport([.success(try saleData())])
        do { _ = try await invokeScopedConfirmation(client(transport), context: scopedConfirmationContext(isCurrent: { false })); XCTFail("Propietario retirado") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(transport.requests.isEmpty)
    }
    func testScopedConfirmationRechecksOwnerAfterContextGet() async throws {
        let owner = SalesConfirmationOwner(), data = try saleData()
        let transport = SalesOwnedCommandTransport(onRead: { await owner.retire(); return data }, onWrite: { data })
        do {
            _ = try await invokeScopedConfirmation(transport, context: scopedConfirmationContext(isCurrent: { owner.current }))
            XCTFail("El POST sobrevivió al propietario")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(transport.requests.map(\.method), ["GET"]); XCTAssertTrue(transport.writes.isEmpty)
    }
    func testScopedConfirmationCancellationDuringGetCannotDispatch() async throws {
        let probe = SalesOwnedCommandProbe(), data = try saleData()
        let transport = SalesOwnedCommandTransport(onRead: { try await probe.value() }, onWrite: { data })
        let context = scopedConfirmationContext()
        let task = Task {
            do { _ = try await invokeScopedConfirmation(transport, context: context); XCTFail("POST tras cancelación") }
            catch { XCTAssertTrue(error is CancellationError) }
        }
        await fulfillment(of: [probe.entered], timeout: 3)
        task.cancel(); probe.resolve(.success(data)); await task.value
        XCTAssertTrue(probe.completedWhileCancelled); XCTAssertEqual(transport.requests.count, 1)
        XCTAssertTrue(transport.writes.isEmpty)
    }
    func testScopedConfirmationKeepsCallerWireAndRevisionSnapshot() async throws {
        let transport = DailyCommandTransport([.success(try saleData()), .success(try saleData())])
        let org = organization, observed = externalRevisions
        let hooked = SalesSnapshotInterceptingTransport(transport) { method, _ in
            if method == "GET" {
                await BusinessRevisionRegistry.shared.observeRevisions(organizationId: org,
                    branchId: "branch", activityId: "activity", revisions: observed)
            }
        }
        let result = try await invokeScopedConfirmation(RetryingAPIClient(wrapping: hooked, policy: policy), context: scopedConfirmationContext())
        XCTAssertEqual(result.sale.id, "sale"); XCTAssertEqual(transport.requests.map(\.method), ["GET", "POST"])
        try assertRequest(XCTUnwrap(transport.writes.first), command: .confirm)
    }
    func testScopedConfirmationAcceptsUnchangedOptionalReadFields() async throws {
        for removed in [["organizationId"], ["activityId"], ["organizationId", "activityId"]] {
            let transport = DailyCommandTransport([.success(try confirmationReadData(removing: removed)), .success(try saleData())])
            let context = scopedConfirmationContext(activityId: removed.contains("activityId") ? nil : "activity")
            let result = try await invokeScopedConfirmation(client(transport), context: context)
            XCTAssertEqual(result.sale.id, "sale"); XCTAssertEqual(transport.writes.count, 1)
            let sent = try XCTUnwrap(transport.writes.first)
            XCTAssertEqual(sent.headers[BusinessHeaders.organizationId], organization)
            XCTAssertEqual(sent.headers[BusinessHeaders.branchId], "branch")
            XCTAssertEqual(sent.headers[BusinessHeaders.activityId], context.activityId)
            XCTAssertFalse(sent.allowsAutomaticRetry)
        }
    }
    func testScopedConfirmationPropagatesPrefetchDenialsWithoutPost() async throws {
        for code in [401, 403, 404] {
            let denied = APIError.server(statusCode: code, code: "READ_DENIED", message: "No disponible", requestId: "scoped-read")
            let transport = DailyCommandTransport([.failure(denied), .success(try saleData())])
            do { _ = try await invokeScopedConfirmation(client(transport), context: scopedConfirmationContext()); XCTFail("POST tras lectura fallida") }
            catch { XCTAssertEqual(error as? APIError, denied) }
            XCTAssertEqual(transport.requests.count, 1); XCTAssertTrue(transport.writes.isEmpty)
        }
    }
    func testScopedConfirmationReadRetryCanRecoverWithoutRepeatingPost() async throws {
        let transport = DailyCommandTransport([.failure(offline), .success(try saleData()), .success(try saleData())])
        let result = try await invokeScopedConfirmation(client(transport), context: scopedConfirmationContext())
        XCTAssertEqual(result.sale.id, "sale"); XCTAssertEqual(transport.requests.map(\.method), ["GET", "GET", "POST"])
        try assertRequest(XCTUnwrap(transport.writes.first), command: .confirm)
    }
    func testScopedConfirmationNeverRetriesDispatchedErrors() async throws {
        let aggressive = RetryPolicy(maxAttempts: 3, baseDelayNanoseconds: 0, retryableStatusCodes: [409, 428, 503])
        let errors = [offline] + [409, 428, 503].map {
            APIError.server(statusCode: $0, code: "CATALOG_REVISION_MISMATCH", message: "Interrumpido", requestId: "scoped-write")
        }
        for failure in errors {
            let transport = DailyCommandTransport([.success(try saleData()), .failure(failure), .success(try saleData())])
            let client = RetryingAPIClient(wrapping: RetryingAPIClient(wrapping: transport, policy: aggressive), policy: aggressive)
            do { _ = try await invokeScopedConfirmation(client, context: scopedConfirmationContext()); XCTFail("POST repetido") }
            catch { XCTAssertEqual(error as? APIError, failure) }
            XCTAssertEqual(transport.requests.map(\.method), ["GET", "POST"])
            try assertRequest(XCTUnwrap(transport.writes.first), command: .confirm)
        }
    }
    func testLegacyConfirmationKeepsItsExistingUnboundEntry() async throws {
        let transport = DailyCommandTransport([.success(try confirmationReadData(changes: ["branchId": "other-branch", "activityId": "other-activity"])), .success(try saleData())])
        let result = try await invoke(.confirm, client: client(transport))
        XCTAssertEqual(result, "sale"); XCTAssertEqual(transport.requests.map(\.method), ["GET", "POST"])
        let sent = try XCTUnwrap(transport.writes.first)
        XCTAssertEqual(sent.headers[BusinessHeaders.branchId], "other-branch")
        XCTAssertEqual(sent.headers[BusinessHeaders.activityId], "other-activity")
        XCTAssertFalse(sent.allowsAutomaticRetry)
    }
    func testNativeConfirmationRejectsBranchChangeBeforeDispatch() async throws {
        let transport = DailyCommandTransport([.success(try confirmationReadData(changes: ["status": "draft"])),
            .success(try confirmationReadData(changes: ["branchId": "other-branch"])), .success(try saleData())])
        let model = await confirmationDetail(client(transport)); let result = await model.confirm()
        XCTAssertNil(result); XCTAssertNil(model.sale); XCTAssertFalse(model.canConfirm)
        XCTAssertEqual(transport.requests.map(\.method), ["GET", "GET"]); XCTAssertTrue(transport.writes.isEmpty)
    }
    func testNativeConfirmationRejectsActivityChangeBeforeDispatch() async throws {
        let transport = DailyCommandTransport([.success(try confirmationReadData(changes: ["status": "draft"])),
            .success(try confirmationReadData(changes: ["activityId": "other-activity"])), .success(try saleData())])
        let model = await confirmationDetail(client(transport)); let result = await model.confirm()
        XCTAssertNil(result); XCTAssertNil(model.sale); XCTAssertFalse(model.canConfirm)
        XCTAssertEqual(transport.requests.map(\.method), ["GET", "GET"]); XCTAssertTrue(transport.writes.isEmpty)
    }
    private func scopedNativeDetail(_ transport: SalesOwnedCommandTransport, owner: SalesConfirmationOwner,
        onDenied: @escaping (APIError) -> Void = { _ in }) async -> SaleDetailViewModel {
        let model = SaleDetailViewModel(organizationId: organization, saleId: "sale", revisions: revisions,
            effectivePermissions: ["*"], salesRepository: SalesAPIRepository(apiClient: RetryingAPIClient(wrapping: transport, policy: policy)),
            readBranchId: "branch", isContextCurrent: { owner.current }, onAccessDenied: onDenied).makeNativeReadModel()
        await model.load(); XCTAssertTrue(model.canConfirm); return model
    }
    func testNativeConfirmationStopsOnParentRetirementWithoutLifecycleCall() async throws {
        let owner = SalesConfirmationOwner(), scenario = try ownedCommandScenario(.contextRead)
        let transport = ownedCommandTransport(scenario), model = await scopedNativeDetail(transport, owner: owner)
        let task = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        owner.retire(); scenario.held.resolve(.success(scenario.draft)); let result = await task.value
        XCTAssertFalse(scenario.held.completedWhileCancelled); XCTAssertNil(result); XCTAssertNil(model.sale)
        XCTAssertFalse(model.hasAuthorizedRead); XCTAssertFalse(model.canConfirm); XCTAssertTrue(transport.writes.isEmpty)
        XCTAssertEqual(transport.requests.count, 2)
    }
    func testNativeConfirmationRejectsReplacedReadWithinSameGeneration() async throws {
        let scenario = try ownedCommandScenario(.contextRead), transport = ownedCommandTransport(scenario)
        let model = await ownedCommandDetail(transport), task = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        let generation = model.accessGeneration
        let original = try XCTUnwrap(model.sale)
        let changed = try JSONDecoder.nexoDefault.decode(BusinessSaleDetailResponse.self,
            from: confirmationReadData(changes: ["status": "draft", "customerId": "updated-customer"])).sale
        XCTAssertEqual(changed.customerId, "updated-customer")
        XCTAssertNotEqual(changed, original)
        XCTAssertTrue(model.applySaleUpdate(changed, generation: generation))
        XCTAssertEqual(model.sale, changed)
        XCTAssertEqual(model.accessGeneration, generation)
        scenario.held.resolve(.success(scenario.draft)); let result = await task.value
        XCTAssertNil(result); XCTAssertNil(model.sale); XCTAssertTrue(transport.writes.isEmpty)
        XCTAssertEqual(transport.requests.count, 2)
    }
    func testLateScopedDenialCannotNotifyRetiredParentWithoutLifecycleCall() async throws {
        let owner = SalesConfirmationOwner(), scenario = try ownedCommandScenario(.contextRead)
        let transport = ownedCommandTransport(scenario)
        var denied: [APIError] = []
        let model = await scopedNativeDetail(transport, owner: owner, onDenied: { denied.append($0) })
        let task = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        owner.retire()
        scenario.held.resolve(.failure(APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Restringido", requestId: "retired-parent")))
        let result = await task.value
        XCTAssertNil(result); XCTAssertTrue(denied.isEmpty); XCTAssertNil(model.sale); XCTAssertTrue(transport.writes.isEmpty)
    }
    func testNativeConfirmationCurrentScopedRequestStillPublishes() async throws {
        let owner = SalesConfirmationOwner(), scenario = try ownedCommandScenario(.none)
        let transport = ownedCommandTransport(scenario), model = await scopedNativeDetail(transport, owner: owner)
        let result = await model.confirm()
        XCTAssertEqual(result?.status, "confirmed"); XCTAssertEqual(result, model.sale); XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertEqual(transport.requests.map(\.method), ["GET", "GET", "POST"])
        let sent = try XCTUnwrap(transport.writes.first)
        XCTAssertEqual(sent.headers[BusinessHeaders.branchId], "branch"); XCTAssertEqual(sent.headers[BusinessHeaders.activityId], "activity")
        XCTAssertEqual(sent.headers[BusinessHeaders.catalogRevision], revisions.catalogRevision)
        XCTAssertEqual(sent.headers[BusinessHeaders.taxConfigurationRevision], revisions.taxConfigurationRevision)
        XCTAssertEqual(try object(sent.body), try object(JSONEncoder.nexoDefault.encode(ConfirmSaleRequest())))
        XCTAssertFalse(sent.allowsAutomaticRetry)
    }
    private func markedConfirmationContext(_ marker: SalesCommandDispatchMarker,
        isCurrent: @escaping @MainActor @Sendable () -> Bool = { true }) -> SaleConfirmationContext {
        .init(organizationId: organization, saleId: "sale", branchId: "branch", activityId: "activity",
            onDispatch: { marker.mark() }, isCurrent: isCurrent)
    }
    func testConfirmationDispatchMarkerRunsOnceBeforeTransport() async throws {
        let marker = SalesCommandDispatchMarker(), data = try saleData()
        let transport = SalesOwnedCommandTransport(onRead: {
            let count = await marker.count; XCTAssertEqual(count, 0); return data
        }, onWrite: {
            let count = await marker.count; XCTAssertEqual(count, 1); return data
        })
        _ = try await invokeScopedConfirmation(transport, context: markedConfirmationContext(marker))
        XCTAssertEqual(marker.count, 1); XCTAssertEqual(transport.requests.map(\.method), ["GET", "POST"])
    }
    func testFailedConfirmationPrefetchDoesNotMarkPotentialWrite() async throws {
        let marker = SalesCommandDispatchMarker()
        let denied = APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Restringido", requestId: "prefetch")
        let transport = DailyCommandTransport([.failure(denied)])
        do { _ = try await invokeScopedConfirmation(client(transport), context: markedConfirmationContext(marker)); XCTFail("Lectura denegada") }
        catch { XCTAssertEqual(error as? APIError, denied) }
        XCTAssertEqual(marker.count, 0); XCTAssertTrue(transport.writes.isEmpty)
    }
    func testRetiredConfirmationOwnerDoesNotMarkPotentialWrite() async throws {
        let marker = SalesCommandDispatchMarker(), owner = SalesConfirmationOwner(), data = try saleData()
        let transport = SalesOwnedCommandTransport(onRead: { await owner.retire(); return data }, onWrite: { data })
        do {
            _ = try await invokeScopedConfirmation(transport,
                context: markedConfirmationContext(marker, isCurrent: { owner.current }))
            XCTFail("Propietario retirado")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(marker.count, 0); XCTAssertTrue(transport.writes.isEmpty)
    }
    func testConfirmationTransportFailureKeepsDispatchMarker() async throws {
        let marker = SalesCommandDispatchMarker()
        let transport = DailyCommandTransport([.success(try saleData()), .failure(offline), .success(try saleData())])
        do { _ = try await invokeScopedConfirmation(client(transport), context: markedConfirmationContext(marker)); XCTFail("Respuesta perdida") }
        catch { XCTAssertEqual(error as? APIError, offline) }
        XCTAssertEqual(marker.count, 1); XCTAssertEqual(transport.requests.map(\.method), ["GET", "POST"])
    }

    private func performOutcomeCommand(_ model: SaleDetailViewModel, cancel: Bool) async -> BusinessSale? {
        if cancel { await model.cancel(); return model.sale }
        return await model.confirm()
    }
    private func outcomeDetail(cancel: Bool = false, failure: APIError? = nil,
        response: Data? = nil, refreshed: Data? = nil) async throws -> (SaleDetailViewModel, DailyCommandTransport) {
        let draft = try confirmationReadData(changes: ["status": "draft"])
        var steps: [Result<Data, Error>] = [.success(draft)]
        if !cancel { steps.append(.success(draft)) }
        if let failure { steps.append(.failure(failure)) }
        else { steps.append(.success(try XCTUnwrap(response))) }
        steps.append(.success(refreshed ?? draft))
        let transport = DailyCommandTransport(steps), model = await confirmationDetail(client(transport))
        _ = await performOutcomeCommand(model, cancel: cancel)
        await model.refresh()
        XCTAssertTrue(model.hasAuthorizedRead)
        return (model, transport)
    }
    private func assertOutcomeBlocked(_ model: SaleDetailViewModel, _ transport: DailyCommandTransport,
        file: StaticString = #filePath, line: UInt = #line) async throws {
        let current = try XCTUnwrap(model.sale, file: file, line: line), count = transport.requests.count
        XCTAssertNotNil(model.commandOutcomeMessage, file: file, line: line)
        XCTAssertFalse(model.canConfirm, file: file, line: line); XCTAssertFalse(model.canCancel, file: file, line: line)
        XCTAssertFalse(model.canEditSale, file: file, line: line); XCTAssertFalse(model.canCollect, file: file, line: line)
        XCTAssertFalse(model.canIssueElectronicInvoice, file: file, line: line)
        XCTAssertFalse(model.isCurrentSale(current), file: file, line: line)
        XCTAssertFalse(model.canPresentResult(from: model.accessGeneration), file: file, line: line)
        let second = await model.confirm(); await model.cancel()
        XCTAssertNil(second, file: file, line: line); XCTAssertEqual(transport.requests.count, count, file: file, line: line)
        XCTAssertEqual(transport.writes.count, 1, file: file, line: line)
    }
    func testNativeConfirmationLostResponseStaysBlockedAfterRefresh() async throws {
        let (model, transport) = try await outcomeDetail(failure: offline)
        try await assertOutcomeBlocked(model, transport)
        XCTAssertEqual(transport.requests.map(\.method), ["GET", "GET", "POST", "GET"])
    }
    func testNativeCancellationLostResponseStaysBlockedAfterRefresh() async throws {
        let (model, transport) = try await outcomeDetail(cancel: true, failure: offline)
        try await assertOutcomeBlocked(model, transport)
        XCTAssertEqual(transport.requests.map(\.method), ["GET", "POST", "GET"])
    }
    func testNativePostDenialCannotAuthorizeAnotherWriteAfterFreshRead() async throws {
        for cancel in [false, true] {
            for status in [401, 403] {
                let denied = APIError.server(statusCode: status, code: "ACCESS_DENIED", message: "Restringido", requestId: "post-denied")
                let (model, transport) = try await outcomeDetail(cancel: cancel, failure: denied)
                XCTAssertFalse(model.isAccessDenied)
                try await assertOutcomeBlocked(model, transport)
            }
        }
    }
    func testNativeRevisionConflictDoesNotUnlockWithCurrentSaleRead() async throws {
        for status in [409, 428] {
            let failure = APIError.server(statusCode: status, code: "CATALOG_REVISION_MISMATCH", message: "Revisión diferente", requestId: "revision")
            let (model, transport) = try await outcomeDetail(failure: failure)
            try await assertOutcomeBlocked(model, transport)
            XCTAssertEqual(transport.writes.first?.headers[BusinessHeaders.catalogRevision], revisions.catalogRevision)
        }
    }
    func testNativeMalformedConfirmationResponseRemainsBlocked() async throws {
        for data in [Data("not-json".utf8), try confirmationReadData(changes: ["id": "other-sale"]),
                     try confirmationReadData(changes: ["status": "draft"])] {
            let (model, transport) = try await outcomeDetail(response: data)
            try await assertOutcomeBlocked(model, transport)
        }
    }
    func testNativeMalformedCancellationResponseRemainsBlocked() async throws {
        for data in [Data("not-json".utf8), try confirmationReadData(changes: ["id": "other-sale", "status": "canceled"]),
                     try confirmationReadData(changes: ["status": "draft"])] {
            let (model, transport) = try await outcomeDetail(cancel: true, response: data)
            try await assertOutcomeBlocked(model, transport)
        }
    }
    func testNativeCommandResponseMustKeepBranchAndOptionalActivity() async throws {
        for cancel in [false, true] {
            let status = cancel ? "canceled" : "confirmed"
            let invalid = [try confirmationReadData(changes: ["status": status, "branchId": "another-branch"]),
                try confirmationReadData(changes: ["status": status, "activityId": "another-activity"]),
                try confirmationReadData(changes: ["status": status], removing: ["activityId"])]
            for data in invalid {
                let (model, transport) = try await outcomeDetail(cancel: cancel, response: data)
                try await assertOutcomeBlocked(model, transport)
            }
        }
    }
    func testNativeConfirmedReadDoesNotProveLostConfirmationOutcome() async throws {
        let confirmed = try confirmationReadData(changes: ["status": "confirmed"])
        let (model, transport) = try await outcomeDetail(failure: offline, refreshed: confirmed)
        XCTAssertEqual(model.sale?.status, "confirmed")
        try await assertOutcomeBlocked(model, transport)
    }
    func testNativeCancelledReadDoesNotProveLostCancellationOutcome() async throws {
        let canceled = try confirmationReadData(changes: ["status": "canceled"])
        let (model, transport) = try await outcomeDetail(cancel: true, failure: offline, refreshed: canceled)
        XCTAssertEqual(model.sale?.status, "canceled")
        try await assertOutcomeBlocked(model, transport)
    }
    func testNativeUnknownOutcomeSurvivesSuspendAndResume() async throws {
        for cancel in [false, true] {
            let scenario = try ownedCommandScenario(.commandWrite, cancel: cancel), transport = ownedCommandTransport(scenario)
            let model = await ownedCommandDetail(transport), task = Task { await performOutcomeCommand(model, cancel: cancel) }
            await fulfillment(of: [scenario.held.entered], timeout: 3)
            scenario.held.resolve(.failure(offline)); _ = await task.value
            model.suspend(); XCTAssertNil(model.commandOutcomeMessage)
            await model.resume()
            XCTAssertTrue(model.hasAuthorizedRead); XCTAssertNotNil(model.commandOutcomeMessage)
            let count = transport.requests.count
            let second = await model.confirm(); await model.cancel()
            XCTAssertNil(second); XCTAssertEqual(transport.requests.count, count); XCTAssertEqual(transport.writes.count, 1)
            XCTAssertFalse(model.canConfirm); XCTAssertFalse(model.canCancel)
        }
    }
    private func assertLateOutcomeStaysBlocked(failure: APIError? = nil, cancel: Bool = false) async throws {
        let scenario = try ownedCommandScenario(.commandWrite, cancel: cancel), transport = ownedCommandTransport(scenario)
        var denials: [APIError] = []
        let model = await ownedCommandDetail(transport, onDenied: { denials.append($0) })
        let task = Task { await performOutcomeCommand(model, cancel: cancel) }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        await model.refresh(); let fresh = try XCTUnwrap(model.sale)
        if let failure { scenario.held.resolve(.failure(failure)) }
        else { scenario.held.resolve(.success(scenario.receipt)) }
        _ = await task.value
        XCTAssertEqual(model.sale, fresh); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertTrue(denials.isEmpty)
        XCTAssertNotNil(model.commandOutcomeMessage); XCTAssertFalse(model.canConfirm); XCTAssertFalse(model.canCancel)
        let count = transport.requests.count
        let second = await model.confirm(); await model.cancel()
        XCTAssertNil(second); XCTAssertEqual(transport.requests.count, count); XCTAssertEqual(transport.writes.count, 1)
    }
    func testNativeUnknownOutcomeSurvivesRefreshDuringWrite() async throws {
        for cancel in [false, true] { try await assertLateOutcomeStaysBlocked(failure: offline, cancel: cancel) }
    }
    func testNativeLateSuccessCannotUnlockReplacementRead() async throws {
        for cancel in [false, true] { try await assertLateOutcomeStaysBlocked(cancel: cancel) }
    }
    func testNativeLatePostDenialCannotNotifyNewReadOrUnlockCommand() async throws {
        let denied = APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Restringido", requestId: "late-write")
        for cancel in [false, true] { try await assertLateOutcomeStaysBlocked(failure: denied, cancel: cancel) }
    }
    func testNativeUnresolvedCommandRejectsChildSaleUpdates() async throws {
        let (model, transport) = try await outcomeDetail(failure: offline)
        let fresh = try XCTUnwrap(model.sale), generation = model.accessGeneration
        let updated = try JSONDecoder.nexoDefault.decode(BusinessSaleDetailResponse.self,
            from: confirmationReadData(changes: ["status": "draft", "customerId": "updated-customer"])).sale
        XCTAssertNotEqual(updated, fresh)
        XCTAssertFalse(model.applySaleUpdate(updated, generation: generation)); XCTAssertEqual(model.sale, fresh)
        try await assertOutcomeBlocked(model, transport)
    }
    func testNativePrefetchFailureCanConfirmAfterFreshRead() async throws {
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let receipt = try confirmationReadData(changes: ["status": "confirmed"])
        let transport = DailyCommandTransport([.success(draft), .failure(offline), .failure(offline), .failure(offline),
            .success(draft), .success(draft), .success(receipt)])
        let model = await confirmationDetail(client(transport)), first = await model.confirm()
        XCTAssertNil(first); XCTAssertNil(model.commandOutcomeMessage); XCTAssertTrue(transport.writes.isEmpty)
        await model.refresh(); XCTAssertTrue(model.canConfirm)
        let second = await model.confirm()
        XCTAssertEqual(second?.status, "confirmed"); XCTAssertEqual(transport.writes.count, 1)
        XCTAssertNil(model.commandOutcomeMessage)
    }
    func testNativeRetiredPrefetchCanUseOneNewConfirmation() async throws {
        let scenario = try ownedCommandScenario(.contextRead), transport = ownedCommandTransport(scenario)
        let model = await ownedCommandDetail(transport), task = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        model.suspend(); await model.resume(); scenario.held.resolve(.success(scenario.draft)); _ = await task.value
        XCTAssertNil(model.commandOutcomeMessage); XCTAssertTrue(model.canConfirm)
        let current = await model.confirm()
        XCTAssertEqual(current?.status, "confirmed"); XCTAssertEqual(transport.writes.count, 1)
        XCTAssertNil(model.commandOutcomeMessage)
    }
    func testCurrentValidCommandResponseReleasesUncertainty() async throws {
        for cancel in [false, true] {
            let scenario = try ownedCommandScenario(.none, cancel: cancel), transport = ownedCommandTransport(scenario)
            let model = await ownedCommandDetail(transport)
            _ = await performOutcomeCommand(model, cancel: cancel)
            let current = try XCTUnwrap(model.sale)
            XCTAssertEqual(current.status, cancel ? "canceled" : "confirmed")
            XCTAssertNil(model.commandOutcomeMessage); XCTAssertTrue(model.hasAuthorizedRead)
            XCTAssertTrue(model.isCurrentSale(current)); XCTAssertTrue(model.canPresentResult(from: model.accessGeneration))
            XCTAssertEqual(transport.writes.count, 1)
        }
    }
    func testNativeUncertainMessageIsHiddenAfterAuthorityRetires() async throws {
        let owner = SalesConfirmationOwner(), scenario = try ownedCommandScenario(.commandWrite)
        let transport = ownedCommandTransport(scenario), model = await scopedNativeDetail(transport, owner: owner)
        let task = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 3)
        scenario.held.resolve(.failure(offline)); _ = await task.value
        XCTAssertNotNil(model.commandOutcomeMessage)
        owner.retire()
        XCTAssertNil(model.commandOutcomeMessage); XCTAssertNil(model.sale); XCTAssertFalse(model.canConfirm)
        XCTAssertEqual(transport.writes.count, 1)
    }
    private func outcomeDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("sale-outcome-test-" + UUID().uuidString)
    }
    private func durableDetail(_ api: APIClient, store: SaleCommandOutcomeStore) async -> SaleDetailViewModel {
        let repository = SalesAPIRepository(apiClient: api, commandOutcomeStore: store)
        let model = SaleDetailViewModel(organizationId: organization, saleId: "sale", revisions: revisions,
            effectivePermissions: ["*"], salesRepository: repository, readBranchId: "branch").makeNativeReadModel()
        await model.resume()
        return model
    }
    private func outcomeFile(_ directory: URL) throws -> URL {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        XCTAssertEqual(files.count, 1)
        return try XCTUnwrap(files.first)
    }
    private func seedOutcome(_ store: SaleCommandOutcomeStore, owner: UUID = UUID()) throws {
        try store.begin(organizationId: organization, saleId: "sale", owner: owner,
            command: .confirm, idempotencyKey: .init(rawValue: "sale-confirm-fixture"))
    }
    func testDurableOutcomeReloadsWithNewStoreInstance() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        try seedOutcome(SaleCommandOutcomeStore(directory: directory, namespace: "server-a"))
        let restored = SaleCommandOutcomeStore(directory: directory, namespace: "server-a")
        XCTAssertTrue(restored.isBlocked(organizationId: organization, saleId: "sale"))
        XCTAssertThrowsError(try seedOutcome(restored))
    }
    func testDurableOutcomeSeparatesServerOrganizationAndSale() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let first = SaleCommandOutcomeStore(directory: directory, namespace: "server-a")
        try seedOutcome(first)
        XCTAssertFalse(first.isBlocked(organizationId: organization + "-other", saleId: "sale"))
        XCTAssertFalse(first.isBlocked(organizationId: organization, saleId: "sale-other"))
        XCTAssertFalse(SaleCommandOutcomeStore(directory: directory, namespace: "server-b")
            .isBlocked(organizationId: organization, saleId: "sale"))
    }
    func testDurableOutcomeScopeEncodingHasNoDelimiterCollision() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        try store.begin(organizationId: "a|b", saleId: "c", owner: UUID(), command: .cancel,
            idempotencyKey: .init(rawValue: "cancel-fixture"))
        XCTAssertFalse(store.isBlocked(organizationId: "a", saleId: "b|c"))
    }
    func testDurableOutcomeInvalidScopesFailClosed() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        for value in ["", " org", "org ", "org\nother"] {
            XCTAssertTrue(store.isBlocked(organizationId: value, saleId: "sale"))
            XCTAssertThrowsError(try store.begin(organizationId: value, saleId: "sale", owner: UUID(),
                command: .confirm, idempotencyKey: .init(rawValue: "confirm-fixture")))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
    func testDurableOutcomeCannotReplaceAnUnresolvedOwner() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        try seedOutcome(store)
        let file = try outcomeFile(directory), before = try Data(contentsOf: file)
        XCTAssertThrowsError(try seedOutcome(SaleCommandOutcomeStore(directory: directory, namespace: "server")))
        XCTAssertEqual(try Data(contentsOf: file), before)
    }
    func testDurableOutcomeCannotCompleteAnotherOwner() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        try seedOutcome(store)
        XCTAssertThrowsError(try store.complete(organizationId: organization, saleId: "sale", owner: UUID()))
        XCTAssertTrue(store.isBlocked(organizationId: organization, saleId: "sale"))
    }
    func testDurableOutcomeCompletesOnlyItsOwnRecord() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server"), owner = UUID()
        try seedOutcome(store, owner: owner)
        try store.begin(organizationId: organization, saleId: "other", owner: UUID(), command: .cancel,
            idempotencyKey: .init(rawValue: "cancel-other"))
        try store.complete(organizationId: organization, saleId: "sale", owner: owner)
        let reopened = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        XCTAssertFalse(reopened.isBlocked(organizationId: organization, saleId: "sale"))
        XCTAssertTrue(reopened.isBlocked(organizationId: organization, saleId: "other"))
    }
    func testDurableOutcomeCorruptRecordCannotBecomeEmpty() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        try seedOutcome(store)
        let file = try outcomeFile(directory)
        for data in [Data(), Data("broken".utf8), Data("{}".utf8)] {
            try data.write(to: file)
            let restored = SaleCommandOutcomeStore(directory: directory, namespace: "server")
            XCTAssertTrue(restored.isBlocked(organizationId: organization, saleId: "sale"))
            XCTAssertThrowsError(try seedOutcome(restored))
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
    }
    func testDurableOutcomeUnknownFormatAndMismatchedScopeFailClosed() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        try seedOutcome(store)
        let file = try outcomeFile(directory)
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        for (field, value) in [("format", 999 as Any), ("scope", "other" as Any), ("command", "unknown" as Any), ("idempotencyKey", "" as Any)] {
            var data = original; data[field] = value
            try JSONSerialization.data(withJSONObject: data).write(to: file)
            XCTAssertTrue(store.isBlocked(organizationId: organization, saleId: "sale"))
            XCTAssertThrowsError(try seedOutcome(store))
        }
    }
    func testDurableOutcomeUnreadableRecordBlocksCommands() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        try seedOutcome(store)
        let file = try outcomeFile(directory)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertTrue(store.isBlocked(organizationId: organization, saleId: "sale"))
        XCTAssertThrowsError(try seedOutcome(store))
    }
    func testDurableNativeConfirmationPersistsExactDispatchedIdentity() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let transport = DailyCommandTransport([.success(draft), .success(draft), .failure(offline)])
        let model = await durableDetail(client(transport), store: store)
        let result = await model.confirm(); XCTAssertNil(result)
        let file = try outcomeFile(directory), data = try Data(contentsOf: file)
        let pending = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(pending["idempotencyKey"] as? String, transport.writes.first?.headers[BusinessHeaders.idempotencyKey])
        XCTAssertEqual(pending["command"] as? String, "confirm")
        XCTAssertEqual(Set(pending.keys), ["format", "scope", "owner", "command", "idempotencyKey"])
        XCTAssertEqual(file.deletingPathExtension().lastPathComponent.count, 64)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(organization))
        XCTAssertEqual(transport.writes.count, 1)
    }
    func testDurableNativeCancellationPersistsExactDispatchedIdentity() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let transport = DailyCommandTransport([.success(draft), .failure(offline)])
        let model = await durableDetail(client(transport), store: store)
        await model.cancel()
        let pending = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: outcomeFile(directory))) as? [String: Any])
        XCTAssertEqual(pending["command"] as? String, "cancel")
        XCTAssertEqual(pending["idempotencyKey"] as? String, transport.writes.first?.headers[BusinessHeaders.idempotencyKey])
        XCTAssertEqual(transport.requests.map(\.method), ["GET", "POST"])
    }
    func testDurableNativeReopenedDetailCannotRepeatLostCommand() async throws {
        for cancel in [false, true] {
            let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
            let draft = try confirmationReadData(changes: ["status": "draft"])
            var steps: [Result<Data, Error>] = [.success(draft)]
            if !cancel { steps.append(.success(draft)) }; steps += [.failure(offline), .success(draft)]
            let transport = DailyCommandTransport(steps)
            let first = await durableDetail(client(transport), store: .init(directory: directory, namespace: "server"))
            _ = await performOutcomeCommand(first, cancel: cancel); first.suspend()
            let reopened = await durableDetail(client(transport), store: .init(directory: directory, namespace: "server"))
            try await assertOutcomeBlocked(reopened, transport)
        }
    }
    func testDurableNativeSharedClaimBlocksAlreadyOpenDetail() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let transport = DailyCommandTransport([.success(draft), .success(draft), .success(draft), .failure(offline)])
        let first = await durableDetail(client(transport), store: store)
        let second = await durableDetail(client(transport), store: store)
        XCTAssertTrue(second.canConfirm)
        _ = await first.confirm()
        try await assertOutcomeBlocked(second, transport)
        XCTAssertFalse(second.applySaleUpdate(try XCTUnwrap(second.sale), generation: second.accessGeneration))
    }
    func testDurableNativeMarkIsWrittenBeforeTransportInvocation() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"]), org = organization
        let transport = SalesOwnedCommandTransport(onRead: { draft }, onWrite: {
            let blocked = await store.isBlocked(organizationId: org, saleId: "sale")
            XCTAssertTrue(blocked)
            throw APIError.transport("Respuesta perdida")
        })
        let model = await durableDetail(transport, store: store)
        _ = await model.confirm()
        XCTAssertTrue(store.isBlocked(organizationId: organization, saleId: "sale"))
        XCTAssertEqual(transport.writes.count, 1)
    }
    func testDurableNativeStorageWriteFailurePreventsPost() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let scenario = SalesOwnedCommandScenario(draft: draft, receipt: draft, hold: .contextRead)
        let transport = SalesOwnedCommandTransport(onRead: { try await scenario.read() }, onWrite: { try await scenario.write() })
        let model = await durableDetail(transport, store: store)
        XCTAssertTrue(model.canConfirm)
        let command = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 2)
        try Data("occupied".utf8).write(to: directory)
        scenario.held.resolve(.success(draft)); _ = await command.value
        XCTAssertEqual(transport.requests.map(\.method), ["GET", "GET"])
        XCTAssertTrue(transport.writes.isEmpty)
    }
    func testDurableNativeUnavailableStorageAllowsOnlyRead() async throws {
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let transport = DailyCommandTransport([.success(draft)])
        let model = await durableDetail(client(transport), store: .init(directory: nil, namespace: "server"))
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertFalse(model.canConfirm); XCTAssertFalse(model.canCancel)
        _ = await model.confirm(); await model.cancel()
        XCTAssertEqual(transport.requests.map(\.method), ["GET"])
    }
    func testDurableNativePrefetchFailureCreatesNoQuarantine() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let denied = APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Restringido", requestId: "prefetch")
        let transport = DailyCommandTransport([.success(draft), .failure(denied), .success(draft)])
        let model = await durableDetail(client(transport), store: store)
        _ = await model.confirm(); await model.refresh()
        XCTAssertTrue(model.canConfirm); XCTAssertTrue(transport.writes.isEmpty)
        XCTAssertFalse(store.isBlocked(organizationId: organization, saleId: "sale"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
    func testDurableNativeRetiredPrefetchCreatesNoQuarantine() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let scenario = SalesOwnedCommandScenario(draft: draft, receipt: draft, hold: .contextRead)
        let transport = SalesOwnedCommandTransport(onRead: { try await scenario.read() }, onWrite: { try await scenario.write() })
        let model = await durableDetail(transport, store: store)
        let command = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 2)
        model.suspend(); scenario.held.resolve(.success(draft)); _ = await command.value
        XCTAssertTrue(transport.writes.isEmpty)
        XCTAssertFalse(store.isBlocked(organizationId: organization, saleId: "sale"))
    }
    func testDurableNativeCompetingClaimDuringPrefetchPreventsPost() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let scenario = SalesOwnedCommandScenario(draft: draft, receipt: draft, hold: .contextRead)
        let transport = SalesOwnedCommandTransport(onRead: { try await scenario.read() }, onWrite: { try await scenario.write() })
        let model = await durableDetail(transport, store: store)
        let command = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 2)
        try seedOutcome(store)
        scenario.held.resolve(.success(draft)); _ = await command.value
        XCTAssertTrue(transport.writes.isEmpty)
        XCTAssertTrue(store.isBlocked(organizationId: organization, saleId: "sale"))
    }
    func testDurableNativeLateSuccessCannotEraseQuarantine() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let confirmed = try confirmationReadData(changes: ["status": "confirmed"])
        let scenario = SalesOwnedCommandScenario(draft: draft, receipt: confirmed, hold: .commandWrite)
        let transport = SalesOwnedCommandTransport(onRead: { try await scenario.read() }, onWrite: { try await scenario.write() })
        let model = await durableDetail(transport, store: store)
        let command = Task { await model.confirm() }
        await fulfillment(of: [scenario.held.entered], timeout: 2)
        model.suspend(); scenario.held.resolve(.success(confirmed)); _ = await command.value
        XCTAssertTrue(SaleCommandOutcomeStore(directory: directory, namespace: "server")
            .isBlocked(organizationId: organization, saleId: "sale"))
    }
    func testDurableNativeCurrentSuccessReleasesQuarantine() async throws {
        for cancel in [false, true] {
            let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
            let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
            let draft = try confirmationReadData(changes: ["status": "draft"])
            let receipt = try confirmationReadData(changes: ["status": cancel ? "canceled" : "confirmed"])
            var steps: [Result<Data, Error>] = [.success(draft)]
            if !cancel { steps.append(.success(draft)) }; steps.append(.success(receipt))
            let transport = DailyCommandTransport(steps), model = await durableDetail(client(transport), store: store)
            _ = await performOutcomeCommand(model, cancel: cancel)
            XCTAssertNil(model.commandOutcomeMessage)
            XCTAssertFalse(SaleCommandOutcomeStore(directory: directory, namespace: "server")
                .isBlocked(organizationId: organization, saleId: "sale"))
            XCTAssertEqual(transport.writes.count, 1)
        }
    }
    func testDurableNativeInvalidResponseAndReadCannotReleaseQuarantine() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let wrong = try confirmationReadData(changes: ["status": "confirmed", "activityId": "wrong"])
        let confirmed = try confirmationReadData(changes: ["status": "confirmed"])
        let transport = DailyCommandTransport([.success(draft), .success(draft), .success(wrong), .success(confirmed)])
        let first = await durableDetail(client(transport), store: store); _ = await first.confirm()
        let second = await durableDetail(client(transport), store: .init(directory: directory, namespace: "server"))
        try await assertOutcomeBlocked(second, transport)
    }
    func testDurableNativeCompletionStorageFailureRetainsBlock() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let confirmed = try confirmationReadData(changes: ["status": "confirmed"])
        let transport = SalesOwnedCommandTransport(onRead: { draft }, onWrite: {
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let file = try XCTUnwrap(files.first)
            try Data("unreadable-record".utf8).write(to: file)
            return confirmed
        })
        let model = await durableDetail(transport, store: store)
        let result = await model.confirm(); XCTAssertNil(result)
        await model.refresh(); XCTAssertFalse(model.canCancel); XCTAssertNotNil(model.commandOutcomeMessage)
        XCTAssertTrue(store.isBlocked(organizationId: organization, saleId: "sale"))
    }
    private func completeJournalCycle(_ store: SaleCommandOutcomeStore, saleId: String = "sale") throws {
        let owner = UUID()
        try store.begin(organizationId: organization, saleId: saleId, owner: owner, command: .confirm,
            idempotencyKey: .generate(prefix: "sale-confirm"))
        try store.complete(organizationId: organization, saleId: saleId, owner: owner)
    }
    private func assertJournalReadStale(_ model: SaleDetailViewModel, transport: DailyCommandTransport,
        file: StaticString = #filePath, line: UInt = #line) async throws {
        let sale = try XCTUnwrap(model.sale, file: file, line: line), count = transport.requests.count
        XCTAssertFalse(model.canConfirm, file: file, line: line)
        XCTAssertFalse(model.canCancel, file: file, line: line)
        XCTAssertFalse(model.canEditSale, file: file, line: line)
        XCTAssertFalse(model.canCollect, file: file, line: line)
        XCTAssertFalse(model.canIssueElectronicInvoice, file: file, line: line)
        XCTAssertFalse(model.isCurrentSale(sale), file: file, line: line)
        XCTAssertFalse(model.canPresentResult(from: model.accessGeneration), file: file, line: line)
        XCTAssertFalse(model.applySaleUpdate(sale, generation: model.accessGeneration), file: file, line: line)
        XCTAssertTrue(model.commandOutcomeMessage?.contains("Actualiza") == true, file: file, line: line)
        _ = await model.confirm(); await model.cancel()
        XCTAssertEqual(transport.requests.count, count, file: file, line: line)
    }
    func testJournalCompletionRetainsPersistentReadStamp() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server"), owner = UUID()
        let initial = try store.snapshot(organizationId: organization, saleId: "sale")
        let pending = try store.begin(organizationId: organization, saleId: "sale", owner: owner, command: .confirm,
            idempotencyKey: .init(rawValue: "sale-confirm-fixture"), expectedSnapshot: initial)
        let completed = try store.complete(organizationId: organization, saleId: "sale", owner: owner)
        XCTAssertNotEqual(initial, pending); XCTAssertNotEqual(pending, completed); XCTAssertNotEqual(initial, completed)
        XCTAssertEqual(pending.owner, completed.owner); XCTAssertTrue(pending.isPending); XCTAssertFalse(completed.isPending)
        let restored = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        XCTAssertEqual(try restored.snapshot(organizationId: organization, saleId: "sale"), completed)
        XCTAssertFalse(restored.isBlocked(organizationId: organization, saleId: "sale"))
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: outcomeFile(directory))) as? [String: Any])
        XCTAssertEqual(data["format"] as? Int, 2); XCTAssertEqual(data["completed"] as? Bool, true)
    }
    func testJournalOldEmptySnapshotCannotClaimAfterCompletedCycle() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let initial = try store.snapshot(organizationId: organization, saleId: "sale")
        try completeJournalCycle(store)
        let file = try outcomeFile(directory), data = try Data(contentsOf: file)
        XCTAssertThrowsError(try store.begin(organizationId: organization, saleId: "sale", owner: UUID(), command: .cancel,
            idempotencyKey: .init(rawValue: "cancel-fixture"), expectedSnapshot: initial))
        XCTAssertEqual(try Data(contentsOf: file), data)
    }
    func testJournalCurrentCompletionSnapshotCanClaimNextCommand() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        try completeJournalCycle(store)
        let completed = try store.snapshot(organizationId: organization, saleId: "sale"), owner = UUID()
        let pending = try store.begin(organizationId: organization, saleId: "sale", owner: owner, command: .cancel,
            idempotencyKey: .init(rawValue: "cancel-fixture"), expectedSnapshot: completed)
        XCTAssertNotEqual(pending.owner, completed.owner); XCTAssertEqual(pending.owner, owner)
        XCTAssertTrue(pending.isPending); XCTAssertTrue(store.isBlocked(organizationId: organization, saleId: "sale"))
    }
    func testJournalOldCompletedSnapshotCannotClaimAfterAnotherCycle() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        try completeJournalCycle(store)
        let previous = try store.snapshot(organizationId: organization, saleId: "sale")
        try completeJournalCycle(store)
        XCTAssertThrowsError(try store.begin(organizationId: organization, saleId: "sale", owner: UUID(), command: .cancel,
            idempotencyKey: .init(rawValue: "cancel-fixture"), expectedSnapshot: previous))
        XCTAssertFalse(store.isBlocked(organizationId: organization, saleId: "sale"))
    }
    func testJournalCompletedOwnerCannotCompleteTwice() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server"), owner = UUID()
        try seedOutcome(store, owner: owner)
        try store.complete(organizationId: organization, saleId: "sale", owner: owner)
        let snapshot = try store.snapshot(organizationId: organization, saleId: "sale")
        XCTAssertThrowsError(try store.complete(organizationId: organization, saleId: "sale", owner: owner))
        XCTAssertEqual(try store.snapshot(organizationId: organization, saleId: "sale"), snapshot)
    }
    func testJournalPendingRecordsKeepLegacyFormatAndBlockRecreation() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        try seedOutcome(store)
        let file = try outcomeFile(directory)
        let pending = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(pending["format"] as? Int, 1); XCTAssertNil(pending["completed"])
        let restored = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        XCTAssertTrue(try restored.snapshot(organizationId: organization, saleId: "sale").isPending)
        XCTAssertThrowsError(try seedOutcome(restored))
    }
    func testJournalInconsistentCompletionFormatsFailClosed() throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        try seedOutcome(store)
        let file = try outcomeFile(directory)
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        for (format, completed) in [(1, true as Any), (1, false as Any), (2, false as Any), (2, NSNull() as Any)] {
            var data = original; data["format"] = format; data["completed"] = completed
            try JSONSerialization.data(withJSONObject: data).write(to: file)
            XCTAssertTrue(store.isBlocked(organizationId: organization, saleId: "sale"))
            XCTAssertThrowsError(try store.snapshot(organizationId: organization, saleId: "sale"))
        }
    }
    func testJournalNativeOtherOpenDetailStaysStaleAfterSuccessfulConfirmation() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let confirmed = try confirmationReadData(changes: ["status": "confirmed"])
        let transport = DailyCommandTransport([.success(draft), .success(draft), .success(draft), .success(confirmed)])
        let first = await durableDetail(client(transport), store: store), second = await durableDetail(client(transport), store: store)
        let result = await first.confirm(); XCTAssertNotNil(result)
        XCTAssertFalse(store.isBlocked(organizationId: organization, saleId: "sale"))
        try await assertJournalReadStale(second, transport: transport)
        XCTAssertEqual(transport.writes.count, 1)
    }
    func testJournalNativeCurrentOwnerCanUseItsSuccessfulResponse() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let confirmed = try confirmationReadData(changes: ["status": "confirmed"])
        let transport = DailyCommandTransport([.success(draft), .success(draft), .success(confirmed)])
        let model = await durableDetail(client(transport), store: store)
        let result = await model.confirm(); XCTAssertNotNil(result)
        XCTAssertTrue(model.canCancel); XCTAssertNil(model.commandOutcomeMessage)
        XCTAssertTrue(model.isCurrentSale(try XCTUnwrap(model.sale)))
        XCTAssertTrue(model.canPresentResult(from: model.accessGeneration))
    }
    func testJournalNativeFreshReadReauthorizesAfterCompletedCycle() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let confirmed = try confirmationReadData(changes: ["status": "confirmed"])
        let transport = DailyCommandTransport([.success(draft), .success(confirmed)])
        let model = await durableDetail(client(transport), store: store)
        try completeJournalCycle(store)
        try await assertJournalReadStale(model, transport: transport)
        await model.refresh()
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertTrue(model.canCancel); XCTAssertFalse(model.canConfirm)
        XCTAssertNil(model.commandOutcomeMessage); XCTAssertTrue(transport.writes.isEmpty)
    }
    func testJournalNativeInitialReadCannotPublishAcrossCompletedCycle() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server"), held = SalesOwnedCommandProbe()
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let transport = SalesOwnedCommandTransport(onRead: { try await held.value() }, onWrite: { draft })
        let repository = SalesAPIRepository(apiClient: transport, commandOutcomeStore: store)
        let model = SaleDetailViewModel(organizationId: organization, saleId: "sale", revisions: revisions,
            effectivePermissions: ["*"], salesRepository: repository, readBranchId: "branch").makeNativeReadModel()
        let load = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 2)
        try completeJournalCycle(store); held.resolve(.success(draft)); await load.value
        XCTAssertNil(model.sale); XCTAssertFalse(model.hasAuthorizedRead); XCTAssertFalse(model.canConfirm)
        XCTAssertTrue(model.infoMessage?.contains("Actualiza") == true); XCTAssertTrue(transport.writes.isEmpty)
    }
    func testJournalNativeReadAcrossPendingCompletionCannotPublish() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server"), owner = UUID(), held = SalesOwnedCommandProbe()
        try seedOutcome(store, owner: owner)
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let transport = SalesOwnedCommandTransport(onRead: { try await held.value() }, onWrite: { draft })
        let load = Task { await self.durableDetail(transport, store: store) }
        await fulfillment(of: [held.entered], timeout: 2)
        try store.complete(organizationId: organization, saleId: "sale", owner: owner)
        held.resolve(.success(draft)); let model = await load.value
        XCTAssertNil(model.sale); XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(transport.writes.isEmpty)
    }
    func testJournalNativePrefetchCannotDispatchAfterCompetingCompletedCycle() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let scenario = SalesOwnedCommandScenario(draft: draft, receipt: draft, hold: .contextRead)
        let transport = SalesOwnedCommandTransport(onRead: { try await scenario.read() }, onWrite: { try await scenario.write() })
        let model = await durableDetail(transport, store: store)
        let command = Task { await model.confirm() }; await fulfillment(of: [scenario.held.entered], timeout: 2)
        try completeJournalCycle(store); scenario.held.resolve(.success(draft)); let result = await command.value
        XCTAssertNil(result); XCTAssertTrue(transport.writes.isEmpty)
        XCTAssertFalse(store.isBlocked(organizationId: organization, saleId: "sale"))
        XCTAssertEqual(transport.requests.map(\.method), ["GET", "GET"])
    }
    func testJournalNativeDifferentStoreInstanceInvalidatesOldRead() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let transport = DailyCommandTransport([.success(draft)])
        let model = await durableDetail(client(transport), store: .init(directory: directory, namespace: "server"))
        try completeJournalCycle(.init(directory: directory, namespace: "server"))
        try await assertJournalReadStale(model, transport: transport)
    }
    func testJournalNativeUnrelatedSaleDoesNotInvalidateRead() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let transport = DailyCommandTransport([.success(try confirmationReadData(changes: ["status": "draft"]))])
        let model = await durableDetail(client(transport), store: store)
        try completeJournalCycle(store, saleId: "other-sale")
        XCTAssertTrue(model.canConfirm); XCTAssertTrue(model.canCancel); XCTAssertNil(model.commandOutcomeMessage)
        XCTAssertTrue(model.canPresentResult(from: model.accessGeneration))
    }
    func testJournalNativeRefreshDuringOwnWriteStillCannotCompleteLateResponse() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let confirmed = try confirmationReadData(changes: ["status": "confirmed"])
        let scenario = SalesOwnedCommandScenario(draft: draft, receipt: confirmed, hold: .commandWrite)
        let transport = SalesOwnedCommandTransport(onRead: { try await scenario.read() }, onWrite: { try await scenario.write() })
        let model = await durableDetail(transport, store: store)
        let command = Task { await model.confirm() }; await fulfillment(of: [scenario.held.entered], timeout: 2)
        await model.refresh(); scenario.held.resolve(.success(confirmed)); _ = await command.value
        XCTAssertTrue(store.isBlocked(organizationId: organization, saleId: "sale"))
        XCTAssertFalse(model.canConfirm); XCTAssertFalse(model.canCancel); XCTAssertNotNil(model.commandOutcomeMessage)
    }
    func testJournalNativeCompletedStampKeepsIdentityAndDoesNotReplay() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let draft = try confirmationReadData(changes: ["status": "draft"])
        let confirmed = try confirmationReadData(changes: ["status": "confirmed"])
        let transport = DailyCommandTransport([.success(draft), .success(draft), .success(confirmed)])
        let model = await durableDetail(client(transport), store: store); _ = await model.confirm()
        let entry = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: outcomeFile(directory))) as? [String: Any])
        XCTAssertEqual(entry["idempotencyKey"] as? String, transport.writes.first?.headers[BusinessHeaders.idempotencyKey])
        XCTAssertEqual(entry["completed"] as? Bool, true); XCTAssertEqual(transport.writes.count, 1)
        XCTAssertFalse(try XCTUnwrap(transport.writes.first).allowsAutomaticRetry)
    }
    func testJournalNativeCompletionMessageIsHiddenAfterContextRetirement() async throws {
        let directory = outcomeDirectory(); defer { try? FileManager.default.removeItem(at: directory) }
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "server")
        let transport = DailyCommandTransport([.success(try confirmationReadData(changes: ["status": "draft"]))])
        let model = await durableDetail(client(transport), store: store); try completeJournalCycle(store)
        XCTAssertNotNil(model.commandOutcomeMessage); model.invalidateContext()
        XCTAssertNil(model.commandOutcomeMessage); XCTAssertFalse(model.canConfirm)
    }
}

private final class DailyCommandTransport: APIClient, @unchecked Sendable {
    struct Request: Equatable {
        let method: String
        let path: String
        let query: [URLQueryItem]
        let headers: [String: String]
        let body: Data?
        let requiresAuth: Bool
        let allowsAutomaticRetry: Bool
    }
    private let lock = NSLock()
    private var pending: [Result<Data, Error>]
    private var recorded: [Request] = []
    init(_ pending: [Result<Data, Error>]) { self.pending = pending }
    var requests: [Request] { lock.lock(); defer { lock.unlock() }; return recorded }
    var writes: [Request] { requests.filter { $0.method != "GET" && $0.path != "/api/v1/business/sales/preview" } }
    private func next<Response: Decodable>(_ request: APIRequest<Response>) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        recorded.append(.init(method: request.method.rawValue, path: request.path, query: request.queryItems, headers: request.headers,
            body: request.body, requiresAuth: request.requiresAuth, allowsAutomaticRetry: request.allowsAutomaticRetry))
        guard !pending.isEmpty else { throw APIError.transport("Intento adicional inesperado") }
        return try pending.removeFirst().get()
    }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        try JSONDecoder.nexoDefault.decode(Response.self, from: next(request))
    }
}

private final class DailyCommandCatalog: CatalogRepository, @unchecked Sendable {
    func search(organizationId: String, branchId: String, activityId: String, catalogRevision: String, query: String, limit: Int) async throws -> CatalogSearchResponse {
        .init(items: [])
    }
}

@MainActor
private final class SalesRevisionConflictHeld {
    let entered = XCTestExpectation(description: "Escritura suspendida antes del conflicto")
    private var pending: CheckedContinuation<Data, Error>?
    private var result: Result<Data, APIError>?
    func value() async throws -> Data {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending = $0; entered.fulfill() }
    }
    func fail(_ error: APIError) {
        result = .failure(error); pending?.resume(throwing: error); pending = nil
    }
}

private final class SalesRevisionHeldTransport: APIClient, @unchecked Sendable {
    private let reader: DailyCommandTransport
    private let onWrite: @Sendable () async throws -> Data
    private let lock = NSLock()
    private var writes = 0
    init(read: Data, onWrite: @escaping @Sendable () async throws -> Data) {
        reader = DailyCommandTransport([.success(read)]); self.onWrite = onWrite
    }
    var writeCount: Int { lock.lock(); defer { lock.unlock() }; return writes }
    private func recordWrite() { lock.lock(); defer { lock.unlock() }; writes += 1 }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        if request.method.rawValue == "GET" { return try await reader.send(request) }
        recordWrite()
        let data = try await onWrite()
        return try JSONDecoder.nexoDefault.decode(Response.self, from: data)
    }
}

private final class SalesSnapshotInterceptingTransport: APIClient, @unchecked Sendable {
    private let inner: DailyCommandTransport
    private let beforeSend: @Sendable (String, String) async -> Void
    init(_ inner: DailyCommandTransport, beforeSend: @escaping @Sendable (String, String) async -> Void) {
        self.inner = inner; self.beforeSend = beforeSend
    }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        await beforeSend(request.method.rawValue, request.path)
        return try await inner.send(request)
    }
}

@MainActor
private final class SalesConfirmationHeldRead {
    let entered = XCTestExpectation(description: "Lectura de contexto de confirmación suspendida")
    private var initial: Data?
    private var pending: CheckedContinuation<Data, Error>?
    private var result: Result<Data, Error>?
    init(initial: Data? = nil) { self.initial = initial }
    func value() async throws -> Data {
        if let first = initial { initial = nil; return first }
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending = $0; entered.fulfill() }
    }
    func resolve(_ result: Result<Data, Error>) {
        self.result = result; pending?.resume(with: result); pending = nil
    }
}

private final class SalesConfirmationPrefetchTransport: APIClient, @unchecked Sendable {
    private let onRead: @Sendable () async throws -> Data
    private let writer: DailyCommandTransport
    private let lock = NSLock()
    private var reads = 0
    init(writeResponse: Data, onRead: @escaping @Sendable () async throws -> Data) {
        self.onRead = onRead; writer = DailyCommandTransport([.success(writeResponse)])
    }
    var readCount: Int { lock.lock(); defer { lock.unlock() }; return reads }
    var writeCount: Int { writer.writes.count }
    private func recordRead() { lock.lock(); defer { lock.unlock() }; reads += 1 }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        guard request.method.rawValue == "GET" else { return try await writer.send(request) }
        recordRead()
        let data = try await onRead()
        return try JSONDecoder.nexoDefault.decode(Response.self, from: data)
    }
}

@MainActor
private final class SalesOwnedCommandProbe {
    let entered = XCTestExpectation(description: "Comando nativo suspendido en transporte")
    private var continuation: CheckedContinuation<Data, Error>?
    private var result: Result<Data, Error>?
    private(set) var completedWhileCancelled = false
    func value() async throws -> Data {
        defer { completedWhileCancelled = Task.isCancelled }
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { continuation = $0; entered.fulfill() }
    }
    func resolve(_ result: Result<Data, Error>) {
        self.result = result; continuation?.resume(with: result); continuation = nil
    }
}

@MainActor
private final class SalesOwnedCommandScenario {
    enum Hold: Equatable { case contextRead, commandWrite, none }
    let held = SalesOwnedCommandProbe()
    let draft: Data
    let receipt: Data
    private let hold: Hold
    private var reads = 0
    init(draft: Data, receipt: Data, hold: Hold) {
        self.draft = draft; self.receipt = receipt; self.hold = hold
    }
    func read() async throws -> Data {
        reads += 1
        if reads == 2 && hold == .contextRead { return try await held.value() }
        return draft
    }
    func write() async throws -> Data {
        if hold == .commandWrite { return try await held.value() }
        return receipt
    }
}

private final class SalesOwnedCommandTransport: APIClient, @unchecked Sendable {
    private let onRead: @Sendable () async throws -> Data
    private let onWrite: @Sendable () async throws -> Data
    private let lock = NSLock()
    private var recorded: [DailyCommandTransport.Request] = []
    init(onRead: @escaping @Sendable () async throws -> Data, onWrite: @escaping @Sendable () async throws -> Data) {
        self.onRead = onRead; self.onWrite = onWrite
    }
    var requests: [DailyCommandTransport.Request] { lock.lock(); defer { lock.unlock() }; return recorded }
    var writes: [DailyCommandTransport.Request] { requests.filter { $0.method != "GET" } }
    private func record<Response: Decodable>(_ request: APIRequest<Response>) {
        lock.lock(); defer { lock.unlock() }
        recorded.append(.init(method: request.method.rawValue, path: request.path, query: request.queryItems,
            headers: request.headers, body: request.body, requiresAuth: request.requiresAuth, allowsAutomaticRetry: request.allowsAutomaticRetry))
    }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        record(request)
        let data: Data
        if request.method.rawValue == "GET" { data = try await onRead() }
        else { data = try await onWrite() }
        return try JSONDecoder.nexoDefault.decode(Response.self, from: data)
    }
}

@MainActor
private final class SalesConfirmationOwner {
    private(set) var current = true
    func retire() { current = false }
}

@MainActor
private final class SalesCommandDispatchMarker {
    private(set) var count = 0
    func mark() { count += 1 }
}
