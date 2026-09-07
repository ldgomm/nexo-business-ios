//
//  BusinessRetailCapabilityCompositionTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import XCTest
@testable import Nexo_Business

final class BusinessRetailCapabilityCompositionTests: XCTestCase {
    func testH01RetailFullProfileContainsEveryAuthorisedSharedCapabilityOnce() {
        let resolution = resolve(codes: ["core.sales", "core.cash", "core.sales", "core.catalog"])
        XCTAssertEqual(resolution.activeCapabilityCodes, ["core.sales", "core.cash", "core.catalog"])
        XCTAssertEqual(BusinessRetailHomeComposer.compose(resolution).sharedCapabilityCodes.count, 3)
        XCTAssertTrue(BusinessCapabilityRoutePolicy(resolution: resolution).allows(.financeControl))
    }

    func testH02RetailMinimalProfileContainsOnlyMinimalBundle() {
        let resolution = resolve(codes: ["core.sales"])
        XCTAssertEqual(resolution.activeCapabilityCodes, ["core.sales"])
        XCTAssertFalse(BusinessCapabilityRoutePolicy(resolution: resolution).allows(.cash))
        XCTAssertFalse(BusinessCapabilityRoutePolicy(resolution: resolution).allows(.financeControl))
    }

    func testH03DependencyPresentAllowsCapability() {
        let member = BusinessCapabilityBundleMember(
            code: "retail.inventory_basic",
            dependencies: [.init(code: "core.catalog", requiredStatus: "ACTIVE", actualStatus: "ACTIVE")]
        )
        let provider = BusinessCapabilityBundleMember(code: "core.catalog")
        let resolution = resolve(members: [provider, member])
        XCTAssertTrue(resolution.activeCapabilityCodes.contains("retail.inventory_basic"))
    }

    func testH04DependencyAbsentLeaksNoContribution() {
        let member = BusinessCapabilityBundleMember(
            code: "retail.inventory_basic",
            dependencies: [.init(code: "core.catalog", requiredStatus: "ACTIVE", actualStatus: "INACTIVE")]
        )
        let resolution = resolve(members: [member], verticals: [vertical("technical_service", requires: ["retail.inventory_basic"])])
        XCTAssertFalse(resolution.activeCapabilityCodes.contains("retail.inventory_basic"))
        XCTAssertEqual(resolution.uiSnapshot(forVertical: "technical_service"), .empty)
    }

    func testH05ModuleDisabledDuringSessionChangesCacheKeyAndRemovesRoute() {
        let active = resolve(codes: ["core.sales", "core.cash"], profileVersion: 1, bundleVersion: 1)
        let disabled = resolve(codes: ["core.sales"], profileVersion: 2, bundleVersion: 2)
        XCTAssertNotEqual(active.cacheKey, disabled.cacheKey)
        XCTAssertTrue(BusinessCapabilityRoutePolicy(resolution: active).allows(.cash))
        XCTAssertFalse(BusinessCapabilityRoutePolicy(resolution: disabled).allows(.cash))
    }

    func testH06InactiveDeepLinkIsRejectedFailClosed() {
        let policy = BusinessCapabilityRoutePolicy(resolution: resolve(codes: ["core.sales"]))
        XCTAssertFalse(policy.allows(.vertical("restaurant")))
        XCTAssertFalse(policy.allows(.foundationOperations))
    }

    func testH07InactiveRestoredStateIsDiscarded() {
        let policy = BusinessCapabilityRoutePolicy(resolution: resolve(codes: ["core.sales"]))
        XCTAssertEqual(policy.sanitise(restored: [.sales, .cash, .vertical("gym")]), [.sales])
    }

    func testH08AbsentVerticalContributesZeroMenu() {
        XCTAssertTrue(resolve(codes: ["core.sales"]).uiSnapshot(forVertical: "restaurant").menuEntries.isEmpty)
    }

    func testH09AbsentVerticalContributesZeroQueue() {
        XCTAssertTrue(resolve(codes: ["core.sales"]).uiSnapshot(forVertical: "technical_service").queueScopes.isEmpty)
    }

