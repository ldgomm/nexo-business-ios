//
//  BusinessAccountingReviewSurfaceView.swift
//  Nexo Business
//
//  Created by José Ruiz on 3/8/26.
//

import SwiftUI

struct BusinessAccountingReviewSurfaceView: View {
    @Bindable private var viewModel: BusinessAccountingReviewViewModel

    init(
        scope: BusinessAccountingReviewScope,
        effectivePermissions: Set<String>,
        repository: any BusinessAccountingReviewRepository
    ) {
        self.viewModel = BusinessAccountingReviewViewModel(
            scope: scope,
            effectivePermissions: effectivePermissions,
            repository: repository
        )
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                hero

                if viewModel.isLoading, viewModel.snapshot == nil {
                    loadingCard
                } else if let snapshot = viewModel.snapshot {
                    if let actionMessage = viewModel.actionMessage {
                        BusinessFinanceControlNotice(
                            title: "Decisión registrada",
                            message: actionMessage,
                            systemImage: "checkmark.circle.fill",
                            tint: .green
                        )
                    }
                    statusCard(snapshot)
                    professionalReviewCard(snapshot)
                    destinationsCard(snapshot)
                } else {
                    unavailableCard
                }
            }
            .padding(.horizontal, 11)
            .padding(.top, 11)
            .padding(.bottom, 34)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Revisión contable")
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await viewModel.load() }
        .task { await viewModel.loadIfNeeded() }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "books.vertical.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.indigo)
                    .frame(width: 48, height: 48)
                    .background(
                        Color.indigo.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text("Contabilidad y cierre")
                        .font(.title2.weight(.bold))

                    Text("Revisión trazable de asientos, libros, conciliaciones y estados financieros.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            BusinessFinanceControlNotice(
                title: "Backend autoritativo",
                message: "La app presenta resultados y envía decisiones autorizadas. No calcula totales, no crea asientos y no reemplaza la revisión profesional.",
                systemImage: "checkmark.shield",
                tint: .indigo
            )
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [
                    Color.indigo.opacity(0.15),
                    Color(uiColor: .secondarySystemGroupedBackground)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 26, style: .continuous)
        )
    }

    private var loadingCard: some View {
        BusinessFinanceControlSectionCard(
            title: "Cargando",
            subtitle: "Consultando el snapshot contable autoritativo.",
            systemImage: "arrow.triangle.2.circlepath"
        ) {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
        }
    }

    private var unavailableCard: some View {
        BusinessFinanceControlSectionCard(
            title: "Revisión no disponible",
            subtitle: "La pantalla falla de forma cerrada y no inventa datos.",
            systemImage: "lock.shield"
        ) {
            BusinessFinanceControlNotice(
                title: "Sin snapshot válido",
                message: viewModel.errorMessage ?? "No se recibió una respuesta contable íntegra.",
                systemImage: "info.circle",
                tint: .secondary
            )

            Button {
                Task { await viewModel.load() }
            } label: {
                Label("Reintentar", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    private func statusCard(
        _ snapshot: BusinessAccountingReviewSnapshot
    ) -> some View {
        BusinessFinanceControlSectionCard(
            title: "Estado contable",
            subtitle: "Alcance, presentación y balance recibidos del backend.",
            systemImage: "server.rack"
        ) {
            BusinessFinanceControlFactRow(
                title: "Periodo",
                value: snapshot.scope.periodLabel,
                systemImage: "calendar"
            )
            BusinessFinanceControlFactRow(
                title: "Marco",
                value: snapshot.presentation.accountingFrameworkLabel,
                systemImage: "doc.text"
            )
            BusinessFinanceControlFactRow(
                title: "Moneda",
                value: snapshot.presentation.functionalCurrencyCode,
                systemImage: "coloncurrencysign"
            )
            BusinessFinanceControlFactRow(
                title: "Configuración regional",
                value: snapshot.presentation.localeIdentifier,
                systemImage: "globe"
            )
            BusinessFinanceControlFactRow(
                title: "Zona horaria",
                value: snapshot.presentation.timezoneIdentifier,
                systemImage: "clock"
            )
            BusinessFinanceControlFactRow(
                title: "Balance",
                value: snapshot.dashboard.backendBalanceStatus,
                systemImage: "scale.3d",
                tint: snapshot.dashboard.backendBalanceStatus == "PASS" ? .green : .orange
            )
            BusinessFinanceControlFactRow(
                title: "Revisión",
                value: snapshot.sourceRevision,
                systemImage: "number"
            )
        }
    }

    private func professionalReviewCard(
        _ snapshot: BusinessAccountingReviewSnapshot
    ) -> some View {
        BusinessFinanceControlSectionCard(
            title: "Validación profesional",
            subtitle: "Estado real de los checkpoints contables de 29R.Q.",
            systemImage: "person.badge.shield.checkmark"
        ) {
            BusinessFinanceControlFactRow(
                title: "Resultado",
                value: snapshot.professionalValidation.status.rawValue,
                systemImage: "checklist",
                tint: professionalTint(snapshot.professionalValidation.status)
            )
            BusinessFinanceControlFactRow(
                title: "Fundamentos",
                value: snapshot.professionalValidation.foundationCheckpointStatus,
                systemImage: "building.columns"
            )
            BusinessFinanceControlFactRow(
                title: "Cierre",
                value: snapshot.professionalValidation.closeoutCheckpointStatus,
                systemImage: "lock.doc"
            )
            BusinessFinanceControlNotice(
                title: "Estado no sustituible",
                message: snapshot.professionalValidation.message,
                systemImage: "person.crop.circle.badge.exclamationmark",
                tint: professionalTint(snapshot.professionalValidation.status)
            )
        }
    }

    private func destinationsCard(
        _ snapshot: BusinessAccountingReviewSnapshot
    ) -> some View {
        BusinessFinanceControlSectionCard(
            title: "Superficies de revisión",
            subtitle: "Todas conservan cifras, estados y trazabilidad del snapshot.",
            systemImage: "square.grid.2x2"
        ) {
            VStack(spacing: 10) {
                if viewModel.canView(.dashboard) {
                    NavigationLink {
                        BusinessAccountingDashboardView(snapshot: snapshot)
                    } label: {
                        destinationRow(
                            title: "Resumen contable",
                            subtitle: "\(snapshot.dashboard.closeBlockers) bloqueos de cierre",
                            systemImage: "gauge.with.dots.needle.67percent"
                        )
                    }
                }

                if viewModel.canView(.suggestedEntries) {
                    NavigationLink {
                        BusinessAccountingSuggestedEntriesView(viewModel: viewModel)
                    } label: {
                        destinationRow(
                            title: "Asientos sugeridos",
                            subtitle: "\(snapshot.dashboard.pendingSuggestedEntries) pendientes",
                            systemImage: "list.clipboard"
                        )
                    }
                }

                if viewModel.canView(.books) {
                    NavigationLink {
                        BusinessAccountingBooksView(snapshot: snapshot)
                    } label: {
                        destinationRow(
                            title: "Diario, mayor y balanza",
                            subtitle: "\(snapshot.books.trialBalanceStatus)",
                            systemImage: "books.vertical"
                        )
                    }
                }

                if viewModel.canView(.supportingLedgers) {
                    NavigationLink {
                        BusinessAccountingSupportingLedgerView(snapshot: snapshot)
                    } label: {
                        destinationRow(
                            title: "Excepciones auxiliares",
                            subtitle: "\(snapshot.dashboard.supportingLedgerExceptions) abiertas",
                            systemImage: "exclamationmark.bubble"
                        )
                    }
                }

                if viewModel.canView(.reconciliations) {
                    NavigationLink {
                        BusinessAccountingReconciliationView(snapshot: snapshot)
                    } label: {
                        destinationRow(
                            title: "Conciliaciones",
                            subtitle: "\(snapshot.dashboard.reconciliationExceptions) excepciones",
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                    }
                }

                if viewModel.canView(.closeChecklist) {
                    NavigationLink {
                        BusinessAccountingCloseChecklistView(snapshot: snapshot)
                    } label: {
                        destinationRow(
                            title: "Checklist de cierre",
                            subtitle: "\(snapshot.closeChecklist.completedItems)/\(snapshot.closeChecklist.requiredItems)",
                            systemImage: "checklist.checked"
                        )
                    }
                }

                if viewModel.canView(.financialStatements) {
                    NavigationLink {
                        BusinessAccountingFinancialStatementsView(snapshot: snapshot)
                    } label: {
                        destinationRow(
                            title: "Estados financieros",
                            subtitle: "\(snapshot.dashboard.financialStatementsReady)/\(snapshot.dashboard.financialStatementsRequired) listos",
                            systemImage: "doc.text.magnifyingglass"
                        )
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func destinationRow(
        title: String,
        subtitle: String,
        systemImage: String
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.headline)
                .foregroundStyle(.indigo)
                .frame(width: 36, height: 36)
                .background(
                    Color.indigo.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(
            Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    private func professionalTint(
        _ status: BusinessAccountingProfessionalStatus
    ) -> Color {
        switch status {
        case .passed:
            return .green
        case .reviewRequired:
            return .orange
        case .blocked:
            return .red
        }
    }
}

private struct BusinessAccountingDashboardView: View {
    let snapshot: BusinessAccountingReviewSnapshot

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                BusinessFinanceControlSectionCard(
                    title: "Totales autoritativos",
                    subtitle: "Valores exactos y localizados por el backend.",
                    systemImage: "scale.3d"
                ) {
                    BusinessFinanceControlFactRow(
                        title: "Débitos",
                        value: snapshot.dashboard.totalDebits.displayValue,
                        systemImage: "arrow.down.left"
                    )
                    BusinessFinanceControlFactRow(
                        title: "Créditos",
                        value: snapshot.dashboard.totalCredits.displayValue,
                        systemImage: "arrow.up.right"
                    )
                    BusinessFinanceControlFactRow(
                        title: "Estado",
                        value: snapshot.dashboard.status,
                        systemImage: "checkmark.shield"
                    )
                }

                BusinessFinanceControlSectionCard(
                    title: "Carga de revisión",
                    subtitle: "Contadores recibidos; la app no los recalcula.",
                    systemImage: "number.square"
                ) {
                    fact("Asientos sugeridos", snapshot.dashboard.pendingSuggestedEntries)
                    fact("Excepciones auxiliares", snapshot.dashboard.supportingLedgerExceptions)
                    fact("Excepciones de conciliación", snapshot.dashboard.reconciliationExceptions)
                    fact("Bloqueos de cierre", snapshot.dashboard.closeBlockers)
                }
            }
            .padding(12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Resumen contable")
    }

    private func fact(_ title: String, _ value: Int) -> some View {
        BusinessFinanceControlFactRow(
            title: title,
            value: String(value),
            systemImage: "circle.fill"
        )
    }
}

private struct BusinessAccountingSuggestedEntriesView: View {
    @Bindable var viewModel: BusinessAccountingReviewViewModel

    var body: some View {
        List {
            if let snapshot = viewModel.snapshot {
                ForEach(snapshot.suggestedEntries) { entry in
                    NavigationLink {
                        BusinessAccountingSuggestedEntryDetailView(
                            entry: entry,
                            viewModel: viewModel
                        )
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(entry.description)
                                .font(.headline)
                            Text("\(entry.businessDate) · \(entry.reference)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack {
                                Text(entry.status.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                                Spacer()
                                Text(entry.totalDebit.displayValue)
                                    .font(.caption.monospacedDigit())
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if viewModel.snapshot?.suggestedEntries.isEmpty != false {
                ContentUnavailableView(
                    "Sin asientos pendientes",
                    systemImage: "checkmark.circle",
                    description: Text("El backend no reportó sugerencias que requieran revisión.")
                )
            }
        }
        .navigationTitle("Asientos sugeridos")
    }
}

private struct BusinessAccountingSuggestedEntryDetailView: View {
    let entry: BusinessAccountingSuggestedEntry
    @Bindable var viewModel: BusinessAccountingReviewViewModel
    @State private var prompt: BusinessAccountingDecisionPrompt?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                BusinessFinanceControlSectionCard(
                    title: entry.description,
                    subtitle: entry.reference,
                    systemImage: "list.clipboard"
                ) {
                    BusinessFinanceControlFactRow(
                        title: "Estado",
                        value: entry.status.rawValue,
                        systemImage: "checklist"
                    )
                    BusinessFinanceControlFactRow(
                        title: "Débito",
                        value: entry.totalDebit.displayValue,
                        systemImage: "arrow.down.left"
                    )
                    BusinessFinanceControlFactRow(
                        title: "Crédito",
                        value: entry.totalCredit.displayValue,
                        systemImage: "arrow.up.right"
                    )
                    BusinessFinanceControlFactRow(
                        title: "Solicitudes abiertas",
                        value: String(entry.openEvidenceRequests),
                        systemImage: "questionmark.bubble"
                    )
                }

                BusinessAccountingDrillDownCard(drillDown: entry.drillDown)

                if viewModel.canPerform(.requestEvidence) ||
                    viewModel.canPerform(.recommendApproval) ||
                    viewModel.canPerform(.reject) {
                    BusinessFinanceControlSectionCard(
                        title: "Decisión",
                        subtitle: "El backend aplica permisos, segregación y versión esperada.",
                        systemImage: "person.badge.shield.checkmark"
                    ) {
                        if viewModel.canPerform(.requestEvidence) {
                            actionButton(.requestEvidence, title: "Solicitar evidencia")
                        }
                        if viewModel.canPerform(.recommendApproval) {
                            actionButton(.recommendApproval, title: "Recomendar aprobación")
                        }
                        if viewModel.canPerform(.reject) {
                            actionButton(.reject, title: "Rechazar")
                                .tint(.red)
                        }
                    }
                }

                if let errorMessage = viewModel.errorMessage {
                    BusinessFinanceControlNotice(
                        title: "Decisión no registrada",
                        message: errorMessage,
                        systemImage: "exclamationmark.triangle",
                        tint: .orange
                    )
                }
            }
            .padding(12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Detalle del asiento")
        .sheet(item: $prompt) { prompt in
            BusinessAccountingDecisionSheet(
                decision: prompt.decision,
                isSubmitting: viewModel.isSubmitting
            ) { reason in
                Task {
                    await viewModel.submit(
                        decision: prompt.decision,
                        for: entry,
                        reason: reason
                    )
                }
            }
        }
    }

    private func actionButton(
        _ decision: BusinessAccountingReviewDecisionKind,
        title: String
    ) -> some View {
        Button {
            prompt = BusinessAccountingDecisionPrompt(decision: decision)
        } label: {
            Text(title)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .disabled(viewModel.isSubmitting)
    }
}

private struct BusinessAccountingBooksView: View {
    let snapshot: BusinessAccountingReviewSnapshot

    var body: some View {
        List {
            Section("Diario · \(snapshot.books.daybookTotalRows)") {
                ForEach(snapshot.books.daybookRows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.description).font(.headline)
                        Text("\(row.businessDate) · \(row.sequence)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("D \(row.debit.displayValue) · C \(row.credit.displayValue)")
                            .font(.caption.monospacedDigit())
                    }
                }
            }

            Section("Mayor · \(snapshot.books.ledgerTotalAccounts)") {
                ForEach(snapshot.books.ledgerAccounts) { account in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(account.accountCode) · \(account.accountName)")
                            .font(.headline)
                        Text("Cierre: \(account.closingBalance.displayValue) · \(account.lineCount) líneas")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Balanza · \(snapshot.books.trialBalanceTotalAccounts)") {
                ForEach(snapshot.books.trialBalanceRows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(row.accountCode) · \(row.accountName)")
                            .font(.headline)
                        Text("D \(row.debitBalance.displayValue) · C \(row.creditBalance.displayValue)")
                            .font(.caption.monospacedDigit())
                    }
                }
            }
        }
        .navigationTitle("Libros y balanza")
    }
}

private struct BusinessAccountingSupportingLedgerView: View {
    let snapshot: BusinessAccountingReviewSnapshot

    var body: some View {
        List(snapshot.supportingLedgerExceptions) { item in
            NavigationLink {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        BusinessFinanceControlSectionCard(
                            title: item.title,
                            subtitle: item.ledgerKind,
                            systemImage: "exclamationmark.bubble"
                        ) {
                            Text(item.explanation)
                            BusinessFinanceControlFactRow(
                                title: "Diferencia",
                                value: item.difference.displayValue,
                                systemImage: "plus.forwardslash.minus"
                            )
                        }
                        BusinessAccountingDrillDownCard(drillDown: item.drillDown)
                    }
                    .padding(12)
                }
                .background(Color(uiColor: .systemGroupedBackground))
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.headline)
                    Text("\(item.severity) · \(item.difference.displayValue)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .overlay {
            if snapshot.supportingLedgerExceptions.isEmpty {
                ContentUnavailableView("Sin excepciones", systemImage: "checkmark.circle")
            }
        }
        .navigationTitle("Auxiliares")
    }
}

private struct BusinessAccountingReconciliationView: View {
    let snapshot: BusinessAccountingReviewSnapshot

    var body: some View {
        List(snapshot.reconciliations) { item in
            NavigationLink {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        BusinessFinanceControlSectionCard(
                            title: item.title,
                            subtitle: item.subjectKind,
                            systemImage: "arrow.triangle.2.circlepath"
                        ) {
                            BusinessFinanceControlFactRow(
                                title: "Esperado",
                                value: item.expectedAmount.displayValue,
                                systemImage: "target"
                            )
                            BusinessFinanceControlFactRow(
                                title: "Real",
                                value: item.actualAmount.displayValue,
                                systemImage: "checkmark.circle"
                            )
                            BusinessFinanceControlFactRow(
                                title: "Diferencia",
                                value: item.difference.displayValue,
                                systemImage: "plus.forwardslash.minus"
                            )
                        }

                        if let attribution = item.cashAttribution {
                            BusinessFinanceControlSectionCard(
                                title: "Atribución de caja autorizada",
                                subtitle: "No sustituye el flujo completo del operador de 30R.",
                                systemImage: "cashregister"
                            ) {
                                BusinessFinanceControlFactRow(
                                    title: "Caja",
                                    value: attribution.registerLabel,
                                    systemImage: "banknote"
                                )
                                BusinessFinanceControlFactRow(
                                    title: "Sesión",
                                    value: attribution.sessionId,
                                    systemImage: "person.text.rectangle"
                                )
                                BusinessFinanceControlFactRow(
                                    title: "Estado",
                                    value: attribution.sessionStatus,
                                    systemImage: "checklist"
                                )
                            }
                        }

                        BusinessAccountingDrillDownCard(drillDown: item.drillDown)
                    }
                    .padding(12)
                }
                .background(Color(uiColor: .systemGroupedBackground))
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.headline)
                    Text("\(item.status) · \(item.difference.displayValue)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Conciliaciones")
    }
}

private struct BusinessAccountingCloseChecklistView: View {
    let snapshot: BusinessAccountingReviewSnapshot

    var body: some View {
        List {
            Section {
                LabeledContent("Estado", value: snapshot.closeChecklist.status)
                LabeledContent(
                    "Completado",
                    value: "\(snapshot.closeChecklist.completedItems)/\(snapshot.closeChecklist.requiredItems)"
                )
                LabeledContent("Bloqueantes", value: String(snapshot.closeChecklist.blockingItems))
            }

            Section("Controles") {
                ForEach(snapshot.closeChecklist.items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(systemName: item.blocking ? "xmark.octagon.fill" : "checkmark.circle.fill")
                                .foregroundStyle(item.blocking ? .red : .green)
                            Text(item.title).font(.headline)
                        }
                        Text(item.explanation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(item.status)
                            .font(.caption.weight(.semibold))
                    }
                }
            }
        }
        .navigationTitle("Checklist de cierre")
    }
}

private struct BusinessAccountingFinancialStatementsView: View {
    let snapshot: BusinessAccountingReviewSnapshot

    var body: some View {
        List(snapshot.financialStatements) { statement in
            NavigationLink {
                List {
                    Section {
                        LabeledContent("Estado", value: statement.status)
                        LabeledContent("Ecuación", value: statement.equationStatus)
                        if let method = statement.method {
                            LabeledContent("Método", value: method)
                        }
                        LabeledContent("Periodo", value: statement.periodLabel)
                    }

                    Section("Líneas · \(statement.backendTotalLines)") {
                        ForEach(statement.lines) { line in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(line.code) · \(line.label)")
                                    .font(.headline)
                                Text(line.currentAmount.displayValue)
                                    .font(.subheadline.monospacedDigit())
                                if let comparative = line.comparativeAmount {
                                    Text("Comparativo: \(comparative.displayValue)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .navigationTitle(statement.kind.displayTitle)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(statement.kind.displayTitle).font(.headline)
                    Text("\(statement.status) · \(statement.equationStatus)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Estados financieros")
    }
}

private struct BusinessAccountingDrillDownCard: View {
    let drillDown: BusinessAccountingDrillDown

    var body: some View {
        BusinessFinanceControlSectionCard(
            title: "Fuente y evidencia",
            subtitle: "Trazabilidad inmutable recibida del backend.",
            systemImage: "arrow.triangle.branch"
        ) {
            BusinessFinanceControlFactRow(
                title: "Hechos fuente",
                value: String(drillDown.sourceFactIds.count),
                systemImage: "point.3.connected.trianglepath.dotted"
            )
            BusinessFinanceControlFactRow(
                title: "Asientos",
                value: String(drillDown.journalEntryIds.count),
                systemImage: "list.number"
            )
            BusinessFinanceControlFactRow(
                title: "Evidencias",
                value: String(drillDown.evidenceIds.count),
                systemImage: "paperclip"
            )
            BusinessFinanceControlFactRow(
                title: "Revisión",
                value: drillDown.immutableRevision,
                systemImage: "lock.doc"
            )

            DisclosureGroup("Ver identificadores trazables") {
                VStack(alignment: .leading, spacing: 8) {
                    traceIdentifiers("Hechos fuente", drillDown.sourceFactIds)
                    traceIdentifiers("Asientos", drillDown.journalEntryIds)
                    traceIdentifiers("Evidencias", drillDown.evidenceIds)
                    traceIdentifiers("Documentos", drillDown.sourceDocumentReferences)
                }
                .padding(.top, 8)
            }
            .font(.caption.weight(.semibold))
        }
    }

    @ViewBuilder
    private func traceIdentifiers(
        _ title: String,
        _ values: [String]
    ) -> some View {
        if !values.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .foregroundStyle(.secondary)
                ForEach(values, id: \.self) { value in
                    Text(value)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
    }
}

private struct BusinessAccountingDecisionPrompt: Identifiable {
    let id = UUID()
    let decision: BusinessAccountingReviewDecisionKind
}

private struct BusinessAccountingDecisionSheet: View {
    let decision: BusinessAccountingReviewDecisionKind
    let isSubmitting: Bool
    let onSubmit: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Razón") {
                    TextEditor(text: $reason)
                        .frame(minHeight: 140)
                }

                Section {
                    Text("La app envía la decisión, la versión esperada y las evidencias. El backend decide si está autorizada.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(decisionTitle)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enviar") {
                        onSubmit(reason)
                        dismiss()
                    }
                    .disabled(
                        isSubmitting ||
                        reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                }
            }
        }
    }

    private var decisionTitle: String {
        switch decision {
        case .requestEvidence:
            return "Solicitar evidencia"
        case .recommendApproval:
            return "Recomendar aprobación"
        case .reject:
            return "Rechazar asiento"
        }
    }
}
