import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSuppliersAccessDenialTests: XCTestCase {
    private let denial = APIError.server(statusCode: 403, code: "scope_denied", message: "Denied", requestId: nil)
    private var permissions: Set<String> { [BusinessProcurementPermission.suppliersView, BusinessProcurementPermission.suppliersCreate,
        BusinessProcurementPermission.suppliersUpdate, BusinessProcurementPermission.suppliersSensitiveView,
        BusinessProcurementPermission.supplierStatementsView, BusinessProcurementPermission.supplierStatementsExport] }
    private func list(_ repo: SupplierAccessRepository, scope: BusinessSupplierAccessScope? = nil) -> BusinessSuppliersViewModel {
        BusinessSuppliersViewModel(organizationId: "org", activeModules: [.modulePurchases], effectivePermissions: permissions, repository: repo, accessScope: scope)
    }
    private func detail(_ repo: SupplierAccessRepository, scope: BusinessSupplierAccessScope? = nil) -> BusinessSupplierDetailViewModel {
        BusinessSupplierDetailViewModel(organizationId: "org", activeModules: [.modulePurchases], effectivePermissions: permissions,
            supplier: SupplierAccessFixture.row(), repository: repo, accessScope: scope)
    }
    private func form(_ repo: SupplierAccessRepository, scope: BusinessSupplierAccessScope? = nil, editing: Bool = true) -> BusinessSupplierFormViewModel {
        BusinessSupplierFormViewModel(organizationId: "org", activeModules: [.modulePurchases], effectivePermissions: permissions,
            supplier: editing ? SupplierAccessFixture.row() : nil, repository: repo, accessScope: scope)
    }
    private func statement(_ repo: SupplierAccessRepository, scope: BusinessSupplierAccessScope? = nil) -> BusinessSupplierStatementViewModel {
        BusinessSupplierStatementViewModel(organizationId: "org", branchId: "branch", supplierId: "sup", supplierName: "Proveedor privado",
            activeModules: [.modulePurchases], effectivePermissions: permissions, repository: repo, accessScope: scope)
    }

    func testListDenialsConcealRowsCursorAndMessage() async {
        for error in [denial, APIError.missingAccessToken, APIError.server(statusCode: 401, code: nil, message: "Expired", requestId: nil)] {
            let repo = SupplierAccessRepository(); let model = list(repo)
            await model.refresh(); XCTAssertEqual(model.suppliers.count, 1)
            repo.listError = error; await model.refresh()
            XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.suppliers.isEmpty)
            XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.hasMore); XCTAssertNil(model.nextCursor)
            XCTAssertNil(model.infoMessage); XCTAssertFalse(model.canCreate)
        }
    }
    func testPaginationDenialHidesAnAlreadyAuthorizedPage() async throws {
        let repo = SupplierAccessRepository(); let model = list(repo); await model.refresh()
        let row = try XCTUnwrap(model.suppliers.first)
        repo.listError = denial; await model.loadNextPageIfNeeded(currentSupplier: row)
        XCTAssertTrue(model.suppliers.isEmpty); XCTAssertTrue(model.isAccessDenied); XCTAssertNil(model.nextCursor)
    }
    func testListTransportFailureDoesNotRecoverDeniedAccess() async {
        let repo = SupplierAccessRepository(); let model = list(repo)
        repo.listError = denial; await model.refresh()
        repo.listError = .transport("offline"); await model.refresh()
        XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.suppliers.isEmpty)
        repo.listError = nil; await model.refresh()
        XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.suppliers.count, 1)
    }
    func testListCallbackCannotRecoverDeniedAccess() async {
        let repo = SupplierAccessRepository(); let model = list(repo)
        repo.listError = denial; await model.refresh(); model.replace(repo.row)
        XCTAssertTrue(model.suppliers.isEmpty); XCTAssertTrue(model.isAccessDenied)
    }
    func testListWriteCallbackRequiresNewReadForFilterMembership() async {
        let repo = SupplierAccessRepository(); let model = list(repo); await model.refresh()
        model.replace(repo.row)
        XCTAssertTrue(model.suppliers.isEmpty); XCTAssertFalse(model.hasLoaded)
        await model.refresh(); XCTAssertTrue(model.hasLoaded)
    }
    func testListLateSuccessAfterQueryChangeIsDiscarded() async {
        let repo = SupplierAccessRepository(); let model = list(repo)
        let held = SupplierAccessHeld<BusinessProcurementSupplierListResponse>()
        repo.listHandler = { try await held.value() }
        let task = Task { await model.search() }; await fulfillment(of: [held.entered], timeout: 2)
        model.query = "otro"; held.resolve(SupplierAccessFixture.page()); await task.value
        XCTAssertTrue(model.suppliers.isEmpty); XCTAssertFalse(model.hasLoaded); XCTAssertFalse(model.isLoading)
    }
    func testSupersededListFailureCannotDenyANewerRead() async {
        let repo = SupplierAccessRepository(); let model = list(repo)
        let held = SupplierAccessHeld<BusinessProcurementSupplierListResponse>()
        repo.listHandler = { try await held.value() }
        let first = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        repo.listHandler = nil; model.category = "nueva"; await model.search()
        held.fail(denial); await first.value
        XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.suppliers.count, 1)
    }
    func testOldListRequestCannotUndoSharedDenial() async {
        let repo = SupplierAccessRepository(); let model = list(repo)
        let held = SupplierAccessHeld<BusinessProcurementSupplierListResponse>(); repo.listHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        model.accessScope.deny(); held.resolve(SupplierAccessFixture.page()); await task.value
        XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.suppliers.isEmpty)
    }
    func testListCancellationDoesNotPublishAuthorizedRows() async {
        let repo = SupplierAccessRepository(); let model = list(repo)
        let held = SupplierAccessHeld<BusinessProcurementSupplierListResponse>(); repo.listHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(SupplierAccessFixture.page()); await task.value
        XCTAssertTrue(model.suppliers.isEmpty); XCTAssertFalse(model.isLoading)
    }
    func testSharedScopeCannotBeReusedForAnotherOrganization() async {
        let repo = SupplierAccessRepository(); let wrong = BusinessSupplierAccessScope(organizationId: "other")
        let directory = list(repo, scope: wrong); let card = detail(repo, scope: wrong)
        let editor = form(repo, scope: wrong); let ledger = statement(repo, scope: wrong)
        await directory.refresh(); await card.refresh(); let saved = await editor.save(); await ledger.refresh(); await ledger.exportCSV()
        XCTAssertTrue(repo.calls.isEmpty); XCTAssertNil(saved); XCTAssertNil(card.authorizedSupplier)
        XCTAssertTrue(editor.legalName.isEmpty); XCTAssertNil(ledger.downloadedCSVFile)
    }
    func testDetailSeedRemainsHiddenUntilItsOwnRead() async {
        let repo = SupplierAccessRepository(); let model = detail(repo)
        XCTAssertNil(model.authorizedSupplier); XCTAssertTrue(model.supplier.id.isEmpty)
        XCTAssertNil(model.supplier.identificationNumber); XCTAssertFalse(model.canEdit)
        await model.refresh(); XCTAssertEqual(model.authorizedSupplier?.id, "sup"); XCTAssertTrue(model.canEdit)
    }
    func testDetailDenialConcealsSensitiveSnapshotAndOriginList() async {
        let repo = SupplierAccessRepository(); let directory = list(repo); await directory.refresh()
        let card = detail(repo, scope: directory.accessScope); await card.refresh()
        repo.getError = denial; await card.refresh()
        XCTAssertNil(card.authorizedSupplier); XCTAssertNil(card.supplier.contacts); XCTAssertFalse(card.canEdit)
        XCTAssertTrue(directory.suppliers.isEmpty); XCTAssertNil(directory.nextCursor); XCTAssertFalse(directory.hasLoaded)
    }
    func testDetailRejectsMismatchedSupplierIdentity() async {
        let repo = SupplierAccessRepository(); let model = detail(repo)
        repo.row = SupplierAccessFixture.row(id: "different"); await model.refresh()
        XCTAssertNil(model.authorizedSupplier); XCTAssertNotNil(model.errorMessage)
    }
    func testDetailCallbackCannotReplaceARequiredAuthorizedRead() async {
        let repo = SupplierAccessRepository(); let model = detail(repo)
        model.replace(repo.row); XCTAssertNil(model.authorizedSupplier)
        await model.refresh(); model.replace(repo.row); XCTAssertNil(model.authorizedSupplier)
        await model.refresh(); XCTAssertEqual(model.authorizedSupplier?.id, "sup")
    }
    func testDetailRecoveryDoesNotReviveOldDirectoryRows() async {
        let repo = SupplierAccessRepository(); let directory = list(repo); await directory.refresh()
        let card = detail(repo, scope: directory.accessScope); repo.getError = denial; await card.refresh()
        repo.getError = nil; await card.refresh()
        XCTAssertNotNil(card.authorizedSupplier); XCTAssertTrue(directory.suppliers.isEmpty)
        await directory.refresh(); XCTAssertEqual(directory.suppliers.count, 1)
    }
    func testDetailLateReadCannotUndoSharedDenial() async {
        let repo = SupplierAccessRepository(); let model = detail(repo)
        let held = SupplierAccessHeld<BusinessProcurementSupplierEnvelopeResponse>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        model.accessScope.deny(); held.resolve(SupplierAccessFixture.envelope()); await task.value
        XCTAssertNil(model.authorizedSupplier); XCTAssertTrue(model.isAccessDenied)
    }
    func testDetailTransportErrorCannotRecoverAfterDenial() async {
        let repo = SupplierAccessRepository(); let model = detail(repo)
        repo.getError = denial; await model.refresh(); repo.getError = .transport("offline"); await model.refresh()
        XCTAssertTrue(model.isAccessDenied); XCTAssertNil(model.authorizedSupplier)
    }
    func testFormDenialClearsDraftSavedSupplierAndSharedReaders() async {
        let repo = SupplierAccessRepository(); let directory = list(repo); await directory.refresh()
        let editor = form(repo, scope: directory.accessScope); XCTAssertFalse(editor.legalName.isEmpty)
        repo.writeError = denial; let result = await editor.save()
        XCTAssertNil(result); XCTAssertNil(editor.savedSupplier); XCTAssertTrue(editor.legalName.isEmpty)
        XCTAssertTrue(editor.contacts.isEmpty); XCTAssertTrue(editor.notes.isEmpty); XCTAssertFalse(editor.canSave)
        XCTAssertTrue(directory.suppliers.isEmpty); XCTAssertTrue(editor.isAccessDenied)
    }
    func testFormOldWriteSuccessCannotSurviveParentDenial() async {
        let repo = SupplierAccessRepository(); let model = form(repo)
        let held = SupplierAccessHeld<BusinessProcurementSupplierEnvelopeResponse>(); repo.writeHandler = { try await held.value() }
        let task = Task { await model.save() }; await fulfillment(of: [held.entered], timeout: 2)
        model.accessScope.deny(); held.resolve(SupplierAccessFixture.envelope()); let result = await task.value
        XCTAssertNil(result); XCTAssertNil(model.savedSupplier); XCTAssertTrue(model.legalName.isEmpty); XCTAssertFalse(model.canSave)
    }
    func testFormRemainsInvalidAfterAnotherModelRecoversScope() async {
        let repo = SupplierAccessRepository(); let directory = list(repo); let editor = form(repo, scope: directory.accessScope)
        directory.accessScope.deny(); await directory.refresh()
        editor.legalName = "No revivir"; let saved = await editor.save()
        XCTAssertNil(saved); XCTAssertTrue(editor.isAccessDenied); XCTAssertTrue(editor.legalName.isEmpty)
        let reopened = form(repo, scope: directory.accessScope); XCTAssertTrue(reopened.canSave)
    }
    func testFormCloseDiscardsPendingSaveAndRetiresDraft() async {
        let repo = SupplierAccessRepository(); let model = form(repo)
        let held = SupplierAccessHeld<BusinessProcurementSupplierEnvelopeResponse>(); repo.writeHandler = { try await held.value() }
        let task = Task { await model.save() }; await fulfillment(of: [held.entered], timeout: 2)
        model.concealDraft(); held.resolve(SupplierAccessFixture.envelope()); let result = await task.value
        XCTAssertNil(result); XCTAssertNil(model.savedSupplier); XCTAssertTrue(model.legalName.isEmpty); XCTAssertFalse(model.canSave)
    }
    func testFormRejectsAnUpdateForAnotherSupplier() async {
        let repo = SupplierAccessRepository(); let model = form(repo)
        repo.row = SupplierAccessFixture.row(id: "other"); let saved = await model.save()
        XCTAssertNil(saved); XCTAssertNil(model.savedSupplier); XCTAssertNotNil(model.errorMessage)
    }
    func testFormVersionConflictDoesNotBecomeAnAccessDenial() async {
        let repo = SupplierAccessRepository(); let model = form(repo)
        repo.writeError = .server(statusCode: 409, code: "procurement_version_conflict", message: "Stale", requestId: nil)
        let saved = await model.save()
        XCTAssertNil(saved); XCTAssertFalse(model.isAccessDenied); XCTAssertFalse(model.legalName.isEmpty)
        XCTAssertTrue(model.errorMessage?.contains("actualiza el detalle") == true)
    }
    func testFormRedactedSnapshotCannotExposeOrSubmitSensitiveFields() async {
        let repo = SupplierAccessRepository()
        let model = BusinessSupplierFormViewModel(organizationId: "org", activeModules: [.modulePurchases], effectivePermissions: permissions,
            supplier: SupplierAccessFixture.row(redacted: true), repository: repo)
        let result = await model.save()
        XCTAssertNil(result); XCTAssertTrue(repo.calls.isEmpty); XCTAssertTrue(model.legalName.isEmpty); XCTAssertFalse(model.hasCurrentAccess)
    }
    func testConcurrentFormSavesIssueOnlyOneWrite() async {
        let repo = SupplierAccessRepository(); let model = form(repo)
        let held = SupplierAccessHeld<BusinessProcurementSupplierEnvelopeResponse>(); repo.writeHandler = { try await held.value() }
        let task = Task { await model.save() }; await fulfillment(of: [held.entered], timeout: 2)
        let second = await model.save(); XCTAssertNil(second)
        held.resolve(SupplierAccessFixture.envelope()); let first = await task.value
        XCTAssertNotNil(first); XCTAssertEqual(repo.calls.filter { $0 == "updateSupplier" }.count, 1)
    }
    func testStatementDenialConcealsBalancesRowsAndCSV() async {
        let repo = SupplierAccessRepository(); let model = statement(repo)
        await model.refresh(); await model.exportCSV(); XCTAssertNotNil(model.downloadedCSVFile)
        repo.statementError = denial; await model.refresh()
        XCTAssertTrue(model.lines.isEmpty); XCTAssertNil(model.openingBalance); XCTAssertNil(model.closingBalance)
        XCTAssertNil(model.statementAsOf); XCTAssertNil(model.statementCurrency); XCTAssertNil(model.nextCursor)
        XCTAssertNil(model.downloadedCSVFile); XCTAssertNil(model.supplierName); XCTAssertTrue(model.isAccessDenied)
    }
    func testStatementCSVRequiresOwnAuthorizedReadAfterDenial() async {
        let repo = SupplierAccessRepository(); let model = statement(repo)
        repo.downloadError = denial; await model.exportCSV(); XCTAssertTrue(model.isAccessDenied)
        repo.downloadError = nil; await model.exportCSV()
        XCTAssertEqual(repo.calls.filter { $0 == "downloadSupplierStatementCSV" }.count, 1)
        repo.statementError = .transport("offline"); await model.refresh(); await model.exportCSV()
        XCTAssertNil(model.downloadedCSVFile); XCTAssertTrue(model.isAccessDenied)
        repo.statementError = nil; await model.refresh(); XCTAssertNil(model.downloadedCSVFile)
        await model.exportCSV(); XCTAssertNotNil(model.downloadedCSVFile)
    }
    func testOtherReaderRecoveryCannotReviveOldStatementOrDownload() async {
        let repo = SupplierAccessRepository(); let directory = list(repo); let ledger = statement(repo, scope: directory.accessScope)
        await ledger.refresh(); await ledger.exportCSV(); directory.accessScope.deny(); await directory.refresh()
        XCTAssertTrue(ledger.lines.isEmpty); XCTAssertNil(ledger.downloadedCSVFile); XCTAssertNil(ledger.supplierName)
        await ledger.exportCSV(); XCTAssertEqual(repo.calls.filter { $0 == "downloadSupplierStatementCSV" }.count, 1)
        await ledger.refresh(); XCTAssertEqual(ledger.lines.count, 1); XCTAssertNil(ledger.supplierName)
    }
    func testStatementFilterChangeHidesBalancesRowsAndSupplierLabelImmediately() async {
        let repo = SupplierAccessRepository(); let model = statement(repo); await model.refresh(); await model.exportCSV()
        model.from = "2026-09-01"
        XCTAssertTrue(model.lines.isEmpty); XCTAssertNil(model.openingBalance); XCTAssertNil(model.supplierName)
        XCTAssertNil(model.downloadedCSVFile); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.nextCursor)
    }
    func testStatementLateCSVAfterPeriodChangeIsDiscarded() async {
        let repo = SupplierAccessRepository(); let model = statement(repo)
        let held = SupplierAccessHeld<BusinessProcurementDownloadedFile>(); repo.downloadHandler = { try await held.value() }
        let task = Task { await model.exportCSV() }; await fulfillment(of: [held.entered], timeout: 2)
        model.asOf = "2026-09-10"; held.resolve(SupplierAccessFixture.file()); await task.value
        XCTAssertNil(model.downloadedCSVFile); XCTAssertFalse(model.isExportingCSV)
    }
    func testStatementOldCSVFailureCannotInvalidateANewerPeriod() async {
        let repo = SupplierAccessRepository(); let model = statement(repo)
        let held = SupplierAccessHeld<BusinessProcurementDownloadedFile>(); repo.downloadHandler = { try await held.value() }
        let task = Task { await model.exportCSV() }; await fulfillment(of: [held.entered], timeout: 2)
        model.to = "2026-09-10"; await model.refresh(); XCTAssertTrue(model.hasLoaded)
        held.fail(denial); await task.value
        XCTAssertTrue(model.hasLoaded); XCTAssertFalse(model.isAccessDenied)
    }
    func testStatementLateReadAfterCurrencyChangeIsDiscarded() async {
        let repo = SupplierAccessRepository(); let model = statement(repo)
        let held = SupplierAccessHeld<BusinessProcurementSupplierStatementResponse>(); repo.statementHandler = { try await held.value() }
        let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 2)
        model.currency = "EUR"; held.resolve(SupplierAccessFixture.statement()); await task.value
        XCTAssertNil(model.openingBalance); XCTAssertTrue(model.lines.isEmpty); XCTAssertFalse(model.isLoading)
    }
    func testStatementSharedDenialDiscardsPendingCSV() async {
        let repo = SupplierAccessRepository(); let model = statement(repo)
        let held = SupplierAccessHeld<BusinessProcurementDownloadedFile>(); repo.downloadHandler = { try await held.value() }
        let task = Task { await model.exportCSV() }; await fulfillment(of: [held.entered], timeout: 2)
        model.accessScope.deny(); held.resolve(SupplierAccessFixture.file()); await task.value
        XCTAssertNil(model.downloadedCSVFile); XCTAssertTrue(model.isAccessDenied)
    }
    func testStatementDenialPropagatesToDirectoryDetailAndEditor() async {
        let repo = SupplierAccessRepository(); let directory = list(repo); await directory.refresh()
        let card = detail(repo, scope: directory.accessScope); await card.refresh()
        let editor = form(repo, scope: directory.accessScope); let ledger = statement(repo, scope: directory.accessScope)
        repo.statementError = denial; await ledger.refresh()
        XCTAssertTrue(directory.suppliers.isEmpty); XCTAssertNil(card.authorizedSupplier)
        XCTAssertTrue(editor.contacts.isEmpty); XCTAssertFalse(editor.canSave)
    }
    func testStatementPaginationDenialClearsPreviouslyVisibleBalances() async throws {
        let repo = SupplierAccessRepository(); let model = statement(repo); await model.refresh()
        let line = try XCTUnwrap(model.lines.first); repo.statementError = denial
        await model.loadNextPageIfNeeded(currentLine: line)
        XCTAssertNil(model.openingBalance); XCTAssertTrue(model.lines.isEmpty); XCTAssertTrue(model.isAccessDenied)
    }
    func testStatementPaginationCannotMixDifferentCutoffSnapshots() async throws {
        let repo = SupplierAccessRepository(); let model = statement(repo); await model.refresh()
        let line = try XCTUnwrap(model.lines.first)
        repo.statementHandler = { SupplierAccessFixture.statement(asOf: "2026-09-12") }
        await model.loadNextPageIfNeeded(currentLine: line)
        XCTAssertEqual(model.statementAsOf, "2026-09-11"); XCTAssertEqual(model.lines.count, 1); XCTAssertNotNil(model.errorMessage)
    }
    func testStatementRejectsMismatchedSupplierBranchAndCurrency() async {
        for invalid in [SupplierAccessFixture.statement(supplier: "other"), SupplierAccessFixture.statement(branch: "other"), SupplierAccessFixture.statement(currency: "EUR")] {
            let repo = SupplierAccessRepository(); let model = statement(repo); repo.statementHandler = { invalid }
            await model.refresh(); XCTAssertFalse(model.hasLoaded); XCTAssertNil(model.closingBalance)
        }
    }
    func testStatementInvalidCSVDoesNotExposeAFile() async {
        let repo = SupplierAccessRepository(); let model = statement(repo)
        repo.downloadHandler = { BusinessProcurementDownloadedFile(localURL: URL(fileURLWithPath: "/tmp/empty.csv"), fileName: "empty.csv",
            contentType: "text/csv", sizeBytes: 0, responseHeaders: [:]) }
        await model.exportCSV(); XCTAssertNil(model.downloadedCSVFile); XCTAssertNotNil(model.errorMessage)
    }
    func testStatementRetryAfterCSVAuthorizationFailureUsesReadFirst() async {
        let repo = SupplierAccessRepository(); let model = statement(repo)
        repo.downloadError = denial; await model.exportCSV(); repo.downloadError = nil
        await model.retryLastFailure()
        XCTAssertEqual(repo.calls, ["downloadSupplierStatementCSV", "getSupplierStatement"])
        XCTAssertTrue(model.hasLoaded); XCTAssertNil(model.downloadedCSVFile)
    }
    func testStatementCancelledDownloadCannotPublishShareReference() async {
        let repo = SupplierAccessRepository(); let model = statement(repo)
        let held = SupplierAccessHeld<BusinessProcurementDownloadedFile>(); repo.downloadHandler = { try await held.value() }
        let task = Task { await model.exportCSV() }; await fulfillment(of: [held.entered], timeout: 2)
        task.cancel(); held.resolve(SupplierAccessFixture.file()); await task.value
        XCTAssertNil(model.downloadedCSVFile); XCTAssertFalse(model.isExportingCSV)
    }
}

