//
//  ReportExportViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Combine
import Foundation

@MainActor
final class ReportExportViewModel: ObservableObject {
    @Published private(set) var state: BusinessReportLoadState<BusinessReportExportJob> = .idle

    private let repository: any BusinessReportsRepository

    init(repository: any BusinessReportsRepository) {
        self.repository = repository
    }

    func request(
        _ request: BusinessReportExportRequest,
        context: BusinessReportSecurityContext
    ) async {
        state = .loading
        do {
            let job = try await repository.requestExport(request, context: context)
            state = .loaded(job)
        } catch {
            state = .failed(BusinessReportFailure.presentation(from: error))
        }
    }

    func refresh(id: String, context: BusinessReportSecurityContext) async {
        do {
            let job = try await repository.fetchExportJob(id: id, context: context)
            if job.state == .expired {
                state = .failed(BusinessReportFailure(
                    category: .unavailable,
                    code: "reports.export.expired",
                    message: "Export delivery has expired"
                ))
            } else if job.state == .failed {
                state = .failed(BusinessReportFailure(
                    category: .backend,
                    code: job.failureCode ?? "reports.export.failed",
                    message: job.failureMessage ?? "Export failed"
                ))
            } else {
                state = .loaded(job)
            }
        } catch {
            state = .failed(BusinessReportFailure.presentation(from: error))
        }
    }
}
