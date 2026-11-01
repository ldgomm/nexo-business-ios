import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessProformasListReadLifetimeTests: XCTestCase {
    private let denied = APIError.server(statusCode: 403, code: nil, message: "Restringido", requestId: nil)
    private var revisions: BusinessRevisions { .init(catalogRevision: "catalog", taxConfigurationRevision: "tax") }

    private func model(_ repository: ProformasReadRepository, permissions: Set<String> = ["*"],
                       current: @escaping () -> Bool = { true }) -> BusinessProformasViewModel {
        BusinessProformasViewModel(organizationId: "org", branchId: "branch", activityId: "activity",
            revisions: revisions, effectivePermissions: permissions, repository: repository,
            isContextCurrent: current).makeNativeProformasModel()
    }

    private func unverified(_ model: BusinessProformasViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertFalse(model.canCreate, file: file, line: line)
        XCTAssertTrue(model.proformas.isEmpty, file: file, line: line)
        XCTAssertNil(model.visibleInfoMessage, file: file, line: line)
    }

    func testNativeCopyDoesNotInheritRowsCacheMessagesOrFilters() async throws {
        let repo = try ProformasReadRepository()
        let seed = BusinessProformasViewModel(organizationId: "org", branchId: "branch", activityId: "activity",
            revisions: revisions, effectivePermissions: ["*"], repository: repo)
        seed.searchText = "anterior"; seed.selectedStatus = .draft
        await seed.refresh(); seed.infoMessage = "Mensaje previo"; seed.errorMessage = "Error previo"
        let native = seed.makeNativeProformasModel()
        unverified(native); XCTAssertEqual(native.searchText, ""); XCTAssertNil(native.selectedStatus)
        XCTAssertNil(native.visibleErrorMessage)
        await native.resume(); XCTAssertEqual(repo.listQueries.count, 2); XCTAssertTrue(native.hasAuthorizedRead)
    }

    func testInactiveRefreshAndLoadIfNeededCannotStartARead() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo)
        await native.refresh(); await native.loadIfNeeded()
        unverified(native); XCTAssertTrue(repo.listQueries.isEmpty)
    }

    func testNativeReadCapturesOrganizationBranchRevisionsFiltersAndLimit() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo)
        native.searchText = "cliente"; native.selectedStatus = .draft
        await native.resume()
        let query = try XCTUnwrap(repo.listQueries.first)
        XCTAssertEqual(query.organization, "org"); XCTAssertEqual(query.branch, "branch")
        XCTAssertEqual(query.catalog, "catalog"); XCTAssertEqual(query.tax, "tax")
        XCTAssertEqual(query.search, "cliente"); XCTAssertEqual(query.status, .draft); XCTAssertEqual(query.limit, 100)
        XCTAssertEqual(native.proformas, repo.rows)
    }

    func testNativeLoadIfNeededBypassesEightSecondCache() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo)
        await native.resume(); repo.rows = []
        await native.loadIfNeeded()
        XCTAssertEqual(repo.listQueries.count, 2); XCTAssertTrue(native.hasAuthorizedRead); XCTAssertTrue(native.proformas.isEmpty)
    }

    func testDuplicateResumeDoesNotReplaceAnOwnedCurrentRead() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo)
        await native.resume(); let generation = native.accessGeneration
        await native.resume()
        XCTAssertEqual(repo.listQueries.count, 1); XCTAssertEqual(native.accessGeneration, generation)
    }

    func testSuspendClearsRowsMessagesAndCreationAuthority() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo)
        await native.resume(); native.infoMessage = "Información"; native.errorMessage = "Error"
        native.suspend()
        unverified(native); XCTAssertNil(native.visibleErrorMessage); XCTAssertFalse(native.canRefresh)
        XCTAssertFalse(native.isLoading)
    }

    func testReturnAfterSuspendRequiresItsOwnReadEvenWithinCacheWindow() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo)
        await native.resume(); let first = native.accessGeneration
        native.suspend(); repo.rows = []; await native.resume()
        XCTAssertEqual(repo.listQueries.count, 2); XCTAssertNotEqual(native.accessGeneration, first)
        XCTAssertTrue(native.hasAuthorizedRead); XCTAssertTrue(native.canCreate); XCTAssertTrue(native.proformas.isEmpty)
    }

    func testMissingNativeContextPreventsRequests() async throws {
        for missing in 0..<5 {
            let repo = try ProformasReadRepository()
            var context = ["org", "branch", "activity", "catalog", "tax"]; context[missing] = "  "
            let native = BusinessProformasViewModel(organizationId: context[0], branchId: context[1], activityId: context[2],
                revisions: .init(catalogRevision: context[3], taxConfigurationRevision: context[4]),
                effectivePermissions: ["*"], repository: repo).makeNativeProformasModel()
            await native.resume(); unverified(native); XCTAssertTrue(repo.calls.isEmpty)
        }
    }

    func testLostContextImmediatelyHidesLoadedSnapshot() async throws {
        let repo = try ProformasReadRepository(); var current = true
        let native = model(repo, current: { current }); await native.resume()
        current = false
        unverified(native); XCTAssertFalse(native.canRefresh); XCTAssertNil(native.visibleErrorMessage)
        XCTAssertNil(native.detailFromCurrentRead(for: repo.row))
    }

    func testLateSuccessAfterContextLossCannotPublish() async throws {
        let repo = try ProformasReadRepository(); var current = true
        let native = model(repo, current: { current }); let held = ProformasReadHeld<[BusinessProforma]>()
        repo.listHandler = { try await held.value() }
        let task = Task { await native.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        current = false; held.resolve(repo.rows); await task.value
        unverified(native); XCTAssertFalse(native.isLoading)
    }

    func testLateDenialAfterContextLossDoesNotRevokeNewAuthority() async throws {
        let repo = try ProformasReadRepository(); var current = true
        let native = model(repo, current: { current }); let held = ProformasReadHeld<[BusinessProforma]>()
        repo.listHandler = { try await held.value() }
        let task = Task { await native.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        current = false; held.fail(denied); await task.value
        unverified(native); XCTAssertFalse(native.isLoading); XCTAssertFalse(native.isAccessDenied)
    }

    func testPendingResponsesCannotReappearAfterSuspend() async throws {
        for failure in [false, true] {
            let repo = try ProformasReadRepository(); let native = model(repo)
            let held = ProformasReadHeld<[BusinessProforma]>(); repo.listHandler = { try await held.value() }
            let task = Task { await native.resume() }; await fulfillment(of: [held.entered], timeout: 3)
            native.suspend()
            if failure { held.fail(denied) } else { held.resolve(repo.rows) }
            await task.value; unverified(native); XCTAssertFalse(native.isAccessDenied); XCTAssertFalse(native.isLoading)
        }
    }

    func testOlderRequestCannotStopReplacementSpinner() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo)
        let first = ProformasReadHeld<[BusinessProforma]>(); let second = ProformasReadHeld<[BusinessProforma]>()
        repo.listHandler = { try await first.value() }; let a = Task { await native.resume() }
        await fulfillment(of: [first.entered], timeout: 3)
        repo.listHandler = { try await second.value() }; let b = Task { await native.refresh() }
        await fulfillment(of: [second.entered], timeout: 3)
        first.fail(denied); await a.value
        XCTAssertTrue(native.isLoading); XCTAssertFalse(native.isAccessDenied)
        second.resolve([]); await b.value
        XCTAssertTrue(native.hasAuthorizedRead); XCTAssertFalse(native.isLoading)
    }

    func testOldSuccessCannotReplaceFreshRows() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo)
        let held = ProformasReadHeld<[BusinessProforma]>(); repo.listHandler = { try await held.value() }
        let task = Task { await native.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        repo.listHandler = nil; let fresh = try ProformasReadFixture.row(id: "fresh"); repo.rows = [fresh]
        await native.refresh(); held.resolve([repo.row]); await task.value
        XCTAssertEqual(native.proformas, [fresh]); XCTAssertTrue(native.hasAuthorizedRead)
    }

    func testCancelledRequestCannotPublishOrRevoke() async throws {
        for failure in [false, true] {
            let repo = try ProformasReadRepository(); let native = model(repo)
            let held = ProformasReadHeld<[BusinessProforma]>(); repo.listHandler = { try await held.value() }
            let task = Task { await native.resume() }; await fulfillment(of: [held.entered], timeout: 3)
            task.cancel()
            if failure { held.fail(denied) } else { held.resolve(repo.rows) }
            await task.value; unverified(native); XCTAssertFalse(native.isLoading); XCTAssertFalse(native.isAccessDenied)
        }
    }

    func testOldCancelledRequestCannotClearFreshRead() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo)
        let held = ProformasReadHeld<[BusinessProforma]>(); repo.listHandler = { try await held.value() }
        let task = Task { await native.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        task.cancel(); repo.listHandler = nil; repo.rows = []; await native.refresh()
        held.resolve([repo.row]); await task.value
        XCTAssertTrue(native.hasAuthorizedRead); XCTAssertTrue(native.proformas.isEmpty)
    }

    func testFilterChangesImmediatelyRetireRowsAndEntryAuthority() async throws {
        for status in [false, true] {
            let repo = try ProformasReadRepository(); let native = model(repo); await native.resume()
            let generation = native.accessGeneration
            if status { native.selectedStatus = .sent } else { native.searchText = "otro" }
            unverified(native); XCTAssertFalse(native.canUseSnapshot(generation: generation))
            XCTAssertNil(native.detailFromCurrentRead(for: repo.row))
        }
    }

    func testFilterChangeRetiresPendingSuccessAndDenial() async throws {
        for failure in [false, true] {
            let repo = try ProformasReadRepository(); let native = model(repo)
            let held = ProformasReadHeld<[BusinessProforma]>(); repo.listHandler = { try await held.value() }
            let task = Task { await native.resume() }; await fulfillment(of: [held.entered], timeout: 3)
            native.searchText = "otro"
            if failure { held.fail(denied) } else { held.resolve(repo.rows) }
            await task.value; unverified(native); XCTAssertFalse(native.isAccessDenied); XCTAssertFalse(native.isLoading)
        }
    }

    func testWrongOrganizationOrBranchRejectsTheEntireResponse() async throws {
        for row in [try ProformasReadFixture.row(org: "other"), try ProformasReadFixture.row(branch: "other")] {
            let repo = try ProformasReadRepository(); let native = model(repo)
            repo.rows = [repo.row, row]; await native.resume()
            unverified(native); XCTAssertNotNil(native.visibleErrorMessage)
        }
    }

    func testBlankAndDuplicateIDsRejectTheEntireResponse() async throws {
        for rows in [try [ProformasReadFixture.row(id: "")], try [ProformasReadFixture.row(id: "   ")],
                     try [ProformasReadFixture.row(), ProformasReadFixture.row()]] {
            let repo = try ProformasReadRepository(); let native = model(repo); repo.rows = rows
            await native.resume(); unverified(native); XCTAssertNotNil(native.visibleErrorMessage)
        }
    }

    func testStatusMismatchCannotBecomeAnAuthorizedFilteredList() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo); native.selectedStatus = .sent
        await native.resume(); unverified(native); XCTAssertNotNil(native.visibleErrorMessage)
    }

    func testOverflowingRequestedLimitDoesNotSilentlyDropRows() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo)
        repo.rows = try (0..<101).map { try ProformasReadFixture.row(id: "pf-\($0)") }
        await native.resume(); unverified(native); XCTAssertNotNil(native.visibleErrorMessage)
    }

    func testUnknownFilterDoesNotSendAnUnfilteredNativeQuery() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo); native.selectedStatus = .unknown
        await native.resume(); unverified(native); XCTAssertTrue(repo.calls.isEmpty)
    }

    func testTransportFailureDoesNotExposeInternalErrorOrClaimEmptySuccess() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo); await native.resume()
        repo.listError = .transport("internal database host diagnostic")
        await native.refresh(); unverified(native)
        XCTAssertEqual(native.visibleErrorMessage, "No fue posible consultar proformas. Vuelve a actualizar.")
    }

    func testValidEmptyReadIsDistinctFromUnverifiedAndAllowsCreation() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo); unverified(native)
        repo.rows = []; await native.resume()
        XCTAssertTrue(native.hasAuthorizedRead); XCTAssertTrue(native.canCreate)
        XCTAssertEqual(native.visibleInfoMessage, "No hay proformas para este filtro.")
    }

    func testDenialRequiresValidFreshReadToRecover() async throws {
        for denial in [denied, .missingAccessToken, .server(statusCode: 401, code: nil, message: "Sesión", requestId: nil)] {
            let repo = try ProformasReadRepository(); let native = model(repo)
            repo.listError = denial; await native.resume(); XCTAssertTrue(native.isAccessDenied)
            repo.listError = nil; repo.rows = [try ProformasReadFixture.row(branch: "other")]
            await native.refresh(); unverified(native); XCTAssertTrue(native.isAccessDenied)
            repo.rows = []; await native.refresh(); XCTAssertTrue(native.hasAuthorizedRead); XCTAssertFalse(native.isAccessDenied)
        }
    }

    func testExistingSharedDenialStillRemovesNativeRowsAndEntryAuthority() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo); await native.resume()
        native.accessScope.deny()
        unverified(native); XCTAssertFalse(native.canSelect(repo.row))
    }

    func testSelectionRequiresTheExactCurrentRowRatherThanJustItsID() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo); await native.resume()
        XCTAssertTrue(native.canSelect(repo.row))
        XCTAssertFalse(native.canSelect(try ProformasReadFixture.row(notes: "Cambio no leído")))
        XCTAssertFalse(native.canSelect(try ProformasReadFixture.row(id: "other")))
    }

    func testRefreshingSameRowRetiresEarlierSnapshotCallbacks() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo); await native.resume()
        let generation = native.accessGeneration; XCTAssertTrue(native.canUseSnapshot(generation: generation))
        await native.refresh()
        XCTAssertFalse(native.canUseSnapshot(generation: generation)); XCTAssertTrue(native.canSelect(repo.row))
    }

    func testNativeMutationCallbackCannotInsertOrReplaceQueriedRows() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo); await native.resume()
        native.apply(try ProformasReadFixture.row(notes: "Cambio del hijo"))
        native.apply(try ProformasReadFixture.row(id: "new"))
        XCTAssertEqual(native.proformas, repo.rows)
    }

    func testCreationCallbackRequiresCurrentGenerationAndMatchingScope() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo); await native.resume()
        let generation = native.accessGeneration
        XCTAssertTrue(native.canAcceptCreated(try ProformasReadFixture.row(id: "new"), generation: generation))
        for row in [try ProformasReadFixture.row(org: "other"), try ProformasReadFixture.row(branch: "other"),
                    try ProformasReadFixture.row(activity: "other"), try ProformasReadFixture.row(id: " ")] {
            XCTAssertFalse(native.canAcceptCreated(row, generation: generation))
        }
        native.suspend(); await native.resume()
        XCTAssertFalse(native.canAcceptCreated(repo.row, generation: generation))
    }

    func testReadPermissionDoesNotGrantCreationPermission() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo, permissions: ["business.proformas.view"])
        await native.resume(); XCTAssertTrue(native.hasAuthorizedRead); XCTAssertFalse(native.canCreate)
        XCTAssertFalse(native.canAcceptCreated(repo.row, generation: native.accessGeneration))
    }

    func testMissingReadPermissionNeverStartsNativeRequest() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo, permissions: [])
        await native.resume(); unverified(native); XCTAssertTrue(repo.calls.isEmpty)
    }

    func testDetailEntryPerformsExistingOwnGetBeforePublishing() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo); await native.resume()
        let detail = try XCTUnwrap(native.detailFromCurrentRead(for: repo.row))
        XCTAssertNil(detail.proforma); XCTAssertFalse(detail.canSend)
        await detail.load(); XCTAssertEqual(repo.getIDs, [repo.row.id]); XCTAssertEqual(detail.proforma, repo.row)
    }

    func testBranchListDoesNotInventAnActivityQueryThatRepositoryLacks() async throws {
        let repo = try ProformasReadRepository(); let native = model(repo)
        repo.rows = [try ProformasReadFixture.row(activity: "another-activity")]
        await native.resume(); XCTAssertTrue(native.hasAuthorizedRead); XCTAssertEqual(native.proformas, repo.rows)
    }

    func testContextInvalidationRequiresAnotherOwnedReadAfterRecovery() async throws {
        let repo = try ProformasReadRepository(); var current = true
        let native = model(repo, current: { current }); await native.resume(); let generation = native.accessGeneration
        current = false; native.invalidateContext(); current = true
        unverified(native); await native.resume()
        XCTAssertTrue(native.hasAuthorizedRead); XCTAssertEqual(repo.listQueries.count, 2)
        XCTAssertFalse(native.canUseSnapshot(generation: generation))
    }
}

