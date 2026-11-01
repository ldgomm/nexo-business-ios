import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessTeamAccessDenialTests: XCTestCase {
    func testCompleteReadPublishesAllCollectionsTogether() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertEqual(model.users.count, 1)
        XCTAssertEqual(model.roles.count, 1)
        XCTAssertEqual(model.roleTemplates.count, 1)
        XCTAssertEqual(model.capabilityGroups.count, 1)
        XCTAssertEqual(model.permissions.count, 1)
        XCTAssertEqual(model.branches.count, 1)
        XCTAssertEqual(Set(repo.reads), Set(TeamAccessRepository.readNames))
    }

    func testEveryCollectionDenialConcealsPreviouslyLoadedTeam() async {
        for name in TeamAccessRepository.readNames {
            let repo = TeamAccessRepository()
            let model = BusinessTeamViewModel(repository: repo)
            await model.load()
            repo.failures[name] = Self.denied
            await model.load()
            assertHidden(model)
            XCTAssertTrue(model.accessScope.isDenied, name)
            XCTAssertEqual(model.errorMessage, BusinessReadAccessState.restrictedMessage)
        }
    }

    func testMissingSessionAndUnauthorizedConcealTeam() async {
        for error in [APIError.missingAccessToken, Self.unauthorized] {
            let repo = TeamAccessRepository()
            let model = BusinessTeamViewModel(repository: repo)
            await model.load()
            repo.failures["users"] = error
            await model.load()
            assertHidden(model)
            XCTAssertTrue(model.accessScope.isDenied)
        }
    }

    func testReadPermissionMissingMakesNoRepositoryCalls() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo, effectivePermissions: [])
        await model.load()
        assertHidden(model)
        XCTAssertTrue(repo.reads.isEmpty)
        XCTAssertTrue(model.accessScope.isDenied)
    }

    func testWritePermissionAloneDoesNotAuthorizeTeamRead() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo, effectivePermissions: ["business.team.users.create"])
        await model.load()
        await model.createUser()
        XCTAssertTrue(repo.reads.isEmpty)
        XCTAssertTrue(repo.commands.isEmpty)
    }

    func testGenericFailureConcealsAndDoesNotPublishInternalMessage() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        repo.failures["templates"] = .transport("INTERNAL_DETAIL_SENTINEL")
        await model.load()
        assertHidden(model)
        XCTAssertFalse(model.accessScope.isDenied)
        XCTAssertFalse(model.errorMessage?.contains("INTERNAL_DETAIL_SENTINEL") == true)
    }

    func testLoadingHidesOldCollectionsUntilEveryReadCompletes() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        let gate = TeamAccessGate<[BusinessTeamUser]>()
        repo.nextUsers = { try await gate.wait() }
        let pending = Task { await model.load() }
        await gate.waitForEntry()
        assertHidden(model)
        XCTAssertTrue(model.isLoading)
        gate.release(.success(repo.users))
        await pending.value
        XCTAssertTrue(model.hasAuthorizedRead)
    }

    func testDuplicateResourceIdentifiersRejectWholeSnapshot() async {
        let repo = TeamAccessRepository()
        repo.users.append(repo.users[0])
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        assertHidden(model)
        XCTAssertNotNil(model.errorMessage)
    }

    func testSharedDenialConcealsOtherConsumersUntilTheirOwnRead() async {
        let scope = BusinessTeamReadAccessScope()
        let repoA = TeamAccessRepository()
        let repoB = TeamAccessRepository()
        let first = BusinessTeamViewModel(repository: repoA, accessScope: scope)
        let second = BusinessTeamViewModel(repository: repoB, accessScope: scope)
        await first.load()
        await second.load()
        repoA.failures["users"] = Self.denied
        await first.load()
        assertHidden(first)
        assertHidden(second)
        repoA.failures = [:]
        await first.load()
        XCTAssertTrue(first.hasAuthorizedRead)
        assertHidden(second)
        await second.load()
        XCTAssertTrue(second.hasAuthorizedRead)
    }

    func testLateSuccessCannotOverwriteNewerRead() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        let gate = TeamAccessGate<[BusinessTeamUser]>()
        repo.nextUsers = { try await gate.wait() }
        let first = Task { await model.load() }
        await gate.waitForEntry()
        repo.users = [TeamAccessFixture.user(id: "new-user")]
        await model.load()
        gate.release(.success([TeamAccessFixture.user(id: "old-user")]))
        await first.value
        XCTAssertEqual(model.users.map(\.id), ["new-user"])
    }

    func testLateDenialCannotRevokeNewerSuccessfulRead() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        let gate = TeamAccessGate<[BusinessTeamUser]>()
        repo.nextUsers = { try await gate.wait() }
        let first = Task { await model.load() }
        await gate.waitForEntry()
        await model.load()
        gate.release(.failure(Self.denied))
        await first.value
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertFalse(model.accessScope.isDenied)
    }

    func testClearInvalidatesPendingReadAndDrafts() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        let gate = TeamAccessGate<[BusinessTeamUser]>()
        repo.nextUsers = { try await gate.wait() }
        let pending = Task { await model.load() }
        await gate.waitForEntry()
        model.createEmail = TeamAccessFixture.email
        model.createDisplayName = "Hidden draft"
        model.clearSensitiveProjections()
        gate.release(.success(repo.users))
        await pending.value
        assertHidden(model)
        XCTAssertEqual(model.createEmail, "")
        XCTAssertEqual(model.createDisplayName, "")
        XCTAssertFalse(model.isLoading)
    }

    func testCancellationCannotPublishLateRead() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        let gate = TeamAccessGate<[BusinessTeamUser]>()
        repo.nextUsers = { try await gate.wait() }
        let pending = Task { await model.load() }
        await gate.waitForEntry()
        pending.cancel()
        gate.release(.success(repo.users))
        await pending.value
        assertHidden(model)
        XCTAssertFalse(model.isLoading)
    }

    func testInvalidatedContextCannotRecoverOldModel() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        model.invalidateContext()
        let count = repo.reads.count
        await model.load()
        XCTAssertEqual(repo.reads.count, count)
        assertHidden(model)
    }

    func testRefreshUserNeverReturnsCacheAfterDenial() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        repo.detailError = Self.denied
        let result = await model.refreshUser("user-1")
        XCTAssertNil(result)
        XCTAssertNil(model.user(withId: "user-1"))
        assertHidden(model)
    }

    func testRefreshUserNeverReturnsCacheAfterTransportError() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        repo.detailError = .transport("INTERNAL_DETAIL_SENTINEL")
        let result = await model.refreshUser("user-1")
        XCTAssertNil(result)
        assertHidden(model)
        XCTAssertFalse(model.errorMessage?.contains("INTERNAL_DETAIL_SENTINEL") == true)
    }

    func testRefreshRejectsWrongUserAndChangedCollection() async {
        for response in [TeamAccessFixture.user(id: "wrong-user"), TeamAccessFixture.user(status: "BLOCKED")] {
            let repo = TeamAccessRepository()
            let model = BusinessTeamViewModel(repository: repo)
            await model.load()
            repo.detailResponse = response
            let result = await model.refreshUser("user-1")
            XCTAssertNil(result)
            assertHidden(model)
        }
    }

    func testRefreshRequiresOwnCollectionRead() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        let result = await model.refreshUser("user-1")
        XCTAssertNil(result)
        XCTAssertEqual(repo.detailCalls, 0)
    }

    func testAuthorizedRefreshReturnsMatchingUser() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        let result = await model.refreshUser("user-1")
        XCTAssertEqual(result, repo.users.first)
        XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertEqual(repo.detailCalls, 1)
    }

    func testAllSevenActionsRequireOwnRead() async {
        for action in TeamAction.allCases {
            let repo = TeamAccessRepository()
            let model = BusinessTeamViewModel(repository: repo)
            await run(action, model: model)
            XCTAssertTrue(repo.commands.isEmpty, action.rawValue)
        }
    }

    func testAllSevenActionsCheckPreflightBeforeCommand() async {
        for action in TeamAction.allCases {
            let repo = TeamAccessRepository()
            let model = BusinessTeamViewModel(repository: repo)
            await model.load()
            repo.failures["roles"] = Self.denied
            await run(action, model: model)
            XCTAssertTrue(repo.commands.isEmpty, action.rawValue)
            assertHidden(model)
        }
    }

    func testAllSevenCommandDenialsConcealTeam() async {
        for action in TeamAction.allCases {
            let repo = TeamAccessRepository()
            let model = BusinessTeamViewModel(repository: repo)
            await model.load()
            repo.commandError = Self.denied
            await run(action, model: model)
            XCTAssertEqual(repo.commands, [action.rawValue])
            assertHidden(model)
            XCTAssertTrue(model.accessScope.isDenied)
        }
    }

    func testAllSevenActionsNeedAuthorizedPostReadBeforeSuccess() async {
        for action in TeamAction.allCases {
            let repo = TeamAccessRepository()
            let model = BusinessTeamViewModel(repository: repo)
            await model.load()
            repo.postReadError = Self.denied
            await run(action, model: model)
            XCTAssertEqual(repo.commands, [action.rawValue])
            assertHidden(model)
            XCTAssertNil(model.infoMessage)
            XCTAssertNil(model.lastTemporaryPassword)
        }
    }

    func testAllSevenActionsConfirmAfterMatchingPostRead() async {
        for action in TeamAction.allCases {
            let repo = TeamAccessRepository()
            let model = BusinessTeamViewModel(repository: repo)
            await model.load()
            await run(action, model: model)
            XCTAssertTrue(model.hasAuthorizedRead, action.rawValue)
            XCTAssertEqual(repo.commands, [action.rawValue])
            XCTAssertNotNil(model.infoMessage, action.rawValue)
        }
    }

    func testReadOnlyActorCannotExecuteAnyAction() async {
        for action in TeamAction.allCases {
            let repo = TeamAccessRepository()
            let model = BusinessTeamViewModel(repository: repo,
                effectivePermissions: ["credentials.users.view", "credentials.roles.view"])
            await model.load()
            await run(action, model: model)
            XCTAssertTrue(repo.commands.isEmpty)
            XCTAssertTrue(model.hasAuthorizedRead)
        }
    }

    func testUnknownUserAndUnassignableRoleNeverReachCommand() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        await model.block(TeamAccessFixture.user(id: "foreign-user"), reason: "Reason")
        XCTAssertTrue(repo.commands.isEmpty)
        await model.load()
        let result = await model.updateUserRoles(user: TeamAccessFixture.user(), roleIds: ["foreign-role"],
                                                reason: "Reason", revokeSessions: false)
        XCTAssertFalse(result)
        XCTAssertTrue(repo.commands.isEmpty)
    }

    func testChangedRoleAssignmentsBeforeWriteRequireRefresh() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        repo.users = [TeamAccessFixture.user(roleIds: ["changed-role"])]
        await model.block(TeamAccessFixture.user(), reason: "Reason")
        XCTAssertTrue(repo.commands.isEmpty)
        assertHidden(model)
    }

    func testRoleUpdateRequiresSeparateSessionRevocationPermission() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo,
            effectivePermissions: ["credentials.users.view", "credentials.roles.assign"])
        await model.load()
        let result = await model.updateUserRoles(user: TeamAccessFixture.user(), roleIds: ["role-1"],
                                                reason: "Reason", revokeSessions: true)
        XCTAssertFalse(result)
        XCTAssertTrue(repo.commands.isEmpty)
    }

    func testDenialWhileRoleUpdatePendingStopsChainedRevocation() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        let gate = TeamAccessGate<BusinessTeamUser>()
        repo.nextUpdate = { try await gate.wait() }
        let pending = Task {
            await model.updateUserRoles(user: TeamAccessFixture.user(), roleIds: ["role-1"],
                                        reason: "Reason", revokeSessions: true)
        }
        await gate.waitForEntry()
        model.accessScope.deny()
        gate.release(.success(TeamAccessFixture.user()))
        let result = await pending.value
        XCTAssertFalse(result)
        XCTAssertEqual(repo.commands, ["update"])
        assertHidden(model)
    }

    func testClearWhileResetPendingDoesNotRevealOneTimeValue() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        let gate = TeamAccessGate<BusinessTeamTemporaryPasswordResult>()
        repo.nextReset = { try await gate.wait() }
        let pending = Task { await model.resetPassword(TeamAccessFixture.user(), reason: "Reason") }
        await gate.waitForEntry()
        model.clearSensitiveProjections()
        gate.release(.success(TeamAccessFixture.resetResult()))
        await pending.value
        assertHidden(model)
        XCTAssertEqual(repo.reads.filter { $0 == "users" }.count, 2)
    }

    func testSharedDenialAndRecoveryNeverReviveOldOneTimeValue() async {
        let scope = BusinessTeamReadAccessScope()
        let repo = TeamAccessRepository()
        let first = BusinessTeamViewModel(repository: repo, accessScope: scope)
        let second = BusinessTeamViewModel(repository: TeamAccessRepository(), accessScope: scope)
        await first.load()
        await first.resetPassword(TeamAccessFixture.user(), reason: "Reason")
        XCTAssertEqual(first.lastTemporaryPassword, TeamAccessFixture.oneTimeValue)
        scope.deny()
        XCTAssertNil(first.lastTemporaryPassword)
        await second.load()
        XCTAssertNil(first.lastTemporaryPassword)
        XCTAssertNil(first.infoMessage)
        await first.load()
        XCTAssertNil(first.lastTemporaryPassword)
        XCTAssertTrue(first.hasAuthorizedRead)
    }

    func testMatchingCommandReceiptWithoutResourceInPostReadCannotConfirm() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        repo.removeUsersAfterCommand = true
        await model.resetPassword(TeamAccessFixture.user(), reason: "Reason")
        assertHidden(model)
        XCTAssertNil(model.infoMessage)
        XCTAssertNil(model.lastTemporaryPassword)
    }

    func testConcurrentSecondMutationIsNotSent() async {
        let repo = TeamAccessRepository()
        let model = BusinessTeamViewModel(repository: repo)
        await model.load()
        let gate = TeamAccessGate<BusinessTeamTemporaryPasswordResult>()
        repo.nextReset = { try await gate.wait() }
        let pending = Task { await model.resetPassword(TeamAccessFixture.user(), reason: "Reason") }
        await gate.waitForEntry()
        await model.block(TeamAccessFixture.user(), reason: "Other")
        XCTAssertEqual(repo.commands, ["reset"])
        gate.release(.success(TeamAccessFixture.resetResult()))
        await pending.value
        XCTAssertNotNil(model.infoMessage)
    }

    func testRealAPIRepositoryPropagatesAccessErrorsIntoConcealment() async {
        for error in [Self.denied, Self.unauthorized, APIError.missingAccessToken] {
            let client = TeamAccessFailingAPIClient(error: error)
            let model = BusinessTeamViewModel(repository: BusinessTeamAPIRepository(apiClient: client))
            await model.load()
            assertHidden(model)
            XCTAssertTrue(model.accessScope.isDenied)
        }
    }

    private func assertHidden(_ model: BusinessTeamViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertTrue(model.users.isEmpty, file: file, line: line)
        XCTAssertTrue(model.roles.isEmpty, file: file, line: line)
        XCTAssertTrue(model.roleTemplates.isEmpty, file: file, line: line)
        XCTAssertTrue(model.capabilityGroups.isEmpty, file: file, line: line)
        XCTAssertTrue(model.permissions.isEmpty, file: file, line: line)
        XCTAssertTrue(model.branches.isEmpty, file: file, line: line)
        XCTAssertNil(model.lastTemporaryPassword, file: file, line: line)
        XCTAssertNil(model.infoMessage, file: file, line: line)
        XCTAssertFalse(model.canCreateTeamUsers, file: file, line: line)
        XCTAssertFalse(model.canAssignRoles, file: file, line: line)
    }

    private enum TeamAction: String, CaseIterable { case create, update, template, block, unblock, reset, revoke }
    private func run(_ action: TeamAction, model: BusinessTeamViewModel) async {
        let user = TeamAccessFixture.user()
        switch action {
        case .create:
            model.createEmail = TeamAccessFixture.email
            model.createDisplayName = "New operator"
            model.selectedRoleIds = ["role-1"]
            await model.createUser()
        case .update:
            await model.updateUserRoles(user: user, roleIds: ["role-1"], reason: "Reason", revokeSessions: false)
        case .template: await model.createRoleFromTemplate(TeamAccessFixture.template(), reason: "Reason")
        case .block: await model.block(user, reason: "Reason")
        case .unblock: await model.unblock(user, reason: "Reason")
        case .reset: await model.resetPassword(user, reason: "Reason")
        case .revoke: await model.revokeSessions(user, reason: "Reason")
        }
    }
    private static var denied: APIError { .server(statusCode: 403, code: nil, message: "INTERNAL_DETAIL_SENTINEL", requestId: nil) }
    private static var unauthorized: APIError { .server(statusCode: 401, code: nil, message: "INTERNAL_DETAIL_SENTINEL", requestId: nil) }
}

