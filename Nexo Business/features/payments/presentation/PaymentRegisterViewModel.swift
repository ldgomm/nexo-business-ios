//
//  PaymentRegisterViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 16/6/26.
//
import Foundation
import Observation

enum PaymentRegisterMode: String, CaseIterable, Identifiable, Sendable, Hashable {
    case cash
    case transfer
    case card
    case credit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cash:
            return "Efectivo"
        case .transfer:
            return "Transferencia"
        case .card:
            return "Tarjeta"
        case .credit:
            return "Cuenta por cobrar"
        }
    }

    var systemImage: String {
        switch self {
        case .cash:
            return "banknote"
        case .transfer:
            return "arrow.left.arrow.right"
        case .card:
            return "creditcard"
        case .credit:
            return "person.crop.circle.badge.clock"
        }
    }

    var paymentMethod: BusinessPaymentMethod? {
        switch self {
        case .cash:
            return .cash
        case .transfer:
            return .transfer
        case .card:
            return .card
        case .credit:
            return nil
        }
    }
}

@MainActor
@Observable
class PaymentRegisterViewModel {
    private var readAccess = BusinessReadAccessState()
    private var nativeReadLifetime = false
    private var nativeEpoch: UInt64 = 0
    private var nativePublishedEpoch: UInt64?
    private var nativeOutcomeReadSnapshot: SaleCommandOutcomeStore.Snapshot?
    private var nativeReadRequest: UUID?
    private var nativeCashRequest: UUID?
    private var nativeCashPublishedEpoch: UInt64?
    private var nativeCashOutcomeReadSnapshot: SaleCommandOutcomeStore.Snapshot?
    private var nativeCashResultSnapshot: SaleCommandOutcomeStore.Snapshot?
    private let cashCommandSession: BusinessCashCommandSession
    private var nativePendingOperations: Set<UUID> = []
    private var nativeSuspended = false
    private var nativeInvalidated = false
    private let parentIsCurrent: () -> Bool

    private init(
        organizationId: String, branchId: String, saleId: String,
        effectivePermissions: Set<String>, cashRepository: CashRepository,
        paymentsRepository: PaymentsRepository, receivablesRepository: ReceivablesRepository,
        documentsRepository: BusinessDocumentsRepository?, salesRepository: SalesRepository?,
        activityId: String?, revisions: BusinessRevisions?,
        isContextCurrent: @escaping () -> Bool, onAccessDenied: @escaping (APIError) -> Void
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.saleId = saleId
        self.effectivePermissions = effectivePermissions
        self.cashRepository = cashRepository
        self.cashCommandSession = BusinessCashCommandSession(organizationId: organizationId, branchId: branchId, repository: cashRepository)
        self.paymentsRepository = paymentsRepository
        self.receivablesRepository = receivablesRepository
        self.documentsRepository = documentsRepository
        self.salesRepository = salesRepository
        self.activityId = activityId
        self.revisions = revisions
        self.parentIsCurrent = isContextCurrent
        self.onAccessDenied = onAccessDenied
        self.amount = ""
        self.customerId = ""
        self.selectedMode = Self.initialMode(effectivePermissions: effectivePermissions)
        self.nativeReadLifetime = true
        self.cashCommandSession.isEnabled = true
    }

    func makeNativePaymentModel() -> PaymentRegisterViewModel {
        PaymentRegisterViewModel(
            organizationId: organizationId, branchId: branchId, saleId: saleId,
            effectivePermissions: effectivePermissions, cashRepository: cashRepository,
            paymentsRepository: paymentsRepository, receivablesRepository: receivablesRepository,
            documentsRepository: documentsRepository, salesRepository: salesRepository,
            activityId: activityId, revisions: revisions,
            isContextCurrent: parentIsCurrent, onAccessDenied: onAccessDenied
        )
    }

    private var hasAuthorizedCashRead: Bool {
        guard nativeReadLifetime, !cashCommandSession.allowsLegacyRecovery else { return true }
        return nativeCashRequest == nil && nativeCashPublishedEpoch == nativeEpoch
            && cashCommandSession.canWrite
    }

    private func cashPaymentSnapshotIsCurrent(_ snapshot: SaleCommandOutcomeStore.Snapshot?) -> Bool {
        guard !cashCommandSession.allowsLegacyRecovery else { return true }
        guard let snapshot, !snapshot.isPending else { return false }
        return cashCommandSession.matches(snapshot)
    }

    private var cashPaymentResultIsCurrent: Bool {
        !nativeReadLifetime || storedLastSubmittedMode != .cash
            || cashPaymentSnapshotIsCurrent(nativeCashResultSnapshot)
    }

    var cashOutcomeReadMessage: String? {
        guard nativeReadLifetime, contextIsCurrent, !nativeSuspended, !readAccess.isDenied,
              selectedMode == .cash, hasPaymentPermission, canViewCashCurrent else { return nil }
        if cashCommandSession.isBlocked {
            return "Hay una operación de caja pendiente de verificar. Revisa su resultado antes de abrir caja o cobrar en efectivo."
        }
        if !isLoadingCash && !hasAuthorizedCashRead {
            return "La caja necesita una consulta nueva. Actualiza antes de cobrar en efectivo."
        }
        return nil
    }

    private func discardNativeCashRead() {
        cashCommandSession.invalidateRead()
        nativeCashOutcomeReadSnapshot = nil
        nativeCashPublishedEpoch = nil
        storedCurrentCashSession = nil
        discardSubmissionConfirmation()
    }

    private func refreshNativeCash() async -> Bool {
        guard !Task.isCancelled, hasAuthorizedRead, !hasPendingOperation,
              !isSubmitting, !isIssuingElectronicDocument else { return false }
        guard availableModes.contains(selectedMode) else { return false }
        guard selectedMode == .cash else {
            discardNativeCashRead()
            errorMessage = nil
            return true
        }
        guard hasPaymentPermission, canViewCashCurrent else {
            discardNativeCashRead()
            errorMessage = "No tienes permiso para consultar caja. Pide a un cajero o administrador que registre el cobro en efectivo."
            return false
        }
        guard !isLoadingCash else { return false }
        discardNativeCashRead()
        let boundary: SaleCommandOutcomeStore.Snapshot?
        do { boundary = try cashCommandSession.captureRead() }
        catch {
            errorMessage = "No se pudo verificar el estado de caja. Actualiza antes de cobrar en efectivo."
            return false
        }
        let request = UUID(), generation = nativeEpoch, selectedGeneration = modeGeneration
        nativeCashRequest = request
        isLoadingCash = true
        errorMessage = nil
        defer {
            if nativeCashRequest == request {
                nativeCashRequest = nil
                isLoadingCash = false
                finishNativeOperation(generation: generation)
            }
        }
        do {
            let response = try await cashRepository.current(organizationId: organizationId, branchId: branchId)
            guard nativeCashRequest == request, acceptsPaymentUpdate(generation),
                  selectedGeneration == modeGeneration else { return false }
            guard cashCommandSession.matches(boundary) else {
                discardNativeCashRead()
                return false
            }
            guard nativeCashMatches(response.session) else {
                failNativePayment(NativePaymentFailure.scope)
                return false
            }
            guard cashCommandSession.acceptRead(boundary) else { return false }
            nativeCashOutcomeReadSnapshot = boundary
            nativeCashPublishedEpoch = generation
            currentCashSession = response.session
            return cashCommandSession.canWrite
        } catch {
            guard nativeCashRequest == request, isCurrentPaymentRequest(generation),
                  selectedGeneration == modeGeneration else { return false }
            guard cashCommandSession.matches(boundary) else {
                discardNativeCashRead()
                return false
            }
            guard !recordAccessFailure(error) else { return false }
            discardNativeCashRead()
            if error is CancellationError { retireNativePayment() }
            else { errorMessage = "No se pudo verificar la caja. Actualiza antes de cobrar en efectivo." }
            return false
        }
    }

    private func openNativeCashAutomatically() async -> Bool {
        guard !Task.isCancelled, hasAuthorizedRead, hasAuthorizedCashRead, !hasPendingOperation,
              selectedMode == .cash, canOpenCashAutomatically, !isLoadingCash,
              currentCashSession?.isOpen != true else { return false }
        let request = UUID(), generation = nativeEpoch, selectedGeneration = modeGeneration
        let identity = BusinessMutationIdentity.generate(prefix: "cash-auto-open")
        let payload = OpenCashSessionRequest(branchId: branchId, openingAmount: "0.00",
            note: "Apertura automática antes de cobrar", requestId: identity.requestId)
        do {
            try cashCommandSession.begin(owner: request, command: .open, cashSessionId: nil,
                key: identity.idempotencyKey, requestId: identity.requestId)
        } catch {
            discardNativeCashRead()
            errorMessage = "No se pudo verificar la apertura de caja. Actualiza antes de continuar."
            return false
        }
        discardNativeCashRead()
        nativeCashRequest = request
        isLoadingCash = true
        let operation = beginNativeOperation()
        errorMessage = nil
        defer {
            if nativeCashRequest == request {
                nativeCashRequest = nil
                isLoadingCash = false
                finishNativeOperation(generation: generation)
            }
            endNativeOperation(operation, generation: generation)
        }
        do {
            guard cashCommandSession.owns(request), acceptsPaymentUpdate(generation),
                  selectedGeneration == modeGeneration, nativeCashRequest == request else { return false }
            let response = try await cashRepository.open(organizationId: organizationId,
                idempotencyKey: identity.idempotencyKey, request: payload)
            guard cashCommandSession.owns(request), acceptsPaymentUpdate(generation),
                  selectedGeneration == modeGeneration, nativeCashRequest == request else { return false }
            guard nativeCashMatches(response.session) else { throw NativePaymentFailure.scope }
            if !cashCommandSession.allowsLegacyRecovery {
                guard response.idempotencyReplayed != true, response.session.isOpen,
                      let opening = response.session.openingAmount,
                      opening.currency == MoneyAmount(amount: payload.openingAmount).currency,
                      sequenceDecimal(opening.amount) == sequenceDecimal(payload.openingAmount) else {
                    throw NativePaymentFailure.scope
                }
            }
            try cashCommandSession.complete(owner: request)
            nativeCashOutcomeReadSnapshot = try cashCommandSession.captureRead()
            nativeCashPublishedEpoch = generation
            currentCashSession = response.session
            return true
        } catch {
            guard cashCommandSession.owns(request), acceptsPaymentUpdate(generation),
                  selectedGeneration == modeGeneration, nativeCashRequest == request else { return false }
            failNativePayment(error)
            return false
        }
    }

    var contextIsCurrent: Bool {
        !nativeInvalidated && parentIsCurrent() && !normalized(organizationId).isEmpty
            && !normalized(branchId).isEmpty && !normalized(saleId).isEmpty
    }
    var hasAuthorizedRead: Bool {
        guard nativeReadLifetime else { return !isAccessDenied && storedSale != nil }
        guard activeSaleDocumentsContext == nil else { return false }
        return contextIsCurrent && !nativeSuspended && !readAccess.isDenied
            && nativeReadRequest == nil && nativePublishedEpoch == nativeEpoch && storedSale != nil
            && paymentOutcomeSnapshotIsCurrent(nativeOutcomeReadSnapshot)
    }
    var hasPendingOperation: Bool { nativeReadLifetime && !nativePendingOperations.isEmpty }
    private func paymentOutcomeSnapshotIsCurrent(_ snapshot: SaleCommandOutcomeStore.Snapshot?,
        allowPending: Bool = false) -> Bool {
        guard let store = salesRepository?.commandOutcomeStore else { return true }
        guard let snapshot,
              let current = try? store.snapshot(organizationId: organizationId, saleId: saleId),
              current == snapshot else { return false }
        return allowPending || !current.isPending
    }
    var paymentOutcomeReadMessage: String? {
        guard nativeReadLifetime, contextIsCurrent, !nativeSuspended, !readAccess.isDenied,
              hasPaymentPermission || hasReceivablePermission,
              let store = salesRepository?.commandOutcomeStore else { return nil }
        guard let current = try? store.snapshot(organizationId: organizationId, saleId: saleId) else {
            return "No se pudo verificar el estado de la operación. Vuelve a consultar la venta antes de cobrar."
        }
        if current.isPending {
            return "Hay una operación de venta pendiente. Revisa su resultado antes de continuar con el cobro."
        }
        if let snapshot = nativeOutcomeReadSnapshot, current != snapshot {
            return "La venta cambió desde la última consulta. Actualízala antes de continuar con el cobro."
        }
        if nativeOutcomeReadSnapshot == nil && storedSale != nil {
            return "Vuelve a consultar la venta para verificar su estado antes de cobrar."
        }
        return nil
    }
    var paymentReadMessage: String {
        paymentOutcomeReadMessage ?? errorMessage ?? "Consulta la venta para revisar el cobro."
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
              canOpenSaleDocuments, sale == candidate, nativeSaleMatches(candidate) else { return nil }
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
            && nativeReadRequest == nil && nativeCashRequest == nil
            && !isSubmitting && !isIssuingElectronicDocument && !isPreparingCash && !hasPendingOperation
            && nativePublishedEpoch == nativeEpoch && storedSale == context.sale
            && nativeSaleMatches(context.sale)
    }

