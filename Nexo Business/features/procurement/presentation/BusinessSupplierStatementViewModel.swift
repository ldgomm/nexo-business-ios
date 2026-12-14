//
//  BusinessSupplierStatementViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 15/7/26.
//
import Foundation
import Observation

@MainActor
@Observable
class BusinessSupplierStatementViewModel {
    private var stored_lines: [BusinessProcurementSupplierStatementLineResponse] = []
    private var stored_openingBalance: BusinessProcurementMoneyResponse?
    private var stored_closingBalance: BusinessProcurementMoneyResponse?
    private var stored_statementCurrency: String?
    private var stored_statementFrom: String?
    private var stored_statementTo: String?
    private var stored_statementAsOf: String?
    private var loading = false
    private var readOperationGeneration: UInt64?
    var isLoading: Bool { loading && readOperationGeneration == accessScope.generation }
    private var exportingCSV = false
    private var downloadOperationGeneration: UInt64?
    var isExportingCSV: Bool { exportingCSV && downloadOperationGeneration == accessScope.generation }
    private var stored_downloadedCSVFile: BusinessProcurementDownloadedFile?
    private(set) var lastFailureWasExport = false
    private var stored_hasMore = false
    private var stored_nextCursor: String?
    private var stored_hasLoaded = false

    var currency: String {
        didSet { invalidateDownloadedCSVIfChanged(from: oldValue, to: currency) }
    }
    var from = "" {
        didSet { invalidateDownloadedCSVIfChanged(from: oldValue, to: from) }
    }
    var to = "" {
        didSet { invalidateDownloadedCSVIfChanged(from: oldValue, to: to) }
    }
    var asOf = "" {
        didSet { invalidateDownloadedCSVIfChanged(from: oldValue, to: asOf) }
    }
    var errorMessage: String?
    private var message: String?
    var infoMessage: String? {
        get { isAccessDenied ? nil : message }
        set { message = newValue }
    }

    let organizationId: String
    let branchId: String?
    let supplierId: String
    private let initialSupplierName: String?
    private let initialNameGeneration: UInt64
    var supplierName: String? { hasLoaded && initialNameGeneration == accessScope.generation ? initialSupplierName : nil }
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository

    let accessScope: BusinessSupplierAccessScope
    private var contextGeneration: UInt64
    private var readGeneration: UInt64?
    private var downloadGeneration: UInt64?
    private var readRequest: UUID?
    private var downloadRequest: UUID?
    private var loadedFilters: BusinessProcurementSupplierStatementFilters?
    var isAccessDenied: Bool { accessScope.organizationId != organizationId || accessScope.isDenied || contextGeneration != accessScope.generation }
    var hasLoaded: Bool { stored_hasLoaded && !isAccessDenied && accessScope.accepts(readGeneration) }
    var lines: [BusinessProcurementSupplierStatementLineResponse] { hasLoaded ? stored_lines : [] }
    var openingBalance: BusinessProcurementMoneyResponse? { hasLoaded ? stored_openingBalance : nil }
    var closingBalance: BusinessProcurementMoneyResponse? { hasLoaded ? stored_closingBalance : nil }
    var statementCurrency: String? { hasLoaded ? stored_statementCurrency : nil }
    var statementFrom: String? { hasLoaded ? stored_statementFrom : nil }
    var statementTo: String? { hasLoaded ? stored_statementTo : nil }
    var statementAsOf: String? { hasLoaded ? stored_statementAsOf : nil }
    var hasMore: Bool { hasLoaded && stored_hasMore }
    var nextCursor: String? { hasLoaded ? stored_nextCursor : nil }
    var downloadedCSVFile: BusinessProcurementDownloadedFile? {
        !isAccessDenied && accessScope.accepts(downloadGeneration) ? stored_downloadedCSVFile : nil
    }
    func conceal() {
        readRequest = nil; readGeneration = nil; loadedFilters = nil
        stored_lines = []; stored_openingBalance = nil; stored_closingBalance = nil
        stored_statementCurrency = nil; stored_statementFrom = nil; stored_statementTo = nil; stored_statementAsOf = nil
        stored_nextCursor = nil; stored_hasMore = false; stored_hasLoaded = false
        loading = false; errorMessage = nil; infoMessage = nil; invalidateDownloadedCSV()
    }
    private let defaultCurrency: String

