import Foundation
import Observation

@MainActor
@Observable
class ProductDetailViewModel {
    struct StockSummary: Equatable {
        let quantityVisible: Bool
        let costVisible: Bool
        let hasStockProfile: Bool?
        let status: String
        let available: String
        let onHand: String
        let reserved: String
        let minimum: String
        let policy: String
        let averageCost: String?
        let referenceValue: String?
    }
    let organizationId: String
    let branchId: String
    let activityId: String
    let catalogRevision: String
    let effectivePermissions: Set<String>
    let repository: any ProductsRepository
    let inventoryRepository: any InventoryRepository
    private let scopedReadBranchId: String?
    private var hasScopedRead: Bool {
        repository is any ProductsScopedReadRepository &&
        (scopedReadBranchId == branchId || effectivePermissions.contains("business.catalog.view"))
    }
    var canReadInventory: Bool { effectivePermissions.contains("business.full_access") && contextIsCurrent }
    private let targetId: String
    private var lookupQuery: String
    private let parentIsCurrent: () -> Bool
    private let onAccessDenied: () -> Void
    private var readAccess = BusinessReadAccessState()
    private var readGeneration: UInt64?
    private var storedProduct: BusinessProduct?
    private var storedInventory: InventoryItem?
    private var stockVerified = false
    private var receipt: BusinessProduct?
    private var contextInvalidated = false
    private var suspended = false
    private var epoch: UInt64 = 0
    private var operationId: UUID?
    private var operationKind: Kind?
    private(set) var errorMessage: String?
    private(set) var inventoryErrorMessage: String?
    private var storedSuccessMessage: String?
    private enum Kind: Equatable { case read, status }
    private struct Operation { let id: UUID; let generation: UInt64; let epoch: UInt64 }
    private enum ReadError: Error { case missing, malformed, changed, receipt, stockScope }
    private struct StockRead { let item: InventoryItem?; let verified: Bool; let message: String? }

    init(product: BusinessProduct, organizationId: String, branchId: String, activityId: String,
         catalogRevision: String, repository: any ProductsRepository, inventoryRepository: any InventoryRepository,
         effectivePermissions: Set<String>, isContextCurrent: @escaping () -> Bool,
         onAccessDenied: @escaping () -> Void, scopedReadBranchId: String? = nil) {
        self.targetId = product.id
        self.lookupQuery = product.name
        self.organizationId = organizationId
        self.branchId = branchId
        self.activityId = activityId
        self.catalogRevision = catalogRevision
        self.repository = repository
        self.inventoryRepository = inventoryRepository
        self.effectivePermissions = effectivePermissions
        self.parentIsCurrent = isContextCurrent
        self.onAccessDenied = onAccessDenied
        self.scopedReadBranchId = scopedReadBranchId
    }

    var contextIsCurrent: Bool {
        !contextInvalidated && parentIsCurrent() && (effectivePermissions.contains("business.full_access") || hasScopedRead)
            && [organizationId, branchId, activityId].allSatisfy(BusinessCatalogReadContract.identifier)
            && targetId.range(of: "^[A-Za-z0-9][A-Za-z0-9._:-]*$", options: .regularExpression) != nil
    }
    var hasAuthorizedRead: Bool {
        guard let readGeneration else { return false }
        return contextIsCurrent && !suspended && storedProduct != nil && readAccess.acceptsUpdate(readGeneration)
    }
    var product: BusinessProduct? { hasAuthorizedRead ? storedProduct : nil }
    var successMessage: String? { hasAuthorizedRead ? storedSuccessMessage : nil }
    var inventoryItem: InventoryItem? { hasVerifiedStockLookup ? storedInventory : nil }
    var hasVerifiedStockLookup: Bool { hasAuthorizedRead && stockVerified }
    var isAccessDenied: Bool { !contextIsCurrent || readAccess.isDenied }
    var isLoading: Bool { operationId != nil && operationKind == .read }
    var isChangingStatus: Bool { operationId != nil && operationKind == .status }
    var accessGeneration: UInt64 { epoch }
    var canEdit: Bool { effectivePermissions.contains("business.full_access") && hasAuthorizedRead && !isLoading && !isChangingStatus }
    func canUseSnapshot(generation: UInt64) -> Bool { generation == epoch && canEdit }
    func canUseInventory(generation: UInt64, balanceId: String) -> Bool {
        canUseSnapshot(generation: generation) && inventoryItem?.id == balanceId && canOpenInventory
    }
    var canOpenInventory: Bool {
        guard canEdit, let item = inventoryItem else { return false }
        return item.canReadIdentity || item.canReadQuantity || item.canReadCost
    }
    func canChangeStatus(active: Bool) -> Bool {
        guard canEdit, let product else { return false }
        return active ? product.canActivate == true : product.canDeactivate == true
    }
    func canPublish(_ candidate: BusinessProduct) -> Bool {
        canEdit && receipt == candidate && product == candidate
    }

