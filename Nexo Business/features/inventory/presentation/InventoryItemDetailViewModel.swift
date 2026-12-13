//
//  InventoryItemDetailViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//
import Foundation
import Observation

@MainActor
@Observable
class InventoryItemDetailViewModel {
    private(set) var item: InventoryItem
    private(set) var isItemVisible = true
    private(set) var isAccessDenied = false
    private(set) var isRefreshingStock = false
    private var readGeneration = 0
    private var hasAuthorizedStockRead = false
    private var hasAuthorizedMovementRead = false
    private var isMovementAccessDenied = false
    private var kardexRequest: UUID?
    private let onAccessDenied: @MainActor () -> Void
    private let onItemChanged: @MainActor (InventoryItem) -> Void
    private(set) var movements: [InventoryMovement] = []
    private(set) var isLoadingMovements = false
    private(set) var isAdjusting = false
    private(set) var isExportingKardex = false
    private(set) var downloadedKardexFile: BusinessExportDownloadedFile?
    var adjustmentType: InventoryAdjustmentType = .increase
    var adjustmentQuantity = "1"
    var adjustmentReason = InventoryAdjustmentType.increase.defaultReason
    var adjustmentNote = ""
    var errorMessage: String?
    var infoMessage: String?

    let organizationId: String
    let branchId: String
    private(set) var catalogRevision: String
    let effectivePermissions: Set<String>

    private let repository: InventoryRepository
    private let exportsRepository: BusinessExportsRepository?

    init(
        organizationId: String,
        branchId: String,
        catalogRevision: String,
        item: InventoryItem,
        effectivePermissions: Set<String>,
        inventoryRepository: InventoryRepository,
        exportsRepository: BusinessExportsRepository? = nil,
        onAccessDenied: @escaping @MainActor () -> Void = {},
        onItemChanged: @escaping @MainActor (InventoryItem) -> Void = { _ in }
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.catalogRevision = catalogRevision
        self.item = item
        self.effectivePermissions = effectivePermissions
        self.repository = inventoryRepository
        self.exportsRepository = exportsRepository
        self.onAccessDenied = onAccessDenied
        self.onItemChanged = onItemChanged
    }

    var canViewMovements: Bool {
        isItemVisible && !item.hasRestrictedFields && !isMovementAccessDenied &&
        (hasAuthorizedMovementRead || hasGlobalMovementPermission)
    }

    private var hasGlobalMovementPermission: Bool {
        hasPermission([
            "business.inventory.view_movements",
            "inventory.view_movements",
            "business.inventory.view",
            "inventory.view"
        ])
    }

    var canAdjust: Bool {
        isItemVisible && item.canReadIdentity && item.canReadQuantity && !item.available.quantity.isEmpty &&
        !isAdjusting &&
        item.trackStock &&
        hasPermission([
            "business.inventory.adjust",
            "inventory.adjust"
        ]) &&
        isValidQuantity(adjustmentQuantity) &&
        !normalized(adjustmentReason).isEmpty
    }

