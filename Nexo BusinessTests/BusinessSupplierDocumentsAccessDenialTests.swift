import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSupplierDocumentsAccessDenialTests: XCTestCase {
    private let denial = APIError.server(statusCode: 403, code: "scope_denied", message: "Denied", requestId: nil)
    private var denials: [APIError] { [denial, .missingAccessToken, .server(statusCode: 401, code: nil, message: "Expired", requestId: nil)] }
    private var permissions: Set<String> { [BusinessProcurementPermission.supplierDocumentsView, BusinessProcurementPermission.supplierDocumentsCreate,
        BusinessProcurementPermission.supplierDocumentsUpdate, BusinessProcurementPermission.supplierDocumentsConfirm,
        BusinessProcurementPermission.supplierDocumentsCancel, BusinessProcurementPermission.suppliersView, BusinessProcurementPermission.payablesView] }
    private func list(_ repo: SDAccessRepository, scope: BusinessSupplierDocumentAccessScope? = nil) -> BusinessSupplierDocumentsViewModel {
        .init(organizationId: "org", branchId: "branch", supplierId: "sup", activeModules: [.modulePurchases], effectivePermissions: permissions,
              repository: repo, accessScope: scope)
    }
    private func detail(_ repo: SDAccessRepository, scope: BusinessSupplierDocumentAccessScope? = nil) -> BusinessSupplierDocumentDetailViewModel {
        .init(organizationId: "org", activeModules: [.modulePurchases], effectivePermissions: permissions,
              supplierDocument: SDAccessFixture.row(), supplierName: "Cached supplier", repository: repo, accessScope: scope)
    }
    private func form(_ repo: SDAccessRepository, scope: BusinessSupplierDocumentAccessScope? = nil, editing: Bool = true) -> BusinessSupplierDocumentFormViewModel {
        let model = BusinessSupplierDocumentFormViewModel(organizationId: "org", branchId: "branch", activeModules: [.modulePurchases],
            effectivePermissions: permissions, initialSupplierId: "sup", supplierDocument: editing ? SDAccessFixture.row() : nil,
            supplierName: "Cached supplier", repository: repo, accessScope: scope)
        model.documentNumber = "DOC-1"; model.documentDate = "2026-09-11"
        model.lines = [.init(description: "Service", quantity: "2", unitCost: "50", taxProfileId: "tax")]
        return model
    }

    func testListDenialsClearDocumentsNamesAmountsCursorAndMessages() async {
        for error in denials {
            let repo = SDAccessRepository(); let model = list(repo); await model.refresh()
            XCTAssertEqual(model.supplierDocuments.count, 1); repo.listError = error; await model.refresh()
            XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.supplierDocuments.isEmpty); XCTAssertFalse(model.hasLoaded)
            XCTAssertFalse(model.hasMore); XCTAssertNil(model.nextCursor); XCTAssertNil(model.infoMessage); XCTAssertNil(model.referenceWarning)
            XCTAssertFalse(model.canCreate)
        }
    }
    func testPaginationDenialConcealsPreviousPages() async throws {
        let repo = SDAccessRepository(); let model = list(repo); await model.refresh()
        let row = try XCTUnwrap(model.supplierDocuments.first); repo.listError = denial
        await model.loadNextPageIfNeeded(currentDocument: row)
        XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.supplierDocuments.isEmpty); XCTAssertNil(model.nextCursor)
    }
    func testRecoveryNeedsFreshAuthorizedDocumentListRead() async {
        let repo = SDAccessRepository(); let model = list(repo); repo.listError = denial; await model.refresh()
        repo.listError = .transport("offline"); await model.refresh(); XCTAssertTrue(model.isAccessDenied)
        repo.listError = nil; await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied)
    }
    func testChildCallbacksCannotSeedOrRecoverLists() async {
        let repo = SDAccessRepository(); let model = list(repo); model.replace(SDAccessFixture.row())
        XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.supplierDocuments.isEmpty)
        await model.refresh(); model.replace(SDAccessFixture.row()); XCTAssertFalse(model.hasLoaded)
        repo.listError = denial; await model.refresh(); model.replace(SDAccessFixture.row())
        XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.supplierDocuments.isEmpty)
    }
    func testEveryFilterEditHidesPreviouslyLoadedDocuments() async {
        let repo = SDAccessRepository(); let model = list(repo)
        let edits: [() -> Void] = [{ model.query = "other" }, { model.documentDateFrom = "2026-09-01" },
            { model.documentDateTo = "2026-09-30" }, { model.dueDateFrom = "2026-09-01" },
            { model.dueDateTo = "2026-10-31" }, { model.statusFilter = .confirmed }, { model.documentTypeFilter = .expense }]
        for edit in edits { await model.refresh(); XCTAssertTrue(model.hasLoaded); edit(); XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.supplierDocuments.isEmpty) }
    }
    func testFilterChangeDiscardsLateListAndSkipsReferenceRequests() async {
        let repo = SDAccessRepository(); let model = list(repo); let held = SDAccessHeld<BusinessProcurementSupplierDocumentListResponse>()
        repo.listHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); model.query = "new"
        held.resolve(SDAccessFixture.page()); await task.value
        XCTAssertTrue(model.supplierDocuments.isEmpty); XCTAssertFalse(model.isLoading); XCTAssertEqual(repo.calls, ["listSupplierDocuments"])
    }
    func testSupersededListDenialDoesNotInvalidateNewRead() async {
        let repo = SDAccessRepository(); let model = list(repo); let held = SDAccessHeld<BusinessProcurementSupplierDocumentListResponse>()
        repo.listHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); repo.listHandler = nil; await model.refresh()
        held.fail(denial); await task.value; XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied)
    }
    func testCancelledListDoesNotPublishOrFetchReferences() async {
        let repo = SDAccessRepository(); let model = list(repo); let held = SDAccessHeld<BusinessProcurementSupplierDocumentListResponse>()
        repo.listHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(SDAccessFixture.page()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.isLoading); XCTAssertEqual(repo.calls, ["listSupplierDocuments"])
    }
    func testListRejectsForeignBranchSupplierAndEmptyIdentity() async {
        for row in [SDAccessFixture.row(branch: "other"), SDAccessFixture.row(supplier: "other"), SDAccessFixture.row(id: "")] {
            let repo = SDAccessRepository(); let model = list(repo); repo.row = row; await model.refresh()
            XCTAssertTrue(model.supplierDocuments.isEmpty); XCTAssertFalse(model.hasLoaded); XCTAssertNotNil(model.errorMessage)
            XCTAssertEqual(repo.calls, ["listSupplierDocuments"])
        }
    }
    func testSupplierLookupDenialInvalidatesDocumentList() async {
        for error in denials {
            let repo = SDAccessRepository(); let model = list(repo); repo.supplierError = error; await model.refresh()
            XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.supplierDocuments.isEmpty)
        }
    }
    func testReferenceIdentityMismatchNeverDisclosesForeignSupplierName() async {
        let repo = SDAccessRepository(); let model = list(repo)
        repo.supplierHandler = { SDAccessFixture.supplierEnvelope(id: "other") }; await model.refresh()
        XCTAssertTrue(model.hasLoaded); XCTAssertNil(model.supplierDocuments.first?.supplierName); XCTAssertNotNil(model.referenceWarning)
    }
    func testOptionalReferenceTransportFailureKeepsAuthorizedDocumentAmounts() async {
        let repo = SDAccessRepository(); let model = list(repo); repo.supplierError = .transport("offline"); await model.refresh()
        XCTAssertTrue(model.hasLoaded); XCTAssertEqual(model.supplierDocuments.first?.document.total.amount, "112.00")
        XCTAssertNil(model.supplierDocuments.first?.supplierName); XCTAssertNotNil(model.referenceWarning)
    }
    func testDocumentOnlyPermissionSkipsSupplierLookups() async {
        let repo = SDAccessRepository(); let model = BusinessSupplierDocumentsViewModel(organizationId: "org", activeModules: [.modulePurchases],
            effectivePermissions: [BusinessProcurementPermission.supplierDocumentsView], repository: repo)
        await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertEqual(repo.calls, ["listSupplierDocuments"])
    }
    func testPaginationUsesAuthorizedReferenceCacheAndDeduplicatesRows() async throws {
        let repo = SDAccessRepository(); let model = list(repo); await model.refresh()
        let row = try XCTUnwrap(model.supplierDocuments.first); await model.loadNextPageIfNeeded(currentDocument: row)
        XCTAssertEqual(model.supplierDocuments.count, 1); XCTAssertEqual(repo.calls.filter { $0 == "getSupplier" }.count, 1)
        XCTAssertEqual(repo.cursors.count, 2); XCTAssertNil(repo.cursors[0]); XCTAssertEqual(repo.cursors[1], "next")
    }
    func testRevocationDuringSupplierLookupCannotPublishDocumentOrName() async {
        let repo = SDAccessRepository(); let scope = BusinessSupplierDocumentAccessScope(organizationId: "org"); let model = list(repo, scope: scope)
        let held = SDAccessHeld<BusinessProcurementSupplierEnvelopeResponse>(); repo.supplierHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        scope.deny(); held.resolve(SDAccessFixture.supplierEnvelope()); await task.value
        XCTAssertTrue(model.supplierDocuments.isEmpty); XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.isLoading)
    }
    func testDetailSeedDoesNotAuthorizeAmountsPayableOrActionsMenu() {
        let model = detail(SDAccessRepository()); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.authorizedSupplierDocument)
        XCTAssertTrue(model.supplierDocument.total.amount.isEmpty); XCTAssertNil(model.payable); XCTAssertNil(model.supplierName)
        XCTAssertTrue(model.supplierDocument.attachmentIds.isEmpty); XCTAssertNil(model.supplierDocument.sourcePayment)
        XCTAssertFalse(model.hasAvailableActions)
    }
    func testDetailDenialsClearEvidenceAndPropagateToListAndForm() async {
        for error in denials {
            let repo = SDAccessRepository(); let scope = BusinessSupplierDocumentAccessScope(organizationId: "org")
            let parent = list(repo, scope: scope); let child = detail(repo, scope: scope); let editor = form(repo, scope: scope)
            await parent.refresh(); await child.refresh(); XCTAssertNotNil(child.payable)
            repo.getError = error; await child.refresh()
            XCTAssertTrue(parent.supplierDocuments.isEmpty); XCTAssertTrue(editor.lines.isEmpty); XCTAssertFalse(editor.canSave)
            XCTAssertNil(child.payable); XCTAssertNil(child.supplierName); XCTAssertNil(child.supplierDocument.accessKey)
            XCTAssertNil(child.supplierDocument.authorizationNumber); XCTAssertTrue(child.supplierDocument.purchaseOrderIds.isEmpty)
        }
    }
    func testRecoveryByListDoesNotReviveDetailOrInvalidatedForm() async {
        let repo = SDAccessRepository(); let scope = BusinessSupplierDocumentAccessScope(organizationId: "org")
        let parent = list(repo, scope: scope); let child = detail(repo, scope: scope); let editor = form(repo, scope: scope)
        await child.refresh(); scope.deny(); await parent.refresh()
        XCTAssertTrue(parent.hasLoaded); XCTAssertFalse(child.hasLoaded); XCTAssertFalse(editor.hasCurrentAccess)
        await child.refresh(); XCTAssertTrue(child.hasLoaded); XCTAssertFalse(editor.hasCurrentAccess)
    }
    func testDetailRejectsWrongDocumentAndBranch() async {
        for row in [SDAccessFixture.row(id: "other"), SDAccessFixture.row(branch: "other")] {
            let repo = SDAccessRepository(); let model = detail(repo); repo.row = row; await model.refresh()
            XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.payable); XCTAssertEqual(repo.calls, ["getSupplierDocument"])
        }
    }
    func testDetailSupplierLookupDenialPreventsPublishingAmounts() async {
        let repo = SDAccessRepository(); let model = detail(repo); repo.supplierError = denial; await model.refresh()
        XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.payable)
    }
    func testDetailRehydrationDoesNotReuseCachedSupplierNameAfterFailure() async {
        let repo = SDAccessRepository(); let model = detail(repo); await model.refresh(); XCTAssertNotNil(model.supplierName)
        repo.supplierError = .transport("offline"); await model.refresh()
        XCTAssertTrue(model.hasLoaded); XCTAssertNil(model.supplierName); XCTAssertNotNil(model.referenceWarning)
    }
    func testPayableRequiresMatchingIdentitySourceBranchSupplierAndCurrency() async {
        let wrong = [SDAccessFixture.payable(id: "other"), SDAccessFixture.payable(source: "other"), SDAccessFixture.payable(branch: "other"),
            SDAccessFixture.payable(supplier: "other"), SDAccessFixture.payable(currency: "EUR"), SDAccessFixture.payable(sourceType: "OTHER")]
        for payable in wrong {
            let repo = SDAccessRepository(); let model = detail(repo); repo.getHandler = { SDAccessFixture.envelope(payable: payable) }
            await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertNil(model.payable); XCTAssertNotNil(model.referenceWarning)
        }
    }
    func testPayablePermissionIsRequiredEvenWhenEmbeddedInDocumentResponse() async {
        let repo = SDAccessRepository(); let model = BusinessSupplierDocumentDetailViewModel(organizationId: "org", activeModules: [.modulePurchases],
            effectivePermissions: [BusinessProcurementPermission.supplierDocumentsView], supplierDocument: SDAccessFixture.row(), repository: repo)
        await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertNil(model.payable); XCTAssertNil(model.supplierName)
        XCTAssertEqual(repo.calls, ["getSupplierDocument"])
    }
    func testCurrentAuthorizedReadPreservesServerTotalsAndEvidenceWithoutRecalculation() async {
        let repo = SDAccessRepository(); let model = detail(repo); await model.refresh()
        XCTAssertEqual(model.supplierDocument, repo.row); XCTAssertEqual(model.payable?.balance.amount, "62.00")
        XCTAssertEqual(model.supplierDocument.total.amount, "112.00"); XCTAssertEqual(model.supplierDocument.sourcePayment?.amount.amount, "50.00")
        XCTAssertTrue(model.hasAvailableActions)
    }
    func testLateDetailDenialCannotInvalidateSupersedingRead() async {
        let repo = SDAccessRepository(); let model = detail(repo); let held = SDAccessHeld<BusinessProcurementSupplierDocumentEnvelopeResponse>()
        repo.getHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); repo.getHandler = nil; await model.refresh()
        held.fail(denial); await task.value; XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied)
    }
    func testCancelledDetailReadCannotPublish() async {
        let repo = SDAccessRepository(); let model = detail(repo); let held = SDAccessHeld<BusinessProcurementSupplierDocumentEnvelopeResponse>()
        repo.getHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(SDAccessFixture.envelope()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.payable); XCTAssertFalse(model.isLoading)
    }
    func testActionDenialsInvalidateOriginAndPreventFurtherMutations() async {
        for error in denials {
            let repo = SDAccessRepository(); let scope = BusinessSupplierDocumentAccessScope(organizationId: "org")
            let parent = list(repo, scope: scope); let model = detail(repo, scope: scope); await parent.refresh(); await model.refresh()
            repo.actionError = error; let result = await model.perform(action: .confirm)
            let retry = await model.perform(action: .cancel, reason: "Cancel")
            XCTAssertNil(result); XCTAssertNil(retry); XCTAssertTrue(parent.supplierDocuments.isEmpty); XCTAssertFalse(model.hasLoaded)
            XCTAssertEqual(repo.calls.filter { $0 == "performSupplierDocumentAction" }.count, 1)
        }
    }
    func testLateActionAcknowledgementCannotOverrideNewRead() async {
        let repo = SDAccessRepository(); let model = detail(repo); await model.refresh()
        let held = SDAccessHeld<BusinessProcurementSupplierDocumentEnvelopeResponse>(); repo.actionHandler = { try await held.value() }
        let task = Task { await model.perform(action: .confirm) }; await fulfillment(of: [held.entered], timeout: 2)
        await model.refresh(); held.resolve(SDAccessFixture.envelope(SDAccessFixture.row(status: .confirmed))); let result = await task.value
        XCTAssertNil(result); XCTAssertEqual(model.supplierDocument.status, .draft); XCTAssertFalse(model.isPerformingAction)
    }
    func testActionSupplierDenialConcealsSuccessfulMutationAcknowledgement() async {
        let repo = SDAccessRepository(); let model = detail(repo); await model.refresh(); repo.supplierError = denial
        let result = await model.perform(action: .confirm)
        XCTAssertNil(result); XCTAssertTrue(model.isAccessDenied); XCTAssertNil(model.payable); XCTAssertFalse(model.hasLoaded)
    }
    func testActionAcknowledgementCannotGrantMissingDocumentReadPermission() async {
        let repo = SDAccessRepository(); let model = BusinessSupplierDocumentDetailViewModel(organizationId: "org", activeModules: [.modulePurchases],
            effectivePermissions: [BusinessProcurementPermission.supplierDocumentsConfirm, BusinessProcurementPermission.payablesView],
            supplierDocument: SDAccessFixture.row(), repository: repo)
        let result = await model.perform(action: .confirm)
        XCTAssertNotNil(result); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.payable); XCTAssertFalse(model.hasAvailableActions)
    }
    func testActionRejectsForeignResponseAndKeepsStableKeyAndVersionAcrossTransportRetry() async {
        let repo = SDAccessRepository(); let model = detail(repo); repo.actionError = .transport("offline")
        let first = await model.perform(action: .confirm); repo.actionError = nil
        repo.actionHandler = { SDAccessFixture.envelope(SDAccessFixture.row(supplier: "other")) }
        let second = await model.perform(action: .confirm)
        XCTAssertNil(first); XCTAssertNil(second); XCTAssertFalse(model.hasLoaded)
        XCTAssertEqual(repo.actionKeys.count, 2); XCTAssertEqual(repo.actionKeys[0], repo.actionKeys[1]); XCTAssertEqual(repo.actionVersions, [7, 7])
    }
    func testConfirmingStatusDoesNotClaimFinalPayableEffect() async {
        let repo = SDAccessRepository(); let model = detail(repo); await model.refresh()
        repo.actionHandler = { SDAccessFixture.envelope(SDAccessFixture.row(status: .confirming), payable: nil) }
        let result = await model.perform(action: .confirm)
        XCTAssertEqual(result?.status, .confirming); XCTAssertNil(model.payable)
        XCTAssertEqual(model.infoMessage, "La confirmación está en proceso. Actualiza el detalle antes de asumir la creación de una cuenta por pagar.")
    }
    func testFormWriteDenialsConcealAllInputsAndInvalidateParents() async {
        for error in denials {
            let repo = SDAccessRepository(); let scope = BusinessSupplierDocumentAccessScope(organizationId: "org")
            let parent = list(repo, scope: scope); let child = detail(repo, scope: scope); let editor = form(repo, scope: scope)
            await parent.refresh(); await child.refresh(); repo.writeError = error; let result = await editor.save()
            XCTAssertNil(result); XCTAssertFalse(editor.hasCurrentAccess); XCTAssertTrue(editor.lines.isEmpty); XCTAssertTrue(editor.documentNumber.isEmpty)
            XCTAssertTrue(editor.sourcePaymentAmount.isEmpty); XCTAssertTrue(editor.attachmentIdsText.isEmpty); XCTAssertTrue(editor.accessKey.isEmpty)
            XCTAssertTrue(editor.authorizationNumber.isEmpty); XCTAssertTrue(editor.supplierOptions.isEmpty); XCTAssertNil(editor.savedSupplierDocument)
            XCTAssertFalse(parent.hasLoaded); XCTAssertFalse(child.hasLoaded)
        }
    }
    func testInvalidatedFormDoesNotReviveAfterAuthorizedRecovery() async {
        let repo = SDAccessRepository(); let scope = BusinessSupplierDocumentAccessScope(organizationId: "org"); let editor = form(repo, scope: scope)
        scope.deny(); let parent = list(repo, scope: scope); await parent.refresh()
        editor.documentNumber = "revive"; editor.addLine(); editor.removeLines(at: IndexSet(integer: 0))
        let result = await editor.save(); XCTAssertNil(result); XCTAssertTrue(editor.documentNumber.isEmpty); XCTAssertTrue(editor.lines.isEmpty)
        XCTAssertFalse(repo.calls.contains("updateSupplierDocument")); XCTAssertFalse(editor.canSave)
    }
    func testClosedFormDiscardsLateSaveAndCannotRetry() async {
        let repo = SDAccessRepository(); let editor = form(repo); let held = SDAccessHeld<BusinessProcurementSupplierDocumentEnvelopeResponse>()
        repo.writeHandler = { try await held.value() }; let task = Task { await editor.save() }
        await fulfillment(of: [held.entered], timeout: 2); editor.concealDraft(); held.resolve(SDAccessFixture.envelope())
        let result = await task.value; let retry = await editor.save()
        XCTAssertNil(result); XCTAssertNil(retry); XCTAssertNil(editor.savedSupplierDocument); XCTAssertFalse(editor.isSaving)
        XCTAssertEqual(repo.calls, ["updateSupplierDocument"])
    }
    func testCancelledSaveDoesNotPublishItsAcknowledgement() async {
        let repo = SDAccessRepository(); let editor = form(repo); let held = SDAccessHeld<BusinessProcurementSupplierDocumentEnvelopeResponse>()
        repo.writeHandler = { try await held.value() }; let task = Task { await editor.save() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(SDAccessFixture.envelope())
        let result = await task.value; XCTAssertNil(result); XCTAssertNil(editor.savedSupplierDocument); XCTAssertFalse(editor.isSaving)
    }
    func testSaveFreezesRequestInputsUntilResponse() async {
        let repo = SDAccessRepository(); let editor = form(repo); let held = SDAccessHeld<BusinessProcurementSupplierDocumentEnvelopeResponse>()
        repo.writeHandler = { try await held.value() }; let task = Task { await editor.save() }
        await fulfillment(of: [held.entered], timeout: 2); editor.selectedSupplierId = "other"; editor.documentNumber = "changed"; editor.lines = []; editor.addLine()
        held.resolve(SDAccessFixture.envelope()); let result = await task.value
        XCTAssertNotNil(result); XCTAssertEqual(editor.selectedSupplierId, "sup"); XCTAssertEqual(editor.documentNumber, "DOC-1"); XCTAssertEqual(editor.lines.count, 1)
        XCTAssertEqual(repo.writeRequests.first?.supplierId, "sup"); XCTAssertEqual(repo.writeRequests.first?.expectedVersion, 7)
    }
    func testWriteRejectsForeignDocumentBranchOrSupplierAcknowledgement() async {
        for row in [SDAccessFixture.row(id: "other"), SDAccessFixture.row(branch: "other"), SDAccessFixture.row(supplier: "other")] {
            let repo = SDAccessRepository(); let editor = form(repo); repo.row = row; let result = await editor.save()
            XCTAssertNil(result); XCTAssertFalse(editor.hasCurrentAccess); XCTAssertNil(editor.savedSupplierDocument); XCTAssertNotNil(editor.errorMessage)
        }
    }
    func testCreateKeepsIdempotencyKeyAndBackendPayloadAcrossTransportRetry() async {
        let repo = SDAccessRepository(); let editor = form(repo, editing: false); repo.writeError = .transport("offline")
        let first = await editor.save(); repo.writeError = nil; let second = await editor.save()
        XCTAssertNil(first); XCTAssertNotNil(second); XCTAssertEqual(repo.createKeys.count, 2); XCTAssertEqual(repo.createKeys[0], repo.createKeys[1])
        XCTAssertNil(repo.writeRequests[0].expectedVersion); XCTAssertEqual(repo.writeRequests[0], repo.writeRequests[1])
    }
    func testReferenceListDenialRetiresFormAndPropagatesToDocumentScope() async {
        for error in denials {
            let repo = SDAccessRepository(); let scope = BusinessSupplierDocumentAccessScope(organizationId: "org")
            let parent = list(repo, scope: scope); let editor = form(repo, scope: scope); await parent.refresh(); repo.suppliersError = error
            await editor.loadReferenceDataIfNeeded(); XCTAssertFalse(editor.hasCurrentAccess); XCTAssertTrue(editor.supplierOptions.isEmpty)
            XCTAssertTrue(editor.lines.isEmpty); XCTAssertTrue(parent.supplierDocuments.isEmpty); XCTAssertFalse(editor.hasLoadedReferenceData)
        }
    }
    func testLateSupplierChoicesCannotRepublishIntoRetiredForm() async {
        let repo = SDAccessRepository(); let editor = form(repo); let held = SDAccessHeld<BusinessProcurementSupplierListResponse>()
        repo.suppliersHandler = { try await held.value() }; let task = Task { await editor.loadReferenceDataIfNeeded() }
        await fulfillment(of: [held.entered], timeout: 2); editor.concealDraft(); held.resolve(SDAccessFixture.suppliers()); await task.value
        XCTAssertTrue(editor.supplierOptions.isEmpty); XCTAssertFalse(editor.hasLoadedReferenceData); XCTAssertFalse(editor.isLoadingReferenceData)
    }
    func testDuplicateSupplierChoicesDoNotCrashAndCannotStartSaveDuringLookup() async {
        let repo = SDAccessRepository(); let editor = form(repo); let held = SDAccessHeld<BusinessProcurementSupplierListResponse>()
        repo.suppliersHandler = { try await held.value() }; let task = Task { await editor.loadReferenceDataIfNeeded() }
        await fulfillment(of: [held.entered], timeout: 2); let result = await editor.save()
        held.resolve(SDAccessFixture.suppliers(duplicate: true)); await task.value
        XCTAssertNil(result); XCTAssertEqual(editor.supplierOptions.count, 1); XCTAssertFalse(repo.calls.contains("updateSupplierDocument"))
    }
    func testWrongOrganizationScopePreventsAllNetworkOperations() async {
        let repo = SDAccessRepository(); let scope = BusinessSupplierDocumentAccessScope(organizationId: "other")
        let parent = list(repo, scope: scope); let child = detail(repo, scope: scope); let editor = form(repo, scope: scope)
        await parent.refresh(); await child.refresh(); await editor.loadReferenceDataIfNeeded(); let result = await editor.save()
        XCTAssertNil(result); XCTAssertTrue(repo.calls.isEmpty); XCTAssertFalse(child.hasLoaded); XCTAssertFalse(editor.hasCurrentAccess)
    }
    func testEditedCallbackDoesNotGrantMissingReadOrReviveDeniedDetail() async {
        let repo = SDAccessRepository(); let model = detail(repo); model.recordEditedDocument(SDAccessFixture.row())
        XCTAssertFalse(model.hasLoaded); await model.refresh(); repo.getError = denial; await model.refresh()
        model.recordEditedDocument(SDAccessFixture.row()); XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.isAccessDenied)
    }
}

