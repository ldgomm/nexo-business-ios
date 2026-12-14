//
//  BusinessSupplierFormViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 15/7/26.
//
import Foundation
import Observation

enum BusinessSupplierIdentificationKind: String, CaseIterable, Identifiable, Sendable {
    case none = ""
    case ruc = "RUC"
    case cedula = "CEDULA"
    case passport = "PASSPORT"
    case foreignTaxId = "FOREIGN_TAX_ID"
    case other = "OTHER"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Sin identificación"
        case .ruc: return "RUC"
        case .cedula: return "Cédula"
        case .passport: return "Pasaporte"
        case .foreignTaxId: return "Identificación tributaria extranjera"
        case .other: return "Otra"
        }
    }
}

enum BusinessSupplierPaymentTermsKind: String, CaseIterable, Identifiable, Sendable {
    case immediate = "IMMEDIATE"
    case netDays = "NET_DAYS"
    case custom = "CUSTOM"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .immediate: return "Pago inmediato"
        case .netDays: return "Crédito por días"
        case .custom: return "Condición personalizada"
        }
    }
}

struct BusinessSupplierContactDraft: Equatable, Identifiable, Sendable {
    let id: UUID
    let serverId: String?
    var name: String
    var role: String
    var email: String
    var phone: String
    var isPrimary: Bool
    var notes: String

    init(
        id: UUID = UUID(),
        serverId: String? = nil,
        name: String = "",
        role: String = "",
        email: String = "",
        phone: String = "",
        isPrimary: Bool = false,
        notes: String = ""
    ) {
        self.id = id
        self.serverId = serverId
        self.name = name
        self.role = role
        self.email = email
        self.phone = phone
        self.isPrimary = isPrimary
        self.notes = notes
    }

    init(response: BusinessProcurementSupplierContactResponse) {
        self.init(
            serverId: response.id,
            name: response.name,
            role: response.role ?? "",
            email: response.email ?? "",
            phone: response.phone ?? "",
            isPrimary: response.isPrimary,
            notes: response.notes ?? ""
        )
    }
}

@MainActor
@Observable
class BusinessSupplierFormViewModel {
    private var draft_legalName: String = ""
    var legalName: String {
        get { hasCurrentAccess ? draft_legalName : "" }
        set { if hasCurrentAccess { draft_legalName = newValue } }
    }
    private var draft_tradeName: String = ""
    var tradeName: String {
        get { hasCurrentAccess ? draft_tradeName : "" }
        set { if hasCurrentAccess { draft_tradeName = newValue } }
    }
    private var draft_identificationKind: BusinessSupplierIdentificationKind = .none
    var identificationKind: BusinessSupplierIdentificationKind {
        get { hasCurrentAccess ? draft_identificationKind : .none }
        set { if hasCurrentAccess { draft_identificationKind = newValue } }
    }
    private var draft_identificationNumber: String = ""
    var identificationNumber: String {
        get { hasCurrentAccess ? draft_identificationNumber : "" }
        set { if hasCurrentAccess { draft_identificationNumber = newValue } }
    }
    private var draft_email: String = ""
    var email: String {
        get { hasCurrentAccess ? draft_email : "" }
        set { if hasCurrentAccess { draft_email = newValue } }
    }
    private var draft_phone: String = ""
    var phone: String {
        get { hasCurrentAccess ? draft_phone : "" }
        set { if hasCurrentAccess { draft_phone = newValue } }
    }
    private var draft_address: String = ""
    var address: String {
        get { hasCurrentAccess ? draft_address : "" }
        set { if hasCurrentAccess { draft_address = newValue } }
    }
    private var draft_categoriesText: String = ""
    var categoriesText: String {
        get { hasCurrentAccess ? draft_categoriesText : "" }
        set { if hasCurrentAccess { draft_categoriesText = newValue } }
    }
    private var draft_contacts: [BusinessSupplierContactDraft] = []
    var contacts: [BusinessSupplierContactDraft] {
        get { hasCurrentAccess ? draft_contacts : [] }
        set { if hasCurrentAccess { draft_contacts = newValue } }
    }
    private var draft_paymentTermsKind: BusinessSupplierPaymentTermsKind = .immediate
    var paymentTermsKind: BusinessSupplierPaymentTermsKind {
        get { hasCurrentAccess ? draft_paymentTermsKind : .immediate }
        set { if hasCurrentAccess { draft_paymentTermsKind = newValue } }
    }
    private var draft_netDaysText: String = ""
    var netDaysText: String {
        get { hasCurrentAccess ? draft_netDaysText : "" }
        set { if hasCurrentAccess { draft_netDaysText = newValue } }
    }
    private var draft_paymentTermsLabel: String = ""
    var paymentTermsLabel: String {
        get { hasCurrentAccess ? draft_paymentTermsLabel : "" }
        set { if hasCurrentAccess { draft_paymentTermsLabel = newValue } }
    }
    private var draft_paymentTermsNotes: String = ""
    var paymentTermsNotes: String {
        get { hasCurrentAccess ? draft_paymentTermsNotes : "" }
        set { if hasCurrentAccess { draft_paymentTermsNotes = newValue } }
    }
    private var draft_notes: String = ""
    var notes: String {
        get { hasCurrentAccess ? draft_notes : "" }
        set { if hasCurrentAccess { draft_notes = newValue } }
    }

