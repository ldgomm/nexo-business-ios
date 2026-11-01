import Foundation
import Observation

@MainActor
@Observable
final class BusinessSupplierAccessScope {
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
class BusinessSuppliersViewModel {
    enum StatusFilter: String, CaseIterable, Identifiable, Sendable {
        case all, active, inactive, blocked
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "Todos"
            case .active: return "Activos"
            case .inactive: return "Inactivos"
            case .blocked: return "Bloqueados"
            }
        }
        var apiValue: BusinessSupplierStatus? {
            switch self {
            case .all: return nil
            case .active: return .active
            case .inactive: return .inactive
            case .blocked: return .blocked
            }
        }
    }

    private var rows: [BusinessProcurementSupplierResponse] = []
    private var cursor: String?
    private var more = false
    private var readGeneration: UInt64?
    private var requestID: UUID?
    private var loadedFilters: BusinessProcurementSupplierFilters?
    private var loading = false
    private var requestGeneration: UInt64?
    var isLoading: Bool { loading && requestGeneration == accessScope.generation }
    var suppliers: [BusinessProcurementSupplierResponse] { hasLoaded ? rows : [] }
    var hasLoaded: Bool { canView && accessPolicy.isModuleActive && matchingScope && accessScope.accepts(readGeneration) }
    var hasMore: Bool { hasLoaded && more }
    var nextCursor: String? { hasLoaded ? cursor : nil }
    var isAccessDenied: Bool { !matchingScope || accessScope.isDenied || (readGeneration.map { $0 != accessScope.generation } ?? false) }
    var query = "" { didSet { if oldValue != query { conceal() } } }
    var category = "" { didSet { if oldValue != category { conceal() } } }
    var statusFilter: StatusFilter = .all { didSet { if oldValue != statusFilter { conceal() } } }
    var errorMessage: String?
    private var message: String?
    var infoMessage: String? { hasLoaded ? message : nil }

    let organizationId: String
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository
    let accessScope: BusinessSupplierAccessScope
    private var matchingScope: Bool { accessScope.organizationId == organizationId }

    init(organizationId: String, activeModules: Set<ModuleCode>, effectivePermissions: Set<String>,
         repository: BusinessProcurementRepository, accessScope: BusinessSupplierAccessScope? = nil) {
        self.organizationId = organizationId
        self.accessPolicy = BusinessProcurementAccessPolicy(activeModules: activeModules, effectivePermissions: effectivePermissions)
        self.repository = repository
        self.accessScope = accessScope ?? BusinessSupplierAccessScope(organizationId: organizationId)
    }
    var canView: Bool { accessPolicy.allows(BusinessProcurementPermission.suppliersView) }
    var canCreate: Bool { hasLoaded && !isLoading && accessPolicy.canCreateSupplier }
    var hasActiveFilters: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || statusFilter != .all }

    func conceal() {
        requestID = nil; readGeneration = nil; loadedFilters = nil; rows = []; cursor = nil; more = false
        loading = false; errorMessage = nil; message = nil
    }
    func loadIfNeeded() async { if !hasLoaded { await load(reset: true) } }
    func refresh() async { await load(reset: true) }
    func search() async { await load(reset: true) }
    func clearFilters() async { query = ""; category = ""; statusFilter = .all; await load(reset: true) }
    func loadNextPageIfNeeded(currentSupplier: BusinessProcurementSupplierResponse) async {
        guard hasLoaded, hasMore, nextCursor != nil, currentSupplier.id == suppliers.last?.id else { return }
        await load(reset: false)
    }
    func replace(_ supplier: BusinessProcurementSupplierResponse) {
        // A write acknowledgement cannot recover access or establish filter membership.
        guard hasLoaded, !isLoading, rows.contains(where: { $0.id == supplier.id }) else { return }
        conceal()
    }
    private var filters: BusinessProcurementSupplierFilters {
        BusinessProcurementSupplierFilters(query: query.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            status: statusFilter.apiValue, category: category.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty, limit: 50)
    }
    private func load(reset: Bool) async {
        guard !Task.isCancelled else { return }
        if reset { conceal() }
        else { guard hasLoaded, !isLoading, loadedFilters == filters else { return } }
        guard accessPolicy.isModuleActive else { errorMessage = "El módulo Compras no está activo para esta organización."; return }
        guard canView else { errorMessage = "No tienes permiso para consultar proveedores."; return }
        guard matchingScope, !organizationId.isEmpty else { errorMessage = "Selecciona una organización válida."; return }
        var requestedFilters = filters
        requestedFilters.cursor = reset ? nil : cursor
        let request = UUID(); let generation = accessScope.generation
        requestID = request; requestGeneration = generation; loading = true; errorMessage = nil; message = nil
        defer { if requestID == request { requestID = nil; loading = false } }
        do {
            let response = try await repository.listSuppliers(organizationId: organizationId, filters: requestedFilters)
            guard current(request, generation) else { return }
            guard response.suppliers.allSatisfy({ !$0.id.isEmpty }), Set(response.suppliers.map(\.id)).count == response.suppliers.count else {
                errorMessage = "El servidor devolvió un listado de proveedores no válido."; return
            }
            if reset {
                guard accessScope.acceptRead(generation) else { return }
                rows = response.suppliers; readGeneration = generation; loadedFilters = filters
            } else {
                guard hasLoaded else { return }
                var known = Set(rows.map(\.id))
                rows += response.suppliers.filter { known.insert($0.id).inserted }
            }
            cursor = response.nextCursor; more = response.hasMore
            message = rows.isEmpty ? "No encontramos proveedores con estos filtros." : nil
        } catch {
            guard current(request, generation) else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) { errorMessage = (error as? APIError)?.userMessage ?? "No fue posible consultar proveedores." }
        }
    }
    private func current(_ request: UUID, _ generation: UInt64) -> Bool {
        requestID == request && matchingScope && generation == accessScope.generation && !Task.isCancelled
    }
}