@MainActor
private enum SDAccessFixture {
    static func row(id: String = "doc", branch: String = "branch", supplier: String = "sup", status: BusinessSupplierDocumentStatus = .draft) -> BusinessProcurementSupplierDocumentResponse {
        let money = BusinessProcurementMoneyResponse(amount: "112.00", currency: "USD")
        return .init(id: id, branchId: branch, supplierId: supplier, documentType: "INVOICE", status: status,
            documentNumber: "DOC-1", documentNumberNormalized: "DOC-1", accessKey: "evidence-key", authorizationNumber: ["evidence", "number"].joined(separator: "-"),
            documentDate: "2026-09-11", dueDate: "2026-10-11", currency: "USD", purchaseOrderIds: ["po"], purchaseReceiptIds: ["receipt"], lines: [],
            subtotal: .init(amount: "100.00", currency: "USD"), discountTotal: .init(amount: "0", currency: "USD"), taxTotal: .init(amount: "12.00", currency: "USD"), total: money,
            sourceTotals: .init(total: money, taxTotal: .init(amount: "12.00", currency: "USD")),
            sourcePayment: .init(amount: .init(amount: "50.00", currency: "USD"), method: "CASH", paymentDate: "2026-09-11", reference: "source-reference"),
            payableAmount: .init(amount: "62.00", currency: "USD"), payableId: "pay", attachmentIds: ["attachment"], accountingStatus: "PENDING", notes: "Private notes",
            createdAt: "2026-09-11T00:00:00Z", createdBy: "user", updatedAt: "2026-09-11T00:00:00Z", updatedBy: "user",
            confirmedAt: nil, confirmedBy: nil, cancelledAt: nil, cancelledBy: nil, cancellationReason: nil, version: 7)
    }
    static func payable(id: String = "pay", source: String = "doc", branch: String = "branch", supplier: String = "sup", currency: String = "USD", sourceType: String = "SUPPLIER_DOCUMENT") -> BusinessProcurementPayableResponse {
        let money = BusinessProcurementMoneyResponse(amount: "62.00", currency: currency)
        return .init(id: id, branchId: branch, supplierId: supplier, sourceType: sourceType, sourceId: source, currency: currency,
            originalAmount: money, paidAmount: .init(amount: "0", currency: currency), balance: money, dueDate: "2026-10-11",
            settlementStatus: "OPEN", effectiveStatus: .open, allocationIds: [], createdAt: "2026-09-11T00:00:00Z", createdBy: "user",
            updatedAt: "2026-09-11T00:00:00Z", updatedBy: "user", version: 1)
    }
    static func envelope(_ row: BusinessProcurementSupplierDocumentResponse? = nil) -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        .init(data: row ?? Self.row(), payable: Self.payable(), meta: .init(requestId: nil, idempotencyReplayed: false))
    }
    static func envelope(_ row: BusinessProcurementSupplierDocumentResponse? = nil, payable: BusinessProcurementPayableResponse?) -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        .init(data: row ?? Self.row(), payable: payable, meta: .init(requestId: nil, idempotencyReplayed: false))
    }
    static func page(_ row: BusinessProcurementSupplierDocumentResponse? = nil) -> BusinessProcurementSupplierDocumentListResponse {
        .init(supplierDocuments: [row ?? Self.row()], nextCursor: "next", hasMore: true)
    }
    static func suppliers(duplicate: Bool = false) -> BusinessProcurementSupplierListResponse {
        let row = supplierEnvelope().data
        return .init(suppliers: duplicate ? [row, row] : [row], nextCursor: nil, hasMore: false)
    }
    static func supplierEnvelope(id: String = "sup") -> BusinessProcurementSupplierEnvelopeResponse {
        let row = BusinessProcurementSupplierResponse(id: id, legalName: "Proveedor privado", tradeName: nil, identificationType: nil, identificationNumber: nil,
            email: nil, phone: nil, address: nil, categories: [], contacts: nil, paymentTerms: .init(mode: "IMMEDIATE", netDays: nil, label: nil, notes: nil),
            defaultCurrency: "USD", status: .active, notes: nil, createdAt: "2026-09-01", createdBy: "user", updatedAt: "2026-09-11", updatedBy: "user", version: 1)
        return .init(data: row, meta: .init(requestId: nil, idempotencyReplayed: false))
    }
}

