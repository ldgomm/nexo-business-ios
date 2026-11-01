import Foundation
import Observation

enum Customer360Selection: Equatable {
    case sale(BusinessSale)
    case receivable(ReceivableRecord)
    case document(BusinessDocument)
}

@MainActor
@Observable
final class Customer360AccessViewModel {
    private let seed: CustomerDetail360ViewModel
    private let customersRepository: CustomersRepository?
    private let isContextCurrent: () -> Bool
    private let onAccessDenied: (APIError) -> Void
    private var request: UUID?
    private var published: CustomerDetail360ViewModel?
    private var publishedGeneration: UInt64?
    private var suspended = false
    private var contextInvalidated = false
    private var denied = false
    private(set) var generation: UInt64 = 0
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var selection: Customer360Selection?
    private(set) var selectionGeneration: UInt64?

    init(seed: CustomerDetail360ViewModel, customersRepository: CustomersRepository?,
         isContextCurrent: @escaping () -> Bool = { true },
         onAccessDenied: @escaping (APIError) -> Void = { _ in }) {
        self.seed = seed
        self.customersRepository = customersRepository
        self.isContextCurrent = isContextCurrent
        self.onAccessDenied = onAccessDenied
    }

    var isAccessDenied: Bool {
        denied || contextInvalidated || !isContextCurrent() || published?.isAccessDenied == true
    }

    var snapshot: CustomerDetail360ViewModel? {
        guard !isLoading, !isAccessDenied, !suspended,
              publishedGeneration == generation else { return nil }
        return published
    }

    var hasAuthorizedRead: Bool { snapshot != nil }
    var visibleCustomer: BusinessCustomer? { snapshot?.customer }
    var hasSelection: Bool { selection != nil }

    func resume() async {
        guard !contextInvalidated, !Task.isCancelled else { return }
        suspended = false
        if !hasAuthorizedRead && !isLoading { await refresh() }
    }

    func suspend() {
        suspended = true
        invalidateRead()
    }

    func invalidateContext() {
        contextInvalidated = true
        suspend()
    }

    func refresh() async {
        guard !Task.isCancelled, !suspended, !contextInvalidated else { return }
        guard isContextCurrent() else { invalidateContext(); return }
        invalidateRead()
        guard canReadCustomer, usable(seed.organizationId), usable(seed.branchId), usable(seed.customer.id),
              seed.customer.identificationType != .finalConsumer else {
            denied = true
            errorMessage = "No tienes acceso para consultar este cliente en el contexto actual."
            return
        }
        guard let customersRepository else {
            errorMessage = "No se puede verificar el cliente desde este contexto."
            return
        }
        let id = UUID()
        let epoch = generation
        request = id
        isLoading = true
        defer {
            if request == id { request = nil; isLoading = false }
        }
        do {
            // Search text discovers rows; only the exact requested ID establishes identity.
            let query = [seed.customer.identificationNumber, seed.customer.displayName, seed.customer.id]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? seed.customer.id
            let response = try await customersRepository.search(organizationId: seed.organizationId, query: query, limit: 50)
            guard currentRequest(id, generation: epoch) else { return }
            let matches = response.customers.filter { $0.id == seed.customer.id }
            guard matches.count == 1, let customer = matches.first,
                  usable(customer.id), !customer.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  customer.identificationType != .finalConsumer,
                  Customer360SeedFactory.isRealCustomer(id: customer.id, displayName: customer.displayName, identification: customer.identificationNumber),
                  customer.status.map({ $0.lowercased() == "active" }) ?? true else {
                throw ReadFailure.identity
            }
            let projection = CustomerDetail360ViewModel(
                organizationId: seed.organizationId, branchId: seed.branchId, revisions: seed.revisions,
                customer: customer, effectivePermissions: seed.effectivePermissions,
                salesHistoryRepository: seed.salesHistoryRepository, receivablesRepository: seed.receivablesRepository,
                documentsRepository: seed.documentsRepository,
                isReadCurrent: { [weak self] in self?.currentGeneration(epoch) == true },
                onAccessDenied: { [weak self] error in _ = self?.receiveChildDenial(error, generation: epoch) })
            await projection.refresh()
            guard currentRequest(id, generation: epoch) else { return }
            guard !projection.isAccessDenied else { rejectRelationship(); return }
            guard projection.hasCompletedRead, projection.errorMessage == nil else { throw ReadFailure.aggregate }
            published = projection
            publishedGeneration = epoch
            denied = false
        } catch {
            guard currentRequest(id, generation: epoch) else { return }
            if !receiveChildDenial(error, generation: epoch), !(error is CancellationError) {
                errorMessage = "No se pudo verificar el cliente y sus movimientos. Actualiza para volver a consultar."
            }
        }
    }

