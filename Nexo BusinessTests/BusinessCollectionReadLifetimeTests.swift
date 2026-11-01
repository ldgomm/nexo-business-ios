import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessCollectionReadLifetimeTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)

    private func debt(id: String = "receivable_test", sale: String = "sale_test", customer: String? = "customer_test",
                      branch: String? = "branch_test", balance: String = "12.00", status: String = "open",
                      snapshot: ReceivableCustomerSnapshot? = nil) -> ReceivableRecord {
        ReceivableRecord(id: id, saleId: sale, customerId: customer, customerName: "Cliente de prueba",
            customerSnapshot: snapshot, branchId: branch, status: status,
            amount: MoneyAmount(amount: "12.00"), balance: MoneyAmount(amount: balance))
    }

    private func payment(id: String = "payment_test", sale: String = "sale_test", method: BusinessPaymentMethod = .transfer,
                         amount: String = "3.00", currency: String = "USD") -> PaymentRecord {
        PaymentRecord(id: id, saleId: sale, status: "registered", method: method.rawValue,
            amount: MoneyAmount(amount: amount, currency: currency))
    }

    private func model(_ repo: CollectionLifetimeReceivables, cash: CollectionLifetimeCash? = nil,
                       seed: ReceivableRecord? = nil, organization: String = "org_test", branch: String = "branch_test",
                       permissions: Set<String> = ["receivables.view", "receivables.collect"],
                       current: @escaping () -> Bool = { true }, denial: @escaping (APIError) -> Void = { _ in }) -> ReceivableCollectionViewModel {
        let original = ReceivableCollectionViewModel(organizationId: organization, branchId: branch,
            receivable: seed ?? debt(), effectivePermissions: permissions, cashRepository: cash ?? CollectionLifetimeCash(),
            receivablesRepository: repo, isContextCurrent: current, onAccessDenied: denial)
        let value = original.makeNativeCollectionModel()
        value.selectedMethod = .transfer
        return value
    }

    private func hidden(_ value: ReceivableCollectionViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(value.hasAuthorizedRead, file: file, line: line)
        XCTAssertNil(value.currentReceivable, file: file, line: line)
        XCTAssertNil(value.currentBalance, file: file, line: line)
        XCTAssertNil(value.currentCashSession, file: file, line: line)
        XCTAssertNil(value.paymentResult, file: file, line: line)
        XCTAssertNil(value.updatedReceivable, file: file, line: line)
        XCTAssertNil(value.collectionResultId, file: file, line: line)
        XCTAssertEqual(value.amount, "", file: file, line: line)
        XCTAssertEqual(value.reference, "", file: file, line: line)
        XCTAssertEqual(value.note, "", file: file, line: line)
        XCTAssertFalse(value.canCollect, file: file, line: line)
    }

    func testNativeCopyDropsSeedBalanceDraftCashAndReceipt() async {
        let repo = CollectionLifetimeReceivables(), cash = CollectionLifetimeCash()
        let seed = ReceivableCollectionViewModel(organizationId: "org_test", branchId: "branch_test", receivable: debt(),
            effectivePermissions: ["receivables.view", "receivables.collect"], cashRepository: cash, receivablesRepository: repo)
        await seed.load()
        seed.selectedMethod = .transfer
        seed.amount = "3.00"
        await seed.collect()
        seed.reference = "private reference"
        seed.note = "private note"
        XCTAssertNotNil(seed.updatedReceivable)
        let value = seed.makeNativeCollectionModel()
        hidden(value)
        XCTAssertEqual(value.selectedMethod, .cash)
        XCTAssertFalse(value.isAccessDenied)
    }

    func testOwnReadUsesCanonicalQueryAndFreshBalanceInsteadOfSeed() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        repo.items = [debt(balance: "5.00")]
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.currentReceivable, repo.items.first)
        XCTAssertEqual(value.amount, "5.00")
        XCTAssertEqual(repo.lastOrganization, "org_test")
        XCTAssertEqual(repo.lastCustomerId, "customer_test")
        XCTAssertEqual(repo.lastStatus, "open,partially_paid,partially_collected,overdue,paid,collected,closed,settled")
        XCTAssertEqual(repo.lastLimit, 100)
    }

    func testPermissionAndBlankIdentityStartNoReadOrCollection() async {
        for index in 0..<5 {
            let repo = CollectionLifetimeReceivables()
            let value = model(repo, seed: debt(id: index == 3 ? "" : "receivable_test", sale: index == 4 ? " " : "sale_test"),
                organization: index == 1 ? " " : "org_test", branch: index == 2 ? "" : "branch_test",
                permissions: index == 0 ? [] : ["receivables.view", "receivables.collect"])
            await value.load()
            await value.collect()
            hidden(value)
            XCTAssertEqual(repo.listCalls, 0)
            XCTAssertEqual(repo.collectCalls, 0)
        }
    }

    func testWrongOrAmbiguousAccountIdentityCannotPublishOrStartCash() async {
        let candidates = [[debt(id: "other")], [debt(sale: "other")], [debt(customer: "other")],
            [debt(branch: "other")], [debt(snapshot: ReceivableCustomerSnapshot(id: "other"))], [debt(), debt()]]
        for rows in candidates {
            let repo = CollectionLifetimeReceivables(), cash = CollectionLifetimeCash()
            let value = model(repo, cash: cash)
            value.selectedMethod = .cash
            repo.items = rows
            await value.load()
            hidden(value)
            XCTAssertEqual(cash.calls, 0)
            XCTAssertNotNil(value.errorMessage)
        }
    }

    func testMissingAccountDoesNotReuseSeedOrClaimSettledBalance() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        repo.items = []
        repo.hasMore = true
        await value.load()
        hidden(value)
        XCTAssertFalse(value.isSettled)
        XCTAssertNotNil(value.errorMessage)
    }

    func testOptionalBranchAndMissingPaymentKeepDTOCompatibility() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo, seed: debt(branch: nil))
        repo.items = [debt(branch: nil)]
        let updated = debt(branch: nil, balance: "9.00")
        repo.collectHandler = { ReceivableCollectionResponse(receivable: updated) }
        await value.load()
        value.amount = "3.00"
        await value.collect()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.updatedReceivable, updated)
        XCTAssertNil(value.paymentResult)
        XCTAssertNotNil(value.collectionResultId)
    }

    func testFreshSettledAccountDisplaysButCannotBeCollected() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        repo.items = [debt(balance: "0.00", status: "paid")]
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertTrue(value.isSettled)
        await value.collect()
        XCTAssertEqual(repo.collectCalls, 0)
    }

    func testRefreshConcealsPreviousBalanceDraftAndResultImmediately() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        await value.load()
        value.amount = "3.00"
        await value.collect()
        value.reference = "old"
        let held = CollectionLifetimeHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        hidden(value)
        XCTAssertTrue(value.isLoadingReceivable)
        held.resolve(ReceivablesListResponse(receivables: [debt(balance: "9.00")]))
        await work.value
        XCTAssertEqual(value.amount, "9.00")
        XCTAssertNil(value.updatedReceivable)
    }

    func testLateReadCannotPublishOrClearReplacementLoading() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        let first = CollectionLifetimeHeld<ReceivablesListResponse>(), second = CollectionLifetimeHeld<ReceivablesListResponse>()
        repo.listHandler = { try await first.value() }
        let a = Task { await value.load() }
        await fulfillment(of: [first.entered], timeout: 2)
        repo.listHandler = { try await second.value() }
        let b = Task { await value.load() }
        await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(ReceivablesListResponse(receivables: [debt(balance: "1.00")]))
        await a.value
        hidden(value)
        XCTAssertTrue(value.isLoadingReceivable)
        second.resolve(ReceivablesListResponse(receivables: [debt(balance: "8.00")]))
        await b.value
        XCTAssertEqual(value.amount, "8.00")
        XCTAssertFalse(value.isLoadingReceivable)
    }

    func testCancelledReadCannotPublishLateSuccess() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        let held = CollectionLifetimeHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        work.cancel()
        held.resolve(ReceivablesListResponse(receivables: [debt()]))
        await work.value
        hidden(value)
        XCTAssertFalse(value.isLoadingReceivable)
        XCTAssertNil(value.errorMessage)
    }

    func testCurrentReadDenialsClearAndNotifyParent() async {
        for failure in [forbidden, .missingAccessToken, .server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)] {
            let repo = CollectionLifetimeReceivables()
            var denials = 0
            let value = model(repo, denial: { _ in denials += 1 })
            await value.load()
            repo.listFailure = failure
            await value.load()
            hidden(value)
            XCTAssertTrue(value.isAccessDenied)
            XCTAssertEqual(denials, 1)
            XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
        }
    }

    func testLateReadDenialCannotRevokeNewerRead() async {
        let repo = CollectionLifetimeReceivables()
        var denials = 0
        let value = model(repo, denial: { _ in denials += 1 })
        let held = CollectionLifetimeHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        repo.listHandler = nil
        await value.load()
        held.fail(forbidden)
        await work.value
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(denials, 0)
    }

    func testRecoveryRequiresSuccessfulOwnRead() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        repo.listFailure = forbidden
        await value.load()
        hidden(value)
        repo.listFailure = nil
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(repo.listCalls, 2)
    }

    func testReadTransportAndRepositoryCancellationLeaveNoSeed() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        await value.load()
        repo.listFailure = .transport("Private diagnostics")
        await value.load()
        hidden(value)
        XCTAssertFalse(value.errorMessage?.contains("Private diagnostics") == true)
        repo.listHandler = { throw CancellationError() }
        await value.load()
        hidden(value)
        XCTAssertNil(value.errorMessage)
    }

    func testSuspendResumeRequiresNewReadAndClearsDraft() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        await value.resume()
        await value.resume()
        XCTAssertEqual(repo.listCalls, 1)
        value.reference = "old"
        value.suspend()
        hidden(value)
        await value.load()
        XCTAssertEqual(repo.listCalls, 1)
        await value.resume()
        XCTAssertEqual(repo.listCalls, 2)
        XCTAssertEqual(value.reference, "")
    }

    func testContextLossHidesBeforeCallbackAndPermanentInvalidationBlocksResume() async {
        let repo = CollectionLifetimeReceivables()
        var current = true
        let value = model(repo, current: { current })
        await value.load()
        value.note = "old"
        current = false
        hidden(value)
        value.invalidateContext()
        current = true
        await value.resume()
        hidden(value)
        XCTAssertEqual(repo.listCalls, 1)
    }

    func testResumeSingleFlightAndAlreadyCancelledTaskStartNoExtraRead() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        let held = CollectionLifetimeHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let work = Task { await value.resume() }
        await fulfillment(of: [held.entered], timeout: 2)
        await value.resume()
        XCTAssertEqual(repo.listCalls, 1)
        held.resolve(ReceivablesListResponse(receivables: [debt()]))
        await work.value
        let gate = CollectionLifetimeHeld<Bool>()
        let cancelled = Task { _ = try? await gate.value(); await value.load() }
        await fulfillment(of: [gate.entered], timeout: 2)
        cancelled.cancel()
        gate.resolve(true)
        await cancelled.value
        XCTAssertEqual(repo.listCalls, 1)
    }

    func testCashIsReadOnlyAfterOwnAccountWasVerified() async {
        let repo = CollectionLifetimeReceivables(), cash = CollectionLifetimeCash()
        let value = model(repo, cash: cash)
        value.selectedMethod = .cash
        cash.onCurrent = { XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(repo.listCalls, 1) }
        await value.load()
        XCTAssertEqual(cash.calls, 1)
        XCTAssertEqual(value.currentCashSession?.id, "cash_test")
        XCTAssertTrue(value.canCollect)
    }

    func testForeignOrBlankCashSessionCannotAuthorizeCashCollection() async {
        for wrong in [CashSession(id: "other", branchId: "other", status: "open", openedAt: nil, closedAt: nil, openingAmount: nil, countedAmount: nil),
                      CashSession(id: " ", branchId: "branch_test", status: "open", openedAt: nil, closedAt: nil, openingAmount: nil, countedAmount: nil)] {
            let repo = CollectionLifetimeReceivables(), cash = CollectionLifetimeCash()
            let value = model(repo, cash: cash)
            value.selectedMethod = .cash
            cash.handler = { CashCurrentSessionResponse(session: wrong) }
            await value.load()
            XCTAssertTrue(value.hasAuthorizedRead)
            XCTAssertNil(value.currentCashSession)
            await value.collect()
            XCTAssertEqual(repo.collectCalls, 0)
        }
    }

    func testMissingAndClosedCashNeverOpenOrCollectAutomatically() async {
        let closed = CashSession(id: "cash_test", branchId: "branch_test", status: "closed", openedAt: nil, closedAt: nil, openingAmount: nil, countedAmount: nil)
        let cases: [CashSession?] = [nil, closed]
        for session in cases {
            let repo = CollectionLifetimeReceivables(), cash = CollectionLifetimeCash()
            let value = model(repo, cash: cash)
            value.selectedMethod = .cash
            cash.handler = { CashCurrentSessionResponse(session: session) }
            await value.load()
            XCTAssertFalse(value.canCollect)
            await value.collect()
            XCTAssertEqual(repo.collectCalls, 0)
            XCTAssertEqual(cash.calls, 1)
        }
    }

    func testLateCashCompletionCannotPopulateAnotherModeOrClearNewCashLoading() async {
        let repo = CollectionLifetimeReceivables(), cash = CollectionLifetimeCash()
        let value = model(repo, cash: cash)
        await value.load()
        let first = CollectionLifetimeHeld<CashCurrentSessionResponse>(), second = CollectionLifetimeHeld<CashCurrentSessionResponse>()
        value.selectedMethod = .cash
        cash.handler = { try await first.value() }
        let a = Task { await value.refreshForSelectedMethod() }
        await fulfillment(of: [first.entered], timeout: 2)
        value.selectedMethod = .transfer
        XCTAssertNil(value.currentCashSession)
        value.selectedMethod = .cash
        cash.handler = { try await second.value() }
        let b = Task { await value.refreshForSelectedMethod() }
        await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(CashCurrentSessionResponse(session: CollectionLifetimeFixture.cash))
        await a.value
        XCTAssertTrue(value.isLoadingCash)
        XCTAssertNil(value.currentCashSession)
        second.resolve(CashCurrentSessionResponse(session: CollectionLifetimeFixture.cash))
        await b.value
        XCTAssertFalse(value.isLoadingCash)
        XCTAssertEqual(value.currentCashSession?.id, "cash_test")
    }

    func testCashDenialConcealsAccountAndNotifiesParent() async {
        let repo = CollectionLifetimeReceivables(), cash = CollectionLifetimeCash()
        var denials = 0
        let value = model(repo, cash: cash, denial: { _ in denials += 1 })
        value.selectedMethod = .cash
        cash.failure = forbidden
        await value.load()
        hidden(value)
        XCTAssertEqual(denials, 1)
    }

    func testCashTransportDoesNotAuthorizeCashOrBlockVerifiedTransfer() async {
        let repo = CollectionLifetimeReceivables(), cash = CollectionLifetimeCash()
        let value = model(repo, cash: cash)
        value.selectedMethod = .cash
        cash.failure = .transport("Private cash error")
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.canCollect)
        XCTAssertFalse(value.errorMessage?.contains("Private cash") == true)
        value.selectedMethod = .transfer
        XCTAssertTrue(value.canCollect)
        XCTAssertNil(value.currentCashSession)
    }

    func testCancellationDuringInitialCashReadRetiresAccountToo() async {
        let repo = CollectionLifetimeReceivables(), cash = CollectionLifetimeCash()
        let value = model(repo, cash: cash)
        value.selectedMethod = .cash
        let held = CollectionLifetimeHeld<CashCurrentSessionResponse>()
        cash.handler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        work.cancel()
        held.resolve(CashCurrentSessionResponse(session: CollectionLifetimeFixture.cash))
        await work.value
        hidden(value)
    }

    func testCollectionBeforeOwnReadMakesNoRequest() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        value.amount = "3.00"
        await value.collect()
        XCTAssertEqual(repo.collectCalls, 0)
        hidden(value)
    }

    func testCurrentCollectionPreservesPayloadAndReturnsBoundResult() async throws {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        await value.load()
        value.amount = " 3.00 "
        value.reference = " REF "
        value.note = " Note "
        await value.collect()
        XCTAssertEqual(repo.lastCollectOrganization, "org_test")
        XCTAssertEqual(repo.lastRequest?.receivableId, "receivable_test")
        XCTAssertEqual(repo.lastRequest?.saleId, "sale_test")
        XCTAssertEqual(repo.lastRequest?.method, BusinessPaymentMethod.transfer.rawValue)
        XCTAssertNil(repo.lastRequest?.cashSessionId)
        XCTAssertEqual(repo.lastRequest?.amount, "3.00")
        XCTAssertEqual(repo.lastRequest?.reference, "REF")
        XCTAssertEqual(repo.lastRequest?.note, "Note")
        XCTAssertNotNil(repo.lastKey)
        let id = try XCTUnwrap(value.collectionResultId)
        XCTAssertEqual(value.verifiedCollectionResult(id), CollectionLifetimeFixture.collection.receivable)
        XCTAssertEqual(value.amount, "9.00")
    }

    func testCashPaymentUsesOnlyTheValidatedSession() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        value.selectedMethod = .cash
        let response = ReceivableCollectionResponse(receivable: debt(balance: "9.00"), payment: payment(method: .cash))
        repo.collectHandler = { response }
        await value.load()
        value.amount = "3.00"
        await value.collect()
        XCTAssertEqual(repo.lastRequest?.cashSessionId, "cash_test")
        XCTAssertEqual(value.paymentResult?.method, BusinessPaymentMethod.cash.rawValue)
    }

    func testForeignReceiptsCannotPublishAccountOrPaymentResults() async {
        let updates = [debt(id: "other"), debt(sale: "other"), debt(customer: "other"), debt(branch: "other")]
        let payments = [payment(id: ""), payment(sale: "other"), payment(method: .cash), payment(amount: "4.00"), payment(currency: "EUR")]
        let responses = updates.map { ReceivableCollectionResponse(receivable: $0, payment: payment()) }
            + payments.map { ReceivableCollectionResponse(receivable: debt(balance: "9.00"), payment: $0) }
        for response in responses {
            let repo = CollectionLifetimeReceivables(), value = model(repo)
            repo.collectHandler = { response }
            await value.load()
            value.amount = "3.00"
            await value.collect()
            hidden(value)
            XCTAssertNotNil(value.errorMessage)
            XCTAssertFalse(value.hasPendingOperation)
        }
    }

    func testIdempotentReplayRemainsAConfirmedBoundResult() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        let response = ReceivableCollectionResponse(receivable: debt(balance: "9.00"), payment: payment(), idempotencyReplayed: true)
        repo.collectHandler = { response }
        await value.load()
        value.amount = "3.00"
        await value.collect()
        XCTAssertEqual(value.updatedReceivable, response.receivable)
        XCTAssertEqual(value.infoMessage, "Abono recuperado de un intento anterior.")
        XCTAssertEqual(repo.collectCalls, 1)
    }

    func testPendingCommandBlocksSecondCollection() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        await value.load()
        value.amount = "3.00"
        let held = CollectionLifetimeHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let work = Task { await value.collect() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(value.hasPendingOperation)
        XCTAssertFalse(value.canCollect)
        await value.collect()
        XCTAssertEqual(repo.collectCalls, 1)
        held.resolve(CollectionLifetimeFixture.collection)
        await work.value
        XCTAssertFalse(value.hasPendingOperation)
    }

    func testRefreshDuringPendingCollectionRetiresReadWithoutStartingAnotherOne() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        await value.load()
        value.amount = "3.00"
        let held = CollectionLifetimeHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let work = Task { await value.collect() }
        await fulfillment(of: [held.entered], timeout: 2)
        await value.load()
        hidden(value)
        XCTAssertTrue(value.hasPendingOperation)
        await value.resume()
        await value.collect()
        XCTAssertEqual(repo.listCalls, 1)
        XCTAssertEqual(repo.collectCalls, 1)
        held.resolve(CollectionLifetimeFixture.collection)
        await work.value
        hidden(value)
        XCTAssertFalse(value.hasPendingOperation)
        repo.items = [debt(balance: "9.00")]
        await value.resume()
        XCTAssertEqual(value.amount, "9.00")
        XCTAssertEqual(repo.listCalls, 2)
    }

    func testLateCollectionSuccessAfterParentLossIsDiscarded() async {
        let repo = CollectionLifetimeReceivables()
        var current = true
        let value = model(repo, current: { current })
        await value.load()
        value.amount = "3.00"
        let held = CollectionLifetimeHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let work = Task { await value.collect() }
        await fulfillment(of: [held.entered], timeout: 2)
        current = false
        held.resolve(CollectionLifetimeFixture.collection)
        await work.value
        hidden(value)
        XCTAssertFalse(value.isSubmitting)
    }

    func testLateCollectionDenialAfterRetirementCannotNotifyParent() async {
        let repo = CollectionLifetimeReceivables()
        var denials = 0
        let value = model(repo, denial: { _ in denials += 1 })
        await value.load()
        value.amount = "3.00"
        let held = CollectionLifetimeHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let work = Task { await value.collect() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend()
        held.fail(forbidden)
        await work.value
        hidden(value)
        XCTAssertEqual(denials, 0)
    }

    func testCancelledCollectionCannotPublishLateReceipt() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        await value.load()
        value.amount = "3.00"
        let held = CollectionLifetimeHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let work = Task { await value.collect() }
        await fulfillment(of: [held.entered], timeout: 2)
        work.cancel()
        held.resolve(CollectionLifetimeFixture.collection)
        await work.value
        hidden(value)
        XCTAssertFalse(value.hasPendingOperation)
    }

    func testUncertainCollectionFailureRequiresReadAndDoesNotRetryAutomatically() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        await value.load()
        value.amount = "3.00"
        repo.collectFailure = .transport("Private result diagnostics")
        await value.collect()
        hidden(value)
        XCTAssertFalse(value.errorMessage?.contains("Private result") == true)
        XCTAssertEqual(repo.listCalls, 1)
        await value.collect()
        XCTAssertEqual(repo.collectCalls, 1)
    }

    func testBalanceRejectionReReadsOwnAccountWithoutRetryingCollection() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        await value.load()
        value.amount = "3.00"
        repo.items = [debt(balance: "2.00")]
        repo.collectFailure = .server(statusCode: 422, code: nil, message: "Collection amount cannot exceed receivable balance.", requestId: nil)
        await value.collect()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.amount, "2.00")
        XCTAssertNil(value.updatedReceivable)
        XCTAssertEqual(repo.listCalls, 2)
        XCTAssertEqual(repo.collectCalls, 1)
        XCTAssertNotNil(value.errorMessage)
    }

    func testRetiredBalanceRejectionCannotStartFallback() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        await value.load()
        value.amount = "3.00"
        let held = CollectionLifetimeHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let work = Task { await value.collect() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend()
        held.fail(APIError.server(statusCode: 422, code: nil, message: "Collection amount cannot exceed receivable balance.", requestId: nil))
        await work.value
        XCTAssertEqual(repo.listCalls, 1)
        hidden(value)
    }

    func testReceiptIdentifierRejectsStaleCallbacksAfterRefresh() async throws {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        await value.load()
        value.amount = "3.00"
        await value.collect()
        let id = try XCTUnwrap(value.collectionResultId)
        XCTAssertNil(value.verifiedCollectionResult(UUID()))
        await value.load()
        XCTAssertNil(value.verifiedCollectionResult(id))
        XCTAssertNil(value.updatedReceivable)
    }

    func testCustomerReturnRequiresAnotherReadAndClearsDraft() async {
        let repo = CollectionLifetimeReceivables(), value = model(repo)
        await value.load()
        let generation = value.accessGeneration
        XCTAssertTrue(value.canPresentResult(from: generation))
        value.reference = "old"
        await value.returnFromCustomer(generation: generation)
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(repo.listCalls, 2)
        XCTAssertEqual(value.reference, "")
        XCTAssertFalse(value.canPresentResult(from: generation))
        await value.returnFromCustomer(generation: generation)
        XCTAssertEqual(repo.listCalls, 2)
    }

    func testCustomerDenialRequiresCurrentGeneration() async {
        let repo = CollectionLifetimeReceivables()
        var denials = 0
        let value = model(repo, denial: { _ in denials += 1 })
        await value.load()
        let old = value.accessGeneration
        await value.load()
        XCTAssertFalse(value.receiveChildDenial(forbidden, generation: old))
        XCTAssertTrue(value.receiveChildDenial(forbidden, generation: value.accessGeneration))
        hidden(value)
        XCTAssertEqual(denials, 1)
    }

    func testListParentBindingSurvivesNativeCopyAndAcceptsOnlyCurrentReceipt() async throws {
        let repo = CollectionLifetimeReceivables(), cash = CollectionLifetimeCash()
        let list = ReceivablesListViewModel(organizationId: "org_test", branchId: "branch_test",
            effectivePermissions: ["receivables.view", "receivables.collect"], receivablesRepository: repo).makeNativeReceivablesModel()
        await list.refresh()
        XCTAssertTrue(list.select(repo.items[0]))
        let generation = list.accessGeneration
        let value = list.makeCollectionViewModel(for: repo.items[0], cashRepository: cash).makeNativeCollectionModel()
        value.selectedMethod = .transfer
        await value.load()
        value.amount = "3.00"
        await value.collect()
        let id = try XCTUnwrap(value.collectionResultId)
        let result = try XCTUnwrap(value.verifiedCollectionResult(id))
        XCTAssertTrue(list.applyCollectionUpdate(result, generation: generation))
        XCTAssertEqual(list.receivables.first?.effectiveBalance.amount, "9.00")
        await list.refresh()
        hidden(value)
        XCTAssertNil(value.verifiedCollectionResult(id))
        await value.collect()
        XCTAssertEqual(repo.collectCalls, 1)
    }
    private func collectionJournal() throws -> (SaleCommandOutcomeStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return (SaleCommandOutcomeStore(directory: directory, namespace: "collection-tests"), directory)
    }

    private func collectionJournalRecord(_ directory: URL) throws -> [String: Any] {
        let url = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: nil).first { $0.pathExtension == "json" })
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func replaceCollectionOwner(_ directory: URL, owner: UUID) throws {
        let url = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: nil).first { $0.pathExtension == "json" })
        var record = try collectionJournalRecord(directory)
        record["owner"] = owner.uuidString
        try JSONSerialization.data(withJSONObject: record).write(to: url, options: .atomic)
    }

    private func journalCycle(_ store: SaleCommandOutcomeStore) throws {
        let owner = UUID()
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: owner,
            command: .edit, idempotencyKey: .generate(prefix: "collection-test-edit"))
        try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner)
    }

    private func journalCollectionReady(_ repo: CollectionLifetimeReceivables,
        store: SaleCommandOutcomeStore) async -> ReceivableCollectionViewModel {
        repo.commandOutcomeStore = store
        let value = model(repo)
        await value.load()
        value.amount = "3.00"
        XCTAssertTrue(value.canCollect)
        return value
    }

    func testCollectionJournalBlocksExistingPendingSaleBeforeAbono() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: UUID(),
            command: .cancel, idempotencyKey: .generate(prefix: "cancel"))
        repo.commandOutcomeStore = store
        let value = model(repo)
        await value.load(); await value.collect()
        hidden(value); XCTAssertEqual(repo.collectCalls, 0)
        XCTAssertNotNil(value.collectionOutcomeReadMessage)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCollectionJournalCorruptReadNeverAuthorizesCollection() async throws {
        let (store, directory) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        try journalCycle(store)
        let url = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try Data("invalid".utf8).write(to: url)
        repo.commandOutcomeStore = store
        let value = model(repo)
        await value.load(); await value.collect()
        hidden(value); XCTAssertEqual(repo.collectCalls, 0); XCTAssertNotNil(value.collectionOutcomeReadMessage)
    }

    func testCollectionJournalChangeDuringAccountReadDiscardsResponse() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        repo.commandOutcomeStore = store
        repo.listHandler = {
            try self.journalCycle(store)
            return ReceivablesListResponse(receivables: [self.debt()], total: 1, hasMore: false)
        }
        let value = model(repo)
        await value.load(); hidden(value); await value.collect()
        XCTAssertEqual(repo.collectCalls, 0)
    }

    func testCollectionJournalChangedCompletedStampRequiresOwnRead() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        try journalCycle(store)
        hidden(value); XCTAssertNil(value.prepareCollection()); XCTAssertNotNil(value.collectionOutcomeReadMessage)
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        value.amount = "3.00"; await value.collect(); XCTAssertEqual(repo.collectCalls, 1)
    }

    func testCollectionJournalChangeDuringCashReadRejectsCash() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables(), cash = CollectionLifetimeCash()
        repo.commandOutcomeStore = store
        cash.onCurrent = { try? self.journalCycle(store) }
        let value = model(repo, cash: cash); value.selectedMethod = .cash
        await value.load(); hidden(value); await value.collect()
        XCTAssertEqual(repo.collectCalls, 0); XCTAssertEqual(cash.calls, 1)
    }

    func testCollectionJournalStoreReplacementInvalidatesPreparedSubmission() async throws {
        let (store, directory) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        let submission = try XCTUnwrap(value.prepareCollection())
        repo.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "collection-tests")
        XCTAssertFalse(value.canSubmitCollection(submission)); await value.collect(submission)
        XCTAssertEqual(repo.collectCalls, 0); hidden(value)
    }

    func testCollectionJournalPersistsExactKeyBeforeRepositoryInvocation() async throws {
        let (store, directory) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        let submission = try XCTUnwrap(value.prepareCollection())
        repo.collectHandler = {
            let record = try self.collectionJournalRecord(directory)
            XCTAssertEqual(record["command"] as? String, "receivableCollection")
            XCTAssertEqual(record["idempotencyKey"] as? String, repo.lastKey?.rawValue)
            XCTAssertEqual(record["owner"] as? String, submission.id.uuidString)
            XCTAssertNil(record["completed"])
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            return CollectionLifetimeFixture.collection
        }
        await value.collect(submission)
        XCTAssertEqual(repo.collectCalls, 1); XCTAssertNotNil(value.collectionResultId)
    }

    func testCollectionJournalSuccessPersistsCompletionBeforePublishingResult() async throws {
        let (store, directory) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        let before = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        await value.collect()
        let resultId = try XCTUnwrap(value.collectionResultId)
        XCTAssertNotNil(value.verifiedCollectionResult(resultId))
        let current = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        XCTAssertFalse(current.isPending); XCTAssertNotEqual(before, current)
        XCTAssertEqual(try collectionJournalRecord(directory)["completed"] as? Bool, true)
        XCTAssertEqual(try collectionJournalRecord(directory)["format"] as? Int, 2)
        XCTAssertEqual(value.amount, "9.00")
    }

    func testCollectionJournalTimeoutStaysBlockedAfterReadAndReconstruction() async throws {
        let (store, directory) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        repo.collectFailure = .transport("timeout")
        await value.collect(); hidden(value)
        await value.load(); await value.collect(); hidden(value)
        let restored = SaleCommandOutcomeStore(directory: directory, namespace: "collection-tests")
        repo.commandOutcomeStore = restored
        let next = model(repo); await next.load(); await next.collect(); hidden(next)
        XCTAssertEqual(repo.collectCalls, 1)
        XCTAssertTrue(restored.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCollectionJournalBalanceMessageDoesNotReleaseOrRetry() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        repo.collectFailure = .server(statusCode: 409, code: nil, message: "El monto supera el saldo pendiente", requestId: nil)
        await value.collect(); hidden(value)
        XCTAssertEqual(repo.listCalls, 1); XCTAssertEqual(repo.collectCalls, 1)
        await value.load(); await value.collect(); hidden(value)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(repo.collectCalls, 1)
    }

    func testCollectionJournalForeignResponseRetainsPendingOutcome() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        repo.collectHandler = { ReceivableCollectionResponse(receivable: self.debt(sale: "other"), payment: self.payment()) }
        await value.collect(); hidden(value)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCollectionJournalWrongPaymentAmountRetainsPendingOutcome() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        repo.collectHandler = { ReceivableCollectionResponse(receivable: self.debt(balance: "9.00"), payment: self.payment(amount: "8.00")) }
        await value.collect(); hidden(value)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCollectionJournalOptionalPaymentPreservesObservedDTOContract() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        repo.collectHandler = { ReceivableCollectionResponse(receivable: self.debt(balance: "9.00")) }
        await value.collect()
        XCTAssertNotNil(value.collectionResultId); XCTAssertNil(value.paymentResult)
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCollectionJournalOwnerReplacementCannotCompleteForeignClaim() async throws {
        let (store, directory) = try collectionJournal(), repo = CollectionLifetimeReceivables(), owner = UUID()
        let value = await journalCollectionReady(repo, store: store)
        repo.collectHandler = {
            try self.replaceCollectionOwner(directory, owner: owner)
            return CollectionLifetimeFixture.collection
        }
        await value.collect(); hidden(value)
        XCTAssertEqual(try store.snapshot(organizationId: "org_test", saleId: "sale_test"),
            SaleCommandOutcomeStore.Snapshot(owner: owner, isPending: true))
    }

    func testCollectionJournalCorruptionBeforeCompletionConcealsSuccess() async throws {
        let (store, directory) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        repo.collectHandler = {
            let url = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
            try Data("invalid".utf8).write(to: url)
            return CollectionLifetimeFixture.collection
        }
        await value.collect(); hidden(value)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCollectionJournalUnavailableDirectoryPreventsDispatch() async throws {
        let (store, directory) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        try Data("not a directory".utf8).write(to: directory)
        await value.collect(); hidden(value); XCTAssertEqual(repo.collectCalls, 0)
    }

    func testCollectionJournalSuspendKeepsPhysicalSlotAndDurablePending() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        let held = CollectionLifetimeHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let task = Task { await value.collect() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend(); await value.resume(); await value.collect()
        hidden(value); XCTAssertTrue(value.hasPendingOperation); XCTAssertEqual(repo.collectCalls, 1)
        held.resolve(CollectionLifetimeFixture.collection); await task.value
        XCTAssertFalse(value.hasPendingOperation); hidden(value)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCollectionJournalCancelledTaskCannotCompleteLateSuccess() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        let held = CollectionLifetimeHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let task = Task { await value.collect() }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(CollectionLifetimeFixture.collection); await task.value
        hidden(value); XCTAssertFalse(value.hasPendingOperation)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCollectionJournalParentLossCannotPublishOrComplete() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        repo.commandOutcomeStore = store
        var current = true
        let value = model(repo, current: { current }); await value.load(); value.amount = "3.00"
        repo.collectHandler = { current = false; return CollectionLifetimeFixture.collection }
        await value.collect(); hidden(value)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCollectionJournalDenialConcealsResultAndPreservesPending() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        repo.commandOutcomeStore = store
        var denials = 0
        let value = model(repo, denial: { _ in denials += 1 }); await value.load(); value.amount = "3.00"
        repo.collectFailure = forbidden
        await value.collect(); hidden(value)
        XCTAssertEqual(denials, 1); XCTAssertTrue(value.isAccessDenied)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCollectionJournalCompetingModelsCannotDispatchSameSale() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables(), otherRepo = CollectionLifetimeReceivables()
        let first = await journalCollectionReady(repo, store: store)
        let second = await journalCollectionReady(otherRepo, store: store)
        let secondSubmission = try XCTUnwrap(second.prepareCollection())
        let held = CollectionLifetimeHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let task = Task { await first.collect() }
        await fulfillment(of: [held.entered], timeout: 2)
        await second.collect(secondSubmission); XCTAssertEqual(otherRepo.collectCalls, 0); hidden(second)
        held.resolve(CollectionLifetimeFixture.collection); await task.value
        await second.collect(); XCTAssertEqual(otherRepo.collectCalls, 0); hidden(second)
        await second.load(); XCTAssertTrue(second.hasAuthorizedRead)
    }

    func testCollectionJournalBlocksParticipatingSaleCommandsDuringAbono() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        repo.collectHandler = {
            for command in [SaleCommandOutcomeStore.Command.confirm, .cancel, .edit, .receivableCollection] {
                XCTAssertThrowsError(try store.begin(organizationId: "org_test", saleId: "sale_test", owner: UUID(),
                    command: command, idempotencyKey: .generate(prefix: "competing")))
            }
            XCTAssertThrowsError(try store.beginSequence(organizationId: "org_test", saleId: "sale_test", owner: UUID(),
                steps: [.init(kind: .payment, key: .generate(prefix: "competing-payment"))],
                expectedSnapshot: .init(owner: nil, isPending: false)))
            return CollectionLifetimeFixture.collection
        }
        await value.collect(); XCTAssertNotNil(value.collectionResultId)
    }

    func testCollectionJournalSubmissionRejectsChangedDraftBeforeDispatch() async throws {
        for field in 0..<4 {
            let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
            let value = await journalCollectionReady(repo, store: store)
            let submission = try XCTUnwrap(value.prepareCollection())
            switch field {
            case 0: value.amount = "2.00"
            case 1: value.reference = "changed"
            case 2: value.note = "changed"
            default: value.selectedMethod = .card
            }
            XCTAssertFalse(value.canSubmitCollection(submission)); await value.collect(submission)
            XCTAssertEqual(repo.collectCalls, 0)
            XCTAssertEqual(try store.snapshot(organizationId: "org_test", saleId: "sale_test"), .init(owner: nil, isPending: false))
        }
    }

    func testCollectionJournalSubmissionConsumedOnlyOnce() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        let submission = try XCTUnwrap(value.prepareCollection())
        await value.collect(submission); await value.collect(submission)
        XCTAssertEqual(repo.collectCalls, 1); XCTAssertFalse(value.canSubmitCollection(submission))
    }

    func testCollectionJournalOldSubmissionCannotConsumeReplacement() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        let old = try XCTUnwrap(value.prepareCollection()), replacement = try XCTUnwrap(value.prepareCollection())
        await value.collect(old)
        XCTAssertTrue(value.canSubmitCollection(replacement)); await value.collect(replacement)
        XCTAssertEqual(repo.collectCalls, 1)
    }

    func testCollectionJournalFreshReadInvalidatesQueuedSubmission() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        let submission = try XCTUnwrap(value.prepareCollection())
        await value.load(); value.amount = "3.00"; await value.collect(submission)
        XCTAssertEqual(repo.collectCalls, 0); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testCollectionJournalFrozenRequestDoesNotReadDraftDuringAwait() async throws {
        let (store, directory) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        value.reference = " REF "; value.note = " Note "
        let submission = try XCTUnwrap(value.prepareCollection())
        repo.collectHandler = {
            value.amount = "8.00"; value.reference = "other"; value.note = "other"
            XCTAssertEqual(repo.lastRequest?.amount, "3.00")
            XCTAssertEqual(repo.lastRequest?.reference, "REF"); XCTAssertEqual(repo.lastRequest?.note, "Note")
            XCTAssertEqual(try self.collectionJournalRecord(directory)["idempotencyKey"] as? String, repo.lastKey?.rawValue)
            return CollectionLifetimeFixture.collection
        }
        await value.collect(submission); XCTAssertNotNil(value.collectionResultId)
        XCTAssertEqual(value.currentBalance?.amount, "9.00")
    }

    func testCollectionJournalReadAndRetirementNeverRewritePendingRecord() async throws {
        let (store, directory) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        repo.collectFailure = .transport("timeout")
        await value.collect()
        let before = try collectionJournalRecord(directory) as NSDictionary
        value.suspend(); await value.resume(); await value.load()
        let after = try collectionJournalRecord(directory) as NSDictionary
        XCTAssertEqual(before, after); hidden(value)
    }

    func testCollectionJournalCompletedStoreReconstructionPermitsFreshRead() async throws {
        let (store, directory) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        await value.collect()
        let restored = SaleCommandOutcomeStore(directory: directory, namespace: "collection-tests")
        repo.commandOutcomeStore = restored
        let next = model(repo); await next.load()
        XCTAssertTrue(next.hasAuthorizedRead); XCTAssertNil(next.paymentResult); XCTAssertNil(next.collectionResultId)
        XCTAssertFalse(restored.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCollectionJournalChangedStampRejectsOldReceiptCallback() async throws {
        let (store, _) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        await value.collect()
        let result = try XCTUnwrap(value.collectionResultId)
        try journalCycle(store)
        XCTAssertNil(value.verifiedCollectionResult(result)); hidden(value)
    }

    func testCollectionJournalPersistsNoAmountNotesOrCustomerPayload() async throws {
        let (store, directory) = try collectionJournal(), repo = CollectionLifetimeReceivables()
        let value = await journalCollectionReady(repo, store: store)
        value.note = "private note marker"; value.reference = "private reference marker"
        await value.collect()
        let record = try collectionJournalRecord(directory)
        XCTAssertEqual(Set(record.keys), Set(["format", "scope", "owner", "command", "idempotencyKey", "completed"]))
        let text = String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self)
        XCTAssertFalse(text.contains("private note marker")); XCTAssertFalse(text.contains("private reference marker"))
        XCTAssertFalse(text.contains("customer_test")); XCTAssertFalse(text.contains("receivable_test"))
    }

    func testCollectionAPIRepositoryRetainsInjectedSharedStore() throws {
        let (store, _) = try collectionJournal()
        let repository = ReceivablesAPIRepository(apiClient: CollectionJournalUnusedAPI(), commandOutcomeStore: store)
        XCTAssertTrue(repository.commandOutcomeStore === store)
        let sales = SalesAPIRepository(apiClient: CollectionJournalUnusedAPI(), commandOutcomeStore: store)
        XCTAssertTrue(sales.commandOutcomeStore === repository.commandOutcomeStore)
    }

}
private enum CollectionLifetimeFixture {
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
private final class CollectionLifetimeHeld<Value> {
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
private final class CollectionLifetimeReceivables: ReceivablesRepository {
    var commandOutcomeStore: SaleCommandOutcomeStore?
    var items: [ReceivableRecord] = [CollectionLifetimeFixture.record()]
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
        return CollectionLifetimeFixture.collection
    }

}

@MainActor
private final class CollectionLifetimeCash: CashRepository {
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
        return CashCurrentSessionResponse(session: CollectionLifetimeFixture.cash)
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


private struct CollectionJournalUnusedAPI: APIClient {
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        throw APIError.transport("Unexpected network call in journal injection test")
    }
}

@MainActor
final class BusinessCollectionCashReadBoundaryTests: XCTestCase {
    private var directories: [URL] = []
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    override func tearDown() async throws {
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
        directories = []
        try await super.tearDown()
    }
    private func setup() throws -> (CollectionLifetimeReceivables, CashReadBoundaryRepository, SaleCommandOutcomeStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.append(directory)
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "cash-read-test")
        let repo = CollectionLifetimeReceivables()
        repo.commandOutcomeStore = store
        repo.collectHandler = { self.response() }
        return (repo, CashReadBoundaryRepository(base: CollectionLifetimeCash(), store: store), store, directory)
    }
    private func model(_ repo: CollectionLifetimeReceivables, _ cash: CashReadBoundaryRepository,
                       context: @escaping () -> Bool = { true }, denied: @escaping (APIError) -> Void = { _ in }) -> ReceivableCollectionViewModel {
        ReceivableCollectionViewModel(organizationId: "org_test", branchId: "branch_test",
            receivable: CollectionLifetimeFixture.record(), effectivePermissions: ["receivables.view", "receivables.collect"],
            cashRepository: cash, receivablesRepository: repo, isContextCurrent: context,
            onAccessDenied: denied).makeNativeCollectionModel()
    }
    private func response(method: BusinessPaymentMethod = .cash) -> ReceivableCollectionResponse {
        ReceivableCollectionResponse(receivable: CollectionLifetimeFixture.record(balance: "9.00", status: "partially_collected"),
            payment: PaymentRecord(id: "payment_test", saleId: "sale_test", status: "registered", method: method.rawValue,
                amount: MoneyAmount(amount: "3.00")), idempotencyReplayed: false)
    }
    private func blocked(_ value: ReceivableCollectionViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(value.currentCashSession, file: file, line: line)
        XCTAssertFalse(value.canCollect, file: file, line: line)
        XCTAssertNil(value.prepareCollection(), file: file, line: line)
        XCTAssertNil(value.collectionResultId, file: file, line: line)
    }