    func finishSaleDocuments(_ context: SaleDocumentsContext) async {
        guard nativeReadLifetime, activeSaleDocumentsContext == context else { return }
        let canReload = saleDocumentsContextIsCurrent(context)
        retireNativePayment()
        guard canReload, !Task.isCancelled else { return }
        await resume()
    }

    var canOpenSaleDocuments: Bool {
        !isAccessDenied && documentsRepository != nil && activityId != nil && revisions != nil
            && (!nativeReadLifetime || (hasAuthorizedRead && !Task.isCancelled
                && !isSubmitting && !isIssuingElectronicDocument && !isPreparingCash
                && !isLoadingCash && !hasPendingOperation && nativeCashRequest == nil))
            && sale != nil
    }

    struct SubmissionConfirmation: Equatable {
        let id: UUID
        let mode: PaymentRegisterMode
        let issueElectronicDocumentAfterPayment: Bool
        let title: String
        let message: String
        let buttonTitle: String
        fileprivate let generation: UInt64
        fileprivate let outcomeSnapshot: SaleCommandOutcomeStore.Snapshot?
        fileprivate let cashOutcomeSnapshot: SaleCommandOutcomeStore.Snapshot?
        fileprivate let sale: BusinessSale
        fileprivate let cashSession: CashSession?
        fileprivate let customer: BusinessCustomer?
        fileprivate let customerId: String
        fileprivate let amount: String
        fileprivate let reference: String
        fileprivate let note: String
        fileprivate let useDueDate: Bool
        fileprivate let dueDate: Date
    }
    private var pendingSubmissionConfirmationId: UUID?

    func prepareSubmissionConfirmation(issueElectronicDocumentAfterPayment: Bool = false) -> SubmissionConfirmation? {
        discardSubmissionConfirmation()
        guard nativeReadLifetime, !Task.isCancelled, hasAuthorizedRead, let sale,
              selectedMode == .credit
                ? (!issueElectronicDocumentAfterPayment && canCreateReceivable)
                : (canSubmitPayment && (!issueElectronicDocumentAfterPayment || canSubmitPaymentAndIssueElectronicDocument))
        else { return nil }
        let confirmation = SubmissionConfirmation(id: UUID(), mode: selectedMode,
            issueElectronicDocumentAfterPayment: issueElectronicDocumentAfterPayment,
            title: submitConfirmationTitle(issueElectronicDocumentAfterPayment: issueElectronicDocumentAfterPayment),
            message: submitConfirmationMessage(issueElectronicDocumentAfterPayment: issueElectronicDocumentAfterPayment),
            buttonTitle: submitButtonTitle(issueElectronicDocumentAfterPayment: issueElectronicDocumentAfterPayment),
            generation: accessGeneration, outcomeSnapshot: nativeOutcomeReadSnapshot,
            cashOutcomeSnapshot: selectedMode == .cash ? nativeCashOutcomeReadSnapshot : nil,
            sale: sale, cashSession: currentCashSession, customer: selectedCustomer, customerId: customerId,
            amount: amount, reference: reference, note: note, useDueDate: useDueDate, dueDate: dueDate)
        pendingSubmissionConfirmationId = confirmation.id
        return confirmation
    }

    func canSubmitConfirmation(_ confirmation: SubmissionConfirmation) -> Bool {
        guard nativeReadLifetime, !Task.isCancelled, hasAuthorizedRead,
              pendingSubmissionConfirmationId == confirmation.id,
              accessGeneration == confirmation.generation,
              nativeOutcomeReadSnapshot == confirmation.outcomeSnapshot,
              paymentOutcomeSnapshotIsCurrent(confirmation.outcomeSnapshot),
              confirmation.mode != .cash || (nativeCashOutcomeReadSnapshot == confirmation.cashOutcomeSnapshot
                && cashPaymentSnapshotIsCurrent(confirmation.cashOutcomeSnapshot)),
              sale == confirmation.sale, currentCashSession == confirmation.cashSession,
              selectedCustomer == confirmation.customer, customerId == confirmation.customerId,
              selectedMode == confirmation.mode, amount == confirmation.amount,
              reference == confirmation.reference, note == confirmation.note,
              useDueDate == confirmation.useDueDate, dueDate == confirmation.dueDate else { return false }
        if confirmation.mode == .credit {
            return !confirmation.issueElectronicDocumentAfterPayment && canCreateReceivable
        }
        return canSubmitPayment && (!confirmation.issueElectronicDocumentAfterPayment || canSubmitPaymentAndIssueElectronicDocument)
    }

    func discardSubmissionConfirmation(_ confirmation: SubmissionConfirmation? = nil) {
        if confirmation == nil || pendingSubmissionConfirmationId == confirmation?.id {
            pendingSubmissionConfirmationId = nil
        }
    }

    private func consumeSubmissionConfirmation(_ confirmation: SubmissionConfirmation) -> Bool {
        guard canSubmitConfirmation(confirmation) else {
            discardSubmissionConfirmation(confirmation)
            return false
        }
        pendingSubmissionConfirmationId = nil
        return true
    }

    func submit(_ confirmation: SubmissionConfirmation) async {
        if confirmation.mode == .credit {
            await createReceivable(confirmation: confirmation)
        } else {
            await registerPayment(issueElectronicDocumentAfterPayment: confirmation.issueElectronicDocumentAfterPayment,
                confirmation: confirmation)
        }
    }

