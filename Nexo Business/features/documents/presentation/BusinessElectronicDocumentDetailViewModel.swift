//
//  BusinessElectronicDocumentDetailViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 11/6/26.
//
import Foundation
import Observation

@MainActor
@Observable
class BusinessElectronicDocumentDetailViewModel {
    private var readAccess = BusinessReadAccessState()
    var isAccessDenied: Bool { readAccess.isDenied }
    var accessGeneration: UInt64 { readAccess.generation }
    private let onAccessDenied: (APIError) -> Void
    // Compatibility lookup candidates do not authorize Customer 360 navigation.
    private var storedResolvedCustomer: BusinessCustomer? = nil
    private(set) var resolvedCustomer: BusinessCustomer? {
        get { nativePublicationIsCurrent ? storedResolvedCustomer : nil }
        set { storedResolvedCustomer = newValue }
    }
    private(set) var customerNavigationReadVersion: UInt64 = 0
    private(set) var customerNavigationGeneration: UInt64 = 0
    private(set) var isVerifyingCustomerNavigation = false
    private var storedCustomerNavigationMessage: String? = nil
    private(set) var customerNavigationMessage: String? {
        get { nativePublicationIsCurrent ? storedCustomerNavigationMessage : nil }
        set { storedCustomerNavigationMessage = newValue }
    }
    private var customerNavigationDocument: BusinessElectronicDocumentDetail?
    private var customerNavigationRequest: UUID?
    private var customerNavigationProof: CustomerNavigationProof?

    private struct CustomerNavigationProof {
        let document: BusinessElectronicDocumentDetail
        let customer: BusinessCustomer
        let access: UInt64
        let generation: UInt64
    }
    var customerForNavigation: BusinessCustomer? {
        guard !nativeReadLifetime || hasAuthorizedRead else { return nil }
        guard !isAccessDenied, !isLoading, !isVerifyingCustomerNavigation,
              let proof = customerNavigationProof, readAccess.acceptsUpdate(proof.access),
              proof.generation == customerNavigationGeneration,
              detail == proof.document, customerNavigationDocument == proof.document else { return nil }
        return proof.customer
    }
    func canPresentCustomerNavigation(_ customer: BusinessCustomer, generation: UInt64) -> Bool {
        generation == customerNavigationGeneration && customerForNavigation == customer
    }
    func takeCustomerForNavigation(_ customer: BusinessCustomer, generation: UInt64) -> BusinessCustomer? {
        guard !Task.isCancelled, canPresentCustomerNavigation(customer, generation: generation) else { return nil }
        return customerForNavigation
    }
    func invalidateCustomerNavigation() {
        customerNavigationGeneration &+= 1
        customerNavigationRequest = nil
        customerNavigationProof = nil
        isVerifyingCustomerNavigation = false
        customerNavigationMessage = nil
    }
    func suspendCustomerNavigation() {
        invalidateCustomerNavigation()
        customerNavigationDocument = nil
        customerNavigationReadVersion &+= 1
    }
    private(set) var isResolvingCustomer = false
    private var storedCustomerResolveMessage: String? = nil
    private(set) var customerResolveMessage: String? {
        get { nativePublicationIsCurrent ? storedCustomerResolveMessage : nil }
        set { storedCustomerResolveMessage = newValue }
    }
    private var storedDetail: BusinessElectronicDocumentDetail? = nil
    private(set) var detail: BusinessElectronicDocumentDetail? {
        get { nativePublicationIsCurrent ? storedDetail : nil }
        set { storedDetail = newValue }
    }
    private var storedTimeline: [BusinessElectronicDocumentTimelineEvent] = []
    private(set) var timeline: [BusinessElectronicDocumentTimelineEvent] {
        get { nativePublicationIsCurrent ? storedTimeline : [] }
        set { storedTimeline = newValue }
    }
    private var storedLastArtifact: BusinessDocumentArtifact? = nil
    private(set) var lastArtifact: BusinessDocumentArtifact? {
        get { nativePublicationIsCurrent ? storedLastArtifact : nil }
        set { storedLastArtifact = newValue }
    }
    private var storedLastDownloadedFile: BusinessDocumentDownloadedFile? = nil
    private(set) var lastDownloadedFile: BusinessDocumentDownloadedFile? {
        get { nativePublicationIsCurrent ? storedLastDownloadedFile : nil }
        set { storedLastDownloadedFile = newValue }
    }
    private(set) var isLoading = false
    private(set) var isLoadingTimeline = false
    private(set) var loadingAction: BusinessElectronicDocumentAction?
    var isDownloadingRide: Bool { loadingAction == .downloadRide }
    var isDownloadingXml: Bool { loadingAction == .downloadXml }
    var isSendingEmail: Bool { loadingAction == .resendEmail }
    var isRetryingReception: Bool { loadingAction == .retryReception }
    var isRetryingAuthorization: Bool { loadingAction == .retryAuthorization }
    var isRegeneratingRide: Bool { loadingAction == .regenerateRide }
    var isPerformingAction: Bool { loadingAction != nil }
    var lastPreparedFileSummary: String? { lastDownloadedFile?.preparedSummaryText }
    private var storedPreviewFile: BusinessDocumentDownloadedFile? = nil
    var previewFile: BusinessDocumentDownloadedFile? {
        get { nativePublicationIsCurrent ? storedPreviewFile : nil }
        set { storedPreviewFile = newValue }
    }
    private var storedShareFile: BusinessDocumentDownloadedFile? = nil
    var shareFile: BusinessDocumentDownloadedFile? {
        get { nativePublicationIsCurrent ? storedShareFile : nil }
        set { storedShareFile = newValue }
    }
    var recipientOverride = ""
    var emailReason = "Reenvío solicitado por el cliente"
    var retryReason = "Reintento solicitado desde Nexo Business"
    var rideRegenerationReason = "Regeneración de RIDE solicitada desde Nexo Business"
    private var storedErrorMessage: String? = nil
    var errorMessage: String? {
        get { nativePublicationIsCurrent ? storedErrorMessage : nil }
        set { storedErrorMessage = newValue }
    }
    private var storedInfoMessage: String? = nil
    var infoMessage: String? {
        get { nativePublicationIsCurrent ? storedInfoMessage : nil }
        set { storedInfoMessage = newValue }
    }

    let organizationId: String
    let documentId: String
    let effectivePermissions: Set<String>
    private let repository: BusinessDocumentsRepository
    private let onDocumentMutated: (() async -> Void)?

    init(
        organizationId: String,
        documentId: String,
        effectivePermissions: Set<String>,
        documentsRepository: BusinessDocumentsRepository,
        initialDetail: BusinessElectronicDocumentDetail? = nil,
        isContextCurrent: @escaping () -> Bool = { true },
        onDocumentMutated: (() async -> Void)? = nil,
        onAccessDenied: @escaping (APIError) -> Void = { _ in }
    ) {
        self.organizationId = organizationId
        self.documentId = documentId
        self.effectivePermissions = effectivePermissions
        self.repository = documentsRepository
        self.onDocumentMutated = onDocumentMutated
        self.onAccessDenied = onAccessDenied
        self.isContextCurrent = isContextCurrent
        self.detail = initialDetail
        self.timeline = initialDetail?.timeline ?? []
        if !canView {
            restrictAccess()
        } else if let initialDetail, !matchesDocument(initialDetail) {
            self.detail = nil
            self.timeline = []
        }
    }

