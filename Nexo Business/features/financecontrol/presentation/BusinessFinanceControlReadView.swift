import SwiftUI

enum BusinessFinanceControlDestination: Hashable {
    case surface(BusinessFinanceControlSurface, UUID)
    case movement(String, UUID)
}

struct BusinessFinanceControlReadView<Content: View>: View {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable private var viewModel: BusinessFinanceControlViewModel
    private let boundContext: UUID
    private let surface: BusinessFinanceControlSurface
    private let content: (BusinessFinanceControlSnapshot) -> Content

    init(
        viewModel: BusinessFinanceControlViewModel,
        surface: BusinessFinanceControlSurface,
        contextID: UUID,
        @ViewBuilder content: @escaping (BusinessFinanceControlSnapshot) -> Content
    ) {
        self.viewModel = viewModel
        self.surface = surface
        self.boundContext = contextID
        self.content = content
    }

    var body: some View {
        Group {
            if let snapshot = viewModel.authorizedSnapshot(for: surface, contextID: boundContext) {
                content(snapshot)
            } else {
                ContentUnavailableView {
                    Label(viewModel.isAccessDenied ? "Acceso restringido" : "Datos no disponibles", systemImage: "lock.shield")
                } description: {
                    Text(boundContext == viewModel.contextID
                        ? (viewModel.errorMessage ?? "Actualiza para consultar la información autorizada.")
                        : "El contexto cambió. Vuelve a Control financiero para continuar.")
                } actions: {
                    if viewModel.isLoading {
                        ProgressView()
                    } else {
                        Button("Actualizar") { Task { await refresh() } }
                            .disabled(boundContext != viewModel.contextID || !viewModel.canView(surface))
                    }
                }
            }
        }
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { viewModel.conceal() }
            if phase == .active { Task { await refresh() } }
        }
    }

    private func refresh() async {
        guard boundContext == viewModel.contextID, viewModel.canView(surface) else { return }
        await viewModel.load()
    }
}
