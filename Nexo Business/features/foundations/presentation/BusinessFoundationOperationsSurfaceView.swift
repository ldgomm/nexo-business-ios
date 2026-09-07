//
//  BusinessFoundationOperationsSurfaceView.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation
import Observation
import SwiftUI

enum BusinessFoundationOperationsContextResolver {
    static func access(
        _ context: BusinessContextResponse,
        operationalSelection: BusinessOperationalSelection
    ) -> FoundationOperationsAccessContext {
        let permissions = normalised(context.effectivePermissions)
        let capabilities = normalised(context.resolvedCapabilityComposition.activeCapabilityCodes)

        let tenantId = operationalSelection.organizationId == context.organization.id
            ? context.organization.id
            : ""

        return FoundationOperationsAccessContext(
            tenantId: tenantId,
            branchId: operationalSelection.branchId,
            actorId: context.user.id,
            activeCapabilities: capabilities,
            permissions: permissions,
            assignedQueueKinds: Set(FoundationQueueKind.allCases)
        )
    }

    static func hasVisibleModule(
        _ context: BusinessContextResponse,
        operationalSelection: BusinessOperationalSelection
    ) -> Bool {
        let resolved = access(context, operationalSelection: operationalSelection)
        return FoundationQueueKind.allCases.contains {
            FoundationOperationsAccessPolicy.canRead($0, context: resolved)
        }
    }

    private static func normalised(_ values: Set<String>) -> Set<String> {
        Set(
            values
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )
    }
}

@MainActor
@Observable
final class BusinessFoundationOperationsViewModel {
    private(set) var items: [FoundationQueueItem] = []
    private(set) var serverErrors: [String] = []
    private(set) var error: FoundationOperationsError?
    private(set) var outcomeMessage: String?
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var recoveringItemIds: Set<String> = []

    let access: FoundationOperationsAccessContext
    private let repository: any FoundationOperationsRepository

    init(access: FoundationOperationsAccessContext, repository: any FoundationOperationsRepository) {
        self.access = access
        self.repository = repository
    }

    var visibleQueues: [FoundationQueueKind] {
        FoundationQueueKind.allCases.filter {
            FoundationOperationsAccessPolicy.canRead($0, context: access)
        }
    }

    func load() async {
        guard !isLoading else { return }
        guard !visibleQueues.isEmpty else {
            items = []
            serverErrors = []
            error = .denied
            hasLoaded = true
            return
        }

        isLoading = true
        error = nil
        defer {
            isLoading = false
            hasLoaded = true
        }

        do {
            let snapshot = try await repository.loadQueues(
                tenantId: access.tenantId,
                branchId: access.branchId,
                actorId: access.actorId
            )
            guard FoundationOperationsAccessPolicy.accepts(snapshot, context: access) else {
                throw FoundationOperationsError.invalidResponse
            }
            items = snapshot.items
                .filter { FoundationOperationsAccessPolicy.accepts($0, context: access) }
                .sorted {
                    if $0.queue.rawValue == $1.queue.rawValue { return $0.title < $1.title }
                    return $0.queue.rawValue < $1.queue.rawValue
                }
            serverErrors = snapshot.errors
        } catch {
            items = []
            serverErrors = []
            self.error = FoundationOperationsError.map(error)
        }
    }

    func items(for queue: FoundationQueueKind) -> [FoundationQueueItem] {
        items.filter { $0.queue == queue }
    }

    func recoveryActions(for item: FoundationQueueItem) -> [String] {
        item.recoveryActions.filter {
            FoundationOperationsAccessPolicy.canRecover(item, action: $0, context: access)
        }
    }

    func recover(_ item: FoundationQueueItem, action: String) async {
        guard !recoveringItemIds.contains(item.id),
              FoundationOperationsAccessPolicy.canRecover(item, action: action, context: access) else {
            error = .denied
            return
        }

        recoveringItemIds.insert(item.id)
        error = nil
        outcomeMessage = nil
        defer { recoveringItemIds.remove(item.id) }

        let requestId = "foundation-recovery-\(UUID().uuidString.lowercased())"
        let identity = FoundationCommandIdentity(
            requestId: requestId,
            idempotencyKey: "\(requestId)-revision-\(item.revision)",
            expectedRevision: item.revision
        )

        do {
            let outcome = try await repository.submitRecovery(
                FoundationRecoveryIntent(
                    tenantId: access.tenantId,
                    branchId: access.branchId,
                    actorId: access.actorId,
                    itemId: item.id,
                    action: action,
                    reason: nil,
                    command: identity
                )
            )
            outcomeMessage = outcome.replayed
                ? "La recuperación ya estaba aplicada; no se duplicó el efecto."
                : "Recuperación confirmada por el servidor."
            await load()
        } catch {
            self.error = FoundationOperationsError.map(error)
        }
    }
}

struct BusinessFoundationOperationsSurfaceView: View {
    @State private var viewModel: BusinessFoundationOperationsViewModel

    init(
        context: BusinessContextResponse,
        operationalSelection: BusinessOperationalSelection,
        repository: any FoundationOperationsRepository
    ) {
        let access = BusinessFoundationOperationsContextResolver.access(
            context,
            operationalSelection: operationalSelection
        )
        self._viewModel = State(
            initialValue: BusinessFoundationOperationsViewModel(
                access: access,
                repository: repository
            )
        )
    }