    private var nativeReadLifetime = false
    private(set) var nativeGeneration: UInt64 = 0
    private var nativeActive = true
    private var nativeRetired = false
    private var nativeReadGeneration: UInt64?
    private var nativeCustomerNavigationBusy = false
    private var nativeOutcomeReadStore: SaleCommandOutcomeStore?
    private var nativeOutcomeReadSnapshot: SaleCommandOutcomeStore.Snapshot?
    private var nativeOutcomeSaleId: String?
    private let isContextCurrent: () -> Bool

    var nativeContextIsCurrent: Bool {
        !nativeReadLifetime || (nativeActive && !nativeRetired && isContextCurrent()
            && [organizationId, documentId].allSatisfy {
                !$0.isEmpty && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    && $0.rangeOfCharacter(from: .controlCharacters) == nil
            })
    }

    var hasAuthorizedRead: Bool {
        !isAccessDenied && storedDetail != nil && (!nativeReadLifetime ||
            (nativeContextIsCurrent && nativeReadGeneration == nativeGeneration && nativeOutcomeIsCurrent))
    }

    private var nativePublicationIsCurrent: Bool {
        !nativeReadLifetime || nativeReadGeneration == nil ||
            (nativeContextIsCurrent && nativeReadGeneration == nativeGeneration && nativeOutcomeIsCurrent)
    }

    private var nativeOutcomeIsCurrent: Bool {
        guard nativeOutcomeReadStore === repository.commandOutcomeStore else { return false }
        guard let store = nativeOutcomeReadStore else { return true }
        guard let saleId = nativeOutcomeSaleId, let snapshot = nativeOutcomeReadSnapshot,
              !snapshot.isPending,
              let current = try? store.snapshot(organizationId: organizationId, saleId: saleId) else { return false }
        return current == snapshot
    }

    var electronicReadMessage: String {
        if let store = repository.commandOutcomeStore, let saleId = nativeOutcomeSaleId {
            guard let snapshot = try? store.snapshot(organizationId: organizationId, saleId: saleId) else {
                return "No se pudo comprobar el estado de las operaciones de esta venta."
            }
            if snapshot.isPending {
                return "Hay una operación de esta venta cuyo resultado sigue pendiente de confirmar."
            }
        }
        return "Actualiza para comprobar el estado de la venta y su comprobante antes de continuar."
    }

    func retireOutdatedJournalRead() {
        guard nativeReadLifetime, nativeReadGeneration != nil, !nativeOutcomeIsCurrent else { return }
        retireNativeRead(clearDrafts: true)
        errorMessage = electronicReadMessage
    }

    private func nativeJournalSale(for document: BusinessElectronicDocumentDetail) -> String? {
        guard matchesDocument(document), let saleId = document.saleId,
              !saleId.isEmpty, saleId == saleId.trimmingCharacters(in: .whitespacesAndNewlines),
              saleId.rangeOfCharacter(from: .controlCharacters) == nil,
              document.summary.saleId == saleId, document.summary.documentId == documentId,
              document.summary.organizationId == nil || document.summary.organizationId == organizationId else { return nil }
        return saleId
    }

    private func nativeReadFailureIsCurrent(store: SaleCommandOutcomeStore?,
                                          boundary: SaleCommandOutcomeStore.ReadBoundary?) -> Bool {
        guard store === repository.commandOutcomeStore else { return false }
        guard let store else { return true }
        guard let boundary, let current = try? store.readBoundary() else { return false }
        // A failed first GET provides no sale identity. Conservatively suppress a
        // denial callback if any captured record changed while that GET was active.
        return current == boundary
    }

    func makeNativeElectronicDetailModel() -> BusinessElectronicDocumentDetailViewModel {
        let value = BusinessElectronicDocumentDetailViewModel(organizationId: organizationId,
            documentId: documentId, effectivePermissions: effectivePermissions,
            documentsRepository: repository, initialDetail: nil,
            isContextCurrent: isContextCurrent, onDocumentMutated: onDocumentMutated,
            onAccessDenied: onAccessDenied)
        value.nativeReadLifetime = true
        return value
    }

    func resume() {
        guard nativeReadLifetime, !nativeRetired, isContextCurrent() else { return }
        nativeActive = true
    }

    func suspend() {
        guard nativeReadLifetime else { return }
        nativeActive = false
        retireNativeRead(clearDrafts: true)
    }

    func invalidateContext() {
        guard nativeReadLifetime else { return }
        nativeRetired = true
        nativeActive = false
        retireNativeRead(clearDrafts: true)
    }

    func canBeginNativeTask(_ generation: UInt64) -> Bool {
        acceptsNativeResult(generation)
    }

    private func acceptsNativeResult(_ generation: UInt64) -> Bool {
        guard nativeReadLifetime else { return true }
        guard generation == nativeGeneration else { return false }
        guard nativeContextIsCurrent, !Task.isCancelled else {
            retireNativeRead(clearDrafts: true)
            return false
        }
        if nativeReadGeneration != nil && !nativeOutcomeIsCurrent {
            retireOutdatedJournalRead()
            return false
        }
        return true
    }

    private func retireNativeRead(clearDrafts: Bool) {
        nativeGeneration &+= 1
        nativeReadGeneration = nil
        nativeOutcomeReadStore = nil
        nativeOutcomeReadSnapshot = nil
        suspendCustomerNavigation()
        detail = nil
        timeline = []
        lastArtifact = nil
        lastDownloadedFile = nil
        previewFile = nil
        shareFile = nil
        resolvedCustomer = nil
        customerResolveMessage = nil
        infoMessage = nil
        errorMessage = nil
        if clearDrafts {
            recipientOverride = ""
            emailReason = ""
            retryReason = ""
            rideRegenerationReason = ""
        }
        // In-flight repository calls retain their physical slots until they settle.
    }

