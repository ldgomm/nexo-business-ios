//
//  BusinessPurchaseReceiptsViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 15/7/26.
//
import Foundation
import Observation

struct BusinessPurchaseReceiptPresentation: Equatable, Identifiable, Sendable {
    let receipt: BusinessProcurementPurchaseReceiptResponse
    let supplierName: String?
    let purchaseOrderNumber: String?

    var id: String { receipt.id }

    var businessSupplierName: String {
        supplierName?.trimmingCharacters(in: .whitespacesAndNewlines).receiptNilIfEmpty
            ?? "Proveedor no disponible"
    }

    var businessPurchaseOrderName: String {
        guard receipt.purchaseOrderId != nil else { return "Sin orden vinculada" }
        return purchaseOrderNumber?.trimmingCharacters(in: .whitespacesAndNewlines).receiptNilIfEmpty
            ?? "Orden vinculada"
    }
}

@MainActor
@Observable
class BusinessPurchaseReceiptsViewModel {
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
            case .confirmed: return "Confirmadas"
            case .cancelled: return "Canceladas"
            }
        }

        var apiValues: [BusinessPurchaseReceiptStatus] {
            switch self {
            case .all: return []
            case .draft: return [.draft]
            case .confirming: return [.confirming]
            case .confirmed: return [.confirmed]
            case .cancelled: return [.cancelled]
            }
        }
    }

    private var stored_purchaseReceipts: [BusinessPurchaseReceiptPresentation] = []
    private var loading = false
    private var requestGeneration: UInt64?
    var isLoading: Bool { loading && requestGeneration == accessScope.generation }
    private var stored_hasMore = false
    private var stored_nextCursor: String?
    private var stored_hasLoaded = false
    var receivedFrom = "" { didSet { if oldValue != receivedFrom { conceal() } } }
    var receivedTo = "" { didSet { if oldValue != receivedTo { conceal() } } }
    var statusFilter: StatusFilter = .all { didSet { if oldValue != statusFilter { conceal() } } }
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
    let purchaseOrderId: String?
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository
    let accessScope: BusinessPurchaseOrderAccessScope
    let scopedReadBranchId: String?
    private var scopedVisible = false
    private var scopedContextAvailable = true
    var isScopedRead: Bool { scopedReadBranchId != nil }
    var canOpenDetail: Bool { !isScopedRead && hasLoaded }
    private var readGeneration: UInt64?
    private var requestID: UUID?
    var isAccessDenied: Bool { accessScope.organizationId != organizationId || accessScope.isDenied || (readGeneration.map { $0 != accessScope.generation } ?? false) }
    var hasLoaded: Bool { stored_hasLoaded && canView && (!isScopedRead || (scopedVisible && scopedContextAvailable)) && accessPolicy.isModuleActive && !isAccessDenied && accessScope.accepts(readGeneration) }
    var purchaseReceipts: [BusinessPurchaseReceiptPresentation] { hasLoaded ? stored_purchaseReceipts : [] }
    var hasMore: Bool { hasLoaded && stored_hasMore }
    var nextCursor: String? { hasLoaded ? stored_nextCursor : nil }
    func conceal() {
        requestID = nil; readGeneration = nil; loading = false; stored_purchaseReceipts = []
        stored_nextCursor = nil; stored_hasMore = false; stored_hasLoaded = false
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
        purchaseOrderId: String? = nil,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        repository: BusinessProcurementRepository,
        accessScope: BusinessPurchaseOrderAccessScope? = nil,
        scopedReadBranchId: String? = nil
    ) {
        self.scopedReadBranchId = scopedReadBranchId
        self.organizationId = organizationId
        self.branchId = branchId?.trimmingCharacters(in: .whitespacesAndNewlines).receiptNilIfEmpty
        self.supplierId = supplierId?.trimmingCharacters(in: .whitespacesAndNewlines).receiptNilIfEmpty
        self.purchaseOrderId = purchaseOrderId?.trimmingCharacters(in: .whitespacesAndNewlines).receiptNilIfEmpty
        self.accessPolicy = BusinessProcurementAccessPolicy(
            activeModules: activeModules,
            effectivePermissions: effectivePermissions
        )
        self.repository = repository
        self.accessScope = accessScope ?? BusinessPurchaseOrderAccessScope(organizationId: organizationId)
    }

    var canView: Bool {
        if let scopedReadBranchId {
            return accessPolicy.isModuleActive && BusinessPurchaseReadsContract.identifier(scopedReadBranchId) &&
                branchId == scopedReadBranchId && repository is any BusinessPurchaseReceiptsScopedReadRepository
        }
        return accessPolicy.allows(BusinessProcurementPermission.purchaseReceiptsView)
    }

    var hasActiveFilters: Bool {
        !receivedFrom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !receivedTo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        statusFilter != .all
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
        receivedFrom = ""
        receivedTo = ""
        statusFilter = .all
        await load(reset: true)
    }

    func loadNextPageIfNeeded(currentReceipt: BusinessPurchaseReceiptPresentation) async {
        guard currentReceipt.id == stored_purchaseReceipts.last?.id else { return }
        guard hasLoaded, hasMore, nextCursor != nil else { return }
        await load(reset: false)
    }

    func replace(_ receipt: BusinessProcurementPurchaseReceiptResponse) {
        // Filter membership must come from a new authorized list read.
        guard hasLoaded, !isLoading else { return }
        conceal()
    }

    private func load(reset: Bool) async {
        guard !Task.isCancelled, !isScopedRead || (scopedVisible && scopedContextAvailable) else { return }
        if reset { conceal() } else { guard hasLoaded, !isLoading else { return } }
        guard validateAccess() else { return }
        guard accessScope.organizationId == organizationId, !organizationId.isEmpty else {
            errorMessage = "Selecciona una organización válida."; return
        }
        guard let receivedRange = validatedReceivedRange() else { return }

        let operation = UUID(); let generation = accessScope.generation
        requestID = operation; requestGeneration = generation; loading = true
        errorMessage = nil
        infoMessage = nil
        referenceWarning = nil
        defer { if requestID == operation { requestID = nil; loading = false } }

        do {
            let requestFilters = BusinessProcurementPurchaseReceiptFilters(
                    branchId: branchId,
                    supplierId: supplierId,
                    purchaseOrderId: purchaseOrderId,
                    statuses: statusFilter.apiValues,
                    receivedFrom: receivedRange.from,
                    receivedTo: receivedRange.to,
                    limit: 50,
                    cursor: reset ? nil : stored_nextCursor
                )
            let response: BusinessProcurementPurchaseReceiptListResponse
            if let scopedReadBranchId, let scoped = repository as? any BusinessPurchaseReceiptsScopedReadRepository {
                response = try await scoped.listScopedPurchaseReceipts(organizationId: organizationId, branchId: scopedReadBranchId, filters: requestFilters)
            } else {
                response = try await repository.listPurchaseReceipts(organizationId: organizationId, filters: requestFilters)
            }
            guard isCurrent(operation, generation) else { return }
            guard response.purchaseReceipts.allSatisfy({ !$0.id.isEmpty && !$0.branchId.isEmpty && !$0.supplierId.isEmpty &&
                (branchId == nil || $0.branchId == branchId) && (supplierId == nil || $0.supplierId == supplierId) &&
                (purchaseOrderId == nil || $0.purchaseOrderId == purchaseOrderId) }) else {
                conceal(); errorMessage = "El servidor devolvió recepciones de otro contexto."; return
            }
            if let scopedReadBranchId, !BusinessPurchaseReadsContract.matches(response, organizationId: organizationId,
                    branchId: scopedReadBranchId, filters: requestFilters) {
                conceal(); errorMessage = "La respuesta no corresponde a la sucursal y los filtros solicitados."; return
            }
            if isScopedRead && !reset && !Set(stored_purchaseReceipts.map(\.id)).isDisjoint(with: response.purchaseReceipts.map(\.id)) {
                conceal(); errorMessage = "La lista cambió durante la consulta. Actualiza para continuar."; return
            }
            let page = try await presentations(for: response.purchaseReceipts, operation: operation, generation: generation)
            guard isCurrent(operation, generation) else { return }
            if reset {
                guard accessScope.acceptRead(generation) else { return }
                readGeneration = generation
                stored_purchaseReceipts = page
            } else {
                appendUnique(page)
            }
            stored_nextCursor = response.nextCursor
            stored_hasMore = response.hasMore
            stored_hasLoaded = true
            infoMessage = stored_purchaseReceipts.isEmpty
                ? "No encontramos recepciones de compra con estos filtros."
                : nil
        } catch {
            guard isCurrent(operation, generation) else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                errorMessage = (error as? APIError)?.userMessage ?? "No fue posible consultar las recepciones de compra."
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
            errorMessage = "No tienes permiso para consultar recepciones de compra."
            infoMessage = nil
            return false
        }
        return true
    }

    private func validatedReceivedRange() -> (from: String?, to: String?)? {
        let from = receivedFrom.trimmingCharacters(in: .whitespacesAndNewlines).receiptNilIfEmpty
        let to = receivedTo.trimmingCharacters(in: .whitespacesAndNewlines).receiptNilIfEmpty

        if let from, !Self.isValidDateOnly(from) {
            errorMessage = "La fecha de recepción inicial debe usar el formato AAAA-MM-DD."
            infoMessage = nil
            return nil
        }
        if let to, !Self.isValidDateOnly(to) {
            errorMessage = "La fecha de recepción final debe usar el formato AAAA-MM-DD."
            infoMessage = nil
            return nil
        }
        if let from, let to, from > to {
            errorMessage = "La fecha de recepción inicial no puede ser posterior a la final."
            infoMessage = nil
            return nil
        }

        return (
            from.map { "\($0)T00:00:00Z" },
            to.map { "\($0)T23:59:59.999999Z" }
        )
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

    private static func utcDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = .businessProcurementUTC
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter.date(from: value)
    }

    private static func parseInstant(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }

    private func presentations(
        for receipts: [BusinessProcurementPurchaseReceiptResponse], operation: UUID, generation: UInt64
    ) async throws -> [BusinessPurchaseReceiptPresentation] {
        var supplierNames: [String: String] = [:]
        var orderNumbers: [String: String] = [:]
        for presentation in purchaseReceipts {
            if let name = presentation.supplierName {
                supplierNames[presentation.receipt.supplierId] = name
            }
            if let orderId = presentation.receipt.purchaseOrderId,
               let number = presentation.purchaseOrderNumber {
                orderNumbers[orderId] = number
            }
        }
        var attemptedSupplierIds = Set<String>()
        var attemptedOrderIds = Set<String>()
        var unresolvedReferenceCount = 0

        for receipt in receipts {
            guard isCurrent(operation, generation) else { throw CancellationError() }
            if !isScopedRead, accessPolicy.allows(BusinessProcurementPermission.purchaseOrdersView),
               let orderId = receipt.purchaseOrderId,
               orderNumbers[orderId] == nil,
                attemptedOrderIds.insert(orderId).inserted {
                do {
                    let response = try await repository.getPurchaseOrder(
                        organizationId: organizationId,
                        orderId: orderId
                    )
                    guard isCurrent(operation, generation) else { throw CancellationError() }
                    let order = response.data
                    guard order.id == orderId, order.branchId == receipt.branchId, order.supplierId == receipt.supplierId else {
                        unresolvedReferenceCount += 1; continue
                    }
                    orderNumbers[orderId] = order.orderNumber
                    if order.supplierId == receipt.supplierId {
                        supplierNames[receipt.supplierId] = order.businessSupplierName
                    }
                } catch {
                    guard isCurrent(operation, generation) else { throw CancellationError() }
                    if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
                    unresolvedReferenceCount += 1
                }
            }

            if !isScopedRead, accessPolicy.allows(BusinessProcurementPermission.suppliersView),
               supplierNames[receipt.supplierId] == nil,
               attemptedSupplierIds.insert(receipt.supplierId).inserted {
                do {
                    let response = try await repository.getSupplier(
                        organizationId: organizationId,
                        supplierId: receipt.supplierId
                    )
                    guard isCurrent(operation, generation) else { throw CancellationError() }
                    let supplier = response.data
                    guard supplier.id == receipt.supplierId else { unresolvedReferenceCount += 1; continue }
                    supplierNames[receipt.supplierId] = supplier.businessDisplayName
                } catch {
                    guard isCurrent(operation, generation) else { throw CancellationError() }
                    if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
                    unresolvedReferenceCount += 1
                }
            }
        }

        guard isCurrent(operation, generation) else { throw CancellationError() }
        let hasUnavailableReference = receipts.contains { receipt in
            supplierNames[receipt.supplierId] == nil ||
            (receipt.purchaseOrderId != nil && receipt.purchaseOrderId.flatMap { orderNumbers[$0] } == nil)
        }
        if unresolvedReferenceCount > 0 || hasUnavailableReference {
            referenceWarning = "Algunas referencias de proveedor u orden están protegidas o no disponibles. Las recepciones siguen siendo consultables."
        }

        return receipts.map { receipt in
            BusinessPurchaseReceiptPresentation(
                receipt: receipt,
                supplierName: supplierNames[receipt.supplierId],
                purchaseOrderNumber: receipt.purchaseOrderId.flatMap { orderNumbers[$0] }
            )
        }
    }

    private func appendUnique(_ page: [BusinessPurchaseReceiptPresentation]) {
        var knownIds = Set(stored_purchaseReceipts.map(\.id))
        for receipt in page where knownIds.insert(receipt.id).inserted {
            stored_purchaseReceipts.append(receipt)
        }
    }
}

