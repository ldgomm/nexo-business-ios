import Foundation
import Observation
import SwiftUI

struct BusinessSupportNotificationContext: Hashable, Sendable {
    let organizationId: String
    let selectedOrganizationId: String
    let branchId: String
    let activityId: String
    let actorId: String
    let permissions: Set<String>
    let modules: Set<String>
    let compositionKey: String
    let selectionActive: Bool

    init(organizationId: String, selectedOrganizationId: String, branchId: String,
         activityId: String, actorId: String, permissions: Set<String>, modules: Set<String> = [],
         compositionKey: String = "", selectionActive: Bool = true) {
        self.organizationId = organizationId
        self.selectedOrganizationId = selectedOrganizationId
        self.branchId = branchId
        self.activityId = activityId
        self.actorId = actorId
        self.permissions = permissions
        self.modules = modules
        self.compositionKey = compositionKey
        self.selectionActive = selectionActive
    }

    init(context: BusinessContextResponse, selection: BusinessOperationalSelection) {
        self.init(organizationId: context.organization.id, selectedOrganizationId: selection.organizationId,
            branchId: selection.branchId, activityId: selection.activityId, actorId: context.user.id,
            permissions: context.effectivePermissions, modules: Set(context.activeModules.map(\.rawValue)),
            compositionKey: context.capabilityCompositionCacheKey,
            selectionActive: context.branches.contains {
                $0.id == selection.branchId && $0.status.lowercased() == "active"
            } && context.activities.contains {
                $0.id == selection.activityId && $0.status.lowercased() == "active"
            })
    }

    var canRead: Bool {
        [organizationId, selectedOrganizationId, branchId, activityId, actorId].allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } && organizationId == selectedOrganizationId && selectionActive
            && permissions.contains("business.full_access")
    }
}

@MainActor
@Observable
final class BusinessSupportNotificationReadScope {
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
final class BusinessSupportNotificationsViewModel {
    enum State: Equatable { case idle, loading, loaded, restricted, failed }
    let context: BusinessSupportNotificationContext
    let accessScope: BusinessSupportNotificationReadScope
    private let repository: any BusinessSupportNotificationsRepository
    private var storedResponse: BusinessSupportNotificationsResponse?
    private var storedState: State = .idle
    private var readGeneration: UInt64?
    private var requestId: UUID?
    private var requestGeneration: UInt64?
    private var contextInvalidated = false

    init(repository: any BusinessSupportNotificationsRepository, context: BusinessSupportNotificationContext,
         accessScope: BusinessSupportNotificationReadScope? = nil) {
        self.repository = repository
        self.context = context
        self.accessScope = accessScope ?? BusinessSupportNotificationReadScope()
    }

    private var accessChanged: Bool {
        contextInvalidated || accessScope.isDenied
            || readGeneration.map { $0 != accessScope.generation } == true
            || requestGeneration.map { $0 != accessScope.generation } == true
    }
    var state: State { isLoading ? .loading : (accessChanged ? .restricted : storedState) }
    var hasAuthorizedRead: Bool { !contextInvalidated && accessScope.accepts(readGeneration) }
    var hasLoaded: Bool { hasAuthorizedRead }
    var isLoading: Bool {
        requestId != nil && !contextInvalidated && requestGeneration == accessScope.generation
    }
    var unreadCount: Int { hasAuthorizedRead ? storedResponse?.unreadCount ?? 0 : 0 }
    var latestTitle: String? { hasAuthorizedRead ? storedResponse?.items.first?.title : nil }
    var latestSummary: String? { hasAuthorizedRead ? storedResponse?.items.first?.summary : nil }
    var lastErrorMessage: String? {
        switch state {
        case .restricted: return BusinessReadAccessState.restrictedMessage
        case .failed: return "No se pudieron consultar las novedades. Vuelve a intentarlo."
        default: return nil
        }
    }
    var statusMessage: String? {
        switch state {
        case .idle: return "Las novedades todavía no se han consultado."
        case .loading: return "Consultando novedades…"
        case .restricted, .failed: return lastErrorMessage
        case .loaded: return nil
        }
    }

    func canPresent(in currentContext: BusinessSupportNotificationContext) -> Bool {
        context == currentContext && hasAuthorizedRead
    }