    private func loadNativeDetail(allowAction: Bool = false) async {
        retireOutdatedJournalRead()
        guard acceptsNativeResult(nativeGeneration), !isLoading, !isLoadingTimeline,
              allowAction || !isPerformingAction else { return }
        guard canView else {
            restrictAccess()
            return
        }
        retireNativeRead(clearDrafts: false)
        let lifetime = nativeGeneration, access = accessGeneration
        isLoading = true
        defer { isLoading = false }
        let outcomeStore = repository.commandOutcomeStore
        let boundary: SaleCommandOutcomeStore.ReadBoundary?
        do {
            boundary = try outcomeStore?.readBoundary()
            if let outcomeStore, let saleId = nativeOutcomeSaleId {
                let snapshot = try outcomeStore.snapshot(organizationId: organizationId, saleId: saleId, boundary: boundary)
                guard !snapshot.isPending else { errorMessage = electronicReadMessage; return }
            }
        } catch {
            errorMessage = electronicReadMessage
            return
        }
        do {
            let response = try await repository.electronicDocumentDetail(
                organizationId: organizationId, documentId: documentId)
            guard acceptsNativeResult(lifetime), readAccess.isCurrent(access) else { return }
            guard matchesDocument(response.document) else {
                errorMessage = "La consulta no devolvió el comprobante esperado."
                return
            }
            guard outcomeStore === repository.commandOutcomeStore else {
                errorMessage = electronicReadMessage; return
            }
            var snapshot: SaleCommandOutcomeStore.Snapshot?
            if let outcomeStore {
                guard let saleId = nativeJournalSale(for: response.document),
                      nativeOutcomeSaleId == nil || nativeOutcomeSaleId == saleId else {
                    errorMessage = "No se pudo verificar la venta asociada al comprobante."; return
                }
                snapshot = try outcomeStore.snapshot(organizationId: organizationId, saleId: saleId, boundary: boundary)
                let current = try outcomeStore.snapshot(organizationId: organizationId, saleId: saleId)
                guard let snapshot, !snapshot.isPending, current == snapshot else {
                    errorMessage = electronicReadMessage; return
                }
                nativeOutcomeSaleId = saleId
            }
            guard readAccess.acceptRead(access) else { return }
            nativeOutcomeReadStore = outcomeStore
            nativeOutcomeReadSnapshot = snapshot
            detail = response.document
            timeline = response.document.timeline
            nativeReadGeneration = lifetime
            customerNavigationDocument = response.document
            customerNavigationReadVersion &+= 1
        } catch {
            guard acceptsNativeResult(lifetime), readAccess.isCurrent(access) else { return }
            guard nativeReadFailureIsCurrent(store: outcomeStore, boundary: boundary) else {
                errorMessage = electronicReadMessage; return
            }
            guard !(error is CancellationError) else { return }
            if error is SaleCommandOutcomeStore.StoreError {
                errorMessage = electronicReadMessage; return
            }
            handleFailure(error)
        }
    }

    private func loadNativeTimeline(allowAction: Bool = false) async {
        guard acceptsNativeResult(nativeGeneration), hasAuthorizedRead,
              !isLoading, !isLoadingTimeline, allowAction || !isPerformingAction else { return }
        let lifetime = nativeGeneration, access = accessGeneration
        isLoadingTimeline = true
        errorMessage = nil
        infoMessage = nil
        defer { isLoadingTimeline = false }
        do {
            let response = try await repository.electronicDocumentTimeline(
                organizationId: organizationId, documentId: documentId, limit: 100)
            guard acceptsNativeResult(lifetime), readAccess.acceptsUpdate(access), hasAuthorizedRead else { return }
            guard response.documentId == documentId else {
                errorMessage = "La consulta no devolvió la auditoría del comprobante esperado."
                return
            }
            timeline = response.events
        } catch {
            guard acceptsNativeResult(lifetime), readAccess.isCurrent(access), hasAuthorizedRead else { return }
            guard !(error is CancellationError) else { return }
            handleFailure(error)
        }
    }

    private func refreshNativeAfterMutation(lifetime: UInt64) async {
        guard acceptsNativeResult(lifetime), hasAuthorizedRead else { return }
        let refreshedLifetime = nativeGeneration &+ 1
        await loadNativeDetail(allowAction: true)
        guard acceptsNativeResult(refreshedLifetime), hasAuthorizedRead else { return }
        await loadNativeTimeline(allowAction: true)
        guard acceptsNativeResult(refreshedLifetime), hasAuthorizedRead else { return }
        await onDocumentMutated?()
    }

    private var downloadRidePermissions: [String] {
        [
            "documents.electronic_invoice.download_ride",
            "business.documents.download_ride",
            "documents.download_ride",
            "business.electronic_documents.download_ride"
        ]
    }

    private var downloadXmlPermissions: [String] {
        [
            "documents.electronic_invoice.download_xml",
            "business.documents.download_xml",
            "documents.download_xml",
            "business.electronic_documents.download_xml"
        ]
    }

    private var retryReceptionPermissions: [String] {
        [
            "documents.electronic_invoice.retry_reception",
            "business.documents.retry_reception",
            "documents.retry_reception",
            "business.electronic_documents.retry_reception"
        ]
    }

    private var retryAuthorizationPermissions: [String] {
        [
            "documents.electronic_invoice.retry_authorization",
            "business.documents.retry_authorization",
            "documents.retry_authorization",
            "business.electronic_documents.retry_authorization"
        ]
    }

    private var regenerateRidePermissions: [String] {
        [
            "documents.electronic_invoice.regenerate_ride",
            "business.documents.regenerate_ride",
            "documents.regenerate_ride",
            "business.electronic_documents.regenerate_ride"
        ]
    }

    var shouldLoadOnAppear: Bool {
        detail == nil && !isLoading
    }

    var canView: Bool {
        hasPermission([
            "documents.electronic_invoice.view",
            "documents.electronic_invoice.list",
            "business.documents.view",
            "documents.view"
        ])
    }

    var canDownloadRide: Bool {
        guard !nativeReadLifetime || hasAuthorizedRead else { return false }
        guard !isAccessDenied else { return false }
        guard let detail else { return false }
        guard hasPermission(downloadRidePermissions) else { return false }

        // No habilitar RIDE solo por permiso. Si no existe artefacto ni acción del backend,
        // el botón confunde y termina intentando descargar un PDF inexistente.
        return detail.allows(.downloadRide) || detail.artifacts.ride != nil || detail.summary.hasRide
    }

    var canDownloadXml: Bool {
        canDownloadAuthorizedXml || canDownloadSignedXml
    }

    var canDownloadAuthorizedXml: Bool {
        guard !nativeReadLifetime || hasAuthorizedRead else { return false }
        guard !isAccessDenied else { return false }
        guard let detail else { return false }
        guard hasPermission(downloadXmlPermissions) else { return false }

        return detail.artifacts.authorizedXml != nil ||
            detail.artifacts.xml?.kind == .authorizedXml ||
            (detail.allows(.downloadXml) && BusinessDocumentStatusPresentation.isAuthorized(detail.sriStatus))
    }

    var canDownloadSignedXml: Bool {
        guard !nativeReadLifetime || hasAuthorizedRead else { return false }
        guard !isAccessDenied else { return false }
        guard let detail else { return false }
        guard hasPermission(downloadXmlPermissions) else { return false }

        return detail.artifacts.signedXml != nil ||
            (!BusinessDocumentStatusPresentation.isAuthorized(detail.sriStatus) && detail.allows(.downloadXml))
    }

    var primaryXmlButtonTitle: String {
        canDownloadAuthorizedXml ? "Ver XML autorizado" : "Ver XML firmado"
    }

    var primaryXmlShareTitle: String {
        canDownloadAuthorizedXml ? "Compartir XML autorizado" : "Compartir XML firmado"
    }

