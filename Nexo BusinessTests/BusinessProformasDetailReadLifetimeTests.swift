import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessProformasDetailReadLifetimeTests: XCTestCase {
    private var revisions: BusinessRevisions { .init(catalogRevision: "catalog", taxConfigurationRevision: "tax") }
    private let denied = APIError.server(statusCode: 403, code: nil, message: "Restringido", requestId: nil)
    private let offline = APIError.transport("Diagnóstico interno de transporte")

    private func seed(_ repository: ProformasDetailRepository, permissions: Set<String> = ["*"],
                      current: @escaping () -> Bool = { true }) -> BusinessProformaDetailViewModel {
        BusinessProformaDetailViewModel(organizationId: "org", proformaId: "pf", revisions: revisions,
            initialProforma: repository.row, effectivePermissions: permissions, repository: repository,
            isContextCurrent: current)
    }
    private func native(_ repository: ProformasDetailRepository, permissions: Set<String> = ["*"],
                        current: @escaping () -> Bool = { true }) -> BusinessProformaDetailViewModel {
        seed(repository, permissions: permissions, current: current).makeNativeDetailModel()
    }
    private func parent(_ repository: ProformasDetailRepository) -> BusinessProformasViewModel {
        BusinessProformasViewModel(organizationId: "org", branchId: "branch", activityId: "activity",
            revisions: revisions, effectivePermissions: ["*"], repository: repository).makeNativeProformasModel()
    }
    private func unverified(_ model: BusinessProformaDetailViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasAuthorizedRead, file: file, line: line)
        XCTAssertNil(model.proforma, file: file, line: line)
        XCTAssertNil(model.downloadedDocument, file: file, line: line)
        XCTAssertNil(model.lastConvertedSaleId, file: file, line: line)
        XCTAssertFalse(model.canEdit, file: file, line: line)
        XCTAssertFalse(model.canSend, file: file, line: line)
        XCTAssertFalse(model.canAcceptAndConvertToSale, file: file, line: line)
        XCTAssertNil(model.visibleInfoMessage, file: file, line: line)
    }

    func testNativeCopyDoesNotInheritReadFileMessagesOrReasons() async throws {
        let repo = try ProformasDetailRepository(); let original = seed(repo)
        await original.load(); await original.downloadDocument()
        original.errorMessage = "Anterior"; original.infoMessage = "Anterior"
        original.rejectionReason = "Anterior"; original.revisionReason = "Anterior"
        let model = original.makeNativeDetailModel()
        unverified(model); XCTAssertNil(model.visibleErrorMessage)
        XCTAssertEqual(model.rejectionReason, ""); XCTAssertNotEqual(model.revisionReason, "Anterior")
        await model.resume(); XCTAssertEqual(repo.getIDs, ["pf", "pf"])
        XCTAssertEqual(model.proforma, repo.row); XCTAssertNil(model.downloadedDocument)
    }
    func testInactiveLoadAndRefreshCannotStartRequests() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        await model.load(); await model.refresh(); await model.send(); await model.downloadDocument()
        unverified(model); XCTAssertTrue(repo.calls.isEmpty)
    }
    func testOwnReadUsesExactOrganizationAndId() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        await model.resume()
        XCTAssertEqual(repo.getOrganizations, ["org"]); XCTAssertEqual(repo.getIDs, ["pf"])
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertTrue(model.canSend)
    }
    func testRepeatedResumeDoesNotDuplicateCurrentRead() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        await model.resume(); await model.resume()
        XCTAssertEqual(repo.getIDs.count, 1)
        await model.refresh(); XCTAssertEqual(repo.getIDs.count, 2)
    }
    func testConcurrentResumeCoalescesPendingRead() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        let held = ProformasDetailHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        await model.resume(); XCTAssertEqual(repo.getIDs.count, 1)
        held.resolve(repo.row); await task.value; XCTAssertTrue(model.hasAuthorizedRead)
    }
    func testMissingReadPermissionPreventsRepositoryAccess() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo, permissions: [])
        await model.resume(); unverified(model); XCTAssertTrue(repo.calls.isEmpty)
        XCTAssertNotNil(model.visibleErrorMessage)
    }
    func testMissingNativeScopeCannotUseEntryAsAuthorization() async throws {
        let repo = try ProformasDetailRepository()
        let model = BusinessProformaDetailViewModel(organizationId: "org", proformaId: "pf", revisions: revisions,
            effectivePermissions: ["*"], repository: repo).makeNativeDetailModel()
        await model.resume(); unverified(model); XCTAssertFalse(model.contextIsCurrent)
        XCTAssertTrue(repo.calls.isEmpty)
    }
    func testBlankNativeIdentityOrRevisionPreventsRead() async throws {
        let repo = try ProformasDetailRepository()
        for fields in [[" ", "pf", "catalog", "tax"], ["org", " ", "catalog", "tax"],
                       ["org", "pf", " ", "tax"], ["org", "pf", "catalog", " "]] {
            let model = BusinessProformaDetailViewModel(organizationId: fields[0], proformaId: fields[1],
                revisions: .init(catalogRevision: fields[2], taxConfigurationRevision: fields[3]),
                initialProforma: repo.row, effectivePermissions: ["*"], repository: repo).makeNativeDetailModel()
            await model.resume(); unverified(model); XCTAssertFalse(model.contextIsCurrent)
        }
        XCTAssertTrue(repo.calls.isEmpty)
    }
    func testWrongIdOrganizationBranchOrActivityCannotPublish() async throws {
        for wrong in [try ProformasDetailFixture.row(id: "other"), try ProformasDetailFixture.row(org: "other"),
                      try ProformasDetailFixture.row(branch: "other"), try ProformasDetailFixture.row(activity: "other")] {
            let repo = try ProformasDetailRepository(); let model = native(repo); repo.row = wrong
            await model.resume(); unverified(model); XCTAssertNotNil(model.visibleErrorMessage)
        }
    }
    func testSuspendRetiresReadFilesMessagesAndReasons() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        await model.resume(); await model.downloadDocument()
        model.rejectionReason = "Privado"; model.revisionReason = "Privado"
        let generation = model.accessGeneration; model.suspend()
        unverified(model); XCTAssertFalse(model.canUseSnapshot(generation: generation))
        XCTAssertEqual(model.rejectionReason, ""); XCTAssertEqual(model.revisionReason, "")
        XCTAssertNil(model.visibleErrorMessage); XCTAssertFalse(model.canRefresh)
    }
    func testResumeAfterSuspendRequiresNewGet() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        await model.resume(); model.suspend(); repo.row = try ProformasDetailFixture.row(notes: "Nueva lectura")
        await model.resume(); XCTAssertEqual(repo.getIDs.count, 2); XCTAssertEqual(model.proforma?.notes, "Nueva lectura")
    }
    func testLateSuccessAfterSuspendCannotPublish() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        let held = ProformasDetailHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        model.suspend(); held.resolve(repo.row); await task.value
        unverified(model); XCTAssertFalse(model.isLoading)
    }
    func testLateDenialAfterSuspendCannotRevokeScope() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        let held = ProformasDetailHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        model.suspend(); held.fail(denied); await task.value
        unverified(model); XCTAssertFalse(model.isAccessDenied)
    }
    func testReplacedReadCannotOverwriteLaterRead() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); let previous = repo.row
        let held = ProformasDetailHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        repo.getHandler = nil; repo.row = try ProformasDetailFixture.row(notes: "Vigente"); await model.refresh()
        held.resolve(previous); await task.value
        XCTAssertEqual(model.proforma?.notes, "Vigente"); XCTAssertFalse(model.isLoading)
    }
    func testReplacedDenialCannotRevokeLaterRead() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        let held = ProformasDetailHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        repo.getHandler = nil; await model.refresh(); held.fail(denied); await task.value
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertFalse(model.isAccessDenied)
    }
    func testOldCompletionCannotClearNewPendingRead() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        let first = ProformasDetailHeld<BusinessProforma>(); let second = ProformasDetailHeld<BusinessProforma>()
        repo.getHandler = { try await first.value() }; let a = Task { await model.resume() }
        await fulfillment(of: [first.entered], timeout: 3)
        repo.getHandler = { try await second.value() }; let b = Task { await model.refresh() }
        await fulfillment(of: [second.entered], timeout: 3)
        first.resolve(repo.row); await a.value; XCTAssertTrue(model.isLoading); unverified(model)
        second.resolve(repo.row); await b.value; XCTAssertTrue(model.hasAuthorizedRead)
    }
    func testCancelledReadCannotPublishOrDeny() async throws {
        for failure in [false, true] {
            let repo = try ProformasDetailRepository(); let model = native(repo)
            let held = ProformasDetailHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
            let task = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 3)
            task.cancel(); if failure { held.fail(denied) } else { held.resolve(repo.row) }; await task.value
            unverified(model); XCTAssertFalse(model.isLoading); XCTAssertFalse(model.isAccessDenied)
        }
    }
    func testCancellationErrorClearsReadWithoutTransportMessage() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        await model.resume(); repo.getHandler = { throw CancellationError() }; await model.refresh()
        unverified(model); XCTAssertNil(model.visibleErrorMessage); XCTAssertFalse(model.isLoading)
    }
    func testContextLossImmediatelyHidesReadAndPreventsCommands() async throws {
        let repo = try ProformasDetailRepository(); var current = true
        let model = native(repo, current: { current }); await model.resume(); let before = repo.calls
        current = false; unverified(model); await model.send(); await model.downloadDocument(); await model.refresh()
        XCTAssertEqual(repo.calls, before); XCTAssertNil(model.visibleErrorMessage)
    }
    func testContextLossBeforeCompletionCannotPublishOrDeny() async throws {
        for failure in [false, true] {
            let repo = try ProformasDetailRepository(); var current = true
            let model = native(repo, current: { current })
            let held = ProformasDetailHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
            let task = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 3)
            current = false; if failure { held.fail(denied) } else { held.resolve(repo.row) }; await task.value
            unverified(model); XCTAssertFalse(model.isAccessDenied); XCTAssertFalse(model.isLoading)
        }
    }
    func testInvalidatedContextCannotBeResumedWhenClosureRecovers() async throws {
        let repo = try ProformasDetailRepository(); var current = true
        let model = native(repo, current: { current }); await model.resume()
        current = false; model.invalidateContext(); current = true; await model.resume()
        unverified(model); XCTAssertFalse(model.contextIsCurrent); XCTAssertEqual(repo.getIDs.count, 1)
    }
    func testCurrentDenialConcealsThenOwnReadCanRecover() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        await model.resume(); await model.downloadDocument(); repo.getError = denied; await model.refresh()
        unverified(model); XCTAssertTrue(model.isAccessDenied)
        repo.getError = nil; await model.refresh(); XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertFalse(model.isAccessDenied); XCTAssertNil(model.downloadedDocument)
    }
    func testTransportFailureHasNoOldRowsOrInternalDiagnostic() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        await model.resume(); repo.getError = offline; await model.refresh()
        unverified(model); XCTAssertNotNil(model.visibleErrorMessage)
        XCTAssertFalse(model.visibleErrorMessage?.contains("Diagnóstico interno") == true)
        XCTAssertFalse(model.isAccessDenied)
    }
    func testNativeApplyCannotAuthorizeOrReplaceOwnRead() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        model.apply(repo.row); unverified(model); await model.resume()
        model.apply(try ProformasDetailFixture.row(notes: "Callback"))
        XCTAssertEqual(model.proforma, repo.row)
    }
    func testListEntryBindsDetailToExactParentRead() async throws {
        let repo = try ProformasDetailRepository(); let list = parent(repo); await list.resume()
        let entry = try XCTUnwrap(list.detailFromCurrentRead(for: repo.row))
        let model = entry.makeNativeDetailModel(); await model.resume(); XCTAssertTrue(model.hasAuthorizedRead)
        await list.refresh(); unverified(model); XCTAssertFalse(model.contextIsCurrent)
        await model.refresh(); XCTAssertEqual(repo.getIDs.count, 1)
    }
    func testLateChildDenialCannotRevokeNewListRead() async throws {
        let repo = try ProformasDetailRepository(); let list = parent(repo); await list.resume()
        let model = try XCTUnwrap(list.detailFromCurrentRead(for: repo.row)).makeNativeDetailModel()
        let held = ProformasDetailHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        await list.refresh(); held.fail(denied); await task.value
        XCTAssertTrue(list.hasAuthorizedRead); XCTAssertFalse(list.isAccessDenied); unverified(model)
    }
    func testCurrentDetailDenialStillRevokesOriginList() async throws {
        let repo = try ProformasDetailRepository(); let list = parent(repo); await list.resume()
        let model = try XCTUnwrap(list.detailFromCurrentRead(for: repo.row)).makeNativeDetailModel()
        repo.getError = denied; await model.resume()
        XCTAssertTrue(list.isAccessDenied); XCTAssertTrue(list.proformas.isEmpty); unverified(model)
    }
    func testLateDownloadCannotReturnAfterSuspendAndNewRead() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        let held = ProformasDetailHeld<BusinessProformaDownloadedDocument>(); repo.downloadHandler = { try await held.value() }
        let task = Task { await model.downloadDocument() }; await fulfillment(of: [held.entered], timeout: 3)
        model.suspend(); await model.resume(); held.resolve(ProformasDetailFixture.document()); await task.value
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertNil(model.downloadedDocument); XCTAssertFalse(model.isMutating)
    }
    func testLateDownloadDenialCannotRevokeNewRead() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        let held = ProformasDetailHeld<BusinessProformaDownloadedDocument>(); repo.downloadHandler = { try await held.value() }
        let task = Task { await model.downloadDocument() }; await fulfillment(of: [held.entered], timeout: 3)
        await model.refresh(); held.fail(denied); await task.value
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertFalse(model.isAccessDenied)
    }
    func testSameDocumentBytesCannotReuseAnOldGeneration() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume(); await model.downloadDocument()
        let document = try XCTUnwrap(model.downloadedDocument); let old = model.accessGeneration
        // Reuse the receipt including its UUID to isolate the read generation.
        repo.downloadHandler = { document }
        XCTAssertTrue(model.canUseDocument(document, generation: old))
        await model.refresh(); await model.downloadDocument()
        XCTAssertEqual(model.downloadedDocument, document)
        XCTAssertFalse(model.canUseDocument(document, generation: old))
        XCTAssertTrue(model.canUseDocument(document, generation: model.accessGeneration))
    }
    func testRefreshCannotReleasePhysicalWriteOrStartDuplicate() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        let held = ProformasDetailHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await model.send() }; await fulfillment(of: [held.entered], timeout: 3)
        await model.refresh(); await model.send(); XCTAssertEqual(repo.getIDs.count, 1)
        XCTAssertEqual(repo.calls.filter { $0 == "send" }.count, 1); XCTAssertTrue(model.isWritePending)
        held.resolve(try ProformasDetailFixture.row(status: .sent)); await task.value
        XCTAssertFalse(model.isWritePending); XCTAssertFalse(model.hasUnconfirmedCommand); XCTAssertTrue(model.canAccept)
    }
    func testSuspendPreservesPendingWriteUntilActualCompletion() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        let held = ProformasDetailHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await model.send() }; await fulfillment(of: [held.entered], timeout: 3)
        model.suspend(); unverified(model); XCTAssertTrue(model.isWritePending); XCTAssertTrue(model.isMutating)
        await model.resume(); await model.send(); XCTAssertEqual(repo.getIDs.count, 1)
        held.resolve(try ProformasDetailFixture.row(status: .sent)); await task.value
        XCTAssertFalse(model.isWritePending); XCTAssertFalse(model.isMutating); XCTAssertTrue(model.hasUnconfirmedCommand)
        unverified(model)
    }
    func testLateWriteDenialCannotRevokeNewParentList() async throws {
        let repo = try ProformasDetailRepository(); let list = parent(repo); await list.resume()
        let model = try XCTUnwrap(list.detailFromCurrentRead(for: repo.row)).makeNativeDetailModel(); await model.resume()
        let held = ProformasDetailHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await model.send() }; await fulfillment(of: [held.entered], timeout: 3)
        model.suspend(); await list.refresh(); held.fail(denied); await task.value
        XCTAssertTrue(list.hasAuthorizedRead); XCTAssertFalse(list.isAccessDenied); unverified(model)
    }
    func testTimeoutRemainsUnconfirmedAfterSuccessfulGet() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        repo.actionErrors["send"] = offline; await model.send()
        XCTAssertTrue(model.hasUnconfirmedCommand); XCTAssertFalse(model.isWritePending)
        await model.refresh(); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertTrue(model.hasUnconfirmedCommand)
        XCTAssertFalse(model.canSend); XCTAssertFalse(model.canEdit); await model.send()
        XCTAssertEqual(repo.calls.filter { $0 == "send" }.count, 1)
    }
    func testInvalidWriteReceiptCannotEnableAnotherWrite() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        repo.actionHandler = { _ in try ProformasDetailFixture.row(id: "wrong", status: .sent) }; await model.send()
        XCTAssertTrue(model.hasUnconfirmedCommand); XCTAssertEqual(model.proforma?.id, "pf")
        await model.refresh(); await model.send(); XCTAssertEqual(repo.calls.filter { $0 == "send" }.count, 1)
    }
    func testCancelledWriteCannotPublishOrUnlockFollowupCommand() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        let held = ProformasDetailHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await model.send() }; await fulfillment(of: [held.entered], timeout: 3)
        task.cancel(); held.resolve(try ProformasDetailFixture.row(status: .sent)); await task.value
        unverified(model); XCTAssertTrue(model.hasUnconfirmedCommand); XCTAssertFalse(model.isWritePending)
        await model.resume(); await model.send(); XCTAssertEqual(repo.calls.filter { $0 == "send" }.count, 1)
    }
    func testSuspendedChainNeverStartsAcceptOrConversion() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        let held = ProformasDetailHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await model.acceptAndConvertToSale() }; await fulfillment(of: [held.entered], timeout: 3)
        model.suspend(); held.resolve(try ProformasDetailFixture.row(status: .sent)); let sale = await task.value
        XCTAssertNil(sale); XCTAssertEqual(repo.calls, ["get", "send"]); unverified(model)
    }
    func testSuccessfulNativeChainStillVerifiesConvertedSale() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        let sale = await model.acceptAndConvertToSale()
        XCTAssertEqual(sale, "sale"); XCTAssertEqual(repo.calls, ["get", "send", "accept", "convert", "get"])
        XCTAssertTrue(model.canOpenSale("sale", generation: model.accessGeneration))
        XCTAssertFalse(model.hasUnconfirmedCommand); XCTAssertFalse(model.isWritePending)
    }
    func testConversionVerificationCannotPublishAfterSuspend() async throws {
        let repo = try ProformasDetailRepository(); repo.row = try ProformasDetailFixture.row(status: .accepted)
        let model = native(repo); await model.resume()
        let held = ProformasDetailHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.convertToSale() }; await fulfillment(of: [held.entered], timeout: 3)
        XCTAssertTrue(model.isWritePending); model.suspend()
        held.resolve(try ProformasDetailFixture.row(status: .converted, saleId: "sale")); let sale = await task.value
        XCTAssertNil(sale); unverified(model); XCTAssertTrue(model.hasUnconfirmedCommand)
    }
    func testConflictRecoveryCannotPublishAfterContextLoss() async throws {
        let repo = try ProformasDetailRepository(); var current = true
        let model = native(repo, current: { current }); await model.resume()
        repo.actionErrors["send"] = .server(statusCode: 409, code: nil, message: "Conflicto", requestId: nil)
        let held = ProformasDetailHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.send() }; await fulfillment(of: [held.entered], timeout: 3)
        current = false; held.resolve(try ProformasDetailFixture.row(status: .sent)); await task.value
        unverified(model); XCTAssertTrue(model.hasUnconfirmedCommand)
    }
    func testRevisionChangesReadIdentityAndRetiresOldCallbacks() async throws {
        let repo = try ProformasDetailRepository(); repo.row = try ProformasDetailFixture.row(status: .sent)
        let model = native(repo); await model.resume(); let generation = model.accessGeneration
        repo.actionHandler = { _ in try ProformasDetailFixture.row(id: "revision") }
        model.revisionReason = "Revisar"; await model.createRevision()
        XCTAssertEqual(model.proformaId, "revision"); XCTAssertEqual(model.proforma?.id, "revision")
        XCTAssertFalse(model.canUseSnapshot(generation: generation)); XCTAssertFalse(model.hasUnconfirmedCommand)
        repo.row = try ProformasDetailFixture.row(id: "revision"); await model.refresh()
        XCTAssertEqual(repo.getIDs.last, "revision"); XCTAssertTrue(model.hasAuthorizedRead)
    }
    func testEditRequiresCurrentReadAndItsOwnDraftGet() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo)
        XCTAssertNil(model.makeEditFormModel(productsRepository: ProformasDetailProducts()))
        await model.resume(); let edit = try XCTUnwrap(model.makeEditFormModel(productsRepository: ProformasDetailProducts()))
        XCTAssertFalse(edit.hasCurrentAccess); await edit.authorizeIfNeeded()
        XCTAssertTrue(edit.hasCurrentAccess); XCTAssertEqual(repo.getIDs, ["pf", "pf"])
    }
    func testRetiredEditScopeCannotAuthorizeOrSave() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        let edit = try XCTUnwrap(model.makeEditFormModel(productsRepository: ProformasDetailProducts()))
        await edit.authorizeIfNeeded(); XCTAssertTrue(edit.canSave)
        model.suspend(); XCTAssertTrue(edit.isAccessDenied); let saved = await edit.save()
        XCTAssertNil(saved); XCTAssertFalse(repo.calls.contains("update"))
    }
    func testLateEditAuthorizationDenialCannotRevokeNewDetailRead() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        let edit = try XCTUnwrap(model.makeEditFormModel(productsRepository: ProformasDetailProducts()))
        let held = ProformasDetailHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await edit.authorizeIfNeeded() }; await fulfillment(of: [held.entered], timeout: 3)
        repo.getHandler = nil; await model.refresh(); held.fail(denied); await task.value
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertFalse(model.isAccessDenied); XCTAssertFalse(edit.hasCurrentAccess)
    }
    func testCurrentEditDenialStillPropagatesToDetailAndList() async throws {
        let repo = try ProformasDetailRepository(); let list = parent(repo); await list.resume()
        let model = try XCTUnwrap(list.detailFromCurrentRead(for: repo.row)).makeNativeDetailModel(); await model.resume()
        let edit = try XCTUnwrap(model.makeEditFormModel(productsRepository: ProformasDetailProducts()))
        repo.getError = denied; await edit.authorizeIfNeeded()
        XCTAssertTrue(edit.isAccessDenied); XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(list.isAccessDenied)
    }
    func testEditCallbackCannotReuseGenerationOrWrongIdentity() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        let generation = model.accessGeneration
        XCTAssertTrue(model.canAcceptEdited(repo.row, generation: generation))
        XCTAssertFalse(model.canAcceptEdited(try ProformasDetailFixture.row(branch: "wrong"), generation: generation))
        model.retireChild(generation: generation); unverified(model); await model.resume()
        XCTAssertFalse(model.canAcceptEdited(repo.row, generation: generation))
        XCTAssertEqual(repo.getIDs.count, 2)
    }
    func testLateEditSaveCannotReturnOrDenyAfterParentRetirement() async throws {
        for failure in [false, true] {
            let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
            let edit = try XCTUnwrap(model.makeEditFormModel(productsRepository: ProformasDetailProducts()))
            await edit.authorizeIfNeeded(); let held = ProformasDetailHeld<BusinessProforma>()
            repo.actionHandler = { _ in try await held.value() }
            let task = Task { await edit.save() }; await fulfillment(of: [held.entered], timeout: 3)
            model.suspend(); await model.resume()
            if failure { held.fail(denied) } else { held.resolve(repo.row) }; let result = await task.value
            XCTAssertNil(result); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertFalse(model.isAccessDenied)
        }
    }
    func testOldChildScopeCannotRecoverAfterRetirement() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        let edit = try XCTUnwrap(model.makeEditFormModel(productsRepository: ProformasDetailProducts()))
        let generation = edit.accessScope.generation
        await model.refresh(); XCTAssertFalse(edit.accessScope.acceptRead(generation))
        edit.accessScope.deny(); XCTAssertFalse(model.isAccessDenied); XCTAssertFalse(edit.hasCurrentAccess)
    }
    func testSaleRouteRequiresExactVerifiedSaleAndGeneration() async throws {
        let repo = try ProformasDetailRepository(); repo.row = try ProformasDetailFixture.row(status: .converted, saleId: "sale")
        let model = native(repo); await model.resume(); let generation = model.accessGeneration
        XCTAssertTrue(model.canOpenSale("sale", generation: generation)); XCTAssertFalse(model.canOpenSale("other", generation: generation))
        await model.refresh(); XCTAssertFalse(model.canOpenSale("sale", generation: generation))
        XCTAssertTrue(model.canOpenSale("sale", generation: model.accessGeneration))
    }
    func testLateSaleDenialCannotRevokeRefreshedDetail() async throws {
        let repo = try ProformasDetailRepository(); repo.row = try ProformasDetailFixture.row(status: .converted, saleId: "sale")
        let model = native(repo); await model.resume(); let generation = model.accessGeneration
        await model.refresh(); model.recordSaleDenial(denied, saleId: "sale", generation: generation)
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertFalse(model.isAccessDenied)
        model.recordSaleDenial(denied, saleId: "sale", generation: model.accessGeneration)
        unverified(model); XCTAssertTrue(model.isAccessDenied)
    }
    func testChildReturnCannotRetireAnUnrelatedNewRead() async throws {
        let repo = try ProformasDetailRepository(); let model = native(repo); await model.resume()
        let old = model.accessGeneration; await model.refresh(); model.retireChild(generation: old)
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(repo.getIDs.count, 2)
    }
}

