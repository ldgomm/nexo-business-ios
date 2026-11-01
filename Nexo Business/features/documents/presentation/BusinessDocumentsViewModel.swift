//
//  BusinessDocumentsViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 16/6/26.
//
import Foundation
import Observation

@MainActor
@Observable
class BusinessDocumentsViewModel {
    private var readAccess = BusinessReadAccessState()
    var isAccessDenied: Bool { readAccess.isDenied || (nativeReadLifetime && !contextIsCurrent) }
    var accessGeneration: UInt64 { nativeReadLifetime ? nativeEpoch : readAccess.generation }
    private let saleId: String
    private let saleBranchId: String
    private let salesRepository: SalesRepository?
    private let onAccessDenied: (APIError) -> Void
    private var storedHasVerifiedDocumentList = false
    private(set) var hasVerifiedDocumentList: Bool {
        get { nativeReadLifetime && !hasAuthorizedRead ? false : storedHasVerifiedDocumentList }
        set { storedHasVerifiedDocumentList = newValue }
    }
    private var storedDocuments: [BusinessDocument] = []
    private(set) var documents: [BusinessDocument] {
        get { nativeReadLifetime && !hasAuthorizedRead ? [] : storedDocuments }
        set { storedDocuments = newValue }
    }
    private(set) var isLoading = false
    private(set) var isGeneratingInternalTicket = false
    private(set) var isRegisteringPhysicalSaleNote = false
    private(set) var isIssuingElectronicInvoice = false
    var physicalSaleNoteNumber = ""
    var note = ""
    var errorMessage: String?
    var infoMessage: String?
    private(set) var serverInvoiceBlockerMessage: String?

