import Foundation

protocol Business30RPGFTransportRepository {
    func loadAssignedTrips(tenantId: String, actorId: String) async throws -> [Business30RPGFAssignedTripProjection]
    func submit(_ intent: Business30RPGFTransportIntent) async throws -> Business30RPGFTransportOutcome
}
