//
//  CashDashboardViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 11/6/26.
//
import Foundation
import Observation

@MainActor
@Observable
class CashDashboardViewModel {
    private var readAccess = BusinessReadAccessState()
    var isAccessDenied: Bool { readAccess.isDenied || (nativeReadLifetime && !contextIsCurrent) }
    var accessGeneration: UInt64 { readAccess.generation &+ (nativeReadLifetime ? nativeEpoch : 0) }
    private var storedState: AsyncViewState<CashSession?> = .idle
    private(set) var state: AsyncViewState<CashSession?> {
        get { visibleCashState(storedState) }
        set { storedState = newValue }
    }
    private var storedCurrentSession: CashSession?
    private(set) var currentSession: CashSession? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedCurrentSession }
        set { storedCurrentSession = newValue }
    }
    private var storedLastMovement: CashMovement?
    private(set) var lastMovement: CashMovement? {
        get { nativeReadLifetime && !nativeHasResult ? nil : storedLastMovement }
        set { storedLastMovement = newValue }
    }

    private var storedOpeningAmount = "0.00"
    var openingAmount: String {
        get { nativeReadLifetime && !nativeCanEdit ? "" : storedOpeningAmount }
        set { if !nativeReadLifetime || nativeCanEdit { storedOpeningAmount = newValue } }
    }
    private var storedOpeningNote = ""
    var openingNote: String {
        get { nativeReadLifetime && !nativeCanEdit ? "" : storedOpeningNote }
        set { if !nativeReadLifetime || nativeCanEdit { storedOpeningNote = newValue } }
    }
    private var storedCountedAmount = ""
    var countedAmount: String {
        get { nativeReadLifetime && !nativeCanEdit ? "" : storedCountedAmount }
        set { if !nativeReadLifetime || nativeCanEdit { storedCountedAmount = newValue } }
    }
    private var storedClosingNote = ""
    var closingNote: String {
        get { nativeReadLifetime && !nativeCanEdit ? "" : storedClosingNote }
        set { if !nativeReadLifetime || nativeCanEdit { storedClosingNote = newValue } }
    }
    private var storedMovementType: CashMovementType = .inflow
    var movementType: CashMovementType {
        get { nativeReadLifetime && !nativeCanEdit ? .inflow : storedMovementType }
        set { if !nativeReadLifetime || nativeCanEdit { storedMovementType = newValue } }
    }
    private var storedMovementAmount = ""
    var movementAmount: String {
        get { nativeReadLifetime && !nativeCanEdit ? "" : storedMovementAmount }
        set { if !nativeReadLifetime || nativeCanEdit { storedMovementAmount = newValue } }
    }
    private var storedMovementNote = ""
    var movementNote: String {
        get { nativeReadLifetime && !nativeCanEdit ? "" : storedMovementNote }
        set { if !nativeReadLifetime || nativeCanEdit { storedMovementNote = newValue } }
    }
    private var storedShowsMovementConfirmation = false
    var showsMovementConfirmation: Bool {
        get { storedShowsMovementConfirmation && (!nativeReadLifetime || (nativeCanEdit && nativeConfirmation != nil && nativeConfirmation == nativeCommand(.movement))) }
        set { storedShowsMovementConfirmation = newValue && (!nativeReadLifetime || nativeConfirmation != nil) }
    }
    private var storedShowsCloseConfirmation = false
    var showsCloseConfirmation: Bool {
        get { storedShowsCloseConfirmation && (!nativeReadLifetime || (nativeCanEdit && nativeConfirmation != nil && nativeConfirmation == nativeCommand(.close))) }
        set { storedShowsCloseConfirmation = newValue && (!nativeReadLifetime || nativeConfirmation != nil) }
    }

    var isLoading = false
    var isMutating = false
    private var storedErrorMessage: String?
    var errorMessage: String? {
        get { nativeReadLifetime && !nativeIsActive ? nil : storedErrorMessage }
        set { storedErrorMessage = newValue }
    }
    private var storedSuccessMessage: String?
    var successMessage: String? {
        get { nativeReadLifetime && !nativeHasResult ? nil : storedSuccessMessage }
        set { storedSuccessMessage = newValue }
    }

    private let organizationId: String
    private let branchId: String
    private let permissions: Set<String>
    private let cashCapabilities: CashCapabilities?
    private let scopedReadBranchId: String?
    private let repository: CashRepository
    private let commandSession: BusinessCashCommandSession
    private let onAccessDenied: (APIError) -> Void
    private let parentContextIsCurrent: () -> Bool

    private var nativeReadLifetime = false
    private var nativeEpoch: UInt64 = 0
    private var nativeReadRequest: UUID?
    private var nativePublishedEpoch: UInt64?
    private var nativeResultEpoch: UInt64?
    private var nativePendingCommand: UUID?
    private var nativeOpeningReady = false
    private var nativeSuspended = false
    private var nativeContextInvalidated = false
    private var nativeSurfaceCheck: () -> Bool = { true }
    private var nativeConfirmation: NativeCashCommand?

    private enum NativeCashAction: Equatable { case open, movement, close }

    private struct NativeCashCommand: Equatable {
        let action: NativeCashAction
        let epoch: UInt64
        let session: CashSession?
        let amount: String
        let note: String?
        let movementType: CashMovementType
    }

    private enum NativeCashError: Error { case binding }

    func makeNativeCashModel(isContextCurrent: @escaping () -> Bool = { true },
                             isSurfaceActive: @escaping () -> Bool = { true }) -> CashDashboardViewModel {
        let parentCheck = parentContextIsCurrent
        let surfaceCheck = nativeSurfaceCheck
        let model = CashDashboardViewModel(organizationId: organizationId, branchId: branchId,
            permissions: permissions, cashCapabilities: cashCapabilities, scopedReadBranchId: scopedReadBranchId, cashRepository: repository,
            isContextCurrent: { parentCheck() && isContextCurrent() }, onAccessDenied: onAccessDenied)
        model.nativeReadLifetime = true
        model.commandSession.isEnabled = true
        model.nativeSurfaceCheck = { surfaceCheck() && isSurfaceActive() }
        return model
    }

    var contextIsCurrent: Bool {
        !nativeContextInvalidated && parentContextIsCurrent()
            && sanitizedOptional(organizationId) != nil && sanitizedOptional(branchId) != nil
    }

    var surfaceIsActive: Bool { nativeSurfaceCheck() }
    var hasPendingOperation: Bool { nativePendingCommand != nil }
    var hasPendingJournal: Bool { commandSession.isBlocked }

    // This entry lifetime hosts the child while the child owns its own journal claim.
    // Entry and return still require a current read; the child cannot revoke itself.
    var canKeepCashChildContext: Bool {
        nativeIsActive && !readAccess.isDenied && !hasPendingOperation && !isLoading
            && nativeReadRequest == nil && (nativePublishedEpoch == nativeEpoch || nativeOpeningReady)
    }

    private var nativeIsActive: Bool { contextIsCurrent && surfaceIsActive && !nativeSuspended }

    var hasAuthorizedRead: Bool {
        guard nativeReadLifetime else { return !isAccessDenied && state != .idle && !isLoading }
        return nativeIsActive && !readAccess.isDenied && !hasPendingOperation
            && nativeReadRequest == nil && nativePublishedEpoch == nativeEpoch && commandSession.canWrite
    }

    private var nativeHasResult: Bool {
        nativeIsActive && !readAccess.isDenied && nativeResultEpoch == nativeEpoch && commandSession.canWrite
    }

    private var nativeCanEdit: Bool {
        nativeIsActive && !readAccess.isDenied && !hasPendingOperation && !isLoading
            && (hasAuthorizedRead || nativeOpeningReady) && commandSession.canWrite
    }

    private var nativeCanOpen: Bool {
        guard nativeCanEdit && !isOpen && canOpenByPermission else { return false }
        guard let session = currentSession else { return true }
        guard session.status.lowercased() == "closed" else { return false }
        let amounts = [session.openingAmount, session.expectedAmount, session.countedAmount].compactMap { $0 }
        return amounts.allSatisfy { $0.currency == MoneyAmount(amount: "0.00").currency }
    }

    private var nativeCommandCurrencyMatches: Bool {
        guard let session = currentSession, let amount = session.expectedAmount ?? session.openingAmount else { return false }
        return amount.currency == MoneyAmount(amount: "0.00").currency
    }

    private var nativeCanChangeSession: Bool {
        hasAuthorizedRead && nativeCanEdit && isOpen && nativeCommandCurrencyMatches
    }

    var closingDifferenceDisplay: String {
        guard nativeReadLifetime else { return closingDifferencePreview.displayText }
        guard hasAuthorizedRead, let expected = currentExpectedAmount,
              let expectedValue = nativeDecimal(expected.amount), let counted = nativeDecimal(countedAmount) else {
            return "Diferencia sin verificar"
        }
        return MoneyAmount(amount: formatDecimal(counted - expectedValue), currency: expected.currency).displayText
    }

    private func visibleCashState(_ value: AsyncViewState<CashSession?>) -> AsyncViewState<CashSession?> {
        guard nativeReadLifetime else { return value }
        guard nativeIsActive else { return .idle }
        if case .loaded = value, !hasAuthorizedRead { return .idle }
        return value
    }

    func resume() async {
        guard nativeReadLifetime else { await loadIfNeeded(); return }
        guard !Task.isCancelled, !nativeContextInvalidated else { return }
        guard contextIsCurrent else { invalidateContext(); return }
        guard surfaceIsActive else { suspend(); return }
        nativeSuspended = false
        if !hasAuthorizedRead && !nativeOpeningReady && !isLoading && !hasPendingOperation {
            await loadNativeCash(replacing: false)
        }
    }

    func suspend() {
        guard nativeReadLifetime else { return }
        nativeSuspended = true
        retireNativeCash()
    }

    func invalidateContext() {
        guard nativeReadLifetime else { return }
        nativeContextInvalidated = true
        suspend()
    }

    func cancelMovementConfirmation() {
        showsMovementConfirmation = false
        if nativeReadLifetime { nativeConfirmation = nil }
    }

    func cancelCloseConfirmation() {
        showsCloseConfirmation = false
        if nativeReadLifetime { nativeConfirmation = nil }
    }

    private func retireNativeCash() {
        commandSession.invalidateRead()
        nativeEpoch &+= 1
        nativeReadRequest = nil
        nativePublishedEpoch = nil
        nativeResultEpoch = nil
        nativeOpeningReady = false
        nativeConfirmation = nil
        isLoading = false
        storedState = .idle
        storedCurrentSession = nil
        storedLastMovement = nil
        storedOpeningAmount = ""
        storedOpeningNote = ""
        storedCountedAmount = ""
        storedClosingNote = ""
        storedMovementType = .inflow
        storedMovementAmount = ""
        storedMovementNote = ""
        storedShowsMovementConfirmation = false
        storedShowsCloseConfirmation = false
        storedErrorMessage = nil
        storedSuccessMessage = nil
    }

    private func nativeLifetimeIsCurrent(_ epoch: UInt64) -> Bool {
        !Task.isCancelled && nativeIsActive && nativeEpoch == epoch
    }

    private func nativeReadIsCurrent(_ request: UUID, epoch: UInt64) -> Bool {
        nativeReadRequest == request && nativeLifetimeIsCurrent(epoch)
    }

    private func nativeSessionMatches(_ session: CashSession) -> Bool {
        session.isBoundCashRead(organizationId: organizationId, branchId: branchId)
    }

    private func nativeDecimal(_ value: String) -> Decimal? {
        let clean = sanitizedAmount(value)
        guard clean.range(of: #"^-?[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil,
              let amount = decimal(from: clean), !amount.isNaN else { return nil }
        return amount
    }

    private func nativeCommandSessionMatches(_ session: CashSession, command: NativeCashCommand) -> Bool {
        guard nativeSessionMatches(session) else { return false }
        let currency = MoneyAmount(amount: command.amount).currency
        let amounts = [session.openingAmount, session.expectedAmount, session.countedAmount, session.differenceAmount].compactMap { $0 }
        guard amounts.allSatisfy({ $0.currency == currency }) else { return false }
        switch command.action {
        case .open:
            return session.isOpen && (session.openingAmount == nil || nativeDecimal(session.openingAmount?.amount ?? "") == nativeDecimal(command.amount))
        case .movement:
            return session.id == command.session?.id && session.isOpen
        case .close:
            return session.id == command.session?.id && session.status.lowercased() == "closed"
                && (session.countedAmount == nil || nativeDecimal(session.countedAmount?.amount ?? "") == nativeDecimal(command.amount))
        }
    }

    private func loadNativeCash(replacing: Bool) async {
        guard !Task.isCancelled, !nativeSuspended, !nativeContextInvalidated else { return }
        guard contextIsCurrent else { invalidateContext(); return }
        guard surfaceIsActive else { suspend(); return }
        guard nativeReadRequest == nil || replacing else { return }
        retireNativeCash()
        guard !hasPendingOperation else {
            storedState = .failed("Hay una operación de caja pendiente. Espera a que termine y actualiza.")
            return
        }
        guard canAccessCash else { restrictAccess(); return }
        let boundary: SaleCommandOutcomeStore.Snapshot?
        do { boundary = try commandSession.captureRead() }
        catch {
            storedState = .failed("No se pudo verificar la operación pendiente de caja.")
            return
        }
        guard canView else {
            if canOpenByPermission && !readAccess.isDenied && commandSession.acceptRead(boundary) {
                nativeOpeningReady = true
                storedOpeningAmount = "0.00"
                storedState = .failed("Sin permiso para consultar caja. Puedes solicitar la apertura.")
            } else {
                storedState = .failed(BusinessReadAccessState.restrictedMessage)
            }
            return
        }
        let request = UUID()
        let epoch = nativeEpoch
        let access = readAccess.generation
        nativeReadRequest = request
        isLoading = true
        storedState = .loading
        defer {
            if nativeReadRequest == request { nativeReadRequest = nil; isLoading = false }
            if nativeEpoch == epoch && !nativeLifetimeIsCurrent(epoch) { retireNativeCash() }
        }
        do {
            let response = try await repository.current(organizationId: organizationId, branchId: branchId)
            guard nativeReadIsCurrent(request, epoch: epoch), commandSession.matches(boundary) else { return }
            if let session = response.session, !nativeSessionMatches(session) { throw NativeCashError.binding }
            guard readAccess.acceptRead(access) else { return }
            guard commandSession.acceptRead(boundary) else { return }
            publishNativeSession(response.session, epoch: epoch)
        } catch {
            guard nativeReadIsCurrent(request, epoch: epoch), commandSession.matches(boundary) else { return }
            if !recordAccessFailure(error) {
                storedState = .failed("No se pudo verificar la caja. Actualiza antes de operar.")
                if !(error is CancellationError) { storedErrorMessage = "No se pudo verificar la caja de esta sucursal." }
            }
        }
    }

    private func publishNativeSession(_ session: CashSession?, epoch: UInt64) {
        storedCurrentSession = session
        storedState = .loaded(session)
        nativePublishedEpoch = epoch
        if session?.isOpen == true {
            storedCountedAmount = session?.expectedAmount?.amount ?? session?.openingAmount?.amount ?? ""
            storedClosingNote = "Cierre de caja"
        } else {
            storedOpeningAmount = "0.00"
        }
    }

    private func nativeCommand(_ action: NativeCashAction) -> NativeCashCommand? {
        guard !Task.isCancelled, nativeCanEdit else { return nil }
        let amount: String
        let note: String?
        switch action {
        case .open:
            guard nativeCanOpen else { return nil }
            amount = sanitizedAmount(openingAmount)
            note = sanitizedOptional(openingNote)
        case .movement:
            guard nativeCanChangeSession, canRegisterMovement else { return nil }
            amount = sanitizedAmount(movementAmount)
            note = sanitizedOptional(movementNote)
        case .close:
            guard nativeCanChangeSession, canClose else { return nil }
            amount = sanitizedAmount(countedAmount)
            note = sanitizedOptional(closingNote)
        }
        guard let value = nativeDecimal(amount), (action == .movement ? value > 0 : value >= 0) else { return nil }
        return NativeCashCommand(action: action, epoch: nativeEpoch, session: currentSession,
            amount: amount, note: note, movementType: movementType)
    }

    private func prepareNativeConfirmation(_ action: NativeCashAction) {
        nativeConfirmation = nil
        storedShowsMovementConfirmation = false
        storedShowsCloseConfirmation = false
        guard let command = nativeCommand(action) else { return }
        nativeConfirmation = command
        storedShowsMovementConfirmation = action == .movement
        storedShowsCloseConfirmation = action == .close
        storedErrorMessage = nil
    }

    private func performNativeCommand(_ action: NativeCashAction) async {
        guard let command = nativeCommand(action) else { return }
        guard action == .open || nativeConfirmation == command else {
            cancelMovementConfirmation()
            cancelCloseConfirmation()
            storedErrorMessage = "Los datos cambiaron. Revisa y confirma de nuevo."
            return
        }
        let operation = UUID()
        let prefix: String
        switch action {
        case .open: prefix = "cash-open"
        case .movement: prefix = "cash-movement"
        case .close: prefix = "cash-close"
        }
        let identity = BusinessMutationIdentity.generate(prefix: prefix)
        let journalCommand: SaleCommandOutcomeStore.CashCommand
        switch action {
        case .open: journalCommand = .open
        case .movement: journalCommand = .movement
        case .close: journalCommand = .close
        }
        do {
            try commandSession.begin(owner: operation, command: journalCommand,
                cashSessionId: action == .open ? nil : command.session?.id,
                key: identity.idempotencyKey, requestId: identity.requestId)
        } catch {
            retireNativeCash()
            storedState = .failed("No se pudo reservar la operación de caja. Actualiza antes de operar.")
            return
        }
        retireNativeCash()
        let epoch = nativeEpoch
        nativePendingCommand = operation
        isMutating = true
        defer {
            if nativePendingCommand == operation {
                nativePendingCommand = nil
                isMutating = false
                if nativeEpoch == epoch && !nativeLifetimeIsCurrent(epoch) { retireNativeCash() }
            }
        }
        do {
            guard nativeLifetimeIsCurrent(epoch), commandSession.owns(operation) else { return }
            let session: CashSession?
            let movement: CashMovement?
            let replayed: Bool
            switch action {
            case .open:
                let response = try await repository.open(organizationId: organizationId,
                    idempotencyKey: identity.idempotencyKey,
                    request: OpenCashSessionRequest(branchId: branchId, openingAmount: command.amount,
                        note: command.note, requestId: identity.requestId))
                session = response.session
                movement = nil
                replayed = response.idempotencyReplayed == true
            case .movement:
                guard let selected = command.session else { throw NativeCashError.binding }
                let response = try await repository.registerMovement(organizationId: organizationId,
                    cashSessionId: selected.id, idempotencyKey: identity.idempotencyKey,
                    request: RegisterCashMovementRequest(type: command.movementType, amount: command.amount,
                        note: command.note, requestId: identity.requestId))
                session = response.session
                movement = response.movement
                replayed = response.idempotencyReplayed == true
            case .close:
                guard let selected = command.session else { throw NativeCashError.binding }
                let response = try await repository.close(organizationId: organizationId,
                    cashSessionId: selected.id, idempotencyKey: identity.idempotencyKey,
                    request: CloseCashSessionRequest(countedAmount: command.amount,
                        note: command.note, requestId: identity.requestId))
                session = response.session
                movement = nil
                replayed = response.idempotencyReplayed == true
            }
            guard nativePendingCommand == operation, nativeLifetimeIsCurrent(epoch), !readAccess.isDenied,
                  commandSession.owns(operation) else { return }
            if let session, !nativeCommandSessionMatches(session, command: command) { throw NativeCashError.binding }
            if let movement {
                guard sanitizedOptional(movement.id) != nil, movement.cashSessionId == command.session?.id,
                      movement.type == command.movementType,
                      nativeDecimal(movement.amount.amount) == nativeDecimal(command.amount),
                      movement.amount.currency == MoneyAmount(amount: command.amount).currency else { throw NativeCashError.binding }
            }
            if !commandSession.allowsLegacyRecovery {
                guard !replayed else { throw NativeCashError.binding }
                switch action {
                case .open:
                    guard let amount = session?.openingAmount,
                          nativeDecimal(amount.amount) == nativeDecimal(command.amount) else { throw NativeCashError.binding }
                case .movement:
                    guard movement != nil else { throw NativeCashError.binding }
                case .close:
                    guard let amount = session?.countedAmount,
                          nativeDecimal(amount.amount) == nativeDecimal(command.amount) else { throw NativeCashError.binding }
                }
            }
            try commandSession.complete(owner: operation)
            if canView, let session {
                publishNativeSession(session, epoch: epoch)
            } else {
                storedState = .failed(canView
                    ? "Movimiento confirmado. Actualiza para consultar el saldo de caja."
                    : "Operación confirmada. No tienes permiso para consultar el estado de caja.")
            }
            storedLastMovement = movement
            nativeResultEpoch = epoch
            storedSuccessMessage = replayed ? "Operación recuperada sin duplicarla." : "Operación de caja confirmada."
        } catch {
            guard nativePendingCommand == operation, nativeLifetimeIsCurrent(epoch), commandSession.owns(operation) else { return }
            if !recordAccessFailure(error) {
                retireNativeCash()
                storedState = .failed(commandSession.allowsLegacyRecovery
                    ? "No se pudo confirmar la operación. Actualiza y revisa la caja antes de volver a intentarlo."
                    : "La operación de caja sigue sin confirmar. Las nuevas operaciones permanecen bloqueadas.")
                storedErrorMessage = "No se pudo confirmar la operación de caja. No se reintentó automáticamente."
            }
        }
    }


    init(
        organizationId: String,
        branchId: String,
        permissions: Set<String>,
        cashCapabilities: CashCapabilities? = nil,
        scopedReadBranchId: String? = nil,
        initialSession: CashSession? = nil,
        cashRepository: CashRepository,
        ownsReadLifetime: Bool = false,
        isContextCurrent: @escaping () -> Bool = { true },
        isSurfaceActive: @escaping () -> Bool = { true },
        onAccessDenied: @escaping (APIError) -> Void = { _ in }
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.permissions = permissions
        self.cashCapabilities = cashCapabilities
        self.scopedReadBranchId = scopedReadBranchId
        self.repository = cashRepository
        self.commandSession = BusinessCashCommandSession(organizationId: organizationId, branchId: branchId, repository: cashRepository)
        self.parentContextIsCurrent = isContextCurrent
        self.onAccessDenied = onAccessDenied
        self.commandSession.isEnabled = ownsReadLifetime

        self.nativeReadLifetime = ownsReadLifetime
        self.nativeSurfaceCheck = isSurfaceActive

        if !ownsReadLifetime, let initialSession {
            currentSession = initialSession
            state = .loaded(initialSession)

            if initialSession.isOpen {
                prefillClosingFields(from: initialSession, forceIfBlank: true)
            }
        }
    }

    var ownsCurrentReadLifetime: Bool { nativeReadLifetime }

    func authorizedOpenSessionId(organizationId: String, branchId: String) -> String? {
        guard nativeReadLifetime, !Task.isCancelled,
              self.organizationId == organizationId, self.branchId == branchId,
              hasAuthorizedRead, let session = currentSession, session.isOpen else { return nil }
        return session.id
    }

    var isOpen: Bool {
        currentSession?.isOpen == true
    }

    var canAccessCash: Bool {
        canView || canViewHistory || canOpenByPermission || canCloseByPermission || canRegisterAnyMovement
    }

    var canView: Bool {
        (cashCapabilities?.canViewCurrent ?? hasAnyPermission(Self.viewCurrentPermissions + ["business.cash.view"])) || hasScopedRead
    }

    private var hasScopedRead: Bool {
        contextIsCurrent && scopedReadBranchId == branchId && !branchId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var canViewHistory: Bool {
        (cashCapabilities?.canViewHistory ?? hasAnyPermission(["cash.view", "cash.session.view_history", "cash.view_history", "business.cash.view_history", "business.cash.view"])) || hasScopedRead
    }
    var shouldShowMovementSection: Bool {
        isOpen && canRegisterAnyMovement && (!nativeReadLifetime || nativeCanChangeSession)
    }

    func makeHistoryReadModel() -> CashHistoryReadViewModel? {
        guard canViewHistory, let history = repository as? CashHistoryReadRepository else { return nil }
        return CashHistoryReadViewModel(organizationId: organizationId, branchId: branchId, repository: history,
            isContextCurrent: { [weak self] in
                guard let self else { return false }
                return self.contextIsCurrent && !self.isAccessDenied
            },
            isSurfaceActive: { [weak self] in
                guard let self else { return false }
                return self.nativeIsActive && !self.hasPendingOperation && !self.hasPendingJournal && !self.isLoading
            },
            parentGeneration: { [weak self] in self?.accessGeneration ?? UInt64.max },
            onAccessDenied: { [weak self] error in _ = self?.recordAccessFailure(error) })
    }

    var canOpen: Bool {
        if nativeReadLifetime { return nativeCanOpen }
        return !isAccessDenied && !isOpen && canOpenByPermission
    }

    var canClose: Bool {
        if nativeReadLifetime { return nativeCanChangeSession && canCloseByPermission }
        return !isAccessDenied && isOpen && canCloseByPermission
    }

    var shouldShowOpenSection: Bool {
        if nativeReadLifetime { return nativeCanOpen }
        return !isAccessDenied && !isOpen && canOpenByPermission && !isLoading && !isMutating
    }

    var shouldShowCloseSection: Bool {
        canClose
    }

    var canPrepareClose: Bool {
        if nativeReadLifetime { return nativeCommand(.close) != nil }
        return canClose && !isMutating && isValidNonNegativeAmount(countedAmount)
    }

    var canRegisterMovement: Bool {
        if nativeReadLifetime && !nativeCanChangeSession { return false }
        guard !isAccessDenied, isOpen else { return false }

        switch movementType {
        case .inflow:
            return cashCapabilities?.canRegisterInflow ?? hasAnyPermission(Self.registerInflowPermissions)
        case .outflow:
            return cashCapabilities?.canRegisterOutflow ?? hasAnyPermission(Self.registerOutflowPermissions)
        case .adjustment:
            return cashCapabilities?.canAdjust ?? hasAnyPermission(Self.adjustPermissions)
        }
    }

    var canPrepareMovement: Bool {
        if nativeReadLifetime { return nativeCommand(.movement) != nil }
        return canRegisterMovement && !isMutating && isValidPositiveAmount(movementAmount)
    }

    var currentExpectedAmount: MoneyAmount? {
        currentSession?.expectedAmount ?? currentSession?.openingAmount
    }

    var currentExpectedDisplay: String {
        if nativeReadLifetime && (!hasAuthorizedRead || currentExpectedAmount == nil) { return "Saldo sin verificar" }
        return isAccessDenied ? "Acceso restringido" : (currentExpectedAmount?.displayText ?? "USD 0.00")
    }

    var closingDifferencePreview: MoneyAmount {
        let counted = decimal(from: countedAmount) ?? Decimal(0)
        let expected = decimal(from: currentExpectedAmount?.amount ?? "0.00") ?? Decimal(0)
        return MoneyAmount(amount: formatDecimal(counted - expected))
    }

    var movementConfirmationMessage: String {
        guard !isAccessDenied else { return BusinessReadAccessState.restrictedMessage }
        let typeName = movementType.displayName.lowercased()
        let amount = MoneyAmount(amount: sanitizedAmount(movementAmount)).displayText
        let reason = sanitizedOptional(movementNote) ?? "Sin motivo detallado"

        return "Vas a registrar un \(typeName) manual por \(amount).\n\nEste ajuste modificará la caja y no estará asociado a una venta.\n\nMotivo: \(reason)"
    }

    var closeConfirmationMessage: String {
        guard !isAccessDenied else { return BusinessReadAccessState.restrictedMessage }
        return "Vas a cerrar la caja con estos valores:\n\nEfectivo esperado: \(currentExpectedDisplay)\nMonto contado: \(MoneyAmount(amount: sanitizedAmount(countedAmount)).displayText)\nDiferencia: \(closingDifferencePreview.displayText)\n\nDespués de cerrar, no podrás registrar cobros en efectivo en esta caja."
    }
    
    func loadIfNeeded() async {
        if nativeReadLifetime { await resume(); return }
        guard case .idle = state else { return }
        await load()
    }

    func load() async {
        if nativeReadLifetime { await loadNativeCash(replacing: true); return }
        guard !isLoading else { return }
        
        guard !branchId.isEmpty else {
            restrictAccess()
            state = .failed("Falta una sucursal operativa.")
            return
        }

        guard canAccessCash else {
            restrictAccess()
            state = .failed("Tu usuario no tiene permiso para abrir, consultar o cerrar caja.")
            return
        }

        guard canView else {
            guard !isAccessDenied else {
                state = .failed(BusinessReadAccessState.restrictedMessage)
                errorMessage = BusinessReadAccessState.restrictedMessage
                return
            }
            currentSession = nil
            state = canOpenByPermission
                ? .loaded(nil)
                : .failed("No tienes permiso para consultar caja.")
            return
        }

        isLoading = true
        let generation = accessGeneration
        errorMessage = nil
        successMessage = nil
        state = .loading

        defer {
            isLoading = false
        }

        do {
            let response = try await repository.current(
                organizationId: organizationId,
                branchId: branchId
            )
            guard readAccess.acceptRead(generation) else { return }
            apply(session: response.session)
        } catch {
            guard readAccess.isCurrent(generation), !recordAccessFailure(error) else { return }
            let message = (error as? APIError).map { humanMessage(for: $0, context: .viewCurrent) } ?? error.localizedDescription
            if isAccessDenied {
                state = .failed(BusinessReadAccessState.restrictedMessage)
            } else if let apiError = error as? APIError, isMissingCashPermission(apiError), canOpenByPermission {
                currentSession = nil
                state = .loaded(nil)
            } else if let currentSession {
                state = .loaded(currentSession)
            } else {
                state = .failed(message)
            }
            errorMessage = message
        }
    }

    func openCash() async {
        if nativeReadLifetime { await performNativeCommand(.open); return }
        guard !isMutating, !isLoading else { return }
        guard !isAccessDenied else {
            errorMessage = BusinessReadAccessState.restrictedMessage
            return
        }
        guard canOpen else {
            errorMessage = isOpen
                ? "La caja ya está abierta."
                : "No tienes permiso para abrir caja."
            return
        }
        guard validateAmount(openingAmount, fieldName: "monto inicial", allowsZero: true) else { return }

        isMutating = true
        let generation = accessGeneration
        errorMessage = nil
        successMessage = nil

        defer {
            isMutating = false
        }

        do {
            let identity = BusinessMutationIdentity.generate(prefix: "cash-open")
            let response = try await repository.open(
                organizationId: organizationId,
                idempotencyKey: identity.idempotencyKey,
                request: OpenCashSessionRequest(
                    branchId: branchId,
                    openingAmount: sanitizedAmount(openingAmount),
                    note: sanitizedOptional(openingNote),
                    requestId: identity.requestId
                )
            )

            guard readAccess.acceptsUpdate(generation) else { return }
            apply(session: response.session)
            successMessage = response.idempotencyReplayed == true
                ? "Caja recuperada sin duplicar la operación."
                : "Caja abierta correctamente."
        } catch {
            guard readAccess.isCurrent(generation), !recordAccessFailure(error) else { return }
            errorMessage = (error as? APIError).map { humanMessage(for: $0, context: .open) } ?? error.localizedDescription
        }
    }

    func prepareMovementConfirmation() {
        if nativeReadLifetime { prepareNativeConfirmation(.movement); return }
        guard !isMutating, !isLoading else { return }
        guard !isAccessDenied else {
            errorMessage = BusinessReadAccessState.restrictedMessage
            return
        }
        guard let session = currentSession, session.isOpen else {
            errorMessage = "Debes tener una caja abierta para registrar ajustes."
            return
        }
        guard canRegisterMovement else {
            errorMessage = "No tienes permiso para registrar este ajuste."
            return
        }
        guard validateAmount(movementAmount, fieldName: "monto del ajuste", allowsZero: false) else { return }

        errorMessage = nil
        successMessage = nil
        showsMovementConfirmation = true
    }

    func registerMovement() async {
        if nativeReadLifetime { await performNativeCommand(.movement); return }
        showsMovementConfirmation = false

        guard !isMutating, !isLoading else { return }
        guard !isAccessDenied else {
            errorMessage = BusinessReadAccessState.restrictedMessage
            return
        }
        guard let session = currentSession, session.isOpen else {
            errorMessage = "Debes tener una caja abierta para registrar ajustes."
            return
        }
        guard canRegisterMovement else {
            errorMessage = "No tienes permiso para registrar este ajuste."
            return
        }
        guard validateAmount(movementAmount, fieldName: "monto del ajuste", allowsZero: false) else { return }

        isMutating = true
        let generation = accessGeneration
        errorMessage = nil
        successMessage = nil

        defer {
            isMutating = false
        }

        do {
            let identity = BusinessMutationIdentity.generate(prefix: "cash-movement")
            let response = try await repository.registerMovement(
                organizationId: organizationId,
                cashSessionId: session.id,
                idempotencyKey: identity.idempotencyKey,
                request: RegisterCashMovementRequest(
                    type: movementType,
                    amount: sanitizedAmount(movementAmount),
                    note: sanitizedOptional(movementNote),
                    requestId: identity.requestId
                )
            )

            guard readAccess.acceptsUpdate(generation) else { return }
            lastMovement = response.movement
            if let updatedSession = response.session {
                apply(session: updatedSession, preserveCountedAmount: false)
            }

            movementAmount = ""
            movementNote = ""
            successMessage = response.idempotencyReplayed == true
                ? "Ajuste recuperado sin duplicar la operación."
                : "Ajuste manual registrado correctamente."
        } catch {
            guard readAccess.isCurrent(generation), !recordAccessFailure(error) else { return }
            errorMessage = (error as? APIError).map { humanMessage(for: $0, context: .movement) } ?? error.localizedDescription
        }
    }

    func prepareCloseConfirmation() {
        if nativeReadLifetime { prepareNativeConfirmation(.close); return }
        guard !isMutating, !isLoading else { return }
        guard !isAccessDenied else {
            errorMessage = BusinessReadAccessState.restrictedMessage
            return
        }
        guard let session = currentSession, session.isOpen else {
            errorMessage = "No hay una caja abierta para cerrar."
            return
        }
        guard canClose else {
            errorMessage = "No tienes permiso para cerrar caja."
            return
        }

        prefillClosingFields(from: session, forceIfBlank: true)
        guard validateAmount(countedAmount, fieldName: "monto contado", allowsZero: true) else { return }

        errorMessage = nil
        successMessage = nil
        showsCloseConfirmation = true
    }

    func closeCash() async {
        if nativeReadLifetime { await performNativeCommand(.close); return }
        showsCloseConfirmation = false

        guard !isMutating, !isLoading else { return }
        guard !isAccessDenied else {
            errorMessage = BusinessReadAccessState.restrictedMessage
            return
        }
        guard let session = currentSession, session.isOpen else {
            errorMessage = "No hay una caja abierta para cerrar."
            return
        }
        guard canClose else {
            errorMessage = "No tienes permiso para cerrar caja."
            return
        }
        guard validateAmount(countedAmount, fieldName: "monto contado", allowsZero: true) else { return }

        isMutating = true
        let generation = accessGeneration
        errorMessage = nil
        successMessage = nil

        defer {
            isMutating = false
        }

        do {
            let identity = BusinessMutationIdentity.generate(prefix: "cash-close")
            let response = try await repository.close(
                organizationId: organizationId,
                cashSessionId: session.id,
                idempotencyKey: identity.idempotencyKey,
                request: CloseCashSessionRequest(
                    countedAmount: sanitizedAmount(countedAmount),
                    note: sanitizedOptional(closingNote),
                    requestId: identity.requestId
                )
            )

            guard readAccess.acceptsUpdate(generation) else { return }
            apply(session: response.session, preserveCountedAmount: true)
            successMessage = response.idempotencyReplayed == true
                ? "Cierre recuperado sin duplicar la operación."
                : "Caja cerrada correctamente."
        } catch {
            guard readAccess.isCurrent(generation), !recordAccessFailure(error) else { return }
            errorMessage = (error as? APIError).map { humanMessage(for: $0, context: .close) } ?? error.localizedDescription
        }
    }

    func useExpectedAmountForClosing() {
        if nativeReadLifetime && !nativeCanChangeSession { return }
        guard !isAccessDenied else { return }
        countedAmount = currentExpectedAmount?.amount ?? "0.00"
        if closingNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            closingNote = "Cierre de caja"
        }
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard let apiError = error as? APIError, BusinessReadAccessState.isDenial(apiError) else { return false }
        restrictAccess()
        onAccessDenied(apiError)
        return true
    }

    private func restrictAccess() {
        if nativeReadLifetime { retireNativeCash() }
        readAccess.deny()
        currentSession = nil
        lastMovement = nil
        openingAmount = ""
        openingNote = ""
        countedAmount = ""
        closingNote = ""
        movementAmount = ""
        movementNote = ""
        showsMovementConfirmation = false
        showsCloseConfirmation = false
        successMessage = nil
        errorMessage = BusinessReadAccessState.restrictedMessage
        state = .failed(BusinessReadAccessState.restrictedMessage)
    }

    private var canOpenByPermission: Bool {
        cashCapabilities?.canOpen ?? hasAnyPermission(Self.openPermissions)
    }

    private var canCloseByPermission: Bool {
        cashCapabilities?.canClose ?? hasAnyPermission(Self.closePermissions)
    }

    private var canRegisterAnyMovement: Bool {
        (cashCapabilities?.canRegisterInflow ?? hasAnyPermission(Self.registerInflowPermissions)) ||
        (cashCapabilities?.canRegisterOutflow ?? hasAnyPermission(Self.registerOutflowPermissions)) ||
        (cashCapabilities?.canAdjust ?? hasAnyPermission(Self.adjustPermissions))
    }

    private func apply(session: CashSession?, preserveCountedAmount: Bool = false) {
        currentSession = session
        state = .loaded(session)

        guard let session, session.isOpen else { return }
        prefillClosingFields(from: session, forceIfBlank: !preserveCountedAmount)
    }

    private func prefillClosingFields(from session: CashSession, forceIfBlank: Bool) {
        let shouldFillAmount = forceIfBlank || sanitizedAmount(countedAmount).isEmpty
        if shouldFillAmount {
            countedAmount = session.expectedAmount?.amount ?? session.openingAmount?.amount ?? "0.00"
        }

        if closingNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            closingNote = "Cierre de caja"
        }
    }

    private func hasAnyPermission(_ candidates: [String]) -> Bool {
        permissions.contains("*") || candidates.contains { permissions.contains($0) }
    }

    private func validateAmount(_ value: String, fieldName: String, allowsZero: Bool) -> Bool {
        let sanitized = sanitizedAmount(value)

        guard !sanitized.isEmpty else {
            errorMessage = "Ingresa el \(fieldName)."
            return false
        }

        guard let decimal = decimal(from: sanitized) else {
            errorMessage = "El \(fieldName) no es válido."
            return false
        }

        if allowsZero {
            guard decimal >= 0 else {
                errorMessage = "El \(fieldName) no es válido."
                return false
            }
        } else {
            guard decimal > 0 else {
                errorMessage = "El \(fieldName) debe ser mayor a cero."
                return false
            }
        }

        return true
    }

    private func isValidNonNegativeAmount(_ value: String) -> Bool {
        guard let decimal = decimal(from: sanitizedAmount(value)) else { return false }
        return decimal >= 0
    }

    private func isValidPositiveAmount(_ value: String) -> Bool {
        guard let decimal = decimal(from: sanitizedAmount(value)) else { return false }
        return decimal > 0
    }

    private func decimal(from value: String) -> Decimal? {
        Decimal(
            string: sanitizedAmount(value),
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    private func sanitizedAmount(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
    }

    private func sanitizedOptional(_ value: String) -> String? {
        let sanitized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return sanitized.isEmpty ? nil : sanitized
    }

    private func formatDecimal(_ value: Decimal) -> String {
        let number = NSDecimalNumber(decimal: value)
        return String(format: "%.2f", number.doubleValue)
    }

    private enum CashActionContext {
        case viewCurrent
        case open
        case close
        case movement
    }

    private func humanMessage(for error: APIError, context: CashActionContext) -> String {
        if isMissingCashPermission(error) {
            switch context {
            case .viewCurrent:
                return "No tienes permiso para consultar caja."
            case .open:
                return "No tienes permiso para abrir caja."
            case .close:
                return "No tienes permiso para cerrar caja."
            case .movement:
                return "No tienes permiso para registrar movimientos de caja."
            }
        }

        return error.userMessage
    }

    private func isMissingCashPermission(_ error: APIError) -> Bool {
        guard case let .server(_, _, message, _) = error else { return false }
        return message.localizedCaseInsensitiveContains("Missing required permission") ||
        message.localizedCaseInsensitiveContains("cash.session") ||
        message.localizedCaseInsensitiveContains("cash.movements")
    }

    private static let viewCurrentPermissions = [
        "cash.view",
        "cash.session.view_current",
        "cash.view_current",
        "business.cash.view_current"
    ]

    private static let openPermissions = [
        "cash.open",
        "cash.session.open",
        "business.cash.open"
    ]

    private static let closePermissions = [
        "cash.close",
        "cash.session.close",
        "business.cash.close"
    ]

    private static let registerInflowPermissions = [
        "cash.movements.register_inflow",
        "cash.register_inflow",
        "business.cash.register_inflow"
    ]

    private static let registerOutflowPermissions = [
        "cash.movements.register_outflow",
        "cash.register_outflow",
        "business.cash.register_outflow"
    ]

    private static let adjustPermissions = [
        "cash.movements.adjust",
        "cash.adjust",
        "business.cash.adjust"
    ]
}
// The session binds the current read to this model's own durable command. Parent
// route lifetimes remain separate so a child's reservation cannot revoke itself.
@MainActor
@Observable
final class BusinessCashCommandSession {
    var isEnabled = false
    private let organizationId: String
    private let branchId: String
    private let repository: CashRepository
    private let store: SaleCommandOutcomeStore?
    private var readSnapshot: SaleCommandOutcomeStore.Snapshot?
    private var owner: UUID?

    init(organizationId: String, branchId: String, repository: CashRepository) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.repository = repository
        self.store = repository.commandOutcomeStore
    }
    var allowsLegacyRecovery: Bool {
        !isEnabled || (store == nil && repository.commandOutcomeStore == nil)
    }
    var isBlocked: Bool {
        guard isEnabled else { return false }
        guard store === repository.commandOutcomeStore else { return true }
        return store?.isCashBlocked(organizationId: organizationId, branchId: branchId) ?? false
    }
    var canWrite: Bool {
        guard !allowsLegacyRecovery else { return true }
        guard let readSnapshot, !readSnapshot.isPending else { return false }
        return matches(readSnapshot)
    }
    func invalidateRead() { readSnapshot = nil }
    func captureRead() throws -> SaleCommandOutcomeStore.Snapshot? {
        guard isEnabled else { return nil }
        guard store === repository.commandOutcomeStore else { throw SaleCommandOutcomeStore.StoreError.unavailable }
        return try store?.cashSnapshot(organizationId: organizationId, branchId: branchId)
    }
    func matches(_ snapshot: SaleCommandOutcomeStore.Snapshot?) -> Bool {
        guard !allowsLegacyRecovery else { return true }
        guard let store, store === repository.commandOutcomeStore, let snapshot else { return false }
        return (try? store.cashSnapshot(organizationId: organizationId, branchId: branchId)) == snapshot
    }
    func acceptRead(_ snapshot: SaleCommandOutcomeStore.Snapshot?) -> Bool {
        guard matches(snapshot) else { return false }
        readSnapshot = snapshot
        return true
    }
    func begin(owner: UUID, command: SaleCommandOutcomeStore.CashCommand,
               cashSessionId: String?, key: IdempotencyKey, requestId: String) throws {
        guard !allowsLegacyRecovery else { return }
        guard canWrite, let store, let readSnapshot else { throw SaleCommandOutcomeStore.StoreError.staleRead }
        try store.beginCash(organizationId: organizationId, branchId: branchId, owner: owner, command: command,
            cashSessionId: cashSessionId, idempotencyKey: key, requestId: requestId, expectedSnapshot: readSnapshot)
        self.owner = owner
    }
    func owns(_ candidate: UUID) -> Bool {
        guard !allowsLegacyRecovery else { return true }
        guard let store, store === repository.commandOutcomeStore, owner == candidate,
              let snapshot = try? store.cashSnapshot(organizationId: organizationId, branchId: branchId) else { return false }
        return snapshot.isPending && snapshot.owner == candidate
    }
    func complete(owner: UUID) throws {
        guard !allowsLegacyRecovery else { return }
        guard owns(owner), let store else { throw SaleCommandOutcomeStore.StoreError.ownerMismatch }
        readSnapshot = try store.completeCash(organizationId: organizationId, branchId: branchId, owner: owner)
        self.owner = nil
    }
}