    let organizationId: String
    private var storedSale: BusinessSale?
    private(set) var sale: BusinessSale? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedSale }
        set { storedSale = newValue }
    }
    let effectivePermissions: Set<String>
    let branchId: String?
    let activityId: String?
    let revisions: BusinessRevisions?

    private let repository: BusinessDocumentsRepository

    init(
        organizationId: String,
        sale: BusinessSale,
        effectivePermissions: Set<String>,
        branchId: String? = nil,
        activityId: String? = nil,
        revisions: BusinessRevisions? = nil,
        documentsRepository: BusinessDocumentsRepository,
        salesRepository: SalesRepository? = nil,
        isContextCurrent: @escaping () -> Bool = { true },
        onAccessDenied: @escaping (APIError) -> Void = { _ in }
    ) {
        self.organizationId = organizationId
        self.storedSale = sale
        self.saleId = sale.id
        self.saleBranchId = sale.branchId
        self.salesRepository = salesRepository
        self.onAccessDenied = onAccessDenied
        self.parentIsCurrent = isContextCurrent
        self.effectivePermissions = effectivePermissions
        self.branchId = branchId ?? sale.branchId
        self.activityId = activityId ?? sale.activityId
        self.revisions = revisions
        self.repository = documentsRepository
    }

    private var nativeReadLifetime = false
    private var nativeEpoch: UInt64 = 0
    private var nativePublishedEpoch: UInt64?
    private var nativeReadRequest: UUID?
    private var nativeSuspended = false
    private var nativeInvalidated = false
    private var nativeOutcomeReadStore: SaleCommandOutcomeStore?
    private var nativeOutcomeReadSnapshot: SaleCommandOutcomeStore.Snapshot?
    private let parentIsCurrent: () -> Bool

    struct ElectronicDetailContext: Equatable {
        let id: UUID
        let document: BusinessDocument
        fileprivate let generation: UInt64
        fileprivate let access: UInt64
    }
    private(set) var activeElectronicDetailContext: ElectronicDetailContext?

    private func beginElectronicDetail(for document: BusinessDocument) -> ElectronicDetailContext? {
        guard nativeReadLifetime, !Task.isCancelled, hasAuthorizedRead, !isBusy,
              activeElectronicDetailContext == nil, document.isElectronicInvoiceForBusinessUI,
              storedDocuments.contains(document), nativeDocumentMatches(document) else { return nil }
        let context = ElectronicDetailContext(id: UUID(), document: document,
            generation: nativeEpoch, access: readAccess.generation)
        activeElectronicDetailContext = context
        return context
    }

    // Keep route lifetime separate from the journal stamp of the parent's read.
    func electronicDetailContextIsCurrent(_ context: ElectronicDetailContext) -> Bool {
        nativeReadLifetime && activeElectronicDetailContext == context
            && documentLifetimeIsCurrent(context.generation) && !readAccess.isDenied
            && context.access == readAccess.generation && nativePublishedEpoch == nativeEpoch
            && nativeReadRequest == nil && !hasPendingDocumentCommand && nativeDocumentOperation == nil
            && storedSale != nil && storedHasVerifiedDocumentList
            && storedDocuments.contains(context.document) && nativeDocumentMatches(context.document)
    }

    func finishElectronicDetail(_ context: ElectronicDetailContext) async {
        guard nativeReadLifetime, activeElectronicDetailContext == context else { return }
        let canReload = electronicDetailContextIsCurrent(context)
        retireNativeDocuments()
        guard canReload, !Task.isCancelled else { return }
        await resume()
    }

    private init(source: BusinessDocumentsViewModel) {
        organizationId = source.organizationId
        saleId = source.saleId
        saleBranchId = source.saleBranchId
        effectivePermissions = source.effectivePermissions
        branchId = source.branchId
        activityId = source.activityId
        revisions = source.revisions
        repository = source.repository
        salesRepository = source.salesRepository
        parentIsCurrent = source.parentIsCurrent
        onAccessDenied = source.onAccessDenied
        nativeReadLifetime = true
    }

    func makeNativeDocumentModel() -> BusinessDocumentsViewModel {
        BusinessDocumentsViewModel(source: self)
    }

    var contextIsCurrent: Bool {
        !nativeInvalidated && parentIsCurrent()
            && [organizationId, saleId, saleBranchId].allSatisfy {
                !$0.isEmpty && $0 == normalized($0) && $0.rangeOfCharacter(from: .controlCharacters) == nil
            }
            && branchId == saleBranchId
            && (activityId == nil || activityId?.isEmpty == false)
    }

    var hasAuthorizedRead: Bool {
        guard nativeReadLifetime else { return !readAccess.isDenied && storedSale != nil }
        return contextIsCurrent && !nativeSuspended && !readAccess.isDenied
            && nativeReadRequest == nil && nativePublishedEpoch == nativeEpoch
            && storedSale != nil && storedHasVerifiedDocumentList
            && documentOutcomeIsCurrent(nativeOutcomeReadSnapshot, store: nativeOutcomeReadStore)
    }

    var hasPendingDocumentCommand: Bool {
        isGeneratingInternalTicket || isRegisteringPhysicalSaleNote || isIssuingElectronicInvoice
    }

    var documentReadMessage: String {
        if salesRepository == nil {
            return "Vuelve al detalle de la venta para consultar los comprobantes."
        }
        if let store = salesRepository?.commandOutcomeStore {
            guard let current = try? store.snapshot(organizationId: organizationId, saleId: saleId) else {
                return "No se pudo comprobar el estado de las operaciones de esta venta."
            }
            if current.isPending {
                return "Hay una operación de esta venta cuyo resultado sigue pendiente de confirmar."
            }
        }
        return "Actualiza para comprobar la venta y sus documentos antes de continuar."
    }

    private func documentOutcomeIsCurrent(_ snapshot: SaleCommandOutcomeStore.Snapshot?, store: SaleCommandOutcomeStore?) -> Bool {
        guard store === salesRepository?.commandOutcomeStore else { return false }
        guard let store else { return true }
        guard let snapshot, !snapshot.isPending,
              let current = try? store.snapshot(organizationId: organizationId, saleId: saleId) else { return false }
        return current == snapshot
    }

    private func documentLifetimeIsCurrent(_ generation: UInt64) -> Bool {
        nativeReadLifetime && !Task.isCancelled && contextIsCurrent && !nativeSuspended && generation == nativeEpoch
    }

    private func documentUpdatesAreCurrent(_ generation: UInt64) -> Bool {
        guard nativeReadLifetime else { return readAccess.acceptsUpdate(generation) }
        return documentLifetimeIsCurrent(generation) && hasAuthorizedRead
    }

    private func documentRequestIsCurrent(_ generation: UInt64) -> Bool {
        nativeReadLifetime ? documentUpdatesAreCurrent(generation) : readAccess.isCurrent(generation)
    }

    private func retireNativeDocuments() {
        activeElectronicDetailContext = nil
        nativeEpoch &+= 1
        nativePublishedEpoch = nil
        nativeReadRequest = nil
        nativeOutcomeReadStore = nil
        nativeOutcomeReadSnapshot = nil
        storedSale = nil
        storedDocuments = []
        storedHasVerifiedDocumentList = false
        note = ""
        physicalSaleNoteNumber = ""
        errorMessage = nil
        infoMessage = nil
        serverInvoiceBlockerMessage = nil
        isLoading = false
    }

    func resume() async {
        guard nativeReadLifetime else { if shouldLoadOnAppear { await load() }; return }
        guard !nativeInvalidated else { return }
        nativeSuspended = false
        if let context = activeElectronicDetailContext, electronicDetailContextIsCurrent(context) { return }
        if !hasAuthorizedRead && nativeReadRequest == nil { await loadNativeDocuments() }
    }

    func suspend() {
        guard nativeReadLifetime else { return }
        nativeSuspended = true
        retireNativeDocuments()
    }

    func invalidateContext() {
        guard nativeReadLifetime else { return }
        nativeInvalidated = true
        retireNativeDocuments()
    }

    func returnFromDocumentDetail(generation: UInt64) async {
        guard nativeReadLifetime, canPresentResult(from: generation) else { return }
        await loadNativeDocuments()
    }

    private func nativeDocumentMatches(_ document: BusinessDocument) -> Bool {
        !document.id.isEmpty && document.id == normalized(document.id)
            && !document.documentId.isEmpty && document.documentId == normalized(document.documentId)
            && document.saleId == saleId
            && (document.organizationId == nil || document.organizationId == organizationId)
            && (document.branchId == nil || document.branchId == saleBranchId)
    }

    private enum NativeDocumentReadFailure: Error { case scope, journal }

    private func loadNativeDocuments() async {
        guard !Task.isCancelled, !isLoading, !hasPendingDocumentCommand else { return }
        guard contextIsCurrent, !nativeSuspended else { retireNativeDocuments(); return }
        guard canViewDocuments else {
            restrictAccess()
            errorMessage = "No tienes permiso para consultar comprobantes."
            return
        }
        retireNativeDocuments()
        guard let salesRepository else {
            errorMessage = documentReadMessage
            return
        }
        let request = UUID(), generation = nativeEpoch, access = readAccess.generation
        let outcomeStore = salesRepository.commandOutcomeStore
        nativeReadRequest = request
        isLoading = true
        defer {
            if nativeReadRequest == request {
                nativeReadRequest = nil
                isLoading = false
            }
        }
        do {
            let outcomeSnapshot = try outcomeStore?.snapshot(organizationId: organizationId, saleId: saleId)
            guard documentOutcomeIsCurrent(outcomeSnapshot, store: outcomeStore) else { throw NativeDocumentReadFailure.journal }
            let saleResponse = try await salesRepository.getSale(organizationId: organizationId, saleId: saleId)
            guard nativeReadRequest == request, documentLifetimeIsCurrent(generation) else { return }
            guard documentOutcomeIsCurrent(outcomeSnapshot, store: outcomeStore) else { throw NativeDocumentReadFailure.journal }
            let preparedSale = saleResponse.sale
            guard matchesSale(preparedSale), activityId == nil || preparedSale.activityId == activityId else {
                throw NativeDocumentReadFailure.scope
            }
            let response = try await repository.listElectronicDocuments(
                organizationId: organizationId, filters: BusinessElectronicDocumentFilters(saleId: saleId, limit: 25))
            guard nativeReadRequest == request, documentLifetimeIsCurrent(generation) else { return }
            guard documentOutcomeIsCurrent(outcomeSnapshot, store: outcomeStore) else { throw NativeDocumentReadFailure.journal }
            let loaded = [preparedSale.primaryElectronicDocument].compactMap { $0 } + response.documents
            guard loaded.allSatisfy(nativeDocumentMatches) else { throw NativeDocumentReadFailure.scope }
            guard readAccess.acceptRead(access) else { return }
            storedDocuments = uniqueDocuments(loaded)
            storedSale = BusinessDocument.bestElectronicInvoice(in: storedDocuments).map {
                preparedSale.replacingElectronicDocument($0)
            } ?? preparedSale
            storedHasVerifiedDocumentList = true
            nativeOutcomeReadStore = outcomeStore
            nativeOutcomeReadSnapshot = outcomeSnapshot
            nativePublishedEpoch = generation
            nativeReadRequest = nil
            isLoading = false
        } catch {
            guard nativeReadRequest == request, documentLifetimeIsCurrent(generation) else { return }
            if recordAccessFailure(error) { return }
            errorMessage = error is NativeDocumentReadFailure
                ? "No se pudo verificar la venta y sus comprobantes. Actualiza antes de continuar."
                : (error as? APIError)?.userMessage ?? "No se pudieron consultar los comprobantes."
        }
    }

    private enum NativeDocumentAction: Equatable {
        case ticket, physical, invoice

        var journalCommand: SaleCommandOutcomeStore.Command {
            switch self {
            case .ticket: return .internalTicket
            case .physical: return .physicalSaleNote
            case .invoice: return .electronicInvoice
            }
        }
        var documentType: String {
            switch self {
            case .ticket: return "internal_ticket"
            case .physical: return "physical_sale_note"
            case .invoice: return "electronic_invoice"
            }
        }
        var keyPrefix: String {
            switch self {
            case .ticket: return "document-internal-ticket"
            case .physical: return "document-physical-sale-note"
            case .invoice: return "electronic-invoice-issue"
            }
        }
    }
    private enum NativeDocumentCommandFailure: Error { case binding }
    private var nativeDocumentOperation: UUID?

    private func ownsNativeDocumentOutcome(_ owner: UUID, generation: UInt64,
        sale: BusinessSale, store: SaleCommandOutcomeStore) -> Bool {
        guard nativeDocumentOperation == owner, documentLifetimeIsCurrent(generation),
              !readAccess.isDenied, nativePublishedEpoch == generation, storedSale == sale,
              nativeOutcomeReadStore === store, store === salesRepository?.commandOutcomeStore,
              let current = try? store.snapshot(organizationId: organizationId, saleId: saleId) else { return false }
        return current == SaleCommandOutcomeStore.Snapshot(owner: owner, isPending: true)
    }

    private func issueNativeDocument(_ action: NativeDocumentAction) async {
        guard !Task.isCancelled, !isBusy, hasAuthorizedRead, let sale,
              let store = nativeOutcomeReadStore, store === salesRepository?.commandOutcomeStore,
              let expectedSnapshot = nativeOutcomeReadSnapshot else { return }
        switch action {
        case .ticket:
            guard canGenerateInternalTicket else { errorMessage = internalTicketValidationMessage(); return }
        case .physical:
            guard canRegisterPhysicalSaleNote else { errorMessage = physicalSaleNoteValidationMessage(); return }
        case .invoice:
            guard canIssueElectronicInvoice else {
                errorMessage = electronicInvoiceBlockedReason ?? "No se puede emitir factura electrónica con el estado actual."
                return
            }
        }
        let owner = UUID(), generation = nativeEpoch
        let key = IdempotencyKey.generate(prefix: action.keyPrefix)
        let ticketRequest = GenerateInternalTicketRequest(note: emptyToNil(note))
        let physicalRequest = RegisterPhysicalSaleNoteRequest(
            physicalNumber: normalized(physicalSaleNoteNumber), note: emptyToNil(note))
        let invoiceRequest = IssueBusinessElectronicDocumentRequest()
        let invoiceBranch = branchId, invoiceActivity = activityId, invoiceRevisions = revisions
        nativeDocumentOperation = owner
        isGeneratingInternalTicket = action == .ticket
        isRegisteringPhysicalSaleNote = action == .physical
        isIssuingElectronicInvoice = action == .invoice
        errorMessage = nil
        infoMessage = nil
        defer {
            if nativeEpoch == generation && (Task.isCancelled || !contextIsCurrent) { retireNativeDocuments() }
            if nativeDocumentOperation == owner {
                nativeDocumentOperation = nil
                isGeneratingInternalTicket = false
                isRegisteringPhysicalSaleNote = false
                isIssuingElectronicInvoice = false
            }
        }
        do {
            try store.begin(organizationId: organizationId, saleId: saleId, owner: owner,
                command: action.journalCommand, idempotencyKey: key, expectedSnapshot: expectedSnapshot)
            guard ownsNativeDocumentOutcome(owner, generation: generation, sale: sale, store: store) else {
                throw NativeDocumentCommandFailure.binding
            }
            let document: BusinessDocument
            let message: String
            switch action {
            case .ticket:
                let response = try await repository.generateInternalTicket(organizationId: organizationId,
                    saleId: sale.id, idempotencyKey: key, request: ticketRequest)
                document = response.document
                message = response.idempotencyReplayed == true
                    ? "Ticket recuperado de un intento anterior." : "Ticket interno generado correctamente."
            case .physical:
                let response = try await repository.registerPhysicalSaleNote(organizationId: organizationId,
                    saleId: sale.id, idempotencyKey: key, request: physicalRequest)
                document = response.document
                message = response.idempotencyReplayed == true
                    ? "Nota de venta recuperada de un intento anterior." : "Nota de venta física registrada correctamente."
            case .invoice:
                guard let invoiceBranch, let invoiceActivity, let invoiceRevisions else {
                    throw NativeDocumentCommandFailure.binding
                }
                let response = try await repository.issueElectronicInvoice(organizationId: organizationId,
                    saleId: sale.id, branchId: invoiceBranch, activityId: invoiceActivity,
                    revisions: invoiceRevisions, idempotencyKey: key, request: invoiceRequest)
                document = response.document
                if response.idempotencyReplayed {
                    message = "Factura electrónica recuperada de un intento anterior. No se duplicó el comprobante."
                } else if response.authorized {
                    message = "Factura electrónica autorizada correctamente."
                } else if let error = BusinessDocumentTextSanitizer.sanitizedMessage(document.lastErrorMessage) {
                    message = "Factura emitida, pero requiere revisión: \(error)"
                } else if response.stoppedBeforeSri {
                    message = "Factura generada. Revisa readiness SRI antes de enviarla."
                } else {
                    message = "Factura electrónica enviada. Revisa el estado del comprobante."
                }
            }
            guard ownsNativeDocumentOutcome(owner, generation: generation, sale: sale, store: store),
                  nativeDocumentMatches(document), normalized(document.type).lowercased() == action.documentType else {
                throw NativeDocumentCommandFailure.binding
            }
            let completed = try store.complete(organizationId: organizationId, saleId: saleId, owner: owner)
            nativeOutcomeReadSnapshot = completed
            upsert(document)
            if action == .invoice {
                serverInvoiceBlockerMessage = nil
                storedSale = sale.replacingElectronicDocument(document)
            }
            infoMessage = message
        } catch {
            guard nativeDocumentOperation == owner, documentLifetimeIsCurrent(generation) else { return }
            if store === salesRepository?.commandOutcomeStore, recordAccessFailure(error) { return }
            retireNativeDocuments()
            errorMessage = "No se pudo confirmar el comprobante. Revisa el resultado de esta operación antes de emitir otro."
        }
    }

    var shouldLoadOnAppear: Bool {
        documents.isEmpty && !isLoading
    }

    var electronicInvoiceDocuments: [BusinessDocument] {
        documents.filter(\.isElectronicInvoiceForBusinessUI)
    }

    var latestElectronicInvoice: BusinessDocument? {
        BusinessDocument.bestElectronicInvoice(in: electronicInvoiceDocuments)
    }

    var hasElectronicInvoiceRegistered: Bool {
        !isAccessDenied && (latestElectronicInvoice != nil || sale?.hasElectronicDocumentRegistered == true)
    }

    var electronicInvoiceStatusText: String {
        guard !isAccessDenied, let sale else { return "Acceso restringido" }
        guard let document = latestElectronicInvoice else {
            return BusinessDocumentStatusPresentation.displayName(sale.effectiveDocumentStatus ?? "not_required")
        }

        return BusinessDocumentStatusPresentation.displayName(document.effectiveStatus)
    }

    var electronicInvoiceDescription: String {
        guard !isAccessDenied, let sale else { return "Acceso restringido" }
        guard let document = latestElectronicInvoice else {
            if let status = sale.effectiveDocumentStatus, !BusinessDocumentStatusPresentation.isMissingElectronicDocument(status) {
                return "La venta indica un comprobante electrónico en estado \(BusinessDocumentStatusPresentation.displayName(status)), pero todavía falta cargar el detalle documental."
            }
            return "Sin factura electrónica emitida. Esta venta puede estar cobrada y quedar como registro interno hasta que alguien con permiso emita el comprobante."
        }

        if BusinessDocumentStatusPresentation.isAuthorized(document.effectiveStatus) {
            return document.hasRide
                ? "Factura autorizada. Ya puedes ver o compartir RIDE y XML autorizado."
                : "Factura autorizada por el SRI, pero todavía falta generar el RIDE."
        }

        if let error = BusinessDocumentTextSanitizer.sanitizedMessage(document.lastErrorMessage) {
            return "Factura emitida, pero requiere revisión: \(error)"
        }

        if BusinessDocumentStatusPresentation.isError(document.effectiveStatus) {
            return "Factura emitida, pero no autorizada. Abre el detalle para revisar el motivo y el XML firmado."
        }

        return "Factura electrónica emitida. Abre el detalle para revisar estado SRI, RIDE, XML, correo y timeline."
    }

    var canViewDocuments: Bool {
        hasPermission(documentViewPermissions + documentActionPermissions)
    }

    var canGenerateInternalTicket: Bool {
        guard !isAccessDenied, let sale else { return false }
        return !sale.id.isEmpty &&
        !isBusy &&
        hasPermission(internalTicketPermissions)
    }

    var canRegisterPhysicalSaleNote: Bool {
        guard !isAccessDenied, let sale else { return false }
        return !sale.id.isEmpty &&
        !isBusy &&
        hasPermission(physicalSaleNotePermissions) &&
        !normalized(physicalSaleNoteNumber).isEmpty
    }

    var canIssueElectronicInvoice: Bool {
        guard !isAccessDenied, let sale else { return false }
        return !sale.id.isEmpty &&
        !isBusy &&
        !hasElectronicInvoiceRegistered &&
        BusinessDocumentStatusPresentation.isMissingElectronicDocument(sale.effectiveDocumentStatus) &&
        branchId?.isEmpty == false &&
        activityId?.isEmpty == false &&
        revisions != nil &&
        hasElectronicInvoiceIssuePermission &&
        serverInvoiceBlockerMessage == nil &&
        sale.electronicInvoiceReadiness.canIssue
    }

    var hasElectronicInvoiceIssuePermission: Bool {
        hasPermission(electronicInvoiceIssuePermissions)
    }

    var shouldShowElectronicInvoiceButton: Bool {
        guard !isAccessDenied, let sale else { return false }
        return !hasElectronicInvoiceRegistered &&
        BusinessDocumentStatusPresentation.isMissingElectronicDocument(sale.effectiveDocumentStatus) &&
        hasElectronicInvoiceIssuePermission
    }

    var electronicInvoiceBlockedReason: String? {
        guard !isAccessDenied, let sale else { return nil }
        if hasElectronicInvoiceRegistered {
            return nil
        }

        if !BusinessDocumentStatusPresentation.isMissingElectronicDocument(sale.effectiveDocumentStatus) {
            return nil
        }

        if let serverInvoiceBlockerMessage {
            return serverInvoiceBlockerMessage
        }

        if !sale.electronicInvoiceReadiness.canIssue {
            return sale.electronicInvoiceReadiness.primaryMessage
        }

        if !hasElectronicInvoiceIssuePermission {
            return "Tu usuario puede consultar comprobantes, pero no emitir factura electrónica. Pide al administrador activar Emitir factura electrónica."
        }

        if branchId?.isEmpty != false || activityId?.isEmpty != false || revisions == nil {
            return "Actualiza el contexto del negocio antes de emitir factura electrónica."
        }

        return nil
    }

    var hasAnyDocumentAction: Bool {
        !isAccessDenied && hasPermission(internalTicketPermissions + physicalSaleNotePermissions)
    }

    var hasElectronicInvoiceWarning: Bool {
        hasElectronicInvoiceIssuePermission
    }

    var isBusy: Bool {
        isLoading || isGeneratingInternalTicket || isRegisteringPhysicalSaleNote || isIssuingElectronicInvoice
            || (nativeReadLifetime && activeElectronicDetailContext != nil)
    }

    private var documentViewPermissions: [String] {
        [
            "business.documents.view",
            "documents.view",
            "business.electronic_documents.view",
            "electronic_documents.view",
            "documents.electronic_invoice.view"
        ]
    }

    private var documentActionPermissions: [String] {
        internalTicketPermissions + physicalSaleNotePermissions + electronicInvoiceIssuePermissions
    }

    private var internalTicketPermissions: [String] {
        [
            "business.documents.issue_internal_ticket",
            "documents.issue_internal_ticket"
        ]
    }

    private var physicalSaleNotePermissions: [String] {
        [
            "business.documents.register_physical_sale_note",
            "documents.register_physical_sale_note"
        ]
    }

    private var electronicInvoiceIssuePermissions: [String] {
        [
            "business.documents.issue_electronic_invoice",
            "documents.issue_electronic_invoice",
            "documents.electronic_invoice.issue",
            "electronic_documents.issue",
            "business.electronic_documents.issue"
        ]
    }

    func load() async {
        if nativeReadLifetime { await loadNativeDocuments(); return }
        guard canViewDocuments else {
            restrictAccess()
            errorMessage = "No tienes permiso para consultar comprobantes."
            return
        }
        guard !isLoading else { return }
        guard isAccessDenied || !isBusy else { return }
        isLoading = true
        let generation = accessGeneration
        let wasDenied = isAccessDenied
        hasVerifiedDocumentList = false
        errorMessage = nil
        infoMessage = nil
        defer { isLoading = false }

        var preparedSale = sale
        if wasDenied {
            guard let salesRepository else {
                errorMessage = "Vuelve al detalle y actualiza la venta para comprobar el acceso."
                return
            }
            do {
                let response = try await salesRepository.getSale(organizationId: organizationId, saleId: saleId)
                guard documentRequestIsCurrent(generation) else { return }
                guard matchesSale(response.sale) else {
                    errorMessage = "La consulta no devolvió la venta esperada. Actualiza el detalle."
                    return
                }
                preparedSale = response.sale
            } catch {
                guard documentRequestIsCurrent(generation), !recordAccessFailure(error) else { return }
                handleLoadFailure(error)
                return
            }
        }
        guard let preparedSale else { return }

        do {
            let response = try await repository.listElectronicDocuments(
                organizationId: organizationId,
                filters: BusinessElectronicDocumentFilters(saleId: saleId, limit: 25)
            )
            guard documentRequestIsCurrent(generation) else { return }
            let loaded = uniqueDocuments([preparedSale.primaryElectronicDocument].compactMap { $0 } + response.documents)
            guard readAccess.acceptRead(generation) else { return }
            documents = loaded
            self.sale = preparedSale
            if let latestElectronicInvoice {
                self.sale = preparedSale.replacingElectronicDocument(latestElectronicInvoice)
            }
            hasVerifiedDocumentList = true
        } catch {
            guard documentRequestIsCurrent(generation), !recordAccessFailure(error) else { return }
            if !wasDenied {
                documents = uniqueDocuments(documents + [preparedSale.primaryElectronicDocument].compactMap { $0 })
            }
            handleLoadFailure(error)
        }
    }

    func generateInternalTicket() async {
        if nativeReadLifetime, salesRepository?.commandOutcomeStore != nil {
            await issueNativeDocument(.ticket); return
        }
        guard !isBusy else { return }
        guard !isAccessDenied, let sale else {
            errorMessage = BusinessReadAccessState.restrictedMessage
            return
        }
        let generation = accessGeneration
        guard canGenerateInternalTicket else {
            errorMessage = internalTicketValidationMessage()
            return
        }

        isGeneratingInternalTicket = true
        errorMessage = nil
        infoMessage = nil

        defer {
            isGeneratingInternalTicket = false
        }

        do {
            let response = try await repository.generateInternalTicket(
                organizationId: organizationId,
                saleId: sale.id,
                idempotencyKey: .generate(prefix: "document-internal-ticket"),
                request: GenerateInternalTicketRequest(
                    note: emptyToNil(note)
                )
            )
            guard documentUpdatesAreCurrent(generation) else { return }
            if nativeReadLifetime && !nativeDocumentMatches(response.document) {
                retireNativeDocuments()
                errorMessage = "La respuesta no corresponde a los documentos de esta venta."
                return
            }
            upsert(response.document)
            infoMessage = response.idempotencyReplayed == true
                ? "Ticket recuperado de un intento anterior."
                : "Ticket interno generado correctamente."
        } catch {
            guard documentRequestIsCurrent(generation), !recordAccessFailure(error) else { return }
            if nativeReadLifetime { retireNativeDocuments() }
            handleLoadFailure(error)
        }
    }

    func registerPhysicalSaleNote() async {
        if nativeReadLifetime, salesRepository?.commandOutcomeStore != nil {
            await issueNativeDocument(.physical); return
        }
        guard !isBusy else { return }
        guard !isAccessDenied, let sale else {
            errorMessage = BusinessReadAccessState.restrictedMessage
            return
        }
        let generation = accessGeneration
        guard canRegisterPhysicalSaleNote else {
            errorMessage = physicalSaleNoteValidationMessage()
            return
        }

        isRegisteringPhysicalSaleNote = true
        errorMessage = nil
        infoMessage = nil

        defer {
            isRegisteringPhysicalSaleNote = false
        }

        do {
            let response = try await repository.registerPhysicalSaleNote(
                organizationId: organizationId,
                saleId: sale.id,
                idempotencyKey: .generate(prefix: "document-physical-sale-note"),
                request: RegisterPhysicalSaleNoteRequest(
                    physicalNumber: normalized(physicalSaleNoteNumber),
                    note: emptyToNil(note)
                )
            )
            guard documentUpdatesAreCurrent(generation) else { return }
            if nativeReadLifetime && !nativeDocumentMatches(response.document) {
                retireNativeDocuments()
                errorMessage = "La respuesta no corresponde a los documentos de esta venta."
                return
            }
            upsert(response.document)
            infoMessage = response.idempotencyReplayed == true
                ? "Nota de venta recuperada de un intento anterior."
                : "Nota de venta física registrada correctamente."
        } catch {
            guard documentRequestIsCurrent(generation), !recordAccessFailure(error) else { return }
            if nativeReadLifetime { retireNativeDocuments() }
            handleLoadFailure(error)
        }
    }

    func issueElectronicInvoice() async {
        if nativeReadLifetime, salesRepository?.commandOutcomeStore != nil {
            await issueNativeDocument(.invoice); return
        }
        guard !isBusy else { return }
        guard !isAccessDenied, let sale else {
            errorMessage = BusinessReadAccessState.restrictedMessage
            return
        }
        let generation = accessGeneration
        guard canIssueElectronicInvoice else {
            errorMessage = electronicInvoiceBlockedReason ?? "No se puede emitir factura electrónica con el estado actual."
            return
        }

        guard let branchId, let activityId, let revisions else {
            errorMessage = "Actualiza el contexto del negocio antes de emitir factura electrónica."
            return
        }

        isIssuingElectronicInvoice = true
        errorMessage = nil
        infoMessage = nil

        defer {
            isIssuingElectronicInvoice = false
        }

        do {
            let response = try await repository.issueElectronicInvoice(
                organizationId: organizationId,
                saleId: sale.id,
                branchId: branchId,
                activityId: activityId,
                revisions: revisions,
                idempotencyKey: .generate(prefix: "electronic-invoice-issue"),
                request: IssueBusinessElectronicDocumentRequest()
            )
            guard documentUpdatesAreCurrent(generation) else { return }
            if nativeReadLifetime && !nativeDocumentMatches(response.document) {
                retireNativeDocuments()
                errorMessage = "La respuesta no corresponde a los documentos de esta venta."
                return
            }
            serverInvoiceBlockerMessage = nil
            upsert(response.document)
            self.sale = sale.replacingElectronicDocument(response.document)

            if response.idempotencyReplayed {
                infoMessage = "Factura electrónica recuperada de un intento anterior. No se duplicó el comprobante."
            } else if response.authorized {
                infoMessage = "Factura electrónica autorizada correctamente."
            } else if let error = BusinessDocumentTextSanitizer.sanitizedMessage(response.document.lastErrorMessage) {
                infoMessage = "Factura emitida, pero requiere revisión: \(error)"
            } else if response.stoppedBeforeSri {
                infoMessage = "Factura generada. Revisa readiness SRI antes de enviarla."
            } else {
                infoMessage = "Factura electrónica enviada. Revisa el estado del comprobante."
            }
        } catch {
            guard documentRequestIsCurrent(generation), !recordAccessFailure(error) else { return }
            if nativeReadLifetime { retireNativeDocuments() }
            handleLoadFailure(error)
        }
    }

    func resetMessages() {
        errorMessage = isAccessDenied ? BusinessReadAccessState.restrictedMessage : nil
        infoMessage = nil
    }

    func makeElectronicDocumentDetailViewModel(for document: BusinessDocument, onDocumentMutated: (() async -> Void)? = nil) -> BusinessElectronicDocumentDetailViewModel? {
        guard !isAccessDenied, documents.contains(where: { sameDocument($0, document) }) else { return nil }
        let generation = accessGeneration
        let context = nativeReadLifetime ? beginElectronicDetail(for: document) : nil
        guard !nativeReadLifetime || context != nil else { return nil }
        return BusinessElectronicDocumentDetailViewModel(
            organizationId: organizationId,
            documentId: document.documentId,
            effectivePermissions: effectivePermissions,
            documentsRepository: repository,
            isContextCurrent: { [weak self] in
                guard let self else { return false }
                if let context { return self.electronicDetailContextIsCurrent(context) }
                return self.documentUpdatesAreCurrent(generation)
            },
            onDocumentMutated: { [weak self] in
                guard let self else { return }
                // Native routes refresh their parent when the destination is dismissed.
                guard context == nil, self.documentUpdatesAreCurrent(generation) else { return }
                await onDocumentMutated?()
            },
            onAccessDenied: { [weak self] error in
                guard let self else { return }
                if let context {
                    guard self.electronicDetailContextIsCurrent(context) else { return }
                } else {
                    guard self.documentUpdatesAreCurrent(generation) else { return }
                }
                self.recordAccessFailure(error)
            }
        )
    }

    func canPresentResult(from generation: UInt64) -> Bool {
        (!nativeReadLifetime || activeElectronicDetailContext == nil) && documentUpdatesAreCurrent(generation)
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard let apiError = error as? APIError, BusinessReadAccessState.isDenial(apiError) else { return false }
        restrictAccess()
        errorMessage = apiError.userMessage
        onAccessDenied(apiError)
        return true
    }

    private func restrictAccess() {
        if nativeReadLifetime { retireNativeDocuments() }
        readAccess.deny()
        sale = nil
        documents = []
        note = ""
        physicalSaleNoteNumber = ""
        serverInvoiceBlockerMessage = nil
        hasVerifiedDocumentList = false
        errorMessage = BusinessReadAccessState.restrictedMessage
        infoMessage = nil
    }

    private func matchesSale(_ value: BusinessSale) -> Bool {
        value.id == saleId && value.organizationId == organizationId && value.branchId == saleBranchId
    }

    private func handleLoadFailure(_ error: Error) {
        if isAccessDenied {
            errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription
            return
        }
        if let apiError = error as? APIError {
            handle(apiError: apiError)
        } else {
            errorMessage = error.localizedDescription
        }
    }

    private func upsert(_ document: BusinessDocument) {
        if let index = documents.firstIndex(where: { sameDocument($0, document) }) {
            documents[index] = document
        } else {
            documents.append(document)
        }
        documents = uniqueDocuments(documents)
    }

    private func uniqueDocuments(_ input: [BusinessDocument]) -> [BusinessDocument] {
        BusinessDocument.mergeUniquePreferBest(input)
    }

    private func sameDocument(_ lhs: BusinessDocument, _ rhs: BusinessDocument) -> Bool {
        BusinessDocument.isSameBusinessDocument(lhs, rhs)
    }

    private func sortDocuments(_ lhs: BusinessDocument, _ rhs: BusinessDocument) -> Bool {
        BusinessDocument.businessSort(lhs, rhs)
    }

    private func internalTicketValidationMessage() -> String {
        if !hasPermission(internalTicketPermissions) {
            return "No tienes permiso para generar ticket interno."
        }
        return "No se puede generar el ticket con el estado actual."
    }

    private func physicalSaleNoteValidationMessage() -> String {
        if !hasPermission(physicalSaleNotePermissions) {
            return "No tienes permiso para registrar nota de venta física."
        }

        if normalized(physicalSaleNoteNumber).isEmpty {
            return "Ingresa el número físico de la nota de venta."
        }

        return "No se puede registrar la nota de venta con el estado actual."
    }

    private func handle(apiError: APIError) {
        let rawMessage = apiError.serverMessage ?? apiError.userMessage

        if let invoiceBlocker = APIErrorHumanizer.electronicInvoiceTaxBlockerMessage(from: rawMessage) {
            serverInvoiceBlockerMessage = invoiceBlocker
            errorMessage = invoiceBlocker
            infoMessage = "Puedes cobrar la venta como registro interno. Para facturar, corrige el producto en catálogo y registra una nueva venta con configuración tributaria válida."
            return
        }

        errorMessage = apiError.userMessage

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
        let trimmed = normalized(value)
        return trimmed.isEmpty ? nil : trimmed
    }
}


