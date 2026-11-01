import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessCustomerPickerAccessDenialTests: XCTestCase {
    func testLegacyCacheCannotAuthorizeNativePresentation() {
        let model = picker(PickerReadRepository())
        XCTAssertTrue(model.addOrReplace(customer())); hidden(model)
        XCTAssertFalse(model.canSelect(customer()))
    }
    func testMissingOrganizationOrReadPermissionPreventsRequests() async {
        for organization in ["", " "] {
            let repo = PickerReadRepository(); let model = picker(repo, organization: organization)
            await model.search(); hidden(model); XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(repo.calls.isEmpty)
        }
        let repo = PickerReadRepository(); let model = picker(repo, permissions: ["inventory.view"])
        await model.search(); hidden(model); XCTAssertTrue(repo.calls.isEmpty)
    }
    func testExistingCustomerPermissionAliasesAreRetained() async {
        for permission in ["*", "business.full_access", "business.customers.view", "customers.view", "business.customers.create", "customers.create", "business.receivables.create", "receivables.create"] {
            let model = picker(PickerReadRepository(), permissions: [permission]); await model.search()
            XCTAssertTrue(model.hasAuthorizedRead, permission)
        }
    }
    func testSearchRetainsOrganizationTrimmedQueryAndLimit() async {
        let repo = PickerReadRepository(); let model = picker(repo); model.query = "  cliente  "
        await model.search(); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(repo.calls.count, 1)
        XCTAssertEqual(repo.calls.first?.organization, "org-1"); XCTAssertEqual(repo.calls.first?.query, "cliente")
        XCTAssertEqual(repo.calls.first?.limit, 25)
    }
    func testNativeCreationRequiresOwnReadAndCreatePermission() async {
        let readOnly = picker(PickerReadRepository(), permissions: ["customers.view"])
        await readOnly.search(); XCTAssertTrue(readOnly.hasAuthorizedRead); XCTAssertFalse(readOnly.canCreateFromSnapshot)
        let creator = picker(PickerReadRepository(), permissions: ["customers.create"])
        XCTAssertFalse(creator.canCreateFromSnapshot); await creator.search(); XCTAssertTrue(creator.canCreateFromSnapshot)
    }
    func testAuthorizedEmptyReadDiffersFromDenialAndFailure() async {
        let repo = PickerReadRepository(); repo.rows = []; let model = picker(repo)
        await model.search(); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(model.visibleInfoMessage, "No encontramos clientes.")
        repo.error = .transport("Offline"); await model.search(); hidden(model); XCTAssertFalse(model.isAccessDenied)
        repo.error = denial(403); await model.search(); hidden(model); XCTAssertTrue(model.isAccessDenied)
    }
    func testMalformedRowsCannotPublish() async {
        for rows in [[customer(), customer()], [customer(id: " ")], [customer(name: " ")]] {
            let repo = PickerReadRepository(); repo.rows = rows; let model = picker(repo)
            await model.search(); hidden(model); XCTAssertNotNil(model.errorMessage)
        }
    }
    func testOwnReadPreservesExactReturnedCustomerFields() async {
        let repo = PickerReadRepository(); let returned = BusinessCustomer(id: "customer-2", displayName: "Cliente actual",
            identificationType: .cedula, identificationNumber: "0000000000", email: "TEST_EMAIL_SENTINEL", phone: "0000000000", address: "Dirección de prueba")
        repo.rows = [returned]; let model = picker(repo); await model.search()
        XCTAssertEqual(model.visibleCustomers, [returned]); XCTAssertTrue(model.canSelect(returned))
    }
    func testEveryTypedAuthorizationDenialClearsCacheAndQuery() async {
        for error in [denial(401), denial(403), APIError.missingAccessToken] {
            let repo = PickerReadRepository(); let model = picker(repo); model.query = "Nombre privado"; await model.search()
            repo.error = error; await model.search(); hidden(model); XCTAssertTrue(model.isAccessDenied)
            XCTAssertTrue(model.customers.isEmpty); XCTAssertEqual(model.query, "")
        }
    }
    func testTransportFailureRetainsLegacyCacheButConcealsItInNativeUI() async {
        let repo = PickerReadRepository(); let model = picker(repo); await model.search()
        repo.error = .transport("PRIVATE_RESPONSE_SENTINEL"); await model.search()
        XCTAssertEqual(model.customers, [customer()]); hidden(model)
        XCTAssertFalse(model.errorMessage?.contains("PRIVATE_RESPONSE_SENTINEL") ?? true)
    }
    func testQueryChangeImmediatelyExpiresRowsAndCallbacks() async {
        let model = picker(PickerReadRepository()); await model.search(); let generation = model.accessGeneration
        model.query = "New"; hidden(model); XCTAssertTrue(model.customers.isEmpty)
        XCTAssertFalse(model.canUseSnapshot(generation: generation))
        XCTAssertFalse(model.addOrReplace(customer(), generation: generation))
    }
    func testUnchangedQueryPreservesCurrentRead() async {
        let model = picker(PickerReadRepository()); await model.search(); let generation = model.accessGeneration
        model.query = ""; XCTAssertTrue(model.canUseSnapshot(generation: generation))
    }
    func testReloadConcealsOldRowsWhilePending() async {
        let repo = PickerReadRepository(); let model = picker(repo); await model.search(); let generation = model.accessGeneration
        let gate = PickerReadGate(); repo.pending = { try await gate.value() }
        let task = Task { await model.search() }; await fulfillment(of: [gate.entered], timeout: 3)
        hidden(model); XCTAssertFalse(model.canUseSnapshot(generation: generation))
        gate.succeed([customer()]); await task.value; XCTAssertTrue(model.hasAuthorizedRead)
    }
    func testReplacementReadWinsOverLateSuccess() async {
        let repo = PickerReadRepository(); let model = picker(repo)
        let gate = PickerReadGate(); repo.pending = { try await gate.value() }
        let task = Task { await model.search() }; await fulfillment(of: [gate.entered], timeout: 3)
        repo.rows = [customer(id: "new")]; await model.search(); gate.succeed([customer(id: "old")]); await task.value
        XCTAssertEqual(model.visibleCustomers.map(\.id), ["new"]); XCTAssertFalse(model.isSearching)
    }
    func testLateDenialCannotRevokeReplacementRead() async {
        let repo = PickerReadRepository(); let model = picker(repo)
        let gate = PickerReadGate(); repo.pending = { try await gate.value() }
        let task = Task { await model.search() }; await fulfillment(of: [gate.entered], timeout: 3)
        await model.search(); gate.fail(denial(403)); await task.value
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertFalse(model.isAccessDenied)
    }
    func testChangedQueryRejectsPendingResponse() async {
        let repo = PickerReadRepository(); let model = picker(repo)
        let gate = PickerReadGate(); repo.pending = { try await gate.value() }
        let task = Task { await model.search() }; await fulfillment(of: [gate.entered], timeout: 3)
        model.query = "changed"; gate.succeed([customer()]); await task.value; hidden(model); XCTAssertFalse(model.isSearching)
    }
    func testCancelledSearchCannotPublish() async {
        let repo = PickerReadRepository(); let model = picker(repo)
        let gate = PickerReadGate(); repo.pending = { try await gate.value() }
        let task = Task { await model.search() }; await fulfillment(of: [gate.entered], timeout: 3)
        task.cancel(); gate.succeed([customer()]); await task.value; hidden(model); XCTAssertFalse(model.isSearching)
    }
    func testAlreadyCancelledTaskDoesNotStartRequest() async {
        let repo = PickerReadRepository(); let model = picker(repo)
        let task = Task { await model.search() }; task.cancel(); await task.value
        hidden(model); XCTAssertTrue(repo.calls.isEmpty)
    }
    func testSuspensionClearsSensitiveStateAndRequiresFreshResume() async {
        let repo = PickerReadRepository(); let model = picker(repo); model.query = "Private name"; await model.search()
        let generation = model.accessGeneration; model.suspend(); await model.search()
        hidden(model); XCTAssertEqual(model.query, ""); XCTAssertTrue(model.customers.isEmpty); XCTAssertEqual(repo.calls.count, 1)
        await model.resume(); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(repo.calls.count, 2)
        XCTAssertFalse(model.canUseSnapshot(generation: generation))
    }
    func testSuspendedOldResponseCannotOverwriteResumedRead() async {
        let repo = PickerReadRepository(); let model = picker(repo)
        let gate = PickerReadGate(); repo.pending = { try await gate.value() }
        let task = Task { await model.search() }; await fulfillment(of: [gate.entered], timeout: 3)
        model.suspend(); repo.rows = [customer(id: "resumed")]; await model.resume()
        gate.succeed([customer(id: "old")]); await task.value
        XCTAssertEqual(model.visibleCustomers.map(\.id), ["resumed"])
    }
    func testInvalidatedContextCannotResume() async {
        let repo = PickerReadRepository(); let model = picker(repo); await model.search()
        model.invalidateContext(); await model.resume(); await model.search()
        hidden(model); XCTAssertTrue(model.isAccessDenied); XCTAssertEqual(repo.calls.count, 1)
    }
    func testOldEditorCannotReplaceAfterSuspensionAndRecovery() async {
        let model = picker(PickerReadRepository()); await model.search(); let generation = model.accessGeneration
        model.suspend(); await model.resume(); XCTAssertFalse(model.addOrReplace(customer(id: "old"), generation: generation))
        XCTAssertEqual(model.visibleCustomers.map(\.id), ["customer-1"])
    }
    func testSelectionRequiresCompleteCurrentRow() async {
        let model = picker(PickerReadRepository()); await model.search()
        XCTAssertTrue(model.canSelect(customer())); XCTAssertFalse(model.canSelect(customer(name: "Old name")))
        XCTAssertFalse(model.canSelect(customer(id: "foreign")))
    }
    func testCurrentChildDenialClearsPicker() async {
        let model = picker(PickerReadRepository()); await model.search()
        model.receiveChildDenial(denial(403), generation: model.accessGeneration); hidden(model); XCTAssertTrue(model.isAccessDenied)
        XCTAssertTrue(model.customers.isEmpty)
    }
    func testStaleChildDenialCannotRevokeNewRead() async {
        let model = picker(PickerReadRepository()); await model.search(); let generation = model.accessGeneration
        await model.search(); model.receiveChildDenial(denial(403), generation: generation)
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertFalse(model.isAccessDenied)
    }
    func testCreationCompletionReloadsOwnPickerAndExpiresItsGeneration() async {
        let repo = PickerReadRepository(); let model = picker(repo); await model.search(); let generation = model.accessGeneration
        repo.rows = [customer(id: "server-current")]; await model.reloadAfterCreation(generation: generation)
        XCTAssertEqual(model.visibleCustomers.map(\.id), ["server-current"]); XCTAssertEqual(repo.calls.count, 2)
        XCTAssertFalse(model.canUseSnapshot(generation: generation))
    }
    func testStaleCreationCompletionDoesNotStartRead() async {
        let repo = PickerReadRepository(); let model = picker(repo); await model.search(); let generation = model.accessGeneration
        model.query = "changed"; await model.reloadAfterCreation(generation: generation)
        hidden(model); XCTAssertEqual(repo.calls.count, 1)
    }
    func testCreationReloadFailureCannotPresentOldRows() async {
        let repo = PickerReadRepository(); let model = picker(repo); await model.search()
        repo.error = .transport("Offline"); await model.reloadAfterCreation(generation: model.accessGeneration)
        hidden(model); XCTAssertNotNil(model.errorMessage)
    }
    func testRealRepositoryRetainsGetHeadersStatusAndQuery() async {
        let client = PickerReadClient(); let model = picker(CustomersAPIRepository(apiClient: client)); model.query = "  cliente  "
        await model.search(); XCTAssertTrue(model.hasAuthorizedRead); let calls = client.recorded(); XCTAssertEqual(calls.count, 1)
        guard let call = calls.first else { return }
        XCTAssertEqual(call.method, "GET"); XCTAssertEqual(call.path, "/api/v1/business/customers"); XCTAssertNil(call.body)
        XCTAssertEqual(call.headers, [BusinessHeaders.organizationId: "org-1"])
        XCTAssertEqual(call.query, ["q": "cliente", "limit": "25", "status": "active"])
    }
    func testRealRepositoryDenialAndTransportFailureRemainDistinct() async {
        for error in [denial(401), denial(403), APIError.transport("PRIVATE_RESPONSE_SENTINEL")] {
            let client = PickerReadClient(error: error); let model = picker(CustomersAPIRepository(apiClient: client))
            await model.search(); hidden(model)
            XCTAssertEqual(model.isAccessDenied, BusinessReadAccessState.isDenial(error))
            XCTAssertFalse(model.errorMessage?.contains("PRIVATE_RESPONSE_SENTINEL") ?? true)
        }
    }
    func testLoadInitialIgnoresInjectedCacheAndRetriesFailedRead() async {
        let repo = PickerReadRepository(); let model = picker(repo)
        XCTAssertTrue(model.addOrReplace(customer(id: "cached"))); await model.loadInitial()
        XCTAssertEqual(repo.calls.count, 1); XCTAssertEqual(model.visibleCustomers, [customer()])
        await model.loadInitial(); XCTAssertEqual(repo.calls.count, 1)
        repo.error = .transport("Offline"); await model.search(); repo.error = nil; await model.loadInitial()
        XCTAssertEqual(repo.calls.count, 3); XCTAssertTrue(model.hasAuthorizedRead)
    }
    func testParentContextLossConcealsAndRejectsPendingResponse() async {
        let repo = PickerReadRepository(); var current = true
        let model = CustomerPickerViewModel(organizationId: "org-1", effectivePermissions: ["customers.view"],
            customersRepository: repo, isContextCurrent: { current })
        await model.search(); let generation = model.accessGeneration
        let gate = PickerReadGate(); repo.pending = { try await gate.value() }
        let task = Task { await model.search() }; await fulfillment(of: [gate.entered], timeout: 3)
        current = false; hidden(model); XCTAssertNil(model.takeSelection(customer(), generation: generation, allowsFinalConsumer: true))
        gate.succeed([customer()]); await task.value; hidden(model)
    }
    func testClosedParentCannotStartReadOrNotifyAReplacementParent() async {
        let repo = PickerReadRepository(); var notifications = 0
        let model = CustomerPickerViewModel(organizationId: "org-1", effectivePermissions: ["customers.view"],
            customersRepository: repo, isContextCurrent: { false }, onAccessDenied: { _ in notifications += 1 })
        await model.search(); hidden(model); XCTAssertTrue(repo.calls.isEmpty)
        model.recordAccessFailure(denial(403)); XCTAssertEqual(notifications, 0)
    }
    func testTypedDenialNotifiesCurrentParentButTransportFailureDoesNot() async {
        let repo = PickerReadRepository(); var codes: [Int?] = []
        let model = CustomerPickerViewModel(organizationId: "org-1", effectivePermissions: ["customers.view"],
            customersRepository: repo, isContextCurrent: { true }, onAccessDenied: { codes.append($0.statusCode) })
        repo.error = .transport("Offline"); await model.search(); XCTAssertTrue(codes.isEmpty)
        repo.error = denial(403); await model.search(); XCTAssertEqual(codes.count, 1); XCTAssertEqual(codes.first ?? nil, 403)
    }
    func testLateDenialAfterParentLossDoesNotNotifyParent() async {
        let repo = PickerReadRepository(); var current = true; var notifications = 0
        let model = CustomerPickerViewModel(organizationId: "org-1", effectivePermissions: ["customers.view"],
            customersRepository: repo, isContextCurrent: { current }, onAccessDenied: { _ in notifications += 1 })
        let gate = PickerReadGate(); repo.pending = { try await gate.value() }
        let task = Task { await model.search() }; await fulfillment(of: [gate.entered], timeout: 3)
        current = false; gate.fail(denial(403)); await task.value; hidden(model); XCTAssertEqual(notifications, 0)
    }
    func testSelectionReturnsExactCurrentRowOnlyOnceAndClearsPicker() async {
        let model = picker(PickerReadRepository()); await model.search(); let generation = model.accessGeneration
        XCTAssertNil(model.takeSelection(customer(name: "Stale"), generation: generation, allowsFinalConsumer: true))
        XCTAssertEqual(model.takeSelection(customer(), generation: generation, allowsFinalConsumer: true), customer())
        hidden(model); XCTAssertTrue(model.customers.isEmpty)
        XCTAssertNil(model.takeSelection(customer(), generation: generation, allowsFinalConsumer: true))
        await model.resume(); hidden(model)
    }
    func testSelectionCannotUseOldGenerationEvenForIdenticalRows() async {
        let model = picker(PickerReadRepository()); await model.search(); let generation = model.accessGeneration
        await model.search(); XCTAssertNil(model.takeSelection(customer(), generation: generation, allowsFinalConsumer: true))
        XCTAssertTrue(model.hasAuthorizedRead)
    }
    func testSelectionAfterTransportFailureCannotUseRetainedCache() async {
        let repo = PickerReadRepository(); let model = picker(repo); await model.search()
        repo.error = .transport("Offline"); await model.search()
        XCTAssertEqual(model.customers, [customer()]); XCTAssertNil(model.takeSelection(customer(), generation: model.accessGeneration, allowsFinalConsumer: true))
    }
    func testQuickFinalConsumerRequiresOwnReadAndExplicitAllowance() async {
        let repo = PickerReadRepository(); repo.rows = []; let model = picker(repo)
        XCTAssertNil(model.takeFinalConsumerSelection(generation: model.accessGeneration, allowsFinalConsumer: true))
        await model.search(); XCTAssertNil(model.takeFinalConsumerSelection(generation: model.accessGeneration, allowsFinalConsumer: false))
        XCTAssertEqual(model.takeFinalConsumerSelection(generation: model.accessGeneration, allowsFinalConsumer: true), BusinessCustomerPresentation.finalConsumer)
        hidden(model)
    }
    func testReturnedFinalConsumerCannotBypassIdentifiedCustomerRequirement() async {
        let repo = PickerReadRepository(); repo.rows = [BusinessCustomerPresentation.finalConsumer]; let model = picker(repo); await model.search()
        XCTAssertNil(model.takeSelection(BusinessCustomerPresentation.finalConsumer, generation: model.accessGeneration, allowsFinalConsumer: false))
        XCTAssertTrue(model.hasAuthorizedRead)
    }
    func testQuickFinalConsumerCannotSurviveQueryChangeOrSuspension() async {
        let model = picker(PickerReadRepository()); await model.search(); let generation = model.accessGeneration
        model.query = "changed"; XCTAssertNil(model.takeFinalConsumerSelection(generation: generation, allowsFinalConsumer: true))
        await model.search(); model.suspend(); XCTAssertNil(model.takeFinalConsumerSelection(generation: model.accessGeneration, allowsFinalConsumer: true))
    }
    func testCancellationCannotReturnASelectionOrRawCancellationMessage() async {
        let model = picker(PickerReadRepository()); await model.search()
        let task = Task { model.takeSelection(self.customer(), generation: model.accessGeneration, allowsFinalConsumer: true) }
        task.cancel(); let selected = await task.value; XCTAssertNil(selected); XCTAssertTrue(model.hasAuthorizedRead)
        let repo = PickerReadRepository(); let other = picker(repo); repo.pending = { throw CancellationError() }
        await other.search(); hidden(other); XCTAssertNil(other.errorMessage); XCTAssertFalse(other.isAccessDenied)
    }
    func testInactiveReturnedRowsCannotBecomeSelectable() async {
        let repo = PickerReadRepository(); repo.rows = [.init(id: "customer-1", displayName: "Cliente",
            identificationType: .cedula, identificationNumber: "0000000000", status: "inactive")]
        let model = picker(repo); await model.search(); hidden(model); XCTAssertNotNil(model.errorMessage)
    }
    func testChildNonAuthorizationFailureCannotDenyPicker() async {
        let model = picker(PickerReadRepository()); await model.search()
        model.receiveChildDenial(.transport("Offline"), generation: model.accessGeneration)
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertFalse(model.isAccessDenied)
    }
    private func picker(_ repo: any CustomersRepository, organization: String = "org-1",
        permissions: Set<String> = ["customers.view", "customers.create"]) -> CustomerPickerViewModel {
        .init(organizationId: organization, effectivePermissions: permissions, customersRepository: repo)
    }
    private func customer(id: String = "customer-1", name: String = "Cliente actual") -> BusinessCustomer {
        .init(id: id, displayName: name, identificationType: .cedula, identificationNumber: "0000000000")
    }
    private func denial(_ code: Int) -> APIError { .server(statusCode: code, code: nil, message: "PRIVATE_RESPONSE_SENTINEL", requestId: nil) }
    private func hidden(_ model: CustomerPickerViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line); XCTAssertTrue(model.visibleCustomers.isEmpty, file: file, line: line)
        XCTAssertNil(model.visibleInfoMessage, file: file, line: line); XCTAssertFalse(model.canCreateFromSnapshot, file: file, line: line)
    }
}

