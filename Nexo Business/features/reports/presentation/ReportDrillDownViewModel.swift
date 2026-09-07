//
//  ReportDrillDownViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Combine
import Foundation

@MainActor
final class ReportDrillDownViewModel: ObservableObject {
    @Published private(set) var state: BusinessReportLoadState<BusinessReportDrillDown> = .idle

    private let repository: any BusinessReportsRepository
    private let pageSize: Int

    init(repository: any BusinessReportsRepository, pageSize: Int = 50) {
        self.repository = repository
        self.pageSize = pageSize
    }

    func load(
        snapshotId: String,
        lineId: String,
        context: BusinessReportSecurityContext
    ) async {
        state = .loading
        do {
            let drillDown = try await repository.fetchDrillDown(
                snapshotId: snapshotId,
                lineId: lineId,
                cursor: nil,
                pageSize: pageSize,
                context: context
            )
            guard drillDown.complete,
                  !drillDown.canonicalSource.isEmpty,
                  (!drillDown.lines.isEmpty || !drillDown.evidence.isEmpty) else {
                state = .failed(BusinessReportFailure(
                    category: .backend,
                    code: "reports.drill_down.lineage_missing",
                    message: drillDown.missingReason ?? "Canonical drill-down lineage unavailable"
                ))
                return
            }
            state = .loaded(drillDown)
        } catch {
            state = .failed(BusinessReportFailure.presentation(from: error))
        }
    }
}