@MainActor
@Observable
final class BusinessScopedDocumentsViewModel {
    let organizationId, branchId, activityId: String
    let saleId: String?
    private let repository: any BusinessDocumentsScopedReadRepository
    private let readAvailable: Bool
    private let isContextCurrent: () -> Bool
    private let isSurfaceActive: () -> Bool
    private var stored: BusinessScopedDocumentsResponse?
    private var active = false
    private var invalidated = false
    private var generation: UInt64 = 0
    private(set) var isLoading = false
    private(set) var isAccessDenied = false
    private(set) var errorMessage: String?

    init(organizationId: String, branchId: String, activityId: String, saleId: String? = nil,
         repository: any BusinessDocumentsScopedReadRepository, readAvailable: Bool,
         isContextCurrent: @escaping () -> Bool = { true }, isSurfaceActive: @escaping () -> Bool = { true }) {
        self.organizationId = organizationId; self.branchId = branchId; self.activityId = activityId; self.saleId = saleId
        self.repository = repository; self.readAvailable = readAvailable
        self.isContextCurrent = isContextCurrent; self.isSurfaceActive = isSurfaceActive
    }

    private var mayRead: Bool {
        active && !invalidated && readAvailable && isContextCurrent() && isSurfaceActive() &&
        BusinessDocumentsReadContract.request(organizationId: organizationId, branchId: branchId,
            activityId: activityId, saleId: saleId, limit: 250)
    }
    var hasAuthorizedRead: Bool { mayRead && stored != nil }
    var documents: [BusinessScopedDocument] { hasAuthorizedRead ? stored?.documents ?? [] : [] }
    var total: Int { hasAuthorizedRead ? stored?.total ?? 0 : 0 }
    var hasMore: Bool { hasAuthorizedRead && stored?.hasMore == true }

