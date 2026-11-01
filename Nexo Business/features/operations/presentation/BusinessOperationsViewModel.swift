import Foundation
import Observation

@MainActor
@Observable
final class BusinessOperationsReadAccessScope {
    private var state = BusinessReadAccessState()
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
final class BusinessOperationsViewModel {
    let accessScope: BusinessOperationsReadAccessScope
    private let scope: BusinessOperationsScope
    private let access: BusinessOperationsAccessContext
    private let repository: any BusinessOperationsRepository
    private var storedSnapshot: BusinessOperationsSnapshot?
    private var storedError: String?
    private var storedOutcome: String?
    private var readGeneration: UInt64?
    private var operation: UUID?
    private var operationGeneration: UInt64?
    private var activeResourceId: String?
    private var contextInvalidated = false

    private enum ReadFailure: Error, Equatable {
        case denied, invalidResponse, staleReference, missingPayload
    }

    init(scope: BusinessOperationsScope, access: BusinessOperationsAccessContext,
         repository: any BusinessOperationsRepository,
         accessScope: BusinessOperationsReadAccessScope? = nil) {
        self.scope = scope
        self.access = access
        self.repository = repository
        self.accessScope = accessScope ?? BusinessOperationsReadAccessScope()
    }

    var hasAuthorizedRead: Bool { !contextInvalidated && accessScope.accepts(readGeneration) }
    var snapshot: BusinessOperationsSnapshot? { hasAuthorizedRead ? storedSnapshot : nil }
    var outcomeMessage: String? { hasAuthorizedRead ? storedOutcome : nil }
    var errorMessage: String? {
        if contextInvalidated || accessScope.isDenied { return BusinessReadAccessState.restrictedMessage }
        if let readGeneration, readGeneration != accessScope.generation { return BusinessReadAccessState.restrictedMessage }
        if let operationGeneration, operationGeneration != accessScope.generation { return BusinessReadAccessState.restrictedMessage }
        return storedError
    }
    var isLoading: Bool { operation != nil && operationGeneration == accessScope.generation }
    var activeResourceIds: Set<String> {
        guard isLoading, let activeResourceId else { return [] }
        return [activeResourceId]
    }
    var visibleModules: [BusinessOperationsModule] {
        BusinessOperationsAccessPolicy.visibleModules(access)
    }
    func canPresent(scope currentScope: BusinessOperationsScope, access currentAccess: BusinessOperationsAccessContext) -> Bool {
        currentScope == scope && currentAccess == access && hasAuthorizedRead
    }
    func items(for module: BusinessOperationsModule) -> [BusinessOperationItem] {
        snapshot?.items.filter { $0.module == module } ?? []
    }
    func canSubmit(_ action: BusinessOperationAction, for item: BusinessOperationItem) -> Bool {
        hasAuthorizedRead && !isLoading && snapshot?.items.contains(item) == true
            && item.availableActions.contains(action) && Self.belongs(action, to: item)
            && BusinessOperationsAccessPolicy.canExecute(action, module: item.module, context: access)
    }
    func clearSensitiveProjections() {
        operation = nil
        operationGeneration = nil
        activeResourceId = nil
        conceal()
        storedError = nil
    }
    private func conceal() {
        storedSnapshot = nil
        storedOutcome = nil
        readGeneration = nil
    }
    private func begin(resourceId: String? = nil) -> (UUID, UInt64) {
        let request = UUID()
        operation = request
        operationGeneration = accessScope.generation
        activeResourceId = resourceId
        storedError = nil
        conceal()
        return (request, accessScope.generation)
    }
    private func current(_ request: UUID, _ generation: UInt64) -> Bool {
        !contextInvalidated && operation == request && generation == accessScope.generation && !Task.isCancelled
    }
    private func finish(_ request: UUID) {
        guard operation == request else { return }
        operation = nil
        activeResourceId = nil
        if Task.isCancelled { conceal(); storedError = nil }
    }
    private static func nonblank(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private static func belongs(_ action: BusinessOperationAction, to item: BusinessOperationItem) -> Bool {
        switch action {
        case .recordDelivery: return item.module == .logistics && item.kind == "DELIVERY"
        case .allocateLandedCost: return item.module == .commercialImports && item.kind == "LANDED_COST"
        case .reserveMaterial, .recordMaterialIssue:
            return item.module == .production && item.kind == "MATERIAL_REQUIREMENT"
        case .recordFinishedGoods: return item.module == .production && item.kind == "PRODUCTION_ORDER"
        }
    }
    private static func hasMatchingKind(_ item: BusinessOperationItem) -> Bool {
        switch item.module {
        case .logistics: return ["RECEIPT", "DELIVERY", "TRANSPORT_TRIP"].contains(item.kind)
        case .commercialImports: return ["COMMERCIAL_IMPORT", "LANDED_COST"].contains(item.kind)
        case .production: return ["PRODUCTION_ORDER", "MATERIAL_REQUIREMENT"].contains(item.kind)
        }
    }
    private func validate(_ loaded: BusinessOperationsSnapshot) throws {
        guard loaded.organizationId == scope.organizationId, loaded.branchId == scope.branchId,
              loaded.activityId == scope.activityId else { throw ReadFailure.denied }
        let visible = Set(visibleModules)
        let returned = Set(loaded.modules)
        guard returned.isSubset(of: visible), loaded.items.allSatisfy({ returned.contains($0.module) }) else {
            throw ReadFailure.denied
        }
        guard loaded.authoritativeSource == "POSTGRESQL", !loaded.clientCalculationAllowed,
              Self.nonblank(loaded.generatedAt), returned.count == loaded.modules.count,
              Set(loaded.items.map(\.id)).count == loaded.items.count,
              loaded.items.allSatisfy({ item in
                  UUID(uuidString: item.id) != nil && Self.hasMatchingKind(item)
                      && Self.nonblank(item.state) && Self.nonblank(item.updatedAt)
                      && (item.revision.map { $0 >= 0 } ?? true)
                      && Set(item.availableActions.map(\.rawValue)).count == item.availableActions.count
                      && item.availableActions.allSatisfy { Self.belongs($0, to: item) }
              }) else { throw ReadFailure.invalidResponse }
    }
    private func publish(_ loaded: BusinessOperationsSnapshot, generation: UInt64) {
        guard accessScope.acceptRead(generation) else { return }
        storedSnapshot = loaded
        readGeneration = generation
        storedError = nil
    }
    private func fail(_ error: Error) {
        conceal()
        if error is CancellationError { storedError = nil; return }
        if BusinessReadAccessState.isDenial(error) || (error as? ReadFailure) == .denied {
            accessScope.deny()
            storedError = BusinessReadAccessState.restrictedMessage
            return
        }
        switch error as? ReadFailure {
        case .invalidResponse: storedError = "El servidor devolvió una composición operativa que no es segura."
        case .staleReference: storedError = "La operación cambió. Actualiza los datos antes de continuar."
        case .missingPayload: storedError = "El servidor no indicó los datos necesarios para esta operación."
        default: storedError = "No se pudieron cargar las operaciones. Reintenta la lectura."
        }
    }

    func load(scope currentScope: BusinessOperationsScope? = nil,
              access currentAccess: BusinessOperationsAccessContext? = nil) async {
        if currentScope.map({ $0 != scope }) == true || currentAccess.map({ $0 != access }) == true {
            contextInvalidated = true
        }
        guard !contextInvalidated else { clearSensitiveProjections(); fail(ReadFailure.denied); return }
        guard !Task.isCancelled else { clearSensitiveProjections(); return }
        let (request, generation) = begin()
        defer { finish(request) }
        guard [scope.organizationId, scope.branchId, scope.activityId].allSatisfy(Self.nonblank),
              !visibleModules.isEmpty else { fail(ReadFailure.denied); return }
        do {
            let loaded = try await repository.loadSnapshot(scope: scope)
            guard current(request, generation) else { return }
            try validate(loaded)
            publish(loaded, generation: generation)
        } catch {
            guard current(request, generation) else { return }
            fail(error)
        }
    }

    func submit(_ action: BusinessOperationAction, for item: BusinessOperationItem) async {
        guard !Task.isCancelled else { clearSensitiveProjections(); return }
        guard !isLoading else { return }
        guard canSubmit(action, for: item) else { fail(ReadFailure.denied); return }
        let (request, generation) = begin(resourceId: item.id)
        defer { finish(request) }
        do {
            let before = try await repository.loadSnapshot(scope: scope)
            guard current(request, generation) else { return }
            try validate(before)
            guard let fresh = before.items.first(where: { $0.id == item.id }), fresh == item else {
                throw ReadFailure.staleReference
            }
            let payload = try Self.payload(action, item: fresh)
            let correlation = "business-operations-\(UUID().uuidString.lowercased())"
            let key = IdempotencyKey(rawValue: "business-operations-\(action.rawValue.lowercased())-\(item.id)")
            let outcome = try await repository.submit(scope: scope,
                request: BusinessOperationCommandRequest(action: action, resourceId: fresh.id, payload: payload),
                idempotencyKey: key, correlationId: correlation)
            guard current(request, generation) else { return }
            guard outcome.action == action, outcome.resourceId == fresh.id,
                  outcome.authoritativeSource == "POSTGRESQL", outcome.effectCount > 0,
                  UUID(uuidString: outcome.effectId) != nil, Self.nonblank(outcome.state),
                  outcome.idempotencyReplayed || outcome.correlationId == nil || outcome.correlationId == correlation else {
                throw ReadFailure.invalidResponse
            }
            let after = try await repository.loadSnapshot(scope: scope)
            guard current(request, generation) else { return }
            try validate(after)
            guard let refreshed = after.items.first(where: { $0.id == fresh.id }),
                  refreshed.module == fresh.module, refreshed.kind == fresh.kind else {
                throw ReadFailure.staleReference
            }
            if let revision = fresh.revision {
                guard let updated = refreshed.revision, updated >= revision else { throw ReadFailure.staleReference }
            }
            publish(after, generation: generation)
            storedOutcome = outcome.idempotencyReplayed
                ? "La operación ya estaba aplicada; no se duplicó el efecto."
                : "Operación confirmada por el servidor: \(outcome.state)."
        } catch {
            guard current(request, generation) else { return }
            fail(error)
        }
    }

    private static func payload(_ action: BusinessOperationAction, item: BusinessOperationItem) throws -> [String: String] {
        switch action {
        case .recordDelivery:
            let keys = ["evidenceThreadId", "recipientLabel", "capturedAt", "checksumSha256"]
            guard keys.allSatisfy({ item.commandPayload[$0].map(nonblank) == true }) else { throw ReadFailure.missingPayload }
            return item.commandPayload.filter { keys.contains($0.key) }
        case .allocateLandedCost: return [:]
        case .reserveMaterial:
            guard let quantity = item.commandPayload["pendingReservationExact"], nonblank(quantity) else { throw ReadFailure.missingPayload }
            return ["quantityExact": quantity]
        case .recordMaterialIssue:
            guard let quantity = item.commandPayload["pendingIssueExact"], nonblank(quantity) else { throw ReadFailure.missingPayload }
            return ["quantityExact": quantity]
        case .recordFinishedGoods:
            guard let quantity = item.quantityExact, nonblank(quantity),
                  let evidence = item.commandPayload["evidenceThreadId"], nonblank(evidence) else { throw ReadFailure.missingPayload }
            return ["quantityExact": quantity, "evidenceThreadId": evidence]
        }
    }
}
