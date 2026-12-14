//
//  BusinessSupplierDocumentsViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 15/7/26.
//
import Foundation
import Observation

@MainActor
@Observable
final class BusinessSupplierDocumentAccessScope {
    let organizationId: String
    private var state = BusinessReadAccessState()
    init(organizationId: String) { self.organizationId = organizationId }
    var generation: UInt64 { state.generation }
    var isDenied: Bool { state.isDenied }
    func deny() { state.deny() }
    func acceptRead(_ generation: UInt64) -> Bool { state.acceptRead(generation) }
    func accepts(_ generation: UInt64?) -> Bool {
        guard let generation else { return false }
        return state.acceptsUpdate(generation)
    }
}

struct BusinessSupplierDocumentPresentation: Equatable, Identifiable, Sendable {
    let document: BusinessProcurementSupplierDocumentResponse
    let supplierName: String?

    var id: String { document.id }

    var businessSupplierName: String {
        supplierName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierDocumentNilIfEmpty
            ?? "Proveedor no disponible"
    }
}

@MainActor
@Observable
class BusinessSupplierDocumentsViewModel {
    enum StatusFilter: String, CaseIterable, Identifiable, Sendable {
        case all
        case draft
        case confirming
        case confirmed
        case cancelled

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "Todos"
            case .draft: return "Borradores"
            case .confirming: return "Confirmando"
            case .confirmed: return "Confirmados"
            case .cancelled: return "Cancelados"
            }
        }

        var apiValues: [BusinessSupplierDocumentStatus] {
            switch self {
            case .all: return []
            case .draft: return [.draft]
            case .confirming: return [.confirming]
            case .confirmed: return [.confirmed]
            case .cancelled: return [.cancelled]
            }
        }
    }

    enum DocumentTypeFilter: String, CaseIterable, Identifiable, Sendable {
        case all
        case invoice
        case expense

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "Todos"
            case .invoice: return "Facturas"
            case .expense: return "Gastos"
            }
        }

        var apiValues: [String] {
            switch self {
            case .all: return []
            case .invoice: return ["SUPPLIER_INVOICE"]
            case .expense: return ["EXPENSE"]
            }
        }
    }

    private var stored_supplierDocuments: [BusinessSupplierDocumentPresentation] = []
    private var loading = false
    private var requestGeneration: UInt64?
    var isLoading: Bool { loading && requestGeneration == accessScope.generation }
    private var stored_hasMore = false
    private var stored_nextCursor: String?
    private var stored_hasLoaded = false
    var query = "" { didSet { if oldValue != query { conceal() } } }
    var documentDateFrom = "" { didSet { if oldValue != documentDateFrom { conceal() } } }
    var documentDateTo = "" { didSet { if oldValue != documentDateTo { conceal() } } }
    var dueDateFrom = "" { didSet { if oldValue != dueDateFrom { conceal() } } }
    var dueDateTo = "" { didSet { if oldValue != dueDateTo { conceal() } } }
    var statusFilter: StatusFilter = .all { didSet { if oldValue != statusFilter { conceal() } } }
    var documentTypeFilter: DocumentTypeFilter = .all { didSet { if oldValue != documentTypeFilter { conceal() } } }
    var errorMessage: String?
    private var stored_infoMessage: String?
    var infoMessage: String? {
        get { hasLoaded ? stored_infoMessage : nil }
        set { stored_infoMessage = newValue }
    }
    private var stored_referenceWarning: String?
    var referenceWarning: String? {
        get { hasLoaded ? stored_referenceWarning : nil }
        set { stored_referenceWarning = newValue }
    }

    let organizationId: String
    let branchId: String?
    let supplierId: String?
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository
    let accessScope: BusinessSupplierDocumentAccessScope
    let scopedReadBranchId: String?
    private var scopedVisible = false
    private var scopedContextAvailable = true
    var isScopedRead: Bool { scopedReadBranchId != nil }
    var canOpenDetail: Bool { !isScopedRead && hasLoaded }
    private var readGeneration: UInt64?
    private var requestID: UUID?
    var isAccessDenied: Bool { accessScope.organizationId != organizationId || accessScope.isDenied || (readGeneration.map { $0 != accessScope.generation } ?? false) }
    var hasLoaded: Bool { stored_hasLoaded && canView && (!isScopedRead || (scopedVisible && scopedContextAvailable)) && !isAccessDenied && accessScope.accepts(readGeneration) }
    var supplierDocuments: [BusinessSupplierDocumentPresentation] { hasLoaded ? stored_supplierDocuments : [] }
    var hasMore: Bool { hasLoaded && stored_hasMore }
    var nextCursor: String? { hasLoaded ? stored_nextCursor : nil }
    func conceal() {
        requestID = nil; readGeneration = nil; loading = false; stored_supplierDocuments = []
        stored_hasMore = false; stored_nextCursor = nil; stored_hasLoaded = false
        errorMessage = nil; stored_infoMessage = nil; stored_referenceWarning = nil
    }
    private func isCurrent(_ operation: UUID, _ generation: UInt64) -> Bool {
        requestID == operation && generation == accessScope.generation && !Task.isCancelled &&
            (!isScopedRead || (scopedVisible && scopedContextAvailable))
    }

    init(
        organizationId: String,
        branchId: String? = nil,
        supplierId: String? = nil,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        repository: BusinessProcurementRepository,
        accessScope: BusinessSupplierDocumentAccessScope? = nil,
        scopedReadBranchId: String? = nil
    ) {
        self.scopedReadBranchId = scopedReadBranchId
        self.organizationId = organizationId
        self.branchId = branchId?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierDocumentNilIfEmpty
        self.supplierId = supplierId?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierDocumentNilIfEmpty
        self.accessPolicy = BusinessProcurementAccessPolicy(
            activeModules: activeModules,
            effectivePermissions: effectivePermissions
        )
        self.repository = repository
        self.accessScope = accessScope ?? BusinessSupplierDocumentAccessScope(organizationId: organizationId)
    }

    var canView: Bool {
        if let scopedReadBranchId {
            return accessPolicy.isModuleActive && BusinessPurchaseReadsContract.identifier(scopedReadBranchId) &&
                branchId == scopedReadBranchId && repository is any BusinessSupplierDocumentsScopedReadRepository
        }
        return accessPolicy.allows(BusinessProcurementPermission.supplierDocumentsView)
    }

    var canCreate: Bool {
        !isScopedRead && !isAccessDenied && accessPolicy.allows(BusinessProcurementPermission.supplierDocumentsCreate) &&
        branchId != nil
    }

    var hasActiveFilters: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !documentDateFrom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !documentDateTo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !dueDateFrom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !dueDateTo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        statusFilter != .all ||
        documentTypeFilter != .all
    }

    func resumeScopedRead(contextAvailable: Bool) async {
        guard isScopedRead else { await loadIfNeeded(); return }
        scopedContextAvailable = contextAvailable; scopedVisible = contextAvailable
        conceal()
        if contextAvailable { await load(reset: true) }
    }
    func suspendScopedRead() {
        guard isScopedRead else { return }
        scopedVisible = false; conceal()
    }
    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await load(reset: true)
    }

    func refresh() async {
        await load(reset: true)
    }

    func search() async {
        await load(reset: true)
    }

    func clearFilters() async {
        query = ""
        documentDateFrom = ""
        documentDateTo = ""
        dueDateFrom = ""
        dueDateTo = ""
        statusFilter = .all
        documentTypeFilter = .all
        await load(reset: true)
    }

    func loadNextPageIfNeeded(
        currentDocument: BusinessSupplierDocumentPresentation
    ) async {
        guard currentDocument.id == stored_supplierDocuments.last?.id else { return }
        guard hasLoaded, hasMore, nextCursor != nil else { return }
        await load(reset: false)
    }

    func replace(_ document: BusinessProcurementSupplierDocumentResponse) {
        // Writes and child callbacks cannot establish membership in an authorized list.
        guard hasLoaded, !isLoading else { return }
        conceal()
    }

    private func load(reset: Bool) async {
        guard !Task.isCancelled, !isScopedRead || (scopedVisible && scopedContextAvailable) else { return }
        if reset { conceal() } else { guard hasLoaded, !isLoading else { return } }
        guard validateAccess() else { return }
        guard !organizationId.isEmpty, accessScope.organizationId == organizationId else {
            errorMessage = "Selecciona una organización válida."; return
        }
        guard let filters = validatedFilters() else { return }

        let operation = UUID(); let generation = accessScope.generation
        requestID = operation; requestGeneration = generation; loading = true
        errorMessage = nil
        infoMessage = nil
        referenceWarning = nil
        defer { if requestID == operation { requestID = nil; loading = false } }

        do {
            let requestFilters = BusinessProcurementSupplierDocumentFilters(
                    branchId: branchId,
                    supplierId: supplierId,
                    documentTypes: documentTypeFilter.apiValues,
                    statuses: statusFilter.apiValues,
                    documentDateFrom: filters.documentFrom,
                    documentDateTo: filters.documentTo,
                    dueDateFrom: filters.dueFrom,
                    dueDateTo: filters.dueTo,
                    query: query
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .supplierDocumentNilIfEmpty,
                    limit: 50,
                    cursor: reset ? nil : stored_nextCursor
                )
            let response: BusinessProcurementSupplierDocumentListResponse
            if let scopedReadBranchId, let scoped = repository as? any BusinessSupplierDocumentsScopedReadRepository {
                response = try await scoped.listScopedSupplierDocuments(organizationId: organizationId, branchId: scopedReadBranchId, filters: requestFilters)
            } else {
                response = try await repository.listSupplierDocuments(organizationId: organizationId, filters: requestFilters)
            }
            guard isCurrent(operation, generation) else { return }
            guard response.supplierDocuments.allSatisfy({ !$0.id.isEmpty && !$0.branchId.isEmpty && !$0.supplierId.isEmpty &&
                (branchId == nil || $0.branchId == branchId) && (supplierId == nil || $0.supplierId == supplierId) }) else {
                conceal(); errorMessage = "El servidor devolvió documentos de otro contexto."; return
            }
            if let scopedReadBranchId, !BusinessPurchaseReadsContract.matches(response, organizationId: organizationId,
                    branchId: scopedReadBranchId, filters: requestFilters) {
                conceal(); errorMessage = "La respuesta no corresponde a la sucursal y los filtros solicitados."; return
            }
            if isScopedRead && !reset && !Set(stored_supplierDocuments.map(\.id)).isDisjoint(with: response.supplierDocuments.map(\.id)) {
                conceal(); errorMessage = "La lista cambió durante la consulta. Actualiza para continuar."; return
            }
            let page = try await presentations(for: response.supplierDocuments, operation: operation, generation: generation)
            guard isCurrent(operation, generation) else { return }
            if reset {
                guard accessScope.acceptRead(generation) else { return }
                readGeneration = generation
                stored_supplierDocuments = page
            } else {
                appendUnique(page)
            }
            stored_nextCursor = response.nextCursor
            stored_hasMore = response.hasMore
            stored_hasLoaded = true
            infoMessage = stored_supplierDocuments.isEmpty
                ? "No encontramos documentos de proveedor con estos filtros."
                : nil
        } catch {
            guard isCurrent(operation, generation) else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                errorMessage = (error as? APIError)?.userMessage ?? "No fue posible consultar los documentos de proveedor."
            }
        }
    }

    private func validateAccess() -> Bool {
        guard accessPolicy.isModuleActive else {
            errorMessage = "El módulo Compras no está activo para esta organización."
            infoMessage = nil
            return false
        }
        guard canView else {
            errorMessage = "No tienes permiso para consultar documentos de proveedor."
            infoMessage = nil
            return false
        }
        return true
    }

    private func validatedFilters() -> (
        documentFrom: String?,
        documentTo: String?,
        dueFrom: String?,
        dueTo: String?
    )? {
        guard let documentRange = validatedDateRange(
            from: documentDateFrom,
            to: documentDateTo,
            fieldName: "documento"
        ) else { return nil }
        guard let dueRange = validatedDateRange(
            from: dueDateFrom,
            to: dueDateTo,
            fieldName: "vencimiento"
        ) else { return nil }
        return (
            documentRange.from,
            documentRange.to,
            dueRange.from,
            dueRange.to
        )
    }

    private func validatedDateRange(
        from rawFrom: String,
        to rawTo: String,
        fieldName: String
    ) -> (from: String?, to: String?)? {
        let from = rawFrom
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierDocumentNilIfEmpty
        let to = rawTo
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierDocumentNilIfEmpty

        if let from, !Self.isValidDateOnly(from) {
            errorMessage = "La fecha inicial de \(fieldName) debe usar el formato AAAA-MM-DD."
            infoMessage = nil
            return nil
        }
        if let to, !Self.isValidDateOnly(to) {
            errorMessage = "La fecha final de \(fieldName) debe usar el formato AAAA-MM-DD."
            infoMessage = nil
            return nil
        }
        if let from, let to, from > to {
            errorMessage = "La fecha inicial de \(fieldName) no puede ser posterior a la final."
            infoMessage = nil
            return nil
        }
        return (from, to)
    }

    private static func isValidDateOnly(_ value: String) -> Bool {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: value) else { return false }
        return formatter.string(from: date) == value
    }

    private func presentations(
        for documents: [BusinessProcurementSupplierDocumentResponse], operation: UUID, generation: UInt64
    ) async throws -> [BusinessSupplierDocumentPresentation] {
        var supplierNames: [String: String] = [:]
        for presentation in supplierDocuments {
            if let name = presentation.supplierName {
                supplierNames[presentation.document.supplierId] = name
            }
        }

        var attemptedSupplierIds = Set<String>()
        var unresolvedReferenceCount = 0
        for document in documents where supplierNames[document.supplierId] == nil {
            guard isCurrent(operation, generation) else { throw CancellationError() }
            guard !isScopedRead, accessPolicy.allows(BusinessProcurementPermission.suppliersView) else {
                continue
            }
            guard attemptedSupplierIds.insert(document.supplierId).inserted else {
                continue
            }
            do {
                let response = try await repository.getSupplier(
                    organizationId: organizationId,
                    supplierId: document.supplierId
                )
                guard isCurrent(operation, generation) else { throw CancellationError() }
                guard response.data.id == document.supplierId else { unresolvedReferenceCount += 1; continue }
                supplierNames[document.supplierId] = response.data.businessSupplierDocumentDisplayName
            } catch {
                guard isCurrent(operation, generation) else { throw CancellationError() }
                if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
                unresolvedReferenceCount += 1
            }
        }

        guard isCurrent(operation, generation) else { throw CancellationError() }
        let hasUnavailableSupplier = documents.contains {
            supplierNames[$0.supplierId] == nil
        }
        if unresolvedReferenceCount > 0 || hasUnavailableSupplier {
            referenceWarning = "Algunos nombres de proveedor están protegidos o no disponibles. Los documentos y sus importes siguen siendo consultables."
        }

        return documents.map {
            BusinessSupplierDocumentPresentation(
                document: $0,
                supplierName: supplierNames[$0.supplierId]
            )
        }
    }

    private func appendUnique(_ page: [BusinessSupplierDocumentPresentation]) {
        var knownIds = Set(stored_supplierDocuments.map(\.id))
        for document in page where knownIds.insert(document.id).inserted {
            stored_supplierDocuments.append(document)
        }
    }

}