    func resume() async {
        guard !invalidated else { return }
        active = true
        await load()
    }
    func suspend() {
        generation &+= 1; active = false; stored = nil; isLoading = false; errorMessage = nil
    }
    func invalidateContext() { invalidated = true; suspend() }

    func load() async {
        generation &+= 1
        let epoch = generation
        stored = nil; errorMessage = nil; isAccessDenied = false; isLoading = false
        guard mayRead, !Task.isCancelled else { isAccessDenied = true; return }
        isLoading = true
        defer { if generation == epoch { isLoading = false } }
        do {
            let response = try await repository.listScopedDocuments(organizationId: organizationId,
                branchId: branchId, activityId: activityId, saleId: saleId, limit: 250)
            try Task.checkCancellation()
            guard generation == epoch, mayRead else { return }
            guard response.matches(organizationId: organizationId, branchId: branchId, activityId: activityId,
                saleId: saleId, limit: 250) else {
                throw APIError.decodingFailed("La respuesta no corresponde a los comprobantes solicitados.")
            }
            stored = response
        } catch {
            guard generation == epoch, mayRead else { return }
            stored = nil
            guard !(error is CancellationError), !Task.isCancelled else { return }
            if let api = error as? APIError,
               api.isUnauthorized || api == .missingAccessToken || BusinessReadAccessState.isDenial(api) {
                isAccessDenied = true
                errorMessage = "Ya no tienes acceso a los comprobantes de esta sucursal."
            } else {
                errorMessage = "No se pudieron consultar los comprobantes. Vuelve a actualizar."
            }
        }
    }
}


