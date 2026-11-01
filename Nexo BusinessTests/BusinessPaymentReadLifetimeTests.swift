import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessPaymentReadLifetimeTests: XCTestCase {
    private var journalDirectories: [URL] = []
    override func tearDown() async throws {
        for directory in journalDirectories { try? FileManager.default.removeItem(at: directory) }
        journalDirectories = []
        try await super.tearDown()
    }
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let unauthorized = APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)
    private let offline = APIError.transport("Private transport diagnostic")

    private func legacy(_ p: PaymentLifetimeProbes, seed: BusinessSale? = nil, withSales: Bool = true,
                        permissions: Set<String> = ["*"], context: @escaping () -> Bool = { true },
                        denied: @escaping (APIError) -> Void = { _ in }) -> PaymentRegisterViewModel {
        PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: seed ?? PaymentLifetimeFixture.sale(), effectivePermissions: permissions,
            cashRepository: p.cash, paymentsRepository: p.payments, receivablesRepository: p.receivables,
            documentsRepository: p.documents, salesRepository: withSales ? p.sales : nil,
            activityId: "activity_test", revisions: PaymentLifetimeFixture.revisions,
            isContextCurrent: context, onAccessDenied: denied)
    }
    private func native(_ p: PaymentLifetimeProbes, seed: BusinessSale? = nil, withSales: Bool = true,
                        permissions: Set<String> = ["*"], context: @escaping () -> Bool = { true },
                        denied: @escaping (APIError) -> Void = { _ in }) -> PaymentRegisterViewModel {
        legacy(p, seed: seed, withSales: withSales, permissions: permissions, context: context, denied: denied)
            .makeNativePaymentModel()
    }
    private func hidden(_ value: PaymentRegisterViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(value.hasAuthorizedRead, file: file, line: line)
        XCTAssertNil(value.sale, file: file, line: line)
        XCTAssertNil(value.currentCashSession, file: file, line: line)
        XCTAssertNil(value.selectedCustomer, file: file, line: line)
        XCTAssertNil(value.paymentResult, file: file, line: line)
        XCTAssertNil(value.receivableResult, file: file, line: line)
        XCTAssertNil(value.cashMovementResult, file: file, line: line)
        XCTAssertNil(value.electronicDocumentResult, file: file, line: line)
        XCTAssertNil(value.lastSubmittedMode, file: file, line: line)
        XCTAssertNil(value.completedSaleForDocuments, file: file, line: line)
        XCTAssertNil(value.makeBusinessDocumentsViewModel(), file: file, line: line)
        XCTAssertFalse(value.hasCompletedSubmission, file: file, line: line)
        XCTAssertFalse(value.canSubmitPayment, file: file, line: line)
        XCTAssertFalse(value.canCreateReceivable, file: file, line: line)
        XCTAssertFalse(value.canIssueElectronicDocumentAfterPayment, file: file, line: line)
        XCTAssertFalse(value.canPresentResult(from: value.accessGeneration), file: file, line: line)
    }
    private func transfer(_ value: PaymentRegisterViewModel) async {
        value.selectedMode = .transfer
        await value.load()
        value.reference = "REF-TEST"
    }

    func testNativeCopyHasNoSeedDraftOrResultsAndDoesNotMutateLegacy() async {
        let p = PaymentLifetimeProbes(), seed = PaymentLifetimeFixture.sale(total: "999.00")
        let source = legacy(p, seed: seed)
        source.reference = "Seed reference"
        let value = source.makeNativePaymentModel()
        hidden(value)
        XCTAssertEqual(value.amount, "")
        XCTAssertEqual(value.customerId, "")
        XCTAssertEqual(value.reference, "")
        XCTAssertEqual(source.sale, seed)
        XCTAssertEqual(source.reference, "Seed reference")
        XCTAssertEqual(p.sales.readCalls, 0)
    }
    func testOwnReadUsesBoundSaleAndReplacesSeedWithoutDocumentMerge() async {
        let p = PaymentLifetimeProbes()
        let seed = PaymentLifetimeFixture.sale(total: "999.00").replacingElectronicDocument(PaymentLifetimeFixture.document)
        let value = native(p, seed: seed)
        await transfer(value)
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.amount, "11.50")
        XCTAssertNil(value.sale?.primaryElectronicDocument)
        XCTAssertEqual(p.sales.readOrganizations, ["org_test"])
        XCTAssertEqual(p.sales.readIds, ["sale_test"])
        XCTAssertEqual(p.cash.readCalls, 0)
    }
    func testMissingSalesRepositoryCannotAuthorizeOrPrepareCash() async {
        let p = PaymentLifetimeProbes()
        let bound = native(p, withSales: false)
        await bound.prepareForCashCollectionIfNeeded()
        hidden(bound)
        XCTAssertEqual([p.cash.readCalls, p.cash.openCalls, p.payments.calls], [0, 0, 0])
    }
    func testMissingPermissionCannotStartOwnReadOrMutation() async {
        let p = PaymentLifetimeProbes()
        let bound = native(p, permissions: [])
        await bound.resume(autoPrepareCash: true)
        await bound.submit()
        hidden(bound)
        XCTAssertTrue(bound.isAccessDenied)
        XCTAssertEqual([p.sales.readCalls, p.cash.readCalls, p.cash.openCalls, p.payments.calls], [0, 0, 0, 0])
    }
    func testWrongSaleOrganizationBranchOrActivityCannotPublishOrReadCash() async {
        let invalid = [PaymentLifetimeFixture.sale(id: "other_sale"),
            PaymentLifetimeFixture.sale(organization: "other_org"), PaymentLifetimeFixture.sale(branch: "other_branch"),
            PaymentLifetimeFixture.sale(activity: "other_activity")]
        for response in invalid {
            let p = PaymentLifetimeProbes()
            p.sales.sale = response
            let value = native(p)
            await value.prepareForCashCollectionIfNeeded()
            hidden(value)
            XCTAssertEqual([p.cash.readCalls, p.cash.openCalls], [0, 0])
            XCTAssertFalse(value.isAccessDenied)
        }
    }
    func testOrganizationOmittedByScopedDTOStillAllowsOwnRead() async {
        let p = PaymentLifetimeProbes()
        p.sales.sale = PaymentLifetimeFixture.sale(organization: nil)
        let value = native(p)
        await transfer(value)
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertTrue(value.canSubmitPayment)
    }
    func testBlankIdentityOrLostParentStartsNoRepositoryWork() async {
        for seed in [PaymentLifetimeFixture.sale(id: " "), PaymentLifetimeFixture.sale()] {
            let p = PaymentLifetimeProbes()
            let value = native(p, seed: seed, context: { false })
            await value.resume(autoPrepareCash: true)
                XCTAssertEqual([p.sales.readCalls, p.cash.readCalls, p.cash.openCalls], [0, 0, 0])
        }
        let p = PaymentLifetimeProbes()
        let bound = native(p, seed: PaymentLifetimeFixture.sale(id: " "))
        await bound.load()
        XCTAssertEqual(p.sales.readCalls, 0)
    }
    func testRefreshImmediatelyConcealsPriorSaleDraftAndReceipts() async {
        let p = PaymentLifetimeProbes(), held = PaymentLifetimeHeld<BusinessSaleDetailResponse>()
        let value = native(p)
        await transfer(value)
        await value.registerPayment()
        XCTAssertNotNil(value.paymentResult)
        p.sales.readHandler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        hidden(value)
        XCTAssertEqual(value.amount, "")
        XCTAssertEqual(value.reference, "")
        held.resolve(BusinessSaleDetailResponse(sale: PaymentLifetimeFixture.sale(paymentStatus: "paid")))
        await work.value
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertNil(value.paymentResult)
        XCTAssertFalse(value.canSubmitPayment)
    }
    func testTransportReadFailureConcealsSeedAndPreviousDataWithoutRawError() async {
        let p = PaymentLifetimeProbes()
        let bound = native(p)
        await transfer(bound)
        p.sales.readFailure = offline
        await bound.load()
        hidden(bound)
        XCTAssertFalse(bound.isAccessDenied)
        XCTAssertFalse(bound.errorMessage?.contains("Private transport") == true)
    }
    func testCurrentTypedDenialsPropagateAndOnlyFreshOwnReadRecovers() async {
        for error in [forbidden, unauthorized, .missingAccessToken] {
            let p = PaymentLifetimeProbes()
            var callbacks = 0
            let value = native(p, denied: { _ in callbacks += 1 })
            p.sales.readFailure = error
            await value.load()
            hidden(value)
            XCTAssertTrue(value.isAccessDenied)
            XCTAssertEqual(callbacks, 1)
            _ = await value.refreshForSelectedMode()
            XCTAssertEqual(p.cash.readCalls, 0)
            p.sales.readFailure = nil
            await transfer(value)
            XCTAssertTrue(value.hasAuthorizedRead)
            XCTAssertFalse(value.isAccessDenied)
        }
    }
    func testReplacementReadOwnsLoadingAndIgnoresOlderSuccess() async {
        let p = PaymentLifetimeProbes(), first = PaymentLifetimeHeld<BusinessSaleDetailResponse>()
        let second = PaymentLifetimeHeld<BusinessSaleDetailResponse>()
        let value = native(p)
        value.selectedMode = .transfer
        p.sales.readHandler = { try await first.value() }
        let old = Task { await value.load() }
        await fulfillment(of: [first.entered], timeout: 2)
        p.sales.readHandler = { try await second.value() }
        let current = Task { await value.load() }
        await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(BusinessSaleDetailResponse(sale: PaymentLifetimeFixture.sale(total: "999.00")))
        await old.value
        XCTAssertTrue(value.isRefreshingSale)
        hidden(value)
        second.resolve(BusinessSaleDetailResponse(sale: PaymentLifetimeFixture.sale(total: "12.00")))
        await current.value
        XCTAssertEqual(value.amount, "12.00")
        XCTAssertFalse(value.isRefreshingSale)
    }
    func testLateReadDenialCannotRevokeNewerRead() async {
        let p = PaymentLifetimeProbes(), held = PaymentLifetimeHeld<BusinessSaleDetailResponse>()
        var callbacks = 0
        let value = native(p, denied: { _ in callbacks += 1 })
        value.selectedMode = .transfer
        p.sales.readHandler = { try await held.value() }
        let old = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        p.sales.readHandler = nil
        await value.load()
        held.fail(forbidden)
        await old.value
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(callbacks, 0)
    }
    func testCancelledReadAndRepositoryCancellationStayConcealed() async {
        let p = PaymentLifetimeProbes(), held = PaymentLifetimeHeld<BusinessSaleDetailResponse>()
        let value = native(p)
        p.sales.readHandler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        work.cancel()
        held.resolve(BusinessSaleDetailResponse(sale: PaymentLifetimeFixture.sale()))
        await work.value
        hidden(value)
        XCTAssertNil(value.errorMessage)
        p.sales.readHandler = { throw CancellationError() }
        await value.load()
        hidden(value)
        XCTAssertNil(value.errorMessage)
        XCTAssertEqual(p.cash.readCalls, 0)
    }
    func testResumeIsSingleFlightAndSuspensionRequiresAnotherRead() async {
        let p = PaymentLifetimeProbes(), held = PaymentLifetimeHeld<BusinessSaleDetailResponse>()
        let value = native(p)
        value.selectedMode = .transfer
        p.sales.readHandler = { try await held.value() }
        let first = Task { await value.resume() }
        await fulfillment(of: [held.entered], timeout: 2)
        await value.resume()
        XCTAssertEqual(p.sales.readCalls, 1)
        value.suspend()
        held.resolve(BusinessSaleDetailResponse(sale: PaymentLifetimeFixture.sale()))
        await first.value
        hidden(value)
        p.sales.readHandler = nil
        await value.resume()
        XCTAssertEqual(p.sales.readCalls, 2)
        XCTAssertTrue(value.hasAuthorizedRead)
    }
    func testParentLossConcealsResultsAndPermanentInvalidationCannotResume() async {
        let p = PaymentLifetimeProbes()
        var current = true
        let value = native(p, context: { current })
        await transfer(value)
        await value.registerPayment()
        current = false
        hidden(value)
        value.invalidateContext()
        current = true
        await value.resume()
        hidden(value)
        XCTAssertEqual(p.sales.readCalls, 1)
    }
    func testCashScopeFailureCannotOpenOrEnableCollection() async {
        let p = PaymentLifetimeProbes()
        p.cash.session = CashSession(id: "other_cash", branchId: "other_branch", status: "open",
            openedAt: nil, closedAt: nil, openingAmount: MoneyAmount(amount: "0.00"), countedAmount: nil, expectedAmount: nil)
        let value = native(p)
        await value.prepareForCashCollectionIfNeeded()
        hidden(value)
        XCTAssertEqual(p.cash.openCalls, 0)
    }
    func testCashRefreshHidesOldSessionAndCancelledResponseCannotRestoreIt() async {
        let p = PaymentLifetimeProbes(), held = PaymentLifetimeHeld<CashCurrentSessionResponse>()
        let value = native(p)
        await value.load()
        XCTAssertTrue(value.canSubmitPayment)
        p.cash.readHandler = { try await held.value() }
        let work = Task { await value.refreshForSelectedMode() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertNil(value.currentCashSession)
        XCTAssertFalse(value.canSubmitPayment)
        work.cancel()
        held.resolve(CashCurrentSessionResponse(session: PaymentLifetimeFixture.cash))
        _ = await work.value
        hidden(value)
    }
    func testObsoleteCashReadCannotRevokeAnotherModeOrClearNewCashLoading() async {
        let p = PaymentLifetimeProbes(), first = PaymentLifetimeHeld<CashCurrentSessionResponse>()
        let second = PaymentLifetimeHeld<CashCurrentSessionResponse>()
        let value = native(p)
        await value.load()
        p.cash.readHandler = { try await first.value() }
        let old = Task { await value.refreshForSelectedMode() }
        await fulfillment(of: [first.entered], timeout: 2)
        value.selectedMode = .transfer
        value.selectedMode = .cash
        p.cash.readHandler = { try await second.value() }
        let new = Task { await value.refreshForSelectedMode() }
        await fulfillment(of: [second.entered], timeout: 2)
        first.fail(forbidden)
        _ = await old.value
        XCTAssertTrue(value.isLoadingCash)
        XCTAssertFalse(value.isAccessDenied)
        second.resolve(CashCurrentSessionResponse(session: PaymentLifetimeFixture.cash))
        _ = await new.value
        XCTAssertTrue(value.canSubmitPayment)
    }
    func testAutomaticOpeningFollowsOwnReadAndEmptyAuthorizedCashRead() async {
        let p = PaymentLifetimeProbes()
        p.cash.session = nil
        let value = native(p)
        await value.prepareInitialLoadForPaymentScreen(autoPrepareCash: true)
        XCTAssertEqual([p.sales.readCalls, p.cash.readCalls, p.cash.openCalls], [1, 1, 1])
        XCTAssertEqual(p.cash.openRequest?.branchId, "branch_test")
        XCTAssertEqual(p.cash.openRequest?.openingAmount, "0.00")
        XCTAssertNotNil(p.cash.openKey)
        XCTAssertNotNil(p.cash.openRequest?.requestId)
        XCTAssertTrue(value.canSubmitPayment)
    }
    func testPaidReadAndCashFailureCannotAutomaticallyOpenCash() async {
        for paid in [true, false] {
            let p = PaymentLifetimeProbes()
            p.cash.session = nil
            if paid { p.sales.sale = PaymentLifetimeFixture.sale(paymentStatus: "paid") }
            else { p.cash.readFailure = offline }
            let value = native(p)
            await value.prepareForCashCollectionIfNeeded()
            XCTAssertEqual(p.cash.openCalls, 0)
            XCTAssertFalse(value.canSubmitPayment)
        }
    }
    func testLateCashOpeningAndUncertainOpeningCannotRestoreOrRetry() async {
        let p = PaymentLifetimeProbes(), held = PaymentLifetimeHeld<CashSessionResponse>()
        p.cash.session = nil
        p.cash.openHandler = { try await held.value() }
        let value = native(p)
        let work = Task { await value.prepareForCashCollectionIfNeeded() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend()
        held.resolve(CashSessionResponse(session: PaymentLifetimeFixture.cash))
        await work.value
        hidden(value)
        XCTAssertEqual(p.cash.openCalls, 1)
        p.cash.openHandler = nil
        p.cash.openFailure = offline
        await value.resume(autoPrepareCash: true)
        hidden(value)
        XCTAssertEqual(p.cash.openCalls, 2)
        await value.resume()
        XCTAssertEqual(p.cash.openCalls, 2)
    }
    func testNoCommandsOrCustomerSelectionBeforeOwnRead() async {
        let p = PaymentLifetimeProbes()
        let bound = native(p)
        bound.selectedMode = .transfer
        bound.reference = "REF"
        bound.selectCustomer(PaymentLifetimeFixture.customer, generation: bound.accessGeneration)
        await bound.registerPayment(issueElectronicDocumentAfterPayment: true)
        await bound.createReceivable()
        await bound.issueElectronicInvoiceAfterPayment()
        hidden(bound)
        XCTAssertEqual([p.payments.calls, p.receivables.calls, p.documents.calls, p.sales.updateCalls], [0, 0, 0, 0])
    }
    func testPaymentKeepsRequestIdentityAndDoesNotDuplicateSuccess() async {
        let p = PaymentLifetimeProbes()
        let bound = native(p)
        await transfer(bound)
        bound.amount = " 5.75 "
        bound.reference = " REF-42 "
        bound.note = " Nota "
        await bound.registerPayment()
        XCTAssertEqual(p.payments.request?.saleId, "sale_test")
        XCTAssertEqual(p.payments.request?.method, BusinessPaymentMethod.transfer.rawValue)
        XCTAssertEqual(p.payments.request?.amount, "5.75")
        XCTAssertEqual(p.payments.request?.reference, "REF-42")
        XCTAssertEqual(p.payments.request?.note, "Nota")
        XCTAssertNotNil(p.payments.key)
        XCTAssertNotNil(p.payments.request?.requestId)
        XCTAssertNotNil(bound.paymentResult)
        await bound.registerPayment()
        XCTAssertEqual(p.payments.calls, 1)
    }
    func testForeignPaymentSaleOrCashReceiptRetiresReadAndStopsInvoice() async {
        let goodPayment = PaymentLifetimeFixture.payment
        let wrongPayment = PaymentRecord(id: "payment_other", saleId: "other_sale", status: "registered", method: "CASH", amount: MoneyAmount(amount: "11.50"))
        let responses = [PaymentResponse(payment: wrongPayment),
            PaymentResponse(payment: goodPayment, sale: PaymentLifetimeFixture.sale(id: "other_sale")),
            PaymentResponse(payment: goodPayment, sale: PaymentLifetimeFixture.sale(customerId: "other_customer")),
            PaymentResponse(payment: goodPayment, saleId: "other_sale"),
            PaymentResponse(payment: goodPayment, cashMovement: CashMovement(id: "other_movement", cashSessionId: "other_cash", type: .inflow, amount: MoneyAmount(amount: "11.50"), note: nil))]
        for response in responses {
            let p = PaymentLifetimeProbes()
            p.payments.handler = { response }
            let value = native(p)
            await value.load()
            await value.registerPayment(issueElectronicDocumentAfterPayment: true)
            hidden(value)
            XCTAssertEqual(p.documents.calls, 0)
        }
    }
    func testPaymentTransportFailureRequiresOwnReadAndNeverAutoRetries() async {
        let p = PaymentLifetimeProbes()
        p.payments.failure = offline
        let value = native(p)
        await transfer(value)
        await value.registerPayment()
        hidden(value)
        await value.registerPayment()
        XCTAssertEqual(p.payments.calls, 1)
        p.sales.sale = PaymentLifetimeFixture.sale(paymentStatus: "paid")
        await value.resume()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.canSubmitPayment)
        XCTAssertEqual(p.payments.calls, 1)
    }
    func testUnfinishedPaymentBlocksAnotherCommandAndRequiresReadAfterSettlement() async {
        let p = PaymentLifetimeProbes(), first = PaymentLifetimeHeld<PaymentResponse>()
        let second = PaymentLifetimeHeld<PaymentResponse>()
        let value = native(p)
        await transfer(value)
        p.payments.handler = { try await first.value() }
        let old = Task { await value.registerPayment() }
        await fulfillment(of: [first.entered], timeout: 2)
        value.suspend()
        await value.resume()
        value.reference = "NEW"
        p.payments.handler = { try await second.value() }
        await value.registerPayment()
        XCTAssertEqual(p.payments.calls, 1)
        XCTAssertTrue(value.hasPendingOperation)
        XCTAssertFalse(value.canSubmitPayment)
        first.fail(forbidden)
        await old.value
        hidden(value)
        XCTAssertFalse(value.hasPendingOperation)
        XCTAssertNil(value.paymentResult)
        XCTAssertFalse(value.isAccessDenied)
        await value.load()
        value.reference = "NEW"
        let current = Task { await value.registerPayment() }
        await fulfillment(of: [second.entered], timeout: 2)
        XCTAssertTrue(value.isSubmitting)
        second.resolve(journalPaymentResponse())
        await current.value
        XCTAssertNotNil(value.paymentResult)
        XCTAssertFalse(value.isSubmitting)
    }
    func testCancelledPaymentCannotContinueIntoInvoice() async {
        let p = PaymentLifetimeProbes(), held = PaymentLifetimeHeld<PaymentResponse>()
        let value = native(p)
        await value.load()
        p.payments.handler = { try await held.value() }
        let work = Task { await value.registerPayment(issueElectronicDocumentAfterPayment: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        work.cancel()
        held.resolve(PaymentLifetimeFixture.paymentResponse)
        await work.value
        hidden(value)
        XCTAssertEqual(p.documents.calls, 0)
    }
    func testCustomerWriteCannotContinueAfterParentLossOrForeignIdentity() async {
        for foreign in [false, true] {
            let p = PaymentLifetimeProbes(), held = PaymentLifetimeHeld<QuickSaleResponse>()
            var current = true
            let value = native(p, context: { current })
            await transfer(value)
            value.selectCustomer(PaymentLifetimeFixture.customer, generation: value.accessGeneration)
            p.sales.updateHandler = { try await held.value() }
            let work = Task { await value.registerPayment() }
            await fulfillment(of: [held.entered], timeout: 2)
            if !foreign { current = false }
            held.resolve(QuickSaleResponse(sale: PaymentLifetimeFixture.sale(id: foreign ? "other_sale" : "sale_test", customerId: "other_customer")))
            await work.value
            hidden(value)
            XCTAssertEqual(p.payments.calls, 0)
            XCTAssertEqual(p.documents.calls, 0)
        }
    }
    func testReceivableUsesPersistedCustomerAndRejectsForeignReceipt() async {
        for wrong in [false, true] {
            let p = PaymentLifetimeProbes()
            let value = native(p)
            value.selectedMode = .credit
            await value.load()
            value.selectCustomer(PaymentLifetimeFixture.customer, generation: value.accessGeneration)
            if wrong {
                p.receivables.handler = { ReceivableResponse(receivable: ReceivableRecord(id: "r", saleId: "other_sale", customerId: "other_customer", status: "open", amount: MoneyAmount(amount: "11.50"))) }
            }
            await value.createReceivable()
            XCTAssertEqual(p.sales.updateCalls, 1)
            XCTAssertEqual(p.receivables.request?.saleId, "sale_test")
            XCTAssertEqual(p.receivables.request?.customerId, "other_customer")
            XCTAssertNotNil(p.receivables.key)
            if wrong { hidden(value) }
            else { XCTAssertNotNil(value.receivableResult) }
        }
    }
    func testLateReceivableAfterSuspensionCannotRestoreCompletedState() async {
        let p = PaymentLifetimeProbes(), held = PaymentLifetimeHeld<ReceivableResponse>()
        let value = native(p)
        value.selectedMode = .credit
        await value.load()
        p.receivables.handler = { try await held.value() }
        let work = Task { await value.createReceivable() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend()
        held.resolve(ReceivableResponse(receivable: PaymentLifetimeFixture.receivable))
        await work.value
        hidden(value)
    }
    func testInvoiceRequiresPaymentAndRejectsForeignDocument() async {
        let p = PaymentLifetimeProbes()
        let value = native(p)
        await value.load()
        await value.issueElectronicInvoiceAfterPayment()
        XCTAssertEqual(p.documents.calls, 0)
        p.documents.handler = { BusinessElectronicDocumentIssueResponse(document: BusinessDocument(id: "foreign", saleId: "other_sale", type: "electronic_invoice", status: "authorized", number: "TEST-002"), authorized: true, stoppedBeforeSri: false) }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        hidden(value)
        XCTAssertEqual([p.payments.calls, p.documents.calls], [1, 1])
    }
    func testLateInvoiceCannotRestoreRetiredPaymentOrDocument() async {
        let p = PaymentLifetimeProbes(), held = PaymentLifetimeHeld<BusinessElectronicDocumentIssueResponse>()
        let value = native(p)
        await value.load()
        p.documents.handler = { try await held.value() }
        let work = Task { await value.registerPayment(issueElectronicDocumentAfterPayment: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend()
        held.resolve(PaymentLifetimeFixture.documentResponse)
        await work.value
        hidden(value)
        XCTAssertEqual(p.payments.calls, 1)
    }
    func testCurrentPaymentDenialPropagatesButRetiredChildDenialDoesNot() async {
        let p = PaymentLifetimeProbes()
        var callbacks = 0
        let value = native(p, denied: { _ in callbacks += 1 })
        await transfer(value)
        let child = value.makeCashDashboardViewModel()
        await value.load()
        child.recordAccessFailure(forbidden)
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(callbacks, 0)
        p.payments.failure = unauthorized
        value.reference = "REF"
        await value.registerPayment()
        hidden(value)
        XCTAssertEqual(callbacks, 1)
    }
    func testCustomerAndDocumentCallbacksRequireExplicitCurrentGenerationAndSale() async {
        let p = PaymentLifetimeProbes()
        let value = native(p)
        await transfer(value)
        let old = value.accessGeneration
        value.selectCustomer(PaymentLifetimeFixture.customer)
        XCTAssertNil(value.selectedCustomer)
        await value.load()
        value.selectCustomer(PaymentLifetimeFixture.customer, generation: old)
        XCTAssertNil(value.selectedCustomer)
        XCTAssertFalse(value.applyDocumentSaleUpdate(PaymentLifetimeFixture.sale(), generation: old))
        XCTAssertFalse(value.applyDocumentSaleUpdate(PaymentLifetimeFixture.sale(id: "other_sale"), generation: value.accessGeneration))
        value.selectCustomer(PaymentLifetimeFixture.customer, generation: value.accessGeneration)
        XCTAssertEqual(value.selectedCustomer?.id, "other_customer")
    }
    func testCustomerReturnRechecksSaleAndPreservesDraftOnlyForUnchangedResource() async {
        for unchanged in [true, false] {
            let p = PaymentLifetimeProbes()
            let value = native(p)
            value.selectedMode = .credit
            await value.load()
            value.amount = "5.00"
            value.note = "Draft"
            value.selectCustomer(PaymentLifetimeFixture.customer, generation: value.accessGeneration)
            let generation = value.accessGeneration
            if !unchanged { p.sales.sale = PaymentLifetimeFixture.sale(total: "20.00") }
            await value.finishFollowUp(generation: generation, preserveCustomerDraft: true)
            XCTAssertEqual(p.sales.readCalls, 2)
            XCTAssertEqual(value.amount, unchanged ? "5.00" : "20.00")
            XCTAssertEqual(value.selectedCustomer?.id, unchanged ? "other_customer" : nil)
            await value.finishFollowUp(generation: generation, preserveCustomerDraft: true)
            XCTAssertEqual(p.sales.readCalls, 2)
        }
    }
    func testDocumentOrCashReturnRechecksSaleAndRetiresAllOldReceipts() async {
        let p = PaymentLifetimeProbes()
        let value = native(p)
        await value.load()
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        XCTAssertNotNil(value.electronicDocumentResult)
        p.sales.sale = PaymentLifetimeFixture.sale(paymentStatus: "paid")
        await value.finishFollowUp(generation: value.accessGeneration, preserveCustomerDraft: false)
        XCTAssertEqual(p.sales.readCalls, 2)
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertNil(value.paymentResult)
        XCTAssertNil(value.electronicDocumentResult)
        XCTAssertFalse(value.canSubmitPayment)
    }
    func testAlreadyCancelledTaskDoesNotStartReadCashOrPayment() async {
        let p = PaymentLifetimeProbes(), held = PaymentLifetimeHeld<Bool>()
        let value = native(p)
        let work = Task {
            _ = try? await held.value()
            await value.resume(autoPrepareCash: true)
            await value.registerPayment()
        }
        await fulfillment(of: [held.entered], timeout: 2)
        work.cancel()
        held.resolve(true)
        await work.value
        hidden(value)
        XCTAssertEqual([p.sales.readCalls, p.cash.readCalls, p.cash.openCalls, p.payments.calls], [0, 0, 0, 0])
    }

    private func journalSetup(unavailable: Bool = false) -> (URL, SaleCommandOutcomeStore, PaymentLifetimeProbes) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        journalDirectories.append(directory)
        let store = SaleCommandOutcomeStore(directory: unavailable ? nil : directory, namespace: "server-test")
        let p = PaymentLifetimeProbes()
        p.sales.commandOutcomeStore = store
        return (directory, store, p)
    }
    @discardableResult
    private func journalCycle(_ store: SaleCommandOutcomeStore, completed: Bool = true,
        organization: String = "org_test", sale: String = "sale_test",
        command: SaleCommandOutcomeStore.Command = .edit) throws -> UUID {
        let owner = UUID()
        try store.begin(organizationId: organization, saleId: sale, owner: owner, command: command,
            idempotencyKey: .init(rawValue: "fixture-" + owner.uuidString))
        if completed { try store.complete(organizationId: organization, saleId: sale, owner: owner) }
        return owner
    }
    private func journalFile(_ directory: URL) throws -> URL {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        XCTAssertEqual(files.count, 1)
        return try XCTUnwrap(files.first)
    }
    private func journalPaymentResponse() -> PaymentResponse {
        PaymentResponse(payment: PaymentRecord(id: "payment_test", saleId: "sale_test", status: "registered",
            method: BusinessPaymentMethod.transfer.rawValue, amount: MoneyAmount(amount: "11.50")),
            sale: PaymentLifetimeFixture.sale(paymentStatus: "paid"))
    }
    func testJournalPaymentFreshEmptyReadPersistsCompletedPayment() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.canSubmitPayment)
        XCTAssertNil(value.paymentOutcomeReadMessage)
        await value.registerPayment()
        XCTAssertEqual(p.payments.calls, 1); XCTAssertNotNil(value.paymentResult)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        let record = try durableRecord(directory)
        XCTAssertEqual(record["completed"] as? Bool, true)
        XCTAssertEqual(try durableStates(directory), ["acknowledged"])
    }
    func testJournalPaymentCompletedBeforeReadAllowsPaymentAndAdvancesStamp() async throws {
        let (directory, store, p) = journalSetup(); try journalCycle(store)
        let file = try journalFile(directory), before = try Data(contentsOf: file), value = native(p)
        await transfer(value)
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.canSubmitPayment)
        await value.registerPayment()
        XCTAssertEqual(p.payments.calls, 1); XCTAssertNotNil(value.paymentResult)
        XCTAssertNotEqual(try Data(contentsOf: file), before)
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(try durableStates(directory), ["acknowledged"])
    }
    func testJournalPaymentPendingBeforeGetBlocksEveryModeAndAutomaticCash() async throws {
        for mode in PaymentRegisterMode.allCases {
            for command in [SaleCommandOutcomeStore.Command.confirm, .cancel, .edit] {
                let (directory, store, p) = journalSetup(); try journalCycle(store, completed: false, command: command)
                let file = try journalFile(directory), before = try Data(contentsOf: file), value = native(p)
                value.selectedMode = mode
                await value.resume(autoPrepareCash: true)
                value.reference = "REF"
                await value.submit(); await value.issueElectronicInvoiceAfterPayment()
                hidden(value); XCTAssertFalse(value.isAccessDenied)
                XCTAssertNotNil(value.paymentOutcomeReadMessage)
                XCTAssertEqual(p.sales.readCalls, 1)
                XCTAssertEqual([p.cash.readCalls, p.cash.openCalls, p.payments.calls, p.receivables.calls,
                    p.sales.updateCalls, p.documents.calls], [0, 0, 0, 0, 0, 0])
                XCTAssertEqual(try Data(contentsOf: file), before)
            }
        }
    }
    func testJournalPaymentMalformedUnknownFormatOrCommandCannotAuthorizeRead() async throws {
        for corruption in ["json", "format", "command", "scope"] {
            let (directory, store, p) = journalSetup(); try journalCycle(store)
            let file = try journalFile(directory)
            if corruption == "json" { try Data("invalid".utf8).write(to: file) }
            else {
                var record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
                if corruption == "format" { record["format"] = 99 }
                else { record[corruption] = "unknown-fixture" }
                try JSONSerialization.data(withJSONObject: record).write(to: file)
            }
            let before = try Data(contentsOf: file), value = native(p)
            await value.resume(autoPrepareCash: true)
            hidden(value); XCTAssertNotNil(value.paymentOutcomeReadMessage)
            XCTAssertEqual(p.sales.readCalls, 1); XCTAssertEqual(p.cash.openCalls, 0)
            XCTAssertFalse(value.isAccessDenied); XCTAssertEqual(try Data(contentsOf: file), before)
        }
    }
    func testJournalPaymentUnavailableStoreAllowsGetButNeverActions() async {
        let (_, _, p) = journalSetup(unavailable: true), value = native(p)
        await value.resume(autoPrepareCash: true)
        await value.registerPayment(); await value.createReceivable()
        hidden(value); XCTAssertNotNil(value.paymentOutcomeReadMessage)
        XCTAssertEqual(p.sales.readCalls, 1)
        XCTAssertEqual([p.cash.readCalls, p.cash.openCalls, p.payments.calls, p.receivables.calls], [0, 0, 0, 0])
    }
    func testJournalPaymentCompletedCycleAfterReadRequiresAnotherOwnGet() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        await transfer(value)
        XCTAssertTrue(value.canSubmitPayment)
        let generation = value.accessGeneration
        let owner = try journalCycle(store, completed: false)
        hidden(value)
        try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner)
        hidden(value); await value.registerPayment()
        XCTAssertEqual(p.payments.calls, 0); XCTAssertNotNil(value.paymentOutcomeReadMessage)
        await transfer(value)
        XCTAssertTrue(value.canSubmitPayment); XCTAssertNil(value.paymentOutcomeReadMessage)
        XCTAssertFalse(value.canPresentResult(from: generation)); XCTAssertEqual(p.sales.readCalls, 2)
    }
    func testJournalPaymentCompletedCycleDuringGetCannotPublishSameSale() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        p.sales.readHandler = { try self.journalCycle(store); return BusinessSaleDetailResponse(sale: p.sales.sale) }
        await value.load()
        hidden(value); XCTAssertEqual(value.amount, "")
        XCTAssertEqual(p.sales.readCalls, 1); XCTAssertEqual(p.cash.readCalls, 0)
        p.sales.readHandler = nil
        await transfer(value)
        XCTAssertTrue(value.canSubmitPayment); XCTAssertEqual(p.sales.readCalls, 2)
    }
    func testJournalPaymentPendingClaimDuringGetCannotPublishOrOpenCash() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        p.sales.readHandler = { try self.journalCycle(store, completed: false); return BusinessSaleDetailResponse(sale: p.sales.sale) }
        await value.resume(autoPrepareCash: true)
        hidden(value); XCTAssertEqual(p.cash.readCalls, 0); XCTAssertEqual(p.cash.openCalls, 0)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }
    func testJournalPaymentPendingCompletionDuringGetStillRequiresNewRead() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        let owner = try journalCycle(store, completed: false)
        p.sales.readHandler = {
            try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner)
            return BusinessSaleDetailResponse(sale: p.sales.sale)
        }
        await value.load(); hidden(value)
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        p.sales.readHandler = nil
        await transfer(value)
        XCTAssertTrue(value.canSubmitPayment); XCTAssertEqual(p.sales.readCalls, 2)
    }
    func testJournalPaymentUnrelatedSaleOrganizationAndNamespaceDoNotInvalidateRead() async throws {
        let (directory, store, p) = journalSetup(), value = native(p)
        await transfer(value)
        try journalCycle(store, completed: false, sale: "other_sale")
        try journalCycle(store, completed: false, organization: "other_org")
        let other = SaleCommandOutcomeStore(directory: directory, namespace: "other-server")
        try journalCycle(other, completed: false)
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.canSubmitPayment)
        await value.registerPayment(); XCTAssertNotNil(value.paymentResult)
        XCTAssertEqual(p.payments.calls, 1)
    }
    func testJournalPaymentDeletedCompletedStampDoesNotReviveOldRead() async throws {
        let (directory, store, p) = journalSetup(); try journalCycle(store)
        let value = native(p); await transfer(value)
        try FileManager.default.removeItem(at: journalFile(directory))
        hidden(value); await value.registerPayment(); XCTAssertEqual(p.payments.calls, 0)
        await transfer(value); XCTAssertTrue(value.canSubmitPayment)
    }
    func testJournalPaymentReconstructedStoreAndModelKeepPendingBlocked() async throws {
        let (directory, store, p) = journalSetup(); try journalCycle(store, completed: false)
        let first = native(p); await first.load(); hidden(first)
        p.sales.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "server-test")
        let second = native(p); await transfer(second); hidden(second)
        await second.registerPayment(); XCTAssertEqual(p.payments.calls, 0)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }
    func testJournalPaymentRepeatedReadsNeverResolvePendingRecord() async throws {
        let (directory, store, p) = journalSetup(); try journalCycle(store, completed: false)
        let file = try journalFile(directory), before = try Data(contentsOf: file), value = native(p)
        for _ in 0..<3 { await value.load(); hidden(value) }
        XCTAssertEqual(p.sales.readCalls, 3)
        XCTAssertEqual(try Data(contentsOf: file), before); XCTAssertEqual(p.payments.calls, 0)
    }
    func testJournalPaymentChangeDuringCashReadStopsAutomaticOpening() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        p.cash.readHandler = { try self.journalCycle(store); return CashCurrentSessionResponse(session: nil) }
        await value.resume(autoPrepareCash: true)
        hidden(value); XCTAssertEqual(p.cash.readCalls, 1); XCTAssertEqual(p.cash.openCalls, 0)
        XCTAssertFalse(value.isLoadingCash)
    }
    func testJournalPaymentClaimDuringAutomaticOpeningCannotPublishSession() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        p.cash.session = nil
        p.cash.openHandler = { try self.journalCycle(store, completed: false); return CashSessionResponse(session: PaymentLifetimeFixture.cash) }
        await value.resume(autoPrepareCash: true)
        hidden(value); XCTAssertEqual(p.cash.openCalls, 1); XCTAssertEqual(p.payments.calls, 0)
        XCTAssertFalse(value.hasPendingOperation); XCTAssertFalse(value.isLoadingCash)
    }
    func testJournalPaymentChangeDuringCustomerWriteStopsPaymentAndCredit() async throws {
        for mode in [PaymentRegisterMode.transfer, .credit] {
            let (directory, _, p) = journalSetup(), value = native(p)
            value.selectedMode = mode; await value.load(); value.reference = "REF"
            value.selectCustomer(PaymentLifetimeFixture.customer, generation: value.accessGeneration)
            XCTAssertEqual(value.selectedCustomer?.id, "other_customer")
            XCTAssertTrue(mode == .credit ? value.canCreateReceivable : value.canSubmitPayment)
            p.sales.updateHandler = {
                try self.durableReplaceOwner(directory)
                return QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: "other_customer"))
            }
            await value.submit()
            hidden(value); XCTAssertEqual(p.sales.updateCalls, 1)
            XCTAssertEqual([p.payments.calls, p.receivables.calls, p.documents.calls], [0, 0, 0])
        }
    }
    func testJournalPaymentChangeDuringPaymentSuppressesReceiptAndAutomaticInvoice() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value); XCTAssertTrue(value.canSubmitPaymentAndIssueElectronicDocument)
        p.payments.handler = { try self.durableReplaceOwner(directory); return self.journalPaymentResponse() }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        hidden(value); XCTAssertEqual(p.payments.calls, 1); XCTAssertEqual(p.documents.calls, 0)
        XCTAssertFalse(value.shouldPropagateSaleUpdateToParent)
    }
    func testJournalPaymentChangeDuringCreditSuppressesReceivableResult() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        value.selectedMode = .credit; await value.load(); XCTAssertTrue(value.canCreateReceivable)
        p.receivables.handler = { try self.durableReplaceOwner(directory); return ReceivableResponse(receivable: PaymentLifetimeFixture.receivable) }
        await value.createReceivable()
        hidden(value); XCTAssertEqual(p.receivables.calls, 1); XCTAssertFalse(value.hasPendingOperation)
    }
    func testJournalPaymentChangeDuringDocumentSuppressesLateInvoiceAndPaymentReceipt() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value); XCTAssertTrue(value.canSubmitPaymentAndIssueElectronicDocument)
        p.documents.handler = { try self.durableReplaceOwner(directory); return PaymentLifetimeFixture.documentResponse }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        hidden(value); XCTAssertEqual([p.payments.calls, p.documents.calls], [1, 1])
        XCTAssertFalse(value.shouldPropagateSaleUpdateToParent)
    }
    func testJournalPaymentChangedStampBlocksCustomerAndDocumentCallbacks() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        await transfer(value); let generation = value.accessGeneration
        try journalCycle(store)
        value.selectCustomer(PaymentLifetimeFixture.customer, generation: generation)
        XCTAssertFalse(value.applyDocumentSaleUpdate(PaymentLifetimeFixture.sale(), generation: generation))
        XCTAssertFalse(value.canPresentResult(from: generation)); hidden(value)
        XCTAssertEqual(p.sales.updateCalls, 0)
    }
    func testJournalPaymentChangedStampRetiresChildAuthorityWithoutPropagatingOldDenial() async throws {
        let (_, store, p) = journalSetup()
        var callbacks = 0
        let value = native(p, denied: { _ in callbacks += 1 })
        await transfer(value)
        let cash = value.makeCashDashboardViewModel()
        try journalCycle(store)
        cash.recordAccessFailure(forbidden)
        XCTAssertEqual(callbacks, 0); XCTAssertFalse(value.isAccessDenied)
        await transfer(value); XCTAssertTrue(value.hasAuthorizedRead)
        cash.recordAccessFailure(forbidden)
        XCTAssertEqual(callbacks, 0); XCTAssertTrue(value.hasAuthorizedRead)
    }
    func testJournalPaymentChangedStampPreventsFollowUpDraftRestoration() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        await transfer(value); value.amount = "5.00"
        value.selectCustomer(PaymentLifetimeFixture.customer, generation: value.accessGeneration)
        let generation = value.accessGeneration
        try journalCycle(store)
        await value.finishFollowUp(generation: generation, preserveCustomerDraft: true)
        hidden(value); XCTAssertEqual(p.sales.readCalls, 1)
        await transfer(value)
        XCTAssertEqual(value.amount, "11.50"); XCTAssertNil(value.selectedCustomer)
        XCTAssertTrue(value.hasAuthorizedRead)
    }
    func testJournalPaymentPendingRecordDoesNotBypassMissingPermissions() async throws {
        let (_, store, p) = journalSetup(); try journalCycle(store, completed: false)
        let value = native(p, permissions: [])
        await value.resume(autoPrepareCash: true)
        hidden(value); XCTAssertTrue(value.isAccessDenied); XCTAssertNil(value.paymentOutcomeReadMessage)
        XCTAssertEqual(p.sales.readCalls, 0); XCTAssertEqual(p.cash.openCalls, 0)
    }
    func testJournalPaymentCompletedRecordDoesNotAcceptForeignSaleReply() async throws {
        for sale in [PaymentLifetimeFixture.sale(id: "foreign"), PaymentLifetimeFixture.sale(organization: "foreign"),
                     PaymentLifetimeFixture.sale(branch: "foreign"), PaymentLifetimeFixture.sale(activity: "foreign")] {
            let (_, store, p) = journalSetup(); try journalCycle(store)
            p.sales.sale = sale
            let value = native(p); await value.load(); hidden(value)
            XCTAssertEqual(p.sales.readCalls, 1); XCTAssertEqual(p.cash.readCalls, 0)
        }
    }
    func testJournalPaymentCancelledHeldReadPreservesRecordAndCannotPublish() async throws {
        let (directory, store, p) = journalSetup(); try journalCycle(store)
        let file = try journalFile(directory), before = try Data(contentsOf: file)
        let held = PaymentLifetimeHeld<BusinessSaleDetailResponse>(), value = native(p)
        p.sales.readHandler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(BusinessSaleDetailResponse(sale: p.sales.sale)); await task.value
        hidden(value); XCTAssertEqual(try Data(contentsOf: file), before)
    }
    func testJournalPaymentSuspendResumeNeedsFreshReadAndKeepsPendingBlocked() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        await transfer(value); let old = value.accessGeneration
        value.suspend(); try journalCycle(store, completed: false)
        await value.resume(); hidden(value)
        XCTAssertFalse(value.canPresentResult(from: old)); XCTAssertEqual(p.sales.readCalls, 2)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }
    func testJournalPaymentLegacyModelKeepsPriorBehaviorWithStorePresent() async throws {
        let (directory, store, p) = journalSetup(); try journalCycle(store, completed: false)
        let file = try journalFile(directory), before = try Data(contentsOf: file), value = legacy(p)
        await transfer(value)
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.canSubmitPayment)
        XCTAssertNil(value.paymentOutcomeReadMessage)
        await value.registerPayment(); XCTAssertEqual(p.payments.calls, 1)
        XCTAssertEqual(try Data(contentsOf: file), before)
    }
    func testJournalPaymentNativeWithoutStoreKeepsOwnedReadAndPayment() async {
        let p = PaymentLifetimeProbes(), value = native(p)
        await transfer(value)
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.canSubmitPayment)
        XCTAssertNil(value.paymentOutcomeReadMessage)
        await value.registerPayment(); XCTAssertEqual(p.payments.calls, 1); XCTAssertNotNil(value.paymentResult)
    }
    func testJournalPaymentOtherStoreInstanceInvalidatesOriginalReaders() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let other = SaleCommandOutcomeStore(directory: directory, namespace: "server-test")
        try journalCycle(other)
        hidden(value); await value.registerPayment(); XCTAssertEqual(p.payments.calls, 0)
        await transfer(value); XCTAssertTrue(value.canSubmitPayment)
    }
    func testJournalPaymentNativeCopyNeverInheritsOutcomeReadStamp() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        await transfer(value); XCTAssertTrue(value.hasAuthorizedRead)
        let copied = value.makeNativePaymentModel(); hidden(copied)
        try journalCycle(store, completed: false)
        await copied.load(); hidden(copied); hidden(value)
        XCTAssertEqual(p.sales.readCalls, 2); XCTAssertEqual(p.payments.calls, 0)
    }
    private func confirmationNoWrites(_ p: PaymentLifetimeProbes, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(p.sales.updateCalls, 0, file: file, line: line)
        XCTAssertEqual(p.payments.calls, 0, file: file, line: line)
        XCTAssertEqual(p.receivables.calls, 0, file: file, line: line)
        XCTAssertEqual(p.documents.calls, 0, file: file, line: line)
        XCTAssertEqual(p.cash.openCalls, 0, file: file, line: line)
    }
    private func confirmationFieldMutations() -> [@MainActor (PaymentRegisterViewModel) -> Void] {
        [ { $0.amount = "8.00" }, { $0.reference = "OTHER-REF" }, { $0.note = "Otra nota" },
          { $0.customerId = "other_customer" }, { $0.useDueDate.toggle() },
          { $0.dueDate = $0.dueDate.addingTimeInterval(86_400) } ]
    }
    func testConfirmationPreparationDoesNotReadOrWriteAndFreezesDisplayedText() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        let message = confirmation.message, title = confirmation.title, button = confirmation.buttonTitle
        XCTAssertTrue(value.canSubmitConfirmation(confirmation)); XCTAssertTrue(message.contains("11.50"))
        XCTAssertTrue(message.contains("REF-TEST")); XCTAssertEqual(confirmation.mode, .transfer)
        value.amount = "8.00"; value.reference = "OTHER-REF"
        XCTAssertEqual(confirmation.message, message); XCTAssertEqual(confirmation.title, title)
        XCTAssertEqual(confirmation.buttonTitle, button); XCTAssertFalse(value.canSubmitConfirmation(confirmation))
        XCTAssertEqual(p.sales.readCalls, 1); confirmationNoWrites(p)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
    func testConfirmationMatchingCashTransferAndCardDispatchExactPaymentOnce() async throws {
        for mode in [PaymentRegisterMode.cash, .transfer, .card] {
            let (_, _, p) = journalSetup(), value = native(p)
            value.selectedMode = mode; await value.load(); value.reference = "REF-TEST"; value.note = "Nota original"
            let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
            await value.submit(confirmation)
            XCTAssertEqual(p.payments.calls, 1); XCTAssertNotNil(value.paymentResult)
            XCTAssertEqual(p.payments.request?.method, mode.paymentMethod?.rawValue)
            XCTAssertEqual(p.payments.request?.saleId, "sale_test")
            XCTAssertEqual(p.payments.request?.amount, "11.50")
            XCTAssertEqual(p.payments.request?.reference, "REF-TEST"); XCTAssertEqual(p.payments.request?.note, "Nota original")
            XCTAssertEqual(p.payments.request?.cashSessionId, mode == .cash ? "cash_test" : nil)
            XCTAssertEqual(p.documents.calls, 0); XCTAssertFalse(value.canSubmitConfirmation(confirmation))
            await value.submit(confirmation); XCTAssertEqual(p.payments.calls, 1)
        }
    }
    func testConfirmationCreditPreservesCustomerAmountDueDateAndNote() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        value.selectedMode = .credit; await value.load()
        let due = Date(timeIntervalSince1970: 1_900_000_000)
        value.useDueDate = true; value.dueDate = due; value.note = "Crédito acordado"
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        XCTAssertEqual(confirmation.mode, .credit); XCTAssertFalse(confirmation.issueElectronicDocumentAfterPayment)
        await value.submit(confirmation)
        XCTAssertEqual(p.receivables.calls, 1); XCTAssertNotNil(value.receivableResult)
        XCTAssertEqual(p.receivables.request?.customerId, "customer_test")
        XCTAssertEqual(p.receivables.request?.saleId, "sale_test")
        XCTAssertEqual(p.receivables.request?.amount, "11.50"); XCTAssertEqual(p.receivables.request?.dueDate, due)
        XCTAssertEqual(p.receivables.request?.note, "Crédito acordado")
        XCTAssertEqual([p.payments.calls, p.documents.calls], [0, 0])
    }
    func testConfirmationPaymentAndInvoiceExecutesTheConfirmedChoice() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation(issueElectronicDocumentAfterPayment: true))
        XCTAssertTrue(confirmation.issueElectronicDocumentAfterPayment)
        XCTAssertTrue(confirmation.message.contains("factura electrónica"))
        await value.submit(confirmation)
        XCTAssertEqual([p.payments.calls, p.documents.calls], [1, 1])
        XCTAssertNotNil(value.paymentResult); XCTAssertNotNil(value.electronicDocumentResult)
    }
    func testConfirmationPlainPaymentNeverAddsAnEligibleInvoice() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); XCTAssertTrue(value.canSubmitPaymentAndIssueElectronicDocument)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        XCTAssertFalse(confirmation.issueElectronicDocumentAfterPayment)
        await value.submit(confirmation)
        XCTAssertEqual(p.payments.calls, 1); XCTAssertEqual(p.documents.calls, 0)
    }
    func testConfirmationSelectedCustomerCanBePersistedBeforeItsPayment() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        value.selectCustomer(PaymentLifetimeFixture.customer, generation: value.accessGeneration)
        p.payments.handler = {
            PaymentResponse(payment: PaymentRecord(id: "payment_test", saleId: "sale_test", status: "registered",
                method: BusinessPaymentMethod.transfer.rawValue, amount: MoneyAmount(amount: "11.50")),
                sale: PaymentLifetimeFixture.sale(customerId: "other_customer", paymentStatus: "paid"))
        }
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        confirmationNoWrites(p)
        await value.submit(confirmation)
        XCTAssertEqual(p.sales.updateCalls, 1); XCTAssertEqual(p.payments.calls, 1)
        XCTAssertEqual(value.sale?.customerId, "other_customer"); XCTAssertNotNil(value.paymentResult)
    }
    func testConfirmationAnyFormFieldChangeRejectsBeforeFirstWrite() async throws {
        for mutate in confirmationFieldMutations() {
            let (_, _, p) = journalSetup(), value = native(p)
            await transfer(value)
            let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
            mutate(value)
            XCTAssertFalse(value.canSubmitConfirmation(confirmation))
            await value.submit(confirmation); confirmationNoWrites(p)
        }
    }
    func testConfirmationModeChangeCannotSwitchPaymentToCredit() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        value.selectedMode = .credit
        XCTAssertTrue(value.canCreateReceivable)
        await value.submit(confirmation); confirmationNoWrites(p)
    }
    func testConfirmationSelectedCustomerChangeRejectsBeforeCustomerWrite() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        value.selectCustomer(PaymentLifetimeFixture.customer, generation: value.accessGeneration)
        XCTAssertTrue(value.canSubmitPayment)
        await value.submit(confirmation); confirmationNoWrites(p)
    }
    func testConfirmationChangedSaleReplyCannotUsePriorConfirmation() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        XCTAssertTrue(value.applyDocumentSaleUpdate(PaymentLifetimeFixture.sale(total: "15.00"), generation: value.accessGeneration))
        XCTAssertTrue(value.hasAuthorizedRead)
        await value.submit(confirmation); confirmationNoWrites(p)
    }
    func testConfirmationCashRefreshRequiresNewConfirmationEvenForSameSession() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await value.load()
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        let before = value.currentCashSession
        _ = await value.refreshForSelectedMode()
        XCTAssertEqual(value.currentCashSession, before); XCTAssertTrue(value.canSubmitPayment)
        await value.submit(confirmation); confirmationNoWrites(p)
        let refreshed = try XCTUnwrap(value.prepareSubmissionConfirmation())
        await value.submit(refreshed); XCTAssertEqual(p.payments.calls, 1)
    }
    func testConfirmationOwnGetRetiresOldIntentEvenWhenSaleIsIdentical() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        await transfer(value)
        XCTAssertTrue(value.canSubmitPayment); XCTAssertEqual(p.sales.readCalls, 2)
        await value.submit(confirmation); confirmationNoWrites(p)
    }
    func testConfirmationSuspendAndResumeCannotRevivePriorIntent() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        value.suspend(); await value.resume(); value.reference = "REF-TEST"
        XCTAssertTrue(value.canSubmitPayment)
        await value.submit(confirmation); confirmationNoWrites(p)
    }
    func testConfirmationParentRetirementRejectsQueuedIntent() async throws {
        let (_, _, p) = journalSetup()
        var current = true
        let value = native(p, context: { current })
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        current = false
        await value.submit(confirmation); confirmationNoWrites(p)
        XCTAssertFalse(value.canSubmitConfirmation(confirmation))
    }
    func testConfirmationAccessDenialCannotBeBypassedByPreparedIntent() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        value.recordAccessFailure(forbidden)
        await value.submit(confirmation); confirmationNoWrites(p)
        XCTAssertTrue(value.isAccessDenied)
    }
    func testConfirmationPendingOrCompletedJournalChangeRequiresFreshReadAndIntent() async throws {
        for completed in [false, true] {
            let (_, store, p) = journalSetup(), value = native(p)
            await transfer(value)
            let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
            try journalCycle(store, completed: completed)
            await value.submit(confirmation); confirmationNoWrites(p)
            XCTAssertNil(value.prepareSubmissionConfirmation())
            if completed {
                await transfer(value)
                await value.submit(confirmation); confirmationNoWrites(p)
                XCTAssertNotNil(value.prepareSubmissionConfirmation())
            }
        }
    }
    func testConfirmationCannotBePreparedWithoutOwnedReadPermissionsOrRequiredCash() async {
        let (_, _, p) = journalSetup(), value = native(p)
        XCTAssertNil(value.prepareSubmissionConfirmation())
        p.cash.session = nil; await value.load()
        XCTAssertNil(value.prepareSubmissionConfirmation())
        let denied = native(p, permissions: []); await denied.load()
        XCTAssertNil(denied.prepareSubmissionConfirmation()); confirmationNoWrites(p)
    }
    func testConfirmationCannotTransferToAnotherNativeModelWithSameSaleAndGeneration() async throws {
        let (_, _, p) = journalSetup(), first = native(p), second = native(p)
        await transfer(first); await transfer(second)
        let a = try XCTUnwrap(first.prepareSubmissionConfirmation())
        let b = try XCTUnwrap(second.prepareSubmissionConfirmation())
        XCTAssertEqual(first.accessGeneration, second.accessGeneration)
        await second.submit(a); confirmationNoWrites(p)
        XCTAssertTrue(second.canSubmitConfirmation(b))
        await second.submit(b); XCTAssertEqual(p.payments.calls, 1)
    }
    func testConfirmationReplacementRejectsOldIntentWithoutCancellingNewOne() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let old = try XCTUnwrap(value.prepareSubmissionConfirmation())
        let current = try XCTUnwrap(value.prepareSubmissionConfirmation())
        XCTAssertNotEqual(old.id, current.id)
        value.discardSubmissionConfirmation(old)
        await value.submit(old); confirmationNoWrites(p)
        XCTAssertTrue(value.canSubmitConfirmation(current))
        await value.submit(current); XCTAssertEqual(p.payments.calls, 1)
    }
    func testConfirmationDuplicateWhileRequestIsHeldSendsExactlyOnePayment() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let held = PaymentLifetimeHeld<PaymentResponse>()
        p.payments.handler = { try await held.value() }
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        let task = Task { await value.submit(confirmation) }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertEqual(p.payments.calls, 1)
        await value.submit(confirmation); XCTAssertEqual(p.payments.calls, 1)
        held.resolve(journalPaymentResponse()); await task.value
        await value.submit(confirmation); XCTAssertEqual(p.payments.calls, 1)
        XCTAssertNotNil(value.paymentResult)
    }
    func testConfirmationQueuedTaskCannotReadAnEditedDraftAtDispatch() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        let held = PaymentLifetimeHeld<Void>()
        let task = Task { try? await held.value(); await value.submit(confirmation) }
        await fulfillment(of: [held.entered], timeout: 2)
        value.amount = "8.00"
        held.resolve(()); await task.value
        confirmationNoWrites(p)
    }
    func testConfirmationCancelledTaskCannotDispatchThePreparedChoice() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        let held = PaymentLifetimeHeld<Void>()
        let task = Task { try? await held.value(); await value.submit(confirmation) }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(()); await task.value
        confirmationNoWrites(p)
        XCTAssertFalse(value.canSubmitConfirmation(confirmation))
    }
    func testConfirmationUnavailableOrCorruptJournalCannotProduceAnIntent() async throws {
        let (_, _, unavailable) = journalSetup(unavailable: true), blocked = native(unavailable)
        await transfer(blocked); XCTAssertNil(blocked.prepareSubmissionConfirmation()); confirmationNoWrites(unavailable)
        let (directory, store, p) = journalSetup(); try journalCycle(store)
        try Data("invalid".utf8).write(to: journalFile(directory))
        let value = native(p); await transfer(value)
        XCTAssertNil(value.prepareSubmissionConfirmation()); confirmationNoWrites(p)
    }
    func testConfirmationConsumedBeforeTimeoutRemainsBlockedAfterOwnGet() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        p.payments.handler = { throw URLError(.timedOut) }
        await value.submit(confirmation)
        XCTAssertEqual(p.payments.calls, 1); XCTAssertFalse(value.hasAuthorizedRead)
        p.payments.handler = nil
        await transfer(value)
        hidden(value)
        XCTAssertNil(value.prepareSubmissionConfirmation())
        await value.submit(confirmation); XCTAssertEqual(p.payments.calls, 1)
        XCTAssertNil(value.paymentResult)
    }
    func testConfirmationIdenticalFormAssignmentsDoNotInvalidateTheChoice() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        let saved = (value.amount, value.reference, value.note, value.customerId, value.dueDate, value.useDueDate, value.selectedMode)
        value.amount = saved.0; value.reference = saved.1; value.note = saved.2; value.customerId = saved.3
        value.dueDate = saved.4; value.useDueDate = saved.5; value.selectedMode = saved.6
        XCTAssertTrue(value.canSubmitConfirmation(confirmation))
        await value.submit(confirmation); XCTAssertEqual(p.payments.calls, 1)
    }
    func testConfirmationChangedThenRestoredFormCannotReviveOldChoice() async throws {
        for mutate in confirmationFieldMutations() {
            let (_, _, p) = journalSetup(), value = native(p)
            await transfer(value)
            let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
            let saved = (value.amount, value.reference, value.note, value.customerId, value.dueDate, value.useDueDate)
            mutate(value)
            value.amount = saved.0; value.reference = saved.1; value.note = saved.2; value.customerId = saved.3
            value.dueDate = saved.4; value.useDueDate = saved.5
            XCTAssertTrue(value.canSubmitPayment)
            await value.submit(confirmation); confirmationNoWrites(p)
        }
    }
    func testConfirmationCannotBeCoercedToOtherCommandOrInvoiceChoice() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let payment = try XCTUnwrap(value.prepareSubmissionConfirmation())
        await value.createReceivable(confirmation: payment)
        await value.registerPayment(issueElectronicDocumentAfterPayment: true, confirmation: payment)
        confirmationNoWrites(p)
        value.selectedMode = .credit
        let credit = try XCTUnwrap(value.prepareSubmissionConfirmation())
        XCTAssertNil(value.prepareSubmissionConfirmation(issueElectronicDocumentAfterPayment: true))
        await value.registerPayment(confirmation: credit); confirmationNoWrites(p)
    }
    func testConfirmationLegacyAndNativeDirectCallsRetainExistingBehavior() async {
        for useNative in [false, true] {
            let p = PaymentLifetimeProbes(), value = useNative ? native(p) : legacy(p)
            await transfer(value)
            if !useNative { XCTAssertNil(value.prepareSubmissionConfirmation()) }
            await value.registerPayment()
            XCTAssertEqual(p.payments.calls, 1); XCTAssertNotNil(value.paymentResult)
        }
    }
    func testConfirmationCannotPrepareAnotherIntentWhilePhysicalRequestIsPending() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let held = PaymentLifetimeHeld<PaymentResponse>()
        p.payments.handler = { try await held.value() }
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        let task = Task { await value.submit(confirmation) }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(value.hasPendingOperation); XCTAssertNil(value.prepareSubmissionConfirmation())
        held.resolve(journalPaymentResponse()); await task.value
        XCTAssertEqual(p.payments.calls, 1); XCTAssertNotNil(value.paymentResult)
    }
    func testConfirmationExplicitCancelRequiresNewChoiceAndCannotBeRevived() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        let cancelled = try XCTUnwrap(value.prepareSubmissionConfirmation())
        value.discardSubmissionConfirmation(cancelled)
        await value.submit(cancelled); confirmationNoWrites(p)
        let replacement = try XCTUnwrap(value.prepareSubmissionConfirmation())
        XCTAssertNotEqual(replacement.id, cancelled.id)
        await value.submit(replacement); XCTAssertEqual(p.payments.calls, 1)
    }
    private func sequenceReceipt(customer: String? = "customer_test", mode: PaymentRegisterMode = .transfer,
        amount: String = "11.50", currency: String = "USD", sale: BusinessSale? = nil,
        omitSale: Bool = false) -> PaymentResponse {
        PaymentResponse(payment: PaymentRecord(id: "payment_test", saleId: "sale_test", status: "registered",
            method: mode.paymentMethod?.rawValue ?? "INVALID", amount: MoneyAmount(amount: amount, currency: currency)),
            sale: omitSale ? nil : (sale ?? PaymentLifetimeFixture.sale(customerId: customer, paymentStatus: "paid")),
            cashSession: mode == .cash ? PaymentLifetimeFixture.cash : nil,
            cashMovement: mode == .cash ? PaymentLifetimeFixture.movement : nil)
    }
    private func sequenceSelectCustomer(_ value: PaymentRegisterViewModel) {
        value.selectCustomer(PaymentLifetimeFixture.customer, generation: value.accessGeneration)
    }
    private func sequenceChangedItemsSale(customer: String = "other_customer", paid: Bool = false) -> BusinessSale {
        let sale = PaymentLifetimeFixture.sale(customerId: customer, paymentStatus: paid ? "paid" : "unpaid")
        return BusinessSale(id: sale.id, organizationId: sale.organizationId, branchId: sale.branchId,
            activityId: sale.activityId, customerId: customer, status: sale.status,
            paymentStatus: sale.paymentStatus, documentStatus: sale.documentStatus, totals: sale.totals,
            items: [BusinessSaleItem(id: "different_item", name: "Otro producto", quantity: "1")])
    }
    func testSequencePaymentKeepsMethodCashAmountAndTextsAcrossCustomerAwait() async throws {
        for mode in [PaymentRegisterMode.cash, .transfer, .card] {
            let (_, _, p) = journalSetup(), value = native(p), held = PaymentLifetimeHeld<QuickSaleResponse>()
            value.selectedMode = mode; await value.load(); value.reference = "ORIGINAL"; value.note = "Nota original"
            sequenceSelectCustomer(value)
            p.sales.updateHandler = { try await held.value() }
            p.payments.handler = { self.sequenceReceipt(customer: "other_customer", mode: mode) }
            let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
            let task = Task { await value.submit(confirmation) }
            await fulfillment(of: [held.entered], timeout: 2)
            value.selectedMode = .credit; value.amount = "99.00"; value.reference = "CAMBIADA"; value.note = "Otra nota"
            value.customerId = "foreign_customer"
            held.resolve(QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: "other_customer")))
            await task.value
            XCTAssertEqual(p.payments.request?.method, mode.paymentMethod?.rawValue)
            XCTAssertEqual(p.payments.request?.cashSessionId, mode == .cash ? "cash_test" : nil)
            XCTAssertEqual(p.payments.request?.amount, "11.50"); XCTAssertEqual(p.payments.request?.reference, "ORIGINAL")
            XCTAssertEqual(p.payments.request?.note, "Nota original"); XCTAssertEqual(value.lastSubmittedMode, mode)
            XCTAssertNotNil(value.paymentResult); XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.receivables.calls], [1, 1, 0])
        }
    }
    func testSequenceCreditKeepsPersistedCustomerDueDateAndNoteAcrossCustomerAwait() async throws {
        let (_, _, p) = journalSetup(), value = native(p), held = PaymentLifetimeHeld<QuickSaleResponse>()
        value.selectedMode = .credit; await value.load(); sequenceSelectCustomer(value)
        let due = Date(timeIntervalSince1970: 1_900_000_000)
        value.useDueDate = true; value.dueDate = due; value.note = "Acuerdo original"
        p.sales.updateHandler = { try await held.value() }
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        let task = Task { await value.submit(confirmation) }
        await fulfillment(of: [held.entered], timeout: 2)
        value.customerId = "foreign_customer"; value.amount = "99.00"; value.useDueDate = false
        value.dueDate = due.addingTimeInterval(86_400); value.note = "Otro acuerdo"; value.selectedMode = .cash
        held.resolve(QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: "other_customer")))
        await task.value
        XCTAssertEqual(p.receivables.request?.customerId, "other_customer"); XCTAssertEqual(p.receivables.request?.amount, "11.50")
        XCTAssertEqual(p.receivables.request?.dueDate, due); XCTAssertEqual(p.receivables.request?.note, "Acuerdo original")
        XCTAssertEqual(value.receivableResult?.customerId, "other_customer"); XCTAssertEqual(value.lastSubmittedMode, .credit)
        XCTAssertEqual([p.sales.updateCalls, p.receivables.calls, p.payments.calls, p.documents.calls], [1, 1, 0, 0])
    }
    func testSequenceCreditReceiptUsesFrozenCustomerDuringItsOwnAwait() async {
        let (_, _, p) = journalSetup(), value = native(p), held = PaymentLifetimeHeld<ReceivableResponse>()
        value.selectedMode = .credit; await value.load()
        p.receivables.handler = { try await held.value() }
        let task = Task { await value.createReceivable() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.customerId = "foreign_customer"; value.selectedMode = .transfer
        held.resolve(ReceivableResponse(receivable: PaymentLifetimeFixture.receivable)); await task.value
        XCTAssertNotNil(value.receivableResult); XCTAssertEqual(value.lastSubmittedMode, .credit)
        XCTAssertEqual(p.receivables.request?.customerId, "customer_test"); XCTAssertFalse(value.hasPendingOperation)
    }
    func testSequenceCreditReceiptMatchingOnlyChangedDraftIsRejected() async {
        let (_, _, p) = journalSetup(), value = native(p), held = PaymentLifetimeHeld<ReceivableResponse>()
        value.selectedMode = .credit; await value.load()
        p.receivables.handler = { try await held.value() }
        let task = Task { await value.createReceivable() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.customerId = "foreign_customer"
        held.resolve(ReceivableResponse(receivable: ReceivableRecord(id: "credit_test", saleId: "sale_test",
            customerId: "foreign_customer", status: "open", amount: MoneyAmount(amount: "11.50"))))
        await task.value; hidden(value)
        XCTAssertEqual(p.receivables.calls, 1); XCTAssertFalse(value.hasPendingOperation)
    }
    func testSequenceWrongCustomerUpdateCannotContinueToPaymentOrInvoice() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.sales.updateHandler = { QuickSaleResponse(sale: PaymentLifetimeFixture.sale()) }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        hidden(value); XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 0, 0])
    }
    func testSequenceWrongCustomerUpdateCannotContinueToCredit() async {
        let (_, _, p) = journalSetup(), value = native(p)
        value.selectedMode = .credit; await value.load(); sequenceSelectCustomer(value)
        p.sales.updateHandler = { QuickSaleResponse(sale: PaymentLifetimeFixture.sale()) }
        await value.createReceivable(); hidden(value)
        XCTAssertEqual([p.sales.updateCalls, p.receivables.calls], [1, 0])
    }
    func testSequenceCustomerUpdateChangingTotalsStopsCollection() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.sales.updateHandler = { QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: "other_customer", total: "21.50")) }
        await value.registerPayment(); hidden(value)
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls], [1, 0])
    }
    func testSequenceCustomerUpdateChangingItemsStopsCollection() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.sales.updateHandler = { QuickSaleResponse(sale: self.sequenceChangedItemsSale()) }
        await value.registerPayment(); hidden(value); XCTAssertEqual(p.payments.calls, 0)
    }
    func testSequenceCustomerUpdateChangingPaymentStatusStopsCollection() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.sales.updateHandler = { QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: "other_customer", paymentStatus: "paid")) }
        await value.registerPayment(); hidden(value); XCTAssertEqual(p.payments.calls, 0)
    }
    func testSequenceCustomerUpdateChangingDocumentStopsCollectionAndInvoice() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.sales.updateHandler = { QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: "other_customer")
            .replacingElectronicDocument(PaymentLifetimeFixture.document)) }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true); hidden(value)
        XCTAssertEqual([p.payments.calls, p.documents.calls], [0, 0])
    }
    func testSequencePaymentReceiptWithWrongMethodStopsInvoice() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        p.payments.handler = { self.sequenceReceipt(mode: .card) }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true); hidden(value)
        XCTAssertEqual([p.payments.calls, p.documents.calls], [1, 0])
    }
    func testSequencePaymentReceiptWithWrongAmountCurrencyOrMalformedAmountStopsInvoice() async {
        for (amount, currency) in [("99.00", "USD"), ("11.50", "EUR"), ("11.50junk", "USD"), ("0", "USD")] {
            let (_, _, p) = journalSetup(), value = native(p)
            await transfer(value)
            p.payments.handler = { self.sequenceReceipt(amount: amount, currency: currency) }
            await value.registerPayment(issueElectronicDocumentAfterPayment: true); hidden(value)
            XCTAssertEqual([p.payments.calls, p.documents.calls], [1, 0])
        }
    }
    func testSequenceEquivalentPaymentDecimalRepresentationRemainsAccepted() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        p.payments.handler = { self.sequenceReceipt(amount: "11.500") }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        XCTAssertNotNil(value.paymentResult); XCTAssertNotNil(value.electronicDocumentResult)
        XCTAssertEqual([p.payments.calls, p.documents.calls], [1, 1])
    }
    func testSequencePaymentSaleCannotChangeExpectedCustomerBeforeInvoice() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.payments.handler = { self.sequenceReceipt(customer: "foreign_customer") }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true); hidden(value)
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 1, 0])
    }
    func testSequencePaymentSaleWithChangedFinancialContentStopsInvoice() async {
        let replies = [PaymentLifetimeFixture.sale(paymentStatus: "paid", total: "21.50"),
            sequenceChangedItemsSale(customer: "customer_test", paid: true)]
        for sale in replies {
            let (_, _, p) = journalSetup(), value = native(p)
            await transfer(value); p.payments.handler = { self.sequenceReceipt(sale: sale) }
            await value.registerPayment(issueElectronicDocumentAfterPayment: true); hidden(value)
            XCTAssertEqual(p.documents.calls, 0)
        }
    }
    func testSequencePaymentWithoutOptionalSaleUsesItsValidatedLocalSaleForInvoice() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.payments.handler = { self.sequenceReceipt(customer: "other_customer", omitSale: true) }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        XCTAssertEqual(value.sale?.customerId, "other_customer"); XCTAssertNotNil(value.electronicDocumentResult)
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 1, 1])
    }
    func testSequenceInvoiceKeepsBoundContextAndChoiceAcrossPaymentAwait() async throws {
        let (_, _, p) = journalSetup(), value = native(p), held = PaymentLifetimeHeld<PaymentResponse>()
        await transfer(value)
        p.payments.handler = { try await held.value() }
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation(issueElectronicDocumentAfterPayment: true))
        let task = Task { await value.submit(confirmation) }
        await fulfillment(of: [held.entered], timeout: 2)
        value.selectedMode = .credit; value.customerId = ""; value.amount = "99.00"; value.note = "Cambio tardío"
        held.resolve(sequenceReceipt()); await task.value
        XCTAssertEqual(p.documents.documentScope, ["org_test", "sale_test", "branch_test", "activity_test"])
        XCTAssertEqual(p.documents.documentRevisions, PaymentLifetimeFixture.revisions)
        XCTAssertNotNil(p.documents.documentKey); XCTAssertNotNil(value.electronicDocumentResult)
        XCTAssertEqual(value.lastSubmittedMode, .transfer); XCTAssertEqual(p.receivables.calls, 0)
    }
    func testSequencePlainPaymentCannotGainInvoiceDuringCustomerAwait() async {
        let (_, _, p) = journalSetup(), value = native(p), held = PaymentLifetimeHeld<QuickSaleResponse>()
        await transfer(value); sequenceSelectCustomer(value)
        p.sales.updateHandler = { try await held.value() }
        p.payments.handler = { self.sequenceReceipt(customer: "other_customer") }
        let task = Task { await value.registerPayment() }
        await fulfillment(of: [held.entered], timeout: 2)
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        held.resolve(QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: "other_customer"))); await task.value
        XCTAssertNotNil(value.paymentResult); XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 1, 0])
    }
    func testSequenceInvoiceFailureDoesNotResendEarlierSuccessfulSteps() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.payments.handler = { self.sequenceReceipt(customer: "other_customer") }; p.documents.failure = offline
        await value.registerPayment(issueElectronicDocumentAfterPayment: true); hidden(value)
        await value.registerPayment(issueElectronicDocumentAfterPayment: true); await value.issueElectronicInvoiceAfterPayment()
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 1, 1])
        XCTAssertFalse(value.hasPendingOperation)
    }
    func testSequenceCustomerFailureStopsAllRemainingStepsWithoutRetry() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value); p.sales.updateFailure = offline
        await value.registerPayment(issueElectronicDocumentAfterPayment: true); hidden(value)
        await value.registerPayment()
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 0, 0])
        XCTAssertFalse(value.hasPendingOperation)
    }
    func testSequenceCreditFailureClearsOwnershipAndDoesNotRepeatCustomerStep() async {
        let (_, _, p) = journalSetup(), value = native(p)
        value.selectedMode = .credit; await value.load(); sequenceSelectCustomer(value); p.receivables.failure = offline
        await value.createReceivable(); hidden(value); await value.createReceivable()
        XCTAssertEqual([p.sales.updateCalls, p.receivables.calls, p.payments.calls], [1, 1, 0])
        XCTAssertFalse(value.hasPendingOperation)
    }
    func testSequencePaymentFailureNeverStartsPlannedInvoiceOrAutomaticRetry() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value); p.payments.failure = offline
        await value.registerPayment(issueElectronicDocumentAfterPayment: true); hidden(value)
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 1, 0])
    }
    func testSequenceCancellationDuringCustomerWriteStopsCollectionAndReleasesSlot() async {
        let (_, _, p) = journalSetup(), value = native(p), held = PaymentLifetimeHeld<QuickSaleResponse>()
        await transfer(value); sequenceSelectCustomer(value); p.sales.updateHandler = { try await held.value() }
        let task = Task { await value.registerPayment(issueElectronicDocumentAfterPayment: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: "other_customer")))
        await task.value; hidden(value); XCTAssertFalse(value.hasPendingOperation)
        XCTAssertEqual([p.payments.calls, p.documents.calls], [0, 0])
    }
    func testSequenceSuspendedCustomerWriteKeepsPhysicalSlotUntilSettlement() async {
        let (_, _, p) = journalSetup(), value = native(p), held = PaymentLifetimeHeld<QuickSaleResponse>()
        await transfer(value); sequenceSelectCustomer(value); p.sales.updateHandler = { try await held.value() }
        let task = Task { await value.registerPayment() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend(); await value.resume(); value.reference = "NEW"
        await value.registerPayment(); XCTAssertTrue(value.hasPendingOperation); XCTAssertEqual(p.sales.updateCalls, 1)
        held.resolve(QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: "other_customer"))); await task.value
        hidden(value); XCTAssertFalse(value.hasPendingOperation); XCTAssertEqual(p.payments.calls, 0)
    }
    func testSequenceJournalChangeDuringCustomerWritePreventsBothFollowingSteps() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.sales.updateHandler = {
            try self.durableReplaceOwner(directory)
            return QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: "other_customer"))
        }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true); hidden(value)
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 0, 0])
    }
    func testSequenceJournalChangeDuringPaymentPreventsFrozenInvoiceDispatch() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.payments.handler = { try self.durableReplaceOwner(directory); return self.sequenceReceipt(customer: "other_customer") }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true); hidden(value)
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 1, 0])
    }
    func testSequenceCreditPreservesSaleDueAtReasonWireAndServerDeterminedAmount() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        value.selectedMode = .credit; await value.load()
        value.amount = "5.75"; value.useDueDate = true; value.note = "Acuerdo de crédito"
        p.receivables.handler = { ReceivableResponse(receivable: PaymentLifetimeFixture.receivable) }
        await value.createReceivable()
        let request = try XCTUnwrap(p.receivables.request)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        XCTAssertEqual(Set(body.keys), Set(["saleId", "dueAt", "reason"]))
        XCTAssertEqual(body["saleId"] as? String, "sale_test")
        XCTAssertEqual(body["reason"] as? String, "Acuerdo de crédito")
        XCTAssertEqual(request.amount, "5.75"); XCTAssertEqual(value.receivableResult?.amount.amount, "11.50")
        XCTAssertNotNil(p.receivables.key); XCTAssertEqual([p.receivables.calls, p.payments.calls], [1, 0])
    }
    func testSequenceStepsHaveDistinctKeysAndPreserveExistingWireContract() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.payments.handler = { self.sequenceReceipt(customer: "other_customer") }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        let keys = [try XCTUnwrap(p.sales.updateKey), try XCTUnwrap(p.payments.key), try XCTUnwrap(p.documents.documentKey)]
        XCTAssertEqual(Set(keys).count, 3)
        XCTAssertNotNil(p.sales.updateRequest?.requestId); XCTAssertNotNil(p.payments.request?.requestId)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(try XCTUnwrap(p.payments.request))) as? [String: Any])
        XCTAssertEqual(body["saleId"] as? String, "sale_test"); XCTAssertEqual(body["method"] as? String, "BANK_TRANSFER")
        XCTAssertEqual((body["amount"] as? [String: String])?["amount"], "11.50")
        XCTAssertEqual(body["requestId"] as? String, p.payments.request?.requestId)
        XCTAssertNil(body["customerId"]); XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 1, 1])
    }
    func testSequenceSuccessfulThreeStepsCompleteDurableJournalAfterAllAcknowledgements() async throws {
        let (directory, store, p) = journalSetup(); try journalCycle(store)
        let file = try journalFile(directory), before = try Data(contentsOf: file), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.payments.handler = { self.sequenceReceipt(customer: "other_customer") }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        XCTAssertNotNil(value.electronicDocumentResult); XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 1, 1])
        XCTAssertNotEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try durableStates(directory), ["acknowledged", "acknowledged", "acknowledged"])
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test")); XCTAssertFalse(value.hasPendingOperation)
    }
    func testSequenceFinalConsumerUpdateRequiresAndAcceptsNilCustomerReceipt() async {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value)
        value.selectCustomer(BusinessCustomerPresentation.finalConsumer, generation: value.accessGeneration)
        p.sales.updateHandler = { QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: nil)) }
        p.payments.handler = { self.sequenceReceipt(customer: nil) }
        await value.registerPayment()
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls], [1, 1])
        XCTAssertNil(p.sales.updateRequest?.customerId); XCTAssertNil(value.sale?.customerId)
        XCTAssertNotNil(value.paymentResult)
    }
    private func durableRecord(_ directory: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journalFile(directory))) as? [String: Any])
    }
    private func durableSteps(_ directory: URL) throws -> [[String: Any]] {
        try XCTUnwrap(durableRecord(directory)["sequence"] as? [[String: Any]])
    }
    private func durableStates(_ directory: URL) throws -> [String] {
        try durableSteps(directory).map { try XCTUnwrap($0["state"] as? String) }
    }
    private func durableIdentities(_ directory: URL) throws -> [[String: String]] {
        try durableSteps(directory).map { try XCTUnwrap($0["identity"] as? [String: String]) }
    }
    private func durableReplaceOwner(_ directory: URL) throws {
        var record = try durableRecord(directory)
        record["owner"] = UUID().uuidString
        try JSONSerialization.data(withJSONObject: record).write(to: journalFile(directory), options: .atomic)
    }
    private func durablePlan(_ kinds: [SaleCommandOutcomeStore.StepKind]) -> [SaleCommandOutcomeStore.StepIdentity] {
        kinds.map { .init(kind: $0, key: .init(rawValue: "step-" + UUID().uuidString)) }
    }
    private func durableBegin(_ store: SaleCommandOutcomeStore,
        kinds: [SaleCommandOutcomeStore.StepKind] = [.payment]) throws
        -> (UUID, [SaleCommandOutcomeStore.StepIdentity]) {
        let owner = UUID(), steps = durablePlan(kinds)
        let snapshot = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        try store.beginSequence(organizationId: "org_test", saleId: "sale_test", owner: owner,
            steps: steps, expectedSnapshot: snapshot)
        return (owner, steps)
    }
    private func durableAssertBlockedAfterReconstruction(_ directory: URL, original: PaymentRegisterViewModel,
        probes p: PaymentLifetimeProbes) async throws {
        let file = try journalFile(directory), before = try Data(contentsOf: file)
        let reads = p.sales.readCalls
        let calls = [p.sales.updateCalls, p.payments.calls, p.receivables.calls, p.documents.calls]
        p.sales.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "server-test")
        let reopened = native(p)
        await transfer(reopened); await reopened.submit(); await original.load(); await original.submit()
        hidden(reopened); hidden(original)
        XCTAssertNil(reopened.prepareSubmissionConfirmation())
        XCTAssertEqual(p.sales.readCalls, reads + 2)
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.receivables.calls, p.documents.calls], calls)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertTrue(try XCTUnwrap(p.sales.commandOutcomeStore).isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }
    private func durableParent(_ p: PaymentLifetimeProbes, context: @escaping () -> Bool = { true }) -> SaleDetailViewModel {
        SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: PaymentLifetimeFixture.revisions, effectivePermissions: ["*", "business.full_access"],
            salesRepository: p.sales, readBranchId: "branch_test", isContextCurrent: context)
            .makeNativeReadModel()
    }
    private func durableChild(_ parent: SaleDetailViewModel, _ p: PaymentLifetimeProbes) throws -> PaymentRegisterViewModel {
        try XCTUnwrap(parent.makePaymentRegisterViewModel(cashRepository: p.cash,
            paymentsRepository: p.payments, receivablesRepository: p.receivables,
            documentsRepository: p.documents)).makeNativePaymentModel()
    }

    func testDurableSequencePersistsEveryPlannedKeyBeforeFirstRepositoryAwait() async throws {
        let (directory, store, p) = journalSetup(), value = native(p), held = PaymentLifetimeHeld<QuickSaleResponse>()
        await transfer(value); sequenceSelectCustomer(value); value.note = "PRIVATE-NOTE-FIXTURE"
        p.sales.updateHandler = { try await held.value() }
        p.payments.handler = { self.sequenceReceipt(customer: "other_customer") }
        let task = Task { await value.registerPayment(issueElectronicDocumentAfterPayment: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        let identities = try durableIdentities(directory)
        XCTAssertEqual(identities.compactMap { $0["kind"] }, ["customer", "payment", "document"])
        XCTAssertEqual(try durableStates(directory), ["dispatched", "prepared", "prepared"])
        XCTAssertEqual(identities[0]["idempotencyKey"], p.sales.updateKey?.rawValue)
        XCTAssertEqual(Set(identities.compactMap { $0["idempotencyKey"] }).count, 3)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test")); hidden(value)
        let raw = try String(contentsOf: journalFile(directory), encoding: .utf8)
        for privateValue in ["PRIVATE-NOTE-FIXTURE", "REF-TEST", "1710034065", "other_customer", "11.50"] {
            XCTAssertFalse(raw.contains(privateValue))
        }
        held.resolve(QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: "other_customer")))
        await task.value
        XCTAssertEqual(try durableIdentities(directory), identities)
        XCTAssertEqual(identities[1]["idempotencyKey"], p.payments.key?.rawValue)
        XCTAssertEqual(identities[2]["idempotencyKey"], p.documents.documentKey?.rawValue)
        XCTAssertNotNil(value.electronicDocumentResult)
    }
    func testDurableSequenceAcknowledgesInOrderAndPublishesOnlyAfterFinalCompletion() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        p.payments.handler = {
            XCTAssertEqual(try self.durableStates(directory), ["acknowledged", "dispatched", "prepared"])
            self.hidden(value)
            return self.sequenceReceipt(customer: "other_customer")
        }
        p.documents.handler = {
            XCTAssertEqual(try self.durableStates(directory), ["acknowledged", "acknowledged", "dispatched"])
            self.hidden(value)
            return PaymentLifetimeFixture.documentResponse
        }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        XCTAssertEqual(try durableRecord(directory)["completed"] as? Bool, true)
        XCTAssertEqual(try durableStates(directory), ["acknowledged", "acknowledged", "acknowledged"])
        XCTAssertNotNil(value.paymentResult); XCTAssertNotNil(value.electronicDocumentResult)
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertFalse(value.hasPendingOperation)
    }
    func testDurableSequenceAllSupportedPlansSurviveStoreReconstruction() throws {
        let plans: [[SaleCommandOutcomeStore.StepKind]] = [[.payment], [.credit], [.payment, .document],
            [.customer, .payment], [.customer, .credit], [.customer, .payment, .document]]
        for plan in plans {
            let (directory, store, _) = journalSetup(), (owner, steps) = try durableBegin(store, kinds: plan)
            let reopened = SaleCommandOutcomeStore(directory: directory, namespace: "server-test")
            XCTAssertEqual(try reopened.snapshot(organizationId: "org_test", saleId: "sale_test"), .init(owner: owner, isPending: true))
            for step in steps {
                try reopened.markSequenceStepDispatched(organizationId: "org_test", saleId: "sale_test", owner: owner, step: step)
                try reopened.acknowledgeSequenceStep(organizationId: "org_test", saleId: "sale_test", owner: owner, step: step)
            }
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            try reopened.complete(organizationId: "org_test", saleId: "sale_test", owner: owner)
            XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            XCTAssertEqual(try durableRecord(directory)["format"] as? Int, 3)
        }
    }
    func testDurableSequenceInvalidPlansAndDuplicateKeysCannotClaimSale() throws {
        let invalid: [[SaleCommandOutcomeStore.StepKind]] = [[], [.customer], [.document], [.credit, .document],
            [.payment, .credit], [.document, .payment], [.payment, .payment], [.customer, .customer, .payment]]
        for plan in invalid {
            let (directory, store, _) = journalSetup()
            XCTAssertThrowsError(try durableBegin(store, kinds: plan))
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        }
        let (_, store, _) = journalSetup(), key = IdempotencyKey(rawValue: "duplicate-key")
        XCTAssertThrowsError(try store.beginSequence(organizationId: "org_test", saleId: "sale_test", owner: UUID(),
            steps: [.init(kind: .customer, key: key), .init(kind: .payment, key: key)], expectedSnapshot: .init(owner: nil, isPending: false)))
        XCTAssertThrowsError(try store.begin(organizationId: "org_test", saleId: "sale_test", owner: UUID(),
            command: .paymentSequence, idempotencyKey: key))
    }
    func testDurableSequenceRejectsOutOfOrderForeignOwnerAndForeignStepWithoutChangingRecord() throws {
        let (directory, store, _) = journalSetup(), (owner, steps) = try durableBegin(store, kinds: [.payment, .document])
        let file = try journalFile(directory), before = try Data(contentsOf: file)
        XCTAssertThrowsError(try store.markSequenceStepDispatched(organizationId: "org_test", saleId: "sale_test", owner: owner, step: steps[1]))
        XCTAssertThrowsError(try store.acknowledgeSequenceStep(organizationId: "org_test", saleId: "sale_test", owner: owner, step: steps[0]))
        XCTAssertThrowsError(try store.markSequenceStepDispatched(organizationId: "org_test", saleId: "sale_test", owner: UUID(), step: steps[0]))
        XCTAssertThrowsError(try store.markSequenceStepDispatched(organizationId: "org_test", saleId: "sale_test", owner: owner,
            step: .init(kind: .credit, key: .init(rawValue: steps[0].idempotencyKey))))
        XCTAssertThrowsError(try store.markSequenceStepDispatched(organizationId: "org_test", saleId: "sale_test", owner: owner,
            step: .init(kind: .payment, key: .init(rawValue: "foreign-key"))))
        XCTAssertThrowsError(try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner))
        XCTAssertEqual(try Data(contentsOf: file), before)
    }
    func testDurableSequenceCannotCompletePartialPlanOrRepeatCompletedStep() throws {
        let (directory, store, _) = journalSetup(), (owner, steps) = try durableBegin(store, kinds: [.payment, .document])
        try store.markSequenceStepDispatched(organizationId: "org_test", saleId: "sale_test", owner: owner, step: steps[0])
        try store.acknowledgeSequenceStep(organizationId: "org_test", saleId: "sale_test", owner: owner, step: steps[0])
        let before = try Data(contentsOf: journalFile(directory))
        XCTAssertThrowsError(try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner))
        XCTAssertThrowsError(try store.markSequenceStepDispatched(organizationId: "org_test", saleId: "sale_test", owner: owner, step: steps[0]))
        XCTAssertThrowsError(try store.acknowledgeSequenceStep(organizationId: "org_test", saleId: "sale_test", owner: owner, step: steps[0]))
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
    }
    func testDurableSequenceAllAcknowledgedRemainsPendingUntilExplicitOwnerCompletion() throws {
        let (directory, store, _) = journalSetup(), (owner, steps) = try durableBegin(store)
        try store.markSequenceStepDispatched(organizationId: "org_test", saleId: "sale_test", owner: owner, step: steps[0])
        try store.acknowledgeSequenceStep(organizationId: "org_test", saleId: "sale_test", owner: owner, step: steps[0])
        let reopened = SaleCommandOutcomeStore(directory: directory, namespace: "server-test")
        XCTAssertTrue(reopened.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertThrowsError(try reopened.complete(organizationId: "org_test", saleId: "sale_test", owner: UUID()))
        try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner)
        let before = try Data(contentsOf: journalFile(directory))
        XCTAssertThrowsError(try store.acknowledgeSequenceStep(organizationId: "org_test", saleId: "sale_test", owner: owner, step: steps[0]))
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
    }
    func testDurableSequenceStaleReadAndExistingWriterCannotBeReplaced() throws {
        let (directory, store, _) = journalSetup(), old = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        try journalCycle(store)
        let before = try Data(contentsOf: journalFile(directory))
        XCTAssertThrowsError(try store.beginSequence(organizationId: "org_test", saleId: "sale_test", owner: UUID(),
            steps: durablePlan([.payment]), expectedSnapshot: old))
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
        _ = try durableBegin(store)
        let pending = try Data(contentsOf: journalFile(directory))
        for command in [SaleCommandOutcomeStore.Command.confirm, .cancel, .edit] {
            XCTAssertThrowsError(try journalCycle(store, command: command))
        }
        XCTAssertThrowsError(try durableBegin(store))
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), pending)
    }
    func testDurableSequenceCorruptOrderingAndFalseCompletionFailClosed() throws {
        for states in [["prepared", "acknowledged"], ["dispatched", "dispatched"], ["prepared", "dispatched"], ["unknown", "prepared"]] {
            let (directory, store, _) = journalSetup(); _ = try durableBegin(store, kinds: [.payment, .document])
            var record = try durableRecord(directory), steps = try durableSteps(directory)
            for index in steps.indices { steps[index]["state"] = states[index] }
            record["sequence"] = steps
            try JSONSerialization.data(withJSONObject: record).write(to: journalFile(directory), options: .atomic)
            XCTAssertThrowsError(try store.snapshot(organizationId: "org_test", saleId: "sale_test"))
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        }
        for completed in [false, true] {
            let (directory, store, _) = journalSetup(); _ = try durableBegin(store)
            var record = try durableRecord(directory); record["completed"] = completed
            try JSONSerialization.data(withJSONObject: record).write(to: journalFile(directory), options: .atomic)
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            XCTAssertThrowsError(try store.snapshot(organizationId: "org_test", saleId: "sale_test"))
        }
    }
    func testDurableSequenceFirstPersistenceFailureSendsNoCommand() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value)
        try Data("unavailable storage".utf8).write(to: directory)
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        hidden(value); XCTAssertFalse(value.hasPendingOperation)
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.receivables.calls, p.documents.calls], [0, 0, 0, 0])
    }
    func testDurableSequenceCustomerTimeoutPreservesUnsentCollectionAndDocument() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value); p.sales.updateHandler = { throw self.offline }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        XCTAssertEqual(try durableStates(directory), ["dispatched", "prepared", "prepared"])
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 0, 0])
        try await durableAssertBlockedAfterReconstruction(directory, original: value, probes: p)
    }
    func testDurableSequencePaymentTimeoutPreservesAcknowledgedCustomerAndBlocksReconstruction() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value); sequenceSelectCustomer(value); p.payments.failure = offline
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        XCTAssertEqual(try durableStates(directory), ["acknowledged", "dispatched", "prepared"])
        XCTAssertEqual([p.sales.updateCalls, p.payments.calls, p.documents.calls], [1, 1, 0])
        try await durableAssertBlockedAfterReconstruction(directory, original: value, probes: p)
    }
    func testDurableSequenceCreditTimeoutPersistsItsKeyWithoutPaymentOrInvoice() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        value.selectedMode = .credit; await value.load(); sequenceSelectCustomer(value); p.receivables.failure = offline
        await value.createReceivable()
        XCTAssertEqual(try durableStates(directory), ["acknowledged", "dispatched"])
        XCTAssertEqual(try durableIdentities(directory).last?["idempotencyKey"], p.receivables.key?.rawValue)
        XCTAssertEqual([p.payments.calls, p.receivables.calls, p.documents.calls], [0, 1, 0])
        try await durableAssertBlockedAfterReconstruction(directory, original: value, probes: p)
    }
    func testDurableSequenceDocumentTimeoutKeepsPaymentAcknowledgedAndConcealsPartialResults() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value); p.documents.failure = offline
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        XCTAssertEqual(try durableStates(directory), ["acknowledged", "dispatched"])
        hidden(value); XCTAssertFalse(value.shouldPropagateSaleUpdateToParent)
        try await durableAssertBlockedAfterReconstruction(directory, original: value, probes: p)
    }
    func testDurableSequenceInvalidReceiptCannotAcknowledgeOrStartInvoice() async throws {
        let (directory, _, p) = journalSetup(), value = native(p)
        await transfer(value); p.payments.handler = { self.sequenceReceipt(amount: "99.00") }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        XCTAssertEqual(try durableStates(directory), ["dispatched", "prepared"])
        XCTAssertEqual(p.documents.calls, 0)
        try await durableAssertBlockedAfterReconstruction(directory, original: value, probes: p)
    }
    func testDurableSequenceCorruptedJournalAfterReplyCannotPublishOrContinue() async throws {
        let (directory, store, p) = journalSetup(), value = native(p)
        await transfer(value)
        p.payments.handler = {
            try Data("corrupt".utf8).write(to: self.journalFile(directory), options: .atomic)
            return self.sequenceReceipt()
        }
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        hidden(value); XCTAssertEqual(p.documents.calls, 0); XCTAssertFalse(value.hasPendingOperation)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }
    func testDurableSequenceCancelledAwaitKeepsDispatchPendingAfterSettlement() async throws {
        let (directory, _, p) = journalSetup(), value = native(p), held = PaymentLifetimeHeld<PaymentResponse>()
        await transfer(value); p.payments.handler = { try await held.value() }
        let task = Task { await value.registerPayment(issueElectronicDocumentAfterPayment: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(sequenceReceipt()); await task.value
        XCTAssertEqual(try durableStates(directory), ["dispatched", "prepared"])
        XCTAssertFalse(value.hasPendingOperation); XCTAssertEqual(p.documents.calls, 0)
        try await durableAssertBlockedAfterReconstruction(directory, original: value, probes: p)
    }
    func testDurableSequenceRetiredAwaitKeepsPhysicalSlotAndPersistentOwner() async throws {
        let (directory, _, p) = journalSetup(), value = native(p), held = PaymentLifetimeHeld<PaymentResponse>()
        await transfer(value); p.payments.handler = { try await held.value() }
        let task = Task { await value.registerPayment() }
        await fulfillment(of: [held.entered], timeout: 2)
        let before = try Data(contentsOf: journalFile(directory))
        value.suspend(); await value.resume(); await value.registerPayment()
        XCTAssertTrue(value.hasPendingOperation); XCTAssertEqual(p.payments.calls, 1)
        held.resolve(sequenceReceipt()); await task.value
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
        XCTAssertFalse(value.hasPendingOperation)
        try await durableAssertBlockedAfterReconstruction(directory, original: value, probes: p)
    }
    func testDurableSequenceSecondPreloadedModelCannotDispatchWhileFirstOwnsSale() async throws {
        let (directory, _, p) = journalSetup(), first = native(p), second = native(p), held = PaymentLifetimeHeld<PaymentResponse>()
        await transfer(first); await transfer(second); p.payments.handler = { try await held.value() }
        let task = Task { await first.registerPayment() }
        await fulfillment(of: [held.entered], timeout: 2)
        let before = try Data(contentsOf: journalFile(directory))
        await second.registerPayment(); hidden(second); XCTAssertEqual(p.payments.calls, 1)
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
        held.resolve(sequenceReceipt()); await task.value
        XCTAssertNotNil(first.paymentResult); hidden(second)
    }
    func testDurableSequenceCompletedStampRequiresOtherModelFreshGetBeforeNextPayment() async throws {
        let (directory, _, p) = journalSetup(), first = native(p), second = native(p)
        await transfer(first); await transfer(second); await first.registerPayment()
        let firstRecord = try durableRecord(directory)
        await second.registerPayment(); XCTAssertEqual(p.payments.calls, 1); hidden(second)
        await transfer(second); await second.registerPayment()
        XCTAssertEqual(p.payments.calls, 2); XCTAssertNotNil(second.paymentResult)
        XCTAssertNotEqual(try durableRecord(directory)["owner"] as? String, firstRecord["owner"] as? String)
        XCTAssertEqual(p.sales.readCalls, 3)
    }
    func testDurableSequenceSuccessAllowsLegacyWriterOnlyAgainstCompletedStamp() async throws {
        let (directory, store, p) = journalSetup(), value = native(p)
        await transfer(value); await value.registerPayment()
        let completed = try store.snapshot(organizationId: "org_test", saleId: "sale_test"), owner = UUID()
        XCTAssertFalse(completed.isPending)
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: owner, command: .edit,
            idempotencyKey: .init(rawValue: "next-edit"), expectedSnapshot: completed)
        XCTAssertEqual(try durableRecord(directory)["format"] as? Int, 1)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test")); hidden(value)
    }
    func testDurableSequenceCreditSuccessCompletesCustomerAndCreditWithoutChangingWire() async throws {
        let (directory, store, p) = journalSetup(), value = native(p)
        value.selectedMode = .credit; await value.load(); sequenceSelectCustomer(value)
        await value.createReceivable()
        XCTAssertEqual(try durableStates(directory), ["acknowledged", "acknowledged"])
        XCTAssertEqual(try durableIdentities(directory).compactMap { $0["kind"] }, ["customer", "credit"])
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertNotNil(value.receivableResult); XCTAssertEqual([p.payments.calls, p.documents.calls], [0, 0])
    }
    func testDurablePaymentRouteStaysCurrentDuringOwnJournalClaimAndCompletesChild() async throws {
        let (directory, _, p) = journalSetup(), parent = durableParent(p), held = PaymentLifetimeHeld<PaymentResponse>()
        await parent.resume(); let child = try durableChild(parent, p), context = try XCTUnwrap(parent.activeSalePaymentContext)
        await transfer(child)
        XCTAssertFalse(parent.applySaleUpdate(context.sale, generation: parent.accessGeneration))
        p.payments.handler = { try await held.value() }
        let task = Task { await child.registerPayment() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(parent.salePaymentContextIsCurrent(context)); XCTAssertFalse(parent.canCollect)
        XCTAssertNil(parent.beginSaleEdit(for: context.sale)); XCTAssertFalse(parent.canPresentResult(from: parent.accessGeneration))
        XCTAssertEqual(try durableStates(directory), ["dispatched"])
        held.resolve(sequenceReceipt()); await task.value
        XCTAssertNotNil(child.paymentResult); XCTAssertTrue(parent.salePaymentContextIsCurrent(context))
        p.sales.sale = PaymentLifetimeFixture.sale(paymentStatus: "paid")
        let reads = p.sales.readCalls
        await parent.finishSalePayment(context)
        XCTAssertEqual(p.sales.readCalls, reads + 1); XCTAssertNil(parent.activeSalePaymentContext)
        XCTAssertEqual(parent.sale?.paymentStatus, "paid"); XCTAssertFalse(parent.canCollect)
    }
    func testDurablePaymentRouteFailureReturnCannotClearJournalDespiteFreshParentGet() async throws {
        let (directory, _, p) = journalSetup(), parent = durableParent(p)
        await parent.resume(); let child = try durableChild(parent, p), context = try XCTUnwrap(parent.activeSalePaymentContext)
        await transfer(child); p.payments.failure = offline; await child.registerPayment()
        let reads = p.sales.readCalls, before = try Data(contentsOf: journalFile(directory))
        XCTAssertTrue(parent.salePaymentContextIsCurrent(context))
        await parent.finishSalePayment(context)
        XCTAssertEqual(p.sales.readCalls, reads + 1); XCTAssertNil(parent.activeSalePaymentContext)
        XCTAssertTrue(try XCTUnwrap(p.sales.commandOutcomeStore).isBlocked(organizationId: "org_test", saleId: "sale_test")); XCTAssertFalse(parent.canCollect)
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
    }
    func testDurablePaymentRouteDismissedDuringAwaitSuppressesReceiptAndKeepsPending() async throws {
        let (directory, _, p) = journalSetup(), parent = durableParent(p), held = PaymentLifetimeHeld<PaymentResponse>()
        await parent.resume(); let child = try durableChild(parent, p), context = try XCTUnwrap(parent.activeSalePaymentContext)
        await transfer(child)
        XCTAssertFalse(parent.applySaleUpdate(context.sale, generation: parent.accessGeneration))
        p.payments.handler = { try await held.value() }
        let task = Task { await child.registerPayment() }
        await fulfillment(of: [held.entered], timeout: 2)
        await parent.finishSalePayment(context)
        held.resolve(sequenceReceipt()); await task.value
        hidden(child); XCTAssertFalse(parent.salePaymentContextIsCurrent(context))
        XCTAssertEqual(try durableStates(directory), ["dispatched"]); XCTAssertTrue(try XCTUnwrap(p.sales.commandOutcomeStore).isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }
    func testDurablePaymentRouteObsoleteDismissCannotRetireReplacement() async throws {
        let (_, _, p) = journalSetup(), parent = durableParent(p)
        await parent.resume(); _ = try durableChild(parent, p)
        let old = try XCTUnwrap(parent.activeSalePaymentContext)
        await parent.finishSalePayment(old); _ = try durableChild(parent, p)
        let replacement = try XCTUnwrap(parent.activeSalePaymentContext), reads = p.sales.readCalls
        await parent.finishSalePayment(old)
        XCTAssertEqual(parent.activeSalePaymentContext, replacement)
        XCTAssertTrue(parent.salePaymentContextIsCurrent(replacement)); XCTAssertEqual(p.sales.readCalls, reads)
    }
    func testDurablePaymentRouteContextLossAndSuspensionRetireChildAuthority() async throws {
        for suspend in [false, true] {
            let (_, _, p) = journalSetup(); var current = true
            let parent = durableParent(p, context: { current })
            await parent.resume(); let child = try durableChild(parent, p), context = try XCTUnwrap(parent.activeSalePaymentContext)
            await transfer(child)
            if suspend { parent.suspend() } else { current = false }
            XCTAssertFalse(parent.salePaymentContextIsCurrent(context))
            await child.registerPayment(); hidden(child); XCTAssertEqual(p.payments.calls, 0)
        }
    }
    func testDurablePaymentRouteCannotOpenTwiceOrFromUnverifiedParent() async throws {
        let (_, _, p) = journalSetup(), parent = durableParent(p)
        XCTAssertNil(parent.makePaymentRegisterViewModel(cashRepository: p.cash, paymentsRepository: p.payments,
            receivablesRepository: p.receivables, documentsRepository: p.documents))
        await parent.resume(); _ = try durableChild(parent, p)
        XCTAssertNil(parent.makePaymentRegisterViewModel(cashRepository: p.cash, paymentsRepository: p.payments,
            receivablesRepository: p.receivables, documentsRepository: p.documents))
        XCTAssertEqual(p.sales.readCalls, 1)
    }
}
@MainActor
private final class PaymentLifetimeProbes {
    let cash = PaymentLifetimeCash()
    let sales = PaymentLifetimeSales()
    let payments = PaymentLifetimePayments()
    let receivables = PaymentLifetimeReceivables()
    let documents = PaymentLifetimeDocuments()
    let customers = PaymentLifetimeCustomers()
}

@MainActor
private enum PaymentLifetimeFixture {
    static let revisions = BusinessRevisions(catalogRevision: "cat_test", taxConfigurationRevision: "tax_test")
    static func sale(id: String = "sale_test", organization: String? = "org_test", branch: String = "branch_test", activity: String? = "activity_test", customerId: String? = "customer_test", paymentStatus: String = "unpaid", total: String = "11.50") -> BusinessSale {
        BusinessSale(id: id, organizationId: organization, branchId: branch, activityId: activity, customerId: customerId, customerName: "Cliente de prueba", status: "confirmed", paymentStatus: paymentStatus, documentStatus: "not_required", totals: SaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "10.00"), discountTotal: MoneyAmount(amount: "0.00"), taxTotal: MoneyAmount(amount: "1.50"), grandTotal: MoneyAmount(amount: total)), items: [BusinessSaleItem(id: "item_test", name: "Producto de prueba", quantity: "1", taxProfileCode: "IVA15", taxTreatment: "taxed", taxRate: "15", sriTaxCode: "2", sriRateCode: "4")])
    }
    static var customer: BusinessCustomer { BusinessCustomer(id: "other_customer", displayName: "Cliente de prueba", identificationType: .cedula, identificationNumber: "1710034065") }
    static var cash: CashSession { CashSession(id: "cash_test", branchId: "branch_test", status: "open", openedAt: nil, closedAt: nil, openingAmount: MoneyAmount(amount: "20.00"), countedAmount: nil, expectedAmount: MoneyAmount(amount: "31.50")) }
    static var movement: CashMovement { CashMovement(id: "movement_test", cashSessionId: "cash_test", type: .inflow, amount: MoneyAmount(amount: "11.50"), note: nil) }
    static var payment: PaymentRecord { PaymentRecord(id: "payment_test", saleId: "sale_test", status: "registered", method: BusinessPaymentMethod.cash.rawValue, amount: MoneyAmount(amount: "11.50")) }
    static var paymentResponse: PaymentResponse { PaymentResponse(payment: payment, sale: sale(paymentStatus: "paid"), cashSession: cash, cashMovement: movement) }
    static var receivable: ReceivableRecord { ReceivableRecord(id: "receivable_test", saleId: "sale_test", customerId: "customer_test", status: "open", amount: MoneyAmount(amount: "11.50"), balance: MoneyAmount(amount: "11.50")) }
    static var document: BusinessDocument { BusinessDocument(id: "document_test", saleId: "sale_test", type: "electronic_invoice", status: "authorized", number: "TEST-001") }
    static var documentResponse: BusinessElectronicDocumentIssueResponse { BusinessElectronicDocumentIssueResponse(document: document, authorized: true, stoppedBeforeSri: false) }
}

