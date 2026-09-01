import Foundation

struct Business30RPGFLogisticsAccessContext: Equatable {
    let tenantId: String
    let actorId: String
    let activeCapabilities: Set<String>
    let permissions: Set<String>
    let warehouseIds: Set<String>
    let assignedTripIds: Set<String>
}

enum Business30RPGFLogisticsAccessPolicy {
    static func canReadWarehouse(_ warehouseId: String, context: Business30RPGFLogisticsAccessContext) -> Bool {
        context.activeCapabilities.contains("business.logistics")
            && context.permissions.contains("logistics.read")
            && context.warehouseIds.contains(warehouseId)
    }

    static func canExecuteWarehouse(_ warehouseId: String, context: Business30RPGFLogisticsAccessContext) -> Bool {
        canReadWarehouse(warehouseId, context: context)
            && context.permissions.contains("logistics.execute")
    }

    static func canCompleteDelivery(_ tripId: String, context: Business30RPGFLogisticsAccessContext) -> Bool {
        context.activeCapabilities.contains("business.transport")
            && context.permissions.contains("delivery.complete")
            && context.assignedTripIds.contains(tripId)
    }

    static func accepts(_ projection: Business30RPGFWarehouseWorkProjection, context: Business30RPGFLogisticsAccessContext) -> Bool {
        projection.tenantId == context.tenantId
            && projection.state.isKnown
            && canReadWarehouse(projection.warehouseId, context: context)
            && (projection.actorId == nil || projection.actorId == context.actorId)
    }
}