@MainActor
@Observable
final class BusinessScopedElectronicDocumentsViewModel {
    let organizationId, branchId, activityId: String
    let saleId: String?
    private let repository: any BusinessElectronicDocumentsScopedReadRepository
    private let readAvailable: Bool
    private let isContextCurrent: () -> Bool
    private let isSurfaceActive: () -> Bool
    private var stored: BusinessScopedElectronicDocumentsResponse?
    private var active = false
    private var invalidated = false
    private var generation: UInt64 = 0
    private(set) var isLoading = false
    private(set) var isAccessDenied = false
    private(set) var errorMessage: String?

    init(organizationId: String, branchId: String, activityId: String, saleId: String? = nil,
         repository: any BusinessElectronicDocumentsScopedReadRepository, readAvailable: Bool,
         isContextCurrent: @escaping () -> Bool = { true }, isSurfaceActive: @escaping () -> Bool = { true }) {
        self.organizationId = organizationId; self.branchId = branchId; self.activityId = activityId; self.saleId = saleId
        self.repository = repository; self.readAvailable = readAvailable
        self.isContextCurrent = isContextCurrent; self.isSurfaceActive = isSurfaceActive
    }

    private var mayRead: Bool {
        active && !invalidated && readAvailable && isContextCurrent() && isSurfaceActive() &&
        BusinessDocumentsReadContract.request(organizationId: organizationId, branchId: branchId,
            activityId: activityId, saleId: saleId, limit: 250)
    }
    var hasAuthorizedRead: Bool { mayRead && stored != nil }
    var documents: [BusinessScopedElectronicDocument] { hasAuthorizedRead ? stored?.documents ?? [] : [] }
    var total: Int { hasAuthorizedRead ? stored?.total ?? 0 : 0 }
    var hasMore: Bool { hasAuthorizedRead && stored?.hasMore == true }

