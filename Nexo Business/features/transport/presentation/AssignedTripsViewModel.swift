import Foundation

@MainActor
final class Business30RPGFAssignedTripsViewModel {
    private let repository: any Business30RPGFTransportRepository
    private let context: Business30RPGFLogisticsAccessContext
    private(set) var trips: [Business30RPGFAssignedTripProjection] = []
    private(set) var lastOutcome: Business30RPGFTransportOutcome?
    private(set) var failure: Business30RPGFOperationError?

    init(repository: any Business30RPGFTransportRepository, context: Business30RPGFLogisticsAccessContext) {
        self.repository = repository
        self.context = context
    }

    func refresh() async {
        do {
            trips = try await repository.loadAssignedTrips(tenantId: context.tenantId, actorId: context.actorId)
                .filter { $0.tenantId == context.tenantId && $0.assignedActorId == context.actorId && context.assignedTripIds.contains($0.id) && $0.state.isKnown }
            failure = nil
        } catch {
            trips = []
            failure = .transport(String(describing: error))
        }
    }

    func submit(_ intent: Business30RPGFTransportIntent) async {
        guard context.assignedTripIds.contains(intent.tripId), context.permissions.contains("transport.execute") else {
            failure = .denied
            return
        }
        do {
            lastOutcome = try await repository.submit(intent)
            failure = lastOutcome?.state.isKnown == true ? nil : .unknownState("trip")
        } catch {
            failure = .transport(String(describing: error))
        }
    }
}
