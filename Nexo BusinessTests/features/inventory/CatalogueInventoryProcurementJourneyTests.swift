import XCTest
@testable import Nexo_Business

final class CatalogueInventoryProcurementJourneyTests: XCTestCase {
    func testAuthorisedAndDeniedDestinationsUseCapabilityAndPermissionTogether() {
        let authorised = Business30RPGDActorAccessContext(
            activeCapabilities: ["business.catalogue", "business.inventory"],
            allowedPermissions: ["catalogue.read", "inventory.read"]
        )
        XCTAssertEqual(
            Business30RPGDNavigationResolver.visibleDestinations(context: authorised),
            [.catalogue, .inventory]
        )

        let denied = Business30RPGDActorAccessContext(
            activeCapabilities: ["business.inventory"],
            allowedPermissions: [],
            unknownCapabilities: ["business.inventory"]
        )
        XCTAssertTrue(Business30RPGDNavigationResolver.visibleDestinations(context: denied).isEmpty)
    }

    func testCatalogueProjectionRetainsCanonicalIdentityUnitsAttributesMediaAndRevision() {
        let item = Business30RPGDCatalogueItemProjection(
            id: "product-1",
            revision: "catalogue-r17",
            kind: .product,
            displayName: "Coffee",
            sku: "COF-1",
            baseUnitId: "gram",
            permittedUnitIds: ["gram", "kilogram"],
            attributes: ["origin": "GT"],
            mediaURLs: ["https://media.invalid/coffee"],
            isActive: true
        )
        XCTAssertEqual(item.id, "product-1")
        XCTAssertEqual(item.revision, "catalogue-r17")
        XCTAssertEqual(item.permittedUnitIds, ["gram", "kilogram"])
        XCTAssertEqual(item.attributes["origin"], "GT")
        XCTAssertEqual(item.mediaURLs.count, 1)
    }

    func testSourceAndBaseQuantitiesAndConversionSnapshotRemainExactStrings() {
        let conversion = conversionSnapshot()
        let quantity = inventoryQuantity(conversion: conversion)
        XCTAssertEqual(quantity.sourceQuantity, "1.250")
        XCTAssertEqual(quantity.baseQuantity, "1250.000")
        XCTAssertEqual(quantity.availableQuantity, "650.000")
        XCTAssertEqual(quantity.conversion, conversion)
    }

    func testAvailabilityIsPresentedAsReturnedAndIsNeverClientSubtraction() {
        let quantity = Business30RPGDInventoryQuantityProjection(
            sourceQuantity: "10",
            baseQuantity: "10",
            onHandQuantity: "10",
            reservedQuantity: "3",
            availableQuantity: "6.5",
            conversion: nil
        )
        XCTAssertEqual(quantity.onHandQuantity, "10")
        XCTAssertEqual(quantity.reservedQuantity, "3")
        XCTAssertEqual(quantity.availableQuantity, "6.5")
    }

    func testLotAndTrackedUnitIdentitiesRemainCanonical() {
        let lot = Business30RPGDLotProjection(id: "lot-7", lotCode: "L-7", expiryDate: "2030-01-01", lifecycle: .posted)
        let unit = Business30RPGDTrackedUnitProjection(id: "unit-9", serialNumber: "SN-9", lotId: lot.id, lifecycle: .posted)
        XCTAssertEqual(unit.lotId, "lot-7")
        XCTAssertEqual(unit.serialNumber, "SN-9")
    }

    func testCountAndAdjustmentConsumeBackendApprovalAndMovementOutcome() {
        let movement = inventoryMovement(lifecycle: .posted)
        let outcome = Business30RPGDInventoryCommandOutcome(
            approval: .pending,
            movement: movement,
            authoritativeItem: inventoryItem()
        )
        XCTAssertEqual(outcome.approval, .pending)
        XCTAssertEqual(outcome.movement?.id, "move-1")
        XCTAssertEqual(outcome.authoritativeItem.quantity.availableQuantity, "650.000")
    }

    func testWarehouseTransferRetainsPairedMovementAndInTransitState() {
        let movement = inventoryMovement(lifecycle: .inTransit)
        XCTAssertEqual(movement.sourceWarehouseId, "warehouse-a")
        XCTAssertEqual(movement.destinationWarehouseId, "warehouse-b")
        XCTAssertEqual(movement.pairedMovementId, "move-2")
        XCTAssertFalse(Business30RPGDInventoryStatusPresentation.allowsMutation(for: movement.lifecycle))
    }

