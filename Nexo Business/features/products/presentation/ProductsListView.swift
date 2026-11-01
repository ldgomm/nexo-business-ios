import SwiftUI
import Foundation

struct ProductsListView: View {
    @State private var viewModel: ProductsListViewModel
    @State private var selectedProduct: BusinessProduct?
    @State private var surfaceIsVisible = false
    @State private var refreshGeneration: UInt64 = 0
    @Environment(\.scenePhase) private var scenePhase
    
    init(viewModel: ProductsListViewModel) {
        _viewModel = State(initialValue: viewModel)
    }
    
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                messagesSection
                if viewModel.hasAuthorizedRead {
                    heroSection
                    metricsSection
                }
                searchSection
                productsContent
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 30)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .nexoKeyboardDismissable()
        .navigationTitle("Productos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if viewModel.canManageProducts {
                    Button {
                        viewModel.isShowingAdoption = true
                    } label: {
                        Label("Agregar desde catálogo", systemImage: "plus.circle.fill")
                    }
                    .disabled(!viewModel.canOpenChildren)
                    
                    }
                    Button {
                        NexoKeyboard.dismiss()
                        requestProductsRefresh()
                    } label: {
                        Label("Actualizar", systemImage: "arrow.clockwise")
                    }
                    .disabled(viewModel.isLoading)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .refreshable {
            requestProductsRefresh()
        }
        .onAppear { surfaceIsVisible = true; recordCatalogGate("appear") }
        .task(id: readLifecycle) {
            recordCatalogGate("task_enter", taskCancelled: Task.isCancelled)
            defer { recordCatalogGate("task_exit", taskCancelled: Task.isCancelled) }
            guard !Task.isCancelled, readLifecycle.canRead else { return }
            await viewModel.resume()
        }
        .onChange(of: readLifecycle, initial: true) { _, _ in
            recordCatalogGate("lifecycle")
        }
        .onChange(of: viewModel.contextIsCurrent) { _, current in
            if !current { viewModel.invalidateContext(); selectedProduct = nil }
        }
        .onChange(of: viewModel.isSurfaceActive) { _, active in
            if !active { viewModel.suspend(); selectedProduct = nil }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { viewModel.suspend(); selectedProduct = nil }
        }
        .onDisappear {
            surfaceIsVisible = false
            recordCatalogGate("disappear")
            if selectedProduct == nil && viewModel.editingProduct == nil && !viewModel.isShowingAdoption {
                viewModel.suspend()
            }
        }
        .onChange(of: viewModel.accessGeneration) { _, _ in
            selectedProduct = nil
        }
        .sheet(isPresented: $viewModel.isShowingAdoption) {
            let generation = viewModel.accessGeneration
            NavigationStack {
                MasterCatalogAdoptionView(
                    viewModel: MasterCatalogAdoptionViewModel(
                        organizationId: viewModel.organizationId,
                        branchId: viewModel.branchId,
                        activityId: viewModel.activityId,
                        repository: viewModel.repository,
                        taxProfiles: viewModel.visibleTaxProfiles,
                        effectivePermissions: viewModel.effectivePermissions,
                        catalogRevision: viewModel.catalogRevision,
                        isContextCurrent: { viewModel.canManageProducts && viewModel.canUseSnapshot(generation: generation) && viewModel.isShowingAdoption },
                        onAccessDenied: { _ in viewModel.receiveChildDenial(generation: generation) }
                    ),
                    onSaved: { _ in
                        Task { await viewModel.reloadAfterChild(generation: generation) }
                    }
                )
            }
        }
        .sheet(item: $selectedProduct) { product in
            let generation = viewModel.accessGeneration
            NavigationStack {
                ProductDetailView(
                    viewModel: ProductDetailViewModel(
                        product: product,
                        organizationId: viewModel.organizationId,
                        branchId: viewModel.branchId,
                        activityId: viewModel.activityId,
                        catalogRevision: viewModel.catalogRevision,
                        repository: viewModel.repository,
                        inventoryRepository: viewModel.inventoryRepository,
                        effectivePermissions: viewModel.effectivePermissions,
                        isContextCurrent: { viewModel.canUseSnapshot(generation: generation) && selectedProduct?.id == product.id },
                        onAccessDenied: { viewModel.receiveChildDenial(generation: generation) },
                        scopedReadBranchId: viewModel.scopedReadBranchId
                    ),
                    exportsRepository: viewModel.exportsRepository,
                    onSaved: { _ in
                        Task { await viewModel.reloadAfterChild(generation: generation) }
                    }
                )
            }
        }
        .sheet(item: $viewModel.editingProduct) { product in
            let generation = viewModel.accessGeneration
            NavigationStack {
                ProductFormView(
                    viewModel: ProductFormViewModel(
                        mode: .edit(product),
                        organizationId: viewModel.organizationId,
                        branchId: viewModel.branchId,
                        activityId: viewModel.activityId,
                        repository: viewModel.repository,
                        taxProfiles: viewModel.visibleTaxProfiles,
                        effectivePermissions: viewModel.effectivePermissions,
                        catalogRevision: viewModel.catalogRevision,
                        isContextCurrent: { viewModel.canManageProducts && viewModel.canUseSnapshot(generation: generation) && viewModel.editingProduct?.id == product.id },
                        onAccessDenied: { _ in viewModel.receiveChildDenial(generation: generation) }
                    ),
                    onSaved: { _ in
                        Task { await viewModel.reloadAfterChild(generation: generation) }
                    }
                )
            }
        }
    }
    
    private func recordCatalogGate(_ event: String, taskCancelled: Bool = false) {
        #if DEBUG
        let phase: String
        switch scenePhase {
        case .active: phase = "active"
        case .inactive: phase = "inactive"
        case .background: phase = "background"
        @unknown default: phase = "unknown"
        }
        NexoCatalogGateDiagnostics.record(.init(timestamp: Date().timeIntervalSince1970,
            event: event, visible: surfaceIsVisible, scenePhase: phase,
            surfaceActive: viewModel.isSurfaceActive, contextCurrent: viewModel.contextIsCurrent,
            authorizedRead: viewModel.hasAuthorizedRead, loading: viewModel.isLoading,
            accessDenied: viewModel.isAccessDenied, visibleCount: viewModel.visibleProducts.count,
            containsAgua: viewModel.visibleProducts.contains { $0.name.caseInsensitiveCompare("Agua") == .orderedSame },
            generation: viewModel.accessGeneration, taskCancelled: taskCancelled))
        #endif
    }

    private var readLifecycle: ProductsReadLifecycle {
        ProductsReadLifecycle(isVisible: surfaceIsVisible, sceneIsActive: scenePhase == .active,
            surfaceIsActive: viewModel.isSurfaceActive, contextIsCurrent: viewModel.contextIsCurrent,
            refreshGeneration: refreshGeneration)
    }

    private func requestProductsRefresh() {
        recordCatalogGate("refresh")
        // Retry through the same cancellable task that owns visibility and foreground loading.
        guard readLifecycle.canRead else { return }
        refreshGeneration &+= 1
    }

    @ViewBuilder
    private var messagesSection: some View {
        if let error = viewModel.errorMessage, !error.isEmpty {
            ProductsSurfaceCard {
                NexoMessageBanner(error, style: .error)
            }
        }
        
        if let success = viewModel.visibleSuccessMessage, !success.isEmpty {
            ProductsSurfaceCard {
                NexoMessageBanner(success, style: .success)
            }
        }
    }
    
    private var heroSection: some View {
        ProductsHeroCard(
            totalCount: viewModel.visibleProducts.count,
            availableCount: availableProductsCount,
            blockedCount: blockedProductsCount,
            canManage: viewModel.canManageProducts,
            onAdd: { if viewModel.canManageProducts { viewModel.isShowingAdoption = true } }
        )
    }
    
    private var metricsSection: some View {
        ProductsMetricsRow(
            totalCount: viewModel.visibleProducts.count,
            availableCount: availableProductsCount,
            blockedCount: blockedProductsCount
        )
    }
    
    private var searchSection: some View {
        ProductsSurfaceCard {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    ProductsSearchField(
                        text: $viewModel.query,
                        placeholder: "Nombre, SKU, código de barras o referencia"
                    ) {
                        NexoKeyboard.dismiss()
                        requestProductsRefresh()
                    }
                    
                    Button {
                        NexoKeyboard.dismiss()
                        requestProductsRefresh()
                    } label: {
                        Image(systemName: viewModel.isLoading ? "hourglass" : "slider.horizontal.3")
                            .font(.headline)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.roundedRectangle(radius: 16))
                    .disabled(viewModel.isLoading)
                    .accessibilityLabel("Aplicar filtros")
                }
                
                Picker("Estado", selection: $viewModel.filter) {
                    ForEach(ProductsListViewModel.Filter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: viewModel.filter) { _, _ in
                    requestProductsRefresh()
                }
            }
        }
    }
    
    @ViewBuilder
    private var productsContent: some View {
        if viewModel.isAccessDenied {
            ContentUnavailableView(
                    "Acceso restringido",
                    systemImage: "lock.fill",
                    description: Text(BusinessReadAccessState.restrictedMessage)
                )
        } else if viewModel.isLoading && viewModel.visibleProducts.isEmpty {
            ProductsLoadingCard()
        } else if !viewModel.hasAuthorizedRead {
            ContentUnavailableView {
                Label("Productos sin verificar", systemImage: "arrow.clockwise")
            } description: {
                Text("Actualiza para consultar los productos con estos filtros.")
            } actions: {
                Button("Actualizar productos") {
                    requestProductsRefresh()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!readLifecycle.canRead || viewModel.isLoading)
            }
        } else if viewModel.visibleProducts.isEmpty {
            ProductsEmptyCatalogCard(canManage: viewModel.canManageProducts) {
                if viewModel.canManageProducts { viewModel.isShowingAdoption = true }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Lista de productos")
                        .font(.headline)
                    
                    Text(productsListSubtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
                
                LazyVStack(spacing: 10) {
                    ForEach(viewModel.visibleProducts) { product in
                        ProductListRowCard(
                            product: product,
                            canEdit: viewModel.canManageProducts,
                            onOpen: {
                                guard viewModel.canSelect(product) else { return }
                                selectedProduct = product
                            },
                            onEdit: {
                                guard viewModel.canManageProducts, viewModel.canSelect(product) else { return }
                                viewModel.editingProduct = product
                            }
                        )
                    }
                }
            }
        }
    }
    
    private var availableProductsCount: Int {
        viewModel.visibleProducts.filter(\.productsIsActive).count
    }
    
    private var blockedProductsCount: Int {
        viewModel.visibleProducts.filter(\.productsIsBlockedForProductsUI).count
    }
    
    private var productsListSubtitle: String {
        let count = viewModel.visibleProducts.count
        let suffix = count == 1 ? "producto" : "productos"
        let page = viewModel.visibleHasMore ? " Mostrando \(count) de \(viewModel.visibleTotal); ajusta la búsqueda para ver otros resultados." : ""
        let action = viewModel.canManageProducts ? "Abre el detalle para administrar el producto." : "Abre el detalle para consultar el producto."
        return "\(count) \(suffix) mostrados. \(action)\(page)"
    }
}

