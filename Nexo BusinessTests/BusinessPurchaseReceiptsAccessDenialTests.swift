import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessPurchaseReceiptsAccessDenialTests: XCTestCase {
    private let denial = APIError.server(statusCode: 403, code: "scope_denied", message: "Denied", requestId: nil)
    private var denialErrors: [APIError] { [denial, .missingAccessToken, .server(statusCode: 401, code: nil, message: "Expired", requestId: nil)] }
    private var permissions: Set<String> { [BusinessProcurementPermission.purchaseReceiptsView, BusinessProcurementPermission.purchaseReceiptsCreate,
        BusinessProcurementPermission.purchaseReceiptsUpdate, BusinessProcurementPermission.purchaseReceiptsConfirm, BusinessProcurementPermission.purchaseReceiptsCancel,
        BusinessProcurementPermission.purchaseOrdersView, BusinessProcurementPermission.purchaseOrdersCostView, BusinessProcurementPermission.suppliersView] }
    private func list(_ repo: PRAccessRepository, scope: BusinessPurchaseOrderAccessScope? = nil) -> BusinessPurchaseReceiptsViewModel {
        .init(organizationId: "org", branchId: "branch", supplierId: "sup", purchaseOrderId: "po", activeModules: [.modulePurchases],
            effectivePermissions: permissions, repository: repo, accessScope: scope)
    }
    private func detail(_ repo: PRAccessRepository, scope: BusinessPurchaseOrderAccessScope? = nil) -> BusinessPurchaseReceiptDetailViewModel {
        .init(organizationId: "org", activeModules: [.modulePurchases], effectivePermissions: permissions,
            purchaseReceipt: PRAccessFixture.row(), supplierName: "Cached supplier", purchaseOrderNumber: "Cached order", repository: repo, accessScope: scope)
    }
    private func form(_ repo: PRAccessRepository, scope: BusinessPurchaseOrderAccessScope? = nil, editing: Bool = true) -> BusinessPurchaseReceiptFormViewModel {
        let model = BusinessPurchaseReceiptFormViewModel(organizationId: "org", branchId: "branch", activeModules: [.modulePurchases], effectivePermissions: permissions,
            purchaseOrder: PRAccessFixture.order(), purchaseReceipt: editing ? PRAccessFixture.row() : nil, repository: repo, accessScope: scope)
        if !editing { model.lines[0].receivedQuantity = "3"; model.lines[0].acceptedQuantity = "2"; model.lines[0].rejectedQuantity = "1" }
        return model
    }

    func testListDenialsConcealRowsReferencesCursorAndMessages() async {
        for error in denialErrors {
            let repo = PRAccessRepository(); let model = list(repo); await model.refresh()
            XCTAssertEqual(model.purchaseReceipts.count, 1); repo.listError = error; await model.refresh()
            XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.purchaseReceipts.isEmpty); XCTAssertFalse(model.hasLoaded)
            XCTAssertFalse(model.hasMore); XCTAssertNil(model.nextCursor); XCTAssertNil(model.infoMessage); XCTAssertNil(model.referenceWarning)
        }
    }
    func testPaginationDenialConcealsEarlierPages() async throws {
        let repo = PRAccessRepository(); let model = list(repo); await model.refresh()
        let row = try XCTUnwrap(model.purchaseReceipts.first); repo.listError = denial
        await model.loadNextPageIfNeeded(currentReceipt: row)
        XCTAssertTrue(model.purchaseReceipts.isEmpty); XCTAssertTrue(model.isAccessDenied); XCTAssertNil(model.nextCursor)
    }
    func testListRecoveryRequiresAFreshAuthorizedRead() async {
        let repo = PRAccessRepository(); let model = list(repo); repo.listError = denial; await model.refresh()
        repo.listError = .transport("offline"); await model.refresh(); XCTAssertTrue(model.isAccessDenied)
        repo.listError = nil; await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied)
    }
    func testCallbacksCannotSeedOrRecoverAList() async {
        let repo = PRAccessRepository(); let model = list(repo); model.replace(PRAccessFixture.row())
        XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.purchaseReceipts.isEmpty)
        await model.refresh(); model.replace(PRAccessFixture.row()); XCTAssertFalse(model.hasLoaded)
        repo.listError = denial; await model.refresh(); model.replace(PRAccessFixture.row())
        XCTAssertTrue(model.purchaseReceipts.isEmpty); XCTAssertTrue(model.isAccessDenied)
    }
    func testDateChangesDiscardALateListResult() async {
        let repo = PRAccessRepository(); let model = list(repo); let held = PRAccessHeld<BusinessProcurementPurchaseReceiptListResponse>()
        repo.listHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); model.receivedFrom = "2026-09-01"
        held.resolve(PRAccessFixture.page()); await task.value
        XCTAssertTrue(model.purchaseReceipts.isEmpty); XCTAssertFalse(model.isLoading); XCTAssertFalse(repo.calls.contains("getPurchaseOrder"))
    }
    func testSupersededListFailureCannotDenyANewRead() async {
        let repo = PRAccessRepository(); let model = list(repo); let held = PRAccessHeld<BusinessProcurementPurchaseReceiptListResponse>()
        repo.listHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); repo.listHandler = nil; await model.refresh()
        held.fail(denial); await task.value; XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied)
    }
    func testCancelledListCannotPublishOrFetchReferences() async {
        let repo = PRAccessRepository(); let model = list(repo); let held = PRAccessHeld<BusinessProcurementPurchaseReceiptListResponse>()
        repo.listHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(PRAccessFixture.page()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.isLoading); XCTAssertEqual(repo.calls, ["listPurchaseReceipts"])
    }
    func testListRejectsBranchSupplierAndOrderMismatches() async {
        for wrong in [PRAccessFixture.row(branch: "other"), PRAccessFixture.row(supplier: "other"), PRAccessFixture.row(order: "other")] {
            let repo = PRAccessRepository(); let model = list(repo); repo.row = wrong; await model.refresh()
            XCTAssertTrue(model.purchaseReceipts.isEmpty); XCTAssertFalse(model.hasLoaded); XCTAssertNotNil(model.errorMessage)
            XCTAssertEqual(repo.calls, ["listPurchaseReceipts"])
        }
    }
    func testDateAndStatusEditsHidePreviousResultsImmediately() async {
        let repo = PRAccessRepository(); let model = list(repo); await model.refresh()
        model.receivedFrom = "2026-09-01"; XCTAssertTrue(model.purchaseReceipts.isEmpty)
        await model.refresh(); model.receivedTo = "2026-09-30"; XCTAssertTrue(model.purchaseReceipts.isEmpty)
        await model.refresh(); model.statusFilter = .confirmed; XCTAssertTrue(model.purchaseReceipts.isEmpty)
    }
    func testReferenceDenialsInvalidateTheListContext() async {
        for error in denialErrors {
            let repo = PRAccessRepository(); let model = list(repo); repo.orderError = error; await model.refresh()
            XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.purchaseReceipts.isEmpty)
            XCTAssertFalse(repo.calls.contains("getSupplier"))
        }
    }
    func testWrongLinkedOrderIdentityNeverRevealsItsName() async {
        for wrong in [PRAccessFixture.order(id: "other"), PRAccessFixture.order(branch: "other"), PRAccessFixture.order(supplier: "other")] {
            let repo = PRAccessRepository(); let model = list(repo); repo.orderHandler = { PRAccessFixture.orderEnvelope(wrong) }; await model.refresh()
            XCTAssertTrue(model.hasLoaded); XCTAssertNil(model.purchaseReceipts.first?.purchaseOrderNumber); XCTAssertNotNil(model.referenceWarning)
        }
    }
    func testReceiptOnlyPermissionDoesNotQueryReferences() async {
        let repo = PRAccessRepository()
        let model = BusinessPurchaseReceiptsViewModel(organizationId: "org", activeModules: [.modulePurchases],
            effectivePermissions: [BusinessProcurementPermission.purchaseReceiptsView], repository: repo)
        await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertEqual(repo.calls, ["listPurchaseReceipts"])
        XCTAssertEqual(model.purchaseReceipts.first?.businessSupplierName, "Proveedor no disponible")
    }
    func testPaginationPreservesAuthorizedReferenceCacheAndDeduplication() async throws {
        let repo = PRAccessRepository(); let model = list(repo); await model.refresh()
        let row = try XCTUnwrap(model.purchaseReceipts.first); await model.loadNextPageIfNeeded(currentReceipt: row)
        XCTAssertEqual(model.purchaseReceipts.count, 1); XCTAssertEqual(repo.calls.filter { $0 == "getPurchaseOrder" }.count, 1)
        XCTAssertEqual(repo.cursors.count, 2); XCTAssertNil(repo.cursors[0]); XCTAssertEqual(repo.cursors[1], "next")
    }
    func testDetailSeedHidesIdentityQuantitiesAndEvidenceUntilRead() async {
        let repo = PRAccessRepository(); let model = detail(repo)
        XCTAssertTrue(model.purchaseReceipt.id.isEmpty); XCTAssertTrue(model.purchaseReceipt.lines.isEmpty)
        XCTAssertTrue(model.purchaseReceipt.attachmentIds.isEmpty); XCTAssertNil(model.supplierName); XCTAssertNil(model.purchaseOrderNumber)
        XCTAssertFalse(model.hasAvailableActions); await model.refresh(); XCTAssertEqual(model.authorizedPurchaseReceipt?.id, "receipt")
    }
    func testDetailDenialsConcealAllSensitiveStateAndActions() async {
        for error in denialErrors {
            let repo = PRAccessRepository(); let model = detail(repo); await model.refresh(); repo.getError = error; await model.refresh()
            XCTAssertNil(model.authorizedPurchaseReceipt); XCTAssertTrue(model.purchaseReceipt.lines.isEmpty); XCTAssertTrue(model.purchaseReceipt.inventoryMovementIds.isEmpty)
            XCTAssertNil(model.purchaseOrder); XCTAssertNil(model.supplierName); XCTAssertNil(model.infoMessage); XCTAssertNil(model.referenceWarning)
            XCTAssertFalse(model.canEdit); XCTAssertFalse(model.canConfirm); XCTAssertFalse(model.canCancel)
        }
    }
    func testReceiptDenialInvalidatesOriginOrderListAndForm() async {
        let repo = PRAccessRepository(); let scope = BusinessPurchaseOrderAccessScope(organizationId: "org")
        let directory = list(repo, scope: scope); let editor = form(repo, scope: scope); let card = detail(repo, scope: scope)
        let order = BusinessPurchaseOrderDetailViewModel(organizationId: "org", activeModules: [.modulePurchases], effectivePermissions: permissions,
            purchaseOrder: PRAccessFixture.order(), repository: repo, accessScope: scope)
        await order.refresh(); await directory.refresh(); await card.refresh(); repo.getError = denial; await card.refresh()
        XCTAssertFalse(order.hasLoaded); XCTAssertTrue(directory.purchaseReceipts.isEmpty); XCTAssertTrue(editor.lines.isEmpty)
        XCTAssertTrue(editor.notes.isEmpty); XCTAssertFalse(editor.canSave)
    }
    func testListRecoveryCannotReviveOldDetailOrForm() async {
        let repo = PRAccessRepository(); let scope = BusinessPurchaseOrderAccessScope(organizationId: "org")
        let card = detail(repo, scope: scope); let editor = form(repo, scope: scope); await card.refresh(); scope.deny()
        let directory = list(repo, scope: scope); await directory.refresh()
        XCTAssertFalse(card.hasLoaded); XCTAssertFalse(editor.hasCurrentAccess)
        await card.refresh(); XCTAssertTrue(card.hasLoaded); XCTAssertFalse(editor.canSave)
    }
    func testDetailCallbackCannotRecoverDenial() async {
        let repo = PRAccessRepository(); let model = detail(repo); repo.getError = denial; await model.refresh()
        model.replace(PRAccessFixture.row()); model.recordEditedReceipt(PRAccessFixture.row())
        XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.infoMessage)
    }
    func testLateDetailReadCannotPublishAfterSharedDenial() async {
        let repo = PRAccessRepository(); let model = detail(repo); let held = PRAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>()
        repo.getHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); model.accessScope.deny(); held.resolve(PRAccessFixture.envelope()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.purchaseOrder); XCTAssertFalse(model.isLoading)
    }
    func testDetailReadRejectsUnrelatedReceiptContext() async {
        for wrong in [PRAccessFixture.row(id: "other"), PRAccessFixture.row(branch: "other"), PRAccessFixture.row(supplier: "other"), PRAccessFixture.row(order: "other")] {
            let repo = PRAccessRepository(); let model = detail(repo); repo.row = wrong; await model.refresh()
            XCTAssertFalse(model.hasLoaded); XCTAssertNotNil(model.errorMessage); XCTAssertEqual(repo.calls, ["getPurchaseReceipt"])
        }
    }
    func testReferenceTransportFailureCannotReuseOldDetailNames() async {
        let repo = PRAccessRepository(); let model = detail(repo); await model.refresh(); XCTAssertNotNil(model.purchaseOrder)
        repo.orderError = .transport("offline"); repo.supplierError = .transport("offline"); await model.refresh()
        XCTAssertTrue(model.hasLoaded); XCTAssertNil(model.purchaseOrder); XCTAssertNil(model.supplierName); XCTAssertNotNil(model.referenceWarning)
        XCTAssertFalse(model.canEdit)
    }
    func testLateLinkedOrderCannotPublishAfterSharedDenial() async {
        let repo = PRAccessRepository(); let model = detail(repo); let held = PRAccessHeld<BusinessProcurementPurchaseOrderEnvelopeResponse>()
        repo.orderHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); model.accessScope.deny(); held.resolve(PRAccessFixture.orderEnvelope()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.purchaseOrder); XCTAssertNil(model.supplierName)
    }
    func testSupersededReferenceFailureCannotDenyANewDetailRead() async {
        let repo = PRAccessRepository(); let model = detail(repo); let held = PRAccessHeld<BusinessProcurementPurchaseOrderEnvelopeResponse>()
        repo.orderHandler = { try await held.value() }; let task = Task { await model.refresh() }
        await fulfillment(of: [held.entered], timeout: 2); repo.orderHandler = nil; await model.refresh(); held.fail(denial); await task.value
        XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied); XCTAssertNotNil(model.purchaseOrder)
    }
    func testSupplierLookupDenialsInvalidateDetailAndPreventRecovery() async {
        for error in denialErrors {
            let repo = PRAccessRepository(); let model = detail(repo); repo.orderError = .transport("offline"); repo.supplierError = error
            await model.refresh(); XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.supplierName)
        }
    }
    func testConfirmAndCancelDenialsConcealReceiptAndEvidence() async {
        for action in [BusinessPurchaseReceiptAction.confirm, .cancel] {
            for error in denialErrors {
                let repo = PRAccessRepository(); let model = detail(repo); await model.refresh(); repo.actionError = error
                let result = await model.perform(action: action, reason: "Cancelación autorizada")
                XCTAssertNil(result); XCTAssertTrue(model.isAccessDenied); XCTAssertNil(model.authorizedPurchaseReceipt); XCTAssertNil(model.purchaseOrder)
                XCTAssertTrue(model.purchaseReceipt.attachmentIds.isEmpty); XCTAssertFalse(model.isPerformingAction)
            }
        }
    }
    func testLateActionSuccessCannotReviveDeniedReceipt() async {
        let repo = PRAccessRepository(); let model = detail(repo); await model.refresh()
        let held = PRAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>(); repo.actionHandler = { try await held.value() }
        let task = Task { await model.perform(action: .confirm) }; await fulfillment(of: [held.entered], timeout: 2)
        model.accessScope.deny(); held.resolve(PRAccessFixture.envelope(PRAccessFixture.row(status: .confirmed))); let result = await task.value
        XCTAssertNil(result); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.infoMessage)
    }
    func testRefreshSupersedesAnOutstandingActionFailure() async {
        let repo = PRAccessRepository(); let model = detail(repo); await model.refresh()
        let held = PRAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>(); repo.actionHandler = { try await held.value() }
        let task = Task { await model.perform(action: .confirm) }; await fulfillment(of: [held.entered], timeout: 2)
        await model.refresh(); held.fail(denial); let result = await task.value
        XCTAssertNil(result); XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied); XCTAssertNil(model.errorMessage)
    }
    func testActionAcknowledgementRequiresMatchingIdentityAndContext() async {
        for wrong in [PRAccessFixture.row(id: "other"), PRAccessFixture.row(branch: "other"), PRAccessFixture.row(supplier: "other"), PRAccessFixture.row(order: "other")] {
            let repo = PRAccessRepository(); let model = detail(repo); await model.refresh(); repo.actionHandler = { PRAccessFixture.envelope(wrong) }
            let result = await model.perform(action: .confirm); XCTAssertNil(result); XCTAssertFalse(model.hasLoaded); XCTAssertNotNil(model.errorMessage)
        }
    }
    func testTransportRetryKeepsVersionAndIndependentActionKeys() async {
        let repo = PRAccessRepository(); let model = detail(repo); await model.refresh(); repo.actionError = .transport("offline")
        _ = await model.perform(action: .confirm); repo.actionError = nil; _ = await model.perform(action: .confirm)
        _ = await model.perform(action: .cancel, reason: "Anular borrador")
        XCTAssertEqual(repo.actionVersions, [7, 7, 7]); XCTAssertEqual(repo.actionKeys[0], repo.actionKeys[1]); XCTAssertNotEqual(repo.actionKeys[1], repo.actionKeys[2])
    }
    func testConfirmingAcknowledgementDoesNotClaimCompletedInventory() async {
        let repo = PRAccessRepository(); let model = detail(repo); await model.refresh()
        repo.actionHandler = { PRAccessFixture.envelope(PRAccessFixture.row(status: .confirming)) }
        let result = await model.perform(action: .confirm)
        XCTAssertEqual(result?.status, .confirming); XCTAssertTrue(model.infoMessage?.contains("está en proceso") == true)
        XCTAssertFalse(model.canConfirm); XCTAssertFalse(model.canCancel)
    }
    func testFormWriteDenialsConcealDatesQuantitiesTrackingAndIdentity() async {
        for error in denialErrors {
            let repo = PRAccessRepository(); let model = form(repo); XCTAssertTrue(model.canSave); repo.writeError = error
            let result = await model.save(); XCTAssertNil(result); XCTAssertTrue(model.lines.isEmpty); XCTAssertTrue(model.notes.isEmpty)
            XCTAssertEqual(model.receivedAt, Date(timeIntervalSince1970: 0)); XCTAssertTrue(model.supplierName.isEmpty)
            XCTAssertTrue(model.purchaseOrderNumber.isEmpty); XCTAssertNil(model.savedPurchaseReceipt); XCTAssertFalse(model.canSave)
        }
    }
    func testInvalidatedFormCannotReviveAfterScopeRecovery() async {
        let repo = PRAccessRepository(); let model = form(repo); model.accessScope.deny(); let directory = list(repo, scope: model.accessScope)
        await directory.refresh(); model.notes = "stale"; let result = await model.save()
        XCTAssertNil(result); XCTAssertTrue(model.notes.isEmpty); XCTAssertTrue(model.lines.isEmpty); XCTAssertFalse(model.hasCurrentAccess)
        let replacement = form(repo, scope: model.accessScope); XCTAssertTrue(replacement.canSave)
    }
    func testDifferentOrganizationCannotReuseScopeForReadsOrWrites() async {
        let repo = PRAccessRepository(); let wrong = BusinessPurchaseOrderAccessScope(organizationId: "other")
        let directory = list(repo, scope: wrong); let card = detail(repo, scope: wrong); let editor = form(repo, scope: wrong)
        await directory.refresh(); await card.refresh(); _ = await editor.save()
        XCTAssertTrue(repo.calls.isEmpty); XCTAssertFalse(directory.hasLoaded); XCTAssertFalse(card.hasLoaded); XCTAssertFalse(editor.canSave)
    }
    func testLateUpdateCannotPublishAfterSharedRecovery() async {
        let repo = PRAccessRepository(); let model = form(repo); let held = PRAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>()
        repo.writeHandler = { try await held.value() }; let task = Task { await model.save() }; await fulfillment(of: [held.entered], timeout: 2)
        model.accessScope.deny(); let directory = list(repo, scope: model.accessScope); await directory.refresh()
        held.resolve(PRAccessFixture.envelope()); let result = await task.value
        XCTAssertNil(result); XCTAssertNil(model.savedPurchaseReceipt); XCTAssertFalse(model.hasCurrentAccess)
    }
    func testClosedCreateFormCannotPublishLateAcknowledgement() async {
        let repo = PRAccessRepository(); let model = form(repo, editing: false); let held = PRAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>()
        repo.writeHandler = { try await held.value() }; let task = Task { await model.save() }; await fulfillment(of: [held.entered], timeout: 2)
        model.concealDraft(); held.resolve(PRAccessFixture.envelope()); let result = await task.value
        XCTAssertNil(result); XCTAssertTrue(model.lines.isEmpty); XCTAssertNil(model.savedPurchaseReceipt)
    }
    func testCancelledSaveCannotPublishSuccess() async {
        let repo = PRAccessRepository(); let model = form(repo); let held = PRAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>()
        repo.writeHandler = { try await held.value() }; let task = Task { await model.save() }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(PRAccessFixture.envelope()); let result = await task.value
        XCTAssertNil(result); XCTAssertNil(model.savedPurchaseReceipt); XCTAssertFalse(model.isSaving)
    }
    func testWriteAcknowledgementMustMatchReceiptOrderSupplierBranchAndWarehouse() async {
        for wrong in [PRAccessFixture.row(id: "other"), PRAccessFixture.row(branch: "other"), PRAccessFixture.row(supplier: "other"),
                      PRAccessFixture.row(order: "other"), PRAccessFixture.row(warehouse: "other")] {
            let repo = PRAccessRepository(); let model = form(repo); repo.writeHandler = { PRAccessFixture.envelope(wrong) }
            let result = await model.save(); XCTAssertNil(result); XCTAssertNil(model.savedPurchaseReceipt); XCTAssertNotNil(model.errorMessage)
        }
    }
    func testInFlightSaveFreezesTheSubmittedDraft() async throws {
        let repo = PRAccessRepository(); let model = form(repo); let held = PRAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>()
        let original = model.lines; let notes = model.notes; let date = model.receivedAt
        repo.writeHandler = { try await held.value() }; let task = Task { await model.save() }; await fulfillment(of: [held.entered], timeout: 2)
        model.lines = []; model.notes = "edited"; model.receivedAt = .distantPast
        if let id = original.first?.id { model.addTrackedUnit(to: id) }
        XCTAssertEqual(model.lines, original); XCTAssertEqual(model.notes, notes); XCTAssertEqual(model.receivedAt, date)
        held.resolve(PRAccessFixture.envelope()); let result = await task.value; XCTAssertNotNil(result)
    }
    func testCreateRetryPreservesRequestQuantitiesAndIdempotency() async throws {
        let repo = PRAccessRepository(); let model = form(repo, editing: false); repo.writeError = .transport("offline")
        _ = await model.save(); repo.writeError = nil; let result = await model.save()
        XCTAssertNotNil(result); XCTAssertEqual(repo.createKeys.count, 2); XCTAssertEqual(repo.createKeys.first, repo.createKeys.last)
        let request = try XCTUnwrap(repo.writeRequests.last)
        XCTAssertNil(request.expectedVersion); XCTAssertEqual(request.purchaseOrderId, "po"); XCTAssertEqual(request.warehouseId, "warehouse")
        XCTAssertEqual(request.lines.first?.receivedQuantity, "3"); XCTAssertEqual(request.lines.first?.acceptedQuantity, "2"); XCTAssertEqual(request.lines.first?.rejectedQuantity, "1")
    }
    func testAuthorizedRecoveryPreservesRedactedCostsAndServerQuantities() async throws {
        let repo = PRAccessRepository(); let model = detail(repo); await model.refresh(); model.accessScope.deny()
        repo.row = PRAccessFixture.row(redacted: true); await model.refresh(); let line = try XCTUnwrap(model.purchaseReceipt.lines.first)
        XCTAssertNil(line.unitCost); XCTAssertEqual(line.receivedQuantity.value, "3"); XCTAssertEqual(line.acceptedQuantity, "2"); XCTAssertEqual(line.rejectedQuantity, "1")
        XCTAssertEqual(line.trackedUnits.count, 1); XCTAssertFalse(model.canEdit); XCTAssertTrue(model.hasLoaded)
    }
    func testWrongSupplierIdentityCannotRevealProtectedReference() async {
        let repo = PRAccessRepository(); let model = detail(repo); repo.orderError = .transport("offline")
        repo.supplierHandler = { PRAccessFixture.supplierEnvelope(id: "other") }; await model.refresh()
        XCTAssertTrue(model.hasLoaded); XCTAssertNil(model.supplierName); XCTAssertNil(model.purchaseOrder); XCTAssertNotNil(model.referenceWarning)
    }
    func testMissingModuleOrPermissionsPreventReadsAndWrites() async {
        let repo = PRAccessRepository()
        for modules in [Set<ModuleCode>(), Set([ModuleCode.modulePurchases])] {
            let directory = BusinessPurchaseReceiptsViewModel(organizationId: "org", activeModules: modules, effectivePermissions: [], repository: repo)
            let card = BusinessPurchaseReceiptDetailViewModel(organizationId: "org", activeModules: modules, effectivePermissions: [], purchaseReceipt: PRAccessFixture.row(), repository: repo)
            let editor = BusinessPurchaseReceiptFormViewModel(organizationId: "org", branchId: "branch", activeModules: modules, effectivePermissions: [], purchaseOrder: PRAccessFixture.order(), repository: repo)
            await directory.refresh(); await card.refresh(); _ = await card.perform(action: .confirm); _ = await editor.save()
            XCTAssertFalse(directory.hasLoaded); XCTAssertFalse(card.hasLoaded); XCTAssertFalse(editor.canSave)
        }
        XCTAssertTrue(repo.calls.isEmpty)
    }
}

