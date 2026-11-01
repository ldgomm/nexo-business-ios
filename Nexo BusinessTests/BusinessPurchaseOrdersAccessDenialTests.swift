import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessPurchaseOrdersAccessDenialTests: XCTestCase {
    private let denial = APIError.server(statusCode: 403, code: "scope_denied", message: "Denied", requestId: nil)
    private var denialErrors: [APIError] { [denial, .missingAccessToken, .server(statusCode: 401, code: nil, message: "Expired", requestId: nil)] }
    private var permissions: Set<String> { [BusinessProcurementPermission.purchaseOrdersView, BusinessProcurementPermission.purchaseOrdersCostView,
        BusinessProcurementPermission.purchaseOrdersCreate, BusinessProcurementPermission.purchaseOrdersUpdate, BusinessProcurementPermission.purchaseOrdersSend,
        BusinessProcurementPermission.purchaseOrdersCancel, BusinessProcurementPermission.purchaseOrdersClose, BusinessProcurementPermission.suppliersView] }
    private func list(_ repo: POAccessRepository, scope: BusinessPurchaseOrderAccessScope? = nil) -> BusinessPurchaseOrdersViewModel {
        .init(organizationId: "org", branchId: "branch", activeModules: [.modulePurchases], effectivePermissions: permissions, repository: repo, accessScope: scope)
    }
    private func detail(_ repo: POAccessRepository, scope: BusinessPurchaseOrderAccessScope? = nil) -> BusinessPurchaseOrderDetailViewModel {
        .init(organizationId: "org", activeModules: [.modulePurchases], effectivePermissions: permissions,
            purchaseOrder: POAccessFixture.row(), repository: repo, accessScope: scope)
    }
    private func form(_ repo: POAccessRepository, scope: BusinessPurchaseOrderAccessScope? = nil, editing: Bool = true,
                      catalog: POAccessCatalog? = nil, order: BusinessProcurementPurchaseOrderResponse? = nil) -> BusinessPurchaseOrderFormViewModel {
        let model = BusinessPurchaseOrderFormViewModel(organizationId: "org", branchId: "branch", activityId: "activity", catalogRevision: "revision",
            activeModules: [.modulePurchases], effectivePermissions: permissions, purchaseOrder: editing ? (order ?? POAccessFixture.row()) : nil,
            repository: repo, catalogRepository: catalog ?? POAccessCatalog(), accessScope: scope)
        if !editing { model.selectedSupplierId = "sup"; model.addCatalogItem(POAccessFixture.item()) }
        return model
    }

    func testListDenialsConcealRowsCursorAndMessages() async {
        for error in denialErrors {
            let repo = POAccessRepository(); let model = list(repo); await model.refresh()
            XCTAssertEqual(model.purchaseOrders.count, 1)
            repo.listError = error; await model.refresh()
            XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.purchaseOrders.isEmpty)
            XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.hasMore); XCTAssertNil(model.nextCursor)
            XCTAssertNil(model.infoMessage); XCTAssertFalse(model.canCreate)
        }
    }
    func testPaginationDenialConcealsThePreviousPage() async throws {
        let repo = POAccessRepository(); let model = list(repo); await model.refresh()
        let row = try XCTUnwrap(model.purchaseOrders.first); repo.listError = denial
        await model.loadNextPageIfNeeded(currentOrder: row)
        XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.purchaseOrders.isEmpty); XCTAssertNil(model.nextCursor)
    }
    func testListRecoveryNeedsSuccessfulAuthorizedRead() async {
        let repo = POAccessRepository(); let model = list(repo); repo.listError = denial; await model.refresh()
        repo.listError = .transport("offline"); await model.refresh()
        XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.hasLoaded)
        repo.listError = nil; await model.refresh(); XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied)
    }
    func testListWriteCallbackCannotRecoverDenial() async {
        let repo = POAccessRepository(); let model = list(repo); repo.listError = denial; await model.refresh()
        model.replace(POAccessFixture.row()); XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.purchaseOrders.isEmpty)
    }
    func testListCallbackRequiresReadBeforePublishingFilterMembership() async {
        let repo = POAccessRepository(); let model = list(repo); await model.refresh()
        model.replace(POAccessFixture.row()); XCTAssertTrue(model.purchaseOrders.isEmpty); XCTAssertFalse(model.hasLoaded)
        await model.refresh(); XCTAssertTrue(model.hasLoaded)
    }
    func testFilterEditDiscardsALateListSuccess() async {
        let repo = POAccessRepository(); let model = list(repo); let held = POAccessHeld<BusinessProcurementPurchaseOrderListResponse>()
        repo.listHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        model.query = "otra"; held.resolve(POAccessFixture.page()); await task.value
        XCTAssertTrue(model.purchaseOrders.isEmpty); XCTAssertFalse(model.isLoading)
    }
    func testSupersededListFailureCannotDenyNewResults() async {
        let repo = POAccessRepository(); let model = list(repo); let held = POAccessHeld<BusinessProcurementPurchaseOrderListResponse>()
        repo.listHandler = { try await held.value() }
        let first = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        repo.listHandler = nil; model.query = "otra"; await model.search(); held.fail(denial); await first.value
        XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied); XCTAssertNil(model.errorMessage)
    }
    func testSharedDenialInvalidatesPendingListResponse() async {
        let repo = POAccessRepository(); let model = list(repo); let held = POAccessHeld<BusinessProcurementPurchaseOrderListResponse>()
        repo.listHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        model.accessScope.deny(); held.resolve(POAccessFixture.page()); await task.value
        XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.isLoading); XCTAssertTrue(model.purchaseOrders.isEmpty)
    }
    func testCancelledListCannotPublishItsResult() async {
        let repo = POAccessRepository(); let model = list(repo); let held = POAccessHeld<BusinessProcurementPurchaseOrderListResponse>()
        repo.listHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(POAccessFixture.page()); await task.value
        XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.isLoading)
    }
    func testAnotherOrganizationCannotReuseScopeForReadOrWrite() async {
        let repo = POAccessRepository(); let wrong = BusinessPurchaseOrderAccessScope(organizationId: "other")
        let directory = list(repo, scope: wrong); let card = detail(repo, scope: wrong); let editor = form(repo, scope: wrong)
        await directory.refresh(); await card.refresh(); await editor.loadReferenceDataIfNeeded(); _ = await editor.save()
        XCTAssertTrue(repo.calls.isEmpty); XCTAssertFalse(directory.hasLoaded); XCTAssertFalse(card.hasLoaded); XCTAssertFalse(editor.canSave)
    }
    func testDateAndStatusChangesConcealOldRowsBeforeSearch() async {
        let repo = POAccessRepository(); let model = list(repo)
        await model.refresh(); model.expectedFrom = "2026-09-01"; XCTAssertTrue(model.purchaseOrders.isEmpty)
        await model.refresh(); model.expectedTo = "2026-09-30"; XCTAssertTrue(model.purchaseOrders.isEmpty)
        await model.refresh(); model.statusFilter = .draft; XCTAssertTrue(model.purchaseOrders.isEmpty)
    }
    func testListRejectsAnotherBranchAndSupplier() async {
        let repo = POAccessRepository(); let model = BusinessPurchaseOrdersViewModel(organizationId: "org", branchId: "branch", supplierId: "sup",
            activeModules: [.modulePurchases], effectivePermissions: permissions, repository: repo)
        for wrong in [POAccessFixture.row(branch: "other"), POAccessFixture.row(supplier: "other")] {
            repo.listHandler = { POAccessFixture.page(row: wrong) }; await model.refresh()
            XCTAssertFalse(model.hasLoaded); XCTAssertTrue(model.purchaseOrders.isEmpty); XCTAssertNotNil(model.errorMessage)
        }
    }
    func testDetailSeedIsHiddenUntilAnAuthorizedRead() async {
        let repo = POAccessRepository(); let model = detail(repo)
        XCTAssertNil(model.authorizedPurchaseOrder); XCTAssertTrue(model.purchaseOrder.lines.isEmpty); XCTAssertNil(model.purchaseOrder.total)
        XCTAssertFalse(model.hasAvailableActions)
        await model.refresh(); XCTAssertEqual(model.authorizedPurchaseOrder?.id, "po"); XCTAssertEqual(model.purchaseOrder.lines.count, 1)
    }
    func testDetailDenialsConcealIdentityCostsEvidenceAndActions() async {
        for error in denialErrors {
            let repo = POAccessRepository(); let model = detail(repo); await model.refresh()
            repo.getError = error; await model.refresh()
            XCTAssertNil(model.authorizedPurchaseOrder); XCTAssertTrue(model.purchaseOrder.id.isEmpty); XCTAssertTrue(model.purchaseOrder.lines.isEmpty)
            XCTAssertNil(model.purchaseOrder.total); XCTAssertTrue(model.purchaseOrder.attachmentIds.isEmpty); XCTAssertNil(model.infoMessage)
            XCTAssertFalse(model.canSend); XCTAssertFalse(model.canCancel); XCTAssertFalse(model.canEdit)
        }
    }
    func testDetailDenialPropagatesToListAndOpenForm() async {
        let repo = POAccessRepository(); let scope = BusinessPurchaseOrderAccessScope(organizationId: "org")
        let directory = list(repo, scope: scope); let editor = form(repo, scope: scope); let card = detail(repo, scope: scope)
        await directory.refresh(); await card.refresh(); repo.getError = denial; await card.refresh()
        XCTAssertTrue(directory.purchaseOrders.isEmpty); XCTAssertFalse(directory.canCreate)
        XCTAssertTrue(editor.lines.isEmpty); XCTAssertTrue(editor.notes.isEmpty); XCTAssertFalse(editor.canSave)
    }
    func testListRecoveryCannotReviveAnOldDetailSnapshot() async {
        let repo = POAccessRepository(); let scope = BusinessPurchaseOrderAccessScope(organizationId: "org")
        let directory = list(repo, scope: scope); let card = detail(repo, scope: scope); await card.refresh()
        scope.deny(); await directory.refresh(); XCTAssertNil(card.authorizedPurchaseOrder); XCTAssertFalse(card.canSend)
        await card.refresh(); XCTAssertNotNil(card.authorizedPurchaseOrder); XCTAssertTrue(card.canSend)
    }
    func testDetailRejectsDifferentIdentifierOrBranchDuringRecovery() async {
        for wrong in [POAccessFixture.row(id: "other"), POAccessFixture.row(branch: "other")] {
            let repo = POAccessRepository(); let model = detail(repo); model.accessScope.deny()
            repo.getHandler = { POAccessFixture.envelope(wrong) }; await model.refresh()
            XCTAssertTrue(model.isAccessDenied); XCTAssertNil(model.authorizedPurchaseOrder)
        }
    }
    func testLateDetailResponseCannotUndoSharedDenial() async {
        let repo = POAccessRepository(); let model = detail(repo); let held = POAccessHeld<BusinessProcurementPurchaseOrderEnvelopeResponse>()
        repo.getHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        model.accessScope.deny(); held.resolve(POAccessFixture.envelope()); await task.value
        XCTAssertNil(model.authorizedPurchaseOrder); XCTAssertFalse(model.isLoading)
    }
    func testSupersededDetailFailureCannotInvalidateNewRead() async {
        let repo = POAccessRepository(); let model = detail(repo); let held = POAccessHeld<BusinessProcurementPurchaseOrderEnvelopeResponse>()
        repo.getHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        repo.getHandler = nil; await model.refresh(); held.fail(denial); await task.value
        XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied)
    }
    func testCancelledDetailReadCannotExposeData() async {
        let repo = POAccessRepository(); let model = detail(repo); let held = POAccessHeld<BusinessProcurementPurchaseOrderEnvelopeResponse>()
        repo.getHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(POAccessFixture.envelope()); await task.value
        XCTAssertNil(model.authorizedPurchaseOrder); XCTAssertFalse(model.isLoading)
    }
    func testActionDenialsConcealSnapshotAndInvalidateParent() async {
        for error in denialErrors {
            let repo = POAccessRepository(); let model = detail(repo); let directory = list(repo, scope: model.accessScope)
            await directory.refresh(); await model.refresh(); repo.actionError = error
            let result = await model.perform(action: .send)
            XCTAssertNil(result); XCTAssertNil(model.authorizedPurchaseOrder); XCTAssertTrue(directory.purchaseOrders.isEmpty)
            XCTAssertFalse(model.isPerformingAction); XCTAssertNil(model.activeAction)
        }
    }
    func testAnActionOrCallbackCannotRecoverDeniedDetail() async {
        let repo = POAccessRepository(); let model = detail(repo); await model.refresh(); repo.actionError = denial
        _ = await model.perform(action: .send); let calls = repo.calls.count
        repo.actionError = nil; model.replace(POAccessFixture.row()); _ = await model.perform(action: .send)
        XCTAssertEqual(repo.calls.count, calls); XCTAssertNil(model.authorizedPurchaseOrder)
        await model.refresh(); let result = await model.perform(action: .send); XCTAssertNotNil(result)
    }
    func testRefreshSupersedesAnInFlightActionResult() async {
        let repo = POAccessRepository(); let model = detail(repo); await model.refresh()
        let held = POAccessHeld<BusinessProcurementPurchaseOrderEnvelopeResponse>(); repo.actionHandler = { try await held.value() }
        let task = Task { await model.perform(action: .send) }; await fulfillment(of: [held.entered], timeout: 2)
        await model.refresh(); held.resolve(POAccessFixture.envelope(POAccessFixture.row(status: .sent, version: 8)))
        let result = await task.value; XCTAssertNil(result); XCTAssertEqual(model.purchaseOrder.status, .draft); XCTAssertNil(model.infoMessage)
    }
    func testLateActionCannotReviveDataAfterSiblingDenialAndRecovery() async {
        let repo = POAccessRepository(); let model = detail(repo); await model.refresh()
        let held = POAccessHeld<BusinessProcurementPurchaseOrderEnvelopeResponse>(); repo.actionHandler = { try await held.value() }
        let task = Task { await model.perform(action: .send) }; await fulfillment(of: [held.entered], timeout: 2)
        model.accessScope.deny(); let directory = list(repo, scope: model.accessScope); await directory.refresh()
        held.resolve(POAccessFixture.envelope()); let result = await task.value
        XCTAssertNil(result); XCTAssertNil(model.authorizedPurchaseOrder); XCTAssertFalse(model.isPerformingAction)
    }
    func testActionRejectsResponseForAnotherOrderOrBranch() async {
        for wrong in [POAccessFixture.row(id: "other"), POAccessFixture.row(branch: "other")] {
            let repo = POAccessRepository(); let model = detail(repo); await model.refresh()
            repo.actionHandler = { POAccessFixture.envelope(wrong) }; let result = await model.perform(action: .send)
            XCTAssertNil(result); XCTAssertNil(model.authorizedPurchaseOrder); XCTAssertNotNil(model.errorMessage)
        }
    }
    func testTransportRetryPreservesActionVersionAndIdempotencyKey() async {
        let repo = POAccessRepository(); let model = detail(repo); await model.refresh()
        repo.actionError = .transport("offline"); _ = await model.perform(action: .send)
        repo.actionError = nil; let result = await model.perform(action: .send)
        XCTAssertNotNil(result); XCTAssertEqual(repo.actionKeys.count, 2); XCTAssertEqual(repo.actionKeys.first, repo.actionKeys.last)
        XCTAssertEqual(repo.actionVersions, [7, 7])
    }
    func testFormWriteDenialsRetireDraftAndConcealSensitiveValues() async {
        for error in denialErrors {
            let repo = POAccessRepository(); let model = form(repo); XCTAssertTrue(model.canSave)
            repo.writeError = error; let result = await model.save()
            XCTAssertNil(result); XCTAssertNil(model.savedPurchaseOrder); XCTAssertTrue(model.lines.isEmpty); XCTAssertTrue(model.notes.isEmpty)
            XCTAssertTrue(model.selectedSupplierId.isEmpty); XCTAssertTrue(model.currency.isEmpty); XCTAssertTrue(model.supplierOptions.isEmpty)
            XCTAssertFalse(model.canSave); XCTAssertNil(model.infoMessage)
        }
    }
    func testMissingPermissionsBlockFormReadsSearchAndWrite() async {
        let repo = POAccessRepository(); let catalog = POAccessCatalog()
        let model = BusinessPurchaseOrderFormViewModel(organizationId: "org", branchId: "branch", activityId: "activity", catalogRevision: "revision",
            activeModules: [.modulePurchases], effectivePermissions: [], repository: repo, catalogRepository: catalog)
        model.catalogQuery = "router"; await model.searchCatalog(); await model.loadReferenceDataIfNeeded(); _ = await model.save()
        XCTAssertTrue(repo.calls.isEmpty); XCTAssertEqual(catalog.calls, 0); XCTAssertFalse(model.canSave)
    }
    func testInvalidatedFormNeverRevivesWhenListRecovers() async {
        let repo = POAccessRepository(); let model = form(repo); let scope = model.accessScope
        scope.deny(); let directory = list(repo, scope: scope); await directory.refresh()
        model.notes = "stale"; model.addCatalogItem(POAccessFixture.item()); let result = await model.save()
        XCTAssertNil(result); XCTAssertTrue(model.lines.isEmpty); XCTAssertTrue(model.notes.isEmpty); XCTAssertFalse(model.hasCurrentAccess)
        let replacement = form(repo, scope: scope); XCTAssertTrue(replacement.canSave)
    }
    func testLateUpdateCannotPublishAfterSharedRecovery() async {
        let repo = POAccessRepository(); let model = form(repo); let held = POAccessHeld<BusinessProcurementPurchaseOrderEnvelopeResponse>()
        repo.writeHandler = { try await held.value() }; let task = Task { await model.save() }
        await fulfillment(of: [held.entered], timeout: 2); model.accessScope.deny()
        let directory = list(repo, scope: model.accessScope); await directory.refresh(); held.resolve(POAccessFixture.envelope())
        let result = await task.value; XCTAssertNil(result); XCTAssertNil(model.savedPurchaseOrder); XCTAssertFalse(model.canSave)
    }
    func testClosedCreateFormRejectsLateAcknowledgement() async {
        let repo = POAccessRepository(); let model = form(repo, editing: false); let held = POAccessHeld<BusinessProcurementPurchaseOrderEnvelopeResponse>()
        repo.writeHandler = { try await held.value() }; let task = Task { await model.save() }
        await fulfillment(of: [held.entered], timeout: 2); model.concealDraft(); held.resolve(POAccessFixture.envelope())
        let result = await task.value; XCTAssertNil(result); XCTAssertNil(model.savedPurchaseOrder); XCTAssertTrue(model.lines.isEmpty)
    }
    func testWriteAcknowledgementMustMatchRequestedContext() async {
        for wrong in [POAccessFixture.row(id: "other"), POAccessFixture.row(branch: "other"), POAccessFixture.row(supplier: "other"), POAccessFixture.row(currency: "EUR")] {
            let repo = POAccessRepository(); let model = form(repo); repo.writeHandler = { POAccessFixture.envelope(wrong) }
            let result = await model.save(); XCTAssertNil(result); XCTAssertNil(model.savedPurchaseOrder); XCTAssertNotNil(model.errorMessage)
        }
    }
    func testSupplierLookupDenialsRetireAnOpenOrderForm() async {
        for error in denialErrors {
            let repo = POAccessRepository(); let model = form(repo); repo.suppliersError = error; await model.loadReferenceDataIfNeeded()
            XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.supplierOptions.isEmpty); XCTAssertTrue(model.lines.isEmpty); XCTAssertFalse(model.canSave)
        }
    }
    func testCatalogDenialsConcealDraftAndInvalidateOrderScope() async {
        for error in denialErrors {
            let repo = POAccessRepository(); let catalog = POAccessCatalog(); let model = form(repo, catalog: catalog)
            catalog.error = error; model.catalogQuery = "router"; await model.searchCatalog()
            XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.catalogResults.isEmpty); XCTAssertTrue(model.lines.isEmpty); XCTAssertFalse(model.canSave)
        }
    }
    func testSupplierLookupCannotPublishAfterSharedDenial() async {
        let repo = POAccessRepository(); let model = form(repo); let held = POAccessHeld<BusinessProcurementSupplierListResponse>()
        repo.suppliersHandler = { try await held.value() }; let task = Task { await model.loadReferenceDataIfNeeded() }
        await fulfillment(of: [held.entered], timeout: 2); model.accessScope.deny(); held.resolve(POAccessFixture.suppliers()); await task.value
        XCTAssertTrue(model.supplierOptions.isEmpty); XCTAssertTrue(model.currency.isEmpty)
    }
    func testCatalogQueryChangeDiscardsAnOldSearchResult() async {
        let repo = POAccessRepository(); let catalog = POAccessCatalog(); let model = form(repo, catalog: catalog)
        let held = POAccessHeld<CatalogSearchResponse>(); catalog.handler = { try await held.value() }; model.catalogQuery = "router"
        let task = Task { await model.searchCatalog() }; await fulfillment(of: [held.entered], timeout: 2)
        model.catalogQuery = "otro"; held.resolve(POAccessFixture.catalog()); await task.value
        XCTAssertTrue(model.catalogResults.isEmpty); XCTAssertFalse(model.isSearchingCatalog)
    }
    func testOldCatalogFailureCannotInvalidateNewSearch() async {
        let repo = POAccessRepository(); let catalog = POAccessCatalog(); let model = form(repo, catalog: catalog)
        let held = POAccessHeld<CatalogSearchResponse>(); catalog.handler = { try await held.value() }; model.catalogQuery = "router"
        let task = Task { await model.searchCatalog() }; await fulfillment(of: [held.entered], timeout: 2)
        catalog.handler = nil; model.catalogQuery = "nuevo"; await model.searchCatalog(); held.fail(denial); await task.value
        XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.catalogResults.count, 1); XCTAssertTrue(model.canSave)
    }
    func testCancelledSaveCannotPublishSuccess() async {
        let repo = POAccessRepository(); let model = form(repo); let held = POAccessHeld<BusinessProcurementPurchaseOrderEnvelopeResponse>()
        repo.writeHandler = { try await held.value() }; let task = Task { await model.save() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel(); held.resolve(POAccessFixture.envelope())
        let result = await task.value; XCTAssertNil(result); XCTAssertNil(model.savedPurchaseOrder); XCTAssertFalse(model.isSaving)
    }
    func testRedactedOrderCannotBeEditedEvenWithCostPermission() async {
        let repo = POAccessRepository(); let model = form(repo, order: POAccessFixture.row(redacted: true))
        let result = await model.save(); XCTAssertNil(result); XCTAssertFalse(model.canSave); XCTAssertTrue(repo.calls.isEmpty)
    }
    func testDetailRecoveryPreservesBackendCostRedaction() async {
        let repo = POAccessRepository(); let model = detail(repo); await model.refresh(); model.accessScope.deny()
        repo.row = POAccessFixture.row(redacted: true); await model.refresh()
        XCTAssertTrue(model.hasLoaded); XCTAssertEqual(model.purchaseOrder.lines.count, 1)
        XCTAssertNil(model.purchaseOrder.total); XCTAssertNil(model.purchaseOrder.lines.first?.unitCost); XCTAssertFalse(model.canEdit)
    }
}