private struct ProductsHeroCard: View {
    let totalCount: Int
    let availableCount: Int
    let blockedCount: Int
    let canManage: Bool
    let onAdd: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                ProductsIconBadge(systemImage: "shippingbox.fill", tint: .accentColor)
                
                VStack(alignment: .leading, spacing: 5) {
                    Text("CATÁLOGO DEL NEGOCIO")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .tracking(0.6)
                    
                    Text(canManage ? "Productos del negocio" : "Productos de la sucursal")
                        .font(.title2.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    
                    Text(canManage ? "Agrega productos y configura sus precios, disponibilidad e impuestos." : "Consulta nombres, precios y disponibilidad. Este acceso es solo de consulta.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Spacer(minLength: 0)
            }
            
            if canManage {
            Button(action: onAdd) {
                Label("Agregar desde catálogo maestro", systemImage: "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            }
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [
                    Color.teal.opacity(0.16),
                    Color(uiColor: .secondarySystemGroupedBackground)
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

private struct ProductsMetricsRow: View {
    let totalCount: Int
    let availableCount: Int
    let blockedCount: Int
    
    var body: some View {
        HStack(spacing: 10) {
            ProductsMetricCard(title: "Mostrados", value: "\(totalCount)", systemImage: "shippingbox.fill", tint: .accentColor)
            ProductsMetricCard(title: "Disponibles", value: "\(availableCount)", systemImage: "checkmark.circle.fill", tint: .green)
            ProductsMetricCard(title: "Bloqueados", value: "\(blockedCount)", systemImage: "lock.fill", tint: .orange)
        }
    }
}

private struct ProductsMetricCard: View {
    let title: String
    let value: String
    let systemImage: String
    let tint: Color
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: systemImage)
                .font(.headline.weight(.semibold))
                .foregroundStyle(tint)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.10))
        )
    }
}

private struct ProductsSurfaceCard<Content: View>: View {
    private let title: String?
    private let subtitle: String?
    private let content: Content
    
    init(
        title: String? = nil,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if title != nil || subtitle != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if let title {
                        Text(title)
                            .font(.headline)
                    }
                    
                    if let subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06))
        )
    }
}