@MainActor
@Observable
final class CashHistoryReadViewModel {
    private let organizationId: String
    private let branchId: String
    private let repository: CashHistoryReadRepository
    private let parentIsCurrent: () -> Bool
    private let surfaceIsActive: () -> Bool
    private let parentGeneration: () -> UInt64
    private let onAccessDenied: (APIError) -> Void
    private var epoch: UInt64 = 0
    private var request: UUID?
    private var movementRequest: UUID?
    private var publishedEpoch: UInt64?
    private var publishedParent: UInt64?
    private var suspended = false
    private var invalidated = false
    private var denied = false
    private var storedSessions: [CashSession] = []
    private var storedSelection: CashSession?
    private var storedMovements: [CashMovement] = []
    private var storedMovementsLoaded = false
    private var storedError: String?
    private var storedMovementError: String?
    private(set) var isLoading = false
    private(set) var isLoadingMovements = false

    init(organizationId: String, branchId: String, repository: CashHistoryReadRepository,
         isContextCurrent: @escaping () -> Bool, isSurfaceActive: @escaping () -> Bool,
         parentGeneration: @escaping () -> UInt64, onAccessDenied: @escaping (APIError) -> Void) {
        self.organizationId = organizationId; self.branchId = branchId; self.repository = repository
        self.parentIsCurrent = isContextCurrent; self.surfaceIsActive = isSurfaceActive
        self.parentGeneration = parentGeneration; self.onAccessDenied = onAccessDenied
    }

