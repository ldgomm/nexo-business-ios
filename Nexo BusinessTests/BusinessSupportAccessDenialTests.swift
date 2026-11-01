import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSupportAccessDenialTests: XCTestCase {
    func testOnlyOwnSuccessfulReadPublishesNotificationFields() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        assertHidden(model)
        await model.refresh()
        XCTAssertTrue(model.hasLoaded)
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertEqual(model.unreadCount, 2)
        XCTAssertEqual(model.latestTitle, "Support update")
        XCTAssertEqual(model.latestSummary, "A new reply is available")
        XCTAssertNil(model.statusMessage)
    }

    func testEmptyServerPageIsAnAuthorizedRead() async {
        let repository = SupportAccessRepository()
        repository.response = .init(items: [], unreadCount: 0, limit: 50, unreadOnly: false)
        let model = makeModel(repository)
        await model.refresh()
        XCTAssertEqual(model.state, .loaded)
        XCTAssertTrue(model.hasLoaded)
        XCTAssertEqual(model.unreadCount, 0)
        XCTAssertNil(model.latestTitle)
    }

    func testServerCountIsNotRecalculatedFromCurrentPage() async {
        let repository = SupportAccessRepository()
        repository.response = .init(items: [], unreadCount: 17, limit: 50)
        let model = makeModel(repository)
        await model.refresh()
        XCTAssertTrue(model.hasLoaded)
        XCTAssertEqual(model.unreadCount, 17)
    }

    func testMissingPermissionMakesNoRequestAndCannotClaimLoaded() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository, context: context(permissions: []))
        await model.refresh()
        assertHidden(model)
        XCTAssertEqual(model.state, .restricted)
        XCTAssertTrue(repository.calls.isEmpty)
    }

    func testUncontractedPermissionAliasesDoNotBroadenAccess() async {
        let permissionSets: [Set<String>] = [["*"], ["business.support.read"], ["business.support.notifications.read"]]
        for permissions in permissionSets {
            let repository = SupportAccessRepository()
            let model = makeModel(repository, context: context(permissions: permissions))
            await model.refresh()
            XCTAssertTrue(repository.calls.isEmpty)
            assertHidden(model)
        }
    }

    func testIncompleteOrMismatchingSelectionMakesNoRequest() async {
        let scopes = [context(organizationId: ""), context(selectedOrganizationId: "other-org"),
            context(branchId: " "), context(activityId: ""), context(actorId: ""), context(selectionActive: false)]
        for scope in scopes {
            let repository = SupportAccessRepository()
            let model = makeModel(repository, context: scope)
            await model.refresh()
            XCTAssertTrue(repository.calls.isEmpty)
            assertHidden(model)
        }
    }

    func testSessionAndAuthorizationErrorsConcealPreviouslyReadNotifications() async {
        for error in [APIError.missingAccessToken, denial(401), denial(403)] {
            let repository = SupportAccessRepository()
            let model = makeModel(repository)
            await model.refresh()
            repository.error = error
            await model.refresh()
            assertHidden(model)
            XCTAssertEqual(model.state, .restricted)
            XCTAssertEqual(model.lastErrorMessage, BusinessReadAccessState.restrictedMessage)
        }
    }

    func testGenericFailureIsNotMarkedLoadedAndDoesNotLeakDetails() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        await model.refresh()
        repository.error = .transport("INTERNAL_ERROR_SENTINEL")
        await model.refresh()
        assertHidden(model)
        XCTAssertEqual(model.state, .failed)
        XCTAssertFalse(model.lastErrorMessage?.contains("INTERNAL_ERROR_SENTINEL") == true)
    }

    func testRefreshIfNeededRetriesAfterFailure() async {
        let repository = SupportAccessRepository()
        repository.error = .transport("INTERNAL_ERROR_SENTINEL")
        let model = makeModel(repository)
        await model.refreshIfNeeded()
        XCTAssertFalse(model.hasLoaded)
        repository.error = nil
        await model.refreshIfNeeded()
        XCTAssertEqual(repository.calls.count, 2)
        XCTAssertTrue(model.hasLoaded)
    }

    func testRefreshIfNeededRetriesAfterAccessDenial() async {
        let repository = SupportAccessRepository()
        repository.error = denial(403)
        let model = makeModel(repository)
        await model.refreshIfNeeded()
        repository.error = nil
        let gate = SupportAccessGate()
        repository.pending = { try await gate.wait() }
        let retry = Task { await model.refreshIfNeeded() }
        await gate.waitForEntry()
        XCTAssertTrue(model.isLoading)
        XCTAssertEqual(model.state, .loading)
        await model.refreshIfNeeded()
        XCTAssertEqual(repository.calls.count, 2)
        gate.release(.success(repository.response))
        await retry.value
        XCTAssertTrue(model.hasLoaded)
        XCTAssertFalse(model.accessScope.isDenied)
    }

    func testRefreshIfNeededReusesOnlySuccessfulOwnRead() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        await model.refreshIfNeeded()
        await model.refreshIfNeeded()
        XCTAssertEqual(repository.calls.count, 1)
    }

    func testStartingRefreshImmediatelyConcealsOldNotification() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        await model.refresh()
        let gate = SupportAccessGate()
        repository.pending = { try await gate.wait() }
        let task = Task { await model.refresh() }
        await gate.waitForEntry()
        assertHidden(model)
        XCTAssertTrue(model.isLoading)
        gate.release(.success(repository.response))
        await task.value
        XCTAssertTrue(model.hasLoaded)
    }

    func testRefreshIfNeededDoesNotDuplicateCurrentRequest() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        let gate = SupportAccessGate()
        repository.pending = { try await gate.wait() }
        let task = Task { await model.refreshIfNeeded() }
        await gate.waitForEntry()
        await model.refreshIfNeeded()
        XCTAssertEqual(repository.calls.count, 1)
        gate.release(.success(repository.response))
        await task.value
    }

    func testExplicitNewerReadWinsOverLateSuccess() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        let gate = SupportAccessGate()
        repository.pending = { try await gate.wait() }
        let task = Task { await model.refresh() }
        await gate.waitForEntry()
        await model.refresh()
        gate.release(.success(.init(items: [.init(id: "old", title: "Old response")], unreadCount: 99)))
        await task.value
        XCTAssertEqual(model.latestTitle, "Support update")
        XCTAssertEqual(model.unreadCount, 2)
    }

    func testLateDenialCannotConcealNewerSuccessfulRead() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        let gate = SupportAccessGate()
        repository.pending = { try await gate.wait() }
        let task = Task { await model.refresh() }
        await gate.waitForEntry()
        await model.refresh()
        gate.release(.failure(denial(403)))
        await task.value
        XCTAssertTrue(model.hasLoaded)
        XCTAssertFalse(model.accessScope.isDenied)
    }

    func testSharedDenialHidesOtherConsumerAndRecoveryCannotReviveOldRead() async {
        let scope = BusinessSupportNotificationReadScope()
        let firstRepo = SupportAccessRepository()
        let secondRepo = SupportAccessRepository()
        let first = BusinessSupportNotificationsViewModel(repository: firstRepo, context: context(), accessScope: scope)
        let second = BusinessSupportNotificationsViewModel(repository: secondRepo, context: context(), accessScope: scope)
        await first.refresh()
        await second.refresh()
        firstRepo.error = denial(403)
        await first.refresh()
        assertHidden(second)
        firstRepo.error = nil
        await first.refresh()
        XCTAssertTrue(first.hasLoaded)
        assertHidden(second)
        await second.refreshIfNeeded()
        XCTAssertTrue(second.hasLoaded)
    }

    func testPeerDenialInvalidatesInFlightSuccess() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        let gate = SupportAccessGate()
        repository.pending = { try await gate.wait() }
        let task = Task { await model.refresh() }
        await gate.waitForEntry()
        model.accessScope.deny()
        gate.release(.success(repository.response))
        await task.value
        assertHidden(model)
        XCTAssertEqual(model.state, .restricted)
    }

    func testCancellationRejectsLateSuccessAndAllowsLaterRefresh() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        let gate = SupportAccessGate()
        repository.pending = { try await gate.wait() }
        let task = Task { await model.refresh() }
        await gate.waitForEntry()
        task.cancel()
        gate.release(.success(repository.response))
        await task.value
        assertHidden(model)
        XCTAssertFalse(model.isLoading)
        await model.refresh()
        XCTAssertTrue(model.hasLoaded)
    }

    func testCloseRejectsInFlightSuccess() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        let gate = SupportAccessGate()
        repository.pending = { try await gate.wait() }
        let task = Task { await model.refresh() }
        await gate.waitForEntry()
        model.clearSensitiveProjections()
        gate.release(.success(repository.response))
        await task.value
        assertHidden(model)
        XCTAssertEqual(model.state, .idle)
    }

    func testCloseRejectsLateFailureFromPreviousView() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        let gate = SupportAccessGate()
        repository.pending = { try await gate.wait() }
        let task = Task { await model.refresh() }
        await gate.waitForEntry()
        model.clearSensitiveProjections()
        gate.release(.failure(denial(403)))
        await task.value
        XCTAssertEqual(model.state, .idle)
        XCTAssertFalse(model.accessScope.isDenied)
    }

    func testEveryContextDimensionSeparatesPresentationIdentity() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        await model.refresh()
        let variants = [context(organizationId: "other"), context(selectedOrganizationId: "other"),
            context(branchId: "other"), context(activityId: "other"), context(actorId: "other"),
            context(permissions: ["business.full_access", "extra.permission"]), context(modules: ["extra.module"]),
            context(compositionKey: "new-composition"), context(selectionActive: false)]
        for variant in variants {
            XCTAssertNotEqual(context(), variant)
            XCTAssertFalse(model.canPresent(in: variant))
        }
        XCTAssertTrue(model.canPresent(in: context()))
    }

    func testChangingContextPermanentlyInvalidatesOldModel() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        await model.refresh()
        await model.refreshIfNeeded(context: context(actorId: "new-actor"))
        assertHidden(model)
        let count = repository.calls.count
        await model.refresh(context: context())
        XCTAssertEqual(repository.calls.count, count)
        assertHidden(model)
    }

    func testContextChangeRejectsEarlierPendingResponse() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        let gate = SupportAccessGate()
        repository.pending = { try await gate.wait() }
        let task = Task { await model.refresh() }
        await gate.waitForEntry()
        await model.refresh(context: context(branchId: "new-branch"))
        gate.release(.success(repository.response))
        await task.value
        assertHidden(model)
    }

    func testMalformedIdentifiersAndPageMetadataDoNotCountAsLoaded() async {
        let responses: [BusinessSupportNotificationsResponse] = [
            .init(items: [.init(id: "same"), .init(id: "same")], unreadCount: 2),
            .init(items: [.init(id: " ")], unreadCount: 1),
            .init(items: [.init(id: "support_notification_unknown")], unreadCount: 1),
            .init(items: [], unreadCount: 0, limit: 0),
            .init(items: [], unreadCount: 0, limit: 51),
            .init(items: (0..<51).map { .init(id: "item-\($0)") }, unreadCount: 51)
        ]
        for response in responses {
            let repository = SupportAccessRepository()
            repository.response = response
            let model = makeModel(repository)
            await model.refresh()
            assertHidden(model)
            XCTAssertEqual(model.state, .failed)
        }
    }

    func testAbsentOptionalTitlesAndPageMetadataRemainValid() async {
        let repository = SupportAccessRepository()
        repository.response = .init(items: [.init(id: "notification-1")], unreadCount: 1)
        let model = makeModel(repository)
        await model.refresh()
        XCTAssertTrue(model.hasLoaded)
        XCTAssertNil(model.latestTitle)
        XCTAssertNil(model.latestSummary)
    }

    func testRequestUsesExactContextAndExistingReadParameters() async {
        let repository = SupportAccessRepository()
        let model = makeModel(repository)
        await model.refresh()
        let call = repository.calls.first
        XCTAssertEqual(call?.organizationId, "org-1")
        XCTAssertEqual(call?.branchId, "branch-1")
        XCTAssertEqual(call?.limit, 20)
        XCTAssertNil(call?.unreadOnly)
    }

    func testRealRepositoryUsesGETAndScopedHeadersWithoutAddingActivityContract() async {
        let client = SupportAccessAPIClient()
        let repository = BusinessSupportNotificationsAPIRepository(apiClient: client)
        let model = BusinessSupportNotificationsViewModel(repository: repository, context: context())
        await model.refresh()
        let calls = client.recorded()
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.method, "GET")
        XCTAssertEqual(calls.first?.path, "/api/v1/business/support/notifications")
        XCTAssertEqual(calls.first?.headers[BusinessHeaders.organizationId], "org-1")
        XCTAssertEqual(calls.first?.headers[BusinessHeaders.branchId], "branch-1")
        XCTAssertEqual(calls.first?.query["limit"], "20")
        XCTAssertTrue(model.hasLoaded)
    }

    func testRealRepositoryAccessErrorsAreConcealedByModel() async {
        for error in [APIError.missingAccessToken, denial(401), denial(403)] {
            let client = SupportAccessAPIClient(error: error)
            let model = BusinessSupportNotificationsViewModel(
                repository: BusinessSupportNotificationsAPIRepository(apiClient: client), context: context())
            await model.refresh()
            assertHidden(model)
            XCTAssertEqual(model.state, .restricted)
        }
    }

    func testRealRepositoryStillClampsLimitsAndEncodesUnreadFilter() async throws {
        let client = SupportAccessAPIClient()
        let repository = BusinessSupportNotificationsAPIRepository(apiClient: client)
        _ = try await repository.listNotifications(organizationId: "org-1", branchId: "branch-1", limit: 100, unreadOnly: true)
        _ = try await repository.listNotifications(organizationId: "org-1", branchId: "branch-1", limit: 0, unreadOnly: false)
        let calls = client.recorded()
        XCTAssertEqual(calls.map { $0.query["limit"] }, ["50", "1"])
        XCTAssertEqual(calls.map { $0.query["unreadOnly"] }, ["true", "false"])
    }

    private func assertHidden(_ model: BusinessSupportNotificationsViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasLoaded, file: file, line: line)
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertEqual(model.unreadCount, 0, file: file, line: line)
        XCTAssertNil(model.latestTitle, file: file, line: line)
        XCTAssertNil(model.latestSummary, file: file, line: line)
        XCTAssertNotNil(model.statusMessage, file: file, line: line)
    }

    private func makeModel(_ repository: SupportAccessRepository, context value: BusinessSupportNotificationContext? = nil) -> BusinessSupportNotificationsViewModel {
        BusinessSupportNotificationsViewModel(repository: repository, context: value ?? context())
    }
    private func context(organizationId: String = "org-1", selectedOrganizationId: String = "org-1",
                         branchId: String = "branch-1", activityId: String = "activity-1", actorId: String = "actor-1",
                         permissions: Set<String> = ["business.full_access"], modules: Set<String> = [],
                         compositionKey: String = "composition", selectionActive: Bool = true) -> BusinessSupportNotificationContext {
        .init(organizationId: organizationId, selectedOrganizationId: selectedOrganizationId, branchId: branchId,
            activityId: activityId, actorId: actorId, permissions: permissions, modules: modules,
            compositionKey: compositionKey, selectionActive: selectionActive)
    }
    private func denial(_ code: Int) -> APIError {
        .server(statusCode: code, code: nil, message: "INTERNAL_ERROR_SENTINEL", requestId: nil)
    }
}

