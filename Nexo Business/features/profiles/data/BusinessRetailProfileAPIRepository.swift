import Foundation

final class BusinessRetailProfileAPIRepository: BusinessRetailProfileRepository {
    private let transport: Business30RPGFHTTPTransport
    private let decoder: JSONDecoder

    init(transport: @escaping Business30RPGFHTTPTransport, decoder: JSONDecoder = JSONDecoder()) {
        self.transport = transport
        self.decoder = decoder
    }

    func loadProjection(context: BusinessRetailProfileRequestContext) async throws -> BusinessRetailProfileProjection {
        let tenantId = context.tenantId.trimmingCharacters(in: .whitespacesAndNewlines)
        let actorId = context.actorId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tenantId.isEmpty, !actorId.isEmpty else { throw BusinessRetailProfileRepositoryError.invalidRequest }
        var components = URLComponents()
        components.path = "/api/v1/business/profile-composition"
        components.queryItems = [
            URLQueryItem(name: "tenantId", value: tenantId),
            URLQueryItem(name: "actorId", value: actorId),
        ]
        guard let path = components.string else { throw BusinessRetailProfileRepositoryError.invalidRequest }
        let request = Business30RPGFHTTPRequest(
            method: "GET",
            path: path,
            headers: ["X-Nexo-Tenant": tenantId, "X-Nexo-Actor": actorId],
            body: nil
        )
        do {
            return try decoder.decode(BusinessRetailProfileProjection.self, from: try await transport(request))
        } catch let error as BusinessRetailProfileRepositoryError {
            throw error
        } catch {
            throw BusinessRetailProfileRepositoryError.invalidResponse
        }
    }
}
extension BusinessRetailProfileAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "retail_profile_projection",
        requirement: .init(
            permission: "profiles.read", capability: "retail", requiresExpectedRevision: false,
            containsSensitiveFields: true
        ),
        supportsMutation: false
    )
}
