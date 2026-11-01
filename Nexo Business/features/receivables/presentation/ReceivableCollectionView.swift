//
//  ReceivableCollectionView.swift
//  Nexo Business
//
//  Created by José Ruiz on 2/6/26.
//
import SwiftUI
import Observation

struct ReceivableCollectionView: View {
    @State private var viewModel: ReceivableCollectionViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var customerGeneration: UInt64?
    private let customer360Dependencies: Customer360Dependencies?
    @State private var isShowingCustomer360 = false
    private let onCollected: (ReceivableRecord) -> Void

    init(
        viewModel: ReceivableCollectionViewModel,
        customer360Dependencies: Customer360Dependencies? = nil,
        isContextCurrent: @escaping () -> Bool = { true },
        onCollected: @escaping (ReceivableRecord) -> Void = { _ in }
    ) {
        _viewModel = State(initialValue: viewModel.makeNativeCollectionModel(isContextCurrent: isContextCurrent))
        self.customer360Dependencies = customer360Dependencies
        self.onCollected = onCollected
    }

    var body: some View {
        collectionForm
        .disabled(viewModel.hasPendingOperation)
        .nexoKeyboardDismissable()
        .navigationTitle(collectionTitle)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    NexoKeyboard.dismiss()
                    Task { await viewModel.load() }
                } label: {
                    if viewModel.isLoadingReceivable || viewModel.isLoadingCash { ProgressView() }
                    else { Image(systemName: "arrow.clockwise") }
                }
                .disabled(viewModel.isLoadingReceivable || viewModel.isLoadingCash || viewModel.hasPendingOperation)
                .accessibilityLabel("Actualizar acceso de la cuenta por cobrar")
            }
        }
        .navigationDestination(isPresented: $isShowingCustomer360) {
            customerDestination
        }
        .task { await viewModel.resume() }
        .onDisappear {
            if !isShowingCustomer360 { viewModel.suspend() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await viewModel.resume() } }
            else { viewModel.suspend() }
        }
        .onChange(of: viewModel.contextIsCurrent) { _, current in
            if !current { viewModel.invalidateContext() }
        }
        .onChange(of: viewModel.accessGeneration) { _, _ in
            customerGeneration = nil
            isShowingCustomer360 = false
            NexoKeyboard.dismiss()
        }
        .onChange(of: isShowingCustomer360) { _, presented in
            if !presented, let generation = customerGeneration {
                customerGeneration = nil
                Task { await viewModel.returnFromCustomer(generation: generation) }
            }
        }
        .onChange(of: viewModel.selectedMethod) { _, _ in
            Task { await viewModel.refreshForSelectedMethod() }
        }
        .onChange(of: viewModel.collectionResultId) { _, resultId in
            if let resultId, let updated = viewModel.verifiedCollectionResult(resultId) { onCollected(updated) }
        }
    }

    private var collectionTitle: String {
        if viewModel.isAccessDenied { return "Acceso restringido" }
        guard viewModel.hasAuthorizedRead else { return "Cuenta por cobrar" }
        if viewModel.currentReceivable?.isMissingCustomer == true { return "Revisar cuenta" }
        return viewModel.isSettled ? "Cuenta cobrada" : "Registrar abono"
    }

    @ViewBuilder
    private var customerDestination: some View {
        if let generation = customerGeneration,
           viewModel.canPresentResult(from: generation),
           let customer = viewModel.currentReceivable?.customer360Seed, let customer360Dependencies {
            Customer360RouteView(customer: customer, dependencies: customer360Dependencies,
                isContextCurrent: { viewModel.canPresentResult(from: generation) },
                onAccessDenied: { error in _ = viewModel.receiveChildDenial(error, generation: generation) })
                .id(generation)
        }
    }

    private var collectionForm: some View {
        Form {
            if viewModel.isAccessDenied {
                ContentUnavailableView(
                    "Acceso restringido",
                    systemImage: "lock.fill",
                    description: Text(BusinessReadAccessState.restrictedMessage)
                )
            }
            if !viewModel.isAccessDenied && !viewModel.hasAuthorizedRead {
                if viewModel.hasPendingOperation {
                    ProgressView("Esperando el resultado del abono…")
                } else if viewModel.isLoadingReceivable {
                    ProgressView("Verificando cuenta por cobrar…")
                } else {
                    ContentUnavailableView("Cuenta sin verificar", systemImage: "arrow.clockwise",
                        description: Text(viewModel.collectionOutcomeReadMessage ?? viewModel.cashOutcomeReadMessage ?? "Actualiza para consultar el saldo antes de registrar un abono."))
                }
            }
            if let receivable = viewModel.currentReceivable, !viewModel.isAccessDenied {
                Section("Cuenta por cobrar") {
                    LabeledContent("Cliente", value: receivable.displayCustomerName)
                    LabeledContent("Venta", value: receivable.displaySaleReference)
                    LabeledContent("Estado", value: ReceivableStatusPresentation.displayName(receivable.status))
                    LabeledContent("Monto", value: money(receivable.amount))
                    LabeledContent("Saldo", value: money(receivable.effectiveBalance))

                    if receivable.isMissingCustomer || !receivable.hasResolvableCustomerName {
                        Label("Revisar: falta el nombre del cliente. No registres abonos si no puedes confirmar la deuda.", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    } else if viewModel.isSettled {
                        Label("Cuenta cobrada. No hay saldo pendiente.", systemImage: "checkmark.circle.fill")
                            .font(.footnote)
                            .foregroundStyle(.green)
                    }
                }

                customer360Section(receivable)

                if !viewModel.isSettled && !receivable.isMissingCustomer {
                    Section("Abono") {
                    Picker("Método", selection: $viewModel.selectedMethod) {
                        ForEach([BusinessPaymentMethod.cash, .transfer, .card], id: \.self) { method in
                            Text(method.displayName).tag(method)
                        }
                    }

                    TextField("Monto", text: $viewModel.amount)
                        .keyboardType(.decimalPad)

                    if viewModel.selectedMethod != .cash {
                        TextField("Referencia", text: $viewModel.reference)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }

                        TextField("Nota opcional", text: $viewModel.note, axis: .vertical)
                            .textInputAutocapitalization(.sentences)
                    }
                }

                if !viewModel.isSettled && !receivable.isMissingCustomer && viewModel.selectedMethod == .cash {
                    Section("Caja") {
                        if viewModel.isLoadingCash {
                            ProgressView("Consultando caja…")
                        } else if let message = viewModel.cashOutcomeReadMessage {
                            Label(message, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                                .foregroundStyle(.orange)
                        } else if let session = viewModel.currentCashSession, session.isOpen {
                            Label("Caja abierta", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            LabeledContent("Sesión", value: session.id)
                        } else {
                            Label("Necesitas una caja abierta para abonos en efectivo.", systemImage: "lock")
                                .foregroundStyle(.red)
                        }
                    }
                }

                if let payment = viewModel.paymentResult {
                    Section("Abono registrado") {
                        LabeledContent("Pago", value: payment.id)
                        LabeledContent("Monto", value: money(payment.amount))
                        LabeledContent("Método", value: payment.method)
                    }
                }

                if let updated = viewModel.updatedReceivable {
                    Section("Estado actualizado") {
                        LabeledContent("Estado", value: ReceivableStatusPresentation.displayName(updated.status))
                        LabeledContent("Saldo", value: money(updated.effectiveBalance))
                        if updated.isSettled {
                            Label("Cuenta cobrada. No hay saldo pendiente.", systemImage: "checkmark.circle.fill")
                                .font(.footnote)
                                .foregroundStyle(.green)
                        }
                    }
                }

            }

            if let message = viewModel.errorMessage {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            if let message = viewModel.infoMessage {
                Section {
                    Label(message, systemImage: "checkmark.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let receivable = viewModel.currentReceivable, !viewModel.isAccessDenied, !receivable.isSettled && !receivable.isMissingCustomer {
                Section {
                    Button {
                        NexoKeyboard.dismiss()
                        guard let submission = viewModel.prepareCollection() else { return }
                        Task { await viewModel.collect(submission) }
                    } label: {
                        if viewModel.isSubmitting {
                            ProgressView()
                        } else {
                            Label(viewModel.primaryActionTitle, systemImage: "checkmark.seal")
                        }
                    }
                    .disabled(!viewModel.canCollect)
                }
            }
        }
    }

    @ViewBuilder
    private func customer360Section(_ receivable: ReceivableRecord) -> some View {
        if receivable.customer360Seed != nil,
           customer360Dependencies != nil {
            Section("Cliente") {
                Button {
                    let generation = viewModel.accessGeneration
                    guard viewModel.canPresentResult(from: generation) else { return }
                    customerGeneration = generation
                    isShowingCustomer360 = true
                } label: {
                    Customer360NavigationLabel(
                        title: "Ver cliente",
                        subtitle: "Ventas, deudas y comprobantes relacionados"
                    )
                }
                .disabled(!viewModel.canPresentResult(from: viewModel.accessGeneration))
            }
        } else if receivable.isMissingCustomer || !receivable.hasResolvableCustomerName {
            Section("Cliente") {
                Label("Cliente por revisar. Esta cuenta no abre ficha 360 hasta tener cliente real confirmado.", systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func money(_ value: MoneyAmount) -> String {
        value.displayText
    }
}

#Preview {
    NavigationStack {
        ReceivableCollectionView(
            viewModel: ReceivableCollectionViewModel(
                organizationId: PreviewData.businessContext.organization.id,
                branchId: PreviewData.businessContext.branches[0].id,
                receivable: PreviewData.receivableResponse.receivable,
                effectivePermissions: PreviewData.businessContext.effectivePermissions,
                cashRepository: PreviewCashRepository(),
                receivablesRepository: PreviewReceivablesRepository()
            )
        )
    }
}

// MARK: - Receivables list / customer debt history

enum ReceivablesListFilter: String, CaseIterable, Identifiable, Sendable {
    case active
    case all
    case settled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .active:
            return "Pendientes"
        case .all:
            return "Todas"
        case .settled:
            return "Cobradas"
        }
    }

    var queryValue: String? {
        switch self {
        case .active:
            return "open,partially_paid,partially_collected,overdue"
        case .all:
            return "open,partially_paid,partially_collected,overdue,paid,collected,closed,settled"
        case .settled:
            return "paid,collected,closed,settled"
        }
    }
}

@MainActor
@Observable
class ReceivablesListViewModel {
    private var readAccess = BusinessReadAccessState()
    var isAccessDenied: Bool { readAccess.isDenied || (nativeReadLifetime && !contextIsCurrent) }
    var accessGeneration: UInt64 { nativeReadLifetime ? nativeEpoch : readAccess.generation }
    private var storedReceivables: [ReceivableRecord] = []
    private(set) var receivables: [ReceivableRecord] {
        get { nativeReadLifetime && !hasAuthorizedRead ? [] : storedReceivables }
        set { storedReceivables = newValue }
    }
    private var storedTotal: Int?
    private(set) var total: Int? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedTotal }
        set { storedTotal = newValue }
    }
    private var storedHasMore: Bool?
    private(set) var hasMore: Bool? {
        get { nativeReadLifetime && !hasAuthorizedRead ? nil : storedHasMore }
        set { storedHasMore = newValue }
    }
    private(set) var isLoading = false
    var query = ""
    var selectedFilter: ReceivablesListFilter = .active {
        didSet {
            if nativeReadLifetime && oldValue != selectedFilter { retireNativeRead(clearQuery: false) }
        }
    }
    var errorMessage: String?
    var infoMessage: String?

    let organizationId: String
    let branchId: String
    let customerId: String?
    let title: String
    let effectivePermissions: Set<String>

    private let scopedReadBranchId: String?
    private let receivablesRepository: ReceivablesRepository
    private let customersRepository: CustomersRepository?
    private var lastLoadedAt: Date?

    init(
        organizationId: String,
        branchId: String,
        customerId: String? = nil,
        title: String = "Cuentas por cobrar",
        effectivePermissions: Set<String>,
        scopedReadBranchId: String? = nil,
        receivablesRepository: ReceivablesRepository,
        customersRepository: CustomersRepository? = nil
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        let normalizedCustomerId = customerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.customerId = normalizedCustomerId.isEmpty ? nil : normalizedCustomerId
        self.title = title
        self.effectivePermissions = effectivePermissions
        self.scopedReadBranchId = scopedReadBranchId
        self.receivablesRepository = receivablesRepository
        self.customersRepository = customersRepository
    }

    private var nativeReadLifetime = false
    private var nativeEpoch: UInt64 = 0
    private var nativeRequest: UUID?
    private var nativePublishedEpoch: UInt64?
    private var nativeSuspended = false
    private var nativeContextInvalidated = false
    private var nativeSelection: ReceivableRecord?
    private var nativeSelectionEpoch: UInt64?
    private var parentIsCurrent: () -> Bool = { true }
    private var parentIsActive: () -> Bool = { true }
    var surfaceIsActive: Bool { parentIsActive() }

    var contextIsCurrent: Bool { !nativeContextInvalidated && parentIsCurrent() }

    var hasAuthorizedRead: Bool {
        guard nativeReadLifetime else { return !isAccessDenied && lastLoadedAt != nil }
        return contextIsCurrent && surfaceIsActive && !nativeSuspended && !readAccess.isDenied && !isLoading
            && nativePublishedEpoch == nativeEpoch
    }

    var selectedReceivable: ReceivableRecord? {
        guard hasAuthorizedRead, nativeSelectionEpoch == nativeEpoch else { return nil }
        return nativeSelection
    }

    func makeNativeReceivablesModel(isContextCurrent: @escaping () -> Bool = { true },
                                    isSurfaceActive: @escaping () -> Bool = { true }) -> ReceivablesListViewModel {
        let model = ReceivablesListViewModel(organizationId: organizationId, branchId: branchId,
            customerId: customerId, title: title, effectivePermissions: effectivePermissions, scopedReadBranchId: scopedReadBranchId,
            receivablesRepository: receivablesRepository, customersRepository: customersRepository)
        model.nativeReadLifetime = true
        let parentContext = parentIsCurrent
        model.parentIsCurrent = { parentContext() && isContextCurrent() }
        let parentSurface = parentIsActive
        model.parentIsActive = { parentSurface() && isSurfaceActive() }
        model.selectedFilter = selectedFilter
        return model
    }

    func resume() async {
        guard nativeReadLifetime else { await loadIfNeeded(); return }
        guard !Task.isCancelled, !nativeContextInvalidated else { return }
        guard contextIsCurrent else { invalidateContext(); return }
        guard surfaceIsActive else { suspend(); return }
        nativeSuspended = false
        if !hasAuthorizedRead && !isLoading { await loadNativeReceivables() }
    }

    func suspend() {
        guard nativeReadLifetime else { return }
        nativeSuspended = true
        retireNativeRead(clearQuery: true)
    }

    func invalidateContext() {
        guard nativeReadLifetime else { return }
        nativeContextInvalidated = true
        suspend()
    }

    @discardableResult
    func select(_ receivable: ReceivableRecord) -> Bool {
        guard nativeReadLifetime, !Task.isCancelled, nativeSelection == nil,
              canCollect(receivable), visibleReceivables.contains(receivable) else { return false }
        nativeSelection = receivable
        nativeSelectionEpoch = nativeEpoch
        return true
    }

    func canPresentSelection(generation: UInt64) -> Bool {
        guard !Task.isCancelled, hasAuthorizedRead, generation == nativeEpoch,
              nativeSelectionEpoch == generation, let selected = nativeSelection else { return false }
        return receivables.contains(selected)
    }

    @discardableResult
    func finishSelection() -> Bool {
        guard nativeReadLifetime, nativeSelection != nil else { return false }
        retireNativeRead(clearQuery: false)
        return true
    }

    private func retireNativeRead(clearQuery: Bool) {
        nativeEpoch &+= 1
        nativeRequest = nil
        nativePublishedEpoch = nil
        nativeSelection = nil
        nativeSelectionEpoch = nil
        isLoading = false
        storedReceivables = []
        storedTotal = nil
        storedHasMore = nil
        lastLoadedAt = nil
        infoMessage = nil
        errorMessage = nil
        if clearQuery { query = "" }
    }

    private func acceptsListGeneration(_ generation: UInt64) -> Bool {
        guard nativeReadLifetime else { return readAccess.isCurrent(generation) }
        return !Task.isCancelled && contextIsCurrent && surfaceIsActive && !nativeSuspended && generation == nativeEpoch
    }

    private func nativeRequestIsCurrent(_ request: UUID, generation: UInt64) -> Bool {
        nativeRequest == request && acceptsListGeneration(generation)
    }

    private enum NativeListError: Error { case identity }

    private func nativeRecordMatches(_ record: ReceivableRecord) -> Bool {
        guard !record.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !record.saleId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if let branch = record.branchId, branch != branchId { return false }
        if let customerId, record.customerId != customerId { return false }
        if let snapshotId = record.customerSnapshot?.id, snapshotId != record.customerId { return false }
        return true
    }

    private func loadNativeReceivables() async {
        guard !Task.isCancelled, !nativeSuspended, !nativeContextInvalidated else { return }
        guard contextIsCurrent else { invalidateContext(); return }
        guard surfaceIsActive else { suspend(); return }
        retireNativeRead(clearQuery: false)
        guard canView else {
            restrictAccess()
            errorMessage = "No tienes permiso para consultar cuentas por cobrar."
            return
        }
        guard !organizationId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !branchId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Falta el contexto para consultar las cuentas. Actualiza antes de continuar."
            return
        }
        let request = UUID()
        let generation = nativeEpoch
        let access = readAccess.generation
        let status = selectedFilter.queryValue
        nativeRequest = request
        isLoading = true
        defer {
            if nativeRequest == request { nativeRequest = nil; isLoading = false }
        }
        do {
            let response: ReceivablesListResponse
            if let scoped = receivablesRepository as? ReceivablesScopedReadRepository {
                response = try await scoped.listScoped(organizationId: organizationId, branchId: branchId,
                    customerId: customerId, status: status, limit: 100)
                guard response.isBoundReceivablesRead(organizationId: organizationId, branchId: branchId,
                    customerId: customerId, status: status, limit: 100) else { throw NativeListError.identity }
            } else {
                // Legacy command/test repositories cannot use a scoped navigation hint.
                guard scopedReadBranchId == nil else { throw NativeListError.identity }
                response = try await receivablesRepository.list(organizationId: organizationId,
                    customerId: customerId, status: status, limit: 100)
            }
            guard nativeRequestIsCurrent(request, generation: generation) else { return }
            guard response.receivables.allSatisfy(nativeRecordMatches),
                  Set(response.receivables.map(\.id)).count == response.receivables.count else {
                throw NativeListError.identity
            }
            let records = try await enrichCustomerNamesIfNeeded(response.receivables, generation: generation)
            guard nativeRequestIsCurrent(request, generation: generation), readAccess.acceptRead(access) else { return }
            storedReceivables = records.sorted(by: sortReceivables)
            storedTotal = response.total
            storedHasMore = response.hasMore
            lastLoadedAt = Date()
            infoMessage = records.isEmpty ? "No hay cuentas por cobrar con este filtro." : nil
            nativePublishedEpoch = generation
        } catch {
            guard nativeRequestIsCurrent(request, generation: generation) else { return }
            if !recordAccessFailure(error), !(error is CancellationError) {
                errorMessage = "No se pudieron verificar las cuentas por cobrar. Actualiza para volver a consultar."
            }
        }
    }

    private func applyNativeCollectionUpdate(_ updated: ReceivableRecord, generation: UInt64?) -> Bool {
        guard let generation, canPresentSelection(generation: generation),
              let original = nativeSelection, updated.id == original.id,
              updated.saleId == original.saleId, updated.customerId == original.customerId,
              updated.branchId == original.branchId, nativeRecordMatches(updated),
              let index = storedReceivables.firstIndex(where: { $0.id == original.id }) else { return false }
        storedReceivables[index] = updated
        nativeSelection = updated
        return true
    }

    private var hasScopedRead: Bool {
        contextIsCurrent && scopedReadBranchId == branchId && ReceivablesReadContract.identifier(branchId)
            && receivablesRepository is ReceivablesScopedReadRepository
    }

    var canView: Bool {
        hasScopedRead || hasPermission([
            "business.receivables.view",
            "receivables.view",
            "business.receivables.collect",
            "receivables.collect",
            "business.receivables.create",
            "receivables.create"
        ])
    }

    var canCollect: Bool {
        (!nativeReadLifetime || hasAuthorizedRead) && !isAccessDenied && hasPermission([
            "business.receivables.collect",
            "receivables.collect",
            "business.payments.collect",
            "payments.collect"
        ])
    }

    func canCollect(_ receivable: ReceivableRecord) -> Bool {
        canCollect && !receivable.isSettled && !receivable.isMissingCustomer
            && (!nativeReadLifetime || receivables.contains(receivable))
    }

    private var canResolveCustomerNames: Bool {
        hasPermission([
            "business.customers.view",
            "customers.view",
            "business.customers.create",
            "customers.create"
        ])
    }

    var visibleReceivables: [ReceivableRecord] {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedQuery.isEmpty else { return receivables }

        return receivables.filter { receivable in
            [
                receivable.id,
                receivable.saleId,
                receivable.displaySaleReference,
                receivable.customerId ?? "",
                receivable.customerName ?? "",
                receivable.customerSnapshot?.displayName ?? "",
                receivable.displayCustomerName,
                receivable.status,
                receivable.amount.amount,
                receivable.effectiveBalance.amount
            ]
                .joined(separator: " ")
                .lowercased()
                .contains(normalizedQuery)
        }
    }

    var activeSummaryText: String {
        if isAccessDenied { return "Acceso restringido" }
        if nativeReadLifetime && !hasAuthorizedRead { return "Sin verificar" }
        let count = visibleReceivables.count
        let suffix = count == 1 ? "cuenta" : "cuentas"
        if let total {
            return "\(count) de \(total) \(suffix)"
        }
        return "\(count) \(suffix)"
    }

    func loadIfNeeded() async {
        if nativeReadLifetime { await resume(); return }
        if let lastLoadedAt, Date().timeIntervalSince(lastLoadedAt) < 8, !receivables.isEmpty {
            return
        }
        await load(force: false)
    }

    func refresh() async {
        if nativeReadLifetime { await loadNativeReceivables(); return }
        await load(force: true)
    }

    @discardableResult
    func applyCollectionUpdate(_ updated: ReceivableRecord, generation: UInt64? = nil) -> Bool {
        if nativeReadLifetime { return applyNativeCollectionUpdate(updated, generation: generation) }
        guard readAccess.acceptsUpdate(generation) else { return false }
        if let index = receivables.firstIndex(where: { $0.id == updated.id }) {
            receivables[index] = updated
        } else {
            receivables.insert(updated, at: 0)
        }
        return true
    }

    func makeCollectionViewModel(
        for receivable: ReceivableRecord,
        cashRepository: CashRepository
    ) -> ReceivableCollectionViewModel {
        let generation = accessGeneration
        let parentCheck: (() -> Bool)?
        if nativeReadLifetime {
            parentCheck = { [weak self] in
                guard let self, self.canPresentSelection(generation: generation),
                      let selected = self.selectedReceivable else { return false }
                return selected.id == receivable.id && selected.saleId == receivable.saleId
                    && selected.customerId == receivable.customerId && selected.branchId == receivable.branchId
            }
        } else {
            parentCheck = nil
        }
        return ReceivableCollectionViewModel(
            organizationId: organizationId,
            branchId: branchId,
            receivable: receivable,
            effectivePermissions: effectivePermissions,
            cashRepository: cashRepository,
            receivablesRepository: receivablesRepository,
            isContextCurrent: parentCheck,
            onAccessDenied: { [weak self] error in
                guard let self, self.accessGeneration == generation else { return }
                self.recordAccessFailure(error)
            }
        )
    }

    private func load(force: Bool) async {
        guard canView else {
            restrictAccess()
            errorMessage = "No tienes permiso para consultar cuentas por cobrar."
            return
        }

        guard !isLoading else { return }

        isLoading = true
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer {
            isLoading = false
        }

        do {
            let response = try await receivablesRepository.list(
                organizationId: organizationId,
                customerId: customerId,
                status: selectedFilter.queryValue,
                limit: 100
            )

            guard readAccess.isCurrent(generation) else { return }
            let enrichedReceivables = try await enrichCustomerNamesIfNeeded(response.receivables, generation: generation)
            guard readAccess.acceptRead(generation) else { return }
            lastLoadedAt = Date()
            receivables = enrichedReceivables.sorted(by: sortReceivables)
            total = response.total
            hasMore = response.hasMore
            infoMessage = receivables.isEmpty ? "No hay cuentas por cobrar con este filtro." : nil
        } catch {
            guard readAccess.isCurrent(generation) else { return }
            if !recordAccessFailure(error) {
                errorMessage = (error as? APIError)?.userMessage ?? error.localizedDescription
            }
        }
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard BusinessReadAccessState.isDenial(error) else { return false }
        restrictAccess()
        return true
    }

    private func restrictAccess() {
        if nativeReadLifetime { retireNativeRead(clearQuery: true) }
        readAccess.deny()
        receivables = []
        total = nil
        hasMore = nil
        query = ""
        lastLoadedAt = nil
        infoMessage = nil
        errorMessage = BusinessReadAccessState.restrictedMessage
    }

    private func enrichCustomerNamesIfNeeded(_ records: [ReceivableRecord], generation: UInt64) async throws -> [ReceivableRecord] {
        guard canResolveCustomerNames, let customersRepository else { return records }

        var customerNameCache: [String: String] = [:]
        var enrichedRecords: [ReceivableRecord] = []
        enrichedRecords.reserveCapacity(records.count)

        for record in records {
            guard acceptsListGeneration(generation) else { throw CancellationError() }
            if record.hasResolvableCustomerName || record.isMissingCustomer {
                enrichedRecords.append(record)
                continue
            }

            guard let customerId = record.customerId?.trimmingCharacters(in: .whitespacesAndNewlines), !customerId.isEmpty else {
                enrichedRecords.append(record)
                continue
            }

            if let cachedName = customerNameCache[customerId] {
                enrichedRecords.append(record.withCustomerName(cachedName))
                continue
            }

            do {
                let response = try await customersRepository.search(
                    organizationId: organizationId,
                    query: customerId,
                    limit: 5
                )

                guard acceptsListGeneration(generation) else { throw CancellationError() }
                let matches = response.customers.filter { $0.id == customerId }
                if nativeReadLifetime && matches.count > 1 { throw NativeListError.identity }
                let match = nativeReadLifetime ? matches.first : (matches.first ?? response.customers.first)
                if let matchedCustomer = match {
                    customerNameCache[customerId] = matchedCustomer.displayName
                    enrichedRecords.append(record.withCustomerName(matchedCustomer.displayName))
                } else {
                    enrichedRecords.append(record)
                }
            } catch {
                if nativeReadLifetime && (error is CancellationError || error is NativeListError || Task.isCancelled) { throw error }
                if BusinessReadAccessState.isDenial(error) { throw error }
                enrichedRecords.append(record)
            }
        }

        return enrichedRecords
    }

    private func sortReceivables(_ lhs: ReceivableRecord, _ rhs: ReceivableRecord) -> Bool {
        if lhs.isSettled != rhs.isSettled { return !lhs.isSettled }

        switch (lhs.dueDate, rhs.dueDate) {
        case let (lhs?, rhs?):
            return lhs < rhs
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            return (lhs.createdAt ?? .distantPast) > (rhs.createdAt ?? .distantPast)
        }
    }

    private func hasPermission(_ candidates: [String]) -> Bool {
        effectivePermissions.contains("*") || candidates.contains { effectivePermissions.contains($0) }
    }
}

struct ReceivablesListView: View {
    @State private var viewModel: ReceivablesListViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsCollection = false
    private let cashRepository: CashRepository
    private let receivablesRepository: ReceivablesRepository
    private let revisions: BusinessRevisions?
    private let salesHistoryRepository: SalesHistoryRepository?
    private let salesRepository: SalesRepository?
    private let paymentsRepository: PaymentsRepository?
    private let documentsRepository: BusinessDocumentsRepository?
    private let customersRepository: CustomersRepository?

    init(
        viewModel: ReceivablesListViewModel,
        cashRepository: CashRepository,
        receivablesRepository: ReceivablesRepository,
        revisions: BusinessRevisions? = nil,
        salesHistoryRepository: SalesHistoryRepository? = nil,
        salesRepository: SalesRepository? = nil,
        paymentsRepository: PaymentsRepository? = nil,
        documentsRepository: BusinessDocumentsRepository? = nil,
        customersRepository: CustomersRepository? = nil,
        isContextCurrent: @escaping () -> Bool = { true },
        isSurfaceActive: @escaping () -> Bool = { true }
    ) {
        _viewModel = State(initialValue: viewModel.makeNativeReceivablesModel(isContextCurrent: isContextCurrent, isSurfaceActive: isSurfaceActive))
        self.cashRepository = cashRepository
        self.receivablesRepository = receivablesRepository
        self.revisions = revisions
        self.salesHistoryRepository = salesHistoryRepository
        self.salesRepository = salesRepository
        self.paymentsRepository = paymentsRepository
        self.documentsRepository = documentsRepository
        self.customersRepository = customersRepository
    }

    var body: some View {
        Form {
            filtersSection
            summarySection
            receivablesSection
            messagesSection
        }
        .nexoKeyboardDismissable()
        .navigationTitle(viewModel.hasAuthorizedRead ? viewModel.title : "Cuentas por cobrar")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    NexoKeyboard.dismiss()
                    Task { await viewModel.refresh() }
                } label: {
                    if viewModel.isLoading {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(viewModel.isLoading)
            }
        }
        .navigationDestination(isPresented: $showsCollection) {
            collectionDestination
        }
        .task { await viewModel.resume() }
        .onDisappear {
            if !showsCollection { viewModel.suspend() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await viewModel.resume() }
            } else {
                viewModel.suspend()
            }
        }
        .onChange(of: viewModel.surfaceIsActive) { _, active in
            if active { Task { await viewModel.resume() } } else { viewModel.suspend() }
        }
        .onChange(of: viewModel.contextIsCurrent) { _, current in
            if !current { viewModel.invalidateContext() }
        }
        .onChange(of: viewModel.accessGeneration) { _, _ in
            showsCollection = false
            NexoKeyboard.dismiss()
        }
        .onChange(of: showsCollection) { _, presented in
            if !presented, viewModel.finishSelection() {
                Task { await viewModel.resume() }
            }
        }
        .refreshable { await viewModel.refresh() }
        .onChange(of: viewModel.selectedFilter) { _, _ in
            Task { await viewModel.refresh() }
        }
    }

    private var filtersSection: some View {
        Section("Filtros") {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Cliente, venta o saldo", text: $viewModel.query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { NexoKeyboard.dismiss() }

                if !viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        viewModel.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Limpiar búsqueda")
                }
            }

            Picker("Estado", selection: $viewModel.selectedFilter) {
                ForEach(ReceivablesListFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var summarySection: some View {
        Section("Resumen") {
            LabeledContent("Resultado", value: viewModel.activeSummaryText)
            if viewModel.hasMore == true {
                Label("Se muestran hasta 100 cuentas del estado elegido. La búsqueda filtra las cuentas cargadas; cambia el estado o abre la cartera de un cliente para acotar la consulta.", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var receivablesSection: some View {
        Section("Cuentas") {
            if viewModel.isAccessDenied {
                ContentUnavailableView(
                    "Acceso restringido",
                    systemImage: "lock.fill",
                    description: Text(BusinessReadAccessState.restrictedMessage)
                )
            } else if !viewModel.hasAuthorizedRead {
                if viewModel.isLoading {
                    ProgressView("Cargando cuentas por cobrar…")
                } else {
                    ContentUnavailableView("Cuentas sin verificar", systemImage: "arrow.clockwise",
                        description: Text("Actualiza para consultar las cuentas disponibles."))
                }
            } else if viewModel.visibleReceivables.isEmpty {
                ContentUnavailableView(
                    "Sin cuentas por cobrar",
                    systemImage: "person.crop.circle.badge.clock",
                    description: Text("Cuando una venta quede fiada con cliente identificado aparecerá aquí.")
                )
            } else {
                ForEach(viewModel.visibleReceivables) { receivable in
                    if viewModel.canCollect(receivable) {
                        Button {
                            if viewModel.select(receivable) { showsCollection = true }
                        } label: {
                            ReceivableListRow(receivable: receivable, showsAccessory: true)
                        }
                        .buttonStyle(.plain)
                    } else {
                        ReceivableListRow(receivable: receivable, showsAccessory: false)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var collectionDestination: some View {
        if let selected = viewModel.selectedReceivable,
           viewModel.canPresentSelection(generation: viewModel.accessGeneration) {
            ReceivablesListCollectionDestination(owner: viewModel, receivable: selected,
                generation: viewModel.accessGeneration, cashRepository: cashRepository,
                customer360Dependencies: customer360Dependencies(for: selected))
                .id(viewModel.accessGeneration)
        }
    }

    private func customer360Dependencies(for receivable: ReceivableRecord) -> Customer360Dependencies? {
        guard receivable.customer360Seed != nil else { return nil }
        guard let revisions,
              let salesHistoryRepository,
              let salesRepository,
              let paymentsRepository,
              let documentsRepository else {
            return nil
        }

        return Customer360Dependencies(
            organizationId: viewModel.organizationId,
            branchId: viewModel.branchId,
            revisions: revisions,
            effectivePermissions: viewModel.effectivePermissions,
            salesHistoryRepository: salesHistoryRepository,
            salesRepository: salesRepository,
            cashRepository: cashRepository,
            paymentsRepository: paymentsRepository,
            receivablesRepository: receivablesRepository,
            documentsRepository: documentsRepository,
            customersRepository: customersRepository
        )
    }

    @ViewBuilder
    private var messagesSection: some View {
        if let message = viewModel.errorMessage {
            Section {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }

        if let message = viewModel.infoMessage {
            Section {
                Label(message, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ReceivablesListCollectionDestination: View {
    let owner: ReceivablesListViewModel
    let generation: UInt64
    let customer360Dependencies: Customer360Dependencies?
    @State private var model: ReceivableCollectionViewModel

    init(owner: ReceivablesListViewModel, receivable: ReceivableRecord, generation: UInt64,
         cashRepository: CashRepository, customer360Dependencies: Customer360Dependencies?) {
        self.owner = owner
        self.generation = generation
        self.customer360Dependencies = customer360Dependencies
        _model = State(initialValue: owner.makeCollectionViewModel(for: receivable, cashRepository: cashRepository))
    }

    var body: some View {
        Group {
            if owner.canPresentSelection(generation: generation) {
                ReceivableCollectionView(viewModel: model, customer360Dependencies: customer360Dependencies,
                    onCollected: { updated in _ = owner.applyCollectionUpdate(updated, generation: generation) })
            } else {
                ContentUnavailableView("Cuenta sin verificar", systemImage: "lock.fill",
                    description: Text("Vuelve a la lista y actualiza las cuentas."))
            }
        }
    }
}

private struct ReceivableListRow: View {
    let receivable: ReceivableRecord
    let showsAccessory: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: receivable.isSettled ? "checkmark.circle.fill" : "person.crop.circle.badge.clock")
                    .foregroundStyle(receivable.isSettled ? .green : .orange)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 4) {
                    Text(receivable.displayCustomerName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text(receivable.displaySaleReference)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if receivable.isMissingCustomer || !receivable.hasResolvableCustomerName {
                        Text("Revisar cliente antes de abonar")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                    }
                }

                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: 4) {
                    Text(receivable.effectiveBalance.displayText)
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()

                    Text(ReceivableStatusPresentation.displayName(receivable.status))
                        .font(.caption)
                        .foregroundStyle(receivable.isSettled ? .green : .orange)
                }

                if showsAccessory {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 5)
                }
            }

            if let dueDate = receivable.dueDate {
                Label("Vence \(ReceivableDisplayFormatters.dateOnly.string(from: dueDate))", systemImage: "calendar")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let createdAt = receivable.createdAt {
                Label("Creada \(ReceivableDisplayFormatters.dateAndTime.string(from: createdAt))", systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private enum ReceivableDisplayFormatters {
    static let dateOnly: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_EC")
        formatter.dateFormat = "d MMM yyyy"
        return formatter
    }()

    static let dateAndTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "es_EC")
        formatter.dateFormat = "d MMM yyyy, HH:mm"
        return formatter
    }()
}

#Preview("Cuentas por cobrar") {
    NavigationStack {
        ReceivablesListView(
            viewModel: ReceivablesListViewModel(
                organizationId: PreviewData.businessContext.organization.id,
                branchId: PreviewData.businessContext.branches[0].id,
                effectivePermissions: PreviewData.businessContext.effectivePermissions,
                receivablesRepository: PreviewReceivablesRepository()
            ),
            cashRepository: PreviewCashRepository(),
            receivablesRepository: PreviewReceivablesRepository(),
            revisions: PreviewData.businessContext.revisions,
            salesHistoryRepository: PreviewSalesHistoryRepository(),
            salesRepository: PreviewSalesRepository(),
            paymentsRepository: PreviewPaymentsRepository(),
            documentsRepository: PreviewBusinessDocumentsRepository(),
            customersRepository: PreviewCustomersRepository()
        )
    }
}
