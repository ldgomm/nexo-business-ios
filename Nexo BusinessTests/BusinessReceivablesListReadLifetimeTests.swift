import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessReceivablesListReadLifetimeTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)

    private func model(_ repo: ReceivablesLifetimeReceivables,
                       customers: ReceivablesLifetimeCustomers? = nil,
                       permissions: Set<String> = ["receivables.view", "receivables.collect", "customers.view"],
                       organization: String = "org_test", branch: String = "branch_test", customer: String? = nil,
                       current: @escaping () -> Bool = { true }) -> ReceivablesListViewModel {
        ReceivablesListViewModel(organizationId: organization, branchId: branch, customerId: customer,
            effectivePermissions: permissions, receivablesRepository: repo, customersRepository: customers)
            .makeNativeReceivablesModel(isContextCurrent: current)
    }

    private func debt(id: String = "receivable_test", sale: String = "sale_test", customer: String? = "customer_test",
                      branch: String? = "branch_test", name: String? = "Cliente de prueba",
                      snapshot: ReceivableCustomerSnapshot? = nil, balance: String = "12.00", status: String = "open") -> ReceivableRecord {
        ReceivableRecord(id: id, saleId: sale, customerId: customer, customerName: name, customerSnapshot: snapshot,
            branchId: branch, status: status, amount: MoneyAmount(amount: "12.00"), balance: MoneyAmount(amount: balance))
    }

    private func customer(_ id: String, name: String = "Nombre verificado") -> BusinessCustomer {
        BusinessCustomer(id: id, displayName: name, identificationType: .cedula, identificationNumber: "1712345678")
    }

    private func hidden(_ model: ReceivablesListViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertTrue(model.receivables.isEmpty, file: file, line: line)
        XCTAssertTrue(model.visibleReceivables.isEmpty, file: file, line: line)
        XCTAssertNil(model.total, file: file, line: line)
        XCTAssertNil(model.hasMore, file: file, line: line)
        XCTAssertNil(model.selectedReceivable, file: file, line: line)
        XCTAssertFalse(model.canCollect, file: file, line: line)
    }

    func testNativeCopyDropsLoadedRowsCountsSelectionAndQuery() async {
        let repo = ReceivablesLifetimeReceivables()
        let seed = ReceivablesListViewModel(organizationId: "org_test", branchId: "branch_test",
            effectivePermissions: ["receivables.view", "receivables.collect"], receivablesRepository: repo)
        await seed.refresh()
        seed.query = "Cliente"
        let value = seed.makeNativeReceivablesModel()
        hidden(value)
        XCTAssertEqual(value.query, "")
        XCTAssertEqual(value.activeSummaryText, "Sin verificar")
        XCTAssertEqual(seed.receivables.count, 1)
        await value.resume()
        XCTAssertEqual(repo.listCalls, 2)
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testInitialListDoesNotClaimEmptyOrAllowSelection() {
        let value = model(ReceivablesLifetimeReceivables())
        hidden(value)
        XCTAssertFalse(value.select(debt()))
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.activeSummaryText, "Sin verificar")
    }

    func testOwnReadPreservesCanonicalQueryAndBackendCounts() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo, customer: "customer_test")
        value.selectedFilter = .settled
        repo.items = [debt(balance: "0.00", status: "paid")]
        repo.hasMore = true
        await value.refresh()
        XCTAssertEqual(repo.lastOrganization, "org_test")
        XCTAssertEqual(repo.lastCustomerId, "customer_test")
        XCTAssertEqual(repo.lastStatus, ReceivablesListFilter.settled.queryValue)
        XCTAssertEqual(repo.lastLimit, 100)
        XCTAssertEqual(value.total, 1)
        XCTAssertEqual(value.hasMore, true)
        XCTAssertEqual(value.receivables, repo.items)
        XCTAssertFalse(value.canCollect(repo.items[0]))
    }

    func testAuthorizedEmptyReadIsDistinctFromMissingRead() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        repo.items = []
        await value.refresh()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.total, 0)
        XCTAssertEqual(value.hasMore, false)
        XCTAssertEqual(value.activeSummaryText, "0 de 0 cuentas")
        XCTAssertFalse(value.isAccessDenied)
    }

    func testMissingPermissionAndMissingContextStartNoRead() async {
        for index in 0..<3 {
            let repo = ReceivablesLifetimeReceivables()
            let value = model(repo, permissions: index == 0 ? [] : ["receivables.view"],
                organization: index == 1 ? " " : "org_test", branch: index == 2 ? "" : "branch_test")
            await value.resume()
            hidden(value)
            XCTAssertEqual(repo.listCalls, 0)
            XCTAssertNotNil(value.errorMessage)
        }
    }

    func testForeignBranchCustomerSnapshotBlankAndDuplicateRowsCannotPublish() async {
        let invalid: [[ReceivableRecord]] = [
            [debt(branch: "other_branch")], [debt(customer: "other_customer")],
            [debt(snapshot: ReceivableCustomerSnapshot(id: "other_customer", displayName: "Ajeno"))],
            [debt(id: " ")], [debt(sale: "")], [debt(), debt()]
        ]
        for rows in invalid {
            let repo = ReceivablesLifetimeReceivables(), value = model(repo, customer: "customer_test")
            repo.items = rows
            await value.refresh()
            hidden(value)
            XCTAssertNotNil(value.errorMessage)
        }
    }

    func testOmittedBranchRetainsScopedDTOCompatibility() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        repo.items = [debt(branch: nil)]
        await value.refresh()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.receivables, repo.items)
    }

    func testLocalSearchNarrowsVerifiedRowsWithoutNewRequest() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        repo.items = [debt(), debt(id: "r_other", sale: "sale_other", customer: "other", name: "Otro")]
        await value.refresh()
        value.query = "sale_other"
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.visibleReceivables.map(\.id), ["r_other"])
        XCTAssertFalse(value.select(repo.items[0]))
        XCTAssertEqual(repo.listCalls, 1)
    }

    func testRefreshConcealsPreviousRowsAndSelectionImmediately() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        await value.refresh()
        XCTAssertTrue(value.select(repo.items[0]))
        let held = ReceivablesLifetimeHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let work = Task { await value.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        hidden(value)
        XCTAssertTrue(value.isLoading)
        held.resolve(ReceivablesListResponse(receivables: []))
        await work.value
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testFilterChangeRetiresReadAndRejectsOldResponse() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        let held = ReceivablesLifetimeHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let work = Task { await value.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.selectedFilter = .all
        hidden(value)
        repo.listHandler = nil
        repo.items = [debt(id: "new")]
        await value.refresh()
        held.resolve(ReceivablesListResponse(receivables: [debt(id: "old")]))
        await work.value
        XCTAssertEqual(value.receivables.map(\.id), ["new"])
        XCTAssertEqual(repo.lastStatus, ReceivablesListFilter.all.queryValue)
    }

    func testOldCompletionCannotClearReplacementLoadingOrPublishRows() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        let first = ReceivablesLifetimeHeld<ReceivablesListResponse>(), second = ReceivablesLifetimeHeld<ReceivablesListResponse>()
        repo.listHandler = { try await first.value() }
        let a = Task { await value.refresh() }
        await fulfillment(of: [first.entered], timeout: 2)
        repo.listHandler = { try await second.value() }
        let b = Task { await value.refresh() }
        await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(ReceivablesListResponse(receivables: [debt(id: "old")]))
        await a.value
        XCTAssertTrue(value.isLoading)
        hidden(value)
        second.resolve(ReceivablesListResponse(receivables: [debt(id: "new")]))
        await b.value
        XCTAssertEqual(value.receivables.map(\.id), ["new"])
        XCTAssertFalse(value.isLoading)
    }

    func testCancelledReadCannotPublishLateSuccess() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        let held = ReceivablesLifetimeHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let work = Task { await value.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        work.cancel()
        held.resolve(ReceivablesListResponse(receivables: [debt()]))
        await work.value
        hidden(value)
        XCTAssertFalse(value.isLoading)
        XCTAssertNil(value.errorMessage)
    }

    func testRepositoryCancellationConcealsWithoutRawError() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        await value.refresh()
        repo.listHandler = { throw CancellationError() }
        await value.refresh()
        hidden(value)
        XCTAssertNil(value.errorMessage)
    }

    func testCurrentDenialsClearAndFreshReadRecovers() async {
        let failures: [APIError] = [forbidden, .missingAccessToken,
            .server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)]
        for failure in failures {
            let repo = ReceivablesLifetimeReceivables(), value = model(repo)
            await value.refresh()
            repo.listFailure = failure
            await value.refresh()
            hidden(value)
            XCTAssertTrue(value.isAccessDenied)
            XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
            repo.listFailure = nil
            await value.refresh()
            XCTAssertTrue(value.hasAuthorizedRead)
            XCTAssertFalse(value.isAccessDenied)
        }
    }

    func testLateDenialCannotRevokeNewerRead() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        let held = ReceivablesLifetimeHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let work = Task { await value.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        repo.listHandler = nil
        await value.refresh()
        held.fail(forbidden)
        await work.value
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.isAccessDenied)
    }

    func testTransportFailureCannotRetainPriorDataOrRawMessage() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        await value.refresh()
        repo.listFailure = .transport("Private diagnostic payload")
        await value.refresh()
        hidden(value)
        XCTAssertNotNil(value.errorMessage)
        XCTAssertFalse(value.errorMessage?.contains("Private diagnostic") == true)
    }

    func testSuspendResumeRequiresNewReadDespiteRecentCache() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        await value.resume()
        await value.resume()
        XCTAssertEqual(repo.listCalls, 1)
        value.suspend()
        hidden(value)
        await value.refresh()
        XCTAssertEqual(repo.listCalls, 1)
        await value.resume()
        XCTAssertEqual(repo.listCalls, 2)
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testContextLossConcealsBeforeCallbackAndPermanentInvalidationCannotResume() async {
        let repo = ReceivablesLifetimeReceivables()
        var current = true
        let value = model(repo, current: { current })
        await value.refresh()
        current = false
        hidden(value)
        XCTAssertTrue(value.isAccessDenied)
        value.invalidateContext()
        current = true
        await value.resume()
        hidden(value)
        XCTAssertEqual(repo.listCalls, 1)
    }

    func testAlreadyCancelledTaskStartsNoRepositoryWork() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        let gate = ReceivablesLifetimeHeld<Bool>()
        let work = Task { _ = try? await gate.value(); await value.resume() }
        await fulfillment(of: [gate.entered], timeout: 2)
        work.cancel()
        gate.resolve(true)
        await work.value
        XCTAssertEqual(repo.listCalls, 0)
        hidden(value)
    }

    func testRepeatedResumeIsSingleFlightWhileReadIsPending() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        let held = ReceivablesLifetimeHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let work = Task { await value.resume() }
        await fulfillment(of: [held.entered], timeout: 2)
        await value.resume()
        XCTAssertEqual(repo.listCalls, 1)
        held.resolve(ReceivablesListResponse(receivables: [debt()]))
        await work.value
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testCustomerNameUsesExactIdEvenWhenAnotherResultComesFirst() async {
        let repo = ReceivablesLifetimeReceivables(), customers = ReceivablesLifetimeCustomers()
        let value = model(repo, customers: customers)
        repo.items = [debt(name: nil)]
        let rows = [customer("other", name: "Ajeno"), customer("customer_test")]
        customers.handler = { CustomersSearchResponse(customers: rows) }
        await value.refresh()
        XCTAssertEqual(value.receivables.first?.customerName, "Nombre verificado")
        XCTAssertEqual(customers.queries, ["customer_test"])
    }

    func testUnmatchedCustomerNeverAdoptsFirstSearchResult() async {
        let repo = ReceivablesLifetimeReceivables(), customers = ReceivablesLifetimeCustomers()
        let value = model(repo, customers: customers)
        repo.items = [debt(name: nil)]
        let other = customer("other", name: "Ajeno")
        customers.handler = { CustomersSearchResponse(customers: [other]) }
        await value.refresh()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertNil(value.receivables.first?.customerName)
        XCTAssertFalse(value.receivables.first?.hasResolvableCustomerName == true)
    }

    func testDuplicateExactCustomerMatchesCannotPublish() async {
        let repo = ReceivablesLifetimeReceivables(), customers = ReceivablesLifetimeCustomers()
        let value = model(repo, customers: customers)
        repo.items = [debt(name: nil)]
        let exact = customer("customer_test")
        customers.handler = { CustomersSearchResponse(customers: [exact, exact]) }
        await value.refresh()
        hidden(value)
        XCTAssertNotNil(value.errorMessage)
    }

    func testCustomerNameCacheOnlyReusesTheSameIdWithinOneRead() async {
        let repo = ReceivablesLifetimeReceivables(), customers = ReceivablesLifetimeCustomers()
        let value = model(repo, customers: customers)
        repo.items = [debt(name: nil), debt(id: "second", name: nil)]
        let exact = customer("customer_test")
        customers.handler = { CustomersSearchResponse(customers: [exact]) }
        await value.refresh()
        XCTAssertEqual(customers.calls, 1)
        XCTAssertEqual(value.receivables.compactMap(\.customerName), ["Nombre verificado", "Nombre verificado"])
        await value.refresh()
        XCTAssertEqual(customers.calls, 2)
    }

    func testEnrichmentDenialConcealsAndStopsRemainingLookups() async {
        let repo = ReceivablesLifetimeReceivables(), customers = ReceivablesLifetimeCustomers()
        let value = model(repo, customers: customers)
        repo.items = [debt(name: nil), debt(id: "second", customer: "second_customer", name: nil)]
        customers.failure = forbidden
        await value.refresh()
        hidden(value)
        XCTAssertTrue(value.isAccessDenied)
        XCTAssertEqual(customers.calls, 1)
    }

    func testEnrichmentTransportFailureKeepsFreshUnnamedDebt() async {
        let repo = ReceivablesLifetimeReceivables(), customers = ReceivablesLifetimeCustomers()
        let value = model(repo, customers: customers)
        repo.items = [debt(name: nil)]
        customers.failure = .transport("Private lookup diagnostic")
        await value.refresh()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.receivables, repo.items)
        XCTAssertNil(value.errorMessage)
    }

    func testSuspensionDuringEnrichmentRejectsLateNameAndStopsNextLookup() async {
        let repo = ReceivablesLifetimeReceivables(), customers = ReceivablesLifetimeCustomers()
        let value = model(repo, customers: customers)
        repo.items = [debt(name: nil), debt(id: "second", customer: "second_customer", name: nil)]
        let held = ReceivablesLifetimeHeld<CustomersSearchResponse>()
        customers.handler = { try await held.value() }
        let work = Task { await value.refresh() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend()
        held.resolve(CustomersSearchResponse(customers: [customer("customer_test")]))
        await work.value
        hidden(value)
        XCTAssertEqual(customers.calls, 1)
    }

    func testSelectionRequiresExactCurrentRowAndOnlyOneDestination() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        await value.refresh()
        XCTAssertFalse(value.select(debt(balance: "1.00")))
        XCTAssertFalse(value.select(debt(id: "unknown")))
        XCTAssertTrue(value.select(repo.items[0]))
        XCTAssertFalse(value.select(repo.items[0]))
        XCTAssertTrue(value.canPresentSelection(generation: value.accessGeneration))
    }

    func testReceiptsRequireExplicitGenerationAndSameAccountSaleCustomerAndBranch() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        await value.refresh()
        XCTAssertTrue(value.select(repo.items[0]))
        let generation = value.accessGeneration
        XCTAssertFalse(value.applyCollectionUpdate(debt(balance: "9.00")))
        for wrong in [debt(id: "other"), debt(sale: "other"), debt(customer: "other"), debt(branch: "other")] {
            XCTAssertFalse(value.applyCollectionUpdate(wrong, generation: generation))
        }
        let updated = debt(balance: "9.00", status: "partially_collected")
        XCTAssertTrue(value.applyCollectionUpdate(updated, generation: generation))
        XCTAssertEqual(value.receivables, [updated])
        XCTAssertEqual(value.selectedReceivable, updated)
        XCTAssertEqual(value.total, 1)
    }

    func testReturningFromCollectionRequiresFreshReadAndRejectsOldReceipt() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        await value.refresh()
        XCTAssertTrue(value.select(repo.items[0]))
        let generation = value.accessGeneration
        XCTAssertTrue(value.finishSelection())
        hidden(value)
        XCTAssertFalse(value.finishSelection())
        XCTAssertFalse(value.applyCollectionUpdate(debt(balance: "9.00"), generation: generation))
        await value.resume()
        XCTAssertEqual(repo.listCalls, 2)
    }

    func testCurrentCollectionDenialRetiresTheParentList() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        await value.refresh()
        XCTAssertTrue(value.select(repo.items[0]))
        let child = value.makeCollectionViewModel(for: repo.items[0], cashRepository: ReceivablesLifetimeCash())
        child.selectedMethod = .transfer
        repo.collectFailure = forbidden
        await child.collect()
        hidden(value)
        XCTAssertTrue(value.isAccessDenied)
        XCTAssertEqual(repo.collectCalls, 1)
    }

    func testOldChildDenialCannotRevokeAReplacementList() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        await value.refresh()
        XCTAssertTrue(value.select(repo.items[0]))
        let child = value.makeCollectionViewModel(for: repo.items[0], cashRepository: ReceivablesLifetimeCash())
        child.selectedMethod = .transfer
        let held = ReceivablesLifetimeHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let work = Task { await child.collect() }
        await fulfillment(of: [held.entered], timeout: 2)
        await value.refresh()
        held.fail(forbidden)
        await work.value
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNil(child.updatedReceivable)
    }

    func testRetiredChildCannotStartCashReadOrCollection() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo), cash = ReceivablesLifetimeCash()
        await value.refresh()
        XCTAssertTrue(value.select(repo.items[0]))
        let child = value.makeCollectionViewModel(for: repo.items[0], cashRepository: cash)
        child.selectedMethod = .transfer
        value.suspend()
        await child.load()
        await child.collect()
        XCTAssertEqual(cash.calls, 0)
        XCTAssertEqual(repo.collectCalls, 0)
        XCTAssertFalse(child.canCollect)
    }

    func testLateChildBalanceFailureCannotStartFallbackAfterParentRetirement() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        await value.refresh()
        XCTAssertTrue(value.select(repo.items[0]))
        let child = value.makeCollectionViewModel(for: repo.items[0], cashRepository: ReceivablesLifetimeCash())
        child.selectedMethod = .transfer
        let held = ReceivablesLifetimeHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let work = Task { await child.collect() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend()
        held.fail(APIError.server(statusCode: 422, code: nil, message: "Collection amount cannot exceed receivable balance.", requestId: nil))
        await work.value
        XCTAssertEqual(repo.listCalls, 1)
        XCTAssertNil(child.updatedReceivable)
        XCTAssertNil(child.paymentResult)
    }

    func testCurrentBoundCollectionKeepsRequestAndIdempotencyContract() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        await value.refresh()
        XCTAssertTrue(value.select(repo.items[0]))
        let child = value.makeCollectionViewModel(for: repo.items[0], cashRepository: ReceivablesLifetimeCash())
        child.selectedMethod = .transfer
        child.amount = " 3.00 "
        child.reference = " REF "
        child.note = " Note "
        await child.collect()
        XCTAssertEqual(repo.lastCollectOrganization, "org_test")
        XCTAssertEqual(repo.lastRequest?.receivableId, "receivable_test")
        XCTAssertEqual(repo.lastRequest?.saleId, "sale_test")
        XCTAssertEqual(repo.lastRequest?.amount, "3.00")
        XCTAssertEqual(repo.lastRequest?.reference, "REF")
        XCTAssertNotNil(repo.lastKey)
        XCTAssertNotNil(child.updatedReceivable)
    }

    func testCollectionFactoryWithoutSelectionCannotAuthorizeCommands() async {
        let repo = ReceivablesLifetimeReceivables(), value = model(repo)
        await value.refresh()
        let child = value.makeCollectionViewModel(for: repo.items[0], cashRepository: ReceivablesLifetimeCash())
        child.selectedMethod = .transfer
        await child.collect()
        XCTAssertEqual(repo.collectCalls, 0)
        XCTAssertFalse(child.canCollect)
    }
}

