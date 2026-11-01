import Foundation

@MainActor
final class ReportExportViewModel: BusinessReportPresentation<BusinessReportExportJob> {
    private let repository: any BusinessReportsRepository
    private let policy = BusinessReportAccessPolicy()
    private var knownJob: (id: String, intent: String, context: BusinessReportSecurityContext)?

    init(repository: any BusinessReportsRepository, accessBoundary: BusinessReportReadBoundary? = nil) {
        self.repository = repository
        super.init(accessBoundary: accessBoundary)
    }

    func request(_ request: BusinessReportExportRequest, context: BusinessReportSecurityContext) async {
        guard let ticket = begin(.requestExport(request), context: context) else { return }
        defer { finish(ticket) }
        do {
            try policy.authoriseExport(context: context, formulaSafe: request.formulaSafeRequired)
            let job = try await repository.requestExport(request, context: context)
            guard isCurrent(ticket) else { return }
            guard !job.id.isEmpty, job.logicalIntentId == request.logicalIntentId else {
                throw BusinessReportsAccessError.staleSecurityRevision
            }
            knownJob = (job.id, request.logicalIntentId, context)
            // The POST acknowledgement never restores an old delivery reference.
            let confirmed = try await repository.fetchExportJob(id: job.id, context: context)
            guard isCurrent(ticket) else { return }
            try validate(confirmed, id: job.id, intent: request.logicalIntentId)
            publishJob(confirmed, ticket: ticket)
        } catch { fail(error, ticket: ticket) }
    }

    func refresh(id: String, context: BusinessReportSecurityContext) async {
        guard let ticket = begin(.exportJob(id), context: context) else { return }
        defer { finish(ticket) }
        do {
            try policy.authoriseExport(context: context, formulaSafe: true)
            let identifier = try policy.validatedIdentifier(id)
            let job = try await repository.fetchExportJob(id: identifier, context: context)
            guard isCurrent(ticket) else { return }
            let intent = knownJob?.context == context && knownJob?.id == identifier ? knownJob?.intent : nil
            try validate(job, id: identifier, intent: intent)
            publishJob(job, ticket: ticket)
        } catch { fail(error, ticket: ticket) }
    }

    private func validate(_ job: BusinessReportExportJob, id: String, intent: String?) throws {
        guard job.id == id, intent == nil || job.logicalIntentId == intent else {
            throw BusinessReportsAccessError.staleSecurityRevision
        }
        if job.state == .available, job.manifest?.formulaSafe != true {
            throw BusinessReportsAccessError.unsafeExportFormula
        }
    }

    private func publishJob(_ job: BusinessReportExportJob, ticket: BusinessReportReadTicket) {
        if job.state == .expired {
            fail(BusinessReportFailure(category: .unavailable, code: "reports.export.expired",
                message: "La entrega de esta exportación ha vencido."), ticket: ticket)
        } else if job.state == .failed {
            fail(BusinessReportFailure(category: .backend, code: job.failureCode ?? "reports.export.failed",
                message: "No se pudo preparar la exportación."), ticket: ticket)
        } else if job.state == .available {
            publish(.loaded(job), ticket: ticket)
        } else {
            let pending = BusinessReportExportJob(id: job.id, logicalIntentId: job.logicalIntentId, state: job.state,
                manifest: job.manifest, deliveryURL: nil, failureCode: nil, failureMessage: nil)
            publish(.loaded(pending), ticket: ticket)
        }
    }
}