@MainActor
private enum ProformasDetailFixture {
    static func row(id: String = "pf", org: String = "org", branch: String = "branch", activity: String = "activity",
                    status: BusinessProformaStatus = .draft, saleId: String? = nil,
                    notes: String = "Notas", customerId: String = "customer") throws -> BusinessProforma {
        var value: [String: Any] = ["id": id, "organizationId": org, "branchId": branch, "activityId": activity,
            "status": status.rawValue, "proformaNumber": "PF-1", "issueDate": "2026-09-11", "currency": "USD",
            "customerId": customerId, "customerSnapshot": ["customerId": customerId, "displayName": "Cliente"],
            "notes": notes, "lines": [["lineId": "line", "productId": "product", "displayName": "Producto",
                "quantity": "1", "unitPrice": "12.00", "rawSubtotal": "12.00", "discountAmount": "0.00",
                "netSubtotal": "12.00", "taxAmount": "0.00", "grandTotal": "12.00"]],
            "totals": ["subtotal": "12.00", "discountTotal": "0.00", "taxTotal": "0.00", "grandTotal": "12.00"]]
        if let saleId { value["convertedSaleId"] = saleId }
        return try JSONDecoder.nexoDefault.decode(BusinessProforma.self, from: JSONSerialization.data(withJSONObject: value))
    }
    static func conversion(saleId: String = "sale", embedded: Bool = false, forbidden: Bool = false) throws -> BusinessProformaConvertToSaleResponse {
        var value: [String: Any] = ["saleId": saleId, "wasAlreadyConverted": false, "calledSri": forbidden]
        if embedded { value["proforma"] = ["id": "pf", "organizationId": "org", "branchId": "branch", "activityId": "activity", "status": "CONVERTED", "convertedSaleId": saleId] }
        return try JSONDecoder.nexoDefault.decode(BusinessProformaConvertToSaleResponse.self, from: JSONSerialization.data(withJSONObject: value))
    }
    static func document() -> BusinessProformaDownloadedDocument {
        .init(localURL: URL(fileURLWithPath: "/tmp/proforma-access-test.html"), fileName: "proforma.html", contentType: "text/html", sizeBytes: 12)
    }
}

