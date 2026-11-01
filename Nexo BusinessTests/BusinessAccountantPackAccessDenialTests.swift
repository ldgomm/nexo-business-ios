import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessAccountantPackAccessDenialTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let offline = APIError.transport("Offline")
    private var denials: [APIError] {
        [forbidden, .server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil), .missingAccessToken]
    }

    private func makeModel(
        _ repository: AccountantPackAccessRepository,
        selection: (any BusinessSelectionStoring)? = nil,
        tokens: (any AuthTokenStoring)? = nil
    ) -> BusinessAccountantPackViewModel {
        let model = BusinessAccountantPackViewModel(
            repository: repository,
            selectionStore: selection ?? AccountantPackSelectionStore(),
            tokenStore: tokens ?? AccountantPackTokenStore()
        )
        model.year = 2026; model.month = 9
        model.branchId = "branch_test"; model.activityId = "activity_test"
        return model
    }

    private func hidden(_ model: BusinessAccountantPackViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(model.isAccessDenied, file: file, line: line)
        XCTAssertNil(model.localFileURL, file: file, line: line)
        XCTAssertNil(model.successMessage, file: file, line: line)
        XCTAssertEqual(model.errorMessage, BusinessReadAccessState.restrictedMessage, file: file, line: line)
    }

    private func noFile(_ model: BusinessAccountantPackViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(model.localFileURL, file: file, line: line)
        XCTAssertNil(model.successMessage, file: file, line: line)
    }

    func testDownloadDenialsRemoveAnAlreadySharedReference() async {
        for error in denials {
            let p = AccountantPackAccessRepository(); let model = makeModel(p)
            await model.download(); XCTAssertNotNil(model.localFileURL)
            p.failure = error; await model.download(); hidden(model)
            XCTAssertFalse(model.isDownloading); XCTAssertTrue(model.canDownload)
        }
    }

    func testOrdinaryFailureDoesNotLeaveThePreviousZipAvailable() async {
        let p = AccountantPackAccessRepository(); let model = makeModel(p)
        await model.download(); p.failure = offline; await model.download()
        noFile(model); XCTAssertFalse(model.isAccessDenied); XCTAssertFalse(model.isDownloading)
        XCTAssertNotNil(model.errorMessage); XCTAssertTrue(model.canDownload)
    }

    func testMissingOrBlankSessionCannotStartARequest() async {
        for token in [nil, "", " \n"] as [String?] {
            let p = AccountantPackAccessRepository(); let tokens = AccountantPackTokenStore()
            let model = makeModel(p, tokens: tokens); await model.download()
            tokens.value = token; await model.download(); hidden(model)
            XCTAssertEqual(p.requests.count, 1)
        }
    }

    func testMissingOrganizationCannotStartARequestOrKeepOldZip() async {
        for org in [nil, "", " \n"] as [String?] {
            let p = AccountantPackAccessRepository(); let selection = AccountantPackSelectionStore()
            let model = makeModel(p, selection: selection); await model.download()
            selection.value = .init(organizationId: org); await model.download(); hidden(model)
            XCTAssertEqual(p.requests.count, 1)
        }
    }

    func testFreshAuthorizedDownloadRecoversWithOnlyTheNewFile() async {
        let p = AccountantPackAccessRepository(); let model = makeModel(p)
        await model.download(); model.recordAccessFailure(forbidden)
        p.file = AccountantPackAccessRepository.file(named: "fresh.zip"); await model.download()
        XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.localFileURL, p.file.localURL)
        XCTAssertEqual(model.successMessage, "ZIP descargado: fresh.zip"); XCTAssertNil(model.errorMessage)
        XCTAssertEqual(p.requests.count, 2); XCTAssertEqual(p.otherCalls, 0)
    }

    func testRecoveryRemainsConcealedUntilDownloadFinishes() async {
        let p = AccountantPackAccessRepository(); let model = makeModel(p); model.recordAccessFailure(forbidden)
        let held = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await held.value() }
        let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
        hidden(model); XCTAssertTrue(model.isDownloading); XCTAssertFalse(model.canDownload)
        held.resolve(p.file); await task.value
        XCTAssertFalse(model.isAccessDenied); XCTAssertNotNil(model.localFileURL)
    }

    func testFailedRecoveryKeepsConcealmentForDenialAndTransport() async {
        for error in denials + [offline] {
            let p = AccountantPackAccessRepository(); let model = makeModel(p); await model.download()
            model.recordAccessFailure(forbidden); p.failure = error; await model.download(); hidden(model)
            XCTAssertTrue(model.canDownload); XCTAssertFalse(model.isDownloading)
        }
    }

    func testChangingInputsOrClearingAFileDoesNotRecoverDeniedAccess() async {
        let p = AccountantPackAccessRepository(); let model = makeModel(p); model.recordAccessFailure(forbidden)
        model.month = 10; model.year = 2027; model.branchId = "next_branch"; model.activityId = "next_activity"
        model.clearDownload(); hidden(model); XCTAssertEqual(p.requests.count, 0)
        await model.download(); XCTAssertFalse(model.isAccessDenied)
    }

    func testConfiguringNewDependenciesDoesNotRecoverDeniedAccess() async {
        let p = AccountantPackAccessRepository(); let model = makeModel(p); model.recordAccessFailure(forbidden)
        let next = AccountantPackAccessRepository()
        model.configure(repository: next, selectionStore: AccountantPackSelectionStore(), tokenStore: AccountantPackTokenStore())
        hidden(model); XCTAssertTrue(model.canDownload)
        await model.download(); XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(next.requests.count, 1)
    }

    func testNonFileResponseCannotRecoverOrEnableSharing() async throws {
        let p = AccountantPackAccessRepository(); let model = makeModel(p); model.recordAccessFailure(forbidden)
        let remote = try XCTUnwrap(URL(string: "https://example.invalid/pack.zip"))
        p.file = .init(localURL: remote, fileName: "pack.zip", contentType: "application/zip", sizeBytes: 12)
        await model.download(); hidden(model)
    }

    func testArgumentsUseCapturedTrimmedScopeAndPeriod() async {
        let p = AccountantPackAccessRepository()
        let selection = AccountantPackSelectionStore(); selection.value = .init(organizationId: " org_test ", branchId: "ignored_branch", activityId: "ignored_activity")
        let model = makeModel(p, selection: selection); model.year = 2025; model.month = 2
        model.branchId = " chosen_branch \n"; model.activityId = " chosen_activity "
        await model.download()
        XCTAssertEqual(p.requests, [.init(organizationId: "org_test", branchId: "chosen_branch", activityId: "chosen_activity", year: 2025, month: 2)])
        XCTAssertEqual(p.otherCalls, 0)
    }

    func testInvalidFormCannotMakeARequestEvenByCallingModelDirectly() async {
        for index in 0..<8 {
            let p = AccountantPackAccessRepository(); let model = makeModel(p)
            switch index {
            case 0: model.month = 0
            case 1: model.month = 13
            case 2: model.year = 0
            case 3: model.year = 10000
            case 4: model.branchId = ""
            case 5: model.branchId = " \n"
            case 6: model.activityId = ""
            default: model.activityId = " \n"
            }
            XCTAssertFalse(model.canDownload); await model.download()
            noFile(model); XCTAssertFalse(model.isDownloading); XCTAssertEqual(p.requests.count, 0)
        }
    }

    func testUnconfiguredModelCannotDownload() async {
        let model = BusinessAccountantPackViewModel()
        XCTAssertFalse(model.canDownload); await model.download()
        noFile(model); XCTAssertFalse(model.isDownloading); XCTAssertNotNil(model.errorMessage)
    }

    func testEveryPeriodOrScopeChangeRemovesCompletedFile() async {
        for index in 0..<4 {
            let p = AccountantPackAccessRepository(); let model = makeModel(p); await model.download()
            change(index, model: model); noFile(model); XCTAssertNil(model.errorMessage)
        }
    }

    func testDuplicateDownloadsAreSingleFlight() async {
        let p = AccountantPackAccessRepository(); let model = makeModel(p)
        let held = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await held.value() }
        let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
        await model.download(); XCTAssertEqual(p.requests.count, 1); XCTAssertFalse(model.canDownload)
        held.resolve(p.file); await task.value; XCTAssertTrue(model.canDownload)
    }

    func testChangingAndReturningToInputsStillRejectsOldResponses() async {
        for index in 0..<4 {
            for failure in [nil, forbidden, offline] as [APIError?] {
                let p = AccountantPackAccessRepository(); let model = makeModel(p)
                let held = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await held.value() }
                let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
                change(index, model: model)
                model.year = 2026; model.month = 9; model.branchId = "branch_test"; model.activityId = "activity_test"
                if let failure { held.fail(failure) } else { held.resolve(p.file) }
                await task.value; noFile(model); XCTAssertFalse(model.isDownloading)
                XCTAssertFalse(model.isAccessDenied); XCTAssertNil(model.errorMessage)
            }
        }
    }

    func testOldSelectionResponsesCannotReplaceOrDenyANewDownload() async {
        for failure in [nil, forbidden, offline] as [APIError?] {
            let p = AccountantPackAccessRepository(); let model = makeModel(p)
            let held = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await held.value() }
            let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
            model.month = 10; p.handler = nil; p.file = AccountantPackAccessRepository.file(named: "current.zip")
            await model.download(); let currentURL = model.localFileURL
            if let failure { held.fail(failure) } else { held.resolve(AccountantPackAccessRepository.file(named: "old.zip")) }
            await task.value
            XCTAssertEqual(model.localFileURL, currentURL); XCTAssertNotNil(currentURL)
            XCTAssertFalse(model.isAccessDenied); XCTAssertNil(model.errorMessage)
        }
    }

    func testOldCompletionCannotStopTheNewRequestSpinner() async {
        let p = AccountantPackAccessRepository(); let model = makeModel(p)
        let old = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await old.value() }
        let first = Task { await model.download() }; await fulfillment(of: [old.entered], timeout: 3)
        model.month = 10
        let current = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await current.value() }
        let second = Task { await model.download() }; await fulfillment(of: [current.entered], timeout: 3)
        old.resolve(p.file); await first.value
        XCTAssertTrue(model.isDownloading); noFile(model)
        current.resolve(p.file); await second.value; XCTAssertFalse(model.isDownloading)
    }

    func testClearingTheSurfaceInvalidatesPendingSuccessAndFailure() async {
        for failure in [nil, forbidden, offline] as [APIError?] {
            let p = AccountantPackAccessRepository(); let model = makeModel(p)
            let held = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await held.value() }
            let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
            model.clearDownload()
            if let failure { held.fail(failure) } else { held.resolve(p.file) }
            await task.value; noFile(model); XCTAssertFalse(model.isDownloading); XCTAssertNil(model.errorMessage)
        }
    }

    func testObservedDenialInvalidatesEveryEarlierDownloadResult() async {
        for failure in [nil, forbidden, offline] as [APIError?] {
            let p = AccountantPackAccessRepository(); let model = makeModel(p)
            let held = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await held.value() }
            let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
            model.recordAccessFailure(forbidden)
            if let failure { held.fail(failure) } else { held.resolve(p.file) }
            await task.value; hidden(model); XCTAssertFalse(model.isDownloading)
        }
    }

    func testOldDenialCannotUndoAnAuthorizedRecovery() async {
        for failure in [nil, forbidden, offline] as [APIError?] {
            let p = AccountantPackAccessRepository(); let model = makeModel(p)
            let held = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await held.value() }
            let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
            model.recordAccessFailure(forbidden); p.handler = nil
            p.file = AccountantPackAccessRepository.file(named: "recovered.zip"); await model.download()
            if let failure { held.fail(failure) } else { held.resolve(AccountantPackAccessRepository.file(named: "old.zip")) }
            await task.value
            XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.localFileURL, p.file.localURL)
            XCTAssertNil(model.errorMessage); XCTAssertFalse(model.isDownloading)
        }
    }

    func testCancellationCannotPublishAFileOrReportAnAccessDenial() async {
        for failure in [nil, forbidden, offline] as [APIError?] {
            let p = AccountantPackAccessRepository(); let model = makeModel(p)
            let held = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await held.value() }
            let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
            task.cancel()
            if let failure { held.fail(failure) } else { held.resolve(p.file) }
            await task.value; noFile(model); XCTAssertFalse(model.isAccessDenied)
            XCTAssertFalse(model.isDownloading); XCTAssertNil(model.errorMessage)
        }
    }

    func testCancelledRecoveryKeepsTheRestrictedState() async {
        let p = AccountantPackAccessRepository(); let model = makeModel(p); model.recordAccessFailure(forbidden)
        let held = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await held.value() }
        let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
        task.cancel(); held.resolve(p.file); await task.value; hidden(model)
        XCTAssertFalse(model.isDownloading)
    }

    func testReconfiguringCannotPublishResponsesFromTheOldDependencies() async {
        let old = AccountantPackAccessRepository(); let model = makeModel(old)
        let held = AccountantPackHeld<BusinessExportDownloadedFile>(); old.handler = { try await held.value() }
        let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
        let current = AccountantPackAccessRepository(); current.file = AccountantPackAccessRepository.file(named: "next_context.zip")
        model.configure(repository: current, selectionStore: AccountantPackSelectionStore(), tokenStore: AccountantPackTokenStore())
        await model.download(); held.resolve(old.file); await task.value
        XCTAssertEqual(model.localFileURL, current.file.localURL); XCTAssertEqual(current.requests.count, 1)
    }

    func testOrganizationOrOperationalSelectionChangeRejectsDownloadedFile() async {
        for selection in [
            BusinessSelectionSnapshot(organizationId: "other_org", branchId: "branch_test", activityId: "activity_test"),
            .init(organizationId: "org_test", branchId: "other_branch", activityId: "activity_test"),
            .init(organizationId: "org_test", branchId: "branch_test", activityId: "other_activity"),
            .init()
        ] {
            let p = AccountantPackAccessRepository(); let store = AccountantPackSelectionStore(); let model = makeModel(p, selection: store)
            let held = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await held.value() }
            let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
            store.value = selection; held.resolve(p.file); await task.value; hidden(model)
        }
    }

    func testLogoutAndSessionReplacementRejectDownloadedFiles() async {
        for token in [nil, "replacement_session"] as [String?] {
            let p = AccountantPackAccessRepository(); let store = AccountantPackTokenStore(); let model = makeModel(p, tokens: store)
            let held = AccountantPackHeld<BusinessExportDownloadedFile>(); p.handler = { try await held.value() }
            let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
            store.value = token; held.resolve(p.file); await task.value; hidden(model)
        }
    }

    func testChangingFormDuringInitialSelectionReadPreventsHttpRequest() async {
        let p = AccountantPackAccessRepository(); let store = AccountantPackSelectionStore(); let model = makeModel(p, selection: store)
        let held = AccountantPackHeld<BusinessSelectionSnapshot>(); let original = store.value
        store.handler = { _ in try? await held.value() }
        let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
        model.month = 10; held.resolve(original); await task.value
        XCTAssertEqual(p.requests.count, 0); noFile(model); XCTAssertFalse(model.isDownloading)
    }

    func testChangingFormDuringTokenReadPreventsHttpRequest() async {
        let p = AccountantPackAccessRepository(); let store = AccountantPackTokenStore(); let model = makeModel(p, tokens: store)
        let held = AccountantPackHeld<String?>(); store.handler = { _ in try? await held.value() }
        let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
        model.branchId = "next_branch"; held.resolve(store.value); await task.value
        XCTAssertEqual(p.requests.count, 0); noFile(model); XCTAssertFalse(model.isDownloading)
    }

    func testChangedOrganizationWhileWaitingForTokenPreventsHttpRequest() async {
        let p = AccountantPackAccessRepository(); let tokens = AccountantPackTokenStore(); let selection = AccountantPackSelectionStore()
        let model = makeModel(p, selection: selection, tokens: tokens)
        let held = AccountantPackHeld<String?>(); tokens.handler = { _ in try? await held.value() }
        let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
        selection.value = .init(organizationId: "other_org"); held.resolve(tokens.value); await task.value
        XCTAssertEqual(p.requests.count, 0); hidden(model)
    }

    func testDenialDuringFinalSelectionReadPreventsPublication() async {
        let p = AccountantPackAccessRepository(); let store = AccountantPackSelectionStore(); let model = makeModel(p, selection: store)
        let held = AccountantPackHeld<BusinessSelectionSnapshot>(); let original = store.value
        store.handler = { call in
            if call == 3 { return try? await held.value() }
            return original
        }
        let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
        model.recordAccessFailure(forbidden); held.resolve(original); await task.value; hidden(model)
        XCTAssertEqual(p.requests.count, 1)
    }

    func testChangingInputsDuringFinalTokenReadPreventsPublication() async {
        let p = AccountantPackAccessRepository(); let store = AccountantPackTokenStore(); let model = makeModel(p, tokens: store)
        let held = AccountantPackHeld<String?>(); let original = store.value
        store.handler = { call in
            if call == 2 { return try? await held.value() }
            return original
        }
        let task = Task { await model.download() }; await fulfillment(of: [held.entered], timeout: 3)
        model.activityId = "next_activity"; held.resolve(original); await task.value
        noFile(model); XCTAssertFalse(model.isDownloading); XCTAssertNil(model.errorMessage)
    }

    func testNonAccessFailureCallbackDoesNotRevokeAuthorizedFile() async {
        let p = AccountantPackAccessRepository(); let model = makeModel(p); await model.download()
        XCTAssertFalse(model.recordAccessFailure(offline))
        XCTAssertEqual(model.localFileURL, p.file.localURL); XCTAssertFalse(model.isAccessDenied)
    }

    private func change(_ index: Int, model: BusinessAccountantPackViewModel) {
        switch index {
        case 0: model.month = 10
        case 1: model.year = 2027
        case 2: model.branchId = "next_branch"
        default: model.activityId = "next_activity"
        }
    }
}

