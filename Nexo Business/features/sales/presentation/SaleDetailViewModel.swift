//
//  SaleDetailViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 16/6/26.
//
import Foundation
import Observation

@MainActor
@Observable
class SaleDetailViewModel {
    private var readAccess = BusinessReadAccessState()
    private var nativeReadLifetime = false
    private var nativeEpoch: UInt64 = 0
    private var nativePublishedEpoch: UInt64?
    private var nativeRequest: UUID?
    private var nativeCommand: UUID?
    private var nativePhysicalCommand: UUID?
    private var nativeUnresolvedCommand: UUID?
    private var nativeOutcomeReadSnapshot: SaleCommandOutcomeStore.Snapshot?
    private var activeSaleEditContext: SaleEditContext?
    @ObservationIgnored private var cancelNativeCommand: (@Sendable () -> Void)?
    private var nativeSuspended = false
    private var nativeInvalidated = false
    private let readBranchId: String?
    private let scopedReadBranchId: String?
    private let parentIsCurrent: () -> Bool

    // Each native route owns a fresh model. Legacy callers keep their existing seed contract.
    func makeNativeReadModel() -> SaleDetailViewModel {
        let model = SaleDetailViewModel(organizationId: organizationId, saleId: saleId,
            revisions: revisions, effectivePermissions: effectivePermissions, salesRepository: repository,
            readBranchId: readBranchId, scopedReadBranchId: scopedReadBranchId, isContextCurrent: parentIsCurrent, onAccessDenied: onAccessDenied)
        model.nativeReadLifetime = true
        return model
    }
    var contextIsCurrent: Bool {
        !nativeInvalidated && parentIsCurrent()
            && [organizationId, saleId].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && (readBranchId == nil || readBranchId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
    }
    var hasAuthorizedRead: Bool {
        if !nativeReadLifetime { return storedSale != nil && !readAccess.isDenied }
        return contextIsCurrent && !nativeSuspended && nativeRequest == nil
            && nativePublishedEpoch == nativeEpoch && storedSale != nil && !readAccess.isDenied
    }
    func resume() async {
        guard nativeReadLifetime else { if shouldLoadOnAppear { await load() }; return }
        guard !nativeInvalidated else { return }
        nativeSuspended = false
        if !hasAuthorizedRead && nativeRequest == nil { await loadNative() }
    }
    func suspend() {
        guard nativeReadLifetime else { return }
        nativeSuspended = true
        retireNativeRead()
    }
    func invalidateContext() {
        guard nativeReadLifetime else { return }
        nativeInvalidated = true
        retireNativeRead()
    }
    func finishChild(generation: UInt64) async {
        guard nativeReadLifetime, canPresentResult(from: generation) else { return }
        retireNativeRead()
        await resume()
    }
    struct SaleEditContext: Equatable {
        let id: UUID
        let sale: BusinessSale
        fileprivate let generation: UInt64
        fileprivate let access: UInt64
    }

    // A launched editor owns its reads. Its route must not depend on the parent's
    // journal stamp, which the editor or another participating writer can change.
    func beginSaleEdit(for candidate: BusinessSale) -> SaleEditContext? {
        guard nativeReadLifetime, !Task.isCancelled, activeSaleEditContext == nil,
              canEditSale, isCurrentSale(candidate), nativeMatchesScope(candidate),
              let activity = candidate.activityId, !activity.isEmpty,
              activity == activity.trimmingCharacters(in: .whitespacesAndNewlines),
              activity.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let context = SaleEditContext(id: UUID(), sale: candidate,
            generation: nativeEpoch, access: readAccess.generation)
        activeSaleEditContext = context
        return context
    }
    func saleEditContextIsCurrent(_ context: SaleEditContext) -> Bool {
        nativeReadLifetime && !Task.isCancelled && activeSaleEditContext == context
            && contextIsCurrent && !nativeSuspended && !readAccess.isDenied
            && context.generation == nativeEpoch && context.access == readAccess.generation
            && nativeRequest == nil && nativePhysicalCommand == nil && nativeUnresolvedCommand == nil
            && nativePublishedEpoch == nativeEpoch && storedSale == context.sale
            && nativeMatchesScope(context.sale)
    }
    func finishSaleEdit(_ context: SaleEditContext) async {
        guard nativeReadLifetime, activeSaleEditContext == context else { return }
        let canReload = saleEditContextIsCurrent(context)
        // Returning a child snapshot is not a fresh read of the parent.
        retireNativeRead()
        guard canReload, !Task.isCancelled else { return }
        await resume()
    }

    struct SalePaymentContext: Equatable {
        let id: UUID
        let sale: BusinessSale
        fileprivate let generation: UInt64
        fileprivate let access: UInt64
    }
    private(set) var activeSalePaymentContext: SalePaymentContext?

    private func beginSalePayment(for candidate: BusinessSale) -> SalePaymentContext? {
        guard nativeReadLifetime, !Task.isCancelled, activeSalePaymentContext == nil,
              canCollect, isCurrentSale(candidate), nativeMatchesScope(candidate) else { return nil }
        let context = SalePaymentContext(id: UUID(), sale: candidate,
            generation: nativeEpoch, access: readAccess.generation)
        activeSalePaymentContext = context
        return context
    }

    func salePaymentContextIsCurrent(_ context: SalePaymentContext) -> Bool {
        nativeReadLifetime && !Task.isCancelled && activeSalePaymentContext == context
            && contextIsCurrent && !nativeSuspended && !readAccess.isDenied
            && context.generation == nativeEpoch && context.access == readAccess.generation
            && nativeRequest == nil && nativePhysicalCommand == nil && nativeUnresolvedCommand == nil
            && activeSaleEditContext == nil && nativePublishedEpoch == nativeEpoch
            && storedSale == context.sale && nativeMatchesScope(context.sale)
    }

    func finishSalePayment(_ context: SalePaymentContext) async {
        guard nativeReadLifetime, activeSalePaymentContext == context else { return }
        let canReload = salePaymentContextIsCurrent(context)
        retireNativeRead()
        guard canReload, !Task.isCancelled else { return }
        await resume()
    }

    struct SaleDocumentsContext: Equatable {
        let id: UUID
        let sale: BusinessSale
        fileprivate let generation: UInt64
        fileprivate let access: UInt64
    }
    private(set) var activeSaleDocumentsContext: SaleDocumentsContext?

    private func beginSaleDocuments(for candidate: BusinessSale) -> SaleDocumentsContext? {
        guard nativeReadLifetime, !Task.isCancelled, activeSaleDocumentsContext == nil,
              isCurrentSale(candidate), nativeMatchesScope(candidate) else { return nil }
        let context = SaleDocumentsContext(id: UUID(), sale: candidate,
            generation: nativeEpoch, access: readAccess.generation)
        activeSaleDocumentsContext = context
        return context
    }

    // Route ownership survives journal changes; the child verifies its own read.
    func saleDocumentsContextIsCurrent(_ context: SaleDocumentsContext) -> Bool {
        nativeReadLifetime && !Task.isCancelled && activeSaleDocumentsContext == context
            && contextIsCurrent && !nativeSuspended && !readAccess.isDenied
            && context.generation == nativeEpoch && context.access == readAccess.generation
            && nativeRequest == nil && nativePhysicalCommand == nil && nativeUnresolvedCommand == nil
            && activeSaleEditContext == nil && activeSalePaymentContext == nil
            && nativePublishedEpoch == nativeEpoch && storedSale == context.sale
            && nativeMatchesScope(context.sale)
    }

    func finishSaleDocuments(_ context: SaleDocumentsContext) async {
        guard nativeReadLifetime, activeSaleDocumentsContext == context else { return }
        let canReload = saleDocumentsContextIsCurrent(context)
        retireNativeRead()
        guard canReload, !Task.isCancelled else { return }
        await resume()
    }

    struct SaleElectronicDetailContext: Equatable {
        let id: UUID
        let sale: BusinessSale
        let document: BusinessDocument
        fileprivate let generation: UInt64
        fileprivate let access: UInt64
    }
    private(set) var activeSaleElectronicDetailContext: SaleElectronicDetailContext?

    private func beginSaleElectronicDetail(for document: BusinessDocument) -> SaleElectronicDetailContext? {
        guard nativeReadLifetime, !Task.isCancelled, activeSaleElectronicDetailContext == nil,
              canViewElectronicDocumentDetail(document), let sale, nativeMatchesScope(sale),
              document.saleId == saleId,
              document.organizationId == nil || document.organizationId == organizationId,
              document.branchId == nil || document.branchId == sale.branchId else { return nil }
        let context = SaleElectronicDetailContext(id: UUID(), sale: sale, document: document,
            generation: nativeEpoch, access: readAccess.generation)
        activeSaleElectronicDetailContext = context
        return context
    }

    // The destination owns a separate read; journal changes do not revoke its route.
    func saleElectronicDetailContextIsCurrent(_ context: SaleElectronicDetailContext) -> Bool {
        nativeReadLifetime && !Task.isCancelled && activeSaleElectronicDetailContext == context
            && contextIsCurrent && !nativeSuspended && !readAccess.isDenied
            && context.generation == nativeEpoch && context.access == readAccess.generation
            && nativeRequest == nil && nativePhysicalCommand == nil && nativeUnresolvedCommand == nil
            && activeSaleEditContext == nil && activeSalePaymentContext == nil && activeSaleDocumentsContext == nil
            && nativePublishedEpoch == nativeEpoch && storedSale == context.sale
            && context.sale.primaryElectronicDocument == context.document && nativeMatchesScope(context.sale)
    }

    func finishSaleElectronicDetail(_ context: SaleElectronicDetailContext) async {
        guard nativeReadLifetime, activeSaleElectronicDetailContext == context else { return }
        let canReload = saleElectronicDetailContextIsCurrent(context)
        retireNativeRead()
        guard canReload, !Task.isCancelled else { return }
        await resume()
    }

    func makeElectronicDocumentDetailViewModel(for document: BusinessDocument,
        documentsRepository: BusinessDocumentsRepository) -> BusinessElectronicDocumentDetailViewModel? {
        guard let context = beginSaleElectronicDetail(for: document) else { return nil }
        return BusinessElectronicDocumentDetailViewModel(
            organizationId: organizationId, documentId: document.documentId,
            effectivePermissions: effectivePermissions, documentsRepository: documentsRepository,
            isContextCurrent: { [weak self] in
                self?.saleElectronicDetailContextIsCurrent(context) ?? false
            },
            onAccessDenied: { [weak self] error in
                guard let self, self.saleElectronicDetailContextIsCurrent(context) else { return }
                self.recordAccessFailure(error)
            })
    }

    func isCurrentSale(_ candidate: BusinessSale) -> Bool {
        !nativeReadLifetime || (hasAuthorizedRead && !isBusy && sale == candidate)
    }
    private func isCurrentDocument(_ document: BusinessDocument?) -> Bool {
        guard nativeReadLifetime else { return true }
        guard hasAuthorizedRead, !isBusy, let document, let current = sale?.primaryElectronicDocument else { return false }
        return document == current
    }
    private func nativeMatchesScope(_ candidate: BusinessSale) -> Bool {
        candidate.id == saleId && (candidate.organizationId == nil || candidate.organizationId == organizationId)
            && !candidate.branchId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (readBranchId == nil || candidate.branchId == readBranchId)
    }
    private func retireNativeRead() {
        activeSaleElectronicDetailContext = nil
        activeSaleDocumentsContext = nil
        activeSaleEditContext = nil
        activeSalePaymentContext = nil
        cancelNativeCommand?()
        nativeEpoch &+= 1
        nativePublishedEpoch = nil
        nativeRequest = nil
        nativeCommand = nil
        storedSale = nil
        isLoading = false
        isConfirming = false
        isCanceling = false
        cancelReason = ""
        errorMessage = nil
        infoMessage = nil
    }
    private func nativeCurrent(_ request: UUID, generation: UInt64, command: Bool = false) -> Bool {
        contextIsCurrent && !nativeSuspended && !Task.isCancelled && nativeEpoch == generation
            && (command ? nativeCommand == request : nativeRequest == request)
    }
    private func nativeReadFailed(_ error: Error) {
        if recordAccessFailure(error) { return }
        retireNativeRead()
        hasAttemptedLoad = true
        errorMessage = "No se pudo verificar la venta. Actualiza para volver a consultar."
    }
    private func loadNative() async {
        guard !nativeSuspended, !Task.isCancelled else { return }
        guard contextIsCurrent else {
            retireNativeRead()
            hasAttemptedLoad = true
            errorMessage = BusinessReadAccessState.restrictedMessage
            return
        }
        let readPermissions: Set<String> = ["*", "business.sales.view", "sales.view", "business.sales.create", "sales.create"]
        let permitsScopedRead = scopedReadBranchId != nil && scopedReadBranchId == readBranchId &&
            scopedReadBranchId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        guard !effectivePermissions.isDisjoint(with: readPermissions) || permitsScopedRead else {
            readAccess.deny()
            retireNativeRead()
            hasAttemptedLoad = true
            errorMessage = "No tienes permiso para consultar ventas."
            return
        }
        retireNativeRead()
        let request = UUID(), generation = nativeEpoch, access = readAccess.generation
        let outcomeSnapshot = currentOutcomeSnapshot
        nativeRequest = request
        isLoading = true
        hasAttemptedLoad = true
        defer {
            if nativeRequest == request {
                nativeRequest = nil
                isLoading = false
                if Task.isCancelled || !contextIsCurrent { retireNativeRead() }
            }
        }
        do {
            let response = try await repository.getSale(organizationId: organizationId, saleId: saleId)
            guard nativeCurrent(request, generation: generation) else { return }
            guard nativeMatchesScope(response.sale) else { throw NativeReadFailure.scope }
            guard outcomeSnapshot == currentOutcomeSnapshot else {
                retireNativeRead()
                infoMessage = "La venta cambió mientras se consultaba. Actualiza para continuar."
                return
            }
            guard readAccess.acceptRead(access) else { return }
            storedSale = response.sale
            nativeOutcomeReadSnapshot = outcomeSnapshot
            nativePublishedEpoch = generation
        } catch {
            guard nativeCurrent(request, generation: generation), !(error is CancellationError) else { return }
            nativeReadFailed(error)
        }
    }
    private enum NativeReadFailure: Error { case scope }

    private func performNativeCommand(cancel: Bool) async -> BusinessSale? {
        guard !hasUnresolvedCommand else { return nil }
        guard nativePhysicalCommand == nil, !Task.isCancelled, hasAuthorizedRead, let currentSale = sale,
              (cancel ? canCancel : canConfirm) else { return nil }
        let request = UUID(), generation = nativeEpoch
        let reason = cancelReason.trimmingCharacters(in: .whitespacesAndNewlines)
        let identity = IdempotencyKey.generate(prefix: cancel ? "sale-cancel" : "sale-confirm")
        nativeCommand = request
        nativePhysicalCommand = request
        isCanceling = cancel
        isConfirming = !cancel
        errorMessage = nil
        infoMessage = nil
        defer {
            if nativePhysicalCommand == request {
                nativePhysicalCommand = nil
                cancelNativeCommand = nil
            }
            if nativeCommand == request {
                nativeCommand = nil
                isConfirming = false
                isCanceling = false
                if Task.isCancelled || !contextIsCurrent { retireNativeRead() }
            }
        }
        do {
            let updated: BusinessSale
            let replayed: Bool
            if cancel {
                let response = try await awaitNativeCommand(request, generation: generation) { [self] in
                    // Cancellation has no context GET; invocation is conservatively potentially sent.
                    try markNativeCommand(request, cancel: true, identity: identity)
                    return try await repository.cancel(organizationId: organizationId, saleId: currentSale.id,
                        revisions: revisions, idempotencyKey: identity,
                        request: CancelSaleRequest(reason: reason.isEmpty ? "Cancelación solicitada desde Nexo Business" : reason))
                }
                guard nativeCurrent(request, generation: generation, command: true) else { return nil }
                updated = response.sale
                replayed = response.idempotencyReplayed == true
            } else {
                let context = SaleConfirmationContext(organizationId: organizationId, saleId: currentSale.id,
                    branchId: currentSale.branchId, activityId: currentSale.activityId,
                    onDispatch: { [weak self] in
                        guard let self else { throw CancellationError() }
                        try self.markNativeCommand(request, cancel: false, identity: identity)
                    }, isCurrent: { [weak self] in
                        guard let self else { return false }
                        return self.nativeCurrent(request, generation: generation, command: true)
                            && self.hasAuthorizedRead && self.storedSale == currentSale && self.isOutcomeReadCurrent
                    })
                let response = try await awaitNativeCommand(request, generation: generation) { [self] in
                    try await repository.confirm(organizationId: organizationId, saleId: currentSale.id,
                        revisions: revisions, idempotencyKey: identity,
                        request: ConfirmSaleRequest(), context: context)
                }
                guard nativeCurrent(request, generation: generation, command: true) else { return nil }
                updated = response.sale
                replayed = response.idempotencyReplayed == true
            }
            guard nativeMatchesScope(updated), hasAuthorizedRead, isOutcomeReadCurrent,
                  nativeCommandResponseMatches(updated, original: currentSale, cancel: cancel) else { throw NativeReadFailure.scope }
            if nativeUnresolvedCommand == request {
                nativeOutcomeReadSnapshot = try commandOutcomeStore?.complete(organizationId: organizationId, saleId: saleId, owner: request)
                nativeUnresolvedCommand = nil
            }
            storedSale = salePreservingKnownElectronicDocument(updated)
            infoMessage = cancel
                ? (replayed ? "Cancelación recuperada de un intento anterior." : "Venta cancelada correctamente.")
                : (replayed ? "Confirmación recuperada de un intento anterior." : "Venta confirmada correctamente.")
            return storedSale
        } catch {
            guard nativeCurrent(request, generation: generation, command: true) else { return nil }
            if error is CancellationError {
                retireNativeRead()
            } else { nativeReadFailed(error) }
            return nil
        }
    }
    private func markNativeCommand(_ request: UUID, cancel: Bool, identity: IdempotencyKey) throws {
        guard commandOutcomeStore == nil || nativeOutcomeReadSnapshot != nil else {
            throw SaleCommandOutcomeStore.StoreError.unavailable
        }
        nativeOutcomeReadSnapshot = try commandOutcomeStore?.begin(organizationId: organizationId, saleId: saleId, owner: request,
            command: cancel ? .cancel : .confirm, idempotencyKey: identity, expectedSnapshot: nativeOutcomeReadSnapshot)
        nativeUnresolvedCommand = request
    }

    private var currentOutcomeSnapshot: SaleCommandOutcomeStore.Snapshot? {
        try? commandOutcomeStore?.snapshot(organizationId: organizationId, saleId: saleId)
    }
    private var isOutcomeReadCurrent: Bool {
        nativeOutcomeReadSnapshot == currentOutcomeSnapshot
    }

    private var hasUnresolvedCommand: Bool {
        nativeUnresolvedCommand != nil
            || commandOutcomeStore?.isBlocked(organizationId: organizationId, saleId: saleId) == true
    }

    private func nativeCommandResponseMatches(_ updated: BusinessSale, original: BusinessSale, cancel: Bool) -> Bool {
        updated.branchId == original.branchId && updated.activityId == original.activityId
            && (cancel ? updated.isCancelledOperationally : updated.normalizedOperationalStatus == "confirmed")
    }

    private func awaitNativeCommand<Response: Sendable>(
        _ request: UUID, generation: UInt64,
        operation: @escaping @MainActor @Sendable () async throws -> Response
    ) async throws -> Response {
        let task = Task {
            try Task.checkCancellation()
            guard nativeCurrent(request, generation: generation, command: true) else { throw CancellationError() }
            return try await operation()
        }
        cancelNativeCommand = { task.cancel() }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    var isAccessDenied: Bool { readAccess.isDenied || (nativeReadLifetime && !contextIsCurrent) }
    var accessGeneration: UInt64 { nativeReadLifetime ? nativeEpoch : readAccess.generation }
    private var storedSale: BusinessSale?
    private(set) var sale: BusinessSale? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedSale }
        set { storedSale = newValue }
    }
    private(set) var isLoading = false
    private(set) var hasAttemptedLoad = false
    private(set) var isConfirming = false
    private(set) var isCanceling = false
    var cancelReason = ""
    var errorMessage: String?
    var infoMessage: String?