@MainActor
private final class PaymentLifetimeHeld<Value> {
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
private final class PaymentLifetimeCash: CashRepository {
    var session: CashSession? = PaymentLifetimeFixture.cash
    var readFailure: APIError?
    var openFailure: APIError?
    var readCalls = 0
    var openCalls = 0
    var openKey: IdempotencyKey?
    var openRequest: OpenCashSessionRequest?
    var readHandler: (() async throws -> CashCurrentSessionResponse)?
    var openHandler: (() async throws -> CashSessionResponse)?
    func current(
        organizationId: String,
        branchId: String
    ) async throws -> CashCurrentSessionResponse {
        readCalls += 1
        if let readHandler { return try await readHandler() }
        if let readFailure { throw readFailure }
        return CashCurrentSessionResponse(session: session)
    }

    func open(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: OpenCashSessionRequest
    ) async throws -> CashSessionResponse {
        openCalls += 1
        openKey = idempotencyKey
        openRequest = request
        if let openHandler { return try await openHandler() }
        if let openFailure { throw openFailure }
        return CashSessionResponse(session: PaymentLifetimeFixture.cash)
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
private final class PaymentLifetimeSales: SalesRepository {
    var commandOutcomeStore: SaleCommandOutcomeStore?
    var sale = PaymentLifetimeFixture.sale()
    var readFailure: APIError?
    var updateFailure: APIError?
    var readCalls = 0
    var readOrganizations: [String] = []
    var readIds: [String] = []
    var updateCalls = 0
    var updateKey: IdempotencyKey?
    var updateRequest: UpdateSaleCustomerRequest?
    var readHandler: (() async throws -> BusinessSaleDetailResponse)?
    var updateHandler: (() async throws -> QuickSaleResponse)?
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
        updateCalls += 1
        updateKey = idempotencyKey
        updateRequest = request
        if let updateHandler { return try await updateHandler() }
        if let updateFailure { throw updateFailure }
        return QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: request.customerId ?? "customer_test"))
    }