@MainActor
private enum TeamAccessFixture {
    static let email = ["operator", "example.invalid"].joined(separator: "@")
    static let oneTimeValue = "[REDACTED_TEST_VALUE]"
    static let date = Date(timeIntervalSince1970: 1)
    static func user(id: String = "user-1", status: String = "ACTIVE", roleIds: Set<String> = ["role-1"]) -> BusinessTeamUser {
        BusinessTeamUser(id: id, email: email, displayName: "Operator", status: status,
            scopeType: "ORGANIZATION", scopeId: "org-1", roleIds: roleIds, roleNames: ["Operator"],
            highestRank: 100, isOrganizationSuperAdmin: false, activeSessionCount: 1, createdAt: date, updatedAt: date)
    }
    static func role(id: String = "role-1") -> BusinessTeamRole {
        BusinessTeamRole(id: id, code: id, name: "Operator", description: "Read permissions",
            scopeType: "ORGANIZATION", rank: 100, permissionKeys: ["sales.create"], systemRole: false,
            critical: false, editable: true, status: "ACTIVE", schemaVersion: 1)
    }
    static func template() -> BusinessRoleTemplate {
        BusinessRoleTemplate(templateCode: "core.operator", vertical: "CORE", roleCode: "operator",
            name: "Operator", description: "Operator role", permissionKeys: ["sales.create"], requiredModules: [],
            assignableByBusiness: true, editableByBusiness: true, critical: false, rank: 100,
            permissionCount: 1, knownPermissionCount: 1)
    }
    static func resetResult() -> BusinessTeamTemporaryPasswordResult {
        BusinessTeamTemporaryPasswordResult(userId: "user-1", temporaryPassword: oneTimeValue,
            mustChangePassword: true, revokedSessions: 1, changedAt: date)
    }
    static func revocation(_ id: String) -> BusinessTeamSessionRevocationResult {
        BusinessTeamSessionRevocationResult(userId: id, revokedSessions: 1, revokedRefreshTokens: 1, revokedAt: date)
    }
}

