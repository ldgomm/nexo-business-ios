import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessProcurementAttachmentsAccessDenialTests: XCTestCase {
    private let denied = APIError.server(statusCode: 403, code: "scope_denied", message: "Denied", requestId: nil)
    private var denials: [APIError] { [denied, .missingAccessToken, .server(statusCode: 401, code: nil, message: "Expired", requestId: nil)] }
    private var permissions: Set<String> { [BusinessProcurementPermission.purchaseOrdersView, BusinessProcurementPermission.purchaseOrdersCostView,
        BusinessProcurementPermission.purchaseReceiptsView, BusinessProcurementPermission.supplierDocumentsView,
        BusinessProcurementPermission.supplierPaymentsView, BusinessProcurementPermission.supplierPaymentsSensitiveView,
        BusinessProcurementPermission.suppliersView, BusinessProcurementPermission.suppliersSensitiveView, BusinessProcurementPermission.attachmentsUpload, BusinessProcurementPermission.attachmentsDelete] }
    private func model(_ repo: AttachmentAccessRepository, type: BusinessProcurementAttachmentSourceType = .purchaseReceipt,
                       origin: (() -> Bool)? = nil, onDenied: (() -> Void)? = nil) -> BusinessProcurementAttachmentsViewModel {
        .init(organizationId: "org", sourceType: type, sourceId: "source", sourceVersion: 1, sourceDisplayName: "Cached resource",
            attachmentIds: ["att_old"], activeModules: [.modulePurchases], effectivePermissions: permissions, repository: repo,
            expectedBranchId: "branch", expectedSupplierId: "sup", originIsAuthorized: origin, onAccessDenied: onDenied)
    }
    private func stage(_ model: BusinessProcurementAttachmentsViewModel) {
        model.prepareUploadForTesting(fileName: "evidence.pdf", mediaType: .pdf, data: AttachmentAccessFixture.pdf)
    }
    private func assertConcealed(_ model: BusinessProcurementAttachmentsViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasLoaded, file: file, line: line); XCTAssertNil(model.authorizationID, file: file, line: line)
        XCTAssertTrue(model.evidenceItems.isEmpty, file: file, line: line); XCTAssertTrue(model.downloadedFiles.isEmpty, file: file, line: line)
        XCTAssertNil(model.pendingUpload, file: file, line: line); XCTAssertNil(model.sourceVersion, file: file, line: line)
        XCTAssertEqual(model.sourceDisplayName, "", file: file, line: line); XCTAssertEqual(model.attachmentCountText, "", file: file, line: line)
        XCTAssertNil(model.lastFailedAttachmentId, file: file, line: line); XCTAssertNil(model.infoMessage, file: file, line: line)
        XCTAssertFalse(model.canUploadEvidence, file: file, line: line); XCTAssertFalse(model.canDeleteEvidence, file: file, line: line)
    }
    func testNativePresentationRequiresOwnReadForEachSupportedSource() async {
        let types: [BusinessProcurementAttachmentSourceType] = [.purchaseOrder, .purchaseReceipt, .supplierDocument, .supplierPayment]
        let routes = ["getPurchaseOrder", "getPurchaseReceipt", "getSupplierDocument", "getSupplierPayment"]
        for (type, route) in zip(types, routes) {
            let repo = AttachmentAccessRepository(); let m = model(repo, type: type)
            XCTAssertFalse(m.hasLoaded); XCTAssertNil(m.authorizationID); await m.loadForPresentation()
            XCTAssertTrue(m.hasLoaded); XCTAssertNotNil(m.authorizationID); XCTAssertEqual(repo.calls, [route])
            XCTAssertEqual(repo.organizations, ["org"]); XCTAssertEqual(repo.resourceIds, ["source"])
            XCTAssertEqual(m.evidenceItems.map(\.id), ["att_old"]); XCTAssertNotEqual(m.sourceDisplayName, "Cached resource")
        }
    }
    func testEverySourceReadDenialConcealsTheSeedAndPropagates() async {
        for type in [BusinessProcurementAttachmentSourceType.purchaseOrder, .purchaseReceipt, .supplierDocument, .supplierPayment] {
            for error in denials {
                let repo = AttachmentAccessRepository(); var propagations = 0
                let m = model(repo, type: type, onDenied: { propagations += 1 }); repo.sourceError = error
                await m.loadForPresentation(); assertConcealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertEqual(propagations, 1)
                XCTAssertEqual(repo.calls.count, 1)
            }
        }
    }
    func testRecoveryNeedsSuccessfulCurrentSourceRead() async {
        let repo = AttachmentAccessRepository(); let m = model(repo); repo.sourceError = denied; await m.refreshSourceState()
        repo.sourceError = .transport("offline"); await m.refreshSourceState(); assertConcealed(m); XCTAssertTrue(m.isAccessDenied)
        repo.sourceError = nil; await m.refreshSourceState(); XCTAssertTrue(m.hasLoaded); XCTAssertFalse(m.isAccessDenied)
    }
    func testRecoveryRejectsForeignIdentityBranchSupplierVersionAndBindings() async {
        let rows = [AttachmentAccessFixture.receipt(id: "foreign"), AttachmentAccessFixture.receipt(branch: "foreign"),
            AttachmentAccessFixture.receipt(supplier: "foreign"), AttachmentAccessFixture.receipt(version: 0),
            AttachmentAccessFixture.receipt(attachmentIds: ["../file"]), AttachmentAccessFixture.receipt(attachmentIds: ["same", "same"])]
        for row in rows {
            let repo = AttachmentAccessRepository(); let m = model(repo); repo.sourceError = denied; await m.refreshSourceState()
            repo.sourceError = nil; repo.receiptRow = row; await m.refreshSourceState()
            assertConcealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertNotNil(m.errorMessage)
        }
    }
    func testOtherSourceContractsRejectForeignScope() async {
        for type in [BusinessProcurementAttachmentSourceType.purchaseOrder, .supplierDocument, .supplierPayment] {
            let repo = AttachmentAccessRepository(); let m = model(repo, type: type)
            repo.orderRow = AttachmentAccessFixture.order(branch: "foreign")
            repo.documentRow = AttachmentAccessFixture.document(supplier: "foreign")
            repo.paymentRow = AttachmentAccessFixture.payment(id: "foreign")
            await m.refreshSourceState(); assertConcealed(m); XCTAssertNotNil(m.errorMessage)
        }
    }
    func testPaymentWithoutAttachmentContractCannotAuthorizeEvidence() async {
        let repo = AttachmentAccessRepository(); let m = model(repo, type: .supplierPayment)
        repo.paymentRow = AttachmentAccessFixture.payment(attachmentIds: nil)
        await m.loadForPresentation(); assertConcealed(m); XCTAssertNotNil(m.errorMessage)
    }
    func testSupplierMutationRemainsUnsupportedWithoutInventedReadEndpoint() async {
        let repo = AttachmentAccessRepository(); let m = model(repo, type: .supplier)
        XCTAssertFalse(m.canUploadEvidence); XCTAssertFalse(m.canDeleteEvidence)
        await m.loadForPresentation(); assertConcealed(m); XCTAssertTrue(repo.calls.isEmpty)
    }
    func testRefreshImmediatelyClearsFilesAndReferencesWhileReading() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); await m.loadForPresentation()
        let item = try XCTUnwrap(m.evidenceItems.first); await m.download(item)
        let url = try XCTUnwrap(m.downloadedFile(for: item)).localURL
        let held = AttachmentAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>()
        repo.receiptHandler = { try await held.value() }; let task = Task { await m.refreshSourceState() }
        await fulfillment(of: [held.entered], timeout: 2); assertConcealed(m)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        held.resolve(.init(data: repo.receiptRow, meta: .init(requestId: nil, idempotencyReplayed: false))); await task.value
        XCTAssertTrue(m.hasLoaded); m.conceal()
    }
    func testSupersededSourceSuccessCannotReplaceFreshBindings() async {
        let repo = AttachmentAccessRepository(); let m = model(repo); let old = repo.receiptRow
        let held = AttachmentAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>()
        repo.receiptHandler = { try await held.value() }; let task = Task { await m.refreshSourceState() }
        await fulfillment(of: [held.entered], timeout: 2); repo.receiptHandler = nil
        repo.receiptRow = AttachmentAccessFixture.receipt(attachmentIds: ["att_current"]); await m.refreshSourceState()
        held.resolve(.init(data: old, meta: .init(requestId: nil, idempotencyReplayed: false))); await task.value
        XCTAssertEqual(m.evidenceItems.map(\.id), ["att_current"]); XCTAssertTrue(m.hasLoaded)
    }
    func testSupersededSourceDenialCannotInvalidateNewAuthority() async {
        let repo = AttachmentAccessRepository(); var propagations = 0; let m = model(repo, onDenied: { propagations += 1 })
        let held = AttachmentAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>()
        repo.receiptHandler = { try await held.value() }; let task = Task { await m.refreshSourceState() }
        await fulfillment(of: [held.entered], timeout: 2); repo.receiptHandler = nil; await m.refreshSourceState()
        held.fail(denied); await task.value; XCTAssertTrue(m.hasLoaded); XCTAssertFalse(m.isAccessDenied); XCTAssertEqual(propagations, 0)
    }
    func testCancelledSourceReadCannotPublish() async {
        let repo = AttachmentAccessRepository(); let m = model(repo); let held = AttachmentAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>()
        repo.receiptHandler = { try await held.value() }; let task = Task { await m.loadForPresentation() }
        await fulfillment(of: [held.entered], timeout: 2); task.cancel()
        held.resolve(.init(data: repo.receiptRow, meta: .init(requestId: nil, idempotencyReplayed: false))); await task.value
        assertConcealed(m); XCTAssertFalse(m.isRefreshingSource)
    }
    func testDownloadDenialsPurgeEarlierDownloadsAndPendingUpload() async throws {
        for error in denials {
            let repo = AttachmentAccessRepository(); let m = model(repo)
            repo.receiptRow = AttachmentAccessFixture.receipt(attachmentIds: ["att_old", "att_second"]); await m.loadForPresentation()
            let first = try XCTUnwrap(m.evidenceItems.first); await m.download(first)
            let url = try XCTUnwrap(m.downloadedFile(for: first)).localURL; stage(m)
            let second = try XCTUnwrap(m.evidenceItems.last); repo.downloadError = error; await m.download(second)
            assertConcealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
    }
    func testDenialBlocksRetryDownloadUploadAndDeleteUntilSourceRead() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); let item = try XCTUnwrap(m.evidenceItems.first)
        repo.downloadError = denied; await m.download(item); repo.downloadError = nil; let count = repo.calls.count
        stage(m); await m.retryLastDownload(); await m.download(item); await m.uploadPendingFile(); await m.delete(item)
        XCTAssertEqual(repo.calls.count, count); assertConcealed(m)
        await m.refreshSourceState(); await m.download(item); XCTAssertNotNil(m.downloadedFile(for: item)); m.conceal()
    }
    func testRefreshDiscardsLateBinaryAndDeletesItsTemporaryFile() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); await m.loadForPresentation()
        let item = try XCTUnwrap(m.evidenceItems.first); let held = AttachmentAccessHeld<BusinessProcurementDownloadedFile>()
        repo.downloadHandler = { try await held.value() }; let task = Task { await m.download(item) }
        await fulfillment(of: [held.entered], timeout: 2); await m.refreshSourceState(); let file = try AttachmentAccessFixture.file()
        held.resolve(file); await task.value; XCTAssertTrue(m.hasLoaded); XCTAssertNil(m.downloadedFile(for: item))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.localURL.path))
    }
    func testCancellationDiscardsLateBinaryAndConceals() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); let item = try XCTUnwrap(m.evidenceItems.first)
        let held = AttachmentAccessHeld<BusinessProcurementDownloadedFile>(); repo.downloadHandler = { try await held.value() }
        let task = Task { await m.download(item) }; await fulfillment(of: [held.entered], timeout: 2); task.cancel()
        let file = try AttachmentAccessFixture.file(); held.resolve(file); await task.value
        assertConcealed(m); XCTAssertFalse(FileManager.default.fileExists(atPath: file.localURL.path)); XCTAssertFalse(m.isDownloading)
    }
    func testConcurrentDownloadDenialDiscardsOtherLateFile() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo)
        repo.receiptRow = AttachmentAccessFixture.receipt(attachmentIds: ["att_old", "att_second"]); await m.loadForPresentation()
        let first = try XCTUnwrap(m.evidenceItems.first); let second = try XCTUnwrap(m.evidenceItems.last)
        let held = AttachmentAccessHeld<BusinessProcurementDownloadedFile>(); repo.downloadHandler = { try await held.value() }
        let task = Task { await m.download(first) }; await fulfillment(of: [held.entered], timeout: 2)
        repo.downloadHandler = nil; repo.downloadError = denied; await m.download(second)
        let file = try AttachmentAccessFixture.file(); held.resolve(file); await task.value
        assertConcealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertFalse(FileManager.default.fileExists(atPath: file.localURL.path))
    }
    func testSupersededDownloadDenialDoesNotEraseNewAuthority() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); let item = try XCTUnwrap(m.evidenceItems.first)
        let held = AttachmentAccessHeld<BusinessProcurementDownloadedFile>(); repo.downloadHandler = { try await held.value() }
        let task = Task { await m.download(item) }; await fulfillment(of: [held.entered], timeout: 2)
        await m.refreshSourceState(); held.fail(denied); await task.value; XCTAssertTrue(m.hasLoaded); XCTAssertFalse(m.isAccessDenied)
    }
    func testInvalidDownloadIsRemovedWithoutBecomingShareable() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); let item = try XCTUnwrap(m.evidenceItems.first)
        let file = try AttachmentAccessFixture.file(); repo.downloadHandler = {
            .init(localURL: file.localURL, fileName: "executable.bin", contentType: "application/octet-stream", sizeBytes: file.sizeBytes, responseHeaders: [:])
        }
        await m.download(item); XCTAssertNil(m.downloadedFile(for: item)); XCTAssertNotNil(m.errorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.localURL.path))
    }
    func testTransportDownloadErrorKeepsOnlyPreviouslyAuthorizedCache() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo)
        repo.receiptRow = AttachmentAccessFixture.receipt(attachmentIds: ["att_old", "att_second"]); await m.loadForPresentation()
        let first = try XCTUnwrap(m.evidenceItems.first); await m.download(first)
        repo.downloadError = .transport("offline"); await m.download(try XCTUnwrap(m.evidenceItems.last))
        XCTAssertTrue(m.hasLoaded); XCTAssertNotNil(m.downloadedFile(for: first)); XCTAssertFalse(m.isAccessDenied); m.conceal()
    }
    func testOriginInvalidationImmediatelyHidesAndPurgesCache() async throws {
        let repo = AttachmentAccessRepository(); var authorized = true; let m = model(repo, origin: { authorized })
        await m.loadForPresentation(); let item = try XCTUnwrap(m.evidenceItems.first); await m.download(item)
        let url = try XCTUnwrap(m.downloadedFile(for: item)).localURL; stage(m); authorized = false
        assertConcealed(m); m.invalidateOriginIfNeeded(); XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let calls = repo.calls; await m.refreshSourceState(); XCTAssertEqual(repo.calls, calls)
    }
    func testOldOriginGenerationCannotReviveAfterParentRecovery() async {
        let repo = AttachmentAccessRepository(); let scope = BusinessSupplierPaymentAccessScope(organizationId: "org"); let generation = scope.generation
        let m = model(repo, origin: { !scope.isDenied && scope.generation == generation })
        await m.loadForPresentation(); scope.deny(); m.invalidateOriginIfNeeded(); _ = scope.acceptRead(scope.generation)
        await m.refreshSourceState(); assertConcealed(m); XCTAssertFalse(m.isOriginCurrent); XCTAssertEqual(repo.calls.count, 1)
    }
    func testChildDenialInvalidatesSharedOriginScope() async {
        let repo = AttachmentAccessRepository(); let scope = BusinessSupplierPaymentAccessScope(organizationId: "org"); let generation = scope.generation
        let m = model(repo, origin: { !scope.isDenied && scope.generation == generation }, onDenied: { scope.deny() })
        repo.sourceError = denied; await m.loadForPresentation(); XCTAssertTrue(scope.isDenied); XCTAssertFalse(m.isOriginCurrent); assertConcealed(m)
    }
    func testClosingViewInvalidatesLateUploadAndSkipsPostflightRead() async {
        let repo = AttachmentAccessRepository(); let m = model(repo); stage(m)
        let held = AttachmentAccessHeld<BusinessProcurementAttachmentEnvelopeResponse>(); repo.uploadHandler = { try await held.value() }
        let task = Task { await m.uploadPendingFile() }; await fulfillment(of: [held.entered], timeout: 2); m.conceal()
        held.resolve(AttachmentAccessFixture.upload()); await task.value
        assertConcealed(m); XCTAssertEqual(repo.calls, ["getPurchaseReceipt", "uploadAttachment"]); XCTAssertFalse(m.isUploading)
    }
    func testUploadPreflightDenialsPreventMutationAndDiscardCandidate() async {
        for error in denials {
            let repo = AttachmentAccessRepository(); let m = model(repo); stage(m); repo.sourceError = error
            await m.uploadPendingFile(); assertConcealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertEqual(repo.calls, ["getPurchaseReceipt"])
        }
    }
    func testUploadDenialsDiscardCandidateWithoutAutomaticRecoveryRead() async {
        for error in denials {
            let repo = AttachmentAccessRepository(); let m = model(repo); stage(m); repo.uploadError = error
            await m.uploadPendingFile(); assertConcealed(m); XCTAssertTrue(m.isAccessDenied)
            XCTAssertEqual(repo.calls, ["getPurchaseReceipt", "uploadAttachment"])
        }
    }
    func testUploadPostflightDenialCannotBecomeGenericSuccessWarning() async {
        for error in denials {
            let repo = AttachmentAccessRepository(); let m = model(repo); stage(m)
            repo.uploadHandler = { repo.sourceError = error; return AttachmentAccessFixture.upload() }
            await m.uploadPendingFile(); assertConcealed(m); XCTAssertTrue(m.isAccessDenied)
            XCTAssertEqual(m.errorMessage, BusinessReadAccessState.restrictedMessage)
            XCTAssertEqual(repo.calls, ["getPurchaseReceipt", "uploadAttachment", "getPurchaseReceipt"])
        }
    }
    func testUploadConflictRecoveryDenialConceals() async {
        let repo = AttachmentAccessRepository(); let m = model(repo); stage(m)
        repo.uploadHandler = { repo.sourceError = self.denied; throw APIError.server(statusCode: 409, code: "revision_conflict", message: "Changed", requestId: nil) }
        await m.uploadPendingFile(); assertConcealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertEqual(repo.calls.count, 3)
    }
    func testUntrustedUploadRecoveryDenialConceals() async {
        let repo = AttachmentAccessRepository(); let m = model(repo); stage(m)
        repo.uploadHandler = { repo.sourceError = self.denied; return AttachmentAccessFixture.upload(sourceId: "foreign") }
        await m.uploadPendingFile(); assertConcealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertEqual(repo.calls.count, 3)
    }
    func testUploadAckDoesNotPublishUnprovenAttachmentBeforeSourceRead() async {
        let repo = AttachmentAccessRepository(); let m = model(repo); stage(m)
        let held = AttachmentAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>()
        repo.uploadHandler = { repo.receiptHandler = { try await held.value() }; return AttachmentAccessFixture.upload() }
        let task = Task { await m.uploadPendingFile() }; await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertFalse(m.evidenceItems.contains { $0.id == "att_new" })
        held.resolve(.init(data: AttachmentAccessFixture.receipt(attachmentIds: ["att_old", "att_new"], version: 8),
            meta: .init(requestId: nil, idempotencyReplayed: false))); await task.value
        XCTAssertEqual(m.evidenceItems.map(\.id), ["att_old", "att_new"]); XCTAssertEqual(m.sourceVersion, 8); XCTAssertNil(m.pendingUpload)
    }
    func testUploadRetryRetainsFrozenVersionAndIdempotency() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); stage(m); repo.uploadError = .transport("offline")
        await m.uploadPendingFile(); let pending = try XCTUnwrap(m.pendingUpload); XCTAssertEqual(pending.expectedSourceVersion, 7)
        repo.uploadError = nil; repo.uploadHandler = {
            repo.receiptRow = AttachmentAccessFixture.receipt(attachmentIds: ["att_old", "att_new"], version: 8)
            return AttachmentAccessFixture.upload()
        }
        await m.uploadPendingFile(); XCTAssertEqual(repo.uploadKeys.count, 2); XCTAssertEqual(repo.uploadKeys.first, repo.uploadKeys.last)
        XCTAssertEqual(repo.uploads.map(\.expectedSourceVersion), [7, 7]); XCTAssertEqual(repo.sourceReadCount, 2); XCTAssertNil(m.pendingUpload)
    }
    func testCancelledUploadCannotPublishAckOrStartRead() async {
        let repo = AttachmentAccessRepository(); let m = model(repo); stage(m)
        let held = AttachmentAccessHeld<BusinessProcurementAttachmentEnvelopeResponse>(); repo.uploadHandler = { try await held.value() }
        let task = Task { await m.uploadPendingFile() }; await fulfillment(of: [held.entered], timeout: 2); task.cancel()
        held.resolve(AttachmentAccessFixture.upload()); await task.value; assertConcealed(m); XCTAssertEqual(repo.calls.count, 2)
    }
    func testDeletePreflightDenialDoesNotSendDeleteOrRecoveryRead() async throws {
        for error in denials {
            let repo = AttachmentAccessRepository(); let m = model(repo); let item = try XCTUnwrap(m.evidenceItems.first)
            repo.sourceError = error; await m.delete(item); assertConcealed(m); XCTAssertTrue(m.isAccessDenied)
            XCTAssertEqual(repo.calls, ["getPurchaseReceipt"])
        }
    }
    func testDeleteDenialsPurgeDownloadedFileAndPropagate() async throws {
        for error in denials {
            let repo = AttachmentAccessRepository(); var propagated = false; let m = model(repo, onDenied: { propagated = true })
            let item = try XCTUnwrap(m.evidenceItems.first); await m.download(item); let url = try XCTUnwrap(m.downloadedFile(for: item)).localURL
            repo.deleteError = error; await m.delete(item); assertConcealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertTrue(propagated)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path)); XCTAssertEqual(repo.sourceReadCount, 1)
        }
    }
    func testDeletePostflightDenialCannotBecomeGenericWarning() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); let item = try XCTUnwrap(m.evidenceItems.first)
        repo.deleteHandler = { repo.sourceError = self.denied }; await m.delete(item)
        assertConcealed(m); XCTAssertTrue(m.isAccessDenied); XCTAssertEqual(m.errorMessage, BusinessReadAccessState.restrictedMessage)
        XCTAssertEqual(repo.calls, ["getPurchaseReceipt", "deleteAttachment", "getPurchaseReceipt"])
    }
    func testDeleteFailureRecoveryReadDenialConcealsWithoutSecondDelete() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); let item = try XCTUnwrap(m.evidenceItems.first)
        repo.deleteHandler = { repo.sourceError = self.denied; throw APIError.transport("offline") }
        await m.delete(item); assertConcealed(m); XCTAssertTrue(m.isAccessDenied)
        XCTAssertEqual(repo.calls.filter { $0 == "deleteAttachment" }.count, 1); XCTAssertEqual(repo.sourceReadCount, 2)
    }
    func testSupersededDeleteAckCannotEraseNewReadOrTriggerPostflight() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); let item = try XCTUnwrap(m.evidenceItems.first)
        let held = AttachmentAccessHeld<Bool>(); repo.deleteHandler = { _ = try await held.value() }
        let task = Task { await m.delete(item) }; await fulfillment(of: [held.entered], timeout: 2)
        await m.refreshSourceState(); held.resolve(true); await task.value
        XCTAssertTrue(m.hasLoaded); XCTAssertEqual(m.evidenceItems.map(\.id), ["att_old"]); XCTAssertEqual(repo.sourceReadCount, 2)
    }
    func testDeleteUsesLatestInt64VersionAndProvenAbsence() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); let item = try XCTUnwrap(m.evidenceItems.first)
        let version: Int64 = 5_000_000_000; repo.receiptRow = AttachmentAccessFixture.receipt(version: version)
        repo.deleteHandler = { repo.receiptRow = AttachmentAccessFixture.receipt(attachmentIds: [], version: version + 1) }
        await m.delete(item); XCTAssertEqual(repo.deletionVersions, [version]); XCTAssertTrue(m.evidenceItems.isEmpty)
        XCTAssertEqual(m.sourceVersion, version + 1); XCTAssertFalse(m.needsSourceRefresh); XCTAssertNil(m.errorMessage)
    }
    func testOriginInvalidationDuringDeletePreflightPreventsMutation() async throws {
        let repo = AttachmentAccessRepository(); var authorized = true; let m = model(repo, origin: { authorized })
        let item = try XCTUnwrap(m.evidenceItems.first); let held = AttachmentAccessHeld<BusinessProcurementPurchaseReceiptEnvelopeResponse>()
        repo.receiptHandler = { try await held.value() }; let task = Task { await m.delete(item) }
        await fulfillment(of: [held.entered], timeout: 2); authorized = false
        held.resolve(.init(data: repo.receiptRow, meta: .init(requestId: nil, idempotencyReplayed: false))); await task.value
        assertConcealed(m); XCTAssertEqual(repo.calls, ["getPurchaseReceipt"])
    }
    func testImportAndDeleteTicketsCannotReviveAfterDenialAndRecovery() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); await m.loadForPresentation()
        let old = try XCTUnwrap(m.authorizationID); repo.sourceError = denied; await m.refreshSourceState(); XCTAssertNil(m.authorizationID)
        repo.sourceError = nil; await m.refreshSourceState(); XCTAssertNotNil(m.authorizationID); XCTAssertNotEqual(m.authorizationID, old)
    }
    func testImportedOriginalSurvivesDenialAndCacheCleanup() async throws {
        let repo = AttachmentAccessRepository(); let m = model(repo); let file = try AttachmentAccessFixture.file()
        defer { try? FileManager.default.removeItem(at: file.localURL) }
        repo.sourceError = denied; await m.importAndUpload(from: file.localURL); assertConcealed(m)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.localURL.path)); XCTAssertTrue(m.isAccessDenied)
    }
    func testNativeRoutesAndFormCallbacksCheckCurrentAuthorization() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Nexo Business/features/procurement/presentation")
        let view = try String(contentsOf: root.appendingPathComponent("BusinessProcurementAttachmentsView.swift"), encoding: .utf8)
        for token in ["if viewModel.hasLoaded && viewModel.canViewEvidence", "await viewModel.loadForPresentation()", "viewModel.conceal()",
                      "authorizationID == viewModel.authorizationID", "deletionAuthorizationID = nil", "importAuthorizationID = nil"] {
            XCTAssertTrue(view.contains(token), token)
        }
        for name in ["BusinessPurchaseOrdersView.swift", "BusinessPurchaseReceiptsView.swift", "BusinessSupplierDocumentsView.swift", "BusinessSupplierPaymentsView.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            for token in ["expectedBranchId:", "expectedSupplierId:", "originIsAuthorized:", "onAccessDenied:",
                          "viewModel.accessScope.generation == originGeneration", "viewModel.accessScope.deny()"] {
                XCTAssertTrue(source.contains(token), name + ": " + token)
            }
        }
    }
}

