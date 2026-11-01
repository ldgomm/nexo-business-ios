//
//  UnpaidSalesListViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 25/6/26.
//
import SwiftUI

@MainActor
@Observable
class UnpaidSalesListViewModel {
    private var readAccess = BusinessReadAccessState()
    private var nativeReadLifetime = false
    private var nativeEpoch: UInt64 = 0
    private var publishedEpoch: UInt64?
    private var nativeRequest: UUID?
    private var suspended = false
    private var contextInvalidated = false
    private let parentIsCurrent: () -> Bool
    private var storedSales: [BusinessSale] = []
    private var legacyIsLoading = false
    private var storedError: String?
    private var storedInfo: String?
    private var storedSelection: BusinessSale?
    private var selectionGeneration: UInt64?

    var contextIsCurrent: Bool {
        !contextInvalidated && parentIsCurrent()
            && [organizationId, branchId].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    var isAccessDenied: Bool {
        readAccess.isDenied || (nativeReadLifetime && (!contextIsCurrent || !canView))
    }
    var accessGeneration: UInt64 { nativeReadLifetime ? nativeEpoch : readAccess.generation }
    var hasAuthorizedRead: Bool {
        nativeReadLifetime && contextIsCurrent && canView && !suspended
            && nativeRequest == nil && publishedEpoch == nativeEpoch && !readAccess.isDenied
    }
    private(set) var sales: [BusinessSale] {
        get { nativeReadLifetime && !hasAuthorizedRead ? [] : storedSales }
        set { storedSales = newValue }
    }
    private(set) var isLoading: Bool {
        get { nativeReadLifetime ? nativeRequest != nil && contextIsCurrent && !suspended : legacyIsLoading }
        set { legacyIsLoading = newValue }
    }
    var errorMessage: String? {
        get { nativeReadLifetime && (!contextIsCurrent || suspended) ? nil : storedError }
        set { storedError = newValue }
    }
    var infoMessage: String? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedInfo }
        set { storedInfo = newValue }
    }
    var selectedSale: BusinessSale? {
        canPresentSelection(generation: nativeEpoch) ? storedSelection : nil
    }
    var hasSelection: Bool { selectedSale != nil }
    var canRefresh: Bool { contextIsCurrent && canView && !suspended && !isLoading }

    // Native routes own a fresh read and never inherit the legacy list cache.
    func makeNativeUnpaidModel() -> UnpaidSalesListViewModel {
        let model = UnpaidSalesListViewModel(organizationId: organizationId, branchId: branchId,
            revisions: revisions, effectivePermissions: effectivePermissions,
            pendingRepository: pendingRepository, isContextCurrent: parentIsCurrent)
        model.nativeReadLifetime = true
        return model
    }

    let organizationId: String
    let branchId: String
    let revisions: BusinessRevisions
    let effectivePermissions: Set<String>

    private let pendingRepository: PendingOperationsRepository
    private var lastLoadedAt: Date?

    init(
        organizationId: String,
        branchId: String,
        revisions: BusinessRevisions,
        effectivePermissions: Set<String>,
        pendingRepository: PendingOperationsRepository,
        isContextCurrent: @escaping () -> Bool = { true }
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.revisions = revisions
        self.effectivePermissions = effectivePermissions
        self.pendingRepository = pendingRepository
        self.parentIsCurrent = isContextCurrent
    }

    var canView: Bool {
        hasPermission([
            "business.sales.view",
            "sales.view",
            "business.sales.create",
            "sales.create"
        ])
    }

    func loadIfNeeded() async {
        if nativeReadLifetime {
            if !hasAuthorizedRead && !isLoading { await refreshNative() }
            return
        }
        if let lastLoadedAt, Date().timeIntervalSince(lastLoadedAt) < 8, !sales.isEmpty {
            return
        }
        await refresh()
    }

    func refresh() async {
        if nativeReadLifetime { await refreshNative(); return }
        guard canView else {
            restrictAccess()
            errorMessage = "No tienes permiso para consultar ventas sin cobrar."
            return
        }

        guard !branchId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            restrictAccess()
            errorMessage = "Falta sucursal activa. Actualiza el contexto."
            return
        }

        guard !isLoading else { return }
        isLoading = true
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer {
            isLoading = false
        }

        do {
            let response = try await pendingRepository.pendingSales(
                organizationId: organizationId,
                branchId: branchId,
                limit: 100
            )

            guard readAccess.acceptRead(generation) else { return }
            lastLoadedAt = Date()
            sales = response.sales
                .filter { $0.isSavedSaleWithoutReceivable }
                .sorted(by: sortSales)
            infoMessage = sales.isEmpty ? "No hay ventas guardadas o sin cobrar." : nil
        } catch {
            guard readAccess.isCurrent(generation) else { return }
            if !recordAccessFailure(error) {
                errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription
            }
        }
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        if nativeReadLifetime {
            guard contextIsCurrent, !suspended, !Task.isCancelled else { return false }
        }
        guard BusinessReadAccessState.isDenial(error) else { return false }
        restrictAccess()
        return true
    }

    private func restrictAccess() {
        readAccess.deny()
        if nativeReadLifetime { retireNativeRead() }
        sales = []
        lastLoadedAt = nil
        infoMessage = nil
        errorMessage = BusinessReadAccessState.restrictedMessage
    }

    func makeSaleDetailViewModel(
        for sale: BusinessSale,
        salesRepository: SalesRepository
    ) -> SaleDetailViewModel {
        let generation = accessGeneration
        let native = nativeReadLifetime
        let verified = !native || (selectedSale == sale && canPresentSelection(generation: generation))
        return SaleDetailViewModel(
            organizationId: organizationId,
            saleId: sale.id,
            revisions: revisions,
            initialSale: native ? nil : sale,
            effectivePermissions: effectivePermissions,
            salesRepository: salesRepository,
            readBranchId: native ? branchId : nil,
            isContextCurrent: { [weak self] in
                guard native else { return true }
                guard let self else { return false }
                return verified && self.canPresentSelection(generation: generation) && self.selectedSale == sale
            },
            onAccessDenied: { [weak self] error in
                guard let self, self.accessGeneration == generation else { return }
                if native {
                    guard verified, self.canPresentSelection(generation: generation), self.selectedSale == sale else { return }
                }
                self.recordAccessFailure(error)
            }
        )
    }

    func suspend() {
        guard nativeReadLifetime else { return }
        suspended = true
        retireNativeRead()
    }

    func resume() async {
        guard nativeReadLifetime else { await loadIfNeeded(); return }
        guard !contextInvalidated, !Task.isCancelled else { return }
        suspended = false
        await loadIfNeeded()
    }

    func invalidateContext() {
        guard nativeReadLifetime else { return }
        contextInvalidated = true
        retireNativeRead()
    }

    @discardableResult
    func select(_ sale: BusinessSale) -> Bool {
        guard !Task.isCancelled, hasAuthorizedRead, storedSelection == nil, storedSales.contains(sale) else { return false }
        storedSelection = sale
        selectionGeneration = nativeEpoch
        return true
    }

    func canPresentSelection(generation: UInt64) -> Bool {
        guard hasAuthorizedRead, generation == nativeEpoch, selectionGeneration == nativeEpoch,
              let storedSelection else { return false }
        return storedSales.contains(storedSelection)
    }

    func makeSelectedUnpaidDetailViewModel(salesRepository: SalesRepository) -> SaleDetailViewModel? {
        guard !Task.isCancelled, let selectedSale else { return nil }
        return makeSaleDetailViewModel(for: selectedSale, salesRepository: salesRepository)
    }

    @discardableResult
    func finishSelection() -> Bool {
        guard storedSelection != nil else { return false }
        retireNativeRead()
        return true
    }

    private func retireNativeRead() {
        nativeEpoch &+= 1
        nativeRequest = nil
        publishedEpoch = nil
        storedSales = []
        storedSelection = nil
        selectionGeneration = nil
        lastLoadedAt = nil
        storedError = nil
        storedInfo = nil
    }

    private func current(_ request: UUID, _ generation: UInt64) -> Bool {
        contextIsCurrent && canView && !suspended && !Task.isCancelled
            && nativeRequest == request && nativeEpoch == generation
    }

    private func refreshNative() async {
        guard !suspended, !Task.isCancelled, !contextInvalidated else { return }
        guard contextIsCurrent, canView else { restrictAccess(); return }
        retireNativeRead()
        let request = UUID(), generation = nativeEpoch, access = readAccess.generation
        nativeRequest = request
        defer {
            if nativeRequest == request {
                nativeRequest = nil
                if Task.isCancelled || !contextIsCurrent { retireNativeRead() }
            }
        }
        do {
            let response = try await pendingRepository.pendingSales(
                organizationId: organizationId, branchId: branchId, limit: 100)
            guard current(request, generation) else { return }
            let ids = response.sales.map(\.id)
            guard Set(ids).count == ids.count,
                  ids.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  response.sales.allSatisfy({ $0.branchId == branchId && ($0.organizationId == nil || $0.organizationId == organizationId) }) else {
                storedError = "No se pudieron verificar las ventas pendientes. Actualiza para volver a consultar."
                return
            }
            guard readAccess.acceptRead(access) else { return }
            storedSales = response.sales.filter { $0.isSavedSaleWithoutReceivable }.sorted(by: sortSales)
            publishedEpoch = generation
            storedInfo = storedSales.isEmpty ? "No hay ventas guardadas o sin cobrar." : nil
        } catch {
            guard current(request, generation), !(error is CancellationError) else { return }
            if !recordAccessFailure(error) {
                storedError = "No se pudieron cargar las ventas pendientes. Actualiza para volver a consultar."
            }
        }
    }

    private func sortSales(_ lhs: BusinessSale, _ rhs: BusinessSale) -> Bool {
        (lhs.createdAt ?? .distantPast) > (rhs.createdAt ?? .distantPast)
    }

    private func hasPermission(_ candidates: [String]) -> Bool {
        effectivePermissions.contains("*") || candidates.contains { effectivePermissions.contains($0) }
    }
}