@MainActor
private enum PRAccessFixture {
    static func row(id: String = "receipt", branch: String = "branch", supplier: String = "sup", order: String = "po",
                    warehouse: String = "warehouse", status: BusinessPurchaseReceiptStatus = .draft, redacted: Bool = false) -> BusinessProcurementPurchaseReceiptResponse {
        let line = BusinessProcurementPurchaseReceiptLineResponse(id: "receipt-line", purchaseOrderLineId: "line", kind: "STOCK_ITEM", catalogItemId: "item", itemSnapshot: nil,
            receivedQuantity: .init(value: "3", unitCode: "unit", allowsDecimal: false), acceptedQuantity: "2", rejectedQuantity: "1", unitCode: "unit",
            unitCost: redacted ? nil : .init(amount: "10.00", currency: "USD"), warehouseId: warehouse,
            trackedUnits: [.init(trackingType: "SERIAL", trackingValue: "SN-PRIVATE", notes: nil)], inventoryMovementId: nil, notes: "Línea privada")
        return .init(id: id, branchId: branch, supplierId: supplier, purchaseOrderId: order, receiptNumber: "RC-001", status: status, warehouseId: warehouse,
            receivedAt: "2026-09-11T12:00:00Z", lines: [line], inventoryMovementIds: [], attachmentIds: ["attachment"], notes: "Notas privadas",
            createdAt: "2026-09-11T12:00:00Z", createdBy: "user", updatedAt: "2026-09-11T12:00:00Z", updatedBy: "user",
            confirmedAt: nil, confirmedBy: nil, cancelledAt: nil, cancelledBy: nil, cancellationReason: nil, version: 7)
    }
    static func envelope(_ row: BusinessProcurementPurchaseReceiptResponse? = nil) -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        .init(data: row ?? Self.row(), meta: .init(requestId: nil, idempotencyReplayed: false))
    }
    static func page(_ row: BusinessProcurementPurchaseReceiptResponse? = nil) -> BusinessProcurementPurchaseReceiptListResponse {
        .init(purchaseReceipts: [row ?? Self.row()], nextCursor: "next", hasMore: true)
    }
    static func supplierEnvelope(id: String = "sup") -> BusinessProcurementSupplierEnvelopeResponse {
        let row = BusinessProcurementSupplierResponse(id: id, legalName: "Proveedor privado", tradeName: nil, identificationType: nil, identificationNumber: nil,
            email: nil, phone: nil, address: nil, categories: [], contacts: nil, paymentTerms: .init(mode: "IMMEDIATE", netDays: nil, label: nil, notes: nil),
            defaultCurrency: "USD", status: .active, notes: nil, createdAt: "2026-09-01", createdBy: "user", updatedAt: "2026-09-11", updatedBy: "user", version: 1)
        return .init(data: row, meta: .init(requestId: nil, idempotencyReplayed: false))
    }
    static func order(id: String = "po", branch: String = "branch", supplier: String = "sup", currency: String = "USD",
                    status: BusinessPurchaseOrderStatus = .sent, version: Int64 = 7, redacted: Bool = false) -> BusinessProcurementPurchaseOrderResponse {
        let money = BusinessProcurementMoneyResponse(amount: "10.00", currency: currency)
        let zero = BusinessProcurementMoneyResponse(amount: "0.00", currency: currency)
        let terms = BusinessProcurementPaymentTermsResponse(mode: "NET_DAYS", netDays: 30, label: "Crédito", notes: nil)
        let line = BusinessProcurementPurchaseOrderLineResponse(id: "line", kind: "STOCK_ITEM", catalogItemId: "item", catalogItemSnapshot: nil,
            descriptionSnapshot: "Producto privado", orderedQuantity: .init(value: "5", unitCode: "unit", allowsDecimal: false), receivedQuantity: "2",
            unitCost: redacted ? nil : money, discountAmount: redacted ? nil : zero, priceTaxMode: "TAX_EXCLUSIVE", taxProfileId: "tax", taxProfileVersion: 1,
            taxes: nil, grossAmount: redacted ? nil : money, netAmount: redacted ? nil : money, taxAmount: redacted ? nil : zero,
            lineTotal: redacted ? nil : money, targetWarehouseId: "warehouse", notes: "Nota privada")
        return .init(id: id, branchId: branch, supplierId: supplier, orderNumber: "OC-001", status: status, currency: currency, lines: [line],
            subtotal: redacted ? nil : money, discountTotal: redacted ? nil : zero, taxTotal: redacted ? nil : zero, total: redacted ? nil : money,
            expectedDate: "2026-09-30", supplierSnapshot: .init(supplierId: supplier, legalName: "Proveedor privado", tradeName: nil,
                identificationType: nil, identificationNumber: nil, paymentTerms: terms, defaultCurrency: currency), paymentTermsSnapshot: terms,
            notes: "Nota privada", attachmentIds: ["attachment"], createdAt: "2026-09-01", createdBy: "user", updatedAt: "2026-09-11", updatedBy: "user",
            sentAt: nil, sentBy: nil, closedAt: nil, closedBy: nil, closeReason: nil, cancelledAt: nil, cancelledBy: nil, cancellationReason: nil, version: version)
    }
    static func orderEnvelope(_ row: BusinessProcurementPurchaseOrderResponse? = nil) -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        .init(data: row ?? Self.order(), meta: .init(requestId: nil, idempotencyReplayed: false))
    }
}