    let organizationId: String
    let saleId: String
    let revisions: BusinessRevisions
    let effectivePermissions: Set<String>

    private let repository: SalesRepository
    private let commandOutcomeStore: SaleCommandOutcomeStore?
    private let onAccessDenied: (APIError) -> Void

    var salesRepositoryForPaymentReadiness: SalesRepository {
        repository
    }

    init(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        initialSale: BusinessSale? = nil,
        effectivePermissions: Set<String> = [],
        salesRepository: SalesRepository,
        readBranchId: String? = nil,
        scopedReadBranchId: String? = nil,
        isContextCurrent: @escaping () -> Bool = { true },
        onAccessDenied: @escaping (APIError) -> Void = { _ in }
    ) {
        self.organizationId = organizationId
        self.saleId = saleId
        self.revisions = revisions
        self.storedSale = initialSale
        self.readBranchId = readBranchId ?? initialSale?.branchId
        self.scopedReadBranchId = scopedReadBranchId
        self.parentIsCurrent = isContextCurrent
        self.effectivePermissions = effectivePermissions
        self.repository = salesRepository
        self.commandOutcomeStore = salesRepository.commandOutcomeStore
        self.onAccessDenied = onAccessDenied
    }

    var canEditSale: Bool {
        guard let sale else { return false }
        return !isBusy &&
        hasPermission(["business.sales.create", "sales.create"]) &&
        sale.isEditableForOperationalChanges
    }

