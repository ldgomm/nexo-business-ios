//
//  PayrollReviewJourneyTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//
import XCTest
@testable import Nexo_Business

@MainActor
final class PayrollReviewJourneyTests: XCTestCase {
    func testPayrollReviewRequiresCapabilityAndExplicitPermission() {
        let allowed = BusinessPayrollReviewAccessContext(
            activeCapabilities: ["payroll.frozen_results"],
            allowedPermissions: ["payroll.frozen_result.review"], employeeId: "employee-1"
        )
        let denied = BusinessPayrollReviewAccessContext(
            activeCapabilities: ["business.payroll.review"],
            allowedPermissions: [], employeeId: "employee-1"
        )
        XCTAssertTrue(BusinessPayrollReviewAccessPolicy.canAccess(.payrollRunReview, context: allowed))
        XCTAssertFalse(BusinessPayrollReviewAccessPolicy.canAccess(.payrollRunReview, context: denied))
    }

    func testSelfPayslipRequiresEmployeeIdentity() {
        let context = BusinessPayrollReviewAccessContext(
            activeCapabilities: ["business.payroll.review"],
            allowedPermissions: ["payroll.payslip.read.self"], employeeId: nil
        )
        XCTAssertFalse(BusinessPayrollReviewAccessPolicy.canAccess(.myPayslip, context: context))
    }

    func testPayrollReviewPreservesFrozenBackendTotalsExactly() {
        let run = payrollRun(professionalRequired: false, professionalCompleted: false)
        XCTAssertEqual(run.grossAmount, "12000.00")
        XCTAssertEqual(run.deductionAmount, "2400.00")
        XCTAssertEqual(run.netAmount, "9600.00")
        XCTAssertEqual(run.employerCostAmount, "13800.00")
    }

    func testPayslipPreservesEarningsDeductionsAndNetAmountExactly() {
        let slip = payslip()
        XCTAssertEqual(slip.earnings.first?.amount, "1200.00")
        XCTAssertEqual(slip.deductions.first?.amount, "240.00")
        XCTAssertEqual(slip.netAmount, "960.00")
        XCTAssertEqual(slip.document.version, "4")
        XCTAssertEqual(slip.document.checksum, "payslip-checksum-4")
        XCTAssertEqual(slip.document.secureDeliveryState, "ready")
    }

    func testProfessionalReviewGateBlocksIncompleteRun() {
        XCTAssertFalse(BusinessPayrollReviewAccessPolicy.permitsProfessionalCompletion(
            payrollRun(professionalRequired: true, professionalCompleted: false)
        ))
    }

    func testProfessionalReviewGateAllowsRecordedCompletion() {
        XCTAssertTrue(BusinessPayrollReviewAccessPolicy.permitsProfessionalCompletion(
            payrollRun(professionalRequired: true, professionalCompleted: true)
        ))
    }

    func testCanonicalPayrollCapabilityAndReviewPermissionAreAccepted() {
        let context = BusinessPayrollReviewAccessContext(
            activeCapabilities: ["payroll.sme_v1"],
            allowedPermissions: ["payroll.review"],
            employeeId: "employee-1"
        )
        XCTAssertTrue(BusinessPayrollReviewAccessPolicy.canAccess(.payrollRunReview, context: context))
        XCTAssertFalse(BusinessPayrollReviewAccessPolicy.canDownloadOwnPayslip(context: context))
    }

    func testClosedPayrollPeriodsAreReadOnly() {
        var run = payrollRun(professionalRequired: false, professionalCompleted: true)
        XCTAssertFalse(BusinessPayrollReviewAccessPolicy.isClosed(run))
        run = .init(
            payrollRunId: run.payrollRunId, periodStartsOn: run.periodStartsOn, periodEndsOn: run.periodEndsOn,
            lifecycle: .posted, employeeCount: run.employeeCount, grossAmount: run.grossAmount,
            deductionAmount: run.deductionAmount, netAmount: run.netAmount,
            employerCostAmount: run.employerCostAmount, currencyCode: run.currencyCode,
            rulePack: run.rulePack, payslips: run.payslips, obligations: run.obligations,
            accountingHandoff: run.accountingHandoff, professionalReview: run.professionalReview,
            revision: run.revision
        )
        XCTAssertTrue(BusinessPayrollReviewAccessPolicy.isClosed(run))
    }