    func testH10AbsentVerticalContributesZeroKPIAndBadge() {
        let snapshot = resolve(codes: ["core.sales"]).uiSnapshot(forVertical: "health_dental")
        XCTAssertTrue(snapshot.kpiRefs.isEmpty)
        XCTAssertTrue(snapshot.badgeRefs.isEmpty)
    }

    func testH11AbsentVerticalContributesZeroRoute() {
        let resolution = resolve(codes: ["core.sales"])
        XCTAssertTrue(resolution.uiSnapshot(forVertical: "fitness_gym").routes.isEmpty)
        XCTAssertFalse(BusinessCapabilityRoutePolicy(resolution: resolution).allows(.vertical("fitness_gym")))
    }

    func testH12AbsentVerticalContributesZeroPlaceholder() {
        let composition = BusinessRetailHomeComposer.compose(resolve(codes: ["core.sales"]))
        XCTAssertTrue(composition.verticalPlaceholderRefs.isEmpty)
        XCTAssertTrue(composition.verticalMenuEntries.isEmpty)
    }

    func testH13ProfileChangeInvalidatesTenantCache() async {
        let cache = BusinessCapabilityCompositionCache()
        let first = resolve(codes: ["core.sales"], profileVersion: 1, bundleVersion: 1)
        let second = resolve(codes: ["core.sales", "core.cash"], profileVersion: 2, bundleVersion: 2)
        await cache.store(first)
        let firstEntry = await cache.entry(for: "org_1")
        await cache.store(second)
        let secondEntry = await cache.entry(for: "org_1")
        XCTAssertEqual(firstEntry?.key, first.cacheKey)
        XCTAssertEqual(secondEntry?.key, second.cacheKey)
        XCTAssertNotEqual(firstEntry?.key, secondEntry?.key)
    }

    func testH14DifferentTenantDifferentBundleNeverLeaks() async {
        let cache = BusinessCapabilityCompositionCache()
        let first = resolve(codes: ["core.sales"], tenant: "org_1", bundleCode: "retail.full")
        let second = resolve(codes: ["core.cash"], tenant: "org_2", bundleCode: "retail.minimal")
        await cache.store(first)
        await cache.store(second)
        let firstEntry = await cache.entry(for: "org_1")
        let secondEntry = await cache.entry(for: "org_2")
        XCTAssertEqual(firstEntry?.resolution.activeCapabilityCodes, ["core.sales"])
        XCTAssertEqual(secondEntry?.resolution.activeCapabilityCodes, ["core.cash"])
    }

    func testH20UnknownCriticalSchemaVersionFailsClosedExplicitly() {
        let composition = makeComposition(codes: ["core.sales"], schemaVersion: 99)
        let resolution = BusinessCapabilityCompositionResolver.resolve(composition, expectedTenantId: "org_1")
        XCTAssertEqual(resolution.state, .blocked)
        XCTAssertTrue(resolution.activeCapabilityCodes.isEmpty)
        XCTAssertTrue(resolution.blockers.contains("UNSUPPORTED_SCHEMA_VERSION"))
    }

    func testH21AuthorisedFoundationQueuesRemainFunctional() {
        let resolution = resolve(codes: ["f01.workflow", "f04.jobs", "f05.events"])
        XCTAssertTrue(BusinessCapabilityRoutePolicy(resolution: resolution).allows(.foundationOperations))
        XCTAssertEqual(resolution.activeCapabilityCodes.count, 3)
    }

    func testH22ClientCannotActivateInactiveCapability() {
        let inactive = BusinessCapabilityBundleMember(code: "core.cash", status: "INACTIVE")
        let resolution = resolve(members: [inactive])
        XCTAssertTrue(resolution.activeCapabilityCodes.isEmpty)
        XCTAssertFalse(BusinessCapabilityRoutePolicy(resolution: resolution).allows(.cash))
    }

