import Foundation

struct Business30RPGFCommercialImportAccessContext: Equatable {
    let tenantId: String
    let actorId: String
    let activeCapabilities: Set<String>
    let permissions: Set<String>
    let allowedImportIds: Set<String>
}

enum Business30RPGFCommercialImportAccessPolicy {
    static func canRead(_ importId: String, context: Business30RPGFCommercialImportAccessContext) -> Bool {
        context.activeCapabilities.contains("business.commercial-imports")
            && context.permissions.contains("imports.read")
            && context.allowedImportIds.contains(importId)
    }

    static func canReceive(_ importId: String, context: Business30RPGFCommercialImportAccessContext) -> Bool {
        canRead(importId, context: context) && context.permissions.contains("imports.receive")
    }

    static func canReviewLandedCost(_ importId: String, context: Business30RPGFCommercialImportAccessContext) -> Bool {
        canRead(importId, context: context) && context.permissions.contains("imports.landed-cost.read")
    }
}
