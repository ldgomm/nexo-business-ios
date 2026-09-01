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
        guard context.activeCapabilities.contains("payroll.frozen_results")
                || context.activeCapabilities.contains("business.payroll.review") else { return false }
        switch destination {
        case .payrollRunReview:
            return context.allowedPermissions.contains("payroll.frozen_result.review")
                || context.allowedPermissions.contains("payroll.review.read")
        case .myPayslip:
            return context.employeeId != nil
                && (context.allowedPermissions.contains("payroll.payslip.read.self")
                    || context.allowedPermissions.contains("payroll.payslip.self_service"))
        }
    }

    static func permitsProfessionalCompletion(_ snapshot: BusinessPayrollReviewSnapshot) -> Bool {
        !snapshot.professionalReview.required || snapshot.professionalReview.completed
    }
}
