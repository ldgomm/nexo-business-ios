import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessPaymentAccessDenialTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let unauthorized = APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)
    private let offline = APIError.transport("Offline")
    private var denials: [APIError] { [forbidden, unauthorized, .missingAccessToken] }

    private func model(_ p: PaymentAccessProbes, sale: BusinessSale? = nil, withSales: Bool = true, permissions: Set<String> = ["*"], onDenied: @escaping (APIError) -> Void = { _ in }) -> PaymentRegisterViewModel {
        PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test", sale: sale ?? PaymentAccessFixture.sale(), effectivePermissions: permissions, cashRepository: p.cash, paymentsRepository: p.payments, receivablesRepository: p.receivables, documentsRepository: p.documents, salesRepository: withSales ? p.sales : nil, activityId: "activity_test", revisions: PaymentAccessFixture.revisions, onAccessDenied: onDenied)
    }

    private func concealment(_ value: PaymentRegisterViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(value.isAccessDenied, file: file, line: line)
        XCTAssertNil(value.sale, file: file, line: line)
        XCTAssertNil(value.currentCashSession, file: file, line: line)
        XCTAssertNil(value.selectedCustomer, file: file, line: line)
        XCTAssertNil(value.paymentResult, file: file, line: line)
        XCTAssertNil(value.cashMovementResult, file: file, line: line)
        XCTAssertNil(value.receivableResult, file: file, line: line)
        XCTAssertNil(value.electronicDocumentResult, file: file, line: line)
        XCTAssertNil(value.completedSaleForDocuments, file: file, line: line)
        XCTAssertNil(value.lastSubmittedMode, file: file, line: line)
        XCTAssertEqual(value.amount, "", file: file, line: line)
        XCTAssertEqual(value.reference, "", file: file, line: line)
        XCTAssertEqual(value.note, "", file: file, line: line)
        XCTAssertEqual(value.customerId, "", file: file, line: line)
        XCTAssertFalse(value.useDueDate, file: file, line: line)
        XCTAssertFalse(value.canSubmitPayment, file: file, line: line)
        XCTAssertFalse(value.canCreateReceivable, file: file, line: line)
        XCTAssertFalse(value.canIssueElectronicDocumentAfterPayment, file: file, line: line)
        XCTAssertFalse(value.shouldShowPaymentAndIssueElectronicDocumentAction, file: file, line: line)
        XCTAssertFalse(value.shouldShowCashWarning, file: file, line: line)
        XCTAssertFalse(value.shouldPropagateSaleUpdateToParent, file: file, line: line)
        XCTAssertTrue(value.availableModes.isEmpty, file: file, line: line)
        XCTAssertEqual(value.amountMoney, "Acceso restringido", file: file, line: line)
        XCTAssertEqual(value.salePaymentStatusText, "Acceso restringido", file: file, line: line)
        XCTAssertNil(value.infoMessage, file: file, line: line)
        XCTAssertNil(value.makeBusinessDocumentsViewModel(), file: file, line: line)
    }

    func testSalePreparationDenialsClearInputsAndStopCashPreparation() async {
        for error in denials {
            let p = PaymentAccessProbes()
            p.sales.readFailure = error
            let value = model(p)
            value.reference = "Previous reference"
            value.note = "Previous note"
            value.useDueDate = true
            value.selectCustomer(PaymentAccessFixture.customer)
            await value.prepareForCashCollectionIfNeeded()
            concealment(value)
            XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
            XCTAssertEqual([p.cash.readCalls, p.cash.openCalls], [0, 0])
        }
    }

    func testCashReadDenialsStopAutomaticOpeningAndConcealSale() async {
        for error in denials {
            let p = PaymentAccessProbes()
            p.cash.readFailure = error
            let value = model(p)
            await value.prepareForCashCollectionIfNeeded()
            concealment(value)
            XCTAssertEqual(p.cash.readCalls, 1)
            XCTAssertEqual(p.cash.openCalls, 0)
            XCTAssertFalse(value.isLoadingCash)
        }
    }

    func testAutomaticOpeningDenialsStopFallbackRead() async {
        for error in denials {
            let p = PaymentAccessProbes()
            p.cash.session = nil
            p.cash.openFailure = error
            let value = model(p)
            await value.prepareForCashCollectionIfNeeded()
            concealment(value)
            XCTAssertEqual([p.cash.readCalls, p.cash.openCalls], [1, 1])
        }
    }

    func testPaymentDenialsConcealDataAndDoNotIssueDocument() async {
        for error in denials {
            let p = PaymentAccessProbes()
            p.payments.failure = error
            let value = model(p)
            await value.load()
            XCTAssertTrue(value.canSubmitPaymentAndIssueElectronicDocument)
            await value.registerPayment(issueElectronicDocumentAfterPayment: true)
            concealment(value)
            XCTAssertEqual(p.payments.calls, 1)
            XCTAssertEqual(p.documents.calls, 0)
            XCTAssertFalse(value.isSubmitting)
        }
    }

    func testCustomerPersistenceDenialStopsBothPaymentAndCreditChains() async {
        for mode in [PaymentRegisterMode.transfer, .credit] {
            for error in denials {
                let p = PaymentAccessProbes()
                p.sales.updateFailure = error
                let value = model(p)
                value.selectedMode = mode
                value.reference = "REF-TEST"
                value.selectCustomer(PaymentAccessFixture.customer)
                await value.submit()
                concealment(value)
                XCTAssertEqual(p.sales.updateCalls, 1)
                XCTAssertEqual([p.payments.calls, p.receivables.calls, p.documents.calls], [0, 0, 0])
            }
        }
    }

    func testReceivableCreationDenialsClearCreditDraft() async {
        for error in denials {
            let p = PaymentAccessProbes()
            p.receivables.failure = error
            let value = model(p)
            value.selectedMode = .credit
            value.useDueDate = true
            await value.createReceivable()
            concealment(value)
            XCTAssertEqual(p.receivables.calls, 1)
        }
    }

    func testInvoiceDenialsAfterPaymentClearResultsWithoutRepeatingPayment() async {
        for error in denials {
            let p = PaymentAccessProbes()
            p.documents.failure = error
            let value = model(p)
            await value.load()
            await value.registerPayment(issueElectronicDocumentAfterPayment: true)
            concealment(value)
            XCTAssertEqual([p.payments.calls, p.documents.calls], [1, 1])
            XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
            await value.submit(issueElectronicDocumentAfterPayment: true)
            XCTAssertEqual(p.payments.calls, 1)
        }
    }

    func testDenialAfterSuccessfulPaymentAndInvoiceRetiresAllVisibleResults() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        await value.load()
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        XCTAssertNotNil(value.paymentResult)
        XCTAssertNotNil(value.cashMovementResult)
        XCTAssertNotNil(value.electronicDocumentResult)
        value.recordAccessFailure(forbidden)
        concealment(value)
    }

    func testPaymentTransportFailurePreservesDraftWithoutCompleting() async {
        let p = PaymentAccessProbes()
        p.payments.failure = offline
        let value = model(p)
        value.selectedMode = .transfer
        value.reference = "REF-TEST"
        value.note = "Note"
        await value.registerPayment()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNotNil(value.sale)
        XCTAssertEqual(value.reference, "REF-TEST")
        XCTAssertEqual(value.note, "Note")
        XCTAssertNil(value.paymentResult)
        XCTAssertFalse(value.hasCompletedSubmission)
    }

    func testInvoiceTransportFailurePreservesConfirmedPaymentAndPreventsDuplicate() async {
        let p = PaymentAccessProbes()
        p.documents.failure = offline
        let value = model(p)
        await value.load()
        await value.registerPayment(issueElectronicDocumentAfterPayment: true)
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNotNil(value.paymentResult)
        XCTAssertEqual(value.sale?.paymentStatus, "paid")
        XCTAssertTrue(value.errorMessage?.contains("No vuelvas a confirmar el cobro") == true)
        await value.registerPayment()
        XCTAssertEqual(p.payments.calls, 1)
    }

    func testSalePreparationTransportFailureDoesNotStartAutomaticCashCommands() async {
        let p = PaymentAccessProbes()
        p.sales.readFailure = offline
        let value = model(p)
        await value.prepareForCashCollectionIfNeeded()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNotNil(value.sale)
        XCTAssertNotNil(value.errorMessage)
        XCTAssertEqual([p.cash.readCalls, p.cash.openCalls], [0, 0])
    }

    func testCashReadTransportFailureCannotTriggerAutomaticOpening() async {
        let p = PaymentAccessProbes()
        p.cash.readFailure = offline
        let value = model(p)
        await value.prepareForCashCollectionIfNeeded()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNotNil(value.sale)
        XCTAssertEqual(p.cash.openCalls, 0)
        XCTAssertNotNil(value.errorMessage)
    }

    func testLegacyCashPermissionErrorIsHumanizedWithoutAutomaticOpening() async {
        let p = PaymentAccessProbes()
        p.cash.readFailure = .server(statusCode: 422, code: nil, message: "Missing required permission: cash.session.view_current.", requestId: nil)
        let value = model(p)
        await value.prepareForCashCollectionIfNeeded()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertFalse(value.errorMessage?.contains("cash.session") == true)
        XCTAssertEqual(p.cash.openCalls, 0)
    }

    func testFreshPaidSaleReadRecoversDisplayWithoutRecoveringOldPaymentOrAllowingCollection() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        value.recordAccessFailure(forbidden)
        p.sales.sale = PaymentAccessFixture.sale(paymentStatus: "paid", total: "42.00")
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.sale?.totals.grandTotal.amount, "42.00")
        XCTAssertEqual(value.amount, "42.00")
        XCTAssertNil(value.paymentResult)
        XCTAssertNil(value.electronicDocumentResult)
        XCTAssertFalse(value.saleNeedsCollection)
        XCTAssertFalse(value.canSubmitPayment)
    }

    func testFailedRecoveryOrDifferentSaleIdentityCannotLiftDenial() async {
        for variant in 0..<4 {
            let p = PaymentAccessProbes()
            let value = model(p)
            value.recordAccessFailure(forbidden)
            switch variant {
            case 0: p.sales.readFailure = offline
            case 1: p.sales.sale = PaymentAccessFixture.sale(id: "other_sale")
            case 2: p.sales.sale = PaymentAccessFixture.sale(organization: "other_org")
            default: p.sales.sale = PaymentAccessFixture.sale(branch: "other_branch")
            }
            await value.load()
            concealment(value)
            XCTAssertEqual(p.cash.readCalls, 0)
        }
    }

    func testMissingSaleRepositoryCannotRecoverFromCashOnly() async {
        let p = PaymentAccessProbes()
        let value = model(p, withSales: false)
        value.recordAccessFailure(forbidden)
        await value.load()
        concealment(value)
        XCTAssertEqual(p.cash.readCalls, 0)
        XCTAssertTrue(value.errorMessage?.contains("Vuelve al detalle") == true)
    }

    func testModeChangeAndCashOnlyRefreshCannotLiftDenial() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        value.recordAccessFailure(forbidden)
        for mode in PaymentRegisterMode.allCases {
            value.selectedMode = mode
            value.resetResultMessages()
            await value.refreshForSelectedMode()
            concealment(value)
        }
        XCTAssertEqual(p.cash.readCalls, 0)
    }

    func testDeniedActionsAndCustomerSelectionCannotRestoreData() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        value.recordAccessFailure(forbidden)
        value.selectCustomer(PaymentAccessFixture.customer)
        value.clearCustomer()
        await value.registerPayment()
        await value.createReceivable()
        await value.issueElectronicInvoiceAfterPayment()
        concealment(value)
        XCTAssertEqual([p.payments.calls, p.receivables.calls, p.documents.calls], [0, 0, 0])
        XCTAssertEqual(value.submitConfirmationMessage, BusinessReadAccessState.restrictedMessage)
    }

    func testLateCashSuccessCannotRestoreSessionAfterDenial() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        let held = PaymentAccessHeld<CashCurrentSessionResponse>()
        p.cash.readHandler = { try await held.value() }
        let task = Task { await value.refreshForSelectedMode() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        held.resolve(CashCurrentSessionResponse(session: PaymentAccessFixture.cash))
        await task.value
        concealment(value)
    }

    func testLateCashSuccessAfterModeChangeDoesNotPopulateTransfer() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        let held = PaymentAccessHeld<CashCurrentSessionResponse>()
        p.cash.readHandler = { try await held.value() }
        let task = Task { await value.refreshForSelectedMode() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.selectedMode = .transfer
        held.resolve(CashCurrentSessionResponse(session: PaymentAccessFixture.cash))
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNil(value.currentCashSession)
        XCTAssertEqual(value.selectedMode, .transfer)
    }

    func testModeChangeCannotHideAnExplicitDenialFromPendingCashRead() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        let held = PaymentAccessHeld<CashCurrentSessionResponse>()
        p.cash.readHandler = { try await held.value() }
        let task = Task { await value.refreshForSelectedMode() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.selectedMode = .transfer
        held.fail(forbidden)
        await task.value
        concealment(value)
    }

    func testLateAutomaticOpeningSuccessCannotRestoreDeniedForm() async {
        let p = PaymentAccessProbes()
        p.cash.session = nil
        let value = model(p)
        let held = PaymentAccessHeld<CashSessionResponse>()
        p.cash.openHandler = { try await held.value() }
        let task = Task { await value.prepareForCashCollectionIfNeeded() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        held.resolve(CashSessionResponse(session: PaymentAccessFixture.cash))
        await task.value
        concealment(value)
        XCTAssertEqual(p.cash.readCalls, 1)
    }

    func testLatePaymentSuccessCannotOverwriteRecoveredSaleOrStartInvoice() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        value.selectedMode = .transfer
        value.reference = "REF-TEST"
        let held = PaymentAccessHeld<PaymentResponse>()
        p.payments.handler = { try await held.value() }
        let task = Task { await value.registerPayment(issueElectronicDocumentAfterPayment: true) }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        p.sales.sale = PaymentAccessFixture.sale(total: "42.00")
        await value.load()
        held.resolve(PaymentAccessFixture.paymentResponse)
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.sale?.totals.grandTotal.amount, "42.00")
        XCTAssertNil(value.paymentResult)
        XCTAssertEqual(p.documents.calls, 0)
    }

    func testLatePaymentDenialCannotInvalidateRecoveredGeneration() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        value.selectedMode = .transfer
        value.reference = "REF-TEST"
        let held = PaymentAccessHeld<PaymentResponse>()
        p.payments.handler = { try await held.value() }
        let task = Task { await value.registerPayment() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        await value.load()
        let generation = value.accessGeneration
        held.fail(unauthorized)
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.accessGeneration, generation)
        XCTAssertNil(value.errorMessage)
    }

    func testLateInvoiceResponseCannotRestoreDocumentAfterRecovery() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        value.selectedMode = .transfer
        value.reference = "REF-TEST"
        let held = PaymentAccessHeld<BusinessElectronicDocumentIssueResponse>()
        p.documents.handler = { try await held.value() }
        let task = Task { await value.registerPayment(issueElectronicDocumentAfterPayment: true) }
        await fulfillment(of: [held.entered], timeout: 3)
        XCTAssertNotNil(value.paymentResult)
        value.recordAccessFailure(forbidden)
        await value.load()
        held.resolve(PaymentAccessFixture.documentResponse)
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNil(value.paymentResult)
        XCTAssertNil(value.electronicDocumentResult)
        XCTAssertFalse(value.sale?.hasElectronicDocumentRegistered == true)
    }

    func testLateCreditResponseCannotRepopulateRecoveredForm() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        value.selectedMode = .credit
        let held = PaymentAccessHeld<ReceivableResponse>()
        p.receivables.handler = { try await held.value() }
        let task = Task { await value.createReceivable() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        await value.load()
        held.resolve(ReceivableResponse(receivable: PaymentAccessFixture.receivable))
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNil(value.receivableResult)
        XCTAssertEqual(value.sale?.paymentStatus, "unpaid")
    }

    func testLateCustomerPersistenceCannotContinuePaymentAfterRecovery() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        value.selectedMode = .transfer
        value.reference = "REF-TEST"
        value.selectCustomer(PaymentAccessFixture.customer)
        let held = PaymentAccessHeld<QuickSaleResponse>()
        p.sales.updateHandler = { try await held.value() }
        let task = Task { await value.registerPayment() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        await value.load()
        held.resolve(QuickSaleResponse(sale: PaymentAccessFixture.sale(customerId: "other_customer")))
        await task.value
        XCTAssertEqual(p.payments.calls, 0)
        XCTAssertEqual(value.sale?.customerId, "customer_test")
        XCTAssertNil(value.selectedCustomer)
    }

    func testSaleReadStartedBeforeDenialCannotRecoverForm() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        let held = PaymentAccessHeld<BusinessSaleDetailResponse>()
        p.sales.readHandler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        held.resolve(BusinessSaleDetailResponse(sale: PaymentAccessFixture.sale()))
        await task.value
        concealment(value)
        XCTAssertEqual(p.cash.readCalls, 0)
    }

    func testReadinessLoadsAreSingleFlightAndBlockSubmission() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        value.selectedMode = .transfer
        value.reference = "REF-TEST"
        let held = PaymentAccessHeld<BusinessSaleDetailResponse>()
        p.sales.readHandler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.load()
        await value.submit()
        XCTAssertEqual(p.sales.readCalls, 1)
        XCTAssertEqual(p.payments.calls, 0)
        held.resolve(BusinessSaleDetailResponse(sale: PaymentAccessFixture.sale()))
        await task.value
    }

    func testCashReadsAreSingleFlight() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        let held = PaymentAccessHeld<CashCurrentSessionResponse>()
        p.cash.readHandler = { try await held.value() }
        let task = Task { await value.refreshForSelectedMode() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.refreshForSelectedMode()
        XCTAssertEqual(p.cash.readCalls, 1)
        held.resolve(CashCurrentSessionResponse(session: PaymentAccessFixture.cash))
        await task.value
    }

    func testAutomaticPreparationIsSingleFlightAndRetainsMutationIdentity() async {
        let p = PaymentAccessProbes()
        p.cash.session = nil
        let value = model(p)
        let held = PaymentAccessHeld<CashSessionResponse>()
        p.cash.openHandler = { try await held.value() }
        let task = Task { await value.prepareForCashCollectionIfNeeded() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.prepareForCashCollectionIfNeeded()
        XCTAssertEqual([p.sales.readCalls, p.cash.readCalls, p.cash.openCalls], [1, 1, 1])
        XCTAssertEqual(p.cash.openKey?.rawValue, p.cash.openRequest?.requestId)
        held.resolve(CashSessionResponse(session: PaymentAccessFixture.cash))
        await task.value
        XCTAssertNotNil(value.currentCashSession)
    }

    func testPaymentCommandSnapshotsInputBeforeCustomerAwaitAndRejectsDuplicate() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        value.selectedMode = .transfer
        value.reference = "ORIGINAL-REF"
        value.amount = "11.50"
        value.selectCustomer(PaymentAccessFixture.customer)
        let held = PaymentAccessHeld<QuickSaleResponse>()
        p.sales.updateHandler = { try await held.value() }
        let task = Task { await value.registerPayment() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.selectedMode = .card
        value.reference = "LATER-REF"
        value.amount = "9.00"
        await value.registerPayment()
        held.resolve(QuickSaleResponse(sale: PaymentAccessFixture.sale(customerId: "other_customer")))
        await task.value
        XCTAssertEqual(p.payments.calls, 1)
        XCTAssertEqual(p.payments.request?.reference, "ORIGINAL-REF")
        XCTAssertEqual(p.payments.request?.amount, "11.50")
        XCTAssertEqual(p.payments.request?.method, BusinessPaymentMethod.transfer.rawValue)
        XCTAssertEqual(p.payments.key?.rawValue, p.payments.request?.requestId)
        XCTAssertEqual(value.lastSubmittedMode, .transfer)
    }

    func testDenialDuringCustomerPersistenceStopsCreditCreation() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        value.selectedMode = .credit
        value.selectCustomer(PaymentAccessFixture.customer)
        let held = PaymentAccessHeld<QuickSaleResponse>()
        p.sales.updateHandler = { try await held.value() }
        let task = Task { await value.createReceivable() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        held.resolve(QuickSaleResponse(sale: PaymentAccessFixture.sale(customerId: "other_customer")))
        await task.value
        concealment(value)
        XCTAssertEqual(p.receivables.calls, 0)
    }

    func testCashChildDenialPropagatesToPaymentForm() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        await value.load()
        value.makeCashDashboardViewModel().recordAccessFailure(forbidden)
        concealment(value)
    }

    func testCustomerPickerSearchDenialPropagatesToPaymentForm() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        p.customers.failure = forbidden
        let picker = value.makeCustomerPickerViewModel(customersRepository: p.customers)
        await picker.search()
        XCTAssertTrue(picker.isAccessDenied)
        concealment(value)
    }

    func testOldCashAndPickerChildrenCannotInvalidateRecoveredForm() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        let cash = value.makeCashDashboardViewModel()
        let picker = value.makeCustomerPickerViewModel(customersRepository: p.customers)
        value.recordAccessFailure(forbidden)
        await value.load()
        cash.recordAccessFailure(forbidden)
        picker.recordAccessFailure(forbidden)
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNotNil(value.sale)
    }

    func testOldCustomerSelectionCallbackCannotApplyAfterRecovery() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        let generation = value.accessGeneration
        value.recordAccessFailure(forbidden)
        await value.load()
        value.selectCustomer(PaymentAccessFixture.customer, generation: generation)
        XCTAssertNil(value.selectedCustomer)
        XCTAssertEqual(value.customerId, "customer_test")
    }

    func testPaymentDenialPropagatesThroughSaleDetailCallback() async {
        let p = PaymentAccessProbes()
        var callbacks = 0
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test", revisions: PaymentAccessFixture.revisions, initialSale: PaymentAccessFixture.sale(), effectivePermissions: ["*"], salesRepository: p.sales, onAccessDenied: { _ in callbacks += 1 })
        let child = parent.makePaymentRegisterViewModel(cashRepository: p.cash, paymentsRepository: p.payments, receivablesRepository: p.receivables, documentsRepository: p.documents)
        XCTAssertNotNil(child)
        child?.recordAccessFailure(forbidden)
        XCTAssertTrue(parent.isAccessDenied)
        XCTAssertNil(parent.sale)
        XCTAssertEqual(callbacks, 1)
        XCTAssertNil(parent.makePaymentRegisterViewModel(cashRepository: p.cash, paymentsRepository: p.payments, receivablesRepository: p.receivables))
    }

    func testOldPaymentChildCannotInvalidateRecoveredSaleDetail() async {
        let p = PaymentAccessProbes()
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test", revisions: PaymentAccessFixture.revisions, initialSale: PaymentAccessFixture.sale(), effectivePermissions: ["*"], salesRepository: p.sales)
        let child = parent.makePaymentRegisterViewModel(cashRepository: p.cash, paymentsRepository: p.payments, receivablesRepository: p.receivables)
        parent.recordAccessFailure(forbidden)
        await parent.load()
        child?.recordAccessFailure(forbidden)
        XCTAssertFalse(parent.isAccessDenied)
        XCTAssertNotNil(parent.sale)
    }

    func testDocumentCallbacksRequireCurrentGenerationAndExactSale() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        let generation = value.accessGeneration
        value.recordAccessFailure(forbidden)
        XCTAssertFalse(value.applyDocumentSaleUpdate(PaymentAccessFixture.sale(), generation: generation))
        await value.load()
        XCTAssertFalse(value.applyDocumentSaleUpdate(PaymentAccessFixture.sale(), generation: generation))
        XCTAssertFalse(value.applyDocumentSaleUpdate(PaymentAccessFixture.sale(id: "other_sale"), generation: value.accessGeneration))
        XCTAssertTrue(value.applyDocumentSaleUpdate(PaymentAccessFixture.sale(paymentStatus: "paid"), generation: value.accessGeneration))
        XCTAssertEqual(value.sale?.paymentStatus, "paid")
    }

    func testAuthorizedEmptyCashReadCanStillOpenCashNormally() async {
        let p = PaymentAccessProbes()
        p.cash.session = nil
        let value = model(p)
        await value.prepareForCashCollectionIfNeeded()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual([p.cash.readCalls, p.cash.openCalls], [1, 1])
        XCTAssertEqual(p.cash.openRequest?.openingAmount, "0.00")
        XCTAssertTrue(value.canSubmitPayment)
    }

    func testOrdinaryRefreshAndInvoiceCannotRaceUnfinishedPayment() async {
        let p = PaymentAccessProbes()
        let value = model(p)
        value.selectedMode = .transfer
        value.reference = "REF-TEST"
        let held = PaymentAccessHeld<PaymentResponse>()
        p.payments.handler = { try await held.value() }
        let task = Task { await value.registerPayment() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.load()
        await value.issueElectronicInvoiceAfterPayment()
        await value.prepareForCashCollectionIfNeeded()
        XCTAssertEqual(p.sales.readCalls, 0)
        XCTAssertEqual(p.documents.calls, 0)
        held.resolve(PaymentAccessFixture.paymentResponse)
        await task.value
        XCTAssertEqual(value.sale?.paymentStatus, "paid")
    }

    func testPaidSalePreparationCannotOpenNewCashSession() async {
        let p = PaymentAccessProbes()
        p.sales.sale = PaymentAccessFixture.sale(paymentStatus: "paid")
        p.cash.session = nil
        let value = model(p)
        await value.prepareForCashCollectionIfNeeded()
        XCTAssertEqual(p.cash.openCalls, 0)
        XCTAssertFalse(value.canSubmitPayment)
    }
}