@MainActor
private enum ProformasReadFixture {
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
    static func conversion(saleId: String = "sale", embedded: Bool = false, forbidden: Bool = false) throws -> BusinessProformaConvertToSaleResponse {
        var value: [String: Any] = ["saleId": saleId, "wasAlreadyConverted": false, "calledSri": forbidden]
        if embedded { value["proforma"] = ["id": "pf", "organizationId": "org", "branchId": "branch", "activityId": "activity", "status": "CONVERTED", "convertedSaleId": saleId] }
        return try JSONDecoder.nexoDefault.decode(BusinessProformaConvertToSaleResponse.self, from: JSONSerialization.data(withJSONObject: value))
    }
    static func document() -> BusinessProformaDownloadedDocument {
        .init(localURL: URL(fileURLWithPath: "/tmp/proforma-access-test.html"), fileName: "proforma.html", contentType: "text/html", sizeBytes: 12)
    }
}

@MainActor
private final class ProformasReadHeld<Value> {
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
private final class ProformasReadRepository: BusinessProformasRepository {
    var row: BusinessProforma
    var rows: [BusinessProforma]
    var conversion: BusinessProformaConvertToSaleResponse
    var listError: APIError?, getError: APIError?, downloadError: APIError?
    var actionErrors: [String: APIError] = [:]
    var listHandler: (() async throws -> [BusinessProforma])?
    var getHandler: (() async throws -> BusinessProforma)?
    var downloadHandler: (() async throws -> BusinessProformaDownloadedDocument)?
    var actionHandler: ((String) async throws -> BusinessProforma)?
    var calls: [String] = []
    var getIDs: [String] = []
    struct Query {
        let organization: String
        let branch: String
        let catalog: String
        let tax: String
        let status: BusinessProformaStatus?
        let search: String
        let limit: Int
    }
    var listQueries: [Query] = []
    init() throws {
        let initial = try ProformasReadFixture.row(); row = initial; rows = [initial]; conversion = try ProformasReadFixture.conversion()
    }
    private func action(_ name: String, status: BusinessProformaStatus) async throws -> BusinessProforma {
        calls.append(name)
        if let error = actionErrors[name] { throw error }
        if let actionHandler { return try await actionHandler(name) }
        row = try ProformasReadFixture.row(status: status)
        return row
    }
    func listProformas(
        organizationId: String,
        branchId: String,
        revisions: BusinessRevisions,
        status: BusinessProformaStatus?,
        search: String,
        limit: Int
    ) async throws -> [BusinessProforma] {
        listQueries.append(Query(organization: organizationId, branch: branchId,
            catalog: revisions.catalogRevision, tax: revisions.taxConfigurationRevision,
            status: status, search: search, limit: limit))
        calls.append("list"); if let listHandler { return try await listHandler() }; if let listError { throw listError }; return rows
    }
    func getProforma(
        organizationId: String,
        proformaId: String
    ) async throws -> BusinessProforma {
        calls.append("get"); getIDs.append(proformaId); if let getHandler { return try await getHandler() }; if let getError { throw getError }; return row
    }
    func createProforma(
        organizationId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CreateBusinessProformaRequest
    ) async throws -> BusinessProforma {
        return try await action("create", status: .draft)
    }
    func updateDraft(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: UpdateDraftBusinessProformaRequest
    ) async throws -> BusinessProforma {
        return try await action("update", status: .draft)
    }
    func send(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey
    ) async throws -> BusinessProforma {
        return try await action("send", status: .sent)
    }
    func accept(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey
    ) async throws -> BusinessProforma {
        return try await action("accept", status: .accepted)
    }
    func reject(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        reason: String
    ) async throws -> BusinessProforma {
        return try await action("reject", status: .rejected)
    }
    func expire(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey
    ) async throws -> BusinessProforma {
        return try await action("expire", status: .expired)
    }
    func createRevision(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CreateBusinessProformaRevisionRequest
    ) async throws -> BusinessProforma {
        return try await action("revision", status: .draft)
    }
    func convertToSale(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey
    ) async throws -> BusinessProformaConvertToSaleResponse {
        calls.append("convert")
        if let error = actionErrors["convert"] { throw error }
        row = try ProformasReadFixture.row(status: .converted, saleId: conversion.saleId)
        return conversion
    }
    func downloadDocumentHtml(
        organizationId: String,
        proformaId: String
    ) async throws -> BusinessProformaDownloadedDocument {
        calls.append("download"); if let downloadHandler { return try await downloadHandler() }; if let downloadError { throw downloadError }; return ProformasReadFixture.document()
    }
}

