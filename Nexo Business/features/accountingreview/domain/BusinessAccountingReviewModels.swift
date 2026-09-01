//
//  BusinessAccountingReviewModels.swift
//  Nexo Business
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation

struct BusinessAccountingReviewScope: Codable, Equatable, Sendable {
    let organizationId: String
    let branchId: String?
    let activityId: String?
    let periodId: String?

    init(
        organizationId: String,
        branchId: String? = nil,
        activityId: String? = nil,
        periodId: String? = nil
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.activityId = activityId
        self.periodId = periodId
    }
}

struct BusinessAccountingResolvedScope: Codable, Equatable, Sendable {
    let organizationId: String
    let legalEntityId: String
    let ledgerId: String
    let branchId: String?
    let activityId: String?
    let periodId: String
    let periodLabel: String
}

struct BusinessAccountingPresentationContext: Codable, Equatable, Sendable {
    let localeIdentifier: String
    let functionalCurrencyCode: String
    let accountingFrameworkCode: String
    let accountingFrameworkLabel: String
    let fiscalYearLabel: String
    let timezoneIdentifier: String
}

struct BusinessAccountingReviewAmount: Codable, Equatable, Sendable {
    let exactValue: String
    let currencyCode: String
    let displayValue: String
}

enum BusinessAccountingProfessionalStatus: String, Codable, Equatable, Sendable {
    case reviewRequired = "REVIEW_REQUIRED"
    case blocked = "BLOCKED"
    case passed = "PASS"
}

struct BusinessAccountingProfessionalValidation: Codable, Equatable, Sendable {
    let status: BusinessAccountingProfessionalStatus
    let foundationCheckpointStatus: String
    let closeoutCheckpointStatus: String
    let reviewerFramework: String?
    let message: String
}

struct BusinessAccountingReviewCapabilities: Codable, Equatable, Sendable {
    let canViewEvidence: Bool
    let canViewCashAttribution: Bool
    let canRequestEvidence: Bool
    let canRecommendApproval: Bool
    let canReject: Bool

    init(
        canViewEvidence: Bool = false,
        canViewCashAttribution: Bool = false,
        canRequestEvidence: Bool = false,
        canRecommendApproval: Bool = false,
        canReject: Bool = false
    ) {
        self.canViewEvidence = canViewEvidence
        self.canViewCashAttribution = canViewCashAttribution
        self.canRequestEvidence = canRequestEvidence
        self.canRecommendApproval = canRecommendApproval
        self.canReject = canReject
    }
}

struct BusinessAccountingDashboard: Codable, Equatable, Sendable {
    let status: String
    let pendingSuggestedEntries: Int
    let supportingLedgerExceptions: Int
    let reconciliationExceptions: Int
    let closeBlockers: Int
    let financialStatementsReady: Int
    let financialStatementsRequired: Int
    let totalDebits: BusinessAccountingReviewAmount
    let totalCredits: BusinessAccountingReviewAmount
    let backendBalanceStatus: String
}

struct BusinessAccountingDrillDown: Codable, Equatable, Sendable {
    let sourceFactIds: [String]
    let journalEntryIds: [String]
    let evidenceIds: [String]
    let sourceDocumentReferences: [String]
    let immutableRevision: String
}

enum BusinessAccountingSuggestedEntryStatus: String, Codable, Equatable, Sendable {
    case reviewRequired = "REVIEW_REQUIRED"
    case evidenceRequested = "EVIDENCE_REQUESTED"
    case reviewed = "REVIEWED"
    case approved = "APPROVED"
    case authorised = "AUTHORISED"
    case rejected = "REJECTED"
    case executed = "EXECUTED"
}

struct BusinessAccountingSuggestedEntry: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let workItemId: String
    let expectedVersion: Int
    let businessDate: String
    let reference: String
    let description: String
    let status: BusinessAccountingSuggestedEntryStatus
    let totalDebit: BusinessAccountingReviewAmount
    let totalCredit: BusinessAccountingReviewAmount
    let openEvidenceRequests: Int
    let drillDown: BusinessAccountingDrillDown
}

struct BusinessAccountingDaybookRow: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let sequence: String
    let businessDate: String
    let description: String
    let debit: BusinessAccountingReviewAmount
    let credit: BusinessAccountingReviewAmount
    let status: String
    let drillDown: BusinessAccountingDrillDown
}

struct BusinessAccountingLedgerAccount: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let accountCode: String
    let accountName: String
    let openingBalance: BusinessAccountingReviewAmount
    let debitMovement: BusinessAccountingReviewAmount
    let creditMovement: BusinessAccountingReviewAmount
    let closingBalance: BusinessAccountingReviewAmount
    let lineCount: Int
}

struct BusinessAccountingTrialBalanceRow: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let accountCode: String
    let accountName: String
    let debitBalance: BusinessAccountingReviewAmount
    let creditBalance: BusinessAccountingReviewAmount
}

