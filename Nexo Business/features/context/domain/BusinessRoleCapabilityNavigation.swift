// Backend capabilities and effective permissions remain authoritative.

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
        case .sales:
            return ["sales.", "business.sales.", "pos.", "orders."]
        case .today:
            return ["reports.", "sales.", "business.sales.", "cash.", "documents."]
        case .cash:
            return ["cash.", "business.cash.", "cashier."]
        case .history:
            return ["sales.", "business.sales.", "reports.sales.", "history."]
        case .customers:
            return ["customers.", "business.customers."]
        case .receivables:
            return ["receivables.", "business.receivables.", "accounts_receivable.", "ar."]
        case .inventory:
            return ["inventory.", "business.inventory.", "stock.", "warehouse."]
        case .documents:
            return ["documents.", "business.documents.", "electronic_documents."]
        case .approvals:
            return ["workflow.", "approvals.", "business.approvals."]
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
        "workflow.approvals",
        "workflow.approval",
        "workflow.pending_decisions",
        "approvals.pending"
    ]

    let orderedDestinations: [BusinessRoleCapabilityDestination]
    let verticalContributions: [BusinessRoleVerticalContribution]
    let authorisedPendingScopes: Set<BusinessRolePendingScope>

    init(
        availableDestinations: Set<BusinessRoleCapabilityDestination>,
        effectivePermissions: Set<String>,
        activeCapabilityCodes: Set<String> = [],
        activeVerticalContributions: [BusinessRoleVerticalContribution] = []
    ) {
        let permissions = Self.normalised(effectivePermissions)
        let capabilityCodes = Self.normalised(activeCapabilityCodes)

        orderedDestinations = BusinessRoleCapabilityDestination.allCases.filter { destination in
            guard availableDestinations.contains(destination) else { return false }
            if destination == .approvals,
               Self.approvalCapabilityCodes.isDisjoint(with: capabilityCodes) {
                return false
            }
            return Self.isAuthorised(destination, permissions: permissions)
        }

        verticalContributions = activeVerticalContributions
            .filter { contribution in
                guard !contribution.code.isEmpty,
                      !contribution.requiredCapability.isEmpty,
                      !contribution.requiredPermission.isEmpty,
                      capabilityCodes.contains(contribution.requiredCapability) else {
                    return false
                }
                return permissions.contains("*") || permissions.contains(contribution.requiredPermission)
            }
            .reduce(into: [String: BusinessRoleVerticalContribution]()) { result, contribution in
                result[contribution.code] = contribution
            }
            .values
            .sorted { $0.code < $1.code }

        var scopes = Set<BusinessRolePendingScope>()
        if orderedDestinations.contains(.sales) || orderedDestinations.contains(.history) { scopes.insert(.sales) }
        if orderedDestinations.contains(.receivables) { scopes.insert(.receivables) }
        if orderedDestinations.contains(.documents) { scopes.insert(.documents) }
        if orderedDestinations.contains(.approvals) { scopes.insert(.approvals) }
        authorisedPendingScopes = scopes
    }

    init(
        capabilities: BusinessCapabilities,
        effectivePermissions: Set<String>,
        verticalContext: BusinessVerticalContext
    ) {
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
            verticalContext.activeVerticals.flatMap { vertical in
                vertical.capabilities.map { $0.lowercased() }
            }
        )
        if !Self.approvalCapabilityCodes.isDisjoint(with: capabilityCodes) {
            available.insert(.approvals)
        }

        let verticals = verticalContext.activeVerticals.compactMap { vertical -> BusinessRoleVerticalContribution? in
            guard vertical.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "active",
                  let capability = vertical.capabilities
                    .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
                    .first(where: { !$0.isEmpty }) else {
                return nil
            }
            let code = vertical.code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !code.isEmpty else { return nil }
            return BusinessRoleVerticalContribution(
                code: code,
                requiredCapability: capability,
                requiredPermission: "vertical.\(code).view"
            )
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

    private static func isAuthorised(
        _ destination: BusinessRoleCapabilityDestination,
        permissions: Set<String>
    ) -> Bool {
        guard !permissions.isEmpty else { return false }
        if permissions.contains("*") { return true }
        return permissions.contains { permission in
            destination.permissionPrefixes.contains { prefix in
                permission == String(prefix.dropLast()) || permission.hasPrefix(prefix)
            }
        }
    }
}

