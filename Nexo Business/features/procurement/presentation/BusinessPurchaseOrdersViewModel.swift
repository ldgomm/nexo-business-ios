import Foundation
import Observation

@MainActor
@Observable
final class BusinessPurchaseOrderAccessScope {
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

@MainActor
@Observable
class BusinessPurchaseOrdersViewModel {
    enum StatusFilter: String, CaseIterable, Identifiable, Sendable {
        case all
        case draft
        case sent
        case partiallyReceived
        case received
        case cancelled
        case closed

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "Todos"
            case .draft: return "Borradores"
            case .sent: return "Enviadas"
            case .partiallyReceived: return "Recepción parcial"
            case .received: return "Recibidas"
            case .cancelled: return "Canceladas"
            case .closed: return "Cerradas"
            }
        }

        var apiValues: [BusinessPurchaseOrderStatus] {
            switch self {
            case .all: return []
            case .draft: return [.draft]
            case .sent: return [.sent]
            case .partiallyReceived: return [.partiallyReceived]
            case .received: return [.received]
            case .cancelled: return [.cancelled]
            case .closed: return [.closed]
            }
        }
    }

    private var stored_purchaseOrders: [BusinessProcurementPurchaseOrderResponse] = []
    private var loading = false
    private var requestGeneration: UInt64?
    var isLoading: Bool { loading && requestGeneration == accessScope.generation }
    private var stored_hasMore = false
    private var stored_nextCursor: String?
    private var stored_hasLoaded = false
    var query = "" { didSet { if oldValue != query { conceal() } } }
    var expectedFrom = "" { didSet { if oldValue != expectedFrom { conceal() } } }
    var expectedTo = "" { didSet { if oldValue != expectedTo { conceal() } } }
    var statusFilter: StatusFilter = .all { didSet { if oldValue != statusFilter { conceal() } } }
    var errorMessage: String?
    private var message: String?
    var infoMessage: String? {
        get { hasLoaded ? message : nil }
        set { message = newValue }
    }

    let organizationId: String
    let branchId: String?
    let supplierId: String?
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
    var hasLoaded: Bool { (!isScopedRead || (scopedVisible && scopedContextAvailable)) && stored_hasLoaded && canView && accessPolicy.isModuleActive && !isAccessDenied && accessScope.accepts(readGeneration) }
    var purchaseOrders: [BusinessProcurementPurchaseOrderResponse] { hasLoaded ? stored_purchaseOrders : [] }
    var hasMore: Bool { hasLoaded && stored_hasMore }
    var nextCursor: String? { hasLoaded ? stored_nextCursor : nil }
    func conceal() {
        requestID = nil; readGeneration = nil; loading = false; stored_purchaseOrders = []
        stored_nextCursor = nil; stored_hasMore = false; stored_hasLoaded = false; errorMessage = nil; message = nil
    }

    init(
        organizationId: String,
        branchId: String? = nil,
        supplierId: String? = nil,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        repository: BusinessProcurementRepository,
        accessScope: BusinessPurchaseOrderAccessScope? = nil,
        scopedReadBranchId: String? = nil
    ) {
        self.scopedReadBranchId = scopedReadBranchId
        self.organizationId = organizationId
        self.branchId = branchId?.trimmingCharacters(in: .whitespacesAndNewlines).businessNilIfEmpty
        self.supplierId = supplierId?.trimmingCharacters(in: .whitespacesAndNewlines).businessNilIfEmpty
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
                branchId == scopedReadBranchId && repository is any BusinessPurchaseOrdersScopedReadRepository
        }
        return accessPolicy.allows(BusinessProcurementPermission.purchaseOrdersView)
    }

    var canViewCosts: Bool {
        accessPolicy.allows(BusinessProcurementPermission.purchaseOrdersCostView)
    }

    var canCreate: Bool {
        !isScopedRead && hasLoaded && !isLoading && accessPolicy.canCreatePurchaseOrder &&
        accessPolicy.allows(BusinessProcurementPermission.purchaseOrdersCostView)
    }

    var hasActiveFilters: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !expectedFrom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !expectedTo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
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
        query = ""
        expectedFrom = ""
        expectedTo = ""
        statusFilter = .all
        await load(reset: true)
    }

    func loadNextPageIfNeeded(currentOrder: BusinessProcurementPurchaseOrderResponse) async {
        guard currentOrder.id == stored_purchaseOrders.last?.id else { return }
        guard hasLoaded, hasMore, stored_nextCursor != nil else { return }
        await load(reset: false)
    }

    func replace(_ order: BusinessProcurementPurchaseOrderResponse) {
        // A callback cannot establish filter membership or restore access.
        guard hasLoaded, !isLoading else { return }
        conceal()
    }

    private func isCurrent(_ operation: UUID, _ generation: UInt64) -> Bool {
        requestID == operation && generation == accessScope.generation && !Task.isCancelled &&
            (!isScopedRead || (scopedVisible && scopedContextAvailable))
    }
    private func load(reset: Bool) async {
        guard !Task.isCancelled, !isScopedRead || (scopedVisible && scopedContextAvailable) else { return }
        if reset { conceal() } else { guard hasLoaded, !isLoading else { return } }
        guard validateAccess() else { return }
        guard accessScope.organizationId == organizationId, !organizationId.isEmpty else {
            errorMessage = "Selecciona una organización válida."; return
        }
        guard let dateRange = validatedDateRange() else { return }

        let operation = UUID(); let generation = accessScope.generation
        requestID = operation; requestGeneration = generation; loading = true
        errorMessage = nil
        infoMessage = nil
        defer { if requestID == operation { requestID = nil; loading = false } }

        do {
            let requestFilters = BusinessProcurementPurchaseOrderFilters(branchId: branchId, supplierId: supplierId,
                statuses: statusFilter.apiValues, expectedFrom: dateRange.from, expectedTo: dateRange.to,
                query: query.trimmingCharacters(in: .whitespacesAndNewlines).businessNilIfEmpty,
                limit: 50, cursor: reset ? nil : stored_nextCursor)
            let response: BusinessProcurementPurchaseOrderListResponse
            if let scopedReadBranchId {
                guard let scoped = repository as? any BusinessPurchaseOrdersScopedReadRepository else { throw APIError.invalidURL }
                response = try await scoped.listScopedPurchaseOrders(organizationId: organizationId, branchId: scopedReadBranchId, filters: requestFilters)
            } else { response = try await repository.listPurchaseOrders(organizationId: organizationId, filters: requestFilters) }

            guard isCurrent(operation, generation) else { return }
            guard response.purchaseOrders.allSatisfy({ !$0.id.isEmpty &&
                (branchId == nil || $0.branchId == branchId) && (supplierId == nil || $0.supplierId == supplierId) }) else {
                conceal(); errorMessage = "El servidor devolvió órdenes de otro contexto."; return
            }
            if let scopedReadBranchId, !BusinessOrderPaymentReadsContract.matches(response, organizationId: organizationId,
                    branchId: scopedReadBranchId, filters: requestFilters) {
                conceal(); errorMessage = "La respuesta no corresponde a la sucursal y los filtros solicitados."; return
            }
            if isScopedRead && !reset && !Set(stored_purchaseOrders.map(\.id)).isDisjoint(with: response.purchaseOrders.map(\.id)) {
                conceal(); errorMessage = "La lista cambió durante la consulta. Actualiza para continuar."; return
            }
            if reset {
                guard accessScope.acceptRead(generation) else { return }
                readGeneration = generation
                stored_purchaseOrders = response.purchaseOrders
            } else {
                appendUnique(response.purchaseOrders)
            }
            stored_nextCursor = response.nextCursor
            stored_hasMore = response.hasMore
            stored_hasLoaded = true
            infoMessage = stored_purchaseOrders.isEmpty
                ? "No encontramos órdenes de compra con estos filtros."
                : nil
        } catch {
            guard isCurrent(operation, generation) else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                errorMessage = (error as? APIError)?.userMessage ?? "No fue posible consultar las órdenes de compra."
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
            errorMessage = "No tienes permiso para consultar órdenes de compra."
            infoMessage = nil
            return false
        }
        return true
    }

    private func validatedDateRange() -> (from: String?, to: String?)? {
        let from = expectedFrom.trimmingCharacters(in: .whitespacesAndNewlines).businessNilIfEmpty
        let to = expectedTo.trimmingCharacters(in: .whitespacesAndNewlines).businessNilIfEmpty

        if let from, !Self.isValidDateOnly(from) {
            errorMessage = "La fecha esperada inicial debe usar el formato AAAA-MM-DD."
            infoMessage = nil
            return nil
        }
        if let to, !Self.isValidDateOnly(to) {
            errorMessage = "La fecha esperada final debe usar el formato AAAA-MM-DD."
            infoMessage = nil
            return nil
        }
        if let from, let to, from > to {
            errorMessage = "La fecha esperada inicial no puede ser posterior a la final."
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

    private func appendUnique(_ page: [BusinessProcurementPurchaseOrderResponse]) {
        var knownIds = Set(stored_purchaseOrders.map(\.id))
        for order in page where knownIds.insert(order.id).inserted {
            stored_purchaseOrders.append(order)
        }
    }
}

struct BusinessPurchaseOrderActionIdempotencyKeys: Equatable, Sendable {
    let send: IdempotencyKey
    let cancel: IdempotencyKey
    let close: IdempotencyKey

    static func generate() -> BusinessPurchaseOrderActionIdempotencyKeys {
        BusinessPurchaseOrderActionIdempotencyKeys(
            send: .generate(prefix: "purchase-order-send"),
            cancel: .generate(prefix: "purchase-order-cancel"),
            close: .generate(prefix: "purchase-order-close")
        )
    }
}

@MainActor
@Observable
class BusinessPurchaseOrderDetailViewModel {
    private var snapshot: BusinessProcurementPurchaseOrderResponse?
    private var snapshotGeneration: UInt64
    private var readGeneration: UInt64?
    private var readRequest: UUID?
    private var actionRequest: UUID?
    private var loading = false
    private var performingAction = false
    private var readRequestGeneration: UInt64?
    private var actionGeneration: UInt64?
    private var pendingAction: BusinessPurchaseOrderAction?
    private let orderId: String
    private let branchId: String
    let accessScope: BusinessPurchaseOrderAccessScope
    var isLoading: Bool { loading && readRequestGeneration == accessScope.generation }
    var isPerformingAction: Bool { performingAction && actionGeneration == accessScope.generation }
    var activeAction: BusinessPurchaseOrderAction? { isPerformingAction ? pendingAction : nil }
    var isAccessDenied: Bool { accessScope.organizationId != organizationId || accessScope.isDenied || snapshotGeneration != accessScope.generation }
    private var rejectedVersion: Int64?
    private var actionSnapshot: BusinessProcurementPurchaseOrderResponse? {
        !isAccessDenied && accessPolicy.isModuleActive && !organizationId.isEmpty && !orderId.isEmpty && !branchId.isEmpty ? snapshot : nil
    }
    var hasLoaded: Bool { authorizedPurchaseOrder != nil }
    var authorizedPurchaseOrder: BusinessProcurementPurchaseOrderResponse? {
        canView && accessScope.accepts(readGeneration) ? actionSnapshot : nil
    }
    var purchaseOrder: BusinessProcurementPurchaseOrderResponse {
        authorizedPurchaseOrder ?? BusinessProcurementPurchaseOrderResponse(id: "", branchId: "", supplierId: "", orderNumber: "Orden de compra",
            status: .draft, currency: "", lines: [], subtotal: nil, discountTotal: nil, taxTotal: nil, total: nil, expectedDate: nil,
            supplierSnapshot: BusinessProcurementSupplierSnapshotResponse(supplierId: "", legalName: "", tradeName: nil, identificationType: nil,
                identificationNumber: nil, paymentTerms: BusinessProcurementPaymentTermsResponse(mode: "IMMEDIATE", netDays: nil, label: nil, notes: nil), defaultCurrency: ""),
            paymentTermsSnapshot: BusinessProcurementPaymentTermsResponse(mode: "IMMEDIATE", netDays: nil, label: nil, notes: nil), notes: nil, attachmentIds: [],
            createdAt: "", createdBy: "", updatedAt: "", updatedBy: "", sentAt: nil, sentBy: nil, closedAt: nil, closedBy: nil, closeReason: nil,
            cancelledAt: nil, cancelledBy: nil, cancellationReason: nil, version: 0)
    }
    func conceal() {
        snapshot = nil; readGeneration = nil; readRequest = nil; actionRequest = nil
        loading = false; performingAction = false; pendingAction = nil; errorMessage = nil; message = nil
    }
    var errorMessage: String?
    private var message: String?
    var infoMessage: String? {
        get { actionSnapshot != nil ? message : nil }
        set { message = newValue }
    }

    let organizationId: String
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository
    private let actionIdempotencyKeys: BusinessPurchaseOrderActionIdempotencyKeys

    init(
        organizationId: String,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        purchaseOrder: BusinessProcurementPurchaseOrderResponse,
        repository: BusinessProcurementRepository,
        actionIdempotencyKeys: BusinessPurchaseOrderActionIdempotencyKeys? = nil,
        accessScope: BusinessPurchaseOrderAccessScope? = nil
    ) {
        self.organizationId = organizationId
        self.accessPolicy = BusinessProcurementAccessPolicy(
            activeModules: activeModules,
            effectivePermissions: effectivePermissions
        )
        let resolvedAccess = accessScope ?? BusinessPurchaseOrderAccessScope(organizationId: organizationId)
        self.accessScope = resolvedAccess; self.snapshotGeneration = resolvedAccess.generation
        self.orderId = purchaseOrder.id; self.branchId = purchaseOrder.branchId
        self.snapshot = purchaseOrder
        self.repository = repository
        self.actionIdempotencyKeys = actionIdempotencyKeys ?? .generate()
    }

    var canView: Bool {
        accessPolicy.allows(BusinessProcurementPermission.purchaseOrdersView)
    }

    var canViewCosts: Bool {
        accessPolicy.allows(BusinessProcurementPermission.purchaseOrdersCostView)
    }

    var canEdit: Bool {
        guard rejectedVersion == nil, let purchaseOrder = actionSnapshot else { return false }
        return accessPolicy.canEditPurchaseOrder(status: purchaseOrder.status) &&
        canViewCosts &&
        purchaseOrder.lines.allSatisfy { $0.unitCost != nil && $0.discountAmount != nil }
    }

    var canSend: Bool {
        guard rejectedVersion == nil, let purchaseOrder = actionSnapshot else { return false }
        return accessPolicy.canSendPurchaseOrder(status: purchaseOrder.status) && canViewCosts
    }

    var canCancel: Bool {
        guard rejectedVersion == nil, let purchaseOrder = actionSnapshot else { return false }
        return accessPolicy.canCancelPurchaseOrder(status: purchaseOrder.status)
    }

    var canClose: Bool {
        guard rejectedVersion == nil, let purchaseOrder = actionSnapshot else { return false }
        return accessPolicy.canClosePurchaseOrder(status: purchaseOrder.status)
    }

    var canReceive: Bool {
        guard rejectedVersion == nil, let purchaseOrder = actionSnapshot else { return false }
        return accessPolicy.canReceivePurchaseOrder(status: purchaseOrder.status)
    }

    var canViewLinkedReceipts: Bool {
        hasLoaded && accessPolicy.allows(BusinessProcurementPermission.purchaseReceiptsView)
    }

    var hasAvailableActions: Bool {
        hasLoaded && (canEdit || canSend || canCancel || canClose || canReceive)
    }

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await refresh()
    }

    func refresh() async {
        guard !Task.isCancelled else { return }
        conceal()
        guard !orderId.isEmpty, !branchId.isEmpty, !organizationId.isEmpty, accessScope.organizationId == organizationId else {
            errorMessage = "Selecciona una orden válida."; return
        }
        guard accessPolicy.isModuleActive else {
            errorMessage = "El módulo Compras no está activo para esta organización."
            return
        }
        guard canView else {
            errorMessage = "No tienes permiso para consultar esta orden de compra."
            return
        }
        guard !isLoading else { return }

        let operation = UUID(); let generation = accessScope.generation
        readRequest = operation; readRequestGeneration = generation; loading = true
        errorMessage = nil
        infoMessage = nil
        defer { if readRequest == operation { readRequest = nil; loading = false } }

        do {
            let response = try await repository.getPurchaseOrder(
                organizationId: organizationId,
                orderId: orderId
            )
            guard readRequest == operation, generation == accessScope.generation, !Task.isCancelled else { return }
            guard response.data.id == orderId, response.data.branchId == branchId else {
                errorMessage = "El servidor devolvió otra orden o sucursal."; return
            }
            guard accessScope.acceptRead(generation) else { return }
            guard response.data.version > (rejectedVersion ?? 0) else {
                errorMessage = "El servidor aún no devolvió la versión actual. Vuelve a consultar el detalle."
                return
            }
            rejectedVersion = nil
            snapshot = response.data; readGeneration = generation; snapshotGeneration = generation
        } catch {
            guard readRequest == operation, generation == accessScope.generation, !Task.isCancelled else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                errorMessage = (error as? APIError)?.userMessage ?? "No fue posible consultar la orden."
            }
        }
    }

    func replace(_ order: BusinessProcurementPurchaseOrderResponse) {
        guard hasLoaded, order.id == orderId, order.branchId == branchId else { return }
        conceal()
    }

    func recordCreatedReceipt(_ receipt: BusinessProcurementPurchaseReceiptResponse) {
        guard hasLoaded, receipt.purchaseOrderId == orderId, receipt.branchId == branchId else { return }
        errorMessage = nil
        infoMessage = "Recepción \(receipt.receiptNumber) creada como borrador. Revisa y confirma la recepción para que el backend aplique el efecto de inventario."
    }

    func perform(
        action: BusinessPurchaseOrderAction,
        reason: String? = nil
    ) async -> BusinessProcurementPurchaseOrderResponse? {
        guard !isPerformingAction, !isLoading, !Task.isCancelled else { return nil }
        guard let purchaseOrder = actionSnapshot else { errorMessage = BusinessReadAccessState.restrictedMessage; return nil }
        guard rejectedVersion == nil else { return nil }
        guard isActionAllowed(action) else {
            errorMessage = "La acción ya no está disponible para el estado actual o tus permisos."
            return nil
        }
        guard purchaseOrder.version > 0 else {
            errorMessage = "No se encontró una versión válida de la orden."
            return nil
        }

        let normalizedReason = reason?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .businessNilIfEmpty
        if action != .send, normalizedReason == nil {
            errorMessage = action == .cancel
                ? "Ingresa el motivo de cancelación."
                : "Ingresa el motivo de cierre."
            return nil
        }

        let operation = UUID(); let generation = accessScope.generation
        actionRequest = operation; actionGeneration = generation
        performingAction = true; pendingAction = action
        errorMessage = nil
        infoMessage = nil
        defer {
            if actionRequest == operation { actionRequest = nil; performingAction = false; pendingAction = nil }
        }

        do {
            let response = try await repository.performPurchaseOrderAction(
                organizationId: organizationId,
                orderId: orderId,
                action: action,
                idempotencyKey: idempotencyKey(for: action),
                request: BusinessProcurementPurchaseOrderActionRequest(
                    expectedVersion: purchaseOrder.version,
                    reason: normalizedReason
                )
            )
            guard actionRequest == operation, generation == accessScope.generation, !isAccessDenied, !Task.isCancelled else { return nil }
            guard response.data.id == orderId, response.data.branchId == branchId else {
                conceal(); errorMessage = "El servidor devolvió otra orden o sucursal."; return nil
            }
            snapshot = response.data
            infoMessage = actionSuccessMessage(
                action,
                replayed: response.meta.idempotencyReplayed == true
            )
            return response.data
        } catch {
            guard actionRequest == operation, generation == accessScope.generation, !isAccessDenied, !Task.isCancelled else { return nil }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                if (error as? APIError)?.requiresProcurementRefresh == true { rejectedVersion = purchaseOrder.version }
                errorMessage = (error as? APIError).map(purchaseOrderActionErrorMessage) ?? "No fue posible completar la acción."
            }
            return nil
        }
    }

    private func isActionAllowed(_ action: BusinessPurchaseOrderAction) -> Bool {
        switch action {
        case .send: return canSend
        case .cancel: return canCancel
        case .close: return canClose
        }
    }

    private func idempotencyKey(for action: BusinessPurchaseOrderAction) -> IdempotencyKey {
        switch action {
        case .send: return actionIdempotencyKeys.send
        case .cancel: return actionIdempotencyKeys.cancel
        case .close: return actionIdempotencyKeys.close
        }
    }

    private func actionSuccessMessage(
        _ action: BusinessPurchaseOrderAction,
        replayed: Bool
    ) -> String {
        if replayed {
            return "La orden se recuperó de un intento anterior."
        }
        switch action {
        case .send: return "Orden enviada correctamente."
        case .cancel: return "Orden cancelada correctamente."
        case .close: return "Orden cerrada correctamente."
        }
    }

    private func purchaseOrderActionErrorMessage(_ error: APIError) -> String {
        let code = error.code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch code {
        case "procurement_version_conflict", "procurement_version_precondition_required", "procurement_invalid_version":
            return "La orden cambió en el servidor. Actualiza el detalle antes de reintentar."
        case "procurement_state_conflict":
            return "El estado de la orden cambió. Actualiza el detalle antes de continuar."
        default:
            return error.userMessage
        }
    }
}