private enum ReceivablesLifetimeFixture {
    static func record(id: String = "receivable_test", saleId: String = "sale_test", customerId: String = "customer_test", balance: String = "12.00", status: String = "open", name: String = "Cliente de prueba") -> ReceivableRecord {
        ReceivableRecord(id: id, saleId: saleId, customerId: customerId, customerName: name, branchId: "branch_test", status: status, amount: MoneyAmount(amount: "12.00"), balance: MoneyAmount(amount: balance))
    }

    static var cash: CashSession {
        CashSession(id: "cash_test", branchId: "branch_test", status: "open", openedAt: nil, closedAt: nil, openingAmount: MoneyAmount(amount: "10.00"), countedAmount: nil)
    }

    static var collection: ReceivableCollectionResponse {
        ReceivableCollectionResponse(receivable: record(balance: "9.00", status: "partially_collected"), payment: PaymentRecord(id: "payment_test", saleId: "sale_test", status: "registered", method: BusinessPaymentMethod.transfer.rawValue, amount: MoneyAmount(amount: "3.00"), reference: nil, note: nil, registeredAt: nil), idempotencyReplayed: false)
    }
}

@MainActor
private final class ReceivablesLifetimeHeld<Value> {
    let entered = XCTestExpectation(description: "Repository request suspended")
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?