@MainActor
private enum SupplierAccessFixture {
    static func row(id: String = "sup", redacted: Bool = false) -> BusinessProcurementSupplierResponse {
        BusinessProcurementSupplierResponse(id: id, legalName: "Proveedor privado", tradeName: "Nombre privado", identificationType: "RUC",
            identificationNumber: "1790012345001", email: nil, phone: "000", address: "Dirección privada",
            categories: ["hardware"], contacts: redacted ? nil : [BusinessProcurementSupplierContactResponse(id: "contact", name: "Contacto privado",
                role: "Ventas", email: nil, phone: nil, isPrimary: true, notes: "Nota privada")],
            paymentTerms: BusinessProcurementPaymentTermsResponse(mode: "NET_DAYS", netDays: 30, label: "Crédito", notes: "Condiciones privadas"),
            defaultCurrency: "USD", status: .active, notes: "Notas privadas", createdAt: "2026-09-01", createdBy: "usr",
            updatedAt: "2026-09-11", updatedBy: "usr", version: 7)
    }
    static func envelope(row: BusinessProcurementSupplierResponse? = nil) -> BusinessProcurementSupplierEnvelopeResponse {
        .init(data: row ?? Self.row(), meta: .init(requestId: nil, idempotencyReplayed: false))
    }
    static func page() -> BusinessProcurementSupplierListResponse { .init(suppliers: [row()], nextCursor: "next", hasMore: true) }
    static func statement(supplier: String = "sup", branch: String = "branch", currency: String = "USD", asOf: String = "2026-09-11",
                          from: String? = nil, to: String? = nil) -> BusinessProcurementSupplierStatementResponse {
        let balance = BusinessProcurementMoneyResponse(amount: "10.00", currency: currency)
        let line = BusinessProcurementSupplierStatementLineResponse(id: "line", occurredAt: "2026-09-10T12:00:00Z", sourceType: "SUPPLIER_DOCUMENT",
            sourceId: "doc", description: "Documento privado", charge: balance, credit: .init(amount: "0.00", currency: currency),
            runningBalance: balance, currency: currency, auditResourceType: "SUPPLIER_DOCUMENT", auditResourceId: "doc")
        return .init(supplierId: supplier, branchId: branch, currency: currency, from: from, to: to, asOf: asOf,
            openingBalance: .init(amount: "0.00", currency: currency), lines: [line],
            closingBalance: balance, nextCursor: "next", hasMore: true)
    }
    static func file() -> BusinessProcurementDownloadedFile {
        .init(localURL: URL(fileURLWithPath: "/tmp/supplier-access-test.csv"), fileName: "statement.csv", contentType: "text/csv", sizeBytes: 12, responseHeaders: [:])
    }
}

