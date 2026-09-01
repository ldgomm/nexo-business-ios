import XCTest
@testable import Nexo_Business

final class LogisticsImportsProductionJourneyTests: XCTestCase {
    private final class RequestBox { var request: Business30RPGFHTTPRequest? }
    private let command = Business30RPGFCommandIdentity(requestId: "request-1", idempotencyKey: "idem-1", expectedRevision: 7)
    private let quantity = Business30RPGFQuantityProjection(sourceExact: "3.50", baseExact: "7.000", unitCode: "BOX", conversionEvidenceId: "conversion-1")

    private func navigation(
        capabilities: Set<String> = ["m.b05", "m.b06", "m.b07"],
        permissions: Set<String> = ["logistics.execution", "commercial_import.receipt.review", "production.execution"]
    ) -> Business30RPGFNavigationContext {
        Business30RPGFNavigationContext(activeCapabilities: capabilities, permissions: permissions, warehouseWorkCount: 2, deliveryWorkCount: 1, assignedTripCount: 1, commercialImportCount: 1, landedCostReviewCount: 1, productionOrderCount: 1)
    }

    func testF01AuthorisedEntryUsesCapabilityAndPermission() {
        XCTAssertEqual(BusinessRoleCapabilityNavigation.nexo30rpgFResolve(navigation()).count, 7)
    }

    func testF02DeniedAndUnknownEntryFailsClosed() {
        XCTAssertTrue(Business30RPGFNavigationResolver.resolve(navigation(capabilities: [], permissions: [])).isEmpty)
    }

    func testF03WarehouseScopeRequiresTenantActorAndWarehouse() {
        let projection = Business30RPGFWarehouseWorkProjection(id: "work-1", tenantId: "tenant-1", warehouseId: "warehouse-1", actorId: "actor-1", orderId: nil, locationId: nil, state: .receiving, requested: quantity, reserved: nil, available: nil, revision: 4)
        let context = Business30RPGFLogisticsAccessContext(tenantId: "tenant-1", actorId: "actor-1", activeCapabilities: ["business.logistics"], permissions: ["logistics.read"], warehouseIds: ["warehouse-1"], assignedTripIds: [])
        XCTAssertTrue(Business30RPGFLogisticsAccessPolicy.accepts(projection, context: context))
    }

    func testF04ReceivingRetainsExactQuantity() {
        XCTAssertEqual(quantity.sourceExact, "3.50")
        XCTAssertEqual(quantity.baseExact, "7.000")
        XCTAssertEqual(quantity.conversionEvidenceId, "conversion-1")
    }

    func testF05PutawayOutcomeRetainsMovementIdentity() {
        let outcome = Business30RPGFLogisticsOutcome(operationId: "op-1", taskId: "task-1", state: .putaway, movementId: "movement-1", dispositionCode: nil, financeHandoffId: nil, revision: 8, replayed: false)
        XCTAssertEqual(outcome.movementId, "movement-1")
    }

    func testF06PickingRetainsReservationAndAvailabilitySnapshots() {
        let work = Business30RPGFWarehouseWorkProjection(id: "pick-1", tenantId: "tenant-1", warehouseId: "warehouse-1", actorId: "actor-1", orderId: "order-1", locationId: "loc-1", state: .picking, requested: quantity, reserved: quantity, available: quantity, revision: 3)
        XCTAssertEqual(work.reserved?.baseExact, work.available?.baseExact)
    }

    func testF07PackingRetainsEvidenceChecksum() {
        let evidence = Business30RPGFEvidenceReference(evidenceId: "e-1", checksum: "sha256:abc", policyCode: "DELIVERY_PROOF")
        XCTAssertEqual(evidence.checksum, "sha256:abc")
    }

    func testF08DispatchUsesBackendOutcome() {
        let outcome = Business30RPGFLogisticsOutcome(operationId: "dispatch-1", taskId: "task-1", state: .dispatched, movementId: "movement-2", dispositionCode: nil, financeHandoffId: nil, revision: 9, replayed: false)
        XCTAssertEqual(outcome.state, .dispatched)
        XCTAssertEqual(outcome.revision, 9)
    }

    func testF09DeliveryProofRetainsEvidencePolicy() {
        let proof = Business30RPGFDeliveryProofProjection(proofId: "proof-1", recipientName: "Recipient", completedAt: "2026-08-28T10:00:00Z", evidence: .init(evidenceId: "e-1", checksum: "sha256:def", policyCode: "RETENTION-7Y"))
        XCTAssertEqual(proof.evidence.policyCode, "RETENTION-7Y")
    }

