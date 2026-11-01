import Foundation
import Observation

@MainActor
@Observable
final class BusinessTeamReadAccessScope {
    private var state = BusinessReadAccessState()
    var generation: UInt64 { state.generation }
    var isDenied: Bool { state.isDenied }
    func deny() { state.deny() }
    func acceptRead(_ generation: UInt64) -> Bool { state.acceptRead(generation) }
    func accepts(_ generation: UInt64?) -> Bool {
        guard let generation else { return false }
        return state.acceptsUpdate(generation)
    }
}

@MainActor
@Observable
class BusinessTeamViewModel {
    enum State: Equatable {
        case idle
        case loading
        case loaded
        case empty
        case failed(String)
    }

    private let repository: BusinessTeamRepository
    private let effectivePermissions: Set<String>

    let accessScope: BusinessTeamReadAccessScope
    private var storedState: State = .idle
    private var snapshot: TeamSnapshot?
    private var readGeneration: UInt64?
    private var operation: UUID?
    private var operationGeneration: UInt64?
    private var mutationRunning = false
    private var contextInvalidated = false
    private var storedSecret: String?
    private var storedError: String?
    private var storedInfo: String?

    var query = ""
    var createEmail = ""
    var createDisplayName = ""
    var createPhone = ""
    var createReason = "Crear usuario desde Business"
    var selectedRoleIds: Set<String> = []
    var selectedTemplateVertical: String?
    var actionReason = ""

    private struct TeamSnapshot: Sendable {
        var users: [BusinessTeamUser]
        let roles: [BusinessTeamRole]
        let templates: [BusinessRoleTemplate]
        let groups: [BusinessHumanCapabilityGroup]
        let permissions: [BusinessTeamPermission]
        let branches: [BusinessTeamBranch]
    }

    private struct MutationReceipt {
        var userId: String? = nil
        var roleId: String? = nil
        var oneTimeValue: String? = nil
    }

    private enum ReadFailure: Error, Equatable { case denied, invalidResponse, staleReference }

    init(repository: BusinessTeamRepository, effectivePermissions: Set<String> = ["*"],
         accessScope: BusinessTeamReadAccessScope? = nil) {
        self.repository = repository
        self.effectivePermissions = effectivePermissions
        self.accessScope = accessScope ?? BusinessTeamReadAccessScope()
    }

    var permissionIdentity: [String] { effectivePermissions.sorted() }
    var hasAuthorizedRead: Bool { !contextInvalidated && accessScope.accepts(readGeneration) }
    private var accessChanged: Bool {
        contextInvalidated || accessScope.isDenied
            || readGeneration.map { $0 != accessScope.generation } == true
            || operationGeneration.map { $0 != accessScope.generation } == true
    }
    var state: State { accessChanged ? .failed(BusinessReadAccessState.restrictedMessage) : storedState }
    var users: [BusinessTeamUser] { hasAuthorizedRead ? snapshot?.users ?? [] : [] }
    var roles: [BusinessTeamRole] { hasAuthorizedRead ? snapshot?.roles ?? [] : [] }
    var roleTemplates: [BusinessRoleTemplate] { hasAuthorizedRead ? snapshot?.templates ?? [] : [] }
    var capabilityGroups: [BusinessHumanCapabilityGroup] { hasAuthorizedRead ? snapshot?.groups ?? [] : [] }
    var permissions: [BusinessTeamPermission] { hasAuthorizedRead ? snapshot?.permissions ?? [] : [] }
    var branches: [BusinessTeamBranch] { hasAuthorizedRead ? snapshot?.branches ?? [] : [] }
    var lastTemporaryPassword: String? { hasAuthorizedRead ? storedSecret : nil }
    var infoMessage: String? { hasAuthorizedRead ? storedInfo : nil }
    var errorMessage: String? {
        get { accessChanged ? BusinessReadAccessState.restrictedMessage : storedError }
        set { storedError = newValue }
    }
    var isLoading: Bool { operation != nil && !accessChanged }
    var isMutating: Bool { isLoading && mutationRunning }
    private var canReadTeam: Bool {
        rawAllowsAny(["business.full_access", "credentials.users.view", "access.users.view",
                      "business.team.users.view"])
    }

