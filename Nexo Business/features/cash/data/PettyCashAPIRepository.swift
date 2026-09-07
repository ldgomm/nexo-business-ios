//
//  PettyCashAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

enum BusinessPettyCashRoutes {
    static let funds = "/api/v1/business/petty-cash/funds"
    static let commands = "/api/v1/business/petty-cash/commands"

    static func fund(id: String) -> String {
        "/api/v1/business/petty-cash/funds/\(id)"
    }
}

enum BusinessPettyCashEndpoint: Equatable, Sendable {
    case loadWorkspace
    case selectFund(String)
    case command(BusinessPettyCashCommand, BusinessCommandIdentity)

    var canonicalPath: String {
        switch self {
        case .loadWorkspace: return BusinessPettyCashRoutes.funds
        case .selectFund(let id): return BusinessPettyCashRoutes.fund(id: id)
        case .command: return BusinessPettyCashRoutes.commands
        }
    }
}

final class BusinessPettyCashAPIRepository: BusinessPettyCashAuthorityRepository, @unchecked Sendable {
    typealias Sender = @Sendable (BusinessPettyCashEndpoint) async throws -> BusinessPettyCashWorkspaceProjection
    private let send: Sender

    init(send: @escaping Sender) {
        self.send = send
    }

    func loadWorkspace() async throws -> BusinessPettyCashWorkspaceProjection {
        try await send(.loadWorkspace)
    }

    func selectFund(id: String) async throws -> BusinessPettyCashWorkspaceProjection {
        try await send(.selectFund(id))
    }

    func submit(
        command: BusinessPettyCashCommand,
        identity: BusinessCommandIdentity
    ) async throws -> BusinessPettyCashWorkspaceProjection {
        try await send(.command(command, identity))
    }
}

extension BusinessPettyCashAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "petty_cash",
        requirement: .init(permission: "cash.petty.mutate", capability: "petty_cash"),
        supportsMutation: true
    )
}