@MainActor
private final class ProformasDetailHeld<Value> {
    let entered = XCTestExpectation(description: "Request suspended")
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
private final class ProformasDetailRepository: BusinessProformasRepository {
    var row: BusinessProforma
    var rows: [BusinessProforma]
    var conversion: BusinessProformaConvertToSaleResponse
    var listError: APIError?, getError: APIError?, downloadError: APIError?
    var actionErrors: [String: APIError] = [:]
    var listHandler: (() async throws -> [BusinessProforma])?
    var getHandler: (() async throws -> BusinessProforma)?
    var downloadHandler: (() async throws -> BusinessProformaDownloadedDocument)?
    var actionHandler: ((String) async throws -> BusinessProforma)?
    var calls: [String] = []
    var getIDs: [String] = []
    var getOrganizations: [String] = []
    init() throws {
        let initial = try ProformasDetailFixture.row(); row = initial; rows = [initial]; conversion = try ProformasDetailFixture.conversion()
    }
    private func action(_ name: String, status: BusinessProformaStatus) async throws -> BusinessProforma {
        calls.append(name)
        if let error = actionErrors[name] { throw error }
        if let actionHandler { return try await actionHandler(name) }
        row = try ProformasDetailFixture.row(status: status)
        return row
    }
    func listProformas(
        organizationId: String,
        branchId: String,
        revisions: BusinessRevisions,
        status: BusinessProformaStatus?,
        search: String,
        limit: Int
    ) async throws -> [BusinessProforma] {
        calls.append("list"); if let listHandler { return try await listHandler() }; if let listError { throw listError }; return rows
    }
    func getProforma(
        organizationId: String,
        proformaId: String
    ) async throws -> BusinessProforma {
        calls.append("get"); getIDs.append(proformaId); getOrganizations.append(organizationId); if let getHandler { return try await getHandler() }; if let getError { throw getError }; return row
    }
    func createProforma(
        organizationId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CreateBusinessProformaRequest
    ) async throws -> BusinessProforma {
        return try await action("create", status: .draft)
    }
    func updateDraft(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: UpdateDraftBusinessProformaRequest
    ) async throws -> BusinessProforma {
        return try await action("update", status: .draft)
    }
    func send(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey
    ) async throws -> BusinessProforma {
        return try await action("send", status: .sent)
    }
    func accept(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey
    ) async throws -> BusinessProforma {
        return try await action("accept", status: .accepted)
    }
    func reject(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        reason: String
    ) async throws -> BusinessProforma {
        return try await action("reject", status: .rejected)
    }
    func expire(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey
    ) async throws -> BusinessProforma {
        return try await action("expire", status: .expired)
    }
    func createRevision(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CreateBusinessProformaRevisionRequest
    ) async throws -> BusinessProforma {
        return try await action("revision", status: .draft)
    }
    func convertToSale(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey
    ) async throws -> BusinessProformaConvertToSaleResponse {
        calls.append("convert")
        if let error = actionErrors["convert"] { throw error }
        row = try ProformasDetailFixture.row(status: .converted, saleId: conversion.saleId)
        return conversion
    }
    func downloadDocumentHtml(
        organizationId: String,
        proformaId: String
    ) async throws -> BusinessProformaDownloadedDocument {
        calls.append("download"); if let downloadHandler { return try await downloadHandler() }; if let downloadError { throw downloadError }; return ProformasDetailFixture.document()
    }
}

@MainActor
private final class ProformasDetailProducts: ProductsRepository {
    var items: [BusinessProduct] = []
    var listError: APIError?, taxError: APIError?, statusError: APIError?
    var listCalls = 0, statusCalls = 0
    var listHandler: (() async throws -> BusinessProductsResponse)?
    var taxHandler: (() async throws -> BusinessTaxProfilesResponse)?
    var statusHandler: (() async throws -> BusinessProductMutationResponse)?
    func listTaxProfiles(organizationId: String) async throws -> BusinessTaxProfilesResponse {
        if let taxHandler { return try await taxHandler() }
        if let taxError { throw taxError }
        return BusinessTaxProfilesResponse(profiles: [BusinessTaxProfile(code: "test", displayName: "Test")], defaultProductTaxProfileCode: "test")
    }