@MainActor
private enum POAccessFixture {
    static func row(id: String = "po", branch: String = "branch", supplier: String = "sup", currency: String = "USD",
                    status: BusinessPurchaseOrderStatus = .draft, version: Int64 = 7, redacted: Bool = false) -> BusinessProcurementPurchaseOrderResponse {
        let money = BusinessProcurementMoneyResponse(amount: "10.00", currency: currency)
        let zero = BusinessProcurementMoneyResponse(amount: "0.00", currency: currency)
        let terms = BusinessProcurementPaymentTermsResponse(mode: "NET_DAYS", netDays: 30, label: "Crédito", notes: nil)
        let line = BusinessProcurementPurchaseOrderLineResponse(id: "line", kind: "STOCK_ITEM", catalogItemId: "item", catalogItemSnapshot: nil,
            descriptionSnapshot: "Producto privado", orderedQuantity: .init(value: "1", unitCode: "unit", allowsDecimal: false), receivedQuantity: "0",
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
    static func envelope(_ row: BusinessProcurementPurchaseOrderResponse? = nil) -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        .init(data: row ?? Self.row(), meta: .init(requestId: nil, idempotencyReplayed: false))
    }
    static func page(row: BusinessProcurementPurchaseOrderResponse? = nil) -> BusinessProcurementPurchaseOrderListResponse {
        .init(purchaseOrders: [row ?? Self.row()], nextCursor: "next", hasMore: true)
    }
    static func suppliers() -> BusinessProcurementSupplierListResponse {
        let row = BusinessProcurementSupplierResponse(id: "sup", legalName: "Proveedor", tradeName: nil, identificationType: nil, identificationNumber: nil,
            email: nil, phone: nil, address: nil, categories: [], contacts: nil, paymentTerms: .init(mode: "IMMEDIATE", netDays: nil, label: nil, notes: nil),
            defaultCurrency: "USD", status: .active, notes: nil, createdAt: "2026-09-01", createdBy: "user", updatedAt: "2026-09-11", updatedBy: "user", version: 1)
        return .init(suppliers: [row], nextCursor: nil, hasMore: false)
    }
    static func item() -> BusinessCatalogItem {
        .init(id: "item", name: "Producto privado", displayName: "Producto privado", sku: "SKU", type: "PRODUCT", status: "ACTIVE",
            unit: .init(code: "unit", name: "Unidad", allowsDecimal: false), cost: .init(amount: "10.00", currency: "USD"), taxProfileId: "tax",
            tracksInventory: true, hasStockProfile: true, allowsDecimalQuantity: false)
    }
    static func catalog() -> CatalogSearchResponse { .init(items: [item()], catalogRevision: "revision") }
}

@MainActor
private final class POAccessHeld<Value> {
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
private final class POAccessCatalog: CatalogRepository {
    var error: APIError?
    var calls = 0
    var handler: (() async throws -> CatalogSearchResponse)?
    func search(organizationId: String, branchId: String, activityId: String, catalogRevision: String, query: String, limit: Int) async throws -> CatalogSearchResponse {
        calls += 1
        if let error { throw error }
        if let handler { return try await handler() }
        return POAccessFixture.catalog()
    }
}

@MainActor
private final class POAccessRepository: BusinessProcurementRepository {
    var row: BusinessProcurementPurchaseOrderResponse
    var calls: [String] = []
    var actionKeys: [IdempotencyKey] = []
    var actionVersions: [Int64?] = []
    var listError: APIError?, getError: APIError?, writeError: APIError?, actionError: APIError?, suppliersError: APIError?
    var listHandler: (() async throws -> BusinessProcurementPurchaseOrderListResponse)?
    var getHandler: (() async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse)?
    var writeHandler: (() async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse)?
    var actionHandler: (() async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse)?
    var suppliersHandler: (() async throws -> BusinessProcurementSupplierListResponse)?
    init() { row = POAccessFixture.row() }

