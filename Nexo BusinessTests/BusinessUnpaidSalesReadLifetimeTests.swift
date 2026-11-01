import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessUnpaidSalesReadLifetimeTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: "forbidden", message: "private response", requestId: "test")

    func testNativeCopyDoesNotInheritLegacyRowsMessagesOrCache() async {
        let f = UnpaidReadFixture()
        await f.legacy.refresh()
        XCTAssertFalse(f.legacy.sales.isEmpty)
        f.legacy.errorMessage = "old error"
        f.legacy.infoMessage = "old info"
        let native = f.legacy.makeNativeUnpaidModel()
        hidden(native)
        XCTAssertNil(native.errorMessage)
        await native.resume()
        XCTAssertEqual(f.pending.calls, 2)
        XCTAssertTrue(native.hasAuthorizedRead)
    }

    func testInitialNativeStateCannotClaimEmptyResultOrPrepareDetail() {
        let f = UnpaidReadFixture()
        hidden(f.model)
        XCTAssertNil(f.model.infoMessage)
        XCTAssertFalse(f.model.select(UnpaidReadData.sale()))
        XCTAssertNil(f.model.makeSelectedUnpaidDetailViewModel(salesRepository: UnpaidReadSaleRepository()))
    }

    func testOwnReadUsesOrganizationBranchLimitAndExistingCollectionRules() async {
        let f = UnpaidReadFixture()
        f.pending.items = [UnpaidReadData.sale(id: "old", createdAt: Date(timeIntervalSince1970: 1)),
            UnpaidReadData.sale(id: "partial", payment: "partial", createdAt: Date(timeIntervalSince1970: 2)),
            UnpaidReadData.sale(id: "paid", payment: "paid"),
            UnpaidReadData.sale(id: "cancelled", status: "cancelled"),
            UnpaidReadData.sale(id: "debt", receivable: "receivable"),
            UnpaidReadData.sale(id: "unknown", payment: "unknown")]
        await f.model.refresh()
        XCTAssertEqual(f.pending.organizations, ["org_unpaid"])
        XCTAssertEqual(f.pending.branches, ["branch_unpaid"])
        XCTAssertEqual(f.pending.limits, [100])
        XCTAssertEqual(f.model.sales.map(\.id), ["partial", "old"])
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertNil(f.model.infoMessage)
    }

    func testEmptySuccessIsAuthorizedAndDoesNotDenyAccess() async {
        let f = UnpaidReadFixture()
        f.pending.items = []
        await f.model.resume()
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertNotNil(f.model.infoMessage)
        await f.model.loadIfNeeded()
        XCTAssertEqual(f.pending.calls, 1)
    }

    func testMissingPermissionMakesNoRequest() async {
        let f = UnpaidReadFixture(permissions: [])
        await f.model.refresh()
        XCTAssertEqual(f.pending.calls, 0)
        XCTAssertTrue(f.model.isAccessDenied)
        hidden(f.model)
    }

    func testExistingPermissionAliasesStillAuthorizeTheRead() async {
        for permission in ["*", "business.sales.view", "sales.view", "business.sales.create", "sales.create"] {
            let f = UnpaidReadFixture(permissions: [permission])
            await f.model.resume()
            XCTAssertTrue(f.model.hasAuthorizedRead, permission)
            XCTAssertEqual(f.pending.calls, 1, permission)
        }
    }

    func testBlankOrganizationOrBranchMakesNoRequest() async {
        for f in [UnpaidReadFixture(organization: " \n"), UnpaidReadFixture(branch: " \n")] {
            await f.model.resume()
            XCTAssertEqual(f.pending.calls, 0)
            XCTAssertTrue(f.model.isAccessDenied)
            hidden(f.model)
        }
    }

    func testForeignScopeBlankAndDuplicateIdsCannotPublish() async {
        let rows = [[UnpaidReadData.sale(organization: "other")], [UnpaidReadData.sale(branch: "other")],
                    [UnpaidReadData.sale(id: " \n")], [UnpaidReadData.sale(), UnpaidReadData.sale()]]
        for items in rows {
            let f = UnpaidReadFixture()
            f.pending.items = items
            await f.model.refresh()
            hidden(f.model)
            XCTAssertNotNil(f.model.errorMessage)
            XCTAssertFalse(f.model.isAccessDenied)
        }
    }

    func testForeignFilteredRowCannotBeSilentlyAccepted() async {
        let f = UnpaidReadFixture()
        f.pending.items = [UnpaidReadData.sale(), UnpaidReadData.sale(id: "paid", branch: "other", payment: "paid")]
        await f.model.resume()
        hidden(f.model)
        XCTAssertNotNil(f.model.errorMessage)
    }

    func testOptionalOrganizationPreservesBranchScopedResponseCompatibility() async {
        let f = UnpaidReadFixture()
        f.pending.items = [UnpaidReadData.sale(organization: nil)]
        await f.model.resume()
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertEqual(f.model.sales.count, 1)
    }

    func testRefreshConcealsRowsAndRetiresSelectionBeforeAwait() async throws {
        let f = UnpaidReadFixture()
        await f.model.resume()
        XCTAssertTrue(f.model.select(try XCTUnwrap(f.model.sales.first)))
        let generation = f.model.accessGeneration
        let held = UnpaidReadHeld<PendingSalesResponse>()
        f.pending.handler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        hidden(f.model)
        XCTAssertFalse(f.model.canPresentSelection(generation: generation))
        XCTAssertTrue(f.model.isLoading)
        held.resolve(.init(sales: [], total: 0))
        await task.value
    }

    func testLatestReadWinsAfterObsoleteSuccess() async {
        let f = UnpaidReadFixture()
        let held = UnpaidReadHeld<PendingSalesResponse>()
        f.pending.handler = { try await held.value() }
        let old = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        f.pending.handler = nil
        f.pending.items = [UnpaidReadData.sale(id: "new")]
        await f.model.refresh()
        held.resolve(.init(sales: [UnpaidReadData.sale(id: "old")], total: 1))
        await old.value
        XCTAssertEqual(f.model.sales.map(\.id), ["new"])
        XCTAssertNil(f.model.errorMessage)
    }

    func testObsoleteDenialCannotRevokeReplacementRead() async {
        let f = UnpaidReadFixture()
        let held = UnpaidReadHeld<PendingSalesResponse>()
        f.pending.handler = { try await held.value() }
        let old = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        f.pending.handler = nil
        await f.model.refresh()
        held.fail(forbidden)
        await old.value
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertNil(f.model.errorMessage)
    }

    func testObsoleteCompletionCannotClearNewRequestLoadingState() async {
        let f = UnpaidReadFixture()
        let first = UnpaidReadHeld<PendingSalesResponse>(), second = UnpaidReadHeld<PendingSalesResponse>()
        f.pending.handler = { try await first.value() }
        let old = Task { await f.model.refresh() }
        await fulfillment(of: [first.entered], timeout: 2)
        f.pending.handler = { try await second.value() }
        let next = Task { await f.model.refresh() }
        await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(.init(sales: [], total: 0))
        await old.value
        XCTAssertTrue(f.model.isLoading)
        second.resolve(.init(sales: [UnpaidReadData.sale()], total: 1))
        await next.value
        XCTAssertFalse(f.model.isLoading)
        XCTAssertTrue(f.model.hasAuthorizedRead)
    }

    func testRepeatedResumeDoesNotDuplicatePendingRead() async {
        let f = UnpaidReadFixture()
        let held = UnpaidReadHeld<PendingSalesResponse>()
        f.pending.handler = { try await held.value() }
        let task = Task { await f.model.resume() }
        await fulfillment(of: [held.entered], timeout: 2)
        await f.model.resume()
        await f.model.loadIfNeeded()
        XCTAssertEqual(f.pending.calls, 1)
        held.resolve(.init(sales: [], total: 0))
        await task.value
    }

    func testNativeTransportFailureCannotReusePreviousRowsOrExposeRawDetail() async {
        let f = UnpaidReadFixture()
        await f.model.resume()
        f.pending.failure = .transport("private customer transport detail")
        await f.model.refresh()
        hidden(f.model)
        XCTAssertNotNil(f.model.errorMessage)
        XCTAssertFalse(f.model.errorMessage?.contains("private") == true)
        XCTAssertFalse(f.model.isAccessDenied)
    }

    func testEveryCurrentDenialClearsRowsAndFreshReadCanRecover() async {
        for failure in [forbidden, APIError.missingAccessToken,
                        APIError.server(statusCode: 401, code: nil, message: "private", requestId: nil)] {
            let f = UnpaidReadFixture()
            await f.model.resume()
            f.pending.failure = failure
            await f.model.refresh()
            hidden(f.model)
            XCTAssertTrue(f.model.isAccessDenied)
            XCTAssertEqual(f.model.errorMessage, BusinessReadAccessState.restrictedMessage)
            f.pending.failure = nil
            await f.model.refresh()
            XCTAssertTrue(f.model.hasAuthorizedRead)
            XCTAssertFalse(f.model.isAccessDenied)
        }
    }

    func testDenialDuringReadPreventsLaterSuccessFromRecoveringAccess() async {
        let f = UnpaidReadFixture()
        let held = UnpaidReadHeld<PendingSalesResponse>()
        f.pending.handler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(f.model.recordAccessFailure(forbidden))
        held.resolve(.init(sales: [UnpaidReadData.sale()], total: 1))
        await task.value
        hidden(f.model)
        XCTAssertTrue(f.model.isAccessDenied)
    }

    func testCancellationDuringReadCannotPublishOrLeaveLoading() async {
        let f = UnpaidReadFixture()
        let held = UnpaidReadHeld<PendingSalesResponse>()
        f.pending.handler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel()
        held.resolve(.init(sales: [UnpaidReadData.sale()], total: 1))
        await task.value
        hidden(f.model)
        XCTAssertFalse(f.model.isLoading)
        XCTAssertNil(f.model.errorMessage)
    }

    func testCancellationErrorDoesNotBecomeEmptySuccessOrAccessDenial() async {
        let f = UnpaidReadFixture()
        f.pending.handler = { throw CancellationError() }
        await f.model.refresh()
        hidden(f.model)
        XCTAssertFalse(f.model.isLoading)
        XCTAssertNil(f.model.errorMessage)
        XCTAssertFalse(f.model.isAccessDenied)
    }

    func testAlreadyCancelledTaskMakesNoRequest() async {
        let f = UnpaidReadFixture()
        let held = UnpaidReadHeld<Bool>()
        let task = Task {
            _ = try? await held.value()
            await f.model.resume()
            await f.model.refresh()
        }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel()
        held.resolve(true)
        await task.value
        XCTAssertEqual(f.pending.calls, 0)
        hidden(f.model)
    }

    func testSuspensionConcealsStateAndReopenRequiresFreshRead() async {
        let f = UnpaidReadFixture()
        await f.model.resume()
        f.model.suspend()
        hidden(f.model)
        await f.model.refresh()
        XCTAssertEqual(f.pending.calls, 1)
        f.pending.items = [UnpaidReadData.sale(id: "reopened")]
        await f.model.resume()
        XCTAssertEqual(f.pending.calls, 2)
        XCTAssertEqual(f.model.sales.map(\.id), ["reopened"])
    }

    func testLateSuccessAfterSuspensionCannotPublish() async {
        let f = UnpaidReadFixture()
        let held = UnpaidReadHeld<PendingSalesResponse>()
        f.pending.handler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        f.model.suspend()
        held.resolve(.init(sales: [UnpaidReadData.sale()], total: 1))
        await task.value
        hidden(f.model)
        XCTAssertFalse(f.model.isLoading)
    }

    func testLateErrorAfterSuspendAndResumeCannotChangeNewRead() async {
        let f = UnpaidReadFixture()
        let held = UnpaidReadHeld<PendingSalesResponse>()
        f.pending.handler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        f.model.suspend()
        f.pending.handler = nil
        await f.model.resume()
        held.fail(APIError.transport("obsolete private result"))
        await task.value
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertNil(f.model.errorMessage)
    }

    func testContextLossHidesReadAndSelectionBeforeLifecycleNotification() async throws {
        var current = true
        let f = UnpaidReadFixture(context: { current })
        await f.model.resume()
        XCTAssertTrue(f.model.select(try XCTUnwrap(f.model.sales.first)))
        current = false
        hidden(f.model)
        XCTAssertTrue(f.model.isAccessDenied)
        XCTAssertFalse(f.model.canRefresh)
        XCTAssertNil(f.model.errorMessage)
    }

    func testContextLossDuringAwaitCannotPublish() async {
        var current = true
        let f = UnpaidReadFixture(context: { current })
        let held = UnpaidReadHeld<PendingSalesResponse>()
        f.pending.handler = { try await held.value() }
        let task = Task { await f.model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        current = false
        held.resolve(.init(sales: [UnpaidReadData.sale()], total: 1))
        await task.value
        hidden(f.model)
        current = true
        hidden(f.model)
    }

    func testPermanentContextInvalidationCannotResumeOldOwner() async {
        let f = UnpaidReadFixture()
        await f.model.resume()
        f.model.invalidateContext()
        await f.model.resume()
        await f.model.refresh()
        hidden(f.model)
        XCTAssertEqual(f.pending.calls, 1)
    }

    func testSelectionRequiresExactCurrentRowAndOnlyOneDestination() async throws {
        let f = UnpaidReadFixture()
        await f.model.resume()
        XCTAssertFalse(f.model.select(UnpaidReadData.sale(id: "foreign")))
        XCTAssertFalse(f.model.select(UnpaidReadData.sale(status: "closed")))
        let row = try XCTUnwrap(f.model.sales.first)
        XCTAssertTrue(f.model.select(row))
        XCTAssertFalse(f.model.select(row))
        XCTAssertTrue(f.model.canPresentSelection(generation: f.model.accessGeneration))
        XCTAssertFalse(f.model.canPresentSelection(generation: f.model.accessGeneration + 1))
    }

    func testDetailNeedsSelectionAndItsOwnGetBeforeDisplayingSale() async throws {
        let f = UnpaidReadFixture()
        let repo = UnpaidReadSaleRepository()
        await f.model.resume()
        let row = try XCTUnwrap(f.model.sales.first)
        let forged = f.model.makeSaleDetailViewModel(for: row, salesRepository: repo).makeNativeReadModel()
        await forged.resume()
        XCTAssertEqual(repo.readCalls, 0)
        XCTAssertNil(forged.sale)
        XCTAssertTrue(f.model.select(row))
        let detail = try XCTUnwrap(f.model.makeSelectedUnpaidDetailViewModel(salesRepository: repo)).makeNativeReadModel()
        XCTAssertNil(detail.sale)
        await detail.resume()
        XCTAssertEqual(repo.readCalls, 1)
        XCTAssertEqual(detail.sale?.id, row.id)
        XCTAssertTrue(f.model.hasSelection)
    }

    func testDetailOwnReadCannotAcceptDifferentSaleOrganizationOrBranch() async throws {
        for reply in [UnpaidReadData.sale(id: "other"), UnpaidReadData.sale(organization: "other"),
                      UnpaidReadData.sale(branch: "other")] {
            let f = UnpaidReadFixture()
            await f.model.resume()
            XCTAssertTrue(f.model.select(try XCTUnwrap(f.model.sales.first)))
            let repo = UnpaidReadSaleRepository()
            repo.readHandler = { .init(sale: reply) }
            let detail = try XCTUnwrap(f.model.makeSelectedUnpaidDetailViewModel(salesRepository: repo)).makeNativeReadModel()
            await detail.resume()
            XCTAssertEqual(repo.readCalls, 1)
            XCTAssertFalse(detail.hasAuthorizedRead)
            XCTAssertNil(detail.sale)
        }
    }

    func testReturningFromDetailRetiresParentReadAndChildAuthority() async throws {
        let f = UnpaidReadFixture()
        await f.model.resume()
        XCTAssertTrue(f.model.select(try XCTUnwrap(f.model.sales.first)))
        let repo = UnpaidReadSaleRepository()
        let detail = try XCTUnwrap(f.model.makeSelectedUnpaidDetailViewModel(salesRepository: repo)).makeNativeReadModel()
        await detail.resume()
        XCTAssertNotNil(detail.sale)
        XCTAssertTrue(f.model.finishSelection())
        hidden(f.model)
        XCTAssertNil(detail.sale)
        XCTAssertFalse(f.model.finishSelection())
        await f.model.resume()
        XCTAssertEqual(f.pending.calls, 2)
        XCTAssertFalse(f.model.hasSelection)
        await detail.refresh()
        XCTAssertEqual(repo.readCalls, 1)
    }

    func testCurrentChildDenialRevokesParentList() async throws {
        let f = UnpaidReadFixture()
        await f.model.resume()
        XCTAssertTrue(f.model.select(try XCTUnwrap(f.model.sales.first)))
        let repo = UnpaidReadSaleRepository()
        repo.readFailure = forbidden
        let detail = try XCTUnwrap(f.model.makeSelectedUnpaidDetailViewModel(salesRepository: repo)).makeNativeReadModel()
        await detail.resume()
        hidden(f.model)
        XCTAssertTrue(f.model.isAccessDenied)
        XCTAssertEqual(f.model.errorMessage, BusinessReadAccessState.restrictedMessage)
    }

    func testObsoleteChildDenialCannotRevokeReopenedList() async throws {
        let f = UnpaidReadFixture()
        await f.model.resume()
        XCTAssertTrue(f.model.select(try XCTUnwrap(f.model.sales.first)))
        let repo = UnpaidReadSaleRepository()
        let held = UnpaidReadHeld<BusinessSaleDetailResponse>()
        repo.readHandler = { try await held.value() }
        let detail = try XCTUnwrap(f.model.makeSelectedUnpaidDetailViewModel(salesRepository: repo)).makeNativeReadModel()
        let task = Task { await detail.resume() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(f.model.finishSelection())
        await f.model.resume()
        held.fail(forbidden)
        await task.value
        XCTAssertTrue(f.model.hasAuthorizedRead)
        XCTAssertFalse(f.model.isAccessDenied)
        XCTAssertNil(detail.sale)
    }

    func testSuspensionRevokesExistingChildAndFreshReadDoesNotReviveIt() async throws {
        let f = UnpaidReadFixture()
        await f.model.resume()
        let row = try XCTUnwrap(f.model.sales.first)
        XCTAssertTrue(f.model.select(row))
        let repo = UnpaidReadSaleRepository()
        let detail = try XCTUnwrap(f.model.makeSelectedUnpaidDetailViewModel(salesRepository: repo)).makeNativeReadModel()
        await detail.resume()
        f.model.suspend()
        XCTAssertNil(detail.sale)
        await f.model.resume()
        XCTAssertTrue(f.model.select(row))
        await detail.refresh()
        XCTAssertEqual(repo.readCalls, 1)
        XCTAssertNil(detail.sale)
    }

    func testLegacyTransportRetainsRowsAndRecentCacheWithoutNativeAuthority() async {
        let f = UnpaidReadFixture()
        await f.legacy.refresh()
        let expected = f.legacy.sales
        await f.legacy.loadIfNeeded()
        XCTAssertEqual(f.pending.calls, 1)
        f.pending.failure = .transport("legacy failure")
        await f.legacy.refresh()
        XCTAssertEqual(f.legacy.sales, expected)
        XCTAssertNotNil(f.legacy.errorMessage)
        XCTAssertFalse(f.legacy.hasAuthorizedRead)
        XCTAssertFalse(f.legacy.select(UnpaidReadData.sale()))
    }

    private func hidden(_ model: UnpaidSalesListViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertTrue(model.sales.isEmpty, file: file, line: line)
        XCTAssertNil(model.selectedSale, file: file, line: line)
        XCTAssertNil(model.infoMessage, file: file, line: line)
    }
}

@MainActor
private struct UnpaidReadFixture {
    let pending: UnpaidReadRepository
    let legacy: UnpaidSalesListViewModel
    let model: UnpaidSalesListViewModel
    init(permissions: Set<String> = ["business.sales.view"], organization: String = "org_unpaid",
         branch: String = "branch_unpaid", context: @escaping () -> Bool = { true }) {
        let repository = UnpaidReadRepository()
        self.pending = repository
        let legacy = UnpaidSalesListViewModel(organizationId: organization, branchId: branch,
            revisions: UnpaidReadData.revisions, effectivePermissions: permissions,
            pendingRepository: repository, isContextCurrent: context)
        self.legacy = legacy
        self.model = legacy.makeNativeUnpaidModel()
    }
}

private enum UnpaidReadData {
    static let revisions = BusinessRevisions(catalogRevision: "cat", taxConfigurationRevision: "tax")
    static func sale(id: String = "sale_unpaid", organization: String? = "org_unpaid", branch: String = "branch_unpaid",
                     status: String = "confirmed", payment: String = "unpaid", receivable: String? = nil,
                     createdAt: Date? = nil) -> BusinessSale {
        BusinessSale(id: id, organizationId: organization, branchId: branch, activityId: "activity_unpaid",
            customerId: "customer_unpaid", customerName: "Cliente de prueba", status: status, paymentStatus: payment,
            documentStatus: "not_required", receivableId: receivable,
            totals: BusinessSaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"),
                taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")), createdAt: createdAt)
    }
}

@MainActor
private final class UnpaidReadRepository: PendingOperationsRepository {
    var items: [BusinessSale] = [UnpaidReadData.sale()]
    var failure: APIError?
    var calls = 0
    var organizations: [String] = []
    var branches: [String] = []
    var limits: [Int] = []
    var handler: (() async throws -> PendingSalesResponse)?
    func pendingSales(
        organizationId: String,
        branchId: String,
        limit: Int
    ) async throws -> PendingSalesResponse {
        calls += 1
        organizations.append(organizationId); branches.append(branchId); limits.append(limit)
        if let handler { return try await handler() }
        if let failure { throw failure }
        return PendingSalesResponse(sales: items, total: items.count)
    }

    func pendingReceivables(
        organizationId: String,
        branchId: String,
        limit: Int
    ) async throws -> PendingReceivablesResponse {
        throw APIError.transport("Unused test operation")
    }

    func pendingDocuments(
        organizationId: String,
        branchId: String,
        limit: Int
    ) async throws -> PendingDocumentsResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
private final class UnpaidReadSaleRepository: SalesRepository {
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
        if let readHandler { return try await readHandler() }
        if let readFailure { throw readFailure }
        return BusinessSaleDetailResponse(sale: UnpaidReadData.sale())
    }

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest
    ) async throws -> ConfirmSaleResponse {
        confirmCalls += 1
        if let confirmHandler { return try await confirmHandler() }
        if let confirmFailure { throw confirmFailure }
        return ConfirmSaleResponse(sale: UnpaidReadData.sale(status: "confirmed"))
    }

    func cancel(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CancelSaleRequest
    ) async throws -> CancelSaleResponse {
        cancelCalls += 1
        if let cancelHandler { return try await cancelHandler() }
        if let cancelFailure { throw cancelFailure }
        return CancelSaleResponse(sale: UnpaidReadData.sale(status: "canceled"))
    }

}

@MainActor
private final class UnpaidReadHeld<Value> {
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