    private(set) var isSaving = false
    private var saved: BusinessProcurementSupplierResponse?
    var savedSupplier: BusinessProcurementSupplierResponse? { hasCurrentAccess ? saved : nil }
    var errorMessage: String?
    private var message: String?
    var infoMessage: String? {
        get { hasCurrentAccess ? message : nil }
        set { message = newValue }
    }

    let organizationId: String
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository

    let accessScope: BusinessSupplierAccessScope
    private let initialGeneration: UInt64
    private var saveRequest: UUID?
    private var isRetired = false
    var isAccessDenied: Bool { accessScope.organizationId != organizationId || accessScope.isDenied || initialGeneration != accessScope.generation }
    var hasCurrentAccess: Bool { !isRetired && accessValidationMessage == nil }
    func concealDraft() {
        isRetired = true; saveRequest = nil; isSaving = false; saved = nil; message = nil
        original = nil
        originalInput = nil
        draft_legalName = ""
        draft_tradeName = ""
        draft_identificationKind = .none
        draft_identificationNumber = ""
        draft_email = ""
        draft_phone = ""
        draft_address = ""
        draft_categoriesText = ""
        draft_contacts = []
        draft_paymentTermsKind = .immediate
        draft_netDaysText = ""
        draft_paymentTermsLabel = ""
        draft_paymentTermsNotes = ""
        draft_notes = ""
    }

    private var original: BusinessProcurementSupplierResponse?
    private var originalInput: BusinessProcurementSupplierWriteRequest?
    private(set) var needsRefresh = false
    var profileCurrency: String { hasCurrentAccess ? (original?.defaultCurrency ?? "USD") : "" }
    private let supplierId: String?
    private let expectedVersion: Int64?
    private let hasCompleteSensitiveSnapshot: Bool
    private let createIdempotencyKey: IdempotencyKey

