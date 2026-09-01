//
//  BusinessHomeViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation
import Observation

@MainActor
@Observable
class BusinessHomeViewModel {
    private(set) var state: AsyncViewState<BusinessContextResponse> = .idle

    private let organizationId: String
    private let repository: BusinessContextRepository

    init(
        organizationId: String,
        contextRepository: BusinessContextRepository
    ) {
        self.organizationId = organizationId
        self.repository = contextRepository
    }

    func load() async {
        state = .loading

        do {
            let context = try await repository.getContext(
                organizationId: organizationId
            )
            state = .loaded(context)
        } catch let error as APIError {
            state = .failed(error.userMessage)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

extension BusinessHomeViewModel {
    nonisolated static func roleCapabilityPendingState(
        isLoading: Bool,
        failureMessage: String?,
        counts: [BusinessRolePendingScope: Int],
        authorisedScopes: Set<BusinessRolePendingScope>
    ) -> BusinessRoleCapabilityPendingState {
        if isLoading { return .loading }
        if let failureMessage {
            let normalised = failureMessage.trimmingCharacters(in: .whitespacesAndNewlines)
            if !normalised.isEmpty { return .failed(normalised) }
        }
        let items = counts
            .filter { authorisedScopes.contains($0.key) && $0.value > 0 }
            .map { BusinessRolePendingItem(scope: $0.key, count: $0.value) }
            .sorted { $0.scope.sortOrder < $1.scope.sortOrder }
        return .loaded(items)
    }
}