struct BusinessCashNavigationProjection: Equatable, Sendable {
    let canAccessCash: Bool
    let canOperateCentralCashier: Bool
    let canAccessPettyCash: Bool

    init(
        cashCapabilityAvailable: Bool,
        pettyCashCapabilityAvailable: Bool,
        effectivePermissions: Set<String>
    ) {
        let permissions = Set(
            effectivePermissions
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )
        let wildcard = permissions.contains("*")
        func allows(_ prefixes: [String]) -> Bool {
            wildcard || permissions.contains { permission in
                prefixes.contains { prefix in
                    permission == String(prefix.dropLast()) || permission.hasPrefix(prefix)
                }
            }
        }
        canAccessCash = cashCapabilityAvailable && allows(["cash.", "business.cash.", "cashier."])
        canOperateCentralCashier = canAccessCash && allows(["cash.central.", "cashier.central.", "cash.collect."])
        canAccessPettyCash = pettyCashCapabilityAvailable && allows(["petty_cash.", "treasury.petty_cash.", "business.petty_cash."])
    }
}

extension BusinessRoleCapabilityNavigation {
    static func cashOperations(
        cashCapabilityAvailable: Bool,
        pettyCashCapabilityAvailable: Bool,
        effectivePermissions: Set<String>
    ) -> BusinessCashNavigationProjection {
        BusinessCashNavigationProjection(
            cashCapabilityAvailable: cashCapabilityAvailable,
            pettyCashCapabilityAvailable: pettyCashCapabilityAvailable,
            effectivePermissions: effectivePermissions
        )
    }
}

enum Business30RPGDDestination: String, CaseIterable, Equatable, Hashable, Sendable {
    case catalogue
    case inventory
    case purchaseOrders
    case purchaseReceipts
    case accountsPayable
    case accountsReceivable

    var journey: Business30RPGDJourney {
        switch self {
        case .catalogue: return .catalogue
        case .inventory: return .inventory
        case .purchaseOrders, .purchaseReceipts: return .procurement
        case .accountsPayable: return .accountsPayable
        case .accountsReceivable: return .accountsReceivable
        }
    }
}

enum Business30RPGDNavigationResolver {
    static func visibleDestinations(context: Business30RPGDActorAccessContext) -> [Business30RPGDDestination] {
        Business30RPGDDestination.allCases.filter {
            Business30RPGDAccessPolicy.allows($0.journey, context: context)
        }
    }
}

enum Business30RPGENavigationDestination: String, CaseIterable, Equatable {
    case myAttendance
    case attendanceExceptions
    case myLeave
    case leaveDecisions
    case payrollReview
    case myPayslip
}

enum Business30RPGENavigationResolver {
    static func visibleDestinations(
        workforce: BusinessWorkforceAccessContext,
        payroll: BusinessPayrollReviewAccessContext
    ) -> [Business30RPGENavigationDestination] {
        var destinations: [Business30RPGENavigationDestination] = []
        if BusinessWorkforceAccessPolicy.canAccess(.myAttendance, context: workforce) { destinations.append(.myAttendance) }
        if BusinessWorkforceAccessPolicy.canAccess(.attendanceExceptions, context: workforce) { destinations.append(.attendanceExceptions) }
        if BusinessWorkforceAccessPolicy.canAccess(.myLeave, context: workforce) { destinations.append(.myLeave) }
        if BusinessWorkforceAccessPolicy.canAccess(.leaveDecisions, context: workforce) { destinations.append(.leaveDecisions) }
        if BusinessPayrollReviewAccessPolicy.canAccess(.payrollRunReview, context: payroll) { destinations.append(.payrollReview) }
        if BusinessPayrollReviewAccessPolicy.canAccess(.myPayslip, context: payroll) { destinations.append(.myPayslip) }
        return destinations
    }
}

enum Business30RPGFOperationalDestination: String, CaseIterable, Equatable {
    case warehouse
    case deliveries
    case assignedTrips
    case commercialImports
    case landedCostReview
    case productionOrders
    case productionExecution
}

