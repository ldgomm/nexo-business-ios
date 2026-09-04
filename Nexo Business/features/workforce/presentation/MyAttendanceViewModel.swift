//
//  MyAttendanceViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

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
    @Published private(set) var employeeDirectory: [BusinessEmployeeDirectoryEntry] = []
    @Published private(set) var directoryFailureMessage: String?
    private let repository: any BusinessWorkforceRepository

    init(repository: any BusinessWorkforceRepository) {
        self.repository = repository
    }

    func load(employeeId: String) async {
        state = .loading
        do { state = .loaded(try await repository.loadSnapshot(employeeId: employeeId)) }
        catch { state = .failed(String(describing: error)) }
    }

    func loadEmployeeDirectory() async {
        do {
            employeeDirectory = try await repository.loadEmployeeDirectory()
            directoryFailureMessage = nil
        } catch {
            employeeDirectory = []
            directoryFailureMessage = String(describing: error)
        }
    }

    func clearSensitiveProjections() {
        state = .idle
        employeeDirectory = []
        directoryFailureMessage = nil
    }

    func submitCorrection(_ intent: BusinessAttendanceCorrectionIntent, identity: BusinessWorkforceCommandIdentity) async {
        do { state = .loaded(try await repository.submitAttendanceCorrection(intent, identity: identity).snapshot) }
        catch { state = .failed(String(describing: error)) }
    }
}
