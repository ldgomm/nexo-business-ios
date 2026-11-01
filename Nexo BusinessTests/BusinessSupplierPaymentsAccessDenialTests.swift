import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSupplierPaymentsAccessDenialTests: XCTestCase {
    private let denied = APIError.server(statusCode: 403, code: "scope_denied", message: "Denied", requestId: nil)
    private var denials: [APIError] { [denied, .missingAccessToken, .server(statusCode: 401, code: nil, message: "Expired", requestId: nil)] }
    private var permissions: Set<String> { [BusinessProcurementPermission.supplierPaymentsView, BusinessProcurementPermission.supplierPaymentsVoid,
        BusinessProcurementPermission.supplierPaymentsSensitiveView, BusinessProcurementPermission.suppliersView,
        BusinessProcurementPermission.payablesView, BusinessProcurementPermission.supplierDocumentsView] }
    private func list(_ repo: SPAccessRepository, scope: BusinessSupplierPaymentAccessScope? = nil) -> BusinessSupplierPaymentsViewModel {
        .init(organizationId: "org", branchId: "branch", supplierId: "sup", activeModules: [.modulePurchases],
              effectivePermissions: permissions, repository: repo, accessScope: scope)
    }
    private func detail(_ repo: SPAccessRepository, scope: BusinessSupplierPaymentAccessScope? = nil) -> BusinessSupplierPaymentDetailViewModel {
        .init(organizationId: "org", activeModules: [.modulePurchases], effectivePermissions: permissions,
              supplierPayment: SPAccessFixture.payment(), supplierName: "Cached supplier", repository: repo, accessScope: scope)
    }
    func testListDenialsConcealRowsNamesAmountsAndPagination() async {
        for error in denials {
            let repo = SPAccessRepository(); let model = list(repo); await model.refresh()
            XCTAssertEqual(model.supplierPayments.count, 1); repo.listError = error; await model.refresh()
            XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.supplierPayments.isEmpty)
            XCTAssertNil(model.nextCursor); XCTAssertFalse(model.hasMore); XCTAssertNil(model.infoMessage); XCTAssertNil(model.referenceWarning)
        }
    }
    func testPaginationDenialClearsPreviousPages() async throws {
        let repo = SPAccessRepository(); let model = list(repo); await model.refresh()
        let row = try XCTUnwrap(model.supplierPayments.first); repo.listError = denied; await model.loadNextPageIfNeeded(currentPayment: row)
        XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.supplierPayments.isEmpty); XCTAssertNil(model.nextCursor)
    }
    func testRecoveryRequiresFreshAuthorizedListRead() async {
        let repo = SPAccessRepository(); let model = list(repo); repo.listError = denied; await model.refresh()
        repo.listError = .transport("offline"); await model.refresh(); XCTAssertTrue(model.isAccessDenied)
        repo.listError = nil; await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied)
    }
    func testCallbacksCannotSeedOrRecoverFilteredSnapshots() async {
        let repo = SPAccessRepository(); let model = list(repo); model.replace(SPAccessFixture.payment()); XCTAssertFalse(model.hasLoaded)
        await model.refresh(); model.replace(SPAccessFixture.payment()); XCTAssertTrue(model.supplierPayments.isEmpty)
        repo.listError = denied; await model.refresh(); model.replace(SPAccessFixture.payment()); XCTAssertTrue(model.isAccessDenied)
    }
    func testEveryFilterChangeConcealsPreviousSnapshot() async {
        let repo = SPAccessRepository(); let model = list(repo)
        let edits: [() -> Void] = [{ model.query = "PAY" }, { model.paymentFrom = "2026-09-01" },
            { model.paymentTo = "2026-09-30" }, { model.statusFilter = .recorded }, { model.methodFilter = .bankTransfer }]
        for edit in edits {
            await model.refresh(); XCTAssertTrue(model.hasLoaded); edit()
            XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.supplierPayments.isEmpty); XCTAssertNil(model.nextCursor)
        }
    }
    func testFilterChangeDiscardsLatePageBeforeReferenceReads() async {
        let repo = SPAccessRepository(); let model = list(repo); let held = SPAccessHeld<BusinessProcurementSupplierPaymentListResponse>()
        repo.listHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); model.query = "changed"; held.resolve(SPAccessFixture.page()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.isLoading); XCTAssertEqual(repo.calls, ["listSupplierPayments"])
    }
    func testSupersededListDenialCannotInvalidateNewSnapshot() async {
        let repo = SPAccessRepository(); let model = list(repo); let held = SPAccessHeld<BusinessProcurementSupplierPaymentListResponse>()
        repo.listHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); repo.listHandler = nil; await model.refresh()
        held.fail(denied); await task.value; XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied)
    }
    func testCancelledListCannotPublishOrFetchReferences() async {
        let repo = SPAccessRepository(); let model = list(repo); let held = SPAccessHeld<BusinessProcurementSupplierPaymentListResponse>()
        repo.listHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(SPAccessFixture.page()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.isLoading); XCTAssertEqual(repo.calls, ["listSupplierPayments"])
    }
    func testListRejectsForeignBranchSupplierAndEmptyIdentity() async {
        for row in [SPAccessFixture.payment(branch: "foreign"), SPAccessFixture.payment(supplier: "foreign"), SPAccessFixture.payment(id: "")] {
            let repo = SPAccessRepository(); let model = list(repo); repo.row = row; await model.refresh()
            XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.supplierPayments.isEmpty); XCTAssertNotNil(model.errorMessage)
            XCTAssertEqual(repo.calls, ["listSupplierPayments"])
        }
    }
    func testListRejectsRowsOutsideStatusMethodAndDateFilters() async {
        for choice in 0..<4 {
            let repo = SPAccessRepository(); let model = list(repo)
            switch choice {
            case 0: model.statusFilter = .voided
            case 1: model.methodFilter = .cash
            case 2: model.paymentFrom = "2026-09-12"
            default: model.paymentTo = "2026-09-10"
            }
            await model.refresh(); XCTAssertFalse(model.hasLoaded); XCTAssertEqual(repo.calls, ["listSupplierPayments"])
        }
    }
    func testSupplierReferenceDenialsInvalidateList() async {
        for error in denials {
            let repo = SPAccessRepository(); let model = list(repo); repo.supplierError = error
            await model.refresh(); XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.supplierPayments.isEmpty)
        }
    }
    func testForeignSupplierNameCannotBeDisplayed() async {
        let repo = SPAccessRepository(); let model = list(repo); repo.supplierHandler = { SPAccessFixture.supplierEnvelope(id: "foreign") }
        await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertNil(model.supplierPayments.first?.supplierName); XCTAssertNotNil(model.referenceWarning)
    }
    func testReferenceTransportFailureKeepsAuthorizedPaymentOnly() async {
        let repo = SPAccessRepository(); let model = list(repo); repo.supplierError = .transport("offline")
        await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertEqual(model.supplierPayments.first?.payment.amount.amount, "62.00")
        XCTAssertNil(model.supplierPayments.first?.supplierName)
    }
    func testPaymentOnlyPermissionSkipsProtectedReferences() async {
        let repo = SPAccessRepository(); let model = BusinessSupplierPaymentsViewModel(organizationId: "org", activeModules: [.modulePurchases],
            effectivePermissions: [BusinessProcurementPermission.supplierPaymentsView], repository: repo)
        await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertEqual(repo.calls, ["listSupplierPayments"])
    }
    func testPaginationDeduplicatesAndReusesCurrentSupplierName() async throws {
        let repo = SPAccessRepository(); let model = list(repo); await model.refresh(); let row = try XCTUnwrap(model.supplierPayments.first)
        await model.loadNextPageIfNeeded(currentPayment: row)
        XCTAssertEqual(model.supplierPayments.count, 1); XCTAssertEqual(repo.calls.filter { $0 == "getSupplier" }.count, 1)
        XCTAssertEqual(repo.filters.last?.cursor, "next")
    }
    func testRevocationDuringNameReadDiscardsPendingList() async {
        let repo = SPAccessRepository(); let scope = BusinessSupplierPaymentAccessScope(organizationId: "org"); let model = list(repo, scope: scope)
        let held = SPAccessHeld<BusinessProcurementSupplierEnvelopeResponse>(); repo.supplierHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        scope.deny(); held.resolve(SPAccessFixture.supplierEnvelope()); await task.value
        XCTAssertTrue(model.supplierPayments.isEmpty); XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.isLoading)
    }
    func testInitialActionContextDoesNotGrantNativeReadCredit() {
        let model = detail(SPAccessRepository()); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.authorizedSupplierPayment)
        XCTAssertNil(model.authorizationID); XCTAssertNil(model.supplierName); XCTAssertTrue(model.payableReferences.isEmpty)
        XCTAssertNil(model.visibleReference); XCTAssertNil(model.visibleNotes)
    }
    func testDetailDenialsPropagateToListAndConcealEvidence() async {
        for error in denials {
            let repo = SPAccessRepository(); let scope = BusinessSupplierPaymentAccessScope(organizationId: "org")
            let parent = list(repo, scope: scope); let model = detail(repo, scope: scope); await parent.refresh(); await model.refresh()
            repo.getError = error; await model.refresh()
            XCTAssertTrue(model.isAccessDenied); XCTAssertNil(model.authorizedSupplierPayment); XCTAssertTrue(model.supplierPayment.id.isEmpty)
            XCTAssertTrue(model.supplierPayment.amount.amount.isEmpty); XCTAssertTrue(model.supplierPayment.allocations.isEmpty)
            XCTAssertNil(model.visibleReference); XCTAssertNil(model.visibleNotes); XCTAssertNil(model.authorizationID)
            XCTAssertFalse(model.canVoid); XCTAssertTrue(parent.supplierPayments.isEmpty)
        }
    }
    func testListRecoveryCannotReviveDetailOrPriorReadAuthorization() async {
        let repo = SPAccessRepository(); let scope = BusinessSupplierPaymentAccessScope(organizationId: "org")
        let parent = list(repo, scope: scope); let model = detail(repo, scope: scope); await model.refresh(); let authorization = model.authorizationID
        repo.getError = denied; await model.refresh(); await parent.refresh()
        XCTAssertTrue(parent.hasLoaded); XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.canVoid); XCTAssertNil(model.authorizationID)
        repo.getError = nil; await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertNotEqual(model.authorizationID, authorization)
    }
    func testDetailRejectsForeignIdentityBranchSupplierAndCurrency() async {
        for row in [SPAccessFixture.payment(id: "foreign"), SPAccessFixture.payment(branch: "foreign"),
                    SPAccessFixture.payment(supplier: "foreign"), SPAccessFixture.payment(currency: "EUR")] {
            let repo = SPAccessRepository(); let model = detail(repo); repo.row = row; await model.refresh()
            XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.authorizedSupplierPayment); XCTAssertFalse(model.canVoid)
            XCTAssertEqual(repo.calls, ["getSupplierPayment"])
        }
    }
    func testEveryDetailReferenceDenialConcealsPaymentAndActions() async {
        for error in denials {
            for endpoint in 0..<3 {
                let repo = SPAccessRepository(); let model = detail(repo)
                if endpoint == 0 { repo.supplierError = error } else if endpoint == 1 { repo.payableError = error } else { repo.documentError = error }
                await model.refresh(); XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.canVoid)
                XCTAssertTrue(model.payableReferences.isEmpty); XCTAssertNil(model.visibleReference)
            }
        }
    }
    func testForeignPayableCannotSupplyLabelsOrTriggerDocumentRead() async {
        for row in [SPAccessFixture.payable(id: "foreign"), SPAccessFixture.payable(branch: "foreign"),
                    SPAccessFixture.payable(supplier: "foreign"), SPAccessFixture.payable(currency: "EUR")] {
            let repo = SPAccessRepository(); let model = detail(repo); repo.payableHandler = { SPAccessFixture.payableEnvelope(row) }
            await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertTrue(model.payableReferences.isEmpty)
            XCTAssertFalse(repo.calls.contains("getSupplierDocument")); XCTAssertNotNil(model.referenceWarning)
        }
    }
    func testForeignDocumentCannotSupplyPrivateNumber() async {
        for row in [SPAccessFixture.document(id: "foreign"), SPAccessFixture.document(branch: "foreign"),
                    SPAccessFixture.document(supplier: "foreign"), SPAccessFixture.document(currency: "EUR"), SPAccessFixture.document(payableId: "foreign")] {
            let repo = SPAccessRepository(); let model = detail(repo); repo.documentHandler = { SPAccessFixture.documentEnvelope(row) }
            await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertEqual(model.payableReferences["pay"], "Documento de proveedor")
            XCTAssertNotNil(model.referenceWarning)
        }
    }
    func testRefreshClearsOldReferenceNamesOnTransportFailure() async {
        let repo = SPAccessRepository(); let model = detail(repo); await model.refresh(); XCTAssertNotNil(model.supplierName)
        repo.supplierError = .transport("offline"); repo.payableError = .transport("offline"); await model.refresh()
        XCTAssertTrue(model.hasLoaded); XCTAssertNil(model.supplierName); XCTAssertTrue(model.payableReferences.isEmpty)
    }
    func testDetailOnlyPermissionSkipsReferencesAndSensitiveEvidence() async {
        let repo = SPAccessRepository(); let model = BusinessSupplierPaymentDetailViewModel(organizationId: "org", activeModules: [.modulePurchases],
            effectivePermissions: [BusinessProcurementPermission.supplierPaymentsView], supplierPayment: SPAccessFixture.payment(), repository: repo)
        await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertEqual(repo.calls, ["getSupplierPayment"])
        XCTAssertNil(model.visibleReference); XCTAssertNil(model.visibleNotes); XCTAssertFalse(model.canVoid)
    }
    func testSupersededDetailDenialCannotHideNewRead() async {
        let repo = SPAccessRepository(); let model = detail(repo); let held = SPAccessHeld<BusinessProcurementSupplierPaymentEnvelopeResponse>()
        repo.getHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); repo.getHandler = nil; await model.refresh(); let authorization = model.authorizationID
        held.fail(denied); await task.value; XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.authorizationID, authorization)
    }
    func testRevocationDuringDocumentReadCannotPublishReferences() async {
        let repo = SPAccessRepository(); let scope = BusinessSupplierPaymentAccessScope(organizationId: "org"); let model = detail(repo, scope: scope)
        let held = SPAccessHeld<BusinessProcurementSupplierDocumentEnvelopeResponse>(); repo.documentHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2); scope.deny()
        held.resolve(SPAccessFixture.documentEnvelope()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.payableReferences.isEmpty); XCTAssertNil(model.visibleReference); XCTAssertFalse(model.isLoading)
    }
    func testRefreshRevokesPriorReadAuthorizationBeforeAwait() async {
        let repo = SPAccessRepository(); let model = detail(repo); await model.refresh(); let previous = model.authorizationID
        let held = SPAccessHeld<BusinessProcurementSupplierPaymentEnvelopeResponse>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertNil(model.authorizationID); XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.canVoid)
        held.resolve(SPAccessFixture.paymentEnvelope()); await task.value; XCTAssertTrue(model.hasLoaded); XCTAssertNotEqual(model.authorizationID, previous)
    }
    func testCancelledDetailCannotPublishOrHydrateReferences() async {
        let repo = SPAccessRepository(); let model = detail(repo); let held = SPAccessHeld<BusinessProcurementSupplierPaymentEnvelopeResponse>()
        repo.getHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(SPAccessFixture.paymentEnvelope()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.isLoading); XCTAssertEqual(repo.calls, ["getSupplierPayment"])
    }
    func testVoidDenialsInvalidateListDetailAndAllEvidence() async {
        for error in denials {
            let repo = SPAccessRepository(); let scope = BusinessSupplierPaymentAccessScope(organizationId: "org")
            let parent = list(repo, scope: scope); let model = detail(repo, scope: scope); await parent.refresh(); await model.refresh()
            repo.voidError = error; let result = await model.void(reason: "Duplicado")
            XCTAssertNil(result); XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.canVoid)
            XCTAssertTrue(parent.supplierPayments.isEmpty); XCTAssertTrue(model.supplierPayment.allocations.isEmpty); XCTAssertNil(model.infoMessage)
        }
    }
    func testDeniedActionCannotRecoverThroughCallbackOrAnotherListRead() async {
        let repo = SPAccessRepository(); let scope = BusinessSupplierPaymentAccessScope(organizationId: "org"); let model = detail(repo, scope: scope)
        await model.refresh(); repo.voidError = denied; _ = await model.void(reason: "Duplicado"); repo.voidError = nil
        await list(repo, scope: scope).refresh(); model.replace(SPAccessFixture.payment()); let blocked = await model.void(reason: "Duplicado")
        XCTAssertNil(blocked); XCTAssertFalse(model.hasLoaded); XCTAssertEqual(repo.calls.filter { $0 == "voidSupplierPayment" }.count, 1)
    }
    func testLateVoidSuccessAfterRevocationIsDiscarded() async {
        let repo = SPAccessRepository(); let scope = BusinessSupplierPaymentAccessScope(organizationId: "org"); let model = detail(repo, scope: scope)
        await model.refresh(); let held = SPAccessHeld<BusinessProcurementSupplierPaymentEnvelopeResponse>(); repo.voidHandler = { try await held.value() }
        let task = Task { await model.void(reason: "Duplicado") }; await fulfillment(of: [held.entered], timeout: 2); scope.deny()
        held.resolve(SPAccessFixture.paymentEnvelope(SPAccessFixture.payment(status: .voided, version: 2))); let result = await task.value
        XCTAssertNil(result); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.infoMessage); XCTAssertNil(model.authorizationID); XCTAssertFalse(model.isVoiding)
    }
    func testSupersededVoidDenialCannotInvalidateNewAuthorizedRead() async {
        let repo = SPAccessRepository(); let model = detail(repo); await model.refresh()
        let held = SPAccessHeld<BusinessProcurementSupplierPaymentEnvelopeResponse>(); repo.voidHandler = { try await held.value() }
        let task = Task { await model.void(reason: "Duplicado") }; await fulfillment(of: [held.entered], timeout: 2)
        await model.refresh(); let authorization = model.authorizationID; held.fail(denied); let result = await task.value
        XCTAssertNil(result); XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.authorizationID, authorization)
    }
    func testClosingPendingVoidDiscardsLateSuccessAndRequiresOwnRead() async {
        let repo = SPAccessRepository(); let model = detail(repo); await model.refresh()
        let held = SPAccessHeld<BusinessProcurementSupplierPaymentEnvelopeResponse>(); repo.voidHandler = { try await held.value() }
        let task = Task { await model.void(reason: "Duplicado") }; await fulfillment(of: [held.entered], timeout: 2); model.cancelPendingVoid()
        held.resolve(SPAccessFixture.paymentEnvelope(SPAccessFixture.payment(status: .voided, version: 2))); let result = await task.value
        XCTAssertNil(result); XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.canVoid); XCTAssertNil(model.infoMessage)
        await model.refresh(); XCTAssertTrue(model.hasLoaded)
    }
    func testCancelledVoidCannotPublishAcknowledgement() async {
        let repo = SPAccessRepository(); let model = detail(repo); await model.refresh()
        let held = SPAccessHeld<BusinessProcurementSupplierPaymentEnvelopeResponse>(); repo.voidHandler = { try await held.value() }
        let task = Task { await model.void(reason: "Duplicado") }; await fulfillment(of: [held.entered], timeout: 2); task.cancel()
        held.resolve(SPAccessFixture.paymentEnvelope(SPAccessFixture.payment(status: .voided, version: 2))); let result = await task.value
        XCTAssertNil(result); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.authorizationID); XCTAssertFalse(model.isVoiding)
    }
    func testVoidRejectsForeignIdentityBranchSupplierCurrencyAndAllocation() async {
        for row in [SPAccessFixture.payment(id: "foreign"), SPAccessFixture.payment(branch: "foreign"), SPAccessFixture.payment(supplier: "foreign"),
                    SPAccessFixture.payment(currency: "EUR"), SPAccessFixture.payment(payableId: "foreign")] {
            let repo = SPAccessRepository(); let model = detail(repo); await model.refresh(); repo.voidHandler = { SPAccessFixture.paymentEnvelope(row) }
            let result = await model.void(reason: "Duplicado"); XCTAssertNil(result); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.infoMessage)
        }
    }
    func testVoidPreservesReasonVersionIdempotencyAndServerBalancesOnRetry() async throws {
        let repo = SPAccessRepository(); let model = detail(repo); await model.refresh(); repo.voidError = .transport("offline")
        let first = await model.void(reason: "  Duplicado  "); XCTAssertNil(first); XCTAssertTrue(model.hasLoaded)
        repo.voidError = nil; repo.voidHandler = { SPAccessFixture.paymentEnvelope(SPAccessFixture.payment(status: .voided, version: 2), replayed: true) }
        let second = await model.void(reason: "  Duplicado  "); let result = try XCTUnwrap(second)
        XCTAssertEqual(result.status, .voided); XCTAssertEqual(result.version, 2); XCTAssertEqual(result.amount.amount, "62.00")
        XCTAssertEqual(repo.voidRequests.map(\.expectedVersion), [1, 1]); XCTAssertEqual(repo.voidRequests.map(\.reason), ["Duplicado", "Duplicado"])
        XCTAssertEqual(Set(repo.voidKeys.map(\.rawValue)).count, 1); XCTAssertFalse(model.canVoid)
        XCTAssertEqual(model.infoMessage, "El pago se recuperó de un intento de anulación anterior. Revisa el estado entregado por el servidor.")
    }
    func testActionAcknowledgementDoesNotCreateReadAuthorization() async {
        let repo = SPAccessRepository(); let model = detail(repo)
        repo.voidHandler = { SPAccessFixture.paymentEnvelope(SPAccessFixture.payment(status: .voiding, version: 2)) }
        let result = await model.void(reason: "Duplicado"); XCTAssertEqual(result?.status, .voiding)
        XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.authorizedSupplierPayment); XCTAssertNil(model.authorizationID)
        XCTAssertFalse(model.canVoid); XCTAssertNil(model.visibleReference)
    }
    func testNoModulePermissionOrMatchingOrganizationMakesNoRequests() async {
        for option in 0..<3 {
            let repo = SPAccessRepository(); let scope = BusinessSupplierPaymentAccessScope(organizationId: option == 2 ? "foreign" : "org")
            let modules: Set<ModuleCode> = option == 0 ? [] : [.modulePurchases]
            let allowed: Set<String> = option == 1 ? [] : permissions
            let parent = BusinessSupplierPaymentsViewModel(organizationId: "org", activeModules: modules, effectivePermissions: allowed, repository: repo, accessScope: scope)
            let model = BusinessSupplierPaymentDetailViewModel(organizationId: "org", activeModules: modules, effectivePermissions: allowed,
                supplierPayment: SPAccessFixture.payment(), repository: repo, accessScope: scope)
            await parent.refresh(); await model.refresh(); let result = await model.void(reason: "Duplicado")
            XCTAssertNil(result); XCTAssertTrue(repo.calls.isEmpty); XCTAssertFalse(model.hasLoaded); XCTAssertTrue(parent.supplierPayments.isEmpty)
        }
    }
    func testStaleCallbackCannotOverwriteNewerDetail() async {
        let repo = SPAccessRepository(); let model = detail(repo); await model.refresh(); let authorization = model.authorizationID
        model.replace(SPAccessFixture.payment(id: "foreign")); XCTAssertTrue(model.hasLoaded); XCTAssertEqual(model.authorizationID, authorization)
        model.replace(SPAccessFixture.payment()); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.authorizationID)
    }
}
private enum SPAccessFixture {
    static func document(id: String = "doc", branch: String = "branch", supplier: String = "sup", status: BusinessSupplierDocumentStatus = .confirmed, payableId: String? = "pay", currency: String = "USD") -> BusinessProcurementSupplierDocumentResponse {
        let money = BusinessProcurementMoneyResponse(amount: "112.00", currency: currency)
        return .init(id: id, branchId: branch, supplierId: supplier, documentType: "INVOICE", status: status,
            documentNumber: "DOC-1", documentNumberNormalized: "DOC-1", accessKey: "evidence-key", authorizationNumber: ["evidence", "number"].joined(separator: "-"),
            documentDate: "2026-09-11", dueDate: "2026-10-11", currency: currency, purchaseOrderIds: ["po"], purchaseReceiptIds: ["receipt"], lines: [],
            subtotal: .init(amount: "100.00", currency: currency), discountTotal: .init(amount: "0", currency: currency), taxTotal: .init(amount: "12.00", currency: currency), total: money,
            sourceTotals: .init(total: money, taxTotal: .init(amount: "12.00", currency: currency)),
            sourcePayment: .init(amount: .init(amount: "50.00", currency: currency), method: "CASH", paymentDate: "2026-09-11", reference: "source-reference"),
            payableAmount: .init(amount: "62.00", currency: currency), payableId: payableId, attachmentIds: ["attachment"], accountingStatus: "PENDING", notes: "Private notes",
            createdAt: "2026-09-11T00:00:00Z", createdBy: "user", updatedAt: "2026-09-11T00:00:00Z", updatedBy: "user",
            confirmedAt: nil, confirmedBy: nil, cancelledAt: nil, cancelledBy: nil, cancellationReason: nil, version: 7)
    }
    static func payable(id: String = "pay", source: String = "doc", branch: String = "branch", supplier: String = "sup", currency: String = "USD", sourceType: String = "SUPPLIER_DOCUMENT", balance: String = "62.00", paid: String = "50.00", status: BusinessPayableEffectiveStatus = .partiallyPaid) -> BusinessProcurementPayableResponse {
        let money = BusinessProcurementMoneyResponse(amount: balance, currency: currency)
        return .init(id: id, branchId: branch, supplierId: supplier, sourceType: sourceType, sourceId: source, currency: currency,
            originalAmount: .init(amount: "112.00", currency: currency), paidAmount: .init(amount: paid, currency: currency), balance: money, dueDate: "2026-10-11",
            settlementStatus: status.rawValue, effectiveStatus: status, allocationIds: [], createdAt: "2026-09-11T00:00:00Z", createdBy: "user",
            updatedAt: "2026-09-11T00:00:00Z", updatedBy: "user", version: 1)
    }
    static func supplierEnvelope(id: String = "sup") -> BusinessProcurementSupplierEnvelopeResponse {
        let row = BusinessProcurementSupplierResponse(id: id, legalName: "Proveedor privado", tradeName: nil, identificationType: nil, identificationNumber: nil,
            email: nil, phone: nil, address: nil, categories: [], contacts: nil, paymentTerms: .init(mode: "IMMEDIATE", netDays: nil, label: nil, notes: nil),
            defaultCurrency: "USD", status: .active, notes: nil, createdAt: "2026-09-01", createdBy: "user", updatedAt: "2026-09-11", updatedBy: "user", version: 1)
        return .init(data: row, meta: .init(requestId: nil, idempotencyReplayed: false))
    }
    static func page(_ row: BusinessProcurementSupplierPaymentResponse? = nil) -> BusinessProcurementSupplierPaymentListResponse {
        .init(supplierPayments: [row ?? payment()], nextCursor: "next", hasMore: true)
    }
    static func payableEnvelope(_ row: BusinessProcurementPayableResponse? = nil) -> BusinessProcurementPayableEnvelopeResponse {
        .init(data: row ?? payable(), meta: .init(requestId: nil, idempotencyReplayed: false))
    }
    static func documentEnvelope(_ row: BusinessProcurementSupplierDocumentResponse? = nil) -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        .init(data: row ?? document(), payable: nil, meta: .init(requestId: nil, idempotencyReplayed: false))
    }
    static func payment(id: String = "payment", branch: String = "branch", supplier: String = "sup", currency: String = "USD",
                        payableId: String = "pay", amount: String = "62.00", status: BusinessSupplierPaymentStatus = .recorded, version: Int64 = 1) -> BusinessProcurementSupplierPaymentResponse {
        let money = BusinessProcurementMoneyResponse(amount: amount, currency: currency)
        let allocation = BusinessProcurementSupplierPaymentAllocationResponse(id: "allocation", payableId: payableId, amount: money,
            payableBalanceBefore: .init(amount: "62.00", currency: currency), payableBalanceAfter: .init(amount: "0.00", currency: currency),
            status: "APPLIED", createdAt: "2026-09-11", createdBy: "user", reversedAt: nil, reversedBy: nil, reversalReason: nil)
        return .init(id: id, branchId: branch, supplierId: supplier, paymentNumber: "PAY-1", paymentDate: "2026-09-11", currency: currency,
            amount: money, method: "BANK_TRANSFER", reference: "BANK-REF", status: status, allocations: [allocation], attachmentIds: [], cashMovementId: nil,
            notes: "Private payment note", createdAt: "2026-09-11", createdBy: "user", updatedAt: "2026-09-11", updatedBy: "user",
            recordedAt: "2026-09-11", recordedBy: "user", voidedAt: nil, voidedBy: nil, voidReason: nil, version: version)
    }
    static func paymentEnvelope(_ row: BusinessProcurementSupplierPaymentResponse? = nil, replayed: Bool = false) -> BusinessProcurementSupplierPaymentEnvelopeResponse {
        .init(data: row ?? payment(), meta: .init(requestId: nil, idempotencyReplayed: replayed))
    }
}
@MainActor
private final class SPAccessHeld<Value> {
    let entered = XCTestExpectation(description: "Supplier payment request suspended")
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
private final class SPAccessRepository: BusinessProcurementRepository {
    var row: BusinessProcurementSupplierPaymentResponse
    init() { row = SPAccessFixture.payment() }
    var calls: [String] = []
    var filters: [BusinessProcurementSupplierPaymentFilters] = []
    var voidKeys: [IdempotencyKey] = []
    var voidRequests: [BusinessProcurementSupplierPaymentVoidRequest] = []
    var listError: APIError?
    var listHandler: (() async throws -> BusinessProcurementSupplierPaymentListResponse)?
    var getError: APIError?
    var getHandler: (() async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse)?
    var supplierError: APIError?
    var supplierHandler: (() async throws -> BusinessProcurementSupplierEnvelopeResponse)?
    var documentError: APIError?
    var documentHandler: (() async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse)?
    var payableError: APIError?
    var payableHandler: (() async throws -> BusinessProcurementPayableEnvelopeResponse)?
    var voidError: APIError?
    var voidHandler: (() async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse)?

