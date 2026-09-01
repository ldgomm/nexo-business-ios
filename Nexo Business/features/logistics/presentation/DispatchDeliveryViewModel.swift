import Foundation

@MainActor
final class Business30RPGFDispatchDeliveryViewModel {
    private let repository: any Business30RPGFLogisticsRepository
    private let context: Business30RPGFLogisticsAccessContext
    private(set) var deliveries: [Business30RPGFWarehouseWorkProjection] = []
    private(set) var lastOutcome: Business30RPGFLogisticsOutcome?
    private(set) var failure: Business30RPGFOperationError?

    init(repository: any Business30RPGFLogisticsRepository, context: Business30RPGFLogisticsAccessContext) {
        self.repository = repository
        self.context = context
    }

    func refresh() async {
        do {
            deliveries = try await repository.loadDeliveryWork(tenantId: context.tenantId, actorId: context.actorId)
                .filter { Business30RPGFLogisticsAccessPolicy.accepts($0, context: context) }
            failure = nil
        } catch {
            deliveries = []
            failure = .transport(String(describing: error))
        }
    }

    func complete(_ intent: Business30RPGFLogisticsIntent, tripId: String) async {
        guard Business30RPGFLogisticsAccessPolicy.canCompleteDelivery(tripId, context: context) else {
            failure = .denied
            return
        }
        do {
            lastOutcome = try await repository.submit(intent)
            failure = lastOutcome?.state.isKnown == true ? nil : .unknownState("delivery")
        } catch {
            failure = .transport(String(describing: error))
        }
    }
}
