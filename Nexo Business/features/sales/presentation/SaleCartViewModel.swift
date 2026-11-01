//
//  SaleCartViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 16/6/26.
//
import Foundation
import Observation

enum SaleLineTaxTreatmentOption: String, CaseIterable, Identifiable, Sendable {
    case operationalNoTax
    case ivaCurrent
    case ivaTourism8
    case ivaZero
    case notSubject
    case exempt

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .operationalNoTax:
            return "Solo registro"
        case .ivaCurrent:
            return "IVA vigente"
        case .ivaTourism8:
            return "IVA turismo 8%"
        case .ivaZero:
            return "IVA 0%"
        case .notSubject:
            return "No sujeto a IVA"
        case .exempt:
            return "Exento IVA"
        }
    }

    var detailText: String {
        switch self {
        case .operationalNoTax:
            return "Sin IVA y sin comprobante electrónico"
        case .ivaCurrent:
            return "Aplica IVA según configuración tributaria"
        case .ivaTourism8:
            return "Solo para servicios turísticos habilitados y fechas autorizadas"
        case .ivaZero:
            return "Base IVA 0%"
        case .notSubject:
            return "Base no objeto/no sujeta a IVA"
        case .exempt:
            return "Base exenta de IVA"
        }
    }

    var taxProfileCode: String {
        switch self {
        case .operationalNoTax:
            return "altos_staging_no_tax_internal"
        case .ivaCurrent:
            return "altos_staging_iva_current_full"
        case .ivaTourism8:
            return "altos_staging_iva_tourism_8"
        case .ivaZero:
            return "altos_staging_iva_0"
        case .notSubject:
            return "altos_staging_not_subject_to_iva"
        case .exempt:
            return "altos_staging_exempt_iva"
        }
    }

    static func defaultForNewLine() -> SaleLineTaxTreatmentOption {
        .ivaCurrent
    }

    static func defaultForCatalogItem(_ item: BusinessCatalogItem) -> SaleLineTaxTreatmentOption {
        fromTaxProfileCode(item.taxProfileCode)
        ?? fromTaxProfileCode(item.taxProfileId)
        ?? .defaultForNewLine()
    }

    static func fromTaxProfileCode(_ code: String?) -> SaleLineTaxTreatmentOption? {
        let normalized = code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "altos_staging_no_tax_internal", "no_tax_internal", "internal_no_tax", "taxp_no_tax_internal", "taxp_internal_no_tax":
            return .operationalNoTax
        case "altos_staging_iva_current_full", "iva_current_full", "iva_full", "taxp_iva_current_full", "taxp_iva_full":
            return .ivaCurrent
        case "altos_staging_iva_tourism_8", "iva_tourism_8", "iva_reduced_tourism", "taxp_iva_tourism_8", "taxp_iva_reduced_tourism":
            return .ivaTourism8
        case "altos_staging_iva_0", "iva_0", "iva_zero", "taxp_iva_0", "taxp_iva_zero":
            return .ivaZero
        case "altos_staging_not_subject_to_iva", "not_subject_to_iva", "taxp_not_subject_to_iva":
            return .notSubject
        case "altos_staging_exempt_iva", "exempt_iva", "taxp_exempt_iva":
            return .exempt
        default:
            return nil
        }
    }
}


enum SaleDiscountInputType: String, CaseIterable, Identifiable, Sendable {
    case value
    case percentage

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .value: return "Valor"
        case .percentage: return "Porcentaje"
        }
    }
}

enum SaleDiscountTarget: String, CaseIterable, Identifiable, Sendable {
    case wholeSale
    case selectedItems

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .wholeSale: return "Toda la compra"
        case .selectedItems: return "Ítems seleccionados"
        }
    }
}

struct SaleCartItem: Equatable, Identifiable, Sendable {
    let id: String
    let catalogItem: BusinessCatalogItem
    var quantity: String
    var taxTreatment: SaleLineTaxTreatmentOption
    var discount: MoneyAmount?
    var note: String?

    init(
        id: String = UUID().uuidString,
        catalogItem: BusinessCatalogItem,
        quantity: String = "1",
        taxTreatment: SaleLineTaxTreatmentOption = .defaultForNewLine(),
        discount: MoneyAmount? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.catalogItem = catalogItem
        self.quantity = quantity
        self.taxTreatment = taxTreatment
        self.discount = discount
        self.note = note
    }
}


struct LocalSaleTaxConfiguration: Equatable, Sendable {
    let ivaCurrentRate: Decimal
    let ivaTourismRate: Decimal
    let currency: String

    init(
        ivaCurrentRate: Decimal,
        ivaTourismRate: Decimal,
        currency: String = "USD"
    ) {
        self.ivaCurrentRate = ivaCurrentRate
        self.ivaTourismRate = ivaTourismRate
        self.currency = currency
    }

    static let ecuadorStagingFallback = LocalSaleTaxConfiguration(
        ivaCurrentRate: Decimal(15),
        ivaTourismRate: Decimal(8),
        currency: "USD"
    )
}

struct LocalSaleLineCalculation: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let quantity: String
    let taxTreatment: SaleLineTaxTreatmentOption
    let unitPrice: MoneyAmount
    let subtotalWithoutDiscount: MoneyAmount
    let discount: MoneyAmount
    let taxableBase: MoneyAmount
    let taxRatePercent: String
    let taxAmount: MoneyAmount
    let total: MoneyAmount
    let warning: String?
}

struct LocalSaleCalculation: Equatable, Sendable {
    let lines: [LocalSaleLineCalculation]
    let totals: BusinessSaleTotals
    let warnings: [String]
    let canIssueElectronicInvoice: Bool
    let currency: String

    static let empty = LocalSaleCalculation(
        lines: [],
        totals: BusinessSaleTotals(
            subtotalWithoutTaxes: MoneyAmount(amount: "0.00"),
            discountTotal: MoneyAmount(amount: "0.00"),
            taxTotal: MoneyAmount(amount: "0.00"),
            grandTotal: MoneyAmount(amount: "0.00")
        ),
        warnings: [],
        canIssueElectronicInvoice: true,
        currency: "USD"
    )

    var hasDiscount: Bool {
        Self.decimal(from: totals.discountTotal.amount) > .zero
    }

    var primaryWarning: String? {
        warnings.first
    }

    static func make(
        cartItems: [SaleCartItem],
        taxConfiguration: LocalSaleTaxConfiguration = .ecuadorStagingFallback
    ) -> LocalSaleCalculation {
        guard !cartItems.isEmpty else { return .empty }

        var lines: [LocalSaleLineCalculation] = []
        var subtotal = Decimal.zero
        var discountTotal = Decimal.zero
        var taxTotal = Decimal.zero
        var grandTotal = Decimal.zero
        var warnings: [String] = []
        var canIssueElectronicInvoice = true

        for item in cartItems {
            let quantity = max(.zero, decimal(from: item.quantity))
            let unitPrice = max(.zero, decimal(from: item.catalogItem.price?.amount ?? "0"))
            let rawSubtotal = roundMoney(unitPrice * quantity)
            let requestedDiscount = max(.zero, decimal(from: item.discount?.amount ?? "0"))
            let appliedDiscount = min(rawSubtotal, requestedDiscount)
            let taxableBase = max(.zero, rawSubtotal - appliedDiscount)
            let taxRate = item.taxTreatment.localTaxRate(using: taxConfiguration)
            let taxAmount = roundMoney(taxableBase * taxRate / Decimal(100))
            let lineTotal = roundMoney(taxableBase + taxAmount)
            let warning = item.taxTreatment.localWarning(itemName: item.catalogItem.name)

            if let warning {
                warnings.append(warning)
            }
            if !item.taxTreatment.canIssueElectronicInvoiceLocally {
                canIssueElectronicInvoice = false
            }

            subtotal += rawSubtotal
            discountTotal += appliedDiscount
            taxTotal += taxAmount
            grandTotal += lineTotal

            lines.append(
                LocalSaleLineCalculation(
                    id: item.id,
                    name: item.catalogItem.name,
                    quantity: item.quantity,
                    taxTreatment: item.taxTreatment,
                    unitPrice: money(unitPrice, currency: taxConfiguration.currency),
                    subtotalWithoutDiscount: money(rawSubtotal, currency: taxConfiguration.currency),
                    discount: money(appliedDiscount, currency: taxConfiguration.currency),
                    taxableBase: money(taxableBase, currency: taxConfiguration.currency),
                    taxRatePercent: percentText(taxRate),
                    taxAmount: money(taxAmount, currency: taxConfiguration.currency),
                    total: money(lineTotal, currency: taxConfiguration.currency),
                    warning: warning
                )
            )
        }

        let roundedSubtotal = roundMoney(subtotal)
        let roundedDiscount = roundMoney(discountTotal)
        let roundedTax = roundMoney(taxTotal)
        let roundedGrandTotal = roundMoney(grandTotal)

        return LocalSaleCalculation(
            lines: lines,
            totals: BusinessSaleTotals(
                subtotalWithoutTaxes: money(roundedSubtotal, currency: taxConfiguration.currency),
                discountTotal: money(roundedDiscount, currency: taxConfiguration.currency),
                taxTotal: money(roundedTax, currency: taxConfiguration.currency),
                grandTotal: money(roundedGrandTotal, currency: taxConfiguration.currency)
            ),
            warnings: Array(NSOrderedSet(array: warnings).compactMap { $0 as? String }),
            canIssueElectronicInvoice: canIssueElectronicInvoice,
            currency: taxConfiguration.currency
        )
    }

    private static func decimal(from value: String) -> Decimal {
        Decimal(
            string: value
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: "."),
            locale: Locale(identifier: "en_US_POSIX")
        ) ?? .zero
    }

    private static func roundMoney(_ value: Decimal) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, 2, .plain)
        return output
    }

    private static func money(_ value: Decimal, currency: String) -> MoneyAmount {
        MoneyAmount(amount: formatMoney(value), currency: currency)
    }

    private static func formatMoney(_ decimal: Decimal) -> String {
        let rounded = roundMoney(decimal)
        let number = NSDecimalNumber(decimal: rounded)
        return String(format: "%.2f", number.doubleValue)
    }

    private static func percentText(_ decimal: Decimal) -> String {
        let number = NSDecimalNumber(decimal: decimal)
        let doubleValue = number.doubleValue
        if doubleValue.rounded() == doubleValue {
            return String(Int(doubleValue.rounded()))
        }
        return String(format: "%.2f", doubleValue)
    }
}

extension SaleLineTaxTreatmentOption {
    func localTaxRate(using configuration: LocalSaleTaxConfiguration) -> Decimal {
        switch self {
        case .operationalNoTax, .ivaZero, .notSubject, .exempt:
            return .zero
        case .ivaCurrent:
            return configuration.ivaCurrentRate
        case .ivaTourism8:
            return configuration.ivaTourismRate
        }
    }

    var canIssueElectronicInvoiceLocally: Bool {
        switch self {
        case .operationalNoTax:
            return false
        case .ivaCurrent, .ivaTourism8, .ivaZero, .notSubject, .exempt:
            return true
        }
    }

    func localWarning(itemName: String) -> String? {
        switch self {
        case .operationalNoTax:
            return "\(itemName) está como Solo registro; esa línea no podrá usarse para factura electrónica."
        case .ivaTourism8:
            return "\(itemName) usa IVA turismo 8%; verifica que aplique para el negocio y la fecha antes de facturar."
        case .ivaCurrent, .ivaZero, .notSubject, .exempt:
            return nil
        }
    }
}

enum SaleCartOrderState: Equatable, Sendable {
    case editing
    case previewing
    case creating
    case created

    var displayName: String {
        switch self {
        case .editing:
            return "En edición"
        case .previewing:
            return "Calculando"
        case .creating:
            return "Registrando"
        case .created:
            return "Registrada"
        }
    }
}

@MainActor
@Observable
final class SaleCartCashReadLifetime {
    let model: CashDashboardViewModel
    private(set) var isVisible = false
    private(set) var sceneIsActive = false
    private(set) var dashboardId: UUID?
    private var dashboardGeneration: UInt64?

    init(model: CashDashboardViewModel) {
        self.model = model
    }

    var canUseCard: Bool {
        model.ownsCurrentReadLifetime && isVisible && sceneIsActive && dashboardId == nil
            && model.contextIsCurrent && model.surfaceIsActive
    }

    func sessionId(organizationId: String, branchId: String) -> String? {
        guard canUseCard, !Task.isCancelled else { return nil }
        return model.authorizedOpenSessionId(organizationId: organizationId, branchId: branchId)
    }

    func appear(sceneIsActive: Bool) async {
        isVisible = true
        setSceneActive(sceneIsActive)
        await resumeVisible()
    }

    func resumeVisible() async {
        guard canUseCard, !Task.isCancelled else { return }
        await model.resume()
    }

    func disappear() {
        isVisible = false
        if dashboardId == nil { model.suspend() }
    }

    func setSceneActive(_ active: Bool) {
        sceneIsActive = active
        if !active { retireSurface() }
    }

    func retireSurface() {
        dashboardId = nil
        dashboardGeneration = nil
        model.suspend()
    }

    func invalidateContext() {
        retireSurface()
        model.invalidateContext()
    }

    func refresh() async {
        guard canUseCard, !Task.isCancelled else { return }
        await model.load()
    }

    func openCash() async {
        guard canUseCard, !Task.isCancelled, model.canOpen, !model.hasPendingOperation else { return }
        model.openingAmount = "0.00"
        await model.openCash()
    }

    func beginDashboard() {
        guard canUseCard, !Task.isCancelled, !model.isAccessDenied,
              !model.hasPendingOperation, !model.isLoading,
              model.hasAuthorizedRead || model.canOpen else { return }
        dashboardGeneration = model.accessGeneration
        dashboardId = UUID()
    }

    func canPresentDashboard(_ id: UUID) -> Bool {
        model.ownsCurrentReadLifetime && sceneIsActive && !Task.isCancelled && dashboardId == id
            && dashboardGeneration == model.accessGeneration
            && model.contextIsCurrent && model.surfaceIsActive
            && !model.isAccessDenied && !model.hasPendingOperation
            && model.canKeepCashChildContext
    }

    func finishDashboard(_ id: UUID) {
        guard dashboardId == id else { return }
        dashboardId = nil
        dashboardGeneration = nil
        model.suspend()
    }
}


@MainActor
@Observable
class SaleCartViewModel {
    var searchQuery = "" {
        didSet { if searchQuery != oldValue { retireCatalogRead() } }
    }
    private var storedCashSessionId: String?
    private var usesCashReadOwner = false
    private(set) var cashReadOwner: SaleCartCashReadLifetime?
    var cashSessionId: String? {
        get {
            usesCashReadOwner
                ? cashReadOwner?.sessionId(organizationId: organizationId, branchId: branchId)
                : storedCashSessionId
        }
        set { if !usesCashReadOwner { storedCashSessionId = newValue } }
    }

    func bindCashRead(_ owner: SaleCartCashReadLifetime) {
        usesCashReadOwner = true
        storedCashSessionId = nil
        cashReadOwner = owner
    }
    private(set) var searchResults: [BusinessCatalogItem] {
        get { nativeCatalogRead ? (hasAuthorizedCatalogRead ? storedSearchResults : []) : storedSearchResults }
        set { storedSearchResults = newValue }
    }
    private(set) var suggestionResults: [PlatformCatalogTemplateSuggestion] {
        get { nativeCatalogRead ? (hasAuthorizedCatalogRead ? storedSuggestionResults : []) : storedSuggestionResults }
        set { storedSuggestionResults = newValue }
    }
    private var storedSearchResults: [BusinessCatalogItem] = []
    private var storedSuggestionResults: [PlatformCatalogTemplateSuggestion] = []
    private(set) var adoptingTemplateId: String?
    private(set) var cartItems: [SaleCartItem] = [] {
        didSet { if cartItems != oldValue { retirePreviewRead() } }
    }
    private(set) var preview: SalesPreviewResponse? {
        get { nativePreviewRead ? (hasAuthorizedPreviewRead ? storedPreview : nil) : storedPreview }
        set { storedPreview = newValue }
    }
    private(set) var localCalculation: LocalSaleCalculation = .empty
    private(set) var isPreviewDirty = false
    private var storedCreatedSale: BusinessSale?
    private(set) var createdSale: BusinessSale? {
        get {
            if nativeSaleReads, let owner = quickSaleCreatedOwner,
               (!saleReadsCanPublish || owner != saleReadsOwner) { return nil }
            return nativeSaleReads && editingReadSaleId != nil && !hasAuthorizedEditingSaleRead ? nil : storedCreatedSale
        }
        set { storedCreatedSale = newValue }
    }
    private(set) var registeredSaleHasUnsavedChanges = false
    private var originalRegisteredCartItems: [SaleCartItem] = []
    private var storedPendingSales: [BusinessSale] = []
    private var storedPendingSalesLoading = false
    private(set) var pendingSales: [BusinessSale] {
        get { nativeSaleReads ? (hasAuthorizedPendingSalesRead ? storedPendingSales : []) : storedPendingSales }
        set { storedPendingSales = newValue }
    }
    private(set) var isLoadingPendingSales: Bool {
        get { nativeSaleReads ? (saleReadsCanPublish && pendingReadTicket != nil) : storedPendingSalesLoading }
        set { storedPendingSalesLoading = newValue }
    }
    private(set) var deletingPendingSaleId: String?
    private var storedPendingSalesError: String?
    private(set) var pendingSalesErrorMessage: String? {
        get {
            guard nativeSaleReads else { return storedPendingSalesError }
            guard saleReadsCanPublish else { return nil }
            if pendingReadAccess.isDenied { return BusinessReadAccessState.restrictedMessage }
            if let storedPendingSalesError { return storedPendingSalesError }
            if hasAuthorizedPendingSalesRead, commandOutcomeStore != nil,
               visiblePendingSales.contains(where: { !pendingSaleOutcomeAllowsDeletion($0) }) {
                return "Hay ventas con una operación pendiente o un estado anterior. Actualiza para comprobarlas; una consulta no confirma la operación."
            }
            return nil
        }
        set { storedPendingSalesError = newValue }
    }

    private(set) var orderState: SaleCartOrderState = .editing
    private(set) var isSearching = false
    private(set) var isSearchingSuggestions = false
    private(set) var isPreviewing = false
    private(set) var isCreatingSale = false
    private(set) var selectedCustomer: BusinessCustomer? {
        didSet { if selectedCustomer != oldValue { retirePreviewRead() } }
    }
    var errorMessage: String?
    var infoMessage: String?
    var discountTarget: SaleDiscountTarget = .wholeSale
    var discountType: SaleDiscountInputType = .percentage
    var discountValue: String = ""
    var discountReason: String = ""
    var selectedDiscountItemIds: Set<String> = []

    let organizationId: String
    let branchId: String
    let activityId: String
    private(set) var revisions: BusinessRevisions {
        willSet { if revisions != newValue { retirePreviewRead() } }
        didSet { if revisions != oldValue { retireCatalogRead() } }
    }
    let effectivePermissions: Set<String>

    private let verticalContext: BusinessVerticalContext
    private let catalogRepository: CatalogRepository
    private let salesRepository: SalesRepository
    private let commandOutcomeStore: SaleCommandOutcomeStore?
    private let customersRepository: CustomersRepository
    private let salesHistoryRepository: SalesHistoryRepository?
    private let contextRepository: BusinessContextRepository?
    private let revisionRegistry: BusinessRevisionRegistry
    private var scheduledPreviewTask: Task<Void, Never>?
    private var lastPendingSalesLoadedAt: Date?

    init(
        organizationId: String,
        branchId: String,
        activityId: String,
        revisions: BusinessRevisions,
        effectivePermissions: Set<String> = [],
        cashSessionId: String? = nil,
        verticalContext: BusinessVerticalContext = .empty,
        catalogRepository: CatalogRepository,
        salesRepository: SalesRepository,
        customersRepository: CustomersRepository = UnavailableCustomersRepository(),
        salesHistoryRepository: SalesHistoryRepository? = nil,
        contextRepository: BusinessContextRepository? = nil,
        editingSale: BusinessSale? = nil,
        revisionRegistry: BusinessRevisionRegistry = .shared
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.activityId = activityId
        self.revisions = revisions
        self.effectivePermissions = effectivePermissions
        self.storedCashSessionId = cashSessionId
        self.verticalContext = verticalContext
        self.catalogRepository = catalogRepository
        self.salesRepository = salesRepository
        self.commandOutcomeStore = salesRepository.commandOutcomeStore
        self.customersRepository = customersRepository
        self.salesHistoryRepository = salesHistoryRepository
        self.contextRepository = contextRepository
        self.revisionRegistry = revisionRegistry

        editingReadSaleId = editingSale?.id
        if let editingSale {
            loadExistingSaleForEditing(editingSale)
        }
    }

