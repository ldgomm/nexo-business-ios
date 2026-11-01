import Foundation
import Observation

@MainActor
@Observable
final class AttendanceExceptionViewModel {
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
    var snapshot: BusinessWorkforceSnapshot? { store.snapshot }
    var failureMessage: String? { store.failureMessage }
    func load(employeeId: String) async {
        await store.load(employeeId: employeeId, destination: .attendanceExceptions)
    }
    func decide(_ intent: BusinessAttendanceExceptionDecisionIntent, identity: BusinessWorkforceCommandIdentity, authorizationID: UUID? = nil) async {
        await store.send(.exception(intent), identity: identity, authorizationID: authorizationID)
    }
}
