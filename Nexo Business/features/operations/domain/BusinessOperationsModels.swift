//
//  BusinessOperationsModels.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

enum BusinessOperationsModule: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case logistics = "business.logistics"
    case commercialImports = "business.commercial_imports"
    case production = "business.production"

    var title: String {
        switch self {
        case .logistics: return "Logística y transporte"
        case .commercialImports: return "Importaciones comerciales"
        case .production: return "Producción y costes"
        }
    }

    var systemImage: String {
        switch self {
        case .logistics: return "shippingbox.and.arrow.backward"
        case .commercialImports: return "globe.americas"
        case .production: return "gearshape.2"
        }
    }
}

enum BusinessOperationAction: String, Codable, Equatable, Sendable {
    case recordDelivery = "RECORD_DELIVERY"
    case allocateLandedCost = "ALLOCATE_LANDED_COST"
    case reserveMaterial = "RESERVE_MATERIAL"
    case recordMaterialIssue = "RECORD_MATERIAL_ISSUE"
    case recordFinishedGoods = "RECORD_FINISHED_GOODS"

    var title: String {
        switch self {
        case .recordDelivery: return "Confirmar entrega"
        case .allocateLandedCost: return "Distribuir coste"
        case .reserveMaterial: return "Reservar material"
        case .recordMaterialIssue: return "Registrar consumo"
        case .recordFinishedGoods: return "Registrar producción"
        }
    }
}

struct BusinessOperationsScope: Equatable, Sendable {
    let organizationId: String
    let branchId: String
    let activityId: String
}

struct BusinessOperationsSnapshot: Decodable, Equatable, Sendable {
    let organizationId: String
    let branchId: String
    let activityId: String
    let generatedAt: String
    let modules: [BusinessOperationsModule]
    let items: [BusinessOperationItem]
    let authoritativeSource: String
    let clientCalculationAllowed: Bool
}

struct BusinessOperationItem: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let module: BusinessOperationsModule
    let kind: String
    let title: String
    let reference: String
    let state: String
    let quantityExact: String?
    let baseQuantityExact: String?
    let unitCode: String?
    let amountExact: String?
    let secondaryAmountExact: String?
    let currencyCode: String?
    let revision: Int?
    let updatedAt: String
    let evidenceRequired: Bool
    let availableActions: [BusinessOperationAction]
    let commandPayload: [String: String]
}

struct BusinessOperationCommandRequest: Encodable, Equatable, Sendable {
    let action: BusinessOperationAction
    let resourceId: String
    let payload: [String: String]
}

struct BusinessOperationCommandOutcome: Decodable, Equatable, Sendable {
    let action: BusinessOperationAction
    let resourceId: String
    let state: String
    let effectId: String
    let effectCount: Int
    let idempotencyReplayed: Bool
    let correlationId: String?
    let authoritativeSource: String
}

struct BusinessOperationsAccessContext: Equatable, Sendable {
    let activeModules: Set<String>
    let effectivePermissions: Set<String>
}

enum BusinessOperationsAccessPolicy {
    static func visibleModules(_ context: BusinessOperationsAccessContext) -> [BusinessOperationsModule] {
        BusinessOperationsModule.allCases.filter { module in
            context.activeModules.contains(module.rawValue) && canRead(module, permissions: context.effectivePermissions)
        }
    }

    static func canExecute(
        _ action: BusinessOperationAction,
        module: BusinessOperationsModule,
        context: BusinessOperationsAccessContext
    ) -> Bool {
        guard visibleModules(context).contains(module) else { return false }
        if context.effectivePermissions.contains("*") || context.effectivePermissions.contains("business.full_access") {
            return true
        }
        let accepted: Set<String>
        switch action {
        case .recordDelivery:
            accepted = ["logistics.execute", "delivery.complete"]
        case .allocateLandedCost:
            accepted = ["commercial_import.execute", "imports.manage"]
        case .reserveMaterial, .recordMaterialIssue, .recordFinishedGoods:
            accepted = ["production.execute", "production.manage"]
        }
        return !accepted.isDisjoint(with: context.effectivePermissions)
    }

    private static func canRead(_ module: BusinessOperationsModule, permissions: Set<String>) -> Bool {
        if permissions.contains("*") || permissions.contains("business.full_access") { return true }
        let accepted: Set<String>
        switch module {
        case .logistics:
            accepted = ["logistics.read", "logistics.operations.read"]
        case .commercialImports:
            accepted = ["commercial_import.read", "imports.read"]
        case .production:
            accepted = ["production.read", "production.operations.read"]
        }
        return !accepted.isDisjoint(with: permissions)
    }
}

enum BusinessOperationsContextResolver {
    static func access(_ context: BusinessContextResponse) -> BusinessOperationsAccessContext {
        var modules = Set(context.activeModules.map(\.rawValue))
        modules.formUnion(context.verticals.capabilities)
        context.verticals.activeVerticals.forEach { modules.formUnion($0.capabilities) }
        return BusinessOperationsAccessContext(
            activeModules: modules,
            effectivePermissions: context.effectivePermissions
        )
    }

    static func hasVisibleModule(_ context: BusinessContextResponse) -> Bool {
        !BusinessOperationsAccessPolicy.visibleModules(access(context)).isEmpty
    }
}
