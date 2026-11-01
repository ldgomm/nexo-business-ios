import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSaleDocumentsAccessDenialTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let unauthorized = APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)
    private let offline = APIError.transport("Offline")
    private let taxBlocker = APIError.server(statusCode: 422, code: nil, message: "NO_SRI_TAX_CODE", requestId: nil)
    private var denials: [APIError] { [forbidden, unauthorized, .missingAccessToken] }
    private enum Action: CaseIterable { case ticket, physical, invoice }

    private func model(_ p: SaleDocumentsAccessProbes, sale: BusinessSale? = nil, withSales: Bool = true, permissions: Set<String> = ["*"], onDenied: @escaping (APIError) -> Void = { _ in }) -> BusinessDocumentsViewModel {
        let value = BusinessDocumentsViewModel(organizationId: "org_test", sale: sale ?? SaleDocumentsAccessFixture.sale(), effectivePermissions: permissions, branchId: "branch_test", activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions, documentsRepository: p.documents, salesRepository: withSales ? p.sales : nil, onAccessDenied: onDenied)
        value.note = "Nota de prueba"
        value.physicalSaleNoteNumber = " PHYSICAL-001 "
        return value
    }

    private func run(_ action: Action, _ value: BusinessDocumentsViewModel) async {
        switch action {
        case .ticket: await value.generateInternalTicket()
        case .physical: await value.registerPhysicalSaleNote()
        case .invoice: await value.issueElectronicInvoice()
        }
    }

    private func concealment(_ value: BusinessDocumentsViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(value.isAccessDenied, file: file, line: line)
        XCTAssertNil(value.sale, file: file, line: line)
        XCTAssertTrue(value.documents.isEmpty, file: file, line: line)
        XCTAssertNil(value.latestElectronicInvoice, file: file, line: line)
        XCTAssertEqual(value.note, "", file: file, line: line)
        XCTAssertEqual(value.physicalSaleNoteNumber, "", file: file, line: line)
        XCTAssertNil(value.infoMessage, file: file, line: line)
        XCTAssertNil(value.serverInvoiceBlockerMessage, file: file, line: line)
        XCTAssertFalse(value.canGenerateInternalTicket, file: file, line: line)
        XCTAssertFalse(value.canRegisterPhysicalSaleNote, file: file, line: line)
        XCTAssertFalse(value.canIssueElectronicInvoice, file: file, line: line)
        XCTAssertFalse(value.shouldShowElectronicInvoiceButton, file: file, line: line)
        XCTAssertFalse(value.hasAnyDocumentAction, file: file, line: line)
        XCTAssertFalse(value.hasElectronicInvoiceRegistered, file: file, line: line)
        XCTAssertFalse(value.hasVerifiedDocumentList, file: file, line: line)
        XCTAssertEqual(value.electronicInvoiceStatusText, "Acceso restringido", file: file, line: line)
        XCTAssertEqual(value.electronicInvoiceDescription, "Acceso restringido", file: file, line: line)
        XCTAssertNil(value.electronicInvoiceBlockedReason, file: file, line: line)
        XCTAssertNil(value.makeElectronicDocumentDetailViewModel(for: SaleDocumentsAccessFixture.document()), file: file, line: line)
    }

    func testListDenialsRetireEmbeddedInvoiceAndDrafts() async {
        for error in denials {
            let p = SaleDocumentsAccessProbes()
            p.documents.listFailure = error
            let sale = SaleDocumentsAccessFixture.sale().replacingElectronicDocument(SaleDocumentsAccessFixture.document())
            let value = model(p, sale: sale)
            await value.load()
            concealment(value)
            XCTAssertEqual(value.errorMessage, error.userMessage)
            XCTAssertEqual(p.documents.listCalls, 1)
        }
    }

    func testAllThreeCommandDenialsRetireSaleAndDrafts() async {
        for action in Action.allCases {
            for error in denials {
                let p = SaleDocumentsAccessProbes()
                p.documents.commandFailure = error
                let value = model(p)
                XCTAssertTrue(value.canIssueElectronicInvoice)
                await run(action, value)
                concealment(value)
                XCTAssertEqual(p.documents.commandCalls, 1)
                XCTAssertFalse(value.isBusy)
            }
        }
    }

    func testDeniedPhysicalCommandRetiresPreviouslyGeneratedTicket() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        await value.generateInternalTicket()
        XCTAssertFalse(value.documents.isEmpty)
        p.documents.commandFailure = forbidden
        await value.registerPhysicalSaleNote()
        concealment(value)
    }

    func testMissingLocalPermissionConcealsSaleAndDoesNotQuery() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p, permissions: [])
        await value.load()
        concealment(value)
        XCTAssertEqual(p.documents.listCalls, 0)
        XCTAssertEqual(p.sales.calls, 0)
        XCTAssertEqual(value.errorMessage, "No tienes permiso para consultar comprobantes.")
    }

    func testCachedPermissionsAndMessageResetCannotEnableDeniedCommands() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        value.recordAccessFailure(forbidden)
        value.resetMessages()
        for action in Action.allCases { await run(action, value) }
        concealment(value)
        XCTAssertEqual(p.documents.commandCalls, 0)
    }

    func testRecoveryRequiresFreshSaleAndDocumentReadAndDropsOldInvoice() async {
        let p = SaleDocumentsAccessProbes()
        let old = SaleDocumentsAccessFixture.sale().replacingElectronicDocument(SaleDocumentsAccessFixture.document("old_document"))
        let value = model(p, sale: old)
        value.recordAccessFailure(forbidden)
        p.sales.sale = SaleDocumentsAccessFixture.sale(total: "42.00")
        p.documents.documents = [SaleDocumentsAccessFixture.document("new_document")]
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(value.sale?.totals.grandTotal.amount, "42.00")
        XCTAssertEqual(value.documents.map(\.id), ["new_document"])
        XCTAssertEqual(value.sale?.primaryElectronicDocument?.id, "new_document")
        XCTAssertEqual([p.sales.calls, p.documents.listCalls], [1, 1])
        XCTAssertEqual(value.note, "")
        XCTAssertEqual(value.physicalSaleNoteNumber, "")
        XCTAssertTrue(value.hasVerifiedDocumentList)
    }

    func testDifferentSaleOrganizationOrBranchCannotRecover() async {
        for variant in 0..<3 {
            let p = SaleDocumentsAccessProbes()
            let value = model(p)
            value.recordAccessFailure(forbidden)
            switch variant {
            case 0: p.sales.sale = SaleDocumentsAccessFixture.sale(id: "other_sale")
            case 1: p.sales.sale = SaleDocumentsAccessFixture.sale(organization: "other_org")
            default: p.sales.sale = SaleDocumentsAccessFixture.sale(branch: "other_branch")
            }
            await value.load()
            concealment(value)
            XCTAssertEqual(p.documents.listCalls, 0)
        }
    }

    func testSaleRecoveryDenialsStopDocumentQuery() async {
        for error in denials {
            let p = SaleDocumentsAccessProbes()
            let value = model(p)
            value.recordAccessFailure(forbidden)
            p.sales.failure = error
            await value.load()
            concealment(value)
            XCTAssertEqual(p.documents.listCalls, 0)
        }
    }

    func testSaleRecoveryTransportFailureKeepsEverythingHidden() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        value.recordAccessFailure(forbidden)
        p.sales.failure = offline
        await value.load()
        concealment(value)
        XCTAssertEqual(p.documents.listCalls, 0)
    }

    func testSecondRecoveryReadFailureDoesNotPublishFreshSale() async {
        for error in denials + [offline, taxBlocker] {
            let p = SaleDocumentsAccessProbes()
            let value = model(p)
            value.recordAccessFailure(forbidden)
            p.sales.sale = SaleDocumentsAccessFixture.sale(total: "42.00").replacingElectronicDocument(SaleDocumentsAccessFixture.document("fresh_embedded"))
            p.documents.listFailure = error
            await value.load()
            concealment(value)
            XCTAssertEqual([p.sales.calls, p.documents.listCalls], [1, 1])
        }
    }

    func testRecoveryStaysHiddenUntilFinalDocumentResponse() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        value.recordAccessFailure(forbidden)
        let held = SaleDocumentsAccessHeld<BusinessElectronicDocumentsResponse>()
        p.documents.listHandler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        concealment(value)
        XCTAssertEqual(p.sales.calls, 1)
        held.resolve(BusinessElectronicDocumentsResponse(documents: []))
        await task.value
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNotNil(value.sale)
        XCTAssertTrue(value.hasVerifiedDocumentList)
    }

    func testMissingSalesRepositoryCannotRecoverFromDocumentListOnly() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p, withSales: false)
        value.recordAccessFailure(forbidden)
        await value.load()
        concealment(value)
        XCTAssertEqual(p.documents.listCalls, 0)
        XCTAssertTrue(value.errorMessage?.contains("Vuelve al detalle") == true)
    }

    func testLateListSuccessCannotRestoreAfterDenial() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        let held = SaleDocumentsAccessHeld<BusinessElectronicDocumentsResponse>()
        p.documents.listHandler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        held.resolve(BusinessElectronicDocumentsResponse(documents: [SaleDocumentsAccessFixture.document()]))
        await task.value
        concealment(value)
    }

    func testLateRecoverySaleReadCannotContinueAfterAnotherDenial() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        value.recordAccessFailure(forbidden)
        let held = SaleDocumentsAccessHeld<BusinessSaleDetailResponse>()
        p.sales.handler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(unauthorized)
        held.resolve(BusinessSaleDetailResponse(sale: SaleDocumentsAccessFixture.sale()))
        await task.value
        concealment(value)
        XCTAssertEqual(p.documents.listCalls, 0)
    }

    func testLateCommandSuccessCannotOverwriteRecoveredData() async {
        for action in Action.allCases {
            let p = SaleDocumentsAccessProbes()
            let value = model(p)
            let held = SaleDocumentsAccessHeld<BusinessDocument>()
            p.documents.commandHandler = { try await held.value() }
            let task = Task { await self.run(action, value) }
            await fulfillment(of: [held.entered], timeout: 3)
            value.recordAccessFailure(forbidden)
            p.documents.documents = [SaleDocumentsAccessFixture.document("fresh_document")]
            p.sales.sale = SaleDocumentsAccessFixture.sale(total: "42.00")
            await value.load()
            held.resolve(SaleDocumentsAccessFixture.document("late_document"))
            await task.value
            XCTAssertFalse(value.isAccessDenied)
            XCTAssertEqual(value.sale?.totals.grandTotal.amount, "42.00")
            XCTAssertEqual(value.documents.map(\.id), ["fresh_document"])
            XCTAssertNil(value.infoMessage)
            XCTAssertFalse(value.isBusy)
        }
    }

    func testLateCommandDenialCannotInvalidateRecoveredData() async {
        for action in Action.allCases {
            let p = SaleDocumentsAccessProbes()
            let value = model(p)
            let held = SaleDocumentsAccessHeld<BusinessDocument>()
            p.documents.commandHandler = { try await held.value() }
            let task = Task { await self.run(action, value) }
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
    }

    func testLateInvoiceTaxBlockerCannotChangeRecoveredGeneration() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        let held = SaleDocumentsAccessHeld<BusinessDocument>()
        p.documents.commandHandler = { try await held.value() }
        let task = Task { await value.issueElectronicInvoice() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden)
        await value.load()
        held.fail(taxBlocker)
        await task.value
        XCTAssertNil(value.serverInvoiceBlockerMessage)
        XCTAssertNil(value.infoMessage)
        XCTAssertNil(value.errorMessage)
    }

    func testInitialListTransportFailureKeepsKnownInvoiceAsUnverified() async {
        let p = SaleDocumentsAccessProbes()
        p.documents.listFailure = offline
        let sale = SaleDocumentsAccessFixture.sale().replacingElectronicDocument(SaleDocumentsAccessFixture.document())
        let value = model(p, sale: sale)
        await value.load()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNotNil(value.sale)
        XCTAssertNotNil(value.latestElectronicInvoice)
        XCTAssertNotNil(value.errorMessage)
        XCTAssertFalse(value.hasVerifiedDocumentList)
    }

    func testFailedEmptyListDoesNotClaimVerifiedAbsence() async {
        let p = SaleDocumentsAccessProbes()
        p.documents.listFailure = offline
        let value = model(p)
        await value.load()
        XCTAssertTrue(value.documents.isEmpty)
        XCTAssertFalse(value.hasVerifiedDocumentList)
        XCTAssertNotNil(value.errorMessage)
    }

    func testAuthorizedEmptyListConfirmsAbsenceNormally() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        await value.load()
        XCTAssertTrue(value.documents.isEmpty)
        XCTAssertTrue(value.hasVerifiedDocumentList)
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(p.documents.lastFilters?.saleId, "sale_test")
        XCTAssertEqual(p.documents.lastFilters?.limit, 25)
    }

    func testCommandTransportFailuresPreserveDraftWithoutSuccess() async {
        for action in Action.allCases {
            let p = SaleDocumentsAccessProbes()
            p.documents.commandFailure = offline
            let value = model(p)
            await run(action, value)
            XCTAssertFalse(value.isAccessDenied)
            XCTAssertNotNil(value.sale)
            XCTAssertEqual(value.note, "Nota de prueba")
            XCTAssertEqual(value.physicalSaleNoteNumber, " PHYSICAL-001 ")
            XCTAssertNil(value.infoMessage)
            XCTAssertNotNil(value.errorMessage)
            XCTAssertFalse(value.isBusy)
        }
    }

    func testTaxBlockerRemainsHumanizedUntilDenialClearsIt() async {
        let p = SaleDocumentsAccessProbes()
        p.documents.commandFailure = taxBlocker
        let value = model(p)
        await value.issueElectronicInvoice()
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNotNil(value.serverInvoiceBlockerMessage)
        XCTAssertFalse(value.errorMessage?.contains("NO_SRI_TAX_CODE") == true)
        value.recordAccessFailure(forbidden)
        concealment(value)
    }

    func testLoadsAreSingleFlightAndBlockDocumentCommands() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        let held = SaleDocumentsAccessHeld<BusinessElectronicDocumentsResponse>()
        p.documents.listHandler = { try await held.value() }
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.load()
        for action in Action.allCases { await run(action, value) }
        XCTAssertEqual(p.documents.listCalls, 1)
        XCTAssertEqual(p.documents.commandCalls, 0)
        held.resolve(BusinessElectronicDocumentsResponse(documents: []))
        await task.value
    }

    func testCommandsBlockDuplicatesOtherCommandsAndOrdinaryReloads() async {
        for first in Action.allCases {
            let p = SaleDocumentsAccessProbes()
            let value = model(p)
            let held = SaleDocumentsAccessHeld<BusinessDocument>()
            p.documents.commandHandler = { try await held.value() }
            let task = Task { await self.run(first, value) }
            await fulfillment(of: [held.entered], timeout: 3)
            for action in Action.allCases { await run(action, value) }
            await value.load()
            XCTAssertEqual(p.documents.commandCalls, 1)
            XCTAssertEqual(p.documents.listCalls, 0)
            held.resolve(SaleDocumentsAccessFixture.document())
            await task.value
            XCTAssertFalse(value.isBusy)
        }
    }

    func testPhysicalCommandKeepsSubmittedNumberAndNoteDuringSuspension() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        let held = SaleDocumentsAccessHeld<BusinessDocument>()
        p.documents.commandHandler = { try await held.value() }
        let task = Task { await value.registerPhysicalSaleNote() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.physicalSaleNoteNumber = "LATER"
        value.note = "Later note"
        XCTAssertEqual(p.documents.lastPhysicalRequest?.physicalNumber, "PHYSICAL-001")
        XCTAssertEqual(p.documents.lastPhysicalRequest?.note, "Nota de prueba")
        held.resolve(SaleDocumentsAccessFixture.document())
        await task.value
    }

    func testAuthorizedCommandsKeepMutationKeysAndReplayMessages() async {
        for action in Action.allCases {
            let p = SaleDocumentsAccessProbes()
            p.documents.replayed = true
            let value = model(p)
            await run(action, value)
            let prefix: String
            switch action {
            case .ticket: prefix = "document-internal-ticket-"
            case .physical: prefix = "document-physical-sale-note-"
            case .invoice: prefix = "electronic-invoice-issue-"
            }
            XCTAssertTrue(p.documents.lastKey?.rawValue.hasPrefix(prefix) == true)
            XCTAssertTrue(value.infoMessage?.contains("recuperad") == true)
            XCTAssertEqual(value.documents.count, 1)
            XCTAssertEqual(p.documents.commandCalls, 1)
        }
    }

    func testIssuedInvoicePreventsDuplicateIssuance() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        await value.issueElectronicInvoice()
        await value.issueElectronicInvoice()
        XCTAssertEqual(p.documents.commandCalls, 1)
        XCTAssertFalse(value.canIssueElectronicInvoice)
        XCTAssertTrue(value.sale?.hasElectronicDocumentRegistered == true)
    }

    func testDocumentDenialPropagatesToSaleDetailAndItsOrigin() async {
        let p = SaleDocumentsAccessProbes()
        var callbacks = 0
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test", revisions: SaleDocumentsAccessFixture.revisions, initialSale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"], salesRepository: p.sales, onAccessDenied: { _ in callbacks += 1 })
        let child = parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents)
        XCTAssertNotNil(child)
        child?.recordAccessFailure(forbidden)
        XCTAssertNil(parent.sale)
        XCTAssertTrue(parent.isAccessDenied)
        XCTAssertEqual(callbacks, 1)
        XCTAssertNil(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
    }

    func testDocumentDenialPropagatesThroughPaymentToSaleDetail() async {
        let p = SaleDocumentsAccessProbes()
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test", revisions: SaleDocumentsAccessFixture.revisions, initialSale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"], salesRepository: p.sales)
        let payment = parent.makePaymentRegisterViewModel(cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(), receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents)
        let child = payment?.makeBusinessDocumentsViewModel()
        XCTAssertNotNil(child)
        child?.recordAccessFailure(forbidden)
        XCTAssertTrue(payment?.isAccessDenied == true)
        XCTAssertNil(payment?.sale)
        XCTAssertTrue(parent.isAccessDenied)
        XCTAssertNil(parent.sale)
    }

    func testOldDocumentChildCannotInvalidateRecoveredSaleDetail() async {
        let p = SaleDocumentsAccessProbes()
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test", revisions: SaleDocumentsAccessFixture.revisions, initialSale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"], salesRepository: p.sales)
        let child = parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents)
        parent.recordAccessFailure(forbidden)
        await parent.load()
        child?.recordAccessFailure(forbidden)
        XCTAssertFalse(parent.isAccessDenied)
        XCTAssertNotNil(parent.sale)
    }

    func testOldDocumentChildCannotInvalidateRecoveredPayment() async {
        let p = SaleDocumentsAccessProbes()
        let payment = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test", sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"], cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(), receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents, salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions)
        let child = payment.makeBusinessDocumentsViewModel()
        payment.recordAccessFailure(forbidden)
        await payment.load()
        child?.recordAccessFailure(forbidden)
        XCTAssertFalse(payment.isAccessDenied)
        XCTAssertNotNil(payment.sale)
    }

    func testBothParentFactoriesSupplySalesRepositoryForRecovery() async {
        for viaPayment in [false, true] {
            let p = SaleDocumentsAccessProbes()
            let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test", revisions: SaleDocumentsAccessFixture.revisions, initialSale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"], salesRepository: p.sales)
            let child: BusinessDocumentsViewModel?
            if viaPayment {
                let payment = parent.makePaymentRegisterViewModel(cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(), receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents)
                child = payment?.makeBusinessDocumentsViewModel()
            } else {
                child = parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents)
            }
            XCTAssertNotNil(child)
            child?.recordAccessFailure(forbidden)
            await child?.load()
            XCTAssertTrue(child?.hasVerifiedDocumentList == true)
            XCTAssertFalse(child?.isAccessDenied == true)
            XCTAssertEqual(p.sales.calls, 1)
        }
    }

    func testDetailFactoryRejectsMissingRowsAndDeniedAccess() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        let document = SaleDocumentsAccessFixture.document()
        XCTAssertNil(value.makeElectronicDocumentDetailViewModel(for: document))
        p.documents.documents = [document]
        await value.load()
        XCTAssertNotNil(value.makeElectronicDocumentDetailViewModel(for: document))
        value.recordAccessFailure(forbidden)
        XCTAssertNil(value.makeElectronicDocumentDetailViewModel(for: document))
    }

    func testCallbacksFromBeforeDenialCannotPresentAfterRecovery() async {
        let p = SaleDocumentsAccessProbes()
        let value = model(p)
        let generation = value.accessGeneration
        value.recordAccessFailure(forbidden)
        XCTAssertFalse(value.canPresentResult(from: generation))
        await value.load()
        XCTAssertFalse(value.canPresentResult(from: generation))
        XCTAssertTrue(value.canPresentResult(from: value.accessGeneration))
    }
    private func nativeDocuments(_ p: SaleDocumentsAccessProbes,
        permissions: Set<String> = ["*"], withSales: Bool = true,
        current: @escaping () -> Bool = { true }, denied: @escaping (APIError) -> Void = { _ in }) -> BusinessDocumentsViewModel {
        BusinessDocumentsViewModel(organizationId: "org_test", sale: SaleDocumentsAccessFixture.sale(),
            effectivePermissions: permissions, branchId: "branch_test", activityId: "activity_test",
            revisions: SaleDocumentsAccessFixture.revisions, documentsRepository: p.documents,
            salesRepository: withSales ? p.sales : nil, isContextCurrent: current,
            onAccessDenied: denied).makeNativeDocumentModel()
    }

    private func documentsHidden(_ value: BusinessDocumentsViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(value.hasAuthorizedRead, file: file, line: line)
        XCTAssertNil(value.sale, file: file, line: line)
        XCTAssertTrue(value.documents.isEmpty, file: file, line: line)
        XCTAssertFalse(value.hasVerifiedDocumentList, file: file, line: line)
        XCTAssertFalse(value.canGenerateInternalTicket, file: file, line: line)
        XCTAssertFalse(value.canRegisterPhysicalSaleNote, file: file, line: line)
        XCTAssertFalse(value.canIssueElectronicInvoice, file: file, line: line)
        XCTAssertNil(value.makeElectronicDocumentDetailViewModel(for: SaleDocumentsAccessFixture.document()), file: file, line: line)
    }

    private func documentsJournal() -> (SaleCommandOutcomeStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return (SaleCommandOutcomeStore(directory: directory, namespace: "documents-tests"), directory)
    }

    private func documentsJournalCycle(_ store: SaleCommandOutcomeStore) throws {
        let owner = UUID()
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: owner,
            command: .edit, idempotencyKey: .generate(prefix: "document-read-test"))
        try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner)
    }

    private func documentsJournalBytes(_ directory: URL) throws -> [String: Data] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [:] }
        return try Dictionary(uniqueKeysWithValues: FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: nil).map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
    }

    func testNativeDocumentCopyDropsSeedDraftDocumentsAndMessages() async {
        let p = SaleDocumentsAccessProbes(), legacy = model(p)
        await legacy.generateInternalTicket()
        XCTAssertFalse(legacy.documents.isEmpty)
        let value = legacy.makeNativeDocumentModel()
        documentsHidden(value)
        XCTAssertEqual(value.note, ""); XCTAssertEqual(value.physicalSaleNoteNumber, "")
        XCTAssertNil(value.infoMessage); XCTAssertNil(value.errorMessage)
    }

    func testNativeDocumentReadAlwaysFetchesSaleThenItsDocuments() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        p.sales.sale = SaleDocumentsAccessFixture.sale(total: "29.00")
        p.documents.listHandler = {
            XCTAssertEqual(p.sales.calls, 1); self.documentsHidden(value)
            return BusinessElectronicDocumentsResponse(documents: [])
        }
        await value.load()
        XCTAssertEqual(p.sales.calls, 1); XCTAssertEqual(p.documents.listCalls, 1)
        XCTAssertEqual(p.documents.lastFilters, BusinessElectronicDocumentFilters(saleId: "sale_test", limit: 25))
        XCTAssertEqual(value.sale?.totals.grandTotal.amount, "29.00")
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.hasVerifiedDocumentList)
    }

    func testNativeDocumentsWithoutSalesRepositoryCannotUseSeedOrListOnly() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p, withSales: false)
        await value.load(); await value.generateInternalTicket()
        documentsHidden(value)
        XCTAssertEqual(p.sales.calls, 0); XCTAssertEqual(p.documents.listCalls, 0); XCTAssertEqual(p.documents.commandCalls, 0)
    }

    func testNativeDocumentsMissingPermissionStartsNeitherRead() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p, permissions: [])
        await value.load(); documentsHidden(value)
        XCTAssertTrue(value.isAccessDenied); XCTAssertEqual(p.sales.calls, 0); XCTAssertEqual(p.documents.listCalls, 0)
    }

    func testNativeDocumentsInvalidParentStartsNeitherRead() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p, current: { false })
        await value.load(); documentsHidden(value)
        XCTAssertEqual(p.sales.calls, 0); XCTAssertEqual(p.documents.listCalls, 0)
    }

    func testNativeDocumentsRejectWrongSaleOrganizationAndBranchBeforeList() async {
        for sale in [SaleDocumentsAccessFixture.sale(id: "other"),
                     SaleDocumentsAccessFixture.sale(organization: "other"), SaleDocumentsAccessFixture.sale(branch: "other")] {
            let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
            p.sales.sale = sale
            await value.load(); documentsHidden(value)
            XCTAssertEqual(p.sales.calls, 1); XCTAssertEqual(p.documents.listCalls, 0)
        }
    }

    func testNativeDocumentsRejectWrongActivityBeforeList() async {
        let p = SaleDocumentsAccessProbes()
        let value = BusinessDocumentsViewModel(organizationId: "org_test", sale: SaleDocumentsAccessFixture.sale(),
            effectivePermissions: ["*"], activityId: "other_activity", documentsRepository: p.documents,
            salesRepository: p.sales).makeNativeDocumentModel()
        await value.load(); documentsHidden(value)
        XCTAssertEqual(p.documents.listCalls, 0)
    }

    func testNativeDocumentsRejectForeignOrBlankDocumentIdentity() async {
        for index in 0..<5 {
            let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
            p.documents.documents = [BusinessDocument(id: index == 0 ? "" : "doc_test",
                saleId: index == 1 ? "other_sale" : "sale_test", type: "electronic_invoice", status: "authorized",
                documentId: index == 2 ? " " : "doc_test", organizationId: index == 3 ? "other_org" : nil,
                branchId: index == 4 ? "other_branch" : nil)]
            await value.load(); documentsHidden(value)
            XCTAssertEqual(p.documents.listCalls, 1)
        }
    }

    func testNativeDocumentsRejectForeignEmbeddedInvoice() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        p.sales.sale = p.sales.sale.replacingElectronicDocument(BusinessDocument(id: "foreign", saleId: "other_sale",
            type: "electronic_invoice", status: "authorized"))
        await value.load(); documentsHidden(value)
    }

    func testNativeDocumentsKeepFreshEmbeddedInvoiceAndMergeMatchingListEntry() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let document = SaleDocumentsAccessFixture.document()
        p.sales.sale = p.sales.sale.replacingElectronicDocument(document)
        p.documents.documents = [document]
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(value.documents, [document])
        XCTAssertTrue(value.hasElectronicInvoiceRegistered); XCTAssertFalse(value.canIssueElectronicInvoice)
    }

    func testNativeDocumentsPendingJournalStopsBeforeSaleRead() async throws {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let (store, _) = documentsJournal(); p.sales.commandOutcomeStore = store
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: UUID(), command: .receivableCollection,
            idempotencyKey: .generate(prefix: "collection"))
        await value.load(); documentsHidden(value)
        XCTAssertEqual(p.sales.calls, 0); XCTAssertEqual(p.documents.listCalls, 0)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testNativeDocumentsCorruptJournalStopsBeforeSaleRead() async throws {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        try documentsJournalCycle(store)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try Data("{broken".utf8).write(to: file)
        await value.load(); documentsHidden(value)
        XCTAssertEqual(p.sales.calls, 0); XCTAssertEqual(p.documents.listCalls, 0)
    }

    func testNativeDocumentsChangedJournalDuringSaleReadCannotStartList() async throws {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let (store, _) = documentsJournal(); p.sales.commandOutcomeStore = store
        p.sales.handler = { try self.documentsJournalCycle(store); return BusinessSaleDetailResponse(sale: p.sales.sale) }
        await value.load(); documentsHidden(value)
        XCTAssertEqual(p.sales.calls, 1); XCTAssertEqual(p.documents.listCalls, 0)
    }

    func testNativeDocumentsChangedJournalDuringListCannotPublish() async throws {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let (store, _) = documentsJournal(); p.sales.commandOutcomeStore = store
        p.documents.listHandler = { try self.documentsJournalCycle(store); return BusinessElectronicDocumentsResponse(documents: []) }
        await value.load(); documentsHidden(value)
        XCTAssertEqual(p.documents.listCalls, 1)
    }

    func testNativeDocumentsStoreReplacementInvalidatesPublishedRead() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let (first, _) = documentsJournal(), (second, _) = documentsJournal()
        p.sales.commandOutcomeStore = first; await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        p.sales.commandOutcomeStore = second
        documentsHidden(value); await value.generateInternalTicket()
        XCTAssertEqual(p.documents.commandCalls, 0)
    }

    func testNativeDocumentsPendingSaleAfterReadBlocksAllThreeCommands() async throws {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let (store, _) = documentsJournal(); p.sales.commandOutcomeStore = store
        await value.load(); value.physicalSaleNoteNumber = "PHYSICAL-002"
        XCTAssertTrue(value.hasAuthorizedRead)
        let owner = UUID()
        let before = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        let pending = try store.beginSequence(organizationId: "org_test", saleId: "sale_test", owner: owner,
            steps: [.init(kind: .payment, key: .generate(prefix: "pending-payment"))], expectedSnapshot: before)
        XCTAssertEqual(pending, SaleCommandOutcomeStore.Snapshot(owner: owner, isPending: true))
        for action in Action.allCases { await run(action, value) }
        documentsHidden(value); XCTAssertEqual(p.documents.commandCalls, 0)
        XCTAssertEqual(try store.snapshot(organizationId: "org_test", saleId: "sale_test"), pending)
    }

    func testNativeDocumentsCompletedStampRequiresBothFreshReads() async throws {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let (store, _) = documentsJournal(); p.sales.commandOutcomeStore = store
        await value.load(); let old = value.accessGeneration
        try documentsJournalCycle(store); documentsHidden(value)
        XCTAssertFalse(value.canPresentResult(from: old))
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(p.sales.calls, 2); XCTAssertEqual(p.documents.listCalls, 2)
        XCTAssertFalse(value.canPresentResult(from: old))
    }

    func testNativeDocumentReadsAndRetirementNeverRewriteJournal() async throws {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        try documentsJournalCycle(store)
        let before = try documentsJournalBytes(directory)
        await value.load(); value.suspend(); await value.resume(); value.invalidateContext()
        XCTAssertEqual(try documentsJournalBytes(directory), before)
        XCTAssertEqual(p.sales.calls, 2); XCTAssertEqual(p.documents.listCalls, 2)
    }

    func testNativeDocumentsHeldSaleReadCannotAuthorizeOrStartList() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let held = SaleDocumentsAccessHeld<BusinessSaleDetailResponse>()
        p.sales.handler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        documentsHidden(value); XCTAssertEqual(p.documents.listCalls, 0)
        held.resolve(BusinessSaleDetailResponse(sale: p.sales.sale)); await work.value
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testNativeDocumentsHeldListCannotPublishFreshSaleEarly() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let held = SaleDocumentsAccessHeld<BusinessElectronicDocumentsResponse>()
        p.documents.listHandler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        documentsHidden(value); XCTAssertEqual(p.sales.calls, 1)
        held.resolve(BusinessElectronicDocumentsResponse(documents: [])); await work.value
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testNativeDocumentLoadIsSingleFlightAcrossBothReads() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let held = SaleDocumentsAccessHeld<BusinessElectronicDocumentsResponse>()
        p.documents.listHandler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        await value.load(); await value.resume()
        XCTAssertEqual(p.sales.calls, 1); XCTAssertEqual(p.documents.listCalls, 1)
        held.resolve(BusinessElectronicDocumentsResponse(documents: [])); await work.value
    }

    func testNativeDocumentsSuspendedSaleResponseCannotStartList() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let held = SaleDocumentsAccessHeld<BusinessSaleDetailResponse>()
        p.sales.handler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend()
        held.resolve(BusinessSaleDetailResponse(sale: p.sales.sale)); await work.value
        documentsHidden(value); XCTAssertEqual(p.documents.listCalls, 0); XCTAssertFalse(value.isLoading)
    }

    func testNativeDocumentsOldListCannotOverwriteResumedRead() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let held = SaleDocumentsAccessHeld<BusinessElectronicDocumentsResponse>()
        p.documents.listHandler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend(); p.documents.listHandler = nil
        p.documents.documents = [SaleDocumentsAccessFixture.document("new_document")]
        await value.resume()
        let current = value.accessGeneration
        held.resolve(BusinessElectronicDocumentsResponse(documents: [SaleDocumentsAccessFixture.document("old_document")]))
        await work.value
        XCTAssertEqual(value.documents.map(\.id), ["new_document"])
        XCTAssertEqual(value.accessGeneration, current); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testNativeDocumentsOldListDenialCannotRetireResumedRead() async {
        let p = SaleDocumentsAccessProbes()
        var denials = 0
        let value = nativeDocuments(p, denied: { _ in denials += 1 })
        let held = SaleDocumentsAccessHeld<BusinessElectronicDocumentsResponse>()
        p.documents.listHandler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend(); p.documents.listHandler = nil; await value.resume()
        held.fail(forbidden); await work.value
        XCTAssertEqual(denials, 0); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertFalse(value.isAccessDenied)
    }

    func testNativeDocumentsCurrentDenialRequiresBothReadsForRecovery() async {
        let p = SaleDocumentsAccessProbes()
        var denied = 0
        let value = nativeDocuments(p, denied: { _ in denied += 1 })
        p.documents.listFailure = forbidden
        await value.load(); documentsHidden(value)
        XCTAssertTrue(value.isAccessDenied); XCTAssertEqual(denied, 1)
        p.documents.listFailure = nil; await value.load()
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(p.sales.calls, 2); XCTAssertEqual(p.documents.listCalls, 2)
    }

    func testNativeDocumentsFailedSaleRefreshRetiresPreviousData() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        p.documents.documents = [SaleDocumentsAccessFixture.document()]
        await value.load(); XCTAssertFalse(value.documents.isEmpty)
        p.sales.failure = offline
        await value.load(); documentsHidden(value)
        XCTAssertEqual(p.documents.listCalls, 1); XCTAssertFalse(value.isAccessDenied)
    }

    func testNativeDocumentsFailedListCannotFallbackToEmbeddedInvoice() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        p.sales.sale = p.sales.sale.replacingElectronicDocument(SaleDocumentsAccessFixture.document())
        p.documents.listFailure = offline
        await value.load(); documentsHidden(value)
        XCTAssertFalse(value.hasElectronicInvoiceRegistered); XCTAssertFalse(value.isAccessDenied)
    }

    func testNativeDocumentsAllCommandsWaitForOwnRead() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        value.physicalSaleNoteNumber = "PHYSICAL-002"
        for action in Action.allCases { await run(action, value) }
        XCTAssertEqual(p.documents.commandCalls, 0)
        await value.load(); value.physicalSaleNoteNumber = "PHYSICAL-002"
        XCTAssertTrue(value.canGenerateInternalTicket); XCTAssertTrue(value.canRegisterPhysicalSaleNote)
        XCTAssertTrue(value.canIssueElectronicInvoice)
    }

    func testNativeDocumentsPhysicalCommandSurvivesRetirementUntilResponseSettles() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        await value.load()
        let held = SaleDocumentsAccessHeld<BusinessDocument>()
        p.documents.commandHandler = { try await held.value() }
        let work = Task { await value.generateInternalTicket() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend(); await value.resume(); await value.load()
        for action in Action.allCases { await run(action, value) }
        XCTAssertTrue(value.hasPendingDocumentCommand); XCTAssertEqual(p.sales.calls, 1)
        XCTAssertEqual(p.documents.commandCalls, 1)
        held.resolve(SaleDocumentsAccessFixture.document("old_ticket", type: "internal_ticket")); await work.value
        documentsHidden(value); XCTAssertFalse(value.hasPendingDocumentCommand); XCTAssertNil(value.infoMessage)
        await value.resume(); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(p.sales.calls, 2)
    }

    func testNativeDocumentsForeignCommandResponseCannotPublish() async {
        for action in Action.allCases {
            let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
            await value.load(); value.physicalSaleNoteNumber = "PHYSICAL-003"
            p.documents.commandHandler = { BusinessDocument(id: "foreign", saleId: "other_sale", type: "internal_ticket", status: "issued") }
            await run(action, value); documentsHidden(value)
            XCTAssertEqual(p.documents.commandCalls, 1); XCTAssertNil(value.infoMessage)
        }
    }

    func testNativeDocumentsLateCommandDenialCannotPropagateAfterParentLoss() async {
        let p = SaleDocumentsAccessProbes()
        var current = true, denied = 0
        let value = nativeDocuments(p, current: { current }, denied: { _ in denied += 1 })
        await value.load()
        let held = SaleDocumentsAccessHeld<BusinessDocument>()
        p.documents.commandHandler = { try await held.value() }
        let work = Task { await value.generateInternalTicket() }
        await fulfillment(of: [held.entered], timeout: 2)
        current = false; held.fail(forbidden); await work.value
        documentsHidden(value); XCTAssertEqual(denied, 0)
    }

    func testNativeDocumentsReturningFromDetailRequiresFreshPairAndInvalidatesCallback() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        await value.load(); let generation = value.accessGeneration
        await value.returnFromDocumentDetail(generation: generation)
        XCTAssertEqual(p.sales.calls, 2); XCTAssertEqual(p.documents.listCalls, 2)
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertFalse(value.canPresentResult(from: generation))
        await value.returnFromDocumentDetail(generation: generation)
        XCTAssertEqual(p.sales.calls, 2)
    }

    func testNativeDocumentsSaleDetailParentRetirementInvalidatesChild() async throws {
        let p = SaleDocumentsAccessProbes()
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales).makeNativeReadModel()
        await parent.load()
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let child = source.makeNativeDocumentModel()
        await child.load(); XCTAssertTrue(child.hasAuthorizedRead)
        parent.suspend(); documentsHidden(child)
        await child.generateInternalTicket(); XCTAssertEqual(p.documents.commandCalls, 0)
    }

    func testNativeDocumentsPaymentParentRetirementInvalidatesChild() async throws {
        let p = SaleDocumentsAccessProbes()
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions).makeNativePaymentModel()
        await parent.load()
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let child = source.makeNativeDocumentModel()
        await child.load(); XCTAssertTrue(child.hasAuthorizedRead)
        parent.suspend(); documentsHidden(child)
        await child.generateInternalTicket(); XCTAssertEqual(p.documents.commandCalls, 0)
    }

    func testNativeDocumentsLateDetailDenialCannotRetireNewRead() async throws {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let document = SaleDocumentsAccessFixture.document()
        p.documents.documents = [document]; await value.load()
        let detail = try XCTUnwrap(value.makeElectronicDocumentDetailViewModel(for: document))
        await value.load(); detail.recordAccessFailure(forbidden)
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertFalse(value.isAccessDenied)
    }

    func testNativeDocumentsCancelledTaskCannotPublishOrContinueWithList() async {
        let p = SaleDocumentsAccessProbes(), value = nativeDocuments(p)
        let held = SaleDocumentsAccessHeld<BusinessSaleDetailResponse>()
        p.sales.handler = { try await held.value() }
        let work = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        work.cancel(); held.resolve(BusinessSaleDetailResponse(sale: p.sales.sale)); await work.value
        documentsHidden(value); XCTAssertEqual(p.documents.listCalls, 0)
    }

    func testNativeSaleDetailDocumentsContextOwnsOneRouteAndRejectsParentCallback() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context))
        XCTAssertFalse(parent.canPresentResult(from: generation))
        XCTAssertFalse(parent.applySaleUpdate(p.sales.sale, generation: generation))
        XCTAssertNil(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        XCTAssertEqual(parent.activeSaleDocumentsContext, context)
        XCTAssertEqual(parent.accessGeneration, generation)
        XCTAssertFalse(child.hasAuthorizedRead)
        await child.load()
        XCTAssertTrue(child.hasAuthorizedRead)
        XCTAssertEqual(p.sales.calls, 2); XCTAssertEqual(p.documents.listCalls, 1)
    }

    func testNativeSaleDetailDocumentsContextCompletedJournalChangeKeepsRouteButRetiresChildRead() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        await child.load(); XCTAssertTrue(child.hasAuthorizedRead)
        try documentsJournalCycle(store)
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context)); XCTAssertTrue(child.contextIsCurrent)
        XCTAssertFalse(child.hasAuthorizedRead); XCTAssertFalse(parent.canPresentResult(from: generation))
        await child.load()
        XCTAssertTrue(child.hasAuthorizedRead); XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context))
        XCTAssertEqual(p.sales.calls, 3); XCTAssertEqual(p.documents.listCalls, 2)
    }

    func testNativeSaleDetailDocumentsContextPendingJournalKeepsRouteButBlocksChildRead() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        let owner = UUID()
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: owner,
            command: .edit, idempotencyKey: .generate(prefix: "route-pending"))
        let bytes = try documentsJournalBytes(directory)
        await child.load()
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context)); XCTAssertTrue(child.contextIsCurrent)
        documentsHidden(child); XCTAssertEqual(p.sales.calls, 1); XCTAssertEqual(p.documents.listCalls, 0)
        XCTAssertEqual(try documentsJournalBytes(directory), bytes)
        try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner)
        await child.load()
        XCTAssertTrue(child.hasAuthorizedRead); XCTAssertEqual(p.documents.listCalls, 1)
    }

    func testNativeSaleDetailDocumentsContextDismissalReadsParentAgainAfterJournalChanges() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        await child.load(); try documentsJournalCycle(store)
        p.sales.sale = SaleDocumentsAccessFixture.sale(total: "42.00")
        let calls = p.sales.calls
        await parent.finishSaleDocuments(context)
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertFalse(child.contextIsCurrent)
        XCTAssertGreaterThan(parent.accessGeneration, generation)
        XCTAssertEqual(p.sales.calls, calls + 1)
        XCTAssertEqual(parent.sale?.totals.grandTotal.amount, "42.00")
        XCTAssertTrue(parent.canPresentResult(from: parent.accessGeneration))
    }

    func testNativeSaleDetailDocumentsContextDismissalCannotClearPendingJournal() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        let owner = UUID()
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: owner,
            command: .edit, idempotencyKey: .generate(prefix: "route-pending"))
        let bytes = try documentsJournalBytes(directory)
        await parent.finishSaleDocuments(context)
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertFalse(child.contextIsCurrent)
        XCTAssertFalse(parent.canPresentResult(from: parent.accessGeneration))
        XCTAssertEqual(try documentsJournalBytes(directory), bytes)
        XCTAssertNil(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents)); XCTAssertEqual(p.documents.commandCalls, 0)
    }

    func testNativeSaleDetailDocumentsContextOldDismissalCannotRetireNewRoute() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        await parent.finishSaleDocuments(context)
        let next = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let nextContext = try XCTUnwrap(parent.activeSaleDocumentsContext)
        XCTAssertNotEqual(context.id, nextContext.id)
        let calls = p.sales.calls, epoch = parent.accessGeneration
        await parent.finishSaleDocuments(context)
        XCTAssertEqual(parent.accessGeneration, epoch); XCTAssertEqual(p.sales.calls, calls)
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(nextContext))
        XCTAssertTrue(next.makeNativeDocumentModel().contextIsCurrent); XCTAssertFalse(child.contextIsCurrent)
    }

    func testNativeSaleDetailDocumentsContextSuspendRevokesRouteWithoutJournalWrites() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        await child.load(); let bytes = try documentsJournalBytes(directory)
        parent.suspend()
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertFalse(child.contextIsCurrent)
        XCTAssertFalse(parent.saleDocumentsContextIsCurrent(context)); documentsHidden(child)
        let calls = p.sales.calls
        await child.load(); await parent.finishSaleDocuments(context)
        XCTAssertEqual(p.sales.calls, calls); XCTAssertEqual(try documentsJournalBytes(directory), bytes)
    }

    func testNativeSaleDetailDocumentsContextInvalidationRevokesRoutePermanently() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        parent.invalidateContext(); await parent.resume()
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertFalse(parent.saleDocumentsContextIsCurrent(context))
        XCTAssertFalse(child.contextIsCurrent); documentsHidden(child)
        XCTAssertNil(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents)); XCTAssertEqual(p.sales.calls, 1)
    }

    func testNativeSaleDetailDocumentsContextCurrentDocumentDenialReachesParent() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        p.documents.listFailure = forbidden
        await child.load()
        XCTAssertTrue(parent.isAccessDenied); XCTAssertNil(parent.activeSaleDocumentsContext)
        XCTAssertFalse(parent.saleDocumentsContextIsCurrent(context)); XCTAssertNil(parent.sale)
        XCTAssertFalse(child.contextIsCurrent); XCTAssertEqual(p.documents.listCalls, 1)
    }

    func testNativeSaleDetailDocumentsContextLateDocumentDenialCannotRevokeNewRoute() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        let held = SaleDocumentsAccessHeld<BusinessElectronicDocumentsResponse>()
        p.documents.listHandler = { try await held.value() }
        let work = Task { await child.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        await parent.load()
        let next = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let nextContext = try XCTUnwrap(parent.activeSaleDocumentsContext)
        held.fail(forbidden); await work.value
        XCTAssertFalse(parent.isAccessDenied); XCTAssertTrue(parent.saleDocumentsContextIsCurrent(nextContext))
        XCTAssertTrue(next.makeNativeDocumentModel().contextIsCurrent); XCTAssertFalse(child.contextIsCurrent)
    }

    func testNativeSaleDetailDocumentsContextParentContextLossRejectsLateRead() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        var current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        let held = SaleDocumentsAccessHeld<BusinessElectronicDocumentsResponse>()
        p.documents.listHandler = { try await held.value() }
        let work = Task { await child.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        current = false
        held.fail(forbidden); await work.value
        XCTAssertFalse(parent.saleDocumentsContextIsCurrent(context)); XCTAssertFalse(child.contextIsCurrent)
        documentsHidden(child); XCTAssertEqual(p.documents.commandCalls, 0)
    }

    func testNativeSaleDetailDocumentsContextCancelledDismissalRetiresRouteWithoutRead() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        let calls = p.sales.calls, bytes = try documentsJournalBytes(directory)
        let work = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await parent.finishSaleDocuments(context)
        }
        await work.value
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertFalse(child.contextIsCurrent)
        XCTAssertEqual(p.sales.calls, calls); XCTAssertEqual(try documentsJournalBytes(directory), bytes)
    }

    func testNativeSaleDetailDocumentsContextRouteLifecycleDoesNotRewriteCompletedJournal() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        try documentsJournalCycle(store)
        let bytes = try documentsJournalBytes(directory)
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        await child.load(); await parent.finishSaleDocuments(context)
        XCTAssertEqual(try documentsJournalBytes(directory), bytes)
        XCTAssertFalse(child.contextIsCurrent); XCTAssertNil(parent.activeSaleDocumentsContext)
        XCTAssertTrue(parent.canPresentResult(from: parent.accessGeneration))
    }

    func testNativeSaleDetailDocumentsContextExplicitRefreshRevokesRouteBeforeResponse() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        let held = SaleDocumentsAccessHeld<BusinessSaleDetailResponse>()
        p.sales.handler = { try await held.value() }
        let work = Task { await parent.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertFalse(child.contextIsCurrent)
        XCTAssertNil(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        held.resolve(BusinessSaleDetailResponse(sale: p.sales.sale)); await work.value
        XCTAssertTrue(parent.canPresentResult(from: parent.accessGeneration))
    }

    func testNativeSaleDetailDocumentsContextChangedStoreRequiresChildReadAndKeepsRoute() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        await child.load(); XCTAssertTrue(child.hasAuthorizedRead)
        let (replacement, _) = documentsJournal(); p.sales.commandOutcomeStore = replacement
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context)); XCTAssertTrue(child.contextIsCurrent)
        XCTAssertFalse(child.hasAuthorizedRead)
        await child.load()
        XCTAssertTrue(child.hasAuthorizedRead); XCTAssertEqual(p.documents.listCalls, 2)
    }

    func testNativeSaleDetailDocumentsContextPendingBeforeEntryCannotCreateRoute() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"], salesRepository: p.sales,
            isContextCurrent: { current }).makeNativeReadModel()
        let owner = UUID()
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: owner,
            command: .cancel, idempotencyKey: .generate(prefix: "route-before-entry"))
        let bytes = try documentsJournalBytes(directory)
        await parent.load()
        XCTAssertNil(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents)); XCTAssertNil(parent.activeSaleDocumentsContext)
        XCTAssertFalse(parent.canPresentResult(from: parent.accessGeneration))
        XCTAssertEqual(try documentsJournalBytes(directory), bytes); XCTAssertEqual(p.documents.listCalls, 0)
    }

    func testNativePaymentDocumentsContextOwnsOneRouteAndRejectsParentCallback() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context))
        XCTAssertFalse(parent.canPresentResult(from: generation))
        XCTAssertFalse(parent.applyDocumentSaleUpdate(p.sales.sale, generation: generation))
        XCTAssertNil(parent.makeBusinessDocumentsViewModel())
        XCTAssertEqual(parent.activeSaleDocumentsContext, context)
        XCTAssertEqual(parent.accessGeneration, generation)
        XCTAssertFalse(child.hasAuthorizedRead)
        await child.load()
        XCTAssertTrue(child.hasAuthorizedRead)
        XCTAssertEqual(p.sales.calls, 2); XCTAssertEqual(p.documents.listCalls, 1)
    }

    func testNativePaymentDocumentsContextCompletedJournalChangeKeepsRouteButRetiresChildRead() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        await child.load(); XCTAssertTrue(child.hasAuthorizedRead)
        try documentsJournalCycle(store)
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context)); XCTAssertTrue(child.contextIsCurrent)
        XCTAssertFalse(child.hasAuthorizedRead); XCTAssertFalse(parent.canPresentResult(from: generation))
        await child.load()
        XCTAssertTrue(child.hasAuthorizedRead); XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context))
        XCTAssertEqual(p.sales.calls, 3); XCTAssertEqual(p.documents.listCalls, 2)
    }

    func testNativePaymentDocumentsContextPendingJournalKeepsRouteButBlocksChildRead() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        let owner = UUID()
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: owner,
            command: .edit, idempotencyKey: .generate(prefix: "route-pending"))
        let bytes = try documentsJournalBytes(directory)
        await child.load()
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context)); XCTAssertTrue(child.contextIsCurrent)
        documentsHidden(child); XCTAssertEqual(p.sales.calls, 1); XCTAssertEqual(p.documents.listCalls, 0)
        XCTAssertEqual(try documentsJournalBytes(directory), bytes)
        try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner)
        await child.load()
        XCTAssertTrue(child.hasAuthorizedRead); XCTAssertEqual(p.documents.listCalls, 1)
    }

    func testNativePaymentDocumentsContextDismissalReadsParentAgainAfterJournalChanges() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        await child.load(); try documentsJournalCycle(store)
        p.sales.sale = SaleDocumentsAccessFixture.sale(total: "42.00")
        let calls = p.sales.calls
        await parent.finishSaleDocuments(context)
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertFalse(child.contextIsCurrent)
        XCTAssertGreaterThan(parent.accessGeneration, generation)
        XCTAssertEqual(p.sales.calls, calls + 1)
        XCTAssertEqual(parent.sale?.totals.grandTotal.amount, "42.00")
        XCTAssertTrue(parent.canPresentResult(from: parent.accessGeneration))
    }

    func testNativePaymentDocumentsContextDismissalCannotClearPendingJournal() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        let owner = UUID()
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: owner,
            command: .edit, idempotencyKey: .generate(prefix: "route-pending"))
        let bytes = try documentsJournalBytes(directory)
        await parent.finishSaleDocuments(context)
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertFalse(child.contextIsCurrent)
        XCTAssertFalse(parent.canPresentResult(from: parent.accessGeneration))
        XCTAssertEqual(try documentsJournalBytes(directory), bytes)
        XCTAssertNil(parent.makeBusinessDocumentsViewModel()); XCTAssertEqual(p.documents.commandCalls, 0)
    }

    func testNativePaymentDocumentsContextOldDismissalCannotRetireNewRoute() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        await parent.finishSaleDocuments(context)
        let next = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let nextContext = try XCTUnwrap(parent.activeSaleDocumentsContext)
        XCTAssertNotEqual(context.id, nextContext.id)
        let calls = p.sales.calls, epoch = parent.accessGeneration
        await parent.finishSaleDocuments(context)
        XCTAssertEqual(parent.accessGeneration, epoch); XCTAssertEqual(p.sales.calls, calls)
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(nextContext))
        XCTAssertTrue(next.makeNativeDocumentModel().contextIsCurrent); XCTAssertFalse(child.contextIsCurrent)
    }

    func testNativePaymentDocumentsContextSuspendRevokesRouteWithoutJournalWrites() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        await child.load(); let bytes = try documentsJournalBytes(directory)
        parent.suspend()
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertFalse(child.contextIsCurrent)
        XCTAssertFalse(parent.saleDocumentsContextIsCurrent(context)); documentsHidden(child)
        let calls = p.sales.calls
        await child.load(); await parent.finishSaleDocuments(context)
        XCTAssertEqual(p.sales.calls, calls); XCTAssertEqual(try documentsJournalBytes(directory), bytes)
    }

    func testNativePaymentDocumentsContextInvalidationRevokesRoutePermanently() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        parent.invalidateContext(); await parent.resume()
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertFalse(parent.saleDocumentsContextIsCurrent(context))
        XCTAssertFalse(child.contextIsCurrent); documentsHidden(child)
        XCTAssertNil(parent.makeBusinessDocumentsViewModel()); XCTAssertEqual(p.sales.calls, 1)
    }

    func testNativePaymentDocumentsContextCurrentDocumentDenialReachesParent() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        p.documents.listFailure = forbidden
        await child.load()
        XCTAssertTrue(parent.isAccessDenied); XCTAssertNil(parent.activeSaleDocumentsContext)
        XCTAssertFalse(parent.saleDocumentsContextIsCurrent(context)); XCTAssertNil(parent.sale)
        XCTAssertFalse(child.contextIsCurrent); XCTAssertEqual(p.documents.listCalls, 1)
    }

    func testNativePaymentDocumentsContextLateDocumentDenialCannotRevokeNewRoute() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        let held = SaleDocumentsAccessHeld<BusinessElectronicDocumentsResponse>()
        p.documents.listHandler = { try await held.value() }
        let work = Task { await child.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        await parent.load()
        let next = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let nextContext = try XCTUnwrap(parent.activeSaleDocumentsContext)
        held.fail(forbidden); await work.value
        XCTAssertFalse(parent.isAccessDenied); XCTAssertTrue(parent.saleDocumentsContextIsCurrent(nextContext))
        XCTAssertTrue(next.makeNativeDocumentModel().contextIsCurrent); XCTAssertFalse(child.contextIsCurrent)
    }

    func testNativePaymentDocumentsContextParentContextLossRejectsLateRead() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        var current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        let held = SaleDocumentsAccessHeld<BusinessElectronicDocumentsResponse>()
        p.documents.listHandler = { try await held.value() }
        let work = Task { await child.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        current = false
        held.fail(forbidden); await work.value
        XCTAssertFalse(parent.saleDocumentsContextIsCurrent(context)); XCTAssertFalse(child.contextIsCurrent)
        documentsHidden(child); XCTAssertEqual(p.documents.commandCalls, 0)
    }

    func testNativePaymentDocumentsContextCancelledDismissalRetiresRouteWithoutRead() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        let calls = p.sales.calls, bytes = try documentsJournalBytes(directory)
        let work = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await parent.finishSaleDocuments(context)
        }
        await work.value
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertFalse(child.contextIsCurrent)
        XCTAssertEqual(p.sales.calls, calls); XCTAssertEqual(try documentsJournalBytes(directory), bytes)
    }

    func testNativePaymentDocumentsContextRouteLifecycleDoesNotRewriteCompletedJournal() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        try documentsJournalCycle(store)
        let bytes = try documentsJournalBytes(directory)
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        await child.load(); await parent.finishSaleDocuments(context)
        XCTAssertEqual(try documentsJournalBytes(directory), bytes)
        XCTAssertFalse(child.contextIsCurrent); XCTAssertNil(parent.activeSaleDocumentsContext)
        XCTAssertTrue(parent.canPresentResult(from: parent.accessGeneration))
    }

    func testNativePaymentDocumentsContextExplicitRefreshRevokesRouteBeforeResponse() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        let held = SaleDocumentsAccessHeld<BusinessSaleDetailResponse>()
        p.sales.handler = { try await held.value() }
        let work = Task { await parent.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertFalse(child.contextIsCurrent)
        XCTAssertNil(parent.makeBusinessDocumentsViewModel())
        held.resolve(BusinessSaleDetailResponse(sale: p.sales.sale)); await work.value
        XCTAssertTrue(parent.canPresentResult(from: parent.accessGeneration))
    }

    func testNativePaymentDocumentsContextChangedStoreRequiresChildReadAndKeepsRoute() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        await parent.load()
        let generation = parent.accessGeneration
        let source = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = source.makeNativeDocumentModel()
        await child.load(); XCTAssertTrue(child.hasAuthorizedRead)
        let (replacement, _) = documentsJournal(); p.sales.commandOutcomeStore = replacement
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context)); XCTAssertTrue(child.contextIsCurrent)
        XCTAssertFalse(child.hasAuthorizedRead)
        await child.load()
        XCTAssertTrue(child.hasAuthorizedRead); XCTAssertEqual(p.documents.listCalls, 2)
    }

    func testNativePaymentDocumentsContextPendingBeforeEntryCannotCreateRoute() async throws {
        let p = SaleDocumentsAccessProbes()
        let (store, directory) = documentsJournal(); p.sales.commandOutcomeStore = store
        let current = true
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: SaleDocumentsAccessFixture.sale(), effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions,
            isContextCurrent: { current }).makeNativePaymentModel()
        let owner = UUID()
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: owner,
            command: .cancel, idempotencyKey: .generate(prefix: "route-before-entry"))
        let bytes = try documentsJournalBytes(directory)
        await parent.load()
        XCTAssertNil(parent.makeBusinessDocumentsViewModel()); XCTAssertNil(parent.activeSaleDocumentsContext)
        XCTAssertFalse(parent.canPresentResult(from: parent.accessGeneration))
        XCTAssertEqual(try documentsJournalBytes(directory), bytes); XCTAssertEqual(p.documents.listCalls, 0)
    }


    func testDocumentJournalTicketPersistsIdentityBeforeDispatchAndCompletesSameOwner() async throws {
        let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
        let value = await journalReadyDocuments(p, store: store)
        let before = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        var dispatchedOwner: UUID?
        p.documents.commandHandler = {
            let record = try self.documentJournalRecord(directory)
            XCTAssertEqual(record["format"] as? Int, 1)
            XCTAssertEqual(record["command"] as? String, "internalTicket")
            XCTAssertEqual(record["idempotencyKey"] as? String, p.documents.lastKey?.rawValue)
            XCTAssertTrue(p.documents.lastKey?.rawValue.hasPrefix("document-internal-ticket") == true)
            XCTAssertNil(record["completed"])
            let reconstructed = SaleCommandOutcomeStore(directory: directory, namespace: "documents-tests")
            let pending = try reconstructed.snapshot(organizationId: "org_test", saleId: "sale_test")
            XCTAssertTrue(pending.isPending); XCTAssertNotNil(pending.owner)
            dispatchedOwner = pending.owner
            self.documentsHidden(value)
            return self.journalIssuedDocument(.ticket)
        }
        await run(.ticket, value)
        XCTAssertEqual(p.documents.commandCalls, 1); XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.hasPendingDocumentCommand); XCTAssertNotNil(value.infoMessage)
        XCTAssertTrue(value.documents.contains(self.journalIssuedDocument(.ticket)))
        let after = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        XCTAssertNotEqual(before, after); XCTAssertEqual(after.owner, dispatchedOwner); XCTAssertFalse(after.isPending)
        let record = try documentJournalRecord(directory)
        XCTAssertEqual(record["format"] as? Int, 2); XCTAssertEqual(record["completed"] as? Bool, true)
        let restored = SaleCommandOutcomeStore(directory: directory, namespace: "documents-tests")
        XCTAssertEqual(try restored.snapshot(organizationId: "org_test", saleId: "sale_test"), after)
    }

    func testDocumentJournalPhysicalNotePersistsIdentityBeforeDispatchAndCompletesSameOwner() async throws {
        let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
        let value = await journalReadyDocuments(p, store: store)
        let before = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        var dispatchedOwner: UUID?
        p.documents.commandHandler = {
            let record = try self.documentJournalRecord(directory)
            XCTAssertEqual(record["format"] as? Int, 1)
            XCTAssertEqual(record["command"] as? String, "physicalSaleNote")
            XCTAssertEqual(record["idempotencyKey"] as? String, p.documents.lastKey?.rawValue)
            XCTAssertTrue(p.documents.lastKey?.rawValue.hasPrefix("document-physical-sale-note") == true)
            XCTAssertNil(record["completed"])
            let reconstructed = SaleCommandOutcomeStore(directory: directory, namespace: "documents-tests")
            let pending = try reconstructed.snapshot(organizationId: "org_test", saleId: "sale_test")
            XCTAssertTrue(pending.isPending); XCTAssertNotNil(pending.owner)
            dispatchedOwner = pending.owner
            self.documentsHidden(value)
            return self.journalIssuedDocument(.physical)
        }
        await run(.physical, value)
        XCTAssertEqual(p.documents.commandCalls, 1); XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.hasPendingDocumentCommand); XCTAssertNotNil(value.infoMessage)
        XCTAssertTrue(value.documents.contains(self.journalIssuedDocument(.physical)))
        let after = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        XCTAssertNotEqual(before, after); XCTAssertEqual(after.owner, dispatchedOwner); XCTAssertFalse(after.isPending)
        let record = try documentJournalRecord(directory)
        XCTAssertEqual(record["format"] as? Int, 2); XCTAssertEqual(record["completed"] as? Bool, true)
        let restored = SaleCommandOutcomeStore(directory: directory, namespace: "documents-tests")
        XCTAssertEqual(try restored.snapshot(organizationId: "org_test", saleId: "sale_test"), after)
    }

    func testDocumentJournalInvoicePersistsIdentityBeforeDispatchAndCompletesSameOwner() async throws {
        let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
        let value = await journalReadyDocuments(p, store: store)
        let before = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        var dispatchedOwner: UUID?
        p.documents.commandHandler = {
            let record = try self.documentJournalRecord(directory)
            XCTAssertEqual(record["format"] as? Int, 1)
            XCTAssertEqual(record["command"] as? String, "electronicInvoice")
            XCTAssertEqual(record["idempotencyKey"] as? String, p.documents.lastKey?.rawValue)
            XCTAssertTrue(p.documents.lastKey?.rawValue.hasPrefix("electronic-invoice-issue") == true)
            XCTAssertNil(record["completed"])
            let reconstructed = SaleCommandOutcomeStore(directory: directory, namespace: "documents-tests")
            let pending = try reconstructed.snapshot(organizationId: "org_test", saleId: "sale_test")
            XCTAssertTrue(pending.isPending); XCTAssertNotNil(pending.owner)
            dispatchedOwner = pending.owner
            self.documentsHidden(value)
            return self.journalIssuedDocument(.invoice)
        }
        await run(.invoice, value)
        XCTAssertEqual(p.documents.commandCalls, 1); XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.hasPendingDocumentCommand); XCTAssertNotNil(value.infoMessage)
        XCTAssertTrue(value.documents.contains(self.journalIssuedDocument(.invoice)))
        let after = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
        XCTAssertNotEqual(before, after); XCTAssertEqual(after.owner, dispatchedOwner); XCTAssertFalse(after.isPending)
        let record = try documentJournalRecord(directory)
        XCTAssertEqual(record["format"] as? Int, 2); XCTAssertEqual(record["completed"] as? Bool, true)
        let restored = SaleCommandOutcomeStore(directory: directory, namespace: "documents-tests")
        XCTAssertEqual(try restored.snapshot(organizationId: "org_test", saleId: "sale_test"), after)
    }

    private func journalReadyDocuments(_ p: SaleDocumentsAccessProbes, store: SaleCommandOutcomeStore,
        current: @escaping () -> Bool = { true }, denied: @escaping (APIError) -> Void = { _ in }) async -> BusinessDocumentsViewModel {
        p.sales.commandOutcomeStore = store
        let value = nativeDocuments(p, current: current, denied: denied)
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        value.note = "Nota congelada"
        value.physicalSaleNoteNumber = " PHYSICAL-004 "
        return value
    }

    private func journalIssuedDocument(_ action: Action) -> BusinessDocument {
        switch action {
        case .ticket: return SaleDocumentsAccessFixture.document("ticket_result", type: "internal_ticket")
        case .physical: return SaleDocumentsAccessFixture.document("physical_result", type: "physical_sale_note")
        case .invoice: return SaleDocumentsAccessFixture.document("invoice_result", type: "electronic_invoice")
        }
    }

    private func documentJournalRecord(_ directory: URL) throws -> [String: Any] {
        let rows = try documentsJournalBytes(directory)
        XCTAssertEqual(rows.count, 1)
        let bytes = try XCTUnwrap(rows.values.first)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    }

    func testDocumentJournalUnknownTransportSurvivesStoreAndModelReconstruction() async throws {
        for action in Action.allCases {
            let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
            let value = await journalReadyDocuments(p, store: store)
            p.documents.commandFailure = offline
            await run(action, value)
            let pending = try store.snapshot(organizationId: "org_test", saleId: "sale_test")
            XCTAssertTrue(pending.isPending); XCTAssertNotNil(pending.owner)
            documentsHidden(value); XCTAssertFalse(value.isBusy)
            let bytes = try documentsJournalBytes(directory)
            p.documents.commandFailure = nil
            await value.load(); await value.resume()
            for other in Action.allCases { await run(other, value) }
            let restored = SaleCommandOutcomeStore(directory: directory, namespace: "documents-tests")
            p.sales.commandOutcomeStore = restored
            let fresh = nativeDocuments(p)
            await fresh.load(); fresh.physicalSaleNoteNumber = "PHYSICAL-NEW"
            for other in Action.allCases { await run(other, fresh) }
            documentsHidden(fresh)
            XCTAssertEqual(p.documents.commandCalls, 1); XCTAssertEqual(p.sales.calls, 1)
            XCTAssertEqual(try restored.snapshot(organizationId: "org_test", saleId: "sale_test"), pending)
            XCTAssertEqual(try documentsJournalBytes(directory), bytes)
        }
    }

    func testDocumentJournalDenialsConcealAndPreservePendingOwnership() async throws {
        for action in Action.allCases {
            for denial in denials {
                let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
                var forwarded = 0
                let value = await journalReadyDocuments(p, store: store, denied: { _ in forwarded += 1 })
                p.documents.commandFailure = denial
                await run(action, value)
                concealment(value); XCTAssertEqual(forwarded, 1)
                XCTAssertTrue(try store.snapshot(organizationId: "org_test", saleId: "sale_test").isPending)
                let bytes = try documentsJournalBytes(directory)
                p.documents.commandFailure = nil
                await value.load(); value.resetMessages()
                for other in Action.allCases { await run(other, value) }
                XCTAssertEqual(p.documents.commandCalls, 1)
                XCTAssertEqual(try documentsJournalBytes(directory), bytes)
            }
        }
    }

    func testDocumentJournalCancelledLateSuccessCannotCompleteOrPublish() async throws {
        for action in Action.allCases {
            let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
            let value = await journalReadyDocuments(p, store: store)
            let held = SaleDocumentsAccessHeld<BusinessDocument>()
            p.documents.commandHandler = { try await held.value() }
            let task = Task { await self.run(action, value) }
            await fulfillment(of: [held.entered], timeout: 2)
            let bytes = try documentsJournalBytes(directory)
            task.cancel(); held.resolve(journalIssuedDocument(action)); await task.value
            documentsHidden(value); XCTAssertNil(value.infoMessage); XCTAssertFalse(value.hasPendingDocumentCommand)
            XCTAssertEqual(value.note, ""); XCTAssertEqual(value.physicalSaleNoteNumber, "")
            XCTAssertEqual(try documentsJournalBytes(directory), bytes)
        }
    }

    func testDocumentJournalSuspensionKeepsPhysicalSlotAndLateSuccessPending() async throws {
        for action in Action.allCases {
            let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
            let value = await journalReadyDocuments(p, store: store)
            let held = SaleDocumentsAccessHeld<BusinessDocument>()
            p.documents.commandHandler = { try await held.value() }
            let task = Task { await self.run(action, value) }
            await fulfillment(of: [held.entered], timeout: 2)
            let bytes = try documentsJournalBytes(directory)
            value.suspend(); await value.resume(); await value.load()
            for other in Action.allCases { await run(other, value) }
            XCTAssertTrue(value.hasPendingDocumentCommand); XCTAssertEqual(p.documents.commandCalls, 1)
            XCTAssertEqual(p.sales.calls, 1)
            held.resolve(journalIssuedDocument(action)); await task.value
            documentsHidden(value); XCTAssertNil(value.infoMessage); XCTAssertFalse(value.hasPendingDocumentCommand)
            await value.load(); documentsHidden(value)
            XCTAssertEqual(try documentsJournalBytes(directory), bytes)
        }
    }

    func testDocumentJournalInvalidationPreservesUnknownCommandAcrossResume() async throws {
        for action in Action.allCases {
            let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
            let value = await journalReadyDocuments(p, store: store)
            let held = SaleDocumentsAccessHeld<BusinessDocument>()
            p.documents.commandHandler = { try await held.value() }
            let task = Task { await self.run(action, value) }
            await fulfillment(of: [held.entered], timeout: 2)
            let bytes = try documentsJournalBytes(directory)
            value.invalidateContext(); held.resolve(journalIssuedDocument(action)); await task.value
            await value.resume(); await value.load(); documentsHidden(value)
            XCTAssertNil(value.infoMessage); XCTAssertEqual(p.documents.commandCalls, 1)
            XCTAssertEqual(try documentsJournalBytes(directory), bytes)
        }
    }

    func testDocumentJournalLateDenialCannotReachRetiredParent() async throws {
        for action in Action.allCases {
            let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
            var current = true, forwarded = 0
            let value = await journalReadyDocuments(p, store: store, current: { current }, denied: { _ in forwarded += 1 })
            let held = SaleDocumentsAccessHeld<BusinessDocument>()
            p.documents.commandHandler = { try await held.value() }
            let task = Task { await self.run(action, value) }
            await fulfillment(of: [held.entered], timeout: 2)
            let bytes = try documentsJournalBytes(directory)
            current = false; held.fail(forbidden); await task.value
            documentsHidden(value); XCTAssertEqual(forwarded, 0); XCTAssertNil(value.infoMessage)
            XCTAssertEqual(try documentsJournalBytes(directory), bytes)
        }
    }

    func testDocumentJournalStoreReplacementCannotCompleteEitherStore() async throws {
        for action in Action.allCases {
            let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
            let (replacement, replacementDirectory) = documentsJournal()
            let value = await journalReadyDocuments(p, store: store)
            let held = SaleDocumentsAccessHeld<BusinessDocument>()
            p.documents.commandHandler = { try await held.value() }
            let task = Task { await self.run(action, value) }
            await fulfillment(of: [held.entered], timeout: 2)
            let bytes = try documentsJournalBytes(directory)
            p.sales.commandOutcomeStore = replacement
            held.resolve(journalIssuedDocument(action)); await task.value
            documentsHidden(value); XCTAssertNil(value.infoMessage)
            XCTAssertEqual(try documentsJournalBytes(directory), bytes)
            XCTAssertTrue(try documentsJournalBytes(replacementDirectory).isEmpty)
        }
    }

    func testDocumentJournalForeignOwnerCannotBeCompletedByOldResponse() async throws {
        for action in Action.allCases {
            let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
            let value = await journalReadyDocuments(p, store: store)
            let held = SaleDocumentsAccessHeld<BusinessDocument>()
            p.documents.commandHandler = { try await held.value() }
            let task = Task { await self.run(action, value) }
            await fulfillment(of: [held.entered], timeout: 2)
            var record = try documentJournalRecord(directory)
            let replacement = UUID(); record["owner"] = replacement.uuidString
            let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
            try JSONSerialization.data(withJSONObject: record).write(to: file, options: .atomic)
            let bytes = try documentsJournalBytes(directory)
            held.resolve(journalIssuedDocument(action)); await task.value
            documentsHidden(value); XCTAssertNil(value.infoMessage)
            XCTAssertEqual(try store.snapshot(organizationId: "org_test", saleId: "sale_test"),
                SaleCommandOutcomeStore.Snapshot(owner: replacement, isPending: true))
            XCTAssertEqual(try documentsJournalBytes(directory), bytes)
        }
    }

    func testDocumentJournalBlocksAnotherModelAndRequiresFreshReadAfterCompletion() async throws {
        let (store, _) = documentsJournal(), p = SaleDocumentsAccessProbes(), other = SaleDocumentsAccessProbes()
        let value = await journalReadyDocuments(p, store: store)
        let second = await journalReadyDocuments(other, store: store)
        let held = SaleDocumentsAccessHeld<BusinessDocument>()
        p.documents.commandHandler = { try await held.value() }
        let task = Task { await value.generateInternalTicket() }
        await fulfillment(of: [held.entered], timeout: 2)
        documentsHidden(value); documentsHidden(second)
        for action in Action.allCases { await run(action, second) }
        XCTAssertEqual(other.documents.commandCalls, 0)
        held.resolve(journalIssuedDocument(.ticket)); await task.value
        XCTAssertTrue(value.hasAuthorizedRead); documentsHidden(second)
        await second.load(); XCTAssertTrue(second.hasAuthorizedRead)
        XCTAssertEqual(other.sales.calls, 2); XCTAssertEqual(other.documents.listCalls, 2)
    }

    func testDocumentJournalUnrelatedSaleCommandDoesNotInvalidateOwnCompletion() async throws {
        for action in Action.allCases {
            let (store, _) = documentsJournal(), p = SaleDocumentsAccessProbes()
            let value = await journalReadyDocuments(p, store: store)
            let otherOwner = UUID()
            p.documents.commandHandler = {
                try store.begin(organizationId: "org_test", saleId: "other_sale", owner: otherOwner,
                    command: .cancel, idempotencyKey: .generate(prefix: "unrelated"))
                return self.journalIssuedDocument(action)
            }
            await run(action, value)
            XCTAssertTrue(value.hasAuthorizedRead); XCTAssertNotNil(value.infoMessage)
            XCTAssertFalse(try store.snapshot(organizationId: "org_test", saleId: "sale_test").isPending)
            XCTAssertEqual(try store.snapshot(organizationId: "org_test", saleId: "other_sale"),
                SaleCommandOutcomeStore.Snapshot(owner: otherOwner, isPending: true))
        }
    }

    func testDocumentJournalCorruptStampBeforeDispatchBlocksAllIssuers() async throws {
        let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
        try documentsJournalCycle(store)
        let value = await journalReadyDocuments(p, store: store)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try Data("invalid journal".utf8).write(to: file, options: .atomic)
        let bytes = try documentsJournalBytes(directory)
        for action in Action.allCases { await run(action, value) }
        documentsHidden(value); XCTAssertEqual(p.documents.commandCalls, 0)
        XCTAssertEqual(try documentsJournalBytes(directory), bytes)
    }

    func testDocumentJournalUnavailableDestinationCannotDispatch() async throws {
        for action in Action.allCases {
            let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
            let value = await journalReadyDocuments(p, store: store)
            try Data("occupied path".utf8).write(to: directory)
            await run(action, value)
            XCTAssertEqual(p.documents.commandCalls, 0); XCTAssertFalse(value.hasPendingDocumentCommand)
            XCTAssertEqual(try Data(contentsOf: directory), Data("occupied path".utf8))
        }
    }

    func testDocumentJournalPhysicalRequestAndIdentityStayFrozenDuringAwait() async throws {
        let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
        let value = await journalReadyDocuments(p, store: store)
        let held = SaleDocumentsAccessHeld<BusinessDocument>()
        p.documents.commandHandler = { try await held.value() }
        let task = Task { await value.registerPhysicalSaleNote() }
        await fulfillment(of: [held.entered], timeout: 2)
        let record = try documentJournalRecord(directory), key = p.documents.lastKey
        value.note = "changed"; value.physicalSaleNoteNumber = "CHANGED"
        XCTAssertEqual(p.documents.lastPhysicalRequest, RegisterPhysicalSaleNoteRequest(physicalNumber: "PHYSICAL-004", note: "Nota congelada"))
        XCTAssertEqual(record["idempotencyKey"] as? String, key?.rawValue)
        held.resolve(journalIssuedDocument(.physical)); await task.value
        XCTAssertEqual(p.documents.lastKey, key); XCTAssertEqual(p.documents.commandCalls, 1)
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testDocumentJournalCancelledBeforeEntryCreatesNeitherRecordNorRequest() async throws {
        for action in Action.allCases {
            let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
            let value = await journalReadyDocuments(p, store: store)
            let held = SaleDocumentsAccessHeld<Bool>()
            let task = Task { _ = try? await held.value(); await self.run(action, value) }
            await fulfillment(of: [held.entered], timeout: 2)
            task.cancel(); held.resolve(true); await task.value
            XCTAssertEqual(p.documents.commandCalls, 0); XCTAssertTrue(try documentsJournalBytes(directory).isEmpty)
            XCTAssertTrue(value.hasAuthorizedRead)
        }
    }

    func testDocumentJournalReadOnlyPermissionCreatesNoClaims() async throws {
        let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
        p.sales.commandOutcomeStore = store
        let value = nativeDocuments(p, permissions: ["business.documents.view"])
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        value.physicalSaleNoteNumber = "PHYSICAL-004"
        for action in Action.allCases { await run(action, value) }
        XCTAssertEqual(p.documents.commandCalls, 0); XCTAssertTrue(try documentsJournalBytes(directory).isEmpty)
    }

    func testDocumentJournalBlankPhysicalNumberDoesNotClaimSale() async throws {
        let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
        let value = await journalReadyDocuments(p, store: store)
        value.physicalSaleNoteNumber = "  "
        await value.registerPhysicalSaleNote()
        XCTAssertEqual(p.documents.commandCalls, 0); XCTAssertTrue(try documentsJournalBytes(directory).isEmpty)
    }

    func testDocumentJournalReplayedResponsesCompleteWithoutResubmission() async throws {
        for action in Action.allCases {
            let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
            let value = await journalReadyDocuments(p, store: store)
            p.documents.replayed = true
            await run(action, value)
            XCTAssertEqual(p.documents.commandCalls, 1); XCTAssertTrue(value.hasAuthorizedRead)
            XCTAssertNotNil(value.infoMessage)
            XCTAssertEqual(try documentJournalRecord(directory)["completed"] as? Bool, true)
        }
    }

    func testDocumentJournalForeignScopeAndEmptyIdentityResponsesRemainPending() async throws {
        for action in Action.allCases {
            for variant in 0..<5 {
                let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
                let value = await journalReadyDocuments(p, store: store)
                let correct = journalIssuedDocument(action)
                p.documents.commandHandler = {
                    BusinessDocument(id: variant == 0 ? "" : correct.id,
                        saleId: variant == 1 ? "other_sale" : "sale_test", type: correct.type, status: "issued",
                        documentId: variant == 2 ? " " : correct.documentId,
                        organizationId: variant == 3 ? "other_org" : "org_test",
                        branchId: variant == 4 ? "other_branch" : "branch_test")
                }
                await run(action, value)
                documentsHidden(value); XCTAssertNil(value.infoMessage); XCTAssertEqual(p.documents.commandCalls, 1)
                XCTAssertTrue(try store.snapshot(organizationId: "org_test", saleId: "sale_test").isPending)
                XCTAssertNil(try documentJournalRecord(directory)["completed"])
            }
        }
    }

    func testDocumentJournalWrongDocumentKindCannotCompleteClaim() async throws {
        for action in Action.allCases {
            let (store, _) = documentsJournal(), p = SaleDocumentsAccessProbes()
            let value = await journalReadyDocuments(p, store: store)
            p.documents.commandHandler = { SaleDocumentsAccessFixture.document(type: "credit_note") }
            await run(action, value)
            documentsHidden(value); XCTAssertNil(value.infoMessage)
            XCTAssertTrue(try store.snapshot(organizationId: "org_test", saleId: "sale_test").isPending)
        }
    }

    func testDocumentJournalTaxFailureCannotBeClearedByOrdinaryReads() async throws {
        let (store, directory) = documentsJournal(), p = SaleDocumentsAccessProbes()
        let value = await journalReadyDocuments(p, store: store)
        p.documents.commandFailure = taxBlocker
        await value.issueElectronicInvoice()
        let bytes = try documentsJournalBytes(directory)
        documentsHidden(value); XCTAssertTrue(try store.snapshot(organizationId: "org_test", saleId: "sale_test").isPending)
        p.documents.commandFailure = nil
        await value.load(); await value.resume(); await value.issueElectronicInvoice()
        XCTAssertEqual(p.documents.commandCalls, 1); XCTAssertEqual(try documentsJournalBytes(directory), bytes)
    }

    func testDocumentJournalDetailParentRetainsRouteWhileChildWritesAndRefreshesOnReturn() async throws {
        let (store, _) = documentsJournal(), p = SaleDocumentsAccessProbes()
        p.sales.commandOutcomeStore = store
        let parent = SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: SaleDocumentsAccessFixture.revisions, effectivePermissions: ["*"],
            salesRepository: p.sales).makeNativeReadModel()
        await parent.load()
        let seed = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p.documents))
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = seed.makeNativeDocumentModel(); await child.load()
        let held = SaleDocumentsAccessHeld<BusinessDocument>()
        p.documents.commandHandler = { try await held.value() }
        let task = Task { await child.generateInternalTicket() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context))
        XCTAssertFalse(parent.canPresentResult(from: parent.accessGeneration))
        held.resolve(journalIssuedDocument(.ticket)); await task.value
        XCTAssertTrue(child.hasAuthorizedRead); XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context))
        let reads = p.sales.calls
        await parent.finishSaleDocuments(context)
        XCTAssertEqual(p.sales.calls, reads + 1); XCTAssertTrue(parent.hasAuthorizedRead)
        documentsHidden(child)
    }

    func testDocumentJournalPaymentParentRetainsRouteWhileChildWritesAndRefreshesOnReturn() async throws {
        let (store, _) = documentsJournal(), p = SaleDocumentsAccessProbes()
        p.sales.commandOutcomeStore = store
        let parent = PaymentRegisterViewModel(organizationId: "org_test", branchId: "branch_test",
            sale: p.sales.sale, effectivePermissions: ["*"],
            cashRepository: SaleDocumentsAccessCash(), paymentsRepository: SaleDocumentsAccessPayments(),
            receivablesRepository: SaleDocumentsAccessReceivables(), documentsRepository: p.documents,
            salesRepository: p.sales, activityId: "activity_test", revisions: SaleDocumentsAccessFixture.revisions).makeNativePaymentModel()
        await parent.load()
        let seed = try XCTUnwrap(parent.makeBusinessDocumentsViewModel())
        let context = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let child = seed.makeNativeDocumentModel(); await child.load()
        let held = SaleDocumentsAccessHeld<BusinessDocument>()
        p.documents.commandHandler = { try await held.value() }
        let task = Task { await child.generateInternalTicket() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context)); XCTAssertFalse(parent.hasAuthorizedRead)
        held.resolve(journalIssuedDocument(.ticket)); await task.value
        XCTAssertTrue(child.hasAuthorizedRead); XCTAssertTrue(parent.saleDocumentsContextIsCurrent(context))
        let reads = p.sales.calls
        await parent.finishSaleDocuments(context)
        XCTAssertEqual(p.sales.calls, reads + 1); XCTAssertTrue(parent.hasAuthorizedRead)
        documentsHidden(child)
    }


}