    var primaryXmlAuthorizedOnly: Bool {
        canDownloadAuthorizedXml
    }

    var artifactAvailabilityHint: String? {
        guard let detail else { return nil }

        if !BusinessDocumentStatusPresentation.isAuthorized(detail.sriStatus), detail.artifacts.ride == nil {
            return "El RIDE solo estará disponible cuando la factura sea autorizada o cuando el backend permita regenerarlo."
        }

        if canDownloadSignedXml && !canDownloadAuthorizedXml {
            return "Esta factura aún no tiene XML autorizado. Puedes revisar el XML firmado para diagnóstico."
        }

        return nil
    }

    var canViewTimeline: Bool {
        guard !nativeReadLifetime || hasAuthorizedRead else { return false }
        guard !isAccessDenied else { return false }
        guard detail != nil else { return false }

        return true
    }

    var canSendEmail: Bool {
        guard !nativeReadLifetime || hasAuthorizedRead else { return false }
        guard !isAccessDenied else { return false }
        guard let detail else { return false }

        let backendAllowsEmail = detail.allows(.resendEmail) || detail.retrySummary.canResendEmail
        let hasRecipient =
            emptyToNil(recipientOverride) != nil ||
            emptyToNil(detail.email.recipient ?? "") != nil ||
            emptyToNil(detail.customerEmail ?? "") != nil ||
            emptyToNil(detail.summary.effectiveCustomerEmail ?? "") != nil
        let hasEmailPermission = hasPermission([
            "documents.electronic_invoice.email",
            "documents.electronic_invoice.resend_email",
            "documents.resend_email"
        ])

        // El usuario puede escribir un correo alternativo, pero la acción solo se habilita
        // si backend la expone y el usuario tiene permiso. iOS no inventa acciones.
        return backendAllowsEmail && hasRecipient && hasEmailPermission
    }

    var canRetryReception: Bool {
        guard !nativeReadLifetime || hasAuthorizedRead else { return false }
        guard !isAccessDenied else { return false }
        guard let detail else { return false }
        guard hasPermission(retryReceptionPermissions) else { return false }

        return detail.allows(.retryReception) || detail.retrySummary.canRetryReception
    }

    var canRetryAuthorization: Bool {
        guard !nativeReadLifetime || hasAuthorizedRead else { return false }
        guard !isAccessDenied else { return false }
        guard let detail else { return false }
        guard hasPermission(retryAuthorizationPermissions) else { return false }

        return detail.allows(.retryAuthorization) || detail.retrySummary.canRetryAuthorization
    }

    var canRegenerateRide: Bool {
        guard !nativeReadLifetime || hasAuthorizedRead else { return false }
        guard !isAccessDenied else { return false }
        guard let detail else { return false }
        guard hasPermission(regenerateRidePermissions) else { return false }

        return detail.allows(.regenerateRide) || detail.retrySummary.canRegenerateRide
    }

