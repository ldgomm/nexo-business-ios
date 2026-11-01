//
//  PaymentRegisterView.swift
//  Nexo Business
//
//  Created by José Ruiz on 16/6/26.
//
import SwiftUI

struct PaymentRegisterView: View {
    @State private var viewModel: PaymentRegisterViewModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    private let customersRepository: CustomersRepository
    private let onSaleUpdated: (BusinessSale) -> Void
    private let autoPrepareCashOnAppear: Bool
    @State private var showSubmitConfirmation = false
    @State private var submissionConfirmation: PaymentRegisterViewModel.SubmissionConfirmation?
    @State private var showsFollowUp = false
    @State private var followUp: PaymentFollowUp?
    @State private var followUpGeneration: UInt64?
    @State private var documentsContext: PaymentRegisterViewModel.SaleDocumentsContext?

    init(
        viewModel: PaymentRegisterViewModel,
        autoPrepareCashOnAppear: Bool = false,
        customersRepository: CustomersRepository = UnavailableCustomersRepository(),
        onSaleUpdated: @escaping (BusinessSale) -> Void = { _ in }
    ) {
        self._viewModel = State(initialValue: viewModel.makeNativePaymentModel())
        self.autoPrepareCashOnAppear = autoPrepareCashOnAppear
        self.customersRepository = customersRepository
        self.onSaleUpdated = onSaleUpdated
    }

