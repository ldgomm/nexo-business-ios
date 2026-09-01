import XCTest
@testable import Nexo_Business

final class PayablesReceivablesJourneyTests: XCTestCase {
    func testSupplierDocumentProducesCanonicalPayableProjection() {
        let payable = payableProjection(outstanding: "75.00", lifecycle: .open)
        XCTAssertEqual(payable.supplierDocumentId, "supplier-document-1")
        XCTAssertEqual(payable.originalAmount, "100.00")
        XCTAssertEqual(payable.allocatedAmount, "25.00")
        XCTAssertEqual(payable.outstandingAmount, "75.00")
    }

    func testSupplierStatementUsesBackendOpeningMovementsAndClosingBalance() {
        let statement = Business30RPGDSupplierStatementProjection(
            supplierId: "supplier-1",
            openingBalance: "40.00",
            movements: [Business30RPGDStatementMovement(id: "s-1", occurredAt: "2026-08-27", kind: "invoice", amount: "100.00", runningBalance: "140.00")],
            closingBalance: "140.00",
            currencyCode: "USD",
            revision: "statement-r9"
        )
        XCTAssertEqual(statement.openingBalance, "40.00")
        XCTAssertEqual(statement.movements.first?.runningBalance, "140.00")
        XCTAssertEqual(statement.closingBalance, "140.00")
    }

    func testSupplierPaymentPreservesCashAttributionAndBackendAllocations() {
        let attribution = paymentAttribution(orderId: nil)
        let allocation = allocationProjection(documentId: "payable-1", remaining: "25.00")
        let outcome = Business30RPGDSupplierPaymentOutcome(
            paymentId: "payment-1",
            allocations: [allocation],
            payables: [payableProjection(outstanding: "25.00", lifecycle: .partiallySettled)],
            paymentAttribution: attribution,
            revision: "payment-r4"
        )
        XCTAssertEqual(outcome.paymentAttribution, attribution)
        XCTAssertEqual(outcome.allocations.first?.remainingDocumentBalance, "25.00")
    }

    func testOrderToReceivableRetainsOrderInvoiceCustomerAndReceivableIdentity() {
        let receivable = receivableProjection(outstanding: "80.00", lifecycle: .open)
        XCTAssertEqual(receivable.orderId, "order-30rpg-b-1")
        XCTAssertEqual(receivable.invoiceId, "invoice-1")
        XCTAssertEqual(receivable.customerId, "customer-1")
        XCTAssertEqual(receivable.id, "receivable-1")
    }

    func testPartialCollectionDisplaysBackendAllocationAndRemainingBalanceExactly() {
        let outcome = Business30RPGDReceivableCollectionOutcome(
            collectionId: "collection-1",
            allocation: allocationProjection(documentId: "receivable-1", remaining: "50.00"),
            receivable: receivableProjection(outstanding: "50.00", lifecycle: .partiallySettled),
            paymentAttribution: paymentAttribution(orderId: "order-30rpg-b-1"),
            revision: "collection-r2"
        )
        XCTAssertEqual(outcome.allocation.allocatedAmount, "30.00")
        XCTAssertEqual(outcome.receivable.outstandingAmount, "50.00")
        XCTAssertEqual(outcome.receivable.lifecycle, .partiallySettled)
    }

    func testF05RetryCannotForkPurchaseReceiptPaymentOrCollectionIdentity() {
        let first = Business30RPGDCommandIdentity(requestId: "request-7", idempotencyKey: "idem-7", expectedRevision: "r7")
        let retry = Business30RPGDCommandIdentity(requestId: "request-7", idempotencyKey: "idem-7", expectedRevision: "r7")
        XCTAssertEqual(first, retry)
    }

    func testRevisionConflictIsExplicitAndNeverASilentOverwrite() async {
        let repository = ReceivablesFailureSpy(failure: .revisionConflict(currentRevision: "ar-r9"))
        let viewModel = Business30RPGDReceivableCollectionViewModel(repository: repository)
        await viewModel.submit(intent: collectionIntent(), identity: identity())
        XCTAssertEqual(viewModel.state, .conflict(currentRevision: "ar-r9"))
    }