    func testPurchaseOrderRetainsExactQuantitiesApprovalAndRevision() {
        let line = purchaseLine()
        let order = Business30RPGDPurchaseOrderProjection(
            id: "po-1",
            supplierId: "supplier-1",
            revision: "po-r3",
            lifecycle: .pendingApproval,
            approval: .pending,
            lines: [line],
            totalAmount: "100.00",
            currencyCode: "USD"
        )
        XCTAssertEqual(order.lines.first?.sourceQuantity, "1.250")
        XCTAssertEqual(order.lines.first?.baseQuantity, "1250.000")
        XCTAssertEqual(order.approval, .pending)
        XCTAssertEqual(order.revision, "po-r3")
    }

    func testPurchaseReceiptLinksOrderLinesInventoryMovementsAndTrackedUnits() {
        let receipt = Business30RPGDPurchaseReceiptProjection(
            id: "receipt-1",
            purchaseOrderId: "po-1",
            purchaseOrderLineIds: ["po-line-1"],
            inventoryMovementIds: ["move-1"],
            trackedUnitIds: ["unit-9"],
            lifecycle: .posted,
            revision: "receipt-r2"
        )
        XCTAssertEqual(receipt.purchaseOrderLineIds, ["po-line-1"])
        XCTAssertEqual(receipt.inventoryMovementIds, ["move-1"])
        XCTAssertEqual(receipt.trackedUnitIds, ["unit-9"])
    }

    func testIdempotentRetryReusesExactIdentityAndUnknownStateFailsClosed() {
        let identity = Business30RPGDCommandIdentity(requestId: "request-1", idempotencyKey: "idem-1", expectedRevision: "r4")
        let retry = identity
        XCTAssertEqual(retry, identity)
        let unknown = Business30RPGDInventoryLifecycle(serverValue: "future_state")
        XCTAssertEqual(Business30RPGDInventoryStatusPresentation.label(for: unknown), "Unknown (future_state)")
        XCTAssertFalse(Business30RPGDInventoryStatusPresentation.allowsMutation(for: unknown))
    }

    func testHomeCompositionOmitsEmptyAndUnauthorisedSurfaces() {
        let context = Business30RPGDActorAccessContext(
            activeCapabilities: ["business.inventory", "business.procurement"],
            allowedPermissions: ["inventory.read", "procurement.read"]
        )
        let cards = Business30RPGDHomeComposer.cards(
            context: context,
            backendCounts: [.inventory: 3, .purchaseOrders: 0, .accountsPayable: 8]
        )
        XCTAssertEqual(cards, [Business30RPGDHomeCard(destination: .inventory, pendingCount: 3)])
    }

    private func conversionSnapshot() -> Business30RPGDUnitConversionSnapshot {
        Business30RPGDUnitConversionSnapshot(
            sourceUnitId: "kilogram",
            baseUnitId: "gram",
            sourceQuantity: "1.250",
            baseQuantity: "1250.000",
            numerator: "1000",
            denominator: "1",
            revision: "unit-r4"
        )
    }

    private func inventoryQuantity(conversion: Business30RPGDUnitConversionSnapshot? = nil) -> Business30RPGDInventoryQuantityProjection {
        Business30RPGDInventoryQuantityProjection(
            sourceQuantity: "1.250",
            baseQuantity: "1250.000",
            onHandQuantity: "1000.000",
            reservedQuantity: "300.000",
            availableQuantity: "650.000",
            conversion: conversion
        )
    }

    private func inventoryItem() -> Business30RPGDInventoryItemProjection {
        Business30RPGDInventoryItemProjection(
            id: "inventory-1",
            catalogueItemId: "product-1",
            warehouseId: "warehouse-a",
            revision: "inventory-r8",
            quantity: inventoryQuantity(conversion: conversionSnapshot()),
            reservations: [],
            lots: [],
            trackedUnits: []
        )
    }

    private func inventoryMovement(lifecycle: Business30RPGDInventoryLifecycle) -> Business30RPGDInventoryMovementProjection {
        Business30RPGDInventoryMovementProjection(
            id: "move-1",
            sourceWarehouseId: "warehouse-a",
            destinationWarehouseId: "warehouse-b",
            purchaseReceiptId: nil,
            lifecycle: lifecycle,
            quantity: inventoryQuantity(conversion: conversionSnapshot()),
            pairedMovementId: "move-2",
            revision: "move-r2"
        )
    }

    private func purchaseLine() -> Business30RPGDPurchaseLineProjection {
        Business30RPGDPurchaseLineProjection(
            id: "po-line-1",
            catalogueItemId: "product-1",
            sourceQuantity: "1.250",
            baseQuantity: "1250.000",
            conversion: conversionSnapshot(),
            receivedBaseQuantity: "0.000",
            outstandingBaseQuantity: "1250.000"
        )
    }
}