private struct ProductsSearchField: View {
    @Binding var text: String
    let placeholder: String
    let onSubmit: () -> Void
    
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            
            TextField(placeholder, text: $text)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit(onSubmit)
            
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    text = ""
                    onSubmit()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Limpiar búsqueda")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05))
        )
    }
}

private struct ProductListRowCard: View {
    let product: BusinessProduct
    let canEdit: Bool
    let onOpen: () -> Void
    let onEdit: () -> Void
    
    var body: some View {
        HStack(spacing: 12) {
            ProductsIconBadge(
                systemImage: iconSystemImage,
                tint: statusTint
            )
            
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(product.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        
                        HStack(spacing: 6) {
                            ProductsCompactPill(title: typeLabel, tint: .secondary)
                            ProductsCompactPill(title: product.productsDisplayStatus, tint: statusTint, leadingDot: true)
                        }
                    }
                    
                    Spacer(minLength: 8)
                    
                    Text(product.productsDisplayPrice)
                        .font(.headline.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                
                HStack(spacing: 6) {
                    if let taxLabel {
                        Text(taxLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    
                    if taxLabel != nil {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    
                    Text(product.productsSourceLabelForProductsUI)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            
            VStack(spacing: 14) {
                Menu {
                    Button(action: onOpen) {
                        Label("Ver detalle", systemImage: "doc.text.magnifyingglass")
                    }
                    
                    if canEdit {
                        Button(action: onEdit) { Label("Editar producto", systemImage: "pencil") }
                    }
                    
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 28)
                }
                .buttonStyle(.plain)
                
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05))
        )
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture(perform: onOpen)
    }
    
    private var iconSystemImage: String {
        switch product.type?.uppercased() {
        case "SERVICE", "LABOR": "wrench.and.screwdriver.fill"
        case "PART": "gearshape.2.fill"
        case "KIT", "COMBO": "square.stack.3d.up.fill"
        case "PACKAGE": "shippingbox.and.arrow.backward.fill"
        default: product.productsIsActive ? "shippingbox.fill" : "shippingbox"
        }
    }
    
    private var typeLabel: String {
        switch product.type?.uppercased() {
        case "SERVICE": return "Servicio"
        case "LABOR": return "Mano de obra"
        case "PART": return "Repuesto"
        case "KIT": return "Kit"
        case "COMBO": return "Combo"
        case "PACK", "PACKAGE": return "Pack"
        default: return "Producto"
        }
    }
    
    private var taxLabel: String? {
        product.taxProfileName?.nilIfEmptyForProductsUI
        ?? product.taxProfileCode?.nilIfEmptyForProductsUI
    }
    
    private var statusTint: Color {
        if product.productsIsBlockedForProductsUI {
            return .orange
        }
        return product.productsIsActive ? .green : .secondary
    }
}

private struct ProductDetailView: View {
    @State private var viewModel: ProductDetailViewModel
    @State private var editorGeneration: UInt64?
    @State private var inventoryGeneration: UInt64?
    @State private var pauseGeneration: UInt64?
    @State private var isShowingPauseConfirmation = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    private let exportsRepository: BusinessExportsRepository?
    private let onSaved: (BusinessProduct) -> Void

    init(viewModel: ProductDetailViewModel, exportsRepository: BusinessExportsRepository?, onSaved: @escaping (BusinessProduct) -> Void) {
        _viewModel = State(initialValue: viewModel)
        self.exportsRepository = exportsRepository
        self.onSaved = onSaved
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if let message = viewModel.errorMessage { NexoMessageBanner(message, style: .error) }
                if let message = viewModel.successMessage { NexoMessageBanner(message, style: .success) }
                if let product = viewModel.product {
                    productContent(product)
                } else if viewModel.isLoading || viewModel.isChangingStatus {
                    ProgressView("Verificando producto…").padding()
                } else {
                    ContentUnavailableView(viewModel.isAccessDenied ? "Acceso restringido" : "Producto sin verificar",
                        systemImage: "lock.doc", description: Text("Actualiza para consultar los datos vigentes del producto."))
                    Button("Actualizar") { Task { await viewModel.load() } }.buttonStyle(.borderedProminent)
                }
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 28)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Detalle del producto")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await viewModel.load() }
        .task { if scenePhase == .active { await viewModel.resume() } }
        .onDisappear {
            if editorGeneration == nil && inventoryGeneration == nil { viewModel.suspend() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { viewModel.suspend() }
            else { Task { await viewModel.resume() } }
        }
        .onChange(of: viewModel.contextIsCurrent) { _, current in
            if !current { viewModel.invalidateContext() }
        }
        .onChange(of: viewModel.accessGeneration) { _, _ in
            editorGeneration = nil; inventoryGeneration = nil; pauseGeneration = nil; isShowingPauseConfirmation = false
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cerrar") { viewModel.invalidateContext(); dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await viewModel.load() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(viewModel.isLoading || viewModel.isChangingStatus)
                    .accessibilityLabel("Actualizar producto")
            }
        }
        .sheet(isPresented: Binding(get: { editorGeneration != nil }, set: { if !$0 { editorGeneration = nil } })) {
            if let generation = editorGeneration, let product = viewModel.product, viewModel.canUseSnapshot(generation: generation) {
                NavigationStack {
                    ProductFormView(
                        viewModel: ProductFormViewModel(mode: .edit(product), organizationId: viewModel.organizationId,
                            branchId: viewModel.branchId, activityId: viewModel.activityId, repository: viewModel.repository,
                            taxProfiles: [], effectivePermissions: viewModel.effectivePermissions, catalogRevision: viewModel.catalogRevision,
                            isContextCurrent: { editorGeneration == generation && viewModel.canUseSnapshot(generation: generation) },
                            onAccessDenied: { _ in viewModel.receiveChildDenial(generation: generation) }),
                        onSaved: { updated in
                            guard editorGeneration == generation else { return }
                            Task {
                                if let confirmed = await viewModel.reloadAfterEdit(updated, generation: generation), viewModel.canPublish(confirmed) {
                                    onSaved(confirmed)
                                }
                            }
                        })
                }
            }
        }
        .navigationDestination(isPresented: Binding(get: { inventoryGeneration != nil }, set: { if !$0 { inventoryGeneration = nil } })) {
            if let generation = inventoryGeneration, let item = viewModel.inventoryItem,
               viewModel.canUseInventory(generation: generation, balanceId: item.id) {
                ProductInventoryDestination(owner: viewModel, item: item, generation: generation, exportsRepository: exportsRepository)
            }
        }
        .confirmationDialog("Pausar producto", isPresented: $isShowingPauseConfirmation, titleVisibility: .visible) {
            Button("Pausar", role: .destructive) {
                let generation = pauseGeneration
                Task { await changeStatus(active: false, generation: generation) }
            }
            Button("Cancelar", role: .cancel) { pauseGeneration = nil }
        } message: {
            Text("El producto dejará de aparecer para la venta y conservará su historial.")
        }
    }

    @ViewBuilder
    private func productContent(_ product: BusinessProduct) -> some View {
        detailHeader(product)
        ProductDetailSection(title: "Información general", systemImage: "doc.text", tint: .accentColor) {
            ProductDetailRow(title: "Nombre comercial", value: product.name)
            ProductDetailRow(title: "Código del producto", value: product.productsPrimaryCode ?? "Sin código")
            ProductDetailRow(title: "Tipo", value: typeLabel(product))
            ProductDetailRow(title: "Catálogo 25R", value: "SKU/código, precio y tributación validados por backend")
            ProductDetailRow(title: "Origen", value: product.productsSourceLabelForProductsUI)
        }

        ProductDetailSection(title: "Identidad extendida", systemImage: "barcode.viewfinder", tint: .blue) {
            ProductDetailRow(title: "SKU / barras", value: product.v1cExtendedIdentitySummary)
            ProductDetailRow(title: "Descripción", value: product.v1cDescriptionSummary)
            ProductDetailRow(title: "Tags / búsqueda", value: product.v1cTagsSummary)
        }
        
        ProductDetailSection(title: "Venta y precio", systemImage: "dollarsign.circle", tint: .green) {
            ProductDetailRow(title: "Precio de venta", value: product.productsDisplayPrice)
            ProductDetailRow(title: "Moneda", value: product.price?.currency ?? "USD")
            ProductDetailRow(title: "Unidad de medida", value: "Unidad")
        }

        if viewModel.canReadInventory { inventorySummarySection }

        ProductDetailSection(title: "ProductModel V1C", systemImage: "square.stack.3d.up", tint: .indigo) {
            ProductDetailRow(title: "Media", value: product.v1cMediaSummary)
            ProductDetailRow(title: "Relacionados", value: product.v1cRelatedItemsSummary)
            ProductDetailRow(title: "Pack / combo", value: product.v1cBundleSummary)
            ProductDetailRow(title: "Pricing / promos", value: product.v1cCommercialReadinessSummary)
            ProductDetailRow(title: "Costo / margen", value: product.v1cCostMarginPermissionSummary)
        }
        
        ProductDetailSection(title: "Tributación", systemImage: "percent", tint: .purple) {
            ProductDetailRow(title: "Perfil tributario", value: product.taxProfileName ?? product.taxProfileCode ?? "No configurado")
            ProductDetailRow(title: "Código tributario", value: product.taxProfileCode ?? "No configurado")
            ProductDetailRow(title: "Regla", value: "Calculada por servidor")
            ProductDetailRow(title: "Venta", value: "El backend valida sellability, precio e impuestos antes de cobrar")
        }
        
        ProductDetailSection(title: "Disponibilidad", systemImage: "checkmark.seal", tint: statusTint(product)) {
            ProductDetailStatusRow(title: "Estado", value: product.productsDisplayStatus, tint: statusTint(product))
            ProductDetailRow(title: "Estado local", value: product.localStatus ?? product.status ?? "Sin estado")
            ProductDetailRow(title: "Estado maestro", value: product.masterStatus ?? "No informado")
            ProductDetailRow(title: "Estado efectivo", value: product.effectiveStatus ?? "No informado")
            ProductDetailRow(title: "Costo/margen", value: "Dato sensible: visible solo con permisos de catálogo financiero")
            if let reason = product.productsAvailabilityReason {
                ProductDetailRow(title: "Motivo", value: reason)
            }
        }
        
        if viewModel.canEdit { detailActions(product) }
        else { Label("Solo consulta", systemImage: "eye").foregroundStyle(.secondary) }
    }

    private func detailHeader(_ product: BusinessProduct) -> some View {
        HStack(spacing: 14) {
            ProductsIconBadge(systemImage: detailIconSystemImage(product), tint: statusTint(product))
                .frame(width: 58, height: 58)
            
            VStack(alignment: .leading, spacing: 7) {
                Text(product.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                
                HStack(spacing: 6) {
                    ProductsCompactPill(title: typeLabel(product), tint: .secondary)
                    ProductsCompactPill(title: product.productsDisplayStatus, tint: statusTint(product), leadingDot: true)
                }
                
                Text(product.productsSourceLabelForProductsUI)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            
            Spacer(minLength: 8)
            
            VStack(alignment: .trailing, spacing: 3) {
                Text(product.productsDisplayPrice)
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                
                Text("Precio de venta")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05))
        )
    }


    private var inventorySummarySection: some View {
        ProductDetailSection(title: "Inventario", systemImage: "shippingbox.fill", tint: .blue) {
            if let message = viewModel.inventoryErrorMessage {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else if let summary = viewModel.stockSummary {
                ProductDetailRow(title: "Estado", value: summary.status)
                if summary.hasStockProfile != false {
                    ProductDetailRow(title: "Disponible", value: summary.available)
                    ProductDetailRow(title: "En mano", value: summary.onHand)
                    ProductDetailRow(title: "Reservado", value: summary.reserved)
                    ProductDetailRow(title: "Mínimo", value: summary.minimum)
                    ProductDetailRow(title: "Política", value: summary.policy)
                }
                if summary.costVisible {
                    ProductDetailRow(title: "Costo promedio", value: summary.averageCost ?? "Sin dato")
                    if let value = summary.referenceValue { ProductDetailRow(title: "Valor de referencia", value: value) }
                } else { Label("Costes restringidos", systemImage: "lock").foregroundStyle(.secondary) }
                if viewModel.canOpenInventory {
                    Button { inventoryGeneration = viewModel.accessGeneration } label: {
                        Label("Ver stock y movimientos", systemImage: "arrow.right.circle.fill")
                    }.buttonStyle(.borderedProminent)
                }
            } else if viewModel.hasVerifiedStockLookup {
                Text("No hay un registro de stock disponible en esta consulta.").foregroundStyle(.secondary)
            } else {
                Text("Stock sin verificar").foregroundStyle(.secondary)
            }
            Button("Actualizar producto y stock") { Task { await viewModel.load() } }
                .disabled(viewModel.isLoading || viewModel.isChangingStatus)
        }
    }

    private func detailActions(_ product: BusinessProduct) -> some View {
        VStack(spacing: 10) {
            Button { editorGeneration = viewModel.accessGeneration } label: {
                Label("Editar producto", systemImage: "pencil").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!viewModel.canEdit)
            if viewModel.canChangeStatus(active: false) {
                Button { pauseGeneration = viewModel.accessGeneration; isShowingPauseConfirmation = true } label: {
                    Label("Pausar producto", systemImage: "pause.circle").frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).controlSize(.large)
            } else if viewModel.canChangeStatus(active: true) {
                Button {
                    let generation = viewModel.accessGeneration
                    Task { await changeStatus(active: true, generation: generation) }
                } label: {
                    Label("Activar producto", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).controlSize(.large)
            } else {
                Label("Sin cambios de estado disponibles", systemImage: "lock").foregroundStyle(.secondary)
            }
        }
    }

    @MainActor
    private func changeStatus(active: Bool, generation: UInt64?) async {
        guard let generation, viewModel.canUseSnapshot(generation: generation) else { return }
        if let confirmed = await viewModel.changeStatus(active: active), viewModel.canPublish(confirmed) { onSaved(confirmed) }
    }

    private func detailIconSystemImage(_ product: BusinessProduct) -> String {
        switch product.type?.uppercased() {
        case "SERVICE": "wrench.and.screwdriver.fill"
        case "PACKAGE": "shippingbox.and.arrow.backward.fill"
        default: product.productsIsActive ? "shippingbox.fill" : "shippingbox"
        }
    }
    
    private func typeLabel(_ product: BusinessProduct) -> String {
        switch product.type?.uppercased() {
        case "SERVICE": return "Servicio"
        case "LABOR": return "Mano de obra"
        case "PART": return "Repuesto"
        case "KIT": return "Kit"
        case "COMBO": return "Combo"
        case "PACK", "PACKAGE": return "Pack"
        default: return "Producto"
        }
    }
    
    private func statusTint(_ product: BusinessProduct) -> Color {
        if product.productsIsBlockedForProductsUI {
            return .orange
        }
        return product.productsIsActive ? .green : .secondary
    }
}

private struct ProductInventoryDestination: View {
    @Bindable private var owner: ProductDetailViewModel
    @State private var child: InventoryItemDetailViewModel
    private let generation: UInt64
    private let balanceId: String

    init(owner: ProductDetailViewModel, item: InventoryItem, generation: UInt64, exportsRepository: BusinessExportsRepository?) {
        _owner = Bindable(wrappedValue: owner)
        self.generation = generation
        self.balanceId = item.id
        _child = State(initialValue: InventoryItemDetailViewModel(organizationId: owner.organizationId, branchId: owner.branchId,
            catalogRevision: owner.catalogRevision, item: item, effectivePermissions: owner.effectivePermissions,
            inventoryRepository: owner.inventoryRepository, exportsRepository: exportsRepository,
            onAccessDenied: { owner.receiveChildDenial(generation: generation) },
            onItemChanged: { _ = owner.acceptInventoryUpdate($0, generation: generation) }))
    }
    private var isCurrent: Bool { owner.canUseInventory(generation: generation, balanceId: balanceId) }
    var body: some View {
        Group {
            if isCurrent {
                InventoryItemDetailView(viewModel: child,
                    onItemUpdated: { _ = owner.acceptInventoryUpdate($0, generation: generation) })
            } else {
                ContentUnavailableView("Registro sin verificar", systemImage: "lock.fill",
                    description: Text("Vuelve a Productos para consultar el registro vigente."))
            }
        }
        .onChange(of: isCurrent) { _, current in if !current { child.conceal() } }
        .onDisappear { child.conceal() }
    }
}

private struct ProductDetailSection<Content: View>: View {
    let title: String
    let systemImage: String
    let tint: Color
    let content: Content
    
    init(
        title: String,
        systemImage: String,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.content = content()
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                
                Text(title)
                    .font(.headline)
                
                Spacer()
            }
            
            VStack(spacing: 0) {
                content
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05))
        )
    }
}

private struct ProductDetailRow: View {
    let title: String
    let value: String
    
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            
            Spacer(minLength: 16)
            
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Divider()
                .opacity(0.65)
        }
    }
}

