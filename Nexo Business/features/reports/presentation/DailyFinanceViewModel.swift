import Foundation

@MainActor
final class DailyFinanceViewModel: BusinessReportPresentation<BusinessReportSnapshot> {
    private let repository: any BusinessReportsRepository
    private var currentDate: String?
    private let policy = BusinessReportAccessPolicy()

    init(repository: any BusinessReportsRepository, accessBoundary: BusinessReportReadBoundary? = nil) {
        self.repository = repository
        super.init(accessBoundary: accessBoundary)
    }

    var currentSnapshot: BusinessReportSnapshot? { currentValue }

    func load(businessDate: String, context: BusinessReportSecurityContext) async {
        let date = businessDate.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = accessBoundary.matches(context) && currentDate == date ? currentSnapshot : nil
        guard let ticket = begin(.daily(date), context: context) else { return }
        currentDate = date
        defer { finish(ticket) }
        do {
            try policy.authoriseRead(context: context)
            guard !date.isEmpty else { throw BusinessReportsAccessError.invalidIdentifier }
            let snapshot = try await repository.fetchDailyFinance(businessDate: date, context: context)
            guard isCurrent(ticket) else { return }
            guard snapshot.parameters["business_date"] == date else { throw BusinessReportsAccessError.staleSecurityRevision }
            if snapshot.lines.isEmpty && snapshot.metrics.isEmpty {
                publish(.empty, ticket: ticket)
            } else if snapshot.partial {
                publish(.partial(snapshot, missingSections: snapshot.missingSections), ticket: ticket)
            } else if snapshot.stale {
                publish(.stale(snapshot, reason: "La fuente indica que este informe necesita actualizarse."), ticket: ticket)
            } else {
                publish(.loaded(snapshot), ticket: ticket)
            }
        } catch { fail(error, ticket: ticket, previous: previous) }
    }
}