    var canConfirm: Bool {
        guard let sale else { return false }
        return !isBusy &&
        hasPermission(["business.sales.confirm", "sales.confirm"]) &&
        SaleStatusPresentation.canConfirm(status: sale.status)
    }

    var canCancel: Bool {
        guard let sale else { return false }
        return !isBusy &&
        hasPermission(["business.sales.cancel", "sales.cancel"]) &&
        sale.isCancellableOperationally
    }

    var operationalEditBlockedReason: String? {
        sale?.operationalEditBlockReason
    }

    var cancellationBlockedReason: String? {
        sale?.cancellationBlockReason
    }

    var canCollect: Bool {
        guard let sale else { return false }
        return !isBusy &&
        sale.isCollectableForOperationalFlow &&
        PaymentStatusPresentation.canCollect(status: sale.paymentStatus) &&
        hasAnyPaymentCapability
    }

    var canViewDocuments: Bool {
        guard sale != nil else { return false }
        return hasPermission(documentViewPermissions + documentIssuePermissions)
    }

    var canIssueElectronicInvoice: Bool {
        guard let sale else { return false }
        return !isBusy && canIssueElectronicInvoice(for: sale)
    }

    var electronicInvoiceBlockedReason: String? {
        guard let sale else { return "No se encontró la venta." }

        if sale.hasElectronicDocumentRegistered {
            return nil
        }

        if sale.isCancelledOperationally {
            return "Esta venta está cancelada. Solo puedes consultar su historial; no se puede cobrar, editar ni emitir comprobante electrónico."
        }

        if sale.isClosedOperationally {
            return "Esta venta está cerrada. Solo puedes consultar su historial y documentos existentes."
        }

        if !sale.isPaidOrFormalCreditForElectronicDocument {
            return "Primero cobra la venta o conviértela en una cuenta por cobrar formal con cliente identificado. En el piloto actual no se emite factura electrónica desde una venta sin cobrar."
        }

        if !sale.electronicInvoiceReadiness.canIssue {
            return sale.electronicInvoiceReadiness.primaryMessage
        }

        if let reason = BusinessElectronicInvoiceCustomerPolicy.blockingMessageForInvoice(sale: sale) {
            return reason
        }


        if !hasElectronicInvoiceIssuePermission {
            return "Tu usuario puede consultar comprobantes, pero no emitir factura electrónica. Pide al administrador activar Emitir factura electrónica."
        }

        if !hasValidEmissionContext(for: sale) {
            return "Actualiza el contexto del negocio antes de emitir factura electrónica."
        }

        return nil
    }