struct BusinessSupplierDocumentActionIdempotencyKeys: Equatable, Sendable {
    let confirm: IdempotencyKey
    let cancel: IdempotencyKey

    static func generate() -> BusinessSupplierDocumentActionIdempotencyKeys {
        BusinessSupplierDocumentActionIdempotencyKeys(
            confirm: .generate(prefix: "supplier-document-confirm"),
            cancel: .generate(prefix: "supplier-document-cancel")
        )
    }
}

@MainActor
@Observable
class BusinessSupplierDocumentDetailViewModel {
    private var snapshot: BusinessProcurementSupplierDocumentResponse?
    private var snapshotGeneration: UInt64
    private var readGeneration: UInt64?
    private var readRequest: UUID?
    private var actionRequest: UUID?
    private var loading = false
    private var performingAction = false
    private var readRequestGeneration: UInt64?
    private var actionGeneration: UInt64?
    private var pendingAction: BusinessSupplierDocumentAction?
    private let documentId: String
    private let branchId: String
    private var referenceSupplier: String?
    private var referencePayable: BusinessProcurementPayableResponse?
    private var message: String?
    private var warning: String?
    var errorMessage: String?
    let accessScope: BusinessSupplierDocumentAccessScope
    var isLoading: Bool { loading && readRequestGeneration == accessScope.generation }
    var isPerformingAction: Bool { performingAction && actionGeneration == accessScope.generation }
    var activeAction: BusinessSupplierDocumentAction? { isPerformingAction ? pendingAction : nil }
    var isAccessDenied: Bool { accessScope.organizationId != organizationId || accessScope.isDenied || snapshotGeneration != accessScope.generation }
    private var rejectedVersion: Int64?
    private var actionSnapshot: BusinessProcurementSupplierDocumentResponse? {
        !isAccessDenied && accessPolicy.isModuleActive && !organizationId.isEmpty && !documentId.isEmpty && !branchId.isEmpty ? snapshot : nil
    }
    var authorizedSupplierDocument: BusinessProcurementSupplierDocumentResponse? {
        canView && accessScope.accepts(readGeneration) ? actionSnapshot : nil
    }
    var hasLoaded: Bool { authorizedSupplierDocument != nil }
    var supplierDocument: BusinessProcurementSupplierDocumentResponse {
        authorizedSupplierDocument ?? Self.concealedDocument
    }
    private static var concealedDocument: BusinessProcurementSupplierDocumentResponse {
        let empty = BusinessProcurementMoneyResponse(amount: "", currency: "")
        return .init(id: "", branchId: "", supplierId: "", documentType: "", status: .draft,
            documentNumber: "Documento de proveedor", documentNumberNormalized: "", accessKey: nil, authorizationNumber: nil,
            documentDate: "", dueDate: nil, currency: "", purchaseOrderIds: [], purchaseReceiptIds: [], lines: [],
            subtotal: empty, discountTotal: empty, taxTotal: empty, total: empty, sourceTotals: nil, sourcePayment: nil,
            payableAmount: empty, payableId: nil, attachmentIds: [], accountingStatus: "", notes: nil,
            createdAt: "", createdBy: "", updatedAt: "", updatedBy: "", confirmedAt: nil, confirmedBy: nil,
            cancelledAt: nil, cancelledBy: nil, cancellationReason: nil, version: 0)
    }
    var supplierName: String? { hasLoaded ? referenceSupplier : nil }
    var payable: BusinessProcurementPayableResponse? { hasLoaded && canViewPayable ? referencePayable : nil }
    var infoMessage: String? {
        get { actionSnapshot != nil ? message : nil }
        set { message = newValue }
    }
    var referenceWarning: String? { hasLoaded ? warning : nil }
    func conceal() {
        snapshot = nil; readGeneration = nil; readRequest = nil; actionRequest = nil
        loading = false; performingAction = false; pendingAction = nil
        referenceSupplier = nil; referencePayable = nil; warning = nil; message = nil; errorMessage = nil
    }
    private func matches(_ document: BusinessProcurementSupplierDocumentResponse) -> Bool {
        document.id == documentId && document.branchId == branchId && !document.supplierId.isEmpty
    }
    private func matchingPayable(_ response: BusinessProcurementSupplierDocumentEnvelopeResponse) -> BusinessProcurementPayableResponse? {
        guard canViewPayable, let payable = response.payable, let payableId = response.data.payableId,
              !payableId.isEmpty, payable.id == payableId, payable.branchId == response.data.branchId,
              payable.supplierId == response.data.supplierId, payable.sourceType == "SUPPLIER_DOCUMENT",
              payable.sourceId == response.data.id, payable.currency == response.data.currency else { return nil }
        return payable
    }

