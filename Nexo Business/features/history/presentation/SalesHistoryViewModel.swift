import Foundation
import Observation

@MainActor
@Observable
class SalesHistoryViewModel {
    private var readAccess = BusinessReadAccessState()
    private var epoch: UInt64 = 0
    private var publishedEpoch: UInt64?
    private var requestId: UUID?
    private var suspended = false
    private var contextInvalidated = false
    private let usesExplicitReadLifetime: Bool
    private let parentIsCurrent: () -> Bool
    private let onAccessDenied: (APIError) -> Void
    private var storedSales: [BusinessSale] = []
    private var storedDocuments: [String: BusinessDocument] = [:]
    private var storedTotal: Int?
    private var storedHasMore: Bool?
    private var legacyTransportSnapshot: LegacySnapshot?
    private var storedSelection: BusinessSale?
    private var selectionGeneration: UInt64?
    private var pendingSearchTask: Task<Void, Never>?
    var query = "" { didSet { if oldValue != query { retireRead() } } }
    var selectedStatus: SalesHistoryStatusFilter = .all { didSet { if oldValue != selectedStatus { retireRead() } } }
    var selectedDate = Date() { didSet { if oldValue != selectedDate { retireRead() } } }
    var useDateFilter = false { didSet { if oldValue != useDateFilter { retireRead() } } }
    var errorMessage: String?
    var infoMessage: String?

    let organizationId: String
    let branchId: String
    let revisions: BusinessRevisions
    let effectivePermissions: Set<String>
    private let scopedReadBranchId: String?
    private let repository: SalesHistoryRepository
    private let documentsRepository: BusinessDocumentsRepository

