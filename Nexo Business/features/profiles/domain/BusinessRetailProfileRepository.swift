import Foundation

struct BusinessRetailProfileRequestContext: Equatable, Sendable {
    let tenantId: String
    let actorId: String
}

enum BusinessRetailProfileRepositoryError: Error, Equatable {
    case invalidRequest
    case invalidResponse
}

protocol BusinessRetailProfileRepository {
    func loadProjection(context: BusinessRetailProfileRequestContext) async throws -> BusinessRetailProfileProjection
}