@MainActor
@Observable
class BusinessSupplierDetailViewModel {
    private var row: BusinessProcurementSupplierResponse?
    private var readGeneration: UInt64?
    private var requestID: UUID?
    private let supplierId: String
    private var loading = false
    private var requestGeneration: UInt64?
    var isLoading: Bool { loading && requestGeneration == accessScope.generation }
    var errorMessage: String?
    let organizationId: String
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository
    let accessScope: BusinessSupplierAccessScope
    var canView: Bool { accessPolicy.allows(BusinessProcurementPermission.suppliersView) }
    var hasLoaded: Bool { authorizedSupplier != nil }
    var isAccessDenied: Bool { accessScope.organizationId != organizationId || accessScope.isDenied || (readGeneration.map { $0 != accessScope.generation } ?? false) }
    var authorizedSupplier: BusinessProcurementSupplierResponse? {
        canView && accessPolicy.isModuleActive && accessScope.organizationId == organizationId && accessScope.accepts(readGeneration) ? row : nil
    }
    // Keep the existing nonoptional presentation API without retaining a visible seed snapshot.
    // The view renders supplier sections only while authorizedSupplier exists.
    var supplier: BusinessProcurementSupplierResponse {
        authorizedSupplier ?? BusinessProcurementSupplierResponse(id: "", legalName: "Proveedor", tradeName: nil,
            identificationType: nil, identificationNumber: nil, email: nil, phone: nil, address: nil,
            categories: [], contacts: nil, paymentTerms: BusinessProcurementPaymentTermsResponse(mode: "IMMEDIATE", netDays: nil, label: nil, notes: nil),
            defaultCurrency: "", status: .inactive, notes: nil, createdAt: "", createdBy: "", updatedAt: "", updatedBy: "", version: 0)
    }
    var canEdit: Bool {
        hasLoaded && !isLoading && accessPolicy.allows(BusinessProcurementPermission.suppliersUpdate) &&
        accessPolicy.allows(BusinessProcurementPermission.suppliersSensitiveView) && authorizedSupplier?.contacts != nil
    }
    init(organizationId: String, activeModules: Set<ModuleCode>, effectivePermissions: Set<String>,
         supplier: BusinessProcurementSupplierResponse, repository: BusinessProcurementRepository,
         accessScope: BusinessSupplierAccessScope? = nil) {
        self.organizationId = organizationId; self.supplierId = supplier.id
        self.accessPolicy = BusinessProcurementAccessPolicy(activeModules: activeModules, effectivePermissions: effectivePermissions)
        self.repository = repository
        self.accessScope = accessScope ?? BusinessSupplierAccessScope(organizationId: organizationId)
    }
    func conceal() { requestID = nil; readGeneration = nil; row = nil; loading = false; errorMessage = nil }
    func replace(_ supplier: BusinessProcurementSupplierResponse) {
        guard hasLoaded, !isLoading, supplier.id == supplierId else { return }
        conceal()
    }
    func loadIfNeeded() async { if !hasLoaded { await refresh() } }
    func refresh() async {
        guard !Task.isCancelled else { return }
        conceal()
        guard accessPolicy.isModuleActive else { errorMessage = "El módulo Compras no está activo para esta organización."; return }
        guard canView else { errorMessage = "No tienes permiso para consultar proveedores."; return }
        guard !organizationId.isEmpty, !supplierId.isEmpty, accessScope.organizationId == organizationId else { errorMessage = "Selecciona un proveedor válido."; return }
        let request = UUID(); let generation = accessScope.generation
        requestID = request; requestGeneration = generation; loading = true
        defer { if requestID == request { requestID = nil; loading = false } }
        do {
            let response = try await repository.getSupplier(organizationId: organizationId, supplierId: supplierId)
            guard current(request, generation) else { return }
            guard response.data.id == supplierId else { errorMessage = "El servidor devolvió otro proveedor."; return }
            guard accessScope.acceptRead(generation) else { return }
            row = response.data; readGeneration = generation
        } catch {
            guard current(request, generation) else { return }
            if BusinessReadAccessState.isDenial(error) { accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage }
            else if !(error is CancellationError) { errorMessage = (error as? APIError)?.userMessage ?? "No fue posible consultar el proveedor." }
        }
    }
    private func current(_ request: UUID, _ generation: UInt64) -> Bool {
        requestID == request && generation == accessScope.generation && !Task.isCancelled
    }
}

extension BusinessProcurementSupplierResponse {
    var businessDisplayName: String {
        tradeName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? legalName
    }

    var businessLegalNameDetail: String? {
        let normalizedTradeName = tradeName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        guard normalizedTradeName != nil, normalizedTradeName != legalName else { return nil }
        return legalName
    }

    var businessIdentificationText: String? {
        let type = identificationType?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let number = identificationNumber?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        switch (type, number) {
        case let (.some(type), .some(number)): return "\(type) · \(number)"
        case let (.none, .some(number)): return number
        default: return nil
        }
    }

    var businessPrimaryContact: BusinessProcurementSupplierContactResponse? {
        contacts?.first(where: \.isPrimary) ?? contacts?.first
    }
}

extension BusinessProcurementPaymentTermsResponse {
    var businessDisplayText: String {
        if let label = label?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
            return label
        }
        switch mode.uppercased() {
        case "IMMEDIATE":
            return "Pago inmediato"
        case "NET_DAYS":
            if let netDays { return "Crédito a \(netDays) días" }
            return "Crédito por días"
        default:
            return mode.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