@MainActor
private final class SaleDocumentsAccessProbes {
    let documents = SaleDocumentsAccessRepository()
    let sales = SaleDocumentsAccessSales()
}

@MainActor
private enum SaleDocumentsAccessFixture {
    static let revisions = BusinessRevisions(catalogRevision: "cat_test", taxConfigurationRevision: "tax_test")
    static func sale(id: String = "sale_test", organization: String = "org_test", branch: String = "branch_test", total: String = "11.50") -> BusinessSale {
        BusinessSale(id: id, organizationId: organization, branchId: branch, activityId: "activity_test", customerId: "customer_test", customerName: "Cliente de prueba", status: "confirmed", paymentStatus: "paid", documentStatus: "not_required", totals: SaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "10.00"), discountTotal: MoneyAmount(amount: "0.00"), taxTotal: MoneyAmount(amount: "1.50"), grandTotal: MoneyAmount(amount: total)), items: [BusinessSaleItem(id: "item_test", name: "Producto de prueba", quantity: "1", taxProfileCode: "IVA15", taxTreatment: "taxed", taxRate: "15", sriTaxCode: "2", sriRateCode: "4")])
    }
    static func document(_ id: String = "document_test", type: String = "electronic_invoice") -> BusinessDocument {
        BusinessDocument(id: id, saleId: "sale_test", type: type, status: "authorized", number: "TEST-001")
    }
}