@MainActor
private enum AttachmentAccessFixture {
    static func order(id: String = "source", branch: String = "branch", supplier: String = "sup", currency: String = "USD",
                    status: BusinessPurchaseOrderStatus = .draft, version: Int64 = 7, redacted: Bool = false, attachmentIds: [String] = ["att_old"]) -> BusinessProcurementPurchaseOrderResponse {
        let money = BusinessProcurementMoneyResponse(amount: "10.00", currency: currency)
        let zero = BusinessProcurementMoneyResponse(amount: "0.00", currency: currency)
        let terms = BusinessProcurementPaymentTermsResponse(mode: "NET_DAYS", netDays: 30, label: "Crédito", notes: nil)
        let line = BusinessProcurementPurchaseOrderLineResponse(id: "line", kind: "STOCK_ITEM", catalogItemId: "item", catalogItemSnapshot: nil,
            descriptionSnapshot: "Producto privado", orderedQuantity: .init(value: "1", unitCode: "unit", allowsDecimal: false), receivedQuantity: "0",
            unitCost: redacted ? nil : money, discountAmount: redacted ? nil : zero, priceTaxMode: "TAX_EXCLUSIVE", taxProfileId: "tax", taxProfileVersion: 1,
            taxes: nil, grossAmount: redacted ? nil : money, netAmount: redacted ? nil : money, taxAmount: redacted ? nil : zero,
            lineTotal: redacted ? nil : money, targetWarehouseId: "warehouse", notes: "Nota privada")
        return .init(id: id, branchId: branch, supplierId: supplier, orderNumber: "OC-001", status: status, currency: currency, lines: [line],
            subtotal: redacted ? nil : money, discountTotal: redacted ? nil : zero, taxTotal: redacted ? nil : zero, total: redacted ? nil : money,
            expectedDate: "2026-09-30", supplierSnapshot: .init(supplierId: supplier, legalName: "Proveedor privado", tradeName: nil,
                identificationType: nil, identificationNumber: nil, paymentTerms: terms, defaultCurrency: currency), paymentTermsSnapshot: terms,
            notes: "Nota privada", attachmentIds: attachmentIds, createdAt: "2026-09-01", createdBy: "user", updatedAt: "2026-09-11", updatedBy: "user",
            sentAt: nil, sentBy: nil, closedAt: nil, closedBy: nil, closeReason: nil, cancelledAt: nil, cancelledBy: nil, cancellationReason: nil, version: version)
    }
    static func receipt(id: String = "source", branch: String = "branch", supplier: String = "sup", order: String = "po",
                    warehouse: String = "warehouse", status: BusinessPurchaseReceiptStatus = .draft, redacted: Bool = false, attachmentIds: [String] = ["att_old"], version: Int64 = 7) -> BusinessProcurementPurchaseReceiptResponse {
        let line = BusinessProcurementPurchaseReceiptLineResponse(id: "receipt-line", purchaseOrderLineId: "line", kind: "STOCK_ITEM", catalogItemId: "item", itemSnapshot: nil,
            receivedQuantity: .init(value: "3", unitCode: "unit", allowsDecimal: false), acceptedQuantity: "2", rejectedQuantity: "1", unitCode: "unit",
            unitCost: redacted ? nil : .init(amount: "10.00", currency: "USD"), warehouseId: warehouse,
            trackedUnits: [.init(trackingType: "SERIAL", trackingValue: "SN-PRIVATE", notes: nil)], inventoryMovementId: nil, notes: "Línea privada")
        return .init(id: id, branchId: branch, supplierId: supplier, purchaseOrderId: order, receiptNumber: "RC-001", status: status, warehouseId: warehouse,
            receivedAt: "2026-09-11T12:00:00Z", lines: [line], inventoryMovementIds: [], attachmentIds: attachmentIds, notes: "Notas privadas",
            createdAt: "2026-09-11T12:00:00Z", createdBy: "user", updatedAt: "2026-09-11T12:00:00Z", updatedBy: "user",
            confirmedAt: nil, confirmedBy: nil, cancelledAt: nil, cancelledBy: nil, cancellationReason: nil, version: version)
    }
    static func document(id: String = "source", branch: String = "branch", supplier: String = "sup", status: BusinessSupplierDocumentStatus = .confirmed, payableId: String? = "pay", currency: String = "USD", attachmentIds: [String] = ["att_old"], version: Int64 = 7) -> BusinessProcurementSupplierDocumentResponse {
        let money = BusinessProcurementMoneyResponse(amount: "112.00", currency: currency)
        return .init(id: id, branchId: branch, supplierId: supplier, documentType: "INVOICE", status: status,
            documentNumber: "DOC-1", documentNumberNormalized: "DOC-1", accessKey: "evidence-key", authorizationNumber: ["evidence", "number"].joined(separator: "-"),
            documentDate: "2026-09-11", dueDate: "2026-10-11", currency: currency, purchaseOrderIds: ["po"], purchaseReceiptIds: ["receipt"], lines: [],
            subtotal: .init(amount: "100.00", currency: currency), discountTotal: .init(amount: "0", currency: currency), taxTotal: .init(amount: "12.00", currency: currency), total: money,
            sourceTotals: .init(total: money, taxTotal: .init(amount: "12.00", currency: currency)),
            sourcePayment: .init(amount: .init(amount: "50.00", currency: currency), method: "CASH", paymentDate: "2026-09-11", reference: "source-reference"),
            payableAmount: .init(amount: "62.00", currency: currency), payableId: payableId, attachmentIds: attachmentIds, accountingStatus: "PENDING", notes: "Private notes",
            createdAt: "2026-09-11T00:00:00Z", createdBy: "user", updatedAt: "2026-09-11T00:00:00Z", updatedBy: "user",
            confirmedAt: nil, confirmedBy: nil, cancelledAt: nil, cancelledBy: nil, cancellationReason: nil, version: version)
    }
    static func payment(id: String = "source", branch: String = "branch", supplier: String = "sup", currency: String = "USD",
                        payableId: String = "pay", amount: String = "62.00", status: BusinessSupplierPaymentStatus = .recorded, version: Int64 = 1, attachmentIds: [String]? = ["att_old"]) -> BusinessProcurementSupplierPaymentResponse {
        let money = BusinessProcurementMoneyResponse(amount: amount, currency: currency)
        let allocation = BusinessProcurementSupplierPaymentAllocationResponse(id: "allocation", payableId: payableId, amount: money,
            payableBalanceBefore: .init(amount: "62.00", currency: currency), payableBalanceAfter: .init(amount: "0.00", currency: currency),
            status: "APPLIED", createdAt: "2026-09-11", createdBy: "user", reversedAt: nil, reversedBy: nil, reversalReason: nil)
        return .init(id: id, branchId: branch, supplierId: supplier, paymentNumber: "PAY-1", paymentDate: "2026-09-11", currency: currency,
            amount: money, method: "BANK_TRANSFER", reference: "BANK-REF", status: status, allocations: [allocation], attachmentIds: attachmentIds, cashMovementId: nil,
            notes: "Private payment note", createdAt: "2026-09-11", createdBy: "user", updatedAt: "2026-09-11", updatedBy: "user",
            recordedAt: "2026-09-11", recordedBy: "user", voidedAt: nil, voidedBy: nil, voidReason: nil, version: version)
    }
    static func upload(id: String = "att_new", sourceType: BusinessProcurementAttachmentSourceType = .purchaseReceipt,
                       sourceId: String = "source", version: Int64 = 8) -> BusinessProcurementAttachmentEnvelopeResponse {
        .init(data: .init(id: id, sourceType: sourceType, sourceId: sourceId, fileName: "evidence.pdf", mediaType: "application/pdf",
            sizeBytes: Int64(pdf.count), checksumSha256: String(repeating: "a", count: 64), uploadedAt: "2026-09-11", uploadedBy: "user", version: version),
            meta: .init(requestId: nil, idempotencyReplayed: false))
    }
    static var pdf: Data { Data("%PDF-1.4\nfixture\n%%EOF".utf8) }
    static func file() throws -> BusinessProcurementDownloadedFile {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("attachment-access-" + UUID().uuidString + ".pdf")
        try pdf.write(to: url)
        return .init(localURL: url, fileName: "evidence.pdf", contentType: "application/pdf", sizeBytes: pdf.count, responseHeaders: [:])
    }
}
@MainActor
private final class AttachmentAccessHeld<Value> {
    let entered = XCTestExpectation(description: "Attachment request suspended")
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?
    func value() async throws -> Value {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending in continuation = pending; entered.fulfill() }
    }
    func resolve(_ value: Value) { finish(.success(value)) }
    func fail(_ error: Error) { finish(.failure(error)) }
    private func finish(_ value: Result<Value, Error>) { result = value; continuation?.resume(with: value); continuation = nil }
}


