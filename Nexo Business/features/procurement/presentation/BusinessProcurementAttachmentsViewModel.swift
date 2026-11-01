//
//  BusinessProcurementAttachmentsViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 16/7/26.
//
import Foundation
import Observation
import UniformTypeIdentifiers

struct BusinessProcurementEvidenceItem: Identifiable, Equatable, Sendable {
    let id: String
    let position: Int

    var displayName: String {
        "Evidencia \(position)"
    }
}

struct BusinessProcurementPendingAttachmentUpload: Equatable, Sendable {
    let fileName: String
    let mediaType: BusinessProcurementAttachmentMediaType
    let data: Data
    let idempotencyKey: IdempotencyKey
    let expectedSourceVersion: Int64?
}

@MainActor
@Observable
class BusinessProcurementAttachmentsViewModel {
    private var access = BusinessReadAccessState()
    private var contextGeneration: UInt64?
    private var readGeneration: UInt64?
    private var operationEpoch = UUID()
    private var downloadOperations: [String: UUID] = [:]
    private let originIsAuthorized: () -> Bool
    private let onAccessDenied: (() -> Void)?
    private let expectedBranchId: String?
    private let expectedSupplierId: String?
    private var storedSourceDisplayName: String
    private var attachmentIds: [String]
    private var storedDownloadedFiles: [String: BusinessProcurementDownloadedFile] = [:]
    private var storedPendingUpload: BusinessProcurementPendingAttachmentUpload?
    private var storedSourceVersion: Int64?
    private var storedIgnoredReferenceCount = 0
    private var storedLastFailedAttachmentId: String?
    private var storedInfoMessage: String?
    private var storedErrorMessage: String?
    private(set) var isUploading = false
    private(set) var deletingAttachmentId: String?
    private(set) var isRefreshingSource = false
    private(set) var needsSourceRefresh = false
    let organizationId: String
    let sourceType: BusinessProcurementAttachmentSourceType
    let sourceId: String
    let accessPolicy: BusinessProcurementAccessPolicy
    let repository: BusinessProcurementRepository