    func value() async throws -> Value {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending in
            continuation = pending
            entered.fulfill()
        }
    }

    func resolve(_ value: Value) { finish(.success(value)) }
    func fail(_ error: Error) { finish(.failure(error)) }
    private func finish(_ result: Result<Value, Error>) {
        self.result = result
        continuation?.resume(with: result)
        continuation = nil
    }
}

@MainActor
private final class ReceivablesLifetimeReceivables: ReceivablesRepository {
    var items: [ReceivableRecord] = [ReceivablesLifetimeFixture.record()]
    var hasMore = false
    var collectFailure: APIError?
    var listFailure: APIError?
    var collectCalls = 0
    var listCalls = 0
    var lastCustomerId: String?
    var lastOrganization: String?
    var lastStatus: String?
    var lastLimit: Int?
    var lastCollectOrganization: String?
    var lastRequest: CollectReceivableRequest?
    var lastKey: IdempotencyKey?
    var listHandler: (() async throws -> ReceivablesListResponse)?
    var collectHandler: (() async throws -> ReceivableCollectionResponse)?
    var onList: (() -> Void)?
    func list(
        organizationId: String,
        customerId: String?,
        status: String?,
        limit: Int
    ) async throws -> ReceivablesListResponse {
        listCalls += 1
        lastCustomerId = customerId
        lastOrganization = organizationId
        lastStatus = status
        lastLimit = limit
        onList?()
        if let listHandler { return try await listHandler() }
        if let listFailure { throw listFailure }
        return ReceivablesListResponse(receivables: items, total: items.count, hasMore: hasMore)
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
        collectCalls += 1
        lastCollectOrganization = organizationId
        lastRequest = request
        lastKey = idempotencyKey
        if let collectHandler { return try await collectHandler() }
        if let collectFailure { throw collectFailure }
        return ReceivablesLifetimeFixture.collection
    }

}