    var body: some View {
        Group {
            if viewModel.visibleQueues.isEmpty {
                EmptyView()
            } else if viewModel.isLoading && !viewModel.hasLoaded {
                ProgressView("Cargando colas…")
            } else if let error = viewModel.error, viewModel.items.isEmpty {
                ContentUnavailableView {
                    Label("No se pudieron cargar las colas", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorDescription(error))
                } actions: {
                    Button("Reintentar") { Task { await viewModel.load() } }
                }
                .accessibilityIdentifier("business-foundation-operations-load-error")
            } else {
                operationsList
            }
        }
        .navigationTitle("Colas y recuperación")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard !viewModel.visibleQueues.isEmpty else { return }
            await viewModel.load()
        }
        .accessibilityIdentifier("business-foundation-foundation-operations")
    }

    private var operationsList: some View {
        List {
            if let message = viewModel.outcomeMessage {
                Section {
                    Label(message, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }

            if let error = viewModel.error {
                Section("Error operativo") {
                    Label(errorDescription(error), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }

            if !viewModel.serverErrors.isEmpty {
                Section("Errores informados por el servidor") {
                    ForEach(Array(viewModel.serverErrors.enumerated()), id: \.offset) { entry in
                        Label(entry.element, systemImage: "exclamationmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                }
                .accessibilityIdentifier("business-foundation-server-errors")
            }

            ForEach(viewModel.visibleQueues, id: \.rawValue) { queue in
                Section {
                    let queueItems = viewModel.items(for: queue)
                    if queueItems.isEmpty {
                        Label("Sin elementos pendientes", systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(queueItems) { item in
                            operationRow(item)
                        }
                    }
                } header: {
                    Label(queueTitle(queue), systemImage: queueSystemImage(queue))
                }
            }

            Section {
                Label(
                    "Estados, cantidades y recuperaciones provienen del servidor. La aplicación solo envía intenciones idempotentes.",
                    systemImage: "checkmark.shield"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .refreshable { await viewModel.load() }
    }

    @ViewBuilder
    private func operationRow(_ item: FoundationQueueItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.headline)
                    Text(item.humanReference?.value ?? item.id)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(stateTitle(item.state))
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(stateTint(item.state).opacity(0.14), in: Capsule())
            }

            Label(item.foundation.rawValue, systemImage: "square.stack.3d.up")
                .font(.subheadline)

            if let quantity = item.quantity {
                Label("\(quantity.sourceExact) \(quantity.unitCode)", systemImage: "number")
                    .font(.subheadline.monospacedDigit())
                if quantity.baseExact != quantity.sourceExact {
                    Text("Cantidad base: \(quantity.baseExact)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let checkpoint = item.checkpoint, !checkpoint.isEmpty {
                Text("Punto de control: \(checkpoint)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if item.legalHold {
                Label("Retención legal activa", systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !item.evidence.isEmpty {
                Label("Evidencias: \(item.evidence.count)", systemImage: "paperclip")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(viewModel.recoveryActions(for: item), id: \.self) { action in
                Button {
                    Task { await viewModel.recover(item, action: action) }
                } label: {
                    if viewModel.recoveringItemIds.contains(item.id) {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text(actionTitle(action)).frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.recoveringItemIds.contains(item.id))
                .accessibilityIdentifier("business-foundation-recover-\(item.id)-\(action.lowercased())")
            }
        }
        .padding(.vertical, 4)
    }

    private func queueTitle(_ queue: FoundationQueueKind) -> String {
        switch queue {
        case .approvals: return "Aprobaciones"
        case .reservations: return "Reservas"
        case .jobs: return "Trabajos"
        case .events: return "Eventos y reproducción"
        case .reconciliation: return "Conciliación"
        case .evidenceFields: return "Evidencias y campos"
        case .retention: return "Retención"
        }
    }

    private func queueSystemImage(_ queue: FoundationQueueKind) -> String {
        switch queue {
        case .approvals: return "checkmark.seal"
        case .reservations: return "shippingbox"
        case .jobs: return "gearshape.2"
        case .events: return "arrow.triangle.2.circlepath"
        case .reconciliation: return "checkmark.arrow.trianglehead.counterclockwise"
        case .evidenceFields: return "doc.text.magnifyingglass"
        case .retention: return "archivebox"
        }
    }

    private func stateTitle(_ state: FoundationOperationState) -> String {
        switch state {
        case .pending: return "PENDIENTE"
        case .running: return "EN CURSO"
        case .succeeded: return "COMPLETADO"
        case .failed: return "FALLIDO"
        case .deadLetter: return "COLA DE ERROR"
        case .blocked: return "BLOQUEADO"
        case .archived: return "ARCHIVADO"
        case .legalHold: return "RETENCIÓN LEGAL"
        case .unknown: return "DESCONOCIDO"
        }
    }

    private func stateTint(_ state: FoundationOperationState) -> Color {
        switch state {
        case .succeeded: return .green
        case .failed, .deadLetter: return .red
        case .blocked, .legalHold: return .orange
        case .pending, .running: return .blue
        case .archived, .unknown: return .gray
        }
    }

    private func actionTitle(_ action: String) -> String {
        switch action.uppercased() {
        case "RETRY": return "Reintentar"
        case "REPLAY": return "Reproducir de nuevo"
        case "REQUEUE": return "Volver a encolar"
        case "RESUME": return "Reanudar"
        default: return action.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func errorDescription(_ error: FoundationOperationsError) -> String {
        switch error {
        case .denied: return "No tienes acceso a estas colas."
        case .tenantMismatch: return "La organización no coincide con la respuesta."
        case .branchMismatch: return "La sucursal no coincide con la respuesta."
        case .actorMismatch: return "El operador no coincide con la respuesta."
        case .staleRevision: return "El elemento cambió. Actualiza e inténtalo de nuevo."
        case .unknownState: return "El servidor devolvió un estado no compatible."
        case .unsupportedCriticalField: return "El servidor devolvió un campo crítico no compatible."
        case .invalidResponse: return "La respuesta del servidor no superó la validación de ámbito."
        case .transport: return "No se pudieron cargar las operaciones."
        }
    }
}
