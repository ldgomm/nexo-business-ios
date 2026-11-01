//
//  BusinessFinanceControlViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/7/26.
//
import Foundation
import Observation

@MainActor
@Observable
class BusinessFinanceControlViewModel {
    private(set) var snapshot: BusinessFinanceControlSnapshot?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var isAccessDenied = false
    private(set) var contextID = UUID()
    private(set) var readGeneration: UInt64 = 0
    private(set) var scope: BusinessFinanceControlScope

    private let repository: any BusinessFinanceControlRepository
    private var accessPolicy: BusinessFinanceControlAccessPolicy
    private let validator: BusinessFinanceControlSnapshotValidator
    private let amountFormatter: BusinessFinanceAmountFormatter
    private var requestID: UUID?
    private var hasLoaded = false

    init(
        scope: BusinessFinanceControlScope,
        effectivePermissions: Set<String>,
        repository: any BusinessFinanceControlRepository,
        validator: BusinessFinanceControlSnapshotValidator = .init(),
        amountFormatter: BusinessFinanceAmountFormatter = .init()
    ) {
        self.scope = scope
        self.repository = repository
        self.accessPolicy = BusinessFinanceControlAccessPolicy(effectivePermissions: effectivePermissions)
        self.validator = validator
        self.amountFormatter = amountFormatter
    }

    var canViewSurface: Bool { accessPolicy.canViewSurface }

    func matchesContext(scope: BusinessFinanceControlScope, effectivePermissions: Set<String>) -> Bool {
        self.scope == scope && accessPolicy == BusinessFinanceControlAccessPolicy(effectivePermissions: effectivePermissions)
    }

    func updateContext(scope: BusinessFinanceControlScope, effectivePermissions: Set<String>) {
        guard !matchesContext(scope: scope, effectivePermissions: effectivePermissions) else { return }
        conceal()
        contextID = UUID()
        self.scope = scope
        accessPolicy = BusinessFinanceControlAccessPolicy(effectivePermissions: effectivePermissions)
    }

    func conceal() {
        readGeneration &+= 1
        requestID = nil
        snapshot = nil
        isLoading = false
        hasLoaded = false
        errorMessage = nil
    }

    func loadIfNeeded() async {
        guard !hasLoaded || snapshot == nil || isAccessDenied else { return }
        await load()
    }

    func load() async {
        guard !Task.isCancelled, !isLoading else { return }
        conceal()
        guard accessPolicy.canViewSurface else {
            errorMessage = "No tienes permiso para consultar esta información."
            return
        }
        guard !scope.organizationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              [scope.branchId, scope.activityId].allSatisfy({ value in
                  value == nil || value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
              }) else {
            errorMessage = "Falta un contexto financiero válido. Vuelve a seleccionar el negocio."
            return
        }

        let request = UUID()
        let context = contextID
        let requestedScope = scope
        requestID = request
        isLoading = true
        defer {
            if requestID == request {
                requestID = nil
                isLoading = false
            }
        }

        do {
            let loadedSnapshot = try await repository.loadSnapshot(scope: requestedScope)
            guard isCurrent(request, context: context) else { return }
            try validator.validate(loadedSnapshot, requestedScope: requestedScope)
            switch loadedSnapshot.availability {
            case .available, .partial:
                break
            case .blocked:
                errorMessage = "Los datos financieros están bloqueados. Actualiza para consultar su disponibilidad."
                return
            case .runtimePending:
                errorMessage = "La conexión con los datos financieros todavía no está disponible."
                return
            }
            snapshot = loadedSnapshot
            isAccessDenied = false
            hasLoaded = true
        } catch {
            guard isCurrent(request, context: context) else { return }
            if BusinessReadAccessState.isDenial(error) {
                isAccessDenied = true
                errorMessage = BusinessReadAccessState.restrictedMessage
            } else if let unavailable = error as? BusinessFinanceControlRepositoryError,
                      unavailable == .runtimeEndpointUnavailable {
                errorMessage = "La vista segura está instalada. La conexión con datos reales se habilita en el cierre runtime de 28R."
            } else if !(error is CancellationError) {
                errorMessage = "No fue posible cargar la información financiera de forma segura."
            }
        }
    }

    private func isCurrent(_ request: UUID, context: UUID) -> Bool {
        requestID == request && contextID == context && !Task.isCancelled
    }

    func canView(_ surface: BusinessFinanceControlSurface) -> Bool {
        accessPolicy.canView(surface)
    }

    func authorizedSnapshot(for surface: BusinessFinanceControlSurface, contextID: UUID) -> BusinessFinanceControlSnapshot? {
        guard contextID == self.contextID, !isAccessDenied, accessPolicy.canView(surface) else { return nil }
        return snapshot
    }

    func movement(id: String, contextID: UUID) -> BusinessFinanceMovementSummary? {
        guard let current = authorizedSnapshot(for: .movements, contextID: contextID) else { return nil }
        let matches = current.movements.filter { $0.id == id }
        return matches.count == 1 ? matches.first : nil
    }

    func allows(_ action: BusinessFinanceControlAction) -> Bool {
        guard !isAccessDenied, let snapshot else { return false }
        return accessPolicy.allows(action, capabilities: snapshot.capabilities)
    }

    func formatted(_ amount: BusinessFinanceAmount) -> String {
        guard !isAccessDenied, let snapshot else {
            return isAccessDenied ? BusinessReadAccessState.restrictedMessage : "No disponible"
        }
        return amountFormatter.string(from: amount, localeIdentifier: snapshot.scope.localeIdentifier)
            ?? "\(amount.currencyCode) \(amount.decimalValue)"
    }
}