struct BusinessPurchaseReceiptActionIdempotencyKeys: Equatable, Sendable {
    let confirm: IdempotencyKey
    let cancel: IdempotencyKey

    static func generate() -> BusinessPurchaseReceiptActionIdempotencyKeys {
        BusinessPurchaseReceiptActionIdempotencyKeys(
            confirm: .generate(prefix: "purchase-receipt-confirm"),
            cancel: .generate(prefix: "purchase-receipt-cancel")
        )
    }
}

@MainActor
@Observable
class BusinessPurchaseReceiptDetailViewModel {
    private var snapshot: BusinessProcurementPurchaseReceiptResponse?
    private var snapshotGeneration: UInt64
    private var readGeneration: UInt64?
    private var readRequest: UUID?
    private var actionRequest: UUID?
    private var loading = false
    private var performingAction = false
    private var readRequestGeneration: UInt64?
    private var actionGeneration: UInt64?
    private var pendingAction: BusinessPurchaseReceiptAction?
    private let receiptId: String
    private let branchId: String
    private let supplierId: String
    private let purchaseOrderId: String?
    private var referenceOrder: BusinessProcurementPurchaseOrderResponse?
    private var referenceSupplier: String?
    private var referenceGeneration: UInt64?
    private var message: String?
    private var warning: String?
    var errorMessage: String?
    let accessScope: BusinessPurchaseOrderAccessScope
    var isLoading: Bool { loading && readRequestGeneration == accessScope.generation }
    var isPerformingAction: Bool { performingAction && actionGeneration == accessScope.generation }
    var activeAction: BusinessPurchaseReceiptAction? { isPerformingAction ? pendingAction : nil }
    var isAccessDenied: Bool { accessScope.organizationId != organizationId || accessScope.isDenied || snapshotGeneration != accessScope.generation }
    private var rejectedVersion: Int64?
    private var actionSnapshot: BusinessProcurementPurchaseReceiptResponse? {
        !isAccessDenied && accessPolicy.isModuleActive && !organizationId.isEmpty && !receiptId.isEmpty && !branchId.isEmpty ? snapshot : nil
    }
    var authorizedPurchaseReceipt: BusinessProcurementPurchaseReceiptResponse? {
        canView && accessScope.accepts(readGeneration) ? actionSnapshot : nil
    }
    var hasLoaded: Bool { authorizedPurchaseReceipt != nil }
    var purchaseReceipt: BusinessProcurementPurchaseReceiptResponse {
        authorizedPurchaseReceipt ?? BusinessProcurementPurchaseReceiptResponse(id: "", branchId: "", supplierId: "", purchaseOrderId: nil,
            receiptNumber: "Recepción de compra", status: .draft, warehouseId: "", receivedAt: "", lines: [], inventoryMovementIds: [],
            attachmentIds: [], notes: nil, createdAt: "", createdBy: "", updatedAt: "", updatedBy: "", confirmedAt: nil, confirmedBy: nil,
            cancelledAt: nil, cancelledBy: nil, cancellationReason: nil, version: 0)
    }
    var supplierName: String? { accessScope.accepts(referenceGeneration) && !isAccessDenied ? referenceSupplier : nil }
    var purchaseOrder: BusinessProcurementPurchaseOrderResponse? { accessScope.accepts(referenceGeneration) && !isAccessDenied ? referenceOrder : nil }
    var purchaseOrderNumber: String? { purchaseOrder?.orderNumber }
    var infoMessage: String? {
        get { actionSnapshot != nil ? message : nil }
        set { message = newValue }
    }
    var referenceWarning: String? { hasLoaded ? warning : nil }
    func conceal() {
        snapshot = nil; readGeneration = nil; readRequest = nil; actionRequest = nil
        loading = false; performingAction = false; pendingAction = nil
        clearReferences(); errorMessage = nil; message = nil
    }
    private func clearReferences() { referenceOrder = nil; referenceSupplier = nil; referenceGeneration = nil; warning = nil }
    private func matches(_ receipt: BusinessProcurementPurchaseReceiptResponse) -> Bool {
        receipt.id == receiptId && receipt.branchId == branchId && receipt.supplierId == supplierId && receipt.purchaseOrderId == purchaseOrderId
    }