    private var active: Bool {
        !suspended && !invalidated && parentIsCurrent() && surfaceIsActive() &&
        !organizationId.isEmpty && !branchId.isEmpty
    }
    var isAccessDenied: Bool { denied || invalidated || !parentIsCurrent() }
    var hasAuthorizedRead: Bool {
        active && !denied && request == nil && publishedEpoch == epoch && publishedParent == parentGeneration()
    }
    var sessions: [CashSession] { hasAuthorizedRead ? storedSessions : [] }
    var selectedSession: CashSession? { hasAuthorizedRead ? storedSelection : nil }
    var movements: [CashMovement] { hasAuthorizedRead && storedMovementsLoaded ? storedMovements : [] }
    var movementsLoaded: Bool { hasAuthorizedRead && storedMovementsLoaded }
    var errorMessage: String? { active ? storedError : nil }
    var movementErrorMessage: String? { hasAuthorizedRead ? storedMovementError : nil }

    func suspend() { suspended = true; clear() }
    func invalidateContext() { invalidated = true; clear() }
    func retireParentRead() { clear() }
    func resume() async {
        guard !Task.isCancelled, !invalidated else { return }
        suspended = false
        if !hasAuthorizedRead && !isLoading { await load() }
    }
    private func clear() {
        epoch &+= 1; request = nil; movementRequest = nil; publishedEpoch = nil; publishedParent = nil
        storedSessions = []; storedSelection = nil; storedMovements = []; storedMovementsLoaded = false
        storedError = nil; storedMovementError = nil; isLoading = false; isLoadingMovements = false
    }
    private func current(_ id: UUID, _ generation: UInt64, _ parent: UInt64) -> Bool {
        !Task.isCancelled && active && !denied && request == id && epoch == generation && parentGeneration() == parent
    }
    private func accessFailure(_ error: Error) -> Bool {
        guard let api = error as? APIError, api.isUnauthorized || api.statusCode == 403 || api == .missingAccessToken else { return false }
        denied = true; clear(); onAccessDenied(api); return true
    }

