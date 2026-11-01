import Foundation
import Observation

@MainActor
@Observable
class ProductFormViewModel {
    enum Mode: Equatable { case adopt(BusinessMasterCatalogItem), edit(BusinessProduct) }
    let organizationId: String
    let branchId: String
    let activityId: String
    let catalogRevision: String
    let effectivePermissions: Set<String>
    let isAdoption: Bool
    private let repository: any ProductsRepository
    private let targetId: String
    private let lookupQuery: String
    private let parentIsCurrent: () -> Bool
    private let onAccessDenied: (APIError) -> Void
    private var readAccess = BusinessReadAccessState()
    private var readGeneration: UInt64?
    private var loadedMode: Mode?
    private var profiles: [BusinessTaxProfile] = []
    private var receipt: BusinessProduct?
    private var contextInvalidated = false
    private var operationId: UUID?
    private var operationKind: Kind?
    private var epoch: UInt64 = 0
    private var draftRevision: UInt64 = 0
    private var hydrating = false
    private var didSave = false
    private enum Kind: Equatable { case load, save }
    private struct Operation {
        let id: UUID
        let generation: UInt64
        let epoch: UInt64
        let draftRevision: UInt64
    }
    private struct Snapshot { let mode: Mode; let profiles: [BusinessTaxProfile]; let defaultCode: String? }
    private enum ReadError: Error { case missing, malformed, changed, receipt }

    var name = "" { didSet { if oldValue != name { edited() } } }
    var description = "" { didSet { if oldValue != description { edited() } } }
    var code = "" { didSet { if oldValue != code { edited() } } }
    var price = "" { didSet { if oldValue != price { edited() } } }
    var selectedTaxProfileCode = "" { didSet { if oldValue != selectedTaxProfileCode { edited() } } }
    private(set) var type = ""
    private(set) var errorMessage: String?

