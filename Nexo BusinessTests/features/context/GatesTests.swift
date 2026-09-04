//
//  GatesTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 11/6/26.
//

import XCTest
@testable import Nexo_Business

class GatesTests: XCTestCase {
    func testModuleGateAllowsOnlyActiveModules() {
        let gate = ModuleGate(activeModules: [.coreSales])

        XCTAssertTrue(gate.allows(.coreSales))
        XCTAssertFalse(gate.allows(.coreCash))
    }

    func testPermissionGateAllowsOnlyEffectivePermissions() {
        let gate = PermissionGate(
            effectivePermissions: ["business.sales.create"]
        )

        XCTAssertTrue(gate.allows("business.sales.create"))
        XCTAssertFalse(gate.allows("cash.close"))
    }

    func testPermissionGateAllowsWildcard() {
        let gate = PermissionGate(effectivePermissions: ["*"])

        XCTAssertTrue(gate.allows("cash.session.open"))
        XCTAssertTrue(gate.allows("payments.collect"))
    }

    func testCapabilityGateUsesBusinessCapabilities() {
        let gate = BusinessCapabilityGate(
            capabilities: BusinessCapabilities(
                sales: SalesCapabilities(canView: true, canCreate: true),
                cash: CashCapabilities(canOpen: true),
                payments: PaymentCapabilities(),
                receivables: ReceivableCapabilities(),
                documents: DocumentCapabilities(),
                reports: ReportCapabilities(),
                catalog: CatalogCapabilities(),
                customers: CustomerCapabilities(),
                inventory: InventoryCapabilities()
            )
        )

        XCTAssertTrue(gate.canAccessSales)
        XCTAssertTrue(gate.canAccessCash)
        XCTAssertFalse(gate.canAccessInventory)
    }

    func testNavigationCompositionOmitsCapabilitiesWhoseModulesAreAbsent() {
        let capabilityGate = BusinessCapabilityGate(
            capabilities: BusinessCapabilities(
                sales: SalesCapabilities(canView: true, canCreate: true),
                cash: CashCapabilities(canViewCurrent: true, canOpen: true),
                receivables: ReceivableCapabilities(canView: true),
                documents: DocumentCapabilities(canView: true),
                reports: ReportCapabilities(canViewToday: true),
                catalog: CatalogCapabilities(canView: true),
                customers: CustomerCapabilities(canView: true),
                inventory: InventoryCapabilities(canView: true)
            )
        )
        let composition = BusinessNavigationComposition(
            moduleGate: ModuleGate(activeModules: []),
            capabilityGate: capabilityGate
        )

        XCTAssertFalse(composition.showsSales)
        XCTAssertFalse(composition.showsToday)
        XCTAssertFalse(composition.showsCash)
        XCTAssertFalse(composition.showsHistory)
        XCTAssertFalse(composition.showsCustomers)
        XCTAssertFalse(composition.showsCatalog)
        XCTAssertFalse(composition.showsReceivables)
        XCTAssertFalse(composition.showsInventory)
        XCTAssertFalse(composition.showsDocuments)
        XCTAssertFalse(composition.showsReports)
    }

    func testNavigationCompositionRequiresBothModuleAndAuthorisedCapability() {
        let capabilityGate = BusinessCapabilityGate(
            capabilities: BusinessCapabilities(
                sales: SalesCapabilities(canView: true, canCreate: true),
                cash: CashCapabilities(canViewCurrent: true),
                receivables: ReceivableCapabilities(canView: true),
                documents: DocumentCapabilities(canView: true),
                reports: ReportCapabilities(canViewToday: true),
                catalog: CatalogCapabilities(canView: true),
                customers: CustomerCapabilities(canView: true),
                inventory: InventoryCapabilities(canView: true)
            )
        )
        let composition = BusinessNavigationComposition(
            moduleGate: ModuleGate(
                activeModules: [
                    .coreSales,
                    .coreCash,
                    .coreReceivables,
                    .coreDocuments,
                    .coreReports,
                    .coreCatalog,
                    .coreCustomers,
                    .coreInventoryBasic
                ]
            ),
            capabilityGate: capabilityGate
        )

        XCTAssertTrue(composition.showsSales)
        XCTAssertTrue(composition.showsToday)
        XCTAssertTrue(composition.showsCash)
        XCTAssertTrue(composition.showsHistory)
        XCTAssertTrue(composition.showsCustomers)
        XCTAssertTrue(composition.showsCatalog)
        XCTAssertTrue(composition.showsReceivables)
        XCTAssertTrue(composition.showsInventory)
        XCTAssertTrue(composition.showsDocuments)
        XCTAssertTrue(composition.showsReports)
    }

    func testNavigationCompositionAllowsReportBackedHistoryWithoutSalesModule() {
        let composition = BusinessNavigationComposition(
            moduleGate: ModuleGate(activeModules: [.coreReports]),
            capabilityGate: BusinessCapabilityGate(
                capabilities: BusinessCapabilities(
                    reports: ReportCapabilities(canViewSales: true)
                )
            )
        )

        XCTAssertFalse(composition.showsSales)
        XCTAssertTrue(composition.showsToday)
        XCTAssertTrue(composition.showsHistory)
        XCTAssertTrue(composition.showsReports)
    }

    func testNavigationCompositionHidesActiveModuleWhenCapabilityIsDenied() {
        let composition = BusinessNavigationComposition(
            moduleGate: ModuleGate(activeModules: [.coreSales, .coreCash, .coreReports]),
            capabilityGate: BusinessCapabilityGate(capabilities: BusinessCapabilities())
        )

        XCTAssertFalse(composition.showsSales)
        XCTAssertFalse(composition.showsToday)
        XCTAssertFalse(composition.showsCash)
        XCTAssertFalse(composition.showsHistory)
        XCTAssertFalse(composition.showsCustomers)
        XCTAssertFalse(composition.showsCatalog)
        XCTAssertFalse(composition.showsReceivables)
        XCTAssertFalse(composition.showsInventory)
        XCTAssertFalse(composition.showsDocuments)
        XCTAssertFalse(composition.showsReports)
    }

    func testNavigationCompositionDoesNotCrossMatchUnrelatedModuleAndCapability() {
        let composition = BusinessNavigationComposition(
            moduleGate: ModuleGate(activeModules: [.coreDocuments, .coreSales]),
            capabilityGate: BusinessCapabilityGate(
                capabilities: BusinessCapabilities(
                    reports: ReportCapabilities(canViewSales: true)
                )
            )
        )

        XCTAssertFalse(composition.showsToday)
        XCTAssertFalse(composition.showsHistory)
        XCTAssertFalse(composition.showsDocuments)
        XCTAssertFalse(composition.showsReports)
    }
}