    init(
        organizationId: String,
        branchId: String? = nil,
        supplierId: String,
        supplierName: String? = nil,
        currency: String = "USD",
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        repository: BusinessProcurementRepository,
        accessScope: BusinessSupplierAccessScope? = nil
    ) {
        let resolvedAccess = accessScope ?? BusinessSupplierAccessScope(organizationId: organizationId)
        self.accessScope = resolvedAccess
        self.contextGeneration = resolvedAccess.generation
        self.initialNameGeneration = resolvedAccess.generation
        self.organizationId = organizationId
        self.branchId = branchId?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierStatementNilIfEmpty
        self.supplierId = supplierId
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.initialSupplierName = supplierName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierStatementNilIfEmpty
        let normalisedCurrency = currency
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        self.defaultCurrency = normalisedCurrency.isEmpty ? "USD" : normalisedCurrency
        self.currency = normalisedCurrency.isEmpty ? "USD" : normalisedCurrency
        self.accessPolicy = BusinessProcurementAccessPolicy(
            activeModules: activeModules,
            effectivePermissions: effectivePermissions
        )
        self.repository = repository
    }

    var canView: Bool {
        accessPolicy.allows(BusinessProcurementPermission.supplierStatementsView)
    }

    var canExportCSV: Bool {
        canView && accessPolicy.allows(
            BusinessProcurementPermission.supplierStatementsExport
        )
    }

    var businessSupplierName: String {
        supplierName ?? "Proveedor seleccionado"
    }