    let organizationId: String
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository
    private let actionIdempotencyKeys: BusinessPurchaseReceiptActionIdempotencyKeys

    init(
        organizationId: String,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        purchaseReceipt: BusinessProcurementPurchaseReceiptResponse,
        supplierName: String? = nil,
        purchaseOrderNumber: String? = nil,
        repository: BusinessProcurementRepository,
        actionIdempotencyKeys: BusinessPurchaseReceiptActionIdempotencyKeys? = nil,
        accessScope: BusinessPurchaseOrderAccessScope? = nil
    ) {
        self.organizationId = organizationId
        self.accessPolicy = BusinessProcurementAccessPolicy(
            activeModules: activeModules,
            effectivePermissions: effectivePermissions
        )
        let resolvedAccess = accessScope ?? BusinessPurchaseOrderAccessScope(organizationId: organizationId)
        self.accessScope = resolvedAccess; self.snapshotGeneration = resolvedAccess.generation
        self.receiptId = purchaseReceipt.id; self.branchId = purchaseReceipt.branchId
        self.supplierId = purchaseReceipt.supplierId; self.purchaseOrderId = purchaseReceipt.purchaseOrderId
        self.snapshot = purchaseReceipt
        self.repository = repository
        self.actionIdempotencyKeys = actionIdempotencyKeys ?? .generate()
    }