    func resume() async {
        guard !invalidated else { return }
        active = true
        await load()
    }
    func suspend() {
        generation &+= 1; active = false; stored = nil; isLoading = false; errorMessage = nil
    }
    func invalidateContext() { invalidated = true; suspend() }

    func load() async {
        generation &+= 1
        let epoch = generation
        stored = nil; errorMessage = nil; isAccessDenied = false; isLoading = false
        guard mayRead, !Task.isCancelled else { isAccessDenied = true; return }
        isLoading = true
        defer { if generation == epoch { isLoading = false } }
        do {
            let response = try await repository.listScopedElectronicDocuments(organizationId: organizationId,
                branchId: branchId, activityId: activityId, saleId: saleId, limit: 250)
            try Task.checkCancellation()
            guard generation == epoch, mayRead else { return }
            guard response.matches(organizationId: organizationId, branchId: branchId, activityId: activityId,
                saleId: saleId, limit: 250) else {
                throw APIError.decodingFailed("La respuesta no corresponde a los documentos electrónicos solicitados.")
            }
            stored = response
        } catch {
            guard generation == epoch, mayRead else { return }
            stored = nil
            guard !(error is CancellationError), !Task.isCancelled else { return }
            if let api = error as? APIError,
               api.isUnauthorized || api == .missingAccessToken || BusinessReadAccessState.isDenial(api) {
                isAccessDenied = true
                errorMessage = "Ya no tienes acceso a los documentos electrónicos de esta sucursal."
            } else {
                errorMessage = "No se pudieron consultar los documentos electrónicos. Vuelve a actualizar."
            }
        }
    }
}