    var hasActiveFilters: Bool {
        !from.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !to.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !asOf.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() != defaultCurrency
    }

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await load(reset: true)
    }

    func refresh() async {
        invalidateDownloadedCSV()
        await load(reset: true)
    }

    func search() async {
        invalidateDownloadedCSV()
        await load(reset: true)
    }

    func clearFilters() async {
        invalidateDownloadedCSV()
        currency = defaultCurrency
        from = ""
        to = ""
        asOf = ""
        await load(reset: true)
    }

    func loadNextPageIfNeeded(
        currentLine: BusinessProcurementSupplierStatementLineResponse
    ) async {
        guard hasLoaded, currentLine.id == lines.last?.id else { return }
        guard stored_hasLoaded, stored_hasMore, stored_nextCursor != nil else { return }
        await load(reset: false)
    }

    func retryLastFailure() async {
        if isAccessDenied { await refresh() } else if lastFailureWasExport {
            await exportCSV()
        } else {
            await refresh()
        }
    }

    func exportCSV() async {
        guard !isExportingCSV, !isLoading, !Task.isCancelled else { return }
        lastFailureWasExport = true
        guard validateAccess() else { return }
        guard canExportCSV else {
            errorMessage = "No tienes permiso para exportar estados de cuenta de proveedores."
            infoMessage = nil
            return
        }
        guard !isAccessDenied else { errorMessage = BusinessReadAccessState.restrictedMessage; return }
        guard let filters = validatedFilters(cursor: nil) else { return }

        let operation = UUID(); let generation = accessScope.generation
        downloadRequest = operation; downloadOperationGeneration = generation
        exportingCSV = true
        stored_downloadedCSVFile = nil
        errorMessage = nil
        infoMessage = nil
        defer { if downloadRequest == operation { downloadRequest = nil; exportingCSV = false } }

        do {
            let file = try await repository.downloadSupplierStatementCSV(
                organizationId: organizationId,
                supplierId: supplierId,
                filters: filters
            )
            guard downloadRequest == operation, generation == accessScope.generation, !isAccessDenied, !Task.isCancelled else { return }
            guard file.localURL.isFileURL,
                  file.sizeBytes > 0,
                  file.fileName.lowercased().hasSuffix(".csv") else {
                errorMessage = "El servidor no devolvió un archivo CSV válido."
                return
            }
            stored_downloadedCSVFile = file; downloadGeneration = generation
            infoMessage = Self.exportReadyMessage
            lastFailureWasExport = false
        } catch {
            guard downloadRequest == operation, generation == accessScope.generation, !Task.isCancelled else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); lastFailureWasExport = true
                errorMessage = (error as? APIError).map(supplierStatementExportErrorMessage) ?? BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                errorMessage = (error as? APIError).map(supplierStatementExportErrorMessage) ?? "No se pudo exportar el estado de cuenta. Inténtalo nuevamente."
            }
        }
    }

    private func load(reset: Bool) async {
        guard !Task.isCancelled else { return }
        lastFailureWasExport = false
        if reset { conceal() }
        else { guard hasLoaded, !isLoading else { return } }
        guard validateAccess() else { return }
        guard let filters = validatedFilters(cursor: reset ? nil : stored_nextCursor) else {
            return
        }

        if !reset {
            var expected = filters; expected.cursor = nil
            guard expected == loadedFilters else { return }
        }
        let operation = UUID(); let generation = accessScope.generation
        readRequest = operation; readOperationGeneration = generation
        loading = true
        errorMessage = nil
        infoMessage = nil
        defer { if readRequest == operation { readRequest = nil; loading = false } }

        do {
            let response = try await repository.getSupplierStatement(
                organizationId: organizationId,
                supplierId: supplierId,
                filters: filters
            )
            guard readRequest == operation, generation == accessScope.generation, !Task.isCancelled else { return }
            guard accepts(response, filters: filters),
                  response.validStatementPage(after: reset ? [] : stored_lines,
                      opening: reset ? nil : stored_openingBalance, closing: reset ? nil : stored_closingBalance,
                      filters: filters) else {
                errorMessage = "El servidor devolvió un estado de cuenta de otro contexto. No se mezclaron saldos ni movimientos."
                return
            }

            if reset {
                guard accessScope.acceptRead(generation) else { return }
                readGeneration = generation; contextGeneration = generation; loadedFilters = filters
                stored_lines = response.lines
                stored_openingBalance = response.openingBalance
            } else {
                guard hasLoaded else { return }
                appendUnique(response.lines)
            }
            stored_closingBalance = response.closingBalance
            stored_statementCurrency = response.currency
            stored_statementFrom = response.from
            stored_statementTo = response.to
            stored_statementAsOf = response.asOf
            stored_nextCursor = response.nextCursor
            stored_hasMore = response.hasMore
            stored_hasLoaded = true
            if reset {
                loadedFilters = filters
            }
            infoMessage = stored_lines.isEmpty
                ? "No encontramos movimientos para este proveedor y estos filtros."
                : nil
        } catch {
            guard readRequest == operation, generation == accessScope.generation, !Task.isCancelled else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); conceal(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) { errorMessage = (error as? APIError)?.userMessage ?? "No fue posible consultar el estado de cuenta." }
        }
    }

    private func validateAccess() -> Bool {
        guard accessPolicy.isModuleActive else {
            errorMessage = "El módulo Compras no está activo para esta organización."
            infoMessage = nil
            return false
        }
        guard canView else {
            errorMessage = "No tienes permiso para consultar estados de cuenta de proveedores."
            infoMessage = nil
            return false
        }
        guard !supplierId.isEmpty, !organizationId.isEmpty, accessScope.organizationId == organizationId else {
            errorMessage = "Selecciona un proveedor válido antes de consultar su estado de cuenta."
            infoMessage = nil
            return false
        }
        return true
    }

    private func validatedFilters(
        cursor: String?
    ) -> BusinessProcurementSupplierStatementFilters? {
        let normalisedCurrency = currency
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard normalisedCurrency.range(
            of: "^[A-Z]{3}$",
            options: .regularExpression
        ) != nil else {
            errorMessage = "La moneda debe usar un código de tres letras, por ejemplo USD."
            infoMessage = nil
            return nil
        }

        let normalisedFrom = from
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierStatementNilIfEmpty
        let normalisedTo = to
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierStatementNilIfEmpty
        let normalisedAsOf = asOf
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierStatementNilIfEmpty

        if let normalisedFrom, !Self.isValidDateOnly(normalisedFrom) {
            errorMessage = "La fecha inicial debe usar el formato AAAA-MM-DD."
            infoMessage = nil
            return nil
        }
        if let normalisedTo, !Self.isValidDateOnly(normalisedTo) {
            errorMessage = "La fecha final debe usar el formato AAAA-MM-DD."
            infoMessage = nil
            return nil
        }
        if let normalisedAsOf, !Self.isValidDateOnly(normalisedAsOf) {
            errorMessage = "La fecha de corte debe usar el formato AAAA-MM-DD."
            infoMessage = nil
            return nil
        }
        if let normalisedFrom, let normalisedTo, normalisedFrom > normalisedTo {
            errorMessage = "La fecha inicial no puede ser posterior a la final."
            infoMessage = nil
            return nil
        }
        if let normalisedTo, let normalisedAsOf, normalisedTo > normalisedAsOf {
            errorMessage = "La fecha final no puede ser posterior a la fecha de corte."
            infoMessage = nil
            return nil
        }

        currency = normalisedCurrency
        return BusinessProcurementSupplierStatementFilters(
            currency: normalisedCurrency,
            branchId: branchId,
            from: normalisedFrom,
            to: normalisedTo,
            asOf: normalisedAsOf,
            limit: 100,
            cursor: cursor
        )
    }

    private func accepts(
        _ response: BusinessProcurementSupplierStatementResponse,
        filters: BusinessProcurementSupplierStatementFilters
    ) -> Bool {
        guard response.supplierId == supplierId else { return false }
        if filters.cursor != nil {
            guard response.from == stored_statementFrom, response.to == stored_statementTo,
                  response.asOf == stored_statementAsOf else { return false }
        }
        guard response.currency.uppercased() == filters.currency else { return false }
        guard response.branchId == filters.branchId else { return false }
        if let from = filters.from, response.from != from { return false }
        if let to = filters.to, response.to != to { return false }
        if let asOf = filters.asOf, response.asOf != asOf { return false }
        guard response.openingBalance.currency.uppercased() == filters.currency,
              response.closingBalance.currency.uppercased() == filters.currency,
              response.lines.allSatisfy({ line in
                  line.currency.uppercased() == filters.currency &&
                  line.charge.currency.uppercased() == filters.currency &&
                  line.credit.currency.uppercased() == filters.currency &&
                  line.runningBalance.currency.uppercased() == filters.currency
              }) else {
            return false
        }
        return true
    }

    private func appendUnique(
        _ page: [BusinessProcurementSupplierStatementLineResponse]
    ) {
        var knownIds = Set(stored_lines.map(\.id))
        for line in page where knownIds.insert(line.id).inserted {
            stored_lines.append(line)
        }
    }

    private func invalidateDownloadedCSVIfChanged(
        from oldValue: String,
        to newValue: String
    ) {
        guard oldValue != newValue else { return }
        conceal()
    }

    private func invalidateDownloadedCSV() {
        downloadRequest = nil; downloadGeneration = nil; exportingCSV = false
        stored_downloadedCSVFile = nil
        if infoMessage == Self.exportReadyMessage {
            infoMessage = nil
        }
    }

    private func supplierStatementExportErrorMessage(_ error: APIError) -> String {
        let code = error.code?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch code {
        case "step_up_required", "reauthentication_required", "insufficient_authentication":
            return "La sesión necesita confirmación adicional para exportar este estado de cuenta. Vuelve a autenticarte e inténtalo nuevamente."
        default:
            return error.userMessage
        }
    }

    private static let exportReadyMessage =
        "CSV autoritativo del servidor listo para compartir."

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

