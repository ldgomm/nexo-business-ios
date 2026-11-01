import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessPayablesAccessDenialTests: XCTestCase {
    private let denied = APIError.server(statusCode: 403, code: "scope_denied", message: "Denied", requestId: nil)
    private var denials: [APIError] { [denied, .missingAccessToken, .server(statusCode: 401, code: nil, message: "Expired", requestId: nil)] }
    private var permissions: Set<String> { [BusinessProcurementPermission.payablesView, BusinessProcurementPermission.suppliersView,
        BusinessProcurementPermission.supplierDocumentsView, BusinessProcurementPermission.supplierPaymentsCreate] }
    private func list(_ repo: PAccessRepository, scope: BusinessPayableAccessScope? = nil) -> BusinessPayablesViewModel {
        .init(organizationId: "org", branchId: "branch", supplierId: "sup", activeModules: [.modulePurchases],
              effectivePermissions: permissions, repository: repo, accessScope: scope)
    }
    private func detail(_ repo: PAccessRepository, scope: BusinessPayableAccessScope? = nil) -> BusinessPayableDetailViewModel {
        .init(organizationId: "org", asOf: "2026-09-11", activeModules: [.modulePurchases], effectivePermissions: permissions,
              payable: PAccessFixture.payable(), supplierName: "Cached supplier", sourceDocumentNumber: "Cached document", repository: repo, accessScope: scope)
    }
    private func form(_ repo: PAccessRepository, scope: BusinessPayableAccessScope? = nil, origin: (() -> Bool)? = nil) -> BusinessSupplierPaymentFormViewModel {
        let model = BusinessSupplierPaymentFormViewModel(organizationId: "org", activeModules: [.modulePurchases], effectivePermissions: permissions,
            payable: PAccessFixture.payable(), supplierName: "Supplier", repository: repo, paymentDate: "2026-09-11", accessScope: scope, originAuthorization: origin)
        model.reference = "BANK-REF"; model.notes = "Private payment note"
        return model
    }

    func testListDenialsConcealRowsAmountsReferencesCursorAndCutoff() async {
        for error in denials {
            let repo = PAccessRepository(); let model = list(repo); await model.refresh()
            XCTAssertEqual(model.payables.count, 1); repo.listError = error; await model.refresh()
            XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.payables.isEmpty)
            XCTAssertNil(model.snapshotAsOf); XCTAssertNil(model.nextCursor); XCTAssertFalse(model.hasMore)
            XCTAssertNil(model.infoMessage); XCTAssertNil(model.referenceWarning)
        }
    }
    func testPaginationDenialClearsPreviousPages() async throws {
        let repo = PAccessRepository(); let model = list(repo); await model.refresh()
        let row = try XCTUnwrap(model.payables.first); repo.listError = denied; await model.loadNextPageIfNeeded(currentPayable: row)
        XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.payables.isEmpty); XCTAssertNil(model.nextCursor)
    }
    func testRecoveryRequiresFreshAuthorizedListRead() async {
        let repo = PAccessRepository(); let model = list(repo); repo.listError = denied; await model.refresh()
        repo.listError = .transport("offline"); await model.refresh(); XCTAssertTrue(model.isAccessDenied)
        repo.listError = nil; await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied)
    }
    func testCallbacksCannotSeedOrRecoverFilteredSnapshots() async {
        let repo = PAccessRepository(); let model = list(repo); model.replace(PAccessFixture.payable()); XCTAssertFalse(model.hasLoaded)
        await model.refresh(); model.replace(PAccessFixture.payable()); XCTAssertTrue(model.payables.isEmpty)
        repo.listError = denied; await model.refresh(); model.replace(PAccessFixture.payable()); XCTAssertTrue(model.isAccessDenied)
    }
    func testEveryFilterChangeConcealsPreviousSnapshot() async {
        let repo = PAccessRepository(); let model = list(repo)
        let edits: [() -> Void] = [{ model.dueFrom = "2026-10-01" }, { model.dueTo = "2026-10-31" },
            { model.currency = " usd " }, { model.asOf = "2026-09-11" }, { model.statusFilter = .outstanding }]
        for edit in edits {
            await model.refresh(); XCTAssertTrue(model.hasLoaded); edit()
            XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.payables.isEmpty); XCTAssertNil(model.snapshotAsOf)
        }
    }
    func testFilterChangeDiscardsLatePageBeforeReferenceReads() async {
        let repo = PAccessRepository(); let model = list(repo); let held = PAccessHeld<BusinessProcurementPayableListResponse>()
        repo.listHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); model.currency = "EUR"; held.resolve(PAccessFixture.page()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.isLoading); XCTAssertEqual(repo.calls, ["listPayables"])
    }
    func testSupersededListDenialCannotInvalidateNewSnapshot() async {
        let repo = PAccessRepository(); let model = list(repo); let held = PAccessHeld<BusinessProcurementPayableListResponse>()
        repo.listHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); repo.listHandler = nil; await model.refresh()
        held.fail(denied); await task.value; XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied)
    }
    func testCancelledListCannotPublishOrFetchReferences() async {
        let repo = PAccessRepository(); let model = list(repo); let held = PAccessHeld<BusinessProcurementPayableListResponse>()
        repo.listHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(PAccessFixture.page()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.isLoading); XCTAssertEqual(repo.calls, ["listPayables"])
    }
    func testListRejectsForeignBranchSupplierCurrencyAndEmptyIdentity() async {
        for row in [PAccessFixture.payable(branch: "foreign"), PAccessFixture.payable(supplier: "foreign"),
                    PAccessFixture.payable(currency: "EUR"), PAccessFixture.payable(id: "")] {
            let repo = PAccessRepository(); let model = list(repo); model.currency = "USD"; repo.row = row; await model.refresh()
            XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.payables.isEmpty); XCTAssertNotNil(model.errorMessage)
            XCTAssertEqual(repo.calls, ["listPayables"])
        }
    }
    func testListRejectsMismatchedAndMalformedCutoff() async {
        for cutoff in ["2026-09-12", "2026-02-30", ""] {
            let repo = PAccessRepository(); let model = list(repo); model.asOf = "2026-09-11"
            repo.listHandler = { PAccessFixture.page(asOf: cutoff) }; await model.refresh()
            XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.snapshotAsOf); XCTAssertEqual(repo.calls, ["listPayables"])
        }
    }
    func testSupplierAndDocumentReferenceDenialsInvalidateList() async {
        for error in denials {
            for supplier in [true, false] {
                let repo = PAccessRepository(); let model = list(repo)
                if supplier { repo.supplierError = error } else { repo.documentError = error }
                await model.refresh(); XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.payables.isEmpty)
            }
        }
    }
    func testReferenceIdentityMismatchDoesNotDiscloseForeignNames() async {
        let repo = PAccessRepository(); let model = list(repo)
        repo.supplierHandler = { PAccessFixture.supplierEnvelope(id: "foreign") }
        repo.documentHandler = { PAccessFixture.documentEnvelope(PAccessFixture.document(branch: "foreign")) }
        await model.refresh(); XCTAssertTrue(model.hasLoaded)
        XCTAssertNil(model.payables.first?.supplierName); XCTAssertNil(model.payables.first?.sourceDocumentNumber); XCTAssertNotNil(model.referenceWarning)
    }
    func testOptionalReferenceTransportFailureKeepsOnlyAuthorizedPayable() async {
        let repo = PAccessRepository(); let model = list(repo); repo.supplierError = .transport("offline"); repo.documentError = .transport("offline")
        await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertEqual(model.payables.first?.payable.balance.amount, "62.00")
        XCTAssertNil(model.payables.first?.supplierName); XCTAssertNil(model.payables.first?.sourceDocumentNumber)
    }
    func testPayableOnlyPermissionSkipsProtectedReferences() async {
        let repo = PAccessRepository(); let model = BusinessPayablesViewModel(organizationId: "org", activeModules: [.modulePurchases],
            effectivePermissions: [BusinessProcurementPermission.payablesView], repository: repo)
        await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertEqual(repo.calls, ["listPayables"])
    }
    func testPaginationDeduplicatesAndReusesCurrentAuthorizedReferenceCache() async throws {
        let repo = PAccessRepository(); let model = list(repo); await model.refresh()
        let row = try XCTUnwrap(model.payables.first); await model.loadNextPageIfNeeded(currentPayable: row)
        XCTAssertEqual(model.payables.count, 1); XCTAssertEqual(repo.calls.filter { $0 == "getSupplier" }.count, 1)
        XCTAssertEqual(repo.calls.filter { $0 == "getSupplierDocument" }.count, 1)
        XCTAssertEqual(repo.filters.last?.cursor, "next")
    }
    func testPaginationPinsServerCutoffAndRejectsMixedDates() async throws {
        let repo = PAccessRepository(); let model = list(repo); await model.refresh()
        let row = try XCTUnwrap(model.payables.first); repo.listHandler = { PAccessFixture.page(asOf: "2026-09-12") }
        await model.loadNextPageIfNeeded(currentPayable: row)
        XCTAssertEqual(repo.filters.last?.asOf, "2026-09-11"); XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.payables.isEmpty)
    }
    func testRevocationDuringReferenceReadDiscardsAllPendingData() async {
        let repo = PAccessRepository(); let scope = BusinessPayableAccessScope(organizationId: "org"); let model = list(repo, scope: scope)
        let held = PAccessHeld<BusinessProcurementSupplierDocumentEnvelopeResponse>(); repo.documentHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        scope.deny(); held.resolve(PAccessFixture.documentEnvelope()); await task.value
        XCTAssertTrue(model.payables.isEmpty); XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.isLoading)
    }
    func testDetailSeedCannotAuthorizeAmountsNamesOrPaymentForm() {
        let model = detail(PAccessRepository()); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.authorizedPayable)
        XCTAssertTrue(model.payable.id.isEmpty); XCTAssertTrue(model.payable.balance.amount.isEmpty); XCTAssertNil(model.supplierName)
        XCTAssertNil(model.sourceDocument); XCTAssertFalse(model.canRecordPayment); XCTAssertNil(model.authorizationID)
        XCTAssertFalse(model.businessSourceDescription.contains("Cached"))
    }
    func testDetailDenialPropagatesToListAndPaymentDraft() async {
        for error in denials {
            let repo = PAccessRepository(); let scope = BusinessPayableAccessScope(organizationId: "org")
            let parent = list(repo, scope: scope); let model = detail(repo, scope: scope); let draft = form(repo, scope: scope)
            await parent.refresh(); await model.refresh(); repo.getError = error; await model.refresh()
            XCTAssertTrue(model.isAccessDenied); XCTAssertNil(model.authorizedPayable); XCTAssertNil(model.sourceDocument)
            XCTAssertTrue(parent.payables.isEmpty); XCTAssertFalse(draft.canRecord); XCTAssertTrue(draft.amount.isEmpty)
            XCTAssertNil(model.authorizationID)
        }
    }
    func testListRecoveryCannotReviveDetailOrInvalidatedDraft() async {
        let repo = PAccessRepository(); let scope = BusinessPayableAccessScope(organizationId: "org")
        let parent = list(repo, scope: scope); let model = detail(repo, scope: scope); let draft = form(repo, scope: scope)
        await model.refresh(); repo.getError = denied; await model.refresh(); await parent.refresh()
        XCTAssertTrue(parent.hasLoaded); XCTAssertFalse(model.hasLoaded); XCTAssertFalse(draft.canRecord); XCTAssertTrue(draft.reference.isEmpty)
        repo.getError = nil; await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertFalse(draft.canRecord)
    }
    func testDetailRejectsForeignPayableBranchSupplierSourceAndCurrency() async {
        for row in [PAccessFixture.payable(id: "foreign"), PAccessFixture.payable(branch: "foreign"),
                    PAccessFixture.payable(supplier: "foreign"), PAccessFixture.payable(source: "foreign"),
                    PAccessFixture.payable(sourceType: "ADJUSTMENT"), PAccessFixture.payable(currency: "EUR")] {
            let repo = PAccessRepository(); let model = detail(repo); repo.row = row; await model.refresh()
            XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.authorizedPayable); XCTAssertFalse(model.canRecordPayment)
            XCTAssertEqual(repo.calls, ["getPayable"])
        }
    }
    func testDetailReferenceDenialsBlockAmountsAndActions() async {
        for error in denials {
            for supplier in [true, false] {
                let repo = PAccessRepository(); let model = detail(repo)
                if supplier { repo.supplierError = error } else { repo.documentError = error }
                await model.refresh(); XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.canRecordPayment)
            }
        }
    }
    func testDetailRefreshDoesNotReuseOldReferenceNamesAfterFailure() async {
        let repo = PAccessRepository(); let model = detail(repo); await model.refresh()
        XCTAssertNotNil(model.sourceDocument); XCTAssertNotNil(model.supplierName)
        repo.supplierError = .transport("offline"); repo.documentError = .transport("offline"); await model.refresh()
        XCTAssertTrue(model.hasLoaded); XCTAssertNil(model.supplierName); XCTAssertNil(model.sourceDocument)
        XCTAssertFalse(model.businessSourceDescription.contains("Cached"))
    }
    func testDetailSourceRequiresMatchingDocumentAndPayableContext() async {
        for document in [PAccessFixture.document(id: "foreign"), PAccessFixture.document(branch: "foreign"),
                         PAccessFixture.document(supplier: "foreign"), PAccessFixture.document(payableId: "foreign"), PAccessFixture.document(currency: "EUR")] {
            let repo = PAccessRepository(); let model = detail(repo); repo.documentHandler = { PAccessFixture.documentEnvelope(document) }
            await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertNil(model.sourceDocument); XCTAssertNotNil(model.referenceWarning)
        }
    }
    func testAuthorizedDetailPreservesServerAmountsDatesVersionAndCutoff() async {
        let repo = PAccessRepository(); let model = detail(repo); await model.refresh()
        XCTAssertEqual(model.payable, PAccessFixture.payable()); XCTAssertTrue(model.canRecordPayment)
        XCTAssertEqual(model.sourceDocument?.documentNumber, "DOC-1"); XCTAssertEqual(model.supplierName, "Proveedor privado")
        XCTAssertEqual(repo.readCutoffs, ["2026-09-11"]); XCTAssertNotNil(model.authorizationID)
    }
    func testLateDetailDenialCannotInvalidateSupersedingRead() async {
        let repo = PAccessRepository(); let model = detail(repo); let held = PAccessHeld<BusinessProcurementPayableEnvelopeResponse>()
        repo.getHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); repo.getHandler = nil; await model.refresh()
        let id = model.authorizationID; held.fail(denied); await task.value
        XCTAssertTrue(model.hasLoaded); XCTAssertEqual(model.authorizationID, id); XCTAssertFalse(model.isAccessDenied)
    }
    func testCancelledDetailReadCannotPublish() async {
        let repo = PAccessRepository(); let model = detail(repo); let held = PAccessHeld<BusinessProcurementPayableEnvelopeResponse>()
        repo.getHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(PAccessFixture.envelope()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.authorizationID); XCTAssertFalse(model.isLoading)
    }
    func testPaymentCallbackCannotReplaceHistoricalDetailWithoutItsOwnRead() async {
        let repo = PAccessRepository(); let model = detail(repo); model.replace(PAccessFixture.payable()); XCTAssertFalse(model.hasLoaded)
        await model.refresh(); model.replace(PAccessFixture.payable(balance: "0.00", paid: "112.00", status: .paid))
        XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.authorizedPayable)
        await model.refresh(); XCTAssertEqual(repo.readCutoffs, ["2026-09-11", "2026-09-11"])
        XCTAssertEqual(model.payable.balance.amount, "62.00")
    }
    func testFormMissingReadOrWritePermissionPreventsNetworkAndConcealsInputs() async {
        for permission in [[BusinessProcurementPermission.payablesView], [BusinessProcurementPermission.supplierPaymentsCreate]] {
            let repo = PAccessRepository(); let model = BusinessSupplierPaymentFormViewModel(organizationId: "org", activeModules: [.modulePurchases],
                effectivePermissions: Set(permission), payable: PAccessFixture.payable(), supplierName: "Private", repository: repo, paymentDate: "2026-09-11")
            model.reference = "REF"; let result = await model.recordPayment()
            XCTAssertNil(result); XCTAssertTrue(repo.calls.isEmpty); XCTAssertFalse(model.canDisplayForm); XCTAssertTrue(model.amount.isEmpty)
        }
    }
    func testPaymentWriteDenialsConcealDraftAndPropagateToParent() async {
        for error in denials {
            let repo = PAccessRepository(); let scope = BusinessPayableAccessScope(organizationId: "org")
            let parent = list(repo, scope: scope); let model = form(repo, scope: scope); await parent.refresh()
            repo.paymentError = error; let result = await model.recordPayment()
            XCTAssertNil(result); XCTAssertTrue(parent.payables.isEmpty); XCTAssertTrue(scope.isDenied)
            XCTAssertFalse(model.canRecord); XCTAssertTrue(model.reference.isEmpty); XCTAssertTrue(model.notes.isEmpty)
            XCTAssertTrue(model.payable.balance.amount.isEmpty); XCTAssertNil(model.recordedPayment)
        }
    }
    func testDenialReadingBalanceAfterSuccessfulWriteConcealsAcknowledgement() async {
        for error in denials {
            let repo = PAccessRepository(); let scope = BusinessPayableAccessScope(organizationId: "org"); let model = form(repo, scope: scope)
            repo.getError = error; let result = await model.recordPayment()
            XCTAssertNil(result); XCTAssertNil(model.recordedPayment); XCTAssertNil(model.updatedPayable); XCTAssertNil(model.infoMessage)
            XCTAssertTrue(scope.isDenied); XCTAssertFalse(model.canRecord); XCTAssertEqual(repo.calls, ["recordSupplierPayment", "getPayable"])
            repo.getError = nil; let retry = await model.recordPayment(); XCTAssertNil(retry); XCTAssertEqual(repo.paymentKeys.count, 1)
        }
    }
    func testPaymentIsNotPublishedWhileBalanceReadIsPending() async {
        let repo = PAccessRepository(); let model = form(repo); let held = PAccessHeld<BusinessProcurementPayableEnvelopeResponse>()
        repo.getHandler = { try await held.value() }; let task = Task { await model.recordPayment() }
        await fulfillment(of: [held.entered], timeout: 2); XCTAssertNil(model.recordedPayment); XCTAssertNil(model.updatedPayable)
        held.resolve(PAccessFixture.envelope()); let result = await task.value; XCTAssertNotNil(result); XCTAssertNotNil(model.recordedPayment)
    }
    func testLatePaymentWriteCannotPublishOrStartBalanceReadAfterRevocation() async {
        let repo = PAccessRepository(); let scope = BusinessPayableAccessScope(organizationId: "org"); let model = form(repo, scope: scope)
        let held = PAccessHeld<BusinessProcurementSupplierPaymentEnvelopeResponse>(); repo.paymentHandler = { try await held.value() }
        let task = Task { await model.recordPayment() }; await fulfillment(of: [held.entered], timeout: 2)
        scope.deny(); held.resolve(PAccessFixture.paymentEnvelope()); let result = await task.value
        XCTAssertNil(result); XCTAssertNil(model.recordedPayment); XCTAssertEqual(repo.calls, ["recordSupplierPayment"])
    }
    func testLateBalanceCannotReviveDraftAfterDenialAndAuthorizedRecovery() async {
        let repo = PAccessRepository(); let scope = BusinessPayableAccessScope(organizationId: "org"); let model = form(repo, scope: scope)
        let held = PAccessHeld<BusinessProcurementPayableEnvelopeResponse>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.recordPayment() }; await fulfillment(of: [held.entered], timeout: 2)
        scope.deny(); let parent = list(repo, scope: scope); await parent.refresh(); XCTAssertTrue(parent.hasLoaded)
        held.resolve(PAccessFixture.envelope()); let result = await task.value
        XCTAssertNil(result); XCTAssertNil(model.updatedPayable); XCTAssertTrue(model.amount.isEmpty); XCTAssertFalse(model.canRecord)
    }
    func testClosedFormCannotPublishLatePaymentOrRetry() async {
        let repo = PAccessRepository(); let model = form(repo); let held = PAccessHeld<BusinessProcurementSupplierPaymentEnvelopeResponse>()
        repo.paymentHandler = { try await held.value() }; let task = Task { await model.recordPayment() }
        await fulfillment(of: [held.entered], timeout: 2); model.concealDraft(); held.resolve(PAccessFixture.paymentEnvelope()); let result = await task.value
        XCTAssertNil(result); XCTAssertFalse(model.canRecord); XCTAssertTrue(model.paymentDate.isEmpty); XCTAssertEqual(repo.calls, ["recordSupplierPayment"])
    }
    func testCancelledPaymentRetiresAmbiguousDraftWithoutPublishing() async {
        let repo = PAccessRepository(); let model = form(repo); let held = PAccessHeld<BusinessProcurementSupplierPaymentEnvelopeResponse>()
        repo.paymentHandler = { try await held.value() }; let task = Task { await model.recordPayment() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(PAccessFixture.paymentEnvelope()); let result = await task.value
        XCTAssertNil(result); XCTAssertFalse(model.canRecord); XCTAssertNil(model.recordedPayment); XCTAssertEqual(repo.calls, ["recordSupplierPayment"])
    }
    func testPaymentFreezesOriginalRequestDuringNetworkCall() async throws {
        let repo = PAccessRepository(); let model = form(repo); let held = PAccessHeld<BusinessProcurementSupplierPaymentEnvelopeResponse>()
        repo.paymentHandler = { try await held.value() }; let task = Task { await model.recordPayment() }
        await fulfillment(of: [held.entered], timeout: 2); model.amount = "1"; model.method = .cash; model.reference = "changed"
        model.paymentDate = "2026-10-01"; model.notes = "changed"
        let request = try XCTUnwrap(repo.paymentRequests.first)
        XCTAssertEqual(request.amount, "62.00"); XCTAssertEqual(model.amount, "62.00"); XCTAssertEqual(model.method, .bankTransfer)
        XCTAssertEqual(model.reference, "BANK-REF"); XCTAssertEqual(model.paymentDate, "2026-09-11"); XCTAssertEqual(model.notes, "Private payment note")
        held.resolve(PAccessFixture.paymentEnvelope()); let result = await task.value; XCTAssertNotNil(result)
    }
    func testTransportRetryKeepsOriginalIdempotencyKeyAndAllocationRequest() async {
        let repo = PAccessRepository(); let model = form(repo); repo.paymentError = .transport("offline")
        let failed = await model.recordPayment(); XCTAssertNil(failed); repo.paymentError = nil; let result = await model.recordPayment()
        XCTAssertNotNil(result); XCTAssertEqual(repo.paymentKeys.count, 2); XCTAssertEqual(repo.paymentKeys.first, repo.paymentKeys.last)
        XCTAssertEqual(repo.paymentRequests.first, repo.paymentRequests.last)
    }
    func testPaymentRejectsForeignSupplierBranchCurrencyAndAllocationAcknowledgement() async {
        for payment in [PAccessFixture.payment(branch: "foreign"), PAccessFixture.payment(supplier: "foreign"),
                        PAccessFixture.payment(currency: "EUR"), PAccessFixture.payment(payableId: "foreign"), PAccessFixture.payment(amount: "1"), PAccessFixture.payment(id: "")] {
            let repo = PAccessRepository(); let model = form(repo); repo.paymentHandler = { PAccessFixture.paymentEnvelope(payment) }
            let result = await model.recordPayment(); XCTAssertNil(result); XCTAssertNil(model.recordedPayment)
            XCTAssertFalse(model.canRecord); XCTAssertEqual(repo.calls, ["recordSupplierPayment"])
        }
    }
    func testPaymentRejectsForeignRefreshedBalance() async {
        for row in [PAccessFixture.payable(id: "foreign"), PAccessFixture.payable(branch: "foreign"), PAccessFixture.payable(supplier: "foreign"),
                    PAccessFixture.payable(source: "foreign"), PAccessFixture.payable(currency: "EUR")] {
            let repo = PAccessRepository(); let model = form(repo); repo.row = row
            let result = await model.recordPayment(); XCTAssertNil(result); XCTAssertNil(model.updatedPayable); XCTAssertNil(model.recordedPayment)
            XCTAssertFalse(model.canRecord)
        }
    }
    func testPartialPaymentPreservesBackendAmountsAndReadsCurrentBalance() async throws {
        let repo = PAccessRepository(); let model = form(repo); model.amount = " 20,00 "
        repo.paymentHandler = { PAccessFixture.paymentEnvelope(PAccessFixture.payment(amount: "20.00"), replayed: true) }
        repo.row = PAccessFixture.payable(balance: "42.00", paid: "70.00", status: .partiallyPaid)
        let value = await model.recordPayment(); let result = try XCTUnwrap(value)
        XCTAssertEqual(result.payment.amount.amount, "20.00"); XCTAssertEqual(result.updatedPayable, repo.row)
        XCTAssertEqual(repo.paymentRequests.first?.allocations, [.init(payableId: "pay", amount: "20.00")])
        XCTAssertEqual(repo.paymentRequests.first?.currency, "USD"); XCTAssertEqual(repo.readCutoffs.count, 1); XCTAssertNil(repo.readCutoffs.first ?? nil)
        XCTAssertTrue(model.infoMessage?.contains("recuperado") == true)
    }
    func testBalanceTransportFailureDoesNotReissueAcknowledgedPayment() async {
        let repo = PAccessRepository(); let model = form(repo); repo.getError = .transport("offline")
        let result = await model.recordPayment(); XCTAssertNotNil(result); XCTAssertNil(result?.updatedPayable)
        XCTAssertNotNil(model.recordedPayment); XCTAssertFalse(model.canRecord); XCTAssertTrue(model.infoMessage?.contains("saldo debe actualizarse") == true)
        repo.getError = nil; let retry = await model.recordPayment(); XCTAssertNil(retry); XCTAssertEqual(repo.paymentKeys.count, 1)
    }
    func testParentReadReplacementInvalidatesPaymentFormEvenWithoutScopeDenial() async throws {
        let repo = PAccessRepository(); let parent = detail(repo); await parent.refresh(); let authorization = try XCTUnwrap(parent.authorizationID)
        let model = form(repo, scope: parent.accessScope, origin: { parent.authorizationID == authorization && parent.canRecordPayment })
        XCTAssertTrue(model.canRecord); await parent.refresh(); XCTAssertFalse(model.canRecord); XCTAssertTrue(model.amount.isEmpty)
        let result = await model.recordPayment(); XCTAssertNil(result); XCTAssertTrue(repo.paymentKeys.isEmpty)
    }
    func testWrongOrganizationScopePreventsAllNetworkCalls() async {
        let repo = PAccessRepository(); let scope = BusinessPayableAccessScope(organizationId: "foreign")
        let rows = list(repo, scope: scope); let item = detail(repo, scope: scope); let draft = form(repo, scope: scope)
        await rows.refresh(); await item.refresh(); let result = await draft.recordPayment()
        XCTAssertNil(result); XCTAssertTrue(repo.calls.isEmpty); XCTAssertTrue(rows.payables.isEmpty); XCTAssertNil(item.authorizedPayable)
    }
}


