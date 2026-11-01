import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessProformasCommandTransportTests: XCTestCase {
    private let revisions = BusinessRevisions(catalogRevision: "catalog", taxConfigurationRevision: "tax")
    private let identity = IdempotencyKey(rawValue: "proforma-fixture-command")
    private let offline = APIError.transport("Transporte de prueba interrumpido")
    private var policy: RetryPolicy {
        .init(maxAttempts: 3, baseDelayNanoseconds: 0, retryableStatusCodes: [408, 429, 500, 502, 503, 504])
    }
    private enum Command: CaseIterable, Equatable {
        case create, update, send, accept, reject, expire, revision, convert
        var path: String {
            switch self {
            case .create: return "/api/v1/business/proformas"
            case .update: return "/api/v1/business/proformas/pf"
            case .send: return "/api/v1/business/proformas/pf/send"
            case .accept: return "/api/v1/business/proformas/pf/accept"
            case .reject: return "/api/v1/business/proformas/pf/reject"
            case .expire: return "/api/v1/business/proformas/pf/expire"
            case .revision: return "/api/v1/business/proformas/pf/revision"
            case .convert: return "/api/v1/business/proformas/pf/convert-to-sale"
            }
        }
    }
    private var lines: [BusinessProformaLineInput] {
        [.init(productId: "product", sku: "sku", displayName: "Producto", quantity: "1", unitPrice: "12.00")]
    }
    private var createBody: CreateBusinessProformaRequest {
        .init(branchId: "branch", activityId: "activity", customerId: "customer", customerSnapshot: nil,
              issueDate: "2026-09-13", validUntil: "2026-10-01", currency: "USD", lines: lines,
              notes: "Notas", terms: "Términos", sourceContext: "business")
    }
    private var updateBody: UpdateDraftBusinessProformaRequest {
        .init(customerId: "customer", customerSnapshot: nil, validUntil: "2026-10-01", currency: "USD",
              lines: lines, notes: "Notas", terms: "Términos", sourceContext: "business")
    }
    private var revisionBody: CreateBusinessProformaRevisionRequest {
        .init(validUntil: "2026-10-01", lines: lines, notes: "Notas", terms: "Términos", reason: "Revisión")
    }
    private func repository(_ transport: ProformaCommandTransport) -> BusinessProformasAPIRepository {
        .init(apiClient: RetryingAPIClient(wrapping: transport, policy: policy))
    }
    private func invoke(_ command: Command, on repo: BusinessProformasAPIRepository) async throws -> String {
        switch command {
        case .create:
            return try await repo.createProforma(organizationId: "org", revisions: revisions,
                idempotencyKey: identity, request: createBody).id
        case .update:
            return try await repo.updateDraft(organizationId: "org", proformaId: "pf", revisions: revisions,
                idempotencyKey: identity, request: updateBody).id
        case .send:
            return try await repo.send(organizationId: "org", proformaId: "pf", revisions: revisions, idempotencyKey: identity).id
        case .accept:
            return try await repo.accept(organizationId: "org", proformaId: "pf", revisions: revisions, idempotencyKey: identity).id
        case .reject:
            return try await repo.reject(organizationId: "org", proformaId: "pf", revisions: revisions,
                idempotencyKey: identity, reason: "Rechazo").id
        case .expire:
            return try await repo.expire(organizationId: "org", proformaId: "pf", revisions: revisions, idempotencyKey: identity).id
        case .revision:
            return try await repo.createRevision(organizationId: "org", proformaId: "pf", revisions: revisions,
                idempotencyKey: identity, request: revisionBody).id
        case .convert:
            return try await repo.convertToSale(organizationId: "org", proformaId: "pf", revisions: revisions,
                idempotencyKey: identity).saleId
        }
    }
    private func response(_ command: Command) throws -> Data {
        if command == .convert { return Data(#"{"saleId":"sale","wasAlreadyConverted":false,"calledSri":false}"#.utf8) }
        return try rowData()
    }
    private func rowData() throws -> Data {
        let value: [String: Any] = [
            "id": "pf", "organizationId": "org", "branchId": "branch", "activityId": "activity",
            "status": "DRAFT", "proformaNumber": "PF-1", "issueDate": "2026-09-13", "currency": "USD",
            "customerId": "customer", "customerSnapshot": ["customerId": "customer", "displayName": "Cliente"],
            "lines": [["lineId": "line", "productId": "product", "displayName": "Producto", "quantity": "1",
                "unitPrice": "12.00", "rawSubtotal": "12.00", "discountAmount": "0.00", "netSubtotal": "12.00",
                "taxAmount": "0.00", "grandTotal": "12.00"]],
            "totals": ["subtotal": "12.00", "discountTotal": "0.00", "taxTotal": "0.00", "grandTotal": "12.00"]
        ]
        return try JSONSerialization.data(withJSONObject: value)
    }
    private func assertRequest(_ request: ProformaCommandTransport.Request, command: Command,
                               file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(request.path, command.path, file: file, line: line)
        XCTAssertEqual(request.method, command == .update ? "PUT" : "POST", file: file, line: line)
        XCTAssertTrue(request.requiresAuth, file: file, line: line)
        XCTAssertTrue(request.query.isEmpty, file: file, line: line)
        var expected = revisions.headers
        expected[BusinessHeaders.organizationId] = "org"
        expected[BusinessHeaders.idempotencyKey] = identity.rawValue
        if command == .create {
            expected[BusinessHeaders.branchId] = "branch"
            expected[BusinessHeaders.activityId] = "activity"
        }
        let body: Data?
        switch command {
        case .create: body = try JSONEncoder.nexoDefault.encode(createBody)
        case .update: body = try JSONEncoder.nexoDefault.encode(updateBody)
        case .reject: body = try JSONEncoder.nexoDefault.encode(ChangeBusinessProformaStatusRequest(reason: "Rechazo"))
        case .revision: body = try JSONEncoder.nexoDefault.encode(revisionBody)
        case .convert: body = try JSONEncoder.nexoDefault.encode(ConvertBusinessProformaToSaleRequest(idempotencyKey: identity.rawValue))
        case .send, .accept, .expire: body = nil
        }
        if let body {
            expected["Content-Type"] = "application/json"
            let actualObject = try JSONSerialization.jsonObject(with: XCTUnwrap(request.body)) as? NSDictionary
            let expectedObject = try JSONSerialization.jsonObject(with: body) as? NSDictionary
            XCTAssertEqual(actualObject, expectedObject, file: file, line: line)
        } else { XCTAssertNil(request.body, file: file, line: line) }
        XCTAssertEqual(request.headers, expected, file: file, line: line)
    }
    private func assertNoReplay(_ command: Command, file: StaticString = #filePath, line: UInt = #line) async throws {
        let failures = [offline] + [408, 429, 500, 502, 503, 504].map {
            APIError.server(statusCode: $0, code: "TEMPORARY_FAILURE", message: "Interrumpido", requestId: nil)
        }
        for failure in failures {
            // A second attempt would succeed: it must not conceal the first uncertain result.
            let transport = ProformaCommandTransport([.failure(failure), .success(try response(command))])
            do { _ = try await invoke(command, on: repository(transport)); XCTFail("La escritura se repitió", file: file, line: line) }
            catch { XCTAssertEqual(error as? APIError, failure, file: file, line: line) }
            XCTAssertEqual(transport.requests.count, 1, file: file, line: line)
            try assertRequest(XCTUnwrap(transport.requests.first), command: command, file: file, line: line)
        }
    }

    func testCreateDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.create) }
    func testUpdateDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.update) }
    func testSendDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.send) }
    func testAcceptDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.accept) }
    func testRejectDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.reject) }
    func testExpireDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.expire) }
    func testRevisionDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.revision) }
    func testConversionDoesNotReplayTransportOrRetryableHttpFailures() async throws { try await assertNoReplay(.convert) }

    func testSuccessfulCommandsStillSendOnceWithUnchangedWireContracts() async throws {
        for command in Command.allCases {
            let transport = ProformaCommandTransport([.success(try response(command))])
            let value = try await invoke(command, on: repository(transport))
            XCTAssertEqual(value, command == .convert ? "sale" : "pf")
            XCTAssertEqual(transport.requests.count, 1)
            try assertRequest(XCTUnwrap(transport.requests.first), command: command)
        }
    }
    func testListReadRetainsRetriesAndScopeFilters() async throws {
        let transport = ProformaCommandTransport([.failure(offline), .success(Data("[]".utf8))])
        let result = try await repository(transport).listProformas(organizationId: "org", branchId: "branch",
            revisions: revisions, status: .draft, search: "  Cliente  ", limit: 17)
        XCTAssertTrue(result.isEmpty); XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(transport.requests.first, transport.requests.last)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.method, "GET"); XCTAssertEqual(request.path, "/api/v1/business/proformas")
        XCTAssertEqual(request.query, [URLQueryItem(name: "branchId", value: "branch"), URLQueryItem(name: "limit", value: "17"),
            URLQueryItem(name: "status", value: "DRAFT"), URLQueryItem(name: "search", value: "Cliente")])
        XCTAssertEqual(request.headers[BusinessHeaders.branchId], "branch")
        XCTAssertEqual(request.headers[BusinessHeaders.organizationId], "org")
    }
    func testDetailReadRetainsRetriesAndIdentity() async throws {
        let temporary = APIError.server(statusCode: 503, code: nil, message: "Interrumpido", requestId: nil)
        let transport = ProformaCommandTransport([.failure(temporary), .success(try rowData())])
        let result = try await repository(transport).getProforma(organizationId: "org", proformaId: "pf")
        XCTAssertEqual(result.id, "pf"); XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(transport.requests.first, transport.requests.last)
        XCTAssertEqual(transport.requests.first?.path, "/api/v1/business/proformas/pf")
        XCTAssertEqual(transport.requests.first?.headers, [BusinessHeaders.organizationId: "org"])
    }
    func testDocumentReadRetainsDataRetriesAndCreatesOnlyItsResult() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = Data("<html>Proforma de prueba</html>".utf8)
        let transport = ProformaCommandTransport([.failure(offline), .success(html)])
        let repo = BusinessProformasAPIRepository(apiClient: RetryingAPIClient(wrapping: transport, policy: policy), documentsDirectory: folder)
        let result = try await repo.downloadDocumentHtml(organizationId: "org", proformaId: "pf")
        XCTAssertEqual(transport.requests.count, 2); XCTAssertEqual(transport.requests.first, transport.requests.last)
        XCTAssertEqual(transport.requests.first?.path, "/api/v1/business/proformas/pf/document.html")
        XCTAssertEqual(try Data(contentsOf: result.localURL), html)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
    }
    func testReadRetryBudgetIsStillEnforced() async throws {
        let transport = ProformaCommandTransport(Array(repeating: .failure(offline), count: 4))
        do { _ = try await repository(transport).getProforma(organizationId: "org", proformaId: "pf"); XCTFail("Lectura inesperada") }
        catch { XCTAssertEqual(error as? APIError, offline) }
        XCTAssertEqual(transport.requests.count, policy.maxAttempts)
    }
    func testOptOutAlsoPreventsDataTransportReplay() async throws {
        let transport = ProformaCommandTransport([.failure(offline), .success(Data())])
        let client = RetryingAPIClient(wrapping: transport, policy: policy)
        do { _ = try await client.sendData(APIRequest<EmptyResponse>(method: .post, path: "/fixture", allowsAutomaticRetry: false)); XCTFail("Descarga repetida") }
        catch { XCTAssertEqual(error as? APIError, offline) }
        XCTAssertEqual(transport.requests.count, 1)
    }
    func testNestedRetryClientsCannotReplayAnOptedOutCommand() async throws {
        let transport = ProformaCommandTransport([.failure(offline), .success(try rowData())])
        let inner = RetryingAPIClient(wrapping: transport, policy: policy)
        let repo = BusinessProformasAPIRepository(apiClient: RetryingAPIClient(wrapping: inner, policy: policy))
        do { _ = try await invoke(.create, on: repo); XCTFail("Escritura repetida") }
        catch { XCTAssertEqual(error as? APIError, offline) }
        XCTAssertEqual(transport.requests.count, 1)
    }
    func testCommandOptOutDoesNotDisableLaterReadsOnSharedClient() async throws {
        let transport = ProformaCommandTransport([.failure(offline), .failure(offline), .success(try rowData())])
        let repo = repository(transport)
        do { _ = try await invoke(.send, on: repo); XCTFail("Escritura repetida") }
        catch { XCTAssertEqual(error as? APIError, offline) }
        let row = try await repo.getProforma(organizationId: "org", proformaId: "pf")
        XCTAssertEqual(row.id, "pf"); XCTAssertEqual(transport.requests.map(\.method), ["POST", "GET", "GET"])
    }
    func testExistingRequestsOutsideProformasKeepTheirClientPolicy() async throws {
        let transport = ProformaCommandTransport([.failure(offline), .success(Data("{}".utf8))])
        let client = RetryingAPIClient(wrapping: transport, policy: policy)
        let request = try APIRequest<EmptyResponse>.json(method: .post, path: "/fixture/retained-policy",
            body: ["quantity": 1], headers: ["Fixture": "retained"], requiresAuth: false)
        _ = try await client.send(request)
        XCTAssertEqual(transport.requests.count, 2); XCTAssertEqual(transport.requests.first, transport.requests.last)
        XCTAssertEqual(transport.requests.first?.requiresAuth, false)
    }
    func testRejectedCommandsPreserveOriginalFailureWithoutReplay() async throws {
        for code in [401, 403, 409, 422] {
            let failure = APIError.server(statusCode: code, code: "COMMAND_REJECTED", message: "Restringido", requestId: nil)
            let transport = ProformaCommandTransport([.failure(failure), .success(try rowData())])
            do { _ = try await invoke(.update, on: repository(transport)); XCTFail("Escritura repetida") }
            catch { XCTAssertEqual(error as? APIError, failure) }
            XCTAssertEqual(transport.requests.count, 1)
        }
    }
    func testIncompleteResponsesRemainErrorsWithoutAnotherSend() async throws {
        for failure in [APIError.emptyResponse, .decodingFailed("Respuesta incompleta")] {
            let transport = ProformaCommandTransport([.failure(failure), .success(try rowData())])
            do { _ = try await invoke(.create, on: repository(transport)); XCTFail("Escritura repetida") }
            catch { XCTAssertEqual(error as? APIError, failure) }
            XCTAssertEqual(transport.requests.count, 1)
        }
    }
    func testForbiddenConversionReceiptIsStillRejectedWithoutReplay() async throws {
        let transport = ProformaCommandTransport([.success(Data(#"{"saleId":"sale","calledSri":true}"#.utf8))])
        do { _ = try await invoke(.convert, on: repository(transport)); XCTFail("Recibo inválido aceptado") }
        catch { guard let apiError = error as? APIError, case .transport = apiError else { return XCTFail("Error inesperado") } }
        XCTAssertEqual(transport.requests.count, 1)
    }
    func testNativeCreateKeepsUncertaintyAfterSingleTransportAttempt() async throws {
        let transport = ProformaCommandTransport([.failure(offline), .success(try rowData())])
        let model = BusinessProformaFormViewModel(mode: .create, organizationId: "org", branchId: "branch",
            activityId: "activity", revisions: revisions, effectivePermissions: ["*"],
            proformasRepository: repository(transport), productsRepository: PreviewProductsRepository()).makeNativeFormModel()
        await model.resume()
        model.selectCustomer(.init(id: "customer", displayName: "Cliente", identificationType: .cedula, identificationNumber: "test"))
        let row = try JSONDecoder.nexoDefault.decode(BusinessProforma.self, from: rowData())
        model.lines = row.lines.map(BusinessProformaLineDraft.init(line:))
        XCTAssertTrue(model.canSave)
        let first = await model.save(); XCTAssertNil(first); XCTAssertTrue(model.hasUnconfirmedSave)
        XCTAssertFalse(model.isWritePending); XCTAssertFalse(model.canSave)
        model.suspend(); await model.resume()
        let second = await model.save(); XCTAssertNil(second); XCTAssertTrue(model.hasUnconfirmedSave)
        XCTAssertEqual(transport.requests.count, 1)
    }
    func testNativeDetailKeepsUncertaintyAfterSingleTransportAttempt() async throws {
        let transport = ProformaCommandTransport([.success(try rowData()), .failure(offline), .success(try rowData())])
        let model = BusinessProformaDetailViewModel(organizationId: "org", proformaId: "pf", revisions: revisions,
            effectivePermissions: ["*"], repository: repository(transport), readBranchId: "branch",
            readActivityId: "activity").makeNativeDetailModel()
        await model.resume(); XCTAssertTrue(model.canSend)
        await model.send(); XCTAssertTrue(model.hasUnconfirmedCommand); XCTAssertFalse(model.isWritePending)
        await model.send(); XCTAssertEqual(transport.requests.map(\.method), ["GET", "POST"])
        XCTAssertFalse(model.canSend)
    }
}

private final class ProformaCommandTransport: APIDataClient, @unchecked Sendable {
    struct Request: Equatable {
        let method: String
        let path: String
        let query: [URLQueryItem]
        let headers: [String: String]
        let body: Data?
        let requiresAuth: Bool
    }
    private let lock = NSLock()
    private var pending: [Result<Data, APIError>]
    private var recorded: [Request] = []
    init(_ pending: [Result<Data, APIError>]) { self.pending = pending }
    var requests: [Request] {
        lock.lock(); defer { lock.unlock() }; return recorded
    }
    private func next<Response: Decodable>(_ request: APIRequest<Response>) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        recorded.append(.init(method: request.method.rawValue, path: request.path, query: request.queryItems,
                              headers: request.headers, body: request.body, requiresAuth: request.requiresAuth))
        guard !pending.isEmpty else { throw APIError.transport("Intento adicional inesperado") }
        return try pending.removeFirst().get()
    }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        try JSONDecoder.nexoDefault.decode(Response.self, from: next(request))
    }
    func sendData(_ request: APIRequest<EmptyResponse>) async throws -> APIDataResponse {
        .init(data: try next(request), statusCode: 200, headers: ["Content-Type": "text/html"])
    }
}

@MainActor
final class BusinessProformasJournalTests: XCTestCase {
    private let revisions = BusinessRevisions(catalogRevision: "catalog", taxConfigurationRevision: "tax")
    private let denied = APIError.server(statusCode: 403, code: nil, message: "Privado", requestId: nil)
    private let offline = APIError.transport("Privado")
    private let operations = ["create", "update", "send", "accept", "reject", "expire", "revision", "convert"]

    private func journal() throws -> (SaleCommandOutcomeStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return (SaleCommandOutcomeStore(directory: directory, namespace: "proforma-tests"), directory)
    }
    private func journalFile(_ directory: URL) throws -> URL {
        try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first { $0.pathExtension == "json" })
    }
    private func journalRecord(_ directory: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journalFile(directory))) as? [String: Any])
    }
    private func cycle(_ store: SaleCommandOutcomeStore, complete: Bool = true, org: String = "org") throws {
        let snapshot = try store.proformaSnapshot(organizationId: org), owner = UUID()
        try store.beginProforma(organizationId: org, owner: owner, command: .send, proformaId: "pf",
            idempotencyKey: .init(rawValue: UUID().uuidString), expectedSnapshot: snapshot)
        if complete { try store.completeProforma(organizationId: org, owner: owner) }
    }
    private func detail(_ repo: ProformaJournalRepository, permissions: Set<String> = ["*"],
                        current: @escaping () -> Bool = { true }) -> BusinessProformaDetailViewModel {
        BusinessProformaDetailViewModel(organizationId: "org", proformaId: repo.row.id, revisions: revisions,
            initialProforma: repo.row, effectivePermissions: permissions, repository: repo,
            isContextCurrent: current).makeNativeDetailModel()
    }
    private func form(_ repo: ProformaJournalRepository, edit: Bool = false,
                      permissions: Set<String> = ["*"]) -> BusinessProformaFormViewModel {
        BusinessProformaFormViewModel(mode: edit ? .edit(repo.row) : .create, organizationId: "org",
            branchId: "branch", activityId: "activity", revisions: revisions, effectivePermissions: permissions,
            proformasRepository: repo, productsRepository: PreviewProductsRepository()).makeNativeFormModel()
    }
    private func fill(_ model: BusinessProformaFormViewModel, _ repo: ProformaJournalRepository) {
        model.selectCustomer(.init(id: "customer", displayName: "Cliente", identificationType: .cedula, identificationNumber: "test"))
        model.lines = repo.row.lines.map(BusinessProformaLineDraft.init(line:))
        model.notes = "Antes"; model.validUntil = "2026-10-01"
    }
    private func invoke(_ name: String, _ repo: ProformaJournalRepository) async throws -> Bool {
        repo.row = try ProformaJournalFixture.row(status: name == "convert" ? .accepted : ["accept", "reject", "expire", "revision"].contains(name) ? .sent : .draft)
        if name == "create" || name == "update" {
            let value = form(repo, edit: name == "update"); await value.resume(); fill(value, repo)
            return await value.save() != nil
        }
        let value = detail(repo); await value.resume(); let count = repo.keys.count
        switch name {
        case "send": await value.send()
        case "accept": await value.accept()
        case "reject": value.rejectionReason = "Razón"; await value.reject()
        case "expire": await value.expire()
        case "revision": value.revisionReason = "Razón"; await value.createRevision()
        default: return await value.convertToSale() != nil
        }
        return repo.keys.count == count + 1 && !value.hasUnconfirmedCommand && !value.hasPendingJournal
    }

    func testAllEightOperationsPersistExactKeyAndScopeBeforeDispatch() async throws {
        for name in operations {
            let (store, directory) = try journal(), repo = try ProformaJournalRepository()
            repo.commandOutcomeStore = store
            repo.beforeAction = { action, key in
                let entry = try self.journalRecord(directory)
                XCTAssertEqual(entry["command"] as? String, action)
                XCTAssertEqual(entry["idempotencyKey"] as? String, key.rawValue)
                XCTAssertEqual(entry["completed"] as? Bool, false)
                XCTAssertEqual(entry["proformaId"] as? String, action == "create" ? nil : "pf")
                XCTAssertTrue(try store.proformaSnapshot(organizationId: "org").isPending)
            }
            let result = try await invoke(name, repo); XCTAssertTrue(result, name)
            XCTAssertEqual(repo.actions, [name]); XCTAssertFalse(store.isProformaBlocked(organizationId: "org"))
            XCTAssertEqual(try journalRecord(directory)["completed"] as? Bool, true)
        }
    }
    func testAllEightTransportFailuresSurviveNewModelAndStore() async throws {
        for name in operations {
            let (store, directory) = try journal(), repo = try ProformaJournalRepository()
            repo.commandOutcomeStore = store; repo.actionError = offline
            let result = try await invoke(name, repo); XCTAssertFalse(result, name)
            let restored = try ProformaJournalRepository()
            restored.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "proforma-tests")
            let reopened = try await invoke(name, restored); XCTAssertFalse(reopened, name)
            XCTAssertEqual(repo.actions, [name]); XCTAssertTrue(restored.actions.isEmpty)
            XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
        }
    }
    func testHttpFailuresNeverReplayOrUseConflictGetAsConfirmation() async throws {
        for name in operations {
            for code in [400, 401, 403, 409, 429, 500, 503] {
                let (store, _) = try journal(), repo = try ProformaJournalRepository()
                repo.commandOutcomeStore = store
                repo.actionError = .server(statusCode: code, code: nil, message: "Privado", requestId: nil)
                let result = try await invoke(name, repo); XCTAssertFalse(result, "\(name) \(code)")
                XCTAssertEqual(repo.actions, [name]); XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
                XCTAssertEqual(repo.getCalls, name == "create" ? 0 : 1)
            }
        }
    }
    func testPendingOrganizationBlocksAllEightOtherOperations() async throws {
        let (store, _) = try journal(); try cycle(store, complete: false)
        for name in operations {
            let repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
            let result = try await invoke(name, repo); XCTAssertFalse(result, name); XCTAssertTrue(repo.actions.isEmpty)
        }
    }
    func testHeldDetailWriteBlocksSecondInstanceWithoutRetiringOwner() async throws {
        let (store, directory) = try journal(), repo = try ProformaJournalRepository()
        repo.commandOutcomeStore = store; let value = detail(repo); await value.resume()
        let held = ProformaJournalHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await value.send() }; await fulfillment(of: [held.entered], timeout: 3)
        let other = try ProformaJournalRepository(); other.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "proforma-tests")
        let second = detail(other); await second.resume(); await second.send()
        XCTAssertTrue(value.isWritePending); XCTAssertTrue(other.actions.isEmpty)
        held.resolve(try ProformaJournalFixture.row(status: .sent)); await task.value
        XCTAssertEqual(value.proforma?.status, .sent); XCTAssertFalse(store.isProformaBlocked(organizationId: "org"))
        XCTAssertFalse(second.canSend); await second.refresh(); XCTAssertTrue(second.canSend)
    }
    func testHeldFormWriteBlocksSecondFormAndKeepsOwnReceiptDelivery() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = form(repo); await value.resume(); fill(value, repo)
        let generation = value.accessGeneration, held = ProformaJournalHeld<BusinessProforma>()
        repo.actionHandler = { _ in try await held.value() }
        let task = Task { await value.save() }; await fulfillment(of: [held.entered], timeout: 3)
        let second = form(repo); await second.resume(); fill(second, repo); let blocked = await second.save()
        XCTAssertNil(blocked); XCTAssertTrue(value.isWritePending); XCTAssertEqual(repo.actions, ["create"])
        held.resolve(repo.row); let saved = await task.value; let result = try XCTUnwrap(saved)
        XCTAssertTrue(value.canDeliverSaved(result, generation: generation)); XCTAssertFalse(second.canSave)
    }
    func testCreationChildClaimDoesNotRevokeItsListParent() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let list = BusinessProformasViewModel(organizationId: "org", branchId: "branch", activityId: "activity",
            revisions: revisions, effectivePermissions: ["*"], repository: repo).makeNativeProformasModel()
        await list.resume(); let generation = list.accessGeneration
        let seed = try XCTUnwrap(list.makeCreationFormModel(productsRepository: PreviewProductsRepository()))
        let value = seed.makeNativeFormModel(); await value.resume(); fill(value, repo)
        repo.beforeAction = { _, _ in XCTAssertTrue(list.hasAuthorizedRead); XCTAssertTrue(value.contextIsCurrent) }
        let saved = await value.save(); let result = try XCTUnwrap(saved)
        XCTAssertTrue(list.canAcceptCreated(result, generation: generation)); XCTAssertFalse(store.isProformaBlocked(organizationId: "org"))
    }
    func testEditChildClaimDoesNotRevokeItsDetailParent() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let parent = detail(repo); await parent.resume(); let generation = parent.accessGeneration
        let seed = try XCTUnwrap(parent.makeEditFormModel(productsRepository: PreviewProductsRepository()))
        let value = seed.makeNativeFormModel(); await value.resume()
        repo.beforeAction = { _, _ in XCTAssertTrue(parent.hasAuthorizedRead); XCTAssertTrue(value.contextIsCurrent) }
        let saved = await value.save(); let result = try XCTUnwrap(saved)
        XCTAssertTrue(parent.canAcceptEdited(result, generation: generation)); XCTAssertFalse(store.isProformaBlocked(organizationId: "org"))
    }
    func testSendAcceptConvertChainUsesThreeDistinctOwnedClaims() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = detail(repo); await value.resume(); var owners: [UUID] = []
        repo.beforeAction = { _, _ in owners.append(try XCTUnwrap(store.proformaSnapshot(organizationId: "org").owner)) }
        let result = await value.acceptAndConvertToSale(); XCTAssertEqual(result, "sale")
        XCTAssertEqual(repo.actions, ["send", "accept", "convert"]); XCTAssertEqual(Set(owners).count, 3)
        XCTAssertEqual(Set(repo.keys).count, 3); XCTAssertFalse(store.isProformaBlocked(organizationId: "org"))
    }
    func testFailedChainStopsBeforeConversionAndRetainsPendingAccept() async throws {
        let (store, directory) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = detail(repo); await value.resume()
        repo.beforeAction = { name, _ in if name == "accept" { throw self.offline } }
        let result = await value.acceptAndConvertToSale(); XCTAssertNil(result)
        XCTAssertEqual(repo.actions, ["send", "accept"])
        XCTAssertEqual(try journalRecord(directory)["command"] as? String, "accept")
        await value.refresh(); let retry = await value.acceptAndConvertToSale(); XCTAssertNil(retry)
        XCTAssertEqual(repo.actions, ["send", "accept"]); XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
    }
    func testRevisionCompletesOriginalScopeAndCanSendReturnedDraft() async throws {
        let (store, directory) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        repo.row = try ProformaJournalFixture.row(status: .sent); let value = detail(repo); await value.resume()
        value.revisionReason = "Nueva versión"; await value.createRevision()
        XCTAssertEqual(value.proformaId, "pf-revision"); XCTAssertEqual(try journalRecord(directory)["proformaId"] as? String, "pf")
        await value.send(); XCTAssertEqual(repo.actions, ["revision", "send"])
        XCTAssertEqual(try journalRecord(directory)["proformaId"] as? String, "pf-revision")
    }
    func testCompletedCycleDuringDetailGetCannotAuthorizeWrite() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = detail(repo), held = ProformaJournalHeld<BusinessProforma>()
        repo.getHandler = { try await held.value() }; let task = Task { await value.resume() }
        await fulfillment(of: [held.entered], timeout: 3); try cycle(store); held.resolve(repo.row); await task.value
        XCTAssertFalse(value.hasAuthorizedRead); await value.send(); XCTAssertTrue(repo.actions.isEmpty)
    }
    func testCompletedCycleDuringEditGetCannotAuthorizeSave() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = form(repo, edit: true), held = ProformaJournalHeld<BusinessProforma>()
        repo.getHandler = { try await held.value() }; let task = Task { await value.resume() }
        await fulfillment(of: [held.entered], timeout: 3); try cycle(store); held.resolve(repo.row); await task.value
        XCTAssertFalse(value.hasCurrentAccess); let saved = await value.save(); XCTAssertNil(saved); XCTAssertTrue(repo.actions.isEmpty)
    }
    func testLateReadDenialAfterJournalCycleCannotRevokeAccess() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = detail(repo), held = ProformaJournalHeld<BusinessProforma>()
        repo.getHandler = { try await held.value() }; let task = Task { await value.resume() }
        await fulfillment(of: [held.entered], timeout: 3); try cycle(store); held.fail(denied); await task.value
        XCTAssertFalse(value.isAccessDenied); XCTAssertFalse(value.hasAuthorizedRead)
    }
    func testCompletedCycleInvalidatesAlreadyAuthorizedDraftWithoutPost() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = form(repo); await value.resume(); fill(value, repo); try cycle(store)
        XCTAssertFalse(value.canSave); let result = await value.save(); XCTAssertNil(result); XCTAssertTrue(repo.actions.isEmpty)
    }
    func testCompletedCycleRequiresFreshDetailReadBeforeAnotherCommand() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = detail(repo); await value.resume(); try cycle(store); await value.send()
        XCTAssertTrue(repo.actions.isEmpty); await value.refresh(); await value.send(); XCTAssertEqual(repo.actions, ["send"])
    }
    func testCompletedCreationAllowsNewFormButNeverResubmitsCompletedForm() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = form(repo); await value.resume(); fill(value, repo)
        let first = await value.save(), again = await value.save(); XCTAssertNotNil(first); XCTAssertNil(again)
        let other = form(repo); await other.resume(); fill(other, repo); let next = await other.save()
        XCTAssertNotNil(next); XCTAssertEqual(repo.actions, ["create", "create"]); XCTAssertEqual(Set(repo.keys).count, 2)
    }
    func testRetiredDetailSuccessCannotCompleteItsClaim() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = detail(repo); await value.resume(); let held = ProformaJournalHeld<BusinessProforma>()
        repo.actionHandler = { _ in try await held.value() }; let task = Task { await value.send() }
        await fulfillment(of: [held.entered], timeout: 3); value.suspend(); await value.resume()
        XCTAssertTrue(value.isWritePending); held.resolve(try ProformaJournalFixture.row(status: .sent)); await task.value
        XCTAssertTrue(store.isProformaBlocked(organizationId: "org")); XCTAssertTrue(value.hasUnconfirmedCommand)
    }
    func testRetiredFormSuccessCannotCompleteItsClaim() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = form(repo); await value.resume(); fill(value, repo); let held = ProformaJournalHeld<BusinessProforma>()
        repo.actionHandler = { _ in try await held.value() }; let task = Task { await value.save() }
        await fulfillment(of: [held.entered], timeout: 3); value.suspend(); await value.resume()
        XCTAssertTrue(value.isWritePending); held.resolve(repo.row); let result = await task.value; XCTAssertNil(result)
        XCTAssertTrue(store.isProformaBlocked(organizationId: "org")); XCTAssertTrue(value.hasUnconfirmedSave)
    }
    func testCancelledTaskCannotCompleteEvenWhenTransportReturnsSuccess() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = detail(repo); await value.resume(); let held = ProformaJournalHeld<BusinessProforma>()
        repo.actionHandler = { _ in try await held.value() }; let task = Task { await value.send() }
        await fulfillment(of: [held.entered], timeout: 3); task.cancel()
        held.resolve(try ProformaJournalFixture.row(status: .sent)); await task.value
        XCTAssertTrue(store.isProformaBlocked(organizationId: "org")); XCTAssertTrue(value.hasUnconfirmedCommand)
    }
    func testForeignOwnerCannotBeCompletedByOldResponse() async throws {
        let (store, directory) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let owner = UUID(); repo.beforeAction = { _, _ in
            var entry = try self.journalRecord(directory); entry["owner"] = owner.uuidString
            try JSONSerialization.data(withJSONObject: entry).write(to: self.journalFile(directory), options: .atomic)
        }
        let result = try await invoke("send", repo); XCTAssertFalse(result)
        XCTAssertEqual(try store.proformaSnapshot(organizationId: "org").owner, owner)
        XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
    }
    func testRepositoryStoreReplacementCannotCompletePreviousStore() async throws {
        for drop in [false, true] {
            let (store, directory) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
            repo.beforeAction = { _, _ in repo.commandOutcomeStore = drop ? nil : SaleCommandOutcomeStore(directory: directory, namespace: "proforma-tests") }
            let result = try await invoke("send", repo); XCTAssertFalse(result)
            XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
        }
    }
    func testUnavailableStoragePreventsAllEightCommands() async throws {
        for name in operations {
            let repo = try ProformaJournalRepository(); repo.commandOutcomeStore = SaleCommandOutcomeStore(directory: nil, namespace: "proforma-tests")
            let result = try await invoke(name, repo); XCTAssertFalse(result); XCTAssertTrue(repo.actions.isEmpty)
        }
    }
    func testInvalidRecordFormatCommandAndResourceBlockAllWrites() async throws {
        for pair in [("format", "999"), ("command", "unknown"), ("proformaId", " "), ("scope", "wrong")] {
            let (store, directory) = try journal(); try cycle(store)
            var entry = try journalRecord(directory)
            if pair.0 == "format" { entry[pair.0] = 999 } else { entry[pair.0] = pair.1 }
            try JSONSerialization.data(withJSONObject: entry).write(to: journalFile(directory), options: .atomic)
            let repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
            let result = try await invoke("send", repo); XCTAssertFalse(result); XCTAssertTrue(repo.actions.isEmpty)
            XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
        }
    }
    func testStorageFailureAfterReadPreventsDispatch() async throws {
        let (store, directory) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = detail(repo); await value.resume()
        try FileManager.default.removeItem(at: directory); try Data("file".utf8).write(to: directory)
        await value.send(); XCTAssertTrue(repo.actions.isEmpty); XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
    }
    func testCorruptionDuringCommandPreventsCompletionAndPublication() async throws {
        let (store, directory) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        repo.beforeAction = { _, _ in try Data("broken".utf8).write(to: self.journalFile(directory), options: .atomic) }
        let result = try await invoke("update", repo); XCTAssertFalse(result)
        XCTAssertTrue(store.isProformaBlocked(organizationId: "org")); XCTAssertEqual(repo.actions, ["update"])
    }
    func testAlreadyConvertedProjectionCannotResolveOwnCommand() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        repo.conversion = try ProformaJournalFixture.conversion(replayed: true)
        let result = try await invoke("convert", repo); XCTAssertFalse(result); XCTAssertEqual(repo.getCalls, 1)
        XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
    }
    func testConversionVerificationRequiresExactScopeSaleAndConvertedStatus() async throws {
        for wrong in [try ProformaJournalFixture.row(org: "other", status: .converted, saleId: "sale"),
                      try ProformaJournalFixture.row(status: .converted, saleId: "other"),
                      try ProformaJournalFixture.row(status: .accepted, saleId: "sale")] {
            let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
            repo.afterConversion = { repo.row = wrong }
            let result = try await invoke("convert", repo); XCTAssertFalse(result)
            XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
        }
    }
    func testPendingConversionRemainsLockedWhileVerificationGetIsHeld() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        repo.row = try ProformaJournalFixture.row(status: .accepted); let value = detail(repo); await value.resume()
        let held = ProformaJournalHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await value.convertToSale() }; await fulfillment(of: [held.entered], timeout: 3)
        XCTAssertTrue(store.isProformaBlocked(organizationId: "org")); XCTAssertTrue(value.isWritePending)
        value.suspend(); held.resolve(try ProformaJournalFixture.row(status: .converted, saleId: "sale"))
        let result = await task.value; XCTAssertNil(result); XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
    }
    func testJournalCycleRetiresDocumentAndSaleConsumers() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        repo.row = try ProformaJournalFixture.row(status: .converted, saleId: "sale")
        let value = detail(repo); await value.resume(); await value.downloadDocument()
        let document = try XCTUnwrap(value.downloadedDocument), generation = value.accessGeneration
        XCTAssertTrue(value.canOpenSale("sale", generation: generation)); try cycle(store)
        XCTAssertFalse(value.canUseDocument(document, generation: generation)); XCTAssertNil(value.downloadedDocument)
        XCTAssertFalse(value.canOpenSale("sale", generation: generation)); XCTAssertNil(value.lastConvertedSaleId)
    }
    func testStoreRejectsInvalidCommandResourceAndEmptyKeyBeforePersistence() throws {
        let (store, directory) = try journal(); let snapshot = try store.proformaSnapshot(organizationId: "org")
        let entries: [(SaleCommandOutcomeStore.ProformaCommand, String?, String)] = [(.create, "pf", "key"), (.update, nil, "key"), (.send, " ", "key"), (.create, nil, " ")]
        for entry in entries {
            XCTAssertThrowsError(try store.beginProforma(organizationId: "org", owner: UUID(), command: entry.0,
                proformaId: entry.1, idempotencyKey: .init(rawValue: entry.2), expectedSnapshot: snapshot))
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).isEmpty)
    }
    func testProformaScopeCannotCollideWithSaleOrQuickCreationRecords() throws {
        let (store, directory) = try journal(); try cycle(store, complete: false)
        XCTAssertFalse(store.isBlocked(organizationId: "org", saleId: "proformas"))
        XCTAssertFalse(store.isCreationBlocked(organizationId: "org"))
        XCTAssertFalse(store.isProformaBlocked(organizationId: "another-org"))
        XCTAssertFalse(SaleCommandOutcomeStore(directory: directory, namespace: "other").isProformaBlocked(organizationId: "org"))
        let snapshot = try store.creationSnapshot(organizationId: "org")
        try store.beginCreation(organizationId: "org", owner: UUID(), idempotencyKey: .init(rawValue: "creation"), expectedSnapshot: snapshot)
        XCTAssertTrue(store.isProformaBlocked(organizationId: "org")); XCTAssertTrue(store.isCreationBlocked(organizationId: "org"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).count, 2)
    }
    func testWrongOwnerAndCompletedSnapshotCannotClearPendingRecord() throws {
        let (store, directory) = try journal(); try cycle(store, complete: false)
        let original = try Data(contentsOf: journalFile(directory))
        XCTAssertThrowsError(try store.completeProforma(organizationId: "org", owner: UUID()))
        XCTAssertThrowsError(try store.beginProforma(organizationId: "org", owner: UUID(), command: .send, proformaId: "pf",
            idempotencyKey: .init(rawValue: "second"), expectedSnapshot: .init(owner: nil, isPending: false)))
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), original)
    }
    func testWrongScopeAndStatusResponsesCannotCompleteMutations() async throws {
        for name in operations.filter({ $0 != "convert" }) {
            for wrong in [try ProformaJournalFixture.row(org: "other"), try ProformaJournalFixture.row(status: .unknown)] {
                let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
                repo.actionHandler = { _ in wrong }
                let result = try await invoke(name, repo); XCTAssertFalse(result, name)
                XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
            }
        }
    }
    func testEditResponseMustRetainOriginalIdentifier() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        repo.actionHandler = { _ in try ProformaJournalFixture.row(id: "wrong") }
        let result = try await invoke("update", repo); XCTAssertFalse(result); XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
    }
    func testNilStoreStillUsesLegacyConflictBehaviorWithoutDurableCredit() async throws {
        let repo = try ProformaJournalRepository(); let value = detail(repo); await value.resume()
        repo.beforeAction = { _, _ in
            repo.row = try ProformaJournalFixture.row(status: .sent)
            throw APIError.server(statusCode: 409, code: nil, message: "Conflicto", requestId: nil)
        }
        await value.send(); XCTAssertEqual(repo.getCalls, 2); XCTAssertEqual(value.proforma?.status, .sent)
        XCTAssertFalse(value.hasUnconfirmedCommand)
    }
    func testGetShowsCurrentProjectionButNeverClearsPendingCommand() async throws {
        let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        try cycle(store, complete: false); let before = try store.proformaSnapshot(organizationId: "org")
        repo.row = try ProformaJournalFixture.row(status: .accepted); let value = detail(repo); await value.resume()
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertFalse(value.canConvertToSale)
        await value.refresh(); XCTAssertEqual(try store.proformaSnapshot(organizationId: "org"), before)
        XCTAssertTrue(value.hasPendingJournal); XCTAssertTrue(repo.actions.isEmpty)
    }
    func testMissingPermissionsCannotClaimOrDispatchCommands() async throws {
        let (store, directory) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
        let value = detail(repo, permissions: []); await value.resume(); await value.send()
        let editor = form(repo, permissions: []); await editor.resume(); fill(editor, repo); let result = await editor.save()
        XCTAssertNil(result); XCTAssertTrue(repo.actions.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).isEmpty)
    }
    func testRetiredParentCannotAcceptLateChildSuccessOrDenial() async throws {
        for failure in [false, true] {
            let (store, _) = try journal(), repo = try ProformaJournalRepository(); repo.commandOutcomeStore = store
            let parent = detail(repo); await parent.resume()
            let seed = try XCTUnwrap(parent.makeEditFormModel(productsRepository: PreviewProductsRepository()))
            let editor = seed.makeNativeFormModel(); await editor.resume(); let held = ProformaJournalHeld<BusinessProforma>()
            repo.actionHandler = { _ in try await held.value() }; let task = Task { await editor.save() }
            await fulfillment(of: [held.entered], timeout: 3); parent.suspend()
            if failure { held.fail(denied) } else { held.resolve(repo.row) }
            let result = await task.value; XCTAssertNil(result); XCTAssertFalse(parent.isAccessDenied)
            XCTAssertTrue(store.isProformaBlocked(organizationId: "org"))
        }
    }
    func testNilStoreBecomingDurableCannotUseEarlierReadOrDispatch() async throws {
        let repo = try ProformaJournalRepository(), value = detail(repo); await value.resume()
        let (store, _) = try journal(); repo.commandOutcomeStore = store
        await value.send(); XCTAssertTrue(repo.actions.isEmpty); XCTAssertTrue(value.hasPendingJournal)
    }
}