    var shouldLoadOnAppear: Bool {
        if nativeReadLifetime { return !hasAuthorizedRead && nativeRequest == nil && !nativeSuspended }
        guard !isLoading else { return false }
        guard let sale else { return true }
        return sale.requiresDetailHydrationForEditingOrPayment
    }

    var commandOutcomeMessage: String? {
        guard nativeReadLifetime, nativePhysicalCommand == nil,
              contextIsCurrent, !nativeSuspended, !readAccess.isDenied else { return nil }
        if hasUnresolvedCommand {
            if let sale, PaymentStatusPresentation.isCollected(sale.paymentStatus) {
                return "La venta figura pagada. Queda pendiente verificar una operación anterior; no registres otro cobro."
            }
            return "El resultado de la operación está pendiente de verificación. Puedes actualizar la venta para consultar su estado; las acciones siguen bloqueadas."
        }
        guard nativePublishedEpoch == nativeEpoch, storedSale != nil, !isOutcomeReadCurrent else { return nil }
        return "La venta cambió en otra pantalla. Actualiza para continuar."
    }

    private var isBusy: Bool {
        isLoading || isConfirming || isCanceling || (nativeReadLifetime && nativePhysicalCommand != nil)
            || (nativeReadLifetime && hasUnresolvedCommand)
            || (nativeReadLifetime && !isOutcomeReadCurrent)
            || (nativeReadLifetime && activeSaleEditContext != nil)
            || (nativeReadLifetime && activeSalePaymentContext != nil)
            || (nativeReadLifetime && activeSaleDocumentsContext != nil)
            || (nativeReadLifetime && activeSaleElectronicDetailContext != nil)
    }

