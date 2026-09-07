//
//  PettyCashRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

protocol BusinessPettyCashAuthorityRepository: Sendable {
    func loadWorkspace() async throws -> BusinessPettyCashWorkspaceProjection
    func selectFund(id: String) async throws -> BusinessPettyCashWorkspaceProjection
    func submit(
        command: BusinessPettyCashCommand,
        identity: BusinessCommandIdentity
    ) async throws -> BusinessPettyCashWorkspaceProjection
}
