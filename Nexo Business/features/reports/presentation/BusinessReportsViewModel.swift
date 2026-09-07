//
//  BusinessReportsViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Combine
import Foundation

@MainActor
final class BusinessReportsViewModel: ObservableObject {
    @Published private(set) var state: BusinessReportLoadState<BusinessReportCatalogue> = .idle
    @Published private(set) var selectedParameters: [String: String] = [:]

    private let repository: any BusinessReportsRepository
    private let pageSize: Int

    init(repository: any BusinessReportsRepository, pageSize: Int = 50) {
        self.repository = repository
        self.pageSize = pageSize
    }

    func load(context: BusinessReportSecurityContext) async {
        let previous = currentCatalogue
        state = .loading
        do {
            let catalogue = try await repository.fetchCatalogue(context: context, cursor: nil, pageSize: pageSize)
            state = catalogue.definitions.isEmpty ? .empty : .loaded(catalogue)
        } catch {
            let failure = BusinessReportFailure.presentation(from: error)
            if let previous {
                state = .stale(previous, reason: failure.message)
            } else {
                state = .failed(failure)
            }
        }
    }

    func loadNextPage(context: BusinessReportSecurityContext) async {
        guard let current = currentCatalogue,
              let cursor = current.nextCursor,
              !cursor.isEmpty else { return }
        do {
            let next = try await repository.fetchCatalogue(context: context, cursor: cursor, pageSize: pageSize)
            let merged = BusinessReportCatalogue(
                catalogueVersion: next.catalogueVersion,
                definitions: current.definitions + next.definitions,
                nextCursor: next.nextCursor,
                pageSize: next.pageSize,
                retainedUntil: next.retainedUntil
            )
            state = .loaded(merged)
        } catch {
            state = .partial(current, missingSections: ["next-page"])
        }
    }

    func setAuthorisedParameter(key: String, value: String) {
        selectedParameters[key] = value
    }

    func clearParameters() {
        selectedParameters = [:]
    }

    var currentCatalogue: BusinessReportCatalogue? {
        switch state {
        case .loaded(let catalogue), .stale(let catalogue, _), .partial(let catalogue, _):
            return catalogue
        case .idle, .loading, .empty, .failed:
            return nil
        }
    }
}
