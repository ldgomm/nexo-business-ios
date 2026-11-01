import Foundation
import Observation

@MainActor
@Observable
final class BusinessWorkforceAccessScope {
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
        if let failure = error as? BusinessWorkforceRepositoryFailure, case .denied = failure { return true }
        if let failure = error as? BusinessWorkforcePayrollTransportFailure {
            switch failure {
            case .unauthenticated, .denied: return true
            case .server(let code): return code == 401 || code == 403
            default: return false
            }
        }
        return false
    }
}

@MainActor
enum BusinessWorkforceCommand {
    case correction(BusinessAttendanceCorrectionIntent)
    case exception(BusinessAttendanceExceptionDecisionIntent)
    case request(BusinessLeaveRequestIntent)
    case decision(BusinessLeaveDecisionIntent)
    case cancellation(String)

    var destination: BusinessWorkforceDestination {
        switch self {
        case .correction, .exception: return .attendanceExceptions
        case .request, .cancellation: return .myLeave
        case .decision: return .leaveDecisions
        }
    }
    var permissions: Set<String> {
        switch self {
        case .correction: return ["attendance.correct", "workforce.attendance.review"]
        case .exception: return ["attendance.approve", "workforce.attendance.exception.review", "workforce.attendance.review"]
        case .request: return ["leave.request", "workforce.leave.read.self", "workforce.self_service"]
        case .decision: return ["leave.approve", "leave.manage", "workforce.leave.review"]
        case .cancellation: return ["leave.request", "leave.manage", "workforce.leave.read.self", "workforce.self_service"]
        }
    }
    func belongs(to snapshot: BusinessWorkforceSnapshot) -> Bool {
        switch self {
        case .correction(let intent): return snapshot.attendance.contains { $0.id == intent.attendanceId }
        case .exception(let intent): return snapshot.exceptions.contains { $0.id == intent.exceptionId }
        case .request(let intent): return snapshot.leaveBalances.contains { $0.leaveTypeId == intent.leaveTypeId }
        case .decision(let intent): return snapshot.leaveRequests.contains { $0.id == intent.leaveRequestId }
        case .cancellation(let id): return snapshot.leaveRequests.contains { $0.id == id }
        }
    }
    func send(to repository: any BusinessWorkforceRepository, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        switch self {
        case .correction(let intent): return try await repository.submitAttendanceCorrection(intent, identity: identity)
        case .exception(let intent): return try await repository.decideAttendanceException(intent, identity: identity)
        case .request(let intent): return try await repository.submitLeaveRequest(intent, identity: identity)
        case .decision(let intent): return try await repository.decideLeaveRequest(intent, identity: identity)
        case .cancellation(let id): return try await repository.cancelLeaveRequest(id: id, identity: identity)
        }
    }
}

private enum BusinessWorkforceResponseFailure: Error { case mismatchedContext }

/// Own reads authorize projections; a write acknowledgement cannot recover denied access.
@MainActor
@Observable
final class BusinessWorkforceSnapshotStore {
    let accessScope: BusinessWorkforceAccessScope
    private let repository: any BusinessWorkforceRepository
    private let organizationId: String?
    private let accessContext: BusinessWorkforceAccessContext?
    private var storedSnapshot: BusinessWorkforceSnapshot?
    private var storedDirectory: [BusinessEmployeeDirectoryEntry] = []
    private var storedFailure: String?
    private var projectionGeneration: UInt64?
    private var directoryGeneration: UInt64?
    private var errorGeneration: UInt64?
    private var readGeneration: UInt64?
    private var seenGeneration: UInt64
    private var operation = UUID()
    private var requestGeneration: UInt64?
    private var loading = false
    private var writing = false
    private var employeeId: String?
    private var directCommandAllowed: Bool

