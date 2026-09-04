//
//  MyLeaveViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Combine
import Foundation

final class MyLeaveViewModel: ObservableObject {
    @Published private(set) var snapshot: BusinessWorkforceSnapshot?
    @Published private(set) var failureMessage: String?
    private let repository: any BusinessWorkforceRepository

    init(repository: any BusinessWorkforceRepository) { self.repository = repository }

    func load(employeeId: String) async {
        do { snapshot = try await repository.loadSnapshot(employeeId: employeeId); failureMessage = nil }
        catch { failureMessage = String(describing: error) }
    }

    func submit(_ intent: BusinessLeaveRequestIntent, identity: BusinessWorkforceCommandIdentity) async {
        do { snapshot = try await repository.submitLeaveRequest(intent, identity: identity).snapshot; failureMessage = nil }
        catch { failureMessage = String(describing: error) }
    }

    func decide(_ intent: BusinessLeaveDecisionIntent, identity: BusinessWorkforceCommandIdentity) async {
        do { snapshot = try await repository.decideLeaveRequest(intent, identity: identity).snapshot; failureMessage = nil }
        catch { failureMessage = String(describing: error) }
    }

    func cancel(id: String, identity: BusinessWorkforceCommandIdentity) async {
        do { snapshot = try await repository.cancelLeaveRequest(id: id, identity: identity).snapshot; failureMessage = nil }
        catch { failureMessage = String(describing: error) }
    }
}
