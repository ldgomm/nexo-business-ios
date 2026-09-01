import Foundation

struct BusinessWorkforceAccessContext: Equatable {
    let activeCapabilities: Set<String>
    let allowedPermissions: Set<String>
}

enum BusinessWorkforceDestination: String, CaseIterable, Equatable {
    case myAttendance
    case attendanceExceptions
    case myLeave
    case leaveDecisions
}

enum BusinessWorkforceAccessPolicy {
    static func canAccess(_ destination: BusinessWorkforceDestination, context: BusinessWorkforceAccessContext) -> Bool {
        switch destination {
        case .myAttendance:
            return hasAttendanceCapability(context)
                && hasPermission("workforce.attendance.read.self", canonical: "workforce.self_service", context: context)
        case .attendanceExceptions:
            return hasAttendanceCapability(context)
                && hasPermission("workforce.attendance.exception.review", canonical: "workforce.attendance.review", context: context)
        case .myLeave:
            return hasLeaveCapability(context)
                && hasPermission("workforce.leave.read.self", canonical: "workforce.self_service", context: context)
        case .leaveDecisions:
            return hasLeaveCapability(context) && context.allowedPermissions.contains("workforce.leave.review")
        }
    }

    static func visibleDestinations(context: BusinessWorkforceAccessContext) -> [BusinessWorkforceDestination] {
        BusinessWorkforceDestination.allCases.filter { canAccess($0, context: context) }
    }

    private static func hasAttendanceCapability(_ context: BusinessWorkforceAccessContext) -> Bool {
        context.activeCapabilities.contains("workforce.attendance_leave")
            || context.activeCapabilities.contains("business.workforce.attendance")
    }

    private static func hasLeaveCapability(_ context: BusinessWorkforceAccessContext) -> Bool {
        context.activeCapabilities.contains("workforce.attendance_leave")
            || context.activeCapabilities.contains("business.workforce.leave")
    }

    private static func hasPermission(_ permission: String, canonical: String, context: BusinessWorkforceAccessContext) -> Bool {
        context.allowedPermissions.contains(permission) || context.allowedPermissions.contains(canonical)
    }
}