    var body: some View {
        Form {
            if viewModel.isAccessDenied {
                Section("Acceso restringido") {
                    Label(BusinessReadAccessState.restrictedMessage, systemImage: "lock.fill")
                    Button("Actualizar venta y acceso") {
                        Task { await viewModel.load() }
                    }
                    .disabled(viewModel.isRefreshingSale || viewModel.isLoadingCash || viewModel.isSubmitting || viewModel.isIssuingElectronicDocument)
                }
                messagesSection
            } else if !viewModel.hasAuthorizedRead {
                Section(viewModel.hasPendingOperation ? "Operación en curso" : "Venta sin verificar") {
                    if viewModel.hasPendingOperation {
                        ProgressView("Esperando el resultado de la operación…")
                    } else if viewModel.isRefreshingSale {
                        ProgressView("Consultando venta…")
                    } else {
                        Label(viewModel.paymentReadMessage, systemImage: "arrow.clockwise")
                        Button("Actualizar venta") { Task { await viewModel.load() } }
                    }
                }
            } else {
                saleSection
                if viewModel.hasPendingOperation && !viewModel.isSubmitting && !viewModel.isIssuingElectronicDocument {
                    Section { ProgressView("Esperando el resultado de la operación anterior…") }
                }
    
                if !viewModel.saleNeedsCollection && !viewModel.hasCompletedSubmission {
                    collectionClosedSection
                    messagesSection
                } else if viewModel.canAccessPaymentScreen {
                    if !viewModel.hasCompletedSubmission {
                        methodSection
                            .disabled(viewModel.isSubmitting || viewModel.isIssuingElectronicDocument || viewModel.isRefreshingSale || viewModel.hasPendingOperation)
                        amountSection
                            .disabled(viewModel.isSubmitting || viewModel.isIssuingElectronicDocument || viewModel.isRefreshingSale || viewModel.hasPendingOperation)
                        cashSection
                        creditSection
                            .disabled(viewModel.isSubmitting || viewModel.isIssuingElectronicDocument || viewModel.isRefreshingSale || viewModel.hasPendingOperation)
                    }
    
                    resultSection
                    messagesSection
                    actionsSection
                } else {
                    accessDeniedSection
                    messagesSection
                }
            }
        }
        .nexoKeyboardDismissable()
        .navigationTitle(viewModel.hasCompletedSubmission ? "Cobro registrado" : "Confirmar cobro")
        .alert(submissionConfirmation?.title ?? "Confirmar cobro", isPresented: $showSubmitConfirmation) {
            if let confirmation = submissionConfirmation {
                if confirmation.mode == .credit {
                    Button(confirmation.buttonTitle) {
                        NexoKeyboard.dismiss()
                        Task { await viewModel.submit(confirmation) }
                    }
                } else {
                    Button(confirmation.buttonTitle, role: .destructive) {
                        NexoKeyboard.dismiss()
                        Task { await viewModel.submit(confirmation) }
                    }
                }
            }
            Button("Cancelar", role: .cancel) {
                viewModel.discardSubmissionConfirmation(submissionConfirmation)
                submissionConfirmation = nil
            }
        } message: {
            Text(submissionConfirmation?.message ?? "")
        }
        .task {
            await viewModel.prepareInitialLoadForPaymentScreen(
                autoPrepareCash: autoPrepareCashOnAppear
            )
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await viewModel.resume() } }
            else { viewModel.suspend() }
        }
        .onChange(of: viewModel.contextIsCurrent) { _, current in
            if !current { viewModel.invalidateContext() }
        }
        .onDisappear {
            if !showsFollowUp { viewModel.suspend() }
        }
        .onChange(of: showsFollowUp) { _, isPresented in
            guard !isPresented else { return }
            if let context = documentsContext {
                documentsContext = nil
                followUpGeneration = nil
                followUp = nil
                Task { await viewModel.finishSaleDocuments(context) }
                return
            }
            guard let generation = followUpGeneration else { return }
            let preserveCustomerDraft: Bool
            if case .customer(_)? = followUp { preserveCustomerDraft = true }
            else { preserveCustomerDraft = false }
            followUpGeneration = nil
            followUp = nil
            Task { await viewModel.finishFollowUp(generation: generation, preserveCustomerDraft: preserveCustomerDraft) }
        }
        .onChange(of: submissionConfirmationIsCurrent) { _, current in
            guard !current else { return }
            showSubmitConfirmation = false
            viewModel.discardSubmissionConfirmation(submissionConfirmation)
            submissionConfirmation = nil
        }
        .onChange(of: viewModel.hasAuthorizedRead) { _, current in
            guard !current else { return }
            showSubmitConfirmation = false
            viewModel.discardSubmissionConfirmation(submissionConfirmation)
            submissionConfirmation = nil
            if let context = documentsContext, viewModel.saleDocumentsContextIsCurrent(context) {
                NexoKeyboard.dismiss()
                return
            }
            documentsContext = nil
            followUpGeneration = nil
            showsFollowUp = false
            followUp = nil
            NexoKeyboard.dismiss()
        }
        .onChange(of: viewModel.accessGeneration) { _, _ in
            showSubmitConfirmation = false
            viewModel.discardSubmissionConfirmation(submissionConfirmation)
            submissionConfirmation = nil
            documentsContext = nil
            followUpGeneration = nil
            showsFollowUp = false
            followUp = nil
            NexoKeyboard.dismiss()
        }
        .navigationDestination(isPresented: $showsFollowUp) {
            followUpDestination
        }
        .onChange(of: viewModel.selectedMode) { _, _ in
            showSubmitConfirmation = false
            viewModel.discardSubmissionConfirmation(submissionConfirmation)
            submissionConfirmation = nil
            viewModel.resetResultMessages()
            Task { await viewModel.refreshForSelectedMode() }
        }
        .onChange(of: viewModel.sale) { _, sale in
            guard let sale, !viewModel.isAccessDenied, viewModel.shouldPropagateSaleUpdateToParent else { return }
            onSaleUpdated(sale)
        }
    }

    private var submissionConfirmationIsCurrent: Bool {
        guard let confirmation = submissionConfirmation else { return false }
        return viewModel.canSubmitConfirmation(confirmation)
    }

    private var saleSection: some View {
        Section("Venta") {
            if let sale = viewModel.sale {
                LabeledContent("Venta", value: sale.displayNumber)
                SaleStatusLabel(status: sale.status)
                LabeledContent("Estado de cobro", value: viewModel.salePaymentStatusText)
                LabeledContent("Comprobante", value: viewModel.saleDocumentStatusText)
                LabeledContent("Total", value: sale.totals.grandTotal.displayText)
            }
        }
    }

    private var collectionClosedSection: some View {
        Section("Cobro") {
            Label(viewModel.collectionClosedMessage, systemImage: "checkmark.seal")
                .font(.footnote)
                .foregroundStyle(.secondary)

            Button {
                NexoKeyboard.dismiss()
                Task { await viewModel.load() }
            } label: {
                Label("Actualizar caja", systemImage: "arrow.clockwise")
            }
            .disabled(viewModel.isLoadingCash)
        }
    }

    private var accessDeniedSection: some View {
        Section("Cobro no habilitado") {
            Label(viewModel.accessDeniedMessage, systemImage: "lock")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var methodSection: some View {
        Section("Método") {
            Picker("Método", selection: $viewModel.selectedMode) {
                ForEach(viewModel.availableModes) { mode in
                    Label(mode.title, systemImage: mode.systemImage)
                        .tag(mode)
                }
            }
            .pickerStyle(.inline)
        }
    }

    private var amountSection: some View {
        Section("Monto") {
            TextField("Monto", text: $viewModel.amount)
                .keyboardType(.decimalPad)

            if viewModel.selectedMode == .transfer || viewModel.selectedMode == .card {
                TextField("Referencia", text: $viewModel.reference)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()

                if let helpText = viewModel.referenceHelpText {
                    Text(helpText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            TextField("Nota opcional", text: $viewModel.note, axis: .vertical)
                .textInputAutocapitalization(.sentences)
        }
    }

    @ViewBuilder
    private var cashSection: some View {
        if viewModel.selectedMode == .cash {
            Section("Caja") {
                if viewModel.isLoadingCash {
                    ProgressView("Consultando caja…")
                } else if let message = viewModel.cashOutcomeReadMessage {
                    Label(message, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                        .foregroundStyle(.orange)
                } else if let session = viewModel.currentCashSession, session.isOpen {
                    Label("Caja abierta", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    LabeledContent("Estado", value: session.displayStatus)
                    if let expected = session.expectedAmount {
                        LabeledContent("Efectivo esperado", value: expected.displayText)
                    }
                    if let openedAt = session.openedAt {
                        LabeledContent("Abierta", value: openedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                    Text("Al confirmar este cobro, la caja se actualizará automáticamente. No registres este valor como ajuste manual.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Label("Necesitas una caja abierta para cobrar en efectivo.", systemImage: "lock")
                        .foregroundStyle(.red)
                }
            }
        }
    }

    @ViewBuilder
    private var creditSection: some View {
        if viewModel.selectedMode == .credit {
            Section("Cliente para crédito") {
                if let customer = viewModel.selectedCustomer {
                    CustomerRowView(customer: customer)

                    Button(role: .destructive) {
                        viewModel.clearCustomer()
                    } label: {
                        Label("Quitar cliente", systemImage: "xmark.circle")
                    }
                } else if !viewModel.customerId.isEmpty {
                    LabeledContent("Cliente", value: viewModel.creditCustomerDisplayText)
                    Text("Esta venta ya tiene un cliente identificado guardado.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Label("Selecciona un cliente identificado para dejar una cuenta por cobrar. Consumidor final no puede quedar fiado.", systemImage: "person.crop.circle.badge.questionmark")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Button {
                    presentFollowUp(.customer(viewModel.makeCustomerPickerViewModel(customersRepository: customersRepository)))
                } label: {
                    Label("Seleccionar cliente", systemImage: "person.text.rectangle")
                }

                Toggle("Agregar fecha de vencimiento", isOn: $viewModel.useDueDate)

                if viewModel.useDueDate {
                    DatePicker(
                        "Vence",
                        selection: $viewModel.dueDate,
                        displayedComponents: [.date]
                    )
                }

                Text("Para dejar fiado o crédito, la venta debe tener un cliente identificado. No lo dejes como consumidor final.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var resultSection: some View {
        if let payment = viewModel.paymentResult {
            Section("Cobro") {
                PaymentOutcomeMessageView(
                    message: "Cobro registrado correctamente.",
                    systemImage: "checkmark.seal.fill",
                    tint: .green
                )

                LabeledContent("Método", value: viewModel.paymentMethodDisplayName(payment.method))
                LabeledContent("Monto cobrado", value: money(payment.amount))

                if viewModel.registeredPaymentWasCash {
                    Divider()
                    PaymentOutcomeMessageView(
                        message: "Caja actualizada automáticamente.",
                        systemImage: "banknote.fill",
                        tint: .green
                    )

                    if let movement = viewModel.cashMovementResult {
                        LabeledContent("Monto en caja", value: movement.amount.displayText)
                    }
                    if let session = viewModel.currentCashSession, let expected = session.expectedAmount {
                        LabeledContent("Efectivo esperado", value: expected.displayText)
                    }

                    Text("El movimiento de caja ya fue creado por el sistema. No registres este cobro como ajuste manual.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }

        if let receivable = viewModel.receivableResult {
            Section("Cuenta por cobrar") {
                PaymentOutcomeMessageView(
                    message: "Cuenta por cobrar creada.",
                    systemImage: "person.crop.circle.badge.clock",
                    tint: .orange
                )

                LabeledContent("Monto", value: money(receivable.amount))
                if let balance = receivable.balance {
                    LabeledContent("Saldo", value: money(balance))
                }
            }
        }

        if let document = viewModel.electronicDocumentResult {
            Section("Factura electrónica") {
                PaymentOutcomeMessageView(
                    message: PaymentDocumentOutcomePresentation.title(for: document),
                    systemImage: PaymentDocumentOutcomePresentation.systemImage(for: document),
                    tint: PaymentDocumentOutcomePresentation.tint(for: document)
                )

                if let number = document.number, !number.isEmpty {
                    LabeledContent("Número", value: number)
                }
                if let authorizationNumber = document.authorizationNumber, !authorizationNumber.isEmpty {
                    LabeledContent("Autorización", value: authorizationNumber)
                }
                if let error = BusinessDocumentTextSanitizer.sanitizedMessage(document.lastErrorMessage) {
                    PaymentOutcomeMessageView(
                        message: error,
                        systemImage: "exclamationmark.triangle",
                        tint: .red
                    )
                } else if BusinessDocumentStatusPresentation.isAuthorized(document.effectiveStatus) {
                    Text("Disponible en Comprobantes para revisar RIDE, XML o compartir con el cliente.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var messagesSection: some View {
        if let message = viewModel.errorMessage {
            Section("Atención") {
                PaymentOutcomeMessageView(
                    message: message,
                    systemImage: "exclamationmark.triangle",
                    tint: .red
                )
            }
        }

        if let message = viewModel.infoMessage, !viewModel.hasCompletedSubmission {
            Section {
                PaymentOutcomeMessageView(
                    message: message,
                    systemImage: "info.circle",
                    tint: .secondary
                )
            }
        }
    }

    @ViewBuilder
    private var actionsSection: some View {
        if viewModel.hasCompletedSubmission {
            Section("Siguiente acción") {
                Button("Volver a la venta") {
                    NexoKeyboard.dismiss()
                    dismiss()
                }

                Button {
                    presentFollowUp(.cash(viewModel.makeCashDashboardViewModel()))
                } label: {
                    Label(viewModel.registeredPaymentWasCash ? "Ver caja o cerrar caja" : "Ver caja", systemImage: "banknote")
                }

                if viewModel.canOpenSaleDocuments {
                    Button {
                        presentSaleDocuments()
                    } label: {
                        Label("Ver comprobantes", systemImage: "doc.text.magnifyingglass")
                    }
                }

                Button {
                    NexoKeyboard.dismiss()
                    Task { await viewModel.load() }
                } label: {
                    Label("Actualizar venta y caja", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isLoadingCash)
            }
        } else {
            Section("Confirmación") {
                Button {
                    NexoKeyboard.dismiss()
                    guard let confirmation = viewModel.prepareSubmissionConfirmation() else { return }
                    submissionConfirmation = confirmation
                    showSubmitConfirmation = true
                } label: {
                    if viewModel.isSubmitting {
                        ProgressView()
                    } else if viewModel.selectedMode == .credit {
                        Label("Crear cuenta por cobrar", systemImage: "person.crop.circle.badge.clock")
                    } else {
                        Label("Confirmar cobro", systemImage: "checkmark.seal")
                    }
                }
                .disabled(viewModel.selectedMode == .credit ? !viewModel.canCreateReceivable : !viewModel.canSubmitPayment)

                if viewModel.selectedMode != .credit {
                    if viewModel.shouldShowPaymentAndIssueElectronicDocumentAction {
                        Button {
                            NexoKeyboard.dismiss()
                            guard let confirmation = viewModel.prepareSubmissionConfirmation(issueElectronicDocumentAfterPayment: true) else { return }
                            submissionConfirmation = confirmation
                            showSubmitConfirmation = true
                        } label: {
                            if viewModel.isSubmitting || viewModel.isIssuingElectronicDocument {
                                ProgressView()
                            } else {
                                Label("Confirmar cobro y emitir documento", systemImage: "doc.badge.plus")
                            }
                        }
                        .disabled(!viewModel.canSubmitPaymentAndIssueElectronicDocument)
                    }

                    if let reason = viewModel.electronicDocumentAfterPaymentBlockedReason {
                        PaymentOutcomeMessageView(
                            message: reason,
                            systemImage: "info.circle",
                            tint: .secondary
                        )

                        if let detail = viewModel.sale?.electronicInvoiceReadiness.detailedMessage {
                            Text(detail)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Button {
                    NexoKeyboard.dismiss()
                    Task { await viewModel.load() }
                } label: {
                    Label("Actualizar caja", systemImage: "arrow.clockwise")
                }
                .disabled(viewModel.isLoadingCash)
            }
        }
    }

    private func presentSaleDocuments() {
        guard !showsFollowUp, let model = viewModel.makeBusinessDocumentsViewModel(),
              let context = viewModel.activeSaleDocumentsContext else { return }
        documentsContext = context
        followUpGeneration = nil
        followUp = .documents(model)
        showsFollowUp = true
    }

    private func presentFollowUp(_ destination: PaymentFollowUp) {
        guard !showsFollowUp, viewModel.canPresentResult(from: viewModel.accessGeneration),
              !viewModel.isSubmitting, !viewModel.isIssuingElectronicDocument, !viewModel.hasPendingOperation else { return }
        followUpGeneration = viewModel.accessGeneration
        followUp = destination
        showsFollowUp = true
    }

    @ViewBuilder
    private var followUpDestination: some View {
        if case let .documents(model)? = followUp, let context = documentsContext,
           viewModel.saleDocumentsContextIsCurrent(context) {
            BusinessDocumentsRouteView(viewModel: model)
        } else if let generation = followUpGeneration, viewModel.canPresentResult(from: generation) {
            switch followUp {
            case let .customer(model):
                CustomerPickerView(viewModel: model, allowsFinalConsumer: false, onSelect: { customer in
                    viewModel.selectCustomer(customer, generation: generation)
                })
            case let .cash(model):
                CashDashboardRouteView(viewModel: model, refreshOnAppear: true)
            case .documents, nil:
                PaymentNavigationUnavailableView()
            }
        } else {
            PaymentNavigationUnavailableView()
        }
    }

    private func money(_ value: MoneyAmount) -> String {
        value.displayText
    }
}

private enum PaymentFollowUp {
    case customer(CustomerPickerViewModel)
    case cash(CashDashboardViewModel)
    case documents(BusinessDocumentsViewModel)
}

private struct PaymentOutcomeMessageView: View {
    let message: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .frame(width: 22)

            Text(message)
                .font(.footnote)
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private enum PaymentDocumentOutcomePresentation {
    static func title(for document: BusinessDocument) -> String {
        if BusinessDocumentStatusPresentation.isAuthorized(document.effectiveStatus) {
            return "Factura electrónica autorizada."
        }

        if BusinessDocumentStatusPresentation.isError(document.effectiveStatus) {
            return "Factura electrónica no autorizada."
        }

        return "Factura electrónica: \(BusinessDocumentStatusPresentation.displayName(document.effectiveStatus))."
    }

    static func systemImage(for document: BusinessDocument) -> String {
        if BusinessDocumentStatusPresentation.isAuthorized(document.effectiveStatus) {
            return "checkmark.seal.fill"
        }

        if BusinessDocumentStatusPresentation.isError(document.effectiveStatus) {
            return "exclamationmark.triangle.fill"
        }

        return BusinessDocumentStatusPresentation.systemImage(document.effectiveStatus)
    }

    static func tint(for document: BusinessDocument) -> Color {
        if BusinessDocumentStatusPresentation.isAuthorized(document.effectiveStatus) {
            return .green
        }

        if BusinessDocumentStatusPresentation.isError(document.effectiveStatus) {
            return .red
        }

        return .secondary
    }
}

#Preview {
    NavigationStack {
        PaymentRegisterView(
            viewModel: PaymentRegisterViewModel(
                organizationId: PreviewData.businessContext.organization.id,
                branchId: PreviewData.businessContext.branches[0].id,
                sale: PreviewData.confirmedSaleResponse.sale,
                effectivePermissions: PreviewData.businessContext.effectivePermissions,
                cashRepository: PreviewCashRepository(),
                paymentsRepository: PreviewPaymentsRepository(),
                receivablesRepository: PreviewReceivablesRepository()
            ),
            customersRepository: PreviewCustomersRepository()
        )
    }
}

/// A retired destination still explains how to leave; it never displays a blank page.
struct PaymentNavigationUnavailableView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.clockwise").font(.largeTitle)
            Text("Vuelve a consultar la venta").font(.headline)
            Text("Esta pantalla dejó de estar disponible. Regresa para consultar el estado actual.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Volver") { dismiss() }
                .buttonStyle(.borderedProminent)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Cobro")
    }
}
