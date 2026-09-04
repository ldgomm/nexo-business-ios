//
//  BusinessRoleCapabilityNavigation.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation

enum BusinessWorkforceNavigationDestination: String, CaseIterable, Equatable {
    case employeeDirectory
    case myAttendance
    case attendanceExceptions
    case myLeave
    case leaveDecisions
    case payrollReview
    case myPayslip
}

enum BusinessWorkforceNavigationResolver {
    static func visibleDestinations(
        workforce: BusinessWorkforceAccessContext,
        payroll: BusinessPayrollReviewAccessContext
    ) -> [BusinessWorkforceNavigationDestination] {
        var destinations: [BusinessWorkforceNavigationDestination] = []
        if BusinessWorkforceAccessPolicy.canAccess(.employeeDirectory, context: workforce) { destinations.append(.employeeDirectory) }
        if BusinessWorkforceAccessPolicy.canAccess(.myAttendance, context: workforce) { destinations.append(.myAttendance) }
        if BusinessWorkforceAccessPolicy.canAccess(.attendanceExceptions, context: workforce) { destinations.append(.attendanceExceptions) }
        if BusinessWorkforceAccessPolicy.canAccess(.myLeave, context: workforce) { destinations.append(.myLeave) }
        if BusinessWorkforceAccessPolicy.canAccess(.leaveDecisions, context: workforce) { destinations.append(.leaveDecisions) }
        if BusinessPayrollReviewAccessPolicy.canAccess(.payrollRunReview, context: payroll) { destinations.append(.payrollReview) }
        if BusinessPayrollReviewAccessPolicy.canAccess(.myPayslip, context: payroll) { destinations.append(.myPayslip) }
        return destinations
    }
}