@MainActor
private final class SupplierAccessHeld<Value> {
    let entered = XCTestExpectation(description: "Supplier request suspended")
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
private final class SupplierAccessRepository: BusinessProcurementRepository {
    var row: BusinessProcurementSupplierResponse
    var calls: [String] = []
    var listError: APIError?, getError: APIError?, writeError: APIError?, statementError: APIError?, downloadError: APIError?
    var listHandler: (() async throws -> BusinessProcurementSupplierListResponse)?
    var getHandler: (() async throws -> BusinessProcurementSupplierEnvelopeResponse)?
    var writeHandler: (() async throws -> BusinessProcurementSupplierEnvelopeResponse)?
    var statementHandler: (() async throws -> BusinessProcurementSupplierStatementResponse)?
    var downloadHandler: (() async throws -> BusinessProcurementDownloadedFile)?
    init() { row = SupplierAccessFixture.row() }

    func listSuppliers(
        organizationId: String,
        filters: BusinessProcurementSupplierFilters
    ) async throws -> BusinessProcurementSupplierListResponse {
        calls.append("listSuppliers")
        if let error = listError { throw error }
        if let handler = listHandler { return try await handler() }
        return SupplierAccessFixture.page()
    }

    func getSupplier(
        organizationId: String,
        supplierId: String
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        calls.append("getSupplier")
        if let error = getError { throw error }
        if let handler = getHandler { return try await handler() }
        return SupplierAccessFixture.envelope(row: row)
    }

    func createSupplier(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierWriteRequest
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        calls.append("createSupplier")
        if let error = writeError { throw error }
        if let handler = writeHandler { return try await handler() }
        return SupplierAccessFixture.envelope(row: row)
    }

    func updateSupplier(
        organizationId: String,
        supplierId: String,
        request: BusinessProcurementSupplierWriteRequest
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        calls.append("updateSupplier")
        if let error = writeError { throw error }
        if let handler = writeHandler { return try await handler() }
        return SupplierAccessFixture.envelope(row: row)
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
        calls.append("getSupplierStatement")
        if let error = statementError { throw error }
        if let handler = statementHandler { return try await handler() }
        return SupplierAccessFixture.statement(supplier: supplierId, branch: filters.branchId ?? "branch", currency: filters.currency, asOf: filters.asOf ?? "2026-09-11", from: filters.from, to: filters.to)
    }

    func downloadSupplierStatementCSV(
        organizationId: String,
        supplierId: String,
        filters: BusinessProcurementSupplierStatementFilters
    ) async throws -> BusinessProcurementDownloadedFile {
        calls.append("downloadSupplierStatementCSV")
        if let error = downloadError { throw error }
        if let handler = downloadHandler { return try await handler() }
        return SupplierAccessFixture.file()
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
