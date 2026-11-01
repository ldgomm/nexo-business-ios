import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessCustomerCreationAccessDenialTests: XCTestCase {
    func testExplicitPermissionsRequireExistingServerFullAccessContract() async {
        let permissions: [Set<String>] = [[], ["*"], ["customers.create"], ["business.customers.create"]]
        for permission in permissions {
            let repo = CustomerCreationRepository()
            let model = makeModel(repo, permissions: permission)
            assertNoCustomer(await model.save())
            XCTAssertTrue(repo.searchCalls.isEmpty)
            XCTAssertTrue(repo.createCalls.isEmpty)
            XCTAssertFalse(model.canPresentForm)
        }
    }

    func testContextInvalidationHidesCandidateAndPreventsFurtherRequests() async {
        let repo = CustomerCreationRepository()
        repo.searchResponse = .init(customers: [customer()])
        let model = makeModel(repo)
        _ = await model.save()
        XCTAssertNotNil(model.duplicateCandidate)
        model.invalidateContext()
        assertNoCustomer(await model.save())
        assertNoCustomer(await model.selectDuplicateCandidate())
        XCTAssertEqual(repo.searchCalls.count, 1)
        assertHidden(model)
    }

    func testDenialAtAnyDuplicateSearchStopsRemainingReadsAndCreate() async {
        for error in [APIError.missingAccessToken, denial(401), denial(403)] {
            for stage in 0..<3 {
                let repo = CustomerCreationRepository()
                repo.searchError = error
                repo.searchErrorAt = stage
                var denials = 0
                let model = makeModel(repo, onDenied: { _ in denials += 1 })
                fillOptionalFields(model)
                assertNoCustomer(await model.save())
                XCTAssertEqual(repo.searchCalls.count, stage + 1)
                XCTAssertTrue(repo.createCalls.isEmpty)
                XCTAssertEqual(denials, 1)
                XCTAssertEqual(model.errorMessage, BusinessReadAccessState.restrictedMessage)
                XCTAssertTrue(model.displayName.isEmpty)
                XCTAssertTrue(model.identificationNumber.isEmpty)
                XCTAssertTrue(model.email.isEmpty)
                XCTAssertTrue(model.phone.isEmpty)
                XCTAssertTrue(model.address.isEmpty)
                assertHidden(model)
            }
        }
    }

    func testTransportFailureAtAnyDuplicateSearchDoesNotBecomeNoDuplicate() async {
        for stage in 0..<3 {
            let repo = CustomerCreationRepository()
            repo.searchError = .transport("INTERNAL_ERROR_SENTINEL")
            repo.searchErrorAt = stage
            let model = makeModel(repo)
            fillOptionalFields(model)
            assertNoCustomer(await model.save())
            XCTAssertEqual(repo.searchCalls.count, stage + 1)
            XCTAssertTrue(repo.createCalls.isEmpty)
            XCTAssertEqual(model.displayName, "Customer example")
            XCTAssertFalse(model.errorMessage?.contains("INTERNAL_ERROR_SENTINEL") == true)
            assertHidden(model)
        }
    }

    func testRetryAfterFailedSearchRequiresNewSuccessfulRead() async {
        let repo = CustomerCreationRepository()
        repo.searchError = .transport("INTERNAL_ERROR_SENTINEL")
        let model = makeModel(repo)
        assertNoCustomer(await model.save())
        repo.searchError = nil
        let result = await model.save()
        XCTAssertEqual(result, repo.createResponse.customer)
        XCTAssertEqual(repo.searchCalls.count, 2)
        XCTAssertEqual(repo.createCalls.count, 1)
        XCTAssertTrue(model.canPublish(repo.createResponse.customer))
    }

    func testCancellationDuringSearchCannotCreateOrPublishLateCandidate() async {
        let repo = CustomerCreationRepository()
        let gate = CustomerCreationGate<CustomersSearchResponse>()
        repo.pendingSearch = { try await gate.wait() }
        let model = makeModel(repo)
        let task = Task { await model.save() }
        await gate.waitForEntry()
        task.cancel()
        gate.release(.success(.init(customers: [customer()])))
        assertNoCustomer(await task.value)
        XCTAssertTrue(repo.createCalls.isEmpty)
        assertHidden(model)
        XCTAssertFalse(model.isSaving)
    }

    func testDraftEditDuringSearchInvalidatesReadAndPreservesNewDraft() async {
        let repo = CustomerCreationRepository()
        let gate = CustomerCreationGate<CustomersSearchResponse>()
        repo.pendingSearch = { try await gate.wait() }
        let model = makeModel(repo)
        let task = Task { await model.save() }
        await gate.waitForEntry()
        model.displayName = "Edited draft"
        gate.release(.success(.init(customers: [])))
        assertNoCustomer(await task.value)
        XCTAssertTrue(repo.createCalls.isEmpty)
        XCTAssertEqual(model.displayName, "Edited draft")
        assertHidden(model)
    }

    func testParentContextChangeDuringSearchPreventsWrite() async {
        let repo = CustomerCreationRepository()
        let gate = CustomerCreationGate<CustomersSearchResponse>()
        repo.pendingSearch = { try await gate.wait() }
        var contextCurrent = true
        let model = makeModel(repo, contextCurrent: { contextCurrent })
        let task = Task { await model.save() }
        await gate.waitForEntry()
        contextCurrent = false
        gate.release(.success(.init(customers: [])))
        assertNoCustomer(await task.value)
        XCTAssertTrue(repo.createCalls.isEmpty)
        XCTAssertFalse(model.canPresentForm)
        assertHidden(model)
    }

    func testRepeatedSaveDuringPendingSearchDoesNotStartAnotherOperation() async {
        let repo = CustomerCreationRepository()
        let gate = CustomerCreationGate<CustomersSearchResponse>()
        repo.pendingSearch = { try await gate.wait() }
        let model = makeModel(repo)
        let task = Task { await model.save() }
        await gate.waitForEntry()
        assertNoCustomer(await model.save())
        assertNoCustomer(await model.saveIgnoringDuplicateWarning())
        XCTAssertEqual(repo.searchCalls.count, 1)
        gate.release(.success(.init(customers: [])))
        _ = await task.value
        XCTAssertEqual(repo.createCalls.count, 1)
    }

    func testStartingAnotherReadConcealsPreviouslyVisibleDuplicate() async {
        let repo = CustomerCreationRepository()
        repo.searchResponse = .init(customers: [customer()])
        let model = makeModel(repo)
        _ = await model.save()
        XCTAssertNotNil(model.duplicateCandidate)
        let gate = CustomerCreationGate<CustomersSearchResponse>()
        repo.pendingSearch = { try await gate.wait() }
        let task = Task { await model.save() }
        await gate.waitForEntry()
        assertHidden(model)
        gate.release(.success(repo.searchResponse))
        _ = await task.value
        XCTAssertNotNil(model.duplicateCandidate)
    }

    func testOverrideWithoutCurrentWarningCannotSkipDuplicateRead() async {
        let repo = CustomerCreationRepository()
        let model = makeModel(repo)
        assertNoCustomer(await model.saveIgnoringDuplicateWarning())
        XCTAssertTrue(repo.searchCalls.isEmpty)
        XCTAssertTrue(repo.createCalls.isEmpty)
        assertHidden(model)
    }

    func testOverrideAfterDenialCannotReusePreviousWarning() async {
        let repo = CustomerCreationRepository()
        repo.searchResponse = .init(customers: [customer()])
        let model = makeModel(repo)
        _ = await model.save()
        _ = model.recordAccessFailure(denial(403))
        fill(model)
        assertNoCustomer(await model.saveIgnoringDuplicateWarning())
        XCTAssertEqual(repo.searchCalls.count, 1)
        XCTAssertTrue(repo.createCalls.isEmpty)
        assertHidden(model)
    }

    func testOverridePerformsFreshReadAndStopsOnDenial() async {
        let repo = CustomerCreationRepository()
        repo.searchResponse = .init(customers: [customer()])
        let model = makeModel(repo)
        _ = await model.save()
        repo.searchError = denial(403)
        assertNoCustomer(await model.saveIgnoringDuplicateWarning())
        XCTAssertEqual(repo.searchCalls.count, 2)
        XCTAssertTrue(repo.createCalls.isEmpty)
        assertHidden(model)
    }

    func testOverrideRequiresReviewAgainIfDuplicateChanged() async {
        let repo = CustomerCreationRepository()
        repo.searchResponse = .init(customers: [customer()])
        let model = makeModel(repo)
        _ = await model.save()
        let updated = customer(name: "Changed customer")
        repo.searchResponse = .init(customers: [updated])
        assertNoCustomer(await model.saveIgnoringDuplicateWarning())
        XCTAssertEqual(model.duplicateCandidate?.customer, updated)
        XCTAssertTrue(repo.createCalls.isEmpty)
    }

    func testOverrideWithSameFreshlyReadCandidateKeepsExistingCommand() async {
        let repo = CustomerCreationRepository()
        repo.searchResponse = .init(customers: [customer()])
        let model = makeModel(repo)
        _ = await model.save()
        let result = await model.saveIgnoringDuplicateWarning()
        XCTAssertEqual(result, repo.createResponse.customer)
        XCTAssertEqual(repo.searchCalls.count, 2)
        XCTAssertEqual(repo.createCalls.count, 1)
        XCTAssertNil(model.duplicateCandidate)
    }

    func testMalformedOrInactiveSearchRowsDoNotAuthorizeCreate() async {
        let pages = [[customer(id: " ")], [customer(), customer()], [customer(status: "inactive")]]
        for rows in pages {
            let repo = CustomerCreationRepository()
            repo.searchResponse = .init(customers: rows)
            let model = makeModel(repo)
            assertNoCustomer(await model.save())
            XCTAssertTrue(repo.createCalls.isEmpty)
            assertHidden(model)
        }
    }

    func testCancellationDuringCreateRejectsLateReceipt() async {
        let repo = CustomerCreationRepository()
        let gate = CustomerCreationGate<CustomerResponse>()
        repo.pendingCreate = { try await gate.wait() }
        let model = makeModel(repo)
        let task = Task { await model.save() }
        await gate.waitForEntry()
        task.cancel()
        gate.release(.success(repo.createResponse))
        assertNoCustomer(await task.value)
        assertHidden(model)
        XCTAssertFalse(model.canPublish(repo.createResponse.customer))
    }

    func testClosingWhileCreatePendingRejectsReceiptAndClearsDraft() async {
        let repo = CustomerCreationRepository()
        let gate = CustomerCreationGate<CustomerResponse>()
        repo.pendingCreate = { try await gate.wait() }
        let model = makeModel(repo)
        let task = Task { await model.save() }
        await gate.waitForEntry()
        model.invalidateContext()
        gate.release(.success(repo.createResponse))
        assertNoCustomer(await task.value)
        assertHidden(model)
        XCTAssertTrue(model.displayName.isEmpty)
        XCTAssertFalse(model.canSave)
    }

    func testDraftChangedDuringCreateCannotReceiveOldCommandResult() async {
        let repo = CustomerCreationRepository()
        let gate = CustomerCreationGate<CustomerResponse>()
        repo.pendingCreate = { try await gate.wait() }
        let model = makeModel(repo)
        let task = Task { await model.save() }
        await gate.waitForEntry()
        model.address = "Edited address"
        gate.release(.success(repo.createResponse))
        assertNoCustomer(await task.value)
        assertHidden(model)
        XCTAssertEqual(model.address, "Edited address")
    }

    func testCreateDenialsClearReadAndReportToParent() async {
        for error in [APIError.missingAccessToken, denial(401), denial(403)] {
            let repo = CustomerCreationRepository()
            repo.createError = error
            var denials = 0
            let model = makeModel(repo, onDenied: { _ in denials += 1 })
            assertNoCustomer(await model.save())
            XCTAssertEqual(denials, 1)
            XCTAssertEqual(repo.createCalls.count, 1)
            XCTAssertEqual(model.errorMessage, BusinessReadAccessState.restrictedMessage)
            assertHidden(model)
        }
    }

    func testUnconfirmedWriteRetryReusesKeyForSameRequestAfterFreshRead() async {
        let repo = CustomerCreationRepository()
        repo.createError = .transport("INTERNAL_ERROR_SENTINEL")
        let model = makeModel(repo)
        assertNoCustomer(await model.save())
        XCTAssertFalse(model.errorMessage?.contains("INTERNAL_ERROR_SENTINEL") == true)
        repo.createError = nil
        repo.createResponse = .init(customer: customer(id: "created"), idempotencyReplayed: true)
        let result = await model.save()
        XCTAssertEqual(result, repo.createResponse.customer)
        XCTAssertEqual(repo.searchCalls.count, 2)
        XCTAssertEqual(repo.createCalls.count, 2)
        XCTAssertEqual(repo.createCalls[0].key.rawValue, repo.createCalls[1].key.rawValue)
        XCTAssertEqual(model.infoMessage, "Cliente recuperado de un intento anterior.")
    }

    func testChangedRequestDoesNotReusePreviousWriteKey() async {
        let repo = CustomerCreationRepository()
        repo.createError = .transport("INTERNAL_ERROR_SENTINEL")
        let model = makeModel(repo)
        _ = await model.save()
        model.displayName = "Different customer request"
        repo.createError = nil
        _ = await model.save()
        XCTAssertEqual(repo.createCalls.count, 2)
        XCTAssertNotEqual(repo.createCalls[0].key.rawValue, repo.createCalls[1].key.rawValue)
    }

    func testPendingWriteRemainsSingleFlightEvenIfDraftIsCleared() async {
        let repo = CustomerCreationRepository()
        let gate = CustomerCreationGate<CustomerResponse>()
        repo.pendingCreate = { try await gate.wait() }
        let model = makeModel(repo)
        let task = Task { await model.save() }
        await gate.waitForEntry()
        model.clearSensitiveProjections()
        fill(model)
        assertNoCustomer(await model.save())
        XCTAssertEqual(repo.createCalls.count, 1)
        gate.release(.success(repo.createResponse))
        assertNoCustomer(await task.value)
        assertHidden(model)
    }

    func testNativeDuplicateSelectionRequiresFreshAuthorizedExactRead() async {
        let repo = CustomerCreationRepository()
        repo.searchResponse = .init(customers: [customer()])
        let model = makeModel(repo)
        _ = await model.save()
        let result = await model.selectDuplicateCandidate()
        XCTAssertEqual(result, customer())
        XCTAssertEqual(repo.searchCalls.count, 2)
        XCTAssertTrue(repo.createCalls.isEmpty)
        XCTAssertTrue(model.canPublish(customer()))
    }

    func testNativeDuplicateSelectionDenialCannotReturnCachedCustomer() async {
        let repo = CustomerCreationRepository()
        repo.searchResponse = .init(customers: [customer()])
        let model = makeModel(repo)
        _ = await model.save()
        repo.searchError = denial(403)
        assertNoCustomer(await model.selectDuplicateCandidate())
        assertHidden(model)
        assertNoCustomer(model.useDuplicateCandidate())
    }

    func testMissingOrChangedSelectedDuplicateCannotBeHandedOff() async {
        for rows in [[], [customer(name: "Changed customer")]] {
            let repo = CustomerCreationRepository()
            repo.searchResponse = .init(customers: [customer()])
            let model = makeModel(repo)
            _ = await model.save()
            repo.searchResponse = .init(customers: rows)
            assertNoCustomer(await model.selectDuplicateCandidate())
            XCTAssertNil(model.createdCustomer)
            XCTAssertTrue(repo.createCalls.isEmpty)
        }
    }

    func testLegacySelectionCannotReviveCandidateAfterAccessDenialAndRecovery() async {
        let repo = CustomerCreationRepository()
        repo.searchResponse = .init(customers: [customer()])
        let model = makeModel(repo)
        _ = await model.save()
        _ = model.recordAccessFailure(denial(403))
        assertNoCustomer(model.useDuplicateCandidate())
        fill(model)
        repo.searchResponse = .init(customers: [])
        _ = await model.save()
        assertNoCustomer(model.useDuplicateCandidate())
    }

    func testEveryDraftFieldChangeInvalidatesPreviousCandidate() async {
        let edits: [(CustomerCreateViewModel) -> Void] = [
            { $0.identificationType = .foreign }, { $0.identificationNumber = "OTHER" },
            { $0.displayName = "Changed" }, { $0.email = "changed" },
            { $0.phone = "changed" }, { $0.address = "changed" }
        ]
        for edit in edits {
            let repo = CustomerCreationRepository()
            repo.searchResponse = .init(customers: [customer()])
            let model = makeModel(repo)
            _ = await model.save()
            edit(model)
            assertHidden(model)
            assertNoCustomer(model.useDuplicateCandidate())
            XCTAssertFalse(model.canConfirmDuplicateCreation)
        }
    }

    func testDenialPropagatesThroughRealPickerAndDirectoryParents() async {
        let repo = CustomerCreationRepository()
        repo.searchResponse = .init(customers: [customer()])
        let picker = CustomerPickerViewModel(organizationId: "org-1", effectivePermissions: ["business.full_access"], customersRepository: repo)
        let directory = CustomerDirectoryViewModel(organizationId: "org-1", effectivePermissions: ["business.full_access"], customersRepository: repo)
        await picker.search()
        await directory.search()
        let pickerGeneration = picker.accessGeneration
        let directoryGeneration = directory.accessGeneration
        let fromPicker = makeModel(repo,
            contextCurrent: { picker.accessGeneration == pickerGeneration && picker.canCreate },
            onDenied: { _ = picker.recordAccessFailure($0) })
        let fromDirectory = makeModel(repo,
            contextCurrent: { directory.accessGeneration == directoryGeneration && directory.canCreate },
            onDenied: { _ = directory.recordAccessFailure($0) })
        repo.searchError = denial(403)
        assertNoCustomer(await fromPicker.save())
        assertNoCustomer(await fromDirectory.save())
        XCTAssertTrue(picker.customers.isEmpty)
        XCTAssertTrue(directory.customers.isEmpty)
        XCTAssertFalse(fromPicker.canPresentForm)
        XCTAssertFalse(fromDirectory.canPresentForm)
        repo.searchError = nil
        await picker.search()
        await directory.search()
        XCTAssertFalse(fromPicker.canPresentForm)
        XCTAssertFalse(fromDirectory.canPresentForm)
    }

    func testPublishedReceiptCannotBeUsedAfterParentContextChanges() async {
        let repo = CustomerCreationRepository()
        var contextCurrent = true
        let model = makeModel(repo, contextCurrent: { contextCurrent })
        let result = await model.save()
        XCTAssertEqual(result, repo.createResponse.customer)
        contextCurrent = false
        XCTAssertFalse(model.canPublish(repo.createResponse.customer))
        assertHidden(model)
    }

    func testRealRepositoryPreservesReadHeadersAndCreatePayload() async throws {
        let client = CustomerCreationAPIClient()
        let model = CustomerCreateViewModel(organizationId: "org-1",
            customersRepository: CustomersAPIRepository(apiClient: client), effectivePermissions: ["business.full_access"])
        fill(model)
        let result = await model.save()
        XCTAssertNotNil(result)
        let calls = client.recorded()
        XCTAssertEqual(calls.map(\.method), ["GET", "POST"])
        XCTAssertTrue(calls.allSatisfy { $0.path == "/api/v1/business/customers" && $0.headers[BusinessHeaders.organizationId] == "org-1" })
        XCTAssertEqual(calls.first?.query["q"], "DOCONE")
        XCTAssertEqual(calls.first?.query["limit"], "8")
        XCTAssertEqual(calls.first?.query["status"], "active")
        XCTAssertTrue(calls.last?.headers[BusinessHeaders.idempotencyKey]?.hasPrefix("customer-create-") == true)
        let payload = try XCTUnwrap(calls.last?.body)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        XCTAssertEqual(body["displayName"] as? String, "Customer example")
        XCTAssertEqual(body["identification"] as? String, "Doc-One")
    }

    func testRealRepositoryDenialsOnReadOrWriteCannotPublishCustomer() async {
        for method in ["GET", "POST"] {
            for error in [APIError.missingAccessToken, denial(401), denial(403)] {
                let client = CustomerCreationAPIClient(errorMethod: method, error: error)
                let model = CustomerCreateViewModel(organizationId: "org-1",
                    customersRepository: CustomersAPIRepository(apiClient: client), effectivePermissions: ["business.full_access"])
                fill(model)
                assertNoCustomer(await model.save())
                assertHidden(model)
                XCTAssertEqual(client.recorded().count, method == "GET" ? 1 : 2)
            }
        }
    }

    func testFinalConsumerAndUnsearchableIdentificationNeverReachCreate() async {
        let repo = CustomerCreationRepository()
        let model = makeModel(repo)
        model.identificationType = .finalConsumer
        assertNoCustomer(await model.save())
        model.identificationType = .cedula
        model.identificationNumber = "---"
        assertNoCustomer(await model.save())
        XCTAssertTrue(repo.searchCalls.isEmpty)
        XCTAssertTrue(repo.createCalls.isEmpty)
    }

    func testMalformedCommandReceiptCannotConfirmCreate() async {
        for receipt in [customer(id: " "), BusinessCustomerPresentation.finalConsumer] {
            let repo = CustomerCreationRepository()
            repo.createResponse = .init(customer: receipt)
            let model = makeModel(repo)
            assertNoCustomer(await model.save())
            assertHidden(model)
            XCTAssertNotNil(model.errorMessage)
        }
    }

    private func makeModel(_ repo: CustomerCreationRepository, permissions: Set<String> = ["business.full_access"],
        contextCurrent: @escaping () -> Bool = { true }, onDenied: @escaping (APIError) -> Void = { _ in }) -> CustomerCreateViewModel {
        let model = CustomerCreateViewModel(organizationId: "org-1", customersRepository: repo,
            effectivePermissions: permissions, isContextCurrent: contextCurrent, onAccessDenied: onDenied)
        fill(model)
        return model
    }
    private func fill(_ model: CustomerCreateViewModel) {
        model.identificationType = .passport
        model.identificationNumber = "Doc-One"
        model.displayName = "Customer example"
    }
    private func fillOptionalFields(_ model: CustomerCreateViewModel) {
        model.email = ["customer", "example.invalid"].joined(separator: "@")
        model.phone = String(repeating: "1", count: 7)
        model.address = "Example address"
    }
    private func customer(id: String = "customer-1", name: String = "Customer example", status: String? = nil) -> BusinessCustomer {
        .init(id: id, displayName: name, identificationType: .passport, identificationNumber: "Doc-One", status: status)
    }
    private func denial(_ status: Int) -> APIError {
        .server(statusCode: status, code: nil, message: "INTERNAL_ERROR_SENTINEL", requestId: nil)
    }
    private func assertNoCustomer(_ value: BusinessCustomer?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(value, file: file, line: line)
    }
    private func assertHidden(_ model: CustomerCreateViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(model.createdCustomer, file: file, line: line)
        XCTAssertNil(model.duplicateCandidate, file: file, line: line)
        XCTAssertFalse(model.canUseDuplicateCandidate, file: file, line: line)
    }
}