@MainActor
private final class SDAccessHeld<Value> {
    let entered = XCTestExpectation(description: "Supplier document request suspended")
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
private final class SDAccessRepository: BusinessProcurementRepository {
    var row: BusinessProcurementSupplierDocumentResponse
    init() { row = SDAccessFixture.row() }
    var calls: [String] = []
    var cursors: [String?] = []
    var createKeys: [IdempotencyKey] = []
    var actionKeys: [IdempotencyKey] = []
    var actionVersions: [Int64?] = []
    var writeRequests: [BusinessProcurementSupplierDocumentWriteRequest] = []
    var listError: APIError?
    var getError: APIError?
    var writeError: APIError?
    var actionError: APIError?
    var supplierError: APIError?
    var suppliersError: APIError?
    var listHandler: (() async throws -> BusinessProcurementSupplierDocumentListResponse)?
    var getHandler: (() async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse)?
    var writeHandler: (() async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse)?
    var actionHandler: (() async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse)?
    var supplierHandler: (() async throws -> BusinessProcurementSupplierEnvelopeResponse)?
    var suppliersHandler: (() async throws -> BusinessProcurementSupplierListResponse)?

    func listSuppliers(
        organizationId: String,
        filters: BusinessProcurementSupplierFilters
    ) async throws -> BusinessProcurementSupplierListResponse {
        calls.append("listSuppliers")
        if let error = suppliersError { throw error }
        if let handler = suppliersHandler { return try await handler() }
        return SDAccessFixture.suppliers()
    }

