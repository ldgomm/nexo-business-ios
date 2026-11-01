import Combine
import Foundation

@MainActor
final class BusinessReportsViewModel: BusinessReportPresentation<BusinessReportCatalogue> {
    @Published private var parameters: [String: String] = [:]
    private var parameterGeneration: UInt64 = 0
    private var parameterBoundary: ObjectIdentifier?
    private let repository: any BusinessReportsRepository
    private let pageSize: Int
    private let policy = BusinessReportAccessPolicy()

    init(repository: any BusinessReportsRepository, pageSize: Int = 50, accessBoundary: BusinessReportReadBoundary? = nil) {
        self.repository = repository
        self.pageSize = pageSize
        super.init(accessBoundary: accessBoundary)
    }

    var currentCatalogue: BusinessReportCatalogue? { currentValue }
    var selectedParameters: [String: String] {
        guard !isAccessDenied, parameterGeneration == accessBoundary.generation,
              parameterBoundary == ObjectIdentifier(accessBoundary), let catalogue = currentCatalogue else { return [:] }
        let available = catalogue.definitions.flatMap(\.parameters)
        return parameters.filter { key, value in
            available.contains { $0.key == key && ($0.allowedValues.isEmpty || $0.allowedValues.contains(value)) }
        }
    }

    func load(context: BusinessReportSecurityContext) async {
        let previous = accessBoundary.matches(context) ? currentCatalogue : nil
        guard let ticket = begin(.catalogue, context: context) else { return }
        defer { finish(ticket) }
        do {
            try policy.authoriseRead(context: context)
            let catalogue = try await repository.fetchCatalogue(context: context, cursor: nil, pageSize: pageSize)
            guard isCurrent(ticket) else { return }
            try validate(catalogue, context: context)
            publish(catalogue.definitions.isEmpty ? .empty : .loaded(catalogue), ticket: ticket)
        } catch { fail(error, ticket: ticket, previous: previous) }
    }

    func loadNextPage(context: BusinessReportSecurityContext) async {
        guard accessBoundary.matches(context) else { await load(context: context); return }
        guard !isAccessDenied, let current = currentCatalogue,
              let cursor = current.nextCursor, !cursor.isEmpty else { return }
        guard let ticket = begin(.page(cursor), context: context) else { return }
        defer { finish(ticket) }
        do {
            try policy.authoriseRead(context: context)
            let next = try await repository.fetchCatalogue(context: context, cursor: cursor, pageSize: pageSize)
            guard isCurrent(ticket) else { return }
            try validate(next, context: context)
            guard next.catalogueVersion == current.catalogueVersion else {
                throw BusinessReportsAccessError.staleSecurityRevision
            }
            var definitions = current.definitions
            for definition in next.definitions {
                if let index = definitions.firstIndex(where: { $0.id == definition.id }) { definitions[index] = definition }
                else { definitions.append(definition) }
            }
            let merged = BusinessReportCatalogue(catalogueVersion: next.catalogueVersion, definitions: definitions,
                nextCursor: next.nextCursor == cursor ? nil : next.nextCursor,
                pageSize: next.pageSize, retainedUntil: next.retainedUntil)
            publish(.loaded(merged), ticket: ticket)
        } catch { fail(error, ticket: ticket, previous: current) }
    }

    func setAuthorisedParameter(key: String, value: String) {
        guard !isAccessDenied, let catalogue = currentCatalogue,
              let parameter = catalogue.definitions.flatMap(\.parameters).first(where: { $0.key == key }),
              parameter.allowedValues.isEmpty || parameter.allowedValues.contains(value) else { return }
        if parameterGeneration != accessBoundary.generation || parameterBoundary != ObjectIdentifier(accessBoundary) {
            parameters = [:]
        }
        parameterGeneration = accessBoundary.generation
        parameterBoundary = ObjectIdentifier(accessBoundary)
        parameters[key] = value
    }

    func clearParameters() { parameters = [:] }

    private func validate(_ catalogue: BusinessReportCatalogue, context: BusinessReportSecurityContext) throws {
        _ = try policy.boundedPageSize(catalogue.pageSize)
        for definition in catalogue.definitions { try policy.authoriseRead(context: context, definition: definition) }
    }
}