@MainActor
private final class AccountantPackHeld<Value> {
    let entered = XCTestExpectation(description: "Request suspended")
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?
    func value() async throws -> Value {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending in
            continuation = pending; entered.fulfill()
        }
    }
    func resolve(_ value: Value) { finish(.success(value)) }
    func fail(_ error: Error) { finish(.failure(error)) }
    private func finish(_ value: Result<Value, Error>) {
        result = value
        continuation?.resume(with: value); continuation = nil
    }
}

@MainActor
private final class AccountantPackSelectionStore: BusinessSelectionStoring {
    var value = BusinessSelectionSnapshot(organizationId: "org_test", branchId: "branch_test", activityId: "activity_test")
    var handler: ((Int) async -> BusinessSelectionSnapshot?)?
    private var calls = 0
    func snapshot() async -> BusinessSelectionSnapshot {
        calls += 1
        if let handler, let result = await handler(calls) { return result }
        return value
    }
    func saveOrganizationId(_ organizationId: String) async throws { value = .init(organizationId: organizationId) }
    func saveOperationalContext(branchId: String, activityId: String) async throws {
        value = .init(organizationId: value.organizationId, branchId: branchId, activityId: activityId)
    }
    func clearOperationalContext() async throws { value = .init(organizationId: value.organizationId) }
    func clearAll() async throws { value = .init() }
}

