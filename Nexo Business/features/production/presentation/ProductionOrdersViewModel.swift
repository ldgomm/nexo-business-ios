import Foundation

@MainActor
final class Business30RPGFProductionOrdersViewModel {
    private let repository: any Business30RPGFProductionRepository
    private let context: Business30RPGFProductionAccessContext
    private(set) var orders: [Business30RPGFProductionOrderProjection] = []
    private(set) var cost: Business30RPGFProductionCostProjection?
    private(set) var failure: Business30RPGFOperationError?

    init(repository: any Business30RPGFProductionRepository, context: Business30RPGFProductionAccessContext) {
        self.repository = repository
        self.context = context
    }

    func refresh() async {
        do {
            orders = try await repository.loadOrders(tenantId: context.tenantId, actorId: context.actorId)
                .filter { Business30RPGFProductionAccessPolicy.canRead($0, context: context) }
            failure = nil
        } catch {
            orders = []
            failure = .transport(String(describing: error))
        }
    }

    func loadCost(orderId: String) async {
        guard Business30RPGFProductionAccessPolicy.canReviewCost(orderId: orderId, context: context) else {
            cost = nil
            failure = .denied
            return
        }
        do { cost = try await repository.loadCost(orderId: orderId); failure = nil }
        catch { cost = nil; failure = .transport(String(describing: error)) }
    }
}