@MainActor
private final class CustomerCreationRepository: CustomersRepository {
    struct SearchCall { let organizationId: String; let query: String; let limit: Int }
    struct CreateCall { let organizationId: String; let key: IdempotencyKey; let request: CreateCustomerRequest }
    var searchCalls: [SearchCall] = []
    var createCalls: [CreateCall] = []
    var searchResponse = CustomersSearchResponse(customers: [])
    var createResponse = CustomerResponse(customer: .init(id: "created-1", displayName: "Customer example",
        identificationType: .passport, identificationNumber: "Doc-One"))
    var searchError: APIError?
    var searchErrorAt: Int?
    var createError: APIError?
    var pendingSearch: (() async throws -> CustomersSearchResponse)?
    var pendingCreate: (() async throws -> CustomerResponse)?
    func search(organizationId: String, query: String, limit: Int) async throws -> CustomersSearchResponse {
        let index = searchCalls.count
        searchCalls.append(.init(organizationId: organizationId, query: query, limit: limit))
        if let pendingSearch { self.pendingSearch = nil; return try await pendingSearch() }
        if let searchError, searchErrorAt == nil || searchErrorAt == index { throw searchError }
        return searchResponse
    }
    func create(organizationId: String, idempotencyKey: IdempotencyKey, request: CreateCustomerRequest) async throws -> CustomerResponse {
        createCalls.append(.init(organizationId: organizationId, key: idempotencyKey, request: request))
        if let pendingCreate { self.pendingCreate = nil; return try await pendingCreate() }
        if let createError { throw createError }
        return createResponse
    }
}

