//
//  BusinessSupplierDocumentFormViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 15/7/26.
//
import Foundation
import Observation

enum BusinessSupplierDocumentType: String, CaseIterable, Identifiable, Sendable {
    case invoice = "INVOICE"
    case expense = "EXPENSE"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .invoice: return "Factura de proveedor"
        case .expense: return "Gasto"
        }
    }
}

enum BusinessSupplierDocumentPriceTaxMode: String, CaseIterable, Identifiable, Sendable {
    case taxExclusive = "TAX_EXCLUSIVE"
    case taxInclusive = "TAX_INCLUSIVE"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .taxExclusive: return "Impuestos adicionales"
        case .taxInclusive: return "Impuestos incluidos"
        }
    }
}

struct BusinessSupplierDocumentSupplierOption: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let currency: String

    init(supplier: BusinessProcurementSupplierResponse) {
        id = supplier.id
        name = supplier.tradeName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierDocumentFormNilIfEmpty
            ?? supplier.legalName
        currency = supplier.defaultCurrency
    }

    init(id: String, name: String?, currency: String) {
        self.id = id
        self.name = name?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .supplierDocumentFormNilIfEmpty
            ?? "Proveedor actual"
        self.currency = currency
    }
}

struct BusinessSupplierDocumentLineDraft: Equatable, Identifiable, Sendable {
    let id: UUID
    let serverId: String?
    var kind: String
    var catalogItemId: String
    var purchaseOrderLineId: String
    var purchaseReceiptLineId: String
    var description: String
    var quantity: String
    var unitCode: String
    var allowsDecimal: Bool
    var unitCost: String
    var discountAmount: String
    var priceTaxMode: BusinessSupplierDocumentPriceTaxMode
    var taxProfileId: String
    var expenseCategoryCode: String
    var notes: String

    init(
        id: UUID = UUID(),
        serverId: String? = nil,
        kind: String = "EXPENSE",
        catalogItemId: String = "",
        purchaseOrderLineId: String = "",
        purchaseReceiptLineId: String = "",
        description: String = "",
        quantity: String = "1",
        unitCode: String = "unit",
        allowsDecimal: Bool = false,
        unitCost: String = "0",
        discountAmount: String = "0",
        priceTaxMode: BusinessSupplierDocumentPriceTaxMode = .taxExclusive,
        taxProfileId: String = "",
        expenseCategoryCode: String = "",
        notes: String = ""
    ) {
        self.id = id
        self.serverId = serverId
        self.kind = kind
        self.catalogItemId = catalogItemId
        self.purchaseOrderLineId = purchaseOrderLineId
        self.purchaseReceiptLineId = purchaseReceiptLineId
        self.description = description
        self.quantity = quantity
        self.unitCode = unitCode
        self.allowsDecimal = allowsDecimal
        self.unitCost = unitCost
        self.discountAmount = discountAmount
        self.priceTaxMode = priceTaxMode
        self.taxProfileId = taxProfileId
        self.expenseCategoryCode = expenseCategoryCode
        self.notes = notes
    }

    init(response: BusinessProcurementSupplierDocumentLineResponse) {
        self.init(
            serverId: response.id,
            kind: response.kind,
            catalogItemId: response.catalogItemId ?? "",
            purchaseOrderLineId: response.purchaseOrderLineId ?? "",
            purchaseReceiptLineId: response.purchaseReceiptLineId ?? "",
            description: response.descriptionSnapshot,
            quantity: response.quantity.value,
            unitCode: response.quantity.unitCode,
            allowsDecimal: response.quantity.allowsDecimal,
            unitCost: response.unitCost.amount,
            discountAmount: response.discountAmount.amount,
            priceTaxMode: BusinessSupplierDocumentPriceTaxMode(rawValue: response.priceTaxMode)
                ?? .taxExclusive,
            taxProfileId: response.taxProfileId,
            expenseCategoryCode: response.expenseCategoryCode ?? "",
            notes: response.notes ?? ""
        )
    }
}