    func getSale(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessSaleDetailResponse {
        readCalls += 1
        readOrganizations.append(organizationId)
        readIds.append(saleId)
        if let readHandler { return try await readHandler() }
        if let readFailure { throw readFailure }
        return BusinessSaleDetailResponse(sale: sale)
    }

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest
    ) async throws -> ConfirmSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func cancel(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CancelSaleRequest
    ) async throws -> CancelSaleResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
private final class PaymentLifetimePayments: PaymentsRepository {
    var failure: APIError?
    var calls = 0
    var key: IdempotencyKey?
    var request: RegisterPaymentRequest?
    var handler: (() async throws -> PaymentResponse)?
    func register(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: RegisterPaymentRequest
    ) async throws -> PaymentResponse {
        calls += 1
        key = idempotencyKey
        self.request = request
        if let handler { return try await handler() }
        if let failure { throw failure }
        return PaymentResponse(
            payment: PaymentRecord(id: "payment_test", saleId: request.saleId, status: "registered",
                method: request.method, amount: MoneyAmount(amount: request.amount)),
            sale: PaymentLifetimeFixture.sale(paymentStatus: "paid"),
            cashSession: request.cashSessionId == nil ? nil : PaymentLifetimeFixture.cash,
            cashMovement: request.cashSessionId == nil ? nil : PaymentLifetimeFixture.movement)
    }

}

@MainActor
private final class PaymentLifetimeReceivables: ReceivablesRepository {
    var failure: APIError?
    var calls = 0
    var handler: (() async throws -> ReceivableResponse)?
    var request: CreateReceivableRequest?
    var key: IdempotencyKey?
    func list(
        organizationId: String,
        customerId: String?,
        status: String?,
        limit: Int
    ) async throws -> ReceivablesListResponse {
        throw APIError.transport("Unused test operation")
    }

