//
//  InventoryDashboardViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//
import Foundation
import Observation

@MainActor
@Observable
class InventoryDashboardViewModel {
    private(set) var state: AsyncViewState<[InventoryItem]> = .idle
    private(set) var items: [InventoryItem] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var isExportingKardex = false
    private(set) var downloadedKardexFile: BusinessExportDownloadedFile?
    private(set) var nextCursor: String?
    private(set) var hasMore = false
    var searchQuery = "" {
        didSet { if searchQuery != oldValue { conceal() } }
    }
    var stockStatus: InventoryItemStockStatus = .all {
        didSet { if stockStatus != oldValue { conceal() } }
    }
    var errorMessage: String?
    var infoMessage: String?
    var lowStockCount: Int?
    var outOfStockCount: Int?
    var totalCount: Int?

    let organizationId: String
    let branchId: String
    let activityId: String
    private(set) var catalogRevision: String
    let effectivePermissions: Set<String>

    private var loadedItems: [InventoryItem] = []
    private(set) var isAccessDenied = false
    private var hasAuthorizedRead = false
    private var kardexRequest: UUID?
    private(set) var hasScopedProjection = false
    private let verifiedReadAccess: Bool
    private var loadedQuery = ""
    private var loadedStatus: InventoryItemStockStatus = .all
    private var readGeneration = 0
    private let repository: InventoryRepository
    private let exportsRepository: BusinessExportsRepository?

    init(
        organizationId: String,
        branchId: String,
        activityId: String,
        catalogRevision: String,
        effectivePermissions: Set<String>,
        inventoryRepository: InventoryRepository,
        exportsRepository: BusinessExportsRepository? = nil,
        verifiedReadAccess: Bool = false
    ) {
        self.verifiedReadAccess = verifiedReadAccess
        self.organizationId = organizationId
        self.branchId = branchId
        self.activityId = activityId
        self.catalogRevision = catalogRevision
        self.effectivePermissions = effectivePermissions
        self.repository = inventoryRepository
        self.exportsRepository = exportsRepository
    }

    var canView: Bool {
        verifiedReadAccess || hasPermission([
            "business.inventory.view",
            "inventory.view",
            "business.inventory.adjust",
            "inventory.adjust"
        ])
    }

    var canAdjust: Bool {
        !isAccessDenied && hasPermission([
            "business.inventory.adjust",
            "inventory.adjust"
        ])
    }

    var canExportConsolidatedKardex: Bool {
        hasAuthorizedRead && !isLoading && !isLoadingMore &&
        searchQuery == loadedQuery && stockStatus == loadedStatus &&
        !isAccessDenied && !loadedItems.contains(where: { $0.hasRestrictedFields }) && exportsRepository != nil &&
        hasPermission([
            "business.inventory.view_movements",
            "inventory.view_movements",
            "business.inventory.view",
            "inventory.view"
        ]) &&
        hasPermission([
            "business.exports.view",
            "business.exports.download",
            "exports.view",
            "exports.download",
            "reports.export",
            "reports.dashboard.view"
        ])
    }

    func load() async {
        guard !Task.isCancelled else { return }
        guard canView else {
            errorMessage = "No tienes permiso para consultar inventario."
            state = .failed(errorMessage ?? "")
            return
        }

        guard validateContext() else { return }
        guard !isLoading else { return }

        conceal()
        let generation = readGeneration
        let query = searchQuery
        let status = stockStatus
        loadedQuery = query
        loadedStatus = status
        isLoading = true
        errorMessage = nil
        infoMessage = nil
        nextCursor = nil
        hasMore = false
        state = .loading

        defer {
            if generation == readGeneration {
                isLoading = false
                if Task.isCancelled {
                    state = .failed(isAccessDenied ? "Acceso restringido. Actualiza para comprobar tus permisos." : "Consulta cancelada. Actualiza para volver a intentar.")
                }
            }
        }

        do {
            let response = try await repository.listItems(
                organizationId: organizationId,
                branchId: branchId,
                activityId: activityId,
                catalogRevision: catalogRevision,
                query: query,
                stockStatus: status,
                cursor: nil,
                limit: 50
            )

            guard generation == readGeneration, !Task.isCancelled else { return }
            isAccessDenied = false
            hasAuthorizedRead = true
            loadedItems = response.items
            updateVisibleItems(response: response, query: query, status: status)
            nextCursor = response.nextCursor
            hasMore = response.hasMore

            if let updatedRevision = response.catalogRevision, !updatedRevision.isEmpty {
                catalogRevision = updatedRevision
            }

            state = .loaded(items)
            infoMessage = items.isEmpty ? "No hay resultados en los registros cargados." : nil
        } catch let error as APIError {
            guard generation == readGeneration, !Task.isCancelled else { return }
            handle(apiError: error)
            state = .failed(error.userMessage)
        } catch {
            guard generation == readGeneration, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
            state = .failed(error.localizedDescription)
        }
    }

