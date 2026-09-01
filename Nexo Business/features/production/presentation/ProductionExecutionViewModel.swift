import Foundation

@MainActor
final class Business30RPGFProductionExecutionViewModel {
    private let repository: any Business30RPGFProductionRepository
    private let context: Business30RPGFProductionAccessContext
    private(set) var lastOutcome: Business30RPGFProductionOutcome?
    private(set) var failure: Business30RPGFOperationError?

    init(repository: any Business30RPGFProductionRepository, context: Business30RPGFProductionAccessContext) {
        self.repository = repository
        self.context = context
    }

    func submit(_ intent: Business30RPGFProductionIntent) async {
        guard Business30RPGFProductionAccessPolicy.canExecute(orderId: intent.productionOrderId, context: context) else {
            failure = .denied
            return
        }
        do {
            let outcome = try await repository.submit(intent)
            guard outcome.state.isKnown else { failure = .unknownState("production"); return }
            lastOutcome = outcome
            failure = nil
        } catch {
            failure = .transport(String(describing: error))
        }
    }
}
