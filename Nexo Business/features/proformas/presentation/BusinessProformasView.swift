import SwiftUI
import UIKit

struct BusinessProformasView: View {
    @State private var viewModel: BusinessProformasViewModel
    @Environment(\.scenePhase) private var scenePhase
    private let proformasRepository: BusinessProformasRepository
    private let productsRepository: ProductsRepository
    private let customersRepository: CustomersRepository
    private let salesRepository: SalesRepository
    private let salesHistoryRepository: SalesHistoryRepository
    private let cashRepository: CashRepository
    private let paymentsRepository: PaymentsRepository
    private let receivablesRepository: ReceivablesRepository
    private let documentsRepository: BusinessDocumentsRepository

    @State private var isShowingCreateForm = false
    @State private var selectedProformaForDetail: BusinessProforma?
    @State private var pendingProformaToOpen: BusinessProforma?
    @State private var preparedDetail: BusinessProformaDetailViewModel?
    @State private var creationModel: BusinessProformaFormViewModel?
    @State private var creationGeneration: UInt64?
    @State private var creationID: UUID?
    @State private var surfaceIsVisible = false

    init(
        viewModel: BusinessProformasViewModel,
        proformasRepository: BusinessProformasRepository,
        productsRepository: ProductsRepository,
        customersRepository: CustomersRepository,
        salesRepository: SalesRepository,
        salesHistoryRepository: SalesHistoryRepository,
        cashRepository: CashRepository,
        paymentsRepository: PaymentsRepository,
        receivablesRepository: ReceivablesRepository,
        documentsRepository: BusinessDocumentsRepository
    ) {
        self._viewModel = State(initialValue: viewModel.makeNativeProformasModel())
        self.proformasRepository = proformasRepository
        self.productsRepository = productsRepository
        self.customersRepository = customersRepository
        self.salesRepository = salesRepository
        self.salesHistoryRepository = salesHistoryRepository
        self.cashRepository = cashRepository
        self.paymentsRepository = paymentsRepository
        self.receivablesRepository = receivablesRepository
        self.documentsRepository = documentsRepository
    }