@MainActor
private final class AccountantPackTokenStore: AuthTokenStoring {
    var value: String? = "fixture_session"
    var handler: ((Int) async -> String?)?
    private var calls = 0
    func tokens() async -> AuthTokens? { value.map { AuthTokens(accessToken: $0) } }
    func accessToken() async -> String? {
        calls += 1
        if let handler { return await handler(calls) }
        return value
    }
    func save(tokens: AuthTokens) async throws { value = tokens.accessToken }
    func clear() async throws { value = nil }
}

@MainActor
private final class AccountantPackAccessRepository: BusinessExportsRepository {
    struct Request: Equatable {
        let organizationId: String
        let branchId: String?
        let activityId: String?
        let year: Int
        let month: Int
    }
    var requests: [Request] = []
    var otherCalls = 0
    var failure: APIError?
    var handler: (() async throws -> BusinessExportDownloadedFile)?
    var file = AccountantPackAccessRepository.file(named: "pack.zip")
    static func file(named: String) -> BusinessExportDownloadedFile {
        .init(localURL: URL(fileURLWithPath: "/tmp/accountant-test/" + named), fileName: named, contentType: "application/zip", sizeBytes: 12)
    }
    func catalog(organizationId: String) async throws -> BusinessExportsCatalogResponse {
        otherCalls += 1; throw APIError.transport("Unused test operation")
    }
    func operationalSummary(
        organizationId: String,
        branchId: String?,
        from: String,
        to: String,
        label: String?
    ) async throws -> BusinessOperationalSummaryResponse {
        otherCalls += 1; throw APIError.transport("Unused test operation")
    }
    func downloadOperationalZip(
        organizationId: String,
        branchId: String?,
        from: String,
        to: String,
        label: String?
    ) async throws -> BusinessExportDownloadedFile {
        otherCalls += 1; throw APIError.transport("Unused test operation")
    }
    func downloadOperationalKardexCSV(
        organizationId: String,
        branchId: String,
        itemId: String,
        warehouseId: String?,
        from: String,
        to: String
    ) async throws -> BusinessExportDownloadedFile {
        otherCalls += 1; throw APIError.transport("Unused test operation")
    }
    func downloadConsolidatedKardexCSV(
        organizationId: String,
        branchId: String,
        activityId: String,
        warehouseId: String?,
        movementType: String?,
        from: String,
        to: String
    ) async throws -> BusinessExportDownloadedFile {
        otherCalls += 1; throw APIError.transport("Unused test operation")
    }
    func downloadAccountantPackDraftZip(
        organizationId: String,
        branchId: String?,
        activityId: String?,
        year: Int,
        month: Int
    ) async throws -> BusinessExportDownloadedFile {
        requests.append(.init(organizationId: organizationId, branchId: branchId, activityId: activityId, year: year, month: month))
        if let handler { return try await handler() }
        if let failure { throw failure }
        return file
    }
    func dailyMetadata(
        organizationId: String,
        branchId: String?,
        businessDate: String?
    ) async throws -> BusinessExportGenerateResponse {
        otherCalls += 1; throw APIError.transport("Unused test operation")
    }
    func generateDaily(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessExportGenerateRequest
    ) async throws -> BusinessExportGenerateResponse {
        otherCalls += 1; throw APIError.transport("Unused test operation")
    }
    func downloadDailyZip(
        organizationId: String,
        branchId: String?,
        businessDate: String?
    ) async throws -> BusinessExportDownloadedFile {
        otherCalls += 1; throw APIError.transport("Unused test operation")
    }
}
