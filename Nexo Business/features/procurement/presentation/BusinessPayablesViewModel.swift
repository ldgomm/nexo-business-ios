//
//  BusinessPayablesViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 15/7/26.
//
import Foundation
import Observation

@MainActor
@Observable
final class BusinessPayableAccessScope {
    let organizationId: String
    private var state = BusinessReadAccessState()
    init(organizationId: String) { self.organizationId = organizationId }
    var generation: UInt64 { state.generation }
    var isDenied: Bool { state.isDenied }
    func deny() { state.deny() }
    func acceptRead(_ generation: UInt64) -> Bool { state.acceptRead(generation) }
    func accepts(_ generation: UInt64?) -> Bool {
        guard let generation else { return false }
        return state.acceptsUpdate(generation)
    }
}

struct BusinessPayablePresentation: Equatable, Identifiable, Sendable {
    let payable: BusinessProcurementPayableResponse
    let supplierName: String?
    let sourceDocumentNumber: String?

    var id: String { payable.id }

    var businessSupplierName: String {
        supplierName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .payableNilIfEmpty
            ?? "Proveedor no disponible"
    }

    var businessSourceDescription: String {
        sourceDocumentNumber?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .payableNilIfEmpty
            ?? payable.sourceType.businessPayableSourceName
    }
}