    var canExportOperationalKardex: Bool {
        hasAuthorizedStockRead && !isRefreshingStock && !isLoadingMovements && !isAdjusting &&
        isItemVisible && !isAccessDenied && !isMovementAccessDenied && !item.hasRestrictedFields && exportsRepository != nil &&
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

    var canShowAdjustment: Bool {
        isItemVisible && item.canReadIdentity && item.canReadQuantity &&
        hasPermission(["business.inventory.adjust", "inventory.adjust"])
    }

    func conceal() {
        clearKardex()
        hasAuthorizedStockRead = false
        hasAuthorizedMovementRead = false
        isMovementAccessDenied = false
        readGeneration += 1
        isRefreshingStock = false
        isLoadingMovements = false
        isItemVisible = false
        movements = []
        downloadedKardexFile = nil
        infoMessage = nil
    }

    func refreshStock() async {
        guard !Task.isCancelled, !isRefreshingStock else { return }
        conceal()
        let generation = readGeneration
        isRefreshingStock = true
        errorMessage = nil
        defer { if generation == readGeneration { isRefreshingStock = false } }
        do {
            let response = try await repository.lookupStock(
                organizationId: organizationId, branchId: branchId,
                itemId: item.catalogItemId, catalogRevision: catalogRevision
            )
            guard generation == readGeneration, !Task.isCancelled else { return }
            guard let confirmed = response.item, matchesItem(confirmed) else {
                receiveAccessDenial()
                errorMessage = "Este registro ya no está disponible para tu acceso."
                return
            }
            item = confirmed
            if let revision = response.catalogRevision, !revision.isEmpty { catalogRevision = revision }
            isAccessDenied = false
            hasAuthorizedStockRead = true
            isItemVisible = true
            onItemChanged(item)
            await loadMovements()
        } catch let error as APIError {
            guard generation == readGeneration, !Task.isCancelled else { return }
            handle(apiError: error)
        } catch {
            guard generation == readGeneration, !Task.isCancelled else { return }
            errorMessage = "No se pudo verificar el acceso al registro. Intenta nuevamente."
        }
    }

    var adjustmentReasonPresets: [String] {
        switch adjustmentType {
        case .increase:
            return [
                InventoryAdjustmentType.increase.defaultReason,
                "Devolución de cliente",
                "Corrección de inventario"
            ]
        case .decrease:
            return [
                InventoryAdjustmentType.decrease.defaultReason,
                "Merma o daño",
                "Uso interno",
                "Corrección de inventario"
            ]
        case .set:
            return [
                InventoryAdjustmentType.set.defaultReason,
                "Corrección de inventario"
            ]
        }
    }

    var physicalCountGuidance: String {
        "El conteo físico completo se realizará en Admin Inventory Pro para evitar duplicar el ajuste manual disponible aquí."
    }

    var transferGuidance: String {
        if let warehouseId = item.warehouseId, !warehouseId.isEmpty {
            return "Bodega actual: \(warehouseId). La selección segura de bodega destino se realizará en Admin Inventory Pro."
        }
        return "Este saldo no informa una bodega de origen. La transferencia se realizará en Admin Inventory Pro."
    }

    func exportOperationalKardex() async {
        guard !Task.isCancelled, !isExportingKardex else { return }
        clearKardex()
        guard canExportOperationalKardex, let exportsRepository else {
            errorMessage = "Actualiza el registro y verifica tus permisos para exportar el Kardex operativo."
            return
        }
        let request = UUID()
        kardexRequest = request
        isExportingKardex = true
        errorMessage = nil
        let generation = readGeneration
        let period = operationalKardexPeriod()
        let catalogItemId = item.catalogItemId
        let warehouseId = item.warehouseId
        defer { if kardexRequest == request { kardexRequest = nil; isExportingKardex = false } }
        do {
            let file = try await exportsRepository.downloadOperationalKardexCSV(
                organizationId: organizationId, branchId: branchId, itemId: catalogItemId,
                warehouseId: warehouseId, from: period.from, to: period.to
            )
            guard isCurrentKardex(request, generation: generation), canExportOperationalKardex else { return }
            guard file.localURL.isFileURL else { throw APIError.transport("La descarga no produjo un archivo local válido.") }
            downloadedKardexFile = file
            infoMessage = "Kardex operativo listo para compartir."
        } catch let error as APIError {
            guard isCurrentKardex(request, generation: generation) else { return }
            handle(apiError: error)
        } catch {
            guard isCurrentKardex(request, generation: generation) else { return }
            errorMessage = "No se pudo exportar el Kardex operativo. Intenta nuevamente."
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

    private func receiveAccessDenial() {
        conceal()
        isAccessDenied = true
        adjustmentQuantity = "1"
        adjustmentReason = adjustmentType.defaultReason
        adjustmentNote = ""
        onAccessDenied()
    }

    private func matchesItem(_ candidate: InventoryItem) -> Bool {
        candidate.id == item.id && candidate.catalogItemId == item.catalogItemId
            && (candidate.branchId == nil || candidate.branchId == branchId)
    }

    private func operationalKardexPeriod() -> (from: String, to: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Guayaquil") ?? .current
        let endDate = Date()
        let startDate = calendar.date(byAdding: .day, value: -29, to: endDate) ?? endDate
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return (formatter.string(from: startDate), formatter.string(from: endDate))
    }

    func loadMovements() async {
        guard !Task.isCancelled, !isLoadingMovements else { return }
        guard isItemVisible, !item.hasRestrictedFields,
              hasGlobalMovementPermission || (hasAuthorizedStockRead && item.branchId == branchId)
        else { return }

        let generation = readGeneration
        let accessWasVisible = canViewMovements
        isLoadingMovements = true
        hasAuthorizedMovementRead = false
        isMovementAccessDenied = false
        movements = []
        errorMessage = nil
        defer { if generation == readGeneration { isLoadingMovements = false } }

        do {
            let response = try await repository.listMovements(
                organizationId: organizationId, branchId: branchId,
                catalogItemId: item.catalogItemId, limit: 30
            )
            guard generation == readGeneration, !Task.isCancelled, isItemVisible, !item.hasRestrictedFields else { return }
            guard response.movements.count <= 30,
                  Set(response.movements.map(\.id)).count == response.movements.count,
                  response.movements.allSatisfy(matchesMovement)
            else {
                denyMovementRead()
                errorMessage = "La respuesta no corresponde al historial solicitado. Actualiza para verificar el acceso."
                return
            }
            hasAuthorizedMovementRead = true
            movements = response.movements.sorted(by: sortMovements)
        } catch is CancellationError {
            return
        } catch let error as APIError {
            guard generation == readGeneration, !Task.isCancelled else { return }
            if error.statusCode == 403 {
                denyMovementRead()
                if accessWasVisible { errorMessage = "No tienes acceso a los movimientos de este registro." }
            } else {
                handle(apiError: error)
            }
        } catch {
            guard generation == readGeneration, !Task.isCancelled else { return }
            errorMessage = "No se pudieron cargar los movimientos. Intenta nuevamente."
        }
    }

    private func denyMovementRead() {
        hasAuthorizedMovementRead = false
        isMovementAccessDenied = true
        movements = []
        clearKardex()
    }

    private func matchesMovement(_ movement: InventoryMovement) -> Bool {
        guard !movement.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let branchMatches = movement.branchId == branchId || (hasGlobalMovementPermission && movement.branchId == nil)
        let itemMatches = movement.inventoryItemId == item.catalogItemId ||
            (hasGlobalMovementPermission && movement.inventoryItemId == item.id)
        return branchMatches && itemMatches && (movement.catalogItemId == nil || movement.catalogItemId == item.catalogItemId)
    }


    func selectAdjustmentType(_ type: InventoryAdjustmentType) {
        let knownReasons = InventoryAdjustmentType.allCases
            .map(\.defaultReason) + [
                "Devolución de cliente",
                "Corrección de inventario",
                "Merma o daño",
                "Uso interno"
            ]
        let shouldReplaceReason = normalized(adjustmentReason).isEmpty ||
            knownReasons.contains(normalized(adjustmentReason))
        adjustmentType = type
        if shouldReplaceReason {
            adjustmentReason = type.defaultReason
        }
    }

    func selectAdjustmentReason(_ reason: String) {
        adjustmentReason = normalized(reason)
    }

    func incrementAdjustmentQuantity() {
        stepAdjustmentQuantity(by: 1)
    }

    func decrementAdjustmentQuantity() {
        stepAdjustmentQuantity(by: -1)
    }

    func adjust() async {
        guard !Task.isCancelled, !isAdjusting else { return }
        guard canAdjust else {
            errorMessage = validationMessage()
            return
        }

        let catalogIdentity = item
        let generation = readGeneration
        clearKardex()

        isAdjusting = true
        errorMessage = nil
        infoMessage = nil

        defer {
            isAdjusting = false
        }

        do {
            let response = try await repository.adjust(
                organizationId: organizationId,
                branchId: branchId,
                catalogItemId: item.catalogItemId,
                catalogRevision: catalogRevision,
                idempotencyKey: .generate(prefix: "inventory-adjust"),
                request: InventoryAdjustmentRequest(
                    branchId: branchId,
                    catalogItemId: item.catalogItemId,
                    adjustmentType: adjustmentType,
                    quantity: normalizedQuantity(adjustmentQuantity),
                    reason: normalized(adjustmentReason),
                    notes: emptyToNil(adjustmentNote)
                )
            )

            guard generation == readGeneration, !Task.isCancelled, isItemVisible else { return }
            guard matchesItem(response.item) else {
                receiveAccessDenial()
                errorMessage = "La respuesta no corresponde al registro solicitado. Actualiza para verificar el acceso."
                return
            }
            item = response.item.displayName == "Producto sin nombre"
                ? response.item.withCatalogIdentity(
                    name: catalogIdentity.name,
                    sku: catalogIdentity.sku,
                    barcode: catalogIdentity.barcode
                )
                : response.item
            if item.hasRestrictedFields { denyMovementRead() }
            else if let movement = response.movement { upsertMovement(movement) }
            if let updatedRevision = response.catalogRevision, !updatedRevision.isEmpty {
                catalogRevision = updatedRevision
            }
            onItemChanged(item)
            adjustmentQuantity = "1"
            adjustmentReason = adjustmentType.defaultReason
            adjustmentNote = ""
            infoMessage = response.idempotencyReplayed == true
                ? "Ajuste recuperado de un intento anterior."
                : "Inventario actualizado correctamente."
            await refreshAfterAdjustment(generation: generation)
        } catch let error as APIError {
            guard generation == readGeneration, !Task.isCancelled else { return }
            handle(apiError: error)
        } catch {
            guard generation == readGeneration, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func upsertMovement(_ movement: InventoryMovement) {
        if let index = movements.firstIndex(where: { $0.id == movement.id }) {
            movements[index] = movement
        } else {
            movements.append(movement)
        }
        movements.sort(by: sortMovements)
    }

    private func refreshAfterAdjustment(generation: Int) async {
        guard generation == readGeneration, !Task.isCancelled, isItemVisible else { return }
        let currentName = item.name
        let currentSKU = item.sku
        let currentBarcode = item.barcode
        do {
            let response = try await repository.lookupStock(
                organizationId: organizationId, branchId: branchId,
                itemId: item.catalogItemId, catalogRevision: catalogRevision
            )
            guard generation == readGeneration, !Task.isCancelled, isItemVisible else { return }
            guard let confirmed = response.item, matchesItem(confirmed) else {
                receiveAccessDenial()
                errorMessage = "Este registro ya no está disponible para tu acceso."
                return
            }
            item = confirmed.withCatalogIdentity(name: currentName, sku: currentSKU, barcode: currentBarcode)
            hasAuthorizedStockRead = true
            if item.hasRestrictedFields { denyMovementRead() }
            if let revision = response.catalogRevision, !revision.isEmpty { catalogRevision = revision }
            onItemChanged(item)
        } catch let error as APIError {
            guard generation == readGeneration, !Task.isCancelled else { return }
            if BusinessReadAccessState.isDenial(error) { handle(apiError: error); return }
            infoMessage = "Ajuste guardado. Actualiza para confirmar el saldo más reciente."
        } catch {
            guard generation == readGeneration, !Task.isCancelled else { return }
            infoMessage = "Ajuste guardado. Actualiza para confirmar el saldo más reciente."
        }
        guard generation == readGeneration, !Task.isCancelled, isItemVisible else { return }
        await loadMovements()
    }

    private func sortMovements(_ lhs: InventoryMovement, _ rhs: InventoryMovement) -> Bool {
        switch (lhs.createdAt, rhs.createdAt) {
        case let (left?, right?):
            return left > right
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            return lhs.id < rhs.id
        }
    }

    private func validationMessage() -> String {
        if !item.trackStock {
            return "Este producto no maneja stock."
        }

        if !hasPermission(["business.inventory.adjust", "inventory.adjust"]) {
            return "No tienes permiso para ajustar inventario."
        }

        if !isValidQuantity(adjustmentQuantity) {
            return "Ingresa una cantidad válida mayor que cero."
        }

        if normalized(adjustmentReason).isEmpty {
            return "Ingresa el motivo del ajuste."
        }

        return "No se puede ajustar el inventario con el estado actual."
    }

    private func handle(apiError: APIError) {
        if apiError.isUnauthorized || apiError.statusCode == 403 || apiError == .missingAccessToken {
            receiveAccessDenial()
        }
        errorMessage = apiError.userMessage

        if apiError.statusCode == 409, apiError.code?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "INVENTORY_ADJUSTMENT_APPROVAL_REQUIRED" {
            infoMessage = nil
        } else if apiError.statusCode == 409 || apiError.statusCode == 428 {
            infoMessage = "Actualiza el contexto del negocio antes de continuar."
        }
    }

    private func hasPermission(_ candidates: [String]) -> Bool {
        effectivePermissions.contains("*") || candidates.contains { effectivePermissions.contains($0) }
    }

    private func isValidQuantity(_ text: String) -> Bool {
        guard let value = Decimal(
            string: normalizedQuantity(text),
            locale: Locale(identifier: "en_US_POSIX")
        ) else { return false }
        return value > Decimal.zero
    }

    private func normalizedQuantity(_ text: String) -> String {
        normalized(text).replacingOccurrences(of: ",", with: ".")
    }

    private func stepAdjustmentQuantity(by step: Decimal) {
        let current = Decimal(
            string: normalizedQuantity(adjustmentQuantity),
            locale: Locale(identifier: "en_US_POSIX")
        ) ?? .zero
        let next = max(Decimal(1), current + step)
        adjustmentQuantity = NSDecimalNumber(decimal: next).stringValue
    }

    private func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func emptyToNil(_ text: String) -> String? {
        let value = normalized(text)
        return value.isEmpty ? nil : value
    }
}
