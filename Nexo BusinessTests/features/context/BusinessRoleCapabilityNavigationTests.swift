
import XCTest
@testable import Nexo_Business

final class BusinessRoleCapabilityNavigationTests: XCTestCase {
    func testOwnerWildcardSeesAvailableSalesAndActorPendingScope() {
        let navigation = makeNavigation(available: [.sales], permissions: ["*"])
        XCTAssertEqual(navigation.orderedDestinations, [.sales])
        XCTAssertEqual(navigation.authorisedPendingScopes, [.sales])
    }

    func testSalesOperatorDoesNotReceiveCashFromAnUnrelatedPermission() {
        let navigation = makeNavigation(
            available: [.sales, .cash],
            permissions: ["sales.orders.view"]
        )
        XCTAssertTrue(navigation.allows(.sales))
        XCTAssertFalse(navigation.allows(.cash))
    }

    func testCashierDoesNotReceiveSalesFromAnUnrelatedPermission() {
        let navigation = makeNavigation(
            available: [.sales, .cash],
            permissions: ["cash.sessions.view"]
        )
        XCTAssertEqual(navigation.orderedDestinations, [.cash])
    }

    func testInventoryOperatorReceivesOnlyInventoryContribution() {
        let navigation = makeNavigation(
            available: [.sales, .cash, .inventory],
            permissions: ["inventory.stock.view"]
        )
        XCTAssertEqual(navigation.orderedDestinations, [.inventory])
    }

    func testInactiveCapabilityFailsClosedEvenWhenPermissionAllowsIt() {
        let navigation = makeNavigation(available: [], permissions: ["sales.orders.view"])
        XCTAssertFalse(navigation.allows(.sales))
    }

    func testDeniedPermissionFailsClosedEvenWhenCapabilityIsAvailable() {
        let navigation = makeNavigation(available: [.sales], permissions: [])
        XCTAssertFalse(navigation.allows(.sales))
    }

    func testUnknownCapabilityDoesNotCreateDestination() {
        let navigation = makeNavigation(
            available: [],
            permissions: ["*"],
            capabilityCodes: ["future.unknown"]
        )
        XCTAssertTrue(navigation.orderedDestinations.isEmpty)
    }

    func testApprovalsRequireCapabilityAndPermissionTogether() {
        let allowed = makeNavigation(
            available: [.approvals],
            permissions: ["workflow.approvals.view"],
            capabilityCodes: ["workflow.approvals"]
        )
        let missingCapability = makeNavigation(
            available: [.approvals],
            permissions: ["workflow.approvals.view"]
        )
        XCTAssertTrue(allowed.allows(.approvals))
        XCTAssertFalse(missingCapability.allows(.approvals))
        XCTAssertEqual(allowed.authorisedPendingScopes, [.approvals])
    }

    func testAbsentVerticalContributesNothing() {
        let navigation = makeNavigation(available: [], permissions: ["*"])
        XCTAssertTrue(navigation.verticalContributions.isEmpty)
    }

    func testVerticalRequiresActiveCapabilityAndExactPermission() {
        let vertical = BusinessRoleVerticalContribution(
            code: "services",
            requiredCapability: "service.work_orders",
            requiredPermission: "vertical.services.view"
        )
        let allowed = makeNavigation(
            available: [],
            permissions: ["vertical.services.view"],
            capabilityCodes: ["service.work_orders"],
            verticals: [vertical]
        )
        let denied = makeNavigation(
            available: [],
            permissions: ["vertical.other.view"],
            capabilityCodes: ["service.work_orders"],
            verticals: [vertical]
        )
        XCTAssertEqual(allowed.verticalContributions.map(\.code), ["services"])
        XCTAssertTrue(denied.verticalContributions.isEmpty)
    }

    func testNavigationOrderIsStableAndDestinationsAreUnique() {
        let navigation = makeNavigation(
            available: [.documents, .sales, .cash, .sales, .inventory],
            permissions: ["*"]
        )
        XCTAssertEqual(navigation.orderedDestinations, [.sales, .cash, .inventory, .documents])
        XCTAssertEqual(Set(navigation.orderedDestinations).count, navigation.orderedDestinations.count)
    }

    private func makeNavigation(
        available: Set<BusinessRoleCapabilityDestination>,
        permissions: Set<String>,
        capabilityCodes: Set<String> = [],
        verticals: [BusinessRoleVerticalContribution] = []
    ) -> BusinessRoleCapabilityNavigation {
        BusinessRoleCapabilityNavigation(
            availableDestinations: available,
            effectivePermissions: permissions,
            activeCapabilityCodes: capabilityCodes,
            activeVerticalContributions: verticals
        )
    }
}