    func clearSensitiveProjections() {
        requestId = nil
        requestGeneration = nil
        readGeneration = nil
        storedResponse = nil
        storedState = .idle
    }

    func invalidateContext() {
        contextInvalidated = true
        accessScope.deny()
        clearSensitiveProjections()
    }

    func refreshIfNeeded(context currentContext: BusinessSupportNotificationContext? = nil) async {
        if let currentContext, currentContext != context { invalidateContext(); return }
        guard !hasAuthorizedRead, !isLoading else { return }
        await refresh(context: currentContext)
    }

    func refresh(context currentContext: BusinessSupportNotificationContext? = nil) async {
        if let currentContext, currentContext != context { invalidateContext() }
        guard !contextInvalidated else { return }
        guard !Task.isCancelled else { clearSensitiveProjections(); return }
        guard context.canRead else {
            accessScope.deny()
            clearSensitiveProjections()
            return
        }
        let request = UUID()
        let generation = accessScope.generation
        requestId = request
        requestGeneration = generation
        readGeneration = nil
        storedResponse = nil
        storedState = .loading
        defer {
            if requestId == request {
                requestId = nil
                if Task.isCancelled { clearSensitiveProjections() }
            }
        }
        do {
            let response = try await repository.listNotifications(organizationId: context.organizationId,
                branchId: context.branchId, limit: 20, unreadOnly: nil)
            guard isCurrent(request, generation) else { return }
            let identifiers = response.items.map(\.id)
            guard identifiers.count <= 50, Set(identifiers).count == identifiers.count,
                  identifiers.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && $0 != "support_notification_unknown" }),
                  response.limit.map({ (1...50).contains($0) }) ?? true else {
                storedState = .failed
                return
            }
            guard accessScope.acceptRead(generation) else { return }
            storedResponse = response
            readGeneration = generation
            storedState = .loaded
        } catch {
            guard isCurrent(request, generation) else { return }
            storedResponse = nil
            readGeneration = nil
            if error is CancellationError { storedState = .idle; return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny()
                storedState = .restricted
            } else {
                storedState = .failed
            }
        }
    }

    private func isCurrent(_ request: UUID, _ generation: UInt64) -> Bool {
        !contextInvalidated && requestId == request && generation == accessScope.generation && !Task.isCancelled
    }
}

struct BusinessSupportNotificationsEntry: View {
    let repository: any BusinessSupportNotificationsRepository
    let context: BusinessSupportNotificationContext
    var body: some View {
        BusinessSupportNotificationsEntryContent(repository: repository, context: context)
            .id(context)
    }
}

private struct BusinessSupportNotificationsEntryContent: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: BusinessSupportNotificationsViewModel

    init(repository: any BusinessSupportNotificationsRepository, context: BusinessSupportNotificationContext) {
        _model = State(initialValue: BusinessSupportNotificationsViewModel(repository: repository, context: context))
    }

    var body: some View {
        NavigationLink {
            BusinessSupportNotificationsLiveView(model: model)
        } label: {
            BusinessSupportHomeRow(unreadCount: model.unreadCount, latestTitle: model.latestTitle,
                latestSummary: model.latestSummary, statusMessage: model.statusMessage)
        }
        .buttonStyle(.plain)
        .task { await model.refresh() }
        .onChange(of: scenePhase) { _, state in
            if state != .active { model.clearSensitiveProjections() }
            else { Task { await model.refreshIfNeeded() } }
        }
    }
}

private struct BusinessSupportNotificationsLiveView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var model: BusinessSupportNotificationsViewModel

    var body: some View {
        BusinessSupportEntryPointsView(notificationUnreadCount: model.unreadCount,
            latestNotificationTitle: model.latestTitle, latestNotificationSummary: model.latestSummary,
            notificationHasAuthorizedRead: model.hasAuthorizedRead,
            notificationStatusMessage: model.statusMessage,
            onRefreshNotifications: { Task { await model.refresh() } })
            .task { await model.refresh() }
            .onDisappear { model.clearSensitiveProjections() }
            .onChange(of: scenePhase) { _, state in
                if state != .active { model.clearSensitiveProjections() }
                else { Task { await model.refreshIfNeeded() } }
            }
    }
}