    func testPendingCashSurvivesReconstructionAndRepeatedReads() async throws {
        let (repo, cash, store, directory) = try setup()
        try cashBoundaryCycle(store, completed: false)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        let bytes = try Data(contentsOf: file)
        for _ in 0..<2 {
            cash.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "cash-read-test")
            let value = model(repo, cash)
            await value.resume(); await value.refreshForSelectedMethod(); await value.collect()
            blocked(value); XCTAssertNotNil(value.cashOutcomeReadMessage)
        }
        XCTAssertEqual(cash.readCalls, 0); XCTAssertEqual(repo.collectCalls, 0)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testCompletedCashCycleInvalidatesFrozenConfirmationEvenWithIdenticalSession() async throws {
        let (repo, cash, store, _) = try setup(); let value = model(repo, cash)
        await value.resume(); value.amount = "3.00"
        let old = try XCTUnwrap(value.prepareCollection())
        try cashBoundaryCycle(store)
        XCTAssertFalse(value.canSubmitCollection(old)); await value.collect(old)
        XCTAssertEqual(repo.collectCalls, 0)
        await value.refreshForSelectedMethod()
        XCTAssertEqual(value.currentCashSession, CollectionLifetimeFixture.cash)
        XCTAssertFalse(value.canSubmitCollection(old))
        let fresh = try XCTUnwrap(value.prepareCollection()); await value.collect(fresh)
        XCTAssertEqual(repo.collectCalls, 1); XCTAssertNotNil(value.collectionResultId)
    }