struct BusinessAccountingBooks: Codable, Equatable, Sendable {
    let daybookRows: [BusinessAccountingDaybookRow]
    let daybookTotalRows: Int
    let ledgerAccounts: [BusinessAccountingLedgerAccount]
    let ledgerTotalAccounts: Int
    let trialBalanceRows: [BusinessAccountingTrialBalanceRow]
    let trialBalanceTotalAccounts: Int
    let trialBalanceStatus: String
}

struct BusinessAccountingSupportingLedgerException: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let ledgerKind: String
    let title: String
    let explanation: String
    let severity: String
    let difference: BusinessAccountingReviewAmount
    let drillDown: BusinessAccountingDrillDown
}

struct BusinessAccountingCashAttribution: Codable, Equatable, Sendable {
    let registerId: String
    let registerLabel: String
    let sessionId: String
    let sessionStatus: String
    let businessDate: String
}

struct BusinessAccountingReconciliationItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let subjectKind: String
    let status: String
    let expectedAmount: BusinessAccountingReviewAmount
    let actualAmount: BusinessAccountingReviewAmount
    let difference: BusinessAccountingReviewAmount
    let cashAttribution: BusinessAccountingCashAttribution?
    let drillDown: BusinessAccountingDrillDown
}

struct BusinessAccountingCloseChecklistItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let status: String
    let blocking: Bool
    let explanation: String
    let evidenceIds: [String]
}

struct BusinessAccountingCloseChecklist: Codable, Equatable, Sendable {
    let status: String
    let completedItems: Int
    let requiredItems: Int
    let blockingItems: Int
    let items: [BusinessAccountingCloseChecklistItem]
}

enum BusinessAccountingFinancialStatementKind: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case performanceAndOCI = "PERFORMANCE_AND_OCI"
    case financialPosition = "FINANCIAL_POSITION"
    case cashFlows = "CASH_FLOWS"
    case changesInEquity = "CHANGES_IN_EQUITY"

    var displayTitle: String {
        switch self {
        case .performanceAndOCI:
            return "Resultados y ORI"
        case .financialPosition:
            return "Situación financiera"
        case .cashFlows:
            return "Flujo de efectivo"
        case .changesInEquity:
            return "Cambios en patrimonio"
        }
    }
}

struct BusinessAccountingFinancialStatementLine: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let code: String
    let label: String
    let currentAmount: BusinessAccountingReviewAmount
    let comparativeAmount: BusinessAccountingReviewAmount?
    let classification: String?
    let drillDown: BusinessAccountingDrillDown
}

struct BusinessAccountingFinancialStatement: Codable, Equatable, Identifiable, Sendable {
    var id: BusinessAccountingFinancialStatementKind { kind }

    let kind: BusinessAccountingFinancialStatementKind
    let status: String
    let equationStatus: String
    let method: String?
    let periodLabel: String
    let comparativePeriodLabel: String?
    let lines: [BusinessAccountingFinancialStatementLine]
    let backendTotalLines: Int
    let sourceRevision: String
}

struct BusinessAccountingReviewSnapshot: Codable, Equatable, Sendable {
    let scope: BusinessAccountingResolvedScope
    let presentation: BusinessAccountingPresentationContext
    let professionalValidation: BusinessAccountingProfessionalValidation
    let capabilities: BusinessAccountingReviewCapabilities
    let authoritativeTotals: Bool
    let sourceOfTruth: String
    let dashboard: BusinessAccountingDashboard
    let suggestedEntries: [BusinessAccountingSuggestedEntry]
    let books: BusinessAccountingBooks
    let supportingLedgerExceptions: [BusinessAccountingSupportingLedgerException]
    let reconciliations: [BusinessAccountingReconciliationItem]
    let closeChecklist: BusinessAccountingCloseChecklist
    let financialStatements: [BusinessAccountingFinancialStatement]
    let generatedAt: String
    let sourceRevision: String
}

enum BusinessAccountingReviewDecisionKind: String, Codable, Equatable, Sendable {
    case requestEvidence = "REQUEST_EVIDENCE"
    case recommendApproval = "RECOMMEND_APPROVAL"
    case reject = "REJECT"
}

struct BusinessAccountingReviewDecisionCommand: Codable, Equatable, Sendable {
    let workItemId: String
    let expectedVersion: Int
    let decision: BusinessAccountingReviewDecisionKind
    let reason: String
    let evidenceIds: [String]
}

struct BusinessAccountingReviewDecisionReceipt: Codable, Equatable, Sendable {
    let commandId: String
    let workItemId: String
    let version: Int
    let status: BusinessAccountingSuggestedEntryStatus
    let sourceRevision: String
}

enum BusinessAccountingReviewSurface: String, CaseIterable, Equatable, Sendable {
    case dashboard
    case suggestedEntries
    case books
    case supportingLedgers
    case reconciliations
    case closeChecklist
    case financialStatements
    case evidence
}
