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
import Foundation

enum BusinessRoleCapabilityDestination: String, CaseIterable, Hashable, Sendable {
    case sales
    case today
    case cash
    case history
    case customers
    case receivables
    case inventory
    case documents
    case approvals

    fileprivate var permissionPrefixes: [String] {
        switch self {
        case .sales: return ["sales.", "business.sales.", "pos.", "orders."]
        case .today: return ["reports.", "sales.", "business.sales.", "cash.", "documents."]
        case .cash: return ["cash.", "business.cash.", "cashier."]
        case .history: return ["sales.", "business.sales.", "reports.sales.", "history."]
        case .customers: return ["customers.", "business.customers."]
        case .receivables: return ["receivables.", "business.receivables.", "accounts_receivable.", "ar."]
        case .inventory: return ["inventory.", "business.inventory.", "stock.", "warehouse."]
        case .documents: return ["documents.", "business.documents.", "electronic_documents."]
        case .approvals: return ["workflow.", "approvals.", "business.approvals."]
        }
    }
}

enum BusinessRolePendingScope: String, CaseIterable, Hashable, Sendable {
    case sales
    case receivables
    case documents
    case approvals

    var sortOrder: Int {
        switch self {
        case .sales: return 0
        case .receivables: return 1
        case .documents: return 2
        case .approvals: return 3
        }
    }
}

struct BusinessRolePendingItem: Equatable, Hashable, Sendable {
    let scope: BusinessRolePendingScope
    let count: Int

    init(scope: BusinessRolePendingScope, count: Int) {
        self.scope = scope
        self.count = max(0, count)
    }
}

enum BusinessRoleCapabilityPendingState: Equatable, Sendable {
    case idle
    case loading
    case loaded([BusinessRolePendingItem])
    case failed(String)
}

struct BusinessRoleVerticalContribution: Equatable, Hashable, Sendable {
    let code: String
    let requiredCapability: String
    let requiredPermission: String