    func getSupplier(
        organizationId: String,
        supplierId: String
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        calls.append("getSupplier")
        if let error = supplierError { throw error }
        if let handler = supplierHandler { return try await handler() }
        return SDAccessFixture.supplierEnvelope()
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
        calls.append("listSupplierDocuments")
        cursors.append(filters.cursor)
        if let error = listError { throw error }
        if let handler = listHandler { return try await handler() }
        return SDAccessFixture.page(row)
    }

    func getSupplierDocument(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        calls.append("getSupplierDocument")
        if let error = getError { throw error }
        if let handler = getHandler { return try await handler() }
        return SDAccessFixture.envelope(row)
    }

    func createSupplierDocument(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierDocumentWriteRequest
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        calls.append("createSupplierDocument")
        writeRequests.append(request)
        createKeys.append(idempotencyKey)
        if let error = writeError { throw error }
        if let handler = writeHandler { return try await handler() }
        return SDAccessFixture.envelope(row)
    }

    func updateSupplierDocument(
        organizationId: String,
        documentId: String,
        request: BusinessProcurementSupplierDocumentWriteRequest
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        calls.append("updateSupplierDocument")
        writeRequests.append(request)
        if let error = writeError { throw error }
        if let handler = writeHandler { return try await handler() }
        return SDAccessFixture.envelope(row)
    }

    func performSupplierDocumentAction(
        organizationId: String,
        documentId: String,
        action: BusinessSupplierDocumentAction,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierDocumentActionRequest
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        calls.append("performSupplierDocumentAction")
        actionKeys.append(idempotencyKey); actionVersions.append(request.expectedVersion)
        if let error = actionError { throw error }
        if let handler = actionHandler { return try await handler() }
        return SDAccessFixture.envelope(row)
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
        throw APIError.emptyResponse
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
        throw APIError.emptyResponse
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
