import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessProformasAccessDenialTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Acceso restringido", requestId: nil)
    private let offline = APIError.transport("Sin conexión")
    private var denials: [APIError] { [forbidden, .missingAccessToken, .server(statusCode: 401, code: nil, message: "Sesión requerida", requestId: nil)] }
    private var revisions: BusinessRevisions { .init(catalogRevision: "catalog", taxConfigurationRevision: "tax") }

    private func list(_ repository: ProformaAccessRepository, permissions: Set<String> = ["*"]) -> BusinessProformasViewModel {
        .init(organizationId: "org", branchId: "branch", activityId: "activity", revisions: revisions, effectivePermissions: permissions, repository: repository)
    }
    private func detail(_ repository: ProformaAccessRepository, scope: BusinessProformaAccessScope? = nil, permissions: Set<String> = ["*"]) -> BusinessProformaDetailViewModel {
        .init(organizationId: "org", proformaId: "pf", revisions: revisions, initialProforma: repository.row, effectivePermissions: permissions, repository: repository, accessScope: scope)
    }
    private func form(_ repository: ProformaAccessRepository, products: ProformaAccessProducts? = nil, edit: Bool = false,
                      scope: BusinessProformaAccessScope? = nil, permissions: Set<String> = ["*"]) -> BusinessProformaFormViewModel {
        .init(mode: edit ? .edit(repository.row) : .create, organizationId: "org", branchId: "branch", activityId: "activity",
              revisions: revisions, effectivePermissions: permissions, proformasRepository: repository,
              productsRepository: products ?? ProformaAccessProducts(), accessScope: scope)
    }
    private func fill(_ model: BusinessProformaFormViewModel, row: BusinessProforma) {
        model.selectCustomer(.init(id: "customer", displayName: "Cliente", identificationType: .cedula, identificationNumber: "test"))
        model.lines = row.lines.map(BusinessProformaLineDraft.init(line:))
    }
    private func concealed(_ model: BusinessProformaDetailViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(model.proforma, file: file, line: line); XCTAssertNil(model.downloadedDocument, file: file, line: line)
        XCTAssertNil(model.lastConvertedSaleId, file: file, line: line)
        XCTAssertFalse(model.canEdit || model.canSend || model.canAccept || model.canReject || model.canExpire || model.canCreateRevision || model.canConvertToSale || model.canAcceptAndConvertToSale, file: file, line: line)
    }

    func testAllListDenialsClearRowsAndCreateCapabilityUntilFreshRead() async throws {
        for error in denials {
            let repo = try ProformaAccessRepository(); let model = list(repo)
            await model.refresh(); XCTAssertEqual(model.proformas.count, 1); XCTAssertTrue(model.canCreate)
            repo.listError = error; await model.refresh()
            XCTAssertTrue(model.proformas.isEmpty); XCTAssertFalse(model.canCreate); XCTAssertTrue(model.isAccessDenied)
            model.apply(repo.row); XCTAssertTrue(model.proformas.isEmpty)
            repo.listError = offline; await model.loadIfNeeded(); XCTAssertTrue(model.isAccessDenied)
            repo.listError = nil; await model.loadIfNeeded(); XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.proformas.count, 1)
        }
    }
    func testQueryAndStatusChangesRetirePendingListSuccessAndDenial() async throws {
        for changeStatus in [false, true] { for failure in [nil, forbidden] as [APIError?] {
            let repo = try ProformaAccessRepository(); let model = list(repo); let held = ProformaAccessHeld<[BusinessProforma]>()
            repo.listHandler = { try await held.value() }
            let task = Task { await model.refresh() }; await fulfillment(of: [held.entered], timeout: 3)
            if changeStatus { model.selectedStatus = .sent } else { model.searchText = "nuevo" }
            if let failure { held.fail(failure) } else { held.resolve([repo.row]) }
            await task.value; XCTAssertTrue(model.proformas.isEmpty); XCTAssertFalse(model.isAccessDenied); XCTAssertFalse(model.isLoading)
        } }
    }
    func testOlderListCompletionCannotStopNewSpinnerOrOverwriteNewRead() async throws {
        let repo = try ProformaAccessRepository(); let model = list(repo)
        let first = ProformaAccessHeld<[BusinessProforma]>(); let second = ProformaAccessHeld<[BusinessProforma]>()
        repo.listHandler = { try await first.value() }; let a = Task { await model.refresh() }
        await fulfillment(of: [first.entered], timeout: 3)
        repo.listHandler = { try await second.value() }; let b = Task { await model.refresh() }
        await fulfillment(of: [second.entered], timeout: 3)
        first.fail(forbidden); await a.value; XCTAssertTrue(model.isLoading); XCTAssertFalse(model.isAccessDenied)
        second.resolve([]); await b.value; XCTAssertTrue(model.proformas.isEmpty); XCTAssertFalse(model.isLoading); XCTAssertTrue(model.canCreate)
    }
    func testWrongScopeAndDuplicateListRowsCannotRecoverAccess() async throws {
        for rows in [try [ProformaAccessFixture.row(org: "other")], try [ProformaAccessFixture.row(branch: "other")], try [ProformaAccessFixture.row(), ProformaAccessFixture.row()]] {
            let repo = try ProformaAccessRepository(); let model = list(repo); repo.listError = forbidden; await model.refresh()
            repo.listError = nil; repo.rows = rows; await model.refresh()
            XCTAssertTrue(model.proformas.isEmpty); XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.canCreate)
        }
    }
    func testEmptyAuthorizedListIsCachedButFailedReadsAreRetried() async throws {
        let repo = try ProformaAccessRepository(); let model = list(repo); repo.listError = offline
        await model.loadIfNeeded(); await model.loadIfNeeded(); XCTAssertEqual(repo.calls.filter { $0 == "list" }.count, 2)
        repo.listError = nil; repo.rows = []; await model.loadIfNeeded(); await model.loadIfNeeded()
        XCTAssertEqual(repo.calls.filter { $0 == "list" }.count, 3); XCTAssertTrue(model.canCreate)
    }
    func testListMutationCannotInsertAnUnqueriedRowOrIgnoreStatusFilter() async throws {
        let repo = try ProformaAccessRepository(); let model = list(repo); model.selectedStatus = .draft; await model.refresh()
        model.apply(try ProformaAccessFixture.row(id: "unqueried")); XCTAssertEqual(model.proformas.map(\.id), ["pf"])
        model.apply(try ProformaAccessFixture.row(status: .sent)); XCTAssertTrue(model.proformas.isEmpty)
    }
    func testInitialEmbeddedDetailCannotEnableActionsBeforeRead() async throws {
        let repo = try ProformaAccessRepository(); let model = detail(repo); concealed(model)
        await model.send(); await model.downloadDocument(); let sale = await model.convertToSale()
        XCTAssertNil(sale); XCTAssertTrue(repo.calls.isEmpty)
        await model.load(); XCTAssertEqual(model.proforma, repo.row); XCTAssertTrue(model.canSend)
    }
    func testDetailDenialInvalidatesOriginSiblingAndFormWithoutRevivingOldData() async throws {
        let repo = try ProformaAccessRepository(); let origin = list(repo); await origin.refresh()
        let child = origin.makeDetailViewModel(for: repo.row); let sibling = origin.makeDetailViewModel(for: repo.row)
        let draft = form(repo, scope: origin.accessScope); fill(draft, row: repo.row)
        await child.load(); await sibling.load(); await sibling.downloadDocument()
        repo.getError = forbidden; await child.load()
        concealed(child); concealed(sibling); XCTAssertTrue(origin.proformas.isEmpty); XCTAssertFalse(draft.canSave)
        repo.getError = nil; await origin.refresh()
        XCTAssertFalse(origin.isAccessDenied); XCTAssertEqual(origin.proformas.count, 1)
        concealed(sibling); XCTAssertFalse(draft.hasCurrentAccess)
        let reopened = form(repo, scope: origin.accessScope); XCTAssertTrue(reopened.hasCurrentAccess)
    }
    func testEveryDetailDenialClearsFilesReasonsAndCapabilities() async throws {
        for error in denials {
            let repo = try ProformaAccessRepository(); let model = detail(repo); await model.load(); await model.downloadDocument()
            XCTAssertNotNil(model.downloadedDocument); model.rejectionReason = "Privado"; model.revisionReason = "Privado"
            repo.getError = error; await model.load(); concealed(model); XCTAssertTrue(model.isAccessDenied)
            XCTAssertEqual(model.rejectionReason, ""); XCTAssertEqual(model.revisionReason, "")
            model.apply(repo.row); concealed(model)
            repo.getError = nil; await model.load(); XCTAssertEqual(model.proforma, repo.row); XCTAssertNil(model.downloadedDocument)
        }
    }
    func testOldDetailReadCannotClearNewDenialOrRevokeNewAuthorizedRead() async throws {
        for newDenied in [false, true] {
            let repo = try ProformaAccessRepository(); let model = detail(repo); let held = ProformaAccessHeld<BusinessProforma>()
            repo.getHandler = { try await held.value() }; let a = Task { await model.load() }
            await fulfillment(of: [held.entered], timeout: 3)
            repo.getHandler = nil; repo.getError = newDenied ? forbidden : nil; await model.load()
            if newDenied { held.resolve(repo.row) } else { held.fail(forbidden) }
            await a.value; XCTAssertEqual(model.isAccessDenied, newDenied)
            if newDenied { concealed(model) } else { XCTAssertEqual(model.proforma, repo.row) }
        }
    }
    func testDetailIdentityMismatchCannotPublishOrRecover() async throws {
        for row in [try ProformaAccessFixture.row(id: "other"), try ProformaAccessFixture.row(org: "other"), try ProformaAccessFixture.row(branch: "other"), try ProformaAccessFixture.row(activity: "other")] {
            let repo = try ProformaAccessRepository(); let model = detail(repo); repo.getError = forbidden; await model.load()
            repo.getError = nil; repo.row = row; await model.load(); concealed(model); XCTAssertTrue(model.isAccessDenied)
        }
    }
    func testEveryDownloadDenialPropagatesAndTransportDropsPreviousFile() async throws {
        for failure in denials + [offline] {
            let repo = try ProformaAccessRepository(); let model = detail(repo); await model.load(); await model.downloadDocument()
            XCTAssertNotNil(model.downloadedDocument); repo.downloadError = failure; await model.downloadDocument()
            XCTAssertNil(model.downloadedDocument)
            if BusinessReadAccessState.isDenial(failure) { concealed(model); XCTAssertTrue(model.isAccessDenied) }
            else { XCTAssertNotNil(model.proforma); XCTAssertFalse(model.isAccessDenied) }
        }
    }
    func testPendingDownloadCannotReappearAfterAnotherSurfaceDeniesAccess() async throws {
        let repo = try ProformaAccessRepository(); let origin = list(repo); await origin.refresh()
        let model = origin.makeDetailViewModel(for: repo.row); await model.load()
        let held = ProformaAccessHeld<BusinessProformaDownloadedDocument>(); repo.downloadHandler = { try await held.value() }
        let task = Task { await model.downloadDocument() }; await fulfillment(of: [held.entered], timeout: 3)
        repo.listError = forbidden; await origin.refresh(); held.resolve(ProformaAccessFixture.document()); await task.value
        concealed(model); XCTAssertTrue(model.isAccessDenied)
    }
    func testAllProformaActionsPropagateAllDenialTypes() async throws {
        for action in ["send", "accept", "reject", "expire", "revision"] { for error in denials {
            let repo = try ProformaAccessRepository(); repo.row = try ProformaAccessFixture.row(status: action == "send" ? .draft : .sent)
            let model = detail(repo); await model.load(); model.rejectionReason = "Razón"; model.revisionReason = "Razón"
            repo.actionErrors[action] = error
            switch action { case "send": await model.send(); case "accept": await model.accept(); case "reject": await model.reject(); case "expire": await model.expire(); default: await model.createRevision() }
            XCTAssertTrue(repo.calls.contains(action)); concealed(model); XCTAssertTrue(model.isAccessDenied)
        } }
    }
    func testWrongActionIdentityCannotReplaceAuthorizedProforma() async throws {
        let repo = try ProformaAccessRepository(); let model = detail(repo); await model.load(); let original = model.proforma
        repo.actionHandler = { _ in try ProformaAccessFixture.row(id: "other", status: .sent) }
        await model.send(); XCTAssertEqual(model.proforma, original); XCTAssertNotNil(model.errorMessage)
    }
    func testRevisionUsesNewIdentityForSubsequentRead() async throws {
        let repo = try ProformaAccessRepository(); repo.row = try ProformaAccessFixture.row(status: .sent)
        let model = detail(repo); await model.load(); model.revisionReason = "Revisar"
        repo.actionHandler = { _ in try ProformaAccessFixture.row(id: "pf_revision") }
        await model.createRevision(); XCTAssertEqual(model.proformaId, "pf_revision"); XCTAssertEqual(model.proforma?.id, "pf_revision")
        repo.row = try ProformaAccessFixture.row(id: "pf_revision"); await model.load(); XCTAssertEqual(repo.getIDs.last, "pf_revision")
    }
    func testRefreshRetiresPendingMutationAndPreventsItsLateDenial() async throws {
        let repo = try ProformaAccessRepository(); let model = detail(repo); await model.load()
        let held = ProformaAccessHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await model.send() }; await fulfillment(of: [held.entered], timeout: 3)
        await model.load(); held.fail(forbidden); await task.value
        XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.proforma, repo.row); XCTAssertFalse(model.isMutating)
    }
    func testEachChainDenialStopsFollowingActionsAndConversionVerification() async throws {
        for stage in ["send", "accept", "convert", "verify"] {
            let repo = try ProformaAccessRepository(); let model = detail(repo); await model.load()
            if stage == "verify" { repo.getError = forbidden } else { repo.actionErrors[stage] = forbidden }
            let result = await model.acceptAndConvertToSale(); XCTAssertNil(result); concealed(model)
            let writes = repo.calls.filter { ["send", "accept", "convert"].contains($0) }
            switch stage { case "send": XCTAssertEqual(writes, ["send"]); case "accept": XCTAssertEqual(writes, ["send", "accept"]); default: XCTAssertEqual(writes, ["send", "accept", "convert"]) }
        }
    }
    func testHappyChainConfirmsReturnedSaleByAuthorizedRead() async throws {
        let repo = try ProformaAccessRepository(); let model = detail(repo); await model.load()
        let sale = await model.acceptAndConvertToSale()
        XCTAssertEqual(sale, "sale"); XCTAssertEqual(model.lastConvertedSaleId, "sale")
        XCTAssertEqual(repo.calls, ["get", "send", "accept", "convert", "get"]); XCTAssertFalse(model.isMutating)
    }
    func testConcurrentChainAndActionsCannotStartDuplicateWrites() async throws {
        let repo = try ProformaAccessRepository(); let model = detail(repo); await model.load()
        let held = ProformaAccessHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await model.acceptAndConvertToSale() }; await fulfillment(of: [held.entered], timeout: 3)
        let second = await model.acceptAndConvertToSale(); await model.send(); await model.downloadDocument()
        XCTAssertNil(second); XCTAssertEqual(repo.calls, ["get", "send"])
        repo.actionHandler = nil; held.resolve(try ProformaAccessFixture.row(status: .sent))
        let first = await task.value; XCTAssertEqual(first, "sale"); XCTAssertEqual(repo.calls.filter { $0 == "send" }.count, 1)
    }
    func testRefreshDuringChainPreventsAcceptAndConvertFromOldFlow() async throws {
        let repo = try ProformaAccessRepository(); let model = detail(repo); await model.load()
        let held = ProformaAccessHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await model.acceptAndConvertToSale() }; await fulfillment(of: [held.entered], timeout: 3)
        await model.load(); held.resolve(try ProformaAccessFixture.row(status: .sent)); let result = await task.value
        XCTAssertNil(result); XCTAssertFalse(repo.calls.contains("accept")); XCTAssertFalse(repo.calls.contains("convert"))
    }
    func testEmbeddedConversionCannotBypassDeniedVerification() async throws {
        let repo = try ProformaAccessRepository(); repo.row = try ProformaAccessFixture.row(status: .accepted)
        repo.conversion = try ProformaAccessFixture.conversion(embedded: true)
        let model = detail(repo); await model.load(); repo.getError = forbidden
        let result = await model.convertToSale(); XCTAssertNil(result); concealed(model); XCTAssertEqual(repo.getIDs.count, 2)
    }
    func testInvalidConversionAndMismatchedSaleAreNeverForwarded() async throws {
        for kind in ["empty", "forbidden", "mismatch"] {
            let repo = try ProformaAccessRepository(); repo.row = try ProformaAccessFixture.row(status: .accepted)
            let model = detail(repo); await model.load()
            repo.conversion = try ProformaAccessFixture.conversion(saleId: kind == "empty" ? "" : "sale", forbidden: kind == "forbidden")
            if kind == "mismatch" { repo.getHandler = { try ProformaAccessFixture.row(status: .converted, saleId: "other_sale") } }
            let result = await model.convertToSale(); XCTAssertNil(result); XCTAssertNil(model.lastConvertedSaleId); XCTAssertNotNil(model.errorMessage)
        }
    }
    func testConflictRecoveryReadCanRevokeConversionAndSharing() async throws {
        for action in ["send", "convert"] {
            let repo = try ProformaAccessRepository(); repo.row = try ProformaAccessFixture.row(status: action == "send" ? .draft : .accepted)
            let model = detail(repo); await model.load()
            repo.actionErrors[action] = .server(statusCode: 409, code: nil, message: "Conflicto", requestId: nil); repo.getError = forbidden
            if action == "send" { await model.send() } else { _ = await model.convertToSale() }
            concealed(model); XCTAssertTrue(model.isAccessDenied); XCTAssertEqual(repo.getIDs.count, 2)
        }
    }
    func testCancelledDetailAndDownloadCannotPublishSuccessOrDenial() async throws {
        for download in [false, true] { for failure in [nil, forbidden] as [APIError?] {
            let repo = try ProformaAccessRepository(); let model = detail(repo); await model.load()
            if download {
                let held = ProformaAccessHeld<BusinessProformaDownloadedDocument>(); repo.downloadHandler = { try await held.value() }
                let task = Task { await model.downloadDocument() }; await fulfillment(of: [held.entered], timeout: 3); task.cancel()
                if let failure { held.fail(failure) } else { held.resolve(ProformaAccessFixture.document()) }; await task.value
                XCTAssertNil(model.downloadedDocument)
            } else {
                let held = ProformaAccessHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
                let task = Task { await model.load() }; await fulfillment(of: [held.entered], timeout: 3); task.cancel()
                if let failure { held.fail(failure) } else { held.resolve(repo.row) }; await task.value
                concealed(model)
            }
            XCTAssertFalse(model.isAccessDenied); XCTAssertFalse(model.isLoading || model.isMutating)
        } }
    }
    func testEditFormRequiresFreshDraftAndUsesItsCurrentFields() async throws {
        let repo = try ProformaAccessRepository(); let model = form(repo, edit: true)
        XCTAssertFalse(model.canSave || model.hasCurrentAccess)
        repo.row = try ProformaAccessFixture.row(notes: "Servidor actual")
        await model.authorizeIfNeeded(); XCTAssertTrue(model.hasCurrentAccess); XCTAssertEqual(model.notes, "Servidor actual"); XCTAssertTrue(model.canSave)
    }
    func testInvalidEditReadCannotEnableSaving() async throws {
        for row in [try ProformaAccessFixture.row(id: "other"), try ProformaAccessFixture.row(org: "other"), try ProformaAccessFixture.row(status: .sent)] {
            let repo = try ProformaAccessRepository(); let model = form(repo, edit: true); repo.row = row
            await model.authorizeIfNeeded(); XCTAssertFalse(model.canSave); let result = await model.save()
            XCTAssertNil(result); XCTAssertFalse(repo.calls.contains("update"))
        }
    }
    func testCreateAndUpdateDenialsClearVisibleDraftAndSharedAccess() async throws {
        for edit in [false, true] { for error in denials {
            let repo = try ProformaAccessRepository(); let model = form(repo, edit: edit)
            if edit { await model.authorizeIfNeeded() }; fill(model, row: repo.row); XCTAssertTrue(model.canSave)
            repo.actionErrors[edit ? "update" : "create"] = error
            let result = await model.save(); XCTAssertNil(result); XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.canSave)
            XCTAssertTrue(model.lines.isEmpty); XCTAssertNil(model.selectedCustomer); XCTAssertEqual(model.notes, "")
        } }
    }
    func testLateSaveCannotReturnAfterProductLookupDeniesAccess() async throws {
        let repo = try ProformaAccessRepository(); let products = ProformaAccessProducts(); let model = form(repo, products: products); fill(model, row: repo.row)
        let held = ProformaAccessHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await model.save() }; await fulfillment(of: [held.entered], timeout: 3)
        products.listError = forbidden; await model.searchProducts(); held.resolve(repo.row); let result = await task.value
        XCTAssertNil(result); XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.canSave); XCTAssertFalse(model.isSaving)
    }
    func testLateProductResultsCannotReturnAfterSaveDeniesAccess() async throws {
        let repo = try ProformaAccessRepository(); let products = ProformaAccessProducts(); let model = form(repo, products: products); fill(model, row: repo.row)
        let held = ProformaAccessHeld<BusinessProductsResponse>(); products.listHandler = { try await held.value() }
        let task = Task { await model.searchProducts() }; await fulfillment(of: [held.entered], timeout: 3)
        repo.actionErrors["create"] = forbidden; _ = await model.save()
        held.resolve(.init(products: [.init(id: "product", name: "Producto")]))
        await task.value; XCTAssertTrue(model.productResults.isEmpty); XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.isSearchingProducts)
    }
    func testChangedProductQueryIgnoresOldDenialAndUsesCurrentSelection() async throws {
        let repo = try ProformaAccessRepository(); let products = ProformaAccessProducts(); let model = form(repo, products: products)
        let held = ProformaAccessHeld<BusinessProductsResponse>(); products.listHandler = { try await held.value() }
        let task = Task { await model.searchProducts() }; await fulfillment(of: [held.entered], timeout: 3)
        model.productSearch = "nuevo"; held.fail(forbidden); await task.value; XCTAssertFalse(model.isAccessDenied)
        products.listHandler = nil; products.items = [.init(id: "product", name: "Actual")]; await model.searchProducts()
        model.addProduct(.init(id: "product", name: "Obsoleto")); XCTAssertEqual(model.lines.first?.displayName, "Actual")
        model.productSearch = "otro"; model.addProduct(.init(id: "unlisted", name: "No consultado")); XCTAssertEqual(model.lines.count, 1)
    }
    func testPermissionsBlockListDetailAndFormOperations() async throws {
        let repo = try ProformaAccessRepository(); let products = ProformaAccessProducts()
        let origin = list(repo, permissions: []); await origin.refresh(); XCTAssertFalse(origin.canCreate)
        let child = detail(repo, permissions: []); await child.load(); await child.send(); concealed(child)
        let draft = form(repo, products: products, permissions: []); fill(draft, row: repo.row)
        await draft.searchProducts(); let result = await draft.save(); XCTAssertNil(result); XCTAssertTrue(repo.calls.isEmpty); XCTAssertEqual(products.listCalls, 0)
    }
    func testFinalConsumerStillCannotSaveOrConvertProforma() async throws {
        let repo = try ProformaAccessRepository(); let model = form(repo); fill(model, row: repo.row)
        model.selectCustomer(.init(id: "cus_final_consumer", displayName: "Consumidor final", identificationType: .finalConsumer, identificationNumber: "9999999999999"))
        XCTAssertFalse(model.canSave); let result = await model.save(); XCTAssertNil(result)
        repo.row = try ProformaAccessFixture.row(status: .accepted, customerId: "cus_final_consumer")
        let child = detail(repo); await child.load(); XCTAssertFalse(child.canConvertToSale || child.canAcceptAndConvertToSale)
    }
    func testDoubleSaveIsSingleFlightAndAuthorizedResultIsRetained() async throws {
        let repo = try ProformaAccessRepository(); let model = form(repo); fill(model, row: repo.row)
        let held = ProformaAccessHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await model.save() }; await fulfillment(of: [held.entered], timeout: 3)
        let second = await model.save(); XCTAssertNil(second); XCTAssertEqual(repo.calls, ["create"])
        held.resolve(repo.row); let first = await task.value; XCTAssertEqual(first, repo.row); XCTAssertFalse(model.isSaving)
    }
    func testMismatchedCreateAndUpdateResponsesAreNotAccepted() async throws {
        for edit in [false, true] {
            let repo = try ProformaAccessRepository(); let model = form(repo, edit: edit)
            if edit { await model.authorizeIfNeeded() }; fill(model, row: repo.row)
            repo.actionHandler = { _ in try ProformaAccessFixture.row(org: "other") }
            let result = await model.save(); XCTAssertNil(result); XCTAssertNotNil(model.errorMessage); XCTAssertFalse(model.isSaving)
        }
    }
    func testEditReadDenialCannotBeRecoveredByReusingOldForm() async throws {
        let repo = try ProformaAccessRepository(); let model = form(repo, edit: true)
        repo.getError = forbidden; await model.authorizeIfNeeded(); XCTAssertTrue(model.isAccessDenied)
        repo.getError = nil; let origin = detail(repo, scope: model.accessScope); await origin.load()
        await model.authorizeIfNeeded(); XCTAssertFalse(model.hasCurrentAccess); XCTAssertFalse(model.canSave)
        let reopened = form(repo, edit: true, scope: model.accessScope); await reopened.authorizeIfNeeded(); XCTAssertTrue(reopened.canSave)
    }
}

@MainActor
private enum ProformaAccessFixture {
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
private final class ProformaAccessHeld<Value> {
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
private final class ProformaAccessRepository: BusinessProformasRepository {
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
    init() throws {
        let initial = try ProformaAccessFixture.row(); row = initial; rows = [initial]; conversion = try ProformaAccessFixture.conversion()
    }
    private func action(_ name: String, status: BusinessProformaStatus) async throws -> BusinessProforma {
        calls.append(name)
        if let error = actionErrors[name] { throw error }
        if let actionHandler { return try await actionHandler(name) }
        row = try ProformaAccessFixture.row(status: status)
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
        calls.append("get"); getIDs.append(proformaId); if let getHandler { return try await getHandler() }; if let getError { throw getError }; return row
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
        row = try ProformaAccessFixture.row(status: .converted, saleId: conversion.saleId)
        return conversion
    }
    func downloadDocumentHtml(
        organizationId: String,
        proformaId: String
    ) async throws -> BusinessProformaDownloadedDocument {
        calls.append("download"); if let downloadHandler { return try await downloadHandler() }; if let downloadError { throw downloadError }; return ProformaAccessFixture.document()
    }
}

@MainActor
private final class ProformaAccessProducts: ProductsRepository {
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