@MainActor
@Observable
class BusinessSupplierDocumentFormViewModel {
    private var stored_selectedSupplierId: String
    private var stored_documentType: BusinessSupplierDocumentType
    private var stored_documentNumber: String
    private var stored_accessKey: String
    private var stored_authorizationNumber: String
    private var stored_documentDate: String
    private var stored_dueDate: String
    private var stored_currency: String
    private var stored_purchaseOrderIdsText: String
    private var stored_purchaseReceiptIdsText: String
    private var stored_attachmentIdsText: String
    private var stored_sourceTotal: String
    private var stored_sourceTaxTotal: String
    private var stored_sourcePaymentAmount: String
    private var stored_sourcePaymentMethod: String
    private var stored_sourcePaymentDate: String
    private var stored_sourcePaymentReference: String
    private var stored_notes: String
    private var stored_lines: [BusinessSupplierDocumentLineDraft]
    private var stored_supplierOptions: [BusinessSupplierDocumentSupplierOption]
    private var loadingReferences = false
    private var referenceRequest: UUID?
    var isLoadingReferenceData: Bool { loadingReferences && hasCurrentAccess }
    private var loadedReferences = false
    var hasLoadedReferenceData: Bool { loadedReferences && hasCurrentAccess }
    private var saving = false
    private var saveRequest: UUID?
    private var retired = false
    private let initialGeneration: UInt64
    let accessScope: BusinessSupplierDocumentAccessScope
    var hasCurrentAccess: Bool { !retired && accessScope.organizationId == organizationId && !organizationId.isEmpty && accessScope.accepts(initialGeneration) && accessPolicy.isModuleActive }
    var isAccessDenied: Bool { !hasCurrentAccess }
    var isSaving: Bool { saving && hasCurrentAccess }
    var supplierOptions: [BusinessSupplierDocumentSupplierOption] { hasCurrentAccess ? stored_supplierOptions : [] }
    var savedSupplierDocument: BusinessProcurementSupplierDocumentResponse? { hasCurrentAccess ? stored_savedSupplierDocument : nil }
    func concealDraft() {
        retired = true; saveRequest = nil; referenceRequest = nil; saving = false; loadingReferences = false; loadedReferences = false
        stored_supplierOptions = []; stored_savedSupplierDocument = nil; message = nil; referenceError = nil
        stored_selectedSupplierId = ""
        stored_documentType = .invoice
        stored_documentNumber = ""
        stored_accessKey = ""
        stored_authorizationNumber = ""
        stored_documentDate = ""
        stored_dueDate = ""
        stored_currency = ""
        stored_purchaseOrderIdsText = ""
        stored_purchaseReceiptIdsText = ""
        stored_attachmentIdsText = ""
        stored_sourceTotal = ""
        stored_sourceTaxTotal = ""
        stored_sourcePaymentAmount = ""
        stored_sourcePaymentMethod = ""
        stored_sourcePaymentDate = ""
        stored_sourcePaymentReference = ""
        stored_notes = ""
        stored_lines = []
    }
    var selectedSupplierId: String {
        get { hasCurrentAccess ? stored_selectedSupplierId : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_selectedSupplierId = newValue
            if !isEditing, let option = supplierOptions.first(where: { $0.id == newValue }) { stored_currency = option.currency }
        }
    }
    var documentType: BusinessSupplierDocumentType {
        get { hasCurrentAccess ? stored_documentType : .invoice }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_documentType = newValue
        }
    }
    var documentNumber: String {
        get { hasCurrentAccess ? stored_documentNumber : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_documentNumber = newValue
        }
    }
    var accessKey: String {
        get { hasCurrentAccess ? stored_accessKey : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_accessKey = newValue
        }
    }
    var authorizationNumber: String {
        get { hasCurrentAccess ? stored_authorizationNumber : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_authorizationNumber = newValue
        }
    }
    var documentDate: String {
        get { hasCurrentAccess ? stored_documentDate : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_documentDate = newValue
        }
    }
    var dueDate: String {
        get { hasCurrentAccess ? stored_dueDate : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_dueDate = newValue
        }
    }
    var currency: String {
        get { hasCurrentAccess ? stored_currency : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_currency = newValue
        }
    }
    var purchaseOrderIdsText: String {
        get { hasCurrentAccess ? stored_purchaseOrderIdsText : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_purchaseOrderIdsText = newValue
        }
    }
    var purchaseReceiptIdsText: String {
        get { hasCurrentAccess ? stored_purchaseReceiptIdsText : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_purchaseReceiptIdsText = newValue
        }
    }
    var attachmentIdsText: String {
        get { hasCurrentAccess ? stored_attachmentIdsText : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_attachmentIdsText = newValue
        }
    }
    var sourceTotal: String {
        get { hasCurrentAccess ? stored_sourceTotal : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_sourceTotal = newValue
        }
    }
    var sourceTaxTotal: String {
        get { hasCurrentAccess ? stored_sourceTaxTotal : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_sourceTaxTotal = newValue
        }
    }
    var sourcePaymentAmount: String {
        get { hasCurrentAccess ? stored_sourcePaymentAmount : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_sourcePaymentAmount = newValue
        }
    }
    var sourcePaymentMethod: String {
        get { hasCurrentAccess ? stored_sourcePaymentMethod : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_sourcePaymentMethod = newValue
        }
    }
    var sourcePaymentDate: String {
        get { hasCurrentAccess ? stored_sourcePaymentDate : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_sourcePaymentDate = newValue
        }
    }
    var sourcePaymentReference: String {
        get { hasCurrentAccess ? stored_sourcePaymentReference : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_sourcePaymentReference = newValue
        }
    }
    var notes: String {
        get { hasCurrentAccess ? stored_notes : "" }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_notes = newValue
        }
    }
    var lines: [BusinessSupplierDocumentLineDraft] {
        get { hasCurrentAccess ? stored_lines : [] }
        set {
            guard hasCurrentAccess, !isSaving else { return }
            stored_lines = newValue
        }
    }

    private var stored_savedSupplierDocument: BusinessProcurementSupplierDocumentResponse?
    private var referenceError: String?
    var referenceErrorMessage: String? {
        get { hasCurrentAccess ? referenceError : nil }
        set { referenceError = newValue }
    }
    var errorMessage: String?
    private var message: String?
    var infoMessage: String? {
        get { hasCurrentAccess ? message : nil }
        set { message = newValue }
    }

    let organizationId: String
    let branchId: String
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository

    private let supplierDocumentId: String?
    private let supplierDocumentStatus: BusinessSupplierDocumentStatus?
    private let expectedVersion: Int64?
    private(set) var needsVersionRefresh = false
    private let createIdempotencyKey: IdempotencyKey

    init(
        organizationId: String,
        branchId: String,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        initialSupplierId: String? = nil,
        supplierDocument: BusinessProcurementSupplierDocumentResponse? = nil,
        supplierName: String? = nil,
        repository: BusinessProcurementRepository,
        createIdempotencyKey: IdempotencyKey? = nil,
        accessScope: BusinessSupplierDocumentAccessScope? = nil
    ) {
        self.organizationId = organizationId
        self.branchId = supplierDocument?.branchId ?? branchId
        self.accessPolicy = BusinessProcurementAccessPolicy(
            activeModules: activeModules,
            effectivePermissions: effectivePermissions
        )
        self.repository = repository
        let resolvedAccess = accessScope ?? BusinessSupplierDocumentAccessScope(organizationId: organizationId)
        self.accessScope = resolvedAccess; self.initialGeneration = resolvedAccess.generation
        self.retired = resolvedAccess.isDenied
        self.supplierDocumentId = supplierDocument?.id
        self.supplierDocumentStatus = supplierDocument?.status
        self.expectedVersion = supplierDocument?.version
        self.createIdempotencyKey = createIdempotencyKey
            ?? .generate(prefix: "supplier-document-create")

        stored_selectedSupplierId = supplierDocument?.supplierId
            ?? initialSupplierId?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
        stored_documentType = BusinessSupplierDocumentType(
            rawValue: supplierDocument?.documentType.uppercased() ?? ""
        ) ?? .invoice
        stored_documentNumber = supplierDocument?.documentNumber ?? ""
        stored_accessKey = supplierDocument?.accessKey ?? ""
        stored_authorizationNumber = supplierDocument?.authorizationNumber ?? ""
        stored_documentDate = supplierDocument?.documentDate ?? ""
        stored_dueDate = supplierDocument?.dueDate ?? ""
        stored_currency = supplierDocument?.currency ?? "USD"
        stored_purchaseOrderIdsText = Self.joinedIdentifiers(supplierDocument?.purchaseOrderIds ?? [])
        stored_purchaseReceiptIdsText = Self.joinedIdentifiers(supplierDocument?.purchaseReceiptIds ?? [])
        stored_attachmentIdsText = Self.joinedIdentifiers(supplierDocument?.attachmentIds ?? [])
        stored_sourceTotal = supplierDocument?.sourceTotals?.total.amount ?? ""
        stored_sourceTaxTotal = supplierDocument?.sourceTotals?.taxTotal.amount ?? ""
        stored_sourcePaymentAmount = supplierDocument?.sourcePayment?.amount.amount ?? ""
        stored_sourcePaymentMethod = supplierDocument?.sourcePayment?.method ?? ""
        stored_sourcePaymentDate = supplierDocument?.sourcePayment?.paymentDate ?? ""
        stored_sourcePaymentReference = supplierDocument?.sourcePayment?.reference ?? ""
        stored_notes = supplierDocument?.notes ?? ""
        stored_lines = supplierDocument?.lines.map(BusinessSupplierDocumentLineDraft.init(response:)) ?? []
        stored_supplierOptions = supplierDocument.map {
            [
                BusinessSupplierDocumentSupplierOption(
                    id: $0.supplierId,
                    name: supplierName,
                    currency: $0.currency
                ),
            ]
        } ?? []
    }

    var isEditing: Bool {
        supplierDocumentId != nil
    }

    var navigationTitle: String {
        isEditing ? "Editar documento" : "Nuevo documento"
    }

    var saveButtonTitle: String {
        isEditing ? "Guardar cambios" : "Crear documento"
    }

    var canSave: Bool {
        !needsVersionRefresh && !isSaving && accessValidationMessage == nil && inputValidationMessage == nil
    }

    var hasSourceTotals: Bool {
        optional(sourceTotal) != nil || optional(sourceTaxTotal) != nil
    }

    var hasSourcePayment: Bool {
        [
            sourcePaymentAmount,
            sourcePaymentMethod,
            sourcePaymentDate,
            sourcePaymentReference,
        ].contains { optional($0) != nil }
    }

    var accessValidationMessage: String? {
        guard !retired, accessScope.organizationId == organizationId, !organizationId.isEmpty, accessScope.accepts(initialGeneration) else {
            return BusinessReadAccessState.restrictedMessage
        }
        guard accessPolicy.isModuleActive else {
            return "El módulo Compras no está activo para esta organización."
        }
        if isEditing {
            guard let supplierDocumentStatus,
                  accessPolicy.canEditSupplierDocument(status: supplierDocumentStatus) else {
                return "Solo puedes editar documentos en borrador cuando tienes el permiso correspondiente."
            }
            guard let expectedVersion, expectedVersion > 0 else {
                return "No se encontró una versión válida del documento."
            }
        } else {
            guard accessPolicy.allows(BusinessProcurementPermission.supplierDocumentsCreate) else {
                return "No tienes permiso para crear documentos de proveedor."
            }
            guard !normalized(branchId).isEmpty else {
                return "Selecciona una sucursal operativa antes de crear el documento."
            }
        }
        return nil
    }

    var inputValidationMessage: String? {
        guard hasCurrentAccess else { return BusinessReadAccessState.restrictedMessage }
        guard !normalized(selectedSupplierId).isEmpty else {
            return "Selecciona un proveedor activo."
        }
        guard !normalized(documentNumber).isEmpty else {
            return "Ingresa el número del documento."
        }
        guard Self.isValidDateOnly(normalized(documentDate)) else {
            return "La fecha del documento debe usar el formato AAAA-MM-DD."
        }
        if let dueDate = optional(dueDate) {
            guard Self.isValidDateOnly(dueDate) else {
                return "La fecha de vencimiento debe usar el formato AAAA-MM-DD."
            }
            guard dueDate >= normalized(documentDate) else {
                return "La fecha de vencimiento no puede ser anterior a la fecha del documento."
            }
        }
        let normalizedCurrency = normalized(currency).uppercased()
        guard normalizedCurrency.count == 3,
              normalizedCurrency.unicodeScalars.allSatisfy({
                  CharacterSet.letters.contains($0)
              }) else {
            return "La moneda debe usar un código de tres letras, por ejemplo USD."
        }
        guard !lines.isEmpty else {
            return "Agrega al menos una línea al documento."
        }

        for (index, line) in lines.enumerated() {
            let number = index + 1
            if normalized(line.description).isEmpty {
                return "La línea \(number) necesita una descripción."
            }
            if normalized(line.unitCode).isEmpty {
                return "La línea \(number) no tiene una unidad válida."
            }
            guard let quantity = decimal(line.quantity), quantity > .zero else {
                return "La cantidad de la línea \(number) debe ser mayor que cero."
            }
            if !line.allowsDecimal, !Self.isWhole(quantity) {
                return "La cantidad de la línea \(number) debe ser un número entero."
            }
            guard let unitCost = decimal(line.unitCost), unitCost >= .zero else {
                return "El costo unitario de la línea \(number) debe ser cero o mayor."
            }
            guard let discount = decimal(line.discountAmount), discount >= .zero else {
                return "El descuento de la línea \(number) debe ser cero o mayor."
            }
            if normalized(line.kind).uppercased() == "STOCK_ITEM",
               optional(line.catalogItemId) == nil {
                return "La línea \(number) de inventario necesita un producto vinculado."
            }
        }

        if hasSourceTotals {
            guard let total = decimal(sourceTotal), total >= .zero else {
                return "El total informado por el origen debe ser cero o mayor."
            }
            guard let tax = decimal(sourceTaxTotal), tax >= .zero else {
                return "El impuesto informado por el origen debe ser cero o mayor."
            }
        }

        if hasSourcePayment {
            guard let amount = decimal(sourcePaymentAmount), amount > .zero else {
                return "El pago inmediato informado debe ser mayor que cero."
            }
            guard optional(sourcePaymentMethod) != nil else {
                return "Selecciona o escribe el método del pago inmediato informado."
            }
            guard let paymentDate = optional(sourcePaymentDate),
                  Self.isValidDateOnly(paymentDate) else {
                return "La fecha del pago inmediato debe usar el formato AAAA-MM-DD."
            }
        }
        return nil
    }

    func loadReferenceDataIfNeeded() async {
        guard hasCurrentAccess, accessValidationMessage == nil, !hasLoadedReferenceData, !isLoadingReferenceData, !isSaving, !Task.isCancelled else { return }
        loadedReferences = true

        guard accessPolicy.allows(BusinessProcurementPermission.suppliersView) else {
            if !isEditing {
                referenceErrorMessage = "Necesitas permiso para consultar proveedores antes de crear el documento."
            }
            return
        }

        let operation = UUID(); referenceRequest = operation; loadingReferences = true
        stored_supplierOptions = []
        referenceErrorMessage = nil
        defer { if referenceRequest == operation { referenceRequest = nil; loadingReferences = false } }

        do {
            let response = try await repository.listSuppliers(
                organizationId: organizationId,
                filters: BusinessProcurementSupplierFilters(
                    query: nil,
                    status: .active,
                    category: nil,
                    updatedFrom: nil,
                    updatedTo: nil,
                    limit: 50,
                    cursor: nil
                )
            )
            guard referenceRequest == operation, hasCurrentAccess, !Task.isCancelled else { return }
            mergeSupplierOptions(
                response.suppliers.map(BusinessSupplierDocumentSupplierOption.init(supplier:))
            )
            if stored_supplierOptions.isEmpty {
                referenceErrorMessage = "No hay proveedores activos disponibles para este documento."
            }
        } catch {
            guard referenceRequest == operation, hasCurrentAccess, !Task.isCancelled else { return }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); concealDraft(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                referenceErrorMessage = (error as? APIError)?.userMessage ?? "No fue posible consultar los proveedores."
            }
        }
    }

    func retryReferenceData() async {
        guard hasCurrentAccess, !isSaving else { return }
        loadedReferences = false
        await loadReferenceDataIfNeeded()
    }

    func addLine(kind: String = "EXPENSE") {
        guard hasCurrentAccess, !isSaving else { return }
        lines.append(BusinessSupplierDocumentLineDraft(kind: kind))
    }

    func removeLines(at offsets: IndexSet) {
        guard hasCurrentAccess, !isSaving else { return }
        for index in offsets.sorted(by: >) where lines.indices.contains(index) {
            lines.remove(at: index)
        }
    }

    func save() async -> BusinessProcurementSupplierDocumentResponse? {
        guard !needsVersionRefresh else { return nil }
        guard !isSaving, !isLoadingReferenceData, !Task.isCancelled else { return nil }
        if let accessValidationMessage {
            errorMessage = accessValidationMessage
            return nil
        }
        if let inputValidationMessage {
            errorMessage = inputValidationMessage
            return nil
        }

        let operation = UUID(); saveRequest = operation; saving = true
        let request = makeRequest(); stored_savedSupplierDocument = nil
        errorMessage = nil
        infoMessage = nil
        defer { if saveRequest == operation { saveRequest = nil; saving = false } }

        do {
            let response: BusinessProcurementSupplierDocumentEnvelopeResponse
            if let supplierDocumentId {
                response = try await repository.updateSupplierDocument(
                    organizationId: organizationId,
                    documentId: supplierDocumentId,
                    request: request
                )
            } else {
                response = try await repository.createSupplierDocument(
                    organizationId: organizationId,
                    idempotencyKey: createIdempotencyKey,
                    request: request
                )
            }

            guard saveRequest == operation, hasCurrentAccess, !Task.isCancelled else { return nil }
            guard !response.data.id.isEmpty, (supplierDocumentId == nil || response.data.id == supplierDocumentId),
                  response.data.branchId == branchId, response.data.supplierId == request.supplierId else {
                concealDraft(); errorMessage = "El servidor devolvió otro documento o contexto."; return nil
            }
            stored_savedSupplierDocument = response.data
            if response.meta.idempotencyReplayed == true {
                infoMessage = "Documento recuperado de un intento anterior."
            } else {
                infoMessage = isEditing
                    ? "Documento actualizado correctamente."
                    : "Documento creado correctamente."
            }
            return response.data
        } catch {
            guard saveRequest == operation, hasCurrentAccess, !Task.isCancelled else { return nil }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); concealDraft(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                if isEditing, (error as? APIError)?.requiresProcurementRefresh == true { needsVersionRefresh = true }
                errorMessage = (error as? APIError).map(supplierDocumentErrorMessage) ?? "No fue posible guardar el documento."
            }
            return nil
        }
    }

    private func makeRequest() -> BusinessProcurementSupplierDocumentWriteRequest {
        BusinessProcurementSupplierDocumentWriteRequest(
            branchId: optional(branchId),
            supplierId: normalized(selectedSupplierId),
            documentType: documentType.rawValue,
            documentNumber: normalized(documentNumber),
            accessKey: optional(accessKey),
            authorizationNumber: optional(authorizationNumber),
            documentDate: normalized(documentDate),
            dueDate: optional(dueDate),
            currency: normalized(currency).uppercased(),
            purchaseOrderIds: Self.identifiers(from: purchaseOrderIdsText),
            purchaseReceiptIds: Self.identifiers(from: purchaseReceiptIdsText),
            lines: lines.map { line in
                BusinessProcurementSupplierDocumentLineRequest(
                    id: line.serverId,
                    kind: normalized(line.kind).uppercased(),
                    catalogItemId: optional(line.catalogItemId),
                    purchaseOrderLineId: optional(line.purchaseOrderLineId),
                    purchaseReceiptLineId: optional(line.purchaseReceiptLineId),
                    description: optional(line.description),
                    quantity: normalizedDecimal(line.quantity),
                    unitCode: normalized(line.unitCode),
                    allowsDecimal: line.allowsDecimal,
                    unitCost: normalizedDecimal(line.unitCost),
                    discountAmount: normalizedDecimal(line.discountAmount),
                    priceTaxMode: line.priceTaxMode.rawValue,
                    taxProfileId: optional(line.taxProfileId),
                    expenseCategoryCode: optional(line.expenseCategoryCode),
                    notes: optional(line.notes)
                )
            },
            sourceTotals: hasSourceTotals
                ? BusinessProcurementSupplierSourceTotalsRequest(
                    total: normalizedDecimal(sourceTotal),
                    taxTotal: normalizedDecimal(sourceTaxTotal)
                )
                : nil,
            sourcePayment: hasSourcePayment
                ? BusinessProcurementSourcePaymentEvidenceRequest(
                    amount: normalizedDecimal(sourcePaymentAmount),
                    method: normalized(sourcePaymentMethod).uppercased(),
                    paymentDate: normalized(sourcePaymentDate),
                    reference: optional(sourcePaymentReference)
                )
                : nil,
            attachmentIds: Self.identifiers(from: attachmentIdsText),
            notes: optional(notes),
            expectedVersion: expectedVersion
        )
    }

    private func mergeSupplierOptions(
        _ incoming: [BusinessSupplierDocumentSupplierOption]
    ) {
        var byId: [String: BusinessSupplierDocumentSupplierOption] = [:]
        for option in stored_supplierOptions where !option.id.isEmpty { byId[option.id] = option }
        for option in incoming where !option.id.isEmpty {
            byId[option.id] = option
        }
        stored_supplierOptions = byId.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        if selectedSupplierId.isEmpty, let first = stored_supplierOptions.first {
            selectedSupplierId = first.id
        } else if !isEditing,
                  let selected = stored_supplierOptions.first(where: { $0.id == selectedSupplierId }) {
            currency = selected.currency
        }
    }

    private func supplierDocumentErrorMessage(_ error: APIError) -> String {
        let code = error.code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch code {
        case "procurement_version_conflict", "procurement_version_precondition_required", "procurement_invalid_version":
            return "El documento cambió en el servidor. Cierra este formulario, actualiza el detalle e inténtalo nuevamente."
        case "procurement_state_conflict":
            return "El estado del documento cambió. Actualiza el detalle antes de continuar."
        case "procurement_supplier_unavailable":
            return "El proveedor ya no está activo para este documento."
        case "procurement_supplier_document_duplicate", "procurement_duplicate_supplier_document":
            return "Ya existe un documento de este proveedor con el mismo número."
        case "procurement_currency_mismatch":
            return "La moneda del documento no coincide con el contexto aceptado por el servidor."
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
        normalized(value).supplierDocumentFormNilIfEmpty
    }

    private static func identifiers(from rawValue: String) -> [String] {
        var seen = Set<String>()
        return rawValue
            .components(separatedBy: CharacterSet(charactersIn: ",;\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func joinedIdentifiers(_ identifiers: [String]) -> String {
        identifiers.joined(separator: ", ")
    }

    private static func isWhole(_ value: Decimal) -> Bool {
        var source = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 0, .plain)
        return rounded == value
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

private extension String {
    var supplierDocumentFormNilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
