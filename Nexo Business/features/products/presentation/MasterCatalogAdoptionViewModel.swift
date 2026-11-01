import Foundation
import Observation

@MainActor
@Observable
class MasterCatalogAdoptionViewModel {
    let organizationId: String
    let branchId: String
    let activityId: String
    let catalogRevision: String
    let effectivePermissions: Set<String>
    let repository: any ProductsRepository
    private let parentIsCurrent: () -> Bool
    private let onAccessDenied: (APIError) -> Void
    private var readAccess = BusinessReadAccessState()
    private var readGeneration: UInt64?
    private var storedItems: [BusinessMasterCatalogItem] = []
    private var storedProfiles: [BusinessTaxProfile] = []
    private var requestId: UUID?
    private var epoch: UInt64 = 0
    private var contextInvalidated = false
    private var suspended = false
    var query = "" { didSet { if oldValue != query { clearRead() } } }
    var selectedType: String? { didSet { if oldValue != selectedType { clearRead() } } }
    private(set) var errorMessage: String?

    init(organizationId: String, branchId: String, activityId: String,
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
    }
    var contextIsCurrent: Bool {
        !contextInvalidated && parentIsCurrent() && effectivePermissions.contains("business.full_access")
            && [organizationId, branchId, activityId].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    var hasLoaded: Bool {
        guard let readGeneration else { return false }
        return contextIsCurrent && !suspended && readAccess.acceptsUpdate(readGeneration)
    }
    var isLoading: Bool { requestId != nil && contextIsCurrent && !suspended }
    var isAccessDenied: Bool { !contextIsCurrent || readAccess.isDenied }
    var accessGeneration: UInt64 { epoch }
    var items: [BusinessMasterCatalogItem] { hasLoaded ? storedItems : [] }
    var taxProfiles: [BusinessTaxProfile] { hasLoaded ? storedProfiles : [] }
    var hasResults: Bool { !items.isEmpty }
    var normalizedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var adoptableCount: Int { items.filter { Self.eligible($0) }.count }
    var alreadyAdoptedCount: Int { items.filter(\.alreadyAdopted).count }
    var blockedCount: Int { items.filter { !Self.eligible($0) && !$0.alreadyAdopted }.count }
    func canAdopt(_ id: String, generation: UInt64) -> Bool {
        generation == epoch && items.contains { $0.id == id && Self.eligible($0) }
    }
    nonisolated static func eligible(_ item: BusinessMasterCatalogItem) -> Bool {
        item.canAdopt && !item.alreadyAdopted && item.masterStatus.uppercased() == "ACTIVE"
            && (item.existingBusinessProductId.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? true)
    }
    func loadIfNeeded() async {
        guard !hasLoaded, !isLoading else { return }
        await search()
    }
    func search() async {
        guard !suspended, !Task.isCancelled else { return }
        guard contextIsCurrent else { clearSensitiveProjections(); errorMessage = BusinessReadAccessState.restrictedMessage; return }
        clearRead()
        let request = UUID(), generation = readAccess.generation, revision = epoch
        let requestedQuery = normalizedQuery, requestedType = selectedType
        requestId = request
        errorMessage = nil
        defer {
            if requestId == request {
                requestId = nil
                if Task.isCancelled { clearRead() }
            }
        }
        do {
            let tax = try await repository.listTaxProfiles(organizationId: organizationId)
            guard current(request, generation, revision) else { return }
            let response = try await repository.searchMasterCatalogItems(organizationId: organizationId,
                branchId: branchId, activityId: activityId, query: requestedQuery, type: requestedType, limit: 25)
            guard current(request, generation, revision) else { return }
            let ids = response.items.map(\.id), codes = tax.profiles.map(\.code)
            guard Set(ids).count == ids.count, Set(codes).count == codes.count,
                  (ids + codes).allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                errorMessage = "No se pudo verificar el catálogo maestro. Vuelve a consultarlo."
                return
            }
            guard readAccess.acceptRead(generation) else { return }
            storedProfiles = tax.profiles.filter { $0.enabled && $0.canUseForProducts && !$0.internalOnly }
            storedItems = response.items
            readGeneration = generation
        } catch {
            guard current(request, generation, revision) else { return }
            if error is CancellationError { return }
            if !recordAccessFailure(error) {
                errorMessage = "No se pudo consultar el catálogo maestro. Vuelve a intentarlo."
            }
        }
    }
    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard let error = error as? APIError, BusinessReadAccessState.isDenial(error) else { return false }
        readAccess.deny()
        clearSensitiveProjections()
        errorMessage = BusinessReadAccessState.restrictedMessage
        onAccessDenied(error)
        return true
    }
    func clearSensitiveProjections() {
        clearRead()
        query = ""
        selectedType = nil
        errorMessage = nil
    }
    func invalidateContext() { contextInvalidated = true; clearSensitiveProjections() }
    func suspend() { suspended = true; clearSensitiveProjections() }
    func resume() async { suspended = false; await loadIfNeeded() }
    private func clearRead() {
        epoch &+= 1
        requestId = nil
        readGeneration = nil
        storedItems = []
        storedProfiles = []
        errorMessage = nil
    }
    private func current(_ request: UUID, _ generation: UInt64, _ revision: UInt64) -> Bool {
        contextIsCurrent && !suspended && requestId == request && generation == readAccess.generation
            && revision == epoch && !Task.isCancelled
    }
}
