//
//  DailyFinanceViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Combine
import Foundation

@MainActor
final class DailyFinanceViewModel: ObservableObject {
    @Published private(set) var state: BusinessReportLoadState<BusinessReportSnapshot> = .idle

    private let repository: any BusinessReportsRepository

    init(repository: any BusinessReportsRepository) {
        self.repository = repository
    }

    func load(businessDate: String, context: BusinessReportSecurityContext) async {
        let previous = currentSnapshot
        state = .loading
        do {
            let snapshot = try await repository.fetchDailyFinance(businessDate: businessDate, context: context)
            if snapshot.lines.isEmpty && snapshot.metrics.isEmpty {
                state = .empty
            } else if snapshot.partial {
                state = .partial(snapshot, missingSections: snapshot.missingSections)
            } else if snapshot.stale {
                state = .stale(snapshot, reason: "backend-marked-stale")
            } else {
                state = .loaded(snapshot)
            }
        } catch {
            let failure = BusinessReportFailure.presentation(from: error)
            if let previous {
                state = .stale(previous, reason: failure.message)
            } else {
                state = .failed(failure)
            }
        }
    }

    var currentSnapshot: BusinessReportSnapshot? {
        switch state {
        case .loaded(let snapshot), .stale(let snapshot, _), .partial(let snapshot, _):
            return snapshot
        case .idle, .loading, .empty, .failed:
            return nil
        }
    }
}
