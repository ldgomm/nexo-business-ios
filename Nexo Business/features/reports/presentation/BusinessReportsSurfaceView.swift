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
            Section("Reports") {
                catalogueContent
            }
            Section("Daily finance") {
                dailyFinanceContent
            }
        }
        .navigationTitle("Reports")
        .toolbar {
            Button("Refresh") {
                Task {
                    await reportsViewModel.load(context: context)
                    await dailyFinanceViewModel.load(businessDate: businessDate, context: context)
                }
            }
        }
        .task {
            await reportsViewModel.load(context: context)
            await dailyFinanceViewModel.load(businessDate: businessDate, context: context)
        }
    }

    @ViewBuilder
    private var catalogueContent: some View {
        switch reportsViewModel.state {
        case .idle:
            Text("Not loaded")
        case .loading:
            ProgressView()
        case .empty:
            Text("No authorised reports")
        case .loaded(let catalogue):
            catalogueRows(catalogue)
        case .stale(let catalogue, let reason):
            Text("Stale: \(reason)").foregroundStyle(.orange)
            catalogueRows(catalogue)
        case .partial(let catalogue, let missing):
            Text("Partial: \(missing.joined(separator: ", "))").foregroundStyle(.orange)
            catalogueRows(catalogue)
        case .failed(let failure):
            Text(failure.message).foregroundStyle(.red)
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
        switch dailyFinanceViewModel.state {
        case .idle:
            Text("Not loaded")
        case .loading:
            ProgressView()
        case .empty:
            Text("No daily finance snapshot")
        case .loaded(let snapshot):
            snapshotRows(snapshot)
        case .stale(let snapshot, let reason):
            Text("Stale: \(reason)").foregroundStyle(.orange)
            snapshotRows(snapshot)
        case .partial(let snapshot, let missing):
            Text("Partial: \(missing.joined(separator: ", "))").foregroundStyle(.orange)
            snapshotRows(snapshot)
        case .failed(let failure):
            Text(failure.message).foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private func snapshotRows(_ snapshot: BusinessReportSnapshot) -> some View {
        Text("As of \(snapshot.asOf) · \(snapshot.timezoneId)")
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
        Text("Checksum \(snapshot.checksum)")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}