@MainActor
private final class SaleDocumentsAccessHeld<Value> {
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
private final class SaleDocumentsAccessRepository: BusinessDocumentsRepository {
    var documents: [BusinessDocument] = []
    var listFailure: APIError?
    var commandFailure: APIError?
    var listCalls = 0
    var commandCalls = 0
    var lastFilters: BusinessElectronicDocumentFilters?
    var lastKey: IdempotencyKey?
    var lastPhysicalRequest: RegisterPhysicalSaleNoteRequest?
    var replayed = false
    var listHandler: (() async throws -> BusinessElectronicDocumentsResponse)?
    var commandHandler: (() async throws -> BusinessDocument)?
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
        commandCalls += 1
        lastKey = idempotencyKey
        if let commandFailure { throw commandFailure }
        let document: BusinessDocument
        if let commandHandler { document = try await commandHandler() }
        else { document = SaleDocumentsAccessFixture.document("ticket_test", type: "internal_ticket") }
        return BusinessDocumentResponse(document: document, idempotencyReplayed: replayed)
    }

    func registerPhysicalSaleNote(
        organizationId: String,
        saleId: String,
        idempotencyKey: IdempotencyKey,
        request: RegisterPhysicalSaleNoteRequest
    ) async throws -> BusinessDocumentResponse {
        commandCalls += 1
        lastKey = idempotencyKey
        lastPhysicalRequest = request
        if let commandFailure { throw commandFailure }
        let document: BusinessDocument
        if let commandHandler { document = try await commandHandler() }
        else { document = SaleDocumentsAccessFixture.document("physical_test", type: "physical_sale_note") }
        return BusinessDocumentResponse(document: document, idempotencyReplayed: replayed)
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
        commandCalls += 1
        lastKey = idempotencyKey
        if let commandFailure { throw commandFailure }
        let document: BusinessDocument
        if let commandHandler { document = try await commandHandler() }
        else { document = SaleDocumentsAccessFixture.document() }
        return BusinessElectronicDocumentIssueResponse(document: document, authorized: true, stoppedBeforeSri: false, replayed: replayed)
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
        listCalls += 1
        lastFilters = filters
        if let listHandler { return try await listHandler() }
        if let listFailure { throw listFailure }
        return BusinessElectronicDocumentsResponse(documents: documents)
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
private final class SaleDocumentsAccessSales: SalesRepository {
    var commandOutcomeStore: SaleCommandOutcomeStore?
    var sale = SaleDocumentsAccessFixture.sale()
    var failure: APIError?
    var calls = 0
    var handler: (() async throws -> BusinessSaleDetailResponse)?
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
        calls += 1
        if let handler { return try await handler() }
        if let failure { throw failure }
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
private final class SaleDocumentsAccessCash: CashRepository {

    func current(
        organizationId: String,
        branchId: String
    ) async throws -> CashCurrentSessionResponse {
        return CashCurrentSessionResponse(session: nil)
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
private final class SaleDocumentsAccessPayments: PaymentsRepository {

    func register(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: RegisterPaymentRequest
    ) async throws -> PaymentResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
private final class SaleDocumentsAccessReceivables: ReceivablesRepository {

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
        throw APIError.transport("Unused test operation")
    }

    func collect(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CollectReceivableRequest
    ) async throws -> ReceivableCollectionResponse {
        throw APIError.transport("Unused test operation")
    }

}