private struct ProductDetailStatusRow: View {
    let title: String
    let value: String
    let tint: Color
    
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            
            Spacer(minLength: 16)
            
            HStack(spacing: 6) {
                Circle()
                    .fill(tint)
                    .frame(width: 8, height: 8)
                
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Divider()
                .opacity(0.65)
        }
    }
}

private struct ProductsStatusActionLabel: View {
    let title: String
    let systemImage: String
    let isLoading: Bool
    
    var body: some View {
        HStack(spacing: 8) {
            if isLoading {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: systemImage)
            }
            Text(title)
        }
    }
}

private struct ProductsCompactPill: View {
    let title: String
    let tint: Color
    var leadingDot = false
    
    var body: some View {
        HStack(spacing: 5) {
            if leadingDot {
                Circle()
                    .fill(tint)
                    .frame(width: 7, height: 7)
            }
            
            Text(title)
                .lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

private struct ProductsEmptyCatalogCard: View {
    let canManage: Bool
    let onAdd: () -> Void
    
    var body: some View {
        ProductsSurfaceCard {
            VStack(alignment: .leading, spacing: 14) {
                ProductsIconBadge(systemImage: "shippingbox.and.arrow.backward", tint: .accentColor)
                
                VStack(alignment: .leading, spacing: 6) {
                    Text("No hay productos con estos filtros")
                        .font(.headline)
                    
                    Text(canManage ? "Cambia los filtros o agrega un producto desde el catálogo maestro." : "Cambia la búsqueda o el estado para consultar otros productos.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                if canManage {
                Button(action: onAdd) {
                    Label("Agregar primer producto", systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                }
            }
        }
    }
}

private struct ProductsLoadingCard: View {
    var body: some View {
        ProductsSurfaceCard {
            HStack(spacing: 12) {
                ProgressView()
                
                VStack(alignment: .leading, spacing: 3) {
                    Text("Cargando productos…")
                        .font(.headline)
                    
                    Text("Estamos consultando el catálogo operativo del negocio.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
        }
    }
}

private struct ProductsIconBadge: View {
    let systemImage: String
    let tint: Color
    
    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 46, height: 46)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

private extension BusinessProduct {
    var productsIsBlockedForProductsUI: Bool {
        if let canSell, canSell == false, canActivate == false {
            return true
        }
        let effective = effectiveStatus?.lowercased() ?? ""
        let master = masterStatus?.lowercased() ?? ""
        return effective.contains("master")
        || effective.contains("blocked")
        || effective.contains("removed")
        || effective.contains("legacy")
        || effective.contains("needs_review")
        || master == "draft"
        || master == "paused"
        || master == "archived"
        || master == "disabled"
        || master == "removed"
        || master == "blocked"
        || master == "missing_master"
        || master == "orphan"
    }

    var productsBlockedActionTitleForProductsUI: String {
        switch effectiveStatus?.lowercased() {
        case "draft_by_master":
            return "En preparación por catálogo"
        case "paused_by_master", "blocked_by_master", "disabled_by_master":
            return "Pausado por catálogo maestro"
        case "removed_by_master":
            return "Retirado del catálogo maestro"
        case "legacy_needs_review", "local_needs_review":
            return "Requiere revisión"
        default:
            return "No se puede activar"
        }
    }
    
    var productsSourceLabelForProductsUI: String {
        let sourceValue = source?.lowercased() ?? ""
        if sourceValue.contains("master") || masterCatalogItemId?.nilIfEmptyForProductsUI != nil {
            return "Origen: Catálogo maestro"
        }
        if sourceValue.contains("admin") {
            return "Origen: Semilla admin"
        }
        if sourceValue.contains("legacy") {
            return "Origen: Producto legacy"
        }
        if sourceValue.contains("migrated") {
            return "Origen: Migrado"
        }
        return "Origen: Local"
    }
}

private extension String {
    var nilIfEmptyForProductsUI: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}


private extension BusinessProduct {
    var v1cExtendedIdentitySummary: String {
        let values = [
            labeledV1C("SKU", sku),
            labeledV1C("Barcode", barcode),
            labeledV1C("EAN", v1cAttributeValue(for: ["ean", "ean13", "ean_13", "gtin", "upc", "isbn"])),
            labeledV1C("Ref", v1cAttributeValue(for: ["internalCode", "internal_code", "supplierCode", "supplier_code", "alternateCode", "alternateCodes"]))
        ].compactMap { $0 }
        return values.isEmpty ? "Sin identificadores extendidos aún" : values.joined(separator: " · ")
    }

    var v1cDescriptionSummary: String {
        itemDescription?.nilIfEmptyForProductsUI
        ?? v1cAttributeValue(for: ["shortDescription", "short_description", "publicDescription", "public_description", "description"])
        ?? "Sin descripción comercial"
    }

    var v1cTagsSummary: String {
        v1cAttributeValue(for: ["tags", "searchTags", "search_tags", "searchKeywords", "search_keywords", "keywords"])
        ?? "Sin tags visibles"
    }

    var v1cMediaSummary: String {
        if let value = v1cAttributeValue(for: ["primaryImageUrl", "primary_image_url", "imageUrl", "image_url", "media", "images", "objectPath", "object_path"]) {
            return "Metadata presente: \(value)"
        }
        return "Sin imagen/media visible; carga de archivos queda para fase futura"
    }

    var v1cRelatedItemsSummary: String {
        v1cAttributeValue(for: ["relatedItems", "related_items", "accessories", "compatibleWith", "compatible_with", "crossSell", "cross_sell"])
        ?? "Sin relacionados navegables todavía"
    }

    var v1cBundleSummary: String {
        let upperType = type?.uppercased() ?? ""
        if ["KIT", "COMBO", "PACK", "PACKAGE", "SERVICE_PACKAGE"].contains(upperType) {
            return "\(upperType.readableV1CLabel): se vende como una línea; inventario por componentes entra en 26R"
        }
        if let value = v1cAttributeValue(for: ["bundle", "components", "combo"] ) {
            return "Metadata preparada: \(value)"
        }
        return "No configurado como pack/combo"
    }

    var v1cCommercialReadinessSummary: String {
        v1cAttributeValue(for: ["pricingMetadata", "pricing_metadata", "commercialMetadata", "commercial_metadata", "promotionReady", "promotion_ready", "compareAtPrice", "compare_at_price", "offer", "discountReadiness"])
        ?? "Preparado para metadata; sin motor de promociones automáticas"
    }

    var v1cCostMarginPermissionSummary: String {
        if v1cAttributeValue(for: ["cost", "unitCost", "unit_cost", "margin", "marginPercent", "margin_percent", "costAmount"]) != nil {
            return "Metadata sensible presente; mostrar valores solo con permisos"
        }
        return "Dato sensible permission-gated; no se muestra sin permiso"
    }

    private func labeledV1C(_ label: String, _ value: String?) -> String? {
        guard let clean = value?.nilIfEmptyForProductsUI else { return nil }
        return "\(label): \(clean)"
    }

    private func v1cAttributeValue(for keys: [String]) -> String? {
        for key in keys {
            if let direct = attributes[key]?.nilIfEmptyForProductsUI {
                return direct
            }
            let folded = key.lowercased()
            if let match = attributes.first(where: { $0.key.lowercased() == folded })?.value.nilIfEmptyForProductsUI {
                return match
            }
        }
        return nil
    }
}

private extension String {
    var readableV1CLabel: String {
        replacingOccurrences(of: "_", with: " ")
            .lowercased()
            .capitalized
    }
}

// A single structured task owns initial loading and foreground resumption.
struct ProductsReadLifecycle: Equatable {
    let isVisible: Bool
    let sceneIsActive: Bool
    let surfaceIsActive: Bool
    let contextIsCurrent: Bool
    let refreshGeneration: UInt64
    var canRead: Bool { isVisible && sceneIsActive && surfaceIsActive && contextIsCurrent }
}


#if DEBUG
// Temporary local diagnostics. No credentials, identities, queries or product rows.
@MainActor
enum NexoCatalogGateDiagnostics {
    struct Frame: Codable, Equatable {
        let timestamp: Double
        let event: String
        let visible: Bool
        let scenePhase: String
        let surfaceActive: Bool
        let contextCurrent: Bool
        let authorizedRead: Bool
        let loading: Bool
        let accessDenied: Bool
        let visibleCount: Int
        let containsAgua: Bool
        let generation: UInt64
        let taskCancelled: Bool
    }
    struct Envelope: Codable {
        let schema: Int
        let buildTag: String
        let runID: String
        let frames: [Frame]
    }
    private static let runID = UUID().uuidString
    private static var recentFrames: [Frame] = []
    static let maximumFrames = 96
    static func encoded(frames: [Frame]) throws -> Data {
        let payload = Envelope(schema: 317, buildTag: "NEXO_C_CATALOG_GATES_V317",
            runID: runID, frames: Array(frames.suffix(maximumFrames)))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(payload)
    }
    static func persist(frames: [Frame], to destination: URL) throws {
        let data = try encoded(frames: frames)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: destination, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
    }
    static func record(_ frame: Frame) {
        recentFrames.append(frame)
        if recentFrames.count > maximumFrames { recentFrames.removeFirst(recentFrames.count - maximumFrames) }
        guard let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let destination = cache.appendingPathComponent("NexoCDiagnostics", isDirectory: true)
            .appendingPathComponent("catalog_navigation_v317.json")
        try? persist(frames: recentFrames, to: destination)
    }
}
#endif