@MainActor
@Observable
final class BusinessScopedElectronicDocumentDetailViewModel {
    let organizationId, branchId, activityId: String
    let saleId: String?
    let documentId: String
    private let repository: any BusinessElectronicDocumentsScopedReadRepository
    private let readAvailable: Bool
    private let isContextCurrent: () -> Bool
    private let isSurfaceActive: () -> Bool
    private var stored: BusinessScopedElectronicDocumentDetail?
    private var active = false
    private var invalidated = false
    private var generation: UInt64 = 0
    private(set) var isLoading = false
    private(set) var isAccessDenied = false
    private(set) var errorMessage: String?

    init(organizationId: String, branchId: String, activityId: String, saleId: String? = nil, documentId: String,
         repository: any BusinessElectronicDocumentsScopedReadRepository, readAvailable: Bool,
         isContextCurrent: @escaping () -> Bool = { true }, isSurfaceActive: @escaping () -> Bool = { true }) {
        self.organizationId = organizationId; self.branchId = branchId; self.activityId = activityId; self.saleId = saleId
        self.documentId = documentId
        self.repository = repository; self.readAvailable = readAvailable
        self.isContextCurrent = isContextCurrent; self.isSurfaceActive = isSurfaceActive
    }

    private var mayRead: Bool {
        active && !invalidated && readAvailable && isContextCurrent() && isSurfaceActive() &&
        BusinessDocumentsReadContract.request(organizationId: organizationId, branchId: branchId,
            activityId: activityId, saleId: saleId, limit: 1) && BusinessDocumentsReadContract.identifier(documentId)
    }
    var hasAuthorizedRead: Bool { mayRead && stored != nil }
    var document: BusinessScopedElectronicDocumentDetail? { hasAuthorizedRead ? stored : nil }