    private func beginNativeOperation() -> UUID? {
        guard nativeReadLifetime else { return nil }
        let operation = UUID()
        nativePendingOperations.insert(operation)
        return operation
    }
    private func endNativeOperation(_ operation: UUID?, generation: UInt64) {
        guard let operation, nativePendingOperations.remove(operation) != nil else { return }
        if generation != nativeEpoch {
            retireNativePayment()
            if !nativeSuspended && contextIsCurrent && !readAccess.isDenied && !Task.isCancelled {
                errorMessage = "Actualiza la venta para comprobar el resultado de la operación anterior."
            }
        }
    }
    func resume(autoPrepareCash: Bool = false) async {
        guard nativeReadLifetime else {
            await prepareInitialLoadForPaymentScreen(autoPrepareCash: autoPrepareCash)
            return
        }
        guard !Task.isCancelled else { return }
        if let context = activeSaleDocumentsContext, saleDocumentsContextIsCurrent(context) { return }
        nativeSuspended = false
        if !hasAuthorizedRead && nativeReadRequest == nil {
            await loadNativePayment(autoPrepareCash: autoPrepareCash)
        }
    }
    func suspend() {
        guard nativeReadLifetime else { return }
        nativeSuspended = true
        retireNativePayment()
    }
    func invalidateContext() {
        guard nativeReadLifetime else { return }
        nativeInvalidated = true
        retireNativePayment()
    }
    func finishFollowUp(generation: UInt64, preserveCustomerDraft: Bool) async {
        guard nativeReadLifetime, canPresentResult(from: generation),
              !isSubmitting, !isIssuingElectronicDocument, !hasPendingOperation else { return }
        let previousSale = sale
        let draft = (selectedCustomer, amount, reference, note, useDueDate, dueDate)
        let expectedGeneration = generation &+ 1
        await loadNativePayment(autoPrepareCash: false)
        guard preserveCustomerDraft, canPresentResult(from: expectedGeneration),
              sale == previousSale, saleNeedsCollection, !hasCompletedSubmission else { return }
        if let customer = draft.0 { selectCustomer(customer, generation: expectedGeneration) }
        amount = draft.1
        reference = draft.2
        note = draft.3
        useDueDate = draft.4
        dueDate = draft.5
    }
    private func retireNativePayment() {
        activeSaleDocumentsContext = nil
        discardSubmissionConfirmation()
        nativeSequenceId = nil
        nativeEpoch &+= 1
        nativePublishedEpoch = nil
        nativeOutcomeReadSnapshot = nil
        discardNativeCashRead()
        nativeCashResultSnapshot = nil
        nativeReadRequest = nil
        nativeCashRequest = nil
        storedSale = nil
        storedCurrentCashSession = nil
        storedSelectedCustomer = nil
        storedPaymentResult = nil
        storedCashMovementResult = nil
        storedReceivableResult = nil
        storedElectronicDocumentResult = nil
        storedLastSubmittedMode = nil
        isRefreshingSale = false
        isLoadingCash = false
        isPreparingCash = false
        isSubmitting = false
        isIssuingElectronicDocument = false
        amount = ""
        reference = ""
        note = ""
        customerId = ""
        useDueDate = false
        dueDate = Date()
        errorMessage = nil
        infoMessage = nil
    }
    private func isCurrentPaymentRequest(_ generation: UInt64) -> Bool {
        guard nativeReadLifetime else { return readAccess.isCurrent(generation) }
        return contextIsCurrent && !nativeSuspended && !Task.isCancelled && generation == nativeEpoch
    }
    private func acceptsPaymentUpdate(_ generation: UInt64?) -> Bool {
        guard nativeReadLifetime else { return readAccess.acceptsUpdate(generation) }
        guard let generation else { return false }
        return isCurrentPaymentRequest(generation) && hasAuthorizedRead
    }
    private func finishNativeOperation(generation: UInt64) {
        if nativeReadLifetime && generation == nativeEpoch && (Task.isCancelled || !contextIsCurrent) {
            retireNativePayment()
        }
    }
    private func failNativePayment(_ error: Error) {
        if recordAccessFailure(error) { return }
        retireNativePayment()
        if !(error is CancellationError) {
            errorMessage = "No se pudo verificar el resultado. Actualiza la venta y sus comprobantes para revisar la operación."
        }
    }
    private enum NativePaymentFailure: Error { case scope }
    private func nativeSaleMatches(_ value: BusinessSale) -> Bool {
        value.id == saleId && (value.organizationId == nil || value.organizationId == organizationId)
            && value.branchId == branchId
            && (activityId == nil || value.activityId == nil || value.activityId == activityId)
    }
    private func nativeCashMatches(_ session: CashSession?) -> Bool {
        guard let session else { return true }
        return !normalized(session.id).isEmpty && session.branchId == branchId
    }
    private func nativeReceivableMatches(_ value: ReceivableRecord, customer: String?) -> Bool {
        !normalized(value.id).isEmpty && value.saleId == saleId
            && (value.branchId == nil || value.branchId == branchId)
            && (value.customerId == nil || value.customerId == customer)
    }
    private func nativePaymentMatches(_ response: PaymentResponse, cashId: String?, customer: String?) -> Bool {
        guard !normalized(response.payment.id).isEmpty, response.payment.saleId == saleId,
              response.saleId == nil || response.saleId == saleId,
              response.sale.map(nativeSaleMatches) ?? true,
              nativeCashMatches(response.cashSession) else { return false }
        if let updatedSale = response.sale, updatedSale.customerId != customer { return false }
        if let cashId, let session = response.cashSession, session.id != cashId { return false }
        if let movement = response.cashMovement {
            guard !normalized(movement.id).isEmpty, let cashId,
                  movement.cashSessionId == cashId else { return false }
        }
        if let receivable = response.receivable, !nativeReceivableMatches(receivable, customer: customer) { return false }
        return true
    }
    private func loadNativePayment(autoPrepareCash: Bool) async {
        guard !nativeSuspended, !Task.isCancelled else { return }
        guard (!isSubmitting && !isIssuingElectronicDocument && !isPreparingCash) || isAccessDenied else { return }
        guard await readNativeSale() else { return }
        let generation = nativeEpoch, selectedGeneration = modeGeneration
        guard await refreshForSelectedMode() else { return }
        guard autoPrepareCash, acceptsPaymentUpdate(generation), selectedGeneration == modeGeneration,
              selectedMode == .cash, saleNeedsCollection, !hasCompletedSubmission,
              currentCashSession?.isOpen != true, canOpenCashAutomatically else { return }
        isPreparingCash = true
        defer {
            if generation == nativeEpoch { isPreparingCash = false; finishNativeOperation(generation: generation) }
        }
        _ = await openCashAutomatically()
    }
    private func readNativeSale() async -> Bool {
        guard contextIsCurrent else { retireNativePayment(); return false }
        guard hasPaymentPermission || hasReceivablePermission else {
            restrictAccess()
            return false
        }
        retireNativePayment()
        hasAttemptedSaleRefreshForInvoiceReadiness = true
        guard let salesRepository else {
            errorMessage = "Vuelve al detalle para consultar la venta antes de cobrar."
            return false
        }
        let request = UUID(), generation = nativeEpoch, access = readAccess.generation
        let outcomeSnapshot = try? salesRepository.commandOutcomeStore?.snapshot(organizationId: organizationId, saleId: saleId)
        nativeReadRequest = request
        isRefreshingSale = true
        defer {
            if nativeReadRequest == request {
                nativeReadRequest = nil
                isRefreshingSale = false
                finishNativeOperation(generation: generation)
            }
        }
        do {
            let response = try await salesRepository.getSale(organizationId: organizationId, saleId: saleId)
            guard nativeReadRequest == request, isCurrentPaymentRequest(generation) else { return false }
            guard nativeSaleMatches(response.sale) else { throw NativePaymentFailure.scope }
            if let outcomeSnapshot, !paymentOutcomeSnapshotIsCurrent(outcomeSnapshot, allowPending: true) {
                retireNativePayment()
                errorMessage = "La venta cambió durante la consulta. Actualízala antes de continuar con el cobro."
                return false
            }
            guard readAccess.acceptRead(access) else { return false }
            nativeOutcomeReadSnapshot = outcomeSnapshot
            storedSale = response.sale
            amount = response.sale.totals.grandTotal.amount
            customerId = response.sale.customerId ?? ""
            nativePublishedEpoch = generation
            return true
        } catch {
            guard nativeReadRequest == request, isCurrentPaymentRequest(generation) else { return false }
            failNativePayment(error)
            return false
        }
    }
    var isAccessDenied: Bool { readAccess.isDenied || (nativeReadLifetime && !contextIsCurrent) }
    var accessGeneration: UInt64 { nativeReadLifetime ? nativeEpoch : readAccess.generation }
    private let saleId: String
    private let onAccessDenied: (APIError) -> Void
    private var modeGeneration: UInt64 = 0
    private var isPreparingCash = false
    private(set) var isRefreshingSale = false
    private var storedSale: BusinessSale? {
        didSet { if oldValue != storedSale { discardSubmissionConfirmation() } }
    }
    private(set) var sale: BusinessSale? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedSale }
        set { storedSale = newValue }
    }
    private var storedCurrentCashSession: CashSession? {
        didSet { if oldValue != storedCurrentCashSession { discardSubmissionConfirmation() } }
    }
    private(set) var currentCashSession: CashSession? {
        get { nativeReadLifetime && (!hasAuthorizedRead || !hasAuthorizedCashRead) ? nil : storedCurrentCashSession }
        set { storedCurrentCashSession = newValue }
    }
    private var storedSelectedCustomer: BusinessCustomer? {
        didSet { if oldValue != storedSelectedCustomer { discardSubmissionConfirmation() } }
    }
    private(set) var selectedCustomer: BusinessCustomer? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedSelectedCustomer }
        set { storedSelectedCustomer = newValue }
    }
    private(set) var isLoadingCash = false
    private(set) var isSubmitting = false
    private var storedPaymentResult: PaymentRecord?
    private(set) var paymentResult: PaymentRecord? {
        get { nativeReadLifetime && (!hasAuthorizedRead || !cashPaymentResultIsCurrent) ? nil : storedPaymentResult }
        set { storedPaymentResult = newValue }
    }
    private var storedCashMovementResult: CashMovement?
    private(set) var cashMovementResult: CashMovement? {
        get { nativeReadLifetime && (!hasAuthorizedRead || !cashPaymentResultIsCurrent) ? nil : storedCashMovementResult }
        set { storedCashMovementResult = newValue }
    }
    private var storedReceivableResult: ReceivableRecord?
    private(set) var receivableResult: ReceivableRecord? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedReceivableResult }
        set { storedReceivableResult = newValue }
    }
    private var storedElectronicDocumentResult: BusinessDocument?
    private(set) var electronicDocumentResult: BusinessDocument? {
        get { nativeReadLifetime && (!hasAuthorizedRead || !cashPaymentResultIsCurrent) ? nil : storedElectronicDocumentResult }
        set { storedElectronicDocumentResult = newValue }
    }
    private var storedLastSubmittedMode: PaymentRegisterMode?
    private(set) var lastSubmittedMode: PaymentRegisterMode? {
        get { nativeReadLifetime && (!hasAuthorizedRead || !cashPaymentResultIsCurrent) ? nil : storedLastSubmittedMode }
        set { storedLastSubmittedMode = newValue }
    }
    private(set) var isIssuingElectronicDocument = false
    var selectedMode: PaymentRegisterMode = .cash {
        didSet {
            guard oldValue != selectedMode else { return }
            discardSubmissionConfirmation()
            modeGeneration &+= 1
            if nativeReadLifetime { nativeCashRequest = nil; isLoadingCash = false; discardNativeCashRead() }
            currentCashSession = nil
        }
    }
    var amount: String {
        didSet { if oldValue != amount { discardSubmissionConfirmation() } }
    }
    var reference = "" {
        didSet { if oldValue != reference { discardSubmissionConfirmation() } }
    }
    var note = "" {
        didSet { if oldValue != note { discardSubmissionConfirmation() } }
    }
    var customerId: String {
        didSet { if oldValue != customerId { discardSubmissionConfirmation() } }
    }
    var dueDate: Date = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date() {
        didSet { if oldValue != dueDate { discardSubmissionConfirmation() } }
    }
    var useDueDate = false {
        didSet { if oldValue != useDueDate { discardSubmissionConfirmation() } }
    }
    var errorMessage: String?
    private var storedInfoMessage: String?
    var infoMessage: String? {
        get { cashPaymentResultIsCurrent ? storedInfoMessage : nil }
        set { storedInfoMessage = newValue }
    }

    let organizationId: String
    let branchId: String
    let effectivePermissions: Set<String>
    let activityId: String?
    let revisions: BusinessRevisions?

    private let cashRepository: CashRepository
    private let paymentsRepository: PaymentsRepository
    private let receivablesRepository: ReceivablesRepository
    private let documentsRepository: BusinessDocumentsRepository?
    private let salesRepository: SalesRepository?
    private(set) var hasAttemptedSaleRefreshForInvoiceReadiness = false
    private var hasPreparedInitialPaymentScreen = false

    init(
        organizationId: String,
        branchId: String,
        sale: BusinessSale,
        effectivePermissions: Set<String>,
        cashRepository: CashRepository,
        paymentsRepository: PaymentsRepository,
        receivablesRepository: ReceivablesRepository,
        documentsRepository: BusinessDocumentsRepository? = nil,
        salesRepository: SalesRepository? = nil,
        activityId: String? = nil,
        revisions: BusinessRevisions? = nil,
        customersRepository: CustomersRepository = UnavailableCustomersRepository(),
        isContextCurrent: @escaping () -> Bool = { true },
        onAccessDenied: @escaping (APIError) -> Void = { _ in }
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.storedSale = sale
        self.saleId = sale.id
        self.parentIsCurrent = isContextCurrent
        self.onAccessDenied = onAccessDenied
        self.effectivePermissions = effectivePermissions
        self.cashRepository = cashRepository
        self.cashCommandSession = BusinessCashCommandSession(organizationId: organizationId, branchId: branchId, repository: cashRepository)
        self.paymentsRepository = paymentsRepository
        self.receivablesRepository = receivablesRepository
        self.documentsRepository = documentsRepository
        self.salesRepository = salesRepository
        self.activityId = activityId ?? sale.activityId
        self.revisions = revisions
        self.amount = sale.totals.grandTotal.amount
        self.customerId = sale.customerId ?? ""
        self.selectedMode = Self.initialMode(effectivePermissions: effectivePermissions)
    }

    var completedSaleForDocuments: BusinessSale? {
        guard hasCompletedSubmission else { return nil }
        return sale
    }
    
    var hasCompletedSubmission: Bool {
        paymentResult != nil || receivableResult != nil
    }

    var shouldPropagateSaleUpdateToParent: Bool {
        hasCompletedSubmission || electronicDocumentResult != nil
    }

    var saleNeedsCollection: Bool {
        guard !isAccessDenied, let sale else { return false }
        return SaleStatusPresentation.canCollect(status: sale.status) &&
        PaymentStatusPresentation.canCollect(status: sale.paymentStatus)
    }

    var collectionClosedMessage: String {
        guard !isAccessDenied, let sale else { return BusinessReadAccessState.restrictedMessage }
        if SaleStatusPresentation.requiresConfirmationBeforeCollection(status: sale.status) {
            return "Primero confirma la venta. Las ventas en borrador no se pueden cobrar."
        }

        if PaymentStatusPresentation.isCollected(sale.paymentStatus) {
            return "Esta venta ya está cobrada. Si acabas de confirmar el cobro desde otro intento, vuelve al detalle o al historial y actualiza."
        }

        return "Esta venta ya no está disponible para cobro con el estado actual."
    }

    var registeredPaymentWasCash: Bool {
        lastSubmittedMode == .cash || paymentResult?.method == BusinessPaymentMethod.cash.rawValue
    }

    var availableModes: [PaymentRegisterMode] {
        guard !isAccessDenied, !nativeReadLifetime || hasAuthorizedRead else { return [] }
        var modes: [PaymentRegisterMode] = []

        if hasPaymentPermission {
            modes.append(contentsOf: [.cash, .transfer, .card])
        }

        if hasReceivablePermission {
            modes.append(.credit)
        }

        return modes
    }

    var canAccessPaymentScreen: Bool {
        !availableModes.isEmpty
    }

    var accessDeniedMessage: String {
        if isAccessDenied { return BusinessReadAccessState.restrictedMessage }
        return "No puedes cobrar con tu usuario actual. Pide al administrador que active el permiso Registrar cobros para este rol."
    }

    var canSubmitPayment: Bool {
        guard !hasPendingOperation else { return false }
        guard !isAccessDenied, !isRefreshingSale, !isIssuingElectronicDocument, let sale else { return false }
        guard !isSubmitting, !hasCompletedSubmission, selectedMode != .credit else { return false }
        guard hasPaymentPermission else { return false }
        guard SaleStatusPresentation.canCollect(status: sale.status) else { return false }
        guard PaymentStatusPresentation.canCollect(status: sale.paymentStatus) else { return false }
        guard isValidAmount(amount) else { return false }
        guard !requiresReference || !normalized(reference).isEmpty else { return false }

        if selectedMode == .cash {
            return !isLoadingCash && currentCashSession?.isOpen == true
        }

        return true
    }

    var canCreateReceivable: Bool {
        guard !hasPendingOperation else { return false }
        guard !isAccessDenied, !isRefreshingSale, !isIssuingElectronicDocument, let sale else { return false }
        guard !isSubmitting, !hasCompletedSubmission, selectedMode == .credit else { return false }
        guard hasReceivablePermission else { return false }
        guard SaleStatusPresentation.canCollect(status: sale.status) else { return false }
        guard PaymentStatusPresentation.canCollect(status: sale.paymentStatus) else { return false }
        guard isValidAmount(amount) else { return false }
        return identifiedCustomerIdForReceivable != nil
    }

    var canSubmitPaymentAndIssueElectronicDocument: Bool {
        canSubmitPayment && canIssueElectronicDocumentAfterPayment
    }

    var finalConsumerInvoiceBlockedReason: String? {
        guard !isAccessDenied, let sale else { return nil }
        if let selectedCustomer {
            return BusinessElectronicInvoiceCustomerPolicy.blockingMessageForInvoice(
                total: sale.totals.grandTotal,
                selectedCustomer: selectedCustomer
            )
        }
        return BusinessElectronicInvoiceCustomerPolicy.blockingMessageForInvoice(sale: sale)
    }

    var shouldShowPaymentAndIssueElectronicDocumentAction: Bool {
        guard !isAccessDenied, let sale else { return false }
        return selectedMode != .credit &&
        !hasCompletedSubmission &&
        !sale.hasElectronicDocumentRegistered &&
        BusinessDocumentStatusPresentation.isMissingElectronicDocument(sale.effectiveDocumentStatus) &&
        canEvaluateElectronicInvoiceReadinessForActions &&
        sale.electronicInvoiceReadiness.canIssue &&
        finalConsumerInvoiceBlockedReason == nil
    }

    var canIssueElectronicDocumentAfterPayment: Bool {
        guard !isAccessDenied, let sale else { return false }
        return documentsRepository != nil &&
        hasElectronicInvoiceIssuePermission &&
        activityId?.isEmpty == false &&
        revisions != nil &&
        !sale.hasElectronicDocumentRegistered &&
        BusinessDocumentStatusPresentation.isMissingElectronicDocument(sale.effectiveDocumentStatus) &&
        canEvaluateElectronicInvoiceReadinessForActions &&
        sale.electronicInvoiceReadiness.canIssue &&
        finalConsumerInvoiceBlockedReason == nil
    }

    var hasReliableElectronicInvoiceReadinessData: Bool {
        guard !isAccessDenied, let sale else { return false }
        guard !sale.items.isEmpty else { return false }

        return sale.items.allSatisfy { item in
            [item.taxProfileCode, item.taxTreatment, item.sriTaxCode, item.sriRateCode]
                .contains { value in
                    value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                }
        }
    }

    var hasPositiveTaxEvidenceForElectronicInvoice: Bool {
        guard !isAccessDenied, let sale else { return false }
        return isPositiveDecimalText(sale.totals.tax.amount) ||
        sale.items.contains { item in
            isPositiveDecimalText(item.taxAmount?.amount) ||
            isPositiveDecimalText(item.taxRate)
        }
    }

    var hasActionableElectronicInvoiceReadinessEvidence: Bool {
        guard !isAccessDenied, let sale else { return false }
        guard !sale.items.isEmpty else { return false }
        guard sale.electronicInvoiceReadiness.canIssue else { return false }

        return hasReliableElectronicInvoiceReadinessData ||
        hasPositiveTaxEvidenceForElectronicInvoice
    }

    var canEvaluateElectronicInvoiceReadinessForActions: Bool {
        hasActionableElectronicInvoiceReadinessEvidence
    }

    var electronicDocumentAfterPaymentBlockedReason: String? {
        guard !isAccessDenied, let sale else { return nil }
        guard selectedMode != .credit else { return nil }
        guard !sale.hasElectronicDocumentRegistered,
              BusinessDocumentStatusPresentation.isMissingElectronicDocument(sale.effectiveDocumentStatus) else { return nil }

        if !sale.electronicInvoiceReadiness.canIssue {
            return sale.electronicInvoiceReadiness.primaryMessage
        }

        if let finalConsumerInvoiceBlockedReason {
            return finalConsumerInvoiceBlockedReason
        }

        if !hasActionableElectronicInvoiceReadinessEvidence {
            return "Esta venta todavía no tiene información tributaria suficiente para emitir factura electrónica desde esta pantalla. Si el producto tiene IVA vigente, actualiza la venta; si sigue igual, revisa la configuración tributaria del producto."
        }
        if !hasElectronicInvoiceIssuePermission {
            return "Tu usuario puede cobrar, pero no emitir factura electrónica."
        }
        if documentsRepository == nil || activityId?.isEmpty != false || revisions == nil {
            return "Falta contexto para emitir factura electrónica después del cobro."
        }
        return nil
    }

    var shouldShowCashWarning: Bool {
        !isAccessDenied && selectedMode == .cash && currentCashSession?.isOpen != true
    }

    var requiresReference: Bool {
        selectedMode == .transfer || selectedMode == .card
    }

    var referenceHelpText: String? {
        switch selectedMode {
        case .transfer:
            return "Ingresa el número, comprobante o referencia de la transferencia antes de confirmar."
        case .card:
            return "Ingresa el voucher, lote o referencia de la tarjeta antes de confirmar."
        default:
            return nil
        }
    }

    var salePaymentStatusText: String {
        guard !isAccessDenied, let sale else { return "Acceso restringido" }
        return PaymentStatusPresentation.displayName(sale.paymentStatus)
    }

    var saleDocumentStatusText: String {
        guard !isAccessDenied, let sale else { return "Acceso restringido" }
        return BusinessDocumentStatusPresentation.displayName(sale.effectiveDocumentStatus ?? "not_required")
    }

    var hasPaymentPermission: Bool {
        hasPermission([
            "business.payments.collect",
            "payments.collect",
            "business.payments.register",
            "payments.register",
            "sales.payments.register",
            "business.sales.payments.register"        ])
    }

    var hasReceivablePermission: Bool {
        hasPermission([
            "business.receivables.create",
            "receivables.create",
            "business.payments.mark_as_credit",
            "payments.mark_as_credit"
        ])
    }

    var hasElectronicInvoiceIssuePermission: Bool {
        hasPermission([
            "business.documents.issue_electronic_invoice",
            "documents.issue_electronic_invoice",
            "documents.electronic_invoice.issue",
            "electronic_documents.issue",
            "business.electronic_documents.issue"
        ])
    }

    var amountMoney: String {
        guard !isAccessDenied, let sale else { return "Acceso restringido" }
        return "\(sale.totals.grandTotal.currency) \(amount)"
    }

    var creditCustomerDisplayText: String {
        guard !isAccessDenied, let sale else { return "Acceso restringido" }
        if let name = selectedCustomer?.displayName.nilIfBlank {
            return name
        }
        if let name = sale.customerName?.nilIfBlank {
            return name
        }
        if let name = sale.customer?.displayName.nilIfBlank {
            return name
        }
        return customerId.nilIfBlank ?? "Cliente por revisar"
    }

    private var identifiedCustomerIdForReceivable: String? {
        guard !isAccessDenied, let sale else { return nil }
        if let selectedCustomer, selectedCustomer.identificationType != .finalConsumer {
            return selectedCustomer.id.nilIfBlank
        }
        return sale.customerId?.nilIfBlank
    }

    var submitButtonTitle: String {
        selectedMode == .credit ? "Crear cuenta por cobrar" : "Confirmar cobro"
    }

    func submitButtonTitle(issueElectronicDocumentAfterPayment: Bool) -> String {
        if selectedMode == .credit { return "Crear cuenta por cobrar" }
        return issueElectronicDocumentAfterPayment ? "Confirmar cobro y emitir documento" : "Confirmar cobro"
    }

    var submitConfirmationTitle: String {
        selectedMode == .credit ? "Crear cuenta por cobrar" : "Confirmar cobro"
    }

    func submitConfirmationTitle(issueElectronicDocumentAfterPayment: Bool) -> String {
        if selectedMode == .credit { return "Crear cuenta por cobrar" }
        return issueElectronicDocumentAfterPayment ? "Confirmar cobro y emitir documento" : "Confirmar cobro"
    }

    var submitConfirmationMessage: String {
        submitConfirmationMessage(issueElectronicDocumentAfterPayment: false)
    }

    func submitConfirmationMessage(issueElectronicDocumentAfterPayment: Bool) -> String {
        guard !isAccessDenied else { return BusinessReadAccessState.restrictedMessage }
        if selectedMode == .credit {
            let dueText = useDueDate ? dueDate.formatted(date: .abbreviated, time: .omitted) : "Sin fecha de vencimiento"
            return "Vas a dejar esta venta como cuenta por cobrar por \(amountMoney).\n\nCliente: \(customerId)\nVencimiento: \(dueText)"
        }

        var message = "Vas a registrar un cobro por \(amountMoney).\n\nMétodo: \(selectedMode.title)"
        if requiresReference {
            message += "\nReferencia: \(normalized(reference))"
        }
        if selectedMode == .cash {
            message += "\n\nEsto actualizará la caja automáticamente. No registres este valor como movimiento manual."
        }
        if issueElectronicDocumentAfterPayment {
            message += "\n\nDespués del cobro se emitirá la factura electrónica para esta venta."
        }
        return message
    }

    func selectCustomer(_ customer: BusinessCustomer, generation: UInt64? = nil) {
        guard acceptsPaymentUpdate(generation), !isSubmitting, !isIssuingElectronicDocument, !hasCompletedSubmission else { return }
        selectedCustomer = customer
        customerId = customer.identificationType == .finalConsumer ? "" : customer.id
        resetResultMessages()
    }

    func clearCustomer() {
        guard !nativeReadLifetime || (!Task.isCancelled && hasAuthorizedRead) else { return }
        guard !isAccessDenied, !isSubmitting, !isIssuingElectronicDocument, !hasCompletedSubmission else { return }
        selectedCustomer = BusinessCustomerPresentation.finalConsumer
        customerId = ""
        resetResultMessages()
    }

    func load() async {
        if nativeReadLifetime { await loadNativePayment(autoPrepareCash: false); return }
        guard (!isSubmitting && !isIssuingElectronicDocument) || isAccessDenied else { return }
        guard await refreshSaleForElectronicInvoiceReadinessIfPossible() else { return }
        await refreshForSelectedMode()
    }

    func prepareInitialLoadForPaymentScreen(autoPrepareCash: Bool = false) async {
        if nativeReadLifetime { await resume(autoPrepareCash: autoPrepareCash); return }
        guard !hasPreparedInitialPaymentScreen else { return }
        hasPreparedInitialPaymentScreen = true

        if autoPrepareCash {
            await prepareForCashCollectionIfNeeded()
        } else {
            await load()
        }
    }

    private func refreshSaleForElectronicInvoiceReadinessIfPossible() async -> Bool {
        guard !isRefreshingSale else { return false }
        guard let salesRepository else {
            hasAttemptedSaleRefreshForInvoiceReadiness = true
            if isAccessDenied {
                errorMessage = "Vuelve al detalle y actualiza la venta para comprobar el acceso."
                return false
            }
            return true
        }
        isRefreshingSale = true
        let generation = accessGeneration
        let wasDenied = isAccessDenied
        defer { isRefreshingSale = false }
        do {
            let response = try await salesRepository.getSale(organizationId: organizationId, saleId: saleId)
            guard isCurrentPaymentRequest(generation) else { return false }
            hasAttemptedSaleRefreshForInvoiceReadiness = true
            guard matchesSaleIdentity(response.sale) else {
                errorMessage = "La consulta no devolvió la venta esperada. Vuelve al detalle y actualiza."
                return false
            }
            guard readAccess.acceptRead(generation) else { return false }
            self.sale = salePreservingKnownElectronicDocument(response.sale)
            if wasDenied {
                amount = response.sale.totals.grandTotal.amount
                customerId = response.sale.customerId ?? ""
            }
            errorMessage = nil
            return true
        } catch {
            guard isCurrentPaymentRequest(generation) else { return false }
            hasAttemptedSaleRefreshForInvoiceReadiness = true
            if !recordAccessFailure(error) {
                errorMessage = (error as? APIError).map { humanMessage(for: $0) } ?? error.localizedDescription
            }
            return false
        }
    }

    @discardableResult
    func refreshForSelectedMode() async -> Bool {
        if nativeReadLifetime { return await refreshNativeCash() }
        guard !nativeReadLifetime || (!Task.isCancelled && hasAuthorizedRead) else { return false }
        guard !isAccessDenied else { return false }
        guard !isSubmitting, !isIssuingElectronicDocument else { return false }
        guard !branchId.isEmpty else {
            errorMessage = "Falta sucursal activa. Actualiza el contexto."
            return false
        }
        guard canAccessPaymentScreen else {
            restrictAccess()
            errorMessage = accessDeniedMessage
            return false
        }
        guard availableModes.contains(selectedMode) else {
            selectedMode = availableModes.first ?? .cash
            return await refreshForSelectedMode()
        }
        guard selectedMode == .cash else {
            currentCashSession = nil
            errorMessage = nil
            return true
        }
        guard hasPaymentPermission else {
            currentCashSession = nil
            errorMessage = "No tienes permiso para registrar cobros."
            return false
        }
        guard canViewCashCurrent else {
            currentCashSession = nil
            errorMessage = "No tienes permiso para consultar caja. Pide a un cajero o administrador que registre el cobro en efectivo."
            return false
        }
        guard !isLoadingCash else { return false }
        isLoadingCash = true
        let generation = accessGeneration
        let selectedGeneration = modeGeneration
        let request = UUID()
        if nativeReadLifetime { nativeCashRequest = request; currentCashSession = nil }
        errorMessage = nil
        defer {
            if !nativeReadLifetime || nativeCashRequest == request {
                nativeCashRequest = nil
                isLoadingCash = false
                finishNativeOperation(generation: generation)
            }
        }
        do {
            let response = try await cashRepository.current(organizationId: organizationId, branchId: branchId)
            guard acceptsPaymentUpdate(generation), selectedGeneration == modeGeneration,
                  !nativeReadLifetime || nativeCashRequest == request else { return false }
            if nativeReadLifetime && !nativeCashMatches(response.session) {
                failNativePayment(NativePaymentFailure.scope)
                return false
            }
            currentCashSession = response.session
            return true
        } catch {
            guard !nativeReadLifetime || (nativeCashRequest == request && selectedGeneration == modeGeneration) else { return false }
            guard isCurrentPaymentRequest(generation), !recordAccessFailure(error) else { return false }
            guard selectedGeneration == modeGeneration else { return false }
            if nativeReadLifetime {
                if error is CancellationError { retireNativePayment() }
                else { currentCashSession = nil; errorMessage = "No se pudo verificar la caja. Actualiza antes de cobrar en efectivo." }
                return false
            }
            currentCashSession = nil
            errorMessage = (error as? APIError).map { humanMessage(for: $0) } ?? error.localizedDescription
            return false
        }
    }

    private struct NativeCustomerStep {
        let key: IdempotencyKey
        let revisions: BusinessRevisions
        let request: UpdateSaleCustomerRequest
    }
    private enum NativeCollectionStep {
        case payment(IdempotencyKey, RegisterPaymentRequest)
        case credit(IdempotencyKey, CreateReceivableRequest)
    }
    private struct NativeDocumentStep {
        let key: IdempotencyKey
        let activityId: String
        let revisions: BusinessRevisions
        let request: IssueBusinessElectronicDocumentRequest
    }
    private struct NativePaymentSequence {
        let outcomeStore: SaleCommandOutcomeStore?
        let id: UUID
        let generation: UInt64
        let outcomeSnapshot: SaleCommandOutcomeStore.Snapshot?
        let cashOutcomeSnapshot: SaleCommandOutcomeStore.Snapshot?
        let organizationId: String
        let branchId: String
        let sale: BusinessSale
        let mode: PaymentRegisterMode
        let customer: BusinessCustomer?
        let customerId: String?
        let customerStep: NativeCustomerStep?
        let collection: NativeCollectionStep
        let documentStep: NativeDocumentStep?
    }
    private var nativeSequenceId: UUID?

    private func prepareNativePaymentSequence(issueElectronicDocumentAfterPayment: Bool) -> NativePaymentSequence? {
        guard nativeReadLifetime, !Task.isCancelled, hasAuthorizedRead, !hasPendingOperation,
              nativeSequenceId == nil, let sale else { return nil }
        let mode = selectedMode
        if mode == .credit {
            guard !issueElectronicDocumentAfterPayment, canCreateReceivable else { return nil }
        } else {
            guard canSubmitPayment,
                  !issueElectronicDocumentAfterPayment || canSubmitPaymentAndIssueElectronicDocument else { return nil }
        }
        let customer = selectedCustomer ?? (normalized(customerId).isEmpty ? BusinessCustomerPresentation.finalConsumer : nil)
        let targetCustomerId: String?
        if let customer {
            targetCustomerId = customer.identificationType == .finalConsumer ? nil : emptyToNil(customer.id)
        } else {
            targetCustomerId = sale.customerId
        }
        var customerStep: NativeCustomerStep?
        if let customer {
            let isFinalConsumer = BusinessElectronicInvoiceCustomerPolicy.isFinalConsumer(customer)
            if targetCustomerId != sale.customerId?.nilIfBlank
                || isFinalConsumer != BusinessElectronicInvoiceCustomerPolicy.isFinalConsumer(sale: sale) {
                guard salesRepository != nil, let revisions else { return nil }
                let identity = BusinessMutationIdentity.generate(prefix: "sale-customer-update")
                customerStep = NativeCustomerStep(key: identity.idempotencyKey, revisions: revisions,
                    request: UpdateSaleCustomerRequest(requestId: identity.requestId, customerId: targetCustomerId,
                        customerSnapshot: isFinalConsumer ? nil : BusinessSaleCustomerSnapshot(
                            id: customer.id, displayName: customer.displayName,
                            identificationType: customer.identificationType.rawValue,
                            identificationNumber: customer.identificationNumber, email: customer.email),
                        reason: "Corrección de cliente antes de cobrar y emitir factura electrónica"))
            }
        }
        let collection: NativeCollectionStep
        if mode == .credit {
            guard let targetCustomerId, targetCustomerId == normalized(customerId) else { return nil }
            collection = .credit(.generate(prefix: "receivable-create"),
                CreateReceivableRequest(saleId: sale.id, customerId: targetCustomerId,
                    amount: normalized(amount), dueDate: useDueDate ? dueDate : nil, note: emptyToNil(note)))
        } else {
            guard let method = mode.paymentMethod else { return nil }
            let identity = BusinessMutationIdentity.generate(prefix: "payment-register")
            collection = .payment(identity.idempotencyKey,
                RegisterPaymentRequest(saleId: sale.id,
                    cashSessionId: mode == .cash ? currentCashSession?.id : nil,
                    method: method.rawValue, amount: normalized(amount),
                    reference: emptyToNil(reference), note: emptyToNil(note), requestId: identity.requestId))
        }
        var documentStep: NativeDocumentStep?
        if issueElectronicDocumentAfterPayment {
            guard documentsRepository != nil, let activityId, !normalized(activityId).isEmpty,
                  let revisions else { return nil }
            documentStep = NativeDocumentStep(key: .generate(prefix: "payment-and-electronic-invoice"),
                activityId: activityId, revisions: revisions, request: IssueBusinessElectronicDocumentRequest())
        }
        return NativePaymentSequence(outcomeStore: salesRepository?.commandOutcomeStore, id: UUID(), generation: accessGeneration,
            outcomeSnapshot: nativeOutcomeReadSnapshot,
            cashOutcomeSnapshot: mode == .cash ? nativeCashOutcomeReadSnapshot : nil,
            organizationId: organizationId, branchId: branchId,
            sale: sale, mode: mode, customer: customer, customerId: targetCustomerId,
            customerStep: customerStep, collection: collection, documentStep: documentStep)
    }

    private func acceptsNativePaymentSequence(_ sequence: NativePaymentSequence) -> Bool {
        guard nativeSequenceId == sequence.id, isCurrentPaymentRequest(sequence.generation),
              !readAccess.isDenied, nativeReadRequest == nil, nativePublishedEpoch == sequence.generation,
              storedSale != nil, nativeOutcomeReadSnapshot == sequence.outcomeSnapshot,
              sequence.outcomeStore === salesRepository?.commandOutcomeStore,
              sequence.mode != .cash || cashPaymentSnapshotIsCurrent(sequence.cashOutcomeSnapshot) else { return false }
        guard let store = sequence.outcomeStore else {
            return acceptsPaymentUpdate(sequence.generation) && paymentOutcomeSnapshotIsCurrent(sequence.outcomeSnapshot)
        }
        guard let current = try? store.snapshot(organizationId: sequence.organizationId, saleId: sequence.sale.id) else { return false }
        return current == SaleCommandOutcomeStore.Snapshot(owner: sequence.id, isPending: true)
    }

    private func beginNativePaymentSequenceOutcome(_ sequence: NativePaymentSequence) throws {
        guard let store = sequence.outcomeStore else { return }
        guard let expected = sequence.outcomeSnapshot, !expected.isPending else {
            throw SaleCommandOutcomeStore.StoreError.staleRead
        }
        var steps: [SaleCommandOutcomeStore.StepIdentity] = []
        if let step = sequence.customerStep { steps.append(.init(kind: .customer, key: step.key)) }
        switch sequence.collection {
        case let .payment(key, _): steps.append(.init(kind: .payment, key: key))
        case let .credit(key, _): steps.append(.init(kind: .credit, key: key))
        }
        if let step = sequence.documentStep { steps.append(.init(kind: .document, key: step.key)) }
        try store.beginSequence(organizationId: sequence.organizationId, saleId: sequence.sale.id,
            owner: sequence.id, steps: steps, expectedSnapshot: expected)
    }

    private func markNativePaymentSequenceStep(_ sequence: NativePaymentSequence,
        kind: SaleCommandOutcomeStore.StepKind, key: IdempotencyKey, acknowledged: Bool = false) throws {
        guard acceptsNativePaymentSequence(sequence) else { throw CancellationError() }
        guard let store = sequence.outcomeStore else { return }
        let step = SaleCommandOutcomeStore.StepIdentity(kind: kind, key: key)
        if acknowledged {
            try store.acknowledgeSequenceStep(organizationId: sequence.organizationId, saleId: sequence.sale.id,
                owner: sequence.id, step: step)
        } else {
            try store.markSequenceStepDispatched(organizationId: sequence.organizationId, saleId: sequence.sale.id,
                owner: sequence.id, step: step)
        }
    }

    private func completeNativePaymentSequenceOutcome(_ sequence: NativePaymentSequence) throws
        -> SaleCommandOutcomeStore.Snapshot? {
        guard acceptsNativePaymentSequence(sequence) else { throw CancellationError() }
        return try sequence.outcomeStore?.complete(organizationId: sequence.organizationId,
            saleId: sequence.sale.id, owner: sequence.id)
    }

    private func nativeSequenceSaleMatches(_ value: BusinessSale, sequence: NativePaymentSequence) -> Bool {
        nativeSaleMatches(value) && value.customerId == sequence.customerId
            && value.status == sequence.sale.status && value.totals == sequence.sale.totals
            && value.items == sequence.sale.items
            && value.primaryElectronicDocument == sequence.sale.primaryElectronicDocument
            && value.documentStatus == sequence.sale.documentStatus
    }

    private func nativeSequencePaymentMatches(_ response: PaymentResponse, request: RegisterPaymentRequest,
        sequence: NativePaymentSequence) -> Bool {
        guard nativePaymentMatches(response, cashId: request.cashSessionId, customer: sequence.customerId),
              response.sale.map({ nativeSequenceSaleMatches($0, sequence: sequence) }) ?? true,
              nativeSequencePaymentMethodMatches(response.payment.method, expected: request.method),
              response.payment.amount.currency == MoneyAmount(amount: request.amount).currency else { return false }
        guard let requested = sequenceDecimal(request.amount),
              let received = sequenceDecimal(response.payment.amount.amount),
              requested > 0, received == requested else { return false }
        return true
    }

    // The server uses API names; outgoing commands retain their established wire names.
    // Only known equivalents are accepted. Unknown methods never become "other".
    private func nativeSequencePaymentMethodMatches(_ received: String, expected: String) -> Bool {
        let aliases: [String: Set<String>] = [
            "CASH": ["cash"],
            "BANK_TRANSFER": ["transfer", "bank_transfer"],
            "CARD_MANUAL": ["card", "card_manual"],
            "OTHER": ["other"]
        ]
        guard let allowed = aliases[expected] else { return false }
        return allowed.contains(received.lowercased())
    }

    private func sequenceDecimal(_ text: String) -> Decimal? {
        let value = normalized(text).replacingOccurrences(of: ",", with: ".")
        guard value.range(of: "^[0-9]+(?:\\.[0-9]+)?$", options: .regularExpression) != nil else { return nil }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    }

    private func sequenceInferredPaymentStatus(_ payment: PaymentRecord, sale: BusinessSale) -> String {
        guard let paid = decimal(from: payment.amount.amount),
              let total = decimal(from: sale.totals.grandTotal.amount) else { return "paid" }
        return paid >= total ? "paid" : "partially_paid"
    }

    private func executeNativePaymentSequence(_ sequence: NativePaymentSequence) async {
        guard nativeSequenceId == nil, !hasPendingOperation, acceptsPaymentUpdate(sequence.generation),
              nativeOutcomeReadSnapshot == sequence.outcomeSnapshot,
              paymentOutcomeSnapshotIsCurrent(sequence.outcomeSnapshot),
              sequence.outcomeStore === salesRepository?.commandOutcomeStore,
              sequence.mode != .cash || cashPaymentSnapshotIsCurrent(sequence.cashOutcomeSnapshot) else { return }
        do { try beginNativePaymentSequenceOutcome(sequence) }
        catch { failNativePayment(error); return }
        nativeSequenceId = sequence.id
        let operation = beginNativeOperation()
        isSubmitting = true
        errorMessage = nil
        infoMessage = nil
        var sequenceSale = sequence.sale
        var sequencePayment: PaymentResponse?
        var sequenceCredit: ReceivableResponse?
        var sequenceDocument: BusinessElectronicDocumentIssueResponse?
        defer {
            if nativeSequenceId == sequence.id { nativeSequenceId = nil }
            if sequence.generation == nativeEpoch {
                isSubmitting = false
                isIssuingElectronicDocument = false
                finishNativeOperation(generation: sequence.generation)
            }
            endNativeOperation(operation, generation: sequence.generation)
        }
        do {
            if let step = sequence.customerStep {
                guard acceptsNativePaymentSequence(sequence), let salesRepository else { return }
                try markNativePaymentSequenceStep(sequence, kind: .customer, key: step.key)
                let response = try await salesRepository.updateCustomer(
                    organizationId: sequence.organizationId, saleId: sequence.sale.id,
                    revisions: step.revisions, idempotencyKey: step.key, request: step.request)
                guard acceptsNativePaymentSequence(sequence) else { return }
                guard nativeSequenceSaleMatches(response.sale, sequence: sequence),
                      response.sale.paymentStatus == sequence.sale.paymentStatus else { throw NativePaymentFailure.scope }
                try markNativePaymentSequenceStep(sequence, kind: .customer, key: step.key, acknowledged: true)
                sequenceSale = response.sale
            }
            guard acceptsNativePaymentSequence(sequence) else { return }
            switch sequence.collection {
            case let .payment(key, request):
                try markNativePaymentSequenceStep(sequence, kind: .payment, key: key)
                let response = try await paymentsRepository.register(
                    organizationId: sequence.organizationId, idempotencyKey: key, request: request)
                guard acceptsNativePaymentSequence(sequence) else { return }
                guard nativeSequencePaymentMatches(response, request: request, sequence: sequence) else {
                    throw NativePaymentFailure.scope
                }
                try markNativePaymentSequenceStep(sequence, kind: .payment, key: key, acknowledged: true)
                sequenceSale = response.sale ?? sequenceSale.replacingPaymentStatus(
                    response.salePaymentStatus ?? sequenceInferredPaymentStatus(response.payment, sale: sequenceSale))
                sequencePayment = response
            case let .credit(key, request):
                try markNativePaymentSequenceStep(sequence, kind: .credit, key: key)
                let response = try await receivablesRepository.create(
                    organizationId: sequence.organizationId, idempotencyKey: key, request: request)
                guard acceptsNativePaymentSequence(sequence) else { return }
                guard nativeReceivableMatches(response.receivable, customer: sequence.customerId) else {
                    throw NativePaymentFailure.scope
                }
                try markNativePaymentSequenceStep(sequence, kind: .credit, key: key, acknowledged: true)
                sequenceCredit = response
                sequenceSale = sequenceSale.replacingPaymentStatus("partially_paid")
            }
            if let step = sequence.documentStep {
                guard acceptsNativePaymentSequence(sequence), let documentsRepository else { return }
                let customerBlock: String?
                if let customer = sequence.customer {
                    customerBlock = BusinessElectronicInvoiceCustomerPolicy.blockingMessageForInvoice(
                        total: sequenceSale.totals.grandTotal, selectedCustomer: customer)
                } else {
                    customerBlock = BusinessElectronicInvoiceCustomerPolicy.blockingMessageForInvoice(sale: sequenceSale)
                }
                guard !sequenceSale.hasElectronicDocumentRegistered,
                      BusinessDocumentStatusPresentation.isMissingElectronicDocument(sequenceSale.effectiveDocumentStatus),
                      sequenceSale.electronicInvoiceReadiness.canIssue, customerBlock == nil else {
                    throw NativePaymentFailure.scope
                }
                isIssuingElectronicDocument = true
                try markNativePaymentSequenceStep(sequence, kind: .document, key: step.key)
                let response = try await documentsRepository.issueElectronicInvoice(
                    organizationId: sequence.organizationId, saleId: sequence.sale.id, branchId: sequence.branchId,
                    activityId: step.activityId, revisions: step.revisions,
                    idempotencyKey: step.key, request: step.request)
                guard acceptsNativePaymentSequence(sequence) else { return }
                guard response.document.saleId == sequence.sale.id, !normalized(response.document.id).isEmpty else {
                    throw NativePaymentFailure.scope
                }
                try markNativePaymentSequenceStep(sequence, kind: .document, key: step.key, acknowledged: true)
                sequenceDocument = response
                sequenceSale = sequenceSale.replacingElectronicDocument(response.document)
            }
            let completedOutcome = try completeNativePaymentSequenceOutcome(sequence)
            guard isCurrentPaymentRequest(sequence.generation), nativeSequenceId == sequence.id else { return }
            nativeOutcomeReadSnapshot = completedOutcome
            nativeCashResultSnapshot = sequence.mode == .cash ? sequence.cashOutcomeSnapshot : nil
            self.sale = sequenceSale
            customerId = sequence.customerId ?? ""
            if let response = sequencePayment {
                paymentResult = response.payment
                cashMovementResult = response.cashMovement
                lastSubmittedMode = sequence.mode
                if let session = response.cashSession { currentCashSession = session }
                if response.idempotencyReplayed == true {
                    infoMessage = "Cobro recuperado de un intento anterior. No se duplicó la operación."
                } else if sequence.mode == .cash {
                    infoMessage = "Cobro registrado. La caja fue actualizada automáticamente."
                } else {
                    infoMessage = "Cobro registrado correctamente."
                }
            }
            if let response = sequenceCredit {
                receivableResult = response.receivable
                lastSubmittedMode = .credit
                infoMessage = response.idempotencyReplayed == true
                    ? "Cuenta por cobrar recuperada de un intento anterior."
                    : "Cuenta por cobrar creada correctamente."
            }
            if let response = sequenceDocument {
                electronicDocumentResult = response.document
                infoMessage = electronicInvoiceAfterPaymentSuccessMessage(response: response)
            }
        } catch {
            guard acceptsNativePaymentSequence(sequence) else { return }
            failNativePayment(error)
        }
    }
    func submit(issueElectronicDocumentAfterPayment: Bool = false) async {
        if selectedMode == .credit {
            await createReceivable()
        } else {
            await registerPayment(issueElectronicDocumentAfterPayment: issueElectronicDocumentAfterPayment)
        }
    }

    func registerPayment(issueElectronicDocumentAfterPayment: Bool = false,
        confirmation: SubmissionConfirmation? = nil) async {
        if let confirmation {
            guard confirmation.mode != .credit,
                  confirmation.issueElectronicDocumentAfterPayment == issueElectronicDocumentAfterPayment,
                  consumeSubmissionConfirmation(confirmation) else { return }
        }
        guard !nativeReadLifetime || (!Task.isCancelled && hasAuthorizedRead) else { return }
        guard !isSubmitting, !isIssuingElectronicDocument, !isRefreshingSale else { return }
        guard !isAccessDenied else { errorMessage = BusinessReadAccessState.restrictedMessage; return }
        guard selectedMode != .credit else {
            errorMessage = "Selecciona efectivo, transferencia o tarjeta para registrar un cobro."
            return
        }

        guard canSubmitPayment else {
            errorMessage = paymentValidationMessage()
            return
        }

        if nativeReadLifetime {
            guard let sequence = prepareNativePaymentSequence(issueElectronicDocumentAfterPayment: issueElectronicDocumentAfterPayment) else { return }
            await executeNativePaymentSequence(sequence)
            return
        }

        let generation = accessGeneration
        let submittedMode = selectedMode
        let submittedCashId = selectedMode == .cash ? currentCashSession?.id : nil
        let submittedAmount = normalized(amount)
        let submittedReference = emptyToNil(reference)
        let submittedNote = emptyToNil(note)
        let shouldIssueElectronicDocument = issueElectronicDocumentAfterPayment && canIssueElectronicDocumentAfterPayment
        guard !issueElectronicDocumentAfterPayment || shouldIssueElectronicDocument else {
            errorMessage = electronicDocumentAfterPaymentBlockedReason ?? "No se puede emitir factura electrónica para esta venta."
            return
        }

        guard let method = selectedMode.paymentMethod else {
            errorMessage = "Método de cobro no válido."
            return
        }

        let operation = beginNativeOperation()
        isSubmitting = true
        errorMessage = nil
        infoMessage = nil

        defer {
            if !nativeReadLifetime || generation == nativeEpoch {
                isSubmitting = false
                finishNativeOperation(generation: generation)
            }
            endNativeOperation(operation, generation: generation)
        }

        do {
            if !(await persistSelectedCustomerForSaleIfNeeded(requireForInvoice: shouldIssueElectronicDocument)) {
                return
            }

            guard acceptsPaymentUpdate(generation), let sale else { return }
            let identity = BusinessMutationIdentity.generate(prefix: "payment-register")
            let response = try await paymentsRepository.register(
                organizationId: organizationId,
                idempotencyKey: identity.idempotencyKey,
                request: RegisterPaymentRequest(
                    saleId: sale.id,
                    cashSessionId: submittedCashId,
                    method: method.rawValue,
                    amount: submittedAmount,
                    reference: submittedReference,
                    note: submittedNote,
                    requestId: identity.requestId
                )
            )

            guard acceptsPaymentUpdate(generation) else { return }
            if nativeReadLifetime && !nativePaymentMatches(response, cashId: submittedCashId, customer: sale.customerId) {
                failNativePayment(NativePaymentFailure.scope)
                return
            }
            paymentResult = response.payment
            cashMovementResult = response.cashMovement
            lastSubmittedMode = submittedMode
            if let updatedSale = response.sale {
                self.sale = updatedSale
            } else {
                self.sale = sale.replacingPaymentStatus(
                    response.salePaymentStatus ?? inferredPaymentStatus(after: response.payment)
                )
            }
            if let cashSession = response.cashSession {
                currentCashSession = cashSession
            }
            if response.idempotencyReplayed == true {
                infoMessage = "Cobro recuperado de un intento anterior. No se duplicó la operación."
            } else if submittedMode == .cash {
                infoMessage = "Cobro registrado. La caja fue actualizada automáticamente."
            } else {
                infoMessage = "Cobro registrado correctamente."
            }

            if shouldIssueElectronicDocument {
                await issueElectronicInvoiceAfterPayment()
            }
        } catch {
            guard isCurrentPaymentRequest(generation), !recordAccessFailure(error) else { return }
            if nativeReadLifetime { failNativePayment(error); return }
            errorMessage = (error as? APIError).map { humanMessage(for: $0) } ?? error.localizedDescription
        }
    }

    func issueElectronicInvoiceAfterPayment() async {
        guard !nativeReadLifetime || (!Task.isCancelled && hasAuthorizedRead) else { return }
        guard !isIssuingElectronicDocument, !isRefreshingSale else { return }
        guard !isSubmitting || paymentResult != nil else { return }
        guard !nativeReadLifetime || (paymentResult != nil && (!hasPendingOperation || isSubmitting)) else { return }
        guard !isAccessDenied, let sale else { errorMessage = BusinessReadAccessState.restrictedMessage; return }
        let generation = accessGeneration
        guard canIssueElectronicDocumentAfterPayment else {
            errorMessage = electronicDocumentAfterPaymentBlockedReason ?? "No se puede emitir factura electrónica para esta venta."
            return
        }
        guard let documentsRepository, let activityId, let revisions else {
            errorMessage = "Falta contexto para emitir factura electrónica."
            return
        }

        let operation = beginNativeOperation()
        isIssuingElectronicDocument = true
        electronicDocumentResult = nil
        errorMessage = nil

        defer {
            if !nativeReadLifetime || generation == nativeEpoch {
                isIssuingElectronicDocument = false
                finishNativeOperation(generation: generation)
            }
            endNativeOperation(operation, generation: generation)
        }

        do {
            let response = try await documentsRepository.issueElectronicInvoice(
                organizationId: organizationId,
                saleId: sale.id,
                branchId: sale.branchId.isEmpty ? branchId : sale.branchId,
                activityId: activityId,
                revisions: revisions,
                idempotencyKey: .generate(prefix: "payment-and-electronic-invoice"),
                request: IssueBusinessElectronicDocumentRequest()
            )

            guard acceptsPaymentUpdate(generation) else { return }
            if nativeReadLifetime && (response.document.saleId != saleId || normalized(response.document.id).isEmpty) {
                failNativePayment(NativePaymentFailure.scope)
                return
            }
            electronicDocumentResult = response.document
            self.sale = sale.replacingElectronicDocument(response.document)
            infoMessage = electronicInvoiceAfterPaymentSuccessMessage(response: response)
        } catch {
            guard isCurrentPaymentRequest(generation), !recordAccessFailure(error) else { return }
            if nativeReadLifetime { failNativePayment(error); return }
            let message = (error as? APIError).map { humanMessage(for: $0) } ?? error.localizedDescription
            errorMessage = electronicInvoiceAfterPaymentFailureMessage(reason: message)
        }
    }

    private func electronicInvoiceAfterPaymentSuccessMessage(response: BusinessElectronicDocumentIssueResponse) -> String {
        let paymentLine = registeredPaymentWasCash
            ? "Cobro registrado.\nLa caja fue actualizada."
            : "Cobro registrado.\nLa venta quedó cobrada."

        let document = response.document
        let statusText = BusinessDocumentStatusPresentation.displayName(document.effectiveStatus)
        let numberText = document.displayNumber.trimmingCharacters(in: .whitespacesAndNewlines)

        if response.idempotencyReplayed {
            return "\(paymentLine)\n\nFactura recuperada de un intento anterior.\nEstado: \(statusText)."
        }

        if response.authorized {
            let numberLine = numberText.isEmpty ? "" : "\nNúmero: \(numberText)"
            return "\(paymentLine)\n\nFactura electrónica autorizada.\(numberLine)\nPuedes verla en Comprobantes para revisar RIDE, XML o compartirla."
        }

        if let error = BusinessDocumentTextSanitizer.sanitizedMessage(document.lastErrorMessage) {
            return "\(paymentLine)\n\nFactura electrónica no autorizada.\nMotivo: \(error)\nRevisa el comprobante antes de intentar otra acción."
        }

        return "\(paymentLine)\n\nFactura electrónica emitida.\nEstado: \(statusText).\nRevisa Comprobantes para ver RIDE, XML, correo y timeline."
    }

    private func electronicInvoiceAfterPaymentFailureMessage(reason: String) -> String {
        let cleanedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalReason = cleanedReason.isEmpty ? "La factura electrónica no pudo emitirse." : cleanedReason

        return "No se pudo emitir la factura electrónica.\nMotivo: \(finalReason)\n\nLa venta ya quedó cobrada. No vuelvas a confirmar el cobro."
    }

    func createReceivable(confirmation: SubmissionConfirmation? = nil) async {
        if let confirmation {
            guard confirmation.mode == .credit, !confirmation.issueElectronicDocumentAfterPayment,
                  consumeSubmissionConfirmation(confirmation) else { return }
        }
        guard !nativeReadLifetime || (!Task.isCancelled && hasAuthorizedRead) else { return }
        guard !isSubmitting, !isIssuingElectronicDocument, !isRefreshingSale else { return }
        guard !isAccessDenied else { errorMessage = BusinessReadAccessState.restrictedMessage; return }
        let generation = accessGeneration
        let submittedAmount = normalized(amount)
        let submittedDueDate = useDueDate ? dueDate : nil
        let submittedNote = emptyToNil(note)
        guard canCreateReceivable else {
            errorMessage = receivableValidationMessage()
            return
        }

        if nativeReadLifetime {
            guard let sequence = prepareNativePaymentSequence(issueElectronicDocumentAfterPayment: false) else { return }
            await executeNativePaymentSequence(sequence)
            return
        }

        let operation = beginNativeOperation()
        isSubmitting = true
        errorMessage = nil
        infoMessage = nil

        defer {
            if !nativeReadLifetime || generation == nativeEpoch {
                isSubmitting = false
                finishNativeOperation(generation: generation)
            }
            endNativeOperation(operation, generation: generation)
        }

        do {
            if !(await persistSelectedCustomerForSaleIfNeeded(requireForInvoice: false, requireForReceivable: true)) {
                return
            }

            guard acceptsPaymentUpdate(generation), let sale else { return }
            let response = try await receivablesRepository.create(
                organizationId: organizationId,
                idempotencyKey: .generate(prefix: "receivable-create"),
                request: CreateReceivableRequest(
                    saleId: sale.id,
                    customerId: normalized(customerId),
                    amount: submittedAmount,
                    dueDate: submittedDueDate,
                    note: submittedNote
                )
            )

            guard acceptsPaymentUpdate(generation) else { return }
            if nativeReadLifetime && !nativeReceivableMatches(response.receivable, customer: normalized(customerId)) {
                failNativePayment(NativePaymentFailure.scope)
                return
            }
            receivableResult = response.receivable
            lastSubmittedMode = .credit
            self.sale = sale.replacingPaymentStatus("partially_paid")
            infoMessage = response.idempotencyReplayed == true
                ? "Cuenta por cobrar recuperada de un intento anterior."
                : "Cuenta por cobrar creada correctamente."
        } catch {
            guard isCurrentPaymentRequest(generation), !recordAccessFailure(error) else { return }
            if nativeReadLifetime { failNativePayment(error); return }
            errorMessage = (error as? APIError).map { humanMessage(for: $0) } ?? error.localizedDescription
        }
    }

    func resetResultMessages() {
        errorMessage = isAccessDenied ? BusinessReadAccessState.restrictedMessage : nil
        infoMessage = nil
    }

    private func persistSelectedCustomerForSaleIfNeeded(
        requireForInvoice: Bool,
        requireForReceivable: Bool = false
    ) async -> Bool {
        guard !isAccessDenied, let sale else { return false }
        let generation = accessGeneration
        let effectiveSelectedCustomer = selectedCustomer ?? (customerId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? BusinessCustomerPresentation.finalConsumer : nil)
        guard let effectiveSelectedCustomer else { return true }

        let selectedCustomerId = effectiveSelectedCustomer.identificationType == .finalConsumer ? nil : effectiveSelectedCustomer.id.nilIfBlank
        let persistedCustomerId = sale.customerId?.nilIfBlank
        let selectedIsFinalConsumer = BusinessElectronicInvoiceCustomerPolicy.isFinalConsumer(effectiveSelectedCustomer)
        let persistedIsFinalConsumer = BusinessElectronicInvoiceCustomerPolicy.isFinalConsumer(sale: sale)

        guard selectedCustomerId != persistedCustomerId || selectedIsFinalConsumer != persistedIsFinalConsumer else { return true }

        guard let salesRepository, let revisions else {
            if requireForReceivable {
                errorMessage = selectedIsFinalConsumer
                    ? "Para dejar una venta por cobrar necesitas seleccionar un cliente identificado. Consumidor final no puede quedar fiado."
                    : "Seleccionaste un cliente, pero no se pudo guardar en la venta antes de crear la cuenta por cobrar. Vuelve a la venta, guarda cambios e intenta de nuevo."
                return false
            }
            if requireForInvoice {
                errorMessage = "Seleccionaste un cliente, pero no se pudo guardar en la venta antes de emitir factura electrónica. Vuelve a la venta, guarda cambios e intenta de nuevo."
                return false
            }
            return true
        }

        let identity = BusinessMutationIdentity.generate(prefix: "sale-customer-update")
        do {
            let response = try await salesRepository.updateCustomer(
                organizationId: organizationId,
                saleId: sale.id,
                revisions: revisions,
                idempotencyKey: identity.idempotencyKey,
                request: UpdateSaleCustomerRequest(
                    requestId: identity.requestId,
                    customerId: selectedCustomerId,
                    customerSnapshot: selectedIsFinalConsumer ? nil : BusinessSaleCustomerSnapshot(
                        id: effectiveSelectedCustomer.id,
                        displayName: effectiveSelectedCustomer.displayName,
                        identificationType: effectiveSelectedCustomer.identificationType.rawValue,
                        identificationNumber: effectiveSelectedCustomer.identificationNumber,
                        email: effectiveSelectedCustomer.email
                    ),
                    reason: "Corrección de cliente antes de cobrar y emitir factura electrónica"
                )
            )
            guard acceptsPaymentUpdate(generation) else { return false }
            guard matchesSaleIdentity(response.sale), !nativeReadLifetime || response.sale.customerId == selectedCustomerId else {
                if nativeReadLifetime { failNativePayment(NativePaymentFailure.scope); return false }
                errorMessage = "No se pudo comprobar el cliente de esta venta. Actualiza el detalle."
                return false
            }
            self.sale = salePreservingKnownElectronicDocument(response.sale)
            customerId = response.sale.customerId ?? ""
            return true
        } catch {
            guard isCurrentPaymentRequest(generation) else { return false }
            if nativeReadLifetime { failNativePayment(error); return false }
            if !recordAccessFailure(error) {
                errorMessage = (error as? APIError).map { humanMessage(for: $0) } ?? error.localizedDescription
            }
            return false
        }
    }

    private func salePreservingKnownElectronicDocument(_ loadedSale: BusinessSale) -> BusinessSale {
        let candidates = [loadedSale.primaryElectronicDocument, sale?.primaryElectronicDocument].compactMap { $0 }

        if let bestDocument = BusinessDocument.bestElectronicInvoice(in: candidates) {
            return loadedSale.replacingElectronicDocument(bestDocument)
        }

        return loadedSale
    }

    func makeBusinessDocumentsViewModel() -> BusinessDocumentsViewModel? {
        guard !nativeReadLifetime || (hasAuthorizedRead && !isSubmitting && !isIssuingElectronicDocument && !hasPendingOperation) else { return nil }
        guard canOpenSaleDocuments, let sale else { return nil }
        guard let documentsRepository,
              let activityId,
              let revisions else {
            return nil
        }

        let generation = accessGeneration
        let context = nativeReadLifetime ? beginSaleDocuments(for: sale) : nil
        guard !nativeReadLifetime || context != nil else { return nil }
        return BusinessDocumentsViewModel(
            organizationId: organizationId,
            sale: sale,
            effectivePermissions: effectivePermissions,
            branchId: sale.branchId.isEmpty ? branchId : sale.branchId,
            activityId: activityId,
            revisions: revisions,
            documentsRepository: documentsRepository,
            salesRepository: salesRepository,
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

    func makeCashDashboardViewModel() -> CashDashboardViewModel {
        let generation = accessGeneration
        return CashDashboardViewModel(
            organizationId: organizationId,
            branchId: branchId,
            permissions: effectivePermissions,
            initialSession: currentCashSession,
            cashRepository: cashRepository,
            isContextCurrent: { [weak self] in
                guard let self else { return false }
                return !self.nativeReadLifetime || self.canPresentResult(from: generation)
            },
            onAccessDenied: childDenialHandler()
        )
    }

    func paymentMethodDisplayName(_ rawValue: String) -> String {
        BusinessPaymentMethod(rawValue: rawValue)?.displayName ?? rawValue
    }

    private var canViewCashCurrent: Bool {
        hasPermission([
            "cash.view",
            "cash.session.view_current",
            "cash.sessions.view_current",
            "cash.session.current",
            "cash.session.view",
            "cash.view_current",
            "business.cash.view_current"        ])
    }

    private func paymentValidationMessage() -> String {
        guard !isAccessDenied, let sale else { return BusinessReadAccessState.restrictedMessage }
        if hasCompletedSubmission {
            return "Este cobro ya fue registrado. Actualiza la venta o vuelve al historial."
        }

        if SaleStatusPresentation.requiresConfirmationBeforeCollection(status: sale.status) {
            return "Primero confirma la venta. La proforma crea una venta en borrador y el backend no permite cobrar borradores."
        }

        if !hasPaymentPermission {
            return "No tienes permiso para registrar cobros."
        }

        if !isValidAmount(amount) {
            return "Ingresa un monto válido mayor a cero."
        }

        if requiresReference && normalized(reference).isEmpty {
            return selectedMode == .transfer
                ? "Ingresa la referencia de la transferencia antes de confirmar el cobro."
                : "Ingresa la referencia de la tarjeta antes de confirmar el cobro."
        }

        if selectedMode == .cash && currentCashSession?.isOpen != true {
            return "Necesitas una caja abierta para cobrar en efectivo."
        }

        return "No se puede registrar el cobro con el estado actual."
    }

    private func receivableValidationMessage() -> String {
        guard !isAccessDenied, let sale else { return BusinessReadAccessState.restrictedMessage }
        if hasCompletedSubmission {
            return "Esta operación ya fue registrada. Actualiza la venta o vuelve al historial."
        }

        if SaleStatusPresentation.requiresConfirmationBeforeCollection(status: sale.status) {
            return "Primero confirma la venta. La proforma crea una venta en borrador y el backend no permite convertir borradores en cuenta por cobrar."
        }

        if !hasReceivablePermission {
            return "No tienes permiso para crear cuentas por cobrar."
        }

        if !isValidAmount(amount) {
            return "Ingresa un monto válido mayor a cero."
        }

        if identifiedCustomerIdForReceivable == nil {
            return "Para dejar una venta por cobrar necesitas seleccionar un cliente identificado. Consumidor final no puede quedar fiado."
        }

        return "No se puede crear la cuenta por cobrar con el estado actual."
    }

    private func handle(apiError: APIError) {
        errorMessage = humanMessage(for: apiError)
    }

    private func humanMessage(for error: APIError) -> String {
        if isMissingPermission(error) {
            if selectedMode == .cash {
                return "No puedes cobrar en efectivo con tu usuario actual. Pide que activen Ver caja actual y Registrar cobros."
            }
            return selectedMode == .credit
                ? "No puedes crear cuentas por cobrar con tu usuario actual. Pide que activen Cuentas por cobrar."
                : "No puedes cobrar con tu usuario actual. Pide que activen Registrar cobros."
        }

        if isDraftSaleCollectionError(error) {
            return "Primero confirma la venta. El backend no permite registrar cobros para ventas en borrador."
        }

        return error.userMessage
    }

    private func isMissingPermission(_ error: APIError) -> Bool {
        guard case let .server(_, _, message, _) = error else { return false }
        return message.localizedCaseInsensitiveContains("Missing required permission") ||
        message.localizedCaseInsensitiveContains("cash.session") ||
        message.localizedCaseInsensitiveContains("payments.") ||
        message.localizedCaseInsensitiveContains("receivables.")
    }

    private func isDraftSaleCollectionError(_ error: APIError) -> Bool {
        guard case let .server(_, _, message, _) = error else { return false }
        return message.localizedCaseInsensitiveContains("Cannot register payment for sale with status DRAFT") ||
        message.localizedCaseInsensitiveContains("sale with status DRAFT") ||
        message.localizedCaseInsensitiveContains("status DRAFT")
    }

    private func inferredPaymentStatus(after payment: PaymentRecord) -> String {
        guard let sale else { return "unknown" }
        guard let paid = decimal(from: payment.amount.amount),
              let total = decimal(from: sale.totals.grandTotal.amount) else {
            return "paid"
        }

        if paid >= total {
            return "paid"
        }

        return "partially_paid"
    }

    private func hasPermission(_ candidates: [String]) -> Bool {
        effectivePermissions.contains("*") || candidates.contains { effectivePermissions.contains($0) }
    }

    private func isValidAmount(_ text: String) -> Bool {
        guard let value = decimal(from: text) else { return false }
        return value > Decimal.zero
    }

    private func decimal(from text: String) -> Decimal? {
        Decimal(
            string: normalized(text).replacingOccurrences(of: ",", with: "."),
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    private func isPositiveDecimalText(_ value: String?) -> Bool {
        guard let normalizedValue = value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "."),
              !normalizedValue.isEmpty,
              let decimal = Decimal(string: normalizedValue, locale: Locale(identifier: "en_US_POSIX")) else {
            return false
        }

        return decimal > Decimal.zero
    }

    private func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func emptyToNil(_ text: String) -> String? {
        let value = normalized(text)
        return value.isEmpty ? nil : value
    }

    private static func initialMode(effectivePermissions: Set<String>) -> PaymentRegisterMode {
        let hasPayments = effectivePermissions.contains("*") || [
            "business.payments.collect",
            "payments.collect",
            "business.payments.register",
            "payments.register",
            "sales.payments.register",
            "business.sales.payments.register"        ].contains { effectivePermissions.contains($0) }

        if hasPayments {
            return .cash
        }

        let hasReceivables = effectivePermissions.contains("*") || [
            "business.receivables.create",
            "receivables.create",
            "business.payments.mark_as_credit",
            "payments.mark_as_credit"
        ].contains { effectivePermissions.contains($0) }

        return hasReceivables ? .credit : .cash
    }
    
    func prepareForCashCollectionIfNeeded() async {
        if nativeReadLifetime { await loadNativePayment(autoPrepareCash: true); return }
        guard !isPreparingCash else { return }
        guard !isSubmitting, !isIssuingElectronicDocument else { return }
        isPreparingCash = true
        defer { isPreparingCash = false }
        guard await refreshSaleForElectronicInvoiceReadinessIfPossible() else { return }
        let generation = accessGeneration
        let selectedGeneration = modeGeneration
        guard await refreshForSelectedMode() else { return }
        guard acceptsPaymentUpdate(generation), selectedGeneration == modeGeneration,
              selectedMode == .cash, saleNeedsCollection, !hasCompletedSubmission,
              currentCashSession?.isOpen != true, canOpenCashAutomatically else { return }
        guard await openCashAutomatically() else { return }
        if currentCashSession?.isOpen != true {
            await refreshForSelectedMode()
        }
    }

    private var canOpenCashAutomatically: Bool {
        !isAccessDenied && hasPermission([
            "cash.open",
            "cash.session.open",
            "business.cash.open"
        ])
    }

    private func openCashAutomatically() async -> Bool {
        if nativeReadLifetime { return await openNativeCashAutomatically() }
        guard !nativeReadLifetime || (!Task.isCancelled && hasAuthorizedRead) else { return false }
        guard !hasPendingOperation else { return false }
        guard !isAccessDenied, selectedMode == .cash, !branchId.isEmpty,
              canOpenCashAutomatically, !isLoadingCash else { return false }
        isLoadingCash = true
        let generation = accessGeneration
        let selectedGeneration = modeGeneration
        let request = UUID()
        let operation = beginNativeOperation()
        if nativeReadLifetime { nativeCashRequest = request; currentCashSession = nil }
        errorMessage = nil
        defer {
            if !nativeReadLifetime || nativeCashRequest == request {
                nativeCashRequest = nil
                isLoadingCash = false
                finishNativeOperation(generation: generation)
            }
            endNativeOperation(operation, generation: generation)
        }
        do {
            let identity = BusinessMutationIdentity.generate(prefix: "cash-auto-open")
            let response = try await cashRepository.open(
                organizationId: organizationId,
                idempotencyKey: identity.idempotencyKey,
                request: OpenCashSessionRequest(
                    branchId: branchId,
                    openingAmount: "0.00",
                    note: "Apertura automática antes de cobrar",
                    requestId: identity.requestId
                )
            )
            guard acceptsPaymentUpdate(generation), selectedGeneration == modeGeneration,
                  !nativeReadLifetime || nativeCashRequest == request else { return false }
            if nativeReadLifetime && !nativeCashMatches(response.session) {
                failNativePayment(NativePaymentFailure.scope)
                return false
            }
            currentCashSession = response.session
            return true
        } catch {
            guard !nativeReadLifetime || (nativeCashRequest == request && selectedGeneration == modeGeneration) else { return false }
            guard isCurrentPaymentRequest(generation), !recordAccessFailure(error) else { return false }
            guard selectedGeneration == modeGeneration else { return false }
            if nativeReadLifetime {
                failNativePayment(error)
                return false
            }
            currentCashSession = nil
            errorMessage = (error as? APIError).map { humanMessage(for: $0) } ?? error.localizedDescription
            return false
        }
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        if nativeReadLifetime && (Task.isCancelled || !contextIsCurrent || nativeSuspended) { return false }
        guard let apiError = error as? APIError, BusinessReadAccessState.isDenial(apiError) else { return false }
        restrictAccess()
        onAccessDenied(apiError)
        return true
    }

    private func restrictAccess() {
        readAccess.deny()
        if nativeReadLifetime {
            retireNativePayment()
            errorMessage = BusinessReadAccessState.restrictedMessage
            return
        }
        self.sale = nil
        currentCashSession = nil
        selectedCustomer = nil
        paymentResult = nil
        cashMovementResult = nil
        receivableResult = nil
        electronicDocumentResult = nil
        lastSubmittedMode = nil
        amount = ""
        reference = ""
        note = ""
        customerId = ""
        useDueDate = false
        dueDate = Date()
        infoMessage = nil
        errorMessage = BusinessReadAccessState.restrictedMessage
    }

    private func matchesSaleIdentity(_ value: BusinessSale) -> Bool {
        if nativeReadLifetime { return nativeSaleMatches(value) }
        return value.id == saleId && value.organizationId == organizationId && value.branchId == branchId
    }

    func canPresentResult(from generation: UInt64) -> Bool {
        acceptsPaymentUpdate(generation)
    }

    @discardableResult
    func applyDocumentSaleUpdate(_ updatedSale: BusinessSale, generation: UInt64) -> Bool {
        guard acceptsPaymentUpdate(generation), matchesSaleIdentity(updatedSale),
              !nativeReadLifetime || (!isSubmitting && !isIssuingElectronicDocument) else { return false }
        self.sale = salePreservingKnownElectronicDocument(updatedSale)
        return true
    }

    private func childDenialHandler() -> (APIError) -> Void {
        let generation = accessGeneration
        return { [weak self] error in
            guard let self, self.acceptsPaymentUpdate(generation) else { return }
            self.recordAccessFailure(error)
        }
    }

    func makeCustomerPickerViewModel(customersRepository: CustomersRepository) -> CustomerPickerViewModel {
        let generation = accessGeneration
        return CustomerPickerViewModel(
            organizationId: organizationId,
            effectivePermissions: effectivePermissions,
            customersRepository: customersRepository,
            isContextCurrent: { [weak self] in
                guard let self else { return false }
                return self.canPresentResult(from: generation) && !self.isSubmitting
                    && !self.isIssuingElectronicDocument && !self.hasCompletedSubmission
            },
            onAccessDenied: childDenialHandler()
        )
    }


}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