@MainActor
private final class PickerReadRepository: CustomersRepository {
    struct Call { let organization: String; let query: String; let limit: Int }
    var rows: [BusinessCustomer] = [.init(id: "customer-1", displayName: "Cliente actual", identificationType: .cedula, identificationNumber: "0000000000")]
    var calls: [Call] = []
    var error: APIError?
    var pending: (() async throws -> CustomersSearchResponse)?
    func search(organizationId: String, query: String, limit: Int) async throws -> CustomersSearchResponse {
        calls.append(.init(organization: organizationId, query: query, limit: limit))
        if let pending { self.pending = nil; return try await pending() }
        if let error { throw error }
        return .init(customers: rows)
    }
    func create(organizationId: String, idempotencyKey: IdempotencyKey, request: CreateCustomerRequest) async throws -> CustomerResponse {
        XCTFail("Picker must not issue a creation command"); throw APIError.transport("Unexpected write")
    }
}

@MainActor
private final class PickerReadGate {
    let entered = XCTestExpectation(description: "Picker request entered")
    private var continuation: CheckedContinuation<CustomersSearchResponse, Error>?
    func value() async throws -> CustomersSearchResponse {
        try await withCheckedThrowingContinuation { continuation = $0; entered.fulfill() }
    }
    func succeed(_ customers: [BusinessCustomer]) { let saved = continuation; continuation = nil; saved?.resume(returning: .init(customers: customers)) }
    func fail(_ error: Error) { let saved = continuation; continuation = nil; saved?.resume(throwing: error) }
}

private final class PickerReadClient: APIClient, @unchecked Sendable {
    struct Call: Sendable { let method: String; let path: String; let headers: [String: String]; let query: [String: String]; let body: Data? }
    private let lock = NSLock()
    private var calls: [Call] = []
    private let error: APIError?
    init(error: APIError? = nil) { self.error = error }
    func recorded() -> [Call] { lock.lock(); defer { lock.unlock() }; return calls }
    private func response(_ call: Call) throws -> CustomersSearchResponse {
        lock.lock(); defer { lock.unlock() }; calls.append(call)
        if let error { throw error }
        return .init(customers: [.init(id: "customer-1", displayName: "Cliente actual", identificationType: .cedula, identificationNumber: "0000000000")])
    }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        let call = Call(method: request.method.rawValue, path: request.path, headers: request.headers,
            query: Dictionary(uniqueKeysWithValues: request.queryItems.compactMap { item in item.value.map { (item.name, $0) } }), body: request.body)
        guard let result = try response(call) as? Response else { throw APIError.decodingFailed("Controlled response mismatch") }
        return result
    }
}
