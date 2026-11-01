//
//  BusinessFinanceControlDetailViews.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/7/26.
//
import SwiftUI

struct BusinessFinanceMovementListView: View {
    @Bindable var viewModel: BusinessFinanceControlViewModel
    let contextID: UUID

    var body: some View {
        BusinessFinanceControlReadView(viewModel: viewModel, surface: .movements, contextID: contextID) { snapshot in
            List {
                if snapshot.movements.isEmpty {
                    BusinessFinanceControlEmptyRow(
                        message: "No existen movimientos para el periodo seleccionado."
                    )
                } else {
                    ForEach(snapshot.movements) { movement in
                        NavigationLink(value: BusinessFinanceControlDestination.movement(movement.id, contextID)) {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(movement.title)
                                        .font(.headline)
                                    Spacer()
                                    Text(formatted(movement.amount))
                                        .font(.subheadline.monospacedDigit().weight(.semibold))
                                }

                                Text("\(movement.businessDate) · \(movement.lifecycleStatus)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Movimientos")
        }
    }

    private func formatted(_ amount: BusinessFinanceAmount) -> String {
        viewModel.formatted(amount)
    }
}

struct BusinessFinanceMovementDetailView: View {
    @Bindable var viewModel: BusinessFinanceControlViewModel
    let contextID: UUID
    let movementId: String

    var body: some View {
        BusinessFinanceControlReadView(viewModel: viewModel, surface: .movements, contextID: contextID) { _ in
            if let movement = viewModel.movement(id: movementId, contextID: contextID) {
                List {
                    Section("Movimiento") {
                        LabeledContent("Fecha", value: movement.businessDate)
                        LabeledContent("Importe", value: formatted(movement.amount))
                        LabeledContent("Dirección", value: movement.direction.rawValue)
                        LabeledContent("Estado", value: movement.lifecycleStatus)
                    }

                    Section("Trazabilidad") {
                        LabeledContent("Evidencias", value: String(movement.evidenceCount))
                        if let sourceFactId = movement.sourceFactId {
                            LabeledContent("Hecho fuente", value: sourceFactId)
                        }
                    }

                    Section {
                        BusinessFinanceControlNotice(
                            title: "Operativo · no contabilizado",
                            message: "El detalle identifica su hecho fuente; no representa un asiento contable.",
                            systemImage: "checkmark.shield",
                            tint: .orange
                        )
                    }
                }
            } else {
                ContentUnavailableView("Movimiento no disponible", systemImage: "doc.questionmark", description: Text("La consulta actual no incluye este movimiento."))
            }
        }
        .navigationTitle("Detalle de movimiento")
    }

    private func formatted(_ amount: BusinessFinanceAmount) -> String {
        viewModel.formatted(amount)
    }
}

struct BusinessFinanceOpenItemsView: View {
    @Bindable var viewModel: BusinessFinanceControlViewModel
    let contextID: UUID

    var body: some View {
        BusinessFinanceControlReadView(viewModel: viewModel, surface: .receivablesAndPayables, contextID: contextID) { snapshot in
            List {
                Section("Por cobrar") {
                    openItems(.receivable, snapshot: snapshot)
                }

                Section("Por pagar") {
                    openItems(.payable, snapshot: snapshot)
                }
            }
            .navigationTitle("Partidas abiertas")
        }
    }

    @ViewBuilder
    private func openItems(_ side: BusinessFinanceOpenItemSide, snapshot: BusinessFinanceControlSnapshot) -> some View {
        let items = snapshot.openItems.filter { $0.side == side }
        if items.isEmpty {
            Text("Sin partidas.")
                .foregroundStyle(.secondary)
        } else {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(item.partyDisplayName)
                            .font(.headline)
                        Spacer()
                        Text(formatted(item.outstandingAmount))
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                    }

                    Text([item.dueDate, item.status].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func formatted(_ amount: BusinessFinanceAmount) -> String {
        viewModel.formatted(amount)
    }
}

struct BusinessFinanceCashBankView: View {
    @Bindable var viewModel: BusinessFinanceControlViewModel
    let contextID: UUID

    var body: some View {
        BusinessFinanceControlReadView(viewModel: viewModel, surface: .cashAndBank, contextID: contextID) { snapshot in
            List {
                if snapshot.cashAndBank.isEmpty {
                    Text("Sin cuentas disponibles.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(snapshot.cashAndBank) { account in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label(
                                    account.displayName,
                                    systemImage: account.kind == .cash
                                        ? "banknote"
                                        : "building.columns"
                                )
                                .font(.headline)

                                Spacer()

                                Text(formatted(account.balance))
                                    .font(.subheadline.monospacedDigit().weight(.semibold))
                            }

                            Text("\(account.asOf) · \(account.reconciliationStatus)")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            if let masked = account.maskedExternalReference {
                                Text(masked)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Caja y bancos")
        }
    }

    private func formatted(_ amount: BusinessFinanceAmount) -> String {
        viewModel.formatted(amount)
    }
}

struct BusinessFinanceHistoricalImportView: View {
    @Bindable var viewModel: BusinessFinanceControlViewModel
    let contextID: UUID
    @State private var runtimeActionMessage: String? = nil
    @State private var runtimeActionGeneration: UInt64? = nil

    private var canPresentActionMessage: Bool {
        viewModel.contextID == contextID && runtimeActionGeneration == viewModel.readGeneration && viewModel.snapshot != nil && !viewModel.isAccessDenied
    }

    var body: some View {
        BusinessFinanceControlReadView(viewModel: viewModel, surface: .historicalImport, contextID: contextID) { snapshot in
            List {
                Section {
                    BusinessFinanceControlNotice(
                        title: "Revisión antes de aplicar",
                        message: "Toda carga conserva archivo original, checksum y errores por fila. Nunca crea detalle histórico ausente.",
                        systemImage: "doc.badge.ellipsis",
                        tint: .blue
                    )
                }

                Section("Acciones autorizadas") {
                    Button("Seleccionar archivo para carga") {
                        guard viewModel.contextID == contextID, viewModel.allows(.uploadHistoricalImport) else { return }
                        runtimeActionGeneration = viewModel.readGeneration
                        runtimeActionMessage = "La carga de archivos todavía no está disponible desde esta pantalla."
                    }
                        .disabled(!viewModel.allows(.uploadHistoricalImport))
                    Button("Abrir vista previa") {
                        guard viewModel.contextID == contextID, viewModel.allows(.previewHistoricalImport) else { return }
                        runtimeActionGeneration = viewModel.readGeneration
                        runtimeActionMessage = "La vista previa todavía no está disponible desde esta pantalla."
                    }
                        .disabled(!viewModel.allows(.previewHistoricalImport))

                    if !viewModel.allows(.uploadHistoricalImport) || !viewModel.allows(.previewHistoricalImport) {
                        Text("Las acciones permanecen bloqueadas hasta recibir permiso y capacidad del backend.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Lotes") {
                    if snapshot.historicalImports.isEmpty {
                        Text("Sin importaciones.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(snapshot.historicalImports) { item in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.fileDisplayName)
                                    .font(.headline)
                                Text(
                                    "\(item.status) · \(item.acceptedRows) aceptadas · \(item.rejectedRows) rechazadas"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Importación histórica")
            .alert(
                "Acción no disponible",
                isPresented: Binding(
                    get: { canPresentActionMessage && runtimeActionMessage != nil },
                    set: { isPresented in
                        if !isPresented {
                            runtimeActionMessage = nil
                        }
                    }
                )
            ) {
                Button("Entendido", role: .cancel) {
                    runtimeActionMessage = nil
                }
            } message: {
                Text(canPresentActionMessage ? (runtimeActionMessage ?? "") : "")
            }
        }
    }
}

struct BusinessFinanceReconciliationView: View {
    @Bindable var viewModel: BusinessFinanceControlViewModel
    let contextID: UUID
    @State private var runtimeActionMessage: String? = nil
    @State private var runtimeActionGeneration: UInt64? = nil

    private var canPresentActionMessage: Bool {
        viewModel.contextID == contextID && runtimeActionGeneration == viewModel.readGeneration && viewModel.snapshot != nil && !viewModel.isAccessDenied
    }

    var body: some View {
        BusinessFinanceControlReadView(viewModel: viewModel, surface: .reconciliation, contextID: contextID) { snapshot in
            List {
                Section("Resumen") {
                    LabeledContent("Estado", value: snapshot.reconciliation.status)
                    LabeledContent(
                        "Coincidencias",
                        value: String(snapshot.reconciliation.matchedCount)
                    )
                    LabeledContent(
                        "Sin coincidencia",
                        value: String(snapshot.reconciliation.unmatchedCount)
                    )
                    LabeledContent(
                        "Duplicados",
                        value: String(snapshot.reconciliation.duplicateCount)
                    )
                    LabeledContent(
                        "Diferencia exacta",
                        value: formatted(snapshot.reconciliation.exactDifference)
                    )
                }

                Section {
                    Button("Revisar propuestas") {
                        guard viewModel.contextID == contextID, viewModel.allows(.reviewReconciliation) else { return }
                        runtimeActionGeneration = viewModel.readGeneration
                        runtimeActionMessage = "La revisión de propuestas todavía no está disponible desde esta pantalla."
                    }
                        .disabled(!viewModel.allows(.reviewReconciliation))

                    Text("La app revisa propuestas; nunca contabiliza ni concilia silenciosamente.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Conciliación")
            .alert(
                "Acción no disponible",
                isPresented: Binding(
                    get: { canPresentActionMessage && runtimeActionMessage != nil },
                    set: { isPresented in
                        if !isPresented {
                            runtimeActionMessage = nil
                        }
                    }
                )
            ) {
                Button("Entendido", role: .cancel) {
                    runtimeActionMessage = nil
                }
            } message: {
                Text(canPresentActionMessage ? (runtimeActionMessage ?? "") : "")
            }
        }
    }

    private func formatted(_ amount: BusinessFinanceAmount) -> String {
        viewModel.formatted(amount)
    }
}

struct BusinessFinanceCoverageView: View {
    @Bindable var viewModel: BusinessFinanceControlViewModel
    let contextID: UUID

    var body: some View {
        BusinessFinanceControlReadView(viewModel: viewModel, surface: .coverageAndCutover, contextID: contextID) { snapshot in
            List {
                Section("Cobertura") {
                    LabeledContent("Estado", value: snapshot.coverage.status)
                    LabeledContent(
                        "Rubros conciliados",
                        value: "\(snapshot.coverage.reconciledRubrics)/\(snapshot.coverage.requiredRubrics)"
                    )
                    LabeledContent(
                        "Pendientes",
                        value: String(snapshot.coverage.unresolvedCount)
                    )
                    LabeledContent(
                        "Readiness",
                        value: snapshot.coverage.readinessDecision
                    )
                    if let cutoverDate = snapshot.coverage.cutoverDate {
                        LabeledContent("Cutover", value: cutoverDate)
                    }
                }

                Section {
                    Text("El negocio puede revisar el estado. La aprobación de cutover pertenece a la supervisión administrativa.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Cobertura y cutover")
        }
    }
}

struct BusinessFinanceUnresolvedItemsView: View {
    @Bindable var viewModel: BusinessFinanceControlViewModel
    let contextID: UUID

    var body: some View {
        BusinessFinanceControlReadView(viewModel: viewModel, surface: .unresolvedItems, contextID: contextID) { snapshot in
            List {
                if snapshot.unresolvedItems.isEmpty {
                    Text("No existen pendientes reportados.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(snapshot.unresolvedItems) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(item.title)
                                    .font(.headline)
                                Spacer()
                                Text(item.severity)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.orange)
                            }

                            Text(item.explanation)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            Text("\(item.evidenceIds.count) evidencias")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .navigationTitle("Pendientes")
        }
    }
}
