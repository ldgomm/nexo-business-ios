import Foundation

struct Business30RPGFProductionAccessContext: Equatable {
    let tenantId: String
    let actorId: String
    let activeCapabilities: Set<String>
    let permissions: Set<String>
    let allowedSiteIds: Set<String>
    let allowedOrderIds: Set<String>
}

enum Business30RPGFProductionAccessPolicy {
    static func canRead(_ order: Business30RPGFProductionOrderProjection, context: Business30RPGFProductionAccessContext) -> Bool {
        order.tenantId == context.tenantId
            && order.state.isKnown
            && context.activeCapabilities.contains("business.production")
            && context.permissions.contains("production.read")
            && context.allowedSiteIds.contains(order.siteId)
            && context.allowedOrderIds.contains(order.id)
    }

    static func canExecute(orderId: String, context: Business30RPGFProductionAccessContext) -> Bool {
        context.activeCapabilities.contains("business.production")
            && context.permissions.contains("production.execute")
            && context.allowedOrderIds.contains(orderId)
    }

    static func canReviewCost(orderId: String, context: Business30RPGFProductionAccessContext) -> Bool {
        context.permissions.contains("production.cost.read") && context.allowedOrderIds.contains(orderId)
    }
}