    init(
        organizationId: String,
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        supplier: BusinessProcurementSupplierResponse? = nil,
        repository: BusinessProcurementRepository,
        createIdempotencyKey: IdempotencyKey? = nil,
        accessScope: BusinessSupplierAccessScope? = nil
    ) {
        let resolvedAccess = accessScope ?? BusinessSupplierAccessScope(organizationId: organizationId)
        self.accessScope = resolvedAccess
        self.initialGeneration = resolvedAccess.generation
        self.organizationId = organizationId
        self.accessPolicy = BusinessProcurementAccessPolicy(
            activeModules: activeModules,
            effectivePermissions: effectivePermissions
        )
        self.repository = repository
        self.supplierId = supplier?.id
        self.expectedVersion = supplier?.version
        self.hasCompleteSensitiveSnapshot = supplier == nil || supplier?.contacts != nil
        self.createIdempotencyKey = createIdempotencyKey ?? .generate(prefix: "supplier-create")

        if hasCompleteSensitiveSnapshot && hasCurrentAccess { original = supplier }
        legalName = supplier?.legalName ?? ""
        tradeName = supplier?.tradeName ?? ""
        identificationKind = BusinessSupplierIdentificationKind(
            rawValue: supplier?.identificationType ?? ""
        ) ?? .none
        identificationNumber = supplier?.identificationNumber ?? ""
        email = supplier?.email ?? ""
        phone = supplier?.phone ?? ""
        address = supplier?.address ?? ""
        categoriesText = supplier?.categories.joined(separator: ", ") ?? ""
        contacts = supplier?.contacts?.map { BusinessSupplierContactDraft(response: $0) } ?? []
        let resolvedPaymentTermsKind = BusinessSupplierPaymentTermsKind(
            rawValue: supplier?.paymentTerms.mode.uppercased() ?? "IMMEDIATE"
        ) ?? .immediate
        paymentTermsKind = resolvedPaymentTermsKind
        if resolvedPaymentTermsKind == .netDays, let netDays = supplier?.paymentTerms.netDays {
            netDaysText = String(netDays)
        } else {
            netDaysText = ""
        }
        paymentTermsLabel = supplier?.paymentTerms.label ?? ""
        paymentTermsNotes = supplier?.paymentTerms.notes ?? ""
        notes = supplier?.notes ?? ""
        if original != nil { originalInput = makeRequest() }
    }

    var isEditing: Bool {
        supplierId != nil
    }

    var navigationTitle: String {
        isEditing ? "Editar proveedor" : "Nuevo proveedor"
    }

    var saveButtonTitle: String {
        isEditing ? "Guardar cambios" : "Crear proveedor"
    }

    var canSave: Bool {
        !isRetired && !isSaving && accessValidationMessage == nil && inputValidationMessage == nil
    }

    var accessValidationMessage: String? {
        guard !isAccessDenied else { return BusinessReadAccessState.restrictedMessage }
        guard !organizationId.isEmpty else { return "Selecciona una organización válida." }
        guard accessPolicy.isModuleActive else {
            return "El módulo Compras no está activo para esta organización."
        }
        if isEditing {
            guard accessPolicy.allows(BusinessProcurementPermission.suppliersUpdate) else {
                return "No tienes permiso para editar proveedores."
            }
            guard accessPolicy.allows(BusinessProcurementPermission.suppliersSensitiveView) else {
                return "La edición requiere permiso para consultar los datos sensibles del proveedor."
            }
            guard hasCompleteSensitiveSnapshot else {
                return "Actualiza el detalle antes de editar para no sobrescribir datos protegidos."
            }
            guard let expectedVersion, expectedVersion > 0, expectedVersion < Int64.max else {
                return "No se encontró una versión válida del proveedor."
            }
        } else if !accessPolicy.allows(BusinessProcurementPermission.suppliersCreate) {
            return "No tienes permiso para crear proveedores."
        }
        return nil
    }