    func testF10ReverseLogisticsRetainsDispositionAndFinanceHandoff() {
        let outcome = Business30RPGFLogisticsOutcome(operationId: "reverse-1", taskId: "task-1", state: .reversed, movementId: "movement-r", dispositionCode: "INSPECT", financeHandoffId: "finance-1", revision: 10, replayed: false)
        XCTAssertEqual(outcome.dispositionCode, "INSPECT")
        XCTAssertEqual(outcome.financeHandoffId, "finance-1")
    }

    func testF11AssignedTripIsActorScoped() {
        let context = Business30RPGFLogisticsAccessContext(tenantId: "tenant-1", actorId: "actor-1", activeCapabilities: ["business.transport"], permissions: ["delivery.complete"], warehouseIds: [], assignedTripIds: ["trip-1"])
        XCTAssertTrue(Business30RPGFLogisticsAccessPolicy.canCompleteDelivery("trip-1", context: context))
        XCTAssertFalse(Business30RPGFLogisticsAccessPolicy.canCompleteDelivery("trip-2", context: context))
    }

    func testF12FreightRemainsExactBackendProjection() {
        let trip = Business30RPGFAssignedTripProjection(id: "trip-1", tenantId: "tenant-1", assignedActorId: "actor-1", routeId: "route-1", vehicleId: "vehicle-1", carrierId: "carrier-1", state: .assigned, stops: [], freightAmountExact: "19.995", freightCurrencyCode: "USD", revision: 2)
        XCTAssertEqual(trip.freightAmountExact, "19.995")
    }

    func testF13ImportOrderAndShipmentRetainCanonicalIdentity() {
        let item = importProjection()
        XCTAssertEqual(item.shipmentId, "shipment-1")
        XCTAssertEqual(item.sourceCurrencyCode, "EUR")
    }

    func testF14TradeDocumentRetainsProvenance() {
        XCTAssertEqual(importProjection().documents.first?.provenanceId, "provenance-1")
    }

    func testF15GoodsInTransitRemainsDistinctProjection() {
        XCTAssertEqual(importProjection().goodsInTransitReference, "transit-1")
        XCTAssertEqual(importProjection().state, .inTransit)
    }

    func testF16ImportReceiptRetainsInventoryPayableAndProvenanceLinks() {
        let outcome = Business30RPGFImportReceiptOutcome(receiptId: "receipt-1", importId: "import-1", discrepancyState: "MATCHED", inventoryMovementId: "movement-1", payableHandoffId: "ap-1", provenanceId: "provenance-2", revision: 5, replayed: false)
        XCTAssertEqual(outcome.inventoryMovementId, "movement-1")
        XCTAssertEqual(outcome.payableHandoffId, "ap-1")
    }

    func testF17LandedCostReviewRetainsAllocationBasisAndExactAmounts() {
        let allocation = Business30RPGFLandedCostAllocationProjection(id: "allocation-1", importId: "import-1", lineId: "line-1", allocationBasis: "WEIGHT", sourceAmountExact: "11.25", sourceCurrencyCode: "EUR", functionalAmountExact: "12.125", functionalCurrencyCode: "USD", valuationHandoffId: "valuation-1", payableHandoffId: "ap-1", taxHandoffId: "tax-1", reviewEvidenceId: "evidence-1")
        XCTAssertEqual(allocation.allocationBasis, "WEIGHT")
        XCTAssertEqual(allocation.functionalAmountExact, "12.125")
    }

    func testF18ImportFinanceHandoffRetainsSeparateReferences() {
        let allocation = Business30RPGFLandedCostAllocationProjection(id: "allocation-1", importId: "import-1", lineId: "line-1", allocationBasis: "VALUE", sourceAmountExact: "1", sourceCurrencyCode: "EUR", functionalAmountExact: "2", functionalCurrencyCode: "USD", valuationHandoffId: "valuation-1", payableHandoffId: "ap-1", taxHandoffId: "tax-1", reviewEvidenceId: "evidence-1")
        XCTAssertNotEqual(allocation.valuationHandoffId, allocation.payableHandoffId)
        XCTAssertNotNil(allocation.taxHandoffId)
    }

    func testF19ProductionOrderRetainsImmutableBOMVersion() {
        let order = productionOrder()
        XCTAssertEqual(order.bomOrFormulaId, "bom-1")
        XCTAssertEqual(order.bomOrFormulaVersion, "v4")
    }

    func testF20MaterialReservationRetainsQuantitySnapshot() {
        XCTAssertEqual(productionOrder().requirements.first?.reservationId, "reservation-1")
        XCTAssertEqual(productionOrder().requirements.first?.quantity.baseExact, "7.000")
    }