    func testCashSuccessHeldAcrossCompletedCycleCannotPublish() async throws {
        let (repo, cash, store, _) = try setup(); let value = model(repo, cash)
        let held = CollectionLifetimeHeld<CashCurrentSessionResponse>(); cash.readHandler = { try await held.value() }
        let task = Task { await value.resume() }; await fulfillment(of: [held.entered], timeout: 2)
        try cashBoundaryCycle(store); held.resolve(.init(session: CollectionLifetimeFixture.cash)); await task.value
        blocked(value); XCTAssertFalse(value.isLoadingCash); XCTAssertFalse(value.isAccessDenied)
        cash.readHandler = nil; await value.refreshForSelectedMethod(); XCTAssertTrue(value.canCollect)
    }

    func testCashErrorsHeldAcrossCycleCannotRevokeAccountAccess() async throws {
        for status in [401, 403, 500] {
            let (repo, cash, store, _) = try setup(); var denials = 0
            let value = model(repo, cash, denied: { _ in denials += 1 })
            let held = CollectionLifetimeHeld<CashCurrentSessionResponse>(); cash.readHandler = { try await held.value() }
            let task = Task { await value.resume() }; await fulfillment(of: [held.entered], timeout: 2)
            try cashBoundaryCycle(store)
            held.fail(APIError.server(statusCode: status, code: nil, message: "Old response", requestId: nil)); await task.value
            blocked(value); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertFalse(value.isAccessDenied); XCTAssertEqual(denials, 0)
        }
    }