@MainActor
private final class PRAccessHeld<Value> {
    let entered = XCTestExpectation(description: "Purchase order request suspended")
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
private final class PRAccessRepository: BusinessProcurementRepository {
    var row: BusinessProcurementPurchaseReceiptResponse
    var calls: [String] = []
    var actionKeys: [IdempotencyKey] = []
    var actionVersions: [Int64?] = []
    var createKeys: [IdempotencyKey] = []
    var writeRequests: [BusinessProcurementPurchaseReceiptWriteRequest] = []
    var cursors: [String?] = []
    var listError: APIError?, getError: APIError?, writeError: APIError?, actionError: APIError?, orderError: APIError?, supplierError: APIError?
    var listHandler: (() async throws -> BusinessProcurementPurchaseReceiptListResponse)?
    var getHandler: (() async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse)?
    var writeHandler: (() async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse)?
    var actionHandler: (() async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse)?
    var orderHandler: (() async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse)?
    var supplierHandler: (() async throws -> BusinessProcurementSupplierEnvelopeResponse)?
    init() { row = PRAccessFixture.row() }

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
        return PRAccessFixture.supplierEnvelope()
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
        calls.append("getPurchaseOrder")
        if let error = orderError { throw error }
        if let handler = orderHandler { return try await handler() }
        return PRAccessFixture.orderEnvelope()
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
        calls.append("listPurchaseReceipts")
        cursors.append(filters.cursor)
        if let error = listError { throw error }
        if let handler = listHandler { return try await handler() }
        return PRAccessFixture.page(row)
    }

