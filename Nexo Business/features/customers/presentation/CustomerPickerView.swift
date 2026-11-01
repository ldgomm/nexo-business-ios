import SwiftUI

struct CustomerPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var creationGeneration: UInt64?
    @State private var viewModel: CustomerPickerViewModel
    private let allowsFinalConsumer: Bool
    private let onSelect: (BusinessCustomer) -> Void

    init(
        viewModel: CustomerPickerViewModel,
        allowsFinalConsumer: Bool = true,
        onSelect: @escaping (BusinessCustomer) -> Void
    ) {
        self._viewModel = State(initialValue: viewModel)
        self.allowsFinalConsumer = allowsFinalConsumer
        self.onSelect = onSelect
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                heroSection
                searchSection
                if viewModel.hasAuthorizedRead { quickSelectionSection }

                if viewModel.canCreateFromSnapshot {
                    createSection
                }

                resultsSection
                messagesSection
            }
            .padding(.horizontal, 11)
            .padding(.top, 11)
            .padding(.bottom, 34)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .scrollDismissesKeyboard(.interactively)
        .nexoKeyboardDismissable()
        .navigationTitle("Seleccionar cliente")
        .navigationBarTitleDisplayMode(.large)
        .task {
            if scenePhase == .active && !viewModel.hasAuthorizedRead && !viewModel.isSearching { await viewModel.resume() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { viewModel.suspend(); creationGeneration = nil }
            else { Task { await viewModel.resume() } }
        }
        .onChange(of: viewModel.contextIsCurrent) { _, current in
            if !current { creationGeneration = nil; viewModel.invalidateContext() }
        }
        .onChange(of: viewModel.accessGeneration) { _, _ in creationGeneration = nil }
        .onDisappear {
            if creationGeneration == nil { viewModel.invalidateContext() }
        }
        .navigationDestination(isPresented: Binding(get: { creationGeneration != nil }, set: { if !$0 { creationGeneration = nil } })) {
            creationDestination
        }
    }

    private var heroSection: some View {
        CustomerExecutiveCard(
            title: "Cliente de la venta",
            subtitle: allowsFinalConsumer ? "Busca un cliente real o continúa como consumidor final cuando la venta no requiere identificación." : "Para proformas y crédito selecciona un cliente real del directorio.",
            systemImage: "person.text.rectangle",
            isHero: true,
            usesGradient: true
        ) {
            HStack(spacing: 8) {
                CustomerExecutivePill(
                    title: allowsFinalConsumer ? "Consumidor final permitido" : "Cliente real requerido",
                    systemImage: allowsFinalConsumer ? "person.crop.circle" : "checkmark.shield",
                    tint: allowsFinalConsumer ? .orange : .accentColor
                )

                CustomerExecutivePill(
                    title: "Directorio",
                    systemImage: "person.2",
                    tint: .accentColor
                )
            }
        }
    }

    private var searchSection: some View {
        CustomerExecutiveCard(
            title: "Buscar cliente",
            subtitle: "Nombre, cédula, RUC, teléfono o correo.",
            systemImage: "magnifyingglass"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                searchField

                HStack(spacing: 10) {
                    Text("La búsqueda respeta permisos y evita crear duplicados innecesarios.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 8)

                    Button {
                        NexoKeyboard.dismiss()
                        Task { await viewModel.search() }
                    } label: {
                        if viewModel.isSearching {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label("Buscar", systemImage: "magnifyingglass")
                                .font(.footnote.weight(.semibold))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(viewModel.isSearching || !viewModel.canSearch)
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24)

            TextField("Nombre, cédula, RUC o correo", text: $viewModel.query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit {
                    NexoKeyboard.dismiss()
                    Task { await viewModel.search() }
                }

            if !viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    viewModel.query = ""
                    NexoKeyboard.dismiss()
                    Task { await viewModel.search() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Limpiar búsqueda")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private var quickSelectionSection: some View {
        CustomerExecutiveCard(
            title: "Selección rápida",
            subtitle: allowsFinalConsumer ? "Úsalo solo para ventas simples sin identificación fiscal del cliente." : "Esta operación necesita datos reales del cliente.",
            systemImage: allowsFinalConsumer ? "bolt.fill" : "person.crop.circle.badge.exclamationmark"
        ) {
            if allowsFinalConsumer {
                Button {
                    guard let customer = viewModel.takeFinalConsumerSelection(generation: viewModel.accessGeneration,
                        allowsFinalConsumer: allowsFinalConsumer) else { return }
                    onSelect(customer)
                    dismiss()
                } label: {
                    CustomerRowView(
                        customer: BusinessCustomerPresentation.finalConsumer,
                        showsAccessory: true
                    )
                }
                .buttonStyle(.plain)
            } else {
                CustomerExecutiveNoticeCard(
                    title: "Consumidor final no disponible",
                    message: "Para proformas, crédito o seguimiento comercial selecciona o crea un cliente real.",
                    systemImage: "person.crop.circle.badge.exclamationmark",
                    tint: .orange
                )
            }
        }
    }

    private var createSection: some View {
        CustomerExecutiveCard(
            title: "Nuevo cliente",
            subtitle: "Crea el registro una sola vez y úsalo en ventas, proformas, crédito y comprobantes.",
            systemImage: "person.badge.plus"
        ) {
            Button {
                guard viewModel.canCreateFromSnapshot else { return }
                creationGeneration = viewModel.accessGeneration
            } label: {
                CustomerExecutiveActionRow(
                    title: "Crear cliente",
                    subtitle: "Registrar identificación y datos de contacto",
                    systemImage: "person.badge.plus"
                )
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var resultsSection: some View {
        CustomerExecutiveCard(
            title: "Resultados",
            subtitle: resultSubtitle,
            systemImage: "list.bullet.rectangle"
        ) {
            if viewModel.isAccessDenied {
                ContentUnavailableView(
                    "Acceso restringido",
                    systemImage: "lock.fill",
                    description: Text(BusinessReadAccessState.restrictedMessage)
                )
            } else if viewModel.isSearching && viewModel.visibleCustomers.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Buscando clientes…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else if !viewModel.hasAuthorizedRead {
                ContentUnavailableView("Clientes sin verificar", systemImage: "arrow.clockwise",
                    description: Text("Busca o actualiza para consultar los clientes vigentes."))
            } else if viewModel.visibleCustomers.isEmpty {
                ContentUnavailableView(
                    "Sin clientes",
                    systemImage: "person.text.rectangle",
                    description: Text(allowsFinalConsumer ? "Busca o usa Consumidor final para ventas sin datos del cliente." : "Busca por nombre, cédula, RUC o correo. En proformas necesitas un cliente real.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 10) {
                    ForEach(viewModel.visibleCustomers) { customer in
                        Button {
                            guard let selected = viewModel.takeSelection(customer, generation: viewModel.accessGeneration,
                                allowsFinalConsumer: allowsFinalConsumer) else { return }
                            onSelect(selected)
                            dismiss()
                        } label: {
                            CustomerRowView(customer: customer, showsAccessory: true)
                        }
                        .buttonStyle(.plain)
                        .disabled(!allowsFinalConsumer && customer.identificationType == .finalConsumer)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var messagesSection: some View {
        if let message = viewModel.errorMessage {
            CustomerExecutiveNoticeCard(
                title: "No se pudo completar la búsqueda",
                message: message,
                systemImage: "exclamationmark.triangle",
                tint: .red
            )
        }

        if let message = viewModel.visibleInfoMessage {
            CustomerExecutiveNoticeCard(
                title: "Información",
                message: message,
                systemImage: "info.circle",
                tint: .secondary
            )
        }
    }

    @ViewBuilder
    private var creationDestination: some View {
        if let generation = creationGeneration, viewModel.canCreateFromSnapshot, viewModel.canUseSnapshot(generation: generation) {
            CustomerCreateView(
                viewModel: CustomerCreateViewModel(organizationId: viewModel.organizationId,
                    customersRepository: viewModel.customersRepository, effectivePermissions: viewModel.effectivePermissions,
                    isContextCurrent: { creationGeneration == generation && viewModel.canCreateFromSnapshot && viewModel.canUseSnapshot(generation: generation) },
                    onAccessDenied: { viewModel.receiveChildDenial($0, generation: generation) }),
                onCreated: { _ in Task { await viewModel.reloadAfterCreation(generation: generation) } })
                .id(generation)
        }
    }

    private var resultSubtitle: String {
        if viewModel.isAccessDenied { return "Consulta no autorizada." }
        if !viewModel.hasAuthorizedRead { return "Actualiza para verificar los resultados." }
        if viewModel.visibleCustomers.isEmpty {
            return "Clientes encontrados aparecerán aquí."
        }

        return viewModel.visibleCustomers.count == 1 ? "1 cliente encontrado" : "\(viewModel.visibleCustomers.count) clientes encontrados"
    }
}

#Preview {
    NavigationStack {
        CustomerPickerView(
            viewModel: CustomerPickerViewModel(
                organizationId: PreviewData.businessContext.organization.id,
                effectivePermissions: PreviewData.businessContext.effectivePermissions,
                customersRepository: PreviewCustomersRepository(),
                isContextCurrent: { true }, onAccessDenied: { _ in }
            ),
            onSelect: { _ in }
        )
    }
}