    private var hasAnyPaymentCapability: Bool {
        hasPermission(paymentPermissions + receivablePermissions)
    }

    private var hasElectronicInvoiceIssuePermission: Bool {
        hasPermission(electronicInvoiceIssuePermissions)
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

    private var documentIssuePermissions: [String] {
        [
            "business.documents.issue_internal_ticket",
            "documents.issue_internal_ticket",
            "business.documents.register_physical_sale_note",
            "documents.register_physical_sale_note"
        ] + electronicInvoiceIssuePermissions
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

    private var paymentPermissions: [String] {
        [
            "business.payments.collect",
            "payments.collect",
            "business.payments.register",
            "payments.register"
        ]
    }

    private var receivablePermissions: [String] {
        [
            "business.receivables.create",
            "receivables.create",
            "business.payments.mark_as_credit",
            "payments.mark_as_credit"
        ]
    }

    private var electronicDocumentDownloadRidePermissions: [String] {
        [
            "documents.electronic_invoice.download_ride",
            "business.documents.download_ride",
            "documents.download_ride",
            "business.electronic_documents.download_ride"
        ]
    }

    private var electronicDocumentDownloadXmlPermissions: [String] {
        [
            "documents.electronic_invoice.download_xml",
            "business.documents.download_xml",
            "documents.download_xml",
            "business.electronic_documents.download_xml"
        ]
    }

    func documentActionTitle(for sale: BusinessSale) -> String {
        guard !sale.hasElectronicDocumentRegistered else {
            return sale.primaryElectronicDocument == nil ? "Ver comprobantes" : "Ver factura"
        }

        return canIssueElectronicInvoice(for: sale)
            ? "Emitir factura electrónica"
            : "Ver comprobantes"
    }

    func documentActionSystemImage(for sale: BusinessSale) -> String {
        guard !sale.hasElectronicDocumentRegistered else {
            return "doc.text.magnifyingglass"
        }

        return canIssueElectronicInvoice(for: sale)
            ? "doc.badge.plus"
            : "doc.text"
    }

    func canNavigateToDocuments(for sale: BusinessSale) -> Bool {
        guard isCurrentSale(sale) else { return false }
        if sale.hasElectronicDocumentRegistered {
            return hasPermission(documentViewPermissions)
        }

        return canIssueElectronicInvoice(for: sale)
    }


    func canViewElectronicDocumentDetail(_ document: BusinessDocument?) -> Bool {
        guard isCurrentDocument(document) else { return false }
        guard document != nil else { return false }
        return hasPermission(documentViewPermissions)
    }

    func canDownloadElectronicDocumentRide(_ document: BusinessDocument?) -> Bool {
        guard isCurrentDocument(document) else { return false }
        guard let document else { return false }
        guard hasPermission(electronicDocumentDownloadRidePermissions) else { return false }
        return document.hasRide || document.availableActions.contains(.downloadRide)
    }

    func canDownloadElectronicDocumentXml(_ document: BusinessDocument?) -> Bool {
        guard isCurrentDocument(document) else { return false }
        guard let document else { return false }
        guard hasPermission(electronicDocumentDownloadXmlPermissions) else { return false }
        return document.hasXml || document.availableActions.contains(.downloadXml)
    }

    func canShareElectronicDocumentRide(_ document: BusinessDocument?) -> Bool {
        canDownloadElectronicDocumentRide(document)
    }

    func electronicDocumentXmlAuthorizedOnly(_ document: BusinessDocument) -> Bool {
        BusinessDocumentStatusPresentation.isAuthorized(document.effectiveStatus)
    }

    func electronicDocumentActionHint(for document: BusinessDocument?) -> String {
        guard let document else {
            return "Sin archivo asociado a esta venta."
        }

        let canDownloadRide = canDownloadElectronicDocumentRide(document)
        let canDownloadXml = canDownloadElectronicDocumentXml(document)

        if canDownloadRide && canDownloadXml {
            return "Puedes revisar el detalle, abrir/compartir el RIDE y abrir el XML desde esta venta."
        }

        if canDownloadRide {
            return "Puedes abrir o compartir el RIDE desde esta venta."
        }

        if canDownloadXml {
            return "Puedes abrir el XML desde esta venta."
        }

        return "Puedes revisar el detalle documental. Los archivos se muestran solo si tu rol y el backend los permiten."
    }

    func canIssueElectronicInvoice(for sale: BusinessSale) -> Bool {
        guard isCurrentSale(sale) else { return false }
        return !sale.hasElectronicDocumentRegistered &&
        BusinessDocumentStatusPresentation.isMissingElectronicDocument(sale.effectiveDocumentStatus) &&
        sale.canStartNewElectronicDocumentUnderPilotPolicy &&
        sale.electronicInvoiceReadiness.canIssue &&
        BusinessElectronicInvoiceCustomerPolicy.blockingMessageForInvoice(sale: sale) == nil &&
        hasElectronicInvoiceIssuePermission &&
        hasValidEmissionContext(for: sale)
    }

    func load() async {
        if nativeReadLifetime { await loadNative(); return }
        guard !isLoading else { return }

        isLoading = true
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer {
            isLoading = false
            hasAttemptedLoad = true
        }

        do {
            let response = try await repository.getSale(
                organizationId: organizationId,
                saleId: saleId
            )
            guard readAccess.acceptRead(generation) else { return }
            sale = salePreservingKnownElectronicDocument(response.sale)
        } catch {
            if readAccess.isCurrent(generation), !recordAccessFailure(error) {
                if let apiError = error as? APIError {
                    handle(apiError: apiError)
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    func refresh() async {
        await load()
    }

    @discardableResult
    func applySaleUpdate(_ updatedSale: BusinessSale, generation: UInt64? = nil) -> Bool {
        if nativeReadLifetime {
            guard !Task.isCancelled, hasAuthorizedRead, let generation, generation == nativeEpoch,
                  activeSaleEditContext == nil, activeSalePaymentContext == nil, activeSaleDocumentsContext == nil, !hasUnresolvedCommand, isOutcomeReadCurrent, nativeMatchesScope(updatedSale), activeSaleElectronicDetailContext == nil else { return false }
            storedSale = salePreservingKnownElectronicDocument(updatedSale)
            return true
        }
        guard readAccess.acceptsUpdate(generation) else { return false }
        sale = salePreservingKnownElectronicDocument(updatedSale)
        return true
    }

    func makeBusinessDocumentsViewModel(documentsRepository: BusinessDocumentsRepository) -> BusinessDocumentsViewModel? {
        guard !isAccessDenied, let sale, !nativeReadLifetime || !isBusy else { return nil }
        let generation = accessGeneration
        let context = nativeReadLifetime ? beginSaleDocuments(for: sale) : nil
        guard !nativeReadLifetime || context != nil else { return nil }
        return BusinessDocumentsViewModel(
            organizationId: organizationId,
            sale: sale,
            effectivePermissions: effectivePermissions,
            branchId: sale.branchId,
            activityId: sale.activityId,
            revisions: revisions,
            documentsRepository: documentsRepository,
            salesRepository: repository,
            isContextCurrent: { [weak self] in
                guard let self else { return false }
                if let context { return self.saleDocumentsContextIsCurrent(context) }
                return self.canPresentResult(from: generation)
            },
            onAccessDenied: { [weak self] error in
                guard let self else { return }
                if let context {
                    guard self.saleDocumentsContextIsCurrent(context) else { return }
                } else {
                    guard self.canPresentResult(from: generation) else { return }
                }
                self.recordAccessFailure(error)
            }
        )
    }

    func makePaymentRegisterViewModel(
        cashRepository: CashRepository,
        paymentsRepository: PaymentsRepository,
        receivablesRepository: ReceivablesRepository,
        documentsRepository: BusinessDocumentsRepository? = nil
    ) -> PaymentRegisterViewModel? {
        guard !isAccessDenied, let sale, !nativeReadLifetime || !isBusy else { return nil }
        let generation = accessGeneration
        let context = nativeReadLifetime ? beginSalePayment(for: sale) : nil
        guard !nativeReadLifetime || context != nil else { return nil }
        return PaymentRegisterViewModel(
            organizationId: organizationId,
            branchId: sale.branchId,
            sale: sale,
            effectivePermissions: effectivePermissions,
            cashRepository: cashRepository,
            paymentsRepository: paymentsRepository,
            receivablesRepository: receivablesRepository,
            documentsRepository: documentsRepository,
            salesRepository: repository,
            activityId: sale.activityId,
            revisions: revisions,
            isContextCurrent: { [weak self] in
                guard let self else { return false }
                if let context { return self.salePaymentContextIsCurrent(context) }
                return self.canPresentResult(from: generation)
            },
            onAccessDenied: { [weak self] error in
                guard let self else { return }
                if let context {
                    guard self.salePaymentContextIsCurrent(context) else { return }
                } else {
                    guard self.canPresentResult(from: generation) else { return }
                }
                self.recordAccessFailure(error)
            }
        )
    }

    func canPresentResult(from generation: UInt64) -> Bool {
        if nativeReadLifetime { return !Task.isCancelled && hasAuthorizedRead && activeSaleEditContext == nil && activeSalePaymentContext == nil && activeSaleDocumentsContext == nil && generation == nativeEpoch && !hasUnresolvedCommand && isOutcomeReadCurrent && activeSaleElectronicDetailContext == nil }
        return readAccess.acceptsUpdate(generation)
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        if nativeReadLifetime && (Task.isCancelled || !contextIsCurrent || nativeSuspended) { return false }
        guard let apiError = error as? APIError, BusinessReadAccessState.isDenial(apiError) else { return false }
        readAccess.deny()
        if nativeReadLifetime { retireNativeRead() }
        sale = nil
        cancelReason = ""
        hasAttemptedLoad = true
        infoMessage = nil
        errorMessage = BusinessReadAccessState.restrictedMessage
        onAccessDenied(apiError)
        return true
    }

    func prepareElectronicDocumentFile(
        _ document: BusinessDocument,
        xml: Bool,
        repository: BusinessDocumentFileDownloadingRepository
    ) async -> BusinessDocumentDownloadedFile? {
        guard !isAccessDenied else { return nil }
        guard xml ? canDownloadElectronicDocumentXml(document) : canDownloadElectronicDocumentRide(document) else {
            errorMessage = "No tienes permiso para descargar este archivo."
            return nil
        }
        let generation = accessGeneration
        errorMessage = nil
        do {
            let file: BusinessDocumentDownloadedFile
            if xml {
                file = try await repository.downloadElectronicDocumentXmlFile(
                    organizationId: organizationId,
                    documentId: document.documentId,
                    authorizedOnly: electronicDocumentXmlAuthorizedOnly(document)
                )
            } else {
                file = try await repository.downloadElectronicDocumentRideFile(
                    organizationId: organizationId,
                    documentId: document.documentId
                )
            }
            guard canPresentResult(from: generation), isCurrentDocument(document) else { return nil }
            return file
        } catch {
            guard (nativeReadLifetime ? canPresentResult(from: generation) : readAccess.isCurrent(generation)),
                  !(error is CancellationError) else { return nil }
            if !recordAccessFailure(error) {
                errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription
            }
            return nil
        }
    }

    @discardableResult
    func confirm() async -> BusinessSale? {
        if nativeReadLifetime { return await performNativeCommand(cancel: false) }
        guard let sale else {
            errorMessage = "No se encontró la venta. Actualiza e inténtalo nuevamente."
            return nil
        }

        guard canConfirm else {
            errorMessage = "No puedes confirmar esta venta con tu usuario o estado actual."
            return nil
        }

        isConfirming = true
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer {
            isConfirming = false
        }

        do {
            let response = try await repository.confirm(
                organizationId: organizationId,
                saleId: sale.id,
                revisions: revisions,
                idempotencyKey: .generate(prefix: "sale-confirm"),
                request: ConfirmSaleRequest()
            )
            guard readAccess.acceptsUpdate(generation) else { return nil }
            let updated = salePreservingKnownElectronicDocument(response.sale)
            self.sale = updated
            infoMessage = response.idempotencyReplayed == true
                ? "Confirmación recuperada de un intento anterior."
                : "Venta confirmada correctamente."
            return updated
        } catch {
            if readAccess.isCurrent(generation), !recordAccessFailure(error) {
                if let apiError = error as? APIError {
                    handle(apiError: apiError)
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }

        return nil
    }

    func cancel() async {
        if nativeReadLifetime { _ = await performNativeCommand(cancel: true); return }
        guard let sale else {
            errorMessage = "No se encontró la venta. Actualiza e inténtalo nuevamente."
            return
        }

        guard canCancel else {
            errorMessage = cancellationBlockedReason ?? "No puedes cancelar esta venta con tu usuario o estado actual."
            return
        }

        let trimmedReason = cancelReason
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let finalReason = trimmedReason.isEmpty
            ? "Cancelación solicitada desde Nexo Business"
            : trimmedReason

        isCanceling = true
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer {
            isCanceling = false
        }

        do {
            let response = try await repository.cancel(
                organizationId: organizationId,
                saleId: sale.id,
                revisions: revisions,
                idempotencyKey: .generate(prefix: "sale-cancel"),
                request: CancelSaleRequest(
                    reason: finalReason
                )
            )

            guard readAccess.acceptsUpdate(generation) else { return }
            self.sale = salePreservingKnownElectronicDocument(response.sale)
            infoMessage = response.idempotencyReplayed == true
                ? "Cancelación recuperada de un intento anterior."
                : "Venta cancelada correctamente."
        } catch {
            if readAccess.isCurrent(generation), !recordAccessFailure(error) {
                if let apiError = error as? APIError {
                    handle(apiError: apiError)
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func hasValidEmissionContext(for sale: BusinessSale) -> Bool {
        !sale.branchId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        sale.activityId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private func salePreservingKnownElectronicDocument(_ loadedSale: BusinessSale) -> BusinessSale {
        let candidates = [loadedSale.primaryElectronicDocument, sale?.primaryElectronicDocument].compactMap { $0 }

        if let bestDocument = BusinessDocument.bestElectronicInvoice(in: candidates) {
            return loadedSale.replacingElectronicDocument(bestDocument)
        }

        return loadedSale
    }

    private func hasPermission(_ permissions: [String]) -> Bool {
        (!nativeReadLifetime || hasAuthorizedRead) && !isAccessDenied
            && (effectivePermissions.contains("*") || permissions.contains { effectivePermissions.contains($0) })
    }

    private func handle(apiError: APIError) {
        if isBusinessRevisionConflict(apiError) {
            errorMessage = "El contexto del negocio está desactualizado. Actualiza la venta o vuelve a cargar el contexto antes de continuar."
            infoMessage = "Nexo detectó una revisión antigua de catálogo/impuestos. No se registró ningún cambio."
            return
        }

        errorMessage = apiError.userMessage

        if apiError.statusCode == 409 || apiError.statusCode == 428 {
            infoMessage = "Actualiza el contexto del negocio antes de continuar."
        }
    }

    private func isBusinessRevisionConflict(_ error: APIError) -> Bool {
        guard error.statusCode == 409 || error.statusCode == 428 else { return false }
        let message = error.userMessage.lowercased()
        return message.contains("business_revision_conflict") ||
        message.contains("catalog revision is stale") ||
        message.contains("revision is stale") ||
        message.contains("contexto del negocio")
    }
}

private extension BusinessSale {
    var requiresDetailHydrationForEditingOrPayment: Bool {
        // Historial y ventas pendientes pueden entregar solo resumen: total + itemCount,
        // pero sin líneas. Para editar/cobrar/documentar siempre forzamos GET detalle.
        items.isEmpty
    }
}
