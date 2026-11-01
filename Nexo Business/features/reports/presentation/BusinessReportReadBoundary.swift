import Combine
import Foundation

@MainActor
final class BusinessReportReadBoundary: ObservableObject {
    @Published private(set) var generation: UInt64 = 0
    @Published private(set) var isDenied = false
    private var context: BusinessReportSecurityContext?

    static let restricted = BusinessReportFailure(
        category: .authorisation, code: "reports.access.recheck_required",
        message: "Acceso restringido. Actualiza para volver a comprobar tus permisos."
    )

    func matches(_ context: BusinessReportSecurityContext) -> Bool { self.context == context }

    func bind(_ context: BusinessReportSecurityContext) {
        guard self.context != context else { return }
        self.context = context
        generation &+= 1
        isDenied = false
    }

    func deny() {
        generation &+= 1
        isDenied = true
    }

    func acceptRead(_ generation: UInt64) -> Bool {
        guard generation == self.generation else { return false }
        isDenied = false
        return true
    }

    static func isDenial(_ error: Error) -> Bool {
        if BusinessReadAccessState.isDenial(error) { return true }
        if let access = error as? BusinessReportsAccessError,
           case .backendRejected(let status) = access {
            return status == 401 || status == 403
        }
        switch BusinessReportFailure.presentation(from: error).category {
        case .authentication, .authorisation, .tenantScope, .staleSecurityContext: return true
        default: return false
        }
    }

    static func canKeepPrevious(_ error: Error) -> Bool {
        guard !isDenial(error) else { return false }
        let failure = BusinessReportFailure.presentation(from: error)
        return failure.category == .transport || (failure.category == .backend && failure.retryable)
    }
}

nonisolated enum BusinessReportReadOperation: Equatable, Sendable {
    case catalogue
    case page(String)
    case daily(String)
    case drillDown(String, String)
    case requestExport(BusinessReportExportRequest)
    case exportJob(String)
}

nonisolated struct BusinessReportReadTicket: Equatable, Sendable {
    let id: UUID
    let generation: UInt64
    let operation: BusinessReportReadOperation
}

/// A published value belongs to one security generation; siblings share that generation.
@MainActor
class BusinessReportPresentation<Value: Equatable & Sendable>: ObservableObject {
    @Published private var storedState: BusinessReportLoadState<Value> = .idle
    @Published private var active: BusinessReportReadTicket?
    private var displayedGeneration: UInt64 = 0
    private var boundarySubscription: AnyCancellable?
    private(set) var accessBoundary: BusinessReportReadBoundary

    init(accessBoundary: BusinessReportReadBoundary? = nil) {
        self.accessBoundary = accessBoundary ?? BusinessReportReadBoundary()
        observeBoundary()
    }

    var isAccessDenied: Bool { accessBoundary.isDenied }
    var isLoading: Bool { active?.generation == accessBoundary.generation }

    var state: BusinessReportLoadState<Value> {
        if isAccessDenied { return .failed(BusinessReportReadBoundary.restricted) }
        guard displayedGeneration == accessBoundary.generation else { return .idle }
        return storedState
    }

    var currentValue: Value? {
        switch state {
        case .loaded(let value), .partial(let value, _), .stale(let value, _): return value
        default: return nil
        }
    }

    func useAccessBoundary(_ boundary: BusinessReportReadBoundary) {
        guard accessBoundary !== boundary else { return }
        conceal()
        accessBoundary = boundary
        displayedGeneration = boundary.generation
        observeBoundary()
    }

    func conceal() {
        active = nil
        storedState = .idle
        displayedGeneration = accessBoundary.generation
    }

    func begin(_ operation: BusinessReportReadOperation, context: BusinessReportSecurityContext) -> BusinessReportReadTicket? {
        guard !Task.isCancelled else { return nil }
        accessBoundary.bind(context)
        if let active, active.generation == accessBoundary.generation, active.operation == operation { return nil }
        let ticket = BusinessReportReadTicket(id: UUID(), generation: accessBoundary.generation, operation: operation)
        active = ticket
        displayedGeneration = ticket.generation
        storedState = .loading
        return ticket
    }

    func isCurrent(_ ticket: BusinessReportReadTicket) -> Bool {
        active == ticket && ticket.generation == accessBoundary.generation && !Task.isCancelled
    }

    func finish(_ ticket: BusinessReportReadTicket) {
        guard active == ticket else { return }
        active = nil
        if case .loading = storedState { storedState = .idle }
    }

    func publish(_ state: BusinessReportLoadState<Value>, ticket: BusinessReportReadTicket) {
        guard isCurrent(ticket), accessBoundary.acceptRead(ticket.generation) else { return }
        displayedGeneration = ticket.generation
        storedState = state
    }

    func fail(_ error: Error, ticket: BusinessReportReadTicket, previous: Value? = nil) {
        guard isCurrent(ticket) else { return }
        if BusinessReportReadBoundary.isDenial(error) {
            accessBoundary.deny()
            storedState = .failed(BusinessReportReadBoundary.restricted)
        } else if isAccessDenied {
            storedState = .failed(BusinessReportReadBoundary.restricted)
        } else if let previous, BusinessReportReadBoundary.canKeepPrevious(error) {
            storedState = .stale(previous, reason: BusinessReportFailure.presentation(from: error).message)
        } else {
            storedState = .failed(BusinessReportFailure.presentation(from: error))
        }
    }

    private func observeBoundary() {
        boundarySubscription = accessBoundary.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }
}
