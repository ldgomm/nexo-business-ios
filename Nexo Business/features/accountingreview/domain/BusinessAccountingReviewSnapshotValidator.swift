//
//  BusinessAccountingReviewSnapshotValidator.swift
//  Nexo Business
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation

struct BusinessAccountingReviewSnapshotValidator: Sendable {
    enum ValidationError: Error, Equatable, Sendable {
        case scopeMismatch
        case nonAuthoritativeSource
        case invalidPresentation
        case invalidAmount
        case invalidStatements
        case unauthorisedCashAttribution
        case invalidTraceability
    }

    func validate(
        _ snapshot: BusinessAccountingReviewSnapshot,
        requestedScope: BusinessAccountingReviewScope,
        accessPolicy: BusinessAccountingReviewAccessPolicy
    ) throws {
        guard snapshot.scope.organizationId == requestedScope.organizationId,
              requestedScope.branchId == nil || snapshot.scope.branchId == requestedScope.branchId,
              requestedScope.activityId == nil || snapshot.scope.activityId == requestedScope.activityId,
              requestedScope.periodId == nil || snapshot.scope.periodId == requestedScope.periodId else {
            throw ValidationError.scopeMismatch
        }

        guard snapshot.authoritativeTotals,
              snapshot.sourceOfTruth == "POSTED_JOURNAL" else {
            throw ValidationError.nonAuthoritativeSource
        }

        let presentation = snapshot.presentation
        guard !presentation.localeIdentifier.isEmpty,
              !presentation.functionalCurrencyCode.isEmpty,
              !presentation.accountingFrameworkCode.isEmpty,
              !presentation.accountingFrameworkLabel.isEmpty,
              !presentation.timezoneIdentifier.isEmpty else {
            throw ValidationError.invalidPresentation
        }

        let amounts = allAmounts(in: snapshot)
        guard amounts.allSatisfy({ amount in
            amount.currencyCode == presentation.functionalCurrencyCode &&
            Decimal(string: amount.exactValue, locale: Locale(identifier: "en_US_POSIX")) != nil &&
            !amount.displayValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else {
            throw ValidationError.invalidAmount
        }

        let statementKinds = snapshot.financialStatements.map(\.kind)
        guard Set(statementKinds) == Set(BusinessAccountingFinancialStatementKind.allCases),
              statementKinds.count == BusinessAccountingFinancialStatementKind.allCases.count,
              snapshot.financialStatements.allSatisfy({ !$0.sourceRevision.isEmpty }) else {
            throw ValidationError.invalidStatements
        }

        let containsCashAttribution = snapshot.reconciliations.contains {
            $0.cashAttribution != nil
        }
        guard !containsCashAttribution || (
            snapshot.capabilities.canViewCashAttribution && accessPolicy.canViewCashAttribution
        ) else {
            throw ValidationError.unauthorisedCashAttribution
        }

        let drillDowns = allDrillDowns(in: snapshot)
        guard !snapshot.generatedAt.isEmpty,
              !snapshot.sourceRevision.isEmpty,
              drillDowns.allSatisfy({ drillDown in
                  !drillDown.immutableRevision.isEmpty &&
                  !drillDown.sourceFactIds.isEmpty &&
                  (!drillDown.evidenceIds.isEmpty || !drillDown.sourceDocumentReferences.isEmpty)
              }) else {
            throw ValidationError.invalidTraceability
        }
    }

    private func allAmounts(
        in snapshot: BusinessAccountingReviewSnapshot
    ) -> [BusinessAccountingReviewAmount] {
        var values = [
            snapshot.dashboard.totalDebits,
            snapshot.dashboard.totalCredits
        ]
        snapshot.suggestedEntries.forEach {
            values.append(contentsOf: [$0.totalDebit, $0.totalCredit])
        }
        snapshot.books.daybookRows.forEach {
            values.append(contentsOf: [$0.debit, $0.credit])
        }
        snapshot.books.ledgerAccounts.forEach {
            values.append(contentsOf: [
                $0.openingBalance,
                $0.debitMovement,
                $0.creditMovement,
                $0.closingBalance
            ])
        }
        snapshot.books.trialBalanceRows.forEach {
            values.append(contentsOf: [$0.debitBalance, $0.creditBalance])
        }
        snapshot.supportingLedgerExceptions.forEach {
            values.append($0.difference)
        }
        snapshot.reconciliations.forEach {
            values.append(contentsOf: [$0.expectedAmount, $0.actualAmount, $0.difference])
        }
        snapshot.financialStatements.forEach { statement in
            statement.lines.forEach { line in
                values.append(line.currentAmount)
                if let comparativeAmount = line.comparativeAmount {
                    values.append(comparativeAmount)
                }
            }
        }
        return values
    }

    private func allDrillDowns(
        in snapshot: BusinessAccountingReviewSnapshot
    ) -> [BusinessAccountingDrillDown] {
        var values = snapshot.suggestedEntries.map(\.drillDown)
        values.append(contentsOf: snapshot.books.daybookRows.map(\.drillDown))
        values.append(contentsOf: snapshot.supportingLedgerExceptions.map(\.drillDown))
        values.append(contentsOf: snapshot.reconciliations.map(\.drillDown))
        snapshot.financialStatements.forEach { statement in
            values.append(contentsOf: statement.lines.map(\.drillDown))
        }
        return values
    }
}
