//
//  CustomerDirectoryViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//
import Foundation
import Observation

@MainActor
@Observable
class CustomerDirectoryViewModel {
    private var readAccess = BusinessReadAccessState()
    private var epoch: UInt64 = 0
    private var searchId: UUID?
    private var publishedEpoch: UInt64?
    private var suspended = false
    private var contextInvalidated = false
    var contextIsCurrent: Bool { !contextInvalidated && canView && !organizationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var isAccessDenied: Bool { readAccess.isDenied || !contextIsCurrent }
    var accessGeneration: UInt64 { epoch }
    var hasAuthorizedRead: Bool { contextIsCurrent && !suspended && !readAccess.isDenied && publishedEpoch == epoch }
    var visibleCustomers: [BusinessCustomer] { hasAuthorizedRead ? customers : [] }
    var visibleInfoMessage: String? { hasAuthorizedRead ? infoMessage : nil }
    var canCreateFromSnapshot: Bool { canCreate && hasAuthorizedRead && !isLoading }
    func canUseSnapshot(generation: UInt64) -> Bool { hasAuthorizedRead && !isLoading && generation == epoch }
    func canSelect(_ customer: BusinessCustomer) -> Bool { hasAuthorizedRead && !isLoading && customers.contains(customer) }
    private(set) var customers: [BusinessCustomer] = []
    private(set) var isLoading = false
    var query = "" { didSet { if query != oldValue { invalidateRead(clearCache: true) } } }
    var errorMessage: String?
    var infoMessage: String?

    let organizationId: String
    let effectivePermissions: Set<String>
    let customersRepository: CustomersRepository

    init(
        organizationId: String,
        effectivePermissions: Set<String>,
        customersRepository: CustomersRepository
    ) {
        self.organizationId = organizationId
        self.effectivePermissions = effectivePermissions
        self.customersRepository = customersRepository
    }

    var canView: Bool {
        hasPermission([
            "business.customers.view",
            "customers.view",
            "business.customers.create",
            "customers.create"
        ])
    }

    var canCreate: Bool {
        !isAccessDenied && !suspended && hasPermission([
            "business.customers.create",
            "customers.create"
        ])
    }

    func load() async {
        await search()
    }

    func search() async {
        guard !suspended, !Task.isCancelled else { return }
        guard contextIsCurrent else { recordAccessDenial(); return }
        invalidateRead(clearCache: false)
        let id = UUID()
        searchId = id
        isLoading = true
        let generation = epoch
        let access = readAccess.generation
        let requestedQuery = query
        defer { if searchId == id { searchId = nil; isLoading = false } }
        do {
            let response = try await customersRepository.search(organizationId: organizationId,
                query: requestedQuery.trimmingCharacters(in: .whitespacesAndNewlines), limit: 50)
            guard isCurrentSearch(id, generation: generation, access: access, query: requestedQuery) else { return }
            guard response.customers.allSatisfy({ !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                Set(response.customers.map(\.id)).count == response.customers.count else { throw DirectoryReadError.malformed }
            guard readAccess.acceptRead(access) else { return }
            customers = response.customers
            infoMessage = customers.isEmpty ? "No encontramos clientes." : nil
            publishedEpoch = epoch
        } catch {
            guard isCurrentSearch(id, generation: generation, access: access, query: requestedQuery) else { return }
            if !recordAccessFailure(error) {
                errorMessage = "No se pudo verificar el directorio de clientes. Actualiza para volver a intentar."
            }
        }
    }

    private enum DirectoryReadError: Error { case malformed }
    private func isCurrentSearch(_ id: UUID, generation: UInt64, access: UInt64, query requestedQuery: String) -> Bool {
        !Task.isCancelled && contextIsCurrent && !suspended && searchId == id && epoch == generation
            && readAccess.isCurrent(access) && query == requestedQuery
    }
    private func invalidateRead(clearCache: Bool) {
        epoch &+= 1
        searchId = nil
        publishedEpoch = nil
        isLoading = false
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
    func receiveChildDenial(generation: UInt64) {
        guard canUseSnapshot(generation: generation) else { return }
        recordAccessDenial()
    }
    private func recordAccessDenial() {
        readAccess.deny()
        query = ""
        invalidateRead(clearCache: true)
        errorMessage = BusinessReadAccessState.restrictedMessage
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard BusinessReadAccessState.isDenial(error) else { return false }
        recordAccessDenial()
        return true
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

@MainActor
@Observable
class CustomerDetail360ViewModel {
    private var readAccess = BusinessReadAccessState()
    var isAccessDenied: Bool { readAccess.isDenied }
    var accessGeneration: UInt64 { readAccess.generation }
    private(set) var receivables: [ReceivableRecord] = []
    private(set) var sales: [BusinessSale] = []
    private(set) var documents: [BusinessDocument] = []
    private(set) var primaryDocumentBySaleId: [String: BusinessDocument] = [:]
    private(set) var isLoading = false
    var errorMessage: String?
    var infoMessage: String?

    let organizationId: String
    let branchId: String
    let revisions: BusinessRevisions
    let customer: BusinessCustomer
    let effectivePermissions: Set<String>

    let salesHistoryRepository: SalesHistoryRepository
    let receivablesRepository: ReceivablesRepository
    let documentsRepository: BusinessDocumentsRepository
    private var lastLoadedAt: Date?
    private let isReadCurrent: () -> Bool
    private let onAccessDenied: (APIError) -> Void
    private(set) var hasCompletedRead = false

    init(
        organizationId: String,
        branchId: String,
        revisions: BusinessRevisions,
        customer: BusinessCustomer,
        effectivePermissions: Set<String>,
        salesHistoryRepository: SalesHistoryRepository,
        receivablesRepository: ReceivablesRepository,
        documentsRepository: BusinessDocumentsRepository,
        isReadCurrent: @escaping () -> Bool = { true },
        onAccessDenied: @escaping (APIError) -> Void = { _ in }
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.revisions = revisions
        self.customer = customer
        self.effectivePermissions = effectivePermissions
        self.salesHistoryRepository = salesHistoryRepository
        self.receivablesRepository = receivablesRepository
        self.documentsRepository = documentsRepository
        self.isReadCurrent = isReadCurrent
        self.onAccessDenied = onAccessDenied
    }

    var canViewSales: Bool {
        hasPermission([
            "business.sales.view",
            "sales.view",
            "business.sales.create",
            "sales.create"
        ])
    }

    var canViewReceivables: Bool {
        hasPermission([
            "business.receivables.view",
            "receivables.view",
            "business.receivables.collect",
            "receivables.collect",
            "business.receivables.create",
            "receivables.create"
        ])
    }

    var canViewDocuments: Bool {
        hasPermission([
            "documents.electronic_invoice.list",
            "documents.electronic_invoice.view",
            "business.documents.view",
            "documents.view"
        ])
    }

    var canCollectReceivables: Bool {
        !isAccessDenied && hasPermission([
            "business.receivables.collect",
            "receivables.collect",
            "business.payments.collect",
            "payments.collect"
        ])
    }

    var openReceivables: [ReceivableRecord] {
        receivables.filter { !$0.isSettled }
    }

    var settledReceivables: [ReceivableRecord] {
        receivables.filter(\.isSettled)
    }

    var hasOpenReceivables: Bool {
        !openReceivables.isEmpty
    }

    var hasSales: Bool {
        !sales.isEmpty
    }

    var customerPilotStatusText: String {
        if isAccessDenied { return "Acceso restringido" }
        if hasOpenReceivables {
            return "Cliente con deuda real: saldo pendiente y abonos deben revisarse desde Por cobrar."
        }

        if hasSales || !documents.isEmpty {
            return "Cliente registrado: ventas, cuentas por cobrar y comprobantes agrupados para seguimiento del negocio."
        }

        return "Cliente real: todavía sin movimiento histórico en esta sucursal."
    }

    var customerPilotStatusIcon: String {
        if hasOpenReceivables { return "person.crop.circle.badge.clock" }
        if hasSales || !documents.isEmpty { return "person.text.rectangle" }
        return "person.crop.circle.badge.questionmark"
    }

    var pendingBalanceDisplay: String {
        if isAccessDenied { return "Acceso restringido" }
        return moneyDisplay(decimal: openReceivables.reduce(Decimal.zero) { partial, receivable in
            partial + decimal(from: receivable.effectiveBalance.amount)
        })
    }

    var salesTotalDisplay: String {
        if isAccessDenied { return "Acceso restringido" }
        return moneyDisplay(decimal: sales.reduce(Decimal.zero) { partial, sale in
            partial + decimal(from: sale.totals.grandTotal.amount)
        })
    }

    var lastSaleDateText: String {
        if isAccessDenied { return "Acceso restringido" }
        guard let date = sales.compactMap(\.createdAt).max() else { return "Sin ventas" }
        return CustomerDetail360Formatters.dateAndTime.string(from: date)
    }

    var hasAnyData: Bool {
        !receivables.isEmpty || !sales.isEmpty || !documents.isEmpty
    }

    func loadIfNeeded() async {
        if let lastLoadedAt, Date().timeIntervalSince(lastLoadedAt) < 8, hasAnyData {
            return
        }
        await load(force: false)
    }

    func refresh() async {
        await load(force: true)
    }

    @discardableResult
    func applyReceivableUpdate(_ updated: ReceivableRecord, generation: UInt64? = nil) -> Bool {
        guard readAccess.acceptsUpdate(generation) else { return false }
        guard receivableMatchesCustomer(updated),
              !receivables.contains(where: { $0.id == updated.id && $0.saleId != updated.saleId }) else {
            recordAccessFailure(CustomerDetail360BindingError.unverifiedRelationship)
            return false
        }
        if let index = receivables.firstIndex(where: { $0.id == updated.id }) {
            receivables[index] = updated
        } else {
            receivables.insert(updated, at: 0)
        }
        receivables.sort(by: sortReceivables)
        return true
    }

    func makeCollectionViewModel(
        for receivable: ReceivableRecord,
        cashRepository: CashRepository
    ) -> ReceivableCollectionViewModel {
        let generation = accessGeneration
        return ReceivableCollectionViewModel(
            organizationId: organizationId,
            branchId: branchId,
            receivable: receivable,
            effectivePermissions: effectivePermissions,
            cashRepository: cashRepository,
            receivablesRepository: receivablesRepository,
            onAccessDenied: { [weak self] error in
                guard let self, self.accessGeneration == generation else { return }
                self.recordAccessFailure(error)
            }
        )
    }

    func makeSaleDetailViewModel(
        for sale: BusinessSale,
        salesRepository: SalesRepository
    ) -> SaleDetailViewModel {
        SaleDetailViewModel(
            organizationId: organizationId,
            saleId: sale.id,
            revisions: revisions,
            initialSale: sale.replacingElectronicDocument(primaryDocumentBySaleId[sale.id]),
            effectivePermissions: effectivePermissions,
            salesRepository: salesRepository
        )
    }

    private func load(force: Bool) async {
        guard !isLoading, !Task.isCancelled, isReadCurrent() else { return }
        hasCompletedRead = false

        guard !branchId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Falta sucursal activa. Actualiza el contexto."
            return
        }

        guard isUsableIdentifier(organizationId), isUsableIdentifier(branchId),
              isUsableIdentifier(customer.id) else {
            recordAccessFailure(CustomerDetail360BindingError.unverifiedRelationship)
            return
        }

        isLoading = true
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer {
            isLoading = false
        }

        do {
            let loadedReceivables = try await loadReceivables()
            guard !Task.isCancelled, isReadCurrent(), readAccess.isCurrent(generation) else { return }
            let loadedSales = try await loadSales(linkedReceivables: loadedReceivables)
            guard !Task.isCancelled, isReadCurrent(), readAccess.isCurrent(generation) else { return }
            let hydration = try await hydrateDocuments(for: loadedSales)
            guard !Task.isCancelled, isReadCurrent(), readAccess.isCurrent(generation) else { return }
            // A refresh that performed no authorized read cannot lift a prior denial.
            guard !isAccessDenied || canViewReceivables || canViewSales else { return }
            guard readAccess.acceptRead(generation) else { return }
            lastLoadedAt = Date()
            hasCompletedRead = true

            receivables = loadedReceivables.sorted(by: sortReceivables)
            sales = hydration.sales.sorted(by: sortSales)
            documents = hydration.documents
            primaryDocumentBySaleId = hydration.documentsBySaleId

            if !hasAnyData {
                infoMessage = "Este cliente todavía no tiene ventas, cuentas por cobrar ni comprobantes en Nexo."
            }
        } catch {
            guard !Task.isCancelled, isReadCurrent(), readAccess.isCurrent(generation) else { return }
            if !recordAccessFailure(error) {
                errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription
            }
        }
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        let bindingFailed = error is CustomerDetail360BindingError
        guard bindingFailed || BusinessReadAccessState.isDenial(error) else { return false }
        readAccess.deny()
        hasCompletedRead = false
        receivables = []
        sales = []
        documents = []
        primaryDocumentBySaleId = [:]
        lastLoadedAt = nil
        infoMessage = nil
        errorMessage = bindingFailed
            ? "No se pudo verificar la relación de estos datos con el cliente. Actualiza para volver a consultar."
            : BusinessReadAccessState.restrictedMessage
        if let apiError = error as? APIError, BusinessReadAccessState.isDenial(error), isReadCurrent() {
            onAccessDenied(apiError)
        }
        return true
    }

    private func loadReceivables() async throws -> [ReceivableRecord] {
        guard canViewReceivables else { return [] }

        try ensureCurrentRead()
        let response = try await receivablesRepository.list(
            organizationId: organizationId,
            customerId: customer.id,
            status: "open,partially_paid,partially_collected,overdue,paid,collected,closed,settled",
            limit: 100
        )

        try ensureCurrentRead()
        // This endpoint is organization/customer scoped; it can include other branches.
        guard response.receivables.allSatisfy(receivableMatchesCustomer) else {
            throw CustomerDetail360BindingError.unverifiedRelationship
        }
        return response.receivables
    }

    private func loadSales(linkedReceivables: [ReceivableRecord]) async throws -> [BusinessSale] {
        guard canViewSales else { return [] }

        var seen: [String: BusinessSale] = [:]
        var customerBindings: [String: Bool] = [:]
        let receivableSaleIds = Set(linkedReceivables.map(\.saleId))
        let candidates = saleSearchCandidates()

        for query in candidates {
            try ensureCurrentRead()
            let response = try await salesHistoryRepository.searchSales(
                organizationId: organizationId,
                request: SalesHistorySearchRequest(
                    branchId: branchId,
                    query: query,
                    status: .all,
                    date: nil,
                    limit: 50
                )
            )

            try ensureCurrentRead()
            for sale in response.sales {
                guard isUsableIdentifier(sale.id), sale.branchId == branchId,
                      optionalScopeMatches(sale.organizationId, expected: organizationId) else {
                    throw CustomerDetail360BindingError.unverifiedRelationship
                }
                // Search is discovery: a name or tax number cannot establish ownership.
                let matches = saleMatchesCustomer(sale)
                guard customerBindings[sale.id] == nil || customerBindings[sale.id] == matches,
                      matches || !receivableSaleIds.contains(sale.id) else {
                    throw CustomerDetail360BindingError.unverifiedRelationship
                }
                customerBindings[sale.id] = matches
                guard matches else { continue }
                if let embedded = sale.primaryElectronicDocument {
                    try validateDocument(embedded, for: sale)
                }
                seen[sale.id] = sale
            }
        }

        return Array(seen.values)
    }

    private func hydrateDocuments(for inputSales: [BusinessSale]) async throws -> CustomerDocumentHydrationResult {
        guard canViewDocuments else {
            return CustomerDocumentHydrationResult(sales: inputSales, documents: [], documentsBySaleId: [:])
        }

        var documentsBySaleId: [String: BusinessDocument] = [:]
        var allDocuments: [BusinessDocument] = []
        var documentOwners: [String: String] = [:]

        for sale in inputSales {
            try ensureCurrentRead()
            var candidates = [sale.primaryElectronicDocument].compactMap { $0 }

            do {
                let response = try await documentsRepository.list(
                    organizationId: organizationId,
                    saleId: sale.id
                )
                try ensureCurrentRead()
                candidates.append(contentsOf: response.documents)
            } catch {
                try ensureCurrentRead()
                if error is CancellationError || BusinessReadAccessState.isDenial(error) { throw error }
                // A transient document failure may retain the sale's existing document.
            }

            // Validate outside the transport catch, before merging or using fallback data.
            for document in candidates {
                try validateDocument(document, for: sale)
                for identifier in [document.id, document.documentId] {
                    guard documentOwners[identifier] == nil || documentOwners[identifier] == sale.id else {
                        throw CustomerDetail360BindingError.unverifiedRelationship
                    }
                    documentOwners[identifier] = sale.id
                }
            }
            let merged = BusinessDocument.mergeUniquePreferBest(candidates)
            allDocuments.append(contentsOf: merged)

            if let primary = BusinessDocument.bestElectronicInvoice(in: merged) {
                documentsBySaleId[sale.id] = primary
            }
        }

        let enrichedSales = inputSales.map { sale in
            sale.replacingElectronicDocument(documentsBySaleId[sale.id])
        }

        return CustomerDocumentHydrationResult(
            sales: enrichedSales,
            documents: BusinessDocument.mergeUniquePreferBest(allDocuments),
            documentsBySaleId: documentsBySaleId
        )
    }

    private func ensureCurrentRead() throws {
        guard !Task.isCancelled, isReadCurrent() else { throw CancellationError() }
    }

    private func saleSearchCandidates() -> [String] {
        [
            customer.id,
            customer.identificationNumber,
            customer.displayName,
            customer.email ?? "",
            customer.phone ?? ""
        ]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .reduce(into: [String]()) { result, value in
                if !result.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) {
                    result.append(value)
                }
            }
    }

    private func saleMatchesCustomer(_ sale: BusinessSale) -> Bool {
        customerIdentifiersMatch([sale.customerId, sale.customer?.id, sale.receivableCustomerId])
    }

    private func receivableMatchesCustomer(_ receivable: ReceivableRecord) -> Bool {
        isUsableIdentifier(receivable.id) && isUsableIdentifier(receivable.saleId)
            && customerIdentifiersMatch([receivable.customerId, receivable.customerSnapshot?.id])
    }

    private func customerIdentifiersMatch(_ identifiers: [String?]) -> Bool {
        let present = identifiers.compactMap { $0 }
        // Opaque identifiers are exact and case-sensitive. A blank explicit ID is invalid.
        return isUsableIdentifier(customer.id) && !present.isEmpty
            && present.allSatisfy { $0 == customer.id }
    }

    private func isUsableIdentifier(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && value == trimmed
    }

    private func optionalScopeMatches(_ value: String?, expected: String) -> Bool {
        // Legacy DTOs can omit this field; the existing request still carries its scope.
        guard let value else { return true }
        return value == expected
    }

    private func validateDocument(_ document: BusinessDocument, for sale: BusinessSale) throws {
        guard isUsableIdentifier(document.id), isUsableIdentifier(document.documentId),
              document.saleId == sale.id,
              optionalScopeMatches(document.organizationId, expected: organizationId),
              optionalScopeMatches(document.branchId, expected: branchId) else {
            throw CustomerDetail360BindingError.unverifiedRelationship
        }
    }

    private func sortSales(_ lhs: BusinessSale, _ rhs: BusinessSale) -> Bool {
        switch (lhs.createdAt, rhs.createdAt) {
        case let (lhs?, rhs?):
            return lhs > rhs
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            return lhs.displayNumber.localizedCaseInsensitiveCompare(rhs.displayNumber) == .orderedAscending
        }
    }

    private func sortReceivables(_ lhs: ReceivableRecord, _ rhs: ReceivableRecord) -> Bool {
        if lhs.isSettled != rhs.isSettled { return !lhs.isSettled }

        switch (lhs.dueDate, rhs.dueDate) {
        case let (lhs?, rhs?):
            return lhs < rhs
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            return (lhs.createdAt ?? .distantPast) > (rhs.createdAt ?? .distantPast)
        }
    }

    private func hasPermission(_ candidates: [String]) -> Bool {
        effectivePermissions.contains("*")
            || effectivePermissions.contains("business.full_access")
            || candidates.contains { effectivePermissions.contains($0) }
    }

    private func decimal(from amount: String) -> Decimal {
        Decimal(
            string: amount.replacingOccurrences(of: ",", with: "."),
            locale: Locale(identifier: "en_US_POSIX")
        ) ?? .zero
    }

    private func moneyDisplay(decimal: Decimal) -> String {
        let number = NSDecimalNumber(decimal: decimal)

        let formatted = CustomerDetail360Formatters.money.string(from: number)
            ?? number.stringValue

        let cleanAmount = formatted
            .replacingOccurrences(of: "US$", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "USD", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return "USD \(cleanAmount)"
    }
}

// A local relationship failure is distinct from an HTTP authorization denial.
private enum CustomerDetail360BindingError: Error {
    case unverifiedRelationship
}

private struct CustomerDocumentHydrationResult {
    let sales: [BusinessSale]
    let documents: [BusinessDocument]
    let documentsBySaleId: [String: BusinessDocument]
}

enum CustomerDetail360Formatters {
    static let dateOnly: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_EC")
        formatter.dateFormat = "d MMM yyyy"
        return formatter
    }()

    static let dateAndTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_EC")
        formatter.dateFormat = "d MMM yyyy, HH:mm"
        return formatter
    }()

    static let money: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter
    }()
}