    func create(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CreateReceivableRequest
    ) async throws -> ReceivableResponse {
        calls += 1
        self.request = request
        self.key = idempotencyKey
        if let handler { return try await handler() }
        if let failure { throw failure }
        let amount = try XCTUnwrap(request.amount)
        return ReceivableResponse(receivable: ReceivableRecord(id: "receivable_test", saleId: request.saleId,
            customerId: request.customerId, status: "open", amount: MoneyAmount(amount: amount)))
    }

    func collect(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CollectReceivableRequest
    ) async throws -> ReceivableCollectionResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
private final class PaymentLifetimeDocuments: BusinessDocumentsRepository {
    var failure: APIError?
    var calls = 0
    var documentKey: IdempotencyKey?
    var documentScope: [String]?
    var documentRevisions: BusinessRevisions?
    var handler: (() async throws -> BusinessElectronicDocumentIssueResponse)?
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
        calls += 1
        documentKey = idempotencyKey
        documentScope = [organizationId, saleId, branchId, activityId]
        documentRevisions = revisions
        if let handler { return try await handler() }
        if let failure { throw failure }
        return PaymentLifetimeFixture.documentResponse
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

@MainActor
private final class PaymentLifetimeCustomers: CustomersRepository {
    var failure: APIError?
    func search(
        organizationId: String,
        query: String,
        limit: Int
    ) async throws -> CustomersSearchResponse {
        if let failure { throw failure }
        return CustomersSearchResponse(customers: [PaymentLifetimeFixture.customer])
    }

