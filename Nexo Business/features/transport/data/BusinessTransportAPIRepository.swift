import Foundation

final class BusinessTransportAPIRepository: Business30RPGFTransportRepository {
    private let transport: Business30RPGFHTTPTransport
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    init(transport: @escaping Business30RPGFHTTPTransport) { self.transport = transport }

    func loadAssignedTrips(tenantId: String, actorId: String) async throws -> [Business30RPGFAssignedTripProjection] {
        let request = Business30RPGFHTTPRequest(method: "GET", path: "/api/v1/business/transport/assigned-trips?tenantId=\(tenantId)&actorId=\(actorId)", headers: [:], body: nil)
        return try decoder.decode([Business30RPGFAssignedTripProjection].self, from: try await transport(request))
    }

    func submit(_ intent: Business30RPGFTransportIntent) async throws -> Business30RPGFTransportOutcome {
        let headers = ["Idempotency-Key": intent.command.idempotencyKey, "If-Match": String(intent.command.expectedRevision), "X-Request-ID": intent.command.requestId]
        let request = Business30RPGFHTTPRequest(method: "POST", path: "/api/v1/business/transport/trips/\(intent.tripId)/intents", headers: headers, body: try encoder.encode(intent))
        return try decoder.decode(Business30RPGFTransportOutcome.self, from: try await transport(request))
    }
}
