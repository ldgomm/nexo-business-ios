//
//  BusinessPayrollReviewAccessPolicy.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation

struct BusinessPayrollReviewAccessContext: Equatable {
    let activeCapabilities: Set<String>
    let allowedPermissions: Set<String>
    let employeeId: String?
}

enum BusinessPayrollReviewDestination: Equatable {
    case payrollRunReview
    case myPayslip
}

enum BusinessPayrollReviewAccessPolicy {
    static func canAccess(_ destination: BusinessPayrollReviewDestination, context: BusinessPayrollReviewAccessContext) -> Bool {
        guard hasPayrollCapability(context) else { return false }
        switch destination {
        case .payrollRunReview:
            return hasAnyPermission(
                ["payroll.review", "payroll.approve", "payroll.audit", "payroll.frozen_result.review", "payroll.review.read"],
                context: context
            )
        case .myPayslip:
            return context.employeeId != nil
                && hasAnyPermission(["payroll.payslip.read.self", "payroll.payslip.self_service"], context: context)
        }
    }

    static func permitsProfessionalCompletion(_ snapshot: BusinessPayrollReviewSnapshot) -> Bool {
        !snapshot.professionalReview.required || snapshot.professionalReview.completed
    }

    static func isClosed(_ snapshot: BusinessPayrollReviewSnapshot) -> Bool {
        snapshot.lifecycle == .posted || snapshot.lifecycle == .paid
    }

    static func canDownloadOwnPayslip(context: BusinessPayrollReviewAccessContext) -> Bool {
        canAccess(.myPayslip, context: context)
            && hasAnyPermission(["payroll.payslip.download.self"], context: context)
    }

    private static func hasPayrollCapability(_ context: BusinessPayrollReviewAccessContext) -> Bool {
        context.activeCapabilities.contains("payroll.sme_v1")
            || context.activeCapabilities.contains("payroll.frozen_results")
            || context.activeCapabilities.contains("business.payroll.review")
    }

    private static func hasAnyPermission(_ permissions: [String], context: BusinessPayrollReviewAccessContext) -> Bool {
        context.allowedPermissions.contains("*") || permissions.contains { context.allowedPermissions.contains($0) }
    }
}