    init(mode: Mode, organizationId: String, branchId: String, activityId: String,
         repository: any ProductsRepository, taxProfiles _: [BusinessTaxProfile],
         effectivePermissions: Set<String>, catalogRevision: String,
         isContextCurrent: @escaping () -> Bool, onAccessDenied: @escaping (APIError) -> Void) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.activityId = activityId
        self.repository = repository
        self.effectivePermissions = effectivePermissions
        self.catalogRevision = catalogRevision
        self.parentIsCurrent = isContextCurrent
        self.onAccessDenied = onAccessDenied
        switch mode {
        case .adopt(let master): targetId = master.id; lookupQuery = master.name; isAdoption = true
        case .edit(let product): targetId = product.id; lookupQuery = product.name; isAdoption = false
        }
    }

    var contextIsCurrent: Bool {
        !contextInvalidated && parentIsCurrent() && effectivePermissions.contains("business.full_access")
            && [organizationId, branchId, activityId, targetId].allSatisfy { !trim($0).isEmpty }
    }
    var hasAuthorizedRead: Bool {
        guard let readGeneration else { return false }
        return contextIsCurrent && loadedMode != nil && readAccess.acceptsUpdate(readGeneration)
    }
    var isAccessDenied: Bool { !contextIsCurrent || readAccess.isDenied }
    var isLoading: Bool { operationKind == .load && operationId != nil }
    var isSaving: Bool { operationKind == .save && operationId != nil }
    var taxProfiles: [BusinessTaxProfile] { hasAuthorizedRead ? profiles : [] }
    var selectedTaxProfile: BusinessTaxProfile? { taxProfiles.first { $0.code == selectedTaxProfileCode } }
    var title: String { isAdoption ? "Agregar desde catálogo" : "Editar producto" }
    var localNamePlaceholder: String { isAdoption ? "Nombre local opcional" : "Nombre *" }
    var normalizedPrice: String { trim(price.replacingOccurrences(of: ",", with: ".")) }
    var productTitle: String? {
        guard hasAuthorizedRead, let mode = loadedMode else { return nil }
        switch mode {
        case .adopt(let master): return master.name
        case .edit(let product): return product.name
        }
    }
    var masterName: String? { isAdoption ? productTitle : nil }
    var masterSubtitle: String? {
        guard hasAuthorizedRead, let mode = loadedMode else { return nil }
        switch mode {
        case .adopt(let master): return [master.categoryName, master.type].compactMap { $0 }.joined(separator: " · ")
        case .edit(let product): return product.productsMasterReferenceLabel
        }
    }
    var showsRetailServiceCategorySection: Bool { hasAuthorizedRead && !isAdoption }
    var canSave: Bool {
        hasAuthorizedRead && !isSaving && !isLoading && !didSave
            && (isAdoption || !trim(name).isEmpty) && Decimal(string: normalizedPrice) != nil && selectedTaxProfile != nil
    }
    func canPublish(_ product: BusinessProduct) -> Bool {
        hasAuthorizedRead && !isSaving && receipt == product && didSave
    }

    func loadIfNeeded() async {
        guard !hasAuthorizedRead, !isLoading, !isSaving else { return }
        await load()
    }
    func load() async {
        guard !Task.isCancelled, !isSaving else { return }
        guard contextIsCurrent else { clearSensitiveProjections(); errorMessage = BusinessReadAccessState.restrictedMessage; return }
        let op = begin(.load)
        defer { finish(op) }
        do {
            let snapshot = try await readSnapshot(op)
            try requireCurrent(op)
            guard readAccess.acceptRead(op.generation) else { return }
            publish(snapshot, generation: op.generation)
            fillDraft(snapshot)
        } catch { handle(error, operation: op, writeStarted: false) }
    }

    func save() async -> BusinessProduct? {
        guard !Task.isCancelled, canSave, let priorMode = loadedMode, let priorTax = selectedTaxProfile else { return nil }
        let enteredName = trim(name), enteredDescription = optional(description), enteredCode = optional(code)
        let money = MoneyAmount(amount: normalizedPrice, currency: "USD")
        let taxCode = trim(selectedTaxProfileCode)
        let op = begin(.save)
        var writeStarted = false
        defer { finish(op) }
        do {
            let fresh = try await readSnapshot(op)
            try requireCurrent(op)
            guard fresh.mode == priorMode, fresh.profiles.first(where: { $0.code == taxCode }) == priorTax else { throw ReadError.changed }
            let response: BusinessProductMutationResponse
            writeStarted = true
            switch fresh.mode {
            case .adopt(let master):
                response = try await repository.adoptProduct(organizationId: organizationId, branchId: branchId, activityId: activityId,
                    request: .init(masterCatalogItemId: master.id, branchId: branchId, activityId: activityId,
                        price: money, taxProfileCode: taxCode, localCode: enteredCode,
                        localName: enteredName.isEmpty ? nil : enteredName, reason: "Producto adoptado desde catálogo maestro."))
            case .edit(let product):
                response = try await repository.updateProduct(organizationId: organizationId, branchId: branchId, activityId: activityId,
                    productId: product.id, request: .init(name: enteredName, description: enteredDescription, code: enteredCode,
                        category: nil, price: money, taxProfileCode: taxCode, reason: "Producto editado desde Business."))
            }
            try requireCurrent(op)
            let returned = response.product
            guard !trim(returned.id).isEmpty,
                  isAdoption ? returned.masterCatalogItemId == targetId : returned.id == targetId else { throw ReadError.receipt }
            let rows = try await readProducts(query: returned.name, operation: op)
            try requireCurrent(op)
            guard let confirmed = rows.first(where: { $0.id == returned.id }),
                  !isAdoption || confirmed.masterCatalogItemId == targetId else { throw ReadError.receipt }
            guard readAccess.acceptRead(op.generation) else { return nil }
            publish(.init(mode: .edit(confirmed), profiles: fresh.profiles, defaultCode: fresh.defaultCode), generation: op.generation)
            receipt = confirmed
            didSave = true
            return confirmed
        } catch {
            handle(error, operation: op, writeStarted: writeStarted)
            return nil
        }
    }

    func clearSensitiveProjections() {
        epoch &+= 1
        erase(clearDraft: true)
        errorMessage = nil
        if operationKind != .save { operationId = nil; operationKind = nil }
    }
    func invalidateContext() { contextInvalidated = true; clearSensitiveProjections() }
    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard let error = error as? APIError, BusinessReadAccessState.isDenial(error) else { return false }
        readAccess.deny()
        clearSensitiveProjections()
        errorMessage = BusinessReadAccessState.restrictedMessage
        onAccessDenied(error)
        return true
    }

    private func readSnapshot(_ op: Operation) async throws -> Snapshot {
        try requireCurrent(op)
        let tax = try await repository.listTaxProfiles(organizationId: organizationId)
        try requireCurrent(op)
        let codes = tax.profiles.map(\.code)
        guard Set(codes).count == codes.count, codes.allSatisfy({ !trim($0).isEmpty }) else { throw ReadError.malformed }
        let eligible = tax.profiles.filter { $0.enabled && $0.canUseForProducts && !$0.internalOnly }
        let mode: Mode
        if isAdoption {
            let response = try await repository.searchMasterCatalogItems(organizationId: organizationId, branchId: branchId,
                activityId: activityId, query: lookupQuery, type: nil, limit: 100)
            try requireCurrent(op)
            let ids = response.items.map(\.id)
            guard Set(ids).count == ids.count, ids.allSatisfy({ !trim($0).isEmpty }) else { throw ReadError.malformed }
            guard let current = response.items.first(where: { $0.id == targetId }), current.canAdopt,
                  !current.alreadyAdopted, current.masterStatus.uppercased() == "ACTIVE",
                  current.existingBusinessProductId.map({ trim($0).isEmpty }) ?? true else { throw ReadError.missing }
            mode = .adopt(current)
        } else {
            let products = try await readProducts(query: lookupQuery, operation: op)
            guard let current = products.first(where: { $0.id == targetId }) else { throw ReadError.missing }
            mode = .edit(current)
        }
        return .init(mode: mode, profiles: eligible, defaultCode: tax.defaultProductTaxProfileCode)
    }
    private func readProducts(query: String, operation op: Operation) async throws -> [BusinessProduct] {
        try requireCurrent(op)
        let response = try await repository.listProducts(organizationId: organizationId, branchId: branchId,
            activityId: activityId, catalogRevision: catalogRevision, query: query, status: "all", limit: 100)
        try requireCurrent(op)
        let ids = response.products.map(\.id)
        guard Set(ids).count == ids.count, ids.allSatisfy({ !trim($0).isEmpty }) else { throw ReadError.malformed }
        return response.products
    }
    private func begin(_ kind: Kind) -> Operation {
        epoch &+= 1
        let op = Operation(id: UUID(), generation: readAccess.generation, epoch: epoch, draftRevision: draftRevision)
        operationId = op.id
        operationKind = kind
        erase(clearDraft: kind == .load)
        errorMessage = nil
        return op
    }
    private func finish(_ op: Operation) {
        if operationId == op.id {
            operationId = nil
            operationKind = nil
            if Task.isCancelled { erase(clearDraft: true) }
        }
    }
    private func isCurrent(_ op: Operation) -> Bool {
        contextIsCurrent && operationId == op.id && epoch == op.epoch
            && draftRevision == op.draftRevision && readAccess.isCurrent(op.generation)
    }
    private func requireCurrent(_ op: Operation) throws {
        guard isCurrent(op), !Task.isCancelled else { throw CancellationError() }
    }
    private func handle(_ error: Error, operation op: Operation, writeStarted: Bool) {
        guard isCurrent(op) else { return }
        erase(clearDraft: true)
        guard !Task.isCancelled, !(error is CancellationError) else { return }
        if recordAccessFailure(error) { return }
        if writeStarted { errorMessage = "No se pudo confirmar el guardado. Actualiza para comprobar el estado del producto." }
        else if error is ReadError { errorMessage = "El producto o su perfil tributario cambió o ya no está disponible. Actualiza y revisa sus datos." }
        else { errorMessage = "No se pudieron consultar los datos del producto. Vuelve a intentarlo." }
    }
    private func publish(_ snapshot: Snapshot, generation: UInt64) {
        loadedMode = snapshot.mode
        profiles = snapshot.profiles
        readGeneration = generation
    }
    private func fillDraft(_ snapshot: Snapshot) {
        hydrating = true
        defer { hydrating = false }
        let preferred: String?
        switch snapshot.mode {
        case .adopt(let master):
            name = ""; description = ""; code = ""; price = ""; type = master.type
            preferred = master.defaultTaxProfileCode
        case .edit(let product):
            name = product.name; description = product.itemDescription ?? ""; code = product.productsPrimaryCode ?? ""
            price = product.price?.amount ?? ""; type = product.type ?? "PRODUCT"
            preferred = product.taxProfileCode
        }
        let candidates = [preferred, snapshot.defaultCode, snapshot.profiles.first(where: \.defaultForProducts)?.code]
        selectedTaxProfileCode = candidates.compactMap { $0 }.first(where: { value in snapshot.profiles.contains { $0.code == value } })
            ?? snapshot.profiles.first?.code ?? ""
    }
    private func erase(clearDraft: Bool) {
        readGeneration = nil; loadedMode = nil; profiles = []; receipt = nil
        if clearDraft {
            hydrating = true
            name = ""; description = ""; code = ""; price = ""; selectedTaxProfileCode = ""; type = ""
            hydrating = false
        }
    }
    private func edited() {
        guard !hydrating else { return }
        draftRevision &+= 1
        receipt = nil
        errorMessage = nil
    }
    private func trim(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func optional(_ value: String) -> String? { let value = trim(value); return value.isEmpty ? nil : value }
}