    func clearTransientSecrets() {
        storedSecret = nil
        storedInfo = nil
    }

    func clearSensitiveProjections() {
        operation = nil
        operationGeneration = nil
        mutationRunning = false
        conceal()
        storedState = .idle
        storedError = nil
        clearDrafts()
    }

    func invalidateContext() {
        contextInvalidated = true
        accessScope.deny()
        clearSensitiveProjections()
    }

    private func clearDrafts() {
        createEmail = ""
        createDisplayName = ""
        createPhone = ""
        selectedRoleIds = []
        actionReason = ""
    }

    private func conceal() {
        snapshot = nil
        readGeneration = nil
        clearTransientSecrets()
    }

    private func begin(mutating: Bool = false) -> (UUID, UInt64) {
        let request = UUID()
        operation = request
        operationGeneration = accessScope.generation
        mutationRunning = mutating
        conceal()
        storedState = .loading
        storedError = nil
        return (request, accessScope.generation)
    }

    private func current(_ request: UUID, _ generation: UInt64) -> Bool {
        !contextInvalidated && operation == request && generation == accessScope.generation && !Task.isCancelled
    }

    private func finish(_ request: UUID) {
        guard operation == request else { return }
        operation = nil
        mutationRunning = false
        if Task.isCancelled {
            conceal()
            storedState = .idle
            storedError = nil
        }
    }

    private func readSnapshot(query: String?, vertical: String?) async throws -> TeamSnapshot {
        async let users = repository.listUsers(query: query, status: nil, branchId: nil, limit: 100)
        async let roles = repository.listRoles(includeSystemTemplates: false)
        async let templates = repository.listRoleTemplates(vertical: vertical)
        async let groups = repository.listCapabilityGroups()
        async let permissions = repository.listPermissions(includeReserved: false)
        async let branches = repository.listBranches()
        return try await TeamSnapshot(users: users, roles: roles, templates: templates,
                                      groups: groups, permissions: permissions, branches: branches)
    }

    private func validate(_ value: TeamSnapshot) throws {
        let identifiers = [value.users.map(\.id), value.roles.map(\.id),
                           value.templates.map(\.templateCode), value.groups.map(\.code),
                           value.permissions.map(\.code), value.branches.map(\.id)]
        guard identifiers.allSatisfy({ ids in
            Set(ids).count == ids.count && ids.allSatisfy { !$0.trimmed.isEmpty }
        }) else { throw ReadFailure.invalidResponse }
    }

    private func publish(_ value: TeamSnapshot, generation: UInt64) {
        guard accessScope.acceptRead(generation) else { return }
        snapshot = value
        readGeneration = generation
        storedState = value.users.isEmpty ? .empty : .loaded
        storedError = nil
        selectedRoleIds.formIntersection(Set(value.roles.filter(\.canBeAssignedFromBusiness).map(\.id)))
        if selectedRoleIds.isEmpty, let first = activeRoles.first { selectedRoleIds = [first.id] }
    }

    private func fail(_ error: Error) {
        conceal()
        if error is CancellationError { storedState = .idle; storedError = nil; return }
        if BusinessReadAccessState.isDenial(error) || (error as? ReadFailure) == .denied {
            accessScope.deny()
            clearDrafts()
            storedError = BusinessReadAccessState.restrictedMessage
        } else if (error as? ReadFailure) == .staleReference {
            storedError = "El equipo cambió. Actualiza los datos antes de continuar."
        } else {
            storedError = "No se pudo verificar el equipo. Actualiza para volver a intentarlo."
        }
        storedState = .failed(storedError ?? BusinessReadAccessState.restrictedMessage)
    }