    init(
        organizationId: String,
        sourceType: BusinessProcurementAttachmentSourceType,
        sourceId: String,
        sourceVersion: Int64,
        sourceDisplayName: String,
        attachmentIds: [String],
        activeModules: Set<ModuleCode>,
        effectivePermissions: Set<String>,
        repository: BusinessProcurementRepository,
        expectedBranchId: String? = nil,
        expectedSupplierId: String? = nil,
        originIsAuthorized: (() -> Bool)? = nil,
        onAccessDenied: (() -> Void)? = nil
    ) {
        self.organizationId = organizationId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sourceType = sourceType
        self.sourceId = sourceId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.storedSourceVersion = sourceVersion > 0 ? sourceVersion : nil
        self.storedSourceDisplayName = sourceDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accessPolicy = BusinessProcurementAccessPolicy(activeModules: activeModules, effectivePermissions: effectivePermissions)
        self.repository = repository
        self.expectedBranchId = expectedBranchId
        self.expectedSupplierId = expectedSupplierId
        self.originIsAuthorized = originIsAuthorized ?? { true }
        self.onAccessDenied = onAccessDenied
        let normalised = Self.normalizedAttachmentIds(attachmentIds)
        self.attachmentIds = normalised.ids
        self.storedIgnoredReferenceCount = normalised.ignoredCount
        self.contextGeneration = access.generation
    }
    private var hasCurrentContext: Bool {
        guard let contextGeneration else { return false }
        return originIsAuthorized() && access.acceptsUpdate(contextGeneration)
    }
    var isOriginCurrent: Bool { originIsAuthorized() }
    var isAccessDenied: Bool { access.isDenied || !isOriginCurrent }
    var hasLoaded: Bool {
        guard let readGeneration else { return false }
        return canViewEvidence && access.acceptsUpdate(readGeneration)
    }
    var authorizationID: UUID? { hasLoaded ? operationEpoch : nil }
    var sourceDisplayName: String { hasCurrentContext ? storedSourceDisplayName : "" }
    var sourceVersion: Int64? { hasCurrentContext ? storedSourceVersion : nil }
    var downloadedFiles: [String: BusinessProcurementDownloadedFile] { hasCurrentContext ? storedDownloadedFiles : [:] }
    var pendingUpload: BusinessProcurementPendingAttachmentUpload? { hasCurrentContext ? storedPendingUpload : nil }
    var downloadingAttachmentIds: Set<String> { hasCurrentContext ? Set(downloadOperations.keys) : [] }
    var ignoredReferenceCount: Int { hasCurrentContext ? storedIgnoredReferenceCount : 0 }
    var lastFailedAttachmentId: String? { hasCurrentContext ? storedLastFailedAttachmentId : nil }
    var errorMessage: String? {
        get { isOriginCurrent ? storedErrorMessage : nil }
        set { storedErrorMessage = newValue }
    }
    var infoMessage: String? {
        get { hasCurrentContext ? storedInfoMessage : nil }
        set { storedInfoMessage = newValue }
    }
    var requiredViewPermissions: Set<String> {
        switch sourceType {
        case .supplier:
            return [
                BusinessProcurementPermission.suppliersView,
                BusinessProcurementPermission.suppliersSensitiveView,
            ]
        case .purchaseOrder:
            return [
                BusinessProcurementPermission.purchaseOrdersView,
                BusinessProcurementPermission.purchaseOrdersCostView,
            ]
        case .purchaseReceipt:
            return [BusinessProcurementPermission.purchaseReceiptsView]
        case .supplierDocument:
            return [BusinessProcurementPermission.supplierDocumentsView]
        case .supplierPayment:
            return [
                BusinessProcurementPermission.supplierPaymentsView,
                BusinessProcurementPermission.supplierPaymentsSensitiveView,
            ]
        }
    }

    var canViewEvidence: Bool {
        hasCurrentContext && accessPolicy.isModuleActive && requiredViewPermissions.allSatisfy {
            accessPolicy.hasPermission($0)
        }
    }

    var supportsAttachmentMutations: Bool {
        sourceType != .supplier
            && Self.isSafeResourceId(sourceId)
            && sourceVersion != nil
            && !needsSourceRefresh
    }

    var canUploadEvidence: Bool {
        canViewEvidence
            && supportsAttachmentMutations
            && accessPolicy.allows(BusinessProcurementPermission.attachmentsUpload)
    }

    var canDeleteEvidence: Bool {
        canViewEvidence
            && supportsAttachmentMutations
            && accessPolicy.allows(BusinessProcurementPermission.attachmentsDelete)
    }

    var evidenceItems: [BusinessProcurementEvidenceItem] {
        (hasCurrentContext ? attachmentIds : []).enumerated().map { index, attachmentId in
            BusinessProcurementEvidenceItem(
                id: attachmentId,
                position: index + 1
            )
        }
    }

    var attachmentCountText: String {
        guard hasCurrentContext else { return "" }
        return attachmentIds.count == 1
            ? "1 evidencia"
            : "\(attachmentIds.count) evidencias"
    }

    var integrityWarning: String? {
        guard ignoredReferenceCount > 0 else { return nil }
        return ignoredReferenceCount == 1
            ? "Se omitió una referencia de evidencia no válida."
            : "Se omitieron \(ignoredReferenceCount) referencias de evidencia no válidas."
    }

    var isDownloading: Bool {
        !downloadingAttachmentIds.isEmpty
    }

    var isMutating: Bool {
        isUploading || deletingAttachmentId != nil || isRefreshingSource
    }

    func isDownloading(_ item: BusinessProcurementEvidenceItem) -> Bool {
        downloadingAttachmentIds.contains(item.id)
    }

    func isDeleting(_ item: BusinessProcurementEvidenceItem) -> Bool {
        deletingAttachmentId == item.id
    }

