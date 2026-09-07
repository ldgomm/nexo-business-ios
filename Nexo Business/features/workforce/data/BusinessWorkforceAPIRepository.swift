//
//  BusinessWorkforceAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation

struct BusinessWorkforceTransportRequest: Equatable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data?
}

final class BusinessWorkforceAPIRepository: BusinessWorkforceRepository {
    typealias Transport = (BusinessWorkforceTransportRequest) async throws -> Data

    private let transport: Transport
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(transport: @escaping Transport, decoder: JSONDecoder = JSONDecoder(), encoder: JSONEncoder = JSONEncoder()) {
        self.transport = transport
        self.decoder = decoder
        self.encoder = encoder
    }

    func loadEmployeeDirectory() async throws -> [BusinessEmployeeDirectoryEntry] {
        let data = try await transport(.init(
            method: "GET",
            path: "/business/runtime/workforce/employees",
            headers: [:],
            body: nil
        ))
        return try decoder.decode([BusinessEmployeeDirectoryEntry].self, from: data)
    }

    func loadSnapshot(employeeId: String) async throws -> BusinessWorkforceSnapshot {
        let data = try await transport(.init(
            method: "GET",
            path: "/business/runtime/workforce/\(employeeId)",
            headers: [:],
            body: nil
        ))
        return try decoder.decode(BusinessWorkforceSnapshot.self, from: data)
    }

    func submitAttendanceCorrection(_ intent: BusinessAttendanceCorrectionIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        try await command(path: "/business/runtime/workforce/attendance/corrections", payload: intent, identity: identity)
    }

    func decideAttendanceException(_ intent: BusinessAttendanceExceptionDecisionIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        try await command(path: "/business/runtime/workforce/attendance/exceptions/decisions", payload: intent, identity: identity)
    }

    func submitLeaveRequest(_ intent: BusinessLeaveRequestIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        try await command(path: "/business/runtime/workforce/leave/requests", payload: intent, identity: identity)
    }

    func decideLeaveRequest(_ intent: BusinessLeaveDecisionIntent, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        try await command(path: "/business/runtime/workforce/leave/requests/decisions", payload: intent, identity: identity)
    }

    func cancelLeaveRequest(id: String, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        try await command(path: "/business/runtime/workforce/leave/requests/\(id)/cancellations", payload: ["leaveRequestId": id], identity: identity)
    }

    private func command<Payload: Encodable>(path: String, payload: Payload, identity: BusinessWorkforceCommandIdentity) async throws -> BusinessWorkforceCommandOutcome {
        let data = try await transport(.init(
            method: "POST",
            path: path,
            headers: [
                "Idempotency-Key": identity.idempotencyKey,
                "X-Request-ID": identity.requestId,
                "If-Match": identity.expectedRevision,
            ],
            body: try encoder.encode(payload)
        ))
        return try decoder.decode(BusinessWorkforceCommandOutcome.self, from: data)
    }
}

extension BusinessWorkforceAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "workforce",
        requirement: .init(
            permission: "workforce.mutate", capability: "workforce", containsSensitiveFields: true
        ),
        supportsMutation: true
    )
}