    var activeRoles: [BusinessTeamRole] {
        roles
            .filter(\.canBeAssignedFromBusiness)
            .sorted { lhs, rhs in
                if lhs.rank != rhs.rank { return lhs.rank > rhs.rank }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    var assignablePermissions: [BusinessTeamPermission] {
        permissions
            .filter { $0.assignable }
            .sorted { $0.humanLabel.localizedCaseInsensitiveCompare($1.humanLabel) == .orderedAscending }
    }

    var discountRoles: [BusinessTeamRole] {
        activeRoles.filter { roleGrantsDiscounts($0) }
    }

    var availableTemplates: [BusinessRoleTemplate] {
        roleTemplates.sorted { lhs, rhs in
            if lhs.vertical != rhs.vertical { return lhs.vertical < rhs.vertical }
            if lhs.rank != rhs.rank { return lhs.rank > rhs.rank }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    var canCreateUser: Bool {
        createEmail.contains("@") &&
        !createDisplayName.trimmed.isEmpty &&
        !selectedRoleIds.isEmpty &&
        !createReason.trimmed.isEmpty
    }

    var canSubmitCreateUser: Bool {
        canCreateTeamUsers && canCreateUser
    }

    var canCreateTeamUsers: Bool {
        allowsAny([
            "credentials.users.create",
            "access.users.create",
            "business.team.users.create"
        ])
    }

    var canAssignRoles: Bool {
        allowsAny([
            "credentials.roles.assign",
            "credentials.roles.manage",
            "access.roles.assign",
            "business.team.roles.manage"
        ])
    }

    var canCreateRolesFromTemplates: Bool {
        allowsAny([
            "credentials.roles.manage",
            "access.roles.manage",
            "business.team.roles.manage"
        ])
    }

    var canBlockUsers: Bool {
        allowsAny([
            "credentials.users.block",
            "access.users.block",
            "business.team.users.block"
        ])
    }

    var canUnblockUsers: Bool {
        allowsAny([
            "credentials.users.unblock",
            "access.users.unblock",
            "business.team.users.unblock"
        ])
    }

    var canResetPasswords: Bool {
        allowsAny([
            "credentials.users.reset_password",
            "access.users.reset_password",
            "business.team.users.reset_password"
        ])
    }

    var canRevokeSessions: Bool {
        allowsAny([
            "credentials.sessions.revoke",
            "access.users.revoke_sessions",
            "business.team.sessions.revoke"
        ])
    }

    var readOnlyTeamReason: String? {
        if canCreateTeamUsers || canAssignRoles || canCreateRolesFromTemplates || canBlockUsers || canUnblockUsers || canResetPasswords || canRevokeSessions {
            return nil
        }

        return "Tu rol permite revisar el equipo, pero no hacer cambios."
    }

    func load() async {
        guard !contextInvalidated else { fail(ReadFailure.denied); return }
        guard !Task.isCancelled else { clearSensitiveProjections(); return }
        guard !isMutating else { return }
        let filter = query.nilIfBlank
        let vertical = selectedTemplateVertical
        let (request, generation) = begin()
        defer { finish(request) }
        guard canReadTeam else { fail(ReadFailure.denied); return }
        do {
            let loaded = try await readSnapshot(query: filter, vertical: vertical)
            guard current(request, generation) else { return }
            try validate(loaded)
            publish(loaded, generation: generation)
        } catch {
            guard current(request, generation) else { return }
            fail(error)
        }
    }

    func refreshUser(_ userId: String) async -> BusinessTeamUser? {
        guard !isLoading else { return nil }
        guard hasAuthorizedRead, user(withId: userId) != nil else {
            fail(ReadFailure.denied)
            return nil
        }
        let filter = query.nilIfBlank
        let vertical = selectedTemplateVertical
        let (request, generation) = begin()
        defer { finish(request) }
        do {
            let refreshed = try await repository.getUser(id: userId)
            guard current(request, generation) else { return nil }
            guard refreshed.id == userId else { throw ReadFailure.invalidResponse }
            var loaded = try await readSnapshot(query: filter, vertical: vertical)
            guard current(request, generation) else { return nil }
            try validate(loaded)
            guard let index = loaded.users.firstIndex(where: { $0.id == userId }) else {
                throw ReadFailure.staleReference
            }
            // The later collection read is authoritative if the user changed during refresh.
            guard loaded.users[index] == refreshed else { throw ReadFailure.staleReference }
            loaded.users[index] = refreshed
            publish(loaded, generation: generation)
            return user(withId: userId)
        } catch {
            guard current(request, generation) else { return nil }
            fail(error)
            return nil
        }
    }

    func user(withId id: String) -> BusinessTeamUser? {
        users.first { $0.id == id }
    }

    func role(withId id: String) -> BusinessTeamRole? {
        roles.first { $0.id == id }
    }

    func roles(for user: BusinessTeamUser) -> [BusinessTeamRole] {
        roles
            .filter { user.roleIds.contains($0.id) }
            .sorted { lhs, rhs in
                if lhs.rank != rhs.rank { return lhs.rank > rhs.rank }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    func branchName(for user: BusinessTeamUser) -> String? {
        guard let branchId = user.branchId?.trimmed.nilIfBlank else { return nil }
        return branches.first { $0.id == branchId }?.name ?? branchId
    }

    func roleGrantsDiscounts(_ role: BusinessTeamRole) -> Bool {
        Self.discountPermissionKeys.contains { role.permissionKeys.contains($0) }
    }

    func userHasDiscountAccess(_ user: BusinessTeamUser) -> Bool {
        let roleBased = roles(for: user).contains { roleGrantsDiscounts($0) }
        let direct = Self.discountPermissionKeys.contains { user.effectivePermissions?.contains($0) == true }
        return roleBased || direct
    }

    func discountAccessDescription(for user: BusinessTeamUser) -> String {
        userHasDiscountAccess(user)
        ? "Puede aplicar descuentos en ventas."
        : "No puede aplicar descuentos."
    }

    func roleDescription(for role: BusinessTeamRole) -> String {
        let permissionCount = role.permissionKeys.count
        let permissionText = permissionCount == 1 ? "1 permiso" : "\(permissionCount) permisos"

        if roleGrantsDiscounts(role) { return "\(permissionText) · incluye descuentos" }
        if role.critical { return "\(permissionText) · rol sensible" }
        if role.systemRole { return "\(permissionText) · rol base" }
        return permissionText
    }

    func readableCapabilities(for permissionKeys: Set<String>) -> [String] {
        let resolved = resolvedCapabilityGroups(for: permissionKeys)
            .map(\.title)

        return resolved.isEmpty ? ["Permisos operativos básicos"] : resolved
    }

    func capabilityGroupSummaries(for role: BusinessTeamRole) -> [BusinessCapabilityGroupSummary] {
        let resolved = resolvedCapabilityGroups(for: role.permissionKeys)
        return capabilityGroupSummaries(from: resolved, fallbackPermissionKeys: role.permissionKeys)
    }

    func capabilityGroupSummaries(for template: BusinessRoleTemplate) -> [BusinessCapabilityGroupSummary] {
        if !template.capabilityGroups.isEmpty {
            return capabilityGroupSummaries(from: template.capabilityGroups.sorted(by: capabilityGroupSort), fallbackPermissionKeys: template.permissionKeys)
        }

        let resolvedFromCodes = template.capabilityGroupCodes
            .compactMap { code in capabilityGroups.first { $0.code.caseInsensitiveCompare(code) == .orderedSame } }
            .sorted(by: capabilityGroupSort)

        if !resolvedFromCodes.isEmpty {
            return capabilityGroupSummaries(from: resolvedFromCodes, fallbackPermissionKeys: template.permissionKeys)
        }

        return capabilityGroupSummaries(from: resolvedCapabilityGroups(for: template.permissionKeys), fallbackPermissionKeys: template.permissionKeys)
    }

    func technicalPermissionRows(for permissionKeys: Set<String>) -> [BusinessTechnicalPermissionRow] {
        permissionKeys
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { key in
                if let permission = permissions.first(where: { $0.code.caseInsensitiveCompare(key) == .orderedSame }) {
                    return BusinessTechnicalPermissionRow(
                        code: permission.code,
                        label: permission.humanLabel,
                        category: permission.category,
                        riskLevel: permission.riskLevel,
                        requiresReason: permission.requiresReason == true || permission.requiresAudit == true
                    )
                }

                return BusinessTechnicalPermissionRow(
                    code: key,
                    label: key,
                    category: "Sin clasificar",
                    riskLevel: nil,
                    requiresReason: false
                )
            }
    }

    func readableCapabilities(for template: BusinessRoleTemplate) -> [String] {
        let directGroups = template.capabilityGroups
            .sorted(by: capabilityGroupSort)
            .map(\.title)

        if !directGroups.isEmpty { return directGroups }

        let resolvedFromCodes = template.capabilityGroupCodes
            .compactMap { code in capabilityGroups.first { $0.code.caseInsensitiveCompare(code) == .orderedSame } }
            .sorted(by: capabilityGroupSort)
            .map(\.title)

        if !resolvedFromCodes.isEmpty { return resolvedFromCodes }

        return readableCapabilities(for: template.permissionKeys)
    }

    func templateDescription(for template: BusinessRoleTemplate) -> String {
        let permissionText = template.permissionCount == 1 ? "1 permiso técnico" : "\(template.permissionCount) permisos técnicos"
        let knownText = template.knownPermissionCount < template.permissionCount
        ? " · \(template.knownPermissionCount) conocidos"
        : ""

        if template.critical { return "\(permissionText)\(knownText) · sensible" }
        return "\(permissionText)\(knownText)"
    }

    private func resolvedCapabilityGroups(for permissionKeys: Set<String>) -> [BusinessHumanCapabilityGroup] {
        capabilityGroups
            .filter { group in
                !group.permissionKeys.isDisjoint(with: permissionKeys)
            }
            .sorted(by: capabilityGroupSort)
    }

    private func capabilityGroupSummaries(
        from groups: [BusinessHumanCapabilityGroup],
        fallbackPermissionKeys: Set<String>
    ) -> [BusinessCapabilityGroupSummary] {
        let summaries = groups.map { group in
            BusinessCapabilityGroupSummary(
                code: group.code,
                title: group.title,
                description: group.description,
                humanBullets: group.humanBullets,
                sensitive: group.sensitive
            )
        }

        if !summaries.isEmpty { return summaries }

        return [
            BusinessCapabilityGroupSummary(
                code: "TECHNICAL_PERMISSIONS",
                title: "Permisos operativos básicos",
                description: "Este rol tiene permisos técnicos que todavía no están agrupados para la experiencia humana.",
                humanBullets: fallbackPermissionKeys.isEmpty ? [] : ["Incluye \(fallbackPermissionKeys.count) permisos técnicos."],
                sensitive: false
            )
        ]
    }

    private func capabilityGroupSort(_ lhs: BusinessHumanCapabilityGroup, _ rhs: BusinessHumanCapabilityGroup) -> Bool {
        if lhs.rank != rhs.rank { return lhs.rank > rhs.rank }
        return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
    }

    @discardableResult
    func createUser() async -> Bool {
        guard canCreateTeamUsers else { errorMessage = "Tu rol no permite crear usuarios."; return false }
        guard canCreateUser else { errorMessage = "Completa correo, nombre, rol y motivo."; return false }
        let input = CreateBusinessTeamUserInput(email: createEmail.trimmed, displayName: createDisplayName.trimmed,
            roleIds: selectedRoleIds, temporaryPassword: nil, phone: createPhone.trimmed.nilIfBlank,
            reason: createReason.trimmed)
        let result = await perform(successMessage: "Usuario creado correctamente.", preflight: { snapshot in
            try self.requireRoles(input.roleIds, in: snapshot)
        }) { _, _ in
            let created = try await self.repository.createTemporaryUser(input)
            guard !created.user.id.trimmed.isEmpty, created.user.email == input.email else {
                throw ReadFailure.invalidResponse
            }
            return MutationReceipt(userId: created.user.id, oneTimeValue: created.temporaryPassword)
        }
        if result { clearDrafts() }
        return result
    }

    @discardableResult
    func updateUserRoles(user: BusinessTeamUser, roleIds: Set<String>, reason: String,
                         revokeSessions: Bool) async -> Bool {
        let normalizedReason = reason.trimmed
        guard canAssignRoles else { errorMessage = "Tu rol no permite cambiar roles de usuarios."; return false }
        guard !roleIds.isEmpty else { errorMessage = "Selecciona al menos un rol para el usuario."; return false }
        guard !normalizedReason.isEmpty else { errorMessage = "Ingresa un motivo para cambiar los permisos."; return false }
        guard !revokeSessions || canRevokeSessions else {
            errorMessage = "Tu rol no permite revocar sesiones."
            return false
        }
        let message = successTextForRoleChange(user: user, roleIds: roleIds, revokedSessions: revokeSessions)
        return await perform(successMessage: message, preflight: { snapshot in
            try self.requireUser(user, in: snapshot)
            try self.requireRoles(roleIds, in: snapshot)
        }) { request, generation in
            let updated = try await self.repository.updateUser(id: user.id,
                input: UpdateBusinessTeamUserInput(roleIds: roleIds, reason: normalizedReason,
                    scopeType: user.scopeType, scopeId: user.scopeId))
            guard self.current(request, generation) else { throw CancellationError() }
            guard updated.id == user.id else { throw ReadFailure.invalidResponse }
            if revokeSessions {
                let result = try await self.repository.revokeSessions(userId: user.id,
                    reason: "\(normalizedReason) · Revocar sesiones para aplicar permisos actualizados")
                guard result.userId == user.id else { throw ReadFailure.invalidResponse }
            }
            return MutationReceipt(userId: user.id)
        }
    }

    func createRoleFromTemplate(_ template: BusinessRoleTemplate, reason: String) async {
        guard canCreateRolesFromTemplates else { errorMessage = "Tu rol no permite crear roles desde plantillas."; return }
        let normalizedReason = reason.trimmed.nilIfBlank ?? "Crear rol desde plantilla \(template.name)"
        _ = await perform(successMessage: "Rol \(template.name) creado desde plantilla.", preflight: { snapshot in
            guard snapshot.templates.contains(where: { $0.templateCode == template.templateCode }) else {
                throw ReadFailure.staleReference
            }
        }) { _, _ in
            let role = try await self.repository.createRoleFromTemplate(
                CreateBusinessRoleFromTemplateInput(templateCode: template.templateCode, reason: normalizedReason))
            guard !role.id.trimmed.isEmpty else { throw ReadFailure.invalidResponse }
            return MutationReceipt(roleId: role.id)
        }
    }

    func block(_ user: BusinessTeamUser, reason: String) async {
        guard canBlockUsers else { errorMessage = "Tu rol no permite bloquear usuarios."; return }
        let normalizedReason = reason.trimmed.nilIfBlank ?? "Bloquear usuario desde Business"
        _ = await perform(successMessage: "Usuario bloqueado correctamente.", preflight: { try self.requireUser(user, in: $0) }) { _, _ in
            let result = try await self.repository.blockUser(id: user.id, reason: normalizedReason)
            guard result.id == user.id else { throw ReadFailure.invalidResponse }
            return MutationReceipt(userId: user.id)
        }
    }

    func unblock(_ user: BusinessTeamUser, reason: String) async {
        guard canUnblockUsers else { errorMessage = "Tu rol no permite desbloquear usuarios."; return }
        let normalizedReason = reason.trimmed.nilIfBlank ?? "Desbloquear usuario desde Business"
        _ = await perform(successMessage: "Usuario desbloqueado correctamente.", preflight: { try self.requireUser(user, in: $0) }) { _, _ in
            let result = try await self.repository.unblockUser(id: user.id, reason: normalizedReason)
            guard result.id == user.id else { throw ReadFailure.invalidResponse }
            return MutationReceipt(userId: user.id)
        }
    }

    func resetPassword(_ user: BusinessTeamUser, reason: String) async {
        guard canResetPasswords else { errorMessage = "Tu rol no permite resetear contraseñas."; return }
        let normalizedReason = reason.trimmed.nilIfBlank ?? "Resetear contraseña desde Business"
        _ = await perform(successMessage: "Contraseña temporal generada.", preflight: { try self.requireUser(user, in: $0) }) { _, _ in
            let result = try await self.repository.resetPassword(userId: user.id, temporaryPassword: nil,
                revokeSessions: true, reason: normalizedReason)
            guard result.userId == user.id else { throw ReadFailure.invalidResponse }
            return MutationReceipt(userId: user.id, oneTimeValue: result.temporaryPassword)
        }
    }

    func revokeSessions(_ user: BusinessTeamUser, reason: String) async {
        guard canRevokeSessions else { errorMessage = "Tu rol no permite revocar sesiones."; return }
        let normalizedReason = reason.trimmed.nilIfBlank ?? "Revocar sesiones desde Business"
        _ = await perform(successMessage: "Sesiones revocadas correctamente.", preflight: { try self.requireUser(user, in: $0) }) { _, _ in
            let result = try await self.repository.revokeSessions(userId: user.id, reason: normalizedReason)
            guard result.userId == user.id else { throw ReadFailure.invalidResponse }
            return MutationReceipt(userId: user.id)
        }
    }

    private func requireUser(_ user: BusinessTeamUser, in value: TeamSnapshot) throws {
        guard let found = value.users.first(where: { $0.id == user.id }),
              found.roleIds == user.roleIds, found.scopeId == user.scopeId, found.scopeType == user.scopeType,
              found.status == user.status, found.membershipId == user.membershipId,
              found.membershipStatus == user.membershipStatus, found.version == user.version else {
            throw ReadFailure.staleReference
        }
    }

    private func requireRoles(_ ids: Set<String>, in value: TeamSnapshot) throws {
        guard !ids.isEmpty, ids.isSubset(of: Set(value.roles.filter(\.canBeAssignedFromBusiness).map(\.id))) else {
            throw ReadFailure.staleReference
        }
    }

    private func perform(successMessage: String, preflight: (TeamSnapshot) throws -> Void,
                         operation mutation: (UUID, UInt64) async throws -> MutationReceipt) async -> Bool {
        guard !isLoading else { return false }
        guard hasAuthorizedRead, canReadTeam else { fail(ReadFailure.denied); return false }
        guard !Task.isCancelled else { clearSensitiveProjections(); return false }
        let filter = query.nilIfBlank
        let vertical = selectedTemplateVertical
        let (request, generation) = begin(mutating: true)
        defer { finish(request) }
        do {
            let before = try await readSnapshot(query: filter, vertical: vertical)
            guard current(request, generation) else { return false }
            try validate(before)
            try preflight(before)
            let receipt = try await mutation(request, generation)
            guard current(request, generation) else { return false }
            let after = try await readSnapshot(query: filter, vertical: vertical)
            guard current(request, generation) else { return false }
            try validate(after)
            if let id = receipt.userId, !after.users.contains(where: { $0.id == id }) { throw ReadFailure.staleReference }
            if let id = receipt.roleId, !after.roles.contains(where: { $0.id == id }) { throw ReadFailure.staleReference }
            publish(after, generation: generation)
            storedSecret = receipt.oneTimeValue
            storedInfo = successMessage
            return true
        } catch {
            guard current(request, generation) else { return false }
            fail(error)
            return false
        }
    }

    private func rawAllowsAny(_ permissions: [String]) -> Bool {
        effectivePermissions.contains("*") || permissions.contains { effectivePermissions.contains($0) }
    }

    private func allowsAny(_ permissions: [String]) -> Bool {
        hasAuthorizedRead && !isLoading && rawAllowsAny(permissions)
    }

    private func successTextForRoleChange(
        user: BusinessTeamUser,
        roleIds: Set<String>,
        revokedSessions: Bool
    ) -> String {
        let previous = userHasDiscountAccess(user)
        let next = roles
            .filter { roleIds.contains($0.id) }
            .contains { roleGrantsDiscounts($0) }

        if !previous && next {
            return revokedSessions ? "Permisos de descuento otorgados y sesiones revocadas." : "Permisos de descuento otorgados."
        }

        if previous && !next {
            return revokedSessions ? "Permisos de descuento retirados y sesiones revocadas." : "Permisos de descuento retirados."
        }

        return revokedSessions ? "Roles actualizados y sesiones revocadas." : "Roles actualizados correctamente."
    }

    static let discountPermissionKeys: Set<String> = [
        "sales.apply_discount",
        "sales.apply_item_discount",
        "sales.apply_selected_items_discount",
        "sales.apply_cart_discount",
        "sales.remove_discount",
        "sales.override_discount_limit",
        "business.sales.apply_discount",
        "business.sales.apply_item_discount",
        "business.sales.apply_selected_items_discount",
        "business.sales.apply_cart_discount",
        "business.sales.remove_discount",
        "business.sales.override_discount_limit"
    ]
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfBlank: String? { trimmed.isEmpty ? nil : trimmed }
}