    var canView: Bool {
        accessPolicy.allows(BusinessProcurementPermission.purchaseReceiptsView)
    }

    var canEdit: Bool {
        guard rejectedVersion == nil, let purchaseReceipt = actionSnapshot else { return false }
        return accessPolicy.canEditPurchaseReceipt(status: purchaseReceipt.status) &&
        accessPolicy.allows(BusinessProcurementPermission.purchaseOrdersCostView) &&
        purchaseOrder != nil &&
        purchaseReceipt.lines.allSatisfy { $0.unitCost != nil }
    }

    var canConfirm: Bool {
        guard rejectedVersion == nil, let purchaseReceipt = actionSnapshot else { return false }
        return accessPolicy.canConfirmPurchaseReceipt(status: purchaseReceipt.status)
    }

    var canCancel: Bool {
        guard rejectedVersion == nil, let purchaseReceipt = actionSnapshot else { return false }
        return accessPolicy.canCancelPurchaseReceipt(status: purchaseReceipt.status)
    }

    var hasAvailableActions: Bool {
        hasLoaded && (canEdit || canConfirm || canCancel)
    }

    var businessSupplierName: String {
        supplierName?.trimmingCharacters(in: .whitespacesAndNewlines).receiptNilIfEmpty
            ?? "Proveedor no disponible"
    }

