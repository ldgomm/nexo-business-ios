//
//  BusinessRoleCapabilityHomeSection.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation
import SwiftUI

struct BusinessWorkforceHomeCounts: Equatable {
    let attendanceExceptions: Int
    let leaveDecisions: Int
    let payrollRunsForReview: Int
}

struct BusinessWorkforceHomeCard: Equatable, Identifiable {
    let id: String
    let title: String
    let count: Int
}

enum BusinessWorkforceHomeComposer {
    static func cards(counts: BusinessWorkforceHomeCounts) -> [BusinessWorkforceHomeCard] {
        [
            .init(id: "attendance-exceptions", title: "Excepciones de asistencia", count: counts.attendanceExceptions),
            .init(id: "leave-decisions", title: "Decisiones de permisos", count: counts.leaveDecisions),
            .init(id: "payroll-review", title: "Revisión de nómina", count: counts.payrollRunsForReview),
        ].filter { $0.count > 0 }
    }
}

struct BusinessRoleCapabilityHomeModel: Equatable, Sendable {
    let destinations: [BusinessRoleCapabilityDestination]
    let verticalContributions: [BusinessRoleVerticalContribution]
    let pendingState: BusinessRoleCapabilityPendingState

    init(navigation: BusinessRoleCapabilityNavigation, pendingState: BusinessRoleCapabilityPendingState) {
        destinations = navigation.orderedDestinations
        verticalContributions = navigation.verticalContributions
        switch pendingState {
        case .loaded(let items):
            self.pendingState = .loaded(
                items
                    .filter { navigation.authorisedPendingScopes.contains($0.scope) && $0.count > 0 }
                    .sorted { $0.scope.sortOrder < $1.scope.sortOrder }
            )
        case .failed(let message):
            let normalised = message.trimmingCharacters(in: .whitespacesAndNewlines)
            self.pendingState = .failed(normalised.isEmpty ? "Pending work is temporarily unavailable." : normalised)
        case .idle: self.pendingState = .idle
        case .loading: self.pendingState = .loading
        }
    }
}

struct BusinessRoleCapabilityHomeSection: View {
    let model: BusinessRoleCapabilityHomeModel
    let onRetry: (() -> Void)?

    init(model: BusinessRoleCapabilityHomeModel, onRetry: (() -> Void)? = nil) {
        self.model = model
        self.onRetry = onRetry
    }

    var body: some View {
        Group {
            switch model.pendingState {
            case .idle:
                EmptyView()
            case .loading:
                HStack(spacing: 10) {
                    ProgressView()
                    Text("business.role_home.pending.loading")
                }
                .accessibilityIdentifier("business.role_home.pending.loading")
            case .loaded(let items):
                if items.isEmpty {
                    EmptyView()
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("business.role_home.pending.title").font(.headline)
                        ForEach(items, id: \.scope) { item in
                            HStack {
                                Text(LocalizedStringKey("business.role_home.pending.\(item.scope.rawValue)"))
                                Spacer()
                                Text(item.count, format: .number).monospacedDigit()
                            }
                            .accessibilityIdentifier("business.role_home.pending.\(item.scope.rawValue)")
                        }
                    }
                }
            case .failed(let message):
                VStack(alignment: .leading, spacing: 8) {
                    Text("business.role_home.pending.failure").font(.headline)
                    Text(message).foregroundStyle(.secondary)
                    if let onRetry { Button("business.role_home.pending.retry", action: onRetry) }
                }
                .accessibilityIdentifier("business.role_home.pending.failure")
            }
        }
    }
}

struct FoundationOperationsHomeContribution: Equatable, Identifiable {
    let destination: FoundationOperationsDestination
    let count: Int
    var id: String { destination.rawValue }
}

struct FoundationOperationsHomeState: Equatable {
    let contributions: [FoundationOperationsHomeContribution]
    let explicitErrorCount: Int
    var hasExplicitErrors: Bool { explicitErrorCount > 0 }
}

enum FoundationOperationsHomeComposer {
    static func compose(_ context: FoundationOperationsNavigationContext) -> [FoundationOperationsHomeContribution] {
        FoundationOperationsNavigationResolver.resolve(context).compactMap { destination in
            let count: Int
            switch destination {
            case .approvals: count = context.approvalCount
            case .reservations: count = context.reservationCount
            case .jobs: count = context.jobCount
            case .events: count = context.eventCount
            case .reconciliation: count = context.reconciliationCount
            case .evidenceFields: count = context.evidenceFieldCount
            case .retention: count = context.retentionCount
            }
            return count > 0 ? FoundationOperationsHomeContribution(destination: destination, count: count) : nil
        }
    }

    static func composeState(_ context: FoundationOperationsNavigationContext, explicitErrorCount: Int) -> FoundationOperationsHomeState {
        FoundationOperationsHomeState(contributions: compose(context), explicitErrorCount: max(0, explicitErrorCount))
    }
}

extension BusinessRoleCapabilityHomeSection {
    static func foundationOperationsContributions(_ context: FoundationOperationsNavigationContext) -> [FoundationOperationsHomeContribution] {
        FoundationOperationsHomeComposer.compose(context)
    }
}

struct BusinessRetailHomeComposition: Equatable, Sendable {
    let sharedCapabilityCodes: [String]
    let verticalMenuEntries: [String]
    let verticalRoutes: [String]
    let verticalQueueScopes: [String]
    let verticalKPIRefs: [String]
    let verticalBadgeRefs: [String]
    let verticalPlaceholderRefs: [String]
}

enum BusinessRetailHomeComposer {
    static func compose(_ resolution: BusinessCapabilityCompositionResolution) -> BusinessRetailHomeComposition {
        guard resolution.isUsable else {
            return BusinessRetailHomeComposition(
                sharedCapabilityCodes: [], verticalMenuEntries: [], verticalRoutes: [],
                verticalQueueScopes: [], verticalKPIRefs: [], verticalBadgeRefs: [], verticalPlaceholderRefs: []
            )
        }
        let contributions = resolution.activeVerticalContributions
        return BusinessRetailHomeComposition(
            sharedCapabilityCodes: resolution.activeCapabilityCodes.sorted(),
            verticalMenuEntries: unique(contributions.flatMap(\.menuEntries)),
            verticalRoutes: unique(contributions.flatMap(\.routes)),
            verticalQueueScopes: unique(contributions.flatMap(\.queueScopes)),
            verticalKPIRefs: unique(contributions.flatMap(\.kpiRefs)),
            verticalBadgeRefs: unique(contributions.flatMap(\.badgeRefs)),
            verticalPlaceholderRefs: unique(contributions.flatMap(\.placeholderRefs))
        )
    }

    private static func unique(_ values: [String]) -> [String] {
        Array(Set(values)).sorted()
    }
}

struct BusinessReportsHomeEntryDescriptor: Equatable, Sendable {
    let identifier = "business.reports"
    let title = "Reports"
    let systemImage = "chart.bar.doc.horizontal"

    func isVisible(context: BusinessReportSecurityContext) -> Bool {
        BusinessReportsNavigationContract().isAvailable(context: context)
    }
}