    @discardableResult
    func select(_ value: Customer360Selection) -> Bool {
        guard !Task.isCancelled, selection == nil, let snapshot, belongs(value, to: snapshot) else { return false }
        if case .receivable(let receivable) = value, receivable.isSettled || receivable.isMissingCustomer { return false }
        selection = value
        selectionGeneration = generation
        return true
    }

    func canPresentSelection(generation epoch: UInt64) -> Bool {
        guard epoch == generation, selectionGeneration == epoch, let selection, let snapshot else { return false }
        return belongs(selection, to: snapshot)
    }

    @discardableResult
    func finishSelection() -> Bool {
        guard selection != nil else { return false }
        invalidateRead()
        return true
    }

    @discardableResult
    func applyCollected(_ updated: ReceivableRecord, generation epoch: UInt64) -> Bool {
        guard !Task.isCancelled, canPresentSelection(generation: epoch),
              let selection, case let .receivable(original) = selection, let snapshot,
              updated.id == original.id, updated.saleId == original.saleId else { return false }
        guard snapshot.applyReceivableUpdate(updated) else { rejectRelationship(); return false }
        // Keep this destination bound to the same account after an accepted collection receipt.
        self.selection = .receivable(updated)
        return true
    }

    @discardableResult
    func receiveChildDenial(_ error: Error, generation epoch: UInt64) -> Bool {
        guard !Task.isCancelled, currentGeneration(epoch), BusinessReadAccessState.isDenial(error) else { return false }
        denied = true
        invalidateRead()
        errorMessage = BusinessReadAccessState.restrictedMessage
        if let apiError = error as? APIError { onAccessDenied(apiError) }
        return true
    }

    private func belongs(_ selection: Customer360Selection, to model: CustomerDetail360ViewModel) -> Bool {
        switch selection {
        case .sale(let sale): return model.canViewSales && model.sales.contains(sale)
        case .receivable(let receivable):
            return model.canCollectReceivables && model.receivables.contains(receivable)
        case .document(let document): return model.canViewDocuments && model.documents.contains(document)
        }
    }

    private func rejectRelationship() {
        denied = true
        invalidateRead()
        errorMessage = "No se pudo verificar la relación de estos movimientos con el cliente. Actualiza para volver a consultar."
    }

    private func invalidateRead() {
        generation &+= 1
        request = nil
        published = nil
        publishedGeneration = nil
        selection = nil
        selectionGeneration = nil
        isLoading = false
        errorMessage = nil
    }

    private func currentGeneration(_ epoch: UInt64) -> Bool {
        !contextInvalidated && !suspended && isContextCurrent() && epoch == generation
    }

    private func currentRequest(_ id: UUID, generation epoch: UInt64) -> Bool {
        !Task.isCancelled && request == id && currentGeneration(epoch)
    }

    private func usable(_ value: String) -> Bool {
        !value.isEmpty && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canReadCustomer: Bool {
        let permissions = seed.effectivePermissions
        return permissions.contains("*") || permissions.contains("business.full_access")
            || ["business.customers.view", "customers.view", "business.customers.create", "customers.create",
                "business.receivables.create", "receivables.create"].contains(where: permissions.contains)
    }

    private enum ReadFailure: Error { case identity, aggregate }
}