@MainActor
private enum ProformaJournalFixture {
    static func row(id: String = "pf", org: String = "org", branch: String = "branch", activity: String = "activity",
                    status: BusinessProformaStatus = .draft, saleId: String? = nil,
                    notes: String = "Notas", customerId: String = "customer") throws -> BusinessProforma {
        var value: [String: Any] = ["id": id, "organizationId": org, "branchId": branch, "activityId": activity,
            "status": status.rawValue, "proformaNumber": "PF-1", "issueDate": "2026-09-11", "currency": "USD",
            "customerId": customerId, "customerSnapshot": ["customerId": customerId, "displayName": "Cliente"],
            "notes": notes, "lines": [["lineId": "line", "productId": "product", "displayName": "Producto",
                "quantity": "1", "unitPrice": "12.00", "rawSubtotal": "12.00", "discountAmount": "0.00",
                "netSubtotal": "12.00", "taxAmount": "0.00", "grandTotal": "12.00"]],
            "totals": ["subtotal": "12.00", "discountTotal": "0.00", "taxTotal": "0.00", "grandTotal": "12.00"]]
        if let saleId { value["convertedSaleId"] = saleId }
        return try JSONDecoder.nexoDefault.decode(BusinessProforma.self, from: JSONSerialization.data(withJSONObject: value))
    }
    static func conversion(saleId: String = "sale", embedded: Bool = false, forbidden: Bool = false, replayed: Bool = false) throws -> BusinessProformaConvertToSaleResponse {
        var value: [String: Any] = ["saleId": saleId, "wasAlreadyConverted": replayed, "calledSri": forbidden]
        if embedded { value["proforma"] = ["id": "pf", "organizationId": "org", "branchId": "branch", "activityId": "activity", "status": "CONVERTED", "convertedSaleId": saleId] }
        return try JSONDecoder.nexoDefault.decode(BusinessProformaConvertToSaleResponse.self, from: JSONSerialization.data(withJSONObject: value))
    }
    static func document() -> BusinessProformaDownloadedDocument {
        .init(localURL: URL(fileURLWithPath: "/tmp/proforma-access-test.html"), fileName: "proforma.html", contentType: "text/html", sizeBytes: 12)
    }
}

