import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessCollectionAccessDenialTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let unauthorized = APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)
    private let offline = APIError.transport("Offline")
    private let balanceExceeded = APIError.server(statusCode: 422, code: nil, message: "Collection amount cannot exceed receivable balance.", requestId: nil)

    private func model(_ repo: CollectionAccessReceivables, _ cash: CollectionAccessCash, onDenied: @escaping (APIError) -> Void = { _ in }) -> ReceivableCollectionViewModel {
        let value = ReceivableCollectionViewModel(organizationId: "org_test", branchId: "branch_test", receivable: CollectionAccessFixture.record(), effectivePermissions: ["receivables.collect"], cashRepository: cash, receivablesRepository: repo, onAccessDenied: onDenied)
        value.selectedMethod = .transfer
        return value
    }

    private func list(_ repo: CollectionAccessReceivables) -> ReceivablesListViewModel {
        ReceivablesListViewModel(organizationId: "org_test", branchId: "branch_test", effectivePermissions: ["receivables.view", "receivables.collect"], receivablesRepository: repo)
    }

    private func customer(_ repo: CollectionAccessReceivables) -> CustomerDetail360ViewModel {
        CustomerDetail360ViewModel(organizationId: "org_test", branchId: "branch_test", revisions: BusinessRevisions(catalogRevision: "cat_test", taxConfigurationRevision: "tax_test"), customer: BusinessCustomer(id: "customer_test", displayName: "Cliente de prueba", identificationType: .cedula, identificationNumber: "1712345678"), effectivePermissions: ["receivables.view", "receivables.collect"], salesHistoryRepository: CollectionAccessHistory(), receivablesRepository: repo, documentsRepository: CollectionAccessDocuments())
    }

    private func assertConcealed(_ model: ReceivableCollectionViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(model.isAccessDenied, file: file, line: line)
        XCTAssertNil(model.receivable, file: file, line: line)
        XCTAssertNil(model.currentReceivable, file: file, line: line)
        XCTAssertNil(model.currentBalance, file: file, line: line)
        XCTAssertNil(model.updatedReceivable, file: file, line: line)
        XCTAssertNil(model.paymentResult, file: file, line: line)
        XCTAssertNil(model.currentCashSession, file: file, line: line)
        XCTAssertEqual(model.amount, "", file: file, line: line)
        XCTAssertEqual(model.reference, "", file: file, line: line)
        XCTAssertEqual(model.note, "", file: file, line: line)
        XCTAssertNil(model.infoMessage, file: file, line: line)
        XCTAssertFalse(model.canCollect, file: file, line: line)
        XCTAssertFalse(model.isSettled, file: file, line: line)
        XCTAssertEqual(model.primaryActionTitle, "Acceso restringido", file: file, line: line)
    }

    func testCashDenialsConcealAccountAndPreviousPayment() async {
        for failure in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
            let value = model(repo, cash)
            await value.load()
            await value.collect()
            XCTAssertNotNil(value.paymentResult)
            value.reference = "Previous reference"
            value.note = "Previous note"
            cash.failure = failure
            await value.load()
            assertConcealed(value)
            XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
            XCTAssertFalse(value.isLoadingCash)
        }
    }

    func testCashTransportFailureKeepsAccountAndPayment() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        await value.load()
        await value.collect()
        cash.failure = offline
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNotNil(value.currentReceivable)
        XCTAssertNotNil(value.paymentResult)
        XCTAssertNotNil(value.currentCashSession)
        XCTAssertNotNil(value.errorMessage)
    }

    func testCollectionDenialsClearAllCachedStateAndInputs() async {
        for failure in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
            let value = model(repo, cash)
            await value.load()
            await value.collect()
            value.reference = "Private reference"
            value.note = "Private note"
            repo.collectFailure = failure
            await value.collect()
            assertConcealed(value)
            XCTAssertEqual(repo.collectCalls, 2)
            XCTAssertFalse(value.isSubmitting)
        }
    }

    func testCollectionTransportFailureKeepsBalanceAndInputs() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        value.amount = "3.00"
        value.reference = "Ref"
        value.note = "Note"
        repo.collectFailure = offline
        await value.collect()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.currentBalance?.amount, "12.00")
        XCTAssertEqual(value.amount, "3.00")
        XCTAssertEqual(value.reference, "Ref")
        XCTAssertEqual(value.note, "Note")
        XCTAssertNil(value.paymentResult)
        XCTAssertEqual(repo.collectCalls, 1)
        XCTAssertEqual(repo.listCalls, 0)
    }

    func testAuthorizationFailureTakesPriorityOverBalanceMessage() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        repo.collectFailure = APIError.server(statusCode: 403, code: nil, message: "Collection amount cannot exceed receivable balance.", requestId: nil)
        await value.collect()
        assertConcealed(value)
        XCTAssertEqual(repo.listCalls, 0)
    }

    func testBalanceRefreshDenialsAreNotSwallowedOrReplaced() async {
        for failure in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
            let value = model(repo, cash)
            repo.collectFailure = balanceExceeded
            repo.listFailure = failure
            await value.collect()
            assertConcealed(value)
            XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
            XCTAssertEqual(repo.listCalls, 1)
        }
    }

    func testBalanceRefreshTransportFailureDoesNotClaimSuccess() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        repo.collectFailure = balanceExceeded
        repo.listFailure = offline
        await value.collect()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.currentBalance?.amount, "12.00")
        XCTAssertTrue(value.errorMessage?.contains("No pudimos actualizar") == true)
        XCTAssertNil(value.updatedReceivable)
    }

    func testBalanceRefreshMissingRowDoesNotClaimSuccess() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        repo.collectFailure = balanceExceeded
        repo.items = []
        await value.collect()
        XCTAssertEqual(value.currentBalance?.amount, "12.00")
        XCTAssertTrue(value.errorMessage?.contains("No pudimos actualizar") == true)
        XCTAssertFalse(value.isAccessDenied)
    }

    func testBalanceRefreshUsesMatchingRecordAndPreservesZeroBalance() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        repo.collectFailure = balanceExceeded
        repo.items = [CollectionAccessFixture.record(id: "other"), CollectionAccessFixture.record(balance: "0.00", status: "paid")]
        await value.collect()
        XCTAssertEqual(value.currentBalance?.amount, "0.00")
        XCTAssertEqual(value.amount, "0.00")
        XCTAssertTrue(value.isSettled)
        XCTAssertFalse(value.canCollect)
        XCTAssertTrue(value.errorMessage?.contains("Actualizamos la cuenta") == true)
    }

    func testDeniedCollectionCannotSendAnotherCommand() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        value.recordAccessFailure(forbidden)
        await value.collect()
        XCTAssertEqual(repo.collectCalls, 0)
        assertConcealed(value)
        XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
    }

    func testRecoveryRequiresMatchingAuthorizedReceivableBeforeCashRead() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        value.recordAccessFailure(forbidden)
        repo.items = [CollectionAccessFixture.record(balance: "4.00", name: "Nombre actualizado")]
        var order: [String] = []
        repo.onList = { order.append("receivable") }
        cash.onCurrent = { order.append("cash") }
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(order, ["receivable", "cash"])
        XCTAssertEqual(repo.lastCustomerId, "customer_test")
        XCTAssertEqual(repo.lastOrganization, "org_test")
        XCTAssertEqual(repo.lastLimit, 100)
        XCTAssertTrue(repo.lastStatus?.contains("settled") == true)
        XCTAssertEqual(value.currentReceivable?.customerName, "Nombre actualizado")
        XCTAssertEqual(value.currentBalance?.amount, "4.00")
        XCTAssertEqual(value.amount, "4.00")
        XCTAssertNil(value.paymentResult)
        XCTAssertEqual(value.reference, "")
        XCTAssertEqual(value.note, "")
        XCTAssertNil(value.errorMessage)
        XCTAssertTrue(value.canCollect)
    }

    func testEmptyRecoveryPageKeepsAccountConcealedEvenWithMoreRows() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        value.recordAccessFailure(forbidden)
        repo.items = []
        repo.hasMore = true
        await value.load()
        assertConcealed(value)
        XCTAssertEqual(cash.calls, 0)
        XCTAssertTrue(value.errorMessage?.contains("Vuelve a la lista") == true)
    }

    func testRecoveryRejectsMismatchedAccountSaleOrCustomer() async {
        for row in [CollectionAccessFixture.record(id: "other"), CollectionAccessFixture.record(saleId: "other"), CollectionAccessFixture.record(customerId: "other")] {
            let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
            let value = model(repo, cash)
            value.recordAccessFailure(forbidden)
            repo.items = [row]
            await value.load()
            assertConcealed(value)
            XCTAssertEqual(cash.calls, 0)
        }
    }

    func testRecoveryReadDenialsKeepDataConcealed() async {
        for failure in [forbidden, unauthorized, APIError.missingAccessToken] {
            let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
            let value = model(repo, cash)
            value.recordAccessFailure(forbidden)
            repo.listFailure = failure
            await value.load()
            assertConcealed(value)
            XCTAssertEqual(cash.calls, 0)
            XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
        }
    }

    func testRecoveryTransportFailureDoesNotRestoreSeedOrRequestCash() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        value.recordAccessFailure(forbidden)
        repo.listFailure = offline
        await value.load()
        assertConcealed(value)
        XCTAssertEqual(cash.calls, 0)
        XCTAssertNotNil(value.errorMessage)
    }

    func testCashDenialAfterAuthorizedRecoveryInvalidatesAgain() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        value.recordAccessFailure(forbidden)
        let generation = value.accessGeneration
        cash.failure = forbidden
        await value.load()
        assertConcealed(value)
        XCTAssertGreaterThan(value.accessGeneration, generation)
        XCTAssertEqual(repo.listCalls, 1)
        XCTAssertEqual(cash.calls, 1)
    }

    func testCashTransportFailureAfterRecoveryAllowsOnlyNonCashCollection() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        value.recordAccessFailure(forbidden)
        cash.failure = offline
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNotNil(value.currentReceivable)
        XCTAssertNil(value.currentCashSession)
        XCTAssertTrue(value.canCollect)
        value.selectedMethod = .cash
        XCTAssertFalse(value.canCollect)
    }

    func testSettledRecoveryShowsActualZeroAndBlocksCollection() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        value.recordAccessFailure(forbidden)
        repo.items = [CollectionAccessFixture.record(balance: "0.00", status: "paid")]
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.currentBalance?.amount, "0.00")
        XCTAssertTrue(value.isSettled)
        await value.collect()
        XCTAssertEqual(repo.collectCalls, 0)
    }

    func testLateCashSuccessCannotRestoreDeniedSession() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        let held = CollectionAccessHeld<CashCurrentSessionResponse>()
        cash.handler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        held.resolve(CashCurrentSessionResponse(session: CollectionAccessFixture.cash))
        await task.value
        assertConcealed(value)
        XCTAssertFalse(value.isLoadingCash)
    }

    func testLateCashErrorCannotOverwriteCurrentDenial() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        let held = CollectionAccessHeld<CashCurrentSessionResponse>()
        cash.handler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        held.fail(offline)
        await task.value
        assertConcealed(value)
        XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
    }

    func testLateCollectionSuccessCannotOverwriteRecoveredBalance() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        let held = CollectionAccessHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let task = Task { await value.collect() }
        await fulfillment(of: [held.entered], timeout: 3)
        cash.failure = forbidden
        await value.load()
        assertConcealed(value)
        cash.failure = nil
        repo.items = [CollectionAccessFixture.record(balance: "4.00")]
        await value.load()
        held.resolve(CollectionAccessFixture.collection)
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.currentBalance?.amount, "4.00")
        XCTAssertEqual(value.amount, "4.00")
        XCTAssertNil(value.paymentResult)
        XCTAssertNil(value.infoMessage)
        XCTAssertFalse(value.isSubmitting)
        XCTAssertEqual(repo.collectCalls, 1)
    }

    func testLateCollectionDenialCannotInvalidateRecoveredGeneration() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        let held = CollectionAccessHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let task = Task { await value.collect() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        await value.load()
        let generation = value.accessGeneration
        held.fail(forbidden)
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.accessGeneration, generation)
        XCTAssertNotNil(value.currentReceivable)
        XCTAssertNil(value.errorMessage)
    }

    func testLateBalanceRefreshCannotUndoCashDenial() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        let held = CollectionAccessHeld<ReceivablesListResponse>()
        repo.collectFailure = balanceExceeded
        repo.listHandler = { try await held.value() }
        let task = Task { await value.collect() }
        await fulfillment(of: [held.entered], timeout: 3)
        cash.failure = forbidden
        await value.load()
        held.resolve(ReceivablesListResponse(receivables: [CollectionAccessFixture.record(balance: "0.00")]))
        await task.value
        assertConcealed(value)
        XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
    }

    func testLateRecoveryReadCannotUndoNewDenial() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        value.recordAccessFailure(forbidden)
        let held = CollectionAccessHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(unauthorized)
        held.resolve(ReceivablesListResponse(receivables: [CollectionAccessFixture.record()]))
        await task.value
        assertConcealed(value)
        XCTAssertEqual(cash.calls, 0)
    }

    func testCashLoadingIsSingleFlightAndBlocksCollection() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        let held = CollectionAccessHeld<CashCurrentSessionResponse>()
        cash.handler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.load()
        await value.collect()
        XCTAssertEqual(cash.calls, 1)
        XCTAssertEqual(repo.collectCalls, 0)
        XCTAssertNil(value.errorMessage)
        held.resolve(CashCurrentSessionResponse(session: nil))
        await task.value
        XCTAssertTrue(value.canCollect)
    }

    func testSecondSubmitDoesNotSendDuplicateCollection() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        let held = CollectionAccessHeld<ReceivableCollectionResponse>()
        repo.collectHandler = { try await held.value() }
        let task = Task { await value.collect() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.collect()
        XCTAssertEqual(repo.collectCalls, 1)
        XCTAssertNil(value.errorMessage)
        held.resolve(CollectionAccessFixture.collection)
        await task.value
        XCTAssertNotNil(value.paymentResult)
        XCTAssertFalse(value.isSubmitting)
    }

    func testRecoveryInProgressCannotSubmitBeforeAccountReadFinishes() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        value.recordAccessFailure(forbidden)
        let held = CollectionAccessHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.collect()
        XCTAssertEqual(repo.collectCalls, 0)
        XCTAssertNil(value.currentReceivable)
        held.resolve(ReceivablesListResponse(receivables: [CollectionAccessFixture.record()]))
        await task.value
        XCTAssertTrue(value.canCollect)
    }

    func testCashCollectionPreservesRequestAndIdempotencyContract() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let value = model(repo, cash)
        await value.load()
        value.selectedMethod = .cash
        value.amount = " 3.00 "
        value.reference = " Ref "
        value.note = " Note "
        await value.collect()
        XCTAssertEqual(repo.lastCollectOrganization, "org_test")
        XCTAssertEqual(repo.lastRequest?.receivableId, "receivable_test")
        XCTAssertEqual(repo.lastRequest?.saleId, "sale_test")
        XCTAssertEqual(repo.lastRequest?.cashSessionId, "cash_test")
        XCTAssertEqual(repo.lastRequest?.method, BusinessPaymentMethod.cash.rawValue)
        XCTAssertEqual(repo.lastRequest?.amount, "3.00")
        XCTAssertEqual(repo.lastRequest?.reference, "Ref")
        XCTAssertEqual(repo.lastRequest?.note, "Note")
        XCTAssertTrue(repo.lastKey?.rawValue.hasPrefix("receivable-collect-") == true)
        XCTAssertEqual(value.paymentResult?.id, "payment_test")
    }

    func testDenialCallbackReceivesOriginalStatusAndSkipsTransientErrors() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        var statuses: [Int?] = []
        let value = model(repo, cash, onDenied: { statuses.append($0.statusCode) })
        XCTAssertFalse(value.recordAccessFailure(offline))
        XCTAssertTrue(value.recordAccessFailure(unauthorized))
        XCTAssertEqual(statuses.count, 1)
        XCTAssertEqual(statuses.compactMap { $0 }, [401])
    }

    func testCollectionDenialClearsOriginListAndRejectsOldUpdate() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let parent = list(repo)
        await parent.refresh()
        let generation = parent.accessGeneration
        let child = parent.makeCollectionViewModel(for: CollectionAccessFixture.record(), cashRepository: cash)
        child.selectedMethod = .transfer
        repo.collectFailure = forbidden
        await child.collect()
        XCTAssertTrue(parent.isAccessDenied)
        XCTAssertTrue(parent.receivables.isEmpty)
        XCTAssertNil(parent.total)
        XCTAssertNil(parent.hasMore)
        XCTAssertFalse(parent.applyCollectionUpdate(CollectionAccessFixture.record(), generation: generation))
    }

    func testOldCollectionChildCannotDenyRecoveredOriginList() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let parent = list(repo)
        await parent.refresh()
        let child = parent.makeCollectionViewModel(for: CollectionAccessFixture.record(), cashRepository: cash)
        parent.recordAccessFailure(forbidden)
        await parent.refresh()
        child.recordAccessFailure(forbidden)
        XCTAssertFalse(parent.isAccessDenied)
        XCTAssertEqual(parent.receivables.map(\.id), ["receivable_test"])
    }

    func testCollectionTransportFailureKeepsOriginListVisible() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let parent = list(repo)
        await parent.refresh()
        let child = parent.makeCollectionViewModel(for: CollectionAccessFixture.record(), cashRepository: cash)
        child.selectedMethod = .transfer
        repo.collectFailure = offline
        await child.collect()
        XCTAssertFalse(parent.isAccessDenied)
        XCTAssertEqual(parent.receivables.count, 1)
    }

    func testLateOriginListReadCannotUndoChildDenial() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let parent = list(repo)
        await parent.refresh()
        let child = parent.makeCollectionViewModel(for: CollectionAccessFixture.record(), cashRepository: cash)
        let held = CollectionAccessHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let task = Task { await parent.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        child.recordAccessFailure(forbidden)
        held.resolve(ReceivablesListResponse(receivables: [CollectionAccessFixture.record()]))
        await task.value
        XCTAssertTrue(parent.isAccessDenied)
        XCTAssertTrue(parent.receivables.isEmpty)
    }

    func testCollectionDenialClearsCustomer360AndRejectsOldUpdate() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let parent = customer(repo)
        await parent.refresh()
        XCTAssertEqual(parent.receivables.count, 1)
        let generation = parent.accessGeneration
        let child = parent.makeCollectionViewModel(for: CollectionAccessFixture.record(), cashRepository: cash)
        child.selectedMethod = .transfer
        repo.collectFailure = forbidden
        await child.collect()
        XCTAssertTrue(parent.isAccessDenied)
        XCTAssertTrue(parent.receivables.isEmpty)
        XCTAssertTrue(parent.sales.isEmpty)
        XCTAssertTrue(parent.documents.isEmpty)
        XCTAssertFalse(parent.applyReceivableUpdate(CollectionAccessFixture.record(), generation: generation))
    }

    func testOldCollectionChildCannotDenyRecoveredCustomer360() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let parent = customer(repo)
        await parent.refresh()
        let child = parent.makeCollectionViewModel(for: CollectionAccessFixture.record(), cashRepository: cash)
        parent.recordAccessFailure(forbidden)
        await parent.refresh()
        child.recordAccessFailure(forbidden)
        XCTAssertFalse(parent.isAccessDenied)
        XCTAssertEqual(parent.receivables.count, 1)
    }

    func testCollectionTransportFailureKeepsCustomer360Visible() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let parent = customer(repo)
        await parent.refresh()
        let child = parent.makeCollectionViewModel(for: CollectionAccessFixture.record(), cashRepository: cash)
        child.selectedMethod = .transfer
        repo.collectFailure = offline
        await child.collect()
        XCTAssertFalse(parent.isAccessDenied)
        XCTAssertEqual(parent.receivables.count, 1)
    }

    func testLateCustomer360ReadCannotUndoChildDenial() async {
        let repo = CollectionAccessReceivables(), cash = CollectionAccessCash()
        let parent = customer(repo)
        await parent.refresh()
        let child = parent.makeCollectionViewModel(for: CollectionAccessFixture.record(), cashRepository: cash)
        let held = CollectionAccessHeld<ReceivablesListResponse>()
        repo.listHandler = { try await held.value() }
        let task = Task { await parent.refresh() }
        await fulfillment(of: [held.entered], timeout: 3)
        child.recordAccessFailure(forbidden)
        held.resolve(ReceivablesListResponse(receivables: [CollectionAccessFixture.record()]))
        await task.value
        XCTAssertTrue(parent.isAccessDenied)
        XCTAssertTrue(parent.receivables.isEmpty)
    }
}