    func listSuppliers(
        organizationId: String,
        filters: BusinessProcurementSupplierFilters
    ) async throws -> BusinessProcurementSupplierListResponse {
        calls.append("listSuppliers")
        if let error = suppliersError { throw error }
        if let handler = suppliersHandler { return try await handler() }
        return POAccessFixture.suppliers()
    }

    func getSupplier(
        organizationId: String,
        supplierId: String
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        throw APIError.emptyResponse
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
        calls.append("listPurchaseOrders")
        if let error = listError { throw error }
        if let handler = listHandler { return try await handler() }
        return POAccessFixture.page(row: row)
    }

    func getPurchaseOrder(
        organizationId: String,
        orderId: String
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        calls.append("getPurchaseOrder")
        if let error = getError { throw error }
        if let handler = getHandler { return try await handler() }
        return POAccessFixture.envelope(row)
    }

    func createPurchaseOrder(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseOrderWriteRequest
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        calls.append("createPurchaseOrder")
        if let error = writeError { throw error }
        if let handler = writeHandler { return try await handler() }
        return POAccessFixture.envelope(row)
    }

    func updatePurchaseOrder(
        organizationId: String,
        orderId: String,
        request: BusinessProcurementPurchaseOrderWriteRequest
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        calls.append("updatePurchaseOrder")
        if let error = writeError { throw error }
        if let handler = writeHandler { return try await handler() }
        return POAccessFixture.envelope(row)
    }

    func performPurchaseOrderAction(
        organizationId: String,
        orderId: String,
        action: BusinessPurchaseOrderAction,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseOrderActionRequest
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        calls.append("performPurchaseOrderAction")
        actionKeys.append(idempotencyKey); actionVersions.append(request.expectedVersion)
        if let error = actionError { throw error }
        if let handler = actionHandler { return try await handler() }
        return POAccessFixture.envelope(row)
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