    var body: some View {
        @Bindable var viewModel = viewModel
        List {
            Section {
                BusinessProformaBoundaryBanner()
            }

            Section("Filtros") {
                Picker("Estado", selection: $viewModel.selectedStatus) {
                    Text("Todas").tag(BusinessProformaStatus?.none)
                    ForEach(BusinessProformaStatus.allCases.filter { $0 != .unknown }) { status in
                        Text(status.displayName).tag(Optional(status))
                    }
                }

                Button {
                    Task { await viewModel.refresh() }
                } label: {
                    if viewModel.isLoading {
                        ProgressView()
                    } else {
                        Label("Aplicar filtros", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
                .disabled(!viewModel.canRefresh)
            }

            if let message = viewModel.visibleErrorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            if let message = viewModel.visibleInfoMessage {
                Section {
                    Label(message, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Proformas") {
                if viewModel.isAccessDenied {
                    ContentUnavailableView("Acceso restringido", systemImage: "lock.shield", description: Text(BusinessReadAccessState.restrictedMessage))
                } else if viewModel.isLoading && viewModel.proformas.isEmpty {
                    ProgressView("Cargando proformas…")
                } else if !viewModel.hasAuthorizedRead {
                    ContentUnavailableView("Proformas sin verificar", systemImage: "arrow.clockwise",
                        description: Text("Actualiza para consultar las proformas de esta sucursal."))
                } else if viewModel.proformas.isEmpty {
                    ContentUnavailableView(
                        "Sin proformas",
                        systemImage: "doc.badge.plus",
                        description: Text("Crea una cotización comercial para enviarla y convertirla a venta cuando el cliente acepte.")
                    )
                } else {
                    ForEach(viewModel.proformas) { proforma in
                        Button {
                            openDetail(proforma)
                        } label: {
                            BusinessProformaRow(proforma: proforma)
                        }
                    }
                }
            }
        }
        .searchable(text: $viewModel.searchText, prompt: "Buscar número o cliente")
        .onSubmit(of: .search) {
            Task { await viewModel.refresh() }
        }
        .navigationTitle("Proformas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    beginCreation()
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(!viewModel.canCreate)
            }

            ToolbarItem(placement: .topBarLeading) {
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
        .sheet(isPresented: $isShowingCreateForm) {
            if let model = creationModel, let generation = creationGeneration, let identifier = creationID {
                NavigationStack {
                    BusinessProformaFormView(
                        viewModel: model,
                        customersRepository: customersRepository,
                        onSaved: { proforma in
                            guard creationID == identifier else { return }
                            pendingProformaToOpen = viewModel.canAcceptCreated(proforma, generation: generation) ? proforma : nil
                            viewModel.conceal()
                            isShowingCreateForm = false
                        }
                    )
                }
            }
        }
        .navigationDestination(item: $selectedProformaForDetail) { _ in
            if let detail = preparedDetail { makeDetailView(detail) }
        }
        .onChange(of: isShowingCreateForm) { _, isPresented in
            guard !isPresented else { return }
            creationModel = nil; creationGeneration = nil; creationID = nil
            viewModel.conceal()
            resumeVisibleSurface()
        }
        .onChange(of: selectedProformaForDetail) { _, selected in
            guard selected == nil else { return }
            preparedDetail = nil
            viewModel.conceal()
            resumeVisibleSurface()
        }
        .onChange(of: viewModel.accessScope.generation) { _, _ in
            pendingProformaToOpen = nil; selectedProformaForDetail = nil; isShowingCreateForm = false
            preparedDetail = nil; creationModel = nil; creationGeneration = nil; creationID = nil
        }
        .onChange(of: viewModel.accessGeneration) { _, _ in
            if preparedDetail?.contextIsCurrent == false {
                selectedProformaForDetail = nil; preparedDetail = nil
            }
            if creationModel?.isAccessDenied == true {
                isShowingCreateForm = false; creationModel = nil; creationGeneration = nil; creationID = nil
            }
        }
        .onChange(of: viewModel.contextIsCurrent) { _, current in
            if !current { viewModel.invalidateContext() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { viewModel.suspend() }
            else { resumeVisibleSurface() }
        }
        .onAppear { surfaceIsVisible = true; resumeVisibleSurface() }
        .onDisappear {
            surfaceIsVisible = false
            if !isShowingCreateForm && selectedProformaForDetail == nil { viewModel.suspend() }
        }
        .task {
            guard scenePhase == .active else { viewModel.suspend(); return }
            await resumeVisibleList()
        }
        .refreshable { await viewModel.refresh() }
    }

    private func beginCreation() {
        guard viewModel.canCreate, !isShowingCreateForm, selectedProformaForDetail == nil else { return }
        let generation = viewModel.accessGeneration
        guard let model = viewModel.makeCreationFormModel(productsRepository: productsRepository) else { return }
        creationModel = model
        creationGeneration = generation; creationID = UUID()
        pendingProformaToOpen = nil
        isShowingCreateForm = true
    }

    private func openDetail(_ proforma: BusinessProforma) {
        guard !isShowingCreateForm, selectedProformaForDetail == nil,
              let detail = viewModel.detailFromCurrentRead(for: proforma) else { return }
        preparedDetail = detail
        selectedProformaForDetail = proforma
    }

    private func resumeVisibleSurface() {
        Task { await resumeVisibleList() }
    }

    private func resumeVisibleList() async {
        guard surfaceIsVisible, scenePhase == .active,
              !isShowingCreateForm, selectedProformaForDetail == nil else { return }
        let pending = pendingProformaToOpen
        await viewModel.resume()
        guard !Task.isCancelled, surfaceIsVisible, scenePhase == .active,
              !isShowingCreateForm, selectedProformaForDetail == nil,
              viewModel.hasAuthorizedRead, let pending, pendingProformaToOpen == pending else { return }
        pendingProformaToOpen = nil
        if let row = viewModel.proformas.first(where: { $0.id == pending.id }) { openDetail(row) }
    }

    private func makeDetailView(_ detail: BusinessProformaDetailViewModel) -> BusinessProformaDetailView {
        BusinessProformaDetailView(
            viewModel: detail,
            proformasRepository: proformasRepository,
            productsRepository: productsRepository,
            customersRepository: customersRepository,
            salesRepository: salesRepository,
            salesHistoryRepository: salesHistoryRepository,
            cashRepository: cashRepository,
            paymentsRepository: paymentsRepository,
            receivablesRepository: receivablesRepository,
            documentsRepository: documentsRepository
        )
    }
}

struct BusinessProformaDetailView: View {
    @State private var viewModel: BusinessProformaDetailViewModel
    @Environment(\.scenePhase) private var scenePhase
    private let proformasRepository: BusinessProformasRepository
    private let productsRepository: ProductsRepository
    private let customersRepository: CustomersRepository
    private let salesRepository: SalesRepository
    private let salesHistoryRepository: SalesHistoryRepository
    private let cashRepository: CashRepository
    private let paymentsRepository: PaymentsRepository
    private let receivablesRepository: ReceivablesRepository
    private let documentsRepository: BusinessDocumentsRepository
    private let onUpdated: (BusinessProforma) -> Void

    @State private var isShowingEditForm = false
    @State private var isShowingRejectSheet = false
    @State private var isShowingRevisionSheet = false
    @State private var previewDocument: BusinessProformaDownloadedDocument?
    @State private var shareDocument: BusinessProformaDownloadedDocument?
    @State private var didCompleteShare = false
    @State private var convertedSaleRoute: BusinessProformaConvertedSaleRoute?
    @State private var activeAction: BusinessProformaDetailAction?
    @State private var surfaceIsVisible = false
    @State private var editModel: BusinessProformaFormViewModel?
    @State private var editGeneration: UInt64?
    @State private var editID: UUID?
    @State private var rejectGeneration: UInt64?
    @State private var revisionGeneration: UInt64?
    @State private var previewGeneration: UInt64?
    @State private var shareGeneration: UInt64?

    init(
        viewModel: BusinessProformaDetailViewModel,
        proformasRepository: BusinessProformasRepository,
        productsRepository: ProductsRepository,
        customersRepository: CustomersRepository,
        salesRepository: SalesRepository,
        salesHistoryRepository: SalesHistoryRepository,
        cashRepository: CashRepository,
        paymentsRepository: PaymentsRepository,
        receivablesRepository: ReceivablesRepository,
        documentsRepository: BusinessDocumentsRepository,
        onUpdated: @escaping (BusinessProforma) -> Void = { _ in }
    ) {
        self._viewModel = State(initialValue: viewModel.makeNativeDetailModel())
        self.proformasRepository = proformasRepository
        self.productsRepository = productsRepository
        self.customersRepository = customersRepository
        self.salesRepository = salesRepository
        self.salesHistoryRepository = salesHistoryRepository
        self.cashRepository = cashRepository
        self.paymentsRepository = paymentsRepository
        self.receivablesRepository = receivablesRepository
        self.documentsRepository = documentsRepository
        self.onUpdated = onUpdated
    }

    var body: some View {
        @Bindable var viewModel = viewModel
        List {
            if viewModel.isLoading && viewModel.proforma == nil {
                Section {
                    ProgressView("Cargando proforma…")
                }
            }

            if let proforma = viewModel.proforma {
                Section {
                    BusinessProformaHero(proforma: proforma)
                    BusinessProformaBoundaryBanner()
                }

                Section("Cliente real") {
                    LabeledContent("Nombre", value: proforma.customerDisplayName)
                    if let identification = proforma.customerSnapshot?.identification, !identification.isEmpty {
                        LabeledContent("Identificación", value: identification)
                    }
                    if let email = proforma.customerSnapshot?.email, !email.isEmpty {
                        LabeledContent("Correo", value: email)
                    }

                    if !proforma.hasRealCustomer {
                        Label("Selecciona un cliente real antes de marcar como enviada, aceptar o crear venta. Consumidor final solo aplica en ventas rápidas.", systemImage: "person.crop.circle.badge.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                Section("Líneas agrupadas") {
                    ForEach(proforma.lines) { line in
                        BusinessProformaLineSummaryRow(line: line)
                    }
                }

                Section("Totales") {
                    LabeledContent("Subtotal", value: "$\(proforma.totals.subtotal)")
                    LabeledContent("Descuento", value: "$\(proforma.totals.discountTotal)")
                    LabeledContent("Impuestos", value: "$\(proforma.totals.taxTotal)")
                    LabeledContent("Total", value: "$\(proforma.totals.grandTotal)")
                        .font(.headline)
                }

                if let notes = proforma.notes, !notes.isEmpty {
                    Section("Notas") {
                        Text(notes)
                    }
                }

                if let terms = proforma.terms, !terms.isEmpty {
                    Section("Términos") {
                        Text(terms)
                    }
                }

                Section("Estado comercial") {
                    BusinessProformaCommercialStateCard(proforma: proforma)
                }

                Section("Acciones") {
                    if viewModel.canEdit {
                        Button {
                            beginEdit()
                        } label: {
                            Label("Editar borrador", systemImage: "pencil")
                        }
                    }

                    Button {
                        runExclusive(.previewDocument) {
                            await viewModel.downloadDocument()
                            previewGeneration = viewModel.accessGeneration
                            previewDocument = viewModel.downloadedDocument
                        }
                    } label: {
                        if activeAction == .previewDocument {
                            BusinessProformaProcessingLabel("Abriendo documento…")
                        } else {
                            Label("Ver documento comercial", systemImage: "doc.richtext")
                        }
                    }
                    .disabled(isAnyActionInFlight || !viewModel.canDownloadDocument)

                    Button {
                        runExclusive(.shareDocument) {
                            await viewModel.downloadDocument()
                            if viewModel.visibleErrorMessage == nil {
                                shareGeneration = viewModel.accessGeneration
                                shareDocument = viewModel.downloadedDocument
                            }
                        }
                    } label: {
                        if activeAction == .shareDocument {
                            BusinessProformaProcessingLabel("Preparando para compartir…")
                        } else {
                            Label(proforma.status == .draft ? "Compartir proforma" : "Compartir de nuevo", systemImage: "square.and.arrow.up")
                        }
                    }
                    .disabled(isAnyActionInFlight || !viewModel.canDownloadDocument)

                    Text("Al completar el share sheet, Nexo marca automáticamente la proforma como Compartida. Si ya lo estaba, no vuelve a llamar al servidor.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if viewModel.canAcceptAndConvertToSale {
                        Button {
                            runExclusive(.acceptAndConvert) {
                                if let saleId = await viewModel.acceptAndConvertToSale(), !viewModel.isAccessDenied, viewModel.proforma?.convertedSaleId == saleId {
                                    notifyUpdated()
                                    openSale(saleId)
                                } else {
                                    notifyUpdated()
                                }
                            }
                        } label: {
                            if activeAction == .acceptAndConvert {
                                BusinessProformaProcessingLabel("Creando venta…")
                            } else {
                                Label("Aceptar y crear venta", systemImage: "cart.badge.plus")
                            }
                        }
                        .disabled(isAnyActionInFlight)

                        Text("Acepta la cotización, crea la venta y abre el detalle para continuar con confirmación y cobro.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    if viewModel.canReject {
                        Button(role: .destructive) {
                            rejectGeneration = viewModel.accessGeneration
                            isShowingRejectSheet = true
                        } label: {
                            Label("Rechazar", systemImage: "xmark.circle")
                        }
                        .disabled(isAnyActionInFlight)
                    }

                    if viewModel.canExpire {
                        Button(role: .destructive) {
                            runExclusive(.expire) {
                                await viewModel.expire()
                                notifyUpdated()
                            }
                        } label: {
                            if activeAction == .expire {
                                BusinessProformaProcessingLabel("Expirando…")
                            } else {
                                Label("Expirar", systemImage: "clock.badge.exclamationmark")
                            }
                        }
                        .disabled(isAnyActionInFlight)
                    }

                    if viewModel.canCreateRevision {
                        Button {
                            revisionGeneration = viewModel.accessGeneration
                            isShowingRevisionSheet = true
                        } label: {
                            Label("Crear revisión", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(isAnyActionInFlight)
                    }

                    if let saleId = proforma.convertedSaleId, !saleId.isEmpty {
                        Button {
                            openSale(saleId)
                        } label: {
                            Label("Ir a venta", systemImage: "cart")
                        }
                    }
                }
            } else if viewModel.isAccessDenied {
                Section { ContentUnavailableView("Acceso restringido", systemImage: "lock.shield", description: Text(BusinessReadAccessState.restrictedMessage)) }
            } else if !viewModel.isLoading {
                Section {
                    ContentUnavailableView(
                        "Proforma sin verificar",
                        systemImage: "doc.badge.questionmark",
                        description: Text("Actualiza la pantalla o vuelve a la lista.")
                    )
                }
            }

            if (viewModel.hasUnconfirmedCommand || viewModel.hasPendingJournal) && viewModel.contextIsCurrent {
                Section { Label("La operación no está confirmada. Actualiza para consultar el estado.", systemImage: "clock.badge.exclamationmark") }
            }

            if let message = viewModel.visibleErrorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            if let message = viewModel.visibleInfoMessage {
                Section {
                    Label(message, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(viewModel.proforma?.proformaNumber ?? "Proforma")
        .navigationBarTitleDisplayMode(.inline)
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
                .disabled(!viewModel.canRefresh || isAnyActionInFlight)
            }
        }
        .sheet(isPresented: $isShowingEditForm) {
            if let model = editModel, let generation = editGeneration, let identifier = editID {
                NavigationStack {
                    BusinessProformaFormView(viewModel: model, customersRepository: customersRepository,
                        onSaved: { updated in
                            guard editID == identifier,
                                  viewModel.canAcceptEdited(updated, generation: generation) else { return }
                            finishEdit()
                        })
                }
            }
        }
        .sheet(isPresented: $isShowingRejectSheet) {
            NavigationStack {
                Form {
                    Section("Razón") {
                        TextField("Ej. Cliente no aprobó", text: $viewModel.rejectionReason, axis: .vertical)
                    }
                }
                .navigationTitle("Rechazar")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancelar") { isShowingRejectSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Rechazar") {
                            guard let generation = rejectGeneration,
                                  viewModel.canUseSnapshot(generation: generation) else { return }
                            runExclusive(.reject) {
                                await viewModel.reject()
                                notifyUpdated()
                                if viewModel.visibleErrorMessage == nil { isShowingRejectSheet = false }
                            }
                        }
                        .disabled(isAnyActionInFlight)
                    }
                }
            }
        }
        .sheet(isPresented: $isShowingRevisionSheet) {
            NavigationStack {
                Form {
                    Section("Razón") {
                        TextField("Ej. Cambio solicitado por cliente", text: $viewModel.revisionReason, axis: .vertical)
                    }
                }
                .navigationTitle("Crear revisión")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancelar") { isShowingRevisionSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Crear") {
                            guard let generation = revisionGeneration,
                                  viewModel.canUseSnapshot(generation: generation) else { return }
                            runExclusive(.createRevision) {
                                await viewModel.createRevision()
                                notifyUpdated()
                                if viewModel.visibleErrorMessage == nil { isShowingRevisionSheet = false }
                            }
                        }
                        .disabled(isAnyActionInFlight)
                    }
                }
            }
        }
        .sheet(item: $previewDocument) { document in
            if let generation = previewGeneration, viewModel.canUseDocument(document, generation: generation) {
                BusinessDocumentQuickLookPreview(fileURL: document.localURL)
            } else { ContentUnavailableView("Documento no disponible", systemImage: "lock.shield") }
        }
        .sheet(
            item: $shareDocument,
            onDismiss: {
                let completed = didCompleteShare
                didCompleteShare = false
                guard completed, let generation = shareGeneration,
                      let document = viewModel.downloadedDocument,
                      viewModel.canUseDocument(document, generation: generation) else { return }
                runExclusive(.markShared) {
                    await viewModel.markAsShared()
                    notifyUpdated()
                }
            }
        ) { document in
            if let generation = shareGeneration, viewModel.canUseDocument(document, generation: generation) {
                BusinessProformaShareSheet(activityItems: [document.localURL]) { completed in
                    guard shareGeneration == generation,
                          viewModel.canUseDocument(document, generation: generation) else { return }
                    didCompleteShare = completed
                }
            } else { ContentUnavailableView("Documento no disponible", systemImage: "lock.shield") }
        }
        .navigationDestination(item: $convertedSaleRoute) { route in
            if viewModel.canOpenSale(route.saleId, generation: route.generation), let row = viewModel.proforma {
                BusinessProformaSaleDetailRouteView(
                    organizationId: viewModel.organizationId, saleId: route.saleId,
                    revisions: viewModel.revisions, effectivePermissions: viewModel.effectivePermissions,
                    salesRepository: salesRepository, customersRepository: customersRepository,
                    salesHistoryRepository: salesHistoryRepository, cashRepository: cashRepository,
                    paymentsRepository: paymentsRepository, receivablesRepository: receivablesRepository,
                    documentsRepository: documentsRepository, readBranchId: row.branchId,
                    isContextCurrent: { viewModel.canOpenSale(route.saleId, generation: route.generation) },
                    onAccessDenied: { viewModel.recordSaleDenial($0, saleId: route.saleId, generation: route.generation) })
            }
        }
        .onChange(of: viewModel.accessScope.generation) { _, _ in clearPresentations() }
        .onChange(of: viewModel.accessGeneration) { _, _ in clearPresentations() }
        .onChange(of: viewModel.contextIsCurrent) { _, current in
            if !current { viewModel.invalidateContext(); clearPresentations() }
        }
        .onChange(of: viewModel.downloadedDocument) { _, current in
            if previewDocument != current { previewDocument = nil; previewGeneration = nil }
            if shareDocument != current { didCompleteShare = false; shareDocument = nil; shareGeneration = nil }
        }
        .onChange(of: viewModel.proforma) { _, updated in
            if let updated, viewModel.proforma == updated { onUpdated(updated) }
        }
        .onChange(of: isShowingEditForm) { _, showing in
            if !showing { finishEdit() }
        }
        .onChange(of: convertedSaleRoute) { previous, current in
            if current == nil, let previous {
                viewModel.retireChild(generation: previous.generation)
                resumeVisibleSurface()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { viewModel.suspend(); clearPresentations() }
            else { resumeVisibleSurface() }
        }
        .onAppear { surfaceIsVisible = true; resumeVisibleSurface() }
        .onDisappear {
            surfaceIsVisible = false
            if !hasPresentedChild { viewModel.suspend() }
        }
        .task {
            guard scenePhase == .active else { viewModel.suspend(); return }
            await viewModel.resume()
        }
    }

    private var hasPresentedChild: Bool {
        isShowingEditForm || isShowingRejectSheet || isShowingRevisionSheet ||
        previewDocument != nil || shareDocument != nil || convertedSaleRoute != nil
    }
    private func resumeVisibleSurface() {
        guard surfaceIsVisible, scenePhase == .active, !hasPresentedChild else { return }
        Task {
            guard surfaceIsVisible, scenePhase == .active, !hasPresentedChild else { return }
            await viewModel.resume()
        }
    }
    private func clearPresentations() {
        didCompleteShare = false; previewDocument = nil; shareDocument = nil
        previewGeneration = nil; shareGeneration = nil; convertedSaleRoute = nil
        isShowingEditForm = false; isShowingRejectSheet = false; isShowingRevisionSheet = false
        editModel = nil; editGeneration = nil; editID = nil
        rejectGeneration = nil; revisionGeneration = nil
    }
    private func beginEdit() {
        guard !hasPresentedChild, let model = viewModel.makeEditFormModel(productsRepository: productsRepository) else { return }
        editModel = model; editGeneration = viewModel.accessGeneration; editID = UUID()
        isShowingEditForm = true
    }
    private func finishEdit() {
        let generation = editGeneration
        editModel = nil; editGeneration = nil; editID = nil; isShowingEditForm = false
        if let generation { viewModel.retireChild(generation: generation) }
        resumeVisibleSurface()
    }
    private func openSale(_ saleId: String) {
        let generation = viewModel.accessGeneration
        guard !hasPresentedChild, viewModel.canOpenSale(saleId, generation: generation) else { return }
        convertedSaleRoute = BusinessProformaConvertedSaleRoute(saleId: saleId, generation: generation)
    }

    private var isAnyActionInFlight: Bool {
        viewModel.isMutating || activeAction != nil
    }

    private func runExclusive(
        _ action: BusinessProformaDetailAction,
        operation: @escaping () async -> Void
    ) {
        guard activeAction == nil, !viewModel.isMutating else { return }
        let generation = viewModel.accessGeneration
        guard viewModel.canUseSnapshot(generation: generation) else { return }
        activeAction = action
        Task { @MainActor in
            defer { activeAction = nil }
            guard viewModel.canUseSnapshot(generation: generation) else { return }
            await operation()
        }
    }

    private func notifyUpdated() {
        if let proforma = viewModel.proforma {
            onUpdated(proforma)
        }
    }

}

private enum BusinessProformaDetailAction: Equatable {
    case previewDocument
    case shareDocument
    case markShared
    case acceptAndConvert
    case reject
    case expire
    case createRevision
}

private struct BusinessProformaProcessingLabel: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(title)
        }
    }
}

private struct BusinessProformaLineSummaryRow: View {
    let line: BusinessProformaLine

    private var quantityText: String {
        "Cant. " + line.quantity
    }

    private var totalText: String {
        "Total $" + line.grandTotal
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(line.displayName)
                .font(.headline)

            HStack {
                Text(quantityText)
                Spacer()
                Text(totalText)
                    .fontWeight(.semibold)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}

private struct BusinessProformaSaleDetailRouteView: View {
    @State private var saleDetailViewModel: SaleDetailViewModel

    private let customersRepository: CustomersRepository
    private let salesHistoryRepository: SalesHistoryRepository
    private let cashRepository: CashRepository
    private let paymentsRepository: PaymentsRepository
    private let receivablesRepository: ReceivablesRepository
    private let documentsRepository: BusinessDocumentsRepository

    init(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        effectivePermissions: Set<String>,
        salesRepository: SalesRepository,
        customersRepository: CustomersRepository,
        salesHistoryRepository: SalesHistoryRepository,
        cashRepository: CashRepository,
        paymentsRepository: PaymentsRepository,
        receivablesRepository: ReceivablesRepository,
        documentsRepository: BusinessDocumentsRepository,
        readBranchId: String,
        isContextCurrent: @escaping () -> Bool,
        onAccessDenied: @escaping (APIError) -> Void
    ) {
        _saleDetailViewModel = State(
            initialValue: SaleDetailViewModel(
                organizationId: organizationId,
                saleId: saleId,
                revisions: revisions,
                effectivePermissions: effectivePermissions,
                salesRepository: salesRepository,
                readBranchId: readBranchId, isContextCurrent: isContextCurrent,
                onAccessDenied: onAccessDenied
            )
        )
        self.customersRepository = customersRepository
        self.salesHistoryRepository = salesHistoryRepository
        self.cashRepository = cashRepository
        self.paymentsRepository = paymentsRepository
        self.receivablesRepository = receivablesRepository
        self.documentsRepository = documentsRepository
    }

    var body: some View {
        SaleDetailView(
            viewModel: saleDetailViewModel,
            customersRepository: customersRepository,
            salesHistoryRepository: salesHistoryRepository,
            cashRepository: cashRepository,
            paymentsRepository: paymentsRepository,
            receivablesRepository: receivablesRepository,
            documentsRepository: documentsRepository
        )
    }
}

struct BusinessProformaCommercialStateCard: View {
    let proforma: BusinessProforma

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: proforma.status.systemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 4) {
                Text(proforma.status.displayName)
                    .font(.headline)
                    .foregroundStyle(tint)

                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var tint: Color {
        switch proforma.status {
        case .draft: return .secondary
        case .sent: return .blue
        case .accepted: return .green
        case .converted: return .purple
        case .rejected, .expired: return .orange
        case .unknown: return .secondary
        }
    }

    private var message: String {
        switch proforma.status {
        case .draft:
            return "Borrador interno. Comparte la proforma para marcarla como Compartida."
        case .sent:
            return "Ya fue compartida o marcada como compartida. Puedes aceptar y crear venta cuando el cliente confirme."
        case .accepted:
            return "Aceptada por el cliente. El siguiente paso es crear la venta."
        case .converted:
            return "Convertida a venta. Continúa desde la venta creada."
        case .rejected:
            return "Rechazada. Puedes crear una revisión si el cliente pide cambios."
        case .expired:
            return "Expirada. Crea una revisión si todavía hay interés comercial."
        case .unknown:
            return "Estado no reconocido por la app. Actualiza antes de continuar."
        }
    }
}

struct BusinessProformaFormView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel: BusinessProformaFormViewModel
    private let customersRepository: CustomersRepository
    private let onSaved: (BusinessProforma) -> Void

    @State private var isShowingCustomerPicker = false
    @State private var customerPickerLease: BusinessProformaCustomerPickerLease?
    @State private var customerPickerModel: CustomerPickerViewModel?
    @State private var surfaceIsVisible = false
    @State private var initializedFormGeneration: UInt64?
    @State private var hasValidUntil = false
    @State private var validUntilDate = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()

    init(
        viewModel: BusinessProformaFormViewModel,
        customersRepository: CustomersRepository,
        onSaved: @escaping (BusinessProforma) -> Void
    ) {
        self._viewModel = State(initialValue: viewModel.makeNativeFormModel())
        self.customersRepository = customersRepository
        self.onSaved = onSaved
    }

    var body: some View {
        @Bindable var viewModel = viewModel
        Group {
            if viewModel.hasCurrentAccess && viewModel.canWrite {
                formContent
            } else {
                ContentUnavailableView {
                    Label(viewModel.isAccessDenied ? "Acceso restringido" : ((viewModel.hasUnconfirmedSave || viewModel.hasPendingJournal) ? "Guardado sin confirmar" : "Formulario sin verificar"), systemImage: "lock.shield")
                } description: {
                    Text(viewModel.visibleErrorMessage ?? "Actualiza el listado o detalle y vuelve a abrir el formulario.")
                } actions: {
                    if viewModel.isAuthorizing { ProgressView() }
                    Button("Cerrar") { retireAndDismiss() }
                }
            }
        }
        .task {
            guard scenePhase == .active else { viewModel.suspend(); return }
            await viewModel.resume()
        }
        .onAppear { surfaceIsVisible = true; resumeVisibleSurface() }
        .onDisappear {
            surfaceIsVisible = false
            if !isShowingCustomerPicker { viewModel.suspend() }
        }
        .onChange(of: viewModel.accessScope.generation) { _, _ in
            closeCustomerPicker(); hasValidUntil = false
            viewModel.invalidateContext()
        }
        .onChange(of: viewModel.accessGeneration) { _, _ in
            if let lease = customerPickerLease, !viewModel.canUseCustomerPicker(lease) { closeCustomerPicker() }
            if viewModel.hasCurrentAccess { initializeValidUntilStateIfNeeded() }
            else { initializedFormGeneration = nil; hasValidUntil = false }
        }
        .onChange(of: viewModel.hasCurrentAccess) { _, current in
            if current { initializeValidUntilStateIfNeeded() }
        }
        .onChange(of: viewModel.contextIsCurrent) { _, current in
            if !current { closeCustomerPicker(); viewModel.invalidateContext() }
        }
        .onChange(of: isShowingCustomerPicker) { _, showing in
            if !showing { closeCustomerPicker(); resumeVisibleSurface() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { closeCustomerPicker(); viewModel.suspend() }
            else { resumeVisibleSurface() }
        }
    }

    private var formContent: some View {
        @Bindable var viewModel = viewModel
        return Form {
            Section {
                BusinessProformaBoundaryBanner()
            }

            Section("Cliente real") {
                if let selectedCustomer = viewModel.selectedCustomer {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(selectedCustomer.displayName)
                            .font(.headline)
                        Text(selectedCustomer.identificationNumber)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else if !viewModel.manualCustomerName.isEmpty {
                    LabeledContent("Cliente guardado", value: viewModel.manualCustomerName)
                } else {
                    Text("Selecciona un cliente real para que la conversión a venta sea válida.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Button {
                    beginCustomerPicker()
                } label: {
                    Label("Seleccionar cliente", systemImage: "person.crop.circle.badge.checkmark")
                }
            }

            Section("Validez y condiciones") {
                Toggle("Agregar fecha de validez", isOn: Binding(get: { hasValidUntil }, set: { enabled in
                    guard viewModel.canEditFields else { return }
                    hasValidUntil = enabled
                    viewModel.validUntil = enabled ? Self.dateString(validUntilDate) : ""
                }))

                if hasValidUntil {
                    DatePicker("Válida hasta", selection: Binding(get: { validUntilDate }, set: { date in
                        guard viewModel.canEditFields else { return }
                        validUntilDate = date
                        viewModel.validUntil = Self.dateString(date)
                    }), displayedComponents: .date)
                        .datePickerStyle(.compact)

                    Text("Se guardará como \(viewModel.validUntil).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Sin vencimiento definido. Puedes agregarlo si la cotización necesita caducidad comercial.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                TextField("Notas", text: $viewModel.notes, axis: .vertical)
                    .lineLimit(2...4)

                TextField("Términos", text: $viewModel.terms, axis: .vertical)
                    .lineLimit(2...5)
            }

            Section("Buscar productos") {
                TextField("Buscar producto", text: $viewModel.productSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit {
                        searchProducts()
                    }

                Button {
                    searchProducts()
                } label: {
                    if viewModel.isSearchingProducts {
                        ProgressView()
                    } else {
                        Label("Buscar", systemImage: "magnifyingglass")
                    }
                }
                .disabled(viewModel.isSearchingProducts)

                ForEach(viewModel.productResults) { product in
                    Button {
                        viewModel.addProduct(product)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(product.name)
                                    .font(.headline)
                                Text(product.productsPrimaryCode ?? product.productsDisplayStatus)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(product.price?.displayText ?? "Sin precio")
                                .font(.footnote.weight(.semibold))
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            Section("Líneas agrupadas") {
                if viewModel.lines.isEmpty {
                    ContentUnavailableView(
                        "Sin productos",
                        systemImage: "shippingbox",
                        description: Text("Busca productos y agrégalos a la proforma.")
                    )
                } else {
                    ForEach($viewModel.lines) { $line in
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(line.displayName.isEmpty ? "Ítem" : line.displayName)
                                        .font(.headline)
                                    Text("Total estimado $\(line.estimatedGrandTotalText)")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    viewModel.removeLine(line)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }

                            TextField("Nombre del producto", text: $line.displayName)
                            HStack {
                                TextField("Cantidad", text: $line.quantity)
                                    .keyboardType(.decimalPad)
                                TextField("Precio unitario", text: $line.unitPrice)
                                    .keyboardType(.decimalPad)
                            }
                            HStack {
                                TextField("Descuento", text: $line.discountAmount)
                                    .keyboardType(.decimalPad)
                                LabeledContent("Imp. ref.", value: "$\(line.estimatedTaxAmountText)")
                            }
                            if let taxRatePercent = line.taxRatePercent, !taxRatePercent.isEmpty {
                                Text("Calculado con el mismo perfil tributario local usado en ventas: \(taxRatePercent)%")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            TextField("Notas de línea", text: $line.notes)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            if !viewModel.lines.isEmpty {
                Section("Resumen referencial") {
                    LabeledContent("Subtotal", value: "$\(viewModel.estimatedSubtotalText)")
                    LabeledContent("Impuestos", value: "$\(viewModel.estimatedTaxText)")
                    LabeledContent("Total", value: "$\(viewModel.estimatedTotalText)")
                        .font(.headline)
                    Text("El backend conserva la fuente de verdad al guardar. No se genera factura, XML, RIDE ni SRI desde proformas.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if viewModel.hasUnconfirmedSave || viewModel.hasPendingJournal {
                Section { Label("No se pudo confirmar el guardado. Consulta el estado en el listado de proformas.", systemImage: "clock.badge.exclamationmark") }
            }

            if let message = viewModel.visibleErrorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            if let message = viewModel.visibleInfoMessage {
                Section {
                    Label(message, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .disabled(!viewModel.canEditFields)
        .navigationTitle(viewModel.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancelar") { retireAndDismiss() }.disabled(false)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    let generation = viewModel.accessGeneration
                    Task {
                        guard viewModel.canUseSnapshot(generation: generation) else { return }
                        if let proforma = await viewModel.save() {
                            guard viewModel.canDeliverSaved(proforma, generation: generation) else { return }
                            onSaved(proforma)
                            retireAndDismiss()
                        }
                    }
                } label: {
                    if viewModel.isSaving {
                        ProgressView()
                    } else {
                        Text(viewModel.saveButtonTitle)
                    }
                }
                .disabled(!viewModel.canSave)
            }
        }
        .onAppear {
            initializeValidUntilStateIfNeeded()
        }
        .sheet(isPresented: $isShowingCustomerPicker) {
            if let model = customerPickerModel, let lease = customerPickerLease {
                NavigationStack {
                    CustomerPickerView(viewModel: model, allowsFinalConsumer: false, onSelect: { customer in
                        guard isShowingCustomerPicker, customerPickerLease == lease,
                              viewModel.takeCustomerSelection(customer, lease: lease) else { return }
                        closeCustomerPicker()
                    })
                    .id(lease.id)
                }
            }
        }
    }

    private func beginCustomerPicker() {
        guard !isShowingCustomerPicker, let lease = viewModel.beginCustomerPicker() else { return }
        customerPickerLease = lease
        customerPickerModel = CustomerPickerViewModel(organizationId: viewModel.organizationId,
            effectivePermissions: viewModel.effectivePermissions, customersRepository: customersRepository,
            isContextCurrent: { isShowingCustomerPicker && customerPickerLease == lease && viewModel.canUseCustomerPicker(lease) },
            onAccessDenied: { error in
                guard isShowingCustomerPicker, customerPickerLease == lease else { return }
                viewModel.receiveCustomerPickerDenial(error, lease: lease)
            })
        isShowingCustomerPicker = true
    }
    private func closeCustomerPicker() {
        if let lease = customerPickerLease { viewModel.closeCustomerPicker(lease) }
        customerPickerLease = nil; customerPickerModel = nil; isShowingCustomerPicker = false
    }
    private func retireAndDismiss() {
        closeCustomerPicker(); viewModel.suspend(); dismiss()
    }
    private func resumeVisibleSurface() {
        guard surfaceIsVisible, scenePhase == .active, !isShowingCustomerPicker else { return }
        Task {
            guard surfaceIsVisible, scenePhase == .active, !isShowingCustomerPicker else { return }
            await viewModel.resume()
        }
    }
    private func searchProducts() {
        let generation = viewModel.accessGeneration
        Task {
            guard viewModel.canUseSnapshot(generation: generation) else { return }
            await viewModel.searchProducts()
        }
    }

    private func initializeValidUntilStateIfNeeded() {
        guard viewModel.hasCurrentAccess, initializedFormGeneration != viewModel.accessGeneration else { return }
        initializedFormGeneration = viewModel.accessGeneration
        hasValidUntil = !viewModel.validUntil.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        validUntilDate = Self.date(from: viewModel.validUntil) ?? Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
    }

    private static func dateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func date(from value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)
    }
}

private struct BusinessProformaRow: View {
    let proforma: BusinessProforma

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(proforma.proformaNumber)
                        .font(.headline)
                    Text(proforma.customerDisplayName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                BusinessProformaStatusBadge(status: proforma.status)
            }

            HStack {
                Label(proforma.issueDate, systemImage: "calendar")
                Spacer()
                Text("$\(proforma.totals.grandTotal)")
                    .fontWeight(.semibold)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

private struct BusinessProformaHero: View {
    let proforma: BusinessProforma

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(proforma.proformaNumber)
                        .font(.title3.weight(.semibold))
                    Text(proforma.customerDisplayName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                BusinessProformaStatusBadge(status: proforma.status)
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Total")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("$\(proforma.totals.grandTotal)")
                        .font(.title3.weight(.bold))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("Fecha")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(proforma.issueDate)
                        .font(.subheadline.weight(.semibold))
                }
            }

            if let saleId = proforma.convertedSaleId, !saleId.isEmpty {
                Label("Venta creada: \(saleId)", systemImage: "cart")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct BusinessProformaStatusBadge: View {
    let status: BusinessProformaStatus

    var body: some View {
        Label(status.displayName, systemImage: status.systemImage)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint)
    }

    private var tint: Color {
        switch status {
        case .draft: return .secondary
        case .sent: return .blue
        case .accepted: return .green
        case .rejected: return .red
        case .expired: return .orange
        case .converted: return .purple
        case .unknown: return .secondary
        }
    }
}

private struct BusinessProformaConvertedSaleRoute: Identifiable, Hashable {
    let saleId: String
    let generation: UInt64
    var id: String { "\(generation):\(saleId)" }
}

private struct BusinessProformaBoundaryBanner: View {
    var body: some View {
        Label {
            Text("Proforma comercial: no es factura, no cobra, no abre caja, no genera XML/RIDE y no llama al SRI. Si el cliente acepta, crea una venta borrador para continuar por el flujo normal.")
                .font(.footnote)
        } icon: {
            Image(systemName: "info.circle")
        }
        .foregroundStyle(.secondary)
    }
}


private struct BusinessProformaShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]
    let completion: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            DispatchQueue.main.async {
                completion(completed)
            }
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
