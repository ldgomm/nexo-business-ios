import Foundation
import Observation

@MainActor
@Observable
final class MyAttendanceViewModel {
    enum State: Equatable {
        case idle
        case loading
        case loaded(BusinessWorkforceSnapshot)
        case failed(String)
    }
    private let store: BusinessWorkforceSnapshotStore
    var accessScope: BusinessWorkforceAccessScope { store.accessScope }
    var isAccessDenied: Bool { store.isAccessDenied }
    var hasAuthorizedRead: Bool { store.hasAuthorizedRead }
    var authorizationID: UUID? { store.authorizationID }
    func clearSensitiveProjections() { store.clearSensitiveProjections() }
    init(repository: any BusinessWorkforceRepository, organizationId: String? = nil,
         accessContext: BusinessWorkforceAccessContext? = nil, accessScope: BusinessWorkforceAccessScope? = nil) {
        store = BusinessWorkforceSnapshotStore(repository: repository, organizationId: organizationId,
            accessContext: accessContext, accessScope: accessScope)
    }
    var state: State {
        if store.isAccessDenied { return .failed(BusinessReadAccessState.restrictedMessage) }
        if store.isLoading { return .loading }
        if let message = store.failureMessage { return .failed(message) }
        if let snapshot = store.snapshot { return .loaded(snapshot) }
        return .idle
    }
    var employeeDirectory: [BusinessEmployeeDirectoryEntry] { store.employeeDirectory }
    var directoryFailureMessage: String? { store.failureMessage }
    var isDirectoryLoading: Bool { store.isLoading }
    var hasDirectoryRead: Bool { store.hasDirectoryRead }
    func canPresent(employeeId: String, destination: BusinessWorkforceDestination) -> Bool {
        store.canPresent(employeeId: employeeId, destination: destination)
    }
    func load(employeeId: String, destination: BusinessWorkforceDestination = .myAttendance) async {
        await store.load(employeeId: employeeId, destination: destination)
    }
    func loadEmployeeDirectory() async { await store.loadEmployeeDirectory() }
    func submitCorrection(_ intent: BusinessAttendanceCorrectionIntent, identity: BusinessWorkforceCommandIdentity, authorizationID: UUID? = nil) async {
        await store.send(.correction(intent), identity: identity, authorizationID: authorizationID)
    }
}