    func testCurrentCashDenialStillRevokesAndNotifies() async throws {
        let (repo, cash, _, _) = try setup(); var denials = 0
        cash.readHandler = { throw self.forbidden }
        let value = model(repo, cash, denied: { _ in denials += 1 }); await value.resume()
        blocked(value); XCTAssertTrue(value.isAccessDenied); XCTAssertEqual(denials, 1)
    }

    func testStoreReplacementDuringCashReadRejectsSuccessAndDenial() async throws {
        for error in [false, true] {
            let (repo, cash, _, directory) = try setup(); let value = model(repo, cash)
            let held = CollectionLifetimeHeld<CashCurrentSessionResponse>(); cash.readHandler = { try await held.value() }
            let task = Task { await value.resume() }; await fulfillment(of: [held.entered], timeout: 2)
            cash.commandOutcomeStore = error ? nil : SaleCommandOutcomeStore(directory: directory, namespace: "cash-read-test")
            if error { held.fail(forbidden) } else { held.resolve(.init(session: CollectionLifetimeFixture.cash)) }
            await task.value; blocked(value); XCTAssertFalse(value.isAccessDenied)
        }
    }

    func testNilStoreUpgradeCannotReusePreviouslyAcceptedCash() async throws {
        let (repo, cash, store, _) = try setup(); cash.commandOutcomeStore = nil
        let value = model(repo, cash); await value.resume(); value.amount = "3.00"
        let submission = try XCTUnwrap(value.prepareCollection())
        cash.commandOutcomeStore = store
        await value.collect(submission); await value.refreshForSelectedMethod()
        blocked(value); XCTAssertEqual(repo.collectCalls, 0)
        let fresh = model(repo, cash); await fresh.resume(); XCTAssertTrue(fresh.canCollect)
    }

