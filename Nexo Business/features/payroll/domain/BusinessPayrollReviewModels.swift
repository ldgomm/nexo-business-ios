//
//  BusinessPayrollReviewModels.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation

enum BusinessPayrollReviewLifecycle: Codable, Equatable {
    case draft
    case readyForReview
    case underReview
    case approved
    case posted
    case paid
    case unknown(String)

    init(serverValue: String) {
        switch serverValue {
        case "draft": self = .draft
        case "ready_for_review": self = .readyForReview
        case "under_review": self = .underReview
        case "approved": self = .approved
        case "posted": self = .posted
        case "paid": self = .paid
        default: self = .unknown(serverValue)
        }
    }

    init(from decoder: Decoder) throws { self.init(serverValue: try decoder.singleValueContainer().decode(String.self)) }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .draft: try container.encode("draft")
        case .readyForReview: try container.encode("ready_for_review")
        case .underReview: try container.encode("under_review")
        case .approved: try container.encode("approved")
        case .posted: try container.encode("posted")
        case .paid: try container.encode("paid")
        case .unknown(let value): try container.encode(value)
        }
    }
}

struct BusinessPayrollLineProjection: Codable, Equatable, Identifiable {
    let id: String
    let code: String
    let label: String
    let quantity: String?
    let rate: String?
    let amount: String
    let currencyCode: String
}

struct BusinessPayrollRulePackProvenance: Codable, Equatable, Identifiable {
    let id: String
    let countryCode: String
    let version: String
    let effectiveOn: String
    let professionalReviewStatus: String
    let checksum: String
}

struct BusinessPayslipDocumentMetadata: Codable, Equatable {
    let version: String
    let checksum: String
    let secureDeliveryState: String
    let expiresAt: String?
}

struct BusinessPayslipProjection: Codable, Equatable, Identifiable {
    let id: String
    let employeeId: String
    let payrollRunId: String
    let periodStartsOn: String
    let periodEndsOn: String
    let earnings: [BusinessPayrollLineProjection]
    let deductions: [BusinessPayrollLineProjection]
    let grossAmount: String
    let netAmount: String
    let currencyCode: String
    let lifecycle: BusinessPayrollReviewLifecycle
    let document: BusinessPayslipDocumentMetadata
    let revision: String
}

struct BusinessPayrollObligationProjection: Codable, Equatable, Identifiable {
    let id: String
    let authorityCode: String
    let amount: String
    let dueOn: String
    let currencyCode: String
    let status: String
    let paymentId: String?
    let cashSessionId: String?
    let payableAllocationId: String?
}

struct BusinessPayrollAccountingHandoffProjection: Codable, Equatable {
    let journalReference: String?
    let postedAt: String?
    let status: String
    let sourceFactReferences: [String]
    let costAllocationReferences: [String]
    let revision: String
}

struct BusinessPayrollProfessionalReviewGate: Codable, Equatable {
    let required: Bool
    let completed: Bool
    let reviewerReference: String?
    let evidenceReference: String?
}

struct BusinessPayrollReviewSnapshot: Codable, Equatable, Identifiable {
    var id: String { payrollRunId }
    let payrollRunId: String
    let periodStartsOn: String
    let periodEndsOn: String
    let lifecycle: BusinessPayrollReviewLifecycle
    let employeeCount: Int
    let grossAmount: String
    let deductionAmount: String
    let netAmount: String
    let employerCostAmount: String
    let currencyCode: String
    let rulePack: BusinessPayrollRulePackProvenance
    let payslips: [BusinessPayslipProjection]
    let obligations: [BusinessPayrollObligationProjection]
    let accountingHandoff: BusinessPayrollAccountingHandoffProjection?
    let professionalReview: BusinessPayrollProfessionalReviewGate
    let revision: String
}