    var businessPurchaseOrderName: String {
        guard purchaseReceipt.purchaseOrderId != nil else { return "Sin orden vinculada" }
        return purchaseOrder?.orderNumber
            ?? purchaseOrderNumber?.trimmingCharacters(in: .whitespacesAndNewlines).receiptNilIfEmpty
            ?? "Orden vinculada"
    }

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await refresh()
    }

    func refresh() async {
        guard !Task.isCancelled else { return }
        conceal()
        guard !receiptId.isEmpty, !branchId.isEmpty, !organizationId.isEmpty, accessScope.organizationId == organizationId else {
            errorMessage = "Selecciona una recepción válida."; return
        }
        guard accessPolicy.isModuleActive else {
            errorMessage = "El módulo Compras no está activo para esta organización."
            return
        }
        guard canView else {
            errorMessage = "No tienes permiso para consultar esta recepción de compra."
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
            let response = try await repository.getPurchaseReceipt(
                organizationId: organizationId,
                receiptId: receiptId
            )
            guard readRequest == operation, generation == accessScope.generation, !Task.isCancelled else { return }
            guard matches(response.data) else { errorMessage = "El servidor devolvió otra recepción o contexto."; return }
            let references = try await hydrateReferences(for: response.data) {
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
            referenceOrder = references.order; referenceSupplier = references.supplier; warning = references.warning; referenceGeneration = generation
        } catch {
            guard readRequest == operation, generation == accessScope.generation, !Task.isCancelled else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                errorMessage = (error as? APIError)?.userMessage ?? "No fue posible consultar la recepción."
            }
        }
    }

    func replace(_ receipt: BusinessProcurementPurchaseReceiptResponse) {
        guard hasLoaded, matches(receipt) else { return }
        conceal()
    }

    func recordEditedReceipt(_ receipt: BusinessProcurementPurchaseReceiptResponse) {
        replace(receipt)
    }

    func perform(
        action: BusinessPurchaseReceiptAction,
        reason: String? = nil
    ) async -> BusinessProcurementPurchaseReceiptResponse? {
        guard !isPerformingAction, !isLoading, !Task.isCancelled else { return nil }
        guard let purchaseReceipt = actionSnapshot else { errorMessage = BusinessReadAccessState.restrictedMessage; return nil }
        guard rejectedVersion == nil else { return nil }
        guard isActionAllowed(action) else {
            errorMessage = "La acción ya no está disponible para el estado actual o tus permisos."
            return nil
        }
        guard purchaseReceipt.version > 0 else {
            errorMessage = "No se encontró una versión válida de la recepción."
            return nil
        }

        let normalizedReason = reason?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .receiptNilIfEmpty
        if action == .cancel, normalizedReason == nil {
            errorMessage = "Ingresa el motivo de cancelación."
            return nil
        }

        let operation = UUID(); let generation = accessScope.generation
        actionRequest = operation; actionGeneration = generation; performingAction = true; pendingAction = action
        errorMessage = nil
        infoMessage = nil
        clearReferences()
        defer {
            if actionRequest == operation { actionRequest = nil; performingAction = false; pendingAction = nil }
        }

        do {
            let response = try await repository.performPurchaseReceiptAction(
                organizationId: organizationId,
                receiptId: purchaseReceipt.id,
                action: action,
                idempotencyKey: idempotencyKey(for: action),
                request: BusinessProcurementPurchaseReceiptActionRequest(
                    expectedVersion: purchaseReceipt.version,
                    reason: action == .cancel ? normalizedReason : nil
                )
            )
            guard actionRequest == operation, accessScope.accepts(generation), !Task.isCancelled else { return nil }
            guard matches(response.data) else { conceal(); errorMessage = "El servidor devolvió otra recepción o contexto."; return nil }
            // A mutation acknowledgement updates state, but never grants read access.
            if action == .confirm {
                let references = try await hydrateReferences(for: response.data) {
                    self.actionRequest == operation && self.accessScope.accepts(generation) && !Task.isCancelled
                }
                guard actionRequest == operation, accessScope.accepts(generation), !Task.isCancelled else { return nil }
                referenceOrder = references.order; referenceSupplier = references.supplier; warning = references.warning; referenceGeneration = generation
            }
            guard actionRequest == operation, accessScope.accepts(generation), !Task.isCancelled else { return nil }
            snapshot = response.data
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
                if (error as? APIError)?.requiresProcurementRefresh == true { rejectedVersion = purchaseReceipt.version }
                errorMessage = (error as? APIError).map(purchaseReceiptActionErrorMessage) ?? "No fue posible completar la acción de la recepción."
            }
            return nil
        }
    }

    func linkedOrderLine(
        for receiptLine: BusinessProcurementPurchaseReceiptLineResponse
    ) -> BusinessProcurementPurchaseOrderLineResponse? {
        guard hasLoaded, let orderLineId = receiptLine.purchaseOrderLineId else { return nil }
        return purchaseOrder?.lines.first { $0.id == orderLineId }
    }

    func itemName(for line: BusinessProcurementPurchaseReceiptLineResponse) -> String {
        guard hasLoaded, purchaseReceipt.lines.contains(where: { $0.id == line.id }) else { return "Artículo sin nombre disponible" }
        if let snapshotName = line.itemSnapshot?.localName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .receiptNilIfEmpty {
            return snapshotName
        }
        if let orderName = linkedOrderLine(for: line)?.descriptionSnapshot
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .receiptNilIfEmpty {
            return orderName
        }
        return "Artículo sin nombre disponible"
    }

    private func isActionAllowed(_ action: BusinessPurchaseReceiptAction) -> Bool {
        switch action {
        case .confirm: return canConfirm
        case .cancel: return canCancel
        }
    }

    private func idempotencyKey(for action: BusinessPurchaseReceiptAction) -> IdempotencyKey {
        switch action {
        case .confirm: return actionIdempotencyKeys.confirm
        case .cancel: return actionIdempotencyKeys.cancel
        }
    }

    private func actionSuccessMessage(
        _ action: BusinessPurchaseReceiptAction,
        status: BusinessPurchaseReceiptStatus,
        replayed: Bool
    ) -> String {
        if action == .confirm, status == .confirming {
            return "La confirmación está en proceso. Actualiza el detalle antes de asumir un efecto de inventario."
        }
        if replayed {
            return "La recepción se recuperó de un intento anterior."
        }
        switch action {
        case .confirm:
            return status == .confirmed
                ? "Recepción confirmada correctamente."
                : "El servidor actualizó la recepción. Revisa su estado antes de continuar."
        case .cancel:
            return status == .cancelled
                ? "Recepción cancelada correctamente."
                : "El servidor actualizó la recepción. Revisa su estado antes de continuar."
        }
    }

    private func purchaseReceiptActionErrorMessage(_ error: APIError) -> String {
        let code = error.code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch code {
        case "procurement_version_conflict", "procurement_version_precondition_required", "procurement_invalid_version":
            return "La recepción cambió en el servidor. Actualiza el detalle antes de reintentar."
        case "procurement_state_conflict":
            return "El estado de la recepción cambió. Actualiza el detalle antes de continuar."
        default:
            return error.userMessage
        }
    }

    private func hydrateReferences(
        for receipt: BusinessProcurementPurchaseReceiptResponse, isCurrent: () -> Bool
    ) async throws -> (order: BusinessProcurementPurchaseOrderResponse?, supplier: String?, warning: String?) {
        var order: BusinessProcurementPurchaseOrderResponse?
        var supplier: String?
        guard isCurrent() else { throw CancellationError() }
        if accessPolicy.allows(BusinessProcurementPermission.purchaseOrdersView), let orderId = receipt.purchaseOrderId {
            do {
                let response = try await repository.getPurchaseOrder(organizationId: organizationId, orderId: orderId)
                guard isCurrent() else { throw CancellationError() }
                if response.data.id == orderId, response.data.branchId == receipt.branchId, response.data.supplierId == receipt.supplierId {
                    order = response.data; supplier = response.data.businessSupplierName
                }
            } catch {
                guard isCurrent() else { throw CancellationError() }
                if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
            }
        }
        if accessPolicy.allows(BusinessProcurementPermission.suppliersView), supplier == nil {
            do {
                let response = try await repository.getSupplier(organizationId: organizationId, supplierId: receipt.supplierId)
                guard isCurrent() else { throw CancellationError() }
                if response.data.id == receipt.supplierId { supplier = response.data.businessDisplayName }
            } catch {
                guard isCurrent() else { throw CancellationError() }
                if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
            }
        }
        guard isCurrent() else { throw CancellationError() }
        let warning = supplier == nil || (receipt.purchaseOrderId != nil && order == nil)
            ? "Parte del contexto de proveedor u orden está protegida o no disponible. El contenido de la recepción proviene del servidor." : nil
        return (order, supplier, warning)
    }
}