extension BusinessPurchaseOrderStatus {
    var businessDisplayName: String {
        switch self {
        case .draft: return "Borrador"
        case .sent: return "Enviada"
        case .partiallyReceived: return "Parcialmente recibida"
        case .received: return "Recibida"
        case .cancelled: return "Cancelada"
        case .closed: return "Cerrada"
        }
    }
}

extension BusinessProcurementSupplierSnapshotResponse {
    var businessDisplayName: String {
        tradeName?.trimmingCharacters(in: .whitespacesAndNewlines).businessNilIfEmpty ?? legalName
    }

    var businessLegalNameDetail: String? {
        let normalizedTradeName = tradeName?.trimmingCharacters(in: .whitespacesAndNewlines).businessNilIfEmpty
        guard normalizedTradeName != nil, normalizedTradeName != legalName else { return nil }
        return legalName
    }
}

extension BusinessProcurementPurchaseOrderResponse {
    var businessSupplierName: String {
        supplierSnapshot.businessDisplayName
    }

    var businessLineCountText: String {
        lines.count == 1 ? "1 línea" : "\(lines.count) líneas"
    }
}

extension BusinessProcurementPurchaseOrderLineResponse {
    var businessOrderedQuantityText: String {
        "\(businessTrimmedDecimal(orderedQuantity.value)) \(orderedQuantity.unitCode)"
    }

    var businessReceivedQuantityText: String {
        "\(businessTrimmedDecimal(receivedQuantity)) \(orderedQuantity.unitCode)"
    }
}

extension BusinessProcurementMoneyResponse {
    func businessDisplayText(locale: Locale = .current) -> String {
        guard let decimal = Decimal(
            string: amount,
            locale: Locale(identifier: "en_US_POSIX")
        ) else {
            return "\(currency) \(businessTrimmedDecimal(amount))"
        }

        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        return formatter.string(from: decimal as NSDecimalNumber)
            ?? "\(currency) \(businessTrimmedDecimal(amount))"
    }
}

private func businessTrimmedDecimal(_ rawValue: String) -> String {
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
    var businessNilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
