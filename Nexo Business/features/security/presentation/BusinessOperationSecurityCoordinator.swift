//
//  BusinessOperationSecurityCoordinator.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

@MainActor
final class BusinessOperationSecurityCoordinator {
    enum State: Equatable {
        case idle
        case submitting
        case succeeded(replayed: Bool)
        case requiresAuthoritativeRefresh
        case ambiguous
        case blocked
    }

    static let supportsOfflineMutation = false
    private let repository: BusinessCommandSecurityAPIRepository
    private(set) var state: State = .idle

    init(repository: BusinessCommandSecurityAPIRepository) {
        self.repository = repository
    }

    func submit<Payload: Encodable, Output: Decodable>(
        path: String,
        payload: Payload,
        context: BusinessCommandSecurityContext,
        identity: BusinessCommandIdentity,
        requirement: BusinessCommandSecurityRequirement,
        responseType: Output.Type
    ) async throws -> BusinessCommandExecutionResult<Output> {
        state = .submitting
        do {
            let result = try await repository.execute(
                path: path,
                payload: payload,
                context: context,
                identity: identity,
                requirement: requirement,
                responseType: responseType
            )
            state = .succeeded(replayed: result.replayed)
            return result
        } catch let error as BusinessCommandSecurityError {
            switch error {
            case .revisionConflict:
                state = .requiresAuthoritativeRefresh
            case .ambiguousFailure:
                state = .ambiguous
            default:
                state = .blocked
            }
            throw error
        } catch {
            state = .blocked
            throw error
        }
    }
}