@MainActor
@Observable
class BusinessPayablesViewModel {
    enum StatusFilter: String, CaseIterable, Identifiable, Sendable {
        case all
        case outstanding
        case open
        case partiallyPaid
        case overdue
        case paid
        case cancelled

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "Todos"
            case .outstanding: return "Con saldo"
            case .open: return "Pendientes"
            case .partiallyPaid: return "Pago parcial"
            case .overdue: return "Vencidas"
            case .paid: return "Pagadas"
            case .cancelled: return "Canceladas"
            }
        }

        var apiValues: [BusinessPayableEffectiveStatus] {
            switch self {
            case .all: return []
            case .outstanding: return [.open, .partiallyPaid, .overdue]
            case .open: return [.open]
            case .partiallyPaid: return [.partiallyPaid]
            case .overdue: return [.overdue]
            case .paid: return [.paid]
            case .cancelled: return [.cancelled]
            }
        }
    }

    private var storedPayables: [BusinessPayablePresentation] = []
    private var storedHasMore = false
    private var storedNextCursor: String?
    private var storedSnapshotAsOf: String?
    private var storedInfoMessage: String?
    private var storedReferenceWarning: String?
    private var supplierNames: [String: String] = [:]
    private var sourceDocuments: [String: BusinessProcurementSupplierDocumentResponse] = [:]
    private var loading = false
    private var requestID: UUID?
    private var requestGeneration: UInt64?
    private var readGeneration: UInt64?
    var dueFrom = "" { didSet { if oldValue != dueFrom { conceal() } } }
    var dueTo = "" { didSet { if oldValue != dueTo { conceal() } } }
    var currency = "" { didSet { if oldValue != currency { conceal() } } }
    var asOf = "" { didSet { if oldValue != asOf { conceal() } } }
    var statusFilter: StatusFilter = .all { didSet { if oldValue != statusFilter { conceal() } } }
    var errorMessage: String?

    let organizationId: String
    let branchId: String?
    let supplierId: String?
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository
    let accessScope: BusinessPayableAccessScope
    let scopedReadBranchId: String?
    private var scopedVisible = false
    private var scopedContextAvailable = true
    var isScopedRead: Bool { scopedReadBranchId != nil }
    var canOpenDetail: Bool { !isScopedRead && hasLoaded }

    init(
        organizationId: String,
        branchId: String? = nil,
        supplierId: String? = nil,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        repository: BusinessProcurementRepository,
        accessScope: BusinessPayableAccessScope? = nil,
        scopedReadBranchId: String? = nil
    ) {
        self.scopedReadBranchId = scopedReadBranchId
        self.organizationId = organizationId
        self.branchId = branchId?.trimmingCharacters(in: .whitespacesAndNewlines).payableNilIfEmpty
        self.supplierId = supplierId?.trimmingCharacters(in: .whitespacesAndNewlines).payableNilIfEmpty
        self.accessPolicy = BusinessProcurementAccessPolicy(activeModules: activeModules, effectivePermissions: effectivePermissions)
        self.repository = repository
        self.accessScope = accessScope ?? BusinessPayableAccessScope(organizationId: organizationId)
    }

    var canView: Bool {
        if let scopedReadBranchId {
            return accessPolicy.isModuleActive && BusinessPayablesReadContract.identifier(scopedReadBranchId) &&
                scopedReadBranchId == branchId && repository is any BusinessPayablesScopedReadRepository
        }
        return accessPolicy.allows(BusinessProcurementPermission.payablesView)
    }
    var isAccessDenied: Bool {
        accessScope.organizationId != organizationId || accessScope.isDenied ||
        (readGeneration.map { $0 != accessScope.generation } ?? false)
    }
    var hasLoaded: Bool { canView && (!isScopedRead || (scopedVisible && scopedContextAvailable)) &&
        !isAccessDenied && accessScope.accepts(readGeneration) }
    var payables: [BusinessPayablePresentation] { hasLoaded ? storedPayables : [] }
    var hasMore: Bool { hasLoaded && storedHasMore }
    var nextCursor: String? { hasLoaded ? storedNextCursor : nil }
    var snapshotAsOf: String? { hasLoaded ? storedSnapshotAsOf : nil }
    var infoMessage: String? { hasLoaded ? storedInfoMessage : nil }
    var referenceWarning: String? { hasLoaded ? storedReferenceWarning : nil }
    var isLoading: Bool { loading && requestGeneration == accessScope.generation }
    var hasActiveFilters: Bool {
        !dueFrom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !dueTo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !asOf.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || statusFilter != .all
    }

    func conceal() {
        requestID = nil; readGeneration = nil; loading = false
        storedPayables = []; storedHasMore = false; storedNextCursor = nil; storedSnapshotAsOf = nil
        supplierNames = [:]; sourceDocuments = [:]
        storedInfoMessage = nil; storedReferenceWarning = nil; errorMessage = nil
    }
    func resumeScopedRead(contextAvailable: Bool) async {
        guard isScopedRead else { await loadIfNeeded(); return }
        scopedContextAvailable = contextAvailable; scopedVisible = contextAvailable
        conceal()
        if contextAvailable { await load(reset: true) }
    }
    func suspendScopedRead() {
        guard isScopedRead else { return }
        scopedVisible = false; conceal()
    }
    func loadIfNeeded() async { if !hasLoaded { await load(reset: true) } }
    func refresh() async { await load(reset: true) }
    func search() async { await load(reset: true) }
    func clearFilters() async {
        dueFrom = ""; dueTo = ""; currency = ""; asOf = ""; statusFilter = .all
        await load(reset: true)
    }
    func loadNextPageIfNeeded(currentPayable: BusinessPayablePresentation) async {
        guard hasLoaded, hasMore, nextCursor != nil, currentPayable.id == payables.last?.id else { return }
        await load(reset: false)
    }
    func replace(_ payable: BusinessProcurementPayableResponse) {
        // A child acknowledgement cannot establish membership in this filtered snapshot.
        guard hasLoaded, !isLoading else { return }
        conceal()
    }
    private func isCurrent(_ operation: UUID, _ generation: UInt64) -> Bool {
        requestID == operation && accessScope.generation == generation && !Task.isCancelled &&
            (!isScopedRead || (scopedVisible && scopedContextAvailable))
    }
    private func load(reset: Bool) async {
        guard !Task.isCancelled, !isScopedRead || (scopedVisible && scopedContextAvailable) else { return }
        if reset { conceal() } else { guard hasLoaded, !isLoading else { return } }
        guard validateAccess(), let filters = validatedFilters() else { return }
        let operation = UUID(); let generation = accessScope.generation
        let requestedAsOf = filters.asOf ?? (reset ? nil : storedSnapshotAsOf)
        requestID = operation; requestGeneration = generation; loading = true
        errorMessage = nil; storedInfoMessage = nil; storedReferenceWarning = nil
        defer { if requestID == operation { requestID = nil; loading = false } }
        do {
            let requestFilters = BusinessProcurementPayableFilters(
                branchId: branchId, supplierId: supplierId, settlementStatuses: [], effectiveStatuses: statusFilter.apiValues,
                dueFrom: filters.dueFrom, dueTo: filters.dueTo, currency: filters.currency,
                asOf: requestedAsOf, limit: 50, cursor: reset ? nil : storedNextCursor)
            let response: BusinessProcurementPayableListResponse
            if let scopedReadBranchId, let scoped = repository as? any BusinessPayablesScopedReadRepository {
                response = try await scoped.listScopedPayables(organizationId: organizationId, branchId: scopedReadBranchId, filters: requestFilters)
            } else {
                response = try await repository.listPayables(organizationId: organizationId, filters: requestFilters)
            }
            guard isCurrent(operation, generation) else { return }
            if let scopedReadBranchId, !BusinessPayablesReadContract.matches(response, organizationId: organizationId,
                    branchId: scopedReadBranchId, filters: requestFilters) {
                conceal(); errorMessage = "La respuesta no corresponde a la sucursal y los filtros solicitados."; return
            }
            guard Self.isValidDateOnly(response.asOf), requestedAsOf == nil || response.asOf == requestedAsOf,
                  response.payables.allSatisfy({ !$0.id.isEmpty && !$0.supplierId.isEmpty && matchesCurrentFilters($0) }) else {
                conceal(); errorMessage = "La respuesta no corresponde a los filtros o la fecha de corte actuales."; return
            }
            if isScopedRead && !reset && !Set(storedPayables.map(\.id)).isDisjoint(with: response.payables.map(\.id)) {
                conceal(); errorMessage = "La lista cambió durante la consulta. Actualiza para continuar."; return
            }
            var names = supplierNames
            var documents = sourceDocuments
            var attemptedSuppliers = Set<String>()
            var attemptedDocuments = Set<String>()
            var page: [BusinessPayablePresentation] = []
            var unavailable = false
            for payable in response.payables {
                guard isCurrent(operation, generation) else { return }
                if !isScopedRead, names[payable.supplierId] == nil,
                   accessPolicy.allows(BusinessProcurementPermission.suppliersView),
                   attemptedSuppliers.insert(payable.supplierId).inserted {
                    do {
                        let supplier = try await repository.getSupplier(organizationId: organizationId, supplierId: payable.supplierId)
                        guard isCurrent(operation, generation) else { return }
                        if supplier.data.id == payable.supplierId { names[payable.supplierId] = supplier.data.businessPayableSupplierName }
                    } catch {
                        guard isCurrent(operation, generation) else { return }
                        if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
                    }
                }
                if !isScopedRead, payable.sourceType.uppercased() == "SUPPLIER_DOCUMENT", documents[payable.sourceId] == nil,
                   accessPolicy.allows(BusinessProcurementPermission.supplierDocumentsView),
                   attemptedDocuments.insert(payable.sourceId).inserted {
                    do {
                        let document = try await repository.getSupplierDocument(organizationId: organizationId, documentId: payable.sourceId)
                        guard isCurrent(operation, generation) else { return }
                        if document.data.id == payable.sourceId { documents[payable.sourceId] = document.data }
                    } catch {
                        guard isCurrent(operation, generation) else { return }
                        if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
                    }
                }
                let document = documents[payable.sourceId].flatMap { payable.matchesSourceDocument($0) ? $0 : nil }
                let number = payable.sourceType.uppercased() == "SUPPLIER_DOCUMENT" ? document?.documentNumber : nil
                if names[payable.supplierId] == nil || (payable.sourceType.uppercased() == "SUPPLIER_DOCUMENT" && number == nil) { unavailable = true }
                page.append(BusinessPayablePresentation(payable: payable, supplierName: names[payable.supplierId], sourceDocumentNumber: number))
            }
            guard isCurrent(operation, generation), accessScope.acceptRead(generation) else { return }
            var known = Set(reset ? [] : storedPayables.map(\.id))
            if reset { storedPayables = [] }
            for row in page where known.insert(row.id).inserted { storedPayables.append(row) }
            supplierNames = names; sourceDocuments = documents
            storedNextCursor = response.nextCursor; storedHasMore = response.hasMore; storedSnapshotAsOf = response.asOf
            readGeneration = generation
            storedInfoMessage = storedPayables.isEmpty ? "No encontramos cuentas por pagar con estos filtros." : nil
            storedReferenceWarning = unavailable ? "Algunos nombres de proveedor o documentos de origen están protegidos o no disponibles. Los saldos recibidos del servidor siguen siendo consultables." : nil
        } catch {
            guard isCurrent(operation, generation) else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if error is CancellationError {
                conceal()
            } else {
                errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription
            }
        }
    }
    private func validateAccess() -> Bool {
        guard accessPolicy.isModuleActive else {
            errorMessage = "El módulo Compras no está activo para esta organización."; return false
        }
        guard canView else {
            errorMessage = "No tienes permiso para consultar cuentas por pagar."; return false
        }
        guard !organizationId.isEmpty, accessScope.organizationId == organizationId else {
            errorMessage = "Selecciona una organización válida."; return false
        }
        return true
    }

    private func validatedFilters() -> (
        dueFrom: String?,
        dueTo: String?,
        currency: String?,
        asOf: String?
    )? {
        let normalizedDueFrom = dueFrom
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .payableNilIfEmpty
        let normalizedDueTo = dueTo
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .payableNilIfEmpty
        let normalizedAsOf = asOf
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .payableNilIfEmpty
        let normalizedCurrency = currency
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .payableNilIfEmpty

        if let normalizedDueFrom, !Self.isValidDateOnly(normalizedDueFrom) {
            errorMessage = "La fecha inicial de vencimiento debe usar el formato AAAA-MM-DD."
            return nil
        }
        if let normalizedDueTo, !Self.isValidDateOnly(normalizedDueTo) {
            errorMessage = "La fecha final de vencimiento debe usar el formato AAAA-MM-DD."
            return nil
        }
        if let normalizedDueFrom, let normalizedDueTo,
           normalizedDueFrom > normalizedDueTo {
            errorMessage = "La fecha inicial de vencimiento no puede ser posterior a la final."
            return nil
        }
        if let normalizedAsOf, !Self.isValidDateOnly(normalizedAsOf) {
            errorMessage = "La fecha de corte debe usar el formato AAAA-MM-DD."
            return nil
        }
        if let normalizedCurrency,
           normalizedCurrency.range(
               of: "^[A-Z]{3}$",
               options: .regularExpression
           ) == nil {
            errorMessage = "La moneda debe usar un código de tres letras, por ejemplo USD."
            return nil
        }

        return (
            normalizedDueFrom,
            normalizedDueTo,
            normalizedCurrency,
            normalizedAsOf
        )
    }

    private static func isValidDateOnly(_ value: String) -> Bool {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: value) else { return false }
        return formatter.string(from: date) == value
    }

    private func matchesCurrentFilters(
        _ payable: BusinessProcurementPayableResponse
    ) -> Bool {
        if let branchId, payable.branchId != branchId { return false }
        if let supplierId, payable.supplierId != supplierId { return false }
        if !statusFilter.apiValues.isEmpty,
           !statusFilter.apiValues.contains(payable.effectiveStatus) {
            return false
        }

        let normalizedCurrency = currency
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .payableNilIfEmpty
        if let normalizedCurrency, payable.currency.uppercased() != normalizedCurrency {
            return false
        }

        let normalizedDueFrom = dueFrom
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .payableNilIfEmpty
        let normalizedDueTo = dueTo
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .payableNilIfEmpty
        if let normalizedDueFrom, payable.dueDate < normalizedDueFrom { return false }
        if let normalizedDueTo, payable.dueDate > normalizedDueTo { return false }
        return true
    }
}