    init(code: String, requiredCapability: String, requiredPermission: String) {
        self.code = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.requiredCapability = requiredCapability.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.requiredPermission = requiredPermission.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

struct BusinessRoleCapabilityNavigation: Equatable, Sendable {
    static let approvalCapabilityCodes: Set<String> = [
        "workflow.approvals", "workflow.approval", "workflow.pending_decisions", "approvals.pending"
    ]

    let orderedDestinations: [BusinessRoleCapabilityDestination]
    let verticalContributions: [BusinessRoleVerticalContribution]
    let authorisedPendingScopes: Set<BusinessRolePendingScope>

    init(
        availableDestinations: Set<BusinessRoleCapabilityDestination>,
        effectivePermissions: Set<String>,
        activeCapabilityCodes: Set<String> = [],
        activeVerticalContributions: [BusinessRoleVerticalContribution] = [],
        verifiedInventoryRead: Bool = false,
        verifiedSalesRead: Bool = false,
        verifiedCashRead: Bool = false,
        verifiedReceivablesRead: Bool = false
    ) {
        let permissions = Self.normalised(effectivePermissions)
        let capabilityCodes = Self.normalised(activeCapabilityCodes)
        orderedDestinations = BusinessRoleCapabilityDestination.allCases.filter { destination in
            guard availableDestinations.contains(destination) else { return false }
            if destination == .approvals, Self.approvalCapabilityCodes.isDisjoint(with: capabilityCodes) { return false }
            if destination == .inventory && verifiedInventoryRead { return true }
            if destination == .history && verifiedSalesRead { return true }
            if destination == .cash && verifiedCashRead { return true }
            if destination == .receivables && verifiedReceivablesRead { return true }
            return Self.isAuthorised(destination, permissions: permissions)
        }
        verticalContributions = activeVerticalContributions
            .filter { contribution in
                guard !contribution.code.isEmpty,
                      !contribution.requiredCapability.isEmpty,
                      !contribution.requiredPermission.isEmpty,
                      capabilityCodes.contains(contribution.requiredCapability) else { return false }
                return permissions.contains("*") || permissions.contains(contribution.requiredPermission)
            }
            .reduce(into: [String: BusinessRoleVerticalContribution]()) { result, contribution in
                result[contribution.code] = contribution
            }
            .values
            .sorted { $0.code < $1.code }
        var scopes = Set<BusinessRolePendingScope>()
        if orderedDestinations.contains(.sales) || (orderedDestinations.contains(.history) && Self.isAuthorised(.history, permissions: permissions)) { scopes.insert(.sales) }
        if orderedDestinations.contains(.receivables) && Self.isAuthorised(.receivables, permissions: permissions) { scopes.insert(.receivables) }
        if orderedDestinations.contains(.documents) { scopes.insert(.documents) }
        if orderedDestinations.contains(.approvals) { scopes.insert(.approvals) }
        authorisedPendingScopes = scopes
    }

    init(capabilities: BusinessCapabilities, effectivePermissions: Set<String>, verticalContext: BusinessVerticalContext) {
        let gate = BusinessCapabilityGate(capabilities: capabilities)
        var available = Set<BusinessRoleCapabilityDestination>()
        if gate.canAccessSales { available.insert(.sales) }
        if gate.canAccessToday { available.insert(.today) }
        if gate.canAccessCash { available.insert(.cash) }
        if gate.canAccessHistory { available.insert(.history) }
        if gate.canAccessCustomers { available.insert(.customers) }
        if gate.canAccessReceivables { available.insert(.receivables) }
        if gate.canAccessInventory { available.insert(.inventory) }
        if gate.canAccessDocuments { available.insert(.documents) }
        let capabilityCodes = Set(
            verticalContext.capabilities.map { $0.lowercased() } +
            verticalContext.activeVerticals.flatMap { $0.capabilities.map { $0.lowercased() } }
        )
        if !Self.approvalCapabilityCodes.isDisjoint(with: capabilityCodes) { available.insert(.approvals) }
        let verticals = verticalContext.activeVerticals.compactMap { vertical -> BusinessRoleVerticalContribution? in
            guard vertical.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "active",
                  let capability = vertical.capabilities
                    .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
                    .first(where: { !$0.isEmpty }) else { return nil }
            let code = vertical.code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !code.isEmpty else { return nil }
            return BusinessRoleVerticalContribution(code: code, requiredCapability: capability, requiredPermission: "vertical.\(code).view")
        }
        self.init(
            availableDestinations: available,
            effectivePermissions: effectivePermissions,
            activeCapabilityCodes: capabilityCodes,
            activeVerticalContributions: verticals
        )
    }

    func allows(_ destination: BusinessRoleCapabilityDestination) -> Bool {
        orderedDestinations.contains(destination)
    }

    private static func normalised(_ values: Set<String>) -> Set<String> {
        Set(values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
    }

    private static func isAuthorised(_ destination: BusinessRoleCapabilityDestination, permissions: Set<String>) -> Bool {
        guard !permissions.isEmpty else { return false }
        if permissions.contains("*") { return true }
        return permissions.contains { permission in
            destination.permissionPrefixes.contains { prefix in
                permission == String(prefix.dropLast()) || permission.hasPrefix(prefix)
            }
        }
    }
}

enum FoundationOperationsDestination: String, CaseIterable, Equatable {
    case approvals
    case reservations
    case jobs
    case events
    case reconciliation
    case evidenceFields
    case retention
}

struct FoundationOperationsNavigationContext: Equatable {
    let tenantId: String
    let branchId: String
    let actorId: String
    let activeCapabilities: Set<String>
    let permissions: Set<String>
    let knownState: Bool
    let approvalCount: Int
    let reservationCount: Int
    let jobCount: Int
    let eventCount: Int
    let reconciliationCount: Int
    let evidenceFieldCount: Int
    let retentionCount: Int
}

enum FoundationOperationsNavigationResolver {
    static func resolve(_ context: FoundationOperationsNavigationContext) -> [FoundationOperationsDestination] {
        guard context.knownState, !context.tenantId.isEmpty, !context.branchId.isEmpty, !context.actorId.isEmpty else { return [] }
        let candidates: [(FoundationOperationsDestination, String, String, String, Int)] = [
            (.approvals, "business.foundation.approvals", "f01.workflow", "foundation.approvals.read", context.approvalCount),
            (.reservations, "business.foundation.reservations", "f03.reservations", "foundation.reservations.read", context.reservationCount),
            (.jobs, "business.foundation.jobs", "f04.jobs", "foundation.jobs.read", context.jobCount),
            (.events, "business.foundation.events", "f05.events", "foundation.events.read", context.eventCount),
            (.reconciliation, "business.foundation.reconciliation", "f06.reconciliation", "foundation.reconciliation.read", context.reconciliationCount),
            (.evidenceFields, "business.foundation.evidence-fields", "f08.evidence", "foundation.evidence_fields.read", context.evidenceFieldCount),
            (.retention, "business.foundation.retention", "f11.retention", "foundation.retention.read", context.retentionCount),
        ]
        let canonical = BusinessRoleCapabilityNavigation(
            availableDestinations: [],
            effectivePermissions: context.permissions,
            activeCapabilityCodes: context.activeCapabilities,
            activeVerticalContributions: candidates.map {
                BusinessRoleVerticalContribution(code: $0.1, requiredCapability: $0.2, requiredPermission: $0.3)
            }
        )
        let authorisedCodes = Set(canonical.verticalContributions.map(\.code))
        return candidates.compactMap { candidate in
            let diagnosticsAllowed = candidate.0 != .events || context.permissions.contains("foundation.events.diagnostics")
            return candidate.4 > 0 && diagnosticsAllowed && authorisedCodes.contains(candidate.1) ? candidate.0 : nil
        }
    }
}

extension BusinessRoleCapabilityNavigation {
    static func resolveFoundationOperations(_ context: FoundationOperationsNavigationContext) -> [FoundationOperationsDestination] {
        FoundationOperationsNavigationResolver.resolve(context)
    }
}

extension BusinessRoleCapabilityNavigation {
    init(context: BusinessContextResponse) {
        let resolution = context.resolvedCapabilityComposition
        let routePolicy = BusinessCapabilityRoutePolicy(resolution: resolution)
        let verifiedSalesRead = context.activeBranchId.map { context.hasVerifiedSalesRead(for: $0) } ?? false
        let verifiedCashRead = context.activeBranchId.map { context.hasVerifiedCashRead(for: $0) } ?? false
        let verifiedReceivablesRead = context.activeBranchId.map { context.hasVerifiedReceivablesRead(for: $0) } ?? false
        let gate = BusinessCapabilityGate(capabilities: context.capabilities, verifiedSalesRead: verifiedSalesRead, verifiedCashRead: verifiedCashRead, verifiedReceivablesRead: verifiedReceivablesRead)
        var available = Set<BusinessRoleCapabilityDestination>()
        if gate.canAccessSales && routePolicy.allows(.sales) { available.insert(.sales) }
        if gate.canAccessToday && routePolicy.allows(.today) { available.insert(.today) }
        if gate.canAccessCash && routePolicy.allows(.cash) { available.insert(.cash) }
        if gate.canAccessHistory && routePolicy.allows(.history) { available.insert(.history) }
        if gate.canAccessCustomers && routePolicy.allows(.customers) { available.insert(.customers) }
        if gate.canAccessReceivables && routePolicy.allows(.receivables) { available.insert(.receivables) }
        if gate.canAccessInventory && routePolicy.allows(.inventory) { available.insert(.inventory) }
        if gate.canAccessDocuments && routePolicy.allows(.documents) { available.insert(.documents) }
        if routePolicy.allows(.approvals) { available.insert(.approvals) }
        let verticals = resolution.activeVerticalContributions.compactMap { contribution -> BusinessRoleVerticalContribution? in
            guard let capability = contribution.requiredCapabilities.first else { return nil }
            return BusinessRoleVerticalContribution(
                code: contribution.code,
                requiredCapability: capability,
                requiredPermission: "vertical.\(contribution.code).view"
            )
        }
        self.init(
            availableDestinations: available,
            effectivePermissions: context.effectivePermissions,
            activeCapabilityCodes: resolution.activeCapabilityCodes,
            activeVerticalContributions: verticals,
            verifiedInventoryRead: context.capabilities.inventory.canView,
            verifiedSalesRead: verifiedSalesRead,
            verifiedCashRead: verifiedCashRead,
            verifiedReceivablesRead: verifiedReceivablesRead
        )
    }
}

struct BusinessReportsNavigationContract: Equatable, Sendable {
    let routeIdentifier = "business.reports"
    let requiredCapability = BusinessReportAccessPolicy.reportsCapability
    let requiredPermission = BusinessReportAccessPolicy.readPermission

    func isAvailable(context: BusinessReportSecurityContext) -> Bool {
        BusinessReportAccessPolicy().canPresentNavigation(context: context)
    }
}