    let organizationId: String
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository
    private let actionIdempotencyKeys: BusinessSupplierDocumentActionIdempotencyKeys

    init(
        organizationId: String,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        supplierDocument: BusinessProcurementSupplierDocumentResponse,
        supplierName: String? = nil,
        repository: BusinessProcurementRepository,
        actionIdempotencyKeys: BusinessSupplierDocumentActionIdempotencyKeys? = nil,
        accessScope: BusinessSupplierDocumentAccessScope? = nil
    ) {
        self.organizationId = organizationId
        self.accessPolicy = BusinessProcurementAccessPolicy(
            activeModules: activeModules,
            effectivePermissions: effectivePermissions
        )
        let resolvedAccess = accessScope ?? BusinessSupplierDocumentAccessScope(organizationId: organizationId)
        self.accessScope = resolvedAccess; self.snapshotGeneration = resolvedAccess.generation
        self.documentId = supplierDocument.id; self.branchId = supplierDocument.branchId
        self.snapshot = supplierDocument
        self.repository = repository
        self.actionIdempotencyKeys = actionIdempotencyKeys ?? .generate()
    }

    var canView: Bool {
        accessPolicy.allows(BusinessProcurementPermission.supplierDocumentsView)
    }

    var canViewPayable: Bool {
        accessPolicy.allows(BusinessProcurementPermission.payablesView)
    }