    func create(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CreateCustomerRequest
    ) async throws -> CustomerResponse {
        throw APIError.transport("Unused test operation")
    }

}


@MainActor
final class BusinessPaymentCashJournalTests: XCTestCase {
    private var directories: [URL] = []
    private let offline = APIError.transport("Test transport failure")
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    override func tearDown() async throws {
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
        directories = []
        try await super.tearDown()
    }
    private func setup() throws -> (PaymentCashJournalRig, SaleCommandOutcomeStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.append(directory)
        let store = SaleCommandOutcomeStore(directory: directory, namespace: "payment-cash-test")
        let rig = PaymentCashJournalRig()
        rig.cash.commandOutcomeStore = store
        rig.sales.commandOutcomeStore = store
        return (rig, store, directory)
    }
    private func model(_ rig: PaymentCashJournalRig, native: Bool = true,
                       permissions: Set<String> = ["*"], context: @escaping () -> Bool = { true },
                       denied: @escaping (APIError) -> Void = { _ in }) -> PaymentRegisterViewModel {
        let value = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: rig.sales.sale, effectivePermissions: permissions, cashRepository: rig.cash,
            paymentsRepository: rig.payments, receivablesRepository: rig.receivables,
            documentsRepository: rig.documents, salesRepository: rig.sales,
            activityId: "activity_test", revisions: PaymentLifetimeFixture.revisions,
            isContextCurrent: context, onAccessDenied: denied)
        return native ? value.makeNativePaymentModel() : value
    }
    private func opening(id: String = "cash_test", branch: String = "branch_test", status: String = "open",
                         amount: MoneyAmount? = MoneyAmount(amount: "0.00")) -> CashSession {
        CashSession(id: id, branchId: branch, status: status, openedAt: nil, closedAt: nil,
            openingAmount: amount, countedAmount: nil, expectedAmount: MoneyAmount(amount: "0.00"))
    }
    private func recordFile(_ directory: URL) throws -> URL {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return try XCTUnwrap(files.first { url in
            guard let data = try? Data(contentsOf: url),
                  let item = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
            return item["command"] as? String == "open" || item["command"] as? String == "close"
        })
    }
    private func record(_ directory: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: recordFile(directory))) as? [String: Any])
    }
    @discardableResult
    private func cycle(_ store: SaleCommandOutcomeStore, completed: Bool = true,
                       organization: String = "org_test", branch: String = "branch_test") throws -> UUID {
        let owner = UUID(), identity = BusinessMutationIdentity.generate(prefix: "cash-cycle")
        try store.beginCash(organizationId: organization, branchId: branch, owner: owner,
            command: .close, cashSessionId: "cash_test", idempotencyKey: identity.idempotencyKey,
            requestId: identity.requestId,
            expectedSnapshot: store.cashSnapshot(organizationId: organization, branchId: branch))
        if completed { _ = try store.completeCash(organizationId: organization, branchId: branch, owner: owner) }
        return owner
    }
    private func blocked(_ value: PaymentRegisterViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(value.currentCashSession, file: file, line: line)
        XCTAssertFalse(value.canSubmitPayment, file: file, line: line)
        XCTAssertNil(value.prepareSubmissionConfirmation(), file: file, line: line)
    }

    func testAutomaticOpenPersistsExactOwnerScopeKeyAndRequestBeforePost() async throws {
        let (rig, store, directory) = try setup(); rig.cash.session = nil
        rig.cash.beforeOpen = { organization, key, request in
            let entry = try self.record(directory)
            XCTAssertEqual(organization, "org_test"); XCTAssertEqual(request.branchId, "branch_test")
            XCTAssertEqual(request.openingAmount, "0.00")
            XCTAssertEqual(entry["command"] as? String, "open"); XCTAssertNil(entry["cashSessionId"])
            XCTAssertEqual(entry["idempotencyKey"] as? String, key.rawValue)
            XCTAssertEqual(entry["requestId"] as? String, request.requestId)
            XCTAssertEqual(entry["completed"] as? Bool, false)
            XCTAssertNotNil(UUID(uuidString: try XCTUnwrap(entry["owner"] as? String)))
            XCTAssertTrue(store.isCashBlocked(organizationId: organization, branchId: request.branchId))
            let attributes = try FileManager.default.attributesOfItem(atPath: self.recordFile(directory).path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        }
        let value = model(rig); await value.resume(autoPrepareCash: true)
        XCTAssertEqual(rig.cash.openCalls, 1); XCTAssertTrue(value.canSubmitPayment)
    }

    func testOwnOpeningCompletesAndAuthorizesItsZeroOpeningReceipt() async throws {
        let (rig, store, directory) = try setup(); rig.cash.session = nil
        let value = model(rig); await value.prepareForCashCollectionIfNeeded()
        XCTAssertEqual(rig.cash.readCalls, 1); XCTAssertEqual(rig.cash.openCalls, 1)
        XCTAssertEqual(value.currentCashSession?.id, "cash_test"); XCTAssertTrue(value.canSubmitPayment)
        XCTAssertEqual(try record(directory)["completed"] as? Bool, true)
        XCTAssertFalse(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testTransportUncertaintySurvivesReconstructionAndNeverAutoReopens() async throws {
        let (rig, store, directory) = try setup(); rig.cash.session = nil; rig.cash.openFailure = offline
        let first = model(rig); await first.resume(autoPrepareCash: true); blocked(first)
        let bytes = try Data(contentsOf: recordFile(directory))
        rig.cash.openFailure = nil; rig.cash.session = opening()
        rig.cash.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "payment-cash-test")
        let second = model(rig)
        for _ in 0..<3 { await second.prepareForCashCollectionIfNeeded(); blocked(second) }
        XCTAssertEqual(rig.cash.openCalls, 1); XCTAssertEqual(try Data(contentsOf: recordFile(directory)), bytes)
        XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
    }

    func testHttpFailuresRemainPendingWithoutRetryOrGetRecovery() async throws {
        for status in [401, 403, 409, 500] {
            let (rig, store, _) = try setup(); rig.cash.session = nil
            rig.cash.openFailure = APIError.server(statusCode: status, code: nil, message: "Failure", requestId: nil)
            let value = model(rig); await value.resume(autoPrepareCash: true)
            rig.cash.openFailure = nil; rig.cash.session = opening()
            await value.prepareForCashCollectionIfNeeded(); blocked(value)
            XCTAssertEqual(rig.cash.openCalls, 1)
            XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        }
    }

    func testReplayedOpeningRemainsPendingEvenWithMatchingSession() async throws {
        let (rig, store, _) = try setup(); rig.cash.session = nil; rig.cash.replayed = true
        let value = model(rig); await value.resume(autoPrepareCash: true); blocked(value)
        XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        XCTAssertEqual(rig.cash.openCalls, 1)
    }

    func testOpeningRequiresBranchIdOpenStatusCurrencyAndExactZeroAmount() async throws {
        for reply in [opening(id: ""), opening(branch: "other"), opening(status: "closed"),
                      opening(amount: nil), opening(amount: MoneyAmount(amount: "1.00")),
                      opening(amount: MoneyAmount(amount: "0.00", currency: "EUR"))] {
            let (rig, store, _) = try setup(); rig.cash.session = nil; rig.cash.reply = reply
            let value = model(rig); await value.resume(autoPrepareCash: true); blocked(value)
            XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        }
    }

    func testCancelledHeldOpeningCannotCompleteOnLateSuccess() async throws {
        let (rig, store, _) = try setup(); rig.cash.session = nil
        let held = PaymentLifetimeHeld<CashSessionResponse>(); rig.cash.openHandler = { try await held.value() }
        let value = model(rig), task = Task { await value.resume(autoPrepareCash: true) }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel()
        held.resolve(CashSessionResponse(session: opening())); await task.value; blocked(value)
        XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
    }

    func testRetiredContextSuspendAndModeChangePreserveOpeningUncertainty() async throws {
        for retirement in 0..<4 {
            let (rig, store, _) = try setup(); rig.cash.session = nil; var current = true
            let held = PaymentLifetimeHeld<CashSessionResponse>(); rig.cash.openHandler = { try await held.value() }
            let value = model(rig, context: { current })
            let task = Task { await value.resume(autoPrepareCash: true) }
            await fulfillment(of: [held.entered], timeout: 2)
            switch retirement {
            case 0: value.suspend()
            case 1: value.invalidateContext()
            case 2: current = false
            default: value.selectedMode = .card
            }
            held.resolve(CashSessionResponse(session: opening())); await task.value
            XCTAssertNil(value.currentCashSession)
            XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        }
    }

    func testStoreReplacementOrRemovalWhileOpeningCannotCompleteOldOwner() async throws {
        for remove in [false, true] {
            let (rig, store, directory) = try setup(); rig.cash.session = nil
            let held = PaymentLifetimeHeld<CashSessionResponse>(); rig.cash.openHandler = { try await held.value() }
            let value = model(rig), task = Task { await value.resume(autoPrepareCash: true) }
            await fulfillment(of: [held.entered], timeout: 2)
            rig.cash.commandOutcomeStore = remove ? nil : SaleCommandOutcomeStore(directory: directory, namespace: "payment-cash-test")
            held.resolve(CashSessionResponse(session: opening())); await task.value; blocked(value)
            XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        }
    }

    func testChangedDiskOwnerIsNeverCompletedByOriginalOpeningReply() async throws {
        let (rig, store, directory) = try setup(); rig.cash.session = nil
        let held = PaymentLifetimeHeld<CashSessionResponse>(); rig.cash.openHandler = { try await held.value() }
        let value = model(rig), task = Task { await value.resume(autoPrepareCash: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        var entry = try record(directory); let otherOwner = UUID(); entry["owner"] = otherOwner.uuidString
        try JSONSerialization.data(withJSONObject: entry).write(to: recordFile(directory), options: .atomic)
        held.resolve(CashSessionResponse(session: opening())); await task.value; blocked(value)
        XCTAssertEqual(try store.cashSnapshot(organizationId: "org_test", branchId: "branch_test").owner, otherOwner)
        XCTAssertEqual(try record(directory)["completed"] as? Bool, false)
    }

    func testNilStoreUpgradeRequiresNewNativeModelAndOwnCashRead() async throws {
        let (rig, store, _) = try setup(); rig.cash.commandOutcomeStore = nil
        let value = model(rig); await value.resume(); XCTAssertTrue(value.canSubmitPayment)
        rig.cash.commandOutcomeStore = store; blocked(value)
        await value.prepareForCashCollectionIfNeeded(); blocked(value)
        XCTAssertEqual(rig.cash.openCalls, 0)
        let replacement = model(rig); await replacement.resume(); XCTAssertTrue(replacement.canSubmitPayment)
    }

    func testStoreRemovalCannotDowngradeAnExistingCashConfirmation() async throws {
        let (rig, _, _) = try setup(); let value = model(rig); await value.resume()
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        rig.cash.commandOutcomeStore = nil
        XCTAssertFalse(value.canSubmitConfirmation(confirmation)); await value.submit(confirmation)
        blocked(value); XCTAssertEqual(rig.payments.calls, 0)
    }

    func testCorruptOrUnavailableJournalCannotReadAuthorizeOpenOrCollect() async throws {
        for unavailable in [false, true] {
            let (rig, store, directory) = try setup()
            if unavailable {
                let file = directory.appendingPathComponent("not-a-directory")
                try Data("fixture".utf8).write(to: file)
                rig.cash.commandOutcomeStore = SaleCommandOutcomeStore(directory: file, namespace: "payment-cash-test")
            } else {
                try cycle(store); try Data("corrupt".utf8).write(to: recordFile(directory))
            }
            let value = model(rig); await value.resume(autoPrepareCash: true); await value.submit(); blocked(value)
            XCTAssertEqual([rig.cash.readCalls, rig.cash.openCalls, rig.payments.calls], [0, 0, 0])
        }
    }

    func testTwoPaymentModelsShareOnePhysicalOpeningClaim() async throws {
        let (rig, _, _) = try setup(); rig.cash.session = nil
        let held = PaymentLifetimeHeld<CashSessionResponse>(); rig.cash.openHandler = { try await held.value() }
        let first = model(rig), second = model(rig)
        let task = Task { await first.resume(autoPrepareCash: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        await second.resume(autoPrepareCash: true); blocked(second)
        XCTAssertEqual(rig.cash.openCalls, 1)
        held.resolve(CashSessionResponse(session: opening())); await task.value
        XCTAssertTrue(first.canSubmitPayment); blocked(second)
    }

    func testExistingDashboardBranchClaimBlocksAutomaticOpeningAndCollection() async throws {
        let (rig, store, _) = try setup(); try cycle(store, completed: false)
        let value = model(rig); await value.resume(autoPrepareCash: true); await value.submit(); blocked(value)
        XCTAssertNotNil(value.cashOutcomeReadMessage)
        XCTAssertEqual([rig.cash.openCalls, rig.payments.calls], [0, 0])
    }

    func testHeldAutomaticOpenBlocksDashboardAndSurvivesPaymentRefresh() async throws {
        let (rig, store, _) = try setup(); rig.cash.session = nil
        let held = PaymentLifetimeHeld<CashSessionResponse>(); rig.cash.openHandler = { try await held.value() }
        let value = model(rig), task = Task { await value.resume(autoPrepareCash: true) }
        await fulfillment(of: [held.entered], timeout: 2)
        let child = value.makeCashDashboardViewModel().makeNativeCashModel()
        await child.resume(); child.openingAmount = "0.00"; await child.openCash()
        await value.load(); XCTAssertTrue(value.hasPendingOperation)
        XCTAssertTrue(child.hasPendingJournal); XCTAssertEqual(rig.cash.openCalls, 1)
        held.resolve(CashSessionResponse(session: opening())); await task.value
        XCTAssertFalse(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
    }

    func testHeldCashReadCannotPublishAcrossCompletedJournalCycle() async throws {
        let (rig, store, _) = try setup(); let held = PaymentLifetimeHeld<CashCurrentSessionResponse>()
        rig.cash.readHandler = { try await held.value() }; let value = model(rig)
        let task = Task { await value.resume(autoPrepareCash: true) }
        await fulfillment(of: [held.entered], timeout: 2); try cycle(store)
        held.resolve(CashCurrentSessionResponse(session: nil)); await task.value; blocked(value)
        XCTAssertEqual(rig.cash.openCalls, 0); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testStaleCashDenialAfterJournalCycleDoesNotDenyCurrentSale() async throws {
        let (rig, store, _) = try setup(); let held = PaymentLifetimeHeld<CashCurrentSessionResponse>(); var denials = 0
        rig.cash.readHandler = { try await held.value() }; let value = model(rig, denied: { _ in denials += 1 })
        let task = Task { await value.resume() }; await fulfillment(of: [held.entered], timeout: 2)
        try cycle(store); held.fail(forbidden); await task.value
        XCTAssertFalse(value.isAccessDenied); XCTAssertEqual(denials, 0); blocked(value)
    }

    func testRepeatedCurrentReadsNeverReleasePendingRecordWithOpenSession() async throws {
        let (rig, store, directory) = try setup(); try cycle(store, completed: false)
        let bytes = try Data(contentsOf: recordFile(directory)), value = model(rig)
        await value.resume()
        for _ in 0..<3 { let refreshed = await value.refreshForSelectedMode(); XCTAssertFalse(refreshed); blocked(value) }
        XCTAssertEqual(try Data(contentsOf: recordFile(directory)), bytes); XCTAssertEqual(rig.cash.openCalls, 0)
    }

    func testCompletedCycleInvalidatesConfirmationEvenWhenSessionIsUnchanged() async throws {
        let (rig, store, _) = try setup(); let value = model(rig); await value.resume()
        let old = try XCTUnwrap(value.prepareSubmissionConfirmation()); try cycle(store)
        XCTAssertFalse(value.canSubmitConfirmation(old)); await value.submit(old); blocked(value)
        XCTAssertEqual(rig.payments.calls, 0)
        let refreshed = await value.refreshForSelectedMode(); XCTAssertTrue(refreshed)
        XCTAssertEqual(value.currentCashSession, PaymentLifetimeFixture.cash)
        XCTAssertFalse(value.canSubmitConfirmation(old)); XCTAssertNotNil(value.prepareSubmissionConfirmation())
    }

    func testStoreIdentityReplacementAfterReadInvalidatesCashPaymentSnapshot() async throws {
        let (rig, _, directory) = try setup(); let value = model(rig); await value.resume()
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        rig.cash.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "payment-cash-test")
        await value.submit(confirmation); blocked(value); XCTAssertEqual(rig.payments.calls, 0)
    }

    func testOtherOrganizationBranchAndNamespaceDoNotInvalidateConfirmation() async throws {
        let (rig, store, directory) = try setup(); let value = model(rig); await value.resume()
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        try cycle(store, completed: false, organization: "other")
        try cycle(store, completed: false, branch: "other")
        let other = SaleCommandOutcomeStore(directory: directory, namespace: "other")
        try cycle(other, completed: false)
        XCTAssertTrue(value.canSubmitConfirmation(confirmation)); await value.submit(confirmation)
        XCTAssertEqual(rig.payments.calls, 1); XCTAssertNotNil(value.paymentResult)
    }

    func testModeChangeDiscardsHeldCashReplyWithoutRevokingTransfer() async throws {
        let (rig, _, _) = try setup(); let held = PaymentLifetimeHeld<CashCurrentSessionResponse>()
        rig.cash.readHandler = { try await held.value() }; let value = model(rig)
        let task = Task { await value.resume() }; await fulfillment(of: [held.entered], timeout: 2)
        value.selectedMode = .transfer; value.reference = "transfer-reference"
        held.fail(forbidden); await task.value
        XCTAssertFalse(value.isAccessDenied); XCTAssertNil(value.currentCashSession); XCTAssertTrue(value.canSubmitPayment)
    }

    func testFailedCashReadDoesNotCreateJournalOrAutoOpen() async throws {
        for denied in [false, true] {
            let (rig, _, directory) = try setup(); rig.cash.readFailure = denied ? forbidden : offline
            let value = model(rig); await value.resume(autoPrepareCash: true); blocked(value)
            XCTAssertEqual(value.isAccessDenied, denied); XCTAssertEqual(rig.cash.openCalls, 0)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        }
    }

    func testOpenPermissionWithoutCashReadCannotInventAnOpeningBoundary() async throws {
        let (rig, _, directory) = try setup(); rig.cash.session = nil
        let value = model(rig, permissions: ["payments.register", "cash.session.open"])
        await value.resume(autoPrepareCash: true); blocked(value)
        XCTAssertEqual([rig.cash.readCalls, rig.cash.openCalls], [0, 0])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    func testReadAndCollectPermissionWithoutOpenCannotAutomaticallyOpen() async throws {
        let (rig, _, _) = try setup(); rig.cash.session = nil
        let value = model(rig, permissions: ["payments.register", "cash.view"])
        await value.resume(autoPrepareCash: true)
        XCTAssertEqual([rig.cash.readCalls, rig.cash.openCalls], [1, 0]); XCTAssertFalse(value.canSubmitPayment)
    }

    func testCashClaimDoesNotBlockIndependentTransferCardOrCredit() async throws {
        for mode in [PaymentRegisterMode.transfer, .card, .credit] {
            let (rig, store, _) = try setup(); try cycle(store, completed: false)
            let value = model(rig); value.selectedMode = mode; await value.resume(); value.reference = "reference"
            XCTAssertNil(value.cashOutcomeReadMessage)
            let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation()); await value.submit(confirmation)
            XCTAssertEqual(rig.payments.calls + rig.receivables.calls, 1); XCTAssertEqual(rig.cash.readCalls, 0)
            XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        }
    }

    func testCashChangeWhileCustomerWriteIsHeldStopsCollectionAndLeavesSalePending() async throws {
        let (rig, store, _) = try setup(); let value = model(rig); await value.resume()
        value.selectCustomer(PaymentLifetimeFixture.customer, generation: value.accessGeneration)
        let held = PaymentLifetimeHeld<QuickSaleResponse>(); rig.sales.updateHandler = { try await held.value() }
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        let task = Task { await value.submit(confirmation) }; await fulfillment(of: [held.entered], timeout: 2)
        try cycle(store)
        held.resolve(QuickSaleResponse(sale: PaymentLifetimeFixture.sale(customerId: "other_customer"))); await task.value
        XCTAssertEqual(rig.sales.updateCalls, 1); XCTAssertEqual([rig.payments.calls, rig.documents.calls], [0, 0])
        XCTAssertNil(value.paymentResult); XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCashChangeWhilePaymentIsHeldStopsInvoiceAndSaleCompletion() async throws {
        let (rig, store, _) = try setup(); let value = model(rig); await value.resume()
        let held = PaymentLifetimeHeld<PaymentResponse>(); rig.payments.handler = { try await held.value() }
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation(issueElectronicDocumentAfterPayment: true))
        let task = Task { await value.submit(confirmation) }; await fulfillment(of: [held.entered], timeout: 2)
        try cycle(store); held.resolve(PaymentLifetimeFixture.paymentResponse); await task.value
        XCTAssertEqual(rig.payments.calls, 1); XCTAssertEqual(rig.documents.calls, 0)
        XCTAssertNil(value.paymentResult); XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testCashChangeMakesLatePaymentDenialStaleAndKeepsSaleQuarantined() async throws {
        let (rig, store, _) = try setup(); var denials = 0
        let value = model(rig, denied: { _ in denials += 1 }); await value.resume()
        let held = PaymentLifetimeHeld<PaymentResponse>(); rig.payments.handler = { try await held.value() }
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        let task = Task { await value.submit(confirmation) }; await fulfillment(of: [held.entered], timeout: 2)
        try cycle(store); held.fail(forbidden); await task.value
        XCTAssertEqual(denials, 0); XCTAssertFalse(value.isAccessDenied)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testOpeningAndCashPaymentCompleteTheirOwnIndependentRecords() async throws {
        let (rig, store, directory) = try setup(); rig.cash.session = nil
        let value = model(rig); await value.resume(autoPrepareCash: true)
        let cashSnapshot = try store.cashSnapshot(organizationId: "org_test", branchId: "branch_test")
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation()); await value.submit(confirmation)
        XCTAssertEqual([rig.cash.openCalls, rig.payments.calls], [1, 1]); XCTAssertNotNil(value.paymentResult)
        XCTAssertEqual(rig.payments.request?.cashSessionId, "cash_test")
        XCTAssertEqual(try store.cashSnapshot(organizationId: "org_test", branchId: "branch_test"), cashSnapshot)
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(try record(directory)["completed"] as? Bool, true)
    }

    func testNewCashCycleConcealsOldCashResultEvenAfterFreshCurrentGet() async throws {
        let (rig, store, _) = try setup(); let value = model(rig); await value.resume()
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation()); await value.submit(confirmation)
        XCTAssertNotNil(value.paymentResult); XCTAssertNotNil(value.infoMessage)
        try cycle(store)
        XCTAssertNil(value.paymentResult); XCTAssertNil(value.cashMovementResult); XCTAssertNil(value.lastSubmittedMode)
        XCTAssertNil(value.infoMessage); XCTAssertFalse(value.hasCompletedSubmission)
        let refreshed = await value.refreshForSelectedMode(); XCTAssertTrue(refreshed)
        XCTAssertNotNil(value.currentCashSession); XCTAssertNil(value.paymentResult); XCTAssertNil(value.infoMessage)
    }

    func testCashChildOwnClaimDoesNotRevokeParentAndReturnRequiresFreshRead() async throws {
        let (rig, store, _) = try setup(); rig.cash.session = nil
        let value = model(rig); await value.resume(); let generation = value.accessGeneration
        let child = value.makeCashDashboardViewModel().makeNativeCashModel(); await child.resume()
        child.openingAmount = "0.00"
        let held = PaymentLifetimeHeld<CashSessionResponse>(); rig.cash.openHandler = { try await held.value() }
        let task = Task { await child.openCash() }; await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(value.canPresentResult(from: generation)); XCTAssertTrue(child.contextIsCurrent)
        XCTAssertTrue(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        held.resolve(CashSessionResponse(session: opening())); await task.value
        XCTAssertNotNil(child.successMessage); XCTAssertFalse(store.isCashBlocked(organizationId: "org_test", branchId: "branch_test"))
        let count = rig.cash.readCalls
        await value.finishFollowUp(generation: generation, preserveCustomerDraft: false)
        XCTAssertEqual(rig.cash.readCalls, count + 1); XCTAssertTrue(value.canSubmitPayment)
    }

    func testNilStoreAndLegacyAutomaticOpenKeepTheirExistingCompatibility() async throws {
        for native in [false, true] {
            let rig = PaymentCashJournalRig(); rig.cash.session = nil; rig.cash.replayed = true
            rig.cash.reply = PaymentLifetimeFixture.cash
            let value = model(rig, native: native); await value.prepareForCashCollectionIfNeeded()
            XCTAssertEqual(rig.cash.openCalls, 1); XCTAssertTrue(value.canSubmitPayment)
            XCTAssertNil(value.cashOutcomeReadMessage)
        }
    }
}

@MainActor
private final class PaymentCashJournalRig {
    let cash = PaymentCashJournalRepository()
    let sales = PaymentLifetimeSales()
    let payments = PaymentLifetimePayments()
    let receivables = PaymentLifetimeReceivables()
    let documents = PaymentLifetimeDocuments()
}

@MainActor
private final class PaymentCashJournalRepository: CashRepository {
    var commandOutcomeStore: SaleCommandOutcomeStore?
    var session: CashSession? = PaymentLifetimeFixture.cash
    var reply = CashSession(id: "cash_test", branchId: "branch_test", status: "open", openedAt: nil,
        closedAt: nil, openingAmount: MoneyAmount(amount: "0.00"), countedAmount: nil,
        expectedAmount: MoneyAmount(amount: "0.00"))
    var replayed = false
    var readFailure: APIError?
    var openFailure: APIError?
    var readCalls = 0
    var openCalls = 0
    var readHandler: (() async throws -> CashCurrentSessionResponse)?
    var openHandler: (() async throws -> CashSessionResponse)?
    var beforeOpen: ((String, IdempotencyKey, OpenCashSessionRequest) throws -> Void)?
    func current(organizationId: String, branchId: String) async throws -> CashCurrentSessionResponse {
        readCalls += 1
        if let readHandler { return try await readHandler() }
        if let readFailure { throw readFailure }
        return CashCurrentSessionResponse(session: session)
    }
    func open(organizationId: String, idempotencyKey: IdempotencyKey,
              request: OpenCashSessionRequest) async throws -> CashSessionResponse {
        openCalls += 1
        try beforeOpen?(organizationId, idempotencyKey, request)
        if let openFailure { throw openFailure }
        let response: CashSessionResponse
        if let openHandler { response = try await openHandler() }
        else { response = CashSessionResponse(session: reply, idempotencyReplayed: replayed) }
        session = response.session
        return response
    }
    func registerMovement(organizationId: String, cashSessionId: String, idempotencyKey: IdempotencyKey,
                          request: RegisterCashMovementRequest) async throws -> CashMovementResponse {
        throw APIError.transport("Unused test operation")
    }
    func close(organizationId: String, cashSessionId: String, idempotencyKey: IdempotencyKey,
               request: CloseCashSessionRequest) async throws -> CashSessionResponse {
        throw APIError.transport("Unused test operation")
    }
}

@MainActor
extension BusinessPaymentReadLifetimeTests {
    // Decode the server's API spelling instead of echoing the request's wire spelling.
    private func apiReceipt(_ method: String, amount: String = "11.50", currency: String = "USD",
        cash: Bool = false, sale: BusinessSale? = nil) throws -> PaymentResponse {
        let data = try JSONSerialization.data(withJSONObject: [
            "id": "payment_test", "saleId": "sale_test", "status": "registered",
            "method": method, "amount": ["amount": amount, "currency": currency]
        ])
        let record = try JSONDecoder().decode(PaymentRecord.self, from: data)
        return PaymentResponse(payment: record, sale: sale ?? PaymentLifetimeFixture.sale(paymentStatus: "paid"),
            cashSession: cash ? PaymentLifetimeFixture.cash : nil,
            cashMovement: cash ? PaymentLifetimeFixture.movement : nil)
    }

    private func assertReceiptCompleted(_ value: PaymentRegisterViewModel, store: SaleCommandOutcomeStore,
        probes p: PaymentLifetimeProbes, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(value.hasAuthorizedRead, file: file, line: line)
        XCTAssertTrue(value.hasCompletedSubmission, file: file, line: line)
        XCTAssertNotNil(value.paymentResult, file: file, line: line)
        XCTAssertNil(value.paymentOutcomeReadMessage, file: file, line: line)
        XCTAssertNil(value.errorMessage, file: file, line: line)
        XCTAssertFalse(value.hasPendingOperation, file: file, line: line)
        XCTAssertFalse(value.canSubmitPayment, file: file, line: line)
        XCTAssertFalse(try store.snapshot(organizationId: "org_test", saleId: "sale_test").isPending, file: file, line: line)
        XCTAssertEqual(p.payments.calls, 1, file: file, line: line)
    }

    func testServerCashReceiptCompletesJournalAndShowsRegisteredPayment() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        await value.load()
        p.payments.handler = { try self.apiReceipt("cash", cash: true) }
        let confirmation = try XCTUnwrap(value.prepareSubmissionConfirmation())
        await value.submit(confirmation)
        try assertReceiptCompleted(value, store: store, probes: p)
        XCTAssertEqual(p.payments.request?.method, "CASH")
        XCTAssertEqual(value.sale?.paymentStatus, "paid")
        XCTAssertTrue(value.registeredPaymentWasCash)
        await value.submit(confirmation)
        XCTAssertEqual(p.payments.calls, 1)
    }

    func testServerTransferReceiptCompletesWithoutCashOrExtraCommands() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        await transfer(value)
        p.payments.handler = { try self.apiReceipt("transfer") }
        await value.submit(try XCTUnwrap(value.prepareSubmissionConfirmation()))
        try assertReceiptCompleted(value, store: store, probes: p)
        XCTAssertEqual(p.payments.request?.method, "BANK_TRANSFER")
        XCTAssertEqual([p.cash.openCalls, p.sales.updateCalls, p.documents.calls], [0, 0, 0])
    }

    func testServerCardReceiptCompletesWithEstablishedOutgoingWireValue() async throws {
        let (_, store, p) = journalSetup(), value = native(p)
        value.selectedMode = .card; await value.load(); value.reference = "CARD-TEST"
        p.payments.handler = { try self.apiReceipt("card") }
        await value.submit(try XCTUnwrap(value.prepareSubmissionConfirmation()))
        try assertReceiptCompleted(value, store: store, probes: p)
        XCTAssertEqual(p.payments.request?.method, "CARD_MANUAL")
    }

    func testReceiptKnownWireAndApiAliasesCompleteSameMethodOnly() async throws {
        let cases: [(PaymentRegisterMode, String)] = [(.cash, "CASH"), (.transfer, "BANK_TRANSFER"),
            (.transfer, "bank_transfer"), (.card, "CARD_MANUAL"), (.card, "card_manual")]
        for (mode, method) in cases {
            let (_, store, p) = journalSetup(), value = native(p)
            value.selectedMode = mode; await value.load(); value.reference = "REF-TEST"
            p.payments.handler = { try self.apiReceipt(method, cash: mode == .cash) }
            await value.registerPayment()
            try assertReceiptCompleted(value, store: store, probes: p)
        }
    }

    func testUnknownReceiptMethodsCannotCompleteOrBecomeOther() async throws {
        for method in ["", "unknown", "other", "cash_extra", " cash ", "CARD_GATEWAY"] {
            let (_, store, p) = journalSetup(), value = native(p)
            await transfer(value)
            p.payments.handler = { try self.apiReceipt(method) }
            await value.registerPayment()
            hidden(value)
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            XCTAssertEqual(p.payments.calls, 1)
        }
    }

    func testDifferentRecognizedReceiptMethodRemainsQuarantined() async throws {
        for method in ["cash", "card"] {
            let (_, store, p) = journalSetup(), value = native(p)
            await transfer(value)
            p.payments.handler = { try self.apiReceipt(method) }
            await value.registerPayment(issueElectronicDocumentAfterPayment: true)
            hidden(value)
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            XCTAssertEqual([p.payments.calls, p.documents.calls], [1, 0])
        }
    }

    func testApiMethodAliasDoesNotRelaxAmountCurrencyOrSaleValidation() async throws {
        let replies = [try apiReceipt("transfer", amount: "11.51"),
            try apiReceipt("transfer", currency: "EUR"),
            try apiReceipt("transfer", sale: PaymentLifetimeFixture.sale(id: "another_sale", paymentStatus: "paid")),
            try apiReceipt("transfer", sale: PaymentLifetimeFixture.sale(paymentStatus: "paid", total: "99.00"))]
        for reply in replies {
            let (_, store, p) = journalSetup(), value = native(p)
            await transfer(value); p.payments.handler = { reply }
            await value.registerPayment(issueElectronicDocumentAfterPayment: true)
            hidden(value)
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            XCTAssertEqual(p.documents.calls, 0)
        }
    }

    func testServerReceiptSurvivesReconstructionAsCompletedNotPending() async throws {
        let (directory, store, p) = journalSetup(), value = native(p)
        await transfer(value); p.payments.handler = { try self.apiReceipt("transfer") }
        await value.registerPayment(); try assertReceiptCompleted(value, store: store, probes: p)
        p.sales.commandOutcomeStore = SaleCommandOutcomeStore(directory: directory, namespace: "server-test")
        p.sales.sale = PaymentLifetimeFixture.sale(paymentStatus: "paid")
        let reopened = native(p); await transfer(reopened)
        XCTAssertTrue(reopened.hasAuthorizedRead); XCTAssertNil(reopened.paymentOutcomeReadMessage)
        XCTAssertEqual(reopened.sale?.paymentStatus, "paid"); XCTAssertFalse(reopened.canSubmitPayment)
        await reopened.registerPayment(); XCTAssertEqual(p.payments.calls, 1)
    }

    func testOldPendingPaymentIsNotClearedByPaidSaleReadOrAliasRepair() async throws {
        let (directory, store, p) = journalSetup()
        let owner = UUID(), boundary = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        let step = SaleCommandOutcomeStore.StepIdentity(kind: .payment, key: .init(rawValue: "old-payment"))
        try store.beginSequence(organizationId: "org_test", saleId: "sale_test", owner: owner,
            steps: [step], expectedSnapshot: boundary)
        try store.markSequenceStepDispatched(organizationId: "org_test", saleId: "sale_test", owner: owner, step: step)
        let before = try Data(contentsOf: journalFile(directory))
        p.sales.sale = PaymentLifetimeFixture.sale(paymentStatus: "paid")
        let value = native(p); await transfer(value); await value.registerPayment()
        XCTAssertEqual(p.payments.calls, 0); XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(try Data(contentsOf: journalFile(directory)), before)
        let detail = durableParent(p); await detail.resume()
        XCTAssertEqual(detail.sale?.paymentStatus, "paid")
        XCTAssertTrue(detail.commandOutcomeMessage?.contains("La venta figura pagada") == true)
        XCTAssertFalse(detail.canCollect)
    }

    func testPendingPaymentPresentationUsesOneOutcomeExplanation() async throws {
        let (_, _, p) = journalSetup(), value = native(p)
        await transfer(value); p.payments.handler = { throw URLError(.timedOut) }
        await value.registerPayment()
        XCTAssertNotNil(value.errorMessage); XCTAssertNotNil(value.paymentOutcomeReadMessage)
        XCTAssertEqual(value.paymentReadMessage, value.paymentOutcomeReadMessage)
        await value.load()
        XCTAssertEqual(value.paymentReadMessage, value.paymentOutcomeReadMessage)
        XCTAssertEqual(p.payments.calls, 1)
    }

    func testLateApiReceiptAfterContextLossCannotCompleteJournal() async throws {
        let (_, store, p) = journalSetup(); var current = true
        let value = native(p, context: { current }), held = PaymentLifetimeHeld<PaymentResponse>()
        await transfer(value); p.payments.handler = { try await held.value() }
        let task = Task { await value.registerPayment() }
        await fulfillment(of: [held.entered], timeout: 2)
        current = false
        held.resolve(try apiReceipt("transfer")); await task.value
        hidden(value)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(p.payments.calls, 1)
    }

    func testCartPaymentApiReceiptKeepsRouteAndAllowsReturnToPaidSale() async throws {
        let (_, store, p) = journalSetup()
        let cart = SaleCartViewModel(organizationId: "org_test", branchId: "branch_test", activityId: "activity_test",
            revisions: PaymentLifetimeFixture.revisions, effectivePermissions: ["business.full_access", "*"],
            catalogRepository: PreviewCatalogRepository(), salesRepository: p.sales, editingSale: p.sales.sale)
        cart.activateSaleReads(isContextCurrent: { true }, isSurfaceActive: { true })
        cart.saleReadsAppeared(sceneIsActive: true)
        await cart.loadEditingSaleDetailIfNeeded()
        let route = try XCTUnwrap(SaleCartPaymentRoute(cart: cart, sale: try XCTUnwrap(cart.createdSale)) { context in
            self.legacy(p, context: { [context] in context.isCurrent })
        })
        cart.saleReadsChildNavigationBegan()
        let child = route.viewModel.makeNativePaymentModel(); await child.load()
        p.payments.handler = { try self.apiReceipt("cash", cash: true) }
        await child.submit(try XCTUnwrap(child.prepareSubmissionConfirmation()))
        try assertReceiptCompleted(child, store: store, probes: p)
        XCTAssertTrue(route.isCurrent)
        let paid = try XCTUnwrap(child.sale)
        XCTAssertTrue(cart.acceptSaleChildUpdate(paid, from: route.context.ticket))
        XCTAssertTrue(route.isCurrent)
        p.sales.sale = paid
        route.finish(); cart.saleReadsAppeared(sceneIsActive: true)
        await cart.loadEditingSaleDetailIfNeeded()
        XCTAssertEqual(cart.createdSale?.paymentStatus, "paid"); XCTAssertFalse(cart.canCollectCreatedSale)
        XCTAssertEqual(p.payments.calls, 1)
    }

}
