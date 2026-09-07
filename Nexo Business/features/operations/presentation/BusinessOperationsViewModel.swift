//
//  BusinessOperationsViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation
import Observation

@MainActor
@Observable
final class BusinessOperationsViewModel {
    private(set) var snapshot: BusinessOperationsSnapshot?
    private(set) var isLoading = false
    private(set) var activeResourceIds: Set<String> = []
    private(set) var errorMessage: String?
    private(set) var outcomeMessage: String?

    private let scope: BusinessOperationsScope
    private let access: BusinessOperationsAccessContext
    private let repository: any BusinessOperationsRepository

    init(
        scope: BusinessOperationsScope,
        access: BusinessOperationsAccessContext,
        repository: any BusinessOperationsRepository
    ) {
        self.scope = scope
        self.access = access
        self.repository = repository
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let loaded = try await repository.loadSnapshot(scope: scope)
            let visible = Set(BusinessOperationsAccessPolicy.visibleModules(access))
            guard loaded.authoritativeSource == "POSTGRESQL",
                  loaded.clientCalculationAllowed == false,
                  Set(loaded.modules).isSubset(of: visible),
                  loaded.items.allSatisfy({ visible.contains($0.module) }) else {
                snapshot = nil
                errorMessage = "El servidor devolvió una composición operativa que no es segura."
                return
            }
            snapshot = loaded
        } catch let error as APIError {
            snapshot = nil
            errorMessage = error.userMessage
        } catch {
            snapshot = nil
            errorMessage = error.localizedDescription
        }
    }

    func submit(_ action: BusinessOperationAction, for item: BusinessOperationItem) async {
        guard item.availableActions.contains(action),
              BusinessOperationsAccessPolicy.canExecute(action, module: item.module, context: access),
              !activeResourceIds.contains(item.id) else { return }

        let payload: [String: String]
        switch action {
        case .recordDelivery:
            payload = item.commandPayload.filter { key, _ in
                ["evidenceThreadId", "recipientLabel", "capturedAt", "checksumSha256"].contains(key)
            }
        case .allocateLandedCost:
            payload = [:]
        case .reserveMaterial:
            guard let quantity = item.commandPayload["pendingReservationExact"] else {
                errorMessage = "El servidor no indicó la cantidad pendiente de reserva."
                return
            }
            payload = ["quantityExact": quantity]
        case .recordMaterialIssue:
            guard let quantity = item.commandPayload["pendingIssueExact"] else {
                errorMessage = "El servidor no indicó la cantidad pendiente de consumo."
                return
            }
            payload = ["quantityExact": quantity]
        case .recordFinishedGoods:
            guard let quantity = item.quantityExact,
                  let evidence = item.commandPayload["evidenceThreadId"] else {
                errorMessage = "El servidor no indicó la cantidad o evidencia requerida."
                return
            }
            payload = ["quantityExact": quantity, "evidenceThreadId": evidence]
        }

        activeResourceIds.insert(item.id)
        errorMessage = nil
        outcomeMessage = nil
        defer { activeResourceIds.remove(item.id) }

        let correlation = "business-operations-\(UUID().uuidString.lowercased())"
        let key = IdempotencyKey(
            rawValue: "business-operations-\(action.rawValue.lowercased())-\(item.id)"
        )
        do {
            let outcome = try await repository.submit(
                scope: scope,
                request: BusinessOperationCommandRequest(
                    action: action,
                    resourceId: item.id,
                    payload: payload
                ),
                idempotencyKey: key,
                correlationId: correlation
            )
            guard outcome.authoritativeSource == "POSTGRESQL", outcome.effectCount > 0 else {
                errorMessage = "El servidor no confirmó el efecto persistido."
                return
            }
            outcomeMessage = outcome.idempotencyReplayed
                ? "La operación ya estaba aplicada; no se duplicó el efecto."
                : "Operación confirmada por el servidor: \(outcome.state)."
            await load()
        } catch let error as APIError {
            errorMessage = error.userMessage
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func items(for module: BusinessOperationsModule) -> [BusinessOperationItem] {
        snapshot?.items.filter { $0.module == module } ?? []
    }
}