    struct PendingSaleDeletionSelection: Equatable {
        let sale: BusinessSale
        let owner: UUID
        let read: UUID
        let publication: UUID
    }
    private struct PendingSaleDeletionOperation {
        let id: UUID
        let saleId: String
        let organizationId: String
        let branchId: String
        let activityId: String
        let revisions: BusinessRevisions
        let key: IdempotencyKey
        let request: CancelSaleRequest
    }
    private struct PendingSaleDeletionTicket {
        let id: UUID
        let owner: UUID
        let publication: UUID
        let access: UInt64
        let revisions: BusinessRevisions
    }
    private var pendingSaleDeletion: PendingSaleDeletionOperation?
    private var pendingSaleDeletionPhysicalRequest: UUID?
    private var pendingSaleDeletionPublication = UUID()
    private var storedPendingSaleDeletionMessage: String?

    private var pendingSaleDeletionSurfaceIsCurrent: Bool {
        saleReadsCanPublish && !saleReadsChildPresented
    }
    var hasUnresolvedPendingSaleDeletion: Bool { nativeSaleReads && pendingSaleDeletion != nil }
    var pendingSaleDeletionMessage: String? {
        guard nativeSaleReads, pendingSaleDeletionSurfaceIsCurrent else { return nil }
        if pendingReadAccess.isDenied { return BusinessReadAccessState.restrictedMessage }
        if pendingSaleDeletionPhysicalRequest != nil { return "Comprobando la cancelación de la venta…" }
        if let message = storedPendingSaleDeletionMessage { return message }
        return pendingSaleDeletion == nil ? nil : "La cancelación sigue sin confirmar. Comprueba el estado antes de continuar."
    }
    var canCheckPendingSaleDeletion: Bool {
        guard pendingSaleDeletionSurfaceIsCurrent, pendingSaleDeletionPhysicalRequest == nil,
              let operation = pendingSaleDeletion else { return false }
        return pendingSaleDeletionScopeMatches(operation)
    }
    func makePendingSaleDeletionSelection(for sale: BusinessSale) -> PendingSaleDeletionSelection? {
        guard nativeSaleReads, canDeletePendingSale(sale), let proof = pendingReadProof else { return nil }
        return PendingSaleDeletionSelection(sale: sale, owner: saleReadsOwner, read: proof.id,
            publication: pendingSaleDeletionPublication)
    }
    func canConfirmPendingSaleDeletion(_ selection: PendingSaleDeletionSelection) -> Bool {
        pendingSaleDeletionSurfaceIsCurrent && canDeletePendingSale(selection.sale)
            && selection.owner == saleReadsOwner && selection.read == pendingReadProof?.id
            && selection.publication == pendingSaleDeletionPublication
    }
    private func pendingSaleOutcomeAllowsDeletion(_ sale: BusinessSale) -> Bool {
        guard let commandOutcomeStore else { return true }
        // The sale being edited is excluded from this secondary pending-sales action.
        guard sale.id != editingReadSaleId,
              let expected = pendingOutcomeReadSnapshots[sale.id], !expected.isPending,
              let current = try? commandOutcomeStore.snapshot(organizationId: organizationId, saleId: sale.id) else { return false }
        return expected == current
    }
    private func beginPendingSaleDeletionOutcome(_ operation: PendingSaleDeletionOperation) throws {
        guard let commandOutcomeStore else { return }
        guard let expected = pendingOutcomeReadSnapshots[operation.saleId] else {
            throw SaleCommandOutcomeStore.StoreError.unavailable
        }
        try commandOutcomeStore.begin(organizationId: operation.organizationId, saleId: operation.saleId,
            owner: operation.id, command: .cancel, idempotencyKey: operation.key, expectedSnapshot: expected)
    }
    private func ownsPendingSaleDeletionOutcome(_ operation: PendingSaleDeletionOperation) -> Bool {
        guard let commandOutcomeStore else { return true }
        return (try? commandOutcomeStore.snapshot(organizationId: operation.organizationId, saleId: operation.saleId))
            == SaleCommandOutcomeStore.Snapshot(owner: operation.id, isPending: true)
    }
    private func pendingSaleDeletionScopeMatches(_ operation: PendingSaleDeletionOperation) -> Bool {
        operation.organizationId == organizationId && operation.branchId == branchId && operation.activityId == activityId
    }
    private func pendingSaleDeletionIsCurrent(_ ticket: PendingSaleDeletionTicket,
        operation: PendingSaleDeletionOperation) -> Bool {
        !Task.isCancelled && pendingSaleDeletionSurfaceIsCurrent
            && pendingSaleDeletionPhysicalRequest == ticket.id && pendingSaleDeletion?.id == operation.id
            && ticket.owner == saleReadsOwner && ticket.publication == pendingSaleDeletionPublication
            && ticket.access == pendingReadAccess.generation && ticket.revisions == revisions
            && pendingSaleDeletionScopeMatches(operation) && ownsPendingSaleDeletionOutcome(operation)
    }
    private func retirePendingSaleDeletionPublication() {
        pendingSaleDeletionPublication = UUID()
        storedPendingSaleDeletionMessage = nil
        // A retired screen cannot publish, but an issued mutation remains unresolved.
    }
    private func finishPendingSaleDeletionRequest(_ id: UUID) {
        guard pendingSaleDeletionPhysicalRequest == id else { return }
        pendingSaleDeletionPhysicalRequest = nil
        deletingPendingSaleId = nil
    }
    private func pendingSaleDeletionReceiptMatches(_ sale: BusinessSale,
        operation: PendingSaleDeletionOperation) -> Bool {
        sale.id == operation.saleId && cartSaleMatchesScope(sale)
            && sale.organizationId == operation.organizationId && sale.branchId == operation.branchId
            && sale.activityId == operation.activityId
    }
    private func acceptPendingSaleDeletion(_ operation: PendingSaleDeletionOperation) throws {
        try commandOutcomeStore?.complete(organizationId: operation.organizationId, saleId: operation.saleId, owner: operation.id)
        pendingSaleDeletion = nil
        retirePendingSalesRead()
        if storedCreatedSale?.id == operation.saleId {
            editingReadSaleId = operation.saleId
            retireSaleReads()
            retirePreviewRead()
        }
        storedPendingSaleDeletionMessage = "Venta cancelada. Actualiza la lista de pendientes."
    }
    @discardableResult
    func deletePendingSale(_ selection: PendingSaleDeletionSelection) async -> Bool {
        guard !Task.isCancelled, canConfirmPendingSaleDeletion(selection) else { return false }
        let operation = PendingSaleDeletionOperation(id: UUID(), saleId: selection.sale.id,
            organizationId: organizationId, branchId: branchId, activityId: activityId, revisions: revisions,
            key: .generate(prefix: "sale-pending-delete"),
            request: CancelSaleRequest(reason: "Eliminada desde ventas pendientes en Nexo Business"))
        do { try beginPendingSaleDeletionOutcome(operation) }
        catch {
            retirePendingSalesRead()
            storedPendingSaleDeletionMessage = "No se pudo reservar la operación. Actualiza la venta antes de continuar."
            return false
        }
        let ticket = PendingSaleDeletionTicket(id: UUID(), owner: saleReadsOwner,
            publication: pendingSaleDeletionPublication, access: pendingReadAccess.generation, revisions: revisions)
        pendingSaleDeletion = operation
        pendingSaleDeletionPhysicalRequest = ticket.id
        deletingPendingSaleId = operation.saleId
        storedPendingSaleDeletionMessage = nil
        retirePendingSalesRead()
        defer { finishPendingSaleDeletionRequest(ticket.id) }
        do {
            let response = try await salesRepository.cancel(organizationId: operation.organizationId,
                saleId: operation.saleId, revisions: operation.revisions, idempotencyKey: operation.key,
                request: operation.request)
            guard pendingSaleDeletionIsCurrent(ticket, operation: operation) else { return false }
            guard pendingSaleDeletionReceiptMatches(response.sale, operation: operation),
                  response.sale.isCancelledOperationally else {
                storedPendingSaleDeletionMessage = "La respuesta no confirma la cancelación de esta venta. Comprueba su estado."
                return false
            }
            try acceptPendingSaleDeletion(operation)
            return true
        } catch {
            guard pendingSaleDeletionIsCurrent(ticket, operation: operation) else { return false }
            if BusinessReadAccessState.isDenial(error) {
                pendingReadAccess.deny()
                retirePendingSalesRead()
                storedPendingSaleDeletionMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                storedPendingSaleDeletionMessage = "No se pudo confirmar la cancelación. Comprueba el estado de la venta."
            }
            return false
        }
    }
    func checkPendingSaleDeletion() async {
        guard !Task.isCancelled, canCheckPendingSaleDeletion, let operation = pendingSaleDeletion else { return }
        let ticket = PendingSaleDeletionTicket(id: UUID(), owner: saleReadsOwner,
            publication: pendingSaleDeletionPublication, access: pendingReadAccess.generation, revisions: revisions)
        pendingSaleDeletionPhysicalRequest = ticket.id
        storedPendingSaleDeletionMessage = nil
        retirePendingSalesRead()
        defer { finishPendingSaleDeletionRequest(ticket.id) }
        do {
            let response = try await salesRepository.getSale(organizationId: operation.organizationId, saleId: operation.saleId)
            guard pendingSaleDeletionIsCurrent(ticket, operation: operation) else { return }
            guard pendingSaleDeletionReceiptMatches(response.sale, operation: operation) else {
                storedPendingSaleDeletionMessage = "El detalle recibido no corresponde a esta venta. Vuelve a comprobar su estado."
                return
            }
            // Only an own read can lift a previous denial. It does not grant a list proof.
            guard pendingReadAccess.acceptRead(ticket.access) else { return }
            if commandOutcomeStore != nil {
                storedPendingSaleDeletionMessage = response.sale.isCancelledOperationally
                    ? "La venta aparece cancelada, pero el resultado de esta operación sigue sin confirmar. No se enviará otra cancelación."
                    : "La consulta no confirma el resultado de esta operación. No se enviará otra cancelación."
                return
            }
            if response.sale.isCancelledOperationally {
                try acceptPendingSaleDeletion(operation)
            } else {
                storedPendingSaleDeletionMessage = "La venta aún no consta como cancelada. Revisa su detalle; no se repetirá la cancelación desde aquí."
            }
        } catch {
            guard pendingSaleDeletionIsCurrent(ticket, operation: operation) else { return }
            if BusinessReadAccessState.isDenial(error) {
                pendingReadAccess.deny()
                retirePendingSalesRead()
                storedPendingSaleDeletionMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                storedPendingSaleDeletionMessage = "No se pudo comprobar el estado. Vuelve a consultarlo."
            }
        }
    }

    private struct QuickSaleOperation {
        let identity: BusinessMutationIdentity
        let organizationId: String
        let revisions: BusinessRevisions
        let request: QuickSaleRequest
        let cart: [SaleCartItem]
    }
    private struct QuickSaleCommandTicket: Equatable {
        let id: UUID
        let owner: UUID
        let publication: UUID
        let requestId: String
    }
    private var pendingQuickSale: QuickSaleOperation?
    private var quickSalePhysicalRequest: UUID?
    private var quickSalePublication = UUID()
    private var quickSaleCreatedId: String?
    private var quickSaleCreatedOwner: UUID?
    private var quickSaleMessage: String?
    private var quickSaleCreationOwner: UUID?
    private var quickSaleCreationBlocked: Bool {
        guard nativeSaleReads, let commandOutcomeStore else { return false }
        return commandOutcomeStore !== salesRepository.commandOutcomeStore
            || commandOutcomeStore.isCreationBlocked(organizationId: organizationId)
    }
    private func ownsQuickSaleCreation() -> Bool {
        guard let commandOutcomeStore else { return salesRepository.commandOutcomeStore == nil }
        guard commandOutcomeStore === salesRepository.commandOutcomeStore,
              let owner = quickSaleCreationOwner,
              let snapshot = try? commandOutcomeStore.creationSnapshot(organizationId: organizationId) else { return false }
        return snapshot == SaleCommandOutcomeStore.Snapshot(owner: owner, isPending: true)
    }

    private var quickSaleSurfaceIsCurrent: Bool {
        saleReadsCanPublish && !saleReadsChildPresented
            && nativePreviewRead && previewContextIsCurrent && previewSurfaceIsActive
    }
    private var quickSaleDraftIsAvailable: Bool {
        !nativeSaleReads || (!quickSaleCreationBlocked && pendingQuickSale == nil && quickSalePhysicalRequest == nil
            && pendingSaleDeletion == nil && pendingSaleDeletionPhysicalRequest == nil)
            && (!nativeSaleReads || (pendingRegisteredSaleEdit == nil && registeredSaleEditPhysicalRequest == nil))
    }
    var hasUnresolvedQuickSale: Bool { nativeSaleReads && (pendingQuickSale != nil || quickSaleCreationBlocked) }
    var canRetryQuickSaleRegistration: Bool {
        guard commandOutcomeStore == nil, salesRepository.commandOutcomeStore == nil else { return false }
        guard quickSaleSurfaceIsCurrent, !isCreatingSale, !isPreviewing, quickSalePhysicalRequest == nil,
              let operation = pendingQuickSale else { return false }
        return quickSaleDraftMatches(operation)
    }
    var quickSaleRegistrationMessage: String? {
        guard nativeSaleReads, saleReadsCanPublish, !saleReadsChildPresented else { return nil }
        if quickSaleCreationBlocked {
            if quickSalePhysicalRequest != nil { return "El registro de esta venta sigue en curso." }
            return quickSaleMessage ?? "Hay un registro de venta sin confirmar. El alta sigue bloqueada al reiniciar la app. Revisa el historial y solicita la revisión del intento."
        }
        if pendingQuickSale != nil {
            if quickSalePhysicalRequest != nil { return "El registro de esta venta sigue en curso." }
            return quickSaleMessage ?? (canRetryQuickSaleRegistration
                ? "No se pudo confirmar el registro. Reintenta la misma solicitud para evitar duplicar la venta."
                : "Revisa esta operación en el historial de ventas antes de continuar; el contexto del intento ha cambiado.")
        }
        return quickSaleMessage
    }
    private func quickSaleDraftMatches(_ operation: QuickSaleOperation) -> Bool {
        operation.organizationId == organizationId && operation.revisions == revisions
            && operation.request.branchId == branchId && operation.request.activityId == activityId
            && operation.cart == cartItems && operation.request.items == draftItems()
            && operation.request.customerId == customerIdForRequest
            && operation.request.customerSnapshot == customerSnapshotForRequest()
            && operation.request.cashSessionId == cashSessionId
    }
    private func quickSaleCommandIsCurrent(_ ticket: QuickSaleCommandTicket, operation: QuickSaleOperation) -> Bool {
        !Task.isCancelled && quickSaleSurfaceIsCurrent
            && quickSalePhysicalRequest == ticket.id && ticket.owner == saleReadsOwner
            && ticket.publication == quickSalePublication
            && ticket.requestId == operation.identity.requestId
            && pendingQuickSale?.identity == operation.identity && quickSaleDraftMatches(operation)
            && ownsQuickSaleCreation()
    }
    private func retireQuickSalePublication() {
        quickSalePublication = UUID()
        quickSaleMessage = nil
        // Retirement removes publication authority; it cannot undo a dispatched command.
    }
    private func finishQuickSaleRequest(_ id: UUID) {
        guard quickSalePhysicalRequest == id else { return }
        quickSalePhysicalRequest = nil
        isCreatingSale = false
        if orderState == .creating { orderState = .editing }
    }

    private func createOwnedQuickSale() async {
        guard !Task.isCancelled, quickSaleSurfaceIsCurrent, quickSaleDraftIsAvailable,
              canUseSaleCartReadState, !isCreatingSale, createdSale == nil, editingReadSaleId == nil else { return }
        let owner = saleReadsOwner
        let publication = quickSalePublication
        let creationSnapshot: SaleCommandOutcomeStore.Snapshot?
        do {
            guard commandOutcomeStore === salesRepository.commandOutcomeStore else { return }
            creationSnapshot = try commandOutcomeStore?.creationSnapshot(organizationId: organizationId)
        } catch {
            quickSaleMessage = "No se pudo comprobar el registro pendiente. El alta permanece bloqueada."
            return
        }
        guard await ensureFreshPreviewBeforeCreatingSale() else { return }
        guard !Task.isCancelled, quickSaleSurfaceIsCurrent, quickSaleDraftIsAvailable,
              owner == saleReadsOwner, publication == quickSalePublication,
              canUseSaleCartReadState, editingReadSaleId == nil, createdSale == nil,
              !isCreatingSale, hasAuthorizedPreviewRead else { return }
        let operation = makeQuickSaleOperation()
        do {
            guard commandOutcomeStore === salesRepository.commandOutcomeStore else { return }
            if let commandOutcomeStore {
                guard let creationSnapshot else { return }
                let creationOwner = UUID()
                try commandOutcomeStore.beginCreation(organizationId: operation.organizationId, owner: creationOwner,
                    idempotencyKey: operation.identity.idempotencyKey, expectedSnapshot: creationSnapshot)
                quickSaleCreationOwner = creationOwner
            }
        } catch {
            retirePreviewRead()
            quickSaleMessage = "No se pudo reservar el registro de esta venta. Actualiza la revisión antes de continuar."
            return
        }
        pendingQuickSale = operation
        retirePreviewRead()
        await sendOwnedQuickSale(operation)
    }

    // Legacy nil-store recovery only. A durable creation never replays without a server receipt contract.
    func retryQuickSaleRegistration() async {
        guard !Task.isCancelled, canRetryQuickSaleRegistration, let operation = pendingQuickSale else { return }
        let owner = saleReadsOwner
        let publication = quickSalePublication
        guard await ensureFreshPreviewBeforeCreatingSale() else { return }
        guard !Task.isCancelled, canRetryQuickSaleRegistration, hasAuthorizedPreviewRead,
              owner == saleReadsOwner, publication == quickSalePublication,
              pendingQuickSale?.identity == operation.identity else { return }
        retirePreviewRead()
        await sendOwnedQuickSale(operation)
    }

    private func validQuickSaleReceipt(_ sale: BusinessSale, operation: QuickSaleOperation) -> Bool {
        guard cartSaleMatchesScope(sale), sale.organizationId == operation.organizationId,
              sale.activityId == operation.request.activityId, sale.customerId == operation.request.customerId,
              !sale.status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let request = SalesPreviewRequest(branchId: operation.request.branchId, activityId: operation.request.activityId,
            customerId: operation.request.customerId, customerSnapshot: operation.request.customerSnapshot,
            catalogRevision: operation.revisions.catalogRevision, taxConfigurationRevision: operation.revisions.taxConfigurationRevision,
            items: operation.request.items)
        let ticket = PreviewReadTicket(id: UUID(), request: request, revisions: operation.revisions,
            accessGeneration: previewAccess.generation)
        // Reuse structural line/currency/decimal checks; this does not infer wire completeness or recalculate server totals.
        return validPreviewResponse(SalesPreviewResponse(items: sale.items, totals: sale.totals,
            revisions: operation.revisions), for: ticket)
    }

    private func sendOwnedQuickSale(_ operation: QuickSaleOperation) async {
        guard !Task.isCancelled, quickSaleSurfaceIsCurrent, !isCreatingSale,
              quickSalePhysicalRequest == nil, pendingQuickSale?.identity == operation.identity,
              quickSaleDraftMatches(operation), ownsQuickSaleCreation() else { return }
        let ticket = QuickSaleCommandTicket(id: UUID(), owner: saleReadsOwner,
            publication: quickSalePublication, requestId: operation.identity.requestId)
        quickSalePhysicalRequest = ticket.id
        isCreatingSale = true
        orderState = .creating
        quickSaleMessage = nil
        errorMessage = nil
        infoMessage = nil
        retirePendingSalesRead()
        defer { finishQuickSaleRequest(ticket.id) }
        do {
            let response = try await salesRepository.quickSale(organizationId: operation.organizationId,
                revisions: operation.revisions, idempotencyKey: operation.identity.idempotencyKey,
                request: operation.request)
            guard quickSaleCommandIsCurrent(ticket, operation: operation) else { return }
            guard validQuickSaleReceipt(response.sale, operation: operation) else {
                quickSaleMessage = "No se pudo verificar la venta recibida. Conserva este intento y revisa el historial antes de continuar."
                return
            }
            if let commandOutcomeStore {
                guard response.idempotencyReplayed != true, let owner = quickSaleCreationOwner else {
                    quickSaleMessage = "La respuesta requiere verificar el intento anterior. El alta permanece bloqueada."
                    return
                }
                try commandOutcomeStore.completeCreation(organizationId: operation.organizationId, owner: owner)
            }
            let sale = response.sale.withLocalCartTaxProfileFallback(from: operation.cart)
            quickSaleCreatedId = sale.id
            quickSaleCreatedOwner = saleReadsOwner
            createdSale = sale
            realignCartItemsWithCreatedSale(sale)
            originalRegisteredCartItems = cartItems
            registeredSaleHasUnsavedChanges = false
            preview = nil
            isPreviewDirty = false
            orderState = .created
            pendingQuickSale = nil
            retirePendingSalesRead()
            infoMessage = createdSaleSummaryMessage(for: sale, replayed: response.idempotencyReplayed == true)
        } catch {
            guard quickSaleCommandIsCurrent(ticket, operation: operation) else { return }
            if BusinessReadAccessState.isDenial(error) {
                previewAccess.deny()
                pendingReadAccess.deny()
                retirePendingSalesRead()
                quickSaleMessage = BusinessReadAccessState.restrictedMessage
            } else if !(error is CancellationError) {
                quickSaleMessage = commandOutcomeStore == nil
                    ? "No se pudo confirmar el registro. Reintenta la misma solicitud para evitar duplicar la venta."
                    : "No se pudo confirmar el registro. El alta permanece bloqueada; revisa el historial y solicita la revisión del intento."
            }
        }
    }
    private struct CartSaleReadTicket: Equatable {
        let id: UUID
        let owner: UUID
        let revisions: BusinessRevisions
        let access: UInt64
        let saleId: String?
    }
    private var nativeSaleReads = false
    private var saleReadsVisible = false
    private var saleReadsChildPresented = false
    private var saleReadsSceneActive = false
    private var saleReadsInvalidated = false
    private var saleReadsContextCheck: () -> Bool = { true }
    private var saleReadsSurfaceCheck: () -> Bool = { true }
    private var saleReadsOwner = UUID()
    private var saleReadsRevisions: BusinessRevisions?
    private var editingReadSaleId: String?
    private var editingReadAccess = BusinessReadAccessState()
    private var pendingReadAccess = BusinessReadAccessState()
    private var editingReadTicket: CartSaleReadTicket?
    private var editingReadProof: CartSaleReadTicket?
    private var editingOutcomeReadSnapshot: SaleCommandOutcomeStore.Snapshot?
    private var pendingReadTicket: CartSaleReadTicket?
    private var pendingReadProof: CartSaleReadTicket?
    private var pendingOutcomeReadSnapshots: [String: SaleCommandOutcomeStore.Snapshot] = [:]
    private var storedEditingReadMessage: String?
    private var legacyEditingReadId: UUID?