@MainActor
private enum CollectionAccessFixture {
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
private final class CollectionAccessHeld<Value> {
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
private final class CollectionAccessReceivables: ReceivablesRepository {
    var items: [ReceivableRecord] = [CollectionAccessFixture.record()]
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
        return CollectionAccessFixture.collection
    }

}

@MainActor
private final class CollectionAccessCash: CashRepository {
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
        return CashCurrentSessionResponse(session: CollectionAccessFixture.cash)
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
private final class CollectionAccessHistory: SalesHistoryRepository {

    func searchSales(
        organizationId: String,
        request: SalesHistorySearchRequest
    ) async throws -> BusinessSalesHistoryResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
private final class CollectionAccessDocuments: BusinessDocumentsRepository {

    func list(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessDocumentsResponse {
        throw APIError.transport("Unused test operation")
    }

    func generateInternalTicket(
        organizationId: String,
        saleId: String,
        idempotencyKey: IdempotencyKey,
        request: GenerateInternalTicketRequest
    ) async throws -> BusinessDocumentResponse {
        throw APIError.transport("Unused test operation")
    }

    func registerPhysicalSaleNote(
        organizationId: String,
        saleId: String,
        idempotencyKey: IdempotencyKey,
        request: RegisterPhysicalSaleNoteRequest
    ) async throws -> BusinessDocumentResponse {
        throw APIError.transport("Unused test operation")
    }

    func issueElectronicInvoice(
        organizationId: String,
        saleId: String,
        branchId: String,
        activityId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: IssueBusinessElectronicDocumentRequest
    ) async throws -> BusinessElectronicDocumentIssueResponse {
        throw APIError.transport("Unused test operation")
    }

    func retryElectronicInvoiceReception(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RetryBusinessElectronicInvoiceReceptionRequest
    ) async throws -> BusinessElectronicDocumentIssueResponse {
        throw APIError.transport("Unused test operation")
    }

    func retryElectronicInvoiceAuthorization(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RetryBusinessElectronicInvoiceAuthorizationRequest
    ) async throws -> BusinessElectronicDocumentActionResponse {
        throw APIError.transport("Unused test operation")
    }

    func regenerateElectronicDocumentRide(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RegenerateBusinessElectronicDocumentRideRequest
    ) async throws -> BusinessElectronicDocumentActionResponse {
        throw APIError.transport("Unused test operation")
    }

    func listElectronicDocuments(
        organizationId: String,
        filters: BusinessElectronicDocumentFilters
    ) async throws -> BusinessElectronicDocumentsResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentDetail(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessElectronicDocumentDetailEnvelopeResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentRide(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessDocumentArtifactEnvelopeResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentXml(
        organizationId: String,
        documentId: String,
        authorizedOnly: Bool
    ) async throws -> BusinessDocumentArtifactEnvelopeResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentTimeline(
        organizationId: String,
        documentId: String,
        limit: Int
    ) async throws -> BusinessElectronicDocumentTimelineResponse {
        throw APIError.transport("Unused test operation")
    }

    func resendElectronicDocumentEmail(
        organizationId: String,
        documentId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessDocumentEmailResendRequest
    ) async throws -> BusinessDocumentEmailResendResponse {
        throw APIError.transport("Unused test operation")
    }

}
