import XCTest
@testable import Nexo_Business

final class RetailProfileVerticalAbsenceJourneyTests: XCTestCase {
    private let tenantId = "tenant-1"
    private let actorId = "actor-1"

    private func projection(
        tenantId: String = "tenant-1",
        actorId: String = "actor-1",
        profileCode: String = "retail",
        profileStatus: String = "active",
        presetCode: String = "tech",
        bundleStatus: String = "ready",
        knownState: Bool = true,
        capabilities: Set<String>? = nil,
        permissions: Set<String> = [],
        manifests: [BusinessVerticalManifestProjection] = []
    ) -> BusinessRetailProfileProjection {
        let effectiveCapabilities = capabilities ?? [
            "retail.basic", "pos.sales", "retail.catalog", "retail.inventory_basic",
            "procurement.read", "cash.read", "finance.read", "country.gt", "document.invoice"
        ]
        return BusinessRetailProfileProjection(
            tenantId: tenantId,
            actorId: actorId,
            knownState: knownState,
            profile: BusinessProfileDefinition(tenantId: tenantId, code: profileCode, status: profileStatus, presetCode: presetCode, revision: 1),
            capabilityBundle: CapabilityBundle(tenantId: tenantId, profileCode: profileCode, status: bundleStatus, capabilityCodes: effectiveCapabilities, revision: 1),
            activeCapabilityCodes: effectiveCapabilities,
            effectivePermissions: permissions,
            verticalManifests: manifests
        )
    }

    private func manifest(
        code: String = "vts",
        status: String = "active",
        implemented: Bool = true,
        gates: Bool = true,
        capabilities: Set<String> = ["vertical.vts"],
        permissions: Set<String> = [],
        surfaces: Set<String> = ["work_orders"],
        queues: [String: Int] = [:],
        metrics: [String: Int] = [:]
    ) -> BusinessVerticalManifestProjection {
        BusinessVerticalManifestProjection(
            tenantId: tenantId,
            code: code,
            status: status,
            implemented: implemented,
            releaseGatesSatisfied: gates,
            capabilityCodes: capabilities,
            requiredPermissions: permissions,
            surfaces: surfaces,
            queueCounts: queues,
            metricCounts: metrics,
            revision: 1
        )
    }

    private func compose(_ value: BusinessRetailProfileProjection) -> BusinessRetailComposition {
        BusinessRetailProfileCompositionPolicy(expectedTenantId: tenantId, expectedActorId: actorId).compose(value)
    }

    func testH01RetailIsProfileAndNotVertical() {
        let result = compose(projection())
        XCTAssertEqual(result.preset, .tech)
        XCTAssertTrue(result.verticalContributions.isEmpty)
    }

    func testH02RetailComposesOnlyApprovedSharedCapabilityFamilies() {
        let families = Set(compose(projection()).sharedCapabilities.map(\.family))
        XCTAssertEqual(families, ["commerce", "pos", "catalogue", "inventory", "procurement", "cash", "finance", "country:country.gt", "document:document.invoice"])
    }

    func testH03RetailOwnsNoSharedEngine() {
        let result = compose(projection())
        XCTAssertEqual(Set(result.sharedCapabilities.map(\.family)).count, result.sharedCapabilities.count)
        XCTAssertTrue(result.verticalContributions.isEmpty)
    }

    func testH04RetailPresetsRemainProfileVariants() {
        for preset in [BusinessRetailProfilePreset.tech, .clothes, .books, .homeAppliances, .liquor] {
            let result = compose(projection(presetCode: preset.rawValue))
            XCTAssertEqual(result.preset, preset)
            XCTAssertTrue(result.verticalContributions.isEmpty)
        }
    }

    func testH05TechnicalServiceIsAbsentWithoutManifest() {
        var capabilities = projection().activeCapabilityCodes
        capabilities.insert("vertical.vts")
        XCTAssertTrue(compose(projection(capabilities: capabilities, permissions: ["vertical.vts.view"])).verticalContributions.isEmpty)
    }

    func testH06RestaurantIsAbsentWithoutManifest() {
        var capabilities = projection().activeCapabilityCodes
        capabilities.insert("vertical.vres")
        XCTAssertTrue(compose(projection(capabilities: capabilities, permissions: ["vertical.vres.view"])).verticalContributions.isEmpty)
    }

    func testH07HealthIsAbsentWithoutManifestAndLeaksNoData() {
        var capabilities = projection().activeCapabilityCodes
        capabilities.insert("vertical.vhlt")
        let result = compose(projection(capabilities: capabilities, permissions: ["vertical.vhlt.view"]))
        XCTAssertTrue(result.verticalContributions.isEmpty)
    }

    func testH08FitnessIsAbsentWithoutManifest() {
        var capabilities = projection().activeCapabilityCodes
        capabilities.insert("vertical.vfit")
        XCTAssertTrue(compose(projection(capabilities: capabilities, permissions: ["vertical.vfit.view"])).verticalContributions.isEmpty)
    }

    func testH09InactiveVerticalContributesNothing() {
        var capabilities = projection().activeCapabilityCodes
        capabilities.insert("vertical.vts")
        let result = compose(projection(capabilities: capabilities, permissions: ["vertical.vts.view"], manifests: [manifest(status: "inactive")]))
        XCTAssertTrue(result.verticalContributions.isEmpty)
    }

