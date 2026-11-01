import Foundation
import Observation

struct CustomerDuplicateCandidate: Equatable, Identifiable, Sendable {
    let customer: BusinessCustomer
    let reason: String
    let matchedValue: String
    var id: String { customer.id }
    var title: String { "Ya existe un cliente parecido" }
    var message: String {
        "Encontramos a \(customer.displayName) con \(reason.lowercased()) \(matchedValue). Usa ese cliente para no partir su historial, ventas, comprobantes y cuentas por cobrar."
    }
}

@MainActor
@Observable
class CustomerCreateViewModel {
    var identificationType: BusinessCustomerIdentificationType = .cedula {
        didSet { if oldValue != identificationType { draftChanged() } }
    }
    var identificationNumber = "" { didSet { if oldValue != identificationNumber { draftChanged() } } }
    var displayName = "" { didSet { if oldValue != displayName { draftChanged() } } }
    var email = "" { didSet { if oldValue != email { draftChanged() } } }
    var phone = "" { didSet { if oldValue != phone { draftChanged() } } }
    var address = "" { didSet { if oldValue != address { draftChanged() } } }
    private var readAccess = BusinessReadAccessState()
    private var readGeneration: UInt64?
    private var storedCustomer: BusinessCustomer?
    private var storedDuplicate: CustomerDuplicateCandidate?
    private var duplicateQuery: String?
    private var draftRevision: UInt64 = 0
    private var operationId: UUID?
    private var projectionRevision: UInt64?
    private var contextInvalidated = false
    private var lastWriteAttempt: WriteAttempt?
    private let organizationId: String
    private let repository: any CustomersRepository
    private let effectivePermissions: Set<String>?
    private let contextIsCurrent: () -> Bool
    private let onAccessDenied: (APIError) -> Void
    var errorMessage: String?
    var infoMessage: String?

    private struct Operation {
        let id: UUID
        let generation: UInt64
        let revision: UInt64
    }
    private struct WriteAttempt {
        let request: CreateCustomerRequest
        let key: IdempotencyKey
    }
    private struct DuplicateRead {
        let candidate: CustomerDuplicateCandidate
        let query: String
    }
    private enum FlowError: Error { case invalidSearch, invalidReceipt }

    init(organizationId: String, customersRepository: any CustomersRepository,
         effectivePermissions: Set<String>? = nil,
         isContextCurrent: @escaping () -> Bool = { true },
         onAccessDenied: @escaping (APIError) -> Void = { _ in }) {
        self.organizationId = organizationId
        self.repository = customersRepository
        self.effectivePermissions = effectivePermissions
        self.contextIsCurrent = isContextCurrent
        self.onAccessDenied = onAccessDenied
    }

    var isSaving: Bool { operationId != nil }
    var isAccessDenied: Bool { readAccess.isDenied || !canPresentForm }
    var canPresentForm: Bool {
        !contextInvalidated && contextIsCurrent() && !normalized(organizationId).isEmpty
            && (effectivePermissions.map { $0.contains("business.full_access") } ?? true)
    }
    private var hasCurrentProjection: Bool {
        guard let readGeneration else { return false }
        return canPresentForm && projectionRevision == draftRevision && readAccess.acceptsUpdate(readGeneration)
    }
    var createdCustomer: BusinessCustomer? { hasCurrentProjection ? storedCustomer : nil }
    var duplicateCandidate: CustomerDuplicateCandidate? { hasCurrentProjection ? storedDuplicate : nil }
    var canSave: Bool {
        canPresentForm && !isSaving && identificationType != .finalConsumer
            && !normalized(displayName).isEmpty
            && !normalizedIdentification(identificationNumber, type: identificationType).isEmpty
    }
    var canUseDuplicateCandidate: Bool { duplicateCandidate != nil && !isSaving }
    var canConfirmDuplicateCreation: Bool { canSave && canUseDuplicateCandidate }

    func canPublish(_ customer: BusinessCustomer) -> Bool {
        !isSaving && createdCustomer == customer && hasCurrentProjection
    }

    func save() async -> BusinessCustomer? { await save(allowDuplicate: false) }
    func saveIgnoringDuplicateWarning() async -> BusinessCustomer? { await save(allowDuplicate: true) }

    // Retained synchronous contract; native selection uses selectDuplicateCandidate to re-read.
    func useDuplicateCandidate() -> BusinessCustomer? {
        guard canUseDuplicateCandidate, let customer = duplicateCandidate?.customer else { return nil }
        storedCustomer = customer
        errorMessage = nil
        infoMessage = "Usando cliente existente para mantener su historial junto."
        return customer
    }

