//
//  BusinessView.swift
//  Nexo Business
//
//  Created by José Ruiz on 2/6/26.
//
import SwiftUI
import Foundation
import Observation

struct BusinessView: View {
    private let context: BusinessContextResponse
    private let operationalSelection: BusinessOperationalSelection
    private let container: AppContainer
    private let onRefresh: () -> Void
    private let onChangeOrganization: () -> Void
    private let onChangeOperation: () -> Void
    private let onLogout: () -> Void

    @State private var isLogoutConfirmationPresented = false
    private let surfaceIsActive: () -> Bool
    private var businessSurfaceIsActive: Bool { surfaceIsActive() }

    init(
        context: BusinessContextResponse,
        operationalSelection: BusinessOperationalSelection,
        container: AppContainer,
        isSurfaceActive: @escaping () -> Bool,
        onRefresh: @escaping () -> Void = {},
        onChangeOrganization: @escaping () -> Void = {},
        onChangeOperation: @escaping () -> Void = {},
        onLogout: @escaping () -> Void = {}
    ) {
        self.context = context
        self.operationalSelection = operationalSelection
        self.container = container
        self.surfaceIsActive = isSurfaceActive
        self.onRefresh = onRefresh
        self.onChangeOrganization = onChangeOrganization
        self.onChangeOperation = onChangeOperation
        self.onLogout = onLogout

    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    operationHero
                    if hasDailyOperationContribution {
                        dailyOperationCard
                    }
                    if hasCommercialContribution {
                        toolsCard
                    }
                    if procurementAccessPolicy.canEnterProcurement || context.hasVerifiedPayablesRead(for: branchId) || context.hasVerifiedPurchaseReceiptsRead(for: branchId) || context.hasVerifiedSupplierDocumentsRead(for: branchId) || context.hasVerifiedPurchaseOrdersRead(for: branchId) || context.hasVerifiedSupplierPaymentsRead(for: branchId) {
                        procurementCard
                    }
                    if BusinessWorkforcePayrollContextResolver.hasVisibleDestination(context) {
                        workforcePayrollCard
                    }
                    if BusinessOperationsContextResolver.hasVisibleModule(context)
                        || BusinessFoundationOperationsContextResolver.hasVisibleModule(
                            context,
                            operationalSelection: operationalSelection
                        ) {
                        sharedOperationsCard
                    }
                    if canAccessFinanceControl {
                        financeControlCard
                    }
                    if hasReportingContribution {
                        reportingCard
                    }
                    contextCard
                    businessCard
                    accountCard
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 11)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Centro del Negocio")
            .toolbar {
                commonToolbar
            }
        }
        .id(context.capabilityCompositionCacheKey)
        .accessibilityIdentifier(context.resolvedCapabilityComposition.accessibilityIdentifier)
        .confirmationDialog(
            "¿Cerrar sesión?",
            isPresented: $isLogoutConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("Cerrar sesión", role: .destructive) {
                onLogout()
            }

            Button("Cancelar", role: .cancel) { }
        } message: {
            Text("Saldrás de este dispositivo. Puedes volver a entrar con tus credenciales.")
        }
    }
    private var operationHero: some View {
        BusinessHeroCard(
            organizationName: context.organization.commercialName,
            subtitle: "\(selectedBranchName) · \(selectedActivityName)",
            readiness: context.readiness.status,
            taxId: context.organization.taxId,
            countryCode: context.organization.countryCode,
            readinessTint: readinessTint
        )
    }

    private var supportNotificationsCard: some View {
        BusinessSupportNotificationsEntry(
            repository: container.supportNotificationsRepository,
            context: BusinessSupportNotificationContext(context: context, selection: operationalSelection)
        )
    }

    @ViewBuilder
    private var dailyOperationCard: some View {
        BusinessCard(
            title: "Operación diaria",
            subtitle: "Lo que se usa durante el turno: vender, cobrar, revisar caja y cerrar el día."
        ) {
            LazyVGrid(columns: toolColumns, spacing: 12) {
                if navigationComposition.showsSales {
                    NavigationLink {
                        makeSaleCartView()
                    } label: {
                        BusinessToolTile(
                            title: "Venta rápida",
                            subtitle: "Vender y cobrar",
                            systemImage: "cart.badge.plus",
                            tint: .accentColor
                        )
                    }
                    .buttonStyle(.plain)
                }

                if navigationComposition.showsCash {
                    NavigationLink {
                        makeCashDashboardView(refreshOnAppear: true)
                    } label: {
                        BusinessToolTile(
                            title: "Caja",
                            subtitle: "Apertura y cierre",
                            systemImage: "banknote",
                            tint: .green
                        )
                    }
                    .buttonStyle(.plain)
                }

                if navigationComposition.showsHistory {
                    NavigationLink {
                        SalesHistoryView(
                            viewModel: SalesHistoryViewModel(
                                organizationId: organizationId,
                                branchId: branchId,
                                revisions: revisions,
                                effectivePermissions: permissions,
                                historyRepository: container.salesHistoryRepository,
                                documentsRepository: container.documentsRepository,
                                isContextCurrent: { navigationComposition.showsHistory }
                            ),
                            salesRepository: container.salesRepository,
                            customersRepository: container.customersRepository,
                            catalogRepository: container.catalogRepository,
                            contextRepository: container.contextRepository,
                            verticalContext: context.verticals,
                            salesHistoryRepository: container.salesHistoryRepository,
                            cashRepository: container.cashRepository,
                            paymentsRepository: container.paymentsRepository,
                            receivablesRepository: container.receivablesRepository,
                            documentsRepository: container.documentsRepository
                        )
                        .id([organizationId, branchId, activityId, revisions.catalogRevision, revisions.taxConfigurationRevision] + permissions.sorted())
                    } label: {
                        BusinessToolTile(
                            title: "Historial",
                            subtitle: "Ventas y pagos",
                            systemImage: "clock.arrow.circlepath",
                            tint: .blue
                        )
                    }
                    .buttonStyle(.plain)
                }

                if navigationComposition.showsHistory {
                    NavigationLink {
                        UnpaidSalesListView(
                            viewModel: UnpaidSalesListViewModel(
                                organizationId: organizationId,
                                branchId: branchId,
                                revisions: revisions,
                                effectivePermissions: permissions,
                                pendingRepository: container.pendingOperationsRepository,
                                isContextCurrent: { navigationComposition.showsHistory }
                            ),
                            salesRepository: container.salesRepository,
                            customersRepository: container.customersRepository,
                            catalogRepository: container.catalogRepository,
                            contextRepository: container.contextRepository,
                            verticalContext: context.verticals,
                            salesHistoryRepository: container.salesHistoryRepository,
                            cashRepository: container.cashRepository,
                            paymentsRepository: container.paymentsRepository,
                            receivablesRepository: container.receivablesRepository,
                            documentsRepository: container.documentsRepository
                        )
                        .id([organizationId, branchId, activityId, revisions.catalogRevision, revisions.taxConfigurationRevision] + permissions.sorted())
                    } label: {
                        BusinessToolTile(
                            title: "Ventas pendientes",
                            subtitle: "Continuar cobro",
                            systemImage: "bookmark",
                            tint: .indigo
                        )
                    }
                    .buttonStyle(.plain)
                }

                if navigationComposition.showsToday {
                    NavigationLink {
                        makeDailyClosureView()
                    } label: {
                        BusinessToolTile(
                            title: "Reporte de hoy",
                            subtitle: "Corte del día",
                            systemImage: "chart.bar.doc.horizontal",
                            tint: .purple
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            BusinessInlineMessage(
                message: "Ventas pendientes son guardadas o cobros incompletos. Las deudas reales viven en Por cobrar.",
                systemImage: "info.circle",
                tint: .secondary
            )
        }
    }

    @ViewBuilder
    private var toolsCard: some View {
        BusinessCard(
            title: "Gestión comercial",
            subtitle: "Clientes, productos, cotizaciones, cartera e inventario."
        ) {
            LazyVGrid(columns: toolColumns, spacing: 12) {
                if navigationComposition.showsCustomers {
                    NavigationLink {
                        CustomerDirectoryView(
                            viewModel: CustomerDirectoryViewModel(
                                organizationId: organizationId,
                                effectivePermissions: permissions,
                                customersRepository: container.customersRepository
                            ),
                            branchId: branchId,
                            revisions: context.revisions,
                            salesHistoryRepository: container.salesHistoryRepository,
                            salesRepository: container.salesRepository,
                            cashRepository: container.cashRepository,
                            paymentsRepository: container.paymentsRepository,
                            receivablesRepository: container.receivablesRepository,
                            documentsRepository: container.documentsRepository
                        )
                        .id([organizationId, branchId, activityId, revisions.catalogRevision, revisions.taxConfigurationRevision] + permissions.sorted())
                    } label: {
                        BusinessToolTile(
                            title: "Clientes",
                            subtitle: "Directorio",
                            systemImage: "person.2",
                            tint: .blue
                        )
                    }
                    .buttonStyle(.plain)
                }

                if navigationComposition.showsCatalog && capabilityRoutePolicy.allows(.catalog) {
                    NavigationLink {
                        ProductsListView(
                            viewModel: ProductsListViewModel(
                                organizationId: organizationId,
                                branchId: branchId,
                                activityId: activityId,
                                catalogRevision: revisions.catalogRevision,
                                repository: container.productsRepository,
                                inventoryRepository: container.inventoryRepository,
                                exportsRepository: container.exportsRepository,
                                effectivePermissions: permissions,
                                scopedReadBranchId: context.hasVerifiedCatalogRead(branchId: branchId, activityId: activityId) ? branchId : nil,
                                isContextCurrent: { navigationComposition.showsCatalog && capabilityRoutePolicy.allows(.catalog) },
                                isSurfaceActive: { businessSurfaceIsActive }
                            )
                        )
                        .id([organizationId, branchId, activityId, revisions.catalogRevision, context.capabilityCompositionCacheKey,
                             context.hasVerifiedCatalogRead(branchId: branchId, activityId: activityId) ? "scoped-catalog" : "global-catalog"] + permissions.sorted())
                    } label: {
                        BusinessToolTile(
                            title: "Productos",
                            subtitle: "Catálogo y precios",
                            systemImage: "shippingbox.fill",
                            tint: .teal
                        )
                    }
                    .buttonStyle(.plain)
                }

                if navigationComposition.showsSales {
                    NavigationLink {
                        makeBusinessProformasView()
                        .id([organizationId, branchId, activityId, revisions.catalogRevision, revisions.taxConfigurationRevision, context.capabilityCompositionCacheKey] + permissions.sorted())
                    } label: {
                        BusinessToolTile(
                            title: "Proformas",
                            subtitle: "Cotizar sin cobrar",
                            systemImage: "doc.badge.plus",
                            tint: .indigo
                        )
                    }
                    .buttonStyle(.plain)
                }

                if navigationComposition.showsReceivables {
                    NavigationLink {
                        ReceivablesListView(
                            viewModel: ReceivablesListViewModel(
                                organizationId: organizationId,
                                branchId: branchId,
                                effectivePermissions: permissions,
                                scopedReadBranchId: context.hasVerifiedReceivablesRead(for: branchId) ? branchId : nil,
                                receivablesRepository: container.receivablesRepository,
                                customersRepository: container.customersRepository
                            ),
                            cashRepository: container.cashRepository,
                            receivablesRepository: container.receivablesRepository,
                            revisions: context.revisions,
                            salesHistoryRepository: container.salesHistoryRepository,
                            salesRepository: container.salesRepository,
                            paymentsRepository: container.paymentsRepository,
                            documentsRepository: container.documentsRepository,
                            customersRepository: container.customersRepository,
                            isContextCurrent: { navigationComposition.showsReceivables },
                            isSurfaceActive: { businessSurfaceIsActive }
                        )
                        .id([organizationId, branchId, activityId, context.capabilityCompositionCacheKey,
                             context.hasVerifiedReceivablesRead(for: branchId) ? "scoped-receivables" : "global-receivables"] + permissions.sorted())
                    } label: {
                        BusinessToolTile(
                            title: "Por cobrar",
                            subtitle: "Cartera real",
                            systemImage: "person.crop.circle.badge.clock",
                            tint: .orange
                        )
                    }
                    .buttonStyle(.plain)
                }

                if navigationComposition.showsInventory {
                    NavigationLink {
                        makeInventoryDashboardView()
                    } label: {
                        BusinessToolTile(
                            title: "Inventario",
                            subtitle: "Stock y movimientos",
                            systemImage: "shippingbox",
                            tint: .green
                        )
                    }
                    .buttonStyle(.plain)
                }

                if canAccessTeamManagement {
                    NavigationLink {
                        BusinessTeamView(
                            viewModel: BusinessTeamViewModel(
                                repository: container.teamRepository,
                                effectivePermissions: permissions
                            )
                        )
                    } label: {
                        BusinessToolTile(
                            title: "Equipo",
                            subtitle: "Usuarios y roles",
                            systemImage: "person.3.sequence",
                            tint: .purple
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            BusinessInlineMessage(
                message: "Proformas no cobra, no factura y no toca SRI. Solo convierte a venta cuando el cliente acepta.",
                systemImage: "doc.badge.plus",
                tint: .secondary
            )
        }
    }

    @ViewBuilder
    private var procurementCard: some View {
        BusinessCard(
            title: "Compras",
            subtitle: "Proveedores y abastecimiento con permisos del backend."
        ) {
            LazyVGrid(columns: toolColumns, spacing: 12) {
                if procurementAccessPolicy.allows(BusinessProcurementPermission.suppliersView) {
                    NavigationLink {
                        BusinessSuppliersView(
                            viewModel: BusinessSuppliersViewModel(
                                organizationId: organizationId,
                                activeModules: context.activeModules,
                                effectivePermissions: permissions,
                                repository: container.procurementRepository
                            ),
                            branchId: branchId,
                            activeModules: context.activeModules,
                            effectivePermissions: permissions
                        )
                    } label: {
                        BusinessToolTile(
                            title: "Proveedores",
                            subtitle: "Directorio y condiciones",
                            systemImage: "shippingbox",
                            tint: .orange
                        )
                    }
                    .buttonStyle(.plain)
                }

                if procurementAccessPolicy.allows(BusinessProcurementPermission.purchaseOrdersView) || context.hasVerifiedPurchaseOrdersRead(for: branchId) {
                    NavigationLink {
                        BusinessPurchaseOrdersView(
                            viewModel: BusinessPurchaseOrdersViewModel(
                                organizationId: organizationId,
                                branchId: branchId,
                                activeModules: context.activeModules,
                                effectivePermissions: permissions,
                                repository: container.procurementRepository,
                                scopedReadBranchId: context.hasVerifiedPurchaseOrdersRead(for: branchId) ? branchId : nil
                            ),
                            activeModules: context.activeModules,
                            effectivePermissions: permissions,
                            activityId: activityId,
                            catalogRevision: context.revisions.catalogRevision,
                            catalogRepository: container.catalogRepository,
                            readAvailable: procurementAccessPolicy.allows(BusinessProcurementPermission.purchaseOrdersView) || context.hasVerifiedPurchaseOrdersRead(for: branchId),
                            isContextCurrent: { procurementAccessPolicy.allows(BusinessProcurementPermission.purchaseOrdersView) || context.hasVerifiedPurchaseOrdersRead(for: branchId) }
                        )
                        .id([organizationId, branchId, context.hasVerifiedPurchaseOrdersRead(for: branchId) ? "scoped-orders" : "global-orders"] + permissions.sorted())
                    } label: {
                        BusinessToolTile(
                            title: "Órdenes de compra",
                            subtitle: "Seguimiento de órdenes",
                            systemImage: "doc.text.magnifyingglass",
                            tint: .indigo
                        )
                    }
                    .buttonStyle(.plain)
                }

                if procurementAccessPolicy.allows(BusinessProcurementPermission.purchaseReceiptsView) || context.hasVerifiedPurchaseReceiptsRead(for: branchId) {
                    NavigationLink {
                        BusinessPurchaseReceiptsView(
                            viewModel: BusinessPurchaseReceiptsViewModel(
                                organizationId: organizationId,
                                branchId: branchId,
                                activeModules: context.activeModules,
                                effectivePermissions: permissions,
                                repository: container.procurementRepository,
                                scopedReadBranchId: context.hasVerifiedPurchaseReceiptsRead(for: branchId) ? branchId : nil
                            ),
                            activeModules: context.activeModules,
                            effectivePermissions: permissions,
                            readAvailable: procurementAccessPolicy.allows(BusinessProcurementPermission.purchaseReceiptsView) || context.hasVerifiedPurchaseReceiptsRead(for: branchId),
                            isContextCurrent: { procurementAccessPolicy.allows(BusinessProcurementPermission.purchaseReceiptsView) || context.hasVerifiedPurchaseReceiptsRead(for: branchId) }
                        )
                        .id([organizationId, branchId, context.hasVerifiedPurchaseReceiptsRead(for: branchId) ? "scoped-receipts" : "global-receipts"] + permissions.sorted())
                    } label: {
                        BusinessToolTile(
                            title: "Recepciones de compra",
                            subtitle: "Recepción y evidencia",
                            systemImage: "shippingbox.and.arrow.backward.fill",
                            tint: .teal
                        )
                    }
                    .buttonStyle(.plain)
                }

                if procurementAccessPolicy.allows(BusinessProcurementPermission.supplierDocumentsView) || context.hasVerifiedSupplierDocumentsRead(for: branchId) {
                    NavigationLink {
                        BusinessSupplierDocumentsView(
                            viewModel: BusinessSupplierDocumentsViewModel(
                                organizationId: organizationId,
                                branchId: branchId,
                                activeModules: context.activeModules,
                                effectivePermissions: permissions,
                                repository: container.procurementRepository,
                                scopedReadBranchId: context.hasVerifiedSupplierDocumentsRead(for: branchId) ? branchId : nil
                            ),
                            activeModules: context.activeModules,
                            effectivePermissions: permissions,
                            readAvailable: procurementAccessPolicy.allows(BusinessProcurementPermission.supplierDocumentsView) || context.hasVerifiedSupplierDocumentsRead(for: branchId),
                            isContextCurrent: { procurementAccessPolicy.allows(BusinessProcurementPermission.supplierDocumentsView) || context.hasVerifiedSupplierDocumentsRead(for: branchId) }
                        )
                        .id([organizationId, branchId, context.hasVerifiedSupplierDocumentsRead(for: branchId) ? "scoped-supplier-documents" : "global-supplier-documents"] + permissions.sorted())
                    } label: {
                        BusinessToolTile(
                            title: "Documentos de proveedor",
                            subtitle: "Cargos y saldos",
                            systemImage: "doc.text.fill",
                            tint: .brown
                        )
                    }
                    .buttonStyle(.plain)
                }

                if procurementAccessPolicy.allows(BusinessProcurementPermission.payablesView) || context.hasVerifiedPayablesRead(for: branchId) {
                    NavigationLink {
                        BusinessPayablesView(
                            viewModel: BusinessPayablesViewModel(
                                organizationId: organizationId,
                                branchId: branchId,
                                activeModules: context.activeModules,
                                effectivePermissions: permissions,
                                repository: container.procurementRepository,
                                scopedReadBranchId: context.hasVerifiedPayablesRead(for: branchId) ? branchId : nil
                            ),
                            activeModules: context.activeModules,
                            effectivePermissions: permissions,
                            readAvailable: procurementAccessPolicy.allows(BusinessProcurementPermission.payablesView) || context.hasVerifiedPayablesRead(for: branchId),
                            isContextCurrent: { procurementAccessPolicy.allows(BusinessProcurementPermission.payablesView) || context.hasVerifiedPayablesRead(for: branchId) }
                        )
                        .id([organizationId, branchId, context.hasVerifiedPayablesRead(for: branchId) ? "scoped-payables" : "global-payables"] + permissions.sorted())
                    } label: {
                        BusinessToolTile(
                            title: "Cuentas por pagar",
                            subtitle: "Saldos y vencimientos",
                            systemImage: "calendar.badge.exclamationmark",
                            tint: .red
                        )
                    }
                    .buttonStyle(.plain)
                }

                if procurementAccessPolicy.allows(BusinessProcurementPermission.supplierPaymentsView) || context.hasVerifiedSupplierPaymentsRead(for: branchId) {
                    NavigationLink {
                        BusinessSupplierPaymentsView(
                            viewModel: BusinessSupplierPaymentsViewModel(
                                organizationId: organizationId,
                                branchId: branchId,
                                activeModules: context.activeModules,
                                effectivePermissions: permissions,
                                repository: container.procurementRepository,
                                scopedReadBranchId: context.hasVerifiedSupplierPaymentsRead(for: branchId) ? branchId : nil
                            ),
                            activeModules: context.activeModules,
                            effectivePermissions: permissions,
                            readAvailable: procurementAccessPolicy.allows(BusinessProcurementPermission.supplierPaymentsView) || context.hasVerifiedSupplierPaymentsRead(for: branchId),
                            isContextCurrent: { procurementAccessPolicy.allows(BusinessProcurementPermission.supplierPaymentsView) || context.hasVerifiedSupplierPaymentsRead(for: branchId) }
                        )
                        .id([organizationId, branchId, context.hasVerifiedSupplierPaymentsRead(for: branchId) ? "scoped-payments" : "global-payments"] + permissions.sorted())
                    } label: {
                        BusinessToolTile(
                            title: "Pagos a proveedores",
                            subtitle: "Registro y aplicaciones",
                            systemImage: "creditcard.fill",
                            tint: .green
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
    
    @ViewBuilder
    private var workforcePayrollCard: some View {
        BusinessCard(
            title: "Personal y nómina",
            subtitle: "Asistencia, permisos y revisión de nómina según tus permisos."
        ) {
            LazyVGrid(columns: toolColumns, spacing: 12) {
                NavigationLink {
                    BusinessWorkforcePayrollHubView(
                        context: context,
                        operationalSelection: operationalSelection,
                        tokenStore: container.tokenStore
                    )
                } label: {
                    BusinessToolTile(
                        title: "Personal y nómina",
                        subtitle: "Acceso según permisos",
                        systemImage: "person.3.sequence",
                        tint: .indigo
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var sharedOperationsCard: some View {
        BusinessCard(
            title: "Operaciones compartidas",
            subtitle: "Cadena operativa, colas, errores y recuperación con autoridad del servidor."
        ) {
            LazyVGrid(columns: toolColumns, spacing: 12) {
                if capabilityRoutePolicy.allows(.sharedOperations)
                    && BusinessOperationsContextResolver.hasVisibleModule(context) {
                    NavigationLink {
                        BusinessOperationsHubView(
                            context: context,
                            operationalSelection: operationalSelection,
                            repository: container.operationsRepository
                        )
                    } label: {
                        BusinessToolTile(
                            title: "Cadena operativa",
                            subtitle: "Entregas, costes y materiales",
                            systemImage: "shippingbox.and.arrow.backward",
                            tint: .orange
                        )
                    }
                    .buttonStyle(.plain)
                }

                if capabilityRoutePolicy.allows(.foundationOperations)
                    && BusinessFoundationOperationsContextResolver.hasVisibleModule(
                        context,
                        operationalSelection: operationalSelection
                    ) {
                    NavigationLink {
                        BusinessFoundationOperationsSurfaceView(
                            context: context,
                            operationalSelection: operationalSelection,
                            repository: container.foundationOperationsRepository
                        )
                    } label: {
                        BusinessToolTile(
                            title: "Colas y recuperación",
                            subtitle: "F01–F11, errores y reintentos",
                            systemImage: "arrow.triangle.2.circlepath",
                            tint: .indigo
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("business-foundation-operations-entry")
                }
            }
        }
    }

    @ViewBuilder
    private var financeControlCard: some View {
        BusinessCard(
            title: "Control financiero",
            subtitle: "Movimientos, saldos, importaciones y conciliación con datos del backend."
        ) {
            LazyVGrid(columns: toolColumns, spacing: 12) {
                if canAccessFinanceControl {
                    NavigationLink {
                        BusinessFinanceControlSurfaceView(
                            scope: BusinessFinanceControlScope(
                                organizationId: organizationId,
                                branchId: branchId,
                                activityId: activityId
                            ),
                            effectivePermissions: permissions,
                            repository: container.financeControlRepository
                        )
                    } label: {
                        BusinessToolTile(
                            title: "Finanzas operativas",
                            subtitle: "Operativo · no contabilizado",
                            systemImage: "chart.line.uptrend.xyaxis",
                            tint: .cyan
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            BusinessInlineMessage(
                message: "Nexo muestra valores autoritativos del backend. Esta vista no calcula totales ni crea asientos.",
                systemImage: "checkmark.shield",
                tint: .secondary
            )
        }
    }

    @ViewBuilder
    private var reportingCard: some View {
        BusinessCard(
            title: "Reportes y documentos",
            subtitle: "Comprobantes, exportación operativa y paquete mensual para contador."
        ) {
            LazyVGrid(columns: toolColumns, spacing: 12) {
                if canAccessScopedDocuments,
                   let repository = container.documentsRepository as? any BusinessDocumentsScopedReadRepository {
                    NavigationLink {
                        BusinessScopedDocumentsView(organizationId: organizationId, branchId: branchId, activityId: activityId,
                            branchName: selectedBranchName, activityName: selectedActivityName, repository: repository,
                            readAvailable: canAccessScopedDocuments, isContextCurrent: { canAccessScopedDocuments },
                            isSurfaceActive: { businessSurfaceIsActive })
                        .id([organizationId, branchId, activityId, context.capabilityCompositionCacheKey,
                             context.hasVerifiedDocumentsRead(branchId: branchId, activityId: activityId) ? "scoped-documents" : "global-documents"] + permissions.sorted())
                    } label: {
                        BusinessToolTile(title: "Comprobantes de sucursal", subtitle: selectedBranchName,
                            systemImage: "doc.text", tint: .teal)
                    }
                    .buttonStyle(.plain)
                }

                if canAccessElectronicDocumentVault {
                    NavigationLink {
                        BusinessElectronicDocumentsListView(
                            viewModel: BusinessElectronicDocumentsViewModel(
                                organizationId: organizationId,
                                effectivePermissions: permissions,
                                documentsRepository: container.documentsRepository
                            ),
                            documentsRepository: container.documentsRepository
                        )
                    } label: {
                        BusinessToolTile(
                            title: "Comprobantes",
                            subtitle: "RIDE y XML",
                            systemImage: "doc.text.magnifyingglass",
                            tint: .green
                        )
                    }
                    .buttonStyle(.plain)
                }

                if canAccessOperationalExports {
                    NavigationLink {
                        makeBusinessExportsView()
                    } label: {
                        BusinessToolTile(
                            title: "Exportación diaria",
                            subtitle: "ZIP operativo",
                            systemImage: "square.and.arrow.down",
                            tint: .purple
                        )
                    }
                    .buttonStyle(.plain)
                }

                if canAccessOperationalExports {
                    NavigationLink {
                        BusinessAccountantPackSurfaceView(container: container)
                    } label: {
                        BusinessToolTile(
                            title: "Paquete contador",
                            subtitle: "ZIP mensual",
                            systemImage: "doc.zipper",
                            tint: .teal
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            BusinessInlineMessage(
                message: "Estas salidas son administrativas. No reemplazan el cierre contable ni obligaciones tributarias.",
                systemImage: "info.circle",
                tint: .secondary
            )
        }
    }

    private var contextCard: some View {
        BusinessCard(
            title: "Operación activa",
            subtitle: "Sucursal, actividad y revisiones que usa esta sesión."
        ) {
            VStack(spacing: 10) {
                BusinessMetaRow(title: "Sucursal", value: selectedBranchName)
                BusinessMetaRow(title: "Actividad", value: selectedActivityName)
                BusinessMetaRow(title: "Catálogo", value: revisions.catalogRevision, isMonospaced: true)
                BusinessMetaRow(title: "Impuestos", value: revisions.taxConfigurationRevision, isMonospaced: true)

                Button {
                    onChangeOperation()
                } label: {
                    BusinessActionLabel(
                        title: "Cambiar operación",
                        subtitle: "Sucursal o actividad activa",
                        systemImage: "slider.horizontal.3",
                        tint: .accentColor
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var businessCard: some View {
        BusinessCard(
            title: "Negocio",
            subtitle: "Información visible del negocio seleccionado."
        ) {
            VStack(spacing: 10) {
                BusinessMetaRow(title: "Nombre", value: context.organization.commercialName)
                BusinessMetaRow(title: "RUC", value: context.organization.taxId, isMonospaced: true)
                BusinessMetaRow(title: "País", value: context.organization.countryCode)
            }
        }
    }

    private var accountCard: some View {
        BusinessCard(
            title: "Cuenta y soporte",
            subtitle: "Sesión, negocio activo, seguridad y diagnóstico."
        ) {
            VStack(spacing: 10) {
                supportNotificationsCard

                Button {
                    onRefresh()
                } label: {
                    BusinessActionLabel(
                        title: "Actualizar datos",
                        subtitle: "Permisos, módulos y revisiones",
                        systemImage: "arrow.clockwise",
                        tint: .accentColor
                    )
                }
                .buttonStyle(.plain)

                NavigationLink {
                    BusinessTechnicalStatusView(
                        context: context,
                        operationalSelection: operationalSelection,
                        container: container,
                        onRefresh: onRefresh
                    )
                } label: {
                    BusinessActionLabel(
                        title: "Estado técnico",
                        subtitle: "Permisos, módulos, verticales y readiness",
                        systemImage: "stethoscope",
                        tint: .purple
                    )
                }
                .buttonStyle(.plain)

                Button {
                    onChangeOrganization()
                } label: {
                    BusinessActionLabel(
                        title: "Cambiar negocio",
                        subtitle: "Seleccionar otra organización",
                        systemImage: "building.2",
                        tint: .blue
                    )
                }
                .buttonStyle(.plain)

                NavigationLink {
                    AuthSessionsView(
                        viewModel: AuthSessionsViewModel(
                            authRepository: container.authRepository
                        ),
                        onAllSessionsRevoked: onLogout
                    )
                } label: {
                    BusinessActionLabel(
                        title: "Mis sesiones",
                        subtitle: "Dispositivos activos",
                        systemImage: "iphone.and.arrow.forward",
                        tint: .orange
                    )
                }
                .buttonStyle(.plain)

                Button(role: .destructive) {
                    isLogoutConfirmationPresented = true
                } label: {
                    BusinessActionLabel(
                        title: "Cerrar sesión",
                        subtitle: "Salir de este dispositivo",
                        systemImage: "rectangle.portrait.and.arrow.right",
                        tint: .red
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func makeSaleCartView() -> some View {
        SaleCartView(
            viewModel: SaleCartViewModel(
                organizationId: organizationId,
                branchId: branchId,
                activityId: activityId,
                revisions: revisions,
                effectivePermissions: permissions,
                verticalContext: context.verticals,
                catalogRepository: container.catalogRepository,
                salesRepository: container.salesRepository,
                customersRepository: container.customersRepository,
                salesHistoryRepository: container.salesHistoryRepository,
                contextRepository: container.contextRepository
            ),
            customersRepository: container.customersRepository,
            cashRepository: container.cashRepository,
            paymentsRepository: container.paymentsRepository,
            salesHistoryRepository: container.salesHistoryRepository,
            receivablesRepository: container.receivablesRepository,
            documentsRepository: container.documentsRepository,
            isCashContextCurrent: { navigationComposition.showsSales },
            isCashSurfaceActive: { businessSurfaceIsActive },
            isCatalogContextCurrent: { navigationComposition.showsSales },
            isCatalogSurfaceActive: { businessSurfaceIsActive }
        )
        .id([organizationId, branchId, activityId, revisions.catalogRevision, revisions.taxConfigurationRevision, context.capabilityCompositionCacheKey] + permissions.sorted())
    }

    private func makeDailyClosureView() -> some View {
        DailyClosureView(
            viewModel: DailyClosureViewModel(
                organizationId: organizationId,
                branchId: branchId,
                revisions: revisions,
                effectivePermissions: permissions,
                capabilities: context.capabilities,
                pendingRepository: container.pendingOperationsRepository,
                dailyReportRepository: container.dailyReportRepository,
                cashRepository: container.cashRepository,
                historyRepository: container.salesHistoryRepository
            ),
            salesRepository: container.salesRepository,
            cashRepository: container.cashRepository,
            paymentsRepository: container.paymentsRepository,
            receivablesRepository: container.receivablesRepository,
            documentsRepository: container.documentsRepository,
            isContextCurrent: { navigationComposition.showsToday },
            isSurfaceActive: { businessSurfaceIsActive }
        )
        .id([organizationId, branchId, activityId, revisions.catalogRevision, revisions.taxConfigurationRevision, context.capabilityCompositionCacheKey] + permissions.sorted())
    }

    private func makeCashDashboardView(refreshOnAppear: Bool = false) -> some View {
        CashDashboardView(
            viewModel: CashDashboardViewModel(
                organizationId: organizationId,
                branchId: branchId,
                permissions: permissions,
                cashCapabilities: context.capabilities.cash,
                cashRepository: container.cashRepository
            ),
            refreshOnAppear: refreshOnAppear,
            isContextCurrent: { navigationComposition.showsCash },
            isSurfaceActive: { businessSurfaceIsActive }
        )
        .id([organizationId, branchId, activityId, revisions.catalogRevision, revisions.taxConfigurationRevision, context.capabilityCompositionCacheKey] + permissions.sorted())
    }

    private func makeInventoryDashboardView() -> InventoryDashboardView {
        InventoryDashboardView(
            viewModel: InventoryDashboardViewModel(
                organizationId: organizationId,
                branchId: branchId,
                activityId: activityId,
                catalogRevision: revisions.catalogRevision,
                effectivePermissions: permissions,
                inventoryRepository: container.inventoryRepository,
                exportsRepository: container.exportsRepository,
                verifiedReadAccess: context.capabilities.inventory.canView
            )
        )
    }

    private func makeBusinessExportsView() -> BusinessExportsView {
        BusinessExportsView(
            viewModel: BusinessExportsViewModel(
                organizationId: organizationId,
                branchId: branchId,
                effectivePermissions: permissions,
                exportsRepository: container.exportsRepository
            )
        )
    }


    private func makeBusinessProformasView() -> BusinessProformasView {
        BusinessProformasView(
            viewModel: BusinessProformasViewModel(
                organizationId: organizationId,
                branchId: branchId,
                activityId: activityId,
                revisions: revisions,
                effectivePermissions: permissions,
                repository: container.proformasRepository,
                isContextCurrent: { navigationComposition.showsSales }
            ),
            proformasRepository: container.proformasRepository,
            productsRepository: container.productsRepository,
            customersRepository: container.customersRepository,
            salesRepository: container.salesRepository,
            salesHistoryRepository: container.salesHistoryRepository,
            cashRepository: container.cashRepository,
            paymentsRepository: container.paymentsRepository,
            receivablesRepository: container.receivablesRepository,
            documentsRepository: container.documentsRepository
        )
    }

    private func verticalReadinessRow(_ check: BusinessVerticalReadiness) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: verticalReadinessSystemImage(check.normalizedStatus))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(verticalReadinessTint(check.normalizedStatus))
                .frame(width: 28, height: 28)
                .background(verticalReadinessTint(check.normalizedStatus).opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(check.code)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer(minLength: 8)

                    Text(check.normalizedStatus)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(verticalReadinessTint(check.normalizedStatus))
                }

                Text(check.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func verticalReadinessTint(_ status: String) -> Color {
        switch status {
        case "PASS":
            return .green
        case "WARN":
            return .orange
        case "FAIL":
            return .red
        default:
            return .secondary
        }
    }

    private func verticalReadinessSystemImage(_ status: String) -> String {
        switch status {
        case "PASS":
            return "checkmark.seal.fill"
        case "WARN":
            return "exclamationmark.triangle.fill"
        case "FAIL":
            return "xmark.octagon.fill"
        default:
            return "questionmark.circle.fill"
        }
    }

    @ToolbarContentBuilder
    private var commonToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                onRefresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .accessibilityLabel("Actualizar datos")
        }
    }

    private var toolColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]
    }

    private var readinessTint: Color {
        switch context.readiness.status.lowercased() {
        case "ready", "ok", "active", "enabled":
            return .green
        case "warning", "partial", "pending":
            return .orange
        case "blocked", "error", "failed":
            return .red
        default:
            return .secondary
        }
    }

    private var capabilityRoutePolicy: BusinessCapabilityRoutePolicy {
        BusinessCapabilityRoutePolicy(resolution: context.resolvedCapabilityComposition)
    }

    private var capabilityGate: BusinessCapabilityGate {
        BusinessCapabilityGate(capabilities: context.capabilities, verifiedReceivablesRead: context.hasVerifiedReceivablesRead(for: branchId), verifiedCatalogRead: context.hasVerifiedCatalogRead(branchId: branchId, activityId: activityId), verifiedDocumentsRead: context.hasVerifiedDocumentsRead(branchId: branchId, activityId: activityId))
    }

    private var moduleGate: ModuleGate {
        ModuleGate(activeModules: context.activeModules)
    }

    private var navigationComposition: BusinessNavigationComposition {
        BusinessNavigationComposition(
            moduleGate: moduleGate,
            capabilityGate: capabilityGate
        )
    }

    private var permissionGate: PermissionGate {
        PermissionGate(effectivePermissions: context.effectivePermissions)
    }

    private var hasDailyOperationContribution: Bool {
        navigationComposition.showsSales
            || navigationComposition.showsToday
            || navigationComposition.showsCash
            || navigationComposition.showsHistory
    }

    private var hasCommercialContribution: Bool {
        navigationComposition.showsCustomers
            || navigationComposition.showsCatalog
            || navigationComposition.showsSales
            || navigationComposition.showsReceivables
            || navigationComposition.showsInventory
            || canAccessTeamManagement
    }

    private var canAccessScopedDocuments: Bool {
        navigationComposition.showsDocuments && capabilityRoutePolicy.allows(.documents) &&
        (context.capabilities.documents.canView || context.hasVerifiedDocumentsRead(branchId: branchId, activityId: activityId))
    }

    private var hasReportingContribution: Bool {
        canAccessScopedDocuments || canAccessElectronicDocumentVault || canAccessOperationalExports
    }

    private var financeControlAccessPolicy: BusinessFinanceControlAccessPolicy {
        BusinessFinanceControlAccessPolicy(effectivePermissions: permissions)
    }

    private var canAccessFinanceControl: Bool {
        capabilityRoutePolicy.allows(.financeControl)
            && financeControlAccessPolicy.canViewSurface
    }

    private var procurementAccessPolicy: BusinessProcurementAccessPolicy {
        BusinessProcurementAccessPolicy(
            activeModules: context.activeModules,
            effectivePermissions: permissions
        )
    }

    private var canAccessTeamManagement: Bool {
        permissionGate.allows("credentials.users.view") ||
        permissionGate.allows("credentials.roles.view") ||
        permissionGate.allows("credentials.users.create") ||
        permissionGate.allows("credentials.roles.manage")
    }

    private var canAccessElectronicDocumentVault: Bool {
        guard navigationComposition.showsDocuments else {
            return false
        }

        return permissionGate.allows("documents.electronic_invoice.list") ||
        permissionGate.allows("documents.electronic_invoice.view") ||
        permissionGate.allows("documents.electronic_invoice.download_ride") ||
        permissionGate.allows("documents.electronic_invoice.download_xml") ||
        permissionGate.allows("documents.electronic_invoice.email") ||
        permissionGate.allows("documents.view") ||
        permissionGate.allows("business.documents.view")
    }


    private var canAccessOperationalExports: Bool {
        guard navigationComposition.showsReports else {
            return false
        }

        return permissionGate.allowsAny(Self.operationalExportPermissions) || context.effectivePermissions.contains("*")
    }

    private static let operationalExportPermissions = [
        "business.exports.view",
        "business.exports.generate",
        "business.exports.download",
        "exports.view",
        "exports.generate",
        "exports.download",
        "reports.export",
        "reports.dashboard.view",
        "reports.sales.view",
        "reports.cash.view",
        "reports.documents.view"
    ]

    private var organizationId: String {
        context.organization.id
    }

    private var branchId: String {
        operationalSelection.branchId
    }

    private var activityId: String {
        operationalSelection.activityId
    }

    private var revisions: BusinessRevisions {
        context.revisions
    }

    private var permissions: Set<String> {
        context.effectivePermissions
    }

    private var selectedBranchName: String {
        context.branches.first(where: { $0.id == operationalSelection.branchId })?.name
        ?? operationalSelection.branchId
    }

    private var selectedActivityName: String {
        context.activities.first(where: { $0.id == operationalSelection.activityId })?.name
        ?? operationalSelection.activityId
    }
}

private struct BusinessTechnicalStatusView: View {
    let context: BusinessContextResponse
    let operationalSelection: BusinessOperationalSelection
    let container: AppContainer
    let onRefresh: () -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                summaryCard
                operationStatusCard
                if hasCapabilityContribution {
                    capabilitiesCard
                }
                if !context.verticals.activeVerticals.isEmpty {
                    verticalsCard
                }
                if !context.activeModules.isEmpty {
                    modulesCard
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 11)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Estado técnico")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    onRefresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Actualizar estado técnico")
            }
        }
    }

    private var summaryCard: some View {
        BusinessCard(
            title: "Resumen técnico",
            subtitle: "Permisos, módulos, verticales y readiness de la operación activa."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    BusinessIconBadge(systemImage: "stethoscope", tint: readinessTint)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.readiness.status)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(readinessTint)

                        Text("Diagnóstico únicamente. La aplicación muestra solo las operaciones habilitadas para este contexto.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 0)
                }

                BusinessMetaRow(title: "Negocio", value: context.organization.commercialName)
                BusinessMetaRow(title: "RUC", value: context.organization.taxId, isMonospaced: true)
                BusinessMetaRow(title: "País", value: context.organization.countryCode)
            }
        }
    }

    private var operationStatusCard: some View {
        BusinessCard(
            title: "Operación activa",
            subtitle: "Sucursal, actividad y revisiones usadas por esta sesión."
        ) {
            VStack(spacing: 10) {
                BusinessMetaRow(title: "Sucursal", value: selectedBranchName)
                BusinessMetaRow(title: "Actividad", value: selectedActivityName)
                BusinessMetaRow(title: "Catálogo", value: context.revisions.catalogRevision, isMonospaced: true)
                BusinessMetaRow(title: "Impuestos", value: context.revisions.taxConfigurationRevision, isMonospaced: true)
            }
        }
    }

    private var capabilitiesCard: some View {
        BusinessCard(
            title: "Capacidades de negocio",
            subtitle: "Qué pantallas y flujos puede usar este usuario en este negocio."
        ) {
            LazyVGrid(columns: toolColumns, spacing: 8) {
                if navigationComposition.showsSales {
                    technicalCapabilityRow("Ventas")
                }
                if navigationComposition.showsToday {
                    technicalCapabilityRow("Hoy")
                }
                if navigationComposition.showsCash {
                    technicalCapabilityRow("Caja")
                }
                if navigationComposition.showsHistory {
                    technicalCapabilityRow("Historial")
                    technicalCapabilityRow("Ventas pendientes")
                }
                if navigationComposition.showsCustomers {
                    technicalCapabilityRow("Clientes")
                }
                if navigationComposition.showsCatalog {
                    technicalCapabilityRow("Productos")
                }
                if navigationComposition.showsReceivables {
                    technicalCapabilityRow("Cuentas por cobrar")
                }
                if navigationComposition.showsInventory {
                    technicalCapabilityRow("Inventario")
                }
                if canAccessElectronicDocumentVault {
                    technicalCapabilityRow("Comprobantes")
                }
                if canAccessOperationalExports {
                    technicalCapabilityRow("Exportaciones")
                }
                if canAccessTeamManagement {
                    technicalCapabilityRow("Equipo")
                }
            }
        }
    }

    private var verticalsCard: some View {
        BusinessCard(
            title: "Verticales activos",
            subtitle: "Paquetes verticales habilitados para esta organización."
        ) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(context.verticals.activeVerticals) { vertical in
                    technicalCodeRow(
                        title: vertical.code,
                        value: "\(vertical.status) · v\(vertical.packageVersion)",
                        systemImage: "square.stack.3d.up",
                        tint: vertical.status.lowercased() == "active" ? .green : .orange
                    )
                }
            }
        }
    }

    private var modulesCard: some View {
        BusinessCard(
            title: "Módulos activos",
            subtitle: "Módulos técnicos recibidos desde el contexto del negocio."
        ) {
            LazyVGrid(columns: toolColumns, spacing: 8) {
                ForEach(context.activeModules.map(\.rawValue).sorted(), id: \.self) { module in
                    technicalModulePill(module)
                }
            }
        }
    }

    private func technicalCapabilityRow(_ title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.green)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)

                Text("Activo")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.green)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .padding(10)
        .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.green.opacity(0.10))
        )
    }

    private func technicalCodeRow(
        title: String,
        value: String,
        systemImage: String,
        tint: Color
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.monospaced().weight(.semibold))
                    .foregroundStyle(.primary)

                Text(value)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func technicalModulePill(_ module: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "square.grid.2x2")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)

            Text(module)
                .font(.caption.monospaced().weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.10))
        )
    }

    private func verticalReadinessRow(_ check: BusinessVerticalReadiness) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: verticalReadinessSystemImage(check.normalizedStatus))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(verticalReadinessTint(check.normalizedStatus))
                .frame(width: 28, height: 28)
                .background(verticalReadinessTint(check.normalizedStatus).opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(check.code)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer(minLength: 8)

                    Text(check.normalizedStatus)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(verticalReadinessTint(check.normalizedStatus))
                }

                Text(check.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func verticalReadinessTint(_ status: String) -> Color {
        switch status {
        case "PASS":
            return .green
        case "WARN":
            return .orange
        case "FAIL":
            return .red
        default:
            return .secondary
        }
    }

    private func verticalReadinessSystemImage(_ status: String) -> String {
        switch status {
        case "PASS":
            return "checkmark.seal.fill"
        case "WARN":
            return "exclamationmark.triangle.fill"
        case "FAIL":
            return "xmark.octagon.fill"
        default:
            return "questionmark.circle.fill"
        }
    }

    private var toolColumns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]
    }

    private var readinessTint: Color {
        switch context.readiness.status.lowercased() {
        case "ready", "ok", "active", "enabled":
            return .green
        case "warning", "partial", "pending", "warn":
            return .orange
        case "blocked", "error", "failed", "fail":
            return .red
        default:
            return .secondary
        }
    }

    private var capabilityGate: BusinessCapabilityGate {
        BusinessCapabilityGate(capabilities: context.capabilities)
    }

    private var moduleGate: ModuleGate {
        ModuleGate(activeModules: context.activeModules)
    }

    private var navigationComposition: BusinessNavigationComposition {
        BusinessNavigationComposition(
            moduleGate: moduleGate,
            capabilityGate: capabilityGate
        )
    }

    private var permissionGate: PermissionGate {
        PermissionGate(effectivePermissions: context.effectivePermissions)
    }

    private var hasCapabilityContribution: Bool {
        navigationComposition.showsSales
            || navigationComposition.showsToday
            || navigationComposition.showsCash
            || navigationComposition.showsHistory
            || navigationComposition.showsCustomers
            || navigationComposition.showsCatalog
            || navigationComposition.showsReceivables
            || navigationComposition.showsInventory
            || canAccessElectronicDocumentVault
            || canAccessOperationalExports
            || canAccessTeamManagement
    }

    private var canAccessTeamManagement: Bool {
        permissionGate.allows("credentials.users.view") ||
        permissionGate.allows("credentials.roles.view") ||
        permissionGate.allows("credentials.users.create") ||
        permissionGate.allows("credentials.roles.manage")
    }

    private var canAccessElectronicDocumentVault: Bool {
        guard navigationComposition.showsDocuments else {
            return false
        }

        return permissionGate.allows("documents.electronic_invoice.list") ||
        permissionGate.allows("documents.electronic_invoice.view") ||
        permissionGate.allows("documents.electronic_invoice.download_ride") ||
        permissionGate.allows("documents.electronic_invoice.download_xml") ||
        permissionGate.allows("documents.electronic_invoice.email") ||
        permissionGate.allows("documents.view") ||
        permissionGate.allows("business.documents.view")
    }

    private var canAccessOperationalExports: Bool {
        guard navigationComposition.showsReports else {
            return false
        }

        return permissionGate.allowsAny(Self.operationalExportPermissions) || context.effectivePermissions.contains("*")
    }

    private static let operationalExportPermissions = [
        "business.exports.view",
        "business.exports.generate",
        "business.exports.download",
        "exports.view",
        "exports.generate",
        "exports.download",
        "reports.export",
        "reports.dashboard.view",
        "reports.sales.view",
        "reports.cash.view",
        "reports.documents.view"
    ]

    private var organizationId: String {
        context.organization.id
    }

    private var branchId: String {
        operationalSelection.branchId
    }

    private var selectedBranchName: String {
        context.branches.first(where: { $0.id == operationalSelection.branchId })?.name
        ?? operationalSelection.branchId
    }

    private var selectedActivityName: String {
        context.activities.first(where: { $0.id == operationalSelection.activityId })?.name
        ?? operationalSelection.activityId
    }
}

private struct UnpaidSalesListView: View {
    @State private var viewModel: UnpaidSalesListViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var surfaceIsVisible = false
    @State private var preparedDetail: SaleDetailViewModel?
    @State private var preparedGeneration: UInt64?
    private let salesRepository: SalesRepository
    private let customersRepository: CustomersRepository
    private let catalogRepository: CatalogRepository?
    private let contextRepository: BusinessContextRepository?
    private let verticalContext: BusinessVerticalContext
    private let salesHistoryRepository: SalesHistoryRepository
    private let cashRepository: CashRepository
    private let paymentsRepository: PaymentsRepository
    private let receivablesRepository: ReceivablesRepository
    private let documentsRepository: BusinessDocumentsRepository

    init(
        viewModel: UnpaidSalesListViewModel,
        salesRepository: SalesRepository,
        customersRepository: CustomersRepository = UnavailableCustomersRepository(),
        catalogRepository: CatalogRepository? = nil,
        contextRepository: BusinessContextRepository? = nil,
        verticalContext: BusinessVerticalContext = .empty,
        salesHistoryRepository: SalesHistoryRepository,
        cashRepository: CashRepository,
        paymentsRepository: PaymentsRepository,
        receivablesRepository: ReceivablesRepository,
        documentsRepository: BusinessDocumentsRepository
    ) {
        self._viewModel = State(initialValue: viewModel.makeNativeUnpaidModel())
        self.salesRepository = salesRepository
        self.customersRepository = customersRepository
        self.catalogRepository = catalogRepository
        self.contextRepository = contextRepository
        self.verticalContext = verticalContext
        self.salesHistoryRepository = salesHistoryRepository
        self.cashRepository = cashRepository
        self.paymentsRepository = paymentsRepository
        self.receivablesRepository = receivablesRepository
        self.documentsRepository = documentsRepository
    }

    var body: some View {
        Form {
            Section("Qué aparece aquí") {
                Label("Ventas guardadas o parcialmente cobradas que todavía no son deuda formal.", systemImage: "bookmark")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Label("Las cuentas por cobrar reales están separadas en Por cobrar.", systemImage: "person.crop.circle.badge.clock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Ventas pendientes") {
                if viewModel.isAccessDenied {
                    ContentUnavailableView(
                        "Acceso restringido",
                        systemImage: "lock.fill",
                        description: Text(BusinessReadAccessState.restrictedMessage)
                    )
                } else if viewModel.isLoading && viewModel.sales.isEmpty {
                    ProgressView("Cargando ventas pendientes…")
                } else if !viewModel.hasAuthorizedRead {
                    ContentUnavailableView(
                        "Ventas pendientes sin verificar",
                        systemImage: "arrow.clockwise",
                        description: Text("Actualiza para consultar las ventas pendientes de esta sucursal.")
                    )
                } else if viewModel.sales.isEmpty {
                    ContentUnavailableView(
                        "Sin ventas pendientes",
                        systemImage: "bookmark",
                        description: Text("Las ventas pausadas, guardadas o parcialmente cobradas sin cuenta por cobrar aparecerán aquí.")
                    )
                } else {
                    ForEach(viewModel.sales) { sale in
                        Button {
                            guard viewModel.select(sale) else { return }
                            preparedGeneration = viewModel.accessGeneration
                            preparedDetail = viewModel.makeSelectedUnpaidDetailViewModel(salesRepository: salesRepository)
                        } label: {
                            UnpaidSaleRow(sale: sale)
                        }
                    }
                }
            }

            if let message = viewModel.errorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            if let message = viewModel.infoMessage {
                Section {
                    Label(message, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Ventas pendientes")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await viewModel.refresh() }
                } label: {
                    if viewModel.isLoading {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(!viewModel.canRefresh)
            }
        }
        .navigationDestination(isPresented: selectionPresented) {
            if let detail = preparedDetail, let generation = preparedGeneration,
               viewModel.canPresentSelection(generation: generation) {
                SaleDetailView(
                    viewModel: detail,
                    customersRepository: customersRepository,
                    catalogRepository: catalogRepository,
                    contextRepository: contextRepository,
                    verticalContext: verticalContext,
                    salesHistoryRepository: salesHistoryRepository,
                    cashRepository: cashRepository,
                    paymentsRepository: paymentsRepository,
                    receivablesRepository: receivablesRepository,
                    documentsRepository: documentsRepository
                )
                .id(generation)
            }
        }
        .onChange(of: viewModel.accessGeneration) { _, _ in
            preparedDetail = nil
            preparedGeneration = nil
        }
        .onChange(of: viewModel.contextIsCurrent) { _, current in
            if !current { viewModel.invalidateContext() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { viewModel.suspend() }
            else { resumeVisibleSurface() }
        }
        .onAppear { surfaceIsVisible = true }
        .onDisappear {
            surfaceIsVisible = false
            if !viewModel.hasSelection { viewModel.suspend() }
        }
        .task {
            guard scenePhase == .active else { viewModel.suspend(); return }
            await viewModel.resume()
        }
        .refreshable { await viewModel.refresh() }
    }

    private var selectionPresented: Binding<Bool> {
        Binding(
            get: { viewModel.hasSelection && preparedDetail != nil },
            set: { presented in
                guard !presented else { return }
                let needsRead = viewModel.finishSelection()
                preparedDetail = nil
                preparedGeneration = nil
                if needsRead { resumeVisibleSurface() }
            }
        )
    }

    private func resumeVisibleSurface() {
        Task {
            guard surfaceIsVisible, scenePhase == .active else { return }
            await viewModel.resume()
        }
    }
}

private struct UnpaidSaleRow: View {
    let sale: BusinessSale

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(sale.displayNumber)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)

                    Text(sale.displayCustomerName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 12)

                Text(sale.totals.grandTotal.displayText)
                    .font(.subheadline.weight(.bold))
                    .monospacedDigit()
            }

            HStack(spacing: 8) {
                BusinessPill(
                    title: sale.collectionState.shortName,
                    systemImage: sale.collectionState.systemImage,
                    tint: sale.collectionState == .partialWithoutReceivable ? .orange : .blue
                )

                if BusinessElectronicInvoiceCustomerPolicy.isFinalConsumer(sale: sale) {
                    BusinessPill(
                        title: "No es deuda",
                        systemImage: "checkmark.shield",
                        tint: .secondary
                    )
                }
            }

            if let createdAt = sale.createdAt {
                Text(createdAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct BusinessVerticalCompactPill: View {
    let title: String
    let code: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)

            Text(code)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.10))
        )
    }
}

private struct BusinessHeroCard: View {
    let organizationName: String
    let subtitle: String
    let readiness: String
    let taxId: String
    let countryCode: String
    let readinessTint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                BusinessIconBadge(systemImage: "building.2.crop.circle.fill", tint: .accentColor)

                VStack(alignment: .leading, spacing: 5) {
                    Text("Nexo Business")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .tracking(0.6)

                    Text(organizationName)
                        .font(.title2.weight(.bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.78)

                    Text(subtitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                BusinessPill(title: readiness, systemImage: "checkmark.seal", tint: readinessTint)
                BusinessPill(title: countryCode, systemImage: "globe.americas", tint: .accentColor)
            }

            HStack(spacing: 10) {
                Image(systemName: "number")
                    .foregroundStyle(Color.accentColor)

                Text("RUC")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 12)

                Text(taxId)
                    .font(.caption.monospaced().weight(.semibold))
                    .textSelection(.enabled)
            }
            .padding(12)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [
                    Color.blue.opacity(0.16),
                    Color(.secondarySystemGroupedBackground)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 26, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06))
        )
    }
}

private struct BusinessCard<Content: View>: View {
    private let title: String
    private let subtitle: String?
    private let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)

                if let subtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            content
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06))
        )
    }
}

struct BusinessToolTile: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    var isDisabled: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            BusinessIconBadge(systemImage: systemImage, tint: isDisabled ? .secondary : tint)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isDisabled ? .secondary : .primary)
                    .lineLimit(1)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
        .padding(14)
        .background((isDisabled ? Color.secondary : tint).opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder((isDisabled ? Color.secondary : tint).opacity(0.10))
        )
    }
}

private struct BusinessActionLabel: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            BusinessIconBadge(systemImage: systemImage, tint: tint)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.10))
        )
    }
}

private struct BusinessMetaRow: View {
    let title: String
    let value: String
    var isMonospaced: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Spacer(minLength: 12)

            Text(value)
                .font(isMonospaced ? .caption.monospaced() : .footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .textSelection(.enabled)
        }
        .padding(12)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct BusinessInlineMessage: View {
    let message: String
    let systemImage: String
    let tint: Color

    var body: some View {
        Label(message, systemImage: systemImage)
            .font(.footnote)
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .fixedSize(horizontal: false, vertical: true)
    }
}


private struct BusinessRetailServiceOperationalStatusCard: View {
    let workMode: String
    let hasServicePreview: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                BusinessIconBadge(systemImage: "shippingbox", tint: .orange)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Listo para operar")
                        .font(.subheadline.weight(.semibold))
                    Text("Vende y cobra desde el mismo flujo core de caja, historial y documentos. Retail & Service no duplica ventas ni documentos.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                Label("Venta rápida: crea productos, cobra y permite facturar.", systemImage: "cart.badge.plus")
                    .foregroundStyle(.primary)

                if hasServicePreview {
                    Label("Inventario básico: control operativo inicial; Inventory Pro entra en 26R.", systemImage: "shippingbox")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption.weight(.semibold))

            Text("Modo operativo: \(workMode)")
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct BusinessPill: View {
    let title: String
    let systemImage: String
    let tint: Color

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .foregroundStyle(tint)
            .background(tint.opacity(0.10), in: Capsule())
    }
}

private struct BusinessIconBadge: View {
    let systemImage: String
    let tint: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.headline.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 42, height: 42)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

enum BusinessReportsDestinationResolver {
    static let destinationIdentifier = "business.reports"

    static func resolves(
        destination: String,
        context: BusinessReportSecurityContext
    ) -> Bool {
        destination == destinationIdentifier &&
            BusinessReportsNavigationContract().isAvailable(context: context)
    }
}