    var canEdit: Bool {
        guard rejectedVersion == nil, let supplierDocument = actionSnapshot else { return false }
        return accessPolicy.canEditSupplierDocument(status: supplierDocument.status)
    }

    var canConfirm: Bool {
        guard rejectedVersion == nil, let supplierDocument = actionSnapshot else { return false }
        return accessPolicy.canConfirmSupplierDocument(status: supplierDocument.status)
    }

    var canCancel: Bool {
        guard rejectedVersion == nil, let supplierDocument = actionSnapshot else { return false }
        return accessPolicy.canCancelSupplierDocument(status: supplierDocument.status)
    }

    var hasAvailableActions: Bool {
        hasLoaded && (canEdit || canConfirm || canCancel)
    }

    var businessSupplierName: String {
        supplierName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierDocumentNilIfEmpty
            ?? "Proveedor no disponible"
    }

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await refresh()
    }

    func refresh() async {
        guard !Task.isCancelled else { return }
        conceal()
        guard !documentId.isEmpty, !branchId.isEmpty, !organizationId.isEmpty, accessScope.organizationId == organizationId else {
            errorMessage = "Selecciona un documento válido."; return
        }
        guard accessPolicy.isModuleActive else {
            errorMessage = "El módulo Compras no está activo para esta organización."
            return
        }
        guard canView else {
            errorMessage = "No tienes permiso para consultar este documento de proveedor."
            return
        }
        guard !isLoading else { return }

        let operation = UUID(); let generation = accessScope.generation
        readRequest = operation; readRequestGeneration = generation; loading = true
        errorMessage = nil
        infoMessage = nil
        warning = nil
        defer { if readRequest == operation { readRequest = nil; loading = false } }

        do {
            let response = try await repository.getSupplierDocument(
                organizationId: organizationId,
                documentId: documentId
            )
            guard readRequest == operation, generation == accessScope.generation, !Task.isCancelled else { return }
            guard matches(response.data) else { errorMessage = "El servidor devolvió otro documento o contexto."; return }
            let supplier = try await hydrateSupplier(for: response.data) {
                self.readRequest == operation && generation == self.accessScope.generation && !Task.isCancelled
            }
            guard readRequest == operation, generation == accessScope.generation, !Task.isCancelled else { return }
            guard accessScope.acceptRead(generation) else { return }
            guard response.data.version > (rejectedVersion ?? 0) else {
                errorMessage = "El servidor aún no devolvió la versión actual. Vuelve a consultar el detalle."
                return
            }
            rejectedVersion = nil
            snapshot = response.data; snapshotGeneration = generation; readGeneration = generation
            referenceSupplier = supplier; referencePayable = matchingPayable(response)
            warning = referenceMessage(response)
        } catch {
            guard readRequest == operation, generation == accessScope.generation, !Task.isCancelled else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                errorMessage = (error as? APIError)?.userMessage ?? "No fue posible consultar el documento de proveedor."
            }
        }
    }

    func replace(_ document: BusinessProcurementSupplierDocumentResponse) {
        guard hasLoaded, matches(document) else { return }
        conceal()
    }

    func recordEditedDocument(_ document: BusinessProcurementSupplierDocumentResponse) {
        replace(document)
    }

    func perform(
        action: BusinessSupplierDocumentAction,
        reason: String? = nil
    ) async -> BusinessProcurementSupplierDocumentResponse? {
        guard !isPerformingAction, !isLoading, !Task.isCancelled else { return nil }
        guard let supplierDocument = actionSnapshot else { errorMessage = BusinessReadAccessState.restrictedMessage; return nil }
        guard rejectedVersion == nil else { return nil }
        guard isActionAllowed(action) else {
            errorMessage = "La acción ya no está disponible para el estado actual o tus permisos."
            return nil
        }
        guard supplierDocument.version > 0 else {
            errorMessage = "No se encontró una versión válida del documento."
            return nil
        }

        let normalizedReason = reason?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierDocumentNilIfEmpty
        if action == .cancel, normalizedReason == nil {
            errorMessage = "Ingresa el motivo de cancelación."
            return nil
        }

        let operation = UUID(); let generation = accessScope.generation
        actionRequest = operation; actionGeneration = generation; performingAction = true; pendingAction = action
        errorMessage = nil
        infoMessage = nil
        referenceSupplier = nil; referencePayable = nil; warning = nil
        defer {
            if actionRequest == operation { actionRequest = nil; performingAction = false; pendingAction = nil }
        }

        do {
            let response = try await repository.performSupplierDocumentAction(
                organizationId: organizationId,
                documentId: supplierDocument.id,
                action: action,
                idempotencyKey: idempotencyKey(for: action),
                request: BusinessProcurementSupplierDocumentActionRequest(
                    expectedVersion: supplierDocument.version,
                    reason: action == .cancel ? normalizedReason : nil
                )
            )
            guard actionRequest == operation, accessScope.accepts(generation), !Task.isCancelled else { return nil }
            guard matches(response.data), response.data.supplierId == supplierDocument.supplierId else {
                conceal(); errorMessage = "El servidor devolvió otro documento o contexto."; return nil
            }
            let supplier = try await hydrateSupplier(for: response.data) {
                self.actionRequest == operation && self.accessScope.accepts(generation) && !Task.isCancelled
            }
            guard actionRequest == operation, accessScope.accepts(generation), !Task.isCancelled else { return nil }
            // An acknowledgement updates the existing context; it never grants a missing read.
            snapshot = response.data; referenceSupplier = supplier; referencePayable = matchingPayable(response)
            warning = referenceMessage(response)
            infoMessage = actionSuccessMessage(
                action,
                status: response.data.status,
                replayed: response.meta.idempotencyReplayed == true
            )
            return response.data
        } catch {
            guard actionRequest == operation, generation == accessScope.generation, !Task.isCancelled else { return nil }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                if (error as? APIError)?.requiresProcurementRefresh == true { rejectedVersion = supplierDocument.version }
                errorMessage = (error as? APIError).map(supplierDocumentActionErrorMessage) ?? "No fue posible completar la acción del documento."
            }
            return nil
        }
    }

    private func isActionAllowed(_ action: BusinessSupplierDocumentAction) -> Bool {
        switch action {
        case .confirm: return canConfirm
        case .cancel: return canCancel
        }
    }

    private func idempotencyKey(
        for action: BusinessSupplierDocumentAction
    ) -> IdempotencyKey {
        switch action {
        case .confirm: return actionIdempotencyKeys.confirm
        case .cancel: return actionIdempotencyKeys.cancel
        }
    }

    private func actionSuccessMessage(
        _ action: BusinessSupplierDocumentAction,
        status: BusinessSupplierDocumentStatus,
        replayed: Bool
    ) -> String {
        if action == .confirm, status == .confirming {
            return "La confirmación está en proceso. Actualiza el detalle antes de asumir la creación de una cuenta por pagar."
        }
        if replayed {
            return "El documento se recuperó de un intento anterior."
        }
        switch action {
        case .confirm:
            return status == .confirmed
                ? "Documento confirmado correctamente."
                : "El servidor actualizó el documento. Revisa su estado antes de continuar."
        case .cancel:
            return status == .cancelled
                ? "Documento cancelado correctamente."
                : "El servidor actualizó el documento. Revisa su estado antes de continuar."
        }
    }

    private func supplierDocumentActionErrorMessage(_ error: APIError) -> String {
        let code = error.code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch code {
        case "procurement_version_conflict", "procurement_version_precondition_required", "procurement_invalid_version":
            return "El documento cambió en el servidor. Actualiza el detalle antes de reintentar."
        case "procurement_state_conflict":
            return "El estado del documento cambió. Actualiza el detalle antes de continuar."
        default:
            return error.userMessage
        }
    }

    private func referenceMessage(_ response: BusinessProcurementSupplierDocumentEnvelopeResponse) -> String? {
        if canViewPayable, response.payable != nil, referencePayable == nil {
            return "La cuenta por pagar recibida no corresponde a este documento. Actualiza antes de consultarla."
        }
        return referenceSupplier == nil ? "El nombre del proveedor está protegido o no disponible. Los importes del documento provienen del servidor." : nil
    }

    private func hydrateSupplier(for document: BusinessProcurementSupplierDocumentResponse, isCurrent: () -> Bool) async throws -> String? {
        guard isCurrent() else { throw CancellationError() }
        guard accessPolicy.allows(BusinessProcurementPermission.suppliersView) else { return nil }
        do {
            let response = try await repository.getSupplier(organizationId: organizationId, supplierId: document.supplierId)
            guard isCurrent() else { throw CancellationError() }
            guard response.data.id == document.supplierId else { return nil }
            return response.data.businessSupplierDocumentDisplayName
        } catch {
            guard isCurrent() else { throw CancellationError() }
            if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
            return nil
        }
    }
}