extension BusinessProcurementSupplierStatementLineResponse {
    var businessSupplierStatementSourceName: String {
        switch sourceType.uppercased() {
        case "SUPPLIER_DOCUMENT": return "Documento de proveedor"
        case "SUPPLIER_PAYMENT": return "Pago a proveedor"
        case "SOURCE_PAYMENT": return "Pago al registrar el documento"
        case "PAYMENT_ALLOCATION": return "Pago aplicado"
        case "PAYMENT_ALLOCATION_REVERSAL": return "Reversión de pago"
        case "PAYABLE": return "Cuenta por pagar"
        case "OPENING_BALANCE": return "Saldo inicial"
        case "ADJUSTMENT": return "Ajuste operativo"
        default:
            return sourceType
                .replacingOccurrences(of: "_", with: " ")
                .lowercased()
                .localizedCapitalized
        }
    }

    var businessSupplierStatementOccurredAtText: String {
        let trimmed = occurredAt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return trimmed }
        let date = String(trimmed.prefix(10))
        return date.range(
            of: "^[0-9]{4}-[0-9]{2}-[0-9]{2}$",
            options: .regularExpression
        ) == nil ? trimmed : date
    }

    var businessSupplierStatementAuditName: String {
        switch auditResourceType.lowercased() {
        case "supplier_document": return "Evidencia del documento"
        case "supplier_payment": return "Evidencia del pago"
        case "payable": return "Evidencia de la cuenta por pagar"
        default: return "Evidencia de origen"
        }
    }
}

private extension String {
    var supplierStatementNilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