@MainActor
@Observable
class BusinessPayableDetailViewModel {
    private let identity: BusinessProcurementPayableResponse
    private var storedPayable: BusinessProcurementPayableResponse?
    private var storedSupplierName: String?
    private var storedSourceDocument: BusinessProcurementSupplierDocumentResponse?
    private var storedReferenceWarning: String?
    private var readGeneration: UInt64?
    private var requestGeneration: UInt64?
    private var requestID: UUID?
    private var storedAuthorizationID: UUID?
    private var loading = false
    var errorMessage: String?
    let organizationId: String
    let asOf: String?
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository
    let accessScope: BusinessPayableAccessScope

    init(
        organizationId: String,
        asOf: String? = nil,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        payable: BusinessProcurementPayableResponse,
        supplierName: String? = nil,
        sourceDocumentNumber: String? = nil,
        repository: BusinessProcurementRepository,
        accessScope: BusinessPayableAccessScope? = nil
    ) {
        self.organizationId = organizationId
        self.asOf = asOf?.trimmingCharacters(in: .whitespacesAndNewlines).payableNilIfEmpty
        self.accessPolicy = BusinessProcurementAccessPolicy(activeModules: activeModules, effectivePermissions: effectivePermissions)
        self.identity = payable
        self.repository = repository
        self.accessScope = accessScope ?? BusinessPayableAccessScope(organizationId: organizationId)
    }
    var canView: Bool { accessPolicy.allows(BusinessProcurementPermission.payablesView) }
    var isAccessDenied: Bool {
        accessScope.organizationId != organizationId || accessScope.isDenied ||
        (readGeneration.map { $0 != accessScope.generation } ?? false)
    }
    var hasLoaded: Bool { canView && !isAccessDenied && storedPayable != nil && accessScope.accepts(readGeneration) }
    var authorizedPayable: BusinessProcurementPayableResponse? { hasLoaded ? storedPayable : nil }
    var payable: BusinessProcurementPayableResponse { authorizedPayable ?? .concealedPayable }
    var supplierName: String? { hasLoaded ? storedSupplierName : nil }
    var sourceDocument: BusinessProcurementSupplierDocumentResponse? { hasLoaded ? storedSourceDocument : nil }
    var referenceWarning: String? { hasLoaded ? storedReferenceWarning : nil }
    var authorizationID: UUID? { hasLoaded ? storedAuthorizationID : nil }
    var isLoading: Bool { loading && requestGeneration == accessScope.generation }
    var businessSupplierName: String { supplierName?.trimmingCharacters(in: .whitespacesAndNewlines).payableNilIfEmpty ?? "Proveedor no disponible" }
    var businessSourceDescription: String {
        guard hasLoaded else { return "Documento no disponible" }
        return sourceDocument?.documentNumber.trimmingCharacters(in: .whitespacesAndNewlines).payableNilIfEmpty ?? payable.sourceType.businessPayableSourceName
    }
    var canRecordPayment: Bool { hasLoaded && !isLoading && accessPolicy.canAllocate(payable.effectiveStatus) }
    func conceal() {
        storedPayable = nil; storedSupplierName = nil; storedSourceDocument = nil; storedReferenceWarning = nil
        readGeneration = nil; storedAuthorizationID = nil; requestID = nil; loading = false; errorMessage = nil
    }
    func loadIfNeeded() async { if !hasLoaded { await refresh() } }
    func replace(_ updatedPayable: BusinessProcurementPayableResponse) {
        guard hasLoaded, !isLoading, identity.matchesPayableIdentity(updatedPayable) else { return }
        // Payment callbacks do not authorize a possibly historical detail snapshot.
        conceal()
    }
    private func isCurrent(_ operation: UUID, _ generation: UInt64) -> Bool {
        requestID == operation && generation == accessScope.generation && !Task.isCancelled
    }
    func refresh() async {
        guard !Task.isCancelled else { return }
        conceal()
        guard accessPolicy.isModuleActive else {
            errorMessage = "El módulo Compras no está activo para esta organización."; return
        }
        guard canView else { errorMessage = "No tienes permiso para consultar esta cuenta por pagar."; return }
        guard !organizationId.isEmpty, accessScope.organizationId == organizationId, !identity.id.isEmpty else {
            errorMessage = "Selecciona una organización válida."; return
        }
        if let asOf, !Self.isValidDateOnly(asOf) { errorMessage = "La fecha de corte debe usar el formato AAAA-MM-DD."; return }
        let operation = UUID(); let generation = accessScope.generation
        requestID = operation; requestGeneration = generation; loading = true
        defer { if requestID == operation { requestID = nil; loading = false } }
        do {
            let response = try await repository.getPayable(organizationId: organizationId, payableId: identity.id, asOf: asOf)
            guard isCurrent(operation, generation) else { return }
            guard identity.matchesPayableIdentity(response.data) else {
                errorMessage = "La respuesta no corresponde a esta cuenta por pagar."; return
            }
            var name: String?
            var document: BusinessProcurementSupplierDocumentResponse?
            if accessPolicy.allows(BusinessProcurementPermission.suppliersView) {
                do {
                    let supplier = try await repository.getSupplier(organizationId: organizationId, supplierId: response.data.supplierId)
                    guard isCurrent(operation, generation) else { return }
                    if supplier.data.id == response.data.supplierId { name = supplier.data.businessPayableSupplierName }
                } catch {
                    guard isCurrent(operation, generation) else { return }
                    if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
                }
            }
            if response.data.sourceType.uppercased() == "SUPPLIER_DOCUMENT",
               accessPolicy.allows(BusinessProcurementPermission.supplierDocumentsView) {
                do {
                    let source = try await repository.getSupplierDocument(organizationId: organizationId, documentId: response.data.sourceId)
                    guard isCurrent(operation, generation) else { return }
                    if response.data.matchesSourceDocument(source.data) { document = source.data }
                } catch {
                    guard isCurrent(operation, generation) else { return }
                    if BusinessReadAccessState.isDenial(error) || error is CancellationError { throw error }
                }
            }
            guard isCurrent(operation, generation), accessScope.acceptRead(generation) else { return }
            storedPayable = response.data; storedSupplierName = name; storedSourceDocument = document
            readGeneration = generation; storedAuthorizationID = UUID()
            if name == nil || (response.data.sourceType.uppercased() == "SUPPLIER_DOCUMENT" && document == nil) {
                storedReferenceWarning = "Alguna referencia está protegida o no disponible. Los importes, el estado y el saldo siguen siendo la respuesta autoritativa del servidor."
            }
        } catch {
            guard isCurrent(operation, generation) else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if error is CancellationError {
                conceal()
            } else { errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription }
        }
    }
    private static func isValidDateOnly(_ value: String) -> Bool {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: value) else { return false }
        return formatter.string(from: date) == value
    }
}

