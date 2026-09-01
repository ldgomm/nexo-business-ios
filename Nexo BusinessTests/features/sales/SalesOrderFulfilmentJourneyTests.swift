
import Foundation
import XCTest
@testable import Nexo_Business

final class SalesOrderFulfilmentJourneyTests: XCTestCase {
    private func decode(_ json: String) throws -> BusinessSalesOrderProjection {
        try JSONDecoder().decode(BusinessSalesOrderProjection.self, from: Data(json.utf8))
    }

    func testCanonicalOrderProjectionRetainsIdentityRevisionAndServerState() throws {
        let projection = try decode(#"{"salesOrder":{"id":"order-1","number":"SO-000001","revision":7,"status":"CONFIRMED"}}"#)
        XCTAssertEqual(projection.orderId, "order-1")
        XCTAssertEqual(projection.orderNumber, "SO-000001")
        XCTAssertEqual(projection.revision, "7")
        XCTAssertEqual(projection.state, .confirmed)
    }

    func testQuantityConversionSnapshotIsDecodedWithoutClientRecalculation() throws {
        let projection = try decode(#"{"salesOrder":{"id":"order-2","status":"RESERVED","quantitySnapshots":[{"salesOrderLineId":"line-1","requestedQuantity":"2","requestedUnitCode":"BOX","baseQuantity":"24","baseUnitCode":"UNIT","conversionFactor":"12","conversionSnapshotId":"snapshot-1"}]}}"#)
        let snapshot = try XCTUnwrap(projection.quantitySnapshots.first)
        XCTAssertEqual(snapshot.requestedValue, "2")
        XCTAssertEqual(snapshot.requestedUnit, "BOX")
        XCTAssertEqual(snapshot.baseValue, "24")
        XCTAssertEqual(snapshot.conversionFactor, "12")
    }

    func testReservationAndPartialFulfilmentRemainBackendOwned() throws {
        let projection = try decode(#"{"salesOrder":{"id":"order-3","status":"PARTIALLY_FULFILLED","reservations":[{"id":"reservation-1","status":"ACTIVE","reservedQuantity":"5","expiresAt":"2026-08-27T12:00:00Z"}],"fulfilments":[{"id":"fulfilment-1","status":"PARTIAL","fulfilledQuantity":"2","remainingQuantity":"3"}]}}"#)
        XCTAssertEqual(projection.state, .partiallyFulfilled)
        XCTAssertEqual(projection.reservations.first?.reservedQuantity, "5")
        XCTAssertEqual(projection.fulfilments.first?.fulfilledQuantity, "2")
        XCTAssertEqual(projection.fulfilments.first?.remainingQuantity, "3")
    }

    func testCompleteFulfilmentAndDeliveryHandoffAreExplicit() throws {
        let projection = try decode(#"{"salesOrder":{"id":"order-4","status":"FULFILLED","fulfilments":[{"id":"fulfilment-2","status":"COMPLETE","fulfilledQuantity":"5","remainingQuantity":"0"}],"deliveryHandoff":{"id":"handoff-1","status":"READY","reference":"DEL-42","proofState":"PENDING"}}}"#)
        XCTAssertEqual(projection.state, .fulfilled)
        XCTAssertEqual(projection.deliveryHandoff?.reference, "DEL-42")
        XCTAssertEqual(projection.deliveryHandoff?.proofState, "PENDING")
    }

    func testCancellationAndExpiryAreTerminalServerStates() {
        XCTAssertTrue(BusinessSalesOrderLifecycleState(rawValue: "CANCELLED").isTerminal)
        XCTAssertTrue(BusinessSalesOrderLifecycleState(rawValue: "EXPIRED").isTerminal)
        XCTAssertFalse(BusinessSalesOrderLifecycleState(rawValue: "CONFIRMED").isTerminal)
    }

    func testUnknownLifecycleFailsClosedAndStaysVisible() {
        let state = BusinessSalesOrderLifecycleState(rawValue: "FUTURE_SPLIT_READY")
        XCTAssertEqual(state, .unknown("FUTURE_SPLIT_READY"))
        XCTAssertTrue(state.isUnknown)
        XCTAssertTrue(BusinessSalesOrderStatusPresentation.title(for: state).contains("FUTURE_SPLIT_READY"))
    }

    func testGenericSalePayloadCannotMasqueradeAsCanonicalOrderProjection() {
        XCTAssertThrowsError(try decode(#"{"id":"sale-1","status":"confirmed"}"#))
    }

    func testRetryReusesOneRequestAndIdempotencyIdentity() {
        let first = BusinessSalesOrderCommandIdentity.make(prefix: "sales-order-confirm")
        let retry = first.reusedForRetry()
        XCTAssertEqual(first.requestId, retry.requestId)
        XCTAssertEqual(first.idempotencyKey.rawValue, retry.idempotencyKey.rawValue)
        XCTAssertEqual(first.requestId, first.idempotencyKey.rawValue)
    }

    func testSalesEntryFailsClosedWhenEffectivePermissionIsDenied() {
        let navigation = BusinessRoleCapabilityNavigation(
            availableDestinations: [.sales],
            effectivePermissions: []
        )
        XCTAssertFalse(navigation.allows(.sales))
    }

    func testSalesEntryRequiresBothCapabilityAndPermission() {
        let deniedByCapability = BusinessRoleCapabilityNavigation(
            availableDestinations: [],
            effectivePermissions: ["sales.create"]
        )
        let authorised = BusinessRoleCapabilityNavigation(
            availableDestinations: [.sales],
            effectivePermissions: ["sales.create"]
        )
        XCTAssertFalse(deniedByCapability.allows(.sales))
        XCTAssertTrue(authorised.allows(.sales))
    }
}