@MainActor
private final class TeamAccessGate<Value> {
    private var continuation: CheckedContinuation<Value, Error>?
    private var pendingResult: Result<Value, Error>?
    private(set) var entered = false
    func wait() async throws -> Value {
        if let pendingResult { entered = true; return try pendingResult.get() }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            entered = true
        }
    }
    func waitForEntry(file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2000 {
            if entered { return }
            await Task.yield()
        }
        XCTFail("Repository operation did not start", file: file, line: line)
    }
    func release(_ result: Result<Value, Error>) {
        let continuation = continuation
        self.continuation = nil
        if let continuation { continuation.resume(with: result) }
        else { pendingResult = result }
    }
}

@MainActor
private final class TeamAccessRepository: BusinessTeamRepository {
    static let readNames = ["users", "roles", "templates", "groups", "permissions", "branches"]
    var users = [TeamAccessFixture.user()]
    var roles = [TeamAccessFixture.role()]
    var failures: [String: APIError] = [:]
    var reads: [String] = []
    var commands: [String] = []
    var detailError: APIError?
    var detailResponse: BusinessTeamUser?
    var detailCalls = 0
    var commandError: APIError?
    var postReadError: APIError?
    var removeUsersAfterCommand = false
    var nextUsers: (() async throws -> [BusinessTeamUser])?
    var nextUpdate: (() async throws -> BusinessTeamUser)?
    var nextReset: (() async throws -> BusinessTeamTemporaryPasswordResult)?
    private func read(_ name: String) throws {
        reads.append(name)
        if let error = failures[name] { throw error }
    }
    private func command(_ name: String) throws {
        commands.append(name)
        if let commandError { throw commandError }
        if let postReadError { failures["users"] = postReadError }
        if removeUsersAfterCommand { users = [] }
    }
    func listUsers(query: String?, status: String?, branchId: String?, limit: Int) async throws -> [BusinessTeamUser] {
        try read("users")
        if let pending = nextUsers { nextUsers = nil; return try await pending() }
        return users
    }
    func getUser(id: String) async throws -> BusinessTeamUser {
        detailCalls += 1
        if let detailError { throw detailError }
        return detailResponse ?? users.first(where: { $0.id == id }) ?? TeamAccessFixture.user(id: id)
    }
    func listRoles(includeSystemTemplates: Bool) async throws -> [BusinessTeamRole] { try read("roles"); return roles }
    func listRoleTemplates(vertical: String?) async throws -> [BusinessRoleTemplate] { try read("templates"); return [TeamAccessFixture.template()] }
    func listCapabilityGroups() async throws -> [BusinessHumanCapabilityGroup] {
        try read("groups")
        return [BusinessHumanCapabilityGroup(code: "SALES", title: "Sales", permissionKeys: ["sales.create"])]
    }
    func listPermissions(includeReserved: Bool) async throws -> [BusinessTeamPermission] {
        try read("permissions")
        return [BusinessTeamPermission(code: "sales.create", name: "Sales", description: "Sales", category: "SALES")]
    }
    func listAssignablePermissions() async throws -> [BusinessTeamPermission] { try await listPermissions(includeReserved: false) }
    func listBranches() async throws -> [BusinessTeamBranch] {
        try read("branches")
        return [BusinessTeamBranch(id: "branch-1", name: "Main", code: "001", status: "ACTIVE")]
    }
    func createTemporaryUser(_ input: CreateBusinessTeamUserInput) async throws -> BusinessTeamTemporaryUserResponse {
        try command("create")
        let user = TeamAccessFixture.user(id: "user-new")
        users.append(user)
        return BusinessTeamTemporaryUserResponse(user: user, credentialId: "credential-new", membershipId: "membership-new",
            temporaryPassword: TeamAccessFixture.oneTimeValue, mustChangePassword: true, createdAt: TeamAccessFixture.date)
    }
    func updateUser(id: String, input: UpdateBusinessTeamUserInput) async throws -> BusinessTeamUser {
        try command("update")
        if let pending = nextUpdate { nextUpdate = nil; return try await pending() }
        let result = TeamAccessFixture.user(id: id, roleIds: input.roleIds ?? ["role-1"])
        if let index = users.firstIndex(where: { $0.id == id }) { users[index] = result }
        return result
    }
    func blockUser(id: String, reason: String) async throws -> BusinessTeamUser {
        try command("block")
        let result = TeamAccessFixture.user(id: id, status: "BLOCKED")
        if let index = users.firstIndex(where: { $0.id == id }) { users[index] = result }
        return result
    }
    func unblockUser(id: String, reason: String) async throws -> BusinessTeamUser {
        try command("unblock")
        let result = TeamAccessFixture.user(id: id)
        if let index = users.firstIndex(where: { $0.id == id }) { users[index] = result }
        return result
    }
    func resetPassword(userId: String, temporaryPassword: String?, revokeSessions: Bool, reason: String) async throws -> BusinessTeamTemporaryPasswordResult {
        try command("reset")
        if let pending = nextReset { nextReset = nil; return try await pending() }
        return TeamAccessFixture.resetResult()
    }
    func revokeSessions(userId: String, reason: String) async throws -> BusinessTeamSessionRevocationResult {
        try command("revoke")
        return TeamAccessFixture.revocation(userId)
    }
    func createRoleFromTemplate(_ input: CreateBusinessRoleFromTemplateInput) async throws -> BusinessTeamRole {
        try command("template")
        let role = TeamAccessFixture.role(id: "role-new")
        roles.append(role)
        return role
    }
    func createRole(_ input: CreateBusinessTeamRoleInput) async throws -> BusinessTeamRole { throw APIError.invalidURL }
    func updateRole(id: String, input: UpdateBusinessTeamRoleInput) async throws -> BusinessTeamRole { throw APIError.invalidURL }
    func activateRole(id: String, reason: String) async throws -> BusinessTeamRole { throw APIError.invalidURL }
    func deactivateRole(id: String, reason: String) async throws -> BusinessTeamRole { throw APIError.invalidURL }
}

private final class TeamAccessFailingAPIClient: APIClient, @unchecked Sendable {
    private let error: APIError
    init(error: APIError) { self.error = error }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response { throw error }
}