    var stockSummary: StockSummary? {
        guard let item = inventoryItem else { return nil }
        let quantity = item.canReadQuantity
        let identity = item.canReadIdentity
        let cost = item.fieldAccess == nil
            ? effectivePermissions.contains("*") || !effectivePermissions.isDisjoint(with: ["business.inventory.valuation.view", "inventory.valuation.view", "catalog.cost.view"])
            : item.canReadCost
        let status: String
        if !quantity { status = "Cantidad restringida" }
        else if identity && !item.hasStockProfile { status = "Sin perfil de stock" }
        else if trim(item.available.quantity).isEmpty { status = "Cantidad sin dato" }
        else { status = identity ? InventoryStatusPresentation.displayName(item) : InventoryStatusPresentation.displayName(item.stockStatus ?? item.status) }
        let policy: String
        if !quantity || !identity { policy = "Restringido" }
        else if item.blockSaleWhenInsufficientStock == true { policy = "Bloquea venta sin stock suficiente" }
        else if item.allowNegativeStock == true { policy = "Permite stock negativo" }
        else { policy = "Sin política informada" }
        func display(_ value: InventoryQuantity?, absent: String) -> String {
            guard quantity else { return "Restringido" }
            guard let value, !trim(value.quantity).isEmpty else { return absent }
            return value.displayText
        }
        return .init(quantityVisible: quantity, costVisible: cost,
            hasStockProfile: quantity && identity ? item.hasStockProfile : nil, status: status,
            available: display(item.available, absent: "Sin dato"), onHand: display(item.onHand, absent: "No informado"),
            reserved: display(item.reserved, absent: "No informado"), minimum: display(item.lowStockThreshold, absent: "No configurado"),
            policy: policy, averageCost: cost ? item.averageCost : nil,
            referenceValue: cost && quantity ? item.referenceValue : nil)
    }

    func loadIfNeeded() async {
        guard !hasAuthorizedRead, !isLoading, !isChangingStatus else { return }
        await load()
    }
    func load() async { _ = await readForPresentation(query: lookupQuery, edited: false) }

    func reloadAfterEdit(_ candidate: BusinessProduct, generation: UInt64) async -> BusinessProduct? {
        guard canUseSnapshot(generation: generation), candidate.id == targetId else { return nil }
        return await readForPresentation(query: candidate.name, edited: true)
    }

    func changeStatus(active: Bool) async -> BusinessProduct? {
        guard !Task.isCancelled, canChangeStatus(active: active), let previous = product else { return nil }
        let op = begin(.status)
        var writeStarted = false
        defer { finish(op) }
        do {
            let fresh = try await readProduct(query: previous.name, operation: op)
            try requireCurrent(op)
            guard fresh == previous, active ? fresh.canActivate == true : fresh.canDeactivate == true else { throw ReadError.changed }
            writeStarted = true
            let response: BusinessProductMutationResponse
            if active {
                response = try await repository.activateProduct(organizationId: organizationId, productId: targetId,
                    reason: "Producto activado desde detalle Business.")
            } else {
                response = try await repository.deactivateProduct(organizationId: organizationId, productId: targetId,
                    reason: "Producto pausado desde detalle Business.")
            }
            try requireCurrent(op)
            guard matchesStatus(response.product, active: active, masterId: previous.masterCatalogItemId) else { throw ReadError.receipt }
            let confirmed = try await readProduct(query: response.product.name, operation: op)
            guard matchesStatus(confirmed, active: active, masterId: previous.masterCatalogItemId) else { throw ReadError.receipt }
            let stock = try await readStock(product: confirmed, operation: op)
            try requireCurrent(op)
            guard publish(confirmed, stock: stock, operation: op) else { return nil }
            receipt = confirmed
            storedSuccessMessage = active ? "Producto activado." : "Producto pausado."
            return confirmed
        } catch { handle(error, operation: op, writeStarted: writeStarted); return nil }
    }