    func refresh() async {
        await load()
    }

    func exportConsolidatedKardex() async {
        guard !Task.isCancelled, !isExportingKardex else { return }
        clearKardex()
        guard canExportConsolidatedKardex, let exportsRepository else {
            errorMessage = "Actualiza el inventario y verifica tus permisos para exportar el Kardex operativo."
            return
        }
        guard validateContext() else { return }
        let request = UUID()
        kardexRequest = request
        isExportingKardex = true
        errorMessage = nil
        let generation = readGeneration
        let period = Self.defaultKardexPeriod()
        defer { if kardexRequest == request { kardexRequest = nil; isExportingKardex = false } }
        do {
            let file = try await exportsRepository.downloadConsolidatedKardexCSV(
                organizationId: organizationId, branchId: branchId, activityId: activityId,
                warehouseId: nil, movementType: nil, from: period.from, to: period.to
            )
            guard isCurrentKardex(request, generation: generation), canExportConsolidatedKardex else { return }
            guard file.localURL.isFileURL else { throw APIError.transport("La descarga no produjo un archivo local válido.") }
            downloadedKardexFile = file
            infoMessage = "Kardex consolidado listo para compartir."
        } catch let error as APIError {
            guard isCurrentKardex(request, generation: generation) else { return }
            handle(apiError: error)
        } catch {
            guard isCurrentKardex(request, generation: generation) else { return }
            errorMessage = "No se pudo exportar el Kardex consolidado. Intenta nuevamente."
        }
    }

    func clearKardex() {
        kardexRequest = nil
        isExportingKardex = false
        downloadedKardexFile = nil
        infoMessage = nil
    }

    private func isCurrentKardex(_ request: UUID, generation: Int) -> Bool {
        kardexRequest == request && generation == readGeneration && !Task.isCancelled
    }