enum BusinessSupplierPaymentMethod: String, CaseIterable, Identifiable, Sendable {
    case cash = "CASH"
    case bankTransfer = "BANK_TRANSFER"
    case card = "CARD"
    case check = "CHECK"
    case other = "OTHER"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cash: return "Efectivo"
        case .bankTransfer: return "Transferencia bancaria"
        case .card: return "Tarjeta"
        case .check: return "Cheque"
        case .other: return "Otro"
        }
    }

    var requiresReference: Bool {
        self != .cash
    }
}

struct BusinessSupplierPaymentRecordResult: Equatable, Sendable {
    let payment: BusinessProcurementSupplierPaymentResponse
    let updatedPayable: BusinessProcurementPayableResponse?
}

@MainActor
@Observable
class BusinessSupplierPaymentFormViewModel {
    private var storedPaymentDate: String
    private var storedAmount: String
    private var storedMethod: BusinessSupplierPaymentMethod = .bankTransfer
    private var storedReference = ""
    private var storedNotes = ""
    private let identity: BusinessProcurementPayableResponse
    private let initialSupplierName: String
    private var paymentAcknowledged = false
    private var storedRecordedPayment: BusinessProcurementSupplierPaymentResponse?
    private var storedUpdatedPayable: BusinessProcurementPayableResponse?
    private var storedInfoMessage: String?
    private var recording = false
    private var retired = false
    private var requestID: UUID?
    private let initialGeneration: UInt64
    private let originAuthorization: (() -> Bool)?
    var errorMessage: String?
    let organizationId: String
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository
    let accessScope: BusinessPayableAccessScope
    private let idempotencyKey: IdempotencyKey