    init(organizationId: String, branchId: String, revisions: BusinessRevisions,
         effectivePermissions: Set<String>, historyRepository: SalesHistoryRepository,
         documentsRepository: BusinessDocumentsRepository,
         scopedReadBranchId: String? = nil,
         isContextCurrent: (() -> Bool)? = nil,
         onAccessDenied: @escaping (APIError) -> Void = { _ in }) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.revisions = revisions
        self.effectivePermissions = effectivePermissions
        self.scopedReadBranchId = scopedReadBranchId
        self.repository = historyRepository
        self.documentsRepository = documentsRepository
        self.usesExplicitReadLifetime = isContextCurrent != nil
        self.parentIsCurrent = isContextCurrent ?? { true }
        self.onAccessDenied = onAccessDenied
    }

    var contextIsCurrent: Bool {
        !contextInvalidated && parentIsCurrent()
            && [organizationId, branchId].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    var isAccessDenied: Bool { !contextIsCurrent || !canViewSales || readAccess.isDenied }
    var accessGeneration: UInt64 { epoch }
    var isLoading: Bool { requestId != nil && contextIsCurrent && !suspended }
    var isRefreshingDocuments: Bool { false }
    var hasAuthorizedRead: Bool {
        contextIsCurrent && canViewSales && !suspended && requestId == nil
            && publishedEpoch == epoch && !readAccess.isDenied
    }
    // Compatibility projections are never proof of a current read or permission to navigate.
    private struct LegacySnapshot {
        let sales: [BusinessSale]
        let documents: [String: BusinessDocument]
        let total: Int?
        let hasMore: Bool?
    }
    private var visibleLegacySnapshot: LegacySnapshot? {
        guard !usesExplicitReadLifetime, !isAccessDenied, !suspended,
              !Task.isCancelled, requestId == nil else { return nil }
        return legacyTransportSnapshot
    }
    var sales: [BusinessSale] { hasAuthorizedRead ? storedSales : (visibleLegacySnapshot?.sales ?? []) }
    var primaryDocumentBySaleId: [String: BusinessDocument] {
        hasAuthorizedRead ? storedDocuments : (visibleLegacySnapshot?.documents ?? [:])
    }
    var total: Int? { hasAuthorizedRead ? storedTotal : visibleLegacySnapshot?.total }
    var hasMore: Bool? { hasAuthorizedRead ? storedHasMore : visibleLegacySnapshot?.hasMore }
    var selectedSale: BusinessSale? {
        guard canPresentSelection(generation: epoch) else { return nil }
        return storedSelection
    }
    var hasSelection: Bool { selectedSale != nil }
    var canSearch: Bool { contextIsCurrent && canViewSales && !suspended && !isLoading }
    var canViewSales: Bool {
        hasPermission(["business.sales.view", "sales.view", "business.sales.create", "sales.create"]) ||
        (contextIsCurrent && scopedReadBranchId == branchId && !branchId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    var hasResults: Bool { !sales.isEmpty }
    var activeFiltersDescription: String {
        var parts: [String] = []
        if !normalized(query).isEmpty { parts.append("Texto: \(normalized(query))") }
        if selectedStatus != .all { parts.append("Estado: \(selectedStatus.displayName)") }
        if useDateFilter { parts.append("Fecha: \(selectedDate.formatted(date: .abbreviated, time: .omitted))") }
        return parts.isEmpty ? "Sin filtros" : parts.joined(separator: " · ")
    }

    func load() async { await load(force: true) }
    func loadIfNeeded() async {
        guard !hasAuthorizedRead, !isLoading else { return }
        await load(force: false)
    }
    func refreshOnAppear() async {
        guard !hasSelection else { return }
        await loadIfNeeded()
    }
    func clearFilters() {
        retireRead()
        query = ""
        selectedStatus = .all
        selectedDate = Date()
        useDateFilter = true
    }
    func scheduleSearch() {
        pendingSearchTask?.cancel()
        guard contextIsCurrent, canViewSales, !suspended else { return }
        let generation = epoch
        pendingSearchTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 350_000_000) } catch { return }
            guard !Task.isCancelled, let self, self.epoch == generation else { return }
            self.pendingSearchTask = nil
            await self.load(force: true)
        }
    }
    func searchNow() async {
        pendingSearchTask?.cancel()
        pendingSearchTask = nil
        await load(force: true)
    }
    func suspend() {
        suspended = true
        clearSensitiveProjections()
    }
    func resume() async {
        suspended = false
        await loadIfNeeded()
    }
    func invalidateContext() {
        contextInvalidated = true
        clearSensitiveProjections()
    }
    func clearSensitiveProjections() {
        retireRead()
        query = ""
    }

    @discardableResult
    func select(_ sale: BusinessSale) -> Bool {
        guard !Task.isCancelled, hasAuthorizedRead, storedSelection == nil, storedSales.contains(sale) else { return false }
        storedSelection = sale
        selectionGeneration = epoch
        return true
    }
    func canPresentSelection(generation: UInt64) -> Bool {
        guard hasAuthorizedRead, generation == epoch, selectionGeneration == epoch, let storedSelection else { return false }
        return storedSales.contains(storedSelection)
    }
    @discardableResult
    func finishSelection() -> Bool {
        guard storedSelection != nil else { return false }
        retireRead()
        return true
    }
    func makeSelectedSaleDetailViewModel(salesRepository: SalesRepository) -> SaleDetailViewModel? {
        guard !Task.isCancelled, let selectedSale else { return nil }
        return makeSaleDetailViewModel(for: selectedSale, salesRepository: salesRepository)
    }
    func makeSaleDetailViewModel(for sale: BusinessSale, salesRepository: SalesRepository) -> SaleDetailViewModel {
        let generation = epoch
        let initialSale = hasAuthorizedRead ? storedSales.first(where: { $0.id == sale.id }) : nil
        let verified = initialSale != nil
        return SaleDetailViewModel(organizationId: organizationId, saleId: sale.id, revisions: revisions,
            initialSale: initialSale, effectivePermissions: effectivePermissions, salesRepository: salesRepository,
            readBranchId: branchId, scopedReadBranchId: verified ? scopedReadBranchId : nil,
            isContextCurrent: { [weak self] in
                guard let self else { return false }
                return verified && self.hasAuthorizedRead && self.epoch == generation
            },
            onAccessDenied: { [weak self] error in
                guard let self, self.epoch == generation, verified else { return }
                self.recordAccessFailure(error, generation: generation)
            })
    }
    func primaryDocument(for sale: BusinessSale) -> BusinessDocument? {
        if !usesExplicitReadLifetime {
            guard !isAccessDenied, !suspended, !Task.isCancelled, requestId == nil,
                  matchesScope(sale) else { return nil }
            return sale.primaryElectronicDocument ?? primaryDocumentBySaleId[sale.id]
        }
        guard hasAuthorizedRead, storedSales.contains(sale) else { return nil }
        return sale.primaryElectronicDocument ?? storedDocuments[sale.id]
    }
    @discardableResult
    func applySaleUpdate(_ updatedSale: BusinessSale, generation: UInt64? = nil) -> Bool {
        guard !Task.isCancelled, hasAuthorizedRead, generation == nil || generation == epoch,
              matchesScope(updatedSale),
              let index = storedSales.firstIndex(where: { $0.id == updatedSale.id }) else { return false }
        if let storedSelection, storedSelection.id != updatedSale.id { return false }
        let document = updatedSale.primaryElectronicDocument ?? storedDocuments[updatedSale.id]
        let enriched = updatedSale.replacingElectronicDocument(document)
        storedSales[index] = enriched
        if let document { storedDocuments[updatedSale.id] = document }
        if storedSelection?.id == updatedSale.id { storedSelection = enriched }
        return true
    }

    private func load(force: Bool) async {
        guard !suspended, !Task.isCancelled else { return }
        guard canViewSales else {
            restrictAccess()
            errorMessage = "No tienes permiso para consultar ventas."
            return
        }
        guard !branchId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            restrictAccess()
            errorMessage = "Falta sucursal activa. Actualiza el contexto."
            return
        }
        guard contextIsCurrent else {
            clearSensitiveProjections()
            errorMessage = BusinessReadAccessState.restrictedMessage
            return
        }
        if !force && (hasAuthorizedRead || isLoading) { return }
        let previousLegacySnapshot: LegacySnapshot? = usesExplicitReadLifetime ? nil :
            (hasAuthorizedRead ? LegacySnapshot(sales: storedSales, documents: storedDocuments,
                total: storedTotal, hasMore: storedHasMore) : visibleLegacySnapshot)
        retireRead()
        let request = UUID(), generation = epoch, access = readAccess.generation
        let requestedQuery = emptyToNil(query), requestedStatus = selectedStatus
        let requestedDate = useDateFilter ? selectedDate : nil
        requestId = request
        defer {
            if requestId == request {
                requestId = nil
                if Task.isCancelled || !contextIsCurrent { retireRead() }
            }
        }
        do {
            var response = try await repository.searchSales(organizationId: organizationId,
                request: SalesHistorySearchRequest(branchId: branchId, query: requestedQuery,
                    status: requestedStatus, date: requestedDate, limit: 25))
            try ensureCurrentRead(generation)
            var foundOutsideSelectedDate = false
            if response.sales.isEmpty, requestedQuery != nil, requestedDate != nil {
                let fallback = try await repository.searchSales(organizationId: organizationId,
                    request: SalesHistorySearchRequest(branchId: branchId, query: requestedQuery,
                        status: requestedStatus, date: nil, limit: 25))
                try ensureCurrentRead(generation)
                if !fallback.sales.isEmpty { response = fallback; foundOutsideSelectedDate = true }
            }
            let ids = response.sales.map(\.id)
            guard Set(ids).count == ids.count, ids.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  response.sales.allSatisfy(matchesScope) else {
                throw ReadFailure.scope
            }
            let hydration = try await hydrateSalesWithDocuments(response.sales.sorted(by: sortSales), generation: generation)
            try ensureCurrentRead(generation)
            guard readAccess.acceptRead(access) else { return }
            storedSales = hydration.sales
            storedDocuments = hydration.documentsBySaleId
            storedTotal = response.total
            storedHasMore = response.hasMore
            publishedEpoch = generation
            if storedSales.isEmpty {
                infoMessage = "No encontramos ventas con estos filtros."
            } else if foundOutsideSelectedDate {
                infoMessage = "Encontramos resultados fuera de la fecha seleccionada. La búsqueda por texto revisó todo el historial."
            } else { infoMessage = hydration.warning }
        } catch {
            guard current(request, generation), !(error is CancellationError) else { return }
            if !recordAccessFailure(error, generation: generation) {
                if let apiError = error as? APIError {
                    if case .transport = apiError { legacyTransportSnapshot = previousLegacySnapshot }
                    handle(apiError: apiError)
                }
                else { errorMessage = "No se pudo verificar el historial. Actualiza para volver a consultar." }
            }
        }
    }
    @discardableResult
    func recordAccessFailure(_ error: Error, generation: UInt64? = nil) -> Bool {
        guard !Task.isCancelled, contextIsCurrent, !suspended, generation == nil || generation == epoch,
              let apiError = error as? APIError, BusinessReadAccessState.isDenial(apiError) else { return false }
        restrictAccess()
        onAccessDenied(apiError)
        return true
    }
    private func restrictAccess() {
        readAccess.deny()
        clearSensitiveProjections()
        errorMessage = BusinessReadAccessState.restrictedMessage
    }
    private func retireRead() {
        epoch &+= 1
        pendingSearchTask?.cancel()
        pendingSearchTask = nil
        requestId = nil
        publishedEpoch = nil
        storedSales = []
        storedDocuments = [:]
        storedTotal = nil
        storedHasMore = nil
        legacyTransportSnapshot = nil
        storedSelection = nil
        selectionGeneration = nil
        errorMessage = nil
        infoMessage = nil
    }
    private func current(_ request: UUID, _ generation: UInt64) -> Bool {
        contextIsCurrent && !suspended && !Task.isCancelled && requestId == request && epoch == generation
    }
    private func ensureCurrentRead(_ generation: UInt64) throws {
        guard contextIsCurrent, !suspended, !Task.isCancelled, requestId != nil, epoch == generation else { throw CancellationError() }
    }
    private enum ReadFailure: Error { case scope }

    private func matchesScope(_ sale: BusinessSale) -> Bool {
        sale.branchId == branchId && (sale.organizationId == nil || sale.organizationId == organizationId)
    }
    private func hydrateSalesWithDocuments(_ inputSales: [BusinessSale], generation: UInt64) async throws -> DocumentHydrationResult {
        var documentsBySaleId = inputSales.reduce(into: [String: BusinessDocument]()) { result, sale in
            if let document = sale.primaryElectronicDocument {
                result[sale.id] = document
            }
        }

        guard canViewDocuments else {
            let enrichedSales = inputSales.map { sale in
                sale.replacingElectronicDocument(documentsBySaleId[sale.id])
            }
            return DocumentHydrationResult(
                sales: enrichedSales,
                documentsBySaleId: documentsBySaleId,
                warning: nil
            )
        }

        var usedDocumentKeys = Set(documentsBySaleId.values.flatMap(\.businessIdentityKeys))
        var failedCount = 0

        for sale in inputSales where documentsBySaleId[sale.id] == nil && sale.hasElectronicDocumentRegistered {
            try ensureCurrentRead(generation)
            var loadedDocument = try await loadElectronicDocumentForSaleId(sale.id, generation: generation, failedCount: &failedCount)
            try ensureCurrentRead(generation)

            if loadedDocument == nil {
                loadedDocument = try await loadElectronicDocumentForAlternateIdentifiers(
                    sale,
                    excluding: usedDocumentKeys,
                    generation: generation,
                    failedCount: &failedCount
                )
            }

            try ensureCurrentRead(generation)
            if loadedDocument == nil {
                loadedDocument = try await loadLegacyDocument(for: sale, generation: generation, failedCount: &failedCount)
            }
            try ensureCurrentRead(generation)

            if let loadedDocument, !hasDocumentBeenUsed(loadedDocument, in: usedDocumentKeys) {
                documentsBySaleId[sale.id] = loadedDocument
                markDocumentUsed(loadedDocument, in: &usedDocumentKeys)
            }
        }

        let enrichedSales = inputSales.map { sale in
            sale.replacingElectronicDocument(documentsBySaleId[sale.id])
        }

        let warning = failedCount > 0
            ? "Algunas ventas indican comprobante electrónico, pero no se pudo cargar todo el detalle documental. Entra al detalle de venta para actualizar."
            : nil

        return DocumentHydrationResult(
            sales: enrichedSales,
            documentsBySaleId: documentsBySaleId,
            warning: warning
        )
    }

    private func loadElectronicDocumentForSaleId(_ saleId: String, generation: UInt64, failedCount: inout Int) async throws -> BusinessDocument? {
        do {
            try ensureCurrentRead(generation)
            let response = try await documentsRepository.listElectronicDocuments(
                organizationId: organizationId,
                filters: BusinessElectronicDocumentFilters(saleId: saleId, limit: 10)
            )
            try ensureCurrentRead(generation)
            return BusinessDocument.bestElectronicInvoice(in: response.documents)
        } catch {
            try ensureCurrentRead(generation)
            if error is CancellationError || BusinessReadAccessState.isDenial(error) { throw error }
            failedCount += 1
            return nil
        }
    }

    private func loadElectronicDocumentForAlternateIdentifiers(
        _ sale: BusinessSale,
        excluding usedDocumentIds: Set<String>,
        generation: UInt64,
        failedCount: inout Int
    ) async throws -> BusinessDocument? {
        let identifiers = saleIdentifierCandidates(for: sale).filter { $0 != sale.id }

        for identifier in identifiers {
            try ensureCurrentRead(generation)
            do {
                try ensureCurrentRead(generation)
                let response = try await documentsRepository.listElectronicDocuments(
                    organizationId: organizationId,
                    filters: BusinessElectronicDocumentFilters(saleId: identifier, limit: 10)
                )
                try ensureCurrentRead(generation)
                let candidates = response.documents.filter { !hasDocumentBeenUsed($0, in: usedDocumentIds) }
                if let document = BusinessDocument.bestElectronicInvoice(in: candidates) {
                    return document
                }
            } catch {
                try ensureCurrentRead(generation)
                if error is CancellationError || BusinessReadAccessState.isDenial(error) { throw error }
                failedCount += 1
            }
        }

        return nil
    }

    private func loadLegacyDocument(for sale: BusinessSale, generation: UInt64, failedCount: inout Int) async throws -> BusinessDocument? {
        do {
            try ensureCurrentRead(generation)
            let response = try await documentsRepository.list(
                organizationId: organizationId,
                saleId: sale.id
            )
            try ensureCurrentRead(generation)
            return BusinessDocument.bestElectronicInvoice(in: response.documents)
        } catch {
            try ensureCurrentRead(generation)
            if error is CancellationError || BusinessReadAccessState.isDenial(error) { throw error }
            failedCount += 1
            return nil
        }
    }

    private func bestDocument(
        for sale: BusinessSale,
        from documents: [BusinessDocument],
        excluding usedDocumentIds: Set<String>
    ) -> BusinessDocument? {
        let identifiers = Set(saleIdentifierCandidates(for: sale).map(normalizedIdentifier))

        let candidates = documents.filter { document in
            guard !hasDocumentBeenUsed(document, in: usedDocumentIds) else { return false }
            let documentSaleId = normalizedIdentifier(document.saleId)
            guard !documentSaleId.isEmpty else { return false }
            return identifiers.contains(documentSaleId)
        }

        return BusinessDocument.bestElectronicInvoice(in: candidates)
    }

    private func markDocumentUsed(_ document: BusinessDocument, in usedDocumentKeys: inout Set<String>) {
        for key in document.businessIdentityKeys {
            usedDocumentKeys.insert(key)
        }
    }

    private func hasDocumentBeenUsed(_ document: BusinessDocument, in usedDocumentKeys: Set<String>) -> Bool {
        !Set(document.businessIdentityKeys).isDisjoint(with: usedDocumentKeys)
    }

    private func saleIdentifierCandidates(for sale: BusinessSale) -> [String] {
        var values = [sale.id]

        if let number = sale.number?.trimmedNilIfBlank {
            values.append(number)
        }

        values.append(sale.displayNumber)
        values.append(sale.compactDisplayNumber)

        return Array(Set(values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })).filter { !$0.isEmpty }
    }

    private func normalizedIdentifier(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
    }

    private var canViewDocuments: Bool {
        hasPermission([
            "business.documents.view",
            "documents.view",
            "business.electronic_documents.view",
            "electronic_documents.view",
            "documents.electronic_invoice.view",
            "business.documents.issue_electronic_invoice",
            "documents.issue_electronic_invoice",
            "documents.electronic_invoice.issue",
            "electronic_documents.issue",
            "business.electronic_documents.issue"
        ])
    }

    private func sortDocuments(_ lhs: BusinessDocument, _ rhs: BusinessDocument) -> Bool {
        BusinessDocument.businessSort(lhs, rhs)
    }

    private func sortSales(_ lhs: BusinessSale, _ rhs: BusinessSale) -> Bool {
        switch (lhs.createdAt, rhs.createdAt) {
        case let (left?, right?):
            return left > right
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            return lhs.id > rhs.id
        }
    }

    private func handle(apiError: APIError) {
        errorMessage = "No se pudo consultar el historial. Actualiza para volver a intentarlo."
        if apiError.statusCode == 428 {
            errorMessage = "Falta una revisión requerida de catálogo o configuración tributaria. Actualiza el contexto."
        }
        if apiError.statusCode == 409 || apiError.statusCode == 428 {
            infoMessage = "Actualiza el contexto del negocio antes de continuar."
        }
    }

    private func hasPermission(_ candidates: [String]) -> Bool {
        effectivePermissions.contains("*") || candidates.contains { effectivePermissions.contains($0) }
    }

    private func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func emptyToNil(_ value: String) -> String? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}

private struct DocumentHydrationResult: Sendable {
    let sales: [BusinessSale]
    let documentsBySaleId: [String: BusinessDocument]
    let warning: String?
}

private extension String {
    var trimmedNilIfBlank: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var nilIfBlank: String? {
        isEmpty ? nil : self
    }
}