    func load() async {
        guard !Task.isCancelled, active, !denied else { return }
        clear()
        let id = UUID(), generation = epoch, parent = parentGeneration()
        request = id; isLoading = true
        defer {
            if request == id {
                request = nil; isLoading = false
                if Task.isCancelled || !active || parentGeneration() != parent { clear() }
            }
        }
        do {
            let response = try await repository.listSessions(organizationId: organizationId, branchId: branchId, limit: 20)
            guard current(id, generation, parent) else { return }
            guard response.sessions.count <= 20, Set(response.sessions.map(\.id)).count == response.sessions.count,
                  response.sessions.allSatisfy({ $0.isBoundCashRead(organizationId: organizationId, branchId: branchId) }) else {
                throw APIError.decodingFailed("El historial no corresponde a esta sucursal.")
            }
            storedSessions = response.sessions; publishedEpoch = generation; publishedParent = parent
        } catch {
            guard current(id, generation, parent) else { return }
            if !accessFailure(error), !(error is CancellationError) { storedError = "No se pudo verificar el historial. Actualiza para volver a consultar." }
        }
    }

    func clearSelection() {
        movementRequest = nil; isLoadingMovements = false; storedSelection = nil
        storedMovements = []; storedMovementsLoaded = false; storedMovementError = nil
    }
    func select(_ session: CashSession) async {
        guard !Task.isCancelled, hasAuthorizedRead, storedSessions.contains(session) else { return }
        clearSelection(); storedSelection = session
        await loadMovements()
    }
    func loadMovements() async {
        guard !Task.isCancelled, hasAuthorizedRead, let session = storedSelection, storedSessions.contains(session) else { return }
        let id = UUID(), generation = epoch, parent = parentGeneration()
        movementRequest = id; isLoadingMovements = true
        storedMovements = []; storedMovementsLoaded = false; storedMovementError = nil
        func isCurrent() -> Bool {
            !Task.isCancelled && hasAuthorizedRead && epoch == generation && parentGeneration() == parent &&
            movementRequest == id && storedSelection == session
        }
        defer {
            if movementRequest == id {
                movementRequest = nil; isLoadingMovements = false
                if !hasAuthorizedRead { clearSelection() }
            }
        }
        do {
            let response = try await repository.listMovements(organizationId: organizationId, cashSessionId: session.id, limit: 100)
            guard isCurrent() else { return }
            guard response.cashSessionId == nil || response.cashSessionId == session.id,
                  response.movements.count <= 100, Set(response.movements.map(\.id)).count == response.movements.count,
                  response.movements.allSatisfy({ $0.isBoundCashRead(organizationId: organizationId, branchId: branchId, sessionId: session.id) }) else {
                throw APIError.decodingFailed("Los movimientos no corresponden a la sesión seleccionada.")
            }
            storedMovements = response.movements; storedMovementsLoaded = true
        } catch {
            guard isCurrent() else { return }
            if !accessFailure(error), !(error is CancellationError) { storedMovementError = "No se pudieron verificar los movimientos. Vuelve a consultar." }
        }
    }
}
