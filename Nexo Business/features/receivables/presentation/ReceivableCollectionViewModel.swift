//
//  ReceivableCollectionViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 1/6/26.
//
import Foundation
import Observation

@MainActor
@Observable
class ReceivableCollectionViewModel {
    private var readAccess = BusinessReadAccessState()
    var isAccessDenied: Bool { readAccess.isDenied || !parentReadIsCurrent || (nativeReadLifetime && !contextIsCurrent) }
    var accessGeneration: UInt64 { nativeReadLifetime ? nativeEpoch : readAccess.generation }
    private var storedReceivable: ReceivableRecord?
    private(set) var receivable: ReceivableRecord? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedReceivable }
        set { storedReceivable = newValue }
    }
    private var storedCurrentCashSession: CashSession?
    private(set) var currentCashSession: CashSession? {
        get { nativeReadLifetime && (!hasAuthorizedRead || selectedMethod != .cash || nativeCashEpoch != nativeEpoch || nativeCashRequest != nil || !cashCommandSession.canWrite) ? nil : storedCurrentCashSession }
        set { storedCurrentCashSession = newValue }
    }
    private(set) var isLoadingCash = false
    private(set) var isSubmitting = false
    private var storedPaymentResult: PaymentRecord?
    private(set) var paymentResult: PaymentRecord? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedPaymentResult }
        set { storedPaymentResult = newValue }
    }
    private var storedUpdatedReceivable: ReceivableRecord?
    private(set) var updatedReceivable: ReceivableRecord? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedUpdatedReceivable }
        set { storedUpdatedReceivable = newValue }
    }
    var selectedMethod: BusinessPaymentMethod = .cash {
        didSet {
            guard nativeReadLifetime, oldValue != selectedMethod else { return }
            if hasPendingOperation { retireNativeCollection(); return }
            cashCommandSession.invalidateRead()
            nativeCashOutcomeSnapshot = nil
            pendingCollectionSubmissionId = nil
            nativeCashRequest = nil
            nativeCashEpoch = nil
            storedCurrentCashSession = nil
            isLoadingCash = false
        }
    }
    private var storedAmount = ""
    var amount: String {
        get { nativeReadLifetime && !hasAuthorizedRead ? "" : storedAmount }
        set { storedAmount = newValue }
    }
    private var storedReference = ""
    var reference: String {
        get { nativeReadLifetime && !hasAuthorizedRead ? "" : storedReference }
        set { storedReference = newValue }
    }
    private var storedNote = ""
    var note: String {
        get { nativeReadLifetime && !hasAuthorizedRead ? "" : storedNote }
        set { storedNote = newValue }
    }
    var errorMessage: String?
    private var storedInfoMessage: String?
    var infoMessage: String? {
        get { collectionCashResultIsCurrent ? storedInfoMessage : nil }
        set { storedInfoMessage = newValue }
    }

    private let receivableId: String
    private let saleId: String
    private let customerId: String?
    private let onAccessDenied: (APIError) -> Void
    private let parentReadIsCurrentCheck: (() -> Bool)?
    private var parentReadIsCurrent: Bool { parentReadIsCurrentCheck?() ?? true }
    private let organizationId: String
    private let branchId: String
    private let effectivePermissions: Set<String>
    private let cashRepository: CashRepository
    private let cashCommandSession: BusinessCashCommandSession
    private var nativeCashOutcomeSnapshot: SaleCommandOutcomeStore.Snapshot?
    private var nativeCashReceiptSnapshot: SaleCommandOutcomeStore.Snapshot?
    private var nativeCashReceiptRequired = false
    private let receivablesRepository: ReceivablesRepository

    init(
        organizationId: String,
        branchId: String,
        receivable: ReceivableRecord,
        effectivePermissions: Set<String>,
        cashRepository: CashRepository,
        receivablesRepository: ReceivablesRepository,
        isContextCurrent: (() -> Bool)? = nil,
        onAccessDenied: @escaping (APIError) -> Void = { _ in }
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.storedReceivable = receivable
        self.receivableId = receivable.id
        self.saleId = receivable.saleId
        self.customerId = receivable.customerId
        self.onAccessDenied = onAccessDenied
        self.parentReadIsCurrentCheck = isContextCurrent
        self.effectivePermissions = effectivePermissions
        self.cashRepository = cashRepository
        self.cashCommandSession = BusinessCashCommandSession(organizationId: organizationId, branchId: branchId, repository: cashRepository)
        self.receivablesRepository = receivablesRepository
        self.storedAmount = receivable.effectiveBalance.amount
    }

    private func cashCollectionSnapshotIsCurrent(_ snapshot: SaleCommandOutcomeStore.Snapshot?) -> Bool {
        guard !cashCommandSession.allowsLegacyRecovery else { return true }
        guard let snapshot, !snapshot.isPending else { return false }
        return cashCommandSession.matches(snapshot)
    }

    private var collectionCashResultIsCurrent: Bool {
        !nativeReadLifetime || !nativeCashReceiptRequired || cashCollectionSnapshotIsCurrent(nativeCashReceiptSnapshot)
    }

    var cashOutcomeReadMessage: String? {
        guard nativeReadLifetime, contextIsCurrent, !nativeSuspended, !readAccess.isDenied,
              selectedMethod == .cash || nativeCashReceiptRequired else { return nil }
        if cashCommandSession.isBlocked {
            return "Hay una operación de caja sin verificar. Revisa su resultado antes de cobrar en efectivo."
        }
        if !collectionCashResultIsCurrent || (nativeCashRequest == nil && !cashCommandSession.allowsLegacyRecovery && !cashCommandSession.canWrite) {
            return "La caja cambió desde la última consulta. Actualiza antes de continuar."
        }
        return nil
    }

    struct CollectionSubmission {
        let id: UUID
        fileprivate let generation: UInt64
        fileprivate let account: ReceivableRecord
        fileprivate let cashSession: CashSession?
        fileprivate let method: BusinessPaymentMethod
        fileprivate let amount: String
        fileprivate let reference: String
        fileprivate let note: String
        fileprivate let key: IdempotencyKey
        fileprivate let request: CollectReceivableRequest
        fileprivate let outcomeStore: SaleCommandOutcomeStore?
        fileprivate let outcomeSnapshot: SaleCommandOutcomeStore.Snapshot?
        fileprivate let cashOutcomeSnapshot: SaleCommandOutcomeStore.Snapshot?
    }
    private var pendingCollectionSubmissionId: UUID?
    private var nativeOutcomeReadStore: SaleCommandOutcomeStore?
    private var nativeOutcomeReadSnapshot: SaleCommandOutcomeStore.Snapshot?

    private func collectionOutcomeIsCurrent(_ snapshot: SaleCommandOutcomeStore.Snapshot?,
        store: SaleCommandOutcomeStore?) -> Bool {
        guard store === receivablesRepository.commandOutcomeStore else { return false }
        guard let store else { return true }
        guard let snapshot, !snapshot.isPending,
              let current = try? store.snapshot(organizationId: organizationId, saleId: saleId) else { return false }
        return current == snapshot
    }

    var collectionOutcomeReadMessage: String? {
        guard nativeReadLifetime, contextIsCurrent, !nativeSuspended, !readAccess.isDenied,
              let store = receivablesRepository.commandOutcomeStore else { return nil }
        guard let snapshot = try? store.snapshot(organizationId: organizationId, saleId: saleId) else {
            return "No se pudo verificar el estado de la operación de venta. Revisa el abono antes de continuar."
        }
        if snapshot.isPending {
            return "Hay una operación de venta sin resolver. Revisa su resultado antes de registrar otro abono."
        }
        if nativeOutcomeReadSnapshot != nil && !collectionOutcomeIsCurrent(nativeOutcomeReadSnapshot, store: nativeOutcomeReadStore) {
            return "La venta cambió desde la última consulta. Actualiza la cuenta antes de registrar un abono."
        }
        return nil
    }

    func prepareCollection() -> CollectionSubmission? {
        pendingCollectionSubmissionId = nil
        guard nativeReadLifetime, !Task.isCancelled, hasAuthorizedRead, canCollect,
              !hasPendingOperation, let account = currentReceivable else { return nil }
        let request = CollectReceivableRequest(receivableId: account.id, saleId: account.saleId,
            cashSessionId: selectedMethod == .cash ? currentCashSession?.id : nil,
            method: selectedMethod.rawValue, amount: normalized(amount),
            reference: emptyToNil(reference), note: emptyToNil(note))
        let submission = CollectionSubmission(id: UUID(), generation: accessGeneration,
            account: account, cashSession: currentCashSession, method: selectedMethod,
            amount: amount, reference: reference, note: note,
            key: .generate(prefix: "receivable-collect"), request: request,
            outcomeStore: nativeOutcomeReadStore, outcomeSnapshot: nativeOutcomeReadSnapshot,
            cashOutcomeSnapshot: selectedMethod == .cash ? nativeCashOutcomeSnapshot : nil)
        pendingCollectionSubmissionId = submission.id
        return submission
    }

    func canSubmitCollection(_ submission: CollectionSubmission) -> Bool {
        nativeReadLifetime && !Task.isCancelled && hasAuthorizedRead && canCollect && !hasPendingOperation
            && pendingCollectionSubmissionId == submission.id && submission.generation == accessGeneration
            && currentReceivable == submission.account && currentCashSession == submission.cashSession
            && selectedMethod == submission.method && amount == submission.amount
            && reference == submission.reference && note == submission.note
            && (submission.method != .cash || (nativeCashOutcomeSnapshot == submission.cashOutcomeSnapshot
                && cashCollectionSnapshotIsCurrent(submission.cashOutcomeSnapshot)))
            && nativeOutcomeReadSnapshot == submission.outcomeSnapshot
            && collectionOutcomeIsCurrent(submission.outcomeSnapshot, store: submission.outcomeStore)
    }

    func collect(_ submission: CollectionSubmission) async {
        guard canSubmitCollection(submission) else {
            if pendingCollectionSubmissionId == submission.id { pendingCollectionSubmissionId = nil }
            return
        }
        pendingCollectionSubmissionId = nil
        await collectNative(submission)
    }

    private func ownsCollectionOutcome(_ submission: CollectionSubmission) -> Bool {
        guard nativePendingCommand == submission.id, nativeLifetimeIsCurrent(submission.generation),
              !readAccess.isDenied, nativeReadRequest == nil, nativePublishedEpoch == submission.generation,
              nativeOutcomeReadSnapshot == submission.outcomeSnapshot,
              submission.outcomeStore === receivablesRepository.commandOutcomeStore,
              submission.method != .cash || cashCollectionSnapshotIsCurrent(submission.cashOutcomeSnapshot) else { return false }
        guard let store = submission.outcomeStore else { return hasAuthorizedRead }
        guard let current = try? store.snapshot(organizationId: organizationId, saleId: saleId) else { return false }
        return current == SaleCommandOutcomeStore.Snapshot(owner: submission.id, isPending: true)
    }

    private var nativeReadLifetime = false
    private var nativeEpoch: UInt64 = 0
    private var nativeReadRequest: UUID?
    private var nativePublishedEpoch: UInt64?
    private var nativeCashRequest: UUID?
    private var nativeCashEpoch: UInt64?
    private var nativePendingCommand: UUID?
    private var nativeReceiptId: UUID?
    private var nativeSuspended = false
    private var nativeContextInvalidated = false
    private(set) var isLoadingReceivable = false

    private init(organizationId: String, branchId: String, receivableId: String,
                 saleId: String, customerId: String?, effectivePermissions: Set<String>,
                 cashRepository: CashRepository, receivablesRepository: ReceivablesRepository,
                 isContextCurrent: @escaping () -> Bool, onAccessDenied: @escaping (APIError) -> Void) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.receivableId = receivableId
        self.saleId = saleId
        self.customerId = customerId
        self.effectivePermissions = effectivePermissions
        self.cashRepository = cashRepository
        self.cashCommandSession = BusinessCashCommandSession(organizationId: organizationId, branchId: branchId, repository: cashRepository)
        self.receivablesRepository = receivablesRepository
        self.parentReadIsCurrentCheck = isContextCurrent
        self.onAccessDenied = onAccessDenied
        self.nativeReadLifetime = true
        self.cashCommandSession.isEnabled = true
    }

    func makeNativeCollectionModel(isContextCurrent: @escaping () -> Bool = { true }) -> ReceivableCollectionViewModel {
        let parentCheck = parentReadIsCurrentCheck
        return ReceivableCollectionViewModel(organizationId: organizationId, branchId: branchId,
            receivableId: receivableId, saleId: saleId, customerId: customerId,
            effectivePermissions: effectivePermissions, cashRepository: cashRepository,
            receivablesRepository: receivablesRepository,
            isContextCurrent: { (parentCheck?() ?? true) && isContextCurrent() }, onAccessDenied: onAccessDenied)
    }

    var contextIsCurrent: Bool { !nativeContextInvalidated && parentReadIsCurrent }

    var hasAuthorizedRead: Bool {
        guard nativeReadLifetime else { return !isAccessDenied && currentReceivable != nil }
        return contextIsCurrent && !nativeSuspended && !readAccess.isDenied
            && nativeReadRequest == nil && nativePublishedEpoch == nativeEpoch && storedReceivable != nil
            && collectionOutcomeIsCurrent(nativeOutcomeReadSnapshot, store: nativeOutcomeReadStore)
            && collectionCashResultIsCurrent
    }

    var hasPendingOperation: Bool { nativePendingCommand != nil }

    var collectionResultId: UUID? { hasAuthorizedRead ? nativeReceiptId : nil }

    func verifiedCollectionResult(_ resultId: UUID) -> ReceivableRecord? {
        guard hasAuthorizedRead, !Task.isCancelled, nativeReceiptId == resultId else { return nil }
        return updatedReceivable
    }

    func canPresentResult(from generation: UInt64) -> Bool {
        hasAuthorizedRead && !Task.isCancelled && generation == accessGeneration && !hasPendingOperation && !isLoadingCash
    }

    func resume() async {
        guard nativeReadLifetime else { await load(); return }
        guard !Task.isCancelled, !nativeContextInvalidated else { return }
        guard contextIsCurrent else { invalidateContext(); return }
        nativeSuspended = false
        if !hasAuthorizedRead && !isLoadingReceivable && !hasPendingOperation { await loadNativeCollection() }
    }

    func suspend() {
        guard nativeReadLifetime else { return }
        nativeSuspended = true
        retireNativeCollection()
    }

    func invalidateContext() {
        guard nativeReadLifetime else { return }
        nativeContextInvalidated = true
        suspend()
    }

    func refreshForSelectedMethod() async {
        guard nativeReadLifetime else { await load(); return }
        guard !hasPendingOperation else { return }
        if selectedMethod == .cash { await loadNativeCash() }
    }

    func returnFromCustomer(generation: UInt64) async {
        guard nativeReadLifetime, canPresentResult(from: generation) else { return }
        retireNativeCollection()
        await resume()
    }

    @discardableResult
    func receiveChildDenial(_ error: Error, generation: UInt64) -> Bool {
        guard canPresentResult(from: generation) else { return false }
        return recordAccessFailure(error)
    }

    private func retireNativeCollection() {
        pendingCollectionSubmissionId = nil
        cashCommandSession.invalidateRead()
        nativeCashOutcomeSnapshot = nil
        nativeCashReceiptSnapshot = nil
        nativeCashReceiptRequired = false
        nativeOutcomeReadStore = nil
        nativeOutcomeReadSnapshot = nil
        nativeEpoch &+= 1
        nativeReadRequest = nil
        nativePublishedEpoch = nil
        nativeCashRequest = nil
        nativeCashEpoch = nil
        nativeReceiptId = nil
        isLoadingReceivable = false
        isLoadingCash = false
        storedReceivable = nil
        storedUpdatedReceivable = nil
        storedPaymentResult = nil
        storedCurrentCashSession = nil
        storedAmount = ""
        storedReference = ""
        storedNote = ""
        errorMessage = nil
        infoMessage = nil
    }

    private func nativeLifetimeIsCurrent(_ generation: UInt64) -> Bool {
        !Task.isCancelled && contextIsCurrent && !nativeSuspended && nativeEpoch == generation
    }

    private func nativeReadIsCurrent(_ request: UUID, generation: UInt64) -> Bool {
        nativeReadRequest == request && nativeLifetimeIsCurrent(generation)
    }

    private func nativeRecordMatches(_ record: ReceivableRecord) -> Bool {
        guard record.id == receivableId, record.saleId == saleId, record.customerId == customerId else { return false }
        if let branch = record.branchId, branch != branchId { return false }
        if let snapshotId = record.customerSnapshot?.id, snapshotId != customerId { return false }
        return true
    }

    private enum NativeCollectionError: Error { case binding }

    private func loadNativeCollection(allowing operation: UUID? = nil) async {
        guard !Task.isCancelled, !nativeSuspended, !nativeContextInvalidated else { return }
        guard contextIsCurrent else { invalidateContext(); return }
        retireNativeCollection()
        guard nativePendingCommand == nil || (operation != nil && nativePendingCommand == operation) else {
            infoMessage = "Hay un abono pendiente. Espera a que termine y actualiza la cuenta."
            return
        }
        guard hasPermission(["business.receivables.view", "receivables.view", "business.receivables.collect",
            "receivables.collect", "business.payments.collect", "payments.collect"]) else {
            errorMessage = "No tienes permiso para consultar esta cuenta por cobrar."
            return
        }
        guard [organizationId, branchId, receivableId, saleId].allSatisfy({ !normalized($0).isEmpty }) else {
            errorMessage = "Falta la identidad de la cuenta. Vuelve a la lista y actualiza."
            return
        }
        let request = UUID()
        let generation = nativeEpoch
        let access = readAccess.generation
        nativeReadRequest = request
        isLoadingReceivable = true
        defer {
            if nativeReadRequest == request { nativeReadRequest = nil; isLoadingReceivable = false }
            if nativeEpoch == generation && Task.isCancelled { retireNativeCollection() }
        }
        let outcomeStore = receivablesRepository.commandOutcomeStore
        do {
            let outcomeSnapshot = try outcomeStore?.snapshot(organizationId: organizationId, saleId: saleId)
            let response = try await receivablesRepository.list(organizationId: organizationId,
                customerId: customerId, status: "open,partially_paid,partially_collected,overdue,paid,collected,closed,settled", limit: 100)
            guard nativeReadIsCurrent(request, generation: generation) else { return }
            let matches = response.receivables.filter { $0.id == receivableId }
            guard matches.count == 1, let record = matches.first, nativeRecordMatches(record) else {
                throw NativeCollectionError.binding
            }
            guard collectionOutcomeIsCurrent(outcomeSnapshot, store: outcomeStore) else {
                throw NativeCollectionError.binding
            }
            guard readAccess.acceptRead(access) else { return }
            nativeOutcomeReadStore = outcomeStore
            nativeOutcomeReadSnapshot = outcomeSnapshot
            storedReceivable = record
            storedAmount = record.effectiveBalance.amount
            nativePublishedEpoch = generation
            nativeReadRequest = nil
            isLoadingReceivable = false
            if selectedMethod == .cash { await loadNativeCash() }
        } catch {
            guard nativeReadIsCurrent(request, generation: generation) else { return }
            if !recordAccessFailure(error), !(error is CancellationError) {
                errorMessage = "No se pudo verificar esta cuenta. Vuelve a la lista y actualiza antes de registrar un abono."
            }
        }
    }

    private func loadNativeCash() async {
        guard hasAuthorizedRead, !Task.isCancelled, selectedMethod == .cash, !isLoadingCash, !hasPendingOperation else { return }
        let request = UUID()
        let generation = nativeEpoch
        cashCommandSession.invalidateRead()
        nativeCashOutcomeSnapshot = nil
        nativeCashRequest = request
        nativeCashEpoch = nil
        storedCurrentCashSession = nil
        isLoadingCash = true
        defer {
            if nativeCashRequest == request { nativeCashRequest = nil; isLoadingCash = false }
        }
        var boundary: SaleCommandOutcomeStore.Snapshot?
        do {
            boundary = try cashCommandSession.captureRead()
            guard cashCollectionSnapshotIsCurrent(boundary) else { return }
            let response = try await cashRepository.current(organizationId: organizationId, branchId: branchId)
            guard nativeCashRequest == request, nativeLifetimeIsCurrent(generation), hasAuthorizedRead, selectedMethod == .cash,
                  cashCollectionSnapshotIsCurrent(boundary) else { return }
            if let session = response.session {
                guard !normalized(session.id).isEmpty, session.branchId == branchId else { throw NativeCollectionError.binding }
            }
            guard cashCommandSession.acceptRead(boundary) else { return }
            nativeCashOutcomeSnapshot = boundary
            storedCurrentCashSession = response.session
            nativeCashEpoch = generation
        } catch {
            guard nativeCashRequest == request, nativeLifetimeIsCurrent(generation), hasAuthorizedRead, selectedMethod == .cash,
                  cashCollectionSnapshotIsCurrent(boundary) else { return }
            if !recordAccessFailure(error), !(error is CancellationError) {
                errorMessage = "No se pudo verificar la caja de esta sucursal. Actualiza antes de cobrar en efectivo."
            }
        }
    }

    private func collectNative(_ submission: CollectionSubmission) async {
        guard !Task.isCancelled, hasAuthorizedRead, !hasPendingOperation, canCollect,
              submission.generation == nativeEpoch, currentReceivable == submission.account,
              currentCashSession == submission.cashSession, selectedMethod == submission.method,
              amount == submission.amount, reference == submission.reference, note == submission.note,
              collectionOutcomeIsCurrent(submission.outcomeSnapshot, store: submission.outcomeStore),
              submission.method != .cash || cashCollectionSnapshotIsCurrent(submission.cashOutcomeSnapshot) else { return }
        let operation = submission.id
        let generation = submission.generation
        let account = submission.account
        let method = submission.method
        let submittedAmount = submission.request.amount
        do {
            if let store = submission.outcomeStore {
                guard let snapshot = submission.outcomeSnapshot else { throw SaleCommandOutcomeStore.StoreError.staleRead }
                try store.begin(organizationId: organizationId, saleId: saleId, owner: operation,
                    command: .receivableCollection, idempotencyKey: submission.key, expectedSnapshot: snapshot)
            }
        } catch {
            retireNativeCollection()
            errorMessage = "No se pudo asegurar el registro del abono. Revisa el estado de la venta antes de continuar."
            return
        }
        nativePendingCommand = operation
        nativeReceiptId = nil
        storedUpdatedReceivable = nil
        storedPaymentResult = nil
        isSubmitting = true
        errorMessage = nil
        infoMessage = nil
        defer {
            if nativePendingCommand == operation {
                nativePendingCommand = nil
                isSubmitting = false
                if nativeEpoch == generation && !nativeLifetimeIsCurrent(generation) { retireNativeCollection() }
            }
        }
        do {
            guard ownsCollectionOutcome(submission) else { throw NativeCollectionError.binding }
            let response = try await receivablesRepository.collect(
                organizationId: organizationId, idempotencyKey: submission.key, request: submission.request)
            guard nativePendingCommand == operation, nativeLifetimeIsCurrent(generation) else { return }
            guard ownsCollectionOutcome(submission) else { throw NativeCollectionError.binding }
            guard nativeRecordMatches(response.receivable),
                  response.receivable.branchId == account.branchId else { throw NativeCollectionError.binding }
            if let payment = response.payment {
                guard !normalized(payment.id).isEmpty, payment.saleId == saleId, payment.method == method.rawValue,
                      decimal(from: payment.amount.amount) == decimal(from: submittedAmount),
                      payment.amount.currency == account.effectiveBalance.currency else { throw NativeCollectionError.binding }
            }
            let completedOutcome = try submission.outcomeStore?.complete(
                organizationId: organizationId, saleId: saleId, owner: operation)
            nativeOutcomeReadStore = submission.outcomeStore
            nativeOutcomeReadSnapshot = completedOutcome
            nativeCashReceiptRequired = method == .cash
            nativeCashReceiptSnapshot = submission.cashOutcomeSnapshot
            storedUpdatedReceivable = response.receivable
            storedReceivable = response.receivable
            storedPaymentResult = response.payment
            storedAmount = response.receivable.effectiveBalance.amount
            nativeReceiptId = UUID()
            infoMessage = response.idempotencyReplayed == true
                ? "Abono recuperado de un intento anterior." : "Abono registrado correctamente."
        } catch {
            guard nativePendingCommand == operation, nativeLifetimeIsCurrent(generation) else { return }
            guard submission.method != .cash || cashCollectionSnapshotIsCurrent(submission.cashOutcomeSnapshot) else {
                retireNativeCollection()
                errorMessage = "La caja cambió durante el abono. Revisa el resultado antes de continuar."
                return
            }
            guard !recordAccessFailure(error) else { return }
            if submission.outcomeStore != nil {
                retireNativeCollection()
                if !(error is CancellationError) {
                    errorMessage = "No se pudo confirmar el abono. Revisa el resultado de la operación antes de registrar otro."
                }
            } else if let apiError = error as? APIError, isBalanceExceededMessage(apiError.userMessage) {
                let recoveryEpoch = nativeEpoch &+ 1
                await loadNativeCollection(allowing: operation)
                guard nativeLifetimeIsCurrent(recoveryEpoch), !isAccessDenied else { return }
                errorMessage = hasAuthorizedRead
                    ? "El monto supera el saldo pendiente. Actualizamos la cuenta; revisa el monto antes de volver a intentar."
                    : "El monto supera el saldo pendiente. Vuelve a la lista y verifica la cuenta."
            } else {
                retireNativeCollection()
                if !(error is CancellationError) {
                    errorMessage = "No se pudo confirmar el abono. Actualiza y revisa los movimientos antes de volver a intentarlo."
                }
            }
        }
    }

    var currentReceivable: ReceivableRecord? {
        updatedReceivable ?? receivable
    }

    var currentBalance: MoneyAmount? {
        currentReceivable?.effectiveBalance
    }

    var isSettled: Bool {
        currentReceivable?.isSettled == true
    }

    var primaryActionTitle: String {
        guard !isAccessDenied else { return "Acceso restringido" }
        guard !isSettled else { return "Cuenta cobrada" }
        return isAmountEqualToBalance(amount) ? "Cobrar saldo total" : "Registrar abono"
    }

    var canCollect: Bool {
        if nativeReadLifetime && (!hasAuthorizedRead || hasPendingOperation || Task.isCancelled) { return false }
        guard !isAccessDenied, !isLoadingCash, !isSubmitting, let currentReceivable else { return false }
        guard !isSettled else { return false }
        guard hasPermission([
            "business.receivables.collect",
            "receivables.collect",
            "business.payments.collect",
            "payments.collect"
        ]) else { return false }
        guard !currentReceivable.isMissingCustomer else { return false }
        guard isValidAmount(amount) else { return false }
        guard isAmountWithinBalance(amount) else { return false }

        if selectedMethod == .cash {
            return currentCashSession?.isOpen == true
        }

        return true
    }

    func load() async {
        if nativeReadLifetime { await loadNativeCollection(); return }
        guard parentReadIsCurrent, parentReadIsCurrentCheck == nil || !Task.isCancelled else { return }
        guard !branchId.isEmpty else {
            errorMessage = "Falta sucursal activa. Actualiza el contexto."
            return
        }

        guard !isLoadingCash else { return }

        isLoadingCash = true
        let generation = accessGeneration
        errorMessage = nil

        defer { isLoadingCash = false }

        do {
            if isAccessDenied {
                guard await refreshCurrentReceivable(generation: generation, recoveringAccess: true) else { return }
            }
            guard acceptsCollectionUpdate(generation) else { return }
            let response = try await cashRepository.current(
                organizationId: organizationId,
                branchId: branchId
            )
            guard acceptsCollectionUpdate(generation) else { return }
            currentCashSession = response.session
        } catch {
            guard isCurrentCollectionGeneration(generation) else { return }
            if !recordAccessFailure(error) {
                errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription
            }
        }
    }

    func collect() async {
        if nativeReadLifetime {
            if let submission = prepareCollection() { await collect(submission) }
            return
        }
        guard parentReadIsCurrent, parentReadIsCurrentCheck == nil || !Task.isCancelled else { return }
        guard !isSubmitting, !isLoadingCash else { return }
        guard canCollect, let currentReceivable else {
            errorMessage = validationMessage()
            return
        }

        isSubmitting = true
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer { isSubmitting = false }

        do {
            let response = try await receivablesRepository.collect(
                organizationId: organizationId,
                idempotencyKey: .generate(prefix: "receivable-collect"),
                request: CollectReceivableRequest(
                    receivableId: currentReceivable.id,
                    saleId: currentReceivable.saleId,
                    cashSessionId: selectedMethod == .cash ? currentCashSession?.id : nil,
                    method: selectedMethod.rawValue,
                    amount: normalized(amount),
                    reference: emptyToNil(reference),
                    note: emptyToNil(note)
                )
            )

            guard acceptsCollectionUpdate(generation) else { return }
            updatedReceivable = response.receivable
            paymentResult = response.payment
            amount = response.receivable.effectiveBalance.amount
            infoMessage = response.idempotencyReplayed == true
                ? "Abono recuperado de un intento anterior."
                : "Abono registrado correctamente."
        } catch {
            guard isCurrentCollectionGeneration(generation), !recordAccessFailure(error) else { return }
            if let apiError = error as? APIError, isBalanceExceededMessage(apiError.userMessage) {
                let refreshed = await refreshCurrentReceivable(generation: generation, recoveringAccess: false)
                guard acceptsCollectionUpdate(generation) else { return }
                errorMessage = refreshed
                    ? "El monto no puede ser mayor al saldo pendiente. Actualizamos la cuenta por cobrar."
                    : "El monto no puede ser mayor al saldo pendiente. No pudimos actualizar la cuenta; vuelve a intentarlo."
            } else {
                errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription
            }
        }
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard let apiError = error as? APIError, BusinessReadAccessState.isDenial(apiError) else { return false }
        if nativeReadLifetime { retireNativeCollection() }
        readAccess.deny()
        receivable = nil
        updatedReceivable = nil
        currentCashSession = nil
        paymentResult = nil
        amount = ""
        reference = ""
        note = ""
        infoMessage = nil
        errorMessage = BusinessReadAccessState.restrictedMessage
        onAccessDenied(apiError)
        return true
    }

    private func isCurrentCollectionGeneration(_ generation: UInt64) -> Bool {
        parentReadIsCurrent && (parentReadIsCurrentCheck == nil || !Task.isCancelled) && readAccess.isCurrent(generation)
    }

    private func acceptsCollectionUpdate(_ generation: UInt64) -> Bool {
        isCurrentCollectionGeneration(generation) && readAccess.acceptsUpdate(generation)
    }

    private func validationMessage() -> String {
        guard !isAccessDenied, let currentReceivable else { return BusinessReadAccessState.restrictedMessage }
        if !hasPermission(["business.receivables.collect", "receivables.collect", "business.payments.collect", "payments.collect"]) {
            return "No tienes permiso para registrar abonos."
        }

        if currentReceivable.isMissingCustomer {
            return "Esta cuenta por cobrar no tiene cliente identificado. Revísala antes de registrar abonos."
        }

        if isSettled {
            return "Esta cuenta ya está cobrada. No se pueden registrar más abonos."
        }

        if !isValidAmount(amount) {
            return "Ingresa un monto válido mayor a cero."
        }

        if !isAmountWithinBalance(amount) {
            return "El monto no puede ser mayor al saldo pendiente."
        }

        if selectedMethod == .cash && currentCashSession?.isOpen != true {
            return "Necesitas una caja abierta para registrar abonos en efectivo."
        }

        return "No se puede registrar el abono con el estado actual."
    }

    private func hasPermission(_ candidates: [String]) -> Bool {
        candidates.contains { effectivePermissions.contains($0) }
    }

    private func isValidAmount(_ text: String) -> Bool {
        guard let value = decimal(from: text) else { return false }
        return value > Decimal.zero
    }

    private func isAmountWithinBalance(_ text: String) -> Bool {
        guard let value = decimal(from: text), let balance = currentBalance.flatMap({ decimal(from: $0.amount) }) else { return false }
        return value > Decimal.zero && value <= balance
    }

    private func isAmountEqualToBalance(_ text: String) -> Bool {
        guard let value = decimal(from: text), let balance = currentBalance.flatMap({ decimal(from: $0.amount) }) else { return false }
        return value == balance
    }

    private func decimal(from text: String) -> Decimal? {
        Decimal(
            string: normalized(text).replacingOccurrences(of: ",", with: "."),
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    private func isBalanceExceededMessage(_ message: String) -> Bool {
        message.localizedCaseInsensitiveContains("cannot exceed receivable balance") ||
        message.localizedCaseInsensitiveContains("mayor al saldo") ||
        message.localizedCaseInsensitiveContains("excede")
    }

    private func refreshCurrentReceivable(generation: UInt64, recoveringAccess: Bool) async -> Bool {
        guard isCurrentCollectionGeneration(generation) else { return false }
        do {
            let response = try await receivablesRepository.list(
                organizationId: organizationId,
                customerId: customerId,
                status: "open,partially_paid,partially_collected,overdue,paid,collected,closed,settled",
                limit: 100
            )
            guard isCurrentCollectionGeneration(generation) else { return false }
            guard let refreshed = response.receivables.first(where: {
                $0.id == receivableId && $0.saleId == saleId && $0.customerId == customerId
            }) else {
                if recoveringAccess {
                    errorMessage = "Esta cuenta no está disponible en la consulta. Vuelve a la lista y actualiza."
                }
                return false
            }
            if recoveringAccess {
                guard readAccess.acceptRead(generation) else { return false }
            } else {
                guard acceptsCollectionUpdate(generation) else { return false }
            }
            updatedReceivable = refreshed
            amount = refreshed.effectiveBalance.amount
            errorMessage = nil
            return true
        } catch {
            guard isCurrentCollectionGeneration(generation) else { return false }
            if !recordAccessFailure(error), recoveringAccess {
                errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription
            }
            return false
        }
    }

    private func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func emptyToNil(_ text: String) -> String? {
        let value = normalized(text)
        return value.isEmpty ? nil : value
    }
}