    func downloadedFile(
        for item: BusinessProcurementEvidenceItem
    ) -> BusinessProcurementDownloadedFile? {
        downloadedFiles[item.id]
    }

    func conceal() {
        operationEpoch = UUID()
        for id in Array(storedDownloadedFiles.keys) { removeDownloadedFile(for: id) }
        attachmentIds = []; storedSourceVersion = nil; storedIgnoredReferenceCount = 0
        storedPendingUpload = nil; storedLastFailedAttachmentId = nil
        storedInfoMessage = nil; storedErrorMessage = nil
        contextGeneration = nil; readGeneration = nil; downloadOperations = [:]
        isUploading = false; deletingAttachmentId = nil; isRefreshingSource = false
        needsSourceRefresh = true
    }
    func invalidateOriginIfNeeded() { if !isOriginCurrent { conceal() } }
    func loadForPresentation() async { if !hasLoaded { await refreshSourceState() } }
    private func isCurrent(_ epoch: UUID) -> Bool {
        operationEpoch == epoch && isOriginCurrent && !Task.isCancelled
    }
    private func consumeAccessFailure(_ error: Error, epoch: UUID) -> Bool {
        guard isCurrent(epoch) else { return true }
        if BusinessReadAccessState.isDenial(error) {
            access.deny(); conceal(); storedErrorMessage = BusinessReadAccessState.restrictedMessage
            onAccessDenied?()
            return true
        }
        if error is CancellationError { conceal(); return true }
        return false
    }
    private func finishOperation(_ epoch: UUID) {
        guard operationEpoch == epoch else { return }
        if Task.isCancelled || !isOriginCurrent { conceal() }
        else { isUploading = false; deletingAttachmentId = nil; isRefreshingSource = false }
    }
    func download(_ item: BusinessProcurementEvidenceItem) async {
        guard !Task.isCancelled, validateViewAccess(), !isMutating else { return }
        guard attachmentIds.contains(item.id) else {
            errorMessage = "La referencia de evidencia no pertenece a este recurso."; infoMessage = nil; return
        }
        guard downloadOperations[item.id] == nil else { return }
        if storedDownloadedFiles[item.id] != nil {
            infoMessage = "\(item.displayName) está lista para compartir."; errorMessage = nil; return
        }
        let epoch = operationEpoch; let operation = UUID()
        downloadOperations[item.id] = operation; storedLastFailedAttachmentId = item.id
        errorMessage = nil; infoMessage = nil
        defer {
            if downloadOperations[item.id] == operation { downloadOperations[item.id] = nil }
            if operationEpoch == epoch && (Task.isCancelled || !isOriginCurrent) { conceal() }
        }
        do {
            let file = try await repository.downloadAttachment(organizationId: organizationId, attachmentId: item.id)
            guard isCurrent(epoch), downloadOperations[item.id] == operation, hasCurrentContext, attachmentIds.contains(item.id) else {
                discardUnpublishedFile(file); return
            }
            guard Self.isAcceptedDownloadedFile(file) else {
                discardUnpublishedFile(file)
                errorMessage = "El servidor no devolvió una evidencia PDF o imagen válida."; return
            }
            storedDownloadedFiles[item.id] = file; storedLastFailedAttachmentId = nil
            infoMessage = "\(item.displayName) está lista para compartir."
        } catch {
            guard !consumeAccessFailure(error, epoch: epoch) else { return }
            errorMessage = Self.userMessage(for: error, fallback: "No se pudo descargar la evidencia. Inténtalo nuevamente.")
        }
    }
    func retryLastDownload() async {
        guard let lastFailedAttachmentId, let item = evidenceItems.first(where: { $0.id == lastFailedAttachmentId }) else { return }
        await download(item)
    }
    func importAndUpload(from fileURL: URL) async {
        guard !Task.isCancelled, validateMutationAccess(permission: BusinessProcurementPermission.attachmentsUpload), !isDownloading, !isMutating else { return }
        do {
            storedPendingUpload = try Self.pendingUpload(from: fileURL)
            errorMessage = nil; infoMessage = "Archivo validado. Preparando la carga segura…"
        } catch {
            storedPendingUpload = nil
            errorMessage = Self.userMessage(for: error, fallback: "Selecciona un archivo PDF, JPEG o PNG válido de hasta 10 MB.")
            infoMessage = nil; return
        }
        await uploadPendingFile()
    }
    #if DEBUG
    func prepareUploadForTesting(fileName: String, mediaType: BusinessProcurementAttachmentMediaType, data: Data, idempotencyKey: IdempotencyKey? = nil) {
        guard hasCurrentContext, !isMutating else { return }
        storedPendingUpload = BusinessProcurementPendingAttachmentUpload(fileName: fileName, mediaType: mediaType, data: data,
            idempotencyKey: idempotencyKey ?? .generate(prefix: "procurement-attachment-upload"), expectedSourceVersion: nil)
    }
    #endif
    func uploadPendingFile() async {
        guard !Task.isCancelled, validateMutationAccess(permission: BusinessProcurementPermission.attachmentsUpload),
              !isMutating, !isDownloading, var candidate = storedPendingUpload else { return }
        let epoch = operationEpoch
        isUploading = true; errorMessage = nil; infoMessage = nil
        defer { finishOperation(epoch) }
        var uploadWasSent = false
        do {
            if candidate.expectedSourceVersion == nil {
                let state = try await authoritativeSourceState()
                guard isCurrent(epoch) else { return }
                applyAuthoritativeState(state)
                candidate = BusinessProcurementPendingAttachmentUpload(fileName: candidate.fileName, mediaType: candidate.mediaType,
                    data: candidate.data, idempotencyKey: candidate.idempotencyKey, expectedSourceVersion: state.version)
                storedPendingUpload = candidate
            }
            guard isCurrent(epoch), let expectedSourceVersion = candidate.expectedSourceVersion else { return }
            uploadWasSent = true
            let response = try await repository.uploadAttachment(organizationId: organizationId, idempotencyKey: candidate.idempotencyKey,
                upload: BusinessProcurementAttachmentUpload(sourceType: sourceType, sourceId: sourceId, expectedSourceVersion: expectedSourceVersion,
                    fileName: candidate.fileName, mediaType: candidate.mediaType, data: candidate.data))
            guard isCurrent(epoch) else { return }
            guard response.data.sourceType == sourceType, response.data.sourceId == sourceId,
                  Self.isSafeAttachmentId(response.data.id), response.data.mediaType == candidate.mediaType.rawValue,
                  response.data.sizeBytes == Int64(candidate.data.count), response.data.sizeBytes > 0,
                  response.data.sizeBytes <= Int64(BusinessProcurementContractDecision.maximumAttachmentBytes), response.data.version > 0 else {
                throw BusinessProcurementAttachmentStateError.invalidServerState
            }
            // Only the following source read can establish the new binding.
            storedPendingUpload = nil
            await reconcileSourceState(epoch: epoch, successMessage: "La evidencia se adjuntó y quedó ligada al recurso.", requiredPresentAttachmentId: response.data.id)
        } catch {
            guard !consumeAccessFailure(error, epoch: epoch) else { return }
            if let apiError = error as? APIError, apiError.isRevisionConflict {
                await recoverFromUploadConflict(apiError, epoch: epoch); return
            }
            if uploadWasSent, error is BusinessProcurementAttachmentStateError {
                await recoverFromUntrustedUploadResponse(epoch: epoch); return
            }
            errorMessage = Self.userMessage(for: error, fallback: "No se pudo adjuntar la evidencia. Reintenta la misma carga.")
        }
    }
    func delete(_ item: BusinessProcurementEvidenceItem) async {
        guard !Task.isCancelled, validateMutationAccess(permission: BusinessProcurementPermission.attachmentsDelete), !isMutating, !isDownloading else { return }
        guard attachmentIds.contains(item.id) else {
            errorMessage = "La referencia de evidencia no pertenece a este recurso."; infoMessage = nil; return
        }
        let epoch = operationEpoch
        deletingAttachmentId = item.id; errorMessage = nil; infoMessage = nil
        defer { finishOperation(epoch) }
        do {
            let state = try await authoritativeSourceState()
            guard isCurrent(epoch) else { return }
            applyAuthoritativeState(state)
            guard attachmentIds.contains(item.id) else { throw BusinessProcurementAttachmentStateError.attachmentNoLongerBound }
            try await repository.deleteAttachment(organizationId: organizationId, attachmentId: item.id, expectedSourceVersion: state.version)
            guard isCurrent(epoch) else { return }
            attachmentIds.removeAll { $0 == item.id }; removeDownloadedFile(for: item.id)
            await reconcileSourceState(epoch: epoch, successMessage: "La evidencia se eliminó del recurso.", requiredAbsentAttachmentId: item.id)
        } catch let deletionError {
            guard !consumeAccessFailure(deletionError, epoch: epoch) else { return }
            do {
                let state = try await authoritativeSourceState()
                guard isCurrent(epoch) else { return }
                applyAuthoritativeState(state); needsSourceRefresh = false
                if !attachmentIds.contains(item.id) {
                    removeDownloadedFile(for: item.id); errorMessage = nil; infoMessage = "La evidencia ya no está ligada al recurso."
                } else {
                    errorMessage = Self.userMessage(for: deletionError, fallback: "No se pudo eliminar la evidencia. El recurso se actualizó y no se repitió la eliminación.")
                }
            } catch {
                guard !consumeAccessFailure(error, epoch: epoch) else { return }
                needsSourceRefresh = true; storedSourceVersion = nil
                errorMessage = "No se pudo confirmar la eliminación. Actualiza el recurso antes de intentarlo otra vez."
            }
        }
    }
    func refreshSourceState() async {
        guard !Task.isCancelled, validateViewAccess(allowRecovery: true) else { return }
        conceal()
        let epoch = operationEpoch; isRefreshingSource = true
        defer { finishOperation(epoch) }
        do {
            let state = try await authoritativeSourceState()
            guard isCurrent(epoch) else { return }
            applyAuthoritativeState(state); needsSourceRefresh = false
            infoMessage = "La evidencia y la versión del recurso están actualizadas."
        } catch {
            guard !consumeAccessFailure(error, epoch: epoch) else { return }
            needsSourceRefresh = true; storedSourceVersion = nil
            errorMessage = Self.userMessage(for: error, fallback: "No se pudo actualizar el recurso. Inténtalo nuevamente.")
        }
    }
    private func reconcileSourceState(epoch: UUID, successMessage: String, requiredPresentAttachmentId: String? = nil, requiredAbsentAttachmentId: String? = nil) async {
        do {
            let state = try await authoritativeSourceState()
            guard isCurrent(epoch) else { return }
            applyAuthoritativeState(state)
            if let requiredPresentAttachmentId, !state.attachmentIds.contains(requiredPresentAttachmentId) { throw BusinessProcurementAttachmentStateError.invalidServerState }
            if let requiredAbsentAttachmentId, state.attachmentIds.contains(requiredAbsentAttachmentId) { throw BusinessProcurementAttachmentStateError.invalidServerState }
            needsSourceRefresh = false; infoMessage = successMessage; errorMessage = nil
        } catch {
            guard !consumeAccessFailure(error, epoch: epoch) else { return }
            needsSourceRefresh = true; storedSourceVersion = nil
            infoMessage = "La operación terminó, pero debes actualizar el recurso antes de otra carga o eliminación."; errorMessage = nil
        }
    }
    private func recoverFromUploadConflict(_ error: APIError, epoch: UUID) async {
        storedPendingUpload = nil
        do {
            let state = try await authoritativeSourceState()
            guard isCurrent(epoch) else { return }
            applyAuthoritativeState(state); needsSourceRefresh = false
            errorMessage = "\(error.userMessage) Selecciona el archivo nuevamente para crear una solicitud nueva."
        } catch {
            guard !consumeAccessFailure(error, epoch: epoch) else { return }
            needsSourceRefresh = true; storedSourceVersion = nil
            errorMessage = "La versión del recurso cambió y no se pudo actualizar. Actualiza antes de volver a seleccionar el archivo."
        }
    }
    private func recoverFromUntrustedUploadResponse(epoch: UUID) async {
        storedPendingUpload = nil
        do {
            let state = try await authoritativeSourceState()
            guard isCurrent(epoch) else { return }
            applyAuthoritativeState(state); needsSourceRefresh = false
            errorMessage = "La carga respondió con datos no válidos. El recurso se actualizó y la solicitud no se repetirá."
        } catch {
            guard !consumeAccessFailure(error, epoch: epoch) else { return }
            needsSourceRefresh = true; storedSourceVersion = nil
            errorMessage = "La carga no pudo verificarse. Actualiza el recurso antes de otra carga o eliminación."
        }
    }
    private func authoritativeSourceState() async throws -> BusinessProcurementAttachmentSourceState {
        let values: (id: String, attachmentIds: [String], version: Int64, branchId: String, supplierId: String, displayName: String)
        switch sourceType {
        case .purchaseOrder:
            let response = try await repository.getPurchaseOrder(
                organizationId: organizationId,
                orderId: sourceId
            )
            values = (response.data.id, response.data.attachmentIds, response.data.version, response.data.branchId, response.data.supplierId, "Orden \(response.data.orderNumber)")
        case .purchaseReceipt:
            let response = try await repository.getPurchaseReceipt(
                organizationId: organizationId,
                receiptId: sourceId
            )
            values = (response.data.id, response.data.attachmentIds, response.data.version, response.data.branchId, response.data.supplierId, "Recepción \(response.data.receiptNumber)")
        case .supplierDocument:
            let response = try await repository.getSupplierDocument(
                organizationId: organizationId,
                documentId: sourceId
            )
            values = (response.data.id, response.data.attachmentIds, response.data.version, response.data.branchId, response.data.supplierId, "Documento \(response.data.documentNumber)")
        case .supplierPayment:
            let response = try await repository.getSupplierPayment(
                organizationId: organizationId,
                paymentId: sourceId
            )
            guard let attachmentIds = response.data.attachmentIds else {
                throw BusinessProcurementAttachmentStateError.unavailableAttachmentState
            }
            values = (response.data.id, attachmentIds, response.data.version, response.data.branchId, response.data.supplierId, "Pago \(response.data.paymentNumber)")
        case .supplier:
            throw BusinessProcurementAttachmentStateError.unavailableAttachmentState
        }

        let normalised = Self.normalizedAttachmentIds(values.attachmentIds)
        guard values.id == sourceId,
              expectedBranchId == nil || values.branchId == expectedBranchId,
              expectedSupplierId == nil || values.supplierId == expectedSupplierId,
              values.version > 0,
              normalised.ignoredCount == 0 else {
            throw BusinessProcurementAttachmentStateError.invalidServerState
        }
        return BusinessProcurementAttachmentSourceState(
            attachmentIds: normalised.ids,
            version: values.version,
            displayName: values.displayName
        )
    }

