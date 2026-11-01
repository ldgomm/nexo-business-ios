//
//  ProductsListViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//
import Foundation

@MainActor
@Observable
class ProductsListViewModel {
    enum Filter: String, CaseIterable, Identifiable {
        case all
        case active
        case disabled

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "Todos"
            case .active: "Disponibles"
            case .disabled: "No disponibles"
            }
        }

        var apiValue: String? {
            switch self {
            case .all: "all"
            case .active: "active"
            case .disabled: "disabled"
            }
        }
    }

    let organizationId: String
    let branchId: String
    let activityId: String
    let catalogRevision: String
    let repository: ProductsRepository
    let inventoryRepository: InventoryRepository
    let exportsRepository: BusinessExportsRepository?
    let effectivePermissions: Set<String>

    let scopedReadBranchId: String?
    private let parentIsCurrent: () -> Bool
    private let surfaceIsActive: () -> Bool
    var isSurfaceActive: Bool { surfaceIsActive() }
    private var hasScopedRead: Bool {
        repository is any ProductsScopedReadRepository &&
        (scopedReadBranchId == branchId || effectivePermissions.contains("business.catalog.view"))
    }
    private var hasManagementAuthority: Bool { effectivePermissions.contains("business.full_access") }
    private(set) var total = 0
    private(set) var hasMore = false
    var visibleTotal: Int { hasAuthorizedRead ? total : 0 }
    var visibleHasMore: Bool { hasAuthorizedRead && hasMore }
    var canManageProducts: Bool { hasManagementAuthority && canOpenChildren }
    private var readAccess = BusinessReadAccessState()
    private var epoch: UInt64 = 0
    private var readId: UUID?
    private var publishedEpoch: UInt64?
    private var suspended = false
    private var contextInvalidated = false
    var contextIsCurrent: Bool {
        !contextInvalidated && parentIsCurrent() && (hasManagementAuthority || hasScopedRead)
            && [organizationId, branchId, activityId].allSatisfy(BusinessCatalogReadContract.identifier)
            && (hasScopedRead || !catalogRevision.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    var isAccessDenied: Bool { readAccess.isDenied || !contextIsCurrent }
    var accessGeneration: UInt64 { epoch }
    var hasAuthorizedRead: Bool { contextIsCurrent && isSurfaceActive && !suspended && !readAccess.isDenied && publishedEpoch == epoch }
    var visibleProducts: [BusinessProduct] { hasAuthorizedRead ? products : [] }
    var visibleTaxProfiles: [BusinessTaxProfile] { hasAuthorizedRead ? taxProfiles : [] }
    var visibleSuccessMessage: String? { hasAuthorizedRead ? successMessage : nil }
    var canOpenChildren: Bool { hasAuthorizedRead && !isLoading }
    func canUseSnapshot(generation: UInt64) -> Bool { canOpenChildren && generation == epoch }
    func canSelect(_ product: BusinessProduct) -> Bool { canOpenChildren && visibleProducts.contains(product) }
    private(set) var isChangingStatus = false
    var products: [BusinessProduct] = []
    var taxProfiles: [BusinessTaxProfile] = []
    var defaultProductTaxProfileCode: String?
    var query = "" { didSet { if query != oldValue { invalidateRead(clearCache: true) } } }
    var filter: Filter = .all { didSet { if filter != oldValue { invalidateRead(clearCache: true) } } }
    var isLoading = false
    var errorMessage: String?
    var successMessage: String?
    var isShowingAdoption = false
    var editingProduct: BusinessProduct?

    init(
        organizationId: String,
        branchId: String,
        activityId: String,
        catalogRevision: String,
        repository: ProductsRepository,
        inventoryRepository: InventoryRepository,
        exportsRepository: BusinessExportsRepository? = nil,
        effectivePermissions: Set<String>,
        scopedReadBranchId: String? = nil,
        isContextCurrent: @escaping () -> Bool = { true },
        isSurfaceActive: @escaping () -> Bool = { true }
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.activityId = activityId
        self.catalogRevision = catalogRevision
        self.repository = repository
        self.inventoryRepository = inventoryRepository
        self.exportsRepository = exportsRepository
        self.effectivePermissions = effectivePermissions
        self.scopedReadBranchId = scopedReadBranchId
        self.parentIsCurrent = isContextCurrent
        self.surfaceIsActive = isSurfaceActive
    }

    var hasProducts: Bool { !visibleProducts.isEmpty }

    func load() async {
        guard !suspended, isSurfaceActive, !Task.isCancelled else { return }
        guard contextIsCurrent else { recordAccessDenial(); return }
        invalidateRead(clearCache: false)
        let id = UUID()
        readId = id
        isLoading = true
        let generation = epoch
        let access = readAccess.generation
        let requestedQuery = query
        let requestedFilter = filter
        defer {
            if readId == id { readId = nil; isLoading = false }
        }
        do {
            var eligible: [BusinessTaxProfile] = []
            var defaultCode: String?
            if hasManagementAuthority {
                let taxResponse = try await repository.listTaxProfiles(organizationId: organizationId)
                guard isCurrentRead(id: id, generation: generation, access: access, requestedQuery: requestedQuery, requestedFilter: requestedFilter) else { return }
                eligible = taxResponse.profiles.filter { $0.enabled && $0.canUseForProducts && !$0.internalOnly }
                guard eligible.allSatisfy({ !$0.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                    Set(eligible.map(\.code)).count == eligible.count else { throw ListReadError.malformed }
                defaultCode = eligible.contains { $0.code == taxResponse.defaultProductTaxProfileCode } ? taxResponse.defaultProductTaxProfileCode : nil
            }
            let response: BusinessProductsResponse
            if !hasManagementAuthority, let scoped = repository as? any ProductsScopedReadRepository {
                response = try await scoped.listScopedProducts(organizationId: organizationId, branchId: branchId,
                    activityId: activityId, catalogRevision: catalogRevision, query: requestedQuery, status: requestedFilter.apiValue, limit: 100)
                guard response.isBoundCatalogRead(organizationId: organizationId, branchId: branchId, activityId: activityId,
                    query: requestedQuery, status: requestedFilter.apiValue, limit: 100) else { throw ListReadError.malformed }
            } else {
                guard hasManagementAuthority else { throw ListReadError.malformed }
                response = try await repository.listProducts(organizationId: organizationId, branchId: branchId,
                    activityId: activityId, catalogRevision: catalogRevision, query: requestedQuery, status: requestedFilter.apiValue, limit: 100)
            }
            guard isCurrentRead(id: id, generation: generation, access: access, requestedQuery: requestedQuery, requestedFilter: requestedFilter) else { return }
            guard response.products.allSatisfy({ !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                Set(response.products.map(\.id)).count == response.products.count else { throw ListReadError.malformed }
            guard readAccess.acceptRead(access) else { return }
            taxProfiles = eligible
            defaultProductTaxProfileCode = defaultCode
            total = response.readBinding?.total ?? response.products.count
            hasMore = response.readBinding?.hasMore ?? false
            products = response.products.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            publishedEpoch = epoch
        } catch {
            guard isCurrentRead(id: id, generation: generation, access: access, requestedQuery: requestedQuery, requestedFilter: requestedFilter) else { return }
            if !recordAccessFailure(error) {
                errorMessage = "No se pudo verificar la lista de productos. Actualiza para volver a intentar."
            }
        }
    }

    private func isCurrentRead(id: UUID, generation: UInt64, access: UInt64, requestedQuery: String, requestedFilter: Filter) -> Bool {
        !Task.isCancelled && contextIsCurrent && isSurfaceActive && !suspended && readId == id && epoch == generation
            && readAccess.isCurrent(access) && query == requestedQuery && filter == requestedFilter
    }

    private enum ListReadError: Error { case malformed }

    private func invalidateRead(clearCache: Bool) {
        epoch &+= 1
        readId = nil
        publishedEpoch = nil
        total = 0; hasMore = false
        isLoading = false
        errorMessage = nil
        successMessage = nil
        editingProduct = nil
        isShowingAdoption = false
        if clearCache { products = []; taxProfiles = []; defaultProductTaxProfileCode = nil }
    }

    func suspend() {
        suspended = true
        query = ""
        invalidateRead(clearCache: true)
    }

    func resume() async {
        guard !contextInvalidated, isSurfaceActive else { return }
        suspended = false
        await load()
    }

    func invalidateContext() {
        contextInvalidated = true
        suspend()
    }

    func reloadAfterChild(generation: UInt64) async {
        guard canUseSnapshot(generation: generation) else { return }
        await load()
    }

    func receiveChildDenial(generation: UInt64) {
        guard canUseSnapshot(generation: generation) else { return }
        recordAccessDenial()
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard BusinessReadAccessState.isDenial(error) else { return false }
        recordAccessDenial()
        return true
    }

    func recordAccessDenial() {
        readAccess.deny()
        query = ""
        invalidateRead(clearCache: true)
        errorMessage = BusinessReadAccessState.restrictedMessage
    }

    func deactivate(_ product: BusinessProduct) async {
        await setStatus(product, active: false)
    }

    func activate(_ product: BusinessProduct) async {
        await setStatus(product, active: true)
    }

    private func setStatus(_ product: BusinessProduct, active: Bool) async {
        guard canManageProducts, canSelect(product), !isChangingStatus else { return }
        isChangingStatus = true
        let generation = accessGeneration
        defer { isChangingStatus = false }
        errorMessage = nil
        successMessage = nil
        do {
            let response: BusinessProductMutationResponse
            if active {
                response = try await repository.activateProduct(
                    organizationId: organizationId,
                    productId: product.id,
                    reason: "Producto activado desde Business."
                )
            } else {
                response = try await repository.deactivateProduct(
                    organizationId: organizationId,
                    productId: product.id,
                    reason: "Producto desactivado desde Business."
                )
            }
            guard replace(response.product, generation: generation) else { return }
            successMessage = active ? "Producto activado." : "Producto desactivado."
        } catch {
            guard generation == epoch, !suspended, contextIsCurrent else { return }
            if !recordAccessFailure(error) {
                errorMessage = ProductsErrorPresenter.message(for: error)
            }
        }
    }

    @discardableResult
    func replace(_ product: BusinessProduct, generation: UInt64? = nil) -> Bool {
        guard hasManagementAuthority, contextIsCurrent, isSurfaceActive, !suspended, readAccess.acceptsUpdate(nil), generation == nil || generation == epoch else { return false }
        publishedEpoch = nil
        if let index = products.firstIndex(where: { $0.id == product.id }) {
            products[index] = product
        } else {
            products.insert(product, at: 0)
        }
        return true
    }
}

enum ProductsErrorPresenter {
    static func message(for error: Error) -> String {
        let raw = String(describing: error)
        if raw.contains("404") {
            return "Productos todavía no está disponible en el servidor. Actualiza backend 20O.2C y vuelve a intentar."
        }
        if raw.contains("403") {
            return "Tu usuario no tiene permiso para administrar productos."
        }
        if raw.lowercased().contains("already") || raw.lowercased().contains("duplic") || raw.lowercased().contains("ya fue") {
            return "Ese producto ya fue agregado desde el catálogo maestro."
        }
        if raw.lowercased().contains("master catalog") || raw.lowercased().contains("catálogo maestro") {
            return "Los productos deben agregarse desde el catálogo maestro."
        }
        if raw.lowercased().contains("tax profile") || raw.lowercased().contains("perfil tributario") {
            return "No se pudo usar el perfil tributario seleccionado. Recarga Productos y elige un perfil habilitado."
        }
        return "No se pudo completar la operación. Revisa conexión o permisos."
    }
}