extension BusinessPurchaseReceiptStatus {
    var businessDisplayName: String {
        switch self {
        case .draft: return "Borrador"
        case .confirming: return "Confirmando"
        case .confirmed: return "Confirmada"
        case .cancelled: return "Cancelada"
        }
    }

    var businessInventoryExplanation: String {
        switch self {
        case .draft:
            return "El borrador todavía no cambia inventario."
        case .confirming:
            return "La confirmación está en proceso; actualiza antes de asumir un efecto de inventario."
        case .confirmed:
            return "La confirmación conserva el efecto autoritativo del backend: solo las cantidades aceptadas de artículos con control de stock generan entrada de inventario, exactamente una vez."
        case .cancelled:
            return "La recepción está cancelada y no genera nuevas entradas de inventario."
        }
    }
}

extension BusinessProcurementPurchaseReceiptResponse {
    var businessLineCountText: String {
        lines.count == 1 ? "1 línea" : "\(lines.count) líneas"
    }

    var businessAttachmentCountText: String {
        attachmentIds.count == 1 ? "1 archivo" : "\(attachmentIds.count) archivos"
    }

    var businessInventoryMovementCountText: String {
        inventoryMovementIds.count == 1
            ? "1 movimiento registrado"
            : "\(inventoryMovementIds.count) movimientos registrados"
    }
}

extension BusinessProcurementPurchaseReceiptLineResponse {
    var businessReceivedQuantityText: String {
        "\(receiptTrimmedDecimal(receivedQuantity.value)) \(receivedQuantity.unitCode)"
    }

    var businessAcceptedQuantityText: String {
        "\(receiptTrimmedDecimal(acceptedQuantity)) \(unitCode)"
    }

    var businessRejectedQuantityText: String {
        "\(receiptTrimmedDecimal(rejectedQuantity)) \(unitCode)"
    }

    var businessTrackedUnitCountText: String {
        trackedUnits.count == 1 ? "1 unidad rastreada" : "\(trackedUnits.count) unidades rastreadas"
    }

    var businessInventoryEvidenceText: String {
        inventoryMovementId == nil
            ? "Sin movimiento de inventario informado"
            : "Movimiento de inventario registrado por el servidor"
    }
}

private func receiptTrimmedDecimal(_ rawValue: String) -> String {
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

private extension Calendar {
    static var businessProcurementUTC: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }
}

private extension String {
    var receiptNilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