    private func applyAuthoritativeState(_ state: BusinessProcurementAttachmentSourceState) {
        let removed = Set(storedDownloadedFiles.keys).subtracting(state.attachmentIds)
        for id in removed { removeDownloadedFile(for: id) }
        guard access.acceptRead(access.generation) else { return }
        attachmentIds = state.attachmentIds; storedSourceVersion = state.version
        storedSourceDisplayName = state.displayName; storedIgnoredReferenceCount = 0
        contextGeneration = access.generation; readGeneration = access.generation
    }
    private func removeDownloadedFile(for attachmentId: String) {
        if let file = storedDownloadedFiles.removeValue(forKey: attachmentId) { discardUnpublishedFile(file) }
    }
    private func discardUnpublishedFile(_ file: BusinessProcurementDownloadedFile) {
        guard file.localURL.isFileURL,
              !storedDownloadedFiles.values.contains(where: { $0.localURL.standardizedFileURL == file.localURL.standardizedFileURL }) else { return }
        // Delete only the local download supplied by the repository; never an imported original.
        try? FileManager.default.removeItem(at: file.localURL)
    }
    private func validateViewAccess(allowRecovery: Bool = false) -> Bool {
        guard accessPolicy.isModuleActive else {
            errorMessage = "El módulo Compras no está activo para esta organización."
            infoMessage = nil
            return false
        }
        guard !organizationId.isEmpty else {
            errorMessage = "Selecciona una organización válida antes de consultar evidencia."
            infoMessage = nil
            return false
        }
        guard requiredViewPermissions.allSatisfy({ accessPolicy.hasPermission($0) }) else {
            errorMessage = "No tienes permisos suficientes para consultar la evidencia de este recurso."
            infoMessage = nil
            return false
        }
        guard Self.isSafeResourceId(sourceId), isOriginCurrent, allowRecovery || hasCurrentContext else {
            errorMessage = BusinessReadAccessState.restrictedMessage
            infoMessage = nil
            return false
        }
        return true
    }

