//
//  DailyClosureViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 11/6/26.
//
import Foundation
import Observation

@MainActor
@Observable
class DailyClosureViewModel {
    private var readAccess = BusinessReadAccessState()
    var isAccessDenied: Bool { readAccess.isDenied || (nativeReadLifetime && !contextIsCurrent) }
    var accessGeneration: UInt64 { nativeReadLifetime ? nativeEpoch : readAccess.generation }
    private var nativeReadLifetime = false
    private var nativeEpoch: UInt64 = 0
    private var nativeRequest: UUID?
    private var nativePublishedEpoch: UInt64?
    private var nativeSuspended = false
    private var nativeInvalidated = false
    private let parentContextIsCurrent: () -> Bool
    private let parentSurfaceIsActive: () -> Bool

    func makeNativeDailyModel(
        isContextCurrent: @escaping () -> Bool = { true },
        isSurfaceActive: @escaping () -> Bool = { true }
    ) -> DailyClosureViewModel {
        let contextCheck = parentContextIsCurrent
        let surfaceCheck = parentSurfaceIsActive
        let model = DailyClosureViewModel(
            organizationId: organizationId, branchId: branchId, revisions: revisions,
            effectivePermissions: effectivePermissions, capabilities: capabilities,
            pendingRepository: pendingRepository, dailyReportRepository: dailyReportRepository,
            cashRepository: cashRepository, historyRepository: historyRepository, businessDate: businessDate,
            isContextCurrent: { contextCheck() && isContextCurrent() },
            isSurfaceActive: { surfaceCheck() && isSurfaceActive() }
        )
        model.nativeReadLifetime = true
        model.cashCommandSession.isEnabled = true
        return model
    }

