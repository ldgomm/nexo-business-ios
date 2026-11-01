import Foundation
import Observation

@MainActor
@Observable
final class BusinessProformaAccessScope {
    private var state = BusinessReadAccessState()
    var generation: UInt64 { state.generation }
    private let parentIsCurrent: () -> Bool
    private let onDenied: () -> Void
    init(isContextCurrent: @escaping () -> Bool = { true }, onDenied: @escaping () -> Void = {}) {
        parentIsCurrent = isContextCurrent; self.onDenied = onDenied
    }
    var isDenied: Bool { state.isDenied || !parentIsCurrent() }
    func deny() {
        guard parentIsCurrent() else { return }
        state.deny(); onDenied()
    }
    func acceptRead(_ generation: UInt64) -> Bool {
        parentIsCurrent() && state.acceptRead(generation)
    }
    func accepts(_ generation: UInt64?) -> Bool {
        guard let generation else { return false }
        return parentIsCurrent() && state.acceptsUpdate(generation)
    }
}

@MainActor
@Observable
class BusinessProformasViewModel {
    private var rows: [BusinessProforma] = []
    private var readGeneration: UInt64?
    private var requestID: UUID?
    private var lastLoadedAt: Date?
    private var nativeReadLifetime = false
    private var nativeIsActive = false
    private var nativeEpoch: UInt64 = 0
    private var nativePublishedEpoch: UInt64?
    private let parentIsCurrent: () -> Bool
    private(set) var isLoading = false
    var proformas: [BusinessProforma] { hasAuthorizedRead ? rows : [] }
    var isAccessDenied: Bool { accessScope.isDenied }
    var errorMessage: String?
    var infoMessage: String?
    var searchText = "" { didSet { if oldValue != searchText { conceal() } } }
    var selectedStatus: BusinessProformaStatus? { didSet { if oldValue != selectedStatus { conceal() } } }
    let organizationId: String
    let branchId: String
    let activityId: String
    let revisions: BusinessRevisions
    let effectivePermissions: Set<String>
    let accessScope = BusinessProformaAccessScope()
    private let repository: BusinessProformasRepository

    init(organizationId: String, branchId: String, activityId: String, revisions: BusinessRevisions,
         effectivePermissions: Set<String>, repository: BusinessProformasRepository,
         isContextCurrent: @escaping () -> Bool = { true }) {
        self.organizationId = organizationId; self.branchId = branchId; self.activityId = activityId
        self.revisions = revisions; self.effectivePermissions = effectivePermissions; self.repository = repository
        self.parentIsCurrent = isContextCurrent
    }

    func makeNativeProformasModel() -> BusinessProformasViewModel {
        let model = BusinessProformasViewModel(organizationId: organizationId, branchId: branchId,
            activityId: activityId, revisions: revisions, effectivePermissions: effectivePermissions,
            repository: repository, isContextCurrent: parentIsCurrent)
        model.nativeReadLifetime = true
        return model
    }

    var contextIsCurrent: Bool {
        parentIsCurrent() && [organizationId, branchId, activityId,
            revisions.catalogRevision, revisions.taxConfigurationRevision].allSatisfy {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
    }
    var accessGeneration: UInt64 { nativeEpoch }
    var hasAuthorizedRead: Bool {
        accessScope.accepts(readGeneration) && (!nativeReadLifetime ||
            (nativeIsActive && contextIsCurrent && !Task.isCancelled && !isLoading &&
             requestID == nil && nativePublishedEpoch == nativeEpoch))
    }
    var visibleErrorMessage: String? {
        nativeReadLifetime && (!nativeIsActive || !contextIsCurrent) ? nil : errorMessage
    }
    var visibleInfoMessage: String? {
        nativeReadLifetime && !hasAuthorizedRead ? nil : infoMessage
    }
    var canRefresh: Bool {
        !isLoading && (!nativeReadLifetime || (nativeIsActive && contextIsCurrent && !Task.isCancelled))
    }
    var canView: Bool {
        hasPermission(["business.proformas.view", "proformas.view", "business.sales.view", "sales.view", "business.sales.create", "sales.create"])
    }
    var canCreate: Bool {
        hasAuthorizedRead && !isLoading &&
        hasPermission(["business.proformas.create", "proformas.create", "business.sales.create", "sales.create"])
    }
    func canUseSnapshot(generation: UInt64) -> Bool {
        !Task.isCancelled && hasAuthorizedRead && generation == nativeEpoch
    }
    func canSelect(_ proforma: BusinessProforma) -> Bool {
        canUseSnapshot(generation: nativeEpoch) && rows.contains(proforma)
    }
    func detailFromCurrentRead(for proforma: BusinessProforma) -> BusinessProformaDetailViewModel? {
        guard canSelect(proforma) else { return nil }
        return makeDetailViewModel(for: proforma)
    }
    func makeCreationFormModel(productsRepository: ProductsRepository) -> BusinessProformaFormViewModel? {
        guard canCreate else { return nil }
        let generation = nativeEpoch
        let childAccess: BusinessProformaAccessScope
        if nativeReadLifetime {
            childAccess = BusinessProformaAccessScope(isContextCurrent: { [weak self] in
                self?.canUseSnapshot(generation: generation) == true && self?.canCreate == true
            }, onDenied: { [weak self] in
                guard let self, self.canUseSnapshot(generation: generation), self.canCreate else { return }
                self.accessScope.deny()
            })
        } else { childAccess = accessScope }
        return BusinessProformaFormViewModel(mode: .create, organizationId: organizationId,
            branchId: branchId, activityId: activityId, revisions: revisions,
            effectivePermissions: effectivePermissions, proformasRepository: repository,
            productsRepository: productsRepository, accessScope: childAccess)
    }
    func canAcceptCreated(_ proforma: BusinessProforma, generation: UInt64) -> Bool {
        canUseSnapshot(generation: generation) && canCreate &&
        !proforma.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        proforma.organizationId == organizationId && proforma.branchId == branchId &&
        proforma.activityId == activityId
    }

    func conceal() {
        if nativeReadLifetime { nativeEpoch &+= 1; nativePublishedEpoch = nil }
        requestID = nil; readGeneration = nil; rows = []; lastLoadedAt = nil
        isLoading = false; errorMessage = nil; infoMessage = nil
    }
    func suspend() {
        guard nativeReadLifetime else { return }
        nativeIsActive = false
        conceal()
    }
    func invalidateContext() { suspend() }
    func resume() async {
        guard nativeReadLifetime else { await loadIfNeeded(); return }
        guard contextIsCurrent, !Task.isCancelled else { suspend(); return }
        nativeIsActive = true
        guard !isLoading, !hasAuthorizedRead else { return }
        await refresh()
    }
    func loadIfNeeded() async {
        if nativeReadLifetime { await refresh(); return }
        if accessScope.accepts(readGeneration), let lastLoadedAt, Date().timeIntervalSince(lastLoadedAt) < 8 { return }
        await refresh()
    }
    func refresh() async {
        if nativeReadLifetime {
            guard nativeIsActive, contextIsCurrent, !Task.isCancelled else { suspend(); return }
        } else if Task.isCancelled { return }
        conceal()
        guard canView else { errorMessage = "No tienes permiso para consultar proformas."; return }
        guard !organizationId.isEmpty, !branchId.isEmpty else { errorMessage = "Selecciona el negocio y la sucursal."; return }
        if nativeReadLifetime, selectedStatus == .unknown {
            errorMessage = "Selecciona un estado válido para consultar proformas."
            return
        }
        let request = UUID(); let generation = accessScope.generation
        let query = searchText; let status = selectedStatus
        requestID = request; isLoading = true
        defer {
            if requestID == request {
                if nativeReadLifetime && (Task.isCancelled || !contextIsCurrent) { suspend() }
                else { requestID = nil; isLoading = false }
            }
        }
        do {
            let response = try await repository.listProformas(organizationId: organizationId, branchId: branchId,
                revisions: revisions, status: status, search: query, limit: 100)
            guard current(request, generation) else { return }
            guard response.allSatisfy({ !$0.id.isEmpty && $0.organizationId == organizationId && $0.branchId == branchId }),
                  Set(response.map(\.id)).count == response.count else {
                errorMessage = "La respuesta no corresponde al listado solicitado."; return
            }
            if nativeReadLifetime {
                guard response.count <= 100, response.allSatisfy({
                    !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                    (status == nil || $0.status == status)
                }) else {
                    errorMessage = "La respuesta no corresponde al listado solicitado."; return
                }
            }
            guard accessScope.acceptRead(generation) else { return }
            rows = response; readGeneration = generation; lastLoadedAt = Date()
            if nativeReadLifetime { nativePublishedEpoch = nativeEpoch }
            infoMessage = rows.isEmpty ? "No hay proformas para este filtro." : nil
        } catch {
            guard current(request, generation) else { return }
            if BusinessReadAccessState.isDenial(error) { accessScope.deny(); errorMessage = BusinessReadAccessState.restrictedMessage }
            else if !(error is CancellationError) {
                errorMessage = nativeReadLifetime ? "No fue posible consultar proformas. Vuelve a actualizar." :
                    ((error as? APIError)?.userMessage ?? "No fue posible consultar proformas.")
            }
        }
    }
    func apply(_ proforma: BusinessProforma) {
        guard !nativeReadLifetime else { return }
        guard accessScope.accepts(readGeneration), !isLoading, proforma.organizationId == organizationId,
              proforma.branchId == branchId, !proforma.id.isEmpty else { return }
        // A mutation callback does not establish a new authorized list or filter membership.
        guard let index = rows.firstIndex(where: { $0.id == proforma.id }) else { return }
        if let selectedStatus, selectedStatus != proforma.status { rows.remove(at: index) }
        else { rows[index] = proforma }
    }
    func makeDetailViewModel(for proforma: BusinessProforma) -> BusinessProformaDetailViewModel {
        let generation = nativeEpoch
        return BusinessProformaDetailViewModel(organizationId: organizationId, proformaId: proforma.id, revisions: revisions,
            initialProforma: proforma, effectivePermissions: effectivePermissions, repository: repository, accessScope: accessScope,
            isContextCurrent: { [weak self] in
                guard let self else { return false }
                return !self.nativeReadLifetime ||
                    (self.canUseSnapshot(generation: generation) && self.rows.contains(proforma))
            })
    }
    private func current(_ request: UUID, _ generation: UInt64) -> Bool {
        requestID == request && accessScope.generation == generation && !Task.isCancelled &&
        (!nativeReadLifetime || (nativeIsActive && contextIsCurrent))
    }
    private func hasPermission(_ candidates: [String]) -> Bool {
        effectivePermissions.contains("*") || candidates.contains(where: effectivePermissions.contains)
    }
}

@MainActor
@Observable
class BusinessProformaDetailViewModel {
    private let commandSession: BusinessProformaCommandSession
    var hasPendingJournal: Bool { commandSession.isBlocked }
    private var nativeReadLifetime = false
    private var nativeIsActive = false
    private var nativeInvalidated = false
    private var nativeEpoch: UInt64 = 0
    private var nativePublishedEpoch: UInt64?
    private var nativeOperationEpoch: UInt64?
    private var nativePendingWrite: UUID?
    private(set) var hasUnconfirmedCommand = false
    private let parentIsCurrent: () -> Bool

