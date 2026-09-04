//
//  BusinessWorkforceModels.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation

enum BusinessWorkforceLifecycle: Codable, Equatable {
    case scheduled
    case clockedIn
    case clockedOut
    case exceptionPending
    case approved
    case rejected
    case cancelled
    case unknown(String)

    init(serverValue: String) {
        switch serverValue {
        case "scheduled": self = .scheduled
        case "clocked_in": self = .clockedIn
        case "clocked_out": self = .clockedOut
        case "exception_pending": self = .exceptionPending
        case "approved": self = .approved
        case "rejected": self = .rejected
        case "cancelled": self = .cancelled
        default: self = .unknown(serverValue)
        }
    }

    init(from decoder: Decoder) throws {
        self.init(serverValue: try decoder.singleValueContainer().decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .scheduled: try container.encode("scheduled")
        case .clockedIn: try container.encode("clocked_in")
        case .clockedOut: try container.encode("clocked_out")
        case .exceptionPending: try container.encode("exception_pending")
        case .approved: try container.encode("approved")
        case .rejected: try container.encode("rejected")
        case .cancelled: try container.encode("cancelled")
        case .unknown(let value): try container.encode(value)
        }
    }
}

struct BusinessWorkforceIdentity: Codable, Equatable, Identifiable {
    let id: String
    let employeeId: String
    let employmentId: String
    let userId: String?
    let displayName: String
    let organisationId: String
    let revision: String
}

struct BusinessEmployeeDirectoryEntry: Codable, Equatable, Identifiable {
    let id: String
    let displayName: String
    let roleLabel: String
    let branchLabel: String?
    let isActive: Bool
    let revision: String
}

struct BusinessWorkScheduleProjection: Codable, Equatable, Identifiable {
    let id: String
    let employeeId: String
    let startsAt: String
    let endsAt: String
    let timeZoneIdentifier: String
    let localStartsOn: String?
    let localEndsOn: String?
    let locationId: String?
    let revision: String
}

struct BusinessAttendanceProjection: Codable, Equatable, Identifiable {
    let id: String
    let employeeId: String
    let scheduleId: String?
    let clockedInAt: String?
    let clockedOutAt: String?
    let workedDurationMinutes: String
    let sourceDurationMinutes: String?
    let effectiveDurationMinutes: String?
    let lifecycle: BusinessWorkforceLifecycle
    let revision: String
}

struct BusinessAttendanceExceptionProjection: Codable, Equatable, Identifiable {
    let id: String
    let attendanceId: String
    let kind: String
    let reason: String
    let evidenceReferences: [String]
    let lifecycle: BusinessWorkforceLifecycle
    let resolutionNote: String?
    let revision: String
}

struct BusinessLeaveBalanceProjection: Codable, Equatable, Identifiable {
    var id: String { leaveTypeId }
    let leaveTypeId: String
    let entitledDurationHours: String
    let usedDurationHours: String
    let committedDurationHours: String
    let availableDurationHours: String
    let revision: String
}

struct BusinessLeaveRequestProjection: Codable, Equatable, Identifiable {
    let id: String
    let employeeId: String
    let leaveTypeId: String
    let startsOn: String
    let endsOn: String
    let requestedDurationHours: String
    let lifecycle: BusinessWorkforceLifecycle
    let revision: String
}

struct BusinessTimesheetProjection: Codable, Equatable, Identifiable {
    let id: String
    let employeeId: String
    let periodStartsOn: String
    let periodEndsOn: String
    let regularDurationHours: String
    let overtimeDurationHours: String
    let lifecycle: BusinessWorkforceLifecycle
    let revision: String
}

struct BusinessLeavePolicyProjection: Codable, Equatable, Identifiable {
    let id: String
    let code: String
    let label: String
    let unit: String
    let requiresApproval: Bool
    let revision: String
}

struct BusinessAttendanceCorrectionProjection: Codable, Equatable, Identifiable {
    let id: String
    let attendanceId: String
    let sourceAttendanceRevision: String
    let requestedClockedInAt: String?
    let requestedClockedOutAt: String?
    let effectiveDurationMinutes: String
    let lifecycle: BusinessWorkforceLifecycle
    let revision: String
}

struct BusinessWorkforceSnapshot: Codable, Equatable {
    let identity: BusinessWorkforceIdentity
    let schedules: [BusinessWorkScheduleProjection]
    let attendance: [BusinessAttendanceProjection]
    let exceptions: [BusinessAttendanceExceptionProjection]
    let leaveBalances: [BusinessLeaveBalanceProjection]
    let leaveRequests: [BusinessLeaveRequestProjection]
    let pendingDecisionCount: Int
    let revision: String
}

struct BusinessWorkforceCommandIdentity: Codable, Equatable {
    let requestId: String
    let idempotencyKey: String
    let expectedRevision: String
}

struct BusinessAttendanceCorrectionIntent: Codable, Equatable {
    let attendanceId: String
    let requestedClockedInAt: String?
    let requestedClockedOutAt: String?
    let reason: String
}

struct BusinessAttendanceExceptionDecisionIntent: Codable, Equatable {
    let exceptionId: String
    let decision: String
    let note: String?
}

struct BusinessLeaveRequestIntent: Codable, Equatable {
    let leaveTypeId: String
    let startsOn: String
    let endsOn: String
    let requestedDurationHours: String
    let reason: String?
}

struct BusinessLeaveDecisionIntent: Codable, Equatable {
    let leaveRequestId: String
    let decision: String
    let note: String?
}

struct BusinessWorkforceCommandOutcome: Codable, Equatable {
    let snapshot: BusinessWorkforceSnapshot
    let commandId: String
    let replayed: Bool
    let revision: String
}