    var inputValidationMessage: String? {
        if normalized(legalName).isEmpty {
            return "Ingresa la razón social del proveedor."
        }

        if needsRefresh { return refreshMessage }
        if let original {
            guard profileCurrency.range(of: #"^[A-Z]{3}\z"#, options: .regularExpression) != nil else {
                return "Comprueba la moneda en la ficha actual."
            }
            guard (original.identificationType ?? "") == identificationKind.rawValue,
                  original.identificationNumber == optional(identificationNumber) else {
                return "La identificación se conserva al editar esta ficha."
            }
            guard Set(original.categories).isSubset(of: Set(normalizedCategories)) else {
                return "Conserva las categorías que ya tiene el proveedor."
            }
            guard contacts.compactMap(\.serverId).sorted() == (original.contacts ?? []).map(\.id).sorted(),
                  original.email == nil || optional(email) != nil, original.phone == nil || optional(phone) != nil else {
                return "Conserva las personas, el correo y el teléfono existentes."
            }
        }
        let hasIdentificationNumber = !normalized(identificationNumber).isEmpty
        if identificationKind == .none, hasIdentificationNumber {
            return "Selecciona el tipo de identificación o elimina el número."
        }
        if identificationKind != .none, !hasIdentificationNumber {
            return "Ingresa el número de identificación del proveedor."
        }

        switch paymentTermsKind {
        case .immediate:
            break
        case .netDays:
            guard let days = Int(normalized(netDaysText)), (1...365).contains(days) else {
                return "Ingresa un plazo entre 1 y 365 días."
            }
        case .custom:
            if normalized(paymentTermsLabel).isEmpty {
                return "Describe la condición de pago personalizada."
            }
        }

        if contacts.contains(where: { normalized($0.name).isEmpty }) {
            return "Cada persona de contacto necesita un nombre."
        }
        if contacts.filter(\.isPrimary).count > 1 {
            return "Selecciona como máximo un contacto principal."
        }
        return nil
    }

    func addContact() {
        guard hasCurrentAccess, !isSaving else { return }
        contacts.append(BusinessSupplierContactDraft(isPrimary: contacts.isEmpty))
    }

    func removeContacts(at offsets: IndexSet) {
        guard hasCurrentAccess, !isSaving else { return }
        for index in offsets.sorted(by: >) where contacts.indices.contains(index) {
            guard contacts[index].serverId == nil else { continue }
            contacts.remove(at: index)
        }
    }

    func setPrimaryContact(_ contactId: UUID, isPrimary: Bool) {
        guard hasCurrentAccess, !isSaving else { return }
        for index in contacts.indices {
            contacts[index].isPrimary = isPrimary && contacts[index].id == contactId
        }
    }

    func save() async -> BusinessProcurementSupplierResponse? {
        guard !isRetired, !Task.isCancelled else { return nil }
        guard !isSaving else { return nil }
        if let accessValidationMessage {
            errorMessage = accessValidationMessage
            return nil
        }
        if let inputValidationMessage {
            errorMessage = inputValidationMessage
            return nil
        }

        let operation = UUID(); saveRequest = operation
        isSaving = true
        errorMessage = nil
        infoMessage = nil
        defer { if saveRequest == operation { saveRequest = nil; isSaving = false } }

        let request = makeRequest()
        do {
            let response: BusinessProcurementSupplierEnvelopeResponse
            if let supplierId {
                response = try await repository.updateSupplier(
                    organizationId: organizationId,
                    supplierId: supplierId,
                    request: request
                )
            } else {
                response = try await repository.createSupplier(
                    organizationId: organizationId,
                    idempotencyKey: createIdempotencyKey,
                    request: request
                )
            }

            guard saveRequest == operation, hasCurrentAccess, !Task.isCancelled else { return nil }
            guard !response.data.id.isEmpty, supplierId == nil || response.data.id == supplierId else {
                errorMessage = "El servidor devolvió otro proveedor."; return nil
            }
            if let original {
                guard response.data.defaultCurrency == original.defaultCurrency, response.data.contacts != nil,
                      response.data.identificationType == original.identificationType,
                      response.data.identificationNumber == original.identificationNumber,
                      response.data.version == original.version + 1 || (response.data == original && request == originalInput) else {
                    needsRefresh = true
                    errorMessage = refreshMessage
                    return nil
                }
            }
            saved = response.data
            if response.meta.idempotencyReplayed == true {
                infoMessage = "Proveedor recuperado de un intento anterior."
            } else {
                infoMessage = isEditing
                    ? "Proveedor actualizado correctamente."
                    : "Proveedor creado correctamente."
            }
            return response.data
        } catch {
            guard saveRequest == operation, hasCurrentAccess, !Task.isCancelled else { return nil }
            if BusinessReadAccessState.isDenial(error) {
                accessScope.deny(); concealDraft(); errorMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                errorMessage = (error as? APIError).map(supplierErrorMessage) ?? "No fue posible guardar el proveedor."
            }
            return nil
        }
    }