    func listSuppliers(
        organizationId: String,
        filters: BusinessProcurementSupplierFilters
    ) async throws -> BusinessProcurementSupplierListResponse {
        throw APIError.emptyResponse
    }

    func getSupplier(
        organizationId: String,
        supplierId: String
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        calls.append("getSupplier")
        if let error = supplierError { throw error }
        if let handler = supplierHandler { return try await handler() }
        return SPAccessFixture.supplierEnvelope()
    }

    func createSupplier(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierWriteRequest
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func updateSupplier(
        organizationId: String,
        supplierId: String,
        request: BusinessProcurementSupplierWriteRequest
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func changeSupplierStatus(
        organizationId: String,
        supplierId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierStatusRequest
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func listPurchaseOrders(
        organizationId: String,
        filters: BusinessProcurementPurchaseOrderFilters
    ) async throws -> BusinessProcurementPurchaseOrderListResponse {
        throw APIError.emptyResponse
    }

    func getPurchaseOrder(
        organizationId: String,
        orderId: String
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func createPurchaseOrder(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseOrderWriteRequest
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func updatePurchaseOrder(
        organizationId: String,
        orderId: String,
        request: BusinessProcurementPurchaseOrderWriteRequest
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func performPurchaseOrderAction(
        organizationId: String,
        orderId: String,
        action: BusinessPurchaseOrderAction,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseOrderActionRequest
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func listPurchaseReceipts(
        organizationId: String,
        filters: BusinessProcurementPurchaseReceiptFilters
    ) async throws -> BusinessProcurementPurchaseReceiptListResponse {
        throw APIError.emptyResponse
    }

    func getPurchaseReceipt(
        organizationId: String,
        receiptId: String
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func createPurchaseReceipt(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseReceiptWriteRequest
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func updatePurchaseReceipt(
        organizationId: String,
        receiptId: String,
        request: BusinessProcurementPurchaseReceiptWriteRequest
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func performPurchaseReceiptAction(
        organizationId: String,
        receiptId: String,
        action: BusinessPurchaseReceiptAction,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseReceiptActionRequest
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func listSupplierDocuments(
        organizationId: String,
        filters: BusinessProcurementSupplierDocumentFilters
    ) async throws -> BusinessProcurementSupplierDocumentListResponse {
        throw APIError.emptyResponse
    }

    func getSupplierDocument(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        calls.append("getSupplierDocument")
        if let error = documentError { throw error }
        if let handler = documentHandler { return try await handler() }
        return SPAccessFixture.documentEnvelope()
    }

    func createSupplierDocument(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierDocumentWriteRequest
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func updateSupplierDocument(
        organizationId: String,
        documentId: String,
        request: BusinessProcurementSupplierDocumentWriteRequest
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func performSupplierDocumentAction(
        organizationId: String,
        documentId: String,
        action: BusinessSupplierDocumentAction,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierDocumentActionRequest
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func listPayables(
        organizationId: String,
        filters: BusinessProcurementPayableFilters
    ) async throws -> BusinessProcurementPayableListResponse {
        throw APIError.emptyResponse
    }

    func getPayable(
        organizationId: String,
        payableId: String,
        asOf: String?
    ) async throws -> BusinessProcurementPayableEnvelopeResponse {
        calls.append("getPayable")
        if let error = payableError { throw error }
        if let handler = payableHandler { return try await handler() }
        return SPAccessFixture.payableEnvelope()
    }

    func getPayableAging(
        organizationId: String,
        filters: BusinessProcurementPayableAgingFilters
    ) async throws -> BusinessProcurementPayableAgingResponse {
        throw APIError.emptyResponse
    }

    func listSupplierPayments(
        organizationId: String,
        filters: BusinessProcurementSupplierPaymentFilters
    ) async throws -> BusinessProcurementSupplierPaymentListResponse {
        calls.append("listSupplierPayments")
        self.filters.append(filters)
        if let error = listError { throw error }
        if let handler = listHandler { return try await handler() }
        return SPAccessFixture.page(row)
    }

    func getSupplierPayment(
        organizationId: String,
        paymentId: String
    ) async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse {
        calls.append("getSupplierPayment")
        if let error = getError { throw error }
        if let handler = getHandler { return try await handler() }
        return SPAccessFixture.paymentEnvelope(row)
    }

    func recordSupplierPayment(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierPaymentCreateRequest
    ) async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func voidSupplierPayment(
        organizationId: String,
        paymentId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierPaymentVoidRequest
    ) async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse {
        calls.append("voidSupplierPayment")
        voidKeys.append(idempotencyKey); voidRequests.append(request)
        if let error = voidError { throw error }
        if let handler = voidHandler { return try await handler() }
        return SPAccessFixture.paymentEnvelope(SPAccessFixture.payment(status: .voided, version: 2))
    }

    func getSupplierStatement(
        organizationId: String,
        supplierId: String,
        filters: BusinessProcurementSupplierStatementFilters
    ) async throws -> BusinessProcurementSupplierStatementResponse {
        throw APIError.emptyResponse
    }

    func downloadSupplierStatementCSV(
        organizationId: String,
        supplierId: String,
        filters: BusinessProcurementSupplierStatementFilters
    ) async throws -> BusinessProcurementDownloadedFile {
        throw APIError.emptyResponse
    }

    func uploadAttachment(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        upload: BusinessProcurementAttachmentUpload
    ) async throws -> BusinessProcurementAttachmentEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func downloadAttachment(
        organizationId: String,
        attachmentId: String
    ) async throws -> BusinessProcurementDownloadedFile {
        throw APIError.emptyResponse
    }

    func deleteAttachment(
        organizationId: String,
        attachmentId: String,
        expectedSourceVersion: Int64
    ) async throws {
        throw APIError.emptyResponse
    }
}