    init(
        organizationId: String,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        payable: BusinessProcurementPayableResponse,
        supplierName: String,
        repository: BusinessProcurementRepository,
        paymentDate: String? = nil,
        idempotencyKey: IdempotencyKey? = nil,
        accessScope: BusinessPayableAccessScope? = nil,
        originAuthorization: (() -> Bool)? = nil
    ) {
        self.organizationId = organizationId; self.identity = payable; self.initialSupplierName = supplierName
        self.accessPolicy = BusinessProcurementAccessPolicy(activeModules: activeModules, effectivePermissions: effectivePermissions)
        self.repository = repository; self.idempotencyKey = idempotencyKey ?? .generate(prefix: "supplier-payment-record")
        let scope = accessScope ?? BusinessPayableAccessScope(organizationId: organizationId)
        self.accessScope = scope; self.initialGeneration = scope.generation; self.originAuthorization = originAuthorization
        self.storedPaymentDate = paymentDate ?? Self.todayDateOnly(); self.storedAmount = payable.balance.amount
    }
    var isFormCurrent: Bool {
        !retired && !organizationId.isEmpty && accessScope.organizationId == organizationId &&
        accessScope.accepts(initialGeneration) && (originAuthorization?() ?? true)
    }
    var canDisplayForm: Bool { isFormCurrent && accessPolicy.isModuleActive && accessPolicy.allows(BusinessProcurementPermission.payablesView) && accessPolicy.canRecordSupplierPayment }
    var isRecording: Bool { recording && isFormCurrent }
    var payable: BusinessProcurementPayableResponse { canDisplayForm ? identity : .concealedPayable }
    var supplierName: String { canDisplayForm ? initialSupplierName : "" }
    var recordedPayment: BusinessProcurementSupplierPaymentResponse? { canDisplayForm ? storedRecordedPayment : nil }
    var updatedPayable: BusinessProcurementPayableResponse? { canDisplayForm ? storedUpdatedPayable : nil }
    var infoMessage: String? { canDisplayForm ? storedInfoMessage : nil }
    var paymentDate: String {
        get { canDisplayForm ? storedPaymentDate : "" }
        set { if canDisplayForm && !recording && !paymentAcknowledged { storedPaymentDate = newValue } }
    }
    var amount: String {
        get { canDisplayForm ? storedAmount : "" }
        set { if canDisplayForm && !recording && !paymentAcknowledged { storedAmount = newValue } }
    }
    var method: BusinessSupplierPaymentMethod {
        get { canDisplayForm ? storedMethod : .cash }
        set { if canDisplayForm && !recording && !paymentAcknowledged { storedMethod = newValue } }
    }
    var reference: String {
        get { canDisplayForm ? storedReference : "" }
        set { if canDisplayForm && !recording && !paymentAcknowledged { storedReference = newValue } }
    }
    var notes: String {
        get { canDisplayForm ? storedNotes : "" }
        set { if canDisplayForm && !recording && !paymentAcknowledged { storedNotes = newValue } }
    }
    func concealDraft() {
        retired = true; requestID = nil; recording = false
        storedPaymentDate = ""; storedAmount = ""; storedReference = ""; storedNotes = ""
        storedRecordedPayment = nil; storedUpdatedPayable = nil; storedInfoMessage = nil; errorMessage = nil
    }
    private func deny() {
        accessScope.deny(); concealDraft(); errorMessage = BusinessReadAccessState.restrictedMessage
    }
    private func isCurrent(_ operation: UUID) -> Bool { requestID == operation && isFormCurrent && !Task.isCancelled }
    var canRecord: Bool { !recording && !paymentAcknowledged && accessValidationMessage == nil && inputValidationMessage == nil }
    var accessValidationMessage: String? {
        guard accessPolicy.isModuleActive else {
            return "El módulo Compras no está activo para esta organización."
        }
        guard accessPolicy.allows(BusinessProcurementPermission.payablesView) else {
            return "No tienes permiso para consultar esta cuenta por pagar."
        }
        guard accessPolicy.canRecordSupplierPayment else {
            return "No tienes permiso para registrar pagos a proveedores."
        }
        guard isFormCurrent else { return "Actualiza la cuenta por pagar y abre un formulario nuevo." }
        guard accessPolicy.canAllocate(payable.effectiveStatus) else {
            return "Esta cuenta ya no admite pagos según su estado actual."
        }
        return nil
    }

