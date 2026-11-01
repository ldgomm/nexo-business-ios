//
//  BusinessReportsSurfaceView.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//
import SwiftUI

struct BusinessReportsSurfaceView: View {
    let context: BusinessReportSecurityContext
    let businessDate: String
    @State private var refreshIdentity: UUID?
    @Environment(\.scenePhase) private var scenePhase

    nonisolated private struct ReadIdentity: Equatable, Sendable {
        let context: BusinessReportSecurityContext
        let businessDate: String
    }

    @ObservedObject private var reportsViewModel: BusinessReportsViewModel
    @ObservedObject private var dailyFinanceViewModel: DailyFinanceViewModel

    init(
        context: BusinessReportSecurityContext,
        businessDate: String,
        reportsViewModel: BusinessReportsViewModel,
        dailyFinanceViewModel: DailyFinanceViewModel
    ) {
        self.context = context
        self.businessDate = businessDate
        self._reportsViewModel = ObservedObject(wrappedValue: reportsViewModel)
        self._dailyFinanceViewModel = ObservedObject(wrappedValue: dailyFinanceViewModel)
    }

    var body: some View {
        List {
            if reportsViewModel.isAccessDenied || dailyFinanceViewModel.isAccessDenied {
                Text(BusinessReportReadBoundary.restricted.message)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("business.reports.restricted")
            } else {
                Section("Reportes") { catalogueContent }
                Section("Finanzas diarias") { dailyFinanceContent }
            }
        }
        .navigationTitle("Reportes")
        .toolbar {
            Button("Actualizar") { Task { await refresh() } }
                .disabled(reportsViewModel.isLoading || dailyFinanceViewModel.isLoading)
        }
        .task(id: ReadIdentity(context: context, businessDate: businessDate)) { await refresh() }
        .onDisappear { conceal() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { conceal() }
            else if phase == .active { Task { await refresh() } }
        }
    }

    private func refresh() async {
        let identity = UUID()
        refreshIdentity = identity
        dailyFinanceViewModel.useAccessBoundary(reportsViewModel.accessBoundary)
        // Withdraw the old date before waiting for the catalogue request.
        dailyFinanceViewModel.conceal()
        await reportsViewModel.load(context: context)
        guard !Task.isCancelled, refreshIdentity == identity,
              reportsViewModel.accessBoundary.matches(context), !reportsViewModel.isAccessDenied else { return }
        await dailyFinanceViewModel.load(businessDate: businessDate, context: context)
    }

    private func conceal() {
        refreshIdentity = nil
        reportsViewModel.conceal()
        dailyFinanceViewModel.conceal()
    }

    @ViewBuilder
    private var catalogueContent: some View {
        if !reportsViewModel.accessBoundary.matches(context) {
            Text("Sin cargar")
        } else {
            switch reportsViewModel.state {
            case .idle:
                Text("Sin cargar")
            case .loading:
                ProgressView()
            case .empty:
                Text("No hay reportes autorizados")
            case .loaded(let catalogue):
                catalogueRows(catalogue)
            case .stale(let catalogue, let reason):
                Text("Pendiente de actualizar: \(reason)").foregroundStyle(.orange)
                catalogueRows(catalogue)
            case .partial(let catalogue, let missing):
                Text("Información parcial: \(missing.joined(separator: ", "))").foregroundStyle(.orange)
                catalogueRows(catalogue)
            case .failed(let failure):
                Text(failure.message).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func catalogueRows(_ catalogue: BusinessReportCatalogue) -> some View {
        ForEach(catalogue.definitions, id: \.id) { definition in
            VStack(alignment: .leading) {
                Text(definition.title)
                Text("\(definition.canonicalModule) · \(definition.sourceOwner)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var dailyFinanceContent: some View {
        if !dailyFinanceViewModel.accessBoundary.matches(context)
            || (dailyFinanceViewModel.currentSnapshot != nil
                && dailyFinanceViewModel.currentSnapshot?.parameters["business_date"] != businessDate.trimmingCharacters(in: .whitespacesAndNewlines)) {
            Text("Sin cargar")
        } else {
            switch dailyFinanceViewModel.state {
            case .idle:
                Text("Sin cargar")
            case .loading:
                ProgressView()
            case .empty:
                Text("No hay un informe financiero para esta fecha")
            case .loaded(let snapshot):
                snapshotRows(snapshot)
            case .stale(let snapshot, let reason):
                Text("Pendiente de actualizar: \(reason)").foregroundStyle(.orange)
                snapshotRows(snapshot)
            case .partial(let snapshot, let missing):
                Text("Información parcial: \(missing.joined(separator: ", "))").foregroundStyle(.orange)
                snapshotRows(snapshot)
            case .failed(let failure):
                Text(failure.message).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func snapshotRows(_ snapshot: BusinessReportSnapshot) -> some View {
        Text("Actualizado al \(snapshot.asOf) · \(snapshot.timezoneId)")
            .font(.caption)
            .foregroundStyle(.secondary)
        ForEach(snapshot.metrics, id: \.id) { metric in
            HStack {
                Text(metric.label)
                Spacer()
                Text(metric.displayValue)
                    .accessibilityLabel("\(metric.label), \(metric.displayValue)")
            }
        }
        Text("Huella de verificación \(snapshot.checksum)")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}
