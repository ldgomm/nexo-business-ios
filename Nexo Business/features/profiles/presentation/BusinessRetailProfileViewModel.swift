import SwiftUI
import Combine

@MainActor
final class BusinessRetailProfileViewModel: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case loaded(BusinessRetailComposition)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    private let repository: any BusinessRetailProfileRepository
    private let requestContext: BusinessRetailProfileRequestContext
    private let compositionPolicy: BusinessRetailProfileCompositionPolicy

    init(
        repository: any BusinessRetailProfileRepository,
        requestContext: BusinessRetailProfileRequestContext,
        compositionPolicy: BusinessRetailProfileCompositionPolicy
    ) {
        self.repository = repository
        self.requestContext = requestContext
        self.compositionPolicy = compositionPolicy
    }

    var composition: BusinessRetailComposition {
        guard case let .loaded(value) = state else { return .empty }
        return value
    }

    func load() async {
        state = .loading
        do {
            state = .loaded(compositionPolicy.compose(try await repository.loadProjection(context: requestContext)))
        } catch {
            state = .failed("Unable to load the authorised business profile.")
        }
    }
}