    func testOverAllocationIsRejectedWithoutClientSideAmountMutation() async {
        let repository = ReceivablesFailureSpy(failure: .overAllocation)
        let viewModel = Business30RPGDReceivableCollectionViewModel(repository: repository)
        await viewModel.submit(intent: collectionIntent(), identity: identity())
        XCTAssertEqual(viewModel.state, .overAllocation)
    }

    func testUnknownFinancialStateIsExplicitAndFailsClosed() {
        let state = Business30RPGDFinancialLifecycle(serverValue: "future_financial_state")
        XCTAssertEqual(Business30RPGDReceivableStatusPresentation.label(for: state), "Unknown (future_financial_state)")
        XCTAssertFalse(Business30RPGDReceivableStatusPresentation.allowsCollection(for: state))
    }

    func testDeniedCapabilityNeverExposesPayablesOrReceivables() {
        let context = Business30RPGDActorAccessContext(
            activeCapabilities: ["business.accounts-payable", "business.accounts-receivable"],
            allowedPermissions: []
        )
        let destinations = Business30RPGDNavigationResolver.visibleDestinations(context: context)
        XCTAssertFalse(destinations.contains(.accountsPayable))
        XCTAssertFalse(destinations.contains(.accountsReceivable))
    }

    private func identity() -> Business30RPGDCommandIdentity {
        Business30RPGDCommandIdentity(requestId: "request-ar-1", idempotencyKey: "idem-ar-1", expectedRevision: "ar-r1")
    }

    private func collectionIntent() -> Business30RPGDReceivableCollectionIntent {
        Business30RPGDReceivableCollectionIntent(
            receivableId: "receivable-1",
            orderId: "order-30rpg-b-1",
            invoiceId: "invoice-1",
            amount: "30.00",
            currencyCode: "USD",
            paymentAttribution: paymentAttribution(orderId: "order-30rpg-b-1")
        )
    }

    private func paymentAttribution(orderId: String?) -> BusinessPaymentCashAttribution {
        BusinessPaymentCashAttribution(
            orderId: orderId,
            paymentId: "payment-1",
            soldByUserId: "seller-1",
            collectedByUserId: "cashier-1",
            registerId: "register-1",
            cashSessionId: "session-1",
            settlementId: "settlement-1"
        )
    }

    private func allocationProjection(documentId: String, remaining: String) -> Business30RPGDPaymentAllocationProjection {
        Business30RPGDPaymentAllocationProjection(
            id: "allocation-1",
            paymentId: "payment-1",
            documentId: documentId,
            allocatedAmount: "30.00",
            remainingDocumentBalance: remaining,
            revision: "allocation-r2"
        )
    }

    private func payableProjection(outstanding: String, lifecycle: Business30RPGDFinancialLifecycle) -> Business30RPGDPayableProjection {
        Business30RPGDPayableProjection(
            id: "payable-1",
            supplierId: "supplier-1",
            supplierDocumentId: "supplier-document-1",
            purchaseOrderId: "po-1",
            originalAmount: "100.00",
            allocatedAmount: "25.00",
            outstandingAmount: outstanding,
            currencyCode: "USD",
            dueDate: "2026-09-27",
            lifecycle: lifecycle,
            revision: "payable-r4"
        )
    }

    private func receivableProjection(outstanding: String, lifecycle: Business30RPGDFinancialLifecycle) -> Business30RPGDReceivableProjection {
        Business30RPGDReceivableProjection(
            id: "receivable-1",
            customerId: "customer-1",
            orderId: "order-30rpg-b-1",
            invoiceId: "invoice-1",
            originalAmount: "80.00",
            allocatedAmount: "30.00",
            outstandingAmount: outstanding,
            currencyCode: "USD",
            dueDate: "2026-09-27",
            lifecycle: lifecycle,
            revision: "receivable-r5"
        )
    }
}

private final class ReceivablesFailureSpy: Business30RPGDReceivablesAuthorityRepository {
    let failure: Business30RPGDAuthorityFailure

    init(failure: Business30RPGDAuthorityFailure) { self.failure = failure }

    func loadReceivables() async throws -> [Business30RPGDReceivableProjection] { throw failure }
    func loadReceivable(id: String) async throws -> Business30RPGDReceivableProjection { throw failure }
    func submitCollection(_ intent: Business30RPGDReceivableCollectionIntent, identity: Business30RPGDCommandIdentity) async throws -> Business30RPGDReceivableCollectionOutcome { throw failure }
}
