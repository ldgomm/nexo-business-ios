//
//  ModuleGate.swift
//  Nexo Business
//
//  Created by José Ruiz on 2/6/26.
//

import Foundation

struct ModuleGate: Equatable, Sendable {
    private let activeModules: Set<ModuleCode>

    init(activeModules: Set<ModuleCode>) {
        self.activeModules = activeModules
    }

    func allows(_ module: ModuleCode) -> Bool {
        activeModules.contains(module)
    }
}

struct BusinessNavigationComposition: Equatable, Sendable {
    private let moduleGate: ModuleGate
    private let capabilityGate: BusinessCapabilityGate

    init(moduleGate: ModuleGate, capabilityGate: BusinessCapabilityGate) {
        self.moduleGate = moduleGate
        self.capabilityGate = capabilityGate
    }

    var showsSales: Bool {
        moduleGate.allows(.coreSales) && capabilityGate.canAccessSales
    }

    var showsToday: Bool {
        (moduleGate.allows(.coreReports) && capabilityGate.canAccessReports)
            || (moduleGate.allows(.coreSales) && capabilityGate.canViewSales)
            || (moduleGate.allows(.coreCash) && capabilityGate.canViewCash)
            || (moduleGate.allows(.coreReceivables) && capabilityGate.canViewReceivables)
            || (moduleGate.allows(.coreDocuments) && capabilityGate.canViewDocuments)
    }

    var showsCash: Bool {
        moduleGate.allows(.coreCash) && capabilityGate.canAccessCash
    }

    var showsHistory: Bool {
        (moduleGate.allows(.coreSales) && capabilityGate.canViewSales)
            || (moduleGate.allows(.coreReports) && capabilityGate.canViewSalesReports)
            || ((moduleGate.allows(.coreSales) || moduleGate.allows(.coreReports)) && capabilityGate.canAccessVerifiedSalesHistory)
    }

    var showsCustomers: Bool {
        moduleGate.allows(.coreCustomers) && capabilityGate.canAccessCustomers
    }

    var showsCatalog: Bool {
        moduleGate.allows(.coreCatalog) && capabilityGate.canAccessCatalog
    }

    var showsReceivables: Bool {
        moduleGate.allows(.coreReceivables) && capabilityGate.canAccessReceivables
    }

    var showsInventory: Bool {
        moduleGate.allows(.coreInventoryBasic) && capabilityGate.canAccessInventory
    }

    var showsDocuments: Bool {
        moduleGate.allows(.coreDocuments) && capabilityGate.canAccessDocuments
    }

    var showsReports: Bool {
        moduleGate.allows(.coreReports) && capabilityGate.canAccessReports
    }
}

struct PermissionGate: Equatable, Sendable {
    private let effectivePermissions: Set<String>

    init(effectivePermissions: Set<String>) {
        self.effectivePermissions = effectivePermissions
    }

    func allows(_ permission: String) -> Bool {
        let normalized = permission.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return false }
        return effectivePermissions.contains("*") || effectivePermissions.contains(normalized)
    }

    func allowsAny(_ permissions: [String]) -> Bool {
        permissions.contains { allows($0) }
    }
}

struct BusinessCapabilityGate: Equatable, Sendable {
    private let capabilities: BusinessCapabilities

    private let verifiedSalesRead: Bool
    private let verifiedCashRead: Bool
    private let verifiedReceivablesRead: Bool
    private let verifiedCatalogRead: Bool
    private let verifiedDocumentsRead: Bool

    init(capabilities: BusinessCapabilities, verifiedSalesRead: Bool = false, verifiedCashRead: Bool = false, verifiedReceivablesRead: Bool = false, verifiedCatalogRead: Bool = false, verifiedDocumentsRead: Bool = false) {
        self.capabilities = capabilities
        self.verifiedSalesRead = verifiedSalesRead
        self.verifiedCashRead = verifiedCashRead
        self.verifiedReceivablesRead = verifiedReceivablesRead
        self.verifiedCatalogRead = verifiedCatalogRead
        self.verifiedDocumentsRead = verifiedDocumentsRead
    }

    var canAccessVerifiedSalesHistory: Bool { verifiedSalesRead }

    var canAccessSales: Bool {
        capabilities.sales.canCreate ||
        capabilities.sales.canPreview ||
        capabilities.sales.canConfirm
    }

    var canViewSales: Bool {
        capabilities.sales.canView
    }

    var canAccessToday: Bool {
        capabilities.reports.canViewToday ||
        capabilities.reports.canViewDashboard ||
        capabilities.reports.canViewSales ||
        capabilities.reports.canViewCash ||
        capabilities.reports.canViewDocuments ||
        capabilities.sales.canView ||
        capabilities.cash.canViewCurrent ||
        capabilities.receivables.canView ||
        capabilities.documents.canView
    }

    var canAccessCash: Bool {
        verifiedCashRead || capabilities.cash.canViewHistory || capabilities.cash.canViewCurrent ||
        capabilities.cash.canOpen ||
        capabilities.cash.canClose ||
        capabilities.cash.canRegisterInflow ||
        capabilities.cash.canRegisterOutflow ||
        capabilities.cash.canAdjust
    }

    var canViewCash: Bool {
        capabilities.cash.canViewCurrent
    }

    var canAccessHistory: Bool {
        capabilities.sales.canView || capabilities.reports.canViewSales || verifiedSalesRead
    }

    var canViewSalesReports: Bool {
        capabilities.reports.canViewSales
    }

    var canAccessReports: Bool {
        capabilities.reports.canViewDashboard ||
        capabilities.reports.canViewToday ||
        capabilities.reports.canViewSales ||
        capabilities.reports.canViewCash ||
        capabilities.reports.canViewTax ||
        capabilities.reports.canViewDocuments
    }

    var canAccessCustomers: Bool {
        capabilities.customers.canView || capabilities.customers.canCreate || capabilities.customers.canUpdate
    }

    var canAccessCatalog: Bool {
        verifiedCatalogRead || capabilities.catalog.canView
    }

    var canAccessReceivables: Bool {
        verifiedReceivablesRead || capabilities.receivables.canView ||
        capabilities.receivables.canCreate ||
        capabilities.receivables.canRegisterPayment ||
        capabilities.receivables.canCollect
    }

    var canViewReceivables: Bool {
        capabilities.receivables.canView
    }

    var canAccessInventory: Bool {
        capabilities.inventory.canView || capabilities.inventory.canViewMovements || capabilities.inventory.canAdjust
    }

    var canAccessDocuments: Bool {
        verifiedDocumentsRead || capabilities.documents.canView ||
        capabilities.documents.canGenerateInternalTicket ||
        capabilities.documents.canRegisterPhysicalSaleNote ||
        capabilities.documents.canIssueElectronicInvoice ||
        capabilities.documents.canDownloadPdf ||
        capabilities.documents.canDownloadXml
    }

    var canViewDocuments: Bool {
        capabilities.documents.canView
    }
}