    var canSubmitEmailResend: Bool {
        canSendEmail && !emailReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var operationalSummaryRows: [(title: String, value: String)] {
        guard let detail else { return [] }
        var rows: [(String, String)] = []
        if detail.retrySummary.receptionRetryCount > 0 {
            rows.append(("Reintentos recepción", "\(detail.retrySummary.receptionRetryCount)"))
        }
        if detail.retrySummary.authorizationRetryCount > 0 {
            rows.append(("Reintentos autorización", "\(detail.retrySummary.authorizationRetryCount)"))
        }
        if detail.retrySummary.emailAttempts > 0 {
            rows.append(("Intentos email", "\(detail.retrySummary.emailAttempts)"))
        }
        if detail.retrySummary.rideRegenerationCount > 0 {
            rows.append(("Regeneraciones RIDE", "\(detail.retrySummary.rideRegenerationCount)"))
        }
        return rows
    }

    var operationalMessage: String? {
        detail?.retrySummary.message.flatMap(BusinessDocumentTextSanitizer.sanitizedMessage)
    }

    var shouldShowRetryReception: Bool { canRetryReception }

    var shouldShowRetryAuthorization: Bool { canRetryAuthorization }

    var shouldShowRegenerateRide: Bool { canRegenerateRide }

    var hasOperationalActions: Bool {
        shouldShowRetryReception || shouldShowRetryAuthorization || shouldShowRegenerateRide
    }

    func load() async {
        if nativeReadLifetime { await loadNativeDetail(); return }
        guard canView else {
            restrictAccess()
            errorMessage = "No tienes permiso para consultar este comprobante."
            return
        }

        guard !isLoading else { return }

        suspendCustomerNavigation()
        isLoading = true
        let generation = accessGeneration
        let customerReadVersion = customerNavigationReadVersion
        errorMessage = nil
        infoMessage = nil

        defer { isLoading = false }

        do {
            let response = try await repository.electronicDocumentDetail(
                organizationId: organizationId,
                documentId: documentId
            )
            guard readAccess.isCurrent(generation) else { return }
            guard matchesDocument(response.document) else {
                errorMessage = "La consulta no devolvió el comprobante esperado."
                return
            }
            guard readAccess.acceptRead(generation) else { return }
            detail = response.document
            if !Task.isCancelled, customerReadVersion == customerNavigationReadVersion {
                customerNavigationDocument = response.document
                customerNavigationReadVersion &+= 1
            }
            resolvedCustomer = nil
            customerResolveMessage = nil
            timeline = response.document.timeline
        } catch {
            guard readAccess.isCurrent(generation) else { return }
            handleFailure(error)
        }
    }

    func loadTimeline() async {
        if nativeReadLifetime { await loadNativeTimeline(); return }
        guard canViewTimeline else {
            errorMessage = "No tienes permiso para consultar la auditoría del comprobante."
            return
        }

        guard !isLoadingTimeline, !isLoading else { return }

        isLoadingTimeline = true
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer { isLoadingTimeline = false }

        do {
            let response = try await repository.electronicDocumentTimeline(
                organizationId: organizationId,
                documentId: documentId,
                limit: 100
            )
            guard readAccess.acceptsUpdate(generation) else { return }
            guard response.documentId == documentId else {
                errorMessage = "La consulta no devolvió la auditoría del comprobante esperado."
                return
            }
            timeline = response.events
        } catch {
            guard readAccess.isCurrent(generation) else { return }
            handleFailure(error)
        }
    }

    func downloadRide() async {
        await previewRide()
    }

    func downloadXml(authorizedOnly: Bool = true) async {
        await previewXml(authorizedOnly: authorizedOnly)
    }

    func previewRide() async {
        let lifetime = nativeGeneration
        guard acceptsNativeResult(lifetime) else { return  }
        let generation = accessGeneration
        guard let file = await prepareRideFile() else { return }
        guard acceptsNativeResult(lifetime), readAccess.acceptsUpdate(generation) else { return }
        previewFile = file
        infoMessage = "\(file.humanName) listo para visualizar."
    }

    func shareRide() async {
        let lifetime = nativeGeneration
        guard acceptsNativeResult(lifetime) else { return  }
        let generation = accessGeneration
        guard let file = await prepareRideFile() else { return }
        guard acceptsNativeResult(lifetime), readAccess.acceptsUpdate(generation) else { return }
        shareFile = file
        infoMessage = "\(file.humanName) listo para compartir."
    }

    func previewPrimaryXml() async {
        await previewXml(authorizedOnly: primaryXmlAuthorizedOnly)
    }

    func sharePrimaryXml() async {
        await shareXml(authorizedOnly: primaryXmlAuthorizedOnly)
    }

    func previewXml(authorizedOnly: Bool = true) async {
        let lifetime = nativeGeneration
        guard acceptsNativeResult(lifetime) else { return  }
        let generation = accessGeneration
        guard let file = await prepareXmlFile(authorizedOnly: authorizedOnly) else { return }
        guard acceptsNativeResult(lifetime), readAccess.acceptsUpdate(generation) else { return }
        previewFile = file
        infoMessage = "\(file.humanName) listo para visualizar."
    }

    func shareXml(authorizedOnly: Bool = true) async {
        let lifetime = nativeGeneration
        guard acceptsNativeResult(lifetime) else { return  }
        let generation = accessGeneration
        guard let file = await prepareXmlFile(authorizedOnly: authorizedOnly) else { return }
        guard acceptsNativeResult(lifetime), readAccess.acceptsUpdate(generation) else { return }
        shareFile = file
        infoMessage = "\(file.humanName) listo para compartir."
    }

    private enum NativeElectronicCommand {
        case email, reception, authorization, ride
        var action: BusinessElectronicDocumentAction {
            switch self {
            case .email: return .resendEmail
            case .reception: return .retryReception
            case .authorization: return .retryAuthorization
            case .ride: return .regenerateRide
            }
        }
        var command: SaleCommandOutcomeStore.Command {
            switch self {
            case .email: return .electronicEmail
            case .reception: return .electronicReception
            case .authorization: return .electronicAuthorization
            case .ride: return .electronicRide
            }
        }
        var keyPrefix: String {
            switch self {
            case .email: return "document-resend-email"
            case .reception: return "document-retry-reception"
            case .authorization: return "document-retry-authorization"
            case .ride: return "document-regenerate-ride"
            }
        }
    }
    private enum NativeElectronicCommandFailure: Error { case acknowledgement }
    private var nativeElectronicOperation: UUID?

    private func nativeElectronicOperationIsCurrent(_ owner: UUID, generation: UInt64,
        access: UInt64, store: SaleCommandOutcomeStore) -> Bool {
        nativeElectronicOperation == owner && nativeGeneration == generation
            && nativeContextIsCurrent && !Task.isCancelled && readAccess.isCurrent(access)
            && store === repository.commandOutcomeStore
    }

    private func ownsNativeElectronicOutcome(_ owner: UUID, generation: UInt64,
        access: UInt64, store: SaleCommandOutcomeStore, saleId: String) -> Bool {
        guard nativeElectronicOperationIsCurrent(owner, generation: generation, access: access, store: store),
              let current = try? store.snapshot(organizationId: organizationId, saleId: saleId) else { return false }
        return current.owner == owner && current.isPending
    }

    private func performNativeElectronicCommand(_ operation: NativeElectronicCommand,
                                               store: SaleCommandOutcomeStore) async {
        guard acceptsNativeResult(nativeGeneration), hasAuthorizedRead, nativeElectronicOperation == nil,
              store === nativeOutcomeReadStore, store === repository.commandOutcomeStore,
              let verified = detail, let saleId = nativeJournalSale(for: verified),
              saleId == nativeOutcomeSaleId, let snapshot = nativeOutcomeReadSnapshot,
              !snapshot.isPending else { return }
        switch operation {
        case .email: guard canSubmitEmailResend else { return }
        case .reception: guard canRetryReception else { return }
        case .authorization: guard canRetryAuthorization else { return }
        case .ride: guard canRegenerateRide else { return }
        }
        // Freeze the reviewed input before the claim retires the visible read.
        let branchId = verified.summary.branchId
        let emailRequest = BusinessDocumentEmailResendRequest(recipientOverride: emptyToNil(recipientOverride),
            reason: emailReason, allowResend: true)
        let receptionRequest = RetryBusinessElectronicInvoiceReceptionRequest(queryAuthorizationImmediately: true, reason: retryReason)
        let authorizationRequest = RetryBusinessElectronicInvoiceAuthorizationRequest(reason: retryReason)
        let rideRequest = RegenerateBusinessElectronicDocumentRideRequest(reason: rideRegenerationReason, forceRegenerateRide: true)
        let key = IdempotencyKey.generate(prefix: operation.keyPrefix)
        let owner = UUID(), access = accessGeneration
        guard beginAction(operation.action) else { return }
        nativeElectronicOperation = owner
        var generation = nativeGeneration
        var dispatched = false
        defer {
            if nativeElectronicOperation == owner {
                nativeElectronicOperation = nil
                finishAction(operation.action)
            }
        }
        do {
            try store.begin(organizationId: organizationId, saleId: saleId, owner: owner,
                command: operation.command, idempotencyKey: key, expectedSnapshot: snapshot)
            // The pending claim never grants read authority. Its physical command slot
            // and owner survive retirement; no second action or GET can start here.
            retireNativeRead(clearDrafts: true)
            generation = nativeGeneration
            guard ownsNativeElectronicOutcome(owner, generation: generation, access: access,
                store: store, saleId: saleId) else { return }
            dispatched = true
            switch operation {
            case .email:
                let response = try await repository.resendElectronicDocumentEmail(organizationId: organizationId,
                    documentId: documentId, idempotencyKey: key, request: emailRequest)
                guard response.documentId == documentId, response.accepted else {
                    throw NativeElectronicCommandFailure.acknowledgement
                }
            case .reception:
                let response = try await repository.retryElectronicInvoiceReception(organizationId: organizationId,
                    documentId: documentId, branchId: branchId, activityId: nil, idempotencyKey: key, request: receptionRequest)
                let document = response.document
                guard document.documentId == documentId, document.saleId == saleId,
                      document.type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "electronic_invoice",
                      document.organizationId == nil || document.organizationId == organizationId,
                      document.branchId == nil || document.branchId == branchId else {
                    throw NativeElectronicCommandFailure.acknowledgement
                }
            case .authorization:
                let response = try await repository.retryElectronicInvoiceAuthorization(organizationId: organizationId,
                    documentId: documentId, branchId: branchId, activityId: nil, idempotencyKey: key, request: authorizationRequest)
                guard response.documentId == documentId, response.accepted else {
                    throw NativeElectronicCommandFailure.acknowledgement
                }
            case .ride:
                let response = try await repository.regenerateElectronicDocumentRide(organizationId: organizationId,
                    documentId: documentId, branchId: branchId, activityId: nil, idempotencyKey: key, request: rideRequest)
                guard response.documentId == documentId, response.accepted else {
                    throw NativeElectronicCommandFailure.acknowledgement
                }
            }
            guard ownsNativeElectronicOutcome(owner, generation: generation, access: access,
                store: store, saleId: saleId) else { return }
            let completed = try store.complete(organizationId: organizationId, saleId: saleId, owner: owner)
            await refreshNativeAfterElectronicCommand(owner, generation: generation, access: access,
                store: store, completed: completed)
        } catch {
            guard nativeElectronicOperation == owner, nativeGeneration == generation,
                  nativeContextIsCurrent, !Task.isCancelled, readAccess.isCurrent(access) else { return }
            if ownsNativeElectronicOutcome(owner, generation: generation, access: access,
                store: store, saleId: saleId), recordAccessFailure(error) { return }
            retireNativeRead(clearDrafts: true)
            errorMessage = dispatched
                ? "No se pudo confirmar el resultado. Revisa esta operación antes de volver a intentarla."
                : "No se pudo registrar la operación. Actualiza para comprobar el estado de la venta."
        }
    }

    private func refreshNativeAfterElectronicCommand(_ owner: UUID, generation: UInt64,
        access: UInt64, store: SaleCommandOutcomeStore, completed: SaleCommandOutcomeStore.Snapshot) async {
        guard nativeElectronicOperationIsCurrent(owner, generation: generation, access: access, store: store) else { return }
        let refreshedLifetime = nativeGeneration &+ 1
        await loadNativeDetail(allowAction: true)
        guard nativeElectronicOperationIsCurrent(owner, generation: refreshedLifetime, access: access, store: store),
              hasAuthorizedRead, nativeOutcomeReadSnapshot == completed else { return }
        if canViewTimeline { await loadNativeTimeline(allowAction: true) }
        guard nativeElectronicOperationIsCurrent(owner, generation: refreshedLifetime, access: access, store: store),
              hasAuthorizedRead, nativeOutcomeReadSnapshot == completed, errorMessage == nil else { return }
        await onDocumentMutated?()
    }

    func resendEmail() async {
        if nativeReadLifetime, let store = repository.commandOutcomeStore {
            await performNativeElectronicCommand(.email, store: store); return
        }
        let lifetime = nativeGeneration
        guard acceptsNativeResult(lifetime) else { return  }
        guard canSubmitEmailResend else {
            errorMessage = canSendEmail
            ? "Ingresa un motivo para reenviar el email."
            : "No tienes permiso para reenviar comprobantes por email."
            return
        }

        guard beginAction(.resendEmail) else { return }
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer { finishAction(.resendEmail) }

        do {
            let response = try await repository.resendElectronicDocumentEmail(
                organizationId: organizationId,
                documentId: documentId,
                idempotencyKey: .generate(prefix: "document-resend-email"),
                request: BusinessDocumentEmailResendRequest(
                    recipientOverride: emptyToNil(recipientOverride),
                    reason: emailReason,
                    allowResend: true
                )
            )
            guard acceptsNativeResult(lifetime), readAccess.acceptsUpdate(generation), response.documentId == documentId else { return }
            infoMessage = response.recipient.map { "Email reenviado a \($0)." } ?? response.message
            if nativeReadLifetime { await refreshNativeAfterMutation(lifetime: lifetime); return }
            await refreshAfterMutation(generation: generation)
        } catch {
            guard acceptsNativeResult(lifetime), readAccess.isCurrent(generation) else { return }
            handleFailure(error)
        }
    }

    func retryReception() async {
        if nativeReadLifetime, let store = repository.commandOutcomeStore {
            await performNativeElectronicCommand(.reception, store: store); return
        }
        let lifetime = nativeGeneration
        guard acceptsNativeResult(lifetime) else { return  }
        guard canRetryReception else {
            errorMessage = "No tienes permiso para reintentar recepción."
            return
        }

        guard beginAction(.retryReception) else { return }
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer { finishAction(.retryReception) }

        do {
            let response = try await repository.retryElectronicInvoiceReception(
                organizationId: organizationId,
                documentId: documentId,
                branchId: detail?.summary.branchId,
                activityId: nil,
                idempotencyKey: .generate(prefix: "document-retry-reception"),
                request: RetryBusinessElectronicInvoiceReceptionRequest(queryAuthorizationImmediately: true, reason: retryReason)
            )
            guard acceptsNativeResult(lifetime), readAccess.acceptsUpdate(generation), response.document.documentId == documentId else { return }
            infoMessage = "Reintento de recepción enviado correctamente."
            if nativeReadLifetime { await refreshNativeAfterMutation(lifetime: lifetime); return }
            await refreshAfterMutation(generation: generation)
        } catch {
            guard acceptsNativeResult(lifetime), readAccess.isCurrent(generation) else { return }
            handleFailure(error)
        }
    }

    func retryAuthorization() async {
        if nativeReadLifetime, let store = repository.commandOutcomeStore {
            await performNativeElectronicCommand(.authorization, store: store); return
        }
        let lifetime = nativeGeneration
        guard acceptsNativeResult(lifetime) else { return  }
        guard canRetryAuthorization else {
            errorMessage = "No tienes permiso para reintentar autorización."
            return
        }

        guard beginAction(.retryAuthorization) else { return }
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer { finishAction(.retryAuthorization) }

        do {
            let response = try await repository.retryElectronicInvoiceAuthorization(
                organizationId: organizationId,
                documentId: documentId,
                branchId: detail?.summary.branchId,
                activityId: nil,
                idempotencyKey: .generate(prefix: "document-retry-authorization"),
                request: RetryBusinessElectronicInvoiceAuthorizationRequest(reason: retryReason)
            )
            guard acceptsNativeResult(lifetime), readAccess.acceptsUpdate(generation), response.documentId == documentId else { return }
            infoMessage = response.message
            if nativeReadLifetime { await refreshNativeAfterMutation(lifetime: lifetime); return }
            await refreshAfterMutation(generation: generation)
        } catch {
            guard acceptsNativeResult(lifetime), readAccess.isCurrent(generation) else { return }
            handleFailure(error)
        }
    }

    func regenerateRide() async {
        if nativeReadLifetime, let store = repository.commandOutcomeStore {
            await performNativeElectronicCommand(.ride, store: store); return
        }
        let lifetime = nativeGeneration
        guard acceptsNativeResult(lifetime) else { return  }
        guard canRegenerateRide else {
            errorMessage = "No tienes permiso para regenerar el RIDE."
            return
        }

        guard beginAction(.regenerateRide) else { return }
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer { finishAction(.regenerateRide) }

        do {
            let response = try await repository.regenerateElectronicDocumentRide(
                organizationId: organizationId,
                documentId: documentId,
                branchId: detail?.summary.branchId,
                activityId: nil,
                idempotencyKey: .generate(prefix: "document-regenerate-ride"),
                request: RegenerateBusinessElectronicDocumentRideRequest(reason: rideRegenerationReason, forceRegenerateRide: true)
            )
            guard acceptsNativeResult(lifetime), readAccess.acceptsUpdate(generation), response.documentId == documentId else { return }
            infoMessage = response.message
            if nativeReadLifetime { await refreshNativeAfterMutation(lifetime: lifetime); return }
            await refreshAfterMutation(generation: generation)
        } catch {
            guard acceptsNativeResult(lifetime), readAccess.isCurrent(generation) else { return }
            handleFailure(error)
        }
    }

    private func refreshAfterMutation(generation: UInt64) async {
        guard readAccess.acceptsUpdate(generation) else { return }
        await load()
        guard readAccess.acceptsUpdate(generation) else { return }
        if canViewTimeline {
            await loadTimeline()
        }
        guard readAccess.acceptsUpdate(generation) else { return }
        await onDocumentMutated?()
    }

    private func prepareRideFile() async -> BusinessDocumentDownloadedFile? {
        let lifetime = nativeGeneration
        guard acceptsNativeResult(lifetime) else { return nil }
        guard canDownloadRide else {
            errorMessage = "No tienes permiso para descargar el RIDE."
            return nil
        }

        guard beginAction(.downloadRide) else { return nil }
        let generation = accessGeneration
        guard let repository = fileDownloadingRepository else {
            finishAction(.downloadRide)
            errorMessage = "La descarga de archivos no está disponible en esta versión."
            return nil
        }

        errorMessage = nil
        infoMessage = nil

        defer { finishAction(.downloadRide) }

        do {
            let file = try await repository.downloadElectronicDocumentRideFile(
                organizationId: organizationId,
                documentId: documentId
            )
            guard acceptsNativeResult(lifetime), readAccess.acceptsUpdate(generation) else { return nil }
            lastDownloadedFile = file
            lastArtifact = detail?.artifacts.ride
            return file
        } catch {
            guard acceptsNativeResult(lifetime), readAccess.isCurrent(generation) else { return nil }
            handleFailure(error)
        }

        return nil
    }

    private func prepareXmlFile(authorizedOnly: Bool) async -> BusinessDocumentDownloadedFile? {
        let lifetime = nativeGeneration
        guard acceptsNativeResult(lifetime) else { return nil }
        guard authorizedOnly ? canDownloadAuthorizedXml : canDownloadSignedXml else {
            errorMessage = authorizedOnly
                ? "El XML autorizado todavía no está disponible para este comprobante."
                : "El XML firmado todavía no está disponible para este comprobante."
            return nil
        }

        guard beginAction(.downloadXml) else { return nil }
        let generation = accessGeneration
        guard let repository = fileDownloadingRepository else {
            finishAction(.downloadXml)
            errorMessage = "La descarga de archivos no está disponible en esta versión."
            return nil
        }

        errorMessage = nil
        infoMessage = nil

        defer { finishAction(.downloadXml) }

        do {
            let file = try await repository.downloadElectronicDocumentXmlFile(
                organizationId: organizationId,
                documentId: documentId,
                authorizedOnly: authorizedOnly
            )
            guard acceptsNativeResult(lifetime), readAccess.acceptsUpdate(generation) else { return nil }
            lastDownloadedFile = file
            lastArtifact = authorizedOnly
            ? (detail?.artifacts.authorizedXml ?? detail?.artifacts.xml)
            : detail?.artifacts.signedXml
            return file
        } catch {
            guard acceptsNativeResult(lifetime), readAccess.isCurrent(generation) else { return nil }
            handleFailure(error)
        }

        return nil
    }

    private func beginAction(_ action: BusinessElectronicDocumentAction) -> Bool {
        guard !nativeReadLifetime || hasAuthorizedRead else { return false }
        guard !isAccessDenied, detail != nil, !isLoading, !isLoadingTimeline, loadingAction == nil else { return false }
        loadingAction = action
        return true
    }

    private func finishAction(_ action: BusinessElectronicDocumentAction) {
        if loadingAction == action {
            loadingAction = nil
        }
    }

    private var fileDownloadingRepository: BusinessDocumentFileDownloadingRepository? {
        repository as? BusinessDocumentFileDownloadingRepository
    }

    private func hasPermission(_ candidates: [String]) -> Bool {
        if effectivePermissions.contains("*") { return true }
        if effectivePermissions.contains("admin") { return true }
        return candidates.contains { effectivePermissions.contains($0) }
    }

    private func emptyToNil(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func canPresentResult(from generation: UInt64) -> Bool {
        (!nativeReadLifetime || hasAuthorizedRead) && readAccess.acceptsUpdate(generation)
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard acceptsNativeResult(nativeGeneration) else { return false }
        guard let apiError = error as? APIError, BusinessReadAccessState.isDenial(apiError) else { return false }
        restrictAccess()
        onAccessDenied(apiError)
        return true
    }

    private func restrictAccess() {
        if nativeReadLifetime { nativeGeneration &+= 1; nativeReadGeneration = nil }
        suspendCustomerNavigation()
        readAccess.deny()
        detail = nil
        timeline = []
        lastArtifact = nil
        lastDownloadedFile = nil
        previewFile = nil
        shareFile = nil
        resolvedCustomer = nil
        customerResolveMessage = nil
        recipientOverride = ""
        emailReason = ""
        retryReason = ""
        rideRegenerationReason = ""
        infoMessage = nil
        errorMessage = BusinessReadAccessState.restrictedMessage
    }

    private func matchesDocument(_ value: BusinessElectronicDocumentDetail) -> Bool {
        value.documentId == documentId && value.organizationId == organizationId
    }

    private func handleFailure(_ error: Error) {
        guard !recordAccessFailure(error) else { return }
        if let apiError = error as? APIError { handle(apiError: apiError) }
        else { errorMessage = error.localizedDescription }
    }

    func resolveCustomerForNavigation(using customersRepository: CustomersRepository?,
                                      salesRepository: SalesRepository, branchId: String) async {
        guard !nativeReadLifetime || (hasAuthorizedRead && !nativeCustomerNavigationBusy) else { return }
        if nativeReadLifetime { nativeCustomerNavigationBusy = true }
        defer { if nativeReadLifetime { nativeCustomerNavigationBusy = false } }
        guard !Task.isCancelled, !isAccessDenied, !isLoading, !isVerifyingCustomerNavigation,
              let document = detail, customerNavigationDocument == document else { return }
        invalidateCustomerNavigation()
        guard let customersRepository else {
            customerNavigationMessage = "No se puede verificar el cliente desde este contexto."
            return
        }
        // These aliases are the existing sales and customer-read capabilities.
        let fullAccess = effectivePermissions.contains("*") || effectivePermissions.contains("business.full_access")
        let salesRead = fullAccess || ["business.sales.view", "sales.view", "business.sales.create", "sales.create"].contains(where: effectivePermissions.contains)
        let customerRead = fullAccess || ["business.customers.view", "customers.view", "business.customers.create", "customers.create", "business.receivables.create", "receivables.create"].contains(where: effectivePermissions.contains)
        guard canView, salesRead, customerRead else {
            customerNavigationMessage = "Necesitas acceso a ventas y clientes para verificar esta relación."
            return
        }
        guard let saleId = document.saleId, isSafeCustomerSalePath(saleId),
              !organizationId.isEmpty, organizationId == organizationId.trimmingCharacters(in: .whitespacesAndNewlines),
              !branchId.isEmpty, branchId == branchId.trimmingCharacters(in: .whitespacesAndNewlines),
              document.organizationId == organizationId,
              document.summary.saleId.isEmpty || document.summary.saleId == saleId,
              document.summary.organizationId.map({ $0 == organizationId }) ?? true,
              document.summary.branchId.map({ $0 == branchId }) ?? true else {
            customerNavigationMessage = "No se pudo verificar la venta asociada a este comprobante."
            return
        }
        let request = UUID()
        customerNavigationRequest = request
        isVerifyingCustomerNavigation = true
        let access = accessGeneration
        let generation = customerNavigationGeneration
        defer {
            if customerNavigationRequest == request {
                customerNavigationRequest = nil
                isVerifyingCustomerNavigation = false
            }
        }
        do {
            let saleResponse = try await salesRepository.getSale(organizationId: organizationId, saleId: saleId)
            guard isCurrentCustomerNavigation(request, document: document, access: access, generation: generation) else { return }
            let sale = saleResponse.sale
            guard sale.id == saleId, sale.branchId == branchId,
                  sale.organizationId.map({ $0 == organizationId }) ?? true,
                  let seed = Customer360SeedFactory.customer(from: sale) else { throw CustomerNavigationError.relationship }
            // A human-readable query only discovers candidates. The sale's exact ID chooses the record.
            let query = [sale.customer?.identification, sale.customer?.displayName, sale.customerName, seed.id]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? seed.id
            let response = try await customersRepository.search(organizationId: organizationId, query: query, limit: 50)
            guard isCurrentCustomerNavigation(request, document: document, access: access, generation: generation) else { return }
            let matches = response.customers.filter { $0.id == seed.id }
            guard matches.count == 1,
                  let customer = Customer360SeedFactory.customer(from: document, resolvedCustomer: matches.first, verifiedSale: sale) else {
                throw CustomerNavigationError.relationship
            }
            customerNavigationProof = CustomerNavigationProof(document: document, customer: customer, access: access, generation: generation)
        } catch {
            guard isCurrentCustomerNavigation(request, document: document, access: access, generation: generation) else { return }
            if !recordAccessFailure(error), !(error is CancellationError) {
                customerNavigationMessage = "No se pudo verificar el cliente de esta venta. Actualiza para volver a consultar."
            }
        }
    }

    private enum CustomerNavigationError: Error { case relationship }
    private func isCurrentCustomerNavigation(_ request: UUID, document: BusinessElectronicDocumentDetail,
                                            access: UInt64, generation: UInt64) -> Bool {
        (!nativeReadLifetime || hasAuthorizedRead) && !Task.isCancelled && !isAccessDenied && !isLoading && customerNavigationRequest == request
            && readAccess.acceptsUpdate(access) && customerNavigationGeneration == generation
            && detail == document && customerNavigationDocument == document
    }
    private func isSafeCustomerSalePath(_ value: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-")
        return !value.isEmpty && value.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    // Legacy discovery only. Native entry uses the verified sale/customer proof above.
    func resolveCustomer(using customersRepository: CustomersRepository?) async {
        let lifetime = nativeGeneration
        guard acceptsNativeResult(lifetime) else { return  }
        guard !isAccessDenied, let detail, resolvedCustomer == nil, !isResolvingCustomer else { return }
        guard let customersRepository else { return }
        guard let query = customerLookupQuery(for: detail) else {
            customerResolveMessage = isFinalConsumer(detail) ? "Consumidor final no abre ficha 360." : nil
            return
        }
        let generation = accessGeneration
        isResolvingCustomer = true
        customerResolveMessage = nil
        defer { isResolvingCustomer = false }
        do {
            let response = try await customersRepository.search(organizationId: organizationId, query: query, limit: 5)
            guard acceptsNativeResult(lifetime), readAccess.acceptsUpdate(generation), self.detail == detail else { return }
            let identification = normalized(detail.customerIdentification)
            let name = normalized(detail.customerName)
            resolvedCustomer = response.customers.first { customer in
                customer.identificationType != .finalConsumer && (
                    (!identification.isEmpty && normalized(customer.identificationNumber) == identification) ||
                    (!name.isEmpty && normalized(customer.displayName) == name)
                )
            }
            if resolvedCustomer == nil {
                customerResolveMessage = "No encontramos una ficha que coincida con el cliente del comprobante."
            }
        } catch {
            guard acceptsNativeResult(lifetime), readAccess.isCurrent(generation), self.detail == detail, !recordAccessFailure(error) else { return }
            customerResolveMessage = "No se pudo buscar el cliente ahora. El comprobante sigue disponible."
        }
    }

    private func customerLookupQuery(for detail: BusinessElectronicDocumentDetail) -> String? {
        guard !isFinalConsumer(detail) else { return nil }

        return [
            detail.customerIdentification,
            detail.customerName,
            detail.customerEmail
        ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    private func isFinalConsumer(_ detail: BusinessElectronicDocumentDetail) -> Bool {
        normalized(detail.customerName) == "consumidor final" || normalized(detail.customerIdentification) == "9999999999999"
    }

    private func normalized(_ value: String?) -> String {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    }

    private func handle(apiError: APIError) {
        switch apiError {
        case .server(let statusCode, _, let message, _):
            if statusCode == 401 {
                errorMessage = "Tu sesión expiró. Vuelve a iniciar sesión."
            } else if statusCode == 403 {
                errorMessage = "No tienes permiso para realizar esta acción."
            } else if statusCode == 404 {
                errorMessage = BusinessDocumentTextSanitizer.sanitizedMessage(message) ?? "Comprobante no encontrado."
            } else {
                errorMessage = BusinessDocumentTextSanitizer.sanitizedMessage(message) ?? "No se pudo completar la solicitud."
            }
        case .missingAccessToken:
            errorMessage = BusinessReadAccessState.restrictedMessage
        case .transport(let message):
            errorMessage = BusinessDocumentTextSanitizer.sanitizedMessage(message) ?? "No se pudo conectar con el servidor."
        case .decodingFailed(_):
            errorMessage = "La respuesta del servidor no tiene el formato esperado."
        case .emptyResponse:
            errorMessage = "El servidor respondió sin contenido."
        case .invalidURL:
            errorMessage = "La dirección del servidor no es válida."
        case .encodingFailed(let message):
            errorMessage = BusinessDocumentTextSanitizer.sanitizedMessage(message) ?? "No se pudo preparar la solicitud."
        }
    }
}

extension BusinessElectronicDocumentDetail {
    var isAuthorizedForBusinessDisplay: Bool {
        if authorizedAt != nil { return true }

        if let authorizationNumber,
           !authorizationNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }

        let values = [
            sriStatus,
            status,
            sri.authorizationStatus,
            summary.sriStatus,
            summary.status
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

        return values.contains { value in
            value == "authorized" ||
            value == "autorizado" ||
            value.contains("authorized") ||
            value.contains("autorizado") ||
            value.contains("autorizada") ||
            value.contains("autoriz")
        }
    }
}