@MainActor
private final class ProformaJournalHeld<Value> {
    let entered = XCTestExpectation(description: "Request suspended")
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?
    func value() async throws -> Value {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending in continuation = pending; entered.fulfill() }
    }
    func resolve(_ value: Value) { finish(.success(value)) }
    func fail(_ error: Error) { finish(.failure(error)) }
    private func finish(_ value: Result<Value, Error>) { result = value; continuation?.resume(with: value); continuation = nil }
}

@MainActor
private final class ProformaJournalRepository: BusinessProformasRepository {
    var commandOutcomeStore: SaleCommandOutcomeStore?
    var row: BusinessProforma
    var conversion: BusinessProformaConvertToSaleResponse
    var actionError: APIError?
    var beforeAction: ((String, IdempotencyKey) throws -> Void)?
    var actionHandler: ((String) async throws -> BusinessProforma)?
    var getHandler: (() async throws -> BusinessProforma)?
    var afterConversion: (() throws -> Void)?
    var actions: [String] = [], keys: [String] = []
    var getCalls = 0
    init() throws { row = try ProformaJournalFixture.row(); conversion = try ProformaJournalFixture.conversion() }
    private func start(_ name: String, _ key: IdempotencyKey) throws {
        actions.append(name); keys.append(key.rawValue)
        try beforeAction?(name, key)
        if let actionError { throw actionError }
    }
    private func action(_ name: String, _ key: IdempotencyKey, status: BusinessProformaStatus) async throws -> BusinessProforma {
        try start(name, key)
        if let actionHandler { return try await actionHandler(name) }
        row = try ProformaJournalFixture.row(id: name == "revision" ? "pf-revision" : row.id, status: status)
        return row
    }
    func listProformas(organizationId: String, branchId: String, revisions: BusinessRevisions,
                       status: BusinessProformaStatus?, search: String, limit: Int) async throws -> [BusinessProforma] { [row] }
    func getProforma(organizationId: String, proformaId: String) async throws -> BusinessProforma {
        getCalls += 1; if let getHandler { return try await getHandler() }; return row
    }
    func createProforma(organizationId: String, revisions: BusinessRevisions, idempotencyKey: IdempotencyKey,
                        request: CreateBusinessProformaRequest) async throws -> BusinessProforma {
        try await action("create", idempotencyKey, status: .draft)
    }
    func updateDraft(organizationId: String, proformaId: String, revisions: BusinessRevisions, idempotencyKey: IdempotencyKey,
                     request: UpdateDraftBusinessProformaRequest) async throws -> BusinessProforma {
        try await action("update", idempotencyKey, status: .draft)
    }
    func send(organizationId: String, proformaId: String, revisions: BusinessRevisions,
              idempotencyKey: IdempotencyKey) async throws -> BusinessProforma { try await action("send", idempotencyKey, status: .sent) }
    func accept(organizationId: String, proformaId: String, revisions: BusinessRevisions,
                idempotencyKey: IdempotencyKey) async throws -> BusinessProforma { try await action("accept", idempotencyKey, status: .accepted) }
    func reject(organizationId: String, proformaId: String, revisions: BusinessRevisions,
                idempotencyKey: IdempotencyKey, reason: String) async throws -> BusinessProforma { try await action("reject", idempotencyKey, status: .rejected) }
    func expire(organizationId: String, proformaId: String, revisions: BusinessRevisions,
                idempotencyKey: IdempotencyKey) async throws -> BusinessProforma { try await action("expire", idempotencyKey, status: .expired) }
    func createRevision(organizationId: String, proformaId: String, revisions: BusinessRevisions, idempotencyKey: IdempotencyKey,
                        request: CreateBusinessProformaRevisionRequest) async throws -> BusinessProforma { try await action("revision", idempotencyKey, status: .draft) }
    func convertToSale(organizationId: String, proformaId: String, revisions: BusinessRevisions,
                       idempotencyKey: IdempotencyKey) async throws -> BusinessProformaConvertToSaleResponse {
        try start("convert", idempotencyKey)
        row = try ProformaJournalFixture.row(status: .converted, saleId: conversion.saleId)
        try afterConversion?()
        return conversion
    }
    func downloadDocumentHtml(organizationId: String, proformaId: String) async throws -> BusinessProformaDownloadedDocument {
        ProformaJournalFixture.document()
    }
}
