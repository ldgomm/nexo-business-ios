//
//  BusinessAccountingReviewAccessPolicy.swift
//  Nexo Business
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation

enum BusinessAccountingReviewPermission {
    static let configurationView = "finance.configuration.view"
    static let periodsView = "finance.periods.view"
    static let movementsView = "finance.movements.view"
    static let openItemsView = "finance.open_items.view"
    static let cashBankView = "finance.cash_bank.view"
    static let reconciliationView = "finance.reconciliation.view"
    static let reconciliationReview = "finance.reconciliation.review"
    static let evidenceView = "finance.evidence.view"
    static let unresolvedView = "finance.unresolved.view"
    static let reportsDashboardView = "reports.dashboard.view"
    static let cashSessionCurrentView = "cash.session.view_current"
    static let cashSessionHistoryView = "cash.session.view_history"

    static let surfaceReadPermissions: Set<String> = [
        configurationView,
        periodsView,
        movementsView,
        openItemsView,
        cashBankView,
        reconciliationView,
        evidenceView,
        unresolvedView,
        reportsDashboardView
    ]
}

struct BusinessAccountingReviewAccessPolicy: Equatable, Sendable {
    private let effectivePermissions: Set<String>

    init(effectivePermissions: Set<String>) {
        self.effectivePermissions = Set(
            effectivePermissions.compactMap { value in
                let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return normalized.isEmpty ? nil : normalized
            }
        )
    }

    var canViewSurface: Bool {
        isSuperuser || !effectivePermissions.isDisjoint(
            with: BusinessAccountingReviewPermission.surfaceReadPermissions
        )
    }

    var canViewCashAttribution: Bool {
        isSuperuser || (
            allows(BusinessAccountingReviewPermission.cashBankView) &&
            (
                allows(BusinessAccountingReviewPermission.cashSessionCurrentView) ||
                allows(BusinessAccountingReviewPermission.cashSessionHistoryView)
            )
        )
    }

    func canView(_ surface: BusinessAccountingReviewSurface) -> Bool {
        guard !isSuperuser else { return true }
        switch surface {
        case .dashboard:
            return allowsAny(
                BusinessAccountingReviewPermission.configurationView,
                BusinessAccountingReviewPermission.reportsDashboardView
            )
        case .suggestedEntries, .books:
            return allows(BusinessAccountingReviewPermission.movementsView)
        case .supportingLedgers:
            return allows(BusinessAccountingReviewPermission.openItemsView)
        case .reconciliations:
            return allows(BusinessAccountingReviewPermission.reconciliationView)
        case .closeChecklist:
            return allows(BusinessAccountingReviewPermission.periodsView)
        case .financialStatements:
            return allowsAny(
                BusinessAccountingReviewPermission.reportsDashboardView,
                BusinessAccountingReviewPermission.periodsView
            )
        case .evidence:
            return allows(BusinessAccountingReviewPermission.evidenceView)
        }
    }

    func allows(
        _ decision: BusinessAccountingReviewDecisionKind,
        capabilities: BusinessAccountingReviewCapabilities
    ) -> Bool {
        guard isSuperuser || allows(BusinessAccountingReviewPermission.reconciliationReview) else {
            return false
        }
        switch decision {
        case .requestEvidence:
            return capabilities.canRequestEvidence && (
                isSuperuser || allows(BusinessAccountingReviewPermission.evidenceView)
            )
        case .recommendApproval:
            return capabilities.canRecommendApproval
        case .reject:
            return capabilities.canReject
        }
    }

    private var isSuperuser: Bool {
        effectivePermissions.contains("*")
    }

    private func allows(_ permission: String) -> Bool {
        effectivePermissions.contains(permission)
    }

    private func allowsAny(_ permissions: String...) -> Bool {
        permissions.contains { permission in
            allows(permission)
        }
    }
}
