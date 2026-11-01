import Foundation
import Observation

@MainActor
@Observable
final class MyLeaveViewModel {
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
    func load(employeeId: String, destination: BusinessWorkforceDestination = .myLeave) async {
        await store.load(employeeId: employeeId, destination: destination)
    }
    func submit(_ intent: BusinessLeaveRequestIntent, identity: BusinessWorkforceCommandIdentity, authorizationID: UUID? = nil) async {
        await store.send(.request(intent), identity: identity, authorizationID: authorizationID)
    }
    func decide(_ intent: BusinessLeaveDecisionIntent, identity: BusinessWorkforceCommandIdentity, authorizationID: UUID? = nil) async {
        await store.send(.decision(intent), identity: identity, authorizationID: authorizationID)
    }
    func cancel(id: String, identity: BusinessWorkforceCommandIdentity, authorizationID: UUID? = nil) async {
        await store.send(.cancellation(id), identity: identity, authorizationID: authorizationID)
    }
}