    var inputValidationMessage: String? {
        guard Self.isValidDateOnly(normalized(paymentDate)) else {
            return "La fecha del pago debe usar el formato AAAA-MM-DD."
        }
        guard let paymentAmount = decimal(amount), paymentAmount > .zero else {
            return "El importe del pago debe ser mayor que cero."
        }
        guard let availableBalance = decimal(payable.balance.amount),
              availableBalance > .zero else {
            return "El servidor no informa un saldo disponible para pagar."
        }
        guard paymentAmount <= availableBalance else {
            return "El importe no puede superar el saldo pendiente informado por el servidor."
        }
        if method.requiresReference, optional(reference) == nil {
            return "Ingresa una referencia para este método de pago."
        }
        return nil
    }

    func recordPayment() async -> BusinessSupplierPaymentRecordResult? {
        guard !Task.isCancelled, !recording, !paymentAcknowledged else { return nil }
        if let message = accessValidationMessage { errorMessage = message; return nil }
        if let message = inputValidationMessage { errorMessage = message; return nil }
        let request = makeRequest()
        let operation = UUID(); requestID = operation; recording = true
        errorMessage = nil; storedInfoMessage = nil
        defer {
            if requestID == operation {
                if Task.isCancelled { concealDraft() }
                else { requestID = nil; recording = false }
            }
        }
        do {
            let response = try await repository.recordSupplierPayment(organizationId: organizationId, idempotencyKey: idempotencyKey, request: request)
            guard isCurrent(operation) else { return nil }
            // Acknowledged writes must never be automatically repeated after a failed balance read.
            paymentAcknowledged = true
            guard matchesPayment(response.data, request: request) else {
                concealDraft(); errorMessage = "La respuesta del pago no corresponde a esta cuenta. Actualiza antes de continuar."; return nil
            }
            do {
                let current = try await repository.getPayable(organizationId: organizationId, payableId: identity.id, asOf: nil)
                guard isCurrent(operation) else { return nil }
                guard identity.matchesPayableIdentity(current.data) else {
                    concealDraft(); errorMessage = "La respuesta no corresponde a esta cuenta por pagar. Actualiza antes de continuar."; return nil
                }
                storedUpdatedPayable = current.data
                storedInfoMessage = response.meta.idempotencyReplayed == true
                    ? "Pago recuperado de un intento anterior; saldo actualizado desde el servidor."
                    : "Pago registrado y saldo actualizado desde el servidor."
            } catch {
                guard isCurrent(operation) else { return nil }
                if BusinessReadAccessState.isDenial(error) { deny(); return nil }
                if error is CancellationError { concealDraft(); return nil }
                storedUpdatedPayable = nil
                storedInfoMessage = "El pago quedó registrado, pero el saldo debe actualizarse nuevamente desde el servidor."
            }
            guard isCurrent(operation) else { return nil }
            storedRecordedPayment = response.data
            return BusinessSupplierPaymentRecordResult(payment: response.data, updatedPayable: storedUpdatedPayable)
        } catch {
            guard isCurrent(operation) else { return nil }
            if BusinessReadAccessState.isDenial(error) { deny() }
            else if error is CancellationError { concealDraft() }
            else if let error = error as? APIError { errorMessage = supplierPaymentErrorMessage(error) }
            else { errorMessage = error.localizedDescription }
            return nil
        }
    }
    private func matchesPayment(_ payment: BusinessProcurementSupplierPaymentResponse, request: BusinessProcurementSupplierPaymentCreateRequest) -> Bool {
        guard !payment.id.isEmpty, payment.branchId == identity.branchId, payment.supplierId == identity.supplierId,
              payment.currency.uppercased() == identity.currency.uppercased(), payment.amount.currency.uppercased() == identity.currency.uppercased(),
              decimal(payment.amount.amount) == decimal(request.amount), payment.allocations.count == 1,
              let allocation = payment.allocations.first, allocation.payableId == identity.id,
              allocation.amount.currency.uppercased() == identity.currency.uppercased(), decimal(allocation.amount.amount) == decimal(request.amount),
              allocation.payableBalanceBefore.currency.uppercased() == identity.currency.uppercased(),
              allocation.payableBalanceAfter.currency.uppercased() == identity.currency.uppercased() else { return false }
        return true
    }
    private func makeRequest() -> BusinessProcurementSupplierPaymentCreateRequest {
        let normalizedAmount = normalizedDecimal(amount)
        return BusinessProcurementSupplierPaymentCreateRequest(
            branchId: optional(payable.branchId),
            supplierId: payable.supplierId,
            paymentDate: normalized(paymentDate),
            currency: payable.currency.uppercased(),
            amount: normalizedAmount,
            method: method.rawValue,
            reference: optional(reference),
            allocations: [
                BusinessProcurementSupplierPaymentAllocationRequest(
                    payableId: payable.id,
                    amount: normalizedAmount
                ),
            ],
            attachmentIds: [],
            notes: optional(notes)
        )
    }

