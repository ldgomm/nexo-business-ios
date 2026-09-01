
import XCTest
@testable import Nexo_Business

final class BusinessRoleCapabilityHomeContractTests: XCTestCase {
    func testLoadedPendingWorkIsLimitedToAuthorisedActorScopes() {
        let navigation = BusinessRoleCapabilityNavigation(
            availableDestinations: [.sales, .receivables, .documents],
            effectivePermissions: ["sales.orders.view"]
        )
        let model = BusinessRoleCapabilityHomeModel(
            navigation: navigation,
            pendingState: .loaded([
                BusinessRolePendingItem(scope: .documents, count: 7),
                BusinessRolePendingItem(scope: .sales, count: 2),
                BusinessRolePendingItem(scope: .receivables, count: 4)
            ])
        )
        XCTAssertEqual(model.pendingState, .loaded([BusinessRolePendingItem(scope: .sales, count: 2)]))
    }

    func testZeroAndNegativePendingCountsDoNotLeakRows() {
        let navigation = BusinessRoleCapabilityNavigation(
            availableDestinations: [.sales],
            effectivePermissions: ["sales.orders.view"]
        )
        let model = BusinessRoleCapabilityHomeModel(
            navigation: navigation,
            pendingState: .loaded([
                BusinessRolePendingItem(scope: .sales, count: 0),
                BusinessRolePendingItem(scope: .sales, count: -3)
            ])
        )
        XCTAssertEqual(model.pendingState, .loaded([]))
    }

    func testPendingFailureIsExplicitAndDoesNotInventTotals() {
        let navigation = BusinessRoleCapabilityNavigation(
            availableDestinations: [.sales],
            effectivePermissions: ["sales.orders.view"]
        )
        let model = BusinessRoleCapabilityHomeModel(
            navigation: navigation,
            pendingState: .failed("Backend pending queue unavailable")
        )
        XCTAssertEqual(model.pendingState, .failed("Backend pending queue unavailable"))
    }

    func testBlankFailureStillProducesRecoverableExplicitState() {
        let navigation = BusinessRoleCapabilityNavigation(
            availableDestinations: [],
            effectivePermissions: []
        )
        let model = BusinessRoleCapabilityHomeModel(
            navigation: navigation,
            pendingState: .failed("  ")
        )
        XCTAssertEqual(model.pendingState, .failed("Pending work is temporarily unavailable."))
    }

    func testAbsentVerticalProducesNoMenuQueueKpiOrPlaceholderContribution() {
        let navigation = BusinessRoleCapabilityNavigation(
            availableDestinations: [],
            effectivePermissions: ["*"]
        )
        let model = BusinessRoleCapabilityHomeModel(navigation: navigation, pendingState: .loaded([]))
        XCTAssertTrue(model.destinations.isEmpty)
        XCTAssertTrue(model.verticalContributions.isEmpty)
        XCTAssertEqual(model.pendingState, .loaded([]))
    }

    func testPendingProjectionFiltersAndOrdersActorRelevantScopes() {
        let state = BusinessHomeViewModel.roleCapabilityPendingState(
            isLoading: false,
            failureMessage: nil,
            counts: [.documents: 1, .sales: 3, .approvals: 9],
            authorisedScopes: [.sales, .documents]
        )
        XCTAssertEqual(
            state,
            .loaded([
                BusinessRolePendingItem(scope: .sales, count: 3),
                BusinessRolePendingItem(scope: .documents, count: 1)
            ])
        )
    }
}