private enum PAccessFixture {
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
    static func page(_ row: BusinessProcurementPayableResponse? = nil, asOf: String = "2026-09-11") -> BusinessProcurementPayableListResponse {
        .init(payables: [row ?? payable()], nextCursor: "next", hasMore: true, asOf: asOf)
    }
    static func envelope(_ row: BusinessProcurementPayableResponse? = nil) -> BusinessProcurementPayableEnvelopeResponse {
        .init(data: row ?? payable(), meta: .init(requestId: nil, idempotencyReplayed: false))
    }
    static func documentEnvelope(_ row: BusinessProcurementSupplierDocumentResponse? = nil) -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        .init(data: row ?? document(), payable: nil, meta: .init(requestId: nil, idempotencyReplayed: false))
    }
    static func payment(id: String = "payment", branch: String = "branch", supplier: String = "sup", currency: String = "USD",
                        payableId: String = "pay", amount: String = "62.00") -> BusinessProcurementSupplierPaymentResponse {
        let money = BusinessProcurementMoneyResponse(amount: amount, currency: currency)
        let allocation = BusinessProcurementSupplierPaymentAllocationResponse(id: "allocation", payableId: payableId, amount: money,
            payableBalanceBefore: .init(amount: "62.00", currency: currency), payableBalanceAfter: .init(amount: "0.00", currency: currency),
            status: "APPLIED", createdAt: "2026-09-11", createdBy: "user", reversedAt: nil, reversedBy: nil, reversalReason: nil)
        return .init(id: id, branchId: branch, supplierId: supplier, paymentNumber: "PAY-1", paymentDate: "2026-09-11", currency: currency,
            amount: money, method: "BANK_TRANSFER", reference: "BANK-REF", status: .recorded, allocations: [allocation], attachmentIds: [], cashMovementId: nil,
            notes: "Private payment note", createdAt: "2026-09-11", createdBy: "user", updatedAt: "2026-09-11", updatedBy: "user",
            recordedAt: "2026-09-11", recordedBy: "user", voidedAt: nil, voidedBy: nil, voidReason: nil, version: 1)
    }
    static func paymentEnvelope(_ row: BusinessProcurementSupplierPaymentResponse? = nil, replayed: Bool = false) -> BusinessProcurementSupplierPaymentEnvelopeResponse {
        .init(data: row ?? payment(), meta: .init(requestId: nil, idempotencyReplayed: replayed))
    }
}
@MainActor
private final class PAccessHeld<Value> {
    let entered = XCTestExpectation(description: "Payable request suspended")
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
private final class PAccessRepository: BusinessProcurementRepository {
    var row: BusinessProcurementPayableResponse
    init() { row = PAccessFixture.payable() }
    var calls: [String] = []
    var filters: [BusinessProcurementPayableFilters] = []
    var readCutoffs: [String?] = []
    var paymentKeys: [IdempotencyKey] = []
    var paymentRequests: [BusinessProcurementSupplierPaymentCreateRequest] = []
    var listError: APIError?
    var getError: APIError?
    var supplierError: APIError?
    var documentError: APIError?
    var paymentError: APIError?
    var listHandler: (() async throws -> BusinessProcurementPayableListResponse)?
    var getHandler: (() async throws -> BusinessProcurementPayableEnvelopeResponse)?
    var supplierHandler: (() async throws -> BusinessProcurementSupplierEnvelopeResponse)?
    var documentHandler: (() async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse)?
    var paymentHandler: (() async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse)?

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
        return PAccessFixture.supplierEnvelope()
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
        return PAccessFixture.documentEnvelope()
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
        calls.append("listPayables")
        self.filters.append(filters)
        if let error = listError { throw error }
        if let handler = listHandler { return try await handler() }
        return PAccessFixture.page(row)
    }

    func getPayable(
        organizationId: String,
        payableId: String,
        asOf: String?
    ) async throws -> BusinessProcurementPayableEnvelopeResponse {
        calls.append("getPayable")
        readCutoffs.append(asOf)
        if let error = getError { throw error }
        if let handler = getHandler { return try await handler() }
        return PAccessFixture.envelope(row)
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
        throw APIError.emptyResponse
    }

    func getSupplierPayment(
        organizationId: String,
        paymentId: String
    ) async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func recordSupplierPayment(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierPaymentCreateRequest
    ) async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse {
        calls.append("recordSupplierPayment")
        paymentKeys.append(idempotencyKey); paymentRequests.append(request)
        if let error = paymentError { throw error }
        if let handler = paymentHandler { return try await handler() }
        return PAccessFixture.paymentEnvelope()
    }

    func voidSupplierPayment(
        organizationId: String,
        paymentId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierPaymentVoidRequest
    ) async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse {
        throw APIError.emptyResponse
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