    func listProducts(
        organizationId: String,
        branchId: String,
        activityId: String,
        catalogRevision: String,
        query: String,
        status: String?,
        limit: Int
    ) async throws -> BusinessProductsResponse {
        listCalls += 1
        if let listHandler { return try await listHandler() }
        if let listError { throw listError }
        return BusinessProductsResponse(products: items)
    }

    func searchMasterCatalogItems(
        organizationId: String,
        branchId: String,
        activityId: String,
        query: String,
        type: String?,
        limit: Int
    ) async throws -> BusinessMasterCatalogItemsResponse {
        throw APIError.transport("Unused test operation")
    }

    func adoptProduct(
        organizationId: String,
        branchId: String,
        activityId: String,
        request: BusinessProductAdoptRequest
    ) async throws -> BusinessProductMutationResponse {
        throw APIError.transport("Unused test operation")
    }

    func updateProduct(
        organizationId: String,
        branchId: String,
        activityId: String,
        productId: String,
        request: BusinessProductPatchRequest
    ) async throws -> BusinessProductMutationResponse {
        throw APIError.transport("Unused test operation")
    }

    func deactivateProduct(
        organizationId: String,
        productId: String,
        reason: String
    ) async throws -> BusinessProductMutationResponse {
        statusCalls += 1
        if let statusHandler { return try await statusHandler() }
        if let statusError { throw statusError }
        return BusinessProductMutationResponse(product: BusinessProduct(id: productId, name: "Updated"), catalogRevision: nil)
    }

    func activateProduct(
        organizationId: String,
        productId: String,
        reason: String
    ) async throws -> BusinessProductMutationResponse {
        statusCalls += 1
        if let statusHandler { return try await statusHandler() }
        if let statusError { throw statusError }
        return BusinessProductMutationResponse(product: BusinessProduct(id: productId, name: "Updated"), catalogRevision: nil)
    }

}