    init(repository: any BusinessWorkforceRepository, organizationId: String? = nil,
         accessContext: BusinessWorkforceAccessContext? = nil, accessScope: BusinessWorkforceAccessScope? = nil) {
        self.repository = repository
        self.organizationId = organizationId
        self.accessContext = accessContext
        let scope = accessScope ?? BusinessWorkforceAccessScope()
        self.accessScope = scope
        seenGeneration = scope.generation
        directCommandAllowed = organizationId == nil && accessContext == nil && !scope.isDenied
    }
    var snapshot: BusinessWorkforceSnapshot? { accessScope.accepts(projectionGeneration) ? storedSnapshot : nil }
    var employeeDirectory: [BusinessEmployeeDirectoryEntry] { accessScope.accepts(directoryGeneration) ? storedDirectory : [] }
    var isAccessDenied: Bool { accessScope.isDenied || seenGeneration != accessScope.generation }
    var failureMessage: String? {
        if isAccessDenied { return BusinessReadAccessState.restrictedMessage }
        return errorGeneration == accessScope.generation ? storedFailure : nil
    }
    var isLoading: Bool { loading && requestGeneration == accessScope.generation }
    var isWriting: Bool { writing && requestGeneration == accessScope.generation }
    var hasAuthorizedRead: Bool { snapshot != nil && accessScope.accepts(readGeneration) }
    var hasDirectoryRead: Bool { accessScope.accepts(directoryGeneration) }
    var authorizationID: UUID? { hasAuthorizedRead && !isLoading && !isWriting ? operation : nil }
    func canPresent(employeeId: String, destination: BusinessWorkforceDestination) -> Bool {
        hasAuthorizedRead && self.employeeId == employeeId && canRead(destination)
    }