    func testH23AvailableAndBlockedCompositionExposeStableAccessibleIdentity() {
        let available = resolve(codes: ["core.sales"])
        let blocked = BusinessCapabilityCompositionResolver.resolve(
            makeComposition(codes: ["core.sales"], blockers: ["SERVER_BLOCKED"]),
            expectedTenantId: "org_1"
        )
        XCTAssertFalse(available.cacheKey.isEmpty)
        XCTAssertFalse(blocked.cacheKey.isEmpty)
        XCTAssertEqual(available.accessibilityIdentifier, "business-capability-composition-authoritative")
        XCTAssertEqual(blocked.accessibilityIdentifier, "business-capability-composition-blocked")
        XCTAssertEqual(blocked.state, .blocked)
    }

    func testH24LegacyContextPreservesAcceptedAGCapabilityIdentity() {
        let context = makeLegacyContext()
        let resolution = BusinessCapabilityCompositionResolver.resolve(context)
        XCTAssertEqual(resolution.state, .compatibility)
        XCTAssertTrue(resolution.activeCapabilityCodes.contains("core.sales"))
        XCTAssertTrue(resolution.activeCapabilityCodes.contains("f04.jobs"))
    }

    private func resolve(
        codes: [String],
        tenant: String = "org_1",
        profileVersion: Int = 1,
        bundleVersion: Int = 1,
        bundleCode: String = "retail.full"
    ) -> BusinessCapabilityCompositionResolution {
        resolve(
            members: codes.map { BusinessCapabilityBundleMember(code: $0) },
            tenant: tenant,
            profileVersion: profileVersion,
            bundleVersion: bundleVersion,
            bundleCode: bundleCode
        )
    }

    private func resolve(
        members: [BusinessCapabilityBundleMember],
        verticals: [BusinessVerticalCapabilityContribution] = [],
        tenant: String = "org_1",
        profileVersion: Int = 1,
        bundleVersion: Int = 1,
        bundleCode: String = "retail.full"
    ) -> BusinessCapabilityCompositionResolution {
        BusinessCapabilityCompositionResolver.resolve(
            BusinessCapabilityComposition(
                tenantId: tenant,
                profile: BusinessProfileDefinition(code: "retail", version: profileVersion),
                bundle: BusinessCapabilityBundle(code: bundleCode, version: bundleVersion, members: members),
                verticalContributions: verticals
            ),
            expectedTenantId: tenant
        )
    }

    private func makeComposition(
        codes: [String],
        schemaVersion: Int = 1,
        blockers: [String] = []
    ) -> BusinessCapabilityComposition {
        BusinessCapabilityComposition(
            schemaVersion: schemaVersion,
            tenantId: "org_1",
            profile: BusinessProfileDefinition(code: "retail", version: 1),
            bundle: BusinessCapabilityBundle(
                code: "retail.full",
                version: 1,
                members: codes.map { BusinessCapabilityBundleMember(code: $0) }
            ),
            blockers: blockers
        )
    }

    private func vertical(_ code: String, requires: [String]) -> BusinessVerticalCapabilityContribution {
        BusinessVerticalCapabilityContribution(
            code: code,
            requiredCapabilities: requires,
            menuEntries: ["menu.\(code)"],
            queueScopes: ["queue.\(code)"],
            kpiRefs: ["kpi.\(code)"],
            badgeRefs: ["badge.\(code)"],
            routes: ["route.\(code)"],
            placeholderRefs: ["placeholder.\(code)"]
        )
    }

    private func makeLegacyContext() -> BusinessContextResponse {
        BusinessContextResponse(
            user: BusinessUser(id: "usr_1", displayName: "Operator", email: "operator@nexo.test"),
            organization: BusinessOrganization(
                id: "org_1", commercialName: "Retail", legalName: "Retail", taxId: "test", countryCode: "EC"
            ),
            branches: [],
            activities: [],
            activeModules: ["core.sales"],
            effectivePermissions: ["*"],
            foundationCapabilities: ["f04.jobs"],
            revisions: BusinessRevisions(catalogRevision: "catalog_1", taxConfigurationRevision: "tax_1"),
            readiness: BusinessReadiness(status: "ready", score: 100, blockers: [], warnings: [])
        )
    }
}
