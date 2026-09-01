import Combine
import Foundation

final class AttendanceExceptionViewModel: ObservableObject {
    @Published private(set) var snapshot: BusinessWorkforceSnapshot?
    @Published private(set) var failureMessage: String?
    private let repository: any BusinessWorkforceRepository

    init(repository: any BusinessWorkforceRepository) { self.repository = repository }

    func decide(_ intent: BusinessAttendanceExceptionDecisionIntent, identity: BusinessWorkforceCommandIdentity) async {
        do {
            snapshot = try await repository.decideAttendanceException(intent, identity: identity).snapshot
            failureMessage = nil
        } catch {
            failureMessage = String(describing: error)
        }
    }
}
