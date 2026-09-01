import Foundation

@MainActor
final class Business30RPGFWarehouseExecutionViewModel {
    private let repository: any Business30RPGFLogisticsRepository
    private let context: Business30RPGFLogisticsAccessContext
    private(set) var work: [Business30RPGFWarehouseWorkProjection] = []
    private(set) var lastOutcome: Business30RPGFLogisticsOutcome?
    private(set) var lastError: Business30RPGFOperationError?

    init(repository: any Business30RPGFLogisticsRepository, context: Business30RPGFLogisticsAccessContext) {
        self.repository = repository
        self.context = context
    }

    func refresh() async {
        do {
            work = try await repository.loadWarehouseWork(tenantId: context.tenantId, actorId: context.actorId)
                .filter { Business30RPGFLogisticsAccessPolicy.accepts($0, context: context) }
            lastError = nil
        } catch {
            work = []
            lastError = .transport(String(describing: error))
        }
    }

    func submit(_ intent: Business30RPGFLogisticsIntent, warehouseId: String) async {
        guard Business30RPGFLogisticsAccessPolicy.canExecuteWarehouse(warehouseId, context: context) else {
            lastError = .denied
            return
        }
        do {
            let outcome = try await repository.submit(intent)
            guard outcome.state.isKnown else {
                lastError = .unknownState(String(describing: outcome.state))
                return
            }
            lastOutcome = outcome
            lastError = nil
        } catch {
            lastError = .transport(String(describing: error))
        }
    }
}