    private func supplierPaymentErrorMessage(_ error: APIError) -> String {
        let code = error.code?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch code {
        case "procurement_state_conflict",
             "procurement_payment_over_allocation",
             "procurement_allocation_exceeds_payable_balance",
             "procurement_insufficient_payable_balance":
            return "El saldo o estado cambió en el servidor. Cierra el formulario, actualiza la cuenta e inténtalo nuevamente."
        case "procurement_currency_mismatch":
            return "La moneda del pago no coincide con la cuenta por pagar."
        case "step_up_required", "reauthentication_required", "insufficient_authentication":
            return "La sesión necesita confirmación adicional para registrar este pago. Vuelve a autenticarte e inténtalo nuevamente."
        default:
            return error.userMessage
        }
    }

    private func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalizedDecimal(_ value: String) -> String {
        normalized(value).replacingOccurrences(of: ",", with: ".")
    }

    private func decimal(_ value: String) -> Decimal? {
        Decimal(
            string: normalizedDecimal(value),
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    private func optional(_ value: String) -> String? {
        normalized(value).payableNilIfEmpty
    }

    private static func todayDateOnly() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private static func isValidDateOnly(_ value: String) -> Bool {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let date = formatter.date(from: value) else { return false }
        return formatter.string(from: date) == value
    }
}

private extension BusinessProcurementPayableResponse {
    static var concealedPayable: Self {
        Self(id: "", branchId: "", supplierId: "", sourceType: "", sourceId: "", currency: "",
             originalAmount: .init(amount: "", currency: ""), paidAmount: .init(amount: "", currency: ""), balance: .init(amount: "", currency: ""),
             dueDate: "", settlementStatus: "", effectiveStatus: .cancelled, allocationIds: [],
             createdAt: "", createdBy: "", updatedAt: "", updatedBy: "", version: 0)
    }
    func matchesPayableIdentity(_ other: Self) -> Bool {
        !id.isEmpty && other.id == id && other.branchId == branchId && other.supplierId == supplierId &&
        other.sourceType == sourceType && other.sourceId == sourceId && other.currency.uppercased() == currency.uppercased()
    }
    func matchesSourceDocument(_ document: BusinessProcurementSupplierDocumentResponse) -> Bool {
        sourceType.uppercased() == "SUPPLIER_DOCUMENT" && document.id == sourceId && document.branchId == branchId &&
        document.supplierId == supplierId && document.currency.uppercased() == currency.uppercased() &&
        (document.payableId == nil || document.payableId == id)
    }
}

extension BusinessPayableEffectiveStatus {
    var businessPayableDisplayName: String {
        switch self {
        case .open: return "Pendiente"
        case .partiallyPaid: return "Pago parcial"
        case .paid: return "Pagada"
        case .overdue: return "Vencida"
        case .cancelled: return "Cancelada"
        }
    }

    var businessPayableExplanation: String {
        switch self {
        case .open:
            return "El servidor informa un saldo pendiente."
        case .partiallyPaid:
            return "El servidor informa pagos aplicados y un saldo todavía pendiente."
        case .paid:
            return "El servidor informa que el saldo está completamente pagado."
        case .overdue:
            return "El servidor evalúa esta obligación como vencida para la fecha de corte."
        case .cancelled:
            return "El servidor informa que esta obligación está cancelada."
        }
    }
}

extension BusinessProcurementPayableResponse {
    var businessAllocationCountText: String {
        allocationIds.count == 1
            ? "1 aplicación de pago"
            : "\(allocationIds.count) aplicaciones de pago"
    }

    var businessSettlementStatusName: String {
        switch settlementStatus.uppercased() {
        case "OPEN": return "Pendiente"
        case "PARTIALLY_PAID": return "Pago parcial"
        case "PAID": return "Pagada"
        case "CANCELLED": return "Cancelada"
        default:
            return settlementStatus
                .replacingOccurrences(of: "_", with: " ")
                .lowercased()
                .localizedCapitalized
        }
    }
}

private extension BusinessProcurementSupplierResponse {
    var businessPayableSupplierName: String {
        tradeName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .payableNilIfEmpty
            ?? legalName
    }
}

private extension String {
    var payableNilIfEmpty: String? {
        isEmpty ? nil : self
    }

    var businessPayableSourceName: String {
        switch uppercased() {
        case "SUPPLIER_DOCUMENT": return "Documento de proveedor"
        case "OPENING_BALANCE": return "Saldo inicial"
        case "ADJUSTMENT": return "Ajuste operativo"
        default:
            return replacingOccurrences(of: "_", with: " ")
                .lowercased()
                .localizedCapitalized
        }
    }
}
