//
//  BusinessAccountingReviewViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 3/8/26.
//

import Foundation
import Observation

@MainActor
@Observable
class BusinessAccountingReviewViewModel {
    private(set) var snapshot: BusinessAccountingReviewSnapshot?
    private(set) var isLoading = false
    private(set) var isSubmitting = false
    private(set) var errorMessage: String?
    private(set) var actionMessage: String?

    let scope: BusinessAccountingReviewScope

    private let repository: any BusinessAccountingReviewRepository
    private let accessPolicy: BusinessAccountingReviewAccessPolicy
    private let validator: BusinessAccountingReviewSnapshotValidator
    private let identityProvider: @Sendable (String) -> BusinessMutationIdentity
    private var hasLoaded = false

    init(
        scope: BusinessAccountingReviewScope,
        effectivePermissions: Set<String>,
        repository: any BusinessAccountingReviewRepository,
        validator: BusinessAccountingReviewSnapshotValidator = .init(),
        identityProvider: @escaping @Sendable (String) -> BusinessMutationIdentity = {
            BusinessMutationIdentity.generate(prefix: $0)
        }
    ) {
        self.scope = scope
        self.repository = repository
        self.accessPolicy = BusinessAccountingReviewAccessPolicy(
            effectivePermissions: effectivePermissions
        )
        self.validator = validator
        self.identityProvider = identityProvider
    }

    var canViewSurface: Bool {
        accessPolicy.canViewSurface
    }

    func canView(_ surface: BusinessAccountingReviewSurface) -> Bool {
        accessPolicy.canView(surface)
    }

    func canPerform(_ decision: BusinessAccountingReviewDecisionKind) -> Bool {
        guard let snapshot else { return false }
        return accessPolicy.allows(decision, capabilities: snapshot.capabilities)
    }

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await load()
    }

    func load() async {
        guard accessPolicy.canViewSurface else {
            snapshot = nil
            errorMessage = "No tienes permiso para consultar la revisión contable."
            hasLoaded = true
            return
        }

        isLoading = true
        errorMessage = nil
        defer {
            isLoading = false
            hasLoaded = true
        }

        do {
            let loaded = try await repository.loadSnapshot(scope: scope)
            try validator.validate(
                loaded,
                requestedScope: scope,
                accessPolicy: accessPolicy
            )
            snapshot = loaded
        } catch BusinessAccountingReviewRepositoryError.runtimeEndpointUnavailable {
            snapshot = nil
            errorMessage = "La superficie 29R.R está instalada; su endpoint autoritativo se valida en el cierre runtime de 29R."
        } catch {
            snapshot = nil
            errorMessage = "No fue posible cargar una revisión contable íntegra y autorizada."
        }
    }

    func submit(
        decision: BusinessAccountingReviewDecisionKind,
        for entry: BusinessAccountingSuggestedEntry,
        reason: String
    ) async {
        guard let snapshot,
              accessPolicy.allows(decision, capabilities: snapshot.capabilities) else {
            actionMessage = nil
            errorMessage = "No tienes autorización para ejecutar esta decisión."
            return
        }

        let normalizedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedReason.isEmpty, normalizedReason.count <= 4_000 else {
            actionMessage = nil
            errorMessage = "La decisión requiere una razón de 1 a 4000 caracteres."
            return
        }

        isSubmitting = true
        actionMessage = nil
        errorMessage = nil
        defer { isSubmitting = false }

        do {
            let receipt = try await repository.submitDecision(
                scope: scope,
                identity: identityProvider("accounting-review"),
                command: BusinessAccountingReviewDecisionCommand(
                    workItemId: entry.workItemId,
                    expectedVersion: entry.expectedVersion,
                    decision: decision,
                    reason: normalizedReason,
                    evidenceIds: entry.drillDown.evidenceIds
                )
            )
            guard receipt.workItemId == entry.workItemId,
                  receipt.version > entry.expectedVersion,
                  !receipt.commandId.isEmpty,
                  !receipt.sourceRevision.isEmpty else {
                throw BusinessAccountingReviewRepositoryError.invalidResponse
            }
            actionMessage = "Decisión registrada por el backend: \(receipt.status.rawValue)."
            hasLoaded = false
            await load()
        } catch BusinessAccountingReviewRepositoryError.runtimeEndpointUnavailable {
            errorMessage = "La decisión no se envió porque el endpoint runtime aún no está disponible."
        } catch {
            errorMessage = "El backend rechazó o no confirmó la decisión."
        }
    }
}