    func testPayslipDownloadRequiresSeparateFieldScopedPermission() {
        let readOnly = BusinessPayrollReviewAccessContext(
            activeCapabilities: ["payroll.frozen_results"],
            allowedPermissions: ["payroll.payslip.read.self"], employeeId: "employee-1"
        )
        let downloadable = BusinessPayrollReviewAccessContext(
            activeCapabilities: ["payroll.frozen_results"],
            allowedPermissions: ["payroll.payslip.read.self", "payroll.payslip.download.self"], employeeId: "employee-1"
        )
        XCTAssertFalse(BusinessPayrollReviewAccessPolicy.canDownloadOwnPayslip(context: readOnly))
        XCTAssertTrue(BusinessPayrollReviewAccessPolicy.canDownloadOwnPayslip(context: downloadable))
    }

    func testUnknownPayrollStateRemainsExplicit() {
        XCTAssertEqual(BusinessPayrollReviewLifecycle(serverValue: "future_payroll_state"), .unknown("future_payroll_state"))
    }

    func testPayrollRepositoryIsReadOnlyAndLoadsBackendSnapshot() async throws {
        let repository = PayrollReviewRepositorySpy(run: payrollRun(professionalRequired: false, professionalCompleted: false))
        let model = PayrollReviewViewModel(repository: repository)
        await model.load()
        if case .loaded(let runs) = model.state { XCTAssertEqual(runs.first?.revision, "payroll-r9") }
        else { XCTFail("Expected backend payroll snapshot") }
    }

    private func payrollRun(professionalRequired: Bool, professionalCompleted: Bool) -> BusinessPayrollReviewSnapshot {
        .init(
            payrollRunId: "payroll-1", periodStartsOn: "2026-08-01", periodEndsOn: "2026-08-31",
            lifecycle: .readyForReview, employeeCount: 10, grossAmount: "12000.00",
            deductionAmount: "2400.00", netAmount: "9600.00", employerCostAmount: "13800.00",
            currencyCode: "USD",
            rulePack: .init(id: "rules-us", countryCode: "US", version: "2026.08", effectiveOn: "2026-08-01", professionalReviewStatus: professionalCompleted ? "reviewed" : "pending", checksum: "rules-checksum-1"),
            payslips: [payslip()], obligations: [], accountingHandoff: nil,
            professionalReview: .init(required: professionalRequired, completed: professionalCompleted, reviewerReference: professionalCompleted ? "review-1" : nil, evidenceReference: professionalCompleted ? "evidence-1" : nil),
            revision: "payroll-r9"
        )
    }

    private func payslip() -> BusinessPayslipProjection {
        .init(
            id: "payslip-1", employeeId: "employee-1", payrollRunId: "payroll-1",
            periodStartsOn: "2026-08-01", periodEndsOn: "2026-08-31",
            earnings: [.init(id: "earning-1", code: "salary", label: "Salary", quantity: nil, rate: nil, amount: "1200.00", currencyCode: "USD")],
            deductions: [.init(id: "deduction-1", code: "tax", label: "Tax", quantity: nil, rate: nil, amount: "240.00", currencyCode: "USD")],
            grossAmount: "1200.00", netAmount: "960.00", currencyCode: "USD", lifecycle: .readyForReview,
            document: .init(version: "4", checksum: "payslip-checksum-4", secureDeliveryState: "ready", expiresAt: nil),
            revision: "payslip-r4"
        )
    }
}

private final class PayrollReviewRepositorySpy: BusinessPayrollReviewRepository {
    let run: BusinessPayrollReviewSnapshot
    init(run: BusinessPayrollReviewSnapshot) { self.run = run }
    func loadPayrollRuns() async throws -> [BusinessPayrollReviewSnapshot] { [run] }
    func loadPayrollRun(id: String) async throws -> BusinessPayrollReviewSnapshot { run }
    func loadPayslip(id: String) async throws -> BusinessPayslipProjection { run.payslips[0] }
}