    func testCorruptOrUnavailableCashRecordCannotAuthorizeCollection() async throws {
        for corrupt in [false, true] {
            let (repo, cash, store, directory) = try setup()
            if corrupt {
                try cashBoundaryCycle(store)
                let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
                try Data("invalid record".utf8).write(to: file)
            } else { cash.commandOutcomeStore = SaleCommandOutcomeStore(directory: nil, namespace: "cash-read-test") }
            let value = model(repo, cash); await value.resume(); await value.collect()
            blocked(value); XCTAssertNotNil(value.cashOutcomeReadMessage); XCTAssertEqual(repo.collectCalls, 0)
        }
    }

    func testOtherOrganizationBranchAndNamespaceDoNotInvalidateCashRead() async throws {
        let (repo, cash, store, directory) = try setup(); let value = model(repo, cash)
        await value.resume(); value.amount = "3.00"; let submission = try XCTUnwrap(value.prepareCollection())
        try cashBoundaryCycle(store, completed: false, organization: "other_org")
        try cashBoundaryCycle(store, completed: false, branch: "other_branch")
        try cashBoundaryCycle(SaleCommandOutcomeStore(directory: directory, namespace: "other_namespace"), completed: false)
        XCTAssertTrue(value.canSubmitCollection(submission)); await value.collect(submission)
        XCTAssertNotNil(value.collectionResultId)
    }

