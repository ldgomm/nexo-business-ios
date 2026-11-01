import Foundation

@MainActor
final class ReportDrillDownViewModel: BusinessReportPresentation<BusinessReportDrillDown> {
    private let repository: any BusinessReportsRepository
    private let pageSize: Int
    private let policy = BusinessReportAccessPolicy()

    init(repository: any BusinessReportsRepository, pageSize: Int = 50, accessBoundary: BusinessReportReadBoundary? = nil) {
        self.repository = repository
        self.pageSize = pageSize
        super.init(accessBoundary: accessBoundary)
    }

    func load(snapshotId: String, lineId: String, context: BusinessReportSecurityContext) async {
        guard let ticket = begin(.drillDown(snapshotId, lineId), context: context) else { return }
        defer { finish(ticket) }
        do {
            try policy.authoriseDrillDown(context: context)
            let snapshot = try policy.validatedIdentifier(snapshotId)
            let line = try policy.validatedIdentifier(lineId)
            let drillDown = try await repository.fetchDrillDown(snapshotId: snapshot, lineId: line,
                cursor: nil, pageSize: pageSize, context: context)
            guard isCurrent(ticket) else { return }
            guard drillDown.snapshotId == snapshot, drillDown.lineId == line else {
                throw BusinessReportsAccessError.staleSecurityRevision
            }
            guard drillDown.complete, !drillDown.canonicalSource.isEmpty,
                  (!drillDown.lines.isEmpty || !drillDown.evidence.isEmpty) else {
                throw BusinessReportFailure(category: .backend, code: "reports.drill_down.lineage_missing",
                    message: "No se pudo verificar el origen del detalle.")
            }
            publish(.loaded(drillDown), ticket: ticket)
        } catch { fail(error, ticket: ticket) }
    }
}
