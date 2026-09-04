//
//  BusinessWorkforceAccessPolicy.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation

struct BusinessWorkforceAccessContext: Equatable {
    let activeCapabilities: Set<String>
    let allowedPermissions: Set<String>
}

enum BusinessWorkforceDestination: String, CaseIterable, Equatable {
    case employeeDirectory
    case myAttendance
    case attendanceExceptions
    case myLeave
    case leaveDecisions
}

enum BusinessWorkforceAccessPolicy {
    static func canAccess(_ destination: BusinessWorkforceDestination, context: BusinessWorkforceAccessContext) -> Bool {
        switch destination {
        case .employeeDirectory:
            return hasCapability("platform.parties", context: context)
                && hasAnyPermission(["workforce.employee.read", "workforce.directory.read", "platform.parties.read"], context: context)
        case .myAttendance:
            return hasAttendanceCapability(context)
                && hasAnyPermission(["attendance.capture", "workforce.attendance.read.self", "workforce.self_service"], context: context)
        case .attendanceExceptions:
            return hasAttendanceCapability(context)
                && hasAnyPermission(["attendance.approve", "attendance.correct", "workforce.attendance.exception.review", "workforce.attendance.review"], context: context)
        case .myLeave:
            return hasLeaveCapability(context)
                && hasAnyPermission(["leave.request", "workforce.leave.read.self", "workforce.self_service"], context: context)
        case .leaveDecisions:
            return hasLeaveCapability(context)
                && hasAnyPermission(["leave.approve", "leave.manage", "workforce.leave.review"], context: context)
        }
    }

    static func visibleDestinations(context: BusinessWorkforceAccessContext) -> [BusinessWorkforceDestination] {
        BusinessWorkforceDestination.allCases.filter { canAccess($0, context: context) }
    }

    private static func hasAttendanceCapability(_ context: BusinessWorkforceAccessContext) -> Bool {
        hasCapability("hr.attendance", context: context)
            || hasCapability("workforce.attendance_leave", context: context)
            || hasCapability("business.workforce.attendance", context: context)
    }

    private static func hasLeaveCapability(_ context: BusinessWorkforceAccessContext) -> Bool {
        hasCapability("hr.leave", context: context)
            || hasCapability("workforce.attendance_leave", context: context)
            || hasCapability("business.workforce.leave", context: context)
    }

    private static func hasCapability(_ capability: String, context: BusinessWorkforceAccessContext) -> Bool {
        context.activeCapabilities.contains(capability)
    }

    private static func hasAnyPermission(_ permissions: [String], context: BusinessWorkforceAccessContext) -> Bool {
        context.allowedPermissions.contains("*") || permissions.contains { context.allowedPermissions.contains($0) }
    }
}