    func getPurchaseReceipt(
        organizationId: String,
        receiptId: String
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        calls.append("getPurchaseReceipt")
        if let error = getError { throw error }
        if let handler = getHandler { return try await handler() }
        return PRAccessFixture.envelope(row)
    }

    func createPurchaseReceipt(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseReceiptWriteRequest
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        calls.append("createPurchaseReceipt")
        writeRequests.append(request)
        createKeys.append(idempotencyKey)
        if let error = writeError { throw error }
        if let handler = writeHandler { return try await handler() }
        return PRAccessFixture.envelope(row)
    }

    func updatePurchaseReceipt(
        organizationId: String,
        receiptId: String,
        request: BusinessProcurementPurchaseReceiptWriteRequest
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        calls.append("updatePurchaseReceipt")
        writeRequests.append(request)
        if let error = writeError { throw error }
        if let handler = writeHandler { return try await handler() }
        return PRAccessFixture.envelope(row)
    }

    func performPurchaseReceiptAction(
        organizationId: String,
        receiptId: String,
        action: BusinessPurchaseReceiptAction,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseReceiptActionRequest
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        calls.append("performPurchaseReceiptAction")
        actionKeys.append(idempotencyKey); actionVersions.append(request.expectedVersion)
        if let error = actionError { throw error }
        if let handler = actionHandler { return try await handler() }
        return PRAccessFixture.envelope(row)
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
        throw APIError.emptyResponse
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