    @discardableResult
    func acceptInventoryUpdate(_ item: InventoryItem, generation: UInt64) -> Bool {
        guard canUseInventory(generation: generation, balanceId: item.id), validStock(item), let product else { return false }
        storedInventory = item.withCatalogIdentity(name: product.name, sku: product.sku, barcode: product.barcode)
        return true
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
    func clearSensitiveProjections() {
        epoch &+= 1
        erase()
        if operationKind != .status { operationId = nil; operationKind = nil }
    }
    func invalidateContext() { contextInvalidated = true; clearSensitiveProjections() }
    func suspend() { suspended = true; clearSensitiveProjections() }
    func resume() async { suspended = false; await loadIfNeeded() }

    private func readForPresentation(query: String, edited: Bool) async -> BusinessProduct? {
        guard !Task.isCancelled, !suspended, !isChangingStatus else { return nil }
        guard contextIsCurrent else { clearSensitiveProjections(); errorMessage = BusinessReadAccessState.restrictedMessage; return nil }
        let op = begin(.read)
        defer { finish(op) }
        do {
            let current = try await readProduct(query: query, operation: op)
            let stock = try await readStock(product: current, operation: op)
            try requireCurrent(op)
            guard publish(current, stock: stock, operation: op) else { return nil }
            if edited { receipt = current; storedSuccessMessage = "Producto actualizado." }
            return current
        } catch { handle(error, operation: op, writeStarted: edited); return nil }
    }
    private func readProduct(query: String, operation op: Operation) async throws -> BusinessProduct {
        try requireCurrent(op)
        let response: BusinessProductsResponse
        if !effectivePermissions.contains("business.full_access"), let scoped = repository as? any ProductsScopedReadRepository {
            response = try await scoped.listScopedProducts(organizationId: organizationId, branchId: branchId,
                activityId: activityId, catalogRevision: catalogRevision, query: query, status: "all", limit: 100)
            guard response.isBoundCatalogRead(organizationId: organizationId, branchId: branchId, activityId: activityId,
                query: query, status: "all", limit: 100) else { throw ReadError.malformed }
        } else {
            guard effectivePermissions.contains("business.full_access") else { throw ReadError.malformed }
            response = try await repository.listProducts(organizationId: organizationId, branchId: branchId,
                activityId: activityId, catalogRevision: catalogRevision, query: query, status: "all", limit: 100)
        }
        try requireCurrent(op)
        let ids = response.products.map(\.id)
        guard Set(ids).count == ids.count, ids.allSatisfy({ !trim($0).isEmpty }) else { throw ReadError.malformed }
        guard let current = response.products.first(where: { $0.id == targetId }) else { throw ReadError.missing }
        return current
    }
    private func readStock(product: BusinessProduct, operation op: Operation) async throws -> StockRead {
        try requireCurrent(op)
        guard canReadInventory else { return .init(item: nil, verified: false, message: nil) }
        do {
            let response = try await inventoryRepository.lookupStock(organizationId: organizationId, branchId: branchId,
                itemId: targetId, catalogRevision: catalogRevision)
            try requireCurrent(op)
            if let item = response.item {
                guard validStock(item) else { throw ReadError.stockScope }
                return .init(item: item.withCatalogIdentity(name: product.name, sku: product.sku, barcode: product.barcode), verified: true, message: nil)
            }
            return .init(item: nil, verified: true, message: nil)
        } catch {
            try requireCurrent(op)
            if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
            return .init(item: nil, verified: false, message: "No se pudo verificar el stock de este producto. Actualiza para volver a consultarlo.")
        }
    }
    private func validStock(_ item: InventoryItem) -> Bool {
        !trim(item.id).isEmpty && item.catalogItemId == targetId
            && (item.branchId == branchId || item.branchId == nil && item.fieldAccess == nil)
    }
    private func matchesStatus(_ product: BusinessProduct, active: Bool, masterId: String?) -> Bool {
        guard product.id == targetId, product.masterCatalogItemId == masterId else { return false }
        let status = trim(product.localStatus ?? product.status ?? "").uppercased()
        return active ? status == "ACTIVE" : ["PAUSED", "DISABLED", "INACTIVE"].contains(status)
    }
    private func begin(_ kind: Kind) -> Operation {
        epoch &+= 1
        let op = Operation(id: UUID(), generation: readAccess.generation, epoch: epoch)
        operationId = op.id; operationKind = kind
        erase()
        return op
    }
    private func finish(_ op: Operation) {
        if operationId == op.id {
            operationId = nil; operationKind = nil
            if Task.isCancelled { erase() }
        }
    }
    private func current(_ op: Operation) -> Bool {
        contextIsCurrent && !suspended && operationId == op.id && epoch == op.epoch && readAccess.isCurrent(op.generation)
    }
    private func requireCurrent(_ op: Operation) throws {
        guard current(op), !Task.isCancelled else { throw CancellationError() }
    }
    private func publish(_ product: BusinessProduct, stock: StockRead, operation op: Operation) -> Bool {
        guard readAccess.acceptRead(op.generation) else { return false }
        storedProduct = product; storedInventory = stock.item; stockVerified = stock.verified
        inventoryErrorMessage = stock.message; readGeneration = op.generation; lookupQuery = product.name
        return true
    }
    private func handle(_ error: Error, operation op: Operation, writeStarted: Bool) {
        guard current(op) else { return }
        erase()
        guard !Task.isCancelled, !(error is CancellationError) else { return }
        if recordAccessFailure(error) { return }
        errorMessage = writeStarted
            ? "No se pudo confirmar el cambio. Actualiza para comprobar el estado del producto."
            : "No se pudo verificar el producto. Actualiza o vuelve a seleccionarlo desde Productos."
    }
    private func recordAccessDenial() {
        readAccess.deny()
        clearSensitiveProjections()
        errorMessage = BusinessReadAccessState.restrictedMessage
        onAccessDenied()
    }
    private func erase() {
        storedProduct = nil; storedInventory = nil; readGeneration = nil; stockVerified = false; receipt = nil
        errorMessage = nil; inventoryErrorMessage = nil; storedSuccessMessage = nil
    }
    private func trim(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
}