    // A route owns its read; an entry row supplies identity, never authorization.
    func makeNativeDetailModel() -> BusinessProformaDetailViewModel {
        let model = BusinessProformaDetailViewModel(organizationId: organizationId, proformaId: proformaId,
            revisions: revisions, effectivePermissions: effectivePermissions, repository: repository,
            accessScope: accessScope, readBranchId: expectedBranch, readActivityId: expectedActivity,
            isContextCurrent: parentIsCurrent)
        model.nativeReadLifetime = true
        model.commandSession.isEnabled = true
        return model
    }
    var contextIsCurrent: Bool {
        !nativeInvalidated && parentIsCurrent() &&
        [organizationId, proformaId, revisions.catalogRevision, revisions.taxConfigurationRevision].allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } && (!nativeReadLifetime || [expectedBranch, expectedActivity].allSatisfy {
            $0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        })
    }
    var accessGeneration: UInt64 { nativeReadLifetime ? nativeEpoch : accessScope.generation }
    var hasAuthorizedRead: Bool {
        accessScope.accepts(readGeneration) && row != nil && (!nativeReadLifetime ||
            (nativeIsActive && contextIsCurrent && !Task.isCancelled && !isLoading &&
             nativePublishedEpoch == nativeEpoch))
    }
    var visibleErrorMessage: String? {
        nativeReadLifetime && (!nativeIsActive || !contextIsCurrent) ? nil : errorMessage
    }
    var visibleInfoMessage: String? { hasAuthorizedRead ? infoMessage : nil }
    var isWritePending: Bool { nativePendingWrite != nil }
    var canDownloadDocument: Bool { ready }
    var canRefresh: Bool {
        !isLoading && (!nativeReadLifetime ||
            (nativeIsActive && contextIsCurrent && !Task.isCancelled && !isWritePending))
    }
    func canUseSnapshot(generation: UInt64) -> Bool {
        !Task.isCancelled && hasAuthorizedRead && generation == accessGeneration
    }
    func canUseDocument(_ document: BusinessProformaDownloadedDocument, generation: UInt64) -> Bool {
        canUseSnapshot(generation: generation) && file == document && document.isAvailable && commandSession.canWrite
    }
    func canOpenSale(_ saleId: String, generation: UInt64) -> Bool {
        canUseSnapshot(generation: generation) && commandSession.canWrite && !isMutating && !isWritePending &&
        !hasUnconfirmedCommand && !saleId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        proforma?.convertedSaleId == saleId
    }
    func recordSaleDenial(_ error: APIError, saleId: String, generation: UInt64) {
        guard canOpenSale(saleId, generation: generation), BusinessReadAccessState.isDenial(error) else { return }
        accessScope.deny()
        conceal()
    }
    func makeEditFormModel(productsRepository: ProductsRepository) -> BusinessProformaFormViewModel? {
        guard canEdit, let currentRow = proforma else { return nil }
        let generation = accessGeneration
        let childAccess: BusinessProformaAccessScope
        if nativeReadLifetime {
            childAccess = BusinessProformaAccessScope(isContextCurrent: { [weak self] in
                self?.canUseSnapshot(generation: generation) == true && self?.proforma == currentRow
            }, onDenied: { [weak self] in
                guard let self, self.canUseSnapshot(generation: generation), self.proforma == currentRow else { return }
                self.accessScope.deny()
            })
        } else { childAccess = accessScope }
        return BusinessProformaFormViewModel(mode: .edit(currentRow), organizationId: organizationId,
            branchId: currentRow.branchId, activityId: currentRow.activityId, revisions: revisions,
            effectivePermissions: effectivePermissions, proformasRepository: repository,
            productsRepository: productsRepository, accessScope: childAccess)
    }
    func canAcceptEdited(_ updated: BusinessProforma, generation: UInt64) -> Bool {
        canUseSnapshot(generation: generation) && !isMutating &&
        (try? validate(updated, id: proformaId)) != nil
    }
    func retireChild(generation: UInt64) {
        guard nativeReadLifetime, generation == nativeEpoch else { return }
        conceal()
    }
    func suspend() {
        guard nativeReadLifetime else { return }
        nativeIsActive = false
        conceal()
    }
    func invalidateContext() {
        guard nativeReadLifetime else { return }
        nativeInvalidated = true
        suspend()
    }
    func resume() async {
        guard nativeReadLifetime else { if shouldLoadOnAppear { await load() }; return }
        guard contextIsCurrent, !Task.isCancelled else { suspend(); return }
        nativeIsActive = true
        guard !isLoading, !hasAuthorizedRead, !isWritePending else { return }
        await load()
    }
    private func finishOperation(_ operation: UUID) {
        guard operationID == operation else { return }
        operationID = nil; nativeOperationEpoch = nil; isLoading = false
        isMutating = isWritePending
        if nativeReadLifetime && (Task.isCancelled || !contextIsCurrent) { suspend() }
    }
    private func beginWrite(_ operation: UUID) {
        if nativeReadLifetime { nativePendingWrite = operation }
    }
    private func finishWrite(_ operation: UUID, confirmed: Bool) {
        if nativeReadLifetime, nativePendingWrite == operation {
            nativePendingWrite = nil
            // A later GET is not evidence that a timed-out write has terminated.
            if !confirmed { hasUnconfirmedCommand = true }
            if operationID == nil { isMutating = false }
        }
        finishOperation(operation)
    }

