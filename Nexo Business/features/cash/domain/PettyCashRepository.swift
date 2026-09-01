import Foundation

protocol BusinessPettyCashAuthorityRepository: Sendable {
    func loadWorkspace() async throws -> BusinessPettyCashWorkspaceProjection
    func selectFund(id: String) async throws -> BusinessPettyCashWorkspaceProjection
    func submit(
        command: BusinessPettyCashCommand,
        identity: BusinessCashCommandIdentity
    ) async throws -> BusinessPettyCashWorkspaceProjection
}