    func loadMore() async {
        guard !Task.isCancelled else { return }
        if searchQuery != loadedQuery || stockStatus != loadedStatus {
            await load()
            return
        }
        guard canView, hasMore, let cursor = nextCursor, !isLoading, !isLoadingMore else { return }
        readGeneration += 1
        let generation = readGeneration
        let query = loadedQuery
        let status = loadedStatus
        guard validateContext() else { return }

        clearKardex()
        isLoadingMore = true
        errorMessage = nil
        defer { if generation == readGeneration { isLoadingMore = false } }

        do {
            let response = try await repository.listItems(
                organizationId: organizationId,
                branchId: branchId,
                activityId: activityId,
                catalogRevision: catalogRevision,
                query: query,
                stockStatus: status,
                cursor: cursor,
                limit: 50
            )
            guard generation == readGeneration, !Task.isCancelled else { return }
            for item in response.items {
                if let index = loadedItems.firstIndex(where: { $0.id == item.id }) {
                    loadedItems[index] = item
                } else { loadedItems.append(item) }
            }
            nextCursor = response.nextCursor
            hasMore = response.hasMore
            updateVisibleItems(response: response, query: query, status: status)
            if let updatedRevision = response.catalogRevision, !updatedRevision.isEmpty {
                catalogRevision = updatedRevision
            }
            state = .loaded(items)
        } catch let error as APIError {
            guard generation == readGeneration, !Task.isCancelled else { return }
            handle(apiError: error)
        } catch {
            guard generation == readGeneration, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    func makeDetailViewModel(for item: InventoryItem) -> InventoryItemDetailViewModel {
        let generation = readGeneration
        return InventoryItemDetailViewModel(
            organizationId: organizationId,
            branchId: branchId,
            catalogRevision: catalogRevision,
            item: item,
            effectivePermissions: effectivePermissions,
            inventoryRepository: repository,
            exportsRepository: exportsRepository,
            onAccessDenied: { [weak self] in
                guard let self, generation == self.readGeneration else { return }
                self.receiveAccessDenial()
            },
            onItemChanged: { [weak self] item in
                guard let self, generation == self.readGeneration else { return }
                self.updateItem(item)
            }
        )
    }

    func updateItem(_ item: InventoryItem) {
        guard hasAuthorizedRead, !isAccessDenied, !isLoading, !isLoadingMore,
              item.branchId == nil || item.branchId == branchId else { return }
        if let index = loadedItems.firstIndex(where: { $0.id == item.id }) {
            guard loadedItems[index] != item else { return }
            clearKardex()
            loadedItems[index] = item
            hasScopedProjection = loadedItems.contains { $0.fieldAccess != nil }
                || (verifiedReadAccess && effectivePermissions.isEmpty)
            if hasScopedProjection {
                totalCount = nil; lowStockCount = nil; outOfStockCount = nil
                items = loadedItems.filter { $0.matchesVisibleFilter(query: loadedQuery, stockStatus: loadedStatus) }
            } else { items = loadedItems }
            state = .loaded(items)
        }
    }

    func receiveAccessDenial() {
        conceal()
        isAccessDenied = true
        errorMessage = "Acceso restringido. Actualiza para volver a comprobar tus permisos."
        state = .failed(errorMessage ?? "")
    }

    func conceal() {
        clearKardex()
        hasAuthorizedRead = false
        readGeneration += 1
        isLoading = false
        isLoadingMore = false
        items = []
        loadedItems = []
        totalCount = nil
        lowStockCount = nil
        outOfStockCount = nil
        nextCursor = nil
        hasMore = false
        hasScopedProjection = false
        downloadedKardexFile = nil
        infoMessage = nil
        state = .idle
    }

    private func updateVisibleItems(response: InventoryItemsResponse, query: String, status: InventoryItemStockStatus) {
        hasScopedProjection = loadedItems.contains { $0.fieldAccess != nil }
            || (verifiedReadAccess && effectivePermissions.isEmpty)
        items = hasScopedProjection
            ? loadedItems.filter { $0.matchesVisibleFilter(query: query, stockStatus: status) }
            : loadedItems
        totalCount = hasScopedProjection ? nil : (response.totalCount ?? items.count)
        lowStockCount = hasScopedProjection ? nil : response.lowStockCount
        outOfStockCount = hasScopedProjection ? nil : response.outOfStockCount
    }

    private func validateContext() -> Bool {
        if organizationId.isEmpty || branchId.isEmpty || activityId.isEmpty {
            errorMessage = "Falta organización, sucursal o actividad operativa. Actualiza el contexto."
            state = .failed(errorMessage ?? "")
            return false
        }

        if catalogRevision.isEmpty {
            errorMessage = "Falta la revisión de catálogo. Actualiza el contexto."
            state = .failed(errorMessage ?? "")
            return false
        }

        return true
    }

    private func handle(apiError: APIError) {
        if apiError.isUnauthorized || apiError.statusCode == 403 || apiError == .missingAccessToken {
            receiveAccessDenial()
            state = .failed(apiError.userMessage)
        }
        errorMessage = apiError.userMessage

        if apiError.statusCode == 409 || apiError.statusCode == 428 {
            infoMessage = "Actualiza el contexto del negocio antes de continuar."
        }
    }

    private func hasPermission(_ candidates: [String]) -> Bool {
        effectivePermissions.contains("*") || candidates.contains { effectivePermissions.contains($0) }
    }

    private static func defaultKardexPeriod() -> (from: String, to: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Guayaquil") ?? .current
        let end = Date()
        let start = calendar.date(byAdding: .day, value: -29, to: end) ?? end
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return (formatter.string(from: start), formatter.string(from: end))
    }
}