@MainActor
private final class AttachmentAccessRepository: BusinessProcurementRepository {
    var orderRow: BusinessProcurementPurchaseOrderResponse
    var receiptRow: BusinessProcurementPurchaseReceiptResponse
    var documentRow: BusinessProcurementSupplierDocumentResponse
    var paymentRow: BusinessProcurementSupplierPaymentResponse
    init() {
        orderRow = AttachmentAccessFixture.order(); receiptRow = AttachmentAccessFixture.receipt()
        documentRow = AttachmentAccessFixture.document(); paymentRow = AttachmentAccessFixture.payment()
    }
    var calls: [String] = []
    var organizations: [String] = []
    var resourceIds: [String] = []
    var uploadKeys: [IdempotencyKey] = []
    var uploads: [BusinessProcurementAttachmentUpload] = []
    var deletionVersions: [Int64] = []
    var sourceError: APIError?
    var sourceBefore: (() -> Void)?
    var sourceReadCount = 0
    var deleteError: APIError?
    var deleteHandler: (() async throws -> Void)?
    var orderError: APIError?
    var orderHandler: (() async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse)?
    var receiptError: APIError?
    var receiptHandler: (() async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse)?
    var documentError: APIError?
    var documentHandler: (() async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse)?
    var paymentError: APIError?
    var paymentHandler: (() async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse)?
    var downloadError: APIError?
    var downloadHandler: (() async throws -> BusinessProcurementDownloadedFile)?
    var uploadError: APIError?
    var uploadHandler: (() async throws -> BusinessProcurementAttachmentEnvelopeResponse)?