extension BusinessSupplierDocumentStatus {
    var businessDisplayName: String {
        switch self {
        case .draft: return "Borrador"
        case .confirming: return "Confirmando"
        case .confirmed: return "Confirmado"
        case .cancelled: return "Cancelado"
        }
    }

    var businessPayableExplanation: String {
        switch self {
        case .draft:
            return "El borrador todavía no crea una cuenta por pagar ni cambia inventario."
        case .confirming:
            return "La confirmación está en proceso; actualiza antes de asumir la creación de una cuenta por pagar."
        case .confirmed:
            return "El servidor confirmó el cargo. Si existe saldo a crédito, el backend conserva la cuenta por pagar autoritativa e idempotente."
        case .cancelled:
            return "El documento está cancelado y no crea nuevas obligaciones."
        }
    }
}

extension BusinessPayableEffectiveStatus {
    var businessSupplierDocumentDisplayName: String {
        switch self {
        case .open: return "Pendiente"
        case .partiallyPaid: return "Pago parcial"
        case .paid: return "Pagada"
        case .overdue: return "Vencida"
        case .cancelled: return "Cancelada"
        }
    }
}

extension BusinessProcurementSupplierDocumentResponse {
    var businessDocumentTypeName: String {
        switch documentType.uppercased() {
        case "INVOICE", "SUPPLIER_INVOICE": return "Factura de proveedor"
        case "EXPENSE": return "Gasto"
        default:
            return documentType
                .replacingOccurrences(of: "_", with: " ")
                .localizedCapitalized
        }
    }