    private func validateMutationAccess(permission: String) -> Bool {
        guard validateViewAccess() else { return false }
        guard sourceType != .supplier,
              Self.isSafeResourceId(sourceId),
              sourceVersion != nil,
              !needsSourceRefresh else {
            errorMessage = "Actualiza el recurso antes de modificar su evidencia."
            infoMessage = nil
            return false
        }
        guard accessPolicy.allows(permission) else {
            errorMessage = "No tienes permiso para modificar la evidencia de este recurso."
            infoMessage = nil
            return false
        }
        return true
    }

    private static func pendingUpload(
        from fileURL: URL
    ) throws -> BusinessProcurementPendingAttachmentUpload {
        guard fileURL.isFileURL else {
            throw BusinessProcurementAttachmentStateError.invalidLocalFile
        }
        let didAccess = fileURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                fileURL.stopAccessingSecurityScopedResource()
            }
        }

        let values = try fileURL.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentTypeKey]
        )
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= BusinessProcurementContractDecision.maximumAttachmentBytes else {
            throw BusinessProcurementAttachmentStateError.invalidLocalFile
        }

        let fileName = fileURL.lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaType = try mediaType(for: fileName)
        guard isCompatibleContentType(values.contentType, mediaType: mediaType) else {
            throw BusinessProcurementAttachmentStateError.unsupportedMediaType
        }
        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        guard data.count == fileSize,
              data.count <= BusinessProcurementContractDecision.maximumAttachmentBytes,
              isValidSignature(data, mediaType: mediaType) else {
            throw BusinessProcurementAttachmentStateError.invalidLocalFile
        }

        return BusinessProcurementPendingAttachmentUpload(
            fileName: fileName,
            mediaType: mediaType,
            data: data,
            idempotencyKey: .generate(prefix: "procurement-attachment-upload"),
            expectedSourceVersion: nil
        )
    }

    private static func mediaType(
        for fileName: String
    ) throws -> BusinessProcurementAttachmentMediaType {
        guard !fileName.isEmpty,
              fileName != ".",
              fileName != "..",
              !fileName.contains("/"),
              !fileName.contains("\\") else {
            throw BusinessProcurementAttachmentStateError.invalidLocalFile
        }
        switch URL(fileURLWithPath: fileName).pathExtension.lowercased() {
        case "pdf": return .pdf
        case "jpg", "jpeg": return .jpeg
        case "png": return .png
        default: throw BusinessProcurementAttachmentStateError.unsupportedMediaType
        }
    }

    private static func isValidSignature(
        _ data: Data,
        mediaType: BusinessProcurementAttachmentMediaType
    ) -> Bool {
        switch mediaType {
        case .pdf:
            return data.starts(with: Data("%PDF-".utf8))
        case .jpeg:
            return data.starts(with: Data([0xFF, 0xD8, 0xFF]))
        case .png:
            return data.starts(with: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
        }
    }

    private static func isCompatibleContentType(
        _ contentType: UTType?,
        mediaType: BusinessProcurementAttachmentMediaType
    ) -> Bool {
        guard let contentType else { return false }
        switch mediaType {
        case .pdf:
            return contentType.conforms(to: .pdf)
        case .jpeg:
            return contentType.conforms(to: .jpeg)
        case .png:
            return contentType.conforms(to: .png)
        }
    }

    private static func normalizedAttachmentIds(
        _ values: [String]
    ) -> (ids: [String], ignoredCount: Int) {
        var ids: [String] = []
        var seen: Set<String> = []
        var ignoredCount = 0

        for value in values {
            let candidate = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isSafeAttachmentId(candidate), seen.insert(candidate).inserted else {
                ignoredCount += 1
                continue
            }
            ids.append(candidate)
        }
        return (ids, ignoredCount)
    }

    private static func isSafeResourceId(_ value: String) -> Bool {
        isSafeAttachmentId(value)
    }

    private static func isSafeAttachmentId(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 128 else { return false }
        return value.range(
            of: "^[A-Za-z0-9][A-Za-z0-9_-]*$",
            options: .regularExpression
        ) != nil
    }

    private static func isAcceptedDownloadedFile(
        _ file: BusinessProcurementDownloadedFile
    ) -> Bool {
        let contentType = file.contentType
            .split(separator: ";", maxSplits: 1)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let allowedContentTypes: Set<String> = [
            BusinessProcurementAttachmentMediaType.pdf.rawValue,
            BusinessProcurementAttachmentMediaType.jpeg.rawValue,
            BusinessProcurementAttachmentMediaType.png.rawValue,
        ]
        let fileName = file.fileName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard file.localURL.isFileURL,
              file.sizeBytes > 0,
              file.sizeBytes <= BusinessProcurementContractDecision.maximumAttachmentBytes,
              let contentType,
              allowedContentTypes.contains(contentType),
              !fileName.isEmpty,
              fileName != ".",
              fileName != "..",
              !fileName.contains("/"),
              !fileName.contains("\\") else {
            return false
        }

        guard let values = try? file.localURL.resourceValues(
            forKeys: [.isRegularFileKey, .fileSizeKey]
        ), values.isRegularFile == true, values.fileSize == file.sizeBytes else {
            return false
        }
        return true
    }

    private static func userMessage(for error: Error, fallback: String) -> String {
        if let error = error as? APIError {
            return error.userMessage
        }
        if let error = error as? BusinessProcurementRepositoryError {
            return error.errorDescription ?? fallback
        }
        if let error = error as? BusinessProcurementAttachmentStateError {
            return error.errorDescription ?? fallback
        }
        return fallback
    }
}

private struct BusinessProcurementAttachmentSourceState: Sendable {
    let attachmentIds: [String]
    let version: Int64
    let displayName: String
}

private enum BusinessProcurementAttachmentStateError: LocalizedError {
    case invalidLocalFile
    case unsupportedMediaType
    case unavailableAttachmentState
    case invalidServerState
    case attachmentNoLongerBound

    var errorDescription: String? {
        switch self {
        case .invalidLocalFile:
            return "El archivo no es una evidencia válida o supera el límite de 10 MB."
        case .unsupportedMediaType:
            return "Solo puedes adjuntar archivos PDF, JPEG o PNG."
        case .unavailableAttachmentState:
            return "El servidor no devolvió un estado de evidencia administrable para este recurso."
        case .invalidServerState:
            return "El servidor devolvió un estado de evidencia no válido."
        case .attachmentNoLongerBound:
            return "La evidencia ya no pertenece a este recurso."
        }
    }
}
