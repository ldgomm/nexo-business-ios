//
//  BusinessSupplierPaymentsViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 15/7/26.
//
import Foundation
import Observation

@MainActor
@Observable
final class BusinessSupplierPaymentAccessScope {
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

struct BusinessSupplierPaymentPresentation: Equatable, Identifiable, Sendable {
    let payment: BusinessProcurementSupplierPaymentResponse
    let supplierName: String?

    var id: String { payment.id }

    var businessSupplierName: String {
        supplierName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierPaymentNilIfEmpty
            ?? "Proveedor no disponible"
    }
}

@MainActor
@Observable
class BusinessSupplierPaymentsViewModel {
    enum StatusFilter: String, CaseIterable, Identifiable, Sendable {
        case all
        case processing
        case recorded
        case voiding
        case voided

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "Todos"
            case .processing: return "Procesando"
            case .recorded: return "Registrados"
            case .voiding: return "Anulando"
            case .voided: return "Anulados"
            }
        }

        var apiValues: [BusinessSupplierPaymentStatus] {
            switch self {
            case .all: return []
            case .processing: return [.processing]
            case .recorded: return [.recorded]
            case .voiding: return [.voiding]
            case .voided: return [.voided]
            }
        }
    }

    enum MethodFilter: String, CaseIterable, Identifiable, Sendable {
        case all
        case cash
        case bankTransfer
        case cardManual
        case cardGateway
        case digitalWallet
        case other

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "Todos"
            case .cash: return "Efectivo"
            case .bankTransfer: return "Transferencia bancaria"
            case .cardManual: return "Tarjeta manual"
            case .cardGateway: return "Pasarela de tarjeta"
            case .digitalWallet: return "Billetera digital"
            case .other: return "Otro"
            }
        }

        var apiValue: String? {
            switch self {
            case .all: return nil
            case .cash: return "CASH"
            case .bankTransfer: return "BANK_TRANSFER"
            case .cardManual: return "CARD_MANUAL"
            case .cardGateway: return "CARD_GATEWAY"
            case .digitalWallet: return "DIGITAL_WALLET"
            case .other: return "OTHER"
            }
        }
    }

    private var storedPayments: [BusinessSupplierPaymentPresentation] = []
    private var storedHasMore = false
    private var storedNextCursor: String?
    private var storedInfoMessage: String?
    private var storedReferenceWarning: String?
    private var loading = false
    private var requestID: UUID?
    private var requestGeneration: UInt64?
    private var readGeneration: UInt64?
    var query = "" { didSet { if oldValue != query { conceal() } } }
    var paymentFrom = "" { didSet { if oldValue != paymentFrom { conceal() } } }
    var paymentTo = "" { didSet { if oldValue != paymentTo { conceal() } } }
    var statusFilter: StatusFilter = .all { didSet { if oldValue != statusFilter { conceal() } } }
    var methodFilter: MethodFilter = .all { didSet { if oldValue != methodFilter { conceal() } } }
    private var storedErrorMessage: String?
    private var errorGeneration: UInt64?
    var errorMessage: String? {
        get { errorGeneration == accessScope.generation ? storedErrorMessage : nil }
        set { storedErrorMessage = newValue; errorGeneration = accessScope.generation }
    }
    let organizationId: String
    let branchId: String?
    let supplierId: String?
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository
    let accessScope: BusinessSupplierPaymentAccessScope
    let scopedReadBranchId: String?
    private var scopedVisible = false
    private var scopedContextAvailable = true
    var isScopedRead: Bool { scopedReadBranchId != nil }
    var canOpenDetail: Bool { !isScopedRead && hasLoaded }

    init(
        organizationId: String,
        branchId: String? = nil,
        supplierId: String? = nil,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        repository: BusinessProcurementRepository,
        accessScope: BusinessSupplierPaymentAccessScope? = nil,
        scopedReadBranchId: String? = nil
    ) {
        self.scopedReadBranchId = scopedReadBranchId
        self.organizationId = organizationId
        self.branchId = branchId?.trimmingCharacters(in: .whitespacesAndNewlines).supplierPaymentNilIfEmpty
        self.supplierId = supplierId?.trimmingCharacters(in: .whitespacesAndNewlines).supplierPaymentNilIfEmpty
        self.accessPolicy = BusinessProcurementAccessPolicy(activeModules: activeModules, effectivePermissions: effectivePermissions)
        self.repository = repository
        self.accessScope = accessScope ?? BusinessSupplierPaymentAccessScope(organizationId: organizationId)
    }
    var canView: Bool {
        if let scopedReadBranchId {
            return accessPolicy.isModuleActive && BusinessPurchaseReadsContract.identifier(scopedReadBranchId) &&
                branchId == scopedReadBranchId && repository is any BusinessSupplierPaymentsScopedReadRepository
        }
        return accessPolicy.allows(BusinessProcurementPermission.supplierPaymentsView)
    }
    var canFilterByMethod: Bool {
        !isScopedRead && accessPolicy.allows(BusinessProcurementPermission.supplierPaymentsSensitiveView)
    }
    var isAccessDenied: Bool {
        accessScope.organizationId != organizationId || accessScope.isDenied ||
        (readGeneration.map { $0 != accessScope.generation } ?? false)
    }
    var hasLoaded: Bool { (!isScopedRead || (scopedVisible && scopedContextAvailable)) && canView && !isAccessDenied && accessScope.accepts(readGeneration) }
    var supplierPayments: [BusinessSupplierPaymentPresentation] { hasLoaded ? storedPayments : [] }
    var hasMore: Bool { hasLoaded && storedHasMore }
    var nextCursor: String? { hasLoaded ? storedNextCursor : nil }
    var infoMessage: String? { hasLoaded ? storedInfoMessage : nil }
    var referenceWarning: String? { hasLoaded ? storedReferenceWarning : nil }
    var isLoading: Bool { loading && requestGeneration == accessScope.generation }
    var hasActiveFilters: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !paymentFrom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !paymentTo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || statusFilter != .all || methodFilter != .all
    }
    func conceal() {
        requestID = nil; readGeneration = nil; loading = false; storedPayments = []
        storedHasMore = false; storedNextCursor = nil; storedInfoMessage = nil; storedReferenceWarning = nil; errorMessage = nil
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
    func loadIfNeeded() async { if !hasLoaded { await load(reset: true) } }
    func refresh() async { await load(reset: true) }
    func search() async { await load(reset: true) }
    func clearFilters() async {
        query = ""; paymentFrom = ""; paymentTo = ""; statusFilter = .all; methodFilter = .all
        await load(reset: true)
    }
    func loadNextPageIfNeeded(currentPayment: BusinessSupplierPaymentPresentation) async {
        guard hasLoaded, hasMore, nextCursor != nil, currentPayment.id == supplierPayments.last?.id else { return }
        await load(reset: false)
    }
    func replace(_ payment: BusinessProcurementSupplierPaymentResponse) {
        // A callback does not establish membership in a filtered server result.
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
        guard validateAccess(), let dates = validatedPaymentDateRange() else { return }
        guard methodFilter == .all || canFilterByMethod else {
            errorMessage = "No tienes permiso para filtrar por método de pago."; return
        }
        let operation = UUID(); let generation = accessScope.generation
        requestID = operation; requestGeneration = generation; loading = true
        errorMessage = nil; storedInfoMessage = nil; storedReferenceWarning = nil
        defer { if requestID == operation { requestID = nil; loading = false } }
        do {
            let requestFilters = BusinessProcurementSupplierPaymentFilters(branchId: branchId, supplierId: supplierId,
                statuses: statusFilter.apiValues, paymentFrom: dates.from, paymentTo: dates.to, method: methodFilter.apiValue,
                query: query.trimmingCharacters(in: .whitespacesAndNewlines).supplierPaymentNilIfEmpty,
                limit: 50, cursor: reset ? nil : storedNextCursor)
            let response: BusinessProcurementSupplierPaymentListResponse
            if let scopedReadBranchId {
                guard let scoped = repository as? any BusinessSupplierPaymentsScopedReadRepository else { throw APIError.invalidURL }
                response = try await scoped.listScopedSupplierPayments(organizationId: organizationId, branchId: scopedReadBranchId, filters: requestFilters)
            } else { response = try await repository.listSupplierPayments(organizationId: organizationId, filters: requestFilters) }
            guard isCurrent(operation, generation) else { return }
            guard response.supplierPayments.allSatisfy({ matchesCurrentContext($0) }) else {
                conceal(); errorMessage = "La respuesta no corresponde a los filtros del pago actuales."; return
            }
            if let scopedReadBranchId, !BusinessOrderPaymentReadsContract.matches(response, organizationId: organizationId,
                    branchId: scopedReadBranchId, filters: requestFilters) {
                conceal(); errorMessage = "La respuesta no corresponde a la sucursal y los filtros solicitados."; return
            }
            if isScopedRead && !reset && !Set(storedPayments.map(\.id)).isDisjoint(with: response.supplierPayments.map(\.id)) {
                conceal(); errorMessage = "La lista cambió durante la consulta. Actualiza para continuar."; return
            }
            var names: [String: String] = [:]
            for row in storedPayments { if let name = row.supplierName { names[row.payment.supplierId] = name } }
            var attempted = Set<String>()
            for payment in response.supplierPayments where names[payment.supplierId] == nil {
                guard isCurrent(operation, generation) else { return }
                guard !isScopedRead, accessPolicy.allows(BusinessProcurementPermission.suppliersView), attempted.insert(payment.supplierId).inserted else { continue }
                do {
                    let supplier = try await repository.getSupplier(organizationId: organizationId, supplierId: payment.supplierId)
                    guard isCurrent(operation, generation) else { return }
                    if supplier.data.id == payment.supplierId { names[payment.supplierId] = supplier.data.businessDisplayName }
                } catch {
                    guard isCurrent(operation, generation) else { return }
                    if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
                }
            }
            guard isCurrent(operation, generation), accessScope.acceptRead(generation) else { return }
            var known = Set(reset ? [] : storedPayments.map(\.id))
            if reset { storedPayments = [] }
            for payment in response.supplierPayments where known.insert(payment.id).inserted {
                storedPayments.append(BusinessSupplierPaymentPresentation(payment: payment, supplierName: names[payment.supplierId]))
            }
            readGeneration = generation; storedHasMore = response.hasMore; storedNextCursor = response.nextCursor
            storedInfoMessage = storedPayments.isEmpty ? "No encontramos pagos a proveedores con estos filtros." : nil
            if storedPayments.contains(where: { $0.supplierName == nil }) {
                storedReferenceWarning = "Algunos nombres de proveedor están protegidos o no disponibles. Los pagos, estados e importes siguen siendo consultables."
            }
        } catch {
            guard isCurrent(operation, generation) else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if error is CancellationError { conceal() }
            else { errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription }
        }
    }
    private func validateAccess() -> Bool {
        guard accessPolicy.isModuleActive else { errorMessage = "El módulo Compras no está activo para esta organización."; return false }
        guard canView else { errorMessage = "No tienes permiso para consultar pagos a proveedores."; return false }
        guard !organizationId.isEmpty, accessScope.organizationId == organizationId else { errorMessage = "Selecciona una organización válida."; return false }
        return true
    }
    private func matchesCurrentContext(_ payment: BusinessProcurementSupplierPaymentResponse) -> Bool {
        guard !payment.id.isEmpty, !payment.supplierId.isEmpty else { return false }
        if let branchId, payment.branchId != branchId { return false }
        if let supplierId, payment.supplierId != supplierId { return false }
        if !statusFilter.apiValues.isEmpty, !statusFilter.apiValues.contains(payment.status) { return false }
        if let method = methodFilter.apiValue, payment.method?.uppercased() != method { return false }
        let from = paymentFrom.trimmingCharacters(in: .whitespacesAndNewlines).supplierPaymentNilIfEmpty
        let to = paymentTo.trimmingCharacters(in: .whitespacesAndNewlines).supplierPaymentNilIfEmpty
        if let from, payment.paymentDate < from { return false }
        if let to, payment.paymentDate > to { return false }
        // The scoped contract validates the public payment number; protected reference fields are not searched.
        return true
    }

    private func validatedPaymentDateRange() -> (from: String?, to: String?)? {
        let from = paymentFrom
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierPaymentNilIfEmpty
        let to = paymentTo
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierPaymentNilIfEmpty

        if let from, !Self.isValidDateOnly(from) {
            errorMessage = "La fecha inicial del pago debe usar el formato AAAA-MM-DD."
            return nil
        }
        if let to, !Self.isValidDateOnly(to) {
            errorMessage = "La fecha final del pago debe usar el formato AAAA-MM-DD."
            return nil
        }
        if let from, let to, from > to {
            errorMessage = "La fecha inicial del pago no puede ser posterior a la final."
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
}

@MainActor
@Observable
class BusinessSupplierPaymentDetailViewModel {
    private let identity: BusinessProcurementSupplierPaymentResponse
    private var storedPayment: BusinessProcurementSupplierPaymentResponse?
    private var storedSupplierName: String?
    private var storedPayableReferences: [String: String] = [:]
    private var storedInfoMessage: String?
    private var storedReferenceWarning: String?
    private var contextGeneration: UInt64?
    private var readGeneration: UInt64?
    private var requestID: UUID?
    private var requestGeneration: UInt64?
    private var loading = false
    private var voiding = false
    private var storedAuthorizationID: UUID?
    private var storedErrorMessage: String?
    private var errorGeneration: UInt64?
    var errorMessage: String? {
        get { errorGeneration == accessScope.generation ? storedErrorMessage : nil }
        set { storedErrorMessage = newValue; errorGeneration = accessScope.generation }
    }
    let organizationId: String
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository
    let accessScope: BusinessSupplierPaymentAccessScope
    private let voidIdempotencyKey: IdempotencyKey

    init(
        organizationId: String,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        supplierPayment: BusinessProcurementSupplierPaymentResponse,
        supplierName: String? = nil,
        repository: BusinessProcurementRepository,
        voidIdempotencyKey: IdempotencyKey? = nil,
        accessScope: BusinessSupplierPaymentAccessScope? = nil
    ) {
        self.organizationId = organizationId
        self.accessPolicy = BusinessProcurementAccessPolicy(activeModules: activeModules, effectivePermissions: effectivePermissions)
        self.identity = supplierPayment; self.storedPayment = supplierPayment
        self.repository = repository
        self.voidIdempotencyKey = voidIdempotencyKey ?? .generate(prefix: "supplier-payment-void")
        let scope = accessScope ?? BusinessSupplierPaymentAccessScope(organizationId: organizationId)
        self.accessScope = scope; self.contextGeneration = scope.generation
    }
    var canView: Bool { accessPolicy.allows(BusinessProcurementPermission.supplierPaymentsView) }
    var hasCurrentContext: Bool {
        canView && !organizationId.isEmpty && accessScope.organizationId == organizationId && accessScope.accepts(contextGeneration)
    }
    var isAccessDenied: Bool {
        accessScope.organizationId != organizationId || accessScope.isDenied ||
        (contextGeneration.map { $0 != accessScope.generation } ?? false)
    }
    var hasLoaded: Bool { hasCurrentContext && storedPayment != nil && accessScope.accepts(readGeneration) }
    var authorizedSupplierPayment: BusinessProcurementSupplierPaymentResponse? { hasLoaded ? storedPayment : nil }
    // Retains the existing action contract for an explicitly supplied payment and version.
    // The native detail and action sheet use the separate authorized-read gate.
    var supplierPayment: BusinessProcurementSupplierPaymentResponse { hasCurrentContext ? (storedPayment ?? .concealedSupplierPayment) : .concealedSupplierPayment }
    var supplierName: String? { hasLoaded ? storedSupplierName : nil }
    var payableReferences: [String: String] { hasLoaded ? storedPayableReferences : [:] }
    var infoMessage: String? { hasCurrentContext ? storedInfoMessage : nil }
    var referenceWarning: String? { hasLoaded ? storedReferenceWarning : nil }
    var authorizationID: UUID? { hasLoaded ? storedAuthorizationID : nil }
    var canViewSensitiveEvidence: Bool { hasCurrentContext && accessPolicy.allows(BusinessProcurementPermission.supplierPaymentsSensitiveView) }
    private var rejectedVersion: Int64?
    var canVoid: Bool { rejectedVersion == nil && hasCurrentContext && accessPolicy.canVoidSupplierPayment(status: supplierPayment.status) }
    var isLoading: Bool { loading && requestGeneration == accessScope.generation }
    var isVoiding: Bool { voiding && requestGeneration == accessScope.generation }
    var isBusy: Bool { isLoading || isVoiding }
    var businessSupplierName: String { supplierName?.trimmingCharacters(in: .whitespacesAndNewlines).supplierPaymentNilIfEmpty ?? "Proveedor no disponible" }
    var visibleReference: String? {
        guard hasLoaded, canViewSensitiveEvidence else { return nil }
        return supplierPayment.reference?.trimmingCharacters(in: .whitespacesAndNewlines).supplierPaymentNilIfEmpty
    }
    var visibleNotes: String? {
        guard hasLoaded, canViewSensitiveEvidence else { return nil }
        return supplierPayment.notes?.trimmingCharacters(in: .whitespacesAndNewlines).supplierPaymentNilIfEmpty
    }
    func allocationTitle(for allocation: BusinessProcurementSupplierPaymentAllocationResponse, index: Int) -> String {
        guard hasLoaded, supplierPayment.allocations.contains(where: { $0.id == allocation.id && $0.payableId == allocation.payableId }) else { return "Cuenta por pagar" }
        return payableReferences[allocation.payableId] ?? "Cuenta por pagar \(index + 1)"
    }
    func conceal() {
        storedPayment = nil; storedSupplierName = nil; storedPayableReferences = [:]
        storedInfoMessage = nil; storedReferenceWarning = nil; contextGeneration = nil; readGeneration = nil
        storedAuthorizationID = nil; requestID = nil; loading = false; voiding = false; errorMessage = nil
    }
    func cancelPendingVoid() { if isVoiding { conceal() } }
    func loadIfNeeded() async { if !hasLoaded { await refresh() } }
    func replace(_ payment: BusinessProcurementSupplierPaymentResponse) {
        guard hasLoaded, !isBusy, matchesIdentity(payment) else { return }
        conceal()
    }
    private func isCurrent(_ operation: UUID, _ generation: UInt64) -> Bool {
        requestID == operation && generation == accessScope.generation && !Task.isCancelled
    }
    private func matchesIdentity(_ payment: BusinessProcurementSupplierPaymentResponse) -> Bool {
        !identity.id.isEmpty && payment.id == identity.id && payment.branchId == identity.branchId &&
        payment.supplierId == identity.supplierId && payment.currency.uppercased() == identity.currency.uppercased()
    }
    func refresh() async {
        guard !Task.isCancelled else { return }
        conceal()
        guard accessPolicy.isModuleActive else { errorMessage = "El módulo Compras no está activo para esta organización."; return }
        guard canView else { errorMessage = "No tienes permiso para consultar este pago a proveedor."; return }
        guard !organizationId.isEmpty, accessScope.organizationId == organizationId, !identity.id.isEmpty else { errorMessage = "Selecciona una organización válida."; return }
        let operation = UUID(); let generation = accessScope.generation
        requestID = operation; requestGeneration = generation; loading = true
        defer { if requestID == operation { requestID = nil; loading = false } }
        do {
            let response = try await repository.getSupplierPayment(organizationId: organizationId, paymentId: identity.id)
            guard isCurrent(operation, generation) else { return }
            guard matchesIdentity(response.data) else { errorMessage = "La respuesta no corresponde a este pago a proveedor."; return }
            let references = try await readReferences(for: response.data, operation: operation, generation: generation)
            guard isCurrent(operation, generation), accessScope.acceptRead(generation) else { return }
            guard response.data.version > (rejectedVersion ?? 0) else {
                errorMessage = "Falta la versión actual del pago. Vuelve a consultar el detalle."
                return
            }
            rejectedVersion = nil
            storedPayment = response.data; storedSupplierName = references.supplier
            storedPayableReferences = references.payables; storedReferenceWarning = references.warning
            contextGeneration = generation; readGeneration = generation; storedAuthorizationID = UUID()
        } catch {
            guard isCurrent(operation, generation) else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if error is CancellationError { conceal() }
            else { errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription }
        }
    }
    func void(reason: String) async -> BusinessProcurementSupplierPaymentResponse? {
        guard !Task.isCancelled, !isBusy else { return nil }
        guard accessPolicy.isModuleActive else { errorMessage = "El módulo Compras no está activo para esta organización."; return nil }
        guard canView else { errorMessage = "No tienes permiso para consultar este pago a proveedor."; return nil }
        guard accessPolicy.allows(BusinessProcurementPermission.supplierPaymentsVoid) else { errorMessage = "No tienes permiso para anular pagos a proveedores."; return nil }
        guard hasCurrentContext, let current = storedPayment else { errorMessage = BusinessReadAccessState.restrictedMessage; return nil }
        guard rejectedVersion == nil else { return nil }
        guard current.status == .recorded else { errorMessage = "Solo un pago registrado puede anularse. Actualiza el detalle para confirmar su estado."; return nil }
        guard current.version > 0 else { errorMessage = "No se encontró una versión válida del pago."; return nil }
        let normalizedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedReason.isEmpty else { errorMessage = "Ingresa el motivo de anulación."; return nil }
        let operation = UUID(); let generation = accessScope.generation
        requestID = operation; requestGeneration = generation; voiding = true
        errorMessage = nil; storedInfoMessage = nil
        defer {
            if requestID == operation {
                if Task.isCancelled { conceal() }
                else { requestID = nil; voiding = false }
            }
        }
        do {
            let response = try await repository.voidSupplierPayment(organizationId: organizationId, paymentId: current.id,
                idempotencyKey: voidIdempotencyKey,
                request: BusinessProcurementSupplierPaymentVoidRequest(reason: normalizedReason, expectedVersion: current.version))
            guard isCurrent(operation, generation), hasCurrentContext else { return nil }
            guard matchesIdentity(response.data),
                  Set(response.data.allocations.map(\.payableId)) == Set(current.allocations.map(\.payableId)) else {
                conceal(); errorMessage = "La respuesta de anulación no corresponde a este pago y sus aplicaciones. Actualiza el detalle."; return nil
            }
            storedPayment = response.data
            // Preserve existing read credit only; action acknowledgements cannot recover a denied read.
            storedPayableReferences = [:]; storedReferenceWarning = nil
            storedInfoMessage = voidSuccessMessage(status: response.data.status, replayed: response.meta.idempotencyReplayed == true)
            return response.data
        } catch {
            guard isCurrent(operation, generation) else { return nil }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if error is CancellationError { conceal() }
            else if let error = error as? APIError {
                if error.requiresProcurementRefresh { rejectedVersion = current.version }
                errorMessage = supplierPaymentVoidErrorMessage(error)
            }
            else { errorMessage = error.localizedDescription }
            return nil
        }
    }
    private func readReferences(for payment: BusinessProcurementSupplierPaymentResponse, operation: UUID, generation: UInt64)
        async throws -> (supplier: String?, payables: [String: String], warning: String?) {
        var name: String?
        var labels: [String: String] = [:]
        var unavailable = false
        if accessPolicy.allows(BusinessProcurementPermission.suppliersView) {
            do {
                let supplier = try await repository.getSupplier(organizationId: organizationId, supplierId: payment.supplierId)
                guard isCurrent(operation, generation) else { throw CancellationError() }
                if supplier.data.id == payment.supplierId { name = supplier.data.businessDisplayName }
            } catch {
                guard isCurrent(operation, generation) else { throw CancellationError() }
                if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
            }
        }
        if name == nil { unavailable = true }
        var attempted = Set<String>()
        for allocation in payment.allocations {
            guard isCurrent(operation, generation) else { throw CancellationError() }
            guard accessPolicy.allows(BusinessProcurementPermission.payablesView) else { unavailable = true; continue }
            guard attempted.insert(allocation.payableId).inserted else { continue }
            do {
                let response = try await repository.getPayable(organizationId: organizationId, payableId: allocation.payableId, asOf: nil)
                guard isCurrent(operation, generation) else { throw CancellationError() }
                let payable = response.data
                guard !payable.id.isEmpty, payable.id == allocation.payableId, payable.branchId == payment.branchId,
                      payable.supplierId == payment.supplierId, payable.currency.uppercased() == payment.currency.uppercased() else { unavailable = true; continue }
                var label: String
                switch payable.sourceType.uppercased() {
                case "SUPPLIER_DOCUMENT": label = "Documento de proveedor"
                case "OPENING_BALANCE": label = "Saldo inicial"
                case "ADJUSTMENT": label = "Ajuste operativo"
                default: label = "Cuenta por pagar"
                }
                if payable.sourceType.uppercased() == "SUPPLIER_DOCUMENT" {
                    if accessPolicy.allows(BusinessProcurementPermission.supplierDocumentsView) {
                        do {
                            let document = try await repository.getSupplierDocument(organizationId: organizationId, documentId: payable.sourceId)
                            guard isCurrent(operation, generation) else { throw CancellationError() }
                            if document.data.id == payable.sourceId, document.data.branchId == payment.branchId,
                               document.data.supplierId == payment.supplierId, document.data.currency.uppercased() == payment.currency.uppercased(),
                               document.data.payableId == nil || document.data.payableId == payable.id {
                                label = "Documento \(document.data.documentNumber)"
                            } else { unavailable = true }
                        } catch {
                            guard isCurrent(operation, generation) else { throw CancellationError() }
                            if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
                            unavailable = true
                        }
                    } else { unavailable = true }
                }
                labels[allocation.payableId] = label
            } catch {
                guard isCurrent(operation, generation) else { throw CancellationError() }
                if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
                unavailable = true
            }
        }
        let warning = unavailable ? "Alguna referencia está protegida o no disponible. El pago, sus aplicaciones y todos los importes siguen siendo la respuesta autoritativa del servidor." : nil
        return (name, labels, warning)
    }
    private func voidSuccessMessage(
        status: BusinessSupplierPaymentStatus,
        replayed: Bool
    ) -> String {
        if replayed {
            return "El pago se recuperó de un intento de anulación anterior. Revisa el estado entregado por el servidor."
        }
        switch status {
        case .voiding:
            return "La anulación está en proceso. Actualiza el detalle antes de asumir que las aplicaciones fueron restauradas."
        case .voided:
            return "Pago anulado correctamente. El servidor conservó el historial y restauró sus aplicaciones."
        case .processing, .recorded:
            return "El servidor recibió la solicitud. Actualiza el detalle antes de asumir el resultado de la anulación."
        }
    }

    private func supplierPaymentVoidErrorMessage(_ error: APIError) -> String {
        let code = error.code?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch code {
        case "procurement_version_conflict", "procurement_version_precondition_required", "procurement_invalid_version":
            return "El pago cambió en el servidor. Actualiza el detalle antes de reintentar."
        case "procurement_state_conflict":
            return "El estado del pago cambió. Actualiza el detalle antes de continuar."
        default:
            return error.userMessage
        }
    }

}

private extension BusinessProcurementSupplierPaymentResponse {
    static var concealedSupplierPayment: Self {
        Self(id: "", branchId: "", supplierId: "", paymentNumber: "", paymentDate: "", currency: "", amount: .init(amount: "", currency: ""),
             method: nil, reference: nil, status: .processing, allocations: [], attachmentIds: nil, cashMovementId: nil, notes: nil,
             createdAt: "", createdBy: "", updatedAt: "", updatedBy: "", recordedAt: nil, recordedBy: nil, voidedAt: nil, voidedBy: nil, voidReason: nil, version: 0)
    }
}

extension BusinessSupplierPaymentStatus {
    var businessSupplierPaymentDisplayName: String {
        switch self {
        case .processing: return "Procesando"
        case .recorded: return "Registrado"
        case .voiding: return "Anulando"
        case .voided: return "Anulado"
        }
    }

    var businessSupplierPaymentExplanation: String {
        switch self {
        case .processing:
            return "El servidor aún está procesando el registro; no repitas el pago desde la app."
        case .recorded:
            return "El servidor registró el pago y sus aplicaciones operativas."
        case .voiding:
            return "El servidor está anulando el pago y restaurando sus aplicaciones con trazabilidad."
        case .voided:
            return "El pago fue anulado con evidencia; su historial no fue eliminado."
        }
    }
}

extension BusinessProcurementSupplierPaymentResponse {
    var businessSupplierPaymentMethodName: String {
        switch method?.uppercased() {
        case "CASH": return "Efectivo"
        case "BANK_TRANSFER": return "Transferencia bancaria"
        case "CARD": return "Tarjeta"
        case "CHECK": return "Cheque"
        case "OTHER": return "Otro"
        case .none: return "No informado"
        default:
            return method?
                .replacingOccurrences(of: "_", with: " ")
                .lowercased()
                .localizedCapitalized ?? "No informado"
        }
    }

    var businessAllocationCountText: String {
        allocations.count == 1
            ? "1 aplicación"
            : "\(allocations.count) aplicaciones"
    }

    var businessAttachmentCountText: String {
        let count = attachmentIds?.count ?? 0
        return count == 1 ? "1 adjunto" : "\(count) adjuntos"
    }
}

extension BusinessProcurementSupplierPaymentAllocationResponse {
    var businessAllocationStatusName: String {
        switch status.uppercased() {
        case "APPLIED": return "Aplicada"
        case "REVERSED": return "Revertida"
        default:
            return status
                .replacingOccurrences(of: "_", with: " ")
                .lowercased()
                .localizedCapitalized
        }
    }
}

private extension String {
    var supplierPaymentNilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