struct Business30RPGFNavigationContext: Equatable {
    let activeCapabilities: Set<String>
    let permissions: Set<String>
    let warehouseWorkCount: Int
    let deliveryWorkCount: Int
    let assignedTripCount: Int
    let commercialImportCount: Int
    let landedCostReviewCount: Int
    let productionOrderCount: Int
}

enum Business30RPGFNavigationResolver {
    static func resolve(_ context: Business30RPGFNavigationContext) -> [Business30RPGFOperationalDestination] {
        let candidates: [(Business30RPGFOperationalDestination, String, String, String, Int)] = [
            (.warehouse, "30rpg.f.warehouse", "m.b05", "logistics.execution", context.warehouseWorkCount),
            (.deliveries, "30rpg.f.deliveries", "m.b05", "logistics.execution", context.deliveryWorkCount),
            (.assignedTrips, "30rpg.f.assigned-trips", "m.b05", "logistics.execution", context.assignedTripCount),
            (.commercialImports, "30rpg.f.commercial-imports", "m.b06", "commercial_import.receipt.review", context.commercialImportCount),
            (.landedCostReview, "30rpg.f.landed-cost-review", "m.b06", "commercial_import.receipt.review", context.landedCostReviewCount),
            (.productionOrders, "30rpg.f.production-orders", "m.b07", "production.execution", context.productionOrderCount),
            (.productionExecution, "30rpg.f.production-execution", "m.b07", "production.execution", context.productionOrderCount),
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
            candidate.4 > 0 && authorisedCodes.contains(candidate.1) ? candidate.0 : nil
        }
    }
}

extension BusinessRoleCapabilityNavigation {
    static func nexo30rpgFResolve(_ context: Business30RPGFNavigationContext) -> [Business30RPGFOperationalDestination] {
        Business30RPGFNavigationResolver.resolve(context)
    }
}

enum Business30RPGGOperationalDestination: String, CaseIterable, Equatable {
    case approvals
    case reservations
    case jobs
    case events
    case reconciliation
    case evidenceFields
    case retention
}

struct Business30RPGGNavigationContext: Equatable {
    let tenantId: String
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

enum Business30RPGGNavigationResolver {
    static func resolve(_ context: Business30RPGGNavigationContext) -> [Business30RPGGOperationalDestination] {
        guard context.knownState, !context.tenantId.isEmpty, !context.actorId.isEmpty else { return [] }
        let candidates: [(Business30RPGGOperationalDestination, String, String, String, Int)] = [
            (.approvals, "30rpg.g.approvals", "f01.workflow", "foundation.approvals.read", context.approvalCount),
            (.reservations, "30rpg.g.reservations", "f03.reservations", "foundation.reservations.read", context.reservationCount),
            (.jobs, "30rpg.g.jobs", "f04.jobs", "foundation.jobs.read", context.jobCount),
            (.events, "30rpg.g.events", "f05.events", "foundation.events.read", context.eventCount),
            (.reconciliation, "30rpg.g.reconciliation", "f06.reconciliation", "foundation.reconciliation.read", context.reconciliationCount),
            (.evidenceFields, "30rpg.g.evidence-fields", "f08.evidence", "foundation.evidence_fields.read", context.evidenceFieldCount),
            (.retention, "30rpg.g.retention", "f11.retention", "foundation.retention.read", context.retentionCount),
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
    static func nexo30rpgGResolve(_ context: Business30RPGGNavigationContext) -> [Business30RPGGOperationalDestination] {
        Business30RPGGNavigationResolver.resolve(context)
    }
}

extension BusinessRoleCapabilityNavigation {
    static func nexo30rpgHVerticalContributions(
        composition: BusinessRetailComposition,
        activeCapabilityCodes: Set<String>,
        effectivePermissions: Set<String>
    ) -> [BusinessRoleVerticalContribution] {
        let candidates = composition.verticalContributions.map {
            BusinessRoleVerticalContribution(
                code: $0.code,
                requiredCapability: $0.requiredCapability,
                requiredPermission: $0.requiredPermission
            )
        }
        return BusinessRoleCapabilityNavigation(
            availableDestinations: [],
            effectivePermissions: effectivePermissions,
            activeCapabilityCodes: activeCapabilityCodes,
            activeVerticalContributions: candidates
        ).verticalContributions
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