    func resume() async {
        guard !invalidated else { return }
        active = true
        await load()
    }
    func suspend() {
        generation &+= 1; active = false; stored = nil; isLoading = false; errorMessage = nil
    }
    func invalidateContext() { invalidated = true; suspend() }

    func load() async {
        generation &+= 1
        let epoch = generation
        stored = nil; errorMessage = nil; isAccessDenied = false; isLoading = false
        guard mayRead, !Task.isCancelled else { isAccessDenied = true; return }
        isLoading = true
        defer { if generation == epoch { isLoading = false } }
        do {
            let response = try await repository.scopedElectronicDocument(organizationId: organizationId,
                branchId: branchId, activityId: activityId, saleId: saleId, documentId: documentId)
            try Task.checkCancellation()
            guard generation == epoch, mayRead else { return }
            guard response.matches(organizationId: organizationId, branchId: branchId, activityId: activityId,
                saleId: saleId, documentId: documentId) else {
                throw APIError.decodingFailed("La respuesta no corresponde al documento electrónico solicitado.")
            }
            stored = response
        } catch {
            guard generation == epoch, mayRead else { return }
            stored = nil
            guard !(error is CancellationError), !Task.isCancelled else { return }
            if let api = error as? APIError,
               api.isUnauthorized || api == .missingAccessToken || BusinessReadAccessState.isDenial(api) {
                isAccessDenied = true
                errorMessage = "Ya no tienes acceso al documento electrónico de esta sucursal."
            } else {
                errorMessage = "No se pudo consultar el documento electrónico. Vuelve a actualizar."
            }
        }
    }
}
