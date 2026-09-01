import SwiftUI

struct BusinessPayrollReviewSurfaceView: View {
    @ObservedObject private var model: PayrollReviewViewModel

    init(model: PayrollReviewViewModel) { self.model = model }

    var body: some View {
        Group {
            switch model.state {
            case .idle:
                ProgressView().task { await model.load() }
            case .loading:
                ProgressView("Loading payroll review")
            case .failed(let message):
                VStack(spacing: 8) {
                    Image(systemName: "person.text.rectangle")
                    Text("Payroll review unavailable").font(.headline)
                    Text(message).foregroundStyle(.secondary)
                }
            case .loaded(let runs):
                List(runs) { run in
                    VStack(alignment: .leading) {
                        Text(run.periodStartsOn + " – " + run.periodEndsOn)
                        Text(run.netAmount + " " + run.currencyCode).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Payroll review")
    }
}