    private var row: BusinessProforma?
    private var readGeneration: UInt64?
    private var operationID: UUID?
    private var chainID: UUID?
    private let documentLifetime = BusinessProformaDocumentLifetime()
    private var file: BusinessProformaDownloadedDocument? {
        didSet { documentLifetime.replace(with: file) }
    }
    private var convertedSaleId: String?
    private let expectedBranch: String?
    private let expectedActivity: String?
    private(set) var isLoading = false
    private(set) var isMutating = false
    private(set) var proformaId: String
    var proforma: BusinessProforma? { hasAuthorizedRead ? row : nil }
    var downloadedDocument: BusinessProformaDownloadedDocument? { proforma == nil || !commandSession.canWrite || file?.isAvailable == false ? nil : file }
    var lastConvertedSaleId: String? { proforma == nil || !commandSession.canWrite ? nil : convertedSaleId }
    var isAccessDenied: Bool { accessScope.isDenied }
    var errorMessage: String?
    var infoMessage: String?
    var rejectionReason = ""
    var revisionReason = "Cambio solicitado por cliente"
    let organizationId: String
    let revisions: BusinessRevisions
    let effectivePermissions: Set<String>
    let accessScope: BusinessProformaAccessScope
    private let repository: BusinessProformasRepository

    init(organizationId: String, proformaId: String, revisions: BusinessRevisions, initialProforma: BusinessProforma? = nil,
         effectivePermissions: Set<String>, repository: BusinessProformasRepository, accessScope: BusinessProformaAccessScope? = nil,
         readBranchId: String? = nil, readActivityId: String? = nil,
         isContextCurrent: @escaping () -> Bool = { true }) {
        self.organizationId = organizationId; self.proformaId = proformaId; self.revisions = revisions
        self.effectivePermissions = effectivePermissions; self.repository = repository
        self.accessScope = accessScope ?? BusinessProformaAccessScope()
        expectedBranch = readBranchId ?? initialProforma?.branchId
        expectedActivity = readActivityId ?? initialProforma?.activityId
        self.parentIsCurrent = isContextCurrent
        self.commandSession = BusinessProformaCommandSession(organizationId: organizationId, repository: repository)
    }
    var shouldLoadOnAppear: Bool { proforma == nil && !isLoading }
    var canRead: Bool { permission("view") || hasPermission(["business.sales.view", "sales.view"]) }
    var canEdit: Bool { ready && proforma?.canEditDraft == true && permission("update") }
    var canSend: Bool { ready && proforma?.canSend == true && permission("send") }
    var canAccept: Bool { ready && proforma?.canAccept == true && permission("accept") }
    var canReject: Bool { ready && proforma?.canReject == true && permission("reject") }
    var canExpire: Bool { ready && proforma?.canExpire == true && permission("expire") }
    var canCreateRevision: Bool { ready && proforma?.canCreateRevision == true && permission("revision") }
    var canConvertToSale: Bool { ready && proforma?.canConvertToSale == true && permission("convert_to_sale") }
    var canAcceptAndConvertToSale: Bool {
        guard ready, let proforma, proforma.hasRealCustomer, proforma.convertedSaleId == nil,
              [.draft, .sent, .accepted].contains(proforma.status), permission("convert_to_sale") else { return false }
        if proforma.status == .draft && !permission("send") { return false }
        if [.draft, .sent].contains(proforma.status) && !permission("accept") { return false }
        return true
    }
    private var baseReady: Bool {
        proforma != nil && commandSession.canWrite && !isLoading && !isMutating && !Task.isCancelled &&
        (!nativeReadLifetime || (!isWritePending && !hasUnconfirmedCommand))
    }
    private var ready: Bool { baseReady && chainID == nil }
    func conceal() {
        commandSession.invalidateRead()
        if nativeReadLifetime {
            nativeEpoch &+= 1; nativePublishedEpoch = nil; nativeOperationEpoch = nil
            if isWritePending { hasUnconfirmedCommand = true }
        }
        chainID = nil; operationID = nil; readGeneration = nil; row = nil; file = nil; convertedSaleId = nil
        isLoading = false; isMutating = isWritePending; errorMessage = nil; infoMessage = nil
        rejectionReason = ""; revisionReason = ""
    }
    func load() async {
        if nativeReadLifetime {
            guard nativeIsActive, contextIsCurrent, !Task.isCancelled else { suspend(); return }
            guard !isWritePending else { return }
        }
        guard !Task.isCancelled else { return }
        conceal()
        guard canRead else { errorMessage = "No tienes permiso para consultar esta proforma."; return }
        let operation = UUID(); let generation = accessScope.generation; let id = proformaId
        operationID = operation; nativeOperationEpoch = nativeEpoch; isLoading = true
        defer { finishOperation(operation) }
        let boundary: SaleCommandOutcomeStore.Snapshot?
        do { boundary = try commandSession.captureRead() }
        catch { errorMessage = "No fue posible verificar las operaciones pendientes."; return }
        do {
            let response = try await repository.getProforma(organizationId: organizationId, proformaId: id)
            guard current(operation, generation), commandSession.acceptRead(boundary) else { return }
            try validate(response, id: id)
            guard accessScope.acceptRead(generation) else { return }
            row = response; readGeneration = generation
            if nativeReadLifetime { nativePublishedEpoch = nativeEpoch }
        } catch { if commandSession.matches(boundary) { handle(error, operation, generation) } }
    }
    func refresh() async { await load() }
    func apply(_ updated: BusinessProforma) {
        guard !nativeReadLifetime else { return }
        guard ready, (try? validate(updated, id: proformaId)) != nil else { return }
        row = updated; file = nil; convertedSaleId = nil; errorMessage = nil
    }
    @discardableResult
    func markAsShared() async -> Bool {
        guard ready, let proforma, proforma.hasRealCustomer else { return false }
        if [.sent, .accepted, .converted].contains(proforma.status) { return true }
        guard canSend else { return false }
        return await change(.send)
    }
    func send() async { await markAsShared() }
    func accept() async { guard canAccept else { return }; await change(.accept) }
    func reject() async {
        guard canReject else { return }
        guard !rejectionReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { errorMessage = "Ingresa una razón para rechazar la proforma."; return }
        await change(.reject)
    }
    func expire() async { guard canExpire else { return }; await change(.expire) }
    func createRevision() async {
        guard canCreateRevision else { return }
        guard !revisionReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { errorMessage = "Ingresa una razón para crear revisión."; return }
        await change(.revision)
    }
    private enum Change: Equatable { case send, accept, reject, expire, revision }
    @discardableResult
    private func change(_ change: Change) async -> Bool {
        guard baseReady else { return false }
        let operation = UUID(); let generation = accessScope.generation; let id = proformaId
        operationID = operation; nativeOperationEpoch = nativeEpoch; isMutating = true; file = nil; convertedSaleId = nil; errorMessage = nil; infoMessage = nil
        beginWrite(operation)
        var confirmed = false
        defer { finishWrite(operation, confirmed: confirmed) }
        do {
            let kind: SaleCommandOutcomeStore.ProformaCommand
            switch change { case .send: kind = .send; case .accept: kind = .accept; case .reject: kind = .reject; case .expire: kind = .expire; case .revision: kind = .revision }
            let key = Self.key("proforma-" + kind.rawValue, id)
            try commandSession.begin(owner: operation, command: kind, proformaId: id, key: key)
            guard current(operation, generation), commandSession.owns(operation) else { return false }
            let response: BusinessProforma
            switch change {
            case .send: response = try await repository.send(organizationId: organizationId, proformaId: id, revisions: revisions, idempotencyKey: key)
            case .accept: response = try await repository.accept(organizationId: organizationId, proformaId: id, revisions: revisions, idempotencyKey: key)
            case .reject: response = try await repository.reject(organizationId: organizationId, proformaId: id, revisions: revisions, idempotencyKey: key, reason: rejectionReason.trimmingCharacters(in: .whitespacesAndNewlines))
            case .expire: response = try await repository.expire(organizationId: organizationId, proformaId: id, revisions: revisions, idempotencyKey: key)
            case .revision: response = try await repository.createRevision(organizationId: organizationId, proformaId: id, revisions: revisions, idempotencyKey: key, request: .init(validUntil: nil, lines: nil, notes: nil, terms: nil, reason: revisionReason.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            guard current(operation, generation), !isAccessDenied, commandSession.owns(operation) else { return false }
            try validate(response, id: change == .revision ? nil : id)
            let expected: BusinessProformaStatus
            switch change { case .send: expected = .sent; case .accept: expected = .accepted; case .reject: expected = .rejected; case .expire: expected = .expired; case .revision: expected = .draft }
            guard response.status == expected else { throw APIError.transport("El estado recibido no corresponde a la acción solicitada.") }
            try commandSession.complete(owner: operation)
            if nativeReadLifetime && response.id != proformaId {
                nativeEpoch &+= 1; nativePublishedEpoch = nativeEpoch; nativeOperationEpoch = nativeEpoch
            }
            row = response; proformaId = response.id; infoMessage = "Proforma actualizada."
            confirmed = true
            return true
        } catch let error as APIError where error.statusCode == 409 && (change == .send || change == .accept) {
            guard current(operation, generation) else { return false }
            guard commandSession.allowsLegacyRecovery else { handle(error, operation, generation); return false }
            do {
                let response = try await repository.getProforma(organizationId: organizationId, proformaId: id)
                guard current(operation, generation), !isAccessDenied, commandSession.owns(operation) else { return false }
                try validate(response, id: id); row = response
                let valid = change == .send ? [.sent, .accepted, .converted].contains(response.status) : [.accepted, .converted].contains(response.status)
                if !valid { errorMessage = nativeReadLifetime ? "No se pudo confirmar la acción. Actualiza para consultar el estado." : error.userMessage }
                confirmed = valid
                return valid
            } catch { handle(error, operation, generation) }
        } catch { handle(error, operation, generation) }
        return false
    }
    @discardableResult
    func acceptAndConvertToSale() async -> String? {
        guard canAcceptAndConvertToSale else { return nil }
        let chain = UUID(); chainID = chain
        defer { if chainID == chain { chainID = nil } }
        let generation = accessScope.generation
        if proforma?.status == .draft { guard await change(.send) else { return nil } }
        guard chainID == chain, accessScope.accepts(generation), !Task.isCancelled else { return nil }
        if proforma?.status == .sent { guard baseReady, permission("accept"), await change(.accept) else { return nil } }
        guard chainID == chain, accessScope.accepts(generation), !Task.isCancelled else { return nil }
        return await performConversion()
    }
    @discardableResult
    func convertToSale() async -> String? {
        guard ready else { return nil }
        return await performConversion()
    }
    private func performConversion() async -> String? {
        guard baseReady else { return nil }
        if let existing = proforma?.convertedSaleId?.trimmedNilIfBlankForProforma { return existing }
        guard proforma?.canConvertToSale == true, permission("convert_to_sale") else { return nil }
        let operation = UUID(); let generation = accessScope.generation; let id = proformaId
        operationID = operation; nativeOperationEpoch = nativeEpoch; isMutating = true; file = nil; convertedSaleId = nil; errorMessage = nil; infoMessage = nil
        beginWrite(operation)
        var confirmed = false
        defer { finishWrite(operation, confirmed: confirmed) }
        do {
            let key = Self.key("proforma-convert-sale", id)
            try commandSession.begin(owner: operation, command: .convert, proformaId: id, key: key)
            guard current(operation, generation), commandSession.owns(operation) else { return nil }
            let response = try await repository.convertToSale(organizationId: organizationId, proformaId: id, revisions: revisions, idempotencyKey: key)
            guard current(operation, generation), !isAccessDenied, commandSession.owns(operation) else { return nil }
            guard !response.hasForbiddenSideEffects, let saleId = response.saleId.trimmedNilIfBlankForProforma else {
                throw APIError.transport("No se recibió una conversión válida.")
            }
            guard commandSession.allowsLegacyRecovery || !response.wasAlreadyConverted else {
                throw APIError.transport("La conversión requiere verificar el resultado de la operación original.")
            }
            if let embedded = response.proforma { try validate(embedded, id: id) }
            let verified = try await repository.getProforma(organizationId: organizationId, proformaId: id)
            guard current(operation, generation), !isAccessDenied, commandSession.owns(operation) else { return nil }
            try validate(verified, id: id)
            guard verified.convertedSaleId == saleId else { throw APIError.transport("La consulta no confirmó la venta creada.") }
            guard commandSession.allowsLegacyRecovery || verified.status == .converted else {
                throw APIError.transport("El estado recibido no corresponde a la conversión.")
            }
            try commandSession.complete(owner: operation)
            row = verified; convertedSaleId = saleId; infoMessage = "Venta creada. Abriendo detalle para confirmar y cobrar."
            confirmed = true
            return saleId
        } catch let error as APIError where error.statusCode == 409 {
            guard current(operation, generation) else { return nil }
            guard commandSession.allowsLegacyRecovery else { handle(error, operation, generation); return nil }
            do {
                let verified = try await repository.getProforma(organizationId: organizationId, proformaId: id)
                guard current(operation, generation), !isAccessDenied, commandSession.owns(operation) else { return nil }
                try validate(verified, id: id); row = verified
                guard let saleId = verified.convertedSaleId?.trimmedNilIfBlankForProforma else { errorMessage = nativeReadLifetime ? "No se pudo confirmar la conversión. Actualiza para consultar el estado." : error.userMessage; return nil }
                convertedSaleId = saleId; infoMessage = "La venta ya estaba creada. Abriendo venta."
                confirmed = true
                return saleId
            } catch { handle(error, operation, generation) }
        } catch { handle(error, operation, generation) }
        return nil
    }
    func downloadDocument() async {
        guard ready else { return }
        let operation = UUID(); let generation = accessScope.generation; let id = proformaId
        operationID = operation; nativeOperationEpoch = nativeEpoch; isMutating = true; file = nil; errorMessage = nil; infoMessage = nil
        defer { finishOperation(operation) }
        do {
            let response = try await repository.downloadDocumentHtml(organizationId: organizationId, proformaId: id)
            var retained = false
            defer { if !retained { response.discardTemporaryFile() } }
            guard current(operation, generation), !isAccessDenied else { return }
            guard commandSession.canWrite else { return }
            guard response.localURL.isFileURL, response.sizeBytes > 0, !response.fileName.isEmpty, response.isAvailable else {
                throw APIError.transport("No se recibió un documento local válido.")
            }
            file = response; retained = true
        } catch { handle(error, operation, generation) }
    }
    private func current(_ operation: UUID, _ generation: UInt64) -> Bool {
        operationID == operation && accessScope.generation == generation && !Task.isCancelled &&
        (!nativeReadLifetime || (nativeIsActive && contextIsCurrent && nativeOperationEpoch == nativeEpoch))
    }
    private func handle(_ error: Error, _ operation: UUID, _ generation: UInt64) {
        guard current(operation, generation), !isWritePending || commandSession.owns(operation) else { return }
        if BusinessReadAccessState.isDenial(error) {
            accessScope.deny(); row = nil; readGeneration = nil; file = nil; convertedSaleId = nil
            rejectionReason = ""; revisionReason = ""; infoMessage = nil
            errorMessage = BusinessReadAccessState.restrictedMessage
        } else if error is CancellationError {
            if nativeReadLifetime { conceal() }
        } else {
            errorMessage = nativeReadLifetime ? "No se pudo verificar la operación. Actualiza para consultar el estado." :
                ((error as? APIError)?.userMessage ?? "No fue posible completar la operación.")
        }
    }
    private func validate(_ value: BusinessProforma, id: String?) throws {
        guard !value.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, id == nil || value.id == id, value.organizationId == organizationId,
              expectedBranch == nil || value.branchId == expectedBranch, expectedActivity == nil || value.activityId == expectedActivity else {
            throw APIError.transport("La respuesta no corresponde a la proforma solicitada.")
        }
    }
    private func permission(_ operation: String) -> Bool {
        hasPermission(["business.proformas.\(operation)", "proformas.\(operation)", "business.sales.create", "sales.create"])
    }
    private func hasPermission(_ candidates: [String]) -> Bool {
        effectivePermissions.contains("*") || candidates.contains(where: effectivePermissions.contains)
    }
    private static func key(_ prefix: String, _ id: String) -> IdempotencyKey {
        IdempotencyKey(rawValue: "\(prefix)-\(id)-\(UUID().uuidString.lowercased())")
    }
}

struct BusinessProformaLineDraft: Identifiable, Equatable {
    let id: String
    var productId: String?
    var sku: String?
    var displayName: String
    var quantity: String
    var unitPrice: String
    var discountAmount: String
    var taxAmount: String
    var taxProfileCode: String?
    var taxRatePercent: String?
    var notes: String

    init(
        id: String = UUID().uuidString,
        productId: String? = nil,
        sku: String? = nil,
        displayName: String = "",
        quantity: String = "1",
        unitPrice: String = "0.00",
        discountAmount: String = "0.00",
        taxAmount: String = "0.00",
        taxProfileCode: String? = nil,
        taxRatePercent: String? = nil,
        notes: String = ""
    ) {
        self.id = id
        self.productId = productId
        self.sku = sku
        self.displayName = displayName
        self.quantity = quantity
        self.unitPrice = unitPrice
        self.discountAmount = discountAmount
        self.taxAmount = taxAmount
        self.taxProfileCode = taxProfileCode
        self.taxRatePercent = taxRatePercent
        self.notes = notes
    }

    init(line: BusinessProformaLine) {
        self.init(
            id: line.lineId,
            productId: line.productId,
            sku: line.sku,
            displayName: line.displayName,
            quantity: line.quantity,
            unitPrice: line.unitPrice,
            discountAmount: line.discountAmount,
            taxAmount: line.taxAmount,
            taxProfileCode: nil,
            taxRatePercent: nil,
            notes: line.notes ?? ""
        )
    }

    var estimatedRawSubtotal: Decimal {
        Self.decimal(quantity) * Self.decimal(unitPrice)
    }

    var estimatedNetSubtotal: Decimal {
        max(Decimal.zero, estimatedRawSubtotal - Self.decimal(discountAmount))
    }

    var estimatedTaxAmount: Decimal {
        if let taxRatePercent = taxRatePercent?.trimmedNilIfBlankForProforma {
            return Self.taxAmount(
                quantity: quantity,
                unitPrice: unitPrice,
                discountAmount: discountAmount,
                taxRatePercent: taxRatePercent
            )
        }
        return Self.decimal(taxAmount)
    }

    var estimatedTaxAmountText: String {
        Self.money(estimatedTaxAmount)
    }

    var estimatedGrandTotal: Decimal {
        estimatedNetSubtotal + estimatedTaxAmount
    }

    var estimatedGrandTotalText: String {
        Self.money(estimatedGrandTotal)
    }

    func canMerge(with product: BusinessProduct) -> Bool {
        productId == product.id &&
        Self.normalizedMoney(unitPrice) == Self.normalizedMoney(product.price?.amount ?? "0.00") &&
        Self.normalizedMoney(discountAmount) == "0.00" &&
        normalizedTaxProfileCode == Self.normalizedTaxProfileCode(product.taxProfileCode) &&
        notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    mutating func incrementQuantity() {
        quantity = Self.quantity(Self.decimal(quantity) + Decimal(1))
        taxAmount = estimatedTaxAmountText
    }

    var input: BusinessProformaLineInput {
        BusinessProformaLineInput(
            productId: productId?.trimmedNilIfBlankForProforma,
            sku: sku?.trimmedNilIfBlankForProforma,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            quantity: quantity.trimmingCharacters(in: .whitespacesAndNewlines),
            unitPrice: unitPrice.trimmingCharacters(in: .whitespacesAndNewlines),
            discountAmount: discountAmount.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmptyForProforma ?? "0.00",
            taxAmount: estimatedTaxAmountText,
            notes: notes.trimmedNilIfBlankForProforma
        )
    }

    var isValid: Bool {
        productId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false &&
        !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        Decimal(string: quantity.trimmingCharacters(in: .whitespacesAndNewlines)).map { $0 > 0 } == true &&
        Decimal(string: unitPrice.trimmingCharacters(in: .whitespacesAndNewlines)).map { $0 >= 0 } == true
    }

    var normalizedTaxProfileCode: String? {
        Self.normalizedTaxProfileCode(taxProfileCode)
    }

    private static func normalizedTaxProfileCode(_ value: String?) -> String? {
        guard let normalized = value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !normalized.isEmpty
        else {
            return nil
        }
        return normalized
    }

    static func taxRatePercent(for product: BusinessProduct) -> String {
        let treatment = SaleLineTaxTreatmentOption.defaultForCatalogItem(product)
        return percent(treatment.localTaxRate(using: .ecuadorStagingFallback))
    }

    static func taxAmount(
        quantity: String,
        unitPrice: String,
        discountAmount: String,
        taxRatePercent: String
    ) -> Decimal {
        let rawSubtotal = decimal(quantity) * decimal(unitPrice)
        let netSubtotal = max(Decimal.zero, rawSubtotal - decimal(discountAmount))
        return roundMoney(netSubtotal * decimal(taxRatePercent) / Decimal(100))
    }

    private static func decimal(_ value: String) -> Decimal {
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

    private static func percent(_ value: Decimal) -> String {
        let number = NSDecimalNumber(decimal: value)
        let double = number.doubleValue
        if double.rounded() == double {
            return String(format: "%.0f", double)
        }
        return String(format: "%.2f", double)
    }

    private static func normalizedMoney(_ value: String) -> String {
        money(decimal(value))
    }

    static func money(_ value: Decimal) -> String {
        let number = NSDecimalNumber(decimal: roundMoney(value))
        return String(format: "%.2f", number.doubleValue)
    }

    private static func quantity(_ value: Decimal) -> String {
        let number = NSDecimalNumber(decimal: value)
        let double = number.doubleValue
        if double.rounded() == double {
            return String(format: "%.0f", double)
        }
        return String(format: "%.2f", double)
    }
}

struct BusinessProformaCustomerPickerLease: Equatable, Identifiable {
    let id: UUID
    let generation: UInt64
}

@MainActor
@Observable
class BusinessProformaFormViewModel {
    enum Mode: Equatable {
        case create
        case edit(BusinessProforma)
    }

    private let commandSession: BusinessProformaCommandSession
    var hasPendingJournal: Bool { commandSession.isBlocked }
    private var nativeFormLifetime = false
    private var nativeIsActive = false
    private var nativeInvalidated = false
    private var nativeEpoch: UInt64 = 0
    private var nativeAuthorizedEpoch: UInt64?
    private var nativeProductEpoch: UInt64?
    private var nativeProductQuery: String?
    private var nativePendingWrite: UUID?
    private var nativeSavedReceipt: BusinessProforma?
    private var activeCustomerPicker: BusinessProformaCustomerPickerLease?
    private(set) var hasUnconfirmedSave = false
    private(set) var hasCompletedSave = false

    func makeNativeFormModel() -> BusinessProformaFormViewModel {
        let model = BusinessProformaFormViewModel(mode: mode, organizationId: organizationId,
            branchId: branchId, activityId: activityId, revisions: revisions,
            effectivePermissions: effectivePermissions, proformasRepository: proformasRepository,
            productsRepository: productsRepository, accessScope: accessScope)
        model.nativeFormLifetime = true
        model.commandSession.isEnabled = true
        model.concealDraft()
        return model
    }
    var contextIsCurrent: Bool {
        !nativeInvalidated && !isAccessDenied &&
        [organizationId, branchId, activityId, revisions.catalogRevision, revisions.taxConfigurationRevision].allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } && editIdentityIsValid
    }
    private var editIdentityIsValid: Bool {
        guard case let .edit(row) = mode else { return true }
        return !row.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            row.organizationId == organizationId && row.branchId == branchId && row.activityId == activityId
    }
    var accessGeneration: UInt64 { nativeFormLifetime ? nativeEpoch : accessScope.generation }
    var isWritePending: Bool { nativePendingWrite != nil }
    var canEditFields: Bool {
        hasCurrentAccess && canWrite && commandSession.canWrite && (!nativeFormLifetime ||
            (!isWritePending && !hasUnconfirmedSave && !hasCompletedSave))
    }
    var hasCurrentProductRead: Bool {
        hasCurrentAccess && (!nativeFormLifetime || (canEditFields && !isSearchingProducts && productRequest == nil &&
            nativeProductEpoch == nativeEpoch && nativeProductQuery == productSearch.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
    var visibleErrorMessage: String? {
        nativeFormLifetime && (!nativeIsActive || !contextIsCurrent) ? nil : errorMessage
    }
    var visibleInfoMessage: String? { hasCurrentAccess ? infoMessage : nil }
    func canUseSnapshot(generation: UInt64) -> Bool {
        hasCurrentAccess && !Task.isCancelled && generation == accessGeneration
    }
    func canDeliverSaved(_ receipt: BusinessProforma, generation: UInt64) -> Bool {
        canUseSnapshot(generation: generation) && hasCompletedSave && nativeSavedReceipt == receipt
    }
    func beginCustomerPicker() -> BusinessProformaCustomerPickerLease? {
        guard canEditFields, !isSaving, !Task.isCancelled, activeCustomerPicker == nil else { return nil }
        let lease = BusinessProformaCustomerPickerLease(id: UUID(), generation: accessGeneration)
        activeCustomerPicker = lease
        return lease
    }
    func canUseCustomerPicker(_ lease: BusinessProformaCustomerPickerLease) -> Bool {
        canEditFields && !isSaving && canUseSnapshot(generation: lease.generation) && activeCustomerPicker == lease
    }
    func closeCustomerPicker(_ lease: BusinessProformaCustomerPickerLease) {
        if activeCustomerPicker == lease { activeCustomerPicker = nil }
    }
    @discardableResult
    func takeCustomerSelection(_ customer: BusinessCustomer, lease: BusinessProformaCustomerPickerLease) -> Bool {
        guard canUseCustomerPicker(lease), !customer.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        selectCustomer(customer)
        guard selectedCustomer == customer else { return false }
        activeCustomerPicker = nil
        return true
    }
    func receiveCustomerPickerDenial(_ error: APIError, lease: BusinessProformaCustomerPickerLease) {
        guard canUseCustomerPicker(lease), BusinessReadAccessState.isDenial(error) else { return }
        handleFailure(error)
    }
    func suspend() {
        guard nativeFormLifetime else { return }
        nativeIsActive = false
        concealDraft()
    }
    func invalidateContext() {
        guard nativeFormLifetime else { return }
        nativeInvalidated = true
        suspend()
    }
    func resume() async {
        guard nativeFormLifetime else { await authorizeIfNeeded(); return }
        guard contextIsCurrent, !Task.isCancelled else { suspend(); return }
        nativeIsActive = true
        guard !isWritePending, !hasUnconfirmedSave, !hasCompletedSave else { return }
        await authorizeIfNeeded()
    }
    private func retireProductRead() {
        productRequest = nil; productResults = []; isSearchingProducts = false
        nativeProductEpoch = nil; nativeProductQuery = nil
    }
    private func finishAuthorization(_ request: UUID) {
        guard readRequest == request else { return }
        readRequest = nil; isAuthorizing = false
        if nativeFormLifetime && (Task.isCancelled || !contextIsCurrent) { suspend() }
    }
    private func finishProducts(_ request: UUID) {
        guard productRequest == request else { return }
        productRequest = nil; isSearchingProducts = false
        if nativeFormLifetime && (Task.isCancelled || !contextIsCurrent) { retireProductRead() }
    }
    private func finishSave(_ request: UUID, confirmed: Bool) {
        if nativeFormLifetime, nativePendingWrite == request {
            nativePendingWrite = nil
            if !confirmed { hasUnconfirmedSave = true }
            isSaving = false
        }
        if saveRequest == request {
            saveRequest = nil; isSaving = false
            if nativeFormLifetime && (Task.isCancelled || !contextIsCurrent) { suspend() }
        }
    }

    private(set) var isSaving = false
    private(set) var isSearchingProducts = false
    private var productRows: [BusinessProduct] = []
    private(set) var productResults: [BusinessProduct] {
        get { nativeFormLifetime && !hasCurrentProductRead ? [] : productRows }
        set { productRows = newValue }
    }
    var errorMessage: String?
    var infoMessage: String?
    var productSearch = "" { didSet { if oldValue != productSearch { retireProductRead() } } }
    var selectedCustomer: BusinessCustomer?
    var manualCustomerName = ""
    var validUntil = ""
    var notes = ""
    var terms = "No es factura. Cotización comercial sujeta a confirmación."
    var lines: [BusinessProformaLineDraft] = []

    private var mode: Mode
    let organizationId: String
    let branchId: String
    let activityId: String
    let revisions: BusinessRevisions
    let effectivePermissions: Set<String>

    let accessScope: BusinessProformaAccessScope
    private let initialGeneration: UInt64
    private var authorized = false
    private var productRequest: UUID?
    private var saveRequest: UUID?
    private var readRequest: UUID?
    private(set) var isAuthorizing = false
    var isAccessDenied: Bool { accessScope.isDenied || initialGeneration != accessScope.generation }
    var hasCurrentAccess: Bool {
        authorized && !isAccessDenied && (!nativeFormLifetime ||
            (nativeIsActive && contextIsCurrent && !Task.isCancelled && nativeAuthorizedEpoch == nativeEpoch))
    }
    var canWrite: Bool {
        let verb: String
        switch mode { case .create: verb = "create"; case .edit: verb = "update" }
        return effectivePermissions.contains("*") || ["business.proformas.\(verb)", "proformas.\(verb)", "business.sales.create", "sales.create"].contains(where: effectivePermissions.contains)
    }

    func concealDraft() {
        commandSession.invalidateRead()
        if nativeFormLifetime {
            nativeEpoch &+= 1; nativeAuthorizedEpoch = nil; nativeSavedReceipt = nil
            if isWritePending { hasUnconfirmedSave = true }
            errorMessage = nil
        }
        activeCustomerPicker = nil; nativeProductEpoch = nil; nativeProductQuery = nil
        authorized = false; productRequest = nil; saveRequest = nil; readRequest = nil
        isSaving = isWritePending; isSearchingProducts = false; isAuthorizing = false
        productResults = []; selectedCustomer = nil; manualCustomerName = ""; lines = []
        validUntil = ""; notes = ""; terms = ""; productSearch = ""; infoMessage = nil
    }

    func authorizeIfNeeded() async {
        if nativeFormLifetime {
            guard nativeIsActive, contextIsCurrent, !Task.isCancelled else { suspend(); return }
            guard !isWritePending, !hasUnconfirmedSave, !hasCompletedSave else { return }
        }
        guard !Task.isCancelled, !isAccessDenied, !authorized, !isAuthorizing, canWrite else { return }
        if nativeFormLifetime { concealDraft() }
        let boundary: SaleCommandOutcomeStore.Snapshot?
        do { boundary = try commandSession.captureRead() }
        catch { errorMessage = "No fue posible verificar las operaciones pendientes."; return }
        guard case let .edit(previous) = mode else {
            guard commandSession.acceptRead(boundary) else { return }
            authorized = true
            if nativeFormLifetime {
                nativeAuthorizedEpoch = nativeEpoch
                terms = "No es factura. Cotización comercial sujeta a confirmación."
            }
            return
        }
        let request = UUID(); readRequest = request; isAuthorizing = true
        defer { finishAuthorization(request) }
        do {
            let response = try await proformasRepository.getProforma(organizationId: organizationId, proformaId: previous.id)
            guard readRequest == request, !Task.isCancelled, !isAccessDenied,
                  !nativeFormLifetime || (nativeIsActive && contextIsCurrent) else { return }
            guard commandSession.matches(boundary) else { return }
            guard response.id == previous.id, response.organizationId == organizationId, response.branchId == branchId,
                  response.activityId == activityId, response.canEditDraft else {
                errorMessage = "El borrador ya no está disponible para editar."; return
            }
            guard commandSession.acceptRead(boundary) else { return }
            mode = .edit(response); manualCustomerName = response.customerSnapshot?.displayName ?? ""
            validUntil = response.validUntil ?? ""; notes = response.notes ?? ""; terms = response.terms ?? ""
            lines = response.lines.map(BusinessProformaLineDraft.init(line:)); authorized = true; errorMessage = nil
            if nativeFormLifetime { nativeAuthorizedEpoch = nativeEpoch }
        } catch {
            guard readRequest == request, !Task.isCancelled, !isAccessDenied,
                  !nativeFormLifetime || (nativeIsActive && contextIsCurrent) else { return }
            guard commandSession.matches(boundary) else { return }
            handleFailure(error)
        }
    }

    private func handleFailure(_ error: Error) {
        if BusinessReadAccessState.isDenial(error) {
            accessScope.deny(); concealDraft(); errorMessage = BusinessReadAccessState.restrictedMessage
        } else if error is CancellationError {
            if nativeFormLifetime { retireProductRead() }
        } else {
            errorMessage = nativeFormLifetime ? "No fue posible verificar la operación. Vuelve a consultar el estado." :
                ((error as? APIError)?.userMessage ?? "No fue posible completar la operación.")
        }
    }

    private let proformasRepository: BusinessProformasRepository
    private let productsRepository: ProductsRepository

    init(
        mode: Mode,
        organizationId: String,
        branchId: String,
        activityId: String,
        revisions: BusinessRevisions,
        effectivePermissions: Set<String>,
        proformasRepository: BusinessProformasRepository,
        productsRepository: ProductsRepository,
        accessScope: BusinessProformaAccessScope? = nil
    ) {
        let resolvedAccess = accessScope ?? BusinessProformaAccessScope()
        self.accessScope = resolvedAccess
        self.initialGeneration = resolvedAccess.generation
        if case .create = mode { self.authorized = !resolvedAccess.isDenied }
        self.mode = mode
        self.organizationId = organizationId
        self.branchId = branchId
        self.activityId = activityId
        self.revisions = revisions
        self.effectivePermissions = effectivePermissions
        self.proformasRepository = proformasRepository
        self.commandSession = BusinessProformaCommandSession(organizationId: organizationId, repository: proformasRepository)
        self.productsRepository = productsRepository

        if case let .edit(proforma) = mode {
            selectedCustomer = nil
            manualCustomerName = proforma.customerSnapshot?.displayName ?? ""
            validUntil = proforma.validUntil ?? ""
            notes = proforma.notes ?? ""
            terms = proforma.terms ?? "No es factura. Cotización comercial sujeta a confirmación."
            lines = proforma.lines.map(BusinessProformaLineDraft.init(line:))
        } else {
            lines = []
        }
    }

    var title: String {
        switch mode {
        case .create: return "Nueva proforma"
        case .edit: return "Editar borrador"
        }
    }

    var saveButtonTitle: String {
        switch mode {
        case .create: return "Guardar y continuar"
        case .edit: return "Guardar cambios"
        }
    }

    var canSave: Bool {
        canEditFields && !isSaving && (!nativeFormLifetime || activeCustomerPicker == nil) &&
        lines.contains(where: { $0.isValid }) && hasConvertibleCustomer
    }

    private var hasConvertibleCustomer: Bool {
        if let selectedCustomer {
            return !Self.isFinalConsumerCandidate(
                customerId: selectedCustomer.id,
                displayName: selectedCustomer.displayName,
                identification: selectedCustomer.identificationNumber
            )
        }
        if case let .edit(proforma) = mode {
            guard let customerId = proforma.customerId?.trimmingCharacters(in: .whitespacesAndNewlines), !customerId.isEmpty else {
                return false
            }
            return !Self.isFinalConsumerIdentifier(customerId)
        }
        return false
    }

    func selectCustomer(_ customer: BusinessCustomer) {
        guard hasCurrentAccess, canWrite else { return }
        if nativeFormLifetime {
            guard canEditFields, !Task.isCancelled, !customer.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        }
        guard !Self.isFinalConsumerCandidate(
            customerId: customer.id,
            displayName: customer.displayName,
            identification: customer.identificationNumber
        ) else {
            selectedCustomer = nil
            manualCustomerName = ""
            errorMessage = "Consumidor final no aplica para proformas. Selecciona o crea un cliente real."
            return
        }

        selectedCustomer = customer
        manualCustomerName = customer.displayName
        errorMessage = nil
    }

    func searchProducts() async {
        guard hasCurrentAccess, canWrite, !Task.isCancelled else { return }
        if nativeFormLifetime { guard canEditFields else { return }; retireProductRead() }
        let request = UUID(); productRequest = request; productResults = []
        let query = productSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        isSearchingProducts = true
        errorMessage = nil
        defer { finishProducts(request) }

        do {
            let response = try await productsRepository.listProducts(
                organizationId: organizationId,
                branchId: branchId,
                activityId: activityId,
                catalogRevision: revisions.catalogRevision,
                query: query,
                status: "active",
                limit: 30
            )
            guard productRequest == request, hasCurrentAccess, !Task.isCancelled else { return }
            if nativeFormLifetime {
                let ids = response.products.map(\.id)
                guard response.products.count <= 30, Set(ids).count == ids.count,
                      ids.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                      response.catalogRevision == nil || response.catalogRevision == revisions.catalogRevision else {
                    errorMessage = "La respuesta no corresponde a la búsqueda de productos."
                    return
                }
                nativeProductEpoch = nativeEpoch; nativeProductQuery = query
            }
            productResults = response.products
        } catch {
            guard productRequest == request, hasCurrentAccess, !Task.isCancelled else { return }
            handleFailure(error)
        }
    }

    func addProduct(_ candidate: BusinessProduct) {
        if nativeFormLifetime {
            guard canEditFields, hasCurrentProductRead, !Task.isCancelled, productResults.contains(candidate) else { return }
        }
        guard hasCurrentAccess, canWrite, let product = productResults.first(where: { $0.id == candidate.id }) else { return }
        if let index = lines.firstIndex(where: { $0.canMerge(with: product) }) {
            lines[index].incrementQuantity()
            infoMessage = "Cantidad actualizada para \(product.name)."
            return
        }

        let unitPrice = product.price?.amount ?? "0.00"
        let taxRatePercent = BusinessProformaLineDraft.taxRatePercent(for: product)
        let taxAmount = BusinessProformaLineDraft.money(
            BusinessProformaLineDraft.taxAmount(
                quantity: "1",
                unitPrice: unitPrice,
                discountAmount: "0.00",
                taxRatePercent: taxRatePercent
            )
        )

        lines.append(
            BusinessProformaLineDraft(
                productId: product.id,
                sku: product.productsPrimaryCode,
                displayName: product.name,
                quantity: "1",
                unitPrice: unitPrice,
                discountAmount: "0.00",
                taxAmount: taxAmount,
                taxProfileCode: product.taxProfileCode,
                taxRatePercent: taxRatePercent,
                notes: ""
            )
        )
        infoMessage = taxAmount == "0.00"
            ? "Producto agregado sin impuesto referencial según su perfil tributario."
            : "Producto agregado con impuesto referencial de venta."
    }

    func removeLine(_ line: BusinessProformaLineDraft) {
        if nativeFormLifetime { guard canEditFields, !Task.isCancelled else { return } }
        lines.removeAll { $0.id == line.id }
    }

    func save() async -> BusinessProforma? {
        guard hasCurrentAccess, canWrite, !isSaving, !Task.isCancelled else { return nil }
        guard canSave else {
            errorMessage = "Selecciona un cliente real y al menos un producto válido. La conversión a venta valida customerId."
            return nil
        }

        let validLines = lines.filter(\.isValid).map(\.input)
        guard !validLines.isEmpty else {
            errorMessage = "Agrega al menos una línea válida."
            return nil
        }

        let requestID = UUID(); saveRequest = requestID
        if nativeFormLifetime {
            nativePendingWrite = requestID; nativeSavedReceipt = nil
            retireProductRead(); activeCustomerPicker = nil
        }
        isSaving = true
        errorMessage = nil
        infoMessage = nil
        var confirmed = false
        defer { finishSave(requestID, confirmed: confirmed) }

        do {
            let command: SaleCommandOutcomeStore.ProformaCommand
            let proformaId: String?
            switch mode { case .create: command = .create; proformaId = nil; case let .edit(row): command = .update; proformaId = row.id }
            let key = Self.key("proforma-" + command.rawValue + (proformaId.map { "-" + $0 } ?? ""))
            try commandSession.begin(owner: requestID, command: command, proformaId: proformaId, key: key)
            guard saveRequest == requestID, hasCurrentAccess, !Task.isCancelled, commandSession.owns(requestID) else { return nil }
            switch mode {
            case .create:
                let created = try await proformasRepository.createProforma(
                    organizationId: organizationId,
                    revisions: revisions,
                    idempotencyKey: key,
                    request: CreateBusinessProformaRequest(
                        branchId: branchId,
                        activityId: activityId,
                        customerId: selectedCustomer?.id,
                        customerSnapshot: selectedCustomer?.proformaCustomerSnapshot,
                        issueDate: Self.todayString(),
                        validUntil: validUntil.trimmedNilIfBlankForProforma,
                        currency: "USD",
                        lines: validLines,
                        notes: notes.trimmedNilIfBlankForProforma,
                        terms: terms.trimmedNilIfBlankForProforma,
                        sourceContext: "business-ios"
                    )
                )
                guard saveRequest == requestID, hasCurrentAccess, !Task.isCancelled else { return nil }
                guard commandSession.owns(requestID) else { return nil }
                guard !created.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, created.organizationId == organizationId, created.branchId == branchId, created.activityId == activityId else {
                    throw APIError.transport("La respuesta no corresponde a la proforma creada.")
                }
                guard commandSession.allowsLegacyRecovery || created.status == .draft else {
                    throw APIError.transport("El estado recibido no corresponde al borrador guardado.")
                }
                try commandSession.complete(owner: requestID)
                if nativeFormLifetime { hasCompletedSave = true; nativeSavedReceipt = created }
                confirmed = true
                return created

            case let .edit(proforma):
                let updated = try await proformasRepository.updateDraft(
                    organizationId: organizationId,
                    proformaId: proforma.id,
                    revisions: revisions,
                    idempotencyKey: key,
                    request: UpdateDraftBusinessProformaRequest(
                        customerId: selectedCustomer?.id ?? proforma.customerId,
                        customerSnapshot: selectedCustomer?.proformaCustomerSnapshot ?? proforma.customerSnapshot,
                        validUntil: validUntil.trimmedNilIfBlankForProforma,
                        currency: proforma.currency,
                        lines: validLines,
                        notes: notes.trimmedNilIfBlankForProforma,
                        terms: terms.trimmedNilIfBlankForProforma,
                        sourceContext: proforma.sourceContext ?? "business-ios"
                    )
                )
                guard saveRequest == requestID, hasCurrentAccess, !Task.isCancelled else { return nil }
                guard commandSession.owns(requestID) else { return nil }
                guard updated.id == proforma.id, updated.organizationId == organizationId, updated.branchId == branchId, updated.activityId == activityId else {
                    throw APIError.transport("La respuesta no corresponde al borrador editado.")
                }
                guard commandSession.allowsLegacyRecovery || updated.status == .draft else {
                    throw APIError.transport("El estado recibido no corresponde al borrador guardado.")
                }
                try commandSession.complete(owner: requestID)
                if nativeFormLifetime { hasCompletedSave = true; nativeSavedReceipt = updated }
                confirmed = true
                return updated
            }
        } catch {
            guard saveRequest == requestID, hasCurrentAccess, !Task.isCancelled else { return nil }
            guard commandSession.owns(requestID) else { return nil }
            handleFailure(error)
        }

        return nil
    }

    var estimatedSubtotalText: String {
        Self.money(lines.reduce(Decimal.zero) { $0 + $1.estimatedRawSubtotal })
    }

    var estimatedTaxText: String {
        Self.money(lines.reduce(Decimal.zero) { $0 + $1.estimatedTaxAmount })
    }

    var estimatedTotalText: String {
        Self.money(lines.reduce(Decimal.zero) { $0 + $1.estimatedGrandTotal })
    }

    private static func isFinalConsumerCandidate(customerId: String, displayName: String, identification: String) -> Bool {
        isFinalConsumerIdentifier(customerId) ||
        isFinalConsumerIdentifier(displayName) ||
        isFinalConsumerIdentifier(identification)
    }

    private static func isFinalConsumerIdentifier(_ value: String) -> Bool {
        let normalized = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .folding(options: [.diacriticInsensitive], locale: .current)
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        return normalized == "cus_final_consumer" ||
            normalized == "final_consumer" ||
            normalized == "consumidor_final" ||
            normalized.contains("final_consumer") ||
            normalized.contains("consumidor_final")
    }

    private static func decimal(_ value: String) -> Decimal {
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

    private static func percent(_ value: Decimal) -> String {
        let number = NSDecimalNumber(decimal: value)
        let double = number.doubleValue
        if double.rounded() == double {
            return String(format: "%.0f", double)
        }
        return String(format: "%.2f", double)
    }

    private static func money(_ value: Decimal) -> String {
        let number = NSDecimalNumber(decimal: roundMoney(value))
        return String(format: "%.2f", number.doubleValue)
    }

    private static func todayString() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private static func key(_ prefix: String) -> IdempotencyKey {
        IdempotencyKey(rawValue: "\(prefix)-\(UUID().uuidString.lowercased())")
    }
}

private extension String {
    var nilIfEmptyForProforma: String? {
        isEmpty ? nil : self
    }

    var trimmedNilIfBlankForProforma: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private extension Optional where Wrapped == String {
    var trimmedNilIfBlankForProforma: String? {
        guard let value = self else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// The session binds the current read to this model's own durable command. Parent
// route lifetimes remain separate so a child's reservation cannot revoke itself.
@MainActor
@Observable
final class BusinessProformaCommandSession {
    var isEnabled = false
    private let organizationId: String
    private let repository: BusinessProformasRepository
    private let store: SaleCommandOutcomeStore?
    private var readSnapshot: SaleCommandOutcomeStore.Snapshot?
    private var owner: UUID?

    init(organizationId: String, repository: BusinessProformasRepository) {
        self.organizationId = organizationId
        self.repository = repository
        self.store = repository.commandOutcomeStore
    }
    var allowsLegacyRecovery: Bool {
        !isEnabled || (store == nil && repository.commandOutcomeStore == nil)
    }
    var isBlocked: Bool {
        guard isEnabled else { return false }
        guard store === repository.commandOutcomeStore else { return true }
        return store?.isProformaBlocked(organizationId: organizationId) ?? false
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
        return try store?.proformaSnapshot(organizationId: organizationId)
    }
    func matches(_ snapshot: SaleCommandOutcomeStore.Snapshot?) -> Bool {
        guard !allowsLegacyRecovery else { return true }
        guard let store, store === repository.commandOutcomeStore, let snapshot else { return false }
        return (try? store.proformaSnapshot(organizationId: organizationId)) == snapshot
    }
    func acceptRead(_ snapshot: SaleCommandOutcomeStore.Snapshot?) -> Bool {
        guard matches(snapshot) else { return false }
        readSnapshot = snapshot
        return true
    }
    func begin(owner: UUID, command: SaleCommandOutcomeStore.ProformaCommand,
               proformaId: String?, key: IdempotencyKey) throws {
        guard !allowsLegacyRecovery else { return }
        guard canWrite, let store, let readSnapshot else { throw SaleCommandOutcomeStore.StoreError.staleRead }
        try store.beginProforma(organizationId: organizationId, owner: owner, command: command,
            proformaId: proformaId, idempotencyKey: key, expectedSnapshot: readSnapshot)
        self.owner = owner
    }
    func owns(_ candidate: UUID) -> Bool {
        guard !allowsLegacyRecovery else { return true }
        guard let store, store === repository.commandOutcomeStore, owner == candidate,
              let snapshot = try? store.proformaSnapshot(organizationId: organizationId) else { return false }
        return snapshot.isPending && snapshot.owner == candidate
    }
    func complete(owner: UUID) throws {
        guard !allowsLegacyRecovery else { return }
        guard owns(owner), let store else { throw SaleCommandOutcomeStore.StoreError.ownerMismatch }
        readSnapshot = try store.completeProforma(organizationId: organizationId, owner: owner)
        self.owner = nil
    }
}
