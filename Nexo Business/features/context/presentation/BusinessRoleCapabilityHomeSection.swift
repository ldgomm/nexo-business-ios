
import Foundation
import SwiftUI

struct BusinessRoleCapabilityHomeModel: Equatable, Sendable {
    let destinations: [BusinessRoleCapabilityDestination]
    let verticalContributions: [BusinessRoleVerticalContribution]
    let pendingState: BusinessRoleCapabilityPendingState

    init(
        navigation: BusinessRoleCapabilityNavigation,
        pendingState: BusinessRoleCapabilityPendingState
    ) {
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
        case .idle:
            self.pendingState = .idle
        case .loading:
            self.pendingState = .loading
        }
    }
}

struct BusinessRoleCapabilityHomeSection: View {
    let model: BusinessRoleCapabilityHomeModel
    let onRetry: (() -> Void)?

    init(
        model: BusinessRoleCapabilityHomeModel,
        onRetry: (() -> Void)? = nil
    ) {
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
                        Text("business.role_home.pending.title")
                            .font(.headline)
                        ForEach(items, id: \.scope) { item in
                            HStack {
                                Text(LocalizedStringKey("business.role_home.pending.\(item.scope.rawValue)"))
                                Spacer()
                                Text(item.count, format: .number)
                                    .monospacedDigit()
                            }
                            .accessibilityIdentifier("business.role_home.pending.\(item.scope.rawValue)")
                        }
                    }
                }
            case .failed(let message):
                VStack(alignment: .leading, spacing: 8) {
                    Text("business.role_home.pending.failure")
                        .font(.headline)
                    Text(message)
                        .foregroundStyle(.secondary)
                    if let onRetry {
                        Button("business.role_home.pending.retry", action: onRetry)
                    }
                }
                .accessibilityIdentifier("business.role_home.pending.failure")
            }
        }
    }
}

enum BusinessCashHomeDestination: String, CaseIterable, Identifiable, Sendable {
    case personalCash
    case severalRegisters
    case centralCashier
    case pettyCash

    var id: String { rawValue }

    var label: String {
        switch self {
        case .personalCash: return "My cash"
        case .severalRegisters: return "Registers"
        case .centralCashier: return "Central cashier"
        case .pettyCash: return "Petty cash"
        }
    }
}

struct BusinessCashHomeOperationsModel: Equatable, Sendable {
    let destinations: [BusinessCashHomeDestination]

    init(navigation: BusinessCashNavigationProjection) {
        var result: [BusinessCashHomeDestination] = []
        if navigation.canAccessCash {
            result.append(contentsOf: [.personalCash, .severalRegisters])
        }
        if navigation.canOperateCentralCashier {
            result.append(.centralCashier)
        }
        if navigation.canAccessPettyCash {
            result.append(.pettyCash)
        }
        destinations = result
    }
}

struct BusinessCashHomeOperationsSection: View {
    let model: BusinessCashHomeOperationsModel

    var body: some View {
        if !model.destinations.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Cash operations")
                    .font(.headline)
                ForEach(model.destinations) { destination in
                    Label(destination.label, systemImage: "banknote")
                        .accessibilityIdentifier("business.home.cash.\(destination.rawValue)")
                }
            }
        }
    }
}

struct Business30RPGDHomeCard: Equatable, Identifiable, Sendable {
    var id: Business30RPGDDestination { destination }
    let destination: Business30RPGDDestination
    let pendingCount: Int
}

enum Business30RPGDHomeComposer {
    static func cards(
        context: Business30RPGDActorAccessContext,
        backendCounts: [Business30RPGDDestination: Int]
    ) -> [Business30RPGDHomeCard] {
        let visible = Set(Business30RPGDNavigationResolver.visibleDestinations(context: context))
        return Business30RPGDDestination.allCases.compactMap { destination in
            guard visible.contains(destination), let count = backendCounts[destination], count > 0 else { return nil }
            return Business30RPGDHomeCard(destination: destination, pendingCount: count)
        }
    }
}

