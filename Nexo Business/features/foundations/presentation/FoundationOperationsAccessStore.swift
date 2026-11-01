import Foundation
import Observation

@MainActor
@Observable
final class FoundationReadAccessScope {
    private var state = BusinessReadAccessState()
    var generation: UInt64 { state.generation }
    var isDenied: Bool { state.isDenied }
    func deny() { state.deny() }
    func acceptRead(_ generation: UInt64) -> Bool { state.acceptRead(generation) }
    func accepts(_ generation: UInt64?) -> Bool {
        guard let generation else { return false }
        return state.acceptsUpdate(generation)
    }
    static func isDenial(_ error: Error) -> Bool {
        if BusinessReadAccessState.isDenial(error) { return true }
        guard let error = error as? FoundationOperationsError else { return false }
        switch error {
        case .denied, .tenantMismatch, .branchMismatch, .actorMismatch: return true
        default: return false
        }
    }
}

@MainActor
@Observable
final class FoundationOperationsAccessStore {
    let context: FoundationOperationsAccessContext
    let accessScope: FoundationReadAccessScope
    private let repository: any FoundationOperationsRepository
    private let queues: Set<FoundationQueueKind>
    private var storedItems: [FoundationQueueItem] = []
    private var storedErrors: [String] = []
    private var storedError: FoundationOperationsError?
    private var storedOutcome: FoundationRecoveryOutcome?
    private var readGeneration: UInt64?
    private var operation: UUID?
    private var operationGeneration: UInt64?
    private var recoveringItemId: String?
    private var loaded = false

    init(repository: any FoundationOperationsRepository, context: FoundationOperationsAccessContext,
         queues: Set<FoundationQueueKind>? = nil,
         accessScope: FoundationReadAccessScope? = nil) {
        self.repository = repository
        self.context = context
        self.queues = queues ?? Set(FoundationQueueKind.allCases)
        self.accessScope = accessScope ?? FoundationReadAccessScope()
    }

    var hasAuthorizedRead: Bool { accessScope.accepts(readGeneration) }
    var items: [FoundationQueueItem] { hasAuthorizedRead ? storedItems : [] }
    var serverErrors: [String] { hasAuthorizedRead ? storedErrors : [] }
    var lastOutcome: FoundationRecoveryOutcome? { hasAuthorizedRead ? storedOutcome : nil }
    var error: FoundationOperationsError? {
        if accessScope.isDenied { return .denied }
        if let readGeneration, readGeneration != accessScope.generation { return .denied }
        if let operationGeneration, operationGeneration != accessScope.generation { return .denied }
        return storedError
    }
    var isLoading: Bool { operation != nil && operationGeneration == accessScope.generation }
    var hasLoaded: Bool { loaded || error != nil }
    var recoveringItemIds: Set<String> {
        guard isLoading, let recoveringItemId else { return [] }
        return [recoveringItemId]
    }
    var visibleQueues: [FoundationQueueKind] {
        FoundationQueueKind.allCases.filter { queues.contains($0) && FoundationOperationsAccessPolicy.canRead($0, context: context) }
    }