    var contextIsCurrent: Bool {
        !nativeInvalidated && parentContextIsCurrent()
            && [organizationId, branchId].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var surfaceIsActive: Bool { parentSurfaceIsActive() }

    var hasAuthorizedRead: Bool {
        if !nativeReadLifetime { return !isAccessDenied && !isLoading }
        return contextIsCurrent && surfaceIsActive && !nativeSuspended && !readAccess.isDenied
            && nativeRequest == nil && nativePublishedEpoch == nativeEpoch
            && (!canViewCash || cashCommandSession.canWrite)
    }

    func canKeepChildContext(from generation: UInt64) -> Bool {
        guard nativeReadLifetime else { return canPresentResult(from: generation) }
        return !Task.isCancelled && generation == nativeEpoch && contextIsCurrent && surfaceIsActive
            && !nativeSuspended && !readAccess.isDenied && !isLoading
            && nativeRequest == nil && nativePublishedEpoch == nativeEpoch
    }

    private func dailyCashSnapshotIsCurrent(_ snapshot: SaleCommandOutcomeStore.Snapshot?) -> Bool {
        guard !cashCommandSession.allowsLegacyRecovery else { return true }
        guard let snapshot, !snapshot.isPending else { return false }
        return cashCommandSession.matches(snapshot)
    }

    var cashOutcomeReadMessage: String? {
        guard nativeReadLifetime, canViewCash, contextIsCurrent, surfaceIsActive,
              !nativeSuspended, !readAccess.isDenied else { return nil }
        if cashCommandSession.isBlocked {
            return "Hay una operación de caja sin verificar. Revisa su resultado antes de validar el día."
        }
        if nativePublishedEpoch != nil && !cashCommandSession.canWrite {
            return "La caja cambió desde la última consulta. Actualiza el día operativo."
        }
        return nil
    }

    func canPresentResult(from generation: UInt64) -> Bool {
        !Task.isCancelled && generation == accessGeneration && hasAuthorizedRead && !isLoading
    }

    func resume() async {
        guard nativeReadLifetime else { await load(); return }
        guard contextIsCurrent, surfaceIsActive else { return }
        nativeSuspended = false
        if !hasAuthorizedRead && nativeRequest == nil { await loadNativeDaily() }
    }

    func suspend() {
        guard nativeReadLifetime else { return }
        nativeSuspended = true
        retireNativeDaily()
    }

    func invalidateContext() {
        guard nativeReadLifetime else { return }
        nativeInvalidated = true
        retireNativeDaily()
    }

    func finishChild(generation: UInt64) async {
        guard nativeReadLifetime, canKeepChildContext(from: generation) else { return }
        retireNativeDaily()
        await resume()
    }

    private func retireNativeDaily() {
        cashCommandSession.invalidateRead()
        nativeEpoch &+= 1
        nativeRequest = nil
        nativePublishedEpoch = nil
        isLoading = false
        clearResults()
        storedReportState = .idle
        storedCashState = .idle
        errorMessage = nil
    }

    private func nativeQueryIsCurrent(_ request: UUID?, epoch: UInt64?) -> Bool {
        !nativeReadLifetime || (request != nil && nativeRequest == request && nativeEpoch == epoch
            && !Task.isCancelled && contextIsCurrent && surfaceIsActive && !nativeSuspended)
    }

    private func failNativeDaily() {
        retireNativeDaily()
        let message = "No se pudo verificar el día operativo. Actualiza para volver a consultar."
        storedReportState = .failed(message)
        storedCashState = .failed(message)
        errorMessage = message
    }

    private func loadNativeDaily(replacing: Bool = false) async {
        guard !Task.isCancelled, !nativeSuspended, surfaceIsActive else { return }
        guard contextIsCurrent else { invalidateContext(); return }
        guard canViewDailyClosure else { restrictAccess(); return }
        guard nativeRequest == nil || replacing else { return }
        retireNativeDaily()
        let request = UUID()
        let epoch = nativeEpoch
        nativeRequest = request
        isLoading = true
        defer {
            if nativeRequest == request {
                nativeRequest = nil
                isLoading = false
                if Task.isCancelled || !contextIsCurrent || !surfaceIsActive { retireNativeDaily() }
            }
        }
        await loadSnapshot(date: businessDate, dateGeneration: dateGeneration,
            accessGeneration: readAccess.generation, nativeRequest: request, nativeGeneration: epoch)
    }

    private func nativeSalesMatch(_ sales: [BusinessSale]) -> Bool {
        Set(sales.map(\.id)).count == sales.count && sales.allSatisfy {
            !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && $0.branchId == branchId && ($0.organizationId == nil || $0.organizationId == organizationId)
        }
    }

    private func nativeReceivablesMatch(_ rows: [ReceivableRecord]) -> Bool {
        Set(rows.map(\.id)).count == rows.count && rows.allSatisfy {
            !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.saleId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && ($0.branchId == nil || $0.branchId == branchId)
                && ($0.customerSnapshot?.id == nil || $0.customerSnapshot?.id == $0.customerId)
        }
    }

    private func nativeDocumentsMatch(_ rows: [BusinessDocument]) -> Bool {
        Set(rows.map(\.id)).count == rows.count && rows.allSatisfy {
            !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.saleId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && ($0.organizationId == nil || $0.organizationId == organizationId)
                && ($0.branchId == nil || $0.branchId == branchId)
        }
    }

    private func nativeTotalIsValid(_ total: Int?, count: Int) -> Bool {
        total == nil || total.map { $0 >= count } == true
    }

    private func nativeChildContext(saleId: String? = nil, receivable: ReceivableRecord? = nil) -> () -> Bool {
        let generation = accessGeneration
        let accepted = canPresentResult(from: generation)
            && (saleId == nil || pendingSales.contains { $0.id == saleId }
                || pendingDocuments.contains { $0.saleId == saleId })
            && (receivable == nil || storedPendingReceivables.contains { $0 == receivable })
        return { [weak self] in
            guard let self else { return false }
            guard self.nativeReadLifetime else { return true }
            return accepted && self.canKeepChildContext(from: generation)
        }
    }

    private func visibleDailyState<Value: Equatable>(_ state: AsyncViewState<Value>) -> AsyncViewState<Value> {
        guard nativeReadLifetime, !hasAuthorizedRead else { return state }
        if isAccessDenied { return .failed(BusinessReadAccessState.restrictedMessage) }
        if isLoading { return .loading }
        if case .failed = state { return state }
        return .idle
    }

    private var dateGeneration: UInt64 = 0
    private var storedHasCompleteSnapshot: Bool = false
    private(set) var hasCompleteSnapshot: Bool {
        get { nativeReadLifetime && !hasAuthorizedRead ? false : storedHasCompleteSnapshot }
        set { storedHasCompleteSnapshot = newValue }
    }
    private var storedReportState: AsyncViewState<BusinessDailyReport?> = .idle
    private(set) var reportState: AsyncViewState<BusinessDailyReport?> {
        get { visibleDailyState(storedReportState) }
        set { storedReportState = newValue }
    }
    private var storedCashState: AsyncViewState<CashSession?> = .idle
    private(set) var cashState: AsyncViewState<CashSession?> {
        get { visibleDailyState(storedCashState) }
        set { storedCashState = newValue }
    }
    private var storedPendingSales: [BusinessSale] = []
    private(set) var pendingSales: [BusinessSale] {
        get { nativeReadLifetime && !hasAuthorizedRead ? [] : storedPendingSales }
        set { storedPendingSales = newValue }
    }
    private var storedPendingReceivables: [ReceivableRecord] = []
    private(set) var pendingReceivables: [ReceivableRecord] {
        get { nativeReadLifetime && !hasAuthorizedRead ? [] : storedPendingReceivables }
        set { storedPendingReceivables = newValue }
    }
    private var storedPendingDocuments: [BusinessDocument] = []
    private(set) var pendingDocuments: [BusinessDocument] {
        get { nativeReadLifetime && !hasAuthorizedRead ? [] : storedPendingDocuments }
        set { storedPendingDocuments = newValue }
    }
    private var storedTodaySales: [BusinessSale] = []
    private(set) var todaySales: [BusinessSale] {
        get { nativeReadLifetime && !hasAuthorizedRead ? [] : storedTodaySales }
        set { storedTodaySales = newValue }
    }

    private(set) var isLoading = false
    private(set) var businessDate: Date
    var errorMessage: String?
    private var storedInfoMessage: String?
    var infoMessage: String? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedInfoMessage }
        set { storedInfoMessage = newValue }
    }

    let organizationId: String
    let branchId: String
    let revisions: BusinessRevisions
    let effectivePermissions: Set<String>
    let capabilities: BusinessCapabilities?

    private let pendingRepository: PendingOperationsRepository
    private let dailyReportRepository: BusinessDailyReportRepository
    private let cashRepository: CashRepository
    private let cashCommandSession: BusinessCashCommandSession
    private let historyRepository: SalesHistoryRepository?

    init(
        organizationId: String,
        branchId: String,
        revisions: BusinessRevisions,
        effectivePermissions: Set<String>,
        capabilities: BusinessCapabilities? = nil,
        pendingRepository: PendingOperationsRepository,
        dailyReportRepository: BusinessDailyReportRepository,
        cashRepository: CashRepository,
        historyRepository: SalesHistoryRepository? = nil,
        businessDate: Date = Date(),
        isContextCurrent: @escaping () -> Bool = { true },
        isSurfaceActive: @escaping () -> Bool = { true }
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.revisions = revisions
        self.effectivePermissions = effectivePermissions
        self.capabilities = capabilities
        self.pendingRepository = pendingRepository
        self.dailyReportRepository = dailyReportRepository
        self.cashRepository = cashRepository
        self.cashCommandSession = BusinessCashCommandSession(organizationId: organizationId, branchId: branchId, repository: cashRepository)
        self.historyRepository = historyRepository
        self.businessDate = businessDate
        self.parentContextIsCurrent = isContextCurrent
        self.parentSurfaceIsActive = isSurfaceActive
    }

    var selectedBusinessDateString: String {
        BusinessDayFormatter.string(from: businessDate)
    }

    var currentCashSession: CashSession? {
        if case let .loaded(session) = cashState {
            return session
        }
        return nil
    }

    var report: BusinessDailyReport? {
        if case let .loaded(report) = reportState {
            return report
        }
        return nil
    }

    var hasPendingWork: Bool {
        !pendingSales.isEmpty || !pendingReceivables.isEmpty || !pendingDocuments.isEmpty
    }

    var canViewDailyClosure: Bool {
        if let capabilities {
            return capabilities.reports.canViewToday ||
            capabilities.reports.canViewDashboard ||
            capabilities.reports.canViewSales ||
            capabilities.reports.canViewCash ||
            capabilities.reports.canViewDocuments ||
            capabilities.sales.canView ||
            capabilities.receivables.canView ||
            capabilities.documents.canView
        }

        return hasPermission(Self.dailyClosurePermissions)
    }

    var canAccessCash: Bool {
        !isAccessDenied && (canViewCash || canOpenCash || canCloseCashByCapability || canRegisterAnyCashMovement)
    }

    var canViewCash: Bool {
        capabilities?.cash.canViewCurrent ?? hasPermission(Self.cashViewCurrentPermissions)
    }

    var canOpenCash: Bool {
        !isAccessDenied && (capabilities?.cash.canOpen ?? hasPermission(Self.cashOpenPermissions))
    }

    var canCloseCash: Bool {
        !isAccessDenied && currentCashSession?.isOpen == true && canCloseCashByCapability
    }

    var cashCapabilities: CashCapabilities? {
        capabilities?.cash
    }

    func load() async {
        if nativeReadLifetime { await loadNativeDaily(); return }
        guard !isLoading else { return }
        guard !branchId.isEmpty else {
            restrictAccess()
            errorMessage = "Falta una sucursal operativa. Actualiza el contexto."
            return
        }
        guard canViewDailyClosure else {
            restrictAccess()
            errorMessage = "No tienes permiso para consultar pendientes y cierre diario."
            return
        }

        isLoading = true
        defer {
            isLoading = false
            if Task.isCancelled && !isAccessDenied {
                clearResults()
                reportState = .idle
                cashState = .idle
            }
        }
        while !Task.isCancelled {
            let selectedGeneration = dateGeneration
            await loadSnapshot(date: businessDate, dateGeneration: selectedGeneration, accessGeneration: accessGeneration)
            guard selectedGeneration != dateGeneration else { return }
        }
    }

    private func loadSnapshot(date: Date, dateGeneration queryGeneration: UInt64, accessGeneration generation: UInt64,
        nativeRequest request: UUID? = nil, nativeGeneration epoch: UInt64? = nil) async {
        let checksCash = nativeReadLifetime && canViewCash
        var cashBoundary: SaleCommandOutcomeStore.Snapshot?
        if checksCash {
            do { cashBoundary = try cashCommandSession.captureRead() }
            catch { failNativeDaily(); return }
        }
        func isCurrent() -> Bool {
            guard queryGeneration == dateGeneration, readAccess.isCurrent(generation), !Task.isCancelled,
                  nativeQueryIsCurrent(request, epoch: epoch) else { return false }
            guard !checksCash || dailyCashSnapshotIsCurrent(cashBoundary) else {
                failNativeDaily()
                errorMessage = "El estado de caja no está verificado. Revisa su operación y actualiza el día."
                return false
            }
            return true
        }
        var failures: [String] = []
        var allRowsKnown = historyRepository != nil
        func handle(_ error: Error, area: ErrorArea, label: String) -> Bool {
            guard isCurrent(), !recordAccessFailure(error) else { return false }
            if nativeReadLifetime { failNativeDaily(); return false }
            let message = (error as? APIError).map { humanMessage(for: $0, area: area) } ?? error.localizedDescription
            failures.append("\(label): \(message)")
            return true
        }

        guard isCurrent() else { return }
        errorMessage = nil
        infoMessage = nil
        hasCompleteSnapshot = false
        if !isAccessDenied {
            reportState = .loading
            cashState = canViewCash ? .loading : .loaded(nil)
        }
        var loadedReport: AsyncViewState<BusinessDailyReport?> = .idle
        var loadedCash: AsyncViewState<CashSession?> = .loaded(nil)
        var loadedTodaySales: [BusinessSale] = []
        var loadedSales: [BusinessSale] = []
        var loadedReceivables: [ReceivableRecord] = []
        var loadedDocuments: [BusinessDocument] = []

        do {
            let response = try await dailyReportRepository.dailyReport(
                organizationId: organizationId,
                branchId: branchId,
                businessDate: BusinessDayFormatter.string(from: date)
            )
            guard isCurrent() else { return }
            if nativeReadLifetime {
                guard response.report.businessDate == BusinessDayFormatter.string(from: date),
                    response.report.branchId == nil || response.report.branchId == branchId else {
                    failNativeDaily(); return
                }
            }
            loadedReport = .loaded(response.report)
        } catch {
            guard handle(error, area: .report, label: "Reporte") else { return }
            loadedReport = .failed((error as? APIError).map { humanMessage(for: $0, area: .report) } ?? error.localizedDescription)
        }

        if canViewCash {
            do {
                let response = try await cashRepository.current(organizationId: organizationId, branchId: branchId)
                guard isCurrent() else { return }
                if nativeReadLifetime, let session = response.session {
                    guard !session.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        session.branchId == branchId else { failNativeDaily(); return }
                }
                loadedCash = .loaded(response.session)
            } catch {
                guard handle(error, area: .cash, label: "Caja") else { return }
                loadedCash = .failed((error as? APIError).map { humanMessage(for: $0, area: .cash) } ?? error.localizedDescription)
            }
        }

        if let historyRepository {
            do {
                let response = try await historyRepository.searchSales(
                    organizationId: organizationId,
                    request: SalesHistorySearchRequest(branchId: branchId, query: nil, status: .all, date: date, limit: 100)
                )
                guard isCurrent() else { return }
                if nativeReadLifetime {
                    guard nativeSalesMatch(response.sales), nativeTotalIsValid(response.total, count: response.sales.count) else {
                        failNativeDaily(); return
                    }
                    allRowsKnown = allRowsKnown && response.hasMore != true
                        && (response.total == response.sales.count || response.hasMore == false && response.total == nil)
                }
                loadedTodaySales = response.sales
            } catch {
                guard handle(error, area: .sales, label: "Ventas del día") else { return }
            }
        }

        do {
            let response = try await pendingRepository.pendingSales(organizationId: organizationId, branchId: branchId, limit: 50)
            guard isCurrent() else { return }
            if nativeReadLifetime {
                guard nativeSalesMatch(response.sales), nativeTotalIsValid(response.total, count: response.sales.count) else {
                    failNativeDaily(); return
                }
                allRowsKnown = allRowsKnown && response.total == response.sales.count
            }
            loadedSales = response.sales.filter { !$0.hasRealReceivable }
        } catch {
            guard handle(error, area: .sales, label: "Ventas") else { return }
        }
        do {
            let response = try await pendingRepository.pendingReceivables(organizationId: organizationId, branchId: branchId, limit: 50)
            guard isCurrent() else { return }
            if nativeReadLifetime {
                guard nativeReceivablesMatch(response.receivables), nativeTotalIsValid(response.total, count: response.receivables.count) else {
                    failNativeDaily(); return
                }
                allRowsKnown = allRowsKnown && response.total == response.receivables.count
            }
            loadedReceivables = response.receivables
        } catch {
            guard handle(error, area: .receivables, label: "Cuentas por cobrar") else { return }
        }
        do {
            let response = try await pendingRepository.pendingDocuments(organizationId: organizationId, branchId: branchId, limit: 50)
            guard isCurrent() else { return }
            if nativeReadLifetime {
                guard nativeDocumentsMatch(response.documents), nativeTotalIsValid(response.total, count: response.documents.count) else {
                    failNativeDaily(); return
                }
                allRowsKnown = allRowsKnown && response.total == response.documents.count
            }
            loadedDocuments = response.documents
        } catch {
            guard handle(error, area: .documents, label: "Comprobantes") else { return }
        }

        guard isCurrent() else { return }
        // Recovery requires every requested read to succeed; partial results cannot lift a denial.
        if isAccessDenied && !failures.isEmpty {
            errorMessage = failures.joined(separator: "\n")
            return
        }
        guard !checksCash || cashCommandSession.acceptRead(cashBoundary) else { return }
        guard readAccess.acceptRead(generation) else { return }
        reportState = loadedReport
        cashState = loadedCash
        todaySales = loadedTodaySales
        pendingSales = loadedSales
        pendingReceivables = loadedReceivables
        pendingDocuments = loadedDocuments
        hasCompleteSnapshot = failures.isEmpty && (!nativeReadLifetime || allRowsKnown)
        if nativeReadLifetime { nativePublishedEpoch = epoch }
        if nativeReadLifetime && !allRowsKnown {
            infoMessage = "La consulta no confirma todos los resultados. Revisa los módulos de origen antes de dar el día por completo."
        } else if failures.isEmpty {
            infoMessage = (!loadedSales.isEmpty || !loadedReceivables.isEmpty || !loadedDocuments.isEmpty)
                ? "Tienes pendientes antes de cerrar el día."
                : "No hay pendientes operativos para el día."
        } else {
            errorMessage = failures.joined(separator: "\n")
        }
    }

    func refresh() async {
        if nativeReadLifetime { await loadNativeDaily(replacing: true); return }
        await load()
    }

    func updateBusinessDate(_ date: Date) {
        guard date != businessDate else { return }
        businessDate = date
        dateGeneration &+= 1
        if nativeReadLifetime { retireNativeDaily() }
        clearResults()
        reportState = isAccessDenied ? .failed(BusinessReadAccessState.restrictedMessage) : .idle
        cashState = isAccessDenied ? .failed(BusinessReadAccessState.restrictedMessage) : .idle
        errorMessage = isAccessDenied ? BusinessReadAccessState.restrictedMessage : nil
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard BusinessReadAccessState.isDenial(error) else { return false }
        restrictAccess()
        return true
    }

    private func restrictAccess() {
        if nativeReadLifetime { retireNativeDaily() }
        readAccess.deny()
        clearResults()
        reportState = .failed(BusinessReadAccessState.restrictedMessage)
        cashState = .failed(BusinessReadAccessState.restrictedMessage)
        errorMessage = BusinessReadAccessState.restrictedMessage
    }

    private func clearResults() {
        pendingSales = []
        pendingReceivables = []
        pendingDocuments = []
        todaySales = []
        infoMessage = nil
        hasCompleteSnapshot = false
    }

    private func childDenialHandler() -> (APIError) -> Void {
        let generation = accessGeneration
        let selectedGeneration = dateGeneration
        let accepted = canPresentResult(from: generation)
        return { [weak self] error in
            guard let self, self.accessGeneration == generation, self.dateGeneration == selectedGeneration,
                !self.nativeReadLifetime || (accepted && self.canKeepChildContext(from: generation)) else { return }
            self.recordAccessFailure(error)
        }
    }

    func makeCashDashboardViewModel(cashRepository: CashRepository) -> CashDashboardViewModel {
        CashDashboardViewModel(
            organizationId: organizationId,
            branchId: branchId,
            permissions: effectivePermissions,
            cashCapabilities: cashCapabilities,
            cashRepository: cashRepository,
            isContextCurrent: nativeChildContext(),
            onAccessDenied: childDenialHandler()
        )
    }

    func makeSaleDetailViewModel(
        saleId: String,
        initialSale: BusinessSale? = nil,
        salesRepository: SalesRepository
    ) -> SaleDetailViewModel {
        SaleDetailViewModel(
            organizationId: organizationId,
            saleId: saleId,
            revisions: revisions,
            initialSale: initialSale,
            effectivePermissions: effectivePermissions,
            salesRepository: salesRepository,
            readBranchId: nativeReadLifetime ? branchId : nil,
            isContextCurrent: nativeChildContext(saleId: saleId),
            onAccessDenied: childDenialHandler()
        )
    }

    func makeReceivableCollectionViewModel(
        receivable: ReceivableRecord,
        cashRepository: CashRepository,
        receivablesRepository: ReceivablesRepository
    ) -> ReceivableCollectionViewModel {
        ReceivableCollectionViewModel(
            organizationId: organizationId,
            branchId: branchId,
            receivable: receivable,
            effectivePermissions: effectivePermissions,
            cashRepository: cashRepository,
            receivablesRepository: receivablesRepository,
            isContextCurrent: nativeReadLifetime ? nativeChildContext(receivable: receivable) : nil,
            onAccessDenied: childDenialHandler()
        )
    }

    private var canCloseCashByCapability: Bool {
        capabilities?.cash.canClose ?? hasPermission(Self.cashClosePermissions)
    }

    private var canRegisterAnyCashMovement: Bool {
        if let cash = capabilities?.cash {
            return cash.canRegisterInflow || cash.canRegisterOutflow || cash.canAdjust
        }
        return hasPermission(Self.cashMovementPermissions)
    }

    private func hasPermission(_ permissions: [String]) -> Bool {
        effectivePermissions.contains("*") || permissions.contains { effectivePermissions.contains($0) }
    }

    private enum ErrorArea {
        case report
        case cash
        case sales
        case receivables
        case documents
    }

    private func humanMessage(for error: APIError, area: ErrorArea) -> String {
        if isMissingCashPermission(error) {
            switch area {
            case .cash:
                return "No tienes permiso para consultar caja."
            default:
                return "No tienes permiso para consultar esta información."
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

    private static let dailyClosurePermissions = [
        "business.reports.today",
        "reports.today",
        "business.reports.daily",
        "reports.daily",
        "business.sales.view",
        "sales.view",
        "business.receivables.view",
        "receivables.view",
        "business.documents.view",
        "documents.view"
    ]

    private static let cashViewCurrentPermissions = [
        "cash.view",
        "cash.session.view_current",
        "cash.view_current",
        "business.cash.view_current"
    ]

    private static let cashOpenPermissions = [
        "cash.open",
        "cash.session.open",
        "business.cash.open"
    ]

    private static let cashClosePermissions = [
        "cash.close",
        "cash.session.close",
        "business.cash.close"
    ]

    private static let cashMovementPermissions = [
        "cash.movements.register_inflow",
        "cash.movements.register_outflow",
        "cash.movements.adjust",
        "cash.register_inflow",
        "cash.register_outflow",
        "cash.adjust",
        "business.cash.register_inflow",
        "business.cash.register_outflow",
        "business.cash.adjust"
    ]
}

enum BusinessDayFormatter {
    static func string(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