    func testCashChangeDuringCollectionSuccessKeepsSalePendingAndHidesReceipt() async throws {
        let (repo, cash, store, _) = try setup(); let value = model(repo, cash)
        await value.resume(); value.amount = "3.00"
        let held = CollectionLifetimeHeld<ReceivableCollectionResponse>(); repo.collectHandler = { try await held.value() }
        let task = Task { await value.collect() }; await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        try cashBoundaryCycle(store); held.resolve(response()); await task.value
        blocked(value); XCTAssertNil(value.paymentResult); XCTAssertNil(value.updatedReceivable)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertFalse(value.hasPendingOperation); XCTAssertEqual(repo.collectCalls, 1)
    }

    func testCashChangeDuringCollectionDenialCannotDenyNewContext() async throws {
        let (repo, cash, store, _) = try setup(); var denials = 0
        let value = model(repo, cash, denied: { _ in denials += 1 }); await value.resume(); value.amount = "3.00"
        let held = CollectionLifetimeHeld<ReceivableCollectionResponse>(); repo.collectHandler = { try await held.value() }
        let task = Task { await value.collect() }; await fulfillment(of: [held.entered], timeout: 2)
        try cashBoundaryCycle(store); held.fail(forbidden); await task.value
        XCTAssertFalse(value.isAccessDenied); XCTAssertEqual(denials, 0); blocked(value)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testPriorCashReceiptCannotBeRebasedByReadOrMethodChange() async throws {
        let (repo, cash, store, _) = try setup(); let value = model(repo, cash)
        await value.resume(); value.amount = "3.00"; await value.collect()
        let receipt = try XCTUnwrap(value.collectionResultId); XCTAssertNotNil(value.verifiedCollectionResult(receipt))
        try cashBoundaryCycle(store); await value.refreshForSelectedMethod()
        value.selectedMethod = .transfer
        XCTAssertNil(value.verifiedCollectionResult(receipt)); XCTAssertNil(value.collectionResultId)
        XCTAssertNil(value.paymentResult); XCTAssertNil(value.currentBalance); XCTAssertNil(value.infoMessage)
        await value.resume(); XCTAssertNotNil(value.currentBalance); XCTAssertNil(value.collectionResultId)
    }

    func testNonCashCollectionRemainsIndependentOfPendingCash() async throws {
        for method in [BusinessPaymentMethod.transfer, .card] {
            let (repo, cash, store, _) = try setup(); try cashBoundaryCycle(store, completed: false)
            let value = model(repo, cash); value.selectedMethod = method
            repo.collectHandler = { self.response(method: method) }
            await value.resume(); value.amount = "3.00"; await value.collect()
            XCTAssertEqual(repo.collectCalls, 1); XCTAssertEqual(cash.readCalls, 0)
            XCTAssertNotNil(value.collectionResultId); XCTAssertNil(repo.lastRequest?.cashSessionId)
            XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        }
    }

    func testCashReadRetirementPreservesPendingMarkerAndDiscardsLateData() async throws {
        for action in [0, 1, 2, 3] {
            let (repo, cash, store, _) = try setup(); var context = true
            let value = model(repo, cash, context: { context })
            let held = CollectionLifetimeHeld<CashCurrentSessionResponse>(); cash.readHandler = { try await held.value() }
            let task = Task { await value.resume() }; await fulfillment(of: [held.entered], timeout: 2)
            try cashBoundaryCycle(store, completed: false)
            switch action { case 0: task.cancel(); case 1: value.suspend(); case 2: context = false; default: value.selectedMethod = .card }
            held.resolve(.init(session: CollectionLifetimeFixture.cash)); await task.value
            XCTAssertNil(value.currentCashSession); XCTAssertNil(value.collectionResultId)
            XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        }
    }

    func testOwnCollectionCompletesSaleWithoutCreatingOrCompletingCashRecord() async throws {
        let (repo, cash, store, _) = try setup(); try cashBoundaryCycle(store)
        let snapshot = try store.cashSnapshot(organizationId: "org_test", branchId: "branch_test")
        let value = model(repo, cash); await value.resume(); value.amount = "3.00"; await value.collect()
        XCTAssertEqual(repo.lastRequest?.cashSessionId, "cash_test"); XCTAssertNotNil(value.collectionResultId)
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(try store.cashSnapshot(organizationId: "org_test", branchId: "branch_test"), snapshot)
        XCTAssertEqual(cash.mutationCalls, 0)
    }

    func testNilCashStorePreservesNativeCompatibility() async throws {
        let (repo, cash, _, _) = try setup(); cash.commandOutcomeStore = nil; repo.commandOutcomeStore = nil
        let value = model(repo, cash); await value.resume(); value.amount = "3.00"; await value.collect()
        XCTAssertEqual(repo.collectCalls, 1); XCTAssertNotNil(value.collectionResultId); XCTAssertNil(value.cashOutcomeReadMessage)
    }
}

@MainActor
@discardableResult
func cashBoundaryCycle(_ store: SaleCommandOutcomeStore, completed: Bool = true,
                       organization: String = "org_test", branch: String = "branch_test") throws -> UUID {
    let owner = UUID(), identity = BusinessMutationIdentity.generate(prefix: "cash-read-cycle")
    try store.beginCash(organizationId: organization, branchId: branch, owner: owner, command: .close,
        cashSessionId: "cash_test", idempotencyKey: identity.idempotencyKey, requestId: identity.requestId,
        expectedSnapshot: store.cashSnapshot(organizationId: organization, branchId: branch))
    if completed { _ = try store.completeCash(organizationId: organization, branchId: branch, owner: owner) }
    return owner
}

@MainActor
final class CashReadBoundaryRepository: CashRepository {
    let base: CashRepository
    var commandOutcomeStore: SaleCommandOutcomeStore?
    var readHandler: (() async throws -> CashCurrentSessionResponse)?
    var readCalls = 0
    var mutationCalls = 0
    init(base: CashRepository, store: SaleCommandOutcomeStore?) { self.base = base; self.commandOutcomeStore = store }
    func current(organizationId: String, branchId: String) async throws -> CashCurrentSessionResponse {
        readCalls += 1
        if let readHandler { return try await readHandler() }
        return try await base.current(organizationId: organizationId, branchId: branchId)
    }
    func open(organizationId: String, idempotencyKey: IdempotencyKey, request: OpenCashSessionRequest) async throws -> CashSessionResponse {
        mutationCalls += 1
        return try await base.open(organizationId: organizationId, idempotencyKey: idempotencyKey, request: request)
    }
    func registerMovement(organizationId: String, cashSessionId: String, idempotencyKey: IdempotencyKey, request: RegisterCashMovementRequest) async throws -> CashMovementResponse {
        mutationCalls += 1
        return try await base.registerMovement(organizationId: organizationId, cashSessionId: cashSessionId, idempotencyKey: idempotencyKey, request: request)
    }
    func close(organizationId: String, cashSessionId: String, idempotencyKey: IdempotencyKey, request: CloseCashSessionRequest) async throws -> CashSessionResponse {
        mutationCalls += 1
        return try await base.close(organizationId: organizationId, cashSessionId: cashSessionId, idempotencyKey: idempotencyKey, request: request)
    }
}