@MainActor
private final class PaymentAccessProbes {
    let cash = PaymentAccessCash()
    let sales = PaymentAccessSales()
    let payments = PaymentAccessPayments()
    let receivables = PaymentAccessReceivables()
    let documents = PaymentAccessDocuments()
    let customers = PaymentAccessCustomers()
}

@MainActor
private enum PaymentAccessFixture {
    static let revisions = BusinessRevisions(catalogRevision: "cat_test", taxConfigurationRevision: "tax_test")
    static func sale(id: String = "sale_test", organization: String = "org_test", branch: String = "branch_test", customerId: String = "customer_test", paymentStatus: String = "unpaid", total: String = "11.50") -> BusinessSale {
        BusinessSale(id: id, organizationId: organization, branchId: branch, activityId: "activity_test", customerId: customerId, customerName: "Cliente de prueba", status: "confirmed", paymentStatus: paymentStatus, documentStatus: "not_required", totals: SaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "10.00"), discountTotal: MoneyAmount(amount: "0.00"), taxTotal: MoneyAmount(amount: "1.50"), grandTotal: MoneyAmount(amount: total)), items: [BusinessSaleItem(id: "item_test", name: "Producto de prueba", quantity: "1", taxProfileCode: "IVA15", taxTreatment: "taxed", taxRate: "15", sriTaxCode: "2", sriRateCode: "4")])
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
private final class PaymentAccessHeld<Value> {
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
private final class PaymentAccessCash: CashRepository {
    var session: CashSession? = PaymentAccessFixture.cash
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
        return CashSessionResponse(session: PaymentAccessFixture.cash)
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
private final class PaymentAccessSales: SalesRepository {
    var sale = PaymentAccessFixture.sale()
    var readFailure: APIError?
    var updateFailure: APIError?
    var readCalls = 0
    var updateCalls = 0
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
        if let updateHandler { return try await updateHandler() }
        if let updateFailure { throw updateFailure }
        return QuickSaleResponse(sale: PaymentAccessFixture.sale(customerId: request.customerId ?? "customer_test"))
    }

    func getSale(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessSaleDetailResponse {
        readCalls += 1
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
private final class PaymentAccessPayments: PaymentsRepository {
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
        return PaymentAccessFixture.paymentResponse
    }

}

@MainActor
private final class PaymentAccessReceivables: ReceivablesRepository {
    var failure: APIError?
    var calls = 0
    var handler: (() async throws -> ReceivableResponse)?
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
        if let handler { return try await handler() }
        if let failure { throw failure }
        return ReceivableResponse(receivable: PaymentAccessFixture.receivable)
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
private final class PaymentAccessDocuments: BusinessDocumentsRepository {
    var failure: APIError?
    var calls = 0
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
        if let handler { return try await handler() }
        if let failure { throw failure }
        return PaymentAccessFixture.documentResponse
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
private final class PaymentAccessCustomers: CustomersRepository {
    var failure: APIError?
    func search(
        organizationId: String,
        query: String,
        limit: Int
    ) async throws -> CustomersSearchResponse {
        if let failure { throw failure }
        return CustomersSearchResponse(customers: [PaymentAccessFixture.customer])
    }

    func create(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CreateCustomerRequest
    ) async throws -> CustomerResponse {
        throw APIError.transport("Unused test operation")
    }

}