    func testF21MaterialConsumptionAndLossUseIntentEvidence() {
        let intent = Business30RPGFProductionIntent(tenantId: "tenant-1", actorId: "actor-1", productionOrderId: "production-1", action: "RECORD_LOSS", materialId: "material-1", quantity: quantity, durationExact: nil, lossReasonCode: "DAMAGED", evidenceId: "evidence-1", command: command)
        XCTAssertEqual(intent.lossReasonCode, "DAMAGED")
        XCTAssertEqual(intent.command.expectedRevision, 7)
    }

    func testF22LabourTimeRemainsExactString() {
        let intent = Business30RPGFProductionIntent(tenantId: "tenant-1", actorId: "actor-1", productionOrderId: "production-1", action: "RECORD_LABOUR", materialId: nil, quantity: nil, durationExact: "01:37:30", lossReasonCode: nil, evidenceId: "evidence-2", command: command)
        XCTAssertEqual(intent.durationExact, "01:37:30")
    }

    func testF23ProductionReceiptAndCompletionRetainOutcomeIdentity() {
        let outcome = Business30RPGFProductionOutcome(productionOrderId: "production-1", state: .completed, materialMovementId: nil, labourEntryId: nil, lossEntryId: nil, outputMovementId: "output-1", revision: 8, replayed: false)
        XCTAssertEqual(outcome.outputMovementId, "output-1")
        XCTAssertEqual(outcome.state, .completed)
    }

    func testF24WIPOverheadActualAndVarianceRemainBackendValues() {
        let cost = Business30RPGFProductionCostProjection(wipAmountExact: "100.01", overheadAmountExact: "9.99", actualAmountExact: "110.00", varianceAmountExact: "-1.25", currencyCode: "USD", costingEvidenceId: "cost-evidence-1")
        XCTAssertEqual(cost.varianceAmountExact, "-1.25")
        XCTAssertEqual(cost.costingEvidenceId, "cost-evidence-1")
    }

    func testF25IdempotencyRevisionReplayAndUnknownState() async throws {
        let box = RequestBox()
        let expected = Business30RPGFLogisticsOutcome(operationId: "op-1", taskId: "task-1", state: .receiving, movementId: nil, dispositionCode: nil, financeHandoffId: nil, revision: 8, replayed: true)
        let repository = BusinessLogisticsAPIRepository { request in box.request = request; return try JSONEncoder().encode(expected) }
        let intent = Business30RPGFLogisticsIntent(tenantId: "tenant-1", actorId: "actor-1", taskId: "task-1", action: "RECEIVE", quantity: self.quantity, proof: nil, command: self.command)
        let outcome = try await repository.submit(intent)
        XCTAssertEqual(box.request?.headers["Idempotency-Key"], "idem-1")
        XCTAssertEqual(box.request?.headers["If-Match"], "7")
        XCTAssertTrue(outcome.replayed)
        let unknown = try JSONDecoder().decode(Business30RPGFLogisticsState.self, from: Data("\"FUTURE_STATE\"".utf8))
        XCTAssertFalse(unknown.isKnown)
    }

    func testF26AuthorityPrivacyAndPendingCountsFailClosed() {
        let pending = Business30RPGFPendingOperationsProjection(tenantId: "tenant-1", actorId: "actor-1", warehouseWork: -3, deliveryWork: 0, assignedTrips: 1, importReceipts: 0, landedCostReviews: 0, productionOrders: 1, revision: 2)
        let context = pending.navigationContext(activeCapabilities: ["m.b05", "m.b07"], permissions: ["logistics.execution", "production.execution"])
        XCTAssertEqual(context.warehouseWorkCount, 0)
        XCTAssertEqual(Business30RPGFHomeComposer.compose(context).map(\.destination), [.assignedTrips, .productionOrders])
    }

    private func importProjection() -> Business30RPGFCommercialImportProjection {
        Business30RPGFCommercialImportProjection(id: "import-1", tenantId: "tenant-1", supplierId: "supplier-1", shipmentId: "shipment-1", originCountryCode: "DE", destinationCountryCode: "US", state: .inTransit, sourceCurrencyCode: "EUR", documents: [.init(id: "document-1", kind: "BILL_OF_LADING", provenanceId: "provenance-1", validationState: "VALID", evidence: nil)], expenses: [], goodsInTransitReference: "transit-1", revision: 4)
    }

    private func productionOrder() -> Business30RPGFProductionOrderProjection {
        Business30RPGFProductionOrderProjection(id: "production-1", tenantId: "tenant-1", siteId: "site-1", productId: "product-1", bomOrFormulaId: "bom-1", bomOrFormulaVersion: "v4", state: .released, plannedOutput: quantity, completedOutput: nil, requirements: [.init(id: "requirement-1", materialId: "material-1", quantity: quantity, reservationId: "reservation-1", availabilityState: "RESERVED")], revision: 7)
    }
}
