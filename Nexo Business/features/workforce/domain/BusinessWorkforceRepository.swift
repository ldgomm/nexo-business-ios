//
//  BusinessWorkforceRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation

protocol BusinessWorkforceRepository {
    func loadEmployeeDirectory() async throws -> [BusinessEmployeeDirectoryEntry]
    func loadSnapshot(employeeId: String) async throws -> BusinessWorkforceSnapshot
    func submitAttendanceCorrection(
        _ intent: BusinessAttendanceCorrectionIntent,
        identity: BusinessWorkforceCommandIdentity
    ) async throws -> BusinessWorkforceCommandOutcome
    func decideAttendanceException(
        _ intent: BusinessAttendanceExceptionDecisionIntent,
        identity: BusinessWorkforceCommandIdentity
    ) async throws -> BusinessWorkforceCommandOutcome
    func submitLeaveRequest(
        _ intent: BusinessLeaveRequestIntent,
        identity: BusinessWorkforceCommandIdentity
    ) async throws -> BusinessWorkforceCommandOutcome
    func decideLeaveRequest(
        _ intent: BusinessLeaveDecisionIntent,
        identity: BusinessWorkforceCommandIdentity
    ) async throws -> BusinessWorkforceCommandOutcome
    func cancelLeaveRequest(
        id: String,
        identity: BusinessWorkforceCommandIdentity
    ) async throws -> BusinessWorkforceCommandOutcome
}

enum BusinessWorkforceRepositoryFailure: Error, Equatable {
    case denied
    case revisionConflict(currentRevision: String)
    case validation(String)
    case unavailable
}