    func canPresent(context current: FoundationOperationsAccessContext) -> Bool {
        current == context && hasAuthorizedRead
    }
    func clearSensitiveProjections() {
        operation = nil
        operationGeneration = nil
        recoveringItemId = nil
        conceal()
        storedError = nil
        loaded = false
    }
    private func conceal() {
        storedItems = []
        storedErrors = []
        storedOutcome = nil
        readGeneration = nil
    }
    private func begin(recovering itemId: String? = nil) -> (UUID, UInt64) {
        let request = UUID()
        operation = request
        operationGeneration = accessScope.generation
        recoveringItemId = itemId
        storedError = nil
        storedOutcome = nil
        return (request, accessScope.generation)
    }
    private func current(_ request: UUID, _ generation: UInt64) -> Bool {
        operation == request && accessScope.generation == generation && !Task.isCancelled
    }
    private func finish(_ request: UUID) {
        guard operation == request else { return }
        operation = nil
        recoveringItemId = nil
        if Task.isCancelled { conceal(); storedError = nil }
    }
    private static func safeId(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 160 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 58 || $0 == 95
        }
    }
    private func validate(_ snapshot: FoundationQueueSnapshot) throws -> [FoundationQueueItem] {
        guard snapshot.tenantId == context.tenantId else { throw FoundationOperationsError.tenantMismatch }
        guard snapshot.branchId == context.branchId else { throw FoundationOperationsError.branchMismatch }
        guard snapshot.actorId == context.actorId else { throw FoundationOperationsError.actorMismatch }
        guard snapshot.items.allSatisfy({ $0.tenantId == context.tenantId }) else { throw FoundationOperationsError.tenantMismatch }
        guard snapshot.items.allSatisfy({ $0.branchId == context.branchId }) else { throw FoundationOperationsError.branchMismatch }
        guard snapshot.items.allSatisfy({ $0.actorId == context.actorId }) else { throw FoundationOperationsError.actorMismatch }
        guard FoundationOperationsAccessPolicy.accepts(snapshot, context: context), snapshot.revision >= 0,
              Set(snapshot.items.map(\.id)).count == snapshot.items.count,
              snapshot.items.allSatisfy({ Self.safeId($0.id) && $0.revision >= 0 }) else {
            throw FoundationOperationsError.invalidResponse
        }
        return snapshot.items.filter { queues.contains($0.queue) && FoundationOperationsAccessPolicy.accepts($0, context: context) }
            .sorted {
                if $0.queue.rawValue == $1.queue.rawValue { return $0.title < $1.title }
                return $0.queue.rawValue < $1.queue.rawValue
            }
    }
    private func validate(_ item: FoundationQueueItem, reference: FoundationQueueItem) throws {
        guard item.tenantId == context.tenantId else { throw FoundationOperationsError.tenantMismatch }
        guard item.branchId == context.branchId else { throw FoundationOperationsError.branchMismatch }
        guard item.actorId == context.actorId else { throw FoundationOperationsError.actorMismatch }
        guard item.id == reference.id, item.foundation == reference.foundation, item.queue == reference.queue,
              item.revision >= 0 else {
            throw FoundationOperationsError.invalidResponse
        }
        guard FoundationOperationsAccessPolicy.accepts(item, context: context) else { throw FoundationOperationsError.denied }
    }
    private func publish(_ snapshot: FoundationQueueSnapshot, items: [FoundationQueueItem], generation: UInt64) {
        guard accessScope.acceptRead(generation) else { return }
        storedItems = items
        storedErrors = snapshot.errors
        readGeneration = generation
        storedError = nil
        loaded = true
    }
    private func fail(_ error: Error) {
        conceal()
        loaded = true
        if error is CancellationError { storedError = nil; return }
        if FoundationReadAccessScope.isDenial(error) {
            accessScope.deny()
            storedError = .denied
            return
        }
        guard let known = error as? FoundationOperationsError else {
            storedError = .transport("No se pudieron cargar las operaciones.")
            return
        }
        switch known {
        case .transport: storedError = .transport("No se pudieron cargar las operaciones.")
        case .unknownState: storedError = .unknownState("UNSUPPORTED")
        case .unsupportedCriticalField: storedError = .unsupportedCriticalField("UNSUPPORTED")
        default: storedError = known
        }
    }

    func load(context currentContext: FoundationOperationsAccessContext? = nil) async {
        if let currentContext, currentContext != context {
            clearSensitiveProjections()
            fail(FoundationOperationsError.denied)
            return
        }
        guard !Task.isCancelled else { clearSensitiveProjections(); return }
        let (request, generation) = begin()
        conceal()
        defer { finish(request) }
        guard !visibleQueues.isEmpty else { fail(FoundationOperationsError.denied); return }
        do {
            let snapshot = try await repository.loadQueues(tenantId: context.tenantId, branchId: context.branchId, actorId: context.actorId)
            guard current(request, generation) else { return }
            let visible = try validate(snapshot)
            publish(snapshot, items: visible, generation: generation)
        } catch {
            guard current(request, generation) else { return }
            fail(error)
        }
    }

    func recoveryActions(for item: FoundationQueueItem) -> [String] {
        guard hasAuthorizedRead, !isLoading, items.contains(item) else { return [] }
        return item.recoveryActions.filter { FoundationOperationsAccessPolicy.canRecover(item, action: $0, context: context) }
    }

    func recover(_ item: FoundationQueueItem, action: String, identity: FoundationCommandIdentity) async {
        guard !Task.isCancelled else { clearSensitiveProjections(); return }
        guard !isLoading else { return }
        guard recoveryActions(for: item).contains(action), Self.safeId(item.id) else {
            fail(FoundationOperationsError.denied)
            return
        }
        guard identity.expectedRevision == item.revision,
              !identity.requestId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !identity.idempotencyKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            fail(FoundationOperationsError.staleRevision)
            return
        }
        let (request, generation) = begin(recovering: item.id)
        defer { finish(request) }
        do {
            let before = try await repository.loadItem(id: item.id, tenantId: context.tenantId, branchId: context.branchId, actorId: context.actorId)
            guard current(request, generation) else { return }
            try validate(before, reference: item)
            guard before == item, FoundationOperationsAccessPolicy.canRecover(before, action: action, context: context) else {
                throw FoundationOperationsError.staleRevision
            }
            conceal()
            let outcome = try await repository.submitRecovery(.init(tenantId: context.tenantId, branchId: context.branchId,
                actorId: context.actorId, itemId: item.id, action: action, reason: nil, command: identity))
            guard current(request, generation) else { return }
            guard !outcome.operationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  outcome.itemId == item.id, outcome.state.isKnown, outcome.revision >= item.revision else {
                throw FoundationOperationsError.invalidResponse
            }
            let after = try await repository.loadItem(id: item.id, tenantId: context.tenantId, branchId: context.branchId, actorId: context.actorId)
            guard current(request, generation) else { return }
            try validate(after, reference: item)
            guard after.revision >= outcome.revision else { throw FoundationOperationsError.staleRevision }
            guard after.revision != outcome.revision || after.state == outcome.state else { throw FoundationOperationsError.invalidResponse }
            let snapshot = try await repository.loadQueues(tenantId: context.tenantId, branchId: context.branchId, actorId: context.actorId)
            guard current(request, generation) else { return }
            let visible = try validate(snapshot)
            if let listed = snapshot.items.first(where: { $0.id == item.id }) {
                try validate(listed, reference: after)
                guard listed.revision >= after.revision else { throw FoundationOperationsError.staleRevision }
                guard listed.revision != after.revision || listed.state == after.state else { throw FoundationOperationsError.invalidResponse }
            }
            publish(snapshot, items: visible, generation: generation)
            storedOutcome = outcome
        } catch {
            guard current(request, generation) else { return }
            fail(error)
        }
    }
}