struct Business30RPGEHomeCounts: Equatable {
    let attendanceExceptions: Int
    let leaveDecisions: Int
    let payrollRunsForReview: Int
}

struct Business30RPGEHomeCard: Equatable, Identifiable {
    let id: String
    let title: String
    let count: Int
}

enum Business30RPGEHomeComposer {
    static func cards(counts: Business30RPGEHomeCounts) -> [Business30RPGEHomeCard] {
        [
            .init(id: "attendance-exceptions", title: "Attendance exceptions", count: counts.attendanceExceptions),
            .init(id: "leave-decisions", title: "Leave decisions", count: counts.leaveDecisions),
            .init(id: "payroll-review", title: "Payroll review", count: counts.payrollRunsForReview),
        ].filter { $0.count > 0 }
    }
}

struct Business30RPGFHomeContribution: Equatable, Identifiable {
    let destination: Business30RPGFOperationalDestination
    let count: Int
    var id: String { destination.rawValue }
}

enum Business30RPGFHomeComposer {
    static func compose(_ context: Business30RPGFNavigationContext) -> [Business30RPGFHomeContribution] {
        Business30RPGFNavigationResolver.resolve(context).compactMap { destination in
            let count: Int
            switch destination {
            case .warehouse: count = context.warehouseWorkCount
            case .deliveries: count = context.deliveryWorkCount
            case .assignedTrips: count = context.assignedTripCount
            case .commercialImports: count = context.commercialImportCount
            case .landedCostReview: count = context.landedCostReviewCount
            case .productionOrders: count = context.productionOrderCount
            case .productionExecution: return nil
            }
            return count > 0 ? Business30RPGFHomeContribution(destination: destination, count: count) : nil
        }
    }
}

extension BusinessRoleCapabilityHomeSection {
    static func nexo30rpgFContributions(_ context: Business30RPGFNavigationContext) -> [Business30RPGFHomeContribution] {
        Business30RPGFHomeComposer.compose(context)
    }
}

struct Business30RPGGHomeContribution: Equatable, Identifiable {
    let destination: Business30RPGGOperationalDestination
    let count: Int
    var id: String { destination.rawValue }
}

struct Business30RPGGHomeState: Equatable {
    let contributions: [Business30RPGGHomeContribution]
    let explicitErrorCount: Int

    var hasExplicitErrors: Bool { explicitErrorCount > 0 }
}

enum Business30RPGGHomeComposer {
    static func compose(_ context: Business30RPGGNavigationContext) -> [Business30RPGGHomeContribution] {
        Business30RPGGNavigationResolver.resolve(context).compactMap { destination in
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
            return count > 0 ? Business30RPGGHomeContribution(destination: destination, count: count) : nil
        }
    }

    static func composeState(_ context: Business30RPGGNavigationContext, explicitErrorCount: Int) -> Business30RPGGHomeState {
        Business30RPGGHomeState(
            contributions: compose(context),
            explicitErrorCount: max(0, explicitErrorCount)
        )
    }
}

extension BusinessRoleCapabilityHomeSection {
    static func nexo30rpgGContributions(_ context: Business30RPGGNavigationContext) -> [Business30RPGGHomeContribution] {
        Business30RPGGHomeComposer.compose(context)
    }
}

struct Business30RPGHHomeContribution: Equatable, Identifiable {
    let code: String
    let title: String
    let count: Int
    var id: String { code }
}

enum Business30RPGHHomeComposer {
    static func compose(_ composition: BusinessRetailComposition) -> [Business30RPGHHomeContribution] {
        composition.verticalContributions.compactMap { contribution in
            let count = contribution.queueCount ?? contribution.metricCount ?? 0
            guard count > 0 else { return nil }
            return Business30RPGHHomeContribution(code: contribution.code, title: contribution.title, count: count)
        }
    }
}

extension BusinessRoleCapabilityHomeSection {
    static func nexo30rpgHContributions(_ composition: BusinessRetailComposition) -> [Business30RPGHHomeContribution] {
        Business30RPGHHomeComposer.compose(composition)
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