    func clearSensitiveProjections() {
        operation = UUID(); requestGeneration = nil
        storedSnapshot = nil; storedDirectory = []; storedFailure = nil
        projectionGeneration = nil; directoryGeneration = nil; errorGeneration = nil; readGeneration = nil
        employeeId = nil; loading = false; writing = false; directCommandAllowed = false
    }
    private func current(_ operation: UUID, _ generation: UInt64) -> Bool {
        self.operation == operation && accessScope.generation == generation && !Task.isCancelled
    }
    private func finish(_ operation: UUID) {
        guard self.operation == operation else { return }
        if Task.isCancelled { clearSensitiveProjections() }
        else { loading = false; writing = false; requestGeneration = nil }
    }
    private func message(_ value: String) { storedFailure = value; errorGeneration = accessScope.generation }
    private func deny() {
        accessScope.deny()
        clearSensitiveProjections()
        message(BusinessReadAccessState.restrictedMessage)
    }
    private func consume(_ error: Error, operation: UUID, generation: UInt64) {
        guard current(operation, generation) else { return }
        if BusinessWorkforceAccessScope.isDenial(error) { deny(); return }
        clearSensitiveProjections()
        if error is CancellationError { return }
        message("No se pudo comprobar la información autorizada. Actualiza e inténtalo nuevamente.")
    }
    private func canRead(_ destination: BusinessWorkforceDestination) -> Bool {
        guard let accessContext else { return true }
        return BusinessWorkforceAccessPolicy.canAccess(destination, context: accessContext)
    }
    private func matches(_ value: BusinessWorkforceSnapshot, employeeId: String) -> Bool {
        let owner = value.identity.employeeId
        // The native route supplies the external employee/user id, as returned by the server.
        // Schedules and attendance are independently bounded by the backend; do not require
        // every exception's older attendance record to be in the current attendance page.
        return !owner.isEmpty && owner == employeeId &&
            (organizationId == nil || value.identity.organisationId == organizationId) &&
            !value.identity.employmentId.isEmpty && !value.identity.revision.isEmpty && !value.revision.isEmpty &&
            value.schedules.allSatisfy { $0.employeeId == owner } &&
            value.attendance.allSatisfy { $0.employeeId == owner } &&
            value.leaveRequests.allSatisfy { $0.employeeId == owner }
    }
    private func accept(_ value: BusinessWorkforceSnapshot, employeeId: String, generation: UInt64) -> Bool {
        guard matches(value, employeeId: employeeId), accessScope.acceptRead(generation) else { return false }
        storedSnapshot = value; projectionGeneration = generation; readGeneration = generation
        self.employeeId = employeeId; seenGeneration = generation
        storedFailure = nil; errorGeneration = nil
        return true
    }
    func load(employeeId: String, destination: BusinessWorkforceDestination) async {
        guard !Task.isCancelled else { return }
        clearSensitiveProjections()
        guard canRead(destination) else { deny(); return }
        guard !employeeId.isEmpty, employeeId.count <= 128,
              employeeId.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !employeeId.contains(where: { "/\\?#%".contains($0) }) else {
            message("No se pudo identificar al empleado."); return
        }
        let operation = self.operation; let generation = accessScope.generation
        requestGeneration = generation; loading = true
        defer { finish(operation) }
        do {
            let value = try await repository.loadSnapshot(employeeId: employeeId)
            guard current(operation, generation) else { return }
            guard accept(value, employeeId: employeeId, generation: generation) else {
                throw BusinessWorkforceResponseFailure.mismatchedContext
            }
        } catch { consume(error, operation: operation, generation: generation) }
    }
    func loadEmployeeDirectory() async {
        guard !Task.isCancelled else { return }
        clearSensitiveProjections()
        guard canRead(.employeeDirectory) else { deny(); return }
        let operation = self.operation; let generation = accessScope.generation
        requestGeneration = generation; loading = true
        defer { finish(operation) }
        do {
            let rows = try await repository.loadEmployeeDirectory()
            guard current(operation, generation) else { return }
            guard rows.allSatisfy({ !$0.id.isEmpty && !$0.revision.isEmpty }),
                  accessScope.acceptRead(generation) else { throw BusinessWorkforceResponseFailure.mismatchedContext }
            storedDirectory = rows; directoryGeneration = generation; seenGeneration = generation
        } catch { consume(error, operation: operation, generation: generation) }
    }
    func send(_ command: BusinessWorkforceCommand, identity: BusinessWorkforceCommandIdentity, authorizationID: UUID? = nil) async {
        guard !Task.isCancelled, !isWriting, !isLoading, !isAccessDenied else { return }
        let hasRead = hasAuthorizedRead
        guard hasRead || directCommandAllowed else {
            message("Actualiza la información antes de enviar la solicitud."); return
        }
        if let authorizationID, authorizationID != self.authorizationID { return }
        if let accessContext {
            // A command's server permissions can be narrower than the destination's read permissions.
            let permitsCommand = accessContext.allowedPermissions.contains("*") ||
                !accessContext.allowedPermissions.isDisjoint(with: command.permissions)
            let permitsDestination = canRead(command.destination) ||
                (command.destination == .myLeave && canRead(.leaveDecisions))
            guard permitsCommand && permitsDestination else { deny(); return }
        }
        guard !identity.requestId.isEmpty, !identity.idempotencyKey.isEmpty, !identity.expectedRevision.isEmpty else {
            message("La solicitud necesita su identidad y revisión originales."); return
        }
        let target = employeeId
        if hasRead {
            guard let value = snapshot, value.revision == identity.expectedRevision, command.belongs(to: value) else {
                message("La solicitud no corresponde a la información actual. Actualiza antes de continuar."); return
            }
        }
        let generation = accessScope.generation
        let operation = self.operation
        requestGeneration = generation; writing = true; storedFailure = nil; errorGeneration = nil
        defer { finish(operation) }
        do {
            let outcome = try await command.send(to: repository, identity: identity)
            guard current(operation, generation) else { return }
            let expectedEmployee = target ?? outcome.snapshot.identity.employeeId
            guard !outcome.commandId.isEmpty, outcome.revision == outcome.snapshot.revision,
                  matches(outcome.snapshot, employeeId: expectedEmployee) else {
                throw BusinessWorkforceResponseFailure.mismatchedContext
            }
            if hasRead {
                // POST acknowledgement is not a read grant, even when it embeds a snapshot.
                storedSnapshot = nil; projectionGeneration = nil; readGeneration = nil
                let refreshed = try await repository.loadSnapshot(employeeId: expectedEmployee)
                guard current(operation, generation) else { return }
                guard accept(refreshed, employeeId: expectedEmployee, generation: generation) else {
                    throw BusinessWorkforceResponseFailure.mismatchedContext
                }
                // A new read replaces the authorization held by any older editor.
                self.operation = UUID(); writing = false; requestGeneration = nil
            } else {
                // Preserve the established direct-command contract. It cannot recover denial
                // and it never supplies the own-read flag required by a native surface.
                storedSnapshot = outcome.snapshot; projectionGeneration = generation; seenGeneration = generation
                directCommandAllowed = false
            }
        } catch { consume(error, operation: operation, generation: generation) }
    }
}
