//
//  BusinessCapabilityCompositionResolver.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

struct BusinessCapabilityDependencyDefinition: Decodable, Equatable, Hashable, Sendable {
    let code: String
    let requiredStatus: String
    let actualStatus: String

    init(code: String, requiredStatus: String = "ACTIVE", actualStatus: String = "ACTIVE") {
        self.code = Self.normalise(code)
        self.requiredStatus = Self.normaliseStatus(requiredStatus)
        self.actualStatus = Self.normaliseStatus(actualStatus)
    }

    var isSatisfied: Bool {
        switch requiredStatus {
        case "READY": return actualStatus == "READY" || actualStatus == "ACTIVE"
        case "ACTIVE": return actualStatus == "ACTIVE"
        default: return false
        }
    }

    private static func normalise(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func normaliseStatus(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}


struct BusinessCapabilityBundleMember: Decodable, Equatable, Hashable, Sendable {
    let code: String
    let status: String
    let uiVisible: Bool
    let dependencies: [BusinessCapabilityDependencyDefinition]

    init(
        code: String,
        status: String = "ACTIVE",
        uiVisible: Bool = true,
        dependencies: [BusinessCapabilityDependencyDefinition] = []
    ) {
        self.code = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.status = status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.uiVisible = uiVisible
        self.dependencies = dependencies
    }

    var isPresentable: Bool {
        !code.isEmpty && status == "ACTIVE" && uiVisible && dependencies.allSatisfy(\.isSatisfied)
    }
}

struct BusinessProfileDefinition: Decodable, Equatable, Hashable, Sendable {
    let code: String
    let version: Int
    let status: String

    init(code: String, version: Int, status: String = "ACTIVE") {
        self.code = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.version = version
        self.status = status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}

struct BusinessCapabilityBundle: Decodable, Equatable, Hashable, Sendable {
    let code: String
    let version: Int
    let status: String
    let members: [BusinessCapabilityBundleMember]

    init(
        code: String,
        version: Int,
        status: String = "ACTIVE",
        members: [BusinessCapabilityBundleMember]
    ) {
        self.code = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.version = version
        self.status = status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.members = members
    }
}

struct BusinessVerticalCapabilityContribution: Decodable, Equatable, Hashable, Sendable {
    let code: String
    let status: String
    let requiredCapabilities: [String]
    let menuEntries: [String]
    let queueScopes: [String]
    let kpiRefs: [String]
    let badgeRefs: [String]
    let routes: [String]
    let placeholderRefs: [String]

    init(
        code: String,
        status: String = "ACTIVE",
        requiredCapabilities: [String] = [],
        menuEntries: [String] = [],
        queueScopes: [String] = [],
        kpiRefs: [String] = [],
        badgeRefs: [String] = [],
        routes: [String] = [],
        placeholderRefs: [String] = []
    ) {
        self.code = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.status = status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.requiredCapabilities = Self.normalise(requiredCapabilities)
        self.menuEntries = Self.normalise(menuEntries)
        self.queueScopes = Self.normalise(queueScopes)
        self.kpiRefs = Self.normalise(kpiRefs)
        self.badgeRefs = Self.normalise(badgeRefs)
        self.routes = Self.normalise(routes)
        self.placeholderRefs = Self.normalise(placeholderRefs)
    }

    private static func normalise(_ values: [String]) -> [String] {
        Array(Set(values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })).sorted()
    }
}

struct BusinessCapabilityComposition: Decodable, Equatable, Sendable {
    let schemaVersion: Int
    let source: String
    let tenantId: String
    let profile: BusinessProfileDefinition
    let bundle: BusinessCapabilityBundle
    let verticalContributions: [BusinessVerticalCapabilityContribution]
    let blockers: [String]
    let warnings: [String]

    init(
        schemaVersion: Int = 1,
        source: String = "F10_CAPABILITY_GRAPH",
        tenantId: String,
        profile: BusinessProfileDefinition,
        bundle: BusinessCapabilityBundle,
        verticalContributions: [BusinessVerticalCapabilityContribution] = [],
        blockers: [String] = [],
        warnings: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.source = source.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.tenantId = tenantId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.profile = profile
        self.bundle = bundle
        self.verticalContributions = verticalContributions
        self.blockers = blockers
        self.warnings = warnings
    }
}

enum BusinessCapabilityCompositionState: String, Equatable, Sendable {
    case authoritative
    case compatibility
    case blocked
}

struct BusinessCapabilityCompositionResolution: Equatable, Sendable {
    let state: BusinessCapabilityCompositionState
    let tenantId: String
    let profileCode: String
    let profileVersion: Int
    let bundleCode: String
    let bundleVersion: Int
    let activeCapabilityCodes: Set<String>
    let activeVerticalContributions: [BusinessVerticalCapabilityContribution]
    let blockers: [String]
    let warnings: [String]

    var isUsable: Bool { state != .blocked }

    var accessibilityIdentifier: String {
        "business-capability-composition-\(state.rawValue)"
    }

    var cacheKey: String {
        let capabilities = activeCapabilityCodes.sorted().joined(separator: ",")
        let verticals = activeVerticalContributions.map(\.code).sorted().joined(separator: ",")
        return [tenantId, profileCode, String(profileVersion), bundleCode, String(bundleVersion), capabilities, verticals]
            .joined(separator: "|")
    }
}

enum BusinessCapabilityCompositionResolver {
    static let supportedSchemaVersion = 1

    static func resolve(_ context: BusinessContextResponse) -> BusinessCapabilityCompositionResolution {
        if let composition = context.capabilityComposition {
            return resolve(composition, expectedTenantId: context.organization.id)
        }

        var capabilities = Set(context.activeModules.map { $0.rawValue.lowercased() })
        capabilities.formUnion(context.foundationCapabilities.map { $0.lowercased() })
        capabilities.formUnion(context.verticals.capabilities.map { $0.lowercased() })
        context.verticals.activeVerticals.forEach { vertical in
            guard vertical.status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "ACTIVE" else { return }
            capabilities.formUnion(vertical.capabilities.map { $0.lowercased() })
        }
        let verticals = context.verticals.activeVerticals.compactMap { vertical -> BusinessVerticalCapabilityContribution? in
            guard vertical.status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "ACTIVE" else { return nil }
            return BusinessVerticalCapabilityContribution(
                code: vertical.code,
                requiredCapabilities: vertical.capabilities,
                menuEntries: vertical.surfaces,
                routes: vertical.surfaces
            )
        }
        return BusinessCapabilityCompositionResolution(
            state: .compatibility,
            tenantId: context.organization.id,
            profileCode: "legacy.context",
            profileVersion: 1,
            bundleCode: "legacy.context.bundle",
            bundleVersion: 1,
            activeCapabilityCodes: capabilities,
            activeVerticalContributions: verticals,
            blockers: [],
            warnings: ["F10_COMPOSITION_ABSENT_USING_SERVER_CONTEXT_COMPATIBILITY"]
        )
    }

    static func resolve(
        _ composition: BusinessCapabilityComposition,
        expectedTenantId: String? = nil
    ) -> BusinessCapabilityCompositionResolution {
        var blockers = composition.blockers
        if !["F10_CAPABILITY_GRAPH", "F10_COMPATIBILITY_PROJECTION"].contains(composition.source) {
            blockers.append("COMPOSITION_SOURCE_INVALID")
        }
        if composition.schemaVersion != supportedSchemaVersion { blockers.append("UNSUPPORTED_SCHEMA_VERSION") }
        if composition.tenantId.isEmpty { blockers.append("TENANT_ID_MISSING") }
        if let expectedTenantId, expectedTenantId != composition.tenantId { blockers.append("TENANT_MISMATCH") }
        if composition.profile.code.isEmpty || composition.profile.version < 1 || composition.profile.status != "ACTIVE" {
            blockers.append("PROFILE_NOT_ACTIVE_OR_VERSIONED")
        }
        if composition.bundle.code.isEmpty || composition.bundle.version < 1 || composition.bundle.status != "ACTIVE" {
            blockers.append("BUNDLE_NOT_ACTIVE_OR_VERSIONED")
        }
        guard blockers.isEmpty else {
            return BusinessCapabilityCompositionResolution(
                state: .blocked,
                tenantId: composition.tenantId,
                profileCode: composition.profile.code,
                profileVersion: composition.profile.version,
                bundleCode: composition.bundle.code,
                bundleVersion: composition.bundle.version,
                activeCapabilityCodes: [],
                activeVerticalContributions: [],
                blockers: Array(Set(blockers)).sorted(),
                warnings: composition.warnings
            )
        }

        let candidates = Dictionary(
            composition.bundle.members
                .filter(\.isPresentable)
                .map { ($0.code, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        var active = Set(candidates.keys)
        var changed = true
        while changed {
            changed = false
            for (code, member) in candidates where active.contains(code) {
                let requiredCodes = Set(member.dependencies.map(\.code))
                if !requiredCodes.isSubset(of: active) {
                    active.remove(code)
                    changed = true
                }
            }
        }
        let verticals = composition.verticalContributions
            .filter { contribution in
                contribution.status == "ACTIVE"
                    && !contribution.code.isEmpty
                    && !contribution.requiredCapabilities.isEmpty
                    && Set(contribution.requiredCapabilities).isSubset(of: active)
            }
            .reduce(into: [String: BusinessVerticalCapabilityContribution]()) { result, contribution in
                result[contribution.code] = contribution
            }
            .values
            .sorted { $0.code < $1.code }
        let state: BusinessCapabilityCompositionState = composition.source == "F10_COMPATIBILITY_PROJECTION"
            ? .compatibility
            : .authoritative
        return BusinessCapabilityCompositionResolution(
            state: state,
            tenantId: composition.tenantId,
            profileCode: composition.profile.code,
            profileVersion: composition.profile.version,
            bundleCode: composition.bundle.code,
            bundleVersion: composition.bundle.version,
            activeCapabilityCodes: active,
            activeVerticalContributions: verticals,
            blockers: [],
            warnings: composition.warnings
        )
    }
}

enum BusinessCapabilityRoute: Hashable, Sendable {
    case sales
    case today
    case cash
    case history
    case catalog
    case customers
    case receivables
    case inventory
    case documents
    case approvals
    case procurement
    case workforce
    case financeControl
    case sharedOperations
    case foundationOperations
    case vertical(String)
}

struct BusinessCapabilityRoutePolicy: Equatable, Sendable {
    let resolution: BusinessCapabilityCompositionResolution

    func allows(_ route: BusinessCapabilityRoute) -> Bool {
        guard resolution.isUsable else { return false }
        let active = resolution.activeCapabilityCodes
        switch route {
        case .sales: return intersects(active, ["core.sales", "retail.basic", "sales"])
        case .today: return intersects(active, ["core.reports", "core.sales", "core.cash", "core.documents"])
        case .cash: return intersects(active, ["core.cash", "retail.basic", "cash"])
        case .history: return intersects(active, ["core.sales", "core.reports", "sales"])
        case .catalog: return intersects(active, ["core.catalog", "retail.catalog", "catalog"])
        case .customers: return intersects(active, ["core.customers", "retail.basic", "customers"])
        case .receivables: return intersects(active, ["core.receivables", "receivables", "retail.basic"])
        case .inventory: return intersects(active, ["core.inventory_basic", "retail.inventory_basic", "inventory"])
        case .documents: return intersects(active, ["core.documents", "documents", "retail.basic"])
        case .approvals: return active.contains { $0.hasPrefix("f01.") || $0.hasPrefix("workflow.approval") }
        case .procurement: return intersects(active, ["module.purchases", "procurement.preview", "procurement"])
        case .workforce: return active.contains { $0.hasPrefix("business.workforce") || $0.hasPrefix("business.payroll") || $0.hasPrefix("payroll.") }
        case .financeControl:
            return active.contains { $0.hasPrefix("finance.") || $0.hasPrefix("business.finance") }
                || intersects(active, [
                    "core.cash",
                    "core.receivables",
                    "core.reports",
                    "business.commercial_imports",
                    "module.purchases",
                    "f06.reconciliation",
                ])
        case .sharedOperations: return active.contains { $0.hasPrefix("business.logistics") || $0.hasPrefix("business.commercial_imports") || $0.hasPrefix("business.production") }
        case .foundationOperations: return active.contains { $0.hasPrefix("f01.") || $0.hasPrefix("f03.") || $0.hasPrefix("f04.") || $0.hasPrefix("f05.") || $0.hasPrefix("f06.") || $0.hasPrefix("f08.") || $0.hasPrefix("f11.") }
        case .vertical(let rawCode):
            let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return resolution.activeVerticalContributions.contains { $0.code == code }
        }
    }

    func sanitise(restored routes: [BusinessCapabilityRoute]) -> [BusinessCapabilityRoute] {
        routes.filter(allows)
    }

    private func intersects(_ active: Set<String>, _ candidates: Set<String>) -> Bool {
        !active.isDisjoint(with: candidates)
    }
}

struct BusinessVerticalUIContributionSnapshot: Equatable, Sendable {
    let menuEntries: Set<String>
    let queueScopes: Set<String>
    let kpiRefs: Set<String>
    let badgeRefs: Set<String>
    let routes: Set<String>
    let placeholderRefs: Set<String>

    static let empty = BusinessVerticalUIContributionSnapshot(
        menuEntries: [], queueScopes: [], kpiRefs: [], badgeRefs: [], routes: [], placeholderRefs: []
    )
}

extension BusinessCapabilityCompositionResolution {
    func uiSnapshot(forVertical rawCode: String) -> BusinessVerticalUIContributionSnapshot {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let contribution = activeVerticalContributions.first(where: { $0.code == code }) else { return .empty }
        return BusinessVerticalUIContributionSnapshot(
            menuEntries: Set(contribution.menuEntries),
            queueScopes: Set(contribution.queueScopes),
            kpiRefs: Set(contribution.kpiRefs),
            badgeRefs: Set(contribution.badgeRefs),
            routes: Set(contribution.routes),
            placeholderRefs: Set(contribution.placeholderRefs)
        )
    }
}

struct BusinessCapabilityCompositionCacheEntry: Equatable, Sendable {
    let key: String
    let resolution: BusinessCapabilityCompositionResolution
}

actor BusinessCapabilityCompositionCache {
    private var entries: [String: BusinessCapabilityCompositionCacheEntry] = [:]

    func store(_ resolution: BusinessCapabilityCompositionResolution) {
        guard !resolution.tenantId.isEmpty else { return }
        entries[resolution.tenantId] = BusinessCapabilityCompositionCacheEntry(
            key: resolution.cacheKey,
            resolution: resolution
        )
    }

    func entry(for tenantId: String) -> BusinessCapabilityCompositionCacheEntry? {
        entries[tenantId]
    }

    func invalidate(tenantId: String) {
        entries.removeValue(forKey: tenantId)
    }

    func removeAll() {
        entries.removeAll()
    }
}

final class BusinessCapabilityAwareContextRepository: BusinessContextRepository, @unchecked Sendable {
    private let wrapped: any BusinessContextRepository
    private let cache: BusinessCapabilityCompositionCache

    init(wrapping wrapped: any BusinessContextRepository, cache: BusinessCapabilityCompositionCache) {
        self.wrapped = wrapped
        self.cache = cache
    }

    func getContext(organizationId: String) async throws -> BusinessContextResponse {
        let context = try await wrapped.getContext(organizationId: organizationId)
        await cache.store(BusinessCapabilityCompositionResolver.resolve(context))
        return context
    }
}

extension BusinessContextResponse {
    var resolvedCapabilityComposition: BusinessCapabilityCompositionResolution {
        BusinessCapabilityCompositionResolver.resolve(self)
    }

    var capabilityCompositionCacheKey: String {
        resolvedCapabilityComposition.cacheKey
    }
}

struct BusinessCanonicalHistoryIdentity: Equatable, Sendable {
    let organizationId: String
    let branchId: String
    let recordIds: [String]
}

enum BusinessProfileHistoryPreservationPolicy {
    static func preserves(
        before: BusinessCanonicalHistoryIdentity,
        after: BusinessCanonicalHistoryIdentity
    ) -> Bool {
        before == after
    }
}