    func testH10MissingImplementationOrGateContributesNothing() {
        var capabilities = projection().activeCapabilityCodes
        capabilities.insert("vertical.vts")
        XCTAssertTrue(compose(projection(capabilities: capabilities, permissions: ["vertical.vts.view"], manifests: [manifest(implemented: false)])).verticalContributions.isEmpty)
        XCTAssertTrue(compose(projection(capabilities: capabilities, permissions: ["vertical.vts.view"], manifests: [manifest(gates: false)])).verticalContributions.isEmpty)
    }

    func testH11MissingActorPermissionContributesNothing() {
        var capabilities = projection().activeCapabilityCodes
        capabilities.insert("vertical.vts")
        XCTAssertTrue(compose(projection(capabilities: capabilities, manifests: [manifest()])).verticalContributions.isEmpty)
    }

    func testH12QueueAppearsOnlyWhenPositiveAndAuthorised() {
        var capabilities = projection().activeCapabilityCodes
        capabilities.insert("vertical.vts")
        let result = compose(projection(capabilities: capabilities, permissions: ["vertical.vts.view"], manifests: [manifest(queues: ["work": 2])]))
        XCTAssertEqual(result.verticalContributions.first?.queueCount, 2)
        XCTAssertEqual(Business30RPGHHomeComposer.compose(result).first?.count, 2)
    }

    func testH13ZeroMetricsAreOmitted() {
        var capabilities = projection().activeCapabilityCodes
        capabilities.insert("vertical.vts")
        let result = compose(projection(capabilities: capabilities, permissions: ["vertical.vts.view"], manifests: [manifest(queues: ["work": 0], metrics: ["open": 0])]))
        XCTAssertNil(result.verticalContributions.first?.queueCount)
        XCTAssertNil(result.verticalContributions.first?.metricCount)
        XCTAssertTrue(Business30RPGHHomeComposer.compose(result).isEmpty)
    }

    func testH14AbsentVerticalProducesNoSurfaceModel() {
        let result = compose(projection())
        XCTAssertTrue(result.verticalContributions.isEmpty)
        XCTAssertTrue(Business30RPGHHomeComposer.compose(result).isEmpty)
    }

    func testH15RetailAndActiveVerticalComposeOnceWithoutDuplicatingSharedFamilies() {
        var capabilities = projection().activeCapabilityCodes
        capabilities.formUnion(["catalog.read", "vertical.vts"])
        let result = compose(projection(capabilities: capabilities, permissions: ["vertical.vts.view"], manifests: [manifest()]))
        XCTAssertEqual(result.verticalContributions.map(\.code), ["vts"])
        XCTAssertEqual(Set(result.sharedCapabilities.map(\.family)).count, result.sharedCapabilities.count)
    }

    func testH16TenantActorAndPermissionScopeFailClosed() {
        XCTAssertTrue(compose(projection(tenantId: "tenant-2")).isEmpty)
        XCTAssertTrue(compose(projection(actorId: "actor-2")).isEmpty)
        let missingActorPolicy = BusinessRetailProfileCompositionPolicy(expectedTenantId: tenantId, expectedActorId: "")
        XCTAssertTrue(missingActorPolicy.compose(projection()).isEmpty)
    }

    func testH17UnknownProfileManifestAndActivationStateFailClosed() {
        XCTAssertTrue(compose(projection(profileCode: "future_profile")).isEmpty)
        XCTAssertTrue(compose(projection(profileStatus: "future_state")).isEmpty)
        var capabilities = projection().activeCapabilityCodes
        capabilities.insert("vertical.future")
        XCTAssertTrue(compose(projection(capabilities: capabilities, manifests: [manifest(code: "future", capabilities: ["vertical.future"])] )).isEmpty)
    }

    func testH18CanonicalAThroughGIdentitiesRemainAvailable() {
        XCTAssertFalse(BusinessRoleCapabilityDestination.allCases.isEmpty)
        XCTAssertEqual(Business30RPGGFoundationCode.allCases.count, 11)
        XCTAssertEqual(Business30RPGFCommandIdentity(requestId: "r", idempotencyKey: "i", expectedRevision: 7).expectedRevision, 7)
    }

    func testH19RepositoryIsReadOnlyAuthenticatedProjectionBoundary() async throws {
        let value = projection()
        let payload = try JSONEncoder().encode(value)
        let repository = BusinessRetailProfileAPIRepository { request in
            XCTAssertEqual(request.method, "GET")
            XCTAssertNil(request.body)
            XCTAssertTrue(request.path.contains("tenantId=tenant-1"))
            XCTAssertEqual(request.headers["X-Nexo-Actor"], "actor-1")
            return payload
        }
        let loaded = try await repository.loadProjection(context: .init(tenantId: tenantId, actorId: actorId))
        XCTAssertEqual(loaded, value)
    }

    func testH20PrivacyAndAccessibilityRemainFailClosed() {
        let result = compose(projection())
        XCTAssertFalse(result.accessibilitySummary.isEmpty)
        XCTAssertTrue(result.sharedCapabilities.allSatisfy { !$0.accessibilityLabel.isEmpty })
        XCTAssertTrue(result.verticalContributions.isEmpty)
    }
}
