import SwiftUI

struct BusinessOperationsHubView: View {
    let context: BusinessContextResponse
    let operationalSelection: BusinessOperationalSelection
    let repository: any BusinessOperationsRepository

    private struct PresentationIdentity: Hashable {
        let organization: String
        let selectedOrganization: String
        let branch: String
        let activity: String
        let actor: String
        let modules: [String]
        let permissions: [String]
    }
    var body: some View {
        let access = BusinessOperationsContextResolver.access(context)
        BusinessOperationsContentView(context: context, operationalSelection: operationalSelection, repository: repository)
            .id(PresentationIdentity(organization: context.organization.id,
                selectedOrganization: operationalSelection.organizationId, branch: operationalSelection.branchId,
                activity: operationalSelection.activityId, actor: context.user.id,
                modules: access.activeModules.sorted(), permissions: access.effectivePermissions.sorted()))
    }
}

private struct BusinessOperationsContentView: View {
    private let access: BusinessOperationsAccessContext
    @State private var viewModel: BusinessOperationsViewModel

    init(
        context: BusinessContextResponse,
        operationalSelection: BusinessOperationalSelection,
        repository: any BusinessOperationsRepository
    ) {
        let access = BusinessOperationsContextResolver.access(context)
        self.access = access
        self._viewModel = State(
            initialValue: BusinessOperationsViewModel(
                scope: BusinessOperationsScope(
                    organizationId: operationalSelection.organizationId == context.organization.id && !context.user.id.isEmpty
                        ? context.organization.id : "",
                    branchId: operationalSelection.branchId,
                    activityId: operationalSelection.activityId
                ),
                access: access,
                repository: repository
            )
        )
    }

    var body: some View {
        Group {
            if viewModel.isLoading, viewModel.snapshot == nil {
                ProgressView("Cargando operación…")
            } else if let error = viewModel.errorMessage, viewModel.snapshot == nil {
                ContentUnavailableView {
                    Label("No se pudo cargar", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Reintentar") { Task { await viewModel.load() } }
                }
            } else if !viewModel.hasAuthorizedRead {
                ContentUnavailableView {
                    Label("Actualiza las operaciones", systemImage: "arrow.clockwise")
                } description: {
                    Text("Actualiza los datos para continuar.")
                } actions: {
                    Button("Actualizar") { Task { await viewModel.load() } }
                }
            } else {
                operationsList
            }
        }
        .navigationTitle("Operaciones compartidas")
        .task { await viewModel.load() }
        .onDisappear { viewModel.clearSensitiveProjections() }
    }

    private var operationsList: some View {
        List {
            if let message = viewModel.outcomeMessage {
                Section {
                    Label(message, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }
            if let error = viewModel.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }

            ForEach(visibleModules, id: \.rawValue) { module in
                Section {
                    let items = viewModel.items(for: module)
                    if items.isEmpty {
                        Label("No hay trabajo pendiente habilitado.", systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(items) { item in
                            operationRow(item)
                        }
                    }
                } header: {
                    Label(module.title, systemImage: module.systemImage)
                }
            }

            Section {
                Label(
                    "Cantidades, estados y costes provienen del servidor. La aplicación no calcula stock, coste ni asientos.",
                    systemImage: "checkmark.shield"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .refreshable { await viewModel.load() }
    }

    @ViewBuilder
    private func operationRow(_ item: BusinessOperationItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.headline)
                    Text(item.reference).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(item.state.replacingOccurrences(of: "_", with: " "))
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
            }

            if let quantity = item.quantityExact, let unit = item.unitCode {
                Label("\(quantity) \(unit)", systemImage: "number")
                    .font(.subheadline.monospacedDigit())
            }
            if let base = item.baseQuantityExact, base != item.quantityExact {
                Text("Cantidad base: \(base)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let amount = item.amountExact, let currency = item.currencyCode {
                Text("Coste servidor: \(amount) \(currency)")
                    .font(.subheadline.monospacedDigit())
            }
            if let allocated = item.secondaryAmountExact, let currency = item.currencyCode {
                Text("Distribuido: \(allocated) \(currency)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if item.evidenceRequired {
                Label("Evidencia requerida", systemImage: "paperclip")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(item.availableActions, id: \.rawValue) { action in
                Button {
                    Task { await viewModel.submit(action, for: item) }
                } label: {
                    if viewModel.activeResourceIds.contains(item.id) {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text(action.title).frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.canSubmit(action, for: item))
            }
        }
        .padding(.vertical, 4)
    }

    private var visibleModules: [BusinessOperationsModule] {
        BusinessOperationsAccessPolicy.visibleModules(access)
    }
}