@MainActor
private final class ReceivablesLifetimeCash: CashRepository {
    var failure: APIError?
    var calls = 0
    var handler: (() async throws -> CashCurrentSessionResponse)?
    var onCurrent: (() -> Void)?
    func current(
        organizationId: String,
        branchId: String
    ) async throws -> CashCurrentSessionResponse {
        calls += 1
        onCurrent?()
        if let handler { return try await handler() }
        if let failure { throw failure }
        return CashCurrentSessionResponse(session: ReceivablesLifetimeFixture.cash)
    }

    func open(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: OpenCashSessionRequest
    ) async throws -> CashSessionResponse {
        throw APIError.transport("Unused test operation")
    }

    func registerMovement(
        organizationId: String,
        cashSessionId: String,
        idempotencyKey: IdempotencyKey,
        request: RegisterCashMovementRequest
    ) async throws -> CashMovementResponse {
        throw APIError.transport("Unused test operation")
    }

    func close(
        organizationId: String,
        cashSessionId: String,
        idempotencyKey: IdempotencyKey,
        request: CloseCashSessionRequest
    ) async throws -> CashSessionResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
private final class ReceivablesLifetimeCustomers: CustomersRepository {
    var failure: APIError?
    var calls = 0
    var queries: [String] = []
    var handler: (() async throws -> CustomersSearchResponse)?
    func search(
        organizationId: String,
        query: String,
        limit: Int
    ) async throws -> CustomersSearchResponse {
        calls += 1
        queries.append(query)
        if let handler { return try await handler() }
        if let failure { throw failure }
        return CustomersSearchResponse(customers: [])
    }

    func create(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CreateCustomerRequest
    ) async throws -> CustomerResponse {
        throw APIError.transport("Unused test operation")
    }

}