    var businessLineCountText: String {
        lines.count == 1 ? "1 línea" : "\(lines.count) líneas"
    }

    var businessAttachmentCountText: String {
        attachmentIds.count == 1 ? "1 archivo" : "\(attachmentIds.count) archivos"
    }

    var businessPurchaseOrderLinkCountText: String {
        purchaseOrderIds.count == 1
            ? "1 orden vinculada"
            : "\(purchaseOrderIds.count) órdenes vinculadas"
    }

    var businessPurchaseReceiptLinkCountText: String {
        purchaseReceiptIds.count == 1
            ? "1 recepción vinculada"
            : "\(purchaseReceiptIds.count) recepciones vinculadas"
    }
}

private extension BusinessProcurementSupplierResponse {
    var businessSupplierDocumentDisplayName: String {
        tradeName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierDocumentNilIfEmpty
            ?? legalName
    }
}

extension BusinessProcurementSupplierDocumentLineResponse {
    var businessKindName: String {
        switch kind.uppercased() {
        case "STOCK_ITEM": return "Artículo con inventario"
        case "NON_STOCK_ITEM": return "Artículo sin inventario"
        case "SERVICE": return "Servicio"
        case "EXPENSE": return "Gasto"
        default:
            return kind
                .replacingOccurrences(of: "_", with: " ")
                .localizedCapitalized
        }
    }

    var businessQuantityText: String {
        "\(supplierDocumentTrimmedDecimal(quantity.value)) \(quantity.unitCode)"
    }
}

private func supplierDocumentTrimmedDecimal(_ rawValue: String) -> String {
    let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let separator = value.firstIndex(of: ".") else { return value }
    let integer = String(value[..<separator])
    let fractionStart = value.index(after: separator)
    let fraction = String(value[fractionStart...]).replacingOccurrences(
        of: "0+$",
        with: "",
        options: .regularExpression
    )
    return fraction.isEmpty ? integer : "\(integer).\(fraction)"
}

private extension String {
    var supplierDocumentNilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