    private func makeRequest() -> BusinessProcurementSupplierWriteRequest {
        let terms: BusinessProcurementPaymentTermsRequest
        switch paymentTermsKind {
        case .immediate:
            terms = BusinessProcurementPaymentTermsRequest(
                mode: paymentTermsKind.rawValue,
                netDays: 0,
                label: nil,
                notes: optional(paymentTermsNotes)
            )
        case .netDays:
            terms = BusinessProcurementPaymentTermsRequest(
                mode: paymentTermsKind.rawValue,
                netDays: Int(normalized(netDaysText)),
                label: optional(paymentTermsLabel),
                notes: optional(paymentTermsNotes)
            )
        case .custom:
            terms = BusinessProcurementPaymentTermsRequest(
                mode: paymentTermsKind.rawValue,
                netDays: nil,
                label: optional(paymentTermsLabel),
                notes: optional(paymentTermsNotes)
            )
        }

        return BusinessProcurementSupplierWriteRequest(
            legalName: normalized(legalName),
            tradeName: optional(tradeName),
            identificationType: identificationKind == .none ? nil : identificationKind.rawValue,
            identificationNumber: identificationKind == .none ? nil : optional(identificationNumber),
            email: optional(email),
            phone: optional(phone),
            address: optional(address),
            categories: normalizedCategories,
            contacts: contacts.map { contact in
                BusinessProcurementSupplierContactRequest(
                    id: contact.serverId,
                    name: normalized(contact.name),
                    role: optional(contact.role),
                    email: optional(contact.email),
                    phone: optional(contact.phone),
                    isPrimary: contact.isPrimary,
                    notes: optional(contact.notes)
                )
            },
            paymentTerms: terms,
            defaultCurrency: profileCurrency,
            notes: optional(notes),
            expectedVersion: expectedVersion
        )
    }

    private var normalizedCategories: [String] {
        let values = categoriesText
            .split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { normalized(String($0)).lowercased() }
            .filter { !$0.isEmpty }
        return Array(Set(values)).sorted()
    }

    private var refreshMessage: String {
        "El proveedor cambió en el servidor. Cierra este formulario, actualiza el detalle e inténtalo nuevamente."
    }

    private func supplierErrorMessage(_ error: APIError) -> String {
        let code = error.code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch code {
        case "procurement_version_conflict", "procurement_version_precondition_required", "supplier_profile_version_changed",
             "supplier_profile_currency", "supplier_profile_review_changed", "supplier_profile_identity":
            needsRefresh = true
            return refreshMessage
        case "supplier_profile_match_review_required":
            return "Hay otros proveedores con ese nombre. Revisa las coincidencias en Admin."
        case "supplier_profile_shared_party":
            return "El proveedor comparte sus datos con un cliente. Conserva el nombre, el teléfono y el correo."
        case "supplier_profile_unchanged":
            return "La ficha no tiene cambios."
        case "supplier_link_archived":
            needsRefresh = true
            return "La ficha está vinculada. Consulta el proveedor principal en Admin."
        case "supplier_profile_category_removal", "supplier_profile_contact_review":
            return "Conserva las categorías y los contactos que ya están registrados."
        case "procurement_duplicate_supplier_identification":
            return "Ya existe un proveedor con esa identificación."
        default:
            return error.userMessage
        }
    }

    private func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func optional(_ value: String) -> String? {
        let value = normalized(value)
        return value.isEmpty ? nil : value
    }
}