    func selectDuplicateCandidate() async -> BusinessCustomer? {
        guard !Task.isCancelled, canUseDuplicateCandidate,
              let candidate = duplicateCandidate, let query = duplicateQuery else { return nil }
        let op = beginOperation()
        defer { finish(op) }
        do {
            let customers = try await search(query, operation: op)
            try requireCurrent(op)
            guard let current = customers.first(where: { $0.id == candidate.id }),
                  current.identificationType != .finalConsumer else {
                errorMessage = "El cliente ya no está disponible. Vuelve a buscarlo."
                return nil
            }
            guard readAccess.acceptRead(op.generation) else { return nil }
            readGeneration = op.generation
            projectionRevision = op.revision
            storedDuplicate = .init(customer: current, reason: candidate.reason, matchedValue: candidate.matchedValue)
            duplicateQuery = query
            guard current == candidate.customer else {
                infoMessage = "El cliente cambió. Revísalo antes de seleccionarlo."
                return nil
            }
            storedCustomer = current
            infoMessage = "Usando cliente existente para mantener su historial junto."
            return current
        } catch {
            handle(error, operation: op, writeStarted: false)
            return nil
        }
    }

    func clearSensitiveProjections() {
        draftRevision &+= 1
        clearRead()
        errorMessage = nil
        infoMessage = nil
        lastWriteAttempt = nil
        identificationType = .cedula
        identificationNumber = ""
        displayName = ""
        email = ""
        phone = ""
        address = ""
    }

    func invalidateContext() {
        contextInvalidated = true
        clearSensitiveProjections()
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard let apiError = error as? APIError, BusinessReadAccessState.isDenial(apiError) else { return false }
        readAccess.deny()
        clearSensitiveProjections()
        errorMessage = BusinessReadAccessState.restrictedMessage
        onAccessDenied(apiError)
        return true
    }

    private func save(allowDuplicate: Bool) async -> BusinessCustomer? {
        guard !Task.isCancelled, !isSaving else { return nil }
        guard canPresentForm else {
            clearSensitiveProjections()
            errorMessage = BusinessReadAccessState.restrictedMessage
            return nil
        }
        guard canSave else { errorMessage = validationMessage(); return nil }
        let confirmedDuplicate = allowDuplicate ? duplicateCandidate : nil
        if allowDuplicate && confirmedDuplicate == nil {
            clearRead()
            infoMessage = nil
            errorMessage = "Vuelve a comprobar los posibles duplicados antes de confirmar."
            return nil
        }
        let request = CreateCustomerRequest(displayName: normalized(displayName), identificationType: identificationType,
            identificationNumber: normalized(identificationNumber), email: emptyToNil(email),
            phone: emptyToNil(phone), address: emptyToNil(address))
        let op = beginOperation()
        var writeStarted = false
        defer { finish(op) }
        do {
            let duplicate = try await findDuplicate(in: request, operation: op)
            try requireCurrent(op)
            guard readAccess.acceptRead(op.generation) else { return nil }
            readGeneration = op.generation
            projectionRevision = op.revision
            if let duplicate, !allowDuplicate || duplicate.candidate.customer != confirmedDuplicate?.customer {
                storedDuplicate = duplicate.candidate
                duplicateQuery = duplicate.query
                infoMessage = "Revisa el cliente existente antes de crear otro."
                return nil
            }
            try requireCurrent(op)
            let key: IdempotencyKey
            if let attempt = lastWriteAttempt, attempt.request == request { key = attempt.key }
            else { key = .generate(prefix: "customer-create") }
            lastWriteAttempt = .init(request: request, key: key)
            writeStarted = true
            let response = try await repository.create(organizationId: organizationId, idempotencyKey: key, request: request)
            try requireCurrent(op)
            guard !normalized(response.customer.id).isEmpty,
                  response.customer.identificationType != .finalConsumer else { throw FlowError.invalidReceipt }
            storedCustomer = response.customer
            storedDuplicate = nil
            duplicateQuery = nil
            lastWriteAttempt = nil
            infoMessage = response.idempotencyReplayed == true
                ? "Cliente recuperado de un intento anterior." : "Cliente creado correctamente."
            return response.customer
        } catch {
            handle(error, operation: op, writeStarted: writeStarted)
            return nil
        }
    }

