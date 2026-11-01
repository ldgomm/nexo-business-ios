//
//  CustomerPickerViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//
import Foundation
import Observation

@MainActor
@Observable
class CustomerPickerViewModel {
    private var readAccess = BusinessReadAccessState()
    private var epoch: UInt64 = 0
    private var searchId: UUID?
    private var publishedEpoch: UInt64?
    private var suspended = false
    private var contextInvalidated = false
    var contextIsCurrent: Bool { !contextInvalidated && isParentCurrent() && canSearch && !organizationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var isAccessDenied: Bool { readAccess.isDenied || !contextIsCurrent }
    var accessGeneration: UInt64 { epoch }
    var hasAuthorizedRead: Bool { contextIsCurrent && !suspended && !readAccess.isDenied && publishedEpoch == epoch }
    var visibleCustomers: [BusinessCustomer] { hasAuthorizedRead ? customers : [] }
    var visibleInfoMessage: String? { hasAuthorizedRead ? infoMessage : nil }
    var canCreateFromSnapshot: Bool { canCreate && hasAuthorizedRead && !isSearching }
    func canUseSnapshot(generation: UInt64) -> Bool { hasAuthorizedRead && !isSearching && generation == epoch }
    func canSelect(_ customer: BusinessCustomer) -> Bool { hasAuthorizedRead && !isSearching && customers.contains(customer) }
    private(set) var customers: [BusinessCustomer] = []
    private(set) var isSearching = false
    var query = "" { didSet { if query != oldValue { invalidateRead(clearCache: true) } } }
    var errorMessage: String?
    var infoMessage: String?

    let organizationId: String
    let effectivePermissions: Set<String>
    let customersRepository: CustomersRepository
    private let isParentCurrent: () -> Bool
    private let onAccessDenied: (APIError) -> Void

    init(
        organizationId: String,
        effectivePermissions: Set<String>,
        customersRepository: CustomersRepository,
        isContextCurrent: @escaping () -> Bool = { true },
        onAccessDenied: @escaping (APIError) -> Void = { _ in }
    ) {
        self.organizationId = organizationId
        self.effectivePermissions = effectivePermissions
        self.customersRepository = customersRepository
        self.isParentCurrent = isContextCurrent
        self.onAccessDenied = onAccessDenied
    }

    var canSearch: Bool {
        hasPermission([
            "business.customers.view",
            "customers.view",
            "business.customers.create",
            "customers.create",
            "business.receivables.create",
            "receivables.create"
        ])
    }

    var canCreate: Bool {
        !isAccessDenied && !suspended && hasPermission([
            "business.customers.create",
            "customers.create"
        ])
    }

    func loadInitial() async {
        if !hasAuthorizedRead { await search() }
    }

    func search() async {
        guard !suspended, !Task.isCancelled else { return }
        guard contextIsCurrent else {
            invalidateContext()
            errorMessage = canSearch ? BusinessReadAccessState.restrictedMessage : "No tienes permiso para consultar clientes."
            return
        }
        invalidateRead(clearCache: false)
        let id = UUID()
        searchId = id
        isSearching = true
        let generation = epoch
        let access = readAccess.generation
        let requestedQuery = query
        defer { if searchId == id { searchId = nil; isSearching = false } }
        do {
            let response = try await customersRepository.search(organizationId: organizationId,
                query: requestedQuery.trimmingCharacters(in: .whitespacesAndNewlines), limit: 25)
            guard isCurrentSearch(id, generation: generation, access: access, query: requestedQuery) else { return }
            guard response.customers.allSatisfy({ !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && ($0.status.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "active" } ?? true) }),
                Set(response.customers.map(\.id)).count == response.customers.count else { throw PickerReadError.malformed }
            guard readAccess.acceptRead(access) else { return }
            customers = response.customers
            infoMessage = customers.isEmpty ? "No encontramos clientes." : nil
            publishedEpoch = epoch
        } catch {
            guard isCurrentSearch(id, generation: generation, access: access, query: requestedQuery) else { return }
            if !recordAccessFailure(error), !(error is CancellationError) {
                errorMessage = "No se pudo verificar la búsqueda de clientes. Actualiza para volver a intentar."
            }
        }
    }

    private enum PickerReadError: Error { case malformed }
    private func isCurrentSearch(_ id: UUID, generation: UInt64, access: UInt64, query requestedQuery: String) -> Bool {
        !Task.isCancelled && contextIsCurrent && !suspended && searchId == id && epoch == generation
            && readAccess.isCurrent(access) && query == requestedQuery
    }
    private func invalidateRead(clearCache: Bool) {
        epoch &+= 1
        searchId = nil
        publishedEpoch = nil
        isSearching = false
        errorMessage = nil
        infoMessage = nil
        if clearCache { customers = [] }
    }
    func suspend() {
        suspended = true
        query = ""
        invalidateRead(clearCache: true)
    }
    func resume() async {
        guard !contextInvalidated else { return }
        suspended = false
        await search()
    }
    func invalidateContext() {
        contextInvalidated = true
        suspend()
    }
    func reloadAfterCreation(generation: UInt64) async {
        guard canCreateFromSnapshot, canUseSnapshot(generation: generation) else { return }
        await search()
    }
    func receiveChildDenial(_ error: APIError, generation: UInt64) {
        guard canUseSnapshot(generation: generation) else { return }
        recordAccessFailure(error)
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard let apiError = error as? APIError, BusinessReadAccessState.isDenial(apiError) else { return false }
        let notifyParent = contextIsCurrent
        readAccess.deny()
        query = ""
        invalidateRead(clearCache: true)
        errorMessage = BusinessReadAccessState.restrictedMessage
        if notifyParent { onAccessDenied(apiError) }
        return true
    }

    func takeSelection(_ customer: BusinessCustomer, generation: UInt64, allowsFinalConsumer: Bool) -> BusinessCustomer? {
        guard !Task.isCancelled, canUseSnapshot(generation: generation), canSelect(customer),
              allowsFinalConsumer || customer.identificationType != .finalConsumer else { return nil }
        invalidateContext()
        return customer
    }

    func takeFinalConsumerSelection(generation: UInt64, allowsFinalConsumer: Bool) -> BusinessCustomer? {
        guard !Task.isCancelled, allowsFinalConsumer, canUseSnapshot(generation: generation) else { return nil }
        invalidateContext()
        return BusinessCustomerPresentation.finalConsumer
    }

    @discardableResult
    func addOrReplace(_ customer: BusinessCustomer, generation: UInt64? = nil) -> Bool {
        guard contextIsCurrent, !suspended, readAccess.acceptsUpdate(nil), generation == nil || generation == epoch else { return false }
        publishedEpoch = nil
        if let index = customers.firstIndex(where: { $0.id == customer.id }) {
            customers[index] = customer
        } else {
            customers.insert(customer, at: 0)
        }
        return true
    }

    private func hasPermission(_ candidates: [String]) -> Bool {
        effectivePermissions.contains("*")
            || effectivePermissions.contains("business.full_access")
            || candidates.contains { effectivePermissions.contains($0) }
    }
}

