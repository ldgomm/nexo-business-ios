import Combine
import Foundation

final class MyAttendanceViewModel: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case loaded(BusinessWorkforceSnapshot)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    private let repository: any BusinessWorkforceRepository

    init(repository: any BusinessWorkforceRepository) {
        self.repository = repository
    }

    func load(employeeId: String) async {
        state = .loading
        do { state = .loaded(try await repository.loadSnapshot(employeeId: employeeId)) }
        catch { state = .failed(String(describing: error)) }
    }

    func submitCorrection(_ intent: BusinessAttendanceCorrectionIntent, identity: BusinessWorkforceCommandIdentity) async {
        do { state = .loaded(try await repository.submitAttendanceCorrection(intent, identity: identity).snapshot) }
        catch { state = .failed(String(describing: error)) }
    }
}