    private func beginOperation() -> Operation {
        let op = Operation(id: UUID(), generation: readAccess.generation, revision: draftRevision)
        operationId = op.id
        clearRead()
        errorMessage = nil
        infoMessage = nil
        return op
    }
    private func finish(_ op: Operation) {
        if operationId == op.id {
            operationId = nil
            if Task.isCancelled { clearRead(); infoMessage = nil }
        }
    }
    private func requireCurrent(_ op: Operation) throws {
        guard isCurrent(op), !Task.isCancelled else { throw CancellationError() }
    }
    private func isCurrent(_ op: Operation) -> Bool {
        canPresentForm && operationId == op.id && op.revision == draftRevision && readAccess.isCurrent(op.generation)
    }
    private func handle(_ error: Error, operation op: Operation, writeStarted: Bool) {
        guard isCurrent(op) else { return }
        clearRead()
        infoMessage = nil
        guard !Task.isCancelled, !(error is CancellationError) else { errorMessage = nil; return }
        if recordAccessFailure(error) { return }
        errorMessage = writeStarted
            ? "No se pudo confirmar el guardado. Vuelve a intentarlo para comprobarlo."
            : "No se pudo comprobar si el cliente ya existe. Vuelve a intentarlo."
    }
    private func clearRead() {
        readGeneration = nil
        projectionRevision = nil
        storedCustomer = nil
        storedDuplicate = nil
        duplicateQuery = nil
    }
    private func draftChanged() {
        draftRevision &+= 1
        clearRead()
        infoMessage = nil
        errorMessage = nil
    }

    private func search(_ query: String, operation op: Operation) async throws -> [BusinessCustomer] {
        try requireCurrent(op)
        let response = try await repository.search(organizationId: organizationId, query: query, limit: 8)
        try requireCurrent(op)
        let ids = response.customers.map(\.id)
        guard Set(ids).count == ids.count,
              response.customers.allSatisfy({ !normalized($0.id).isEmpty
                  && ($0.status == nil || $0.status?.lowercased() == "active") }) else { throw FlowError.invalidSearch }
        return response.customers
    }
    private func findDuplicate(in request: CreateCustomerRequest, operation op: Operation) async throws -> DuplicateRead? {
        let identification = normalizedIdentification(request.identificationNumber, type: request.identificationType)
        if !identification.isEmpty {
            let customers = try await search(identification, operation: op)
            if let match = customers.first(where: { $0.identificationType != .finalConsumer
                && $0.identificationType == request.identificationType
                && normalizedIdentification($0.identificationNumber, type: $0.identificationType) == identification }) {
                return .init(candidate: .init(customer: match, reason: request.identificationType.displayName,
                    matchedValue: request.identificationNumber), query: identification)
            }
        }
        let emailKey = normalized(request.email ?? "").lowercased()
        if !emailKey.isEmpty {
            let customers = try await search(emailKey, operation: op)
            if let match = customers.first(where: { $0.identificationType != .finalConsumer
                && normalized($0.email ?? "").lowercased() == emailKey }) {
                return .init(candidate: .init(customer: match, reason: "Correo", matchedValue: emailKey), query: emailKey)
            }
        }
        let phoneKey = normalized(request.phone ?? "").filter(\.isNumber)
        if phoneKey.count >= 7 {
            let query = normalized(request.phone ?? "")
            let customers = try await search(query, operation: op)
            if let match = customers.first(where: { $0.identificationType != .finalConsumer
                && normalized($0.phone ?? "").filter(\.isNumber) == phoneKey }) {
                return .init(candidate: .init(customer: match, reason: "Teléfono", matchedValue: query), query: query)
            }
        }
        return nil
    }
    private func validationMessage() -> String {
        if normalized(displayName).isEmpty { return "Ingresa el nombre del cliente." }
        if normalized(identificationNumber).isEmpty { return "Ingresa la identificación del cliente." }
        return "Revisa los datos del cliente."
    }
    private func normalized(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func emptyToNil(_ value: String) -> String? {
        let trimmed = normalized(value)
        return trimmed.isEmpty ? nil : trimmed
    }
    private func normalizedIdentification(_ value: String, type: BusinessCustomerIdentificationType) -> String {
        let trimmed = normalized(value)
        switch type {
        case .cedula, .ruc, .finalConsumer: return trimmed.filter(\.isNumber)
        case .passport, .foreign, .unknown: return trimmed.uppercased().filter { $0.isLetter || $0.isNumber }
        }
    }
}