@MainActor
private final class CustomerCreationGate<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Error>?
    private var pending: Result<Value, Error>?
    private var entered = false
    func wait() async throws -> Value {
        entered = true
        if let pending { return try pending.get() }
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }
    func release(_ result: Result<Value, Error>) {
        if let continuation { self.continuation = nil; continuation.resume(with: result) }
        else { pending = result }
    }
    func waitForEntry(file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2000 {
            if entered { return }
            await Task.yield()
        }
        XCTFail("Customer operation did not start", file: file, line: line)
    }
}

private final class CustomerCreationAPIClient: APIClient, @unchecked Sendable {
    struct Call: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        let query: [String: String]
        let body: Data?
    }
    private let lock = NSLock()
    private var calls: [Call] = []
    private let errorMethod: String?
    private let error: APIError?
    init(errorMethod: String? = nil, error: APIError? = nil) { self.errorMethod = errorMethod; self.error = error }
    func recorded() -> [Call] { lock.lock(); defer { lock.unlock() }; return calls }
    private func record(_ call: Call) { lock.lock(); defer { lock.unlock() }; calls.append(call) }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        record(.init(method: request.method.rawValue, path: request.path, headers: request.headers,
            query: Dictionary(uniqueKeysWithValues: request.queryItems.compactMap { item in item.value.map { (item.name, $0) } }), body: request.body))
        if request.method.rawValue == errorMethod, let error { throw error }
        if let response = CustomersSearchResponse(customers: []) as? Response { return response }
        if let response = CustomerResponse(customer: .init(id: "created-1", displayName: "Customer example",
            identificationType: .passport, identificationNumber: "Doc-One")) as? Response { return response }
        throw APIError.decodingFailed("Controlled response type mismatch")
    }
}