    func listSuppliers(
        organizationId: String,
        filters: BusinessProcurementSupplierFilters
    ) async throws -> BusinessProcurementSupplierListResponse {
        throw APIError.emptyResponse
    }

    func getSupplier(
        organizationId: String,
        supplierId: String
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func createSupplier(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierWriteRequest
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func updateSupplier(
        organizationId: String,
        supplierId: String,
        request: BusinessProcurementSupplierWriteRequest
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func changeSupplierStatus(
        organizationId: String,
        supplierId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierStatusRequest
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func listPurchaseOrders(
        organizationId: String,
        filters: BusinessProcurementPurchaseOrderFilters
    ) async throws -> BusinessProcurementPurchaseOrderListResponse {
        throw APIError.emptyResponse
    }

    func getPurchaseOrder(
        organizationId: String,
        orderId: String
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        calls.append("getPurchaseOrder"); organizations.append(organizationId); resourceIds.append(orderId)
        sourceReadCount += 1; sourceBefore?()
        if let error = sourceError { throw error }
        if let error = orderError { throw error }
        if let handler = orderHandler { return try await handler() }
        return .init(data: orderRow, meta: .init(requestId: nil, idempotencyReplayed: false))
    }

    func createPurchaseOrder(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseOrderWriteRequest
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func updatePurchaseOrder(
        organizationId: String,
        orderId: String,
        request: BusinessProcurementPurchaseOrderWriteRequest
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func performPurchaseOrderAction(
        organizationId: String,
        orderId: String,
        action: BusinessPurchaseOrderAction,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseOrderActionRequest
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func listPurchaseReceipts(
        organizationId: String,
        filters: BusinessProcurementPurchaseReceiptFilters
    ) async throws -> BusinessProcurementPurchaseReceiptListResponse {
        throw APIError.emptyResponse
    }

    func getPurchaseReceipt(
        organizationId: String,
        receiptId: String
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        calls.append("getPurchaseReceipt"); organizations.append(organizationId); resourceIds.append(receiptId)
        sourceReadCount += 1; sourceBefore?()
        if let error = sourceError { throw error }
        if let error = receiptError { throw error }
        if let handler = receiptHandler { return try await handler() }
        return .init(data: receiptRow, meta: .init(requestId: nil, idempotencyReplayed: false))
    }

    func createPurchaseReceipt(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseReceiptWriteRequest
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func updatePurchaseReceipt(
        organizationId: String,
        receiptId: String,
        request: BusinessProcurementPurchaseReceiptWriteRequest
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func performPurchaseReceiptAction(
        organizationId: String,
        receiptId: String,
        action: BusinessPurchaseReceiptAction,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseReceiptActionRequest
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func listSupplierDocuments(
        organizationId: String,
        filters: BusinessProcurementSupplierDocumentFilters
    ) async throws -> BusinessProcurementSupplierDocumentListResponse {
        throw APIError.emptyResponse
    }

    func getSupplierDocument(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        calls.append("getSupplierDocument"); organizations.append(organizationId); resourceIds.append(documentId)
        sourceReadCount += 1; sourceBefore?()
        if let error = sourceError { throw error }
        if let error = documentError { throw error }
        if let handler = documentHandler { return try await handler() }
        return .init(data: documentRow, payable: nil, meta: .init(requestId: nil, idempotencyReplayed: false))
    }

    func createSupplierDocument(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierDocumentWriteRequest
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func updateSupplierDocument(
        organizationId: String,
        documentId: String,
        request: BusinessProcurementSupplierDocumentWriteRequest
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func performSupplierDocumentAction(
        organizationId: String,
        documentId: String,
        action: BusinessSupplierDocumentAction,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierDocumentActionRequest
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func listPayables(
        organizationId: String,
        filters: BusinessProcurementPayableFilters
    ) async throws -> BusinessProcurementPayableListResponse {
        throw APIError.emptyResponse
    }

    func getPayable(
        organizationId: String,
        payableId: String,
        asOf: String?
    ) async throws -> BusinessProcurementPayableEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func getPayableAging(
        organizationId: String,
        filters: BusinessProcurementPayableAgingFilters
    ) async throws -> BusinessProcurementPayableAgingResponse {
        throw APIError.emptyResponse
    }

    func listSupplierPayments(
        organizationId: String,
        filters: BusinessProcurementSupplierPaymentFilters
    ) async throws -> BusinessProcurementSupplierPaymentListResponse {
        throw APIError.emptyResponse
    }

    func getSupplierPayment(
        organizationId: String,
        paymentId: String
    ) async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse {
        calls.append("getSupplierPayment"); organizations.append(organizationId); resourceIds.append(paymentId)
        sourceReadCount += 1; sourceBefore?()
        if let error = sourceError { throw error }
        if let error = paymentError { throw error }
        if let handler = paymentHandler { return try await handler() }
        return .init(data: paymentRow, meta: .init(requestId: nil, idempotencyReplayed: false))
    }

    func recordSupplierPayment(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierPaymentCreateRequest
    ) async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func voidSupplierPayment(
        organizationId: String,
        paymentId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierPaymentVoidRequest
    ) async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse {
        throw APIError.emptyResponse
    }

    func getSupplierStatement(
        organizationId: String,
        supplierId: String,
        filters: BusinessProcurementSupplierStatementFilters
    ) async throws -> BusinessProcurementSupplierStatementResponse {
        throw APIError.emptyResponse
    }

    func downloadSupplierStatementCSV(
        organizationId: String,
        supplierId: String,
        filters: BusinessProcurementSupplierStatementFilters
    ) async throws -> BusinessProcurementDownloadedFile {
        throw APIError.emptyResponse
    }

    func uploadAttachment(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        upload: BusinessProcurementAttachmentUpload
    ) async throws -> BusinessProcurementAttachmentEnvelopeResponse {
        calls.append("uploadAttachment"); organizations.append(organizationId); resourceIds.append(upload.sourceId)
        uploadKeys.append(idempotencyKey); uploads.append(upload)
        if let error = uploadError { throw error }
        if let handler = uploadHandler { return try await handler() }
        return AttachmentAccessFixture.upload()
    }

    func downloadAttachment(
        organizationId: String,
        attachmentId: String
    ) async throws -> BusinessProcurementDownloadedFile {
        calls.append("downloadAttachment"); organizations.append(organizationId); resourceIds.append(attachmentId)
        if let error = downloadError { throw error }
        if let handler = downloadHandler { return try await handler() }
        return try AttachmentAccessFixture.file()
    }

    func deleteAttachment(
        organizationId: String,
        attachmentId: String,
        expectedSourceVersion: Int64
    ) async throws {
        calls.append("deleteAttachment"); organizations.append(organizationId); resourceIds.append(attachmentId)
        deletionVersions.append(expectedSourceVersion)
        if let error = deleteError { throw error }
        if let handler = deleteHandler { return try await handler() }
        return
    }
}