    var hasNativeSaleReadBinding: Bool { nativeSaleReads }
    var saleReadsGeneration: UUID { saleReadsOwner }

    var saleReadsContextIsCurrent: Bool {
        !saleReadsInvalidated && saleReadsContextCheck()
            && effectivePermissions.contains("business.full_access")
            && [organizationId, branchId, activityId, revisions.catalogRevision,
                revisions.taxConfigurationRevision].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    var saleReadsSurfaceIsActive: Bool { saleReadsSurfaceCheck() }
    private var saleReadsCanPublish: Bool {
        nativeSaleReads && saleReadsVisible && saleReadsSceneActive
            && saleReadsContextIsCurrent && saleReadsSurfaceIsActive
    }
    var saleReadsReloadKey: String {
        saleReadsOwner.uuidString + (saleReadsCanPublish ? ":active" : ":inactive")
            + (saleReadsChildPresented ? ":child" : ":parent")
    }
    var hasAuthorizedEditingSaleRead: Bool {
        guard saleReadsCanPublish, !editingReadAccess.isDenied, editingReadTicket == nil,
              let proof = editingReadProof, proof.saleId == editingReadSaleId else { return false }
        return saleReadProofIsCurrent(proof, access: editingReadAccess.generation)
    }
    var hasAuthorizedPendingSalesRead: Bool {
        guard saleReadsCanPublish, !pendingReadAccess.isDenied, pendingReadTicket == nil,
              let proof = pendingReadProof else { return false }
        return saleReadProofIsCurrent(proof, access: pendingReadAccess.generation)
    }
    private var saleCartReadProofIsCurrent: Bool {
        !nativeSaleReads || (saleReadsCanPublish && (editingReadSaleId == nil || hasAuthorizedEditingSaleRead))
    }
    private func saleOutcomeSnapshotIsCurrent(_ expected: SaleCommandOutcomeStore.Snapshot?,
        saleId: String, allowPending: Bool = false) -> Bool {
        guard let commandOutcomeStore else { return true }
        guard let expected, allowPending || !expected.isPending,
              let current = try? commandOutcomeStore.snapshot(organizationId: organizationId, saleId: saleId) else { return false }
        return expected == current
    }
    private var editingOutcomeAllowsChanges: Bool {
        guard nativeSaleReads, let saleId = editingReadSaleId else { return true }
        return saleOutcomeSnapshotIsCurrent(editingOutcomeReadSnapshot, saleId: saleId)
    }
    var canUseSaleCartReadState: Bool {
        saleCartReadProofIsCurrent && editingOutcomeAllowsChanges
    }
    var canShowSaleCartReadContent: Bool {
        canUseSaleCartReadState || (saleCartReadProofIsCurrent && activeSaleChildUpdate != nil)
    }
    var needsEditingSaleRead: Bool {
        nativeSaleReads && editingReadSaleId != nil && (!hasAuthorizedEditingSaleRead || !editingOutcomeAllowsChanges)
    }
    var isLoadingEditingSale: Bool { saleReadsCanPublish && editingReadTicket != nil }
    var editingSaleReadMessage: String? {
        guard needsEditingSaleRead else { return nil }
        guard saleReadsCanPublish else { return "Vuelve a abrir la venta para comprobar su acceso." }
        if editingReadAccess.isDenied { return BusinessReadAccessState.restrictedMessage }
        if hasAuthorizedEditingSaleRead, !editingOutcomeAllowsChanges {
            return "Falta comprobar que la venta siga disponible para editar. Vuelve a cargarla antes de editar; se descartarán los cambios locales. Si la operación sigue sin confirmar, la edición permanecerá bloqueada."
        }
        return storedEditingReadMessage ?? "Carga la venta para comprobar su estado antes de editarla."
    }

    // Bind the actual retained model; an entry snapshot is only an identifier for an own read.
    func activateSaleReads(isContextCurrent: @escaping () -> Bool, isSurfaceActive: @escaping () -> Bool) {
        guard !nativeSaleReads else { return }
        nativeSaleReads = true
        if editingReadSaleId == nil, let sale = storedCreatedSale { editingReadSaleId = sale.id }
        saleReadsContextCheck = isContextCurrent
        saleReadsSurfaceCheck = isSurfaceActive
        saleReadsRevisions = revisions
        if legacyEditingReadId != nil {
            legacyEditingReadId = nil
            isCreatingSale = false
        }
        retireSaleReads()
    }
    func saleReadsAppeared(sceneIsActive: Bool) {
        guard nativeSaleReads else { return }
        endSaleChildUpdate(activeSaleChildUpdate)
        let returningFromChild = saleReadsChildPresented && saleReadsCanPublish && sceneIsActive
        saleReadsChildPresented = false
        saleReadsVisible = true
        saleReadsSceneActive = sceneIsActive
        if returningFromChild {
            retirePendingSalesRead()
            return
        }
        retireSaleReads()
    }
    func saleReadsChildNavigationBegan() {
        guard saleReadsCanPublish else { return }
        saleReadsChildPresented = true
        retireQuickSalePublication()
        retirePendingSaleDeletionPublication()
        retireRegisteredSaleEditPublication()
        if editingReadTicket != nil { retireEditingSaleRead() }
        if pendingReadTicket != nil { retirePendingSalesRead() }
    }
    func canPresentSaleReadChild(from owner: UUID) -> Bool {
        saleReadsCanPublish && saleReadsOwner == owner
    }
    func saleReadsDisappeared() { saleReadsVisible = false; retireSaleReads() }
    func saleReadsSceneChanged(_ active: Bool) {
        guard saleReadsSceneActive != active else { return }
        saleReadsSceneActive = active
        retireSaleReads()
    }
    func saleReadsSurfaceChanged() { retireSaleReads() }
    func invalidateSaleReadsContext() { saleReadsInvalidated = true; retireSaleReads() }

    private func retireSaleReadsIfRevisionsChanged() {
        guard nativeSaleReads, saleReadsRevisions != revisions else { return }
        saleReadsRevisions = revisions
        retireSaleReads()
    }
    private func retireSaleReads() {
        guard nativeSaleReads else { return }
        retireQuickSalePublication()
        retirePendingSaleDeletionPublication()
        retireRegisteredSaleEditPublication()
        endSaleChildUpdate(activeSaleChildUpdate)
        if let saleId = quickSaleCreatedId {
            editingReadSaleId = saleId
            quickSaleCreatedId = nil
            quickSaleCreatedOwner = nil
        }
        saleReadsChildPresented = false
        saleReadsOwner = UUID()
        retireEditingSaleRead()
        retirePendingSalesRead()
    }
    private func retireEditingSaleRead() {
        editingReadTicket = nil
        editingReadProof = nil
        editingOutcomeReadSnapshot = nil
        storedEditingReadMessage = nil
        guard editingReadSaleId != nil else { return }
        cancelScheduledPreview()
        storedCreatedSale = nil
        cartItems = []
        originalRegisteredCartItems = []
        selectedCustomer = nil
        hydrateDiscountDraftFromCartItems()
        preview = nil
        localCalculation = .empty
        isPreviewDirty = false
        registeredSaleHasUnsavedChanges = false
        errorMessage = nil
        infoMessage = nil
        orderState = .created
        // isCreatingSale belongs to commands; retiring a read must not release that lock.
    }
    private func retirePendingSalesRead() {
        pendingReadTicket = nil
        pendingReadProof = nil
        pendingOutcomeReadSnapshots = [:]
        storedPendingSales = []
        storedPendingSalesError = nil
        storedPendingSalesLoading = false
        lastPendingSalesLoadedAt = nil
    }
    private func saleReadProofIsCurrent(_ ticket: CartSaleReadTicket, access: UInt64) -> Bool {
        saleReadsCanPublish && ticket.owner == saleReadsOwner
            && ticket.revisions == revisions && ticket.access == access
    }
    private func editingSaleRequestIsCurrent(_ ticket: CartSaleReadTicket) -> Bool {
        !Task.isCancelled && editingReadTicket == ticket && ticket.saleId == editingReadSaleId
            && saleReadProofIsCurrent(ticket, access: editingReadAccess.generation)
    }
    private func pendingSalesRequestIsCurrent(_ ticket: CartSaleReadTicket) -> Bool {
        !Task.isCancelled && pendingReadTicket == ticket
            && saleReadProofIsCurrent(ticket, access: pendingReadAccess.generation)
    }
    private func cartSaleMatchesScope(_ sale: BusinessSale) -> Bool {
        !sale.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && sale.id == sale.id.trimmingCharacters(in: .whitespacesAndNewlines)
            && (sale.organizationId == nil || sale.organizationId == organizationId)
            && sale.branchId == branchId
    }

    private func loadOwnedEditingSale(discardLocalChanges: Bool = false) async {
        guard pendingRegisteredSaleEdit == nil, registeredSaleEditPhysicalRequest == nil else { return }
        guard !Task.isCancelled, saleReadsCanPublish, !saleReadsChildPresented, let saleId = editingReadSaleId,
              !saleId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              editingReadTicket == nil, needsEditingSaleRead, !isCreatingSale else { return }
        guard !hasAuthorizedEditingSaleRead || !registeredSaleHasUnsavedChanges || discardLocalChanges else { return }
        retireEditingSaleRead()
        let ticket = CartSaleReadTicket(id: UUID(), owner: saleReadsOwner, revisions: revisions,
            access: editingReadAccess.generation, saleId: saleId)
        editingReadTicket = ticket
        let outcomeSnapshot = try? commandOutcomeStore?.snapshot(organizationId: organizationId, saleId: saleId)
        defer {
            if editingReadTicket == ticket {
                if editingSaleRequestIsCurrent(ticket) { editingReadTicket = nil }
                else { retireEditingSaleRead() }
            }
        }
        do {
            let response = try await salesRepository.getSale(organizationId: organizationId, saleId: saleId)
            guard editingSaleRequestIsCurrent(ticket) else { return }
            if let outcomeSnapshot, !saleOutcomeSnapshotIsCurrent(outcomeSnapshot, saleId: saleId, allowPending: true) {
                retireEditingSaleRead()
                storedEditingReadMessage = "La venta cambió durante la consulta. Vuelve a cargarla antes de editar."
                return
            }
            guard response.sale.id == saleId, cartSaleMatchesScope(response.sale),
                  response.sale.activityId == nil || response.sale.activityId == activityId else {
                retireEditingSaleRead()
                storedEditingReadMessage = "El detalle no corresponde a esta venta y su contexto. Vuelve a cargarla."
                return
            }
            guard editingReadAccess.acceptRead(ticket.access) else { return }
            editingReadTicket = nil
            editingReadProof = ticket
            editingOutcomeReadSnapshot = outcomeSnapshot
            loadExistingSaleForEditing(response.sale)
        } catch {
            guard editingSaleRequestIsCurrent(ticket) else { return }
            retireEditingSaleRead()
            if BusinessReadAccessState.isDenial(error) { editingReadAccess.deny() }
            else if !(error is CancellationError) {
                storedEditingReadMessage = "No se pudo cargar la venta. Vuelve a intentarlo."
            }
        }
    }

    private func loadOwnedPendingSales() async {
        guard pendingRegisteredSaleEdit == nil, registeredSaleEditPhysicalRequest == nil else { return }
        guard !Task.isCancelled, saleReadsCanPublish, !saleReadsChildPresented, let salesHistoryRepository,
              pendingSaleDeletionPhysicalRequest == nil, pendingReadTicket == nil else { return }
        if activeSaleChildUpdate?.source == .pending { endSaleChildUpdate(activeSaleChildUpdate) }
        retirePendingSalesRead()
        let ticket = CartSaleReadTicket(id: UUID(), owner: saleReadsOwner, revisions: revisions,
            access: pendingReadAccess.generation, saleId: nil)
        pendingReadTicket = ticket
        let outcomeBoundary = try? commandOutcomeStore?.readBoundary()
        defer {
            if pendingReadTicket == ticket {
                if pendingSalesRequestIsCurrent(ticket) { pendingReadTicket = nil }
                else { retirePendingSalesRead() }
            }
        }
        do {
            let response = try await salesHistoryRepository.searchSales(organizationId: organizationId,
                request: SalesHistorySearchRequest(branchId: branchId,
                    statusValues: ["draft", "pending", "confirmed", "in_progress", "ready", "delivered"], limit: 30))
            guard pendingSalesRequestIsCurrent(ticket) else { return }
            let ids = response.sales.map(\.id)
            guard Set(ids).count == ids.count, response.sales.allSatisfy(cartSaleMatchesScope) else {
                retirePendingSalesRead()
                storedPendingSalesError = "La lista no corresponde a esta sucursal o contiene ventas inválidas. Vuelve a cargarla."
                return
            }
            var outcomeSnapshots: [String: SaleCommandOutcomeStore.Snapshot] = [:]
            if let commandOutcomeStore, let outcomeBoundary {
                for sale in response.sales {
                    guard let before = try? commandOutcomeStore.snapshot(organizationId: organizationId, saleId: sale.id, boundary: outcomeBoundary),
                          let after = try? commandOutcomeStore.snapshot(organizationId: organizationId, saleId: sale.id) else { continue }
                    guard before == after else {
                        retirePendingSalesRead()
                        storedPendingSalesError = "Una venta cambió mientras se consultaba. Actualiza la lista para continuar."
                        return
                    }
                    outcomeSnapshots[sale.id] = before
                }
            }
            guard pendingReadAccess.acceptRead(ticket.access) else { return }
            pendingReadTicket = nil
            pendingReadProof = ticket
            pendingOutcomeReadSnapshots = outcomeSnapshots
            storedPendingSales = response.sales.filter(Self.isPendingForCart)
            lastPendingSalesLoadedAt = Date()
        } catch {
            guard pendingSalesRequestIsCurrent(ticket) else { return }
            retirePendingSalesRead()
            if BusinessReadAccessState.isDenial(error) { pendingReadAccess.deny() }
            else if !(error is CancellationError) {
                storedPendingSalesError = "No se pudieron consultar las ventas pendientes. Vuelve a intentarlo."
            }
        }
    }
    private struct PreviewReadTicket: Equatable {
        let id: UUID
        let request: SalesPreviewRequest
        let revisions: BusinessRevisions
        let accessGeneration: UInt64
    }

    private var nativePreviewRead = false
    private var previewVisible = false
    private var previewSceneActive = false
    private var previewContextInvalidated = false
    private var previewContextCheck: () -> Bool = { true }
    private var previewSurfaceCheck: () -> Bool = { true }
    private var previewAccess = BusinessReadAccessState()
    private var previewTicket: PreviewReadTicket?
    private var previewProof: PreviewReadTicket?
    private var storedPreview: SalesPreviewResponse?
    private var storedPreviewMessage: String?

    var previewContextIsCurrent: Bool {
        !previewContextInvalidated && previewContextCheck()
            && effectivePermissions.contains("business.full_access")
            && [organizationId, branchId, activityId, revisions.catalogRevision,
                revisions.taxConfigurationRevision].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var previewSurfaceIsActive: Bool { previewSurfaceCheck() }

    private var previewCanPublish: Bool {
        nativePreviewRead && previewVisible && previewSceneActive
            && previewContextIsCurrent && previewSurfaceIsActive && createdSale == nil
    }

    var hasAuthorizedPreviewRead: Bool {
        guard previewCanPublish, !previewAccess.isDenied, !isPreviewDirty,
              storedPreview != nil, let proof = previewProof else { return false }
        return previewTicketIsCurrent(proof)
    }

    var previewReadMessage: String? {
        guard nativePreviewRead else { return nil }
        guard previewCanPublish else { return nil }
        if previewAccess.isDenied { return BusinessReadAccessState.restrictedMessage }
        return storedPreviewMessage
    }

    func activatePreviewRead(
        isContextCurrent: @escaping () -> Bool,
        isSurfaceActive: @escaping () -> Bool
    ) {
        guard !nativePreviewRead else { return }
        nativePreviewRead = true
        previewContextCheck = isContextCurrent
        previewSurfaceCheck = isSurfaceActive
        retirePreviewRead()
    }

    func previewAppeared(sceneIsActive: Bool) {
        guard nativePreviewRead else { return }
        previewVisible = true
        previewSceneActive = sceneIsActive
        retirePreviewRead()
    }

    func previewDisappeared() {
        previewVisible = false
        retirePreviewRead()
    }

    func previewSceneChanged(_ active: Bool) {
        guard previewSceneActive != active else { return }
        previewSceneActive = active
        retirePreviewRead()
    }

    func previewSurfaceChanged() { retirePreviewRead() }

    func invalidatePreviewContext() {
        previewContextInvalidated = true
        retirePreviewRead()
    }

    private func retirePreviewRead() {
        guard nativePreviewRead else { return }
        previewTicket = nil
        previewProof = nil
        storedPreview = nil
        storedPreviewMessage = nil
        isPreviewDirty = !cartItems.isEmpty
        isPreviewing = false
        if orderState == .previewing { orderState = .editing }
        // A draft or surface change does not cancel a sale command already sent.
    }

    private func previewTicketIsCurrent(_ ticket: PreviewReadTicket) -> Bool {
        !Task.isCancelled && previewCanPublish && previewTicket == ticket
            && ticket.request == previewRequest() && ticket.revisions == revisions
            && ticket.accessGeneration == previewAccess.generation
    }

    private func beginPreviewRead() -> PreviewReadTicket {
        retirePreviewRead()
        let ticket = PreviewReadTicket(id: UUID(), request: previewRequest(), revisions: revisions,
            accessGeneration: previewAccess.generation)
        previewTicket = ticket
        isPreviewing = true
        orderState = .previewing
        return ticket
    }

    private func rejectPreviewRead(_ error: Error, ticket: PreviewReadTicket) {
        guard previewTicketIsCurrent(ticket) else { return }
        retirePreviewRead()
        if BusinessReadAccessState.isDenial(error) {
            previewAccess.deny()
        } else if !(error is CancellationError) {
            storedPreviewMessage = "No se pudo comprobar el total. Vuelve a calcular antes de registrar la venta."
        }
    }

    private func validPreviewResponse(_ response: SalesPreviewResponse, for ticket: PreviewReadTicket) -> Bool {
        guard response.readContractComplete, response.revisions == ticket.revisions,
              !response.items.isEmpty, response.items.count == ticket.request.items.count,
              Set(response.items.map(\.id)).count == response.items.count else { return false }
        func number(_ text: String) -> Decimal? {
            guard text.range(of: #"^[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil,
                  let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
                  !value.isNaN else { return nil }
            return value
        }
        let currency = response.totals.total.currency
        guard currency.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil else { return false }
        guard cartItems.compactMap({ $0.catalogItem.price?.currency }).allSatisfy({ $0 == currency }) else { return false }
        func money(_ value: MoneyAmount) -> Bool {
            value.currency == currency && number(value.amount) != nil
        }
        guard [response.totals.subtotal, response.totals.discount, response.totals.tax,
               response.totals.total].allSatisfy(money) else { return false }
        var unmatched = ticket.request.items
        for item in response.items {
            guard !item.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let id = item.catalogItemId, let quantity = number(item.quantity), quantity > .zero,
                  let index = unmatched.firstIndex(where: {
                      $0.catalogItemId == id && number($0.quantity.value) == quantity
                  }), let price = item.unitPrice, let total = item.total,
                  money(price), money(total),
                  [item.subtotal, item.discount, item.taxableBase, item.taxAmount].compactMap({ $0 }).allSatisfy(money)
            else { return false }
            if let requestedPrice = unmatched[index].unitPrice, requestedPrice.currency != currency { return false }
            unmatched.remove(at: index)
        }
        return unmatched.isEmpty
    }

    private func refreshPreviewContext(_ ticket: PreviewReadTicket) async -> PreviewReadTicket? {
        guard previewTicketIsCurrent(ticket), let contextRepository else { return nil }
        do {
            let context = try await contextRepository.getContext(organizationId: organizationId)
            guard previewTicketIsCurrent(ticket) else { return nil }
            guard context.organization.id == organizationId,
                  context.branches.contains(where: { $0.id == branchId && $0.status.uppercased() == "ACTIVE" }),
                  context.activities.contains(where: { $0.id == activityId && $0.status.uppercased() == "ACTIVE" }),
                  context.effectivePermissions.contains("business.full_access"),
                  [context.revisions.catalogRevision, context.revisions.taxConfigurationRevision]
                    .allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                invalidatePreviewContext()
                return nil
            }
            revisions = context.revisions
            let refreshed = beginPreviewRead()
            await revisionRegistry.observeRevisions(organizationId: organizationId, branchId: branchId,
                activityId: activityId, revisions: refreshed.revisions)
            guard previewTicketIsCurrent(refreshed) else {
                if previewTicket == refreshed { retirePreviewRead() }
                return nil
            }
            return refreshed
        } catch {
            rejectPreviewRead(error, ticket: ticket)
            return nil
        }
    }

    private func loadOwnedPreview() async -> Bool {
        guard !Task.isCancelled, previewCanPublish, !isOrderLocked,
              !isPreviewing, !isCreatingSale, validateCart(showErrors: true) else { return false }
        scheduledPreviewTask?.cancel()
        var ticket = beginPreviewRead()
        defer {
            if previewTicket == ticket {
                isPreviewing = false
                if orderState == .previewing { orderState = .editing }
                if !previewTicketIsCurrent(ticket) { retirePreviewRead() }
            }
        }
        for attempt in 0...1 {
            do {
                let response = try await salesRepository.preview(organizationId: organizationId,
                    revisions: ticket.revisions, request: ticket.request)
                guard previewTicketIsCurrent(ticket) else { return false }
                guard validPreviewResponse(response, for: ticket) else {
                    retirePreviewRead()
                    storedPreviewMessage = "El total recibido no corresponde al borrador vigente. Actualiza el contexto y vuelve a calcular."
                    return false
                }
                guard previewAccess.acceptRead(ticket.accessGeneration) else { return false }
                previewProof = ticket
                storedPreview = response
                isPreviewDirty = false
                return hasAuthorizedPreviewRead
            } catch {
                guard previewTicketIsCurrent(ticket) else { return false }
                if let apiError = error as? APIError, apiError.isBusinessRevisionConflict,
                   attempt == 0, contextRepository != nil {
                    guard let refreshed = await refreshPreviewContext(ticket) else { return false }
                    ticket = refreshed
                    continue
                }
                rejectPreviewRead(error, ticket: ticket)
                return false
            }
        }
        return false
    }

    private struct CatalogReadTicket: Equatable {
        let id: UUID
        let query: String
        let revisions: BusinessRevisions
        let accessGeneration: UInt64
    }

    private var nativeCatalogRead = false
    private var catalogVisible = false
    private var catalogSceneActive = false
    private var catalogContextInvalidated = false
    private var catalogContextCheck: () -> Bool = { true }
    private var catalogSurfaceCheck: () -> Bool = { true }
    private var catalogAccess = BusinessReadAccessState()
    private var catalogTicket: CatalogReadTicket?
    private var catalogProof: CatalogReadTicket?
    private var catalogOperationId: UUID?
    private var storedCatalogMessage: String?

    var catalogContextIsCurrent: Bool {
        !catalogContextInvalidated && catalogContextCheck()
            && effectivePermissions.contains("business.full_access")
            && [organizationId, branchId, activityId, revisions.catalogRevision,
                revisions.taxConfigurationRevision].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var catalogSurfaceIsActive: Bool { catalogSurfaceCheck() }

    private var catalogCanPublish: Bool {
        nativeCatalogRead && catalogVisible && catalogSceneActive
            && catalogContextIsCurrent && catalogSurfaceIsActive
    }

    var hasPendingCatalogOperation: Bool { catalogOperationId != nil }

    var hasAuthorizedCatalogRead: Bool {
        guard catalogCanPublish, !catalogAccess.isDenied, !hasPendingCatalogOperation,
              let proof = catalogProof else { return false }
        return catalogTicketIsCurrent(proof)
    }

    var catalogReadMessage: String? {
        guard nativeCatalogRead else { return nil }
        guard catalogCanPublish else { return "Catálogo sin verificar. Vuelve a abrir la búsqueda." }
        if catalogAccess.isDenied { return BusinessReadAccessState.restrictedMessage }
        if hasPendingCatalogOperation { return "La copia sigue en curso. Espera antes de volver a buscar." }
        return storedCatalogMessage
    }

    /// Bind the retained model when its actual view appears, before allowing any catalog read.
    func activateCatalogRead(
        isContextCurrent: @escaping () -> Bool,
        isSurfaceActive: @escaping () -> Bool
    ) {
        guard !nativeCatalogRead else { return }
        nativeCatalogRead = true
        catalogContextCheck = isContextCurrent
        catalogSurfaceCheck = isSurfaceActive
        retireCatalogRead()
    }

    func catalogAppeared(sceneIsActive: Bool) {
        guard nativeCatalogRead else { return }
        catalogVisible = true
        catalogSceneActive = sceneIsActive
        retireCatalogRead()
    }

    func catalogDisappeared() {
        catalogVisible = false
        retireCatalogRead()
    }

    func catalogSceneChanged(_ active: Bool) {
        guard catalogSceneActive != active else { return }
        catalogSceneActive = active
        retireCatalogRead()
    }

    func catalogSurfaceChanged() { retireCatalogRead() }

    func invalidateCatalogContext() {
        catalogContextInvalidated = true
        retireCatalogRead()
    }

    private func retireCatalogRead() {
        retireSaleReadsIfRevisionsChanged()
        guard nativeCatalogRead else { return }
        catalogTicket = nil
        catalogProof = nil
        storedSearchResults = []
        storedSuggestionResults = []
        isSearching = false
        isSearchingSuggestions = false
        storedCatalogMessage = nil
        // The physical operation lock is released only by its own completion.
    }

    private func catalogTicketIsCurrent(_ ticket: CatalogReadTicket) -> Bool {
        !Task.isCancelled && catalogCanPublish && catalogTicket == ticket
            && ticket.revisions == revisions && ticket.accessGeneration == catalogAccess.generation
            && ticket.query == searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func acceptsCatalogItem(_ item: BusinessCatalogItem) -> Bool {
        !nativeCatalogRead || (hasAuthorizedCatalogRead && storedSearchResults.contains(item))
    }

    private func rejectCatalogRead(_ error: Error, ticket: CatalogReadTicket, copying: Bool = false) {
        guard catalogTicketIsCurrent(ticket) else { return }
        retireCatalogRead()
        if BusinessReadAccessState.isDenial(error) {
            catalogAccess.deny()
        } else if error is CancellationError {
            storedCatalogMessage = nil
        } else if copying {
            storedCatalogMessage = "No se pudo comprobar la copia. Busca el producto antes de intentar copiarlo otra vez."
        } else {
            storedCatalogMessage = "No se pudo consultar el catálogo. Vuelve a buscar."
        }
    }

    private func searchOwnedCatalog() async {
        guard !Task.isCancelled, catalogCanPublish, canSearchCatalog else { return }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        retireCatalogRead()
        guard !query.isEmpty else {
            storedCatalogMessage = "Busca por nombre, SKU o código."
            return
        }
        let ticket = CatalogReadTicket(id: UUID(), query: query, revisions: revisions,
            accessGeneration: catalogAccess.generation)
        catalogTicket = ticket
        isSearching = true
        defer {
            if catalogTicket == ticket {
                isSearching = false
                isSearchingSuggestions = false
                if !catalogTicketIsCurrent(ticket) { retireCatalogRead() }
            }
        }
        do {
            let response = try await catalogRepository.search(
                organizationId: organizationId, branchId: branchId, activityId: activityId,
                catalogRevision: ticket.revisions.catalogRevision, query: ticket.query, limit: 25
            )
            guard catalogTicketIsCurrent(ticket) else { return }
            let ids = response.items.map(\.id)
            guard Set(ids).count == ids.count,
                  response.items.allSatisfy({ !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  response.catalogRevision == nil || response.catalogRevision == ticket.revisions.catalogRevision else {
                retireCatalogRead()
                storedCatalogMessage = "El catálogo cambió o la respuesta no es válida. Actualiza el negocio y vuelve a buscar."
                return
            }
            guard catalogAccess.acceptRead(ticket.accessGeneration) else { return }
            catalogProof = ticket
            storedSearchResults = response.items
            guard response.items.isEmpty else { return }
            storedCatalogMessage = "No encontramos productos activos en tu negocio. Buscando sugerencias de Nexo…"
            isSearchingSuggestions = true
            let suggestions = try await catalogRepository.searchSuggestions(
                organizationId: organizationId, query: ticket.query, limit: 12
            )
            guard catalogTicketIsCurrent(ticket) else { return }
            let suggestionIds = suggestions.templates.map(\.id)
            guard Set(suggestionIds).count == suggestionIds.count,
                  suggestions.templates.allSatisfy({ template in
                      [template.id, template.globalCatalogId, template.canonicalName].allSatisfy {
                          !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      }
                  }) else {
                retireCatalogRead()
                storedCatalogMessage = "Las sugerencias recibidas no son válidas. Vuelve a buscar."
                return
            }
            storedSuggestionResults = suggestions.templates
            storedCatalogMessage = suggestions.templates.isEmpty
                ? "No encontramos productos activos ni sugerencias para esa búsqueda."
                : "Encontramos sugerencias de Nexo. Cópialas a tu negocio antes de vender."
        } catch {
            rejectCatalogRead(error, ticket: ticket)
        }
    }

    private func adoptOwnedSuggestion(_ suggestion: PlatformCatalogTemplateSuggestion) async {
        guard !Task.isCancelled, canAdoptCatalogSuggestion,
              hasAuthorizedCatalogRead, let ticket = catalogProof,
              storedSuggestionResults.contains(suggestion), suggestion.canAdoptFromBusiness,
              let localPrice = suggestion.suggestedPrice,
              let taxProfileCode = suggestion.suggestedTaxProfileCode else { return }
        let operation = UUID()
        catalogOperationId = operation
        adoptingTemplateId = suggestion.id
        storedCatalogMessage = nil
        defer {
            if catalogOperationId == operation {
                catalogOperationId = nil
                adoptingTemplateId = nil
                if catalogTicket == ticket && !catalogTicketIsCurrent(ticket) { retireCatalogRead() }
            }
        }
        do {
            _ = try await catalogRepository.adoptSuggestion(
                organizationId: organizationId, branchId: branchId, activityId: activityId,
                template: suggestion, localPrice: localPrice, taxProfileCode: taxProfileCode,
                reason: "Copiado desde sugerencias de Nexo en Business iOS"
            )
            guard catalogTicketIsCurrent(ticket) else { return }
            // A command response never becomes a selectable product or a cart line.
            retireCatalogRead()
            storedCatalogMessage = "Producto copiado. Vuelve a buscarlo para comprobarlo y añadirlo al carrito."
        } catch {
            rejectCatalogRead(error, ticket: ticket, copying: true)
        }
    }
    var verticalContextForSaleEditing: BusinessVerticalContext { verticalContext }
    var catalogRepositoryForSaleEditing: CatalogRepository { catalogRepository }
    var customersRepositoryForSaleEditing: CustomersRepository { customersRepository }
    var contextRepositoryForSaleEditing: BusinessContextRepository? { contextRepository }

    func cancelScheduledPreview() {
        scheduledPreviewTask?.cancel()
        scheduledPreviewTask = nil
    }

    var canSearchCatalog: Bool {
        quickSaleDraftIsAvailable && canUseSaleCartReadState &&
        (!nativeCatalogRead || (catalogCanPublish && !hasPendingCatalogOperation)) &&
        !isSearching && !isSearchingSuggestions && adoptingTemplateId == nil && !isPreviewing && !isCreatingSale && (createdSale == nil || canEditRegisteredSaleItems)
    }

    var canAdoptCatalogSuggestion: Bool {
        (!nativeCatalogRead || (hasAuthorizedCatalogRead && !isSearching && !isSearchingSuggestions)) &&
        canEditCart && adoptingTemplateId == nil && effectivePermissions.contains("catalog.local.copy_from_master")
    }

    var canEditCart: Bool {
        guard quickSaleDraftIsAvailable else { return false }
        guard canUseSaleCartReadState else { return false }
        if createdSale != nil {
            return canEditRegisteredSaleItems && !isPreviewing && !isCreatingSale
        }
        return !isOrderLocked && !isPreviewing && !isCreatingSale
    }

    var canPreview: Bool {
        (!nativePreviewRead || previewCanPublish) && canEditCart && validateCart(showErrors: false)
    }

    var canCreateSale: Bool {
        quickSaleDraftIsAvailable && canUseSaleCartReadState &&
        (!nativePreviewRead || previewCanPublish) && !isOrderLocked &&
        !isCreatingSale &&
        !isPreviewing &&
        validateCart(showErrors: false)
    }

    var supportsRestaurantServiceType: Bool {
        verticalContext.hasCapability("restaurant.service_type")
    }

    var canClearCart: Bool {
        canEditCart && !cartItems.isEmpty
    }


    var canEditRegisteredSaleItems: Bool {
        guard let sale = createdSale else { return false }
        return sale.isEditableForOperationalChanges
    }

    var canSaveRegisteredSaleChanges: Bool {
        quickSaleDraftIsAvailable && canUseSaleCartReadState &&
        (!nativeSaleReads || (registeredSaleEditSurfaceIsCurrent && activeSaleChildUpdate == nil)) &&
        createdSale != nil &&
        registeredSaleHasUnsavedChanges &&
        canEditRegisteredSaleItems &&
        !isCreatingSale &&
        validateCart(showErrors: false)
    }

    var registeredSaleEditBlockedMessage: String? {
        guard let sale = createdSale else { return nil }
        if let reason = sale.operationalEditBlockReason {
            return reason
        }
        if registeredSaleDocumentBlocksDirectItemEditing(sale) {
            return "Esta venta ya tiene un comprobante electrónico generado, enviado o autorizado. Para cambiar productos debes usar un flujo correctivo, no edición directa."
        }
        if registeredSaleHasUnsavedChanges {
            return "Guarda los cambios de la venta antes de cobrar o emitir factura electrónica."
        }
        return nil
    }

    var finalConsumerInvoiceWarning: String? {
        if createdSale != nil && registeredSaleHasUnsavedChanges {
            return BusinessElectronicInvoiceCustomerPolicy.blockingMessageForInvoice(
                total: localCalculation.totals.grandTotal,
                selectedCustomer: selectedCustomer
            )
        }

        if let sale = createdSale {
            return BusinessElectronicInvoiceCustomerPolicy.blockingMessageForInvoice(sale: sale)
        }
        return BusinessElectronicInvoiceCustomerPolicy.warningMessage(
            total: localCalculation.totals.grandTotal,
            selectedCustomer: selectedCustomer
        )
    }


    var canApplyDiscount: Bool {
        canEditCart && !cartItems.isEmpty && hasDiscountPermission && normalizedDiscountValue() != nil
    }

    var canClearDiscounts: Bool {
        canEditCart && cartItems.contains { Self.hasPositiveDiscount($0.discount) }
    }

    private var hasDiscountPermission: Bool {
        hasPermission([
            "business.sales.apply_discount",
            "sales.apply_discount"
        ])
    }

    var canStartNewOrder: Bool {
        guard quickSaleDraftIsAvailable else { return false }
        return (nativeSaleReads && editingReadSaleId != nil) || createdSale != nil || !cartItems.isEmpty || preview != nil || selectedCustomer != nil
    }

    var visiblePendingSales: [BusinessSale] {
        let currentSaleId = createdSale?.id.trimmingCharacters(in: .whitespacesAndNewlines)
        return pendingSales
            .filter { sale in
                if let currentSaleId, sale.id.trimmingCharacters(in: .whitespacesAndNewlines) == currentSaleId {
                    return false
                }
                return Self.isPendingForCart(sale)
            }
            .sorted { lhs, rhs in
                (lhs.createdAt ?? lhs.updatedAt ?? .distantPast) > (rhs.createdAt ?? rhs.updatedAt ?? .distantPast)
            }
    }

    var shouldShowPendingSalesGroup: Bool {
        isLoadingPendingSales || pendingSalesErrorMessage != nil || !visiblePendingSales.isEmpty
            || pendingSaleDeletionMessage != nil || hasUnresolvedPendingSaleDeletion
    }

    var pendingSalesSubtitle: String {
        let count = visiblePendingSales.count
        if pendingSalesErrorMessage != nil { return "Revisa el estado de ventas guardadas sin salir de venta rápida" }
        if isLoadingPendingSales && count == 0 { return "Buscando ventas guardadas sin interrumpir la venta actual" }
        if count == 1 { return "1 venta requiere seguimiento" }
        return "\(count) ventas requieren seguimiento"
    }

    var pendingSalesBadgeTitle: String {
        let count = visiblePendingSales.count
        if isLoadingPendingSales && count == 0 { return "Buscando" }
        if pendingSalesErrorMessage != nil { return "Revisar" }
        if count == 1 { return "1 pendiente" }
        return "\(min(count, 99)) pendientes"
    }

    func canDeletePendingSale(_ sale: BusinessSale) -> Bool {
        (!nativeSaleReads || (hasAuthorizedPendingSalesRead && pendingSales.contains(sale)
            && pendingSaleDeletionSurfaceIsCurrent && pendingSaleDeletion == nil && pendingSaleOutcomeAllowsDeletion(sale)
            && pendingSaleDeletionPhysicalRequest == nil && quickSaleDraftIsAvailable && !isCreatingSale
            && sale.organizationId == organizationId && sale.activityId == activityId)) &&
        deletingPendingSaleId == nil &&
        hasPermission(["business.sales.cancel", "sales.cancel"]) &&
        SaleStatusPresentation.canCancel(status: sale.status) &&
        Self.isPendingForCart(sale)
    }

    func isDeletingPendingSale(_ sale: BusinessSale) -> Bool {
        deletingPendingSaleId == sale.id
    }


    var isOrderLocked: Bool {
        createdSale != nil || orderState == .created || orderState == .creating
    }

    var canCollectCreatedSale: Bool {
        guard quickSaleDraftIsAvailable, canUseSaleCartReadState else { return false }
        guard let sale = createdSale else { return false }
        return !registeredSaleHasUnsavedChanges &&
        sale.isCollectableForOperationalFlow &&
        PaymentStatusPresentation.canCollect(status: sale.paymentStatus) &&
        (hasPaymentPermission || hasReceivablePermission)
    }

    var shouldShowCollectLockForCreatedSale: Bool {
        guard let sale = createdSale else { return false }
        return sale.needsCollection && sale.isCollectableForOperationalFlow && !canCollectCreatedSale
    }

    var canOpenCreatedSaleDocuments: Bool {
        guard quickSaleDraftIsAvailable, canUseSaleCartReadState else { return false }
        guard let sale = createdSale else { return false }
        if sale.hasElectronicDocumentRegistered {
            return hasPermission(documentViewPermissions)
        }
        return canIssueElectronicInvoiceForCreatedSale
    }

    var canIssueElectronicInvoiceForCreatedSale: Bool {
        guard quickSaleDraftIsAvailable, canUseSaleCartReadState else { return false }
        guard let sale = createdSale else { return false }
        return !registeredSaleHasUnsavedChanges &&
        BusinessDocumentStatusPresentation.isMissingElectronicDocument(sale.effectiveDocumentStatus) &&
        sale.canStartNewElectronicDocumentUnderPilotPolicy &&
        BusinessElectronicInvoiceCustomerPolicy.blockingMessageForInvoice(sale: sale) == nil &&
        hasPermission(electronicInvoiceIssuePermissions) &&
        !branchId.isEmpty &&
        !activityId.isEmpty
    }

    var createdSaleDocumentActionTitle: String {
        guard let sale = createdSale else { return "Ver comprobantes" }
        if canIssueElectronicInvoiceForCreatedSale {
            return "Emitir factura electrónica"
        }
        if BusinessDocumentStatusPresentation.isMissingElectronicDocument(sale.documentStatus) {
            return "Ver comprobantes"
        }
        return "Ver comprobante electrónico"
    }

    var createdSaleDocumentActionSystemImage: String {
        canIssueElectronicInvoiceForCreatedSale ? "doc.badge.plus" : "doc.text.magnifyingglass"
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

    private var electronicInvoiceIssuePermissions: [String] {
        [
            "business.documents.issue_electronic_invoice",
            "documents.issue_electronic_invoice",
            "documents.electronic_invoice.issue",
            "electronic_documents.issue",
            "business.electronic_documents.issue"
        ]
    }

    private var hasPaymentPermission: Bool {
        hasPermission([
            "business.payments.collect",
            "payments.collect",
            "business.payments.register",
            "payments.register"
        ])
    }

    private var hasReceivablePermission: Bool {
        hasPermission([
            "business.receivables.create",
            "receivables.create",
            "business.payments.mark_as_credit",
            "payments.mark_as_credit"
        ])
    }

    var customerIdForRequest: String? {
        guard let selectedCustomer else { return nil }
        return selectedCustomer.identificationType == .finalConsumer ? nil : selectedCustomer.id
    }

    var totalForDisplay: MoneyAmount? {
        createdSale?.totals.grandTotal ?? localCalculation.totals.grandTotal
    }

    var calculationStatusText: String? {
        guard createdSale == nil, !cartItems.isEmpty else { return nil }

        if isPreviewing {
            return "Validando total…"
        }

        if localCalculation.primaryWarning != nil {
            return nil
        }

        return nil
    }

    var createdSaleNeedsCollection: Bool {
        guard let sale = createdSale else { return false }
        return sale.needsCollection && sale.isCollectableForOperationalFlow
    }

    var createdSalePaymentStatusText: String {
        createdSale?.collectionState.displayName ?? PaymentStatusPresentation.displayName(createdSale?.paymentStatus)
    }

    var createdSaleDocumentStatusText: String {
        BusinessDocumentStatusPresentation.displayName(createdSale?.documentStatus ?? "not_required")
    }

    var createdSaleMessageStyle: NexoMessageStyle {
        createdSaleNeedsCollection ? .warning : .success
    }

    var startNewOrderConfirmationTitle: String {
        "Esta venta quedará sin cobrar"
    }

    var startNewOrderConfirmationMessage: String {
        "La venta fue registrada, pero todavía no se ha cobrado. Si continúas, aparecerá como venta sin cobrar y tendrás que cobrarla después."
    }

    func reloadEditingSaleDetail() async {
        guard nativeSaleReads else { return }
        await loadOwnedEditingSale(discardLocalChanges: true)
    }

    func loadEditingSaleDetailIfNeeded() async {
        if nativeSaleReads { await loadOwnedEditingSale(); return }
        guard let sale = createdSale else { return }
        guard sale.items.isEmpty else { return }
        guard !isCreatingSale else { return }

        isCreatingSale = true
        errorMessage = nil
        let legacyRead = UUID()
        legacyEditingReadId = legacyRead
        defer {
            if legacyEditingReadId == legacyRead {
                legacyEditingReadId = nil
                isCreatingSale = false
            }
        }

        do {
            let response = try await salesRepository.getSale(
                organizationId: organizationId,
                saleId: sale.id
            )
            guard !nativeSaleReads else { return }
            loadExistingSaleForEditing(response.sale)
        } catch let error as APIError {
            guard !nativeSaleReads else { return }
            handle(apiError: error)
        } catch {
            guard !nativeSaleReads else { return }
            errorMessage = "No se pudo cargar el detalle completo de la venta para edición: \(error.localizedDescription)"
        }
    }

    func loadPendingSalesIfNeeded() async {
        if nativeSaleReads {
            if hasAuthorizedPendingSalesRead, let lastPendingSalesLoadedAt,
               Date().timeIntervalSince(lastPendingSalesLoadedAt) < 20 { return }
            await loadOwnedPendingSales()
            return
        }
        guard salesHistoryRepository != nil else { return }
        if let lastPendingSalesLoadedAt, Date().timeIntervalSince(lastPendingSalesLoadedAt) < 20 {
            return
        }
        await refreshPendingSales()
    }

    func refreshPendingSales() async {
        if nativeSaleReads { await loadOwnedPendingSales(); return }
        guard let salesHistoryRepository else { return }
        guard hasPermission(["*", "business.sales.view", "sales.view"]) else { return }
        guard !isLoadingPendingSales else { return }

        isLoadingPendingSales = true
        pendingSalesErrorMessage = nil
        defer {
            if !nativeSaleReads {
                isLoadingPendingSales = false
                lastPendingSalesLoadedAt = Date()
            }
        }

        do {
            let response = try await salesHistoryRepository.searchSales(
                organizationId: organizationId,
                request: SalesHistorySearchRequest(
                    branchId: branchId,
                    statusValues: ["draft", "pending", "confirmed", "in_progress", "ready", "delivered"],
                    limit: 30
                )
            )
            guard !nativeSaleReads else { return }
            pendingSales = response.sales.filter(Self.isPendingForCart)
        } catch let error as APIError {
            guard !nativeSaleReads else { return }
            pendingSalesErrorMessage = error.userMessage
        } catch is CancellationError {
            // Ignore navigation refresh cancellation.
        } catch {
            guard !nativeSaleReads else { return }
            pendingSalesErrorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func deletePendingSale(_ sale: BusinessSale) async -> Bool {
        guard !nativeSaleReads, !Task.isCancelled else { return false }
        guard canDeletePendingSale(sale) else {
            pendingSalesErrorMessage = "No puedes eliminar esta venta pendiente con tu usuario o estado actual."
            return false
        }

        let saleId = sale.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !saleId.isEmpty else {
            pendingSalesErrorMessage = "No se encontró el identificador de la venta pendiente."
            return false
        }

        let operation = PendingSaleDeletionOperation(id: UUID(), saleId: saleId,
            organizationId: organizationId, branchId: branchId, activityId: activityId, revisions: revisions,
            key: .generate(prefix: "sale-pending-delete"),
            request: CancelSaleRequest(reason: "Eliminada desde ventas pendientes en Nexo Business"))
        let requestId = UUID()
        pendingSaleDeletion = operation
        pendingSaleDeletionPhysicalRequest = requestId
        deletingPendingSaleId = sale.id
        pendingSalesErrorMessage = nil
        infoMessage = nil

        defer { finishPendingSaleDeletionRequest(requestId) }

        do {
            _ = try await salesRepository.cancel(organizationId: operation.organizationId,
                saleId: operation.saleId, revisions: operation.revisions, idempotencyKey: operation.key,
                request: operation.request)
            guard !nativeSaleReads else { return false }
            pendingSaleDeletion = nil

            pendingSales.removeAll { $0.id == sale.id }
            infoMessage = "Venta eliminada de pendientes."
            return true
        } catch let error as APIError {
            guard !nativeSaleReads else { return false }
            pendingSaleDeletion = nil
            pendingSalesErrorMessage = error.userMessage
        } catch is CancellationError {
            guard !nativeSaleReads else { return false }
            pendingSaleDeletion = nil
            // Ignore navigation refresh cancellation.
        } catch {
            guard !nativeSaleReads else { return false }
            pendingSaleDeletion = nil
            pendingSalesErrorMessage = error.localizedDescription
        }

        return false
    }

    func pendingSaleReasonText(for sale: BusinessSale) -> String {
        if SaleStatusPresentation.requiresConfirmationBeforeCollection(status: sale.status) {
            return "Borrador: se confirma en Sales antes de cobrar."
        }
        if PaymentStatusPresentation.isPendingCollection(sale.paymentStatus) || PaymentStatusPresentation.canCollect(status: sale.paymentStatus) {
            return "Pendiente de cobro en Sales."
        }
        return "Requiere revisión operativa."
    }

    private static func isPendingForCart(_ sale: BusinessSale) -> Bool {
        guard !sale.isTerminalOperationally else { return false }
        if SaleStatusPresentation.requiresConfirmationBeforeCollection(status: sale.status) { return true }
        return sale.isCollectableForOperationalFlow && PaymentStatusPresentation.canCollect(status: sale.paymentStatus)
    }

    enum SaleChildUpdateSource: Equatable { case detail, pending, payment }
    struct SaleChildUpdateTicket: Equatable {
        fileprivate let id: UUID
        fileprivate let owner: UUID
        fileprivate let revisions: BusinessRevisions
        fileprivate let editingAccess: UInt64
        fileprivate let pendingAccess: UInt64
        let saleId: String
        let source: SaleChildUpdateSource
    }
    private var activeSaleChildUpdate: SaleChildUpdateTicket?
    private var saleChildUpdateRecipient: BusinessSale?

    private func childSaleMatchesScope(_ sale: BusinessSale) -> Bool {
        cartSaleMatchesScope(sale) && sale.organizationId == organizationId && sale.activityId == activityId
    }
    func beginSaleChildUpdate(for sale: BusinessSale, source: SaleChildUpdateSource) -> SaleChildUpdateTicket? {
        guard !Task.isCancelled, saleReadsCanPublish, !saleReadsChildPresented,
              !isCreatingSale, quickSaleDraftIsAvailable, childSaleMatchesScope(sale) else { return nil }
        switch source {
        case .detail:
            guard canUseSaleCartReadState, createdSale == sale else { return nil }
        case .payment:
            guard canCollectCreatedSale, createdSale == sale else { return nil }
        case .pending:
            guard hasAuthorizedPendingSalesRead, visiblePendingSales.contains(sale) else { return nil }
        }
        let ticket = SaleChildUpdateTicket(id: UUID(), owner: saleReadsOwner, revisions: revisions,
            editingAccess: editingReadAccess.generation, pendingAccess: pendingReadAccess.generation,
            saleId: sale.id, source: source)
        activeSaleChildUpdate = ticket
        saleChildUpdateRecipient = createdSale
        return ticket
    }
    func saleChildUpdateIsCurrent(_ ticket: SaleChildUpdateTicket) -> Bool {
        guard saleReadsCanPublish, activeSaleChildUpdate == ticket,
              ticket.owner == saleReadsOwner, ticket.revisions == revisions,
              ticket.editingAccess == editingReadAccess.generation,
              ticket.pendingAccess == pendingReadAccess.generation,
              !isCreatingSale, quickSaleDraftIsAvailable,
              createdSale == saleChildUpdateRecipient else { return false }
        // Route ownership is separate from the parent's mutation read stamp.
        // A detail child checks its own journal; after it writes, the parent must reread.
        switch ticket.source {
        case .detail:
            return saleCartReadProofIsCurrent && createdSale?.id == ticket.saleId && !editingReadAccess.isDenied
        case .payment:
            return saleCartReadProofIsCurrent && createdSale?.id == ticket.saleId
                && !editingReadAccess.isDenied && !registeredSaleHasUnsavedChanges
        case .pending:
            return !pendingReadAccess.isDenied
        }
    }
    func endSaleChildUpdate(_ ticket: SaleChildUpdateTicket?) {
        guard let ticket, activeSaleChildUpdate == ticket else { return }
        activeSaleChildUpdate = nil
        saleChildUpdateRecipient = nil
        retirePendingSalesRead()
    }
    @discardableResult
    func acceptSaleChildUpdate(_ sale: BusinessSale, from ticket: SaleChildUpdateTicket) -> Bool {
        guard !Task.isCancelled, saleChildUpdateIsCurrent(ticket) else {
            endSaleChildUpdate(ticket)
            return false
        }
        guard sale.id == ticket.saleId, childSaleMatchesScope(sale) else { return false }
        if ticket.source != .pending {
            createdSale = sale
            saleChildUpdateRecipient = sale
            infoMessage = createdSaleSummaryMessage(for: sale, replayed: false)
        }
        // Keep the presenting list row alive until dismissal; closing the route invalidates its read.
        return true
    }
    func canPublishCreatedSaleUpdate(_ sale: BusinessSale) -> Bool {
        saleReadsCanPublish && canUseSaleCartReadState && createdSale == sale && childSaleMatchesScope(sale)
    }


    func updateCreatedSale(_ sale: BusinessSale) {
        guard !nativeSaleReads, createdSale?.id == sale.id else { return }
        createdSale = sale
        infoMessage = createdSaleSummaryMessage(for: sale, replayed: false)
    }

    private enum RegisteredSaleEditStep {
        case update(BusinessMutationIdentity, BulkUpdateSaleItemsRequest)
        case add(BusinessMutationIdentity, BulkAddSaleItemsRequest)
        case remove(BusinessMutationIdentity, BulkRemoveSaleItemsRequest)
        case customer(BusinessMutationIdentity, UpdateSaleCustomerRequest)

        var idempotencyKey: IdempotencyKey {
            switch self {
            case let .update(identity, _), let .add(identity, _),
                 let .remove(identity, _), let .customer(identity, _):
                return identity.idempotencyKey
            }
        }
    }
    private struct RegisteredSaleEditOperation {
        let id: UUID
        let organizationId: String
        let branchId: String
        let activityId: String
        let revisions: BusinessRevisions
        let base: BusinessSale
        let cart: [SaleCartItem]
        let customerId: String?
        let customerSnapshot: BusinessSaleCustomerSnapshot?
        let steps: [RegisteredSaleEditStep]
    }
    private struct RegisteredSaleEditTicket {
        let id: UUID
        let owner: UUID
        let publication: UUID
        let access: UInt64
        let revisions: BusinessRevisions
    }
    private struct RegisteredSaleEditRecovery {
        let operationId: UUID
        let ticket: RegisteredSaleEditTicket
        let sale: BusinessSale
        let outcomeSnapshot: SaleCommandOutcomeStore.Snapshot?
    }
    private var pendingRegisteredSaleEdit: RegisteredSaleEditOperation?
    private var registeredSaleEditPhysicalRequest: UUID?
    private var registeredSaleEditWriteOutcomeKnown = false
    private var registeredSaleEditPublication = UUID()
    private var registeredSaleEditRecovery: RegisteredSaleEditRecovery?
    private var storedRegisteredSaleEditMessage: String?

    private var registeredSaleEditSurfaceIsCurrent: Bool {
        saleReadsCanPublish && !saleReadsChildPresented
    }
    var hasUnresolvedRegisteredSaleEdit: Bool { nativeSaleReads && pendingRegisteredSaleEdit != nil }
    var registeredSaleEditMessage: String? {
        guard nativeSaleReads, registeredSaleEditSurfaceIsCurrent else { return nil }
        if editingReadAccess.isDenied { return BusinessReadAccessState.restrictedMessage }
        if registeredSaleEditPhysicalRequest != nil { return "Comprobando los cambios de la venta…" }
        if let message = storedRegisteredSaleEditMessage { return message }
        return pendingRegisteredSaleEdit == nil ? nil : "La edición sigue sin confirmar. Algunos cambios pueden haberse guardado. Consulta la venta antes de continuar."
    }
    var canCheckRegisteredSaleEdit: Bool {
        registeredSaleEditSurfaceIsCurrent && pendingRegisteredSaleEdit != nil
            && registeredSaleEditPhysicalRequest == nil && !isCreatingSale
    }
    var canUseCheckedRegisteredSale: Bool {
        guard registeredSaleEditWriteOutcomeKnown, registeredSaleEditPhysicalRequest == nil, !isCreatingSale,
              let recovery = registeredSaleEditRecovery, let operation = pendingRegisteredSaleEdit else { return false }
        return recovery.operationId == operation.id && !editingReadAccess.isDenied
            && registeredSaleEditPublicationIsCurrent(recovery.ticket, operation: operation)
            && registeredSaleEditRecoveryOutcomeIsCurrent(recovery, operation: operation)
    }
    // The journal holds the whole sequence, using its first frozen wire key.
    // Remaining identities stay in this operation; nothing is queued for replay.
    private func beginRegisteredSaleEditOutcome(_ operation: RegisteredSaleEditOperation) throws {
        guard let commandOutcomeStore else { return }
        guard editingReadSaleId == operation.base.id, hasAuthorizedEditingSaleRead,
              let expected = editingOutcomeReadSnapshot, !expected.isPending,
              let first = operation.steps.first else { throw SaleCommandOutcomeStore.StoreError.staleRead }
        try commandOutcomeStore.begin(organizationId: operation.organizationId, saleId: operation.base.id,
            owner: operation.id, command: .edit, idempotencyKey: first.idempotencyKey, expectedSnapshot: expected)
    }
    private func ownsRegisteredSaleEditOutcome(_ operation: RegisteredSaleEditOperation) -> Bool {
        guard let commandOutcomeStore else { return true }
        guard let current = try? commandOutcomeStore.snapshot(organizationId: operation.organizationId,
            saleId: operation.base.id) else { return false }
        return current == SaleCommandOutcomeStore.Snapshot(owner: operation.id, isPending: true)
    }
    private func registeredSaleEditOutcomeAllowsDispatch(_ operation: RegisteredSaleEditOperation) -> Bool {
        guard commandOutcomeStore != nil else { return canUseSaleCartReadState }
        // Only this in-flight operation may use its original read while it owns the claim.
        // Public edit/payment/document gates continue requiring a nonpending read stamp.
        return pendingRegisteredSaleEdit?.id == operation.id && saleCartReadProofIsCurrent
            && editingReadSaleId == operation.base.id && ownsRegisteredSaleEditOutcome(operation)
    }
    private func registeredSaleEditRecoveryOutcomeIsCurrent(_ recovery: RegisteredSaleEditRecovery,
        operation: RegisteredSaleEditOperation) -> Bool {
        guard commandOutcomeStore != nil else {
            return saleOutcomeSnapshotIsCurrent(recovery.outcomeSnapshot, saleId: recovery.sale.id)
        }
        guard let expected = recovery.outcomeSnapshot, expected.owner == operation.id else { return false }
        return saleOutcomeSnapshotIsCurrent(expected, saleId: operation.base.id, allowPending: true)
    }
    private func completeRegisteredSaleEditOutcome(_ operation: RegisteredSaleEditOperation) throws
        -> SaleCommandOutcomeStore.Snapshot? {
        guard let commandOutcomeStore else { return nil }
        let current = try commandOutcomeStore.snapshot(organizationId: operation.organizationId, saleId: operation.base.id)
        guard current.owner == operation.id else { throw SaleCommandOutcomeStore.StoreError.ownerMismatch }
        // An earlier persistence attempt may have written its completion before failing
        // metadata/readback. Only an explicit, fresh, acknowledged recovery may adopt it.
        if !current.isPending { return current }
        return try commandOutcomeStore.complete(organizationId: operation.organizationId,
            saleId: operation.base.id, owner: operation.id)
    }
    private func retireRegisteredSaleEditPublication() {
        registeredSaleEditPublication = UUID()
        registeredSaleEditRecovery = nil
        storedRegisteredSaleEditMessage = nil
        // Publication retirement cannot undo a mutation already dispatched.
    }
    private func registeredSaleEditPublicationIsCurrent(_ ticket: RegisteredSaleEditTicket,
        operation: RegisteredSaleEditOperation) -> Bool {
        registeredSaleEditSurfaceIsCurrent && pendingRegisteredSaleEdit?.id == operation.id
            && ticket.owner == saleReadsOwner && ticket.publication == registeredSaleEditPublication
            && ticket.access == editingReadAccess.generation && ticket.revisions == revisions
            && operation.organizationId == organizationId && operation.branchId == branchId
            && operation.activityId == activityId
    }
    private func registeredSaleEditRequestIsCurrent(_ ticket: RegisteredSaleEditTicket,
        operation: RegisteredSaleEditOperation) -> Bool {
        !Task.isCancelled && registeredSaleEditPhysicalRequest == ticket.id
            && registeredSaleEditPublicationIsCurrent(ticket, operation: operation)
    }
    private func registeredSaleEditDraftIsCurrent(_ operation: RegisteredSaleEditOperation) -> Bool {
        registeredSaleEditOutcomeAllowsDispatch(operation) && !editingReadAccess.isDenied
            && operation.revisions == revisions && operation.base == createdSale
            && operation.cart == cartItems && operation.customerId == customerIdForRequest
            && operation.customerSnapshot == customerSnapshotForRequest()
    }
    private func registeredSaleEditReceiptMatches(_ sale: BusinessSale,
        operation: RegisteredSaleEditOperation) -> Bool {
        sale.id == operation.base.id && childSaleMatchesScope(sale)
            && validRegisteredSaleItemIds(sale.items.map(\.id))
    }
    private func validRegisteredSaleItemIds(_ ids: [String]) -> Bool {
        Set(ids).count == ids.count && ids.allSatisfy {
            !$0.isEmpty && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
    private func makeRegisteredSaleEditOperation(_ sale: BusinessSale) -> RegisteredSaleEditOperation? {
        let active = sale.items.filter(\.isActiveForCartEditing)
        guard validRegisteredSaleItemIds(sale.items.map(\.id)),
              validRegisteredSaleItemIds(cartItems.map(\.id)) else { return nil }
        let original = Dictionary(uniqueKeysWithValues: active.map { ($0.id, SaleCartItem(existingSaleItem: $0)) })
        let desiredIds = Set(cartItems.map(\.id))
        let updated = cartItems.filter { original[$0.id] != nil && original[$0.id] != $0 }
        let added = cartItems.filter { original[$0.id] == nil }
        let removed = active.map(\.id).filter { !desiredIds.contains($0) }
        let reason = "Corrección de productos antes de emitir factura electrónica"
        var steps: [RegisteredSaleEditStep] = []
        if !updated.isEmpty {
            let identity = BusinessMutationIdentity.generate(prefix: "sale-items-update")
            steps.append(.update(identity, BulkUpdateSaleItemsRequest(requestId: identity.requestId, reason: reason,
                catalogRevision: revisions.catalogRevision, taxConfigurationRevision: revisions.taxConfigurationRevision,
                items: updated.map { BulkUpdateSaleItemRequest(saleItemId: $0.id, replacement: saleItemRequest(for: $0)) })))
        }
        if !added.isEmpty {
            let identity = BusinessMutationIdentity.generate(prefix: "sale-items-add")
            steps.append(.add(identity, BulkAddSaleItemsRequest(requestId: identity.requestId,
                catalogRevision: revisions.catalogRevision, taxConfigurationRevision: revisions.taxConfigurationRevision,
                items: added.map { saleItemRequest(for: $0) })))
        }
        if !removed.isEmpty {
            let identity = BusinessMutationIdentity.generate(prefix: "sale-items-remove")
            steps.append(.remove(identity, BulkRemoveSaleItemsRequest(requestId: identity.requestId, reason: reason,
                catalogRevision: revisions.catalogRevision, taxConfigurationRevision: revisions.taxConfigurationRevision,
                saleItemIds: removed)))
        }
        if registeredSaleCustomerChanged(from: sale) {
            let identity = BusinessMutationIdentity.generate(prefix: "sale-customer-update")
            steps.append(.customer(identity, UpdateSaleCustomerRequest(requestId: identity.requestId,
                customerId: customerIdForRequest, customerSnapshot: customerSnapshotForRequest(),
                reason: "Corrección de cliente antes de emitir factura electrónica")))
        }
        return RegisteredSaleEditOperation(id: UUID(), organizationId: organizationId, branchId: branchId,
            activityId: activityId, revisions: revisions, base: sale, cart: cartItems,
            customerId: customerIdForRequest, customerSnapshot: customerSnapshotForRequest(), steps: steps)
    }
    private func beginRegisteredSaleEditRequest() -> RegisteredSaleEditTicket {
        let ticket = RegisteredSaleEditTicket(id: UUID(), owner: saleReadsOwner,
            publication: registeredSaleEditPublication, access: editingReadAccess.generation, revisions: revisions)
        registeredSaleEditPhysicalRequest = ticket.id
        registeredSaleEditRecovery = nil
        storedRegisteredSaleEditMessage = nil
        isCreatingSale = true
        return ticket
    }
    private func finishRegisteredSaleEditRequest(_ ticket: RegisteredSaleEditTicket) {
        guard registeredSaleEditPhysicalRequest == ticket.id else { return }
        registeredSaleEditPhysicalRequest = nil
        isCreatingSale = false
        if ticket.owner == saleReadsOwner, ticket.publication == registeredSaleEditPublication,
           orderState == .creating { orderState = .created }
    }
    private func saveOwnedRegisteredSaleChanges() async {
        guard !Task.isCancelled, registeredSaleEditSurfaceIsCurrent, quickSaleDraftIsAvailable,
              activeSaleChildUpdate == nil, canUseSaleCartReadState, !editingReadAccess.isDenied,
              canSaveRegisteredSaleChanges, let sale = createdSale, childSaleMatchesScope(sale),
              let operation = makeRegisteredSaleEditOperation(sale) else { return }
        guard !operation.steps.isEmpty else { return }
        do { try beginRegisteredSaleEditOutcome(operation) }
        catch {
            storedRegisteredSaleEditMessage = "No se pudo reservar la edición. Consulta el estado de la venta antes de continuar."
            errorMessage = storedRegisteredSaleEditMessage
            return
        }
        pendingRegisteredSaleEdit = operation
        registeredSaleEditWriteOutcomeKnown = false
        let ticket = beginRegisteredSaleEditRequest()
        orderState = .creating
        errorMessage = nil
        infoMessage = nil
        retirePendingSalesRead()
        defer { finishRegisteredSaleEditRequest(ticket) }
        var latest = sale
        do {
            for step in operation.steps {
                guard registeredSaleEditRequestIsCurrent(ticket, operation: operation),
                      registeredSaleEditDraftIsCurrent(operation) else { return }
                let response: QuickSaleResponse
                registeredSaleEditWriteOutcomeKnown = false
                switch step {
                case let .update(identity, request):
                    response = try await salesRepository.bulkUpdateItems(organizationId: operation.organizationId,
                        saleId: operation.base.id, revisions: operation.revisions,
                        idempotencyKey: identity.idempotencyKey, request: request)
                case let .add(identity, request):
                    response = try await salesRepository.bulkAddItems(organizationId: operation.organizationId,
                        saleId: operation.base.id, revisions: operation.revisions,
                        idempotencyKey: identity.idempotencyKey, request: request)
                case let .remove(identity, request):
                    response = try await salesRepository.bulkRemoveItems(organizationId: operation.organizationId,
                        saleId: operation.base.id, revisions: operation.revisions,
                        idempotencyKey: identity.idempotencyKey, request: request)
                case let .customer(identity, request):
                    response = try await salesRepository.updateCustomer(organizationId: operation.organizationId,
                        saleId: operation.base.id, revisions: operation.revisions,
                        idempotencyKey: identity.idempotencyKey, request: request)
                }
                // Record completion of the issued request even if its publication owner retired.
                // A GET cannot establish this fact after a transport error or an invalid receipt.
                if registeredSaleEditPhysicalRequest == ticket.id, pendingRegisteredSaleEdit?.id == operation.id,
                   ownsRegisteredSaleEditOutcome(operation),
                   registeredSaleEditReceiptMatches(response.sale, operation: operation) {
                    registeredSaleEditWriteOutcomeKnown = true
                }
                guard registeredSaleEditRequestIsCurrent(ticket, operation: operation),
                      registeredSaleEditDraftIsCurrent(operation) else { return }
                guard registeredSaleEditReceiptMatches(response.sale, operation: operation),
                      response.sale.isEditableForOperationalChanges else {
                    storedRegisteredSaleEditMessage = "La respuesta no confirma una venta editable en este contexto. Consulta su estado."
                    return
                }
                latest = response.sale
            }
            let completedOutcome = try completeRegisteredSaleEditOutcome(operation)
            editingOutcomeReadSnapshot = completedOutcome
            applySavedRegisteredSale(latest, desiredCartItems: operation.cart)
            pendingRegisteredSaleEdit = nil
            orderState = .created
        } catch {
            guard registeredSaleEditRequestIsCurrent(ticket, operation: operation) else { return }
            handleRegisteredSaleEditFailure(error)
        }
    }
    private func handleRegisteredSaleEditFailure(_ error: Error) {
        registeredSaleEditRecovery = nil
        if BusinessReadAccessState.isDenial(error) {
            editingReadAccess.deny()
            retireEditingSaleRead()
            storedRegisteredSaleEditMessage = BusinessReadAccessState.restrictedMessage
        } else {
            storedRegisteredSaleEditMessage = "La edición no está confirmada. Algunos cambios pueden haberse guardado. Consulta la venta antes de continuar."
        }
    }
    func checkRegisteredSaleEdit() async {
        guard !Task.isCancelled, canCheckRegisteredSaleEdit, let operation = pendingRegisteredSaleEdit else { return }
        let ticket = beginRegisteredSaleEditRequest()
        let outcomeSnapshot = try? commandOutcomeStore?.snapshot(organizationId: operation.organizationId, saleId: operation.base.id)
        defer { finishRegisteredSaleEditRequest(ticket) }
        do {
            let response = try await salesRepository.getSale(organizationId: operation.organizationId, saleId: operation.base.id)
            guard registeredSaleEditRequestIsCurrent(ticket, operation: operation) else { return }
            if let outcomeSnapshot, !saleOutcomeSnapshotIsCurrent(outcomeSnapshot, saleId: operation.base.id, allowPending: true) {
                storedRegisteredSaleEditMessage = "La venta cambió durante la consulta. Consulta de nuevo su estado; la edición sigue bloqueada."
                return
            }
            guard registeredSaleEditReceiptMatches(response.sale, operation: operation) else {
                storedRegisteredSaleEditMessage = "El detalle recibido no corresponde a esta venta. Vuelve a consultarlo."
                return
            }
            guard editingReadAccess.acceptRead(ticket.access) else { return }
            registeredSaleEditRecovery = RegisteredSaleEditRecovery(operationId: operation.id, ticket: ticket, sale: response.sale, outcomeSnapshot: outcomeSnapshot)
            storedRegisteredSaleEditMessage = registeredSaleEditWriteOutcomeKnown
                ? (registeredSaleEditRecovery.map { registeredSaleEditRecoveryOutcomeIsCurrent($0, operation: operation) } == true
                    ? "Estado consultado. Carga esta versión para revisar los cambios guardados; se descartarán los cambios locales pendientes."
                    : "Estado consultado, pero hay una operación pendiente o no se pudo verificar su estado. La edición permanece bloqueada.")
                : "Estado consultado, pero la última escritura sigue sin confirmar. La edición permanece bloqueada hasta conciliar esa operación; una consulta no demuestra que haya terminado."
        } catch {
            guard registeredSaleEditRequestIsCurrent(ticket, operation: operation) else { return }
            handleRegisteredSaleEditFailure(error)
        }
    }
    func useCheckedRegisteredSale() {
        guard !Task.isCancelled, canUseCheckedRegisteredSale, let recovery = registeredSaleEditRecovery,
              let operation = pendingRegisteredSaleEdit else { return }
        let completedOutcome: SaleCommandOutcomeStore.Snapshot?
        do { completedOutcome = try completeRegisteredSaleEditOutcome(operation) }
        catch {
            registeredSaleEditRecovery = nil
            storedRegisteredSaleEditMessage = "No se pudo confirmar el estado guardado. La edición permanece bloqueada; vuelve a consultarla."
            return
        }
        pendingRegisteredSaleEdit = nil
        registeredSaleEditRecovery = nil
        storedRegisteredSaleEditMessage = nil
        editingReadSaleId = recovery.sale.id
        editingOutcomeReadSnapshot = commandOutcomeStore == nil ? recovery.outcomeSnapshot : completedOutcome
        editingReadTicket = nil
        editingReadProof = CartSaleReadTicket(id: recovery.ticket.id, owner: recovery.ticket.owner,
            revisions: recovery.ticket.revisions, access: recovery.ticket.access, saleId: recovery.sale.id)
        quickSaleCreatedId = nil
        quickSaleCreatedOwner = nil
        loadExistingSaleForEditing(recovery.sale)
        retirePendingSalesRead()
        infoMessage = "Se cargó el estado consultado. Revisa los productos y el cliente antes de realizar nuevos cambios."
    }
    func saveRegisteredSaleChanges() async {
        if nativeSaleReads { await saveOwnedRegisteredSaleChanges(); return }
        guard !Task.isCancelled, !isCreatingSale else { return }
        guard let sale = createdSale else {
            errorMessage = "No hay una venta registrada para actualizar."
            return
        }

        guard canSaveRegisteredSaleChanges else {
            errorMessage = registeredSaleEditBlockedMessage ?? "No hay cambios de productos pendientes."
            return
        }

        guard validateCart(showErrors: true) else { return }

        guard let operation = makeRegisteredSaleEditOperation(sale) else { return }
        pendingRegisteredSaleEdit = operation
        let legacyTicket = beginRegisteredSaleEditRequest()
        let desiredCartItems = cartItems
        isCreatingSale = true
        orderState = .creating
        errorMessage = nil
        infoMessage = "Guardando cambios de venta…"

        defer {
            finishRegisteredSaleEditRequest(legacyTicket)
            if !nativeSaleReads {
                pendingRegisteredSaleEdit = nil
                orderState = .created
            }
        }

        do {
            let latestSale = try await persistRegisteredSaleChanges(
                baseSale: sale,
                desiredCartItems: desiredCartItems
            )
            guard !nativeSaleReads else { return }
            applySavedRegisteredSale(latestSale, desiredCartItems: desiredCartItems)
        } catch let error as APIError {
            guard !nativeSaleReads else { return }
            guard error.isBusinessRevisionConflict else {
                guard !nativeSaleReads else { return }
                orderState = .created
                handle(apiError: error)
                return
            }

            guard await refreshBusinessContextAfterRevisionConflict(allowNativeSaleReads: false) else {
                guard !nativeSaleReads else { return }
                orderState = .created
                handle(apiError: error)
                return
            }

            do {
                let freshSale = try await salesRepository.getSale(
                    organizationId: organizationId,
                    saleId: sale.id
                ).sale
                guard !nativeSaleReads else { return }
                let enrichedFreshSale = freshSale.withLocalCartTaxProfileFallback(from: desiredCartItems)
                createdSale = enrichedFreshSale

                let retriedSale = try await persistRegisteredSaleChanges(
                    baseSale: enrichedFreshSale,
                    desiredCartItems: desiredCartItems
                )
                guard !nativeSaleReads else { return }
                applySavedRegisteredSale(retriedSale, desiredCartItems: desiredCartItems)
                infoMessage = "Contexto actualizado y cambios guardados. Ahora puedes cobrar o emitir factura con la venta corregida."
            } catch let retryError as APIError {
                guard !nativeSaleReads else { return }
                orderState = .created
                handle(apiError: retryError)
            } catch {
                guard !nativeSaleReads else { return }
                orderState = .created
                errorMessage = error.localizedDescription
            }
        } catch {
            guard !nativeSaleReads else { return }
            orderState = .created
            errorMessage = error.localizedDescription
        }
    }

    private func persistRegisteredSaleChanges(
        baseSale sale: BusinessSale,
        desiredCartItems: [SaleCartItem]
    ) async throws -> BusinessSale {
        guard !nativeSaleReads, !Task.isCancelled else { throw CancellationError() }
        let activeSaleItems = sale.items.filter(\.isActiveForCartEditing)
        let originalSaleItemIds = Set(activeSaleItems.map(\.id))
        let currentCartIds = Set(desiredCartItems.map(\.id))
        let latestCartById = Dictionary(uniqueKeysWithValues: activeSaleItems.map { saleItem in
            (saleItem.id, SaleCartItem(existingSaleItem: saleItem))
        })

        let existingCartItems = desiredCartItems.filter { item in
            originalSaleItemIds.contains(item.id) && latestCartById[item.id] != item
        }
        let newCartItems = desiredCartItems.filter { !originalSaleItemIds.contains($0.id) }
        let removedIds = activeSaleItems.map(\.id).filter { !currentCartIds.contains($0) }

        var latestSale = sale
        let reason = "Corrección de productos antes de emitir factura electrónica"

        if !existingCartItems.isEmpty {
            guard !nativeSaleReads, !Task.isCancelled else { throw CancellationError() }
            registeredSaleEditWriteOutcomeKnown = false
            let identity = BusinessMutationIdentity.generate(prefix: "sale-items-update")
            let response = try await salesRepository.bulkUpdateItems(
                organizationId: organizationId,
                saleId: latestSale.id,
                revisions: revisions,
                idempotencyKey: identity.idempotencyKey,
                request: BulkUpdateSaleItemsRequest(
                    requestId: identity.requestId,
                    reason: reason,
                    catalogRevision: revisions.catalogRevision,
                    taxConfigurationRevision: revisions.taxConfigurationRevision,
                    items: existingCartItems.map { item in
                        BulkUpdateSaleItemRequest(
                            saleItemId: item.id,
                            replacement: saleItemRequest(for: item)
                        )
                    }
                )
            )
            if let operation = pendingRegisteredSaleEdit, registeredSaleEditReceiptMatches(response.sale, operation: operation) {
                registeredSaleEditWriteOutcomeKnown = true
            }
            guard !nativeSaleReads, !Task.isCancelled else { throw CancellationError() }
            latestSale = response.sale
        }

        if !newCartItems.isEmpty {
            guard !nativeSaleReads, !Task.isCancelled else { throw CancellationError() }
            registeredSaleEditWriteOutcomeKnown = false
            let identity = BusinessMutationIdentity.generate(prefix: "sale-items-add")
            let response = try await salesRepository.bulkAddItems(
                organizationId: organizationId,
                saleId: latestSale.id,
                revisions: revisions,
                idempotencyKey: identity.idempotencyKey,
                request: BulkAddSaleItemsRequest(
                    requestId: identity.requestId,
                    catalogRevision: revisions.catalogRevision,
                    taxConfigurationRevision: revisions.taxConfigurationRevision,
                    items: newCartItems.map { saleItemRequest(for: $0) }
                )
            )
            if let operation = pendingRegisteredSaleEdit, registeredSaleEditReceiptMatches(response.sale, operation: operation) {
                registeredSaleEditWriteOutcomeKnown = true
            }
            guard !nativeSaleReads, !Task.isCancelled else { throw CancellationError() }
            latestSale = response.sale
        }

        if !removedIds.isEmpty {
            guard !nativeSaleReads, !Task.isCancelled else { throw CancellationError() }
            registeredSaleEditWriteOutcomeKnown = false
            let identity = BusinessMutationIdentity.generate(prefix: "sale-items-remove")
            let response = try await salesRepository.bulkRemoveItems(
                organizationId: organizationId,
                saleId: latestSale.id,
                revisions: revisions,
                idempotencyKey: identity.idempotencyKey,
                request: BulkRemoveSaleItemsRequest(
                    requestId: identity.requestId,
                    reason: reason,
                    catalogRevision: revisions.catalogRevision,
                    taxConfigurationRevision: revisions.taxConfigurationRevision,
                    saleItemIds: removedIds
                )
            )
            if let operation = pendingRegisteredSaleEdit, registeredSaleEditReceiptMatches(response.sale, operation: operation) {
                registeredSaleEditWriteOutcomeKnown = true
            }
            guard !nativeSaleReads, !Task.isCancelled else { throw CancellationError() }
            latestSale = response.sale
        }

        if registeredSaleCustomerChanged(from: latestSale) {
            guard !nativeSaleReads, !Task.isCancelled else { throw CancellationError() }
            registeredSaleEditWriteOutcomeKnown = false
            let identity = BusinessMutationIdentity.generate(prefix: "sale-customer-update")
            let response = try await salesRepository.updateCustomer(
                organizationId: organizationId,
                saleId: latestSale.id,
                revisions: revisions,
                idempotencyKey: identity.idempotencyKey,
                request: UpdateSaleCustomerRequest(
                    requestId: identity.requestId,
                    customerId: customerIdForRequest,
                    customerSnapshot: customerSnapshotForRequest(),
                    reason: "Corrección de cliente antes de emitir factura electrónica"
                )
            )
            if let operation = pendingRegisteredSaleEdit, registeredSaleEditReceiptMatches(response.sale, operation: operation) {
                registeredSaleEditWriteOutcomeKnown = true
            }
            guard !nativeSaleReads, !Task.isCancelled else { throw CancellationError() }
            latestSale = response.sale
        }

        return latestSale
    }

    private func applySavedRegisteredSale(
        _ latestSale: BusinessSale,
        desiredCartItems: [SaleCartItem]
    ) {
        let enrichedSale = latestSale.withLocalCartTaxProfileFallback(from: desiredCartItems)
        createdSale = enrichedSale
        realignCartItemsWithCreatedSale(enrichedSale)
        preview = nil
        registeredSaleHasUnsavedChanges = false
        originalRegisteredCartItems = cartItems
        hydrateDiscountDraftFromCartItems()
        isPreviewDirty = false
        recalculateLocalCalculation()
        infoMessage = "Cambios guardados. Ahora puedes cobrar o emitir factura con la venta corregida."
    }

    func recalculateLocalTotalsIfNeeded() {
        recalculateLocalCalculation()
    }

    func selectCustomer(_ customer: BusinessCustomer) {
        guard ensureOrderIsEditable() else { return }
        selectedCustomer = customer
        errorMessage = nil
        if createdSale != nil {
            preview = nil
            isPreviewDirty = false
            registeredSaleHasUnsavedChanges = true
            recalculateLocalCalculation()
            infoMessage = "Cliente actualizado localmente. Guarda los cambios de la venta para persistirlo."
        } else {
            markCalculationDirty(shouldScheduleAutomaticPreview: true)
        }
    }

    func clearCustomer() {
        guard ensureOrderIsEditable() else { return }
        selectedCustomer = createdSale == nil ? nil : BusinessCustomerPresentation.finalConsumer
        errorMessage = nil
        if createdSale != nil {
            preview = nil
            isPreviewDirty = false
            registeredSaleHasUnsavedChanges = true
            recalculateLocalCalculation()
            infoMessage = "Cliente marcado como consumidor final localmente. Guarda los cambios de la venta para persistirlo."
        } else {
            markCalculationDirty(shouldScheduleAutomaticPreview: true)
        }
    }

    func updateLineNote(cartItemId: String, note: String) {
        guard ensureOrderIsEditable() else { return }
        guard let index = cartItems.firstIndex(where: { $0.id == cartItemId }) else { return }
        cartItems[index].note = note
        errorMessage = nil
        markCalculationDirty(shouldScheduleAutomaticPreview: false)
    }

    func lineNote(for cartItemId: String) -> String {
        cartItems.first(where: { $0.id == cartItemId })?.note ?? ""
    }

    func updateTaxTreatment(cartItemId: String, taxTreatment: SaleLineTaxTreatmentOption) {
        guard ensureOrderIsEditable() else { return }
        guard let index = cartItems.firstIndex(where: { $0.id == cartItemId }) else { return }
        cartItems[index].taxTreatment = taxTreatment
        errorMessage = nil
        markCalculationDirty(shouldScheduleAutomaticPreview: true)
    }

    func taxTreatment(for cartItemId: String) -> SaleLineTaxTreatmentOption {
        cartItems.first(where: { $0.id == cartItemId })?.taxTreatment ?? .defaultForNewLine()
    }

    func lineDiscount(for cartItemId: String) -> String {
        cartItems.first(where: { $0.id == cartItemId })?.discount?.amount ?? ""
    }

    func updateLineDiscount(cartItemId: String, discount: String) {
        guard ensureOrderIsEditable() else { return }
        guard hasDiscountPermission else {
            errorMessage = "No tienes permiso para aplicar descuentos."
            return
        }
        guard let index = cartItems.firstIndex(where: { $0.id == cartItemId }) else { return }
        let normalized = discount.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        if normalized.isEmpty {
            cartItems[index].discount = nil
        } else if let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")), value >= .zero {
            cartItems[index].discount = MoneyAmount(amount: formatMoney(value))
        } else {
            errorMessage = "El descuento debe ser un valor válido."
            return
        }
        markCalculationDirty(shouldScheduleAutomaticPreview: true)
    }

    func isSelectedForDiscount(_ cartItemId: String) -> Bool {
        selectedDiscountItemIds.contains(cartItemId)
    }

    func toggleDiscountSelection(_ cartItemId: String) {
        guard ensureOrderIsEditable() else { return }
        if selectedDiscountItemIds.contains(cartItemId) {
            selectedDiscountItemIds.remove(cartItemId)
        } else {
            selectedDiscountItemIds.insert(cartItemId)
        }

        normalizeDiscountSelectionAfterCartMutation()
        if discountTarget == .selectedItems, canApplyDiscount {
            applyDiscountDraft()
        } else {
            recalculateLocalCalculation()
        }
    }

    func applyDiscountDraft() {
        guard ensureOrderIsEditable() else { return }
        guard hasDiscountPermission else {
            errorMessage = "No tienes permiso para aplicar descuentos."
            return
        }
        guard let value = normalizedDiscountValue() else {
            errorMessage = "Ingresa un descuento válido."
            return
        }
        let targetIds: Set<String> = discountTarget == .wholeSale ? Set(cartItems.map(\.id)) : selectedDiscountItemIds
        guard !targetIds.isEmpty else {
            errorMessage = "Selecciona al menos un ítem para aplicar el descuento."
            return
        }
        let indexes = cartItems.indices.filter { targetIds.contains(cartItems[$0].id) }
        let grossByIndex = indexes.map { index in (index, grossAmount(for: cartItems[index])) }
        let totalGross = grossByIndex.reduce(Decimal.zero) { $0 + $1.1 }
        guard totalGross > .zero else {
            errorMessage = "No se pudo calcular la base del descuento."
            return
        }
        let totalDiscount: Decimal
        switch discountType {
        case .percentage:
            guard value <= Decimal(100) else {
                errorMessage = "El porcentaje no puede superar 100%."
                return
            }
            totalDiscount = totalGross * value / Decimal(100)
        case .value:
            guard value <= totalGross else {
                errorMessage = "El descuento no puede superar el subtotal seleccionado."
                return
            }
            totalDiscount = value
        }
        guard totalDiscount >= .zero else {
            errorMessage = "El descuento no puede ser negativo."
            return
        }
        var remaining = totalDiscount
        for pair in grossByIndex.dropLast() {
            let index = pair.0
            let gross = pair.1
            let allocated = min(gross, roundMoney(totalDiscount * gross / totalGross))
            cartItems[index].discount = allocated > .zero ? MoneyAmount(amount: formatMoney(allocated)) : nil
            remaining -= allocated
        }
        if let last = grossByIndex.last {
            let index = last.0
            let allocated = min(last.1, max(.zero, remaining))
            cartItems[index].discount = allocated > .zero ? MoneyAmount(amount: formatMoney(allocated)) : nil
        }
        markCalculationDirty(shouldScheduleAutomaticPreview: false)
        infoMessage = "Descuento aplicado."
    }

    func clearDiscounts() {
        guard ensureOrderIsEditable() else { return }
        cartItems = cartItems.map { item in
            var copy = item
            copy.discount = nil
            return copy
        }
        discountValue = ""
        discountReason = ""
        selectedDiscountItemIds = []
        markCalculationDirty(shouldScheduleAutomaticPreview: false)
        infoMessage = "Descuentos eliminados."
    }

    func searchCatalog() async {
        if nativeCatalogRead { await searchOwnedCatalog(); return }
        guard canSearchCatalog else {
            errorMessage = registeredSaleEditBlockedMessage ?? "Esta venta ya fue registrada y no se puede editar desde aquí."
            return
        }

        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !query.isEmpty else {
            searchResults = []
            errorMessage = "Busca por nombre, SKU o código."
            return
        }

        guard validateOperationalContext() else { return }
        guard !isSearching else { return }

        isSearching = true
        errorMessage = nil
        infoMessage = nil

        defer {
            if !nativeCatalogRead { isSearching = false }
        }

        do {
            let response = try await catalogRepository.search(
                organizationId: organizationId,
                branchId: branchId,
                activityId: activityId,
                catalogRevision: revisions.catalogRevision,
                query: query,
                limit: 25
            )

            guard !nativeCatalogRead else { return }
            searchResults = response.items
            if response.items.isEmpty {
                infoMessage = "No encontramos productos activos en tu negocio. Buscando sugerencias de Nexo…"
                await searchSuggestedCatalog(query: query)
            } else {
                suggestionResults = []
                infoMessage = nil
            }
        } catch let error as APIError {
            guard !nativeCatalogRead else { return }
            handle(apiError: error)
        } catch {
            guard !nativeCatalogRead else { return }
            errorMessage = error.localizedDescription
        }
    }

    func clearSearch() {
        retireCatalogRead()
        guard ensureOrderIsEditable() else { return }

        searchQuery = ""
        searchResults = []
        suggestionResults = []
        errorMessage = nil
        infoMessage = nil
    }

    private func searchSuggestedCatalog(query: String) async {
        guard !isSearchingSuggestions else { return }

        isSearchingSuggestions = true
        defer { if !nativeCatalogRead { isSearchingSuggestions = false } }

        do {
            let response = try await catalogRepository.searchSuggestions(
                organizationId: organizationId,
                query: query,
                limit: 12
            )
            guard !nativeCatalogRead else { return }
            suggestionResults = response.templates
            if response.templates.isEmpty {
                infoMessage = "No encontramos productos activos ni sugerencias para esa búsqueda."
            } else {
                infoMessage = "Encontramos sugerencias de Nexo. Cópialas a tu negocio antes de vender."
            }
        } catch let error as APIError {
            guard !nativeCatalogRead else { return }
            suggestionResults = []
            errorMessage = error.userMessage
        } catch {
            guard !nativeCatalogRead else { return }
            suggestionResults = []
            errorMessage = error.localizedDescription
        }
    }

    func adoptSuggestion(_ suggestion: PlatformCatalogTemplateSuggestion) async {
        if nativeCatalogRead { await adoptOwnedSuggestion(suggestion); return }
        guard ensureOrderIsEditable() else { return }
        guard canAdoptCatalogSuggestion else {
            errorMessage = "No tienes permiso para copiar productos sugeridos al catálogo del negocio."
            return
        }
        guard let localPrice = suggestion.suggestedPrice else {
            errorMessage = "Esta sugerencia no tiene precio sugerido. Complétala desde Admin antes de copiarla."
            return
        }
        guard let taxProfileCode = suggestion.suggestedTaxProfileCode else {
            errorMessage = "Esta sugerencia no tiene perfil tributario sugerido. Complétala desde Admin antes de copiarla."
            return
        }

        adoptingTemplateId = suggestion.id
        errorMessage = nil
        infoMessage = nil

        defer { adoptingTemplateId = nil }

        do {
            let item = try await catalogRepository.adoptSuggestion(
                organizationId: organizationId,
                branchId: branchId,
                activityId: activityId,
                template: suggestion,
                localPrice: localPrice,
                taxProfileCode: taxProfileCode,
                reason: "Copiado desde sugerencias de Nexo en Business iOS"
            )

            guard !nativeCatalogRead else { return }
            suggestionResults.removeAll { $0.id == suggestion.id }
            searchResults.insert(item, at: 0)
            addToCart(item)
            await refreshBusinessContextAfterCatalogMutation()
            guard !nativeCatalogRead else { return }
            infoMessage = "Producto copiado a tu negocio y agregado al carrito."
        } catch let error as APIError {
            guard !nativeCatalogRead else { return }
            handle(apiError: error)
        } catch {
            guard !nativeCatalogRead else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func refreshBusinessContextAfterCatalogMutation() async {
        guard let contextRepository else { return }
        do {
            let context = try await contextRepository.getContext(organizationId: organizationId)
            guard !nativeCatalogRead else { return }
            revisions = context.revisions
            await revisionRegistry.observeCatalogRevision(
                organizationId: organizationId,
                branchId: branchId,
                activityId: activityId,
                catalogRevision: context.revisions.catalogRevision
            )
        } catch {
            // La adopción ya ocurrió; si el refresh falla, el próximo flujo con revisión stale lo resolverá.
        }
    }

    func addToCart(_ item: BusinessCatalogItem) {
        guard acceptsCatalogItem(item) else { return }
        guard ensureOrderIsEditable() else { return }

        errorMessage = nil
        infoMessage = nil
        if let index = cartItems.firstIndex(where: { $0.catalogItem.id == item.id }) {
            let nextQuantity = incrementQuantity(cartItems[index].quantity)
            if item.saleStockRiskBlocksSale(for: nextQuantity) {
                errorMessage = item.saleStockRiskMessage(for: nextQuantity)
                return
            }
            cartItems[index].quantity = nextQuantity
            markCalculationDirty(shouldScheduleAutomaticPreview: true)
            return
        }

        if item.saleStockRiskBlocksSale(for: "1") {
            errorMessage = item.saleStockRiskMessage(for: "1")
                ?? "El backend no permite vender este producto con el stock actual."
            return
        }
        if let stockRisk = item.saleStockRiskMessage {
            infoMessage = stockRisk
        }

        cartItems.append(
            SaleCartItem(
                catalogItem: item,
                quantity: "1",
                taxTreatment: .defaultForCatalogItem(item)
            )
        )
        markCalculationDirty(shouldScheduleAutomaticPreview: true)
    }

    func canAddCatalogItem(_ item: BusinessCatalogItem) -> Bool {
        guard acceptsCatalogItem(item) else { return false }
        guard canEditCart else { return false }
        let nextQuantity = cartItems
            .first(where: { $0.catalogItem.id == item.id })
            .map { incrementQuantity($0.quantity) }
            ?? "1"
        return !item.saleStockRiskBlocksSale(for: nextQuantity)
    }

    var backendPreviewWarnings: [String] {
        preview?.warnings
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty } ?? []
    }

    func updateQuantity(cartItemId: String, quantity: String) {
        guard ensureOrderIsEditable() else { return }
        guard let index = cartItems.firstIndex(where: { $0.id == cartItemId }) else { return }

        let catalogItem = cartItems[index].catalogItem
        let previousStockError = catalogItem.saleStockRiskMessage(for: cartItems[index].quantity)
        let normalized = normalizeQuantity(quantity)
        cartItems[index].quantity = normalized
        if catalogItem.saleStockRiskBlocksSale(for: normalized) {
            errorMessage = catalogItem.saleStockRiskMessage(for: normalized)
        } else if let previousStockError, errorMessage == previousStockError {
            errorMessage = nil
        }
        markCalculationDirty(shouldScheduleAutomaticPreview: true, showMessage: false)
    }

    func quantity(for cartItemId: String) -> String {
        cartItems.first(where: { $0.id == cartItemId })?.quantity ?? ""
    }

    func removeFromCart(cartItemId: String) {
        guard ensureOrderIsEditable() else { return }
        let removedHadDiscount = cartItems.first(where: { $0.id == cartItemId }).map { Self.hasPositiveDiscount($0.discount) } ?? false
        cartItems.removeAll { $0.id == cartItemId }
        selectedDiscountItemIds.remove(cartItemId)
        normalizeDiscountSelectionAfterCartMutation(clearDiscountDraftIfNoDiscountedLines: removedHadDiscount)
        markCalculationDirty(shouldScheduleAutomaticPreview: true)
    }

    func clearCart() {
        guard ensureOrderIsEditable() else { return }
        cartItems = []
        preview = nil
        localCalculation = .empty
        isPreviewDirty = false
        scheduledPreviewTask?.cancel()
        errorMessage = nil
        infoMessage = nil
        orderState = .editing
    }

    func startNewOrder() {
        retireCatalogRead()
        retirePreviewRead()
        guard !nativeSaleReads || (pendingRegisteredSaleEdit == nil && registeredSaleEditPhysicalRequest == nil) else { return }
        retireSaleReads()
        editingReadSaleId = nil
        // Even a late New confirmation retires old publication, but cannot discard an unresolved command.
        guard quickSaleDraftIsAvailable else { return }
        searchQuery = ""
        searchResults = []
        cartItems = []
        preview = nil
        localCalculation = .empty
        isPreviewDirty = false
        scheduledPreviewTask?.cancel()
        createdSale = nil
        registeredSaleHasUnsavedChanges = false
        selectedCustomer = nil
        errorMessage = nil
        infoMessage = nil
        orderState = .editing
    }

    func loadPreview() async {
        await loadPreview(showUserMessages: true)
    }

    private func loadPreview(showUserMessages: Bool) async {
        if nativePreviewRead { _ = await loadOwnedPreview(); return }
        guard !isOrderLocked else {
            errorMessage = "Esta venta ya fue registrada. Inicia una nueva venta para continuar."
            return
        }

        guard validateCart(showErrors: showUserMessages) else { return }
        guard !isPreviewing, !isCreatingSale else { return }

        scheduledPreviewTask?.cancel()
        isPreviewing = true
        orderState = .previewing
        if showUserMessages {
            errorMessage = nil
            infoMessage = nil
        }

        defer {
            if !nativePreviewRead {
                isPreviewing = false
                if createdSale == nil { orderState = .editing }
            }
        }

        _ = await loadPreviewAttempt(allowContextRefreshRetry: true, showUserMessages: showUserMessages)
    }

    private func loadPreviewAttempt(allowContextRefreshRetry: Bool, showUserMessages: Bool) async -> Bool {
        guard !nativePreviewRead else { return false }
        do {
            let response = try await salesRepository.preview(
                organizationId: organizationId,
                revisions: revisions,
                request: previewRequest()
            )

            guard !nativePreviewRead else { return false }
            preview = response
            isPreviewDirty = false
            if !allowContextRefreshRetry && showUserMessages {
                infoMessage = "Contexto actualizado y total recalculado."
            }
            return true
        } catch let error as APIError {
            guard !nativePreviewRead else { return false }
            if error.isBusinessRevisionConflict,
               allowContextRefreshRetry,
               await refreshBusinessContextAfterRevisionConflict(allowNativePreview: false) {
                guard !nativePreviewRead else { return false }
                return await loadPreviewAttempt(allowContextRefreshRetry: false, showUserMessages: showUserMessages)
            }
            if showUserMessages {
                handle(apiError: error)
            }
            return false
        } catch {
            guard !nativePreviewRead else { return false }
            if showUserMessages {
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    func createQuickSale() async {
        if nativeSaleReads { await createOwnedQuickSale(); return }
        guard !isCreatingSale else { return }

        guard createdSale == nil else {
            orderState = .created
            errorMessage = "Esta venta ya fue registrada. Inicia una nueva venta para continuar."
            return
        }

        guard await ensureFreshPreviewBeforeCreatingSale() else { return }
        guard !nativePreviewRead || hasAuthorizedPreviewRead else { return }
        if nativePreviewRead { retirePreviewRead() }
        guard !nativeSaleReads else { return }

        let operation = makeQuickSaleOperation()
        pendingQuickSale = operation
        let requestId = UUID()
        quickSalePhysicalRequest = requestId
        isCreatingSale = true
        orderState = .creating
        errorMessage = nil
        infoMessage = nil

        defer { finishQuickSaleRequest(requestId) }

        do {
            let response = try await salesRepository.quickSale(
                organizationId: operation.organizationId, revisions: operation.revisions,
                idempotencyKey: operation.identity.idempotencyKey, request: operation.request
            )
            guard !nativeSaleReads else { return }
            pendingQuickSale = nil

            let saleWithLocalTaxFallback = response.sale.withLocalCartTaxProfileFallback(from: cartItems)
            createdSale = saleWithLocalTaxFallback
            realignCartItemsWithCreatedSale(saleWithLocalTaxFallback)
            originalRegisteredCartItems = cartItems
            registeredSaleHasUnsavedChanges = false
            preview = nil
            isPreviewDirty = false
            orderState = .created
            infoMessage = createdSaleSummaryMessage(
                for: saleWithLocalTaxFallback,
                replayed: response.idempotencyReplayed == true
            )
        } catch let error as APIError {
            guard !nativeSaleReads else { return }
            pendingQuickSale = nil
            orderState = .editing
            if error.isBusinessRevisionConflict,
               await refreshBusinessContextAfterRevisionConflict(allowNativeSaleReads: false) {
                guard !nativeSaleReads else { return }
                preview = nil
                isPreviewDirty = true
                errorMessage = nil
                infoMessage = "Contexto del negocio actualizado. Vuelve a registrar; el total local se actualizó y el servidor validará antes de guardar."
                recalculateLocalCalculation()
                return
            }
            guard !nativeSaleReads else { return }
            handle(apiError: error)
        } catch {
            guard !nativeSaleReads else { return }
            pendingQuickSale = nil
            orderState = .editing
            errorMessage = error.localizedDescription
        }
    }

    private func makeQuickSaleOperation() -> QuickSaleOperation {
        let identity = BusinessMutationIdentity.generate(prefix: "quick-sale")
        let request = QuickSaleRequest(requestId: identity.requestId, branchId: branchId, activityId: activityId,
            customerId: customerIdForRequest, customerSnapshot: customerSnapshotForRequest(),
            cashSessionId: cashSessionId, autoConfirm: true, catalogRevision: revisions.catalogRevision,
            taxConfigurationRevision: revisions.taxConfigurationRevision, items: draftItems())
        return QuickSaleOperation(identity: identity, organizationId: organizationId,
            revisions: revisions, request: request, cart: cartItems)
    }

    var salesRepositoryForPaymentReadiness: SalesRepository {
        salesRepository
    }

    func makeSaleDetailViewModel(for sale: BusinessSale, updateTicket: SaleChildUpdateTicket? = nil) -> SaleDetailViewModel {
        let owner = saleReadsOwner
        let native = nativeSaleReads
        let authorized = !native || createdSale == sale || (hasAuthorizedPendingSalesRead && pendingSales.contains(sale))
        return SaleDetailViewModel(
            organizationId: organizationId,
            saleId: sale.id,
            revisions: revisions,
            initialSale: native ? nil : sale,
            effectivePermissions: effectivePermissions,
            salesRepository: salesRepository,
            readBranchId: native ? branchId : nil,
            isContextCurrent: { [weak self] in
                guard native else { return true }
                return authorized && self?.canPresentSaleReadChild(from: owner) == true
                    && (updateTicket.map { self?.saleChildUpdateIsCurrent($0) == true } ?? true)
            }
        )
    }

    private func ensureFreshPreviewBeforeCreatingSale() async -> Bool {
        if nativePreviewRead {
            guard !Task.isCancelled, previewCanPublish, !isPreviewing, !isCreatingSale else { return false }
            if hasAuthorizedPreviewRead { return true }
            guard await loadOwnedPreview() else { return false }
            return hasAuthorizedPreviewRead
        }
        scheduledPreviewTask?.cancel()

        guard validateCart(showErrors: true) else {
            orderState = .editing
            return false
        }

        if preview != nil && !isPreviewDirty {
            return true
        }

        isPreviewing = true
        orderState = .previewing
        errorMessage = nil
        infoMessage = "Recalculando total antes de registrar la venta…"

        defer {
            if !nativePreviewRead {
                isPreviewing = false
                if createdSale == nil { orderState = .editing }
            }
        }

        let success = await loadPreviewAttempt(allowContextRefreshRetry: true, showUserMessages: true)
        guard !nativePreviewRead else { return false }
        if !success {
            infoMessage = nil
        }
        return success
    }

    private func normalizeDiscountSelectionAfterCartMutation(clearDiscountDraftIfNoDiscountedLines: Bool = false) {
        let existingCartIds = Set(cartItems.map(\.id))
        selectedDiscountItemIds = selectedDiscountItemIds.filter { existingCartIds.contains($0) }

        if discountTarget == .selectedItems {
            let discountedIds = Set(cartItems.filter { Self.hasPositiveDiscount($0.discount) }.map(\.id))
            if selectedDiscountItemIds.isEmpty, !discountedIds.isEmpty {
                selectedDiscountItemIds = discountedIds
            }
        }

        if clearDiscountDraftIfNoDiscountedLines, !cartItems.contains(where: { Self.hasPositiveDiscount($0.discount) }) {
            discountValue = ""
            discountReason = ""
            selectedDiscountItemIds = []
        }
    }

    private func markCalculationDirty(shouldScheduleAutomaticPreview: Bool, showMessage: Bool = false) {
        preview = nil
        isPreviewDirty = true
        if createdSale != nil {
            registeredSaleHasUnsavedChanges = true
        }
        recalculateLocalCalculation()
        if showMessage {
            infoMessage = nil
        }
    }

    private func recalculateLocalCalculation() {
        localCalculation = LocalSaleCalculation.make(
            cartItems: cartItems,
            taxConfiguration: .ecuadorStagingFallback
        )
    }

    private func scheduleAutomaticPreview() {
        recalculateLocalCalculation()
    }

    private func runScheduledPreview() async {
        recalculateLocalCalculation()
    }

    private func createdSaleSummaryMessage(for sale: BusinessSale, replayed: Bool) -> String {
        if sale.isCancelledOperationally {
            return "Venta cancelada. Solo consulta; no se puede cobrar, editar ni emitir comprobante electrónico."
        }

        if sale.isClosedOperationally {
            return "Venta cerrada. Solo consulta y documentos existentes."
        }

        if replayed {
            return sale.needsCollection
                ? "Venta sin cobrar recuperada de un intento anterior. No se duplicó la operación."
                : "Venta recuperada sin duplicar la operación."
        }

        if sale.needsCollection {
            return "Venta sin cobrar. La venta fue registrada, pero todavía no se ha cobrado ni es cuenta por cobrar."
        }

        if sale.hasPaymentImpactForOperationalChanges {
            return "Venta cobrada correctamente. La venta queda en solo lectura; no edites ítems ni canceles desde este flujo."
        }

        return "Venta registrada. Revisa el detalle antes de continuar."
    }

    private func ensureOrderIsEditable() -> Bool {
        guard quickSaleDraftIsAvailable else { return false }
        guard canUseSaleCartReadState else { return false }
        if createdSale != nil {
            guard canEditRegisteredSaleItems else {
                errorMessage = registeredSaleEditBlockedMessage ?? "Esta venta ya no permite editar productos."
                return false
            }
            return true
        }

        guard !isOrderLocked else {
            errorMessage = "Esta venta ya fue registrada. Toca Nueva venta para continuar."
            return false
        }
        return true
    }

    private func previewRequest() -> SalesPreviewRequest {
        SalesPreviewRequest(
            branchId: branchId,
            activityId: activityId,
            customerId: customerIdForRequest,
            customerSnapshot: customerSnapshotForRequest(),
            catalogRevision: revisions.catalogRevision,
            taxConfigurationRevision: revisions.taxConfigurationRevision,
            items: draftItems()
        )
    }

    private func refreshBusinessContextAfterRevisionConflict(allowNativePreview: Bool = true, allowNativeSaleReads: Bool = true) async -> Bool {
        guard allowNativeSaleReads || !nativeSaleReads else { return false }
        guard let contextRepository else {
            infoMessage = "Actualiza el contexto del negocio antes de continuar."
            return false
        }

        let wasNativePreview = nativePreviewRead && allowNativePreview
        guard !nativePreviewRead || wasNativePreview else { return false }
        do {
            let refreshedContext = try await contextRepository.getContext(organizationId: organizationId)
            guard allowNativeSaleReads || !nativeSaleReads else { return false }
            guard !nativePreviewRead || wasNativePreview else { return false }

            guard refreshedContext.branches.contains(where: { $0.id == branchId }) else {
                errorMessage = "La sucursal actual ya no está disponible. Cambia el contexto operativo."
                infoMessage = nil
                return false
            }

            guard refreshedContext.activities.contains(where: { $0.id == activityId }) else {
                errorMessage = "La actividad actual ya no está disponible. Cambia el contexto operativo."
                infoMessage = nil
                return false
            }

            revisions = refreshedContext.revisions
            await revisionRegistry.observeRevisions(
                organizationId: organizationId,
                branchId: branchId,
                activityId: activityId,
                revisions: refreshedContext.revisions
            )
            return (allowNativeSaleReads || !nativeSaleReads) && (!nativePreviewRead || wasNativePreview)
        } catch let error as APIError {
            guard allowNativeSaleReads || !nativeSaleReads else { return false }
            guard !nativePreviewRead || wasNativePreview else { return false }
            errorMessage = "No se pudo actualizar el contexto: \(error.userMessage)"
            infoMessage = nil
            return false
        } catch {
            guard allowNativeSaleReads || !nativeSaleReads else { return false }
            guard !nativePreviewRead || wasNativePreview else { return false }
            errorMessage = "No se pudo actualizar el contexto: \(error.localizedDescription)"
            infoMessage = nil
            return false
        }
    }

    private func draftItems() -> [BusinessSaleItemRequest] {
        cartItems.map { saleItemRequest(for: $0) }
    }


    private func saleItemRequest(for item: SaleCartItem) -> BusinessSaleItemRequest {
        BusinessSaleItemRequest(
            catalogItemId: item.catalogItem.id,
            quantity: BusinessSaleQuantityRequest(
                value: normalizeQuantity(item.quantity),
                unitCode: resolvedUnitCode(for: item.catalogItem),
                allowsDecimal: resolvedAllowsDecimal(for: item.catalogItem)
            ),
            discount: item.discount,
            priceTaxMode: BusinessSalePriceTaxMode.taxExclusive.rawValue,
            taxProfileCode: item.taxTreatment.taxProfileCode,
            notes: item.note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlankForUI
        )
    }

    private func registeredSaleCustomerChanged(from sale: BusinessSale) -> Bool {
        let persistedCustomerId = sale.customerId?.nilIfBlank
        let selectedCustomerId = customerIdForRequest?.nilIfBlank

        if persistedCustomerId != selectedCustomerId {
            return true
        }

        return BusinessElectronicInvoiceCustomerPolicy.isFinalConsumer(sale: sale) !=
        BusinessElectronicInvoiceCustomerPolicy.isFinalConsumer(selectedCustomer)
    }

    private func customerSnapshotForRequest() -> BusinessSaleCustomerSnapshot? {
        guard let selectedCustomer else { return nil }
        guard selectedCustomer.identificationType != .finalConsumer else { return nil }
        return BusinessSaleCustomerSnapshot(
            id: selectedCustomer.id,
            displayName: selectedCustomer.displayName,
            identificationType: selectedCustomer.identificationType.rawValue,
            identificationNumber: selectedCustomer.identificationNumber,
            email: selectedCustomer.email
        )
    }

    private func loadExistingSaleForEditing(_ sale: BusinessSale) {
        scheduledPreviewTask?.cancel()
        createdSale = sale
        let editableItems = sale.items.filter(\.isActiveForCartEditing)
        cartItems = editableItems.map { saleItem in
            SaleCartItem(existingSaleItem: saleItem)
        }
        originalRegisteredCartItems = cartItems
        selectedCustomer = sale.customerForCartEditing
        hydrateDiscountDraftFromCartItems()
        preview = nil
        isPreviewDirty = false
        registeredSaleHasUnsavedChanges = false
        orderState = .created
        recalculateLocalCalculation()
        if !sale.isEditableForOperationalChanges {
            infoMessage = registeredSaleEditBlockedMessage ?? "Esta venta está bloqueada para edición. Puedes revisar el detalle, pero no guardar cambios, cobrar ni emitir nuevos comprobantes desde el carrito."
        } else if sale.items.isEmpty {
            infoMessage = "Cargando detalle completo de la venta para editar ítems, descuentos, cliente y tipo de servicio."
        } else if cartItems.isEmpty {
            infoMessage = "Esta venta no tiene ítems activos editables. Puedes agregar nuevos ítems si la venta sigue abierta."
        } else {
            infoMessage = "Venta abierta para editar. Puedes ajustar ítems, descuentos, cliente y tipo de servicio mientras no esté cerrada, cancelada o bloqueada por comprobante."
        }
    }


    private func hydrateDiscountDraftFromCartItems() {
        let discountedItems = cartItems.filter { Self.hasPositiveDiscount($0.discount) }

        guard !discountedItems.isEmpty else {
            discountTarget = .wholeSale
            discountType = .percentage
            discountValue = ""
            discountReason = ""
            selectedDiscountItemIds = []
            return
        }

        let totalDiscount = discountedItems.reduce(Decimal.zero) { partial, item in
            partial + Self.discountDecimalValue(item.discount)
        }

        discountTarget = discountedItems.count == cartItems.count ? .wholeSale : .selectedItems
        discountType = .value
        discountValue = formatMoney(totalDiscount)
        discountReason = ""
        selectedDiscountItemIds = Set(discountedItems.map { $0.id })
    }

    private func realignCartItemsWithCreatedSale(_ sale: BusinessSale) {
        let activeSaleItems = sale.items.filter(\.isActiveForCartEditing)
        guard !activeSaleItems.isEmpty, !cartItems.isEmpty else { return }
        let previousCart = cartItems
        var usedCartIds: Set<String> = []

        cartItems = activeSaleItems.enumerated().compactMap { index, saleItem in
            let match = matchingCartItem(for: saleItem, at: index, cartItems: previousCart, usedCartIds: usedCartIds)
            guard let match else { return nil }
            usedCartIds.insert(match.id)
            return SaleCartItem(
                id: saleItem.id,
                catalogItem: match.catalogItem,
                quantity: SaleCartItem.quantityTextForEditing(saleItem.quantity),
                taxTreatment: match.taxTreatment,
                discount: match.discount,
                note: saleItem.note ?? match.note
            )
        }
    }

    private func matchingCartItem(
        for saleItem: BusinessSaleItem,
        at index: Int,
        cartItems: [SaleCartItem],
        usedCartIds: Set<String>
    ) -> SaleCartItem? {
        if let catalogItemId = saleItem.catalogItemId?.nilIfBlank,
           let match = cartItems.first(where: { !usedCartIds.contains($0.id) && $0.catalogItem.id == catalogItemId }) {
            return match
        }

        if index < cartItems.count, !usedCartIds.contains(cartItems[index].id) {
            return cartItems[index]
        }

        let normalizedSaleName = saleItem.name.normalized
        return cartItems.first { !usedCartIds.contains($0.id) && $0.catalogItem.name.normalized == normalizedSaleName }
    }

    private func registeredSaleDocumentBlocksDirectItemEditing(_ sale: BusinessSale) -> Bool {
        guard let status = sale.effectiveDocumentStatus?.nilIfBlank else { return false }
        let normalizedStatus = status
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")

        switch normalizedStatus {
        case "", "none", "not_required", "no_required", "without_document", "sin_documento":
            return false
        case "not_authorized", "notauthorized", "no_autorizada", "returned", "returned_by_sri", "devuelta", "xsd_invalid", "signature_failed", "reception_transport_failed", "failed", "error":
            return false
        default:
            return true
        }
    }

    private func validateCart(showErrors: Bool = true) -> Bool {
        guard validateOperationalContext(showErrors: showErrors) else { return false }

        guard !cartItems.isEmpty else {
            if showErrors { errorMessage = "Agrega al menos un producto o servicio." }
            return false
        }

        guard cartItems.allSatisfy({ isValidQuantity($0.quantity) }) else {
            if showErrors { errorMessage = "Revisa las cantidades. Deben ser mayores a cero." }
            return false
        }

        if let blockedItem = cartItems.first(where: {
            $0.catalogItem.saleStockRiskBlocksSale(for: $0.quantity)
        }) {
            if showErrors {
                errorMessage = blockedItem.catalogItem.saleStockRiskMessage(for: blockedItem.quantity)
                    ?? "No existe stock suficiente para registrar la venta."
            }
            return false
        }

        return true
    }

    private func validateOperationalContext(showErrors: Bool = true) -> Bool {
        if organizationId.isEmpty || branchId.isEmpty || activityId.isEmpty {
            if showErrors { errorMessage = "Falta organización, sucursal o actividad operativa. Actualiza el contexto." }
            return false
        }

        if revisions.catalogRevision.isEmpty || revisions.taxConfigurationRevision.isEmpty {
            if showErrors { errorMessage = "Faltan revisiones de catálogo o impuestos. Actualiza el contexto." }
            return false
        }

        return true
    }

    private func normalizedDiscountValue() -> Decimal? {
        let normalized = discountValue.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty,
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              value > .zero else { return nil }
        return value
    }

    private func grossAmount(for item: SaleCartItem) -> Decimal {
        let price = item.catalogItem.price?.amount ?? "0"
        let unitPrice = Decimal(string: price, locale: Locale(identifier: "en_US_POSIX")) ?? .zero
        let quantity = Decimal(string: normalizeQuantity(item.quantity), locale: Locale(identifier: "en_US_POSIX")) ?? .zero
        return unitPrice * quantity
    }

    private func roundMoney(_ value: Decimal) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, 2, .plain)
        return output
    }

    private func formatMoney(_ decimal: Decimal) -> String {
        let rounded = roundMoney(decimal)
        return NSDecimalNumber(decimal: rounded).stringValue.contains(".")
            ? String(format: "%.2f", NSDecimalNumber(decimal: rounded).doubleValue)
            : "\(NSDecimalNumber(decimal: rounded).stringValue).00"
    }


    private static func discountDecimalValue(_ discount: MoneyAmount?) -> Decimal {
        guard let amount = discount?.amount
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "."),
              let value = Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")) else {
            return .zero
        }
        return max(.zero, value)
    }

    private static func hasPositiveDiscount(_ discount: MoneyAmount?) -> Bool {
        discountDecimalValue(discount) > .zero
    }

    private func hasPermission(_ permissions: [String]) -> Bool {
        effectivePermissions.contains("*") || permissions.contains { effectivePermissions.contains($0) }
    }

    private func handle(apiError: APIError) {
        errorMessage = apiError.userMessage

        if apiError.isBusinessRevisionConflict {
            infoMessage = contextRepository == nil
                ? "Actualiza el contexto del negocio antes de continuar."
                : "La información cambió. Intenté actualizar el contexto; vuelve a calcular el total."
            return
        }

        if apiError.isRevisionConflict {
            infoMessage = "Actualiza el contexto del negocio antes de continuar."
        }
    }

    private func normalizeQuantity(_ quantity: String) -> String {
        quantity
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
    }

    private func isValidQuantity(_ quantity: String) -> Bool {
        let normalized = normalizeQuantity(quantity)
        guard let decimal = Decimal(string: normalized) else { return false }
        return decimal > Decimal.zero
    }

    private func incrementQuantity(_ quantity: String) -> String {
        let normalized = normalizeQuantity(quantity)
        let current = Decimal(string: normalized) ?? Decimal.zero
        let next = current + Decimal(1)
        return NSDecimalNumber(decimal: next).stringValue
    }

    private func resolvedUnitCode(for item: BusinessCatalogItem) -> String {
        let raw = item.unit?.code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        ?? item.unit?.name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        ?? "unit"

        switch raw {
        case "unidad", "unidades", "unit", "u", "und":
            return "unit"
        default:
            return raw.isEmpty ? "unit" : raw
        }
    }

    private func resolvedAllowsDecimal(for item: BusinessCatalogItem) -> Bool {
        item.allowsDecimalQuantity ?? item.unit?.allowsDecimal ?? false
    }
}


private extension SaleCartItem {
    init(existingSaleItem saleItem: BusinessSaleItem) {
        let catalogItemId = saleItem.catalogItemId?.nilIfBlank ?? saleItem.id
        let price = saleItem.unitPrice ?? saleItem.subtotal ?? saleItem.total ?? MoneyAmount(amount: "0.00")
        let taxTreatment = SaleLineTaxTreatmentOption.fromTaxProfileCode(saleItem.taxProfileCode)
        ?? SaleLineTaxTreatmentOption.fromTaxProfileCode(saleItem.taxTreatment)
        ?? .defaultForNewLine()
        self.init(
            id: saleItem.id,
            catalogItem: BusinessCatalogItem(
                id: catalogItemId,
                name: saleItem.name,
                type: "product",
                price: price,
                taxProfileCode: saleItem.taxProfileCode ?? taxTreatment.taxProfileCode,
                taxProfileName: saleItem.taxProfileName
            ),
            quantity: Self.quantityTextForEditing(saleItem.quantity),
            taxTreatment: taxTreatment,
            discount: Self.positiveDiscountOrNil(saleItem.discount),
            note: saleItem.note
        )
    }

    static func quantityTextForEditing(_ rawQuantity: String) -> String {
        let normalized = rawQuantity
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")

        guard !normalized.isEmpty,
              let decimal = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else {
            return normalized
        }

        return NSDecimalNumber(decimal: decimal).stringValue
    }

    private static func positiveDiscountOrNil(_ discount: MoneyAmount?) -> MoneyAmount? {
        guard let discount else { return nil }
        let normalized = discount.amount
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")

        guard let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              value > .zero else {
            return nil
        }

        return discount
    }
}

private extension BusinessSale {
    var customerForCartEditing: BusinessCustomer? {
        if BusinessElectronicInvoiceCustomerPolicy.isFinalConsumer(sale: self) {
            return BusinessCustomerPresentation.finalConsumer
        }

        guard let customerId = customerId?.nilIfBlank ?? customer?.id?.nilIfBlank else { return nil }
        let displayName = customer?.displayName.nilIfBlank ?? customerName?.nilIfBlank ?? "Cliente"
        let identification = customer?.identification?.nilIfBlank ?? ""

        return BusinessCustomer(
            id: customerId,
            displayName: displayName,
            identificationType: .unknown,
            identificationNumber: identification
        )
    }
}

private extension BusinessSale {
    func withLocalCartTaxProfileFallback(from cartItems: [SaleCartItem]) -> BusinessSale {
        guard !cartItems.isEmpty, !items.isEmpty else { return self }

        let enrichedItems = items.enumerated().map { index, item in
            guard item.taxProfileCode?.nilIfBlank == nil else { return item }
            guard let cartItem = matchingCartItem(for: item, at: index, cartItems: cartItems) else { return item }

            return BusinessSaleItem(
                id: item.id,
                catalogItemId: item.catalogItemId,
                name: item.name,
                quantity: item.quantity,
                unitPrice: item.unitPrice,
                subtotal: item.subtotal,
                total: item.total,
                discount: item.discount,
                status: item.status,
                taxProfileCode: cartItem.taxTreatment.taxProfileCode,
                taxProfileName: item.taxProfileName,
                taxTreatment: item.taxTreatment,
                taxRate: item.taxRate,
                sriTaxCode: item.sriTaxCode,
                sriRateCode: item.sriRateCode,
                taxableBase: item.taxableBase,
                taxAmount: item.taxAmount,
                note: item.note
            )
        }

        return BusinessSale(
            id: id,
            number: number,
            organizationId: organizationId,
            branchId: branchId,
            activityId: activityId,
            customerId: customerId,
            customerName: customerName,
            customer: customer,
            status: status,
            paymentStatus: paymentStatus,
            documentStatus: documentStatus,
            electronicDocumentSummary: electronicDocumentSummary,
            receivableId: receivableId,
            receivableCustomerId: receivableCustomerId,
            receivableStatus: receivableStatus,
            receivableBalance: receivableBalance,
            totals: totals,
            items: enrichedItems,
            createdAt: createdAt,
            confirmedAt: confirmedAt,
            closedAt: closedAt,
            updatedAt: updatedAt
        )
    }

    private func matchingCartItem(for saleItem: BusinessSaleItem, at index: Int, cartItems: [SaleCartItem]) -> SaleCartItem? {
        if let catalogItemId = saleItem.catalogItemId?.nilIfBlank,
           let match = cartItems.first(where: { $0.catalogItem.id == catalogItemId }) {
            return match
        }

        if index < cartItems.count {
            return cartItems[index]
        }

        let normalizedSaleName = saleItem.name.normalized
        return cartItems.first { $0.catalogItem.name.normalized == normalizedSaleName }
    }
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var normalized: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .folding(options: [.diacriticInsensitive], locale: .current)
    }
}