private struct SupportAccessCall: Sendable {
    let organizationId: String
    let branchId: String
    let limit: Int
    let unreadOnly: Bool?
}

@MainActor
private final class SupportAccessRepository: BusinessSupportNotificationsRepository {
    var response = BusinessSupportNotificationsResponse(items: [
        .init(id: "notification-1", title: "Support update", summary: "A new reply is available")
    ], unreadCount: 2, limit: 20)
    var error: APIError?
    var calls: [SupportAccessCall] = []
    var pending: (() async throws -> BusinessSupportNotificationsResponse)?
    func listNotifications(organizationId: String, branchId: String, limit: Int, unreadOnly: Bool?) async throws -> BusinessSupportNotificationsResponse {
        calls.append(.init(organizationId: organizationId, branchId: branchId, limit: limit, unreadOnly: unreadOnly))
        if let pending { self.pending = nil; return try await pending() }
        if let error { throw error }
        return response
    }
}

@MainActor
private final class SupportAccessGate {
    private var continuation: CheckedContinuation<BusinessSupportNotificationsResponse, Error>?
    private var pending: Result<BusinessSupportNotificationsResponse, Error>?
    private var entered = false
    func wait() async throws -> BusinessSupportNotificationsResponse {
        entered = true
        if let pending { return try pending.get() }
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }
    func release(_ result: Result<BusinessSupportNotificationsResponse, Error>) {
        if let continuation { self.continuation = nil; continuation.resume(with: result) }
        else { pending = result }
    }
    func waitForEntry(file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2000 {
            if entered { return }
            await Task.yield()
        }
        XCTFail("Notification read did not start", file: file, line: line)
    }
}

private final class SupportAccessAPIClient: APIClient, @unchecked Sendable {
    struct Call: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        let query: [String: String]
    }
    private var calls: [Call] = []
    private let lock = NSLock()
    private let error: APIError?
    init(error: APIError? = nil) { self.error = error }
    func recorded() -> [Call] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }
    private func record(_ call: Call) {
        lock.lock()
        defer { lock.unlock() }
        calls.append(call)
    }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        record(.init(method: request.method.rawValue, path: request.path, headers: request.headers,
            query: Dictionary(uniqueKeysWithValues: request.queryItems.compactMap { item in
                item.value.map { (item.name, $0) }
            })))
        if let error { throw error }
        guard let response = BusinessSupportNotificationsResponse(items: [], unreadCount: 0, limit: 50) as? Response else {
            throw APIError.decodingFailed("Controlled response type mismatch")
        }
        return response
    }
}
