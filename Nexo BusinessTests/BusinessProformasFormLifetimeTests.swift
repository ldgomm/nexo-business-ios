import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessProformasFormLifetimeTests: XCTestCase {
    private var revisions: BusinessRevisions { .init(catalogRevision: "catalog", taxConfigurationRevision: "tax") }
    private let denied = APIError.server(statusCode: 403, code: nil, message: "Restringido", requestId: nil)
    private let offline = APIError.transport("Diagnóstico interno de transporte")

    private func seed(_ repo: ProformasFormRepository, products: ProformasFormProducts,
                      edit: Bool = false, permissions: Set<String> = ["*"],
                      scope: BusinessProformaAccessScope? = nil) -> BusinessProformaFormViewModel {
        BusinessProformaFormViewModel(mode: edit ? .edit(repo.row) : .create,
            organizationId: "org", branchId: "branch", activityId: "activity", revisions: revisions,
            effectivePermissions: permissions, proformasRepository: repo, productsRepository: products,
            accessScope: scope)
    }
    private func native(_ repo: ProformasFormRepository, products: ProformasFormProducts,
                        edit: Bool = false, permissions: Set<String> = ["*"],
                        scope: BusinessProformaAccessScope? = nil) -> BusinessProformaFormViewModel {
        seed(repo, products: products, edit: edit, permissions: permissions, scope: scope).makeNativeFormModel()
    }
    private func parent(_ repo: ProformasFormRepository) -> BusinessProformasViewModel {
        BusinessProformasViewModel(organizationId: "org", branchId: "branch", activityId: "activity",
            revisions: revisions, effectivePermissions: ["*"], repository: repo).makeNativeProformasModel()
    }
    private func customer(_ id: String = "customer") -> BusinessCustomer {
        .init(id: id, displayName: "Cliente", identificationType: .cedula, identificationNumber: "test")
    }
    private func product(_ id: String = "product", price: String = "12.00") -> BusinessProduct {
        .init(id: id, name: "Producto", status: "active", price: .init(amount: price, currency: "USD"))
    }
    private func fill(_ model: BusinessProformaFormViewModel, from repo: ProformasFormRepository) {
        model.selectCustomer(customer()); model.lines = repo.row.lines.map(BusinessProformaLineDraft.init(line:))
        model.notes = "Antes"; model.validUntil = "2026-10-01"
    }
    private func concealed(_ model: BusinessProformaFormViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(model.hasCurrentAccess, file: file, line: line)
        XCTAssertFalse(model.canSave, file: file, line: line)
        XCTAssertTrue(model.lines.isEmpty, file: file, line: line)
        XCTAssertTrue(model.productResults.isEmpty, file: file, line: line)
        XCTAssertNil(model.selectedCustomer, file: file, line: line)
        XCTAssertEqual(model.manualCustomerName, "", file: file, line: line)
        XCTAssertEqual(model.notes, "", file: file, line: line)
        XCTAssertEqual(model.validUntil, "", file: file, line: line)
        XCTAssertNil(model.visibleInfoMessage, file: file, line: line)
    }

    func testNativeCreateCopyDoesNotInheritDraftProductsOrMessages() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); products.items = [product()]
        let original = seed(repo, products: products); fill(original, from: repo); await original.searchProducts()
        original.errorMessage = "Anterior"; original.infoMessage = "Anterior"
        let model = original.makeNativeFormModel(); concealed(model); XCTAssertNil(model.visibleErrorMessage)
        await model.resume(); XCTAssertTrue(model.hasCurrentAccess); XCTAssertTrue(model.lines.isEmpty)
        XCTAssertEqual(products.listCalls, 1); XCTAssertTrue(repo.calls.isEmpty)
    }
    func testNativeEditCopyRequiresItsOwnGetAndUsesCurrentDraft() async throws {
        let repo = try ProformasFormRepository(); let original = seed(repo, products: ProformasFormProducts(), edit: true)
        let model = original.makeNativeFormModel(); concealed(model)
        repo.row = try ProformasFormFixture.row(notes: "Lectura propia", customerId: "current-customer")
        await model.resume(); XCTAssertEqual(repo.getIDs, ["pf"]); XCTAssertEqual(repo.getOrganizations, ["org"])
        XCTAssertEqual(model.notes, "Lectura propia"); XCTAssertTrue(model.canSave)
        let result = await model.save(); XCTAssertNotNil(result)
        XCTAssertEqual(repo.updateRequests.first?.customerId, "current-customer")
    }
    func testInactiveFormCannotReadSearchOrSave() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts()
        let model = native(repo, products: products, edit: true)
        await model.authorizeIfNeeded(); await model.searchProducts(); let saved = await model.save()
        concealed(model); XCTAssertNil(saved); XCTAssertTrue(repo.calls.isEmpty); XCTAssertEqual(products.listCalls, 0)
    }
    func testBlankContextOrRevisionPreventsAuthorization() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts()
        for fields in [[" ","branch","activity","catalog","tax"], ["org"," ","activity","catalog","tax"],
                       ["org","branch"," ","catalog","tax"], ["org","branch","activity"," ","tax"],
                       ["org","branch","activity","catalog"," "]] {
            let model = BusinessProformaFormViewModel(mode: .create, organizationId: fields[0], branchId: fields[1],
                activityId: fields[2], revisions: .init(catalogRevision: fields[3], taxConfigurationRevision: fields[4]),
                effectivePermissions: ["*"], proformasRepository: repo, productsRepository: products).makeNativeFormModel()
            await model.resume(); concealed(model); XCTAssertFalse(model.contextIsCurrent)
        }
        XCTAssertTrue(repo.calls.isEmpty)
    }
    func testInvalidEditEntryCannotStartGet() async throws {
        let repo = try ProformasFormRepository()
        for row in [try ProformasFormFixture.row(id: " "), try ProformasFormFixture.row(org: "other"),
                    try ProformasFormFixture.row(branch: "other"), try ProformasFormFixture.row(activity: "other")] {
            repo.row = row; let model = native(repo, products: ProformasFormProducts(), edit: true)
            await model.resume(); concealed(model); XCTAssertFalse(model.contextIsCurrent)
        }
        XCTAssertTrue(repo.calls.isEmpty)
    }
    func testMissingWritePermissionBlocksCreateAndEdit() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts()
        for edit in [false, true] {
            let model = native(repo, products: products, edit: edit, permissions: ["proformas.view"])
            await model.resume(); await model.searchProducts(); let result = await model.save()
            concealed(model); XCTAssertNil(result); XCTAssertFalse(model.canWrite)
        }
        XCTAssertTrue(repo.calls.isEmpty); XCTAssertEqual(products.listCalls, 0)
    }
    func testCurrentCreationEntryAuthorizesEmptyFormWithoutFakeGet() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); let generation = model.accessGeneration; await model.resume()
        XCTAssertTrue(model.hasCurrentAccess); XCTAssertTrue(model.canEditFields); XCTAssertFalse(model.canSave)
        XCTAssertEqual(model.accessGeneration, generation); XCTAssertTrue(repo.calls.isEmpty)
        XCTAssertFalse(model.terms.isEmpty); XCTAssertTrue(model.lines.isEmpty)
    }
    func testConcurrentEditResumeCoalescesRequest() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts(), edit: true)
        let held = ProformasFormHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        await model.resume(); XCTAssertEqual(repo.getIDs, ["pf"])
        held.resolve(repo.row); await task.value; XCTAssertTrue(model.hasCurrentAccess); XCTAssertFalse(model.isAuthorizing)
    }
    func testWrongEditReceiptIdentityScopeOrStatusCannotPublish() async throws {
        for response in [try ProformasFormFixture.row(id: "other"), try ProformasFormFixture.row(org: "other"),
                         try ProformasFormFixture.row(branch: "other"), try ProformasFormFixture.row(activity: "other"),
                         try ProformasFormFixture.row(status: .sent)] {
            let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts(), edit: true)
            repo.row = response; await model.resume(); concealed(model); XCTAssertNotNil(model.visibleErrorMessage)
        }
    }
    func testSuspendConcealsDraftProductsMessagesAndPicker() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); products.items = [product()]
        let model = native(repo, products: products); await model.resume(); fill(model, from: repo); await model.searchProducts()
        let lease = try XCTUnwrap(model.beginCustomerPicker()); let generation = model.accessGeneration
        model.errorMessage = "Privado"; model.infoMessage = "Privado"; model.suspend()
        concealed(model); XCTAssertNil(model.visibleErrorMessage); XCTAssertFalse(model.canUseCustomerPicker(lease))
        XCTAssertFalse(model.canUseSnapshot(generation: generation)); XCTAssertNil(model.beginCustomerPicker())
    }
    func testCreateResumeAfterSuspendStartsEmptyDraft() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); fill(model, from: repo); model.suspend(); await model.resume()
        XCTAssertTrue(model.hasCurrentAccess); XCTAssertTrue(model.lines.isEmpty); XCTAssertNil(model.selectedCustomer)
        XCTAssertEqual(model.notes, ""); XCTAssertTrue(repo.calls.isEmpty)
    }
    func testEditResumeAfterSuspendRequiresNewGet() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts(), edit: true)
        await model.resume(); model.notes = "Sin guardar"; model.suspend()
        repo.row = try ProformasFormFixture.row(notes: "Estado servidor"); await model.resume()
        XCTAssertEqual(repo.getIDs, ["pf", "pf"]); XCTAssertEqual(model.notes, "Estado servidor")
    }
    func testLateEditSuccessAfterSuspendCannotPublish() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts(), edit: true)
        let held = ProformasFormHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        model.suspend(); held.resolve(repo.row); await task.value; concealed(model); XCTAssertFalse(model.isAuthorizing)
    }
    func testLateEditDenialAfterSuspendCannotRevokeParent() async throws {
        let repo = try ProformasFormRepository(); var denials = 0
        let scope = BusinessProformaAccessScope(onDenied: { denials += 1 })
        let model = native(repo, products: ProformasFormProducts(), edit: true, scope: scope)
        let held = ProformasFormHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
        let task = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 3)
        model.suspend(); held.fail(denied); await task.value
        concealed(model); XCTAssertEqual(denials, 0); XCTAssertFalse(scope.isDenied)
    }
    func testOldEditCompletionCannotClearNewRequest() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts(), edit: true)
        let old = ProformasFormHeld<BusinessProforma>(); repo.getHandler = { try await old.value() }
        let first = Task { await model.resume() }; await fulfillment(of: [old.entered], timeout: 3)
        model.suspend(); let current = ProformasFormHeld<BusinessProforma>(); repo.getHandler = { try await current.value() }
        let second = Task { await model.resume() }; await fulfillment(of: [current.entered], timeout: 3)
        old.resolve(repo.row); await first.value; XCTAssertTrue(model.isAuthorizing); concealed(model)
        current.resolve(try ProformasFormFixture.row(notes: "Actual")); await second.value
        XCTAssertFalse(model.isAuthorizing); XCTAssertEqual(model.notes, "Actual"); XCTAssertEqual(repo.getIDs.count, 2)
    }
    func testCancelledEditTaskCannotPublishOrDeny() async throws {
        for fail in [false, true] {
            let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts(), edit: true)
            let held = ProformasFormHeld<BusinessProforma>(); repo.getHandler = { try await held.value() }
            let task = Task { await model.resume() }; await fulfillment(of: [held.entered], timeout: 3); task.cancel()
            if fail { held.fail(denied) } else { held.resolve(repo.row) }
            await task.value; concealed(model); XCTAssertFalse(model.isAccessDenied); XCTAssertFalse(model.isAuthorizing)
        }
    }
    func testInvalidatedFormCannotResumeAfterContextReturns() async throws {
        let repo = try ProformasFormRepository(); var current = true
        let model = native(repo, products: ProformasFormProducts(), scope: .init(isContextCurrent: { current }))
        await model.resume(); current = false; XCTAssertFalse(model.hasCurrentAccess)
        model.invalidateContext(); current = true; await model.resume(); concealed(model); XCTAssertFalse(model.contextIsCurrent)
    }
    func testProductQueryUsesExactScopeRevisionAndLimits() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); products.items = [product()]
        let model = native(repo, products: products); await model.resume(); model.productSearch = "  Texto  "
        await model.searchProducts(); XCTAssertEqual(products.queries, [["org", "branch", "activity", "catalog", "Texto", "active", "30"]])
        XCTAssertTrue(model.hasCurrentProductRead); XCTAssertEqual(model.productResults, products.items)
    }
    func testEmptyProductResponseIsCurrentRead() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); XCTAssertFalse(model.hasCurrentProductRead); await model.searchProducts()
        XCTAssertTrue(model.hasCurrentProductRead); XCTAssertTrue(model.productResults.isEmpty)
    }
    func testQueryChangeImmediatelyRetiresRowsAndOldSelection() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); let row = product(); products.items = [row]
        let model = native(repo, products: products); await model.resume(); await model.searchProducts()
        model.productSearch = "nueva"; XCTAssertTrue(model.productResults.isEmpty); XCTAssertFalse(model.hasCurrentProductRead)
        model.addProduct(row); XCTAssertTrue(model.lines.isEmpty)
    }
    func testOldProductSuccessCannotClearReplacementRequest() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); let model = native(repo, products: products)
        await model.resume(); let old = ProformasFormHeld<BusinessProductsResponse>(); products.listHandler = { try await old.value() }
        let first = Task { await model.searchProducts() }; await fulfillment(of: [old.entered], timeout: 3)
        model.productSearch = "otra"; let current = ProformasFormHeld<BusinessProductsResponse>(); products.listHandler = { try await current.value() }
        let second = Task { await model.searchProducts() }; await fulfillment(of: [current.entered], timeout: 3)
        old.resolve(.init(products: [product("old")])); await first.value
        XCTAssertTrue(model.isSearchingProducts); XCTAssertTrue(model.productResults.isEmpty)
        let row = product("new"); current.resolve(.init(products: [row])); await second.value
        XCTAssertEqual(model.productResults, [row]); XCTAssertTrue(model.hasCurrentProductRead)
    }
    func testOldProductDenialDoesNotRevokeCurrentForm() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); let model = native(repo, products: products)
        await model.resume(); let old = ProformasFormHeld<BusinessProductsResponse>(); products.listHandler = { try await old.value() }
        let task = Task { await model.searchProducts() }; await fulfillment(of: [old.entered], timeout: 3)
        model.productSearch = "otra"; products.listHandler = nil; products.items = [product("new")]; await model.searchProducts()
        old.fail(denied); await task.value; XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.productResults, products.items)
    }
    func testMalformedProductIdentifiersLimitOrRevisionCannotPublish() async throws {
        let responses: [BusinessProductsResponse] = [.init(products: [product(" ")]),
            .init(products: [product(), product()]), .init(products: (0..<31).map { product("p\($0)") }),
            .init(products: [product()], catalogRevision: "other")]
        for response in responses {
            let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); products.listHandler = { response }
            let model = native(repo, products: products); await model.resume(); await model.searchProducts()
            XCTAssertTrue(model.productResults.isEmpty); XCTAssertFalse(model.hasCurrentProductRead)
            XCTAssertNotNil(model.visibleErrorMessage); XCTAssertTrue(model.hasCurrentAccess)
        }
    }
    func testOptionalProductRevisionAllowsAbsentOrExactValue() async throws {
        let values: [String?] = [nil, "catalog"]
        for revision in values {
            let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); let row = product()
            products.listHandler = { .init(products: [row], catalogRevision: revision) }
            let model = native(repo, products: products); await model.resume(); await model.searchProducts()
            XCTAssertEqual(model.productResults, [row]); XCTAssertTrue(model.hasCurrentProductRead)
        }
    }
    func testSameProductIdWithStalePriceCannotAddCurrentRow() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); let current = product(price: "15.00")
        products.items = [current]; let model = native(repo, products: products); await model.resume(); await model.searchProducts()
        model.addProduct(product(price: "12.00")); XCTAssertTrue(model.lines.isEmpty)
        model.addProduct(current); XCTAssertEqual(model.lines.count, 1); XCTAssertEqual(model.lines.first?.unitPrice, "15.00")
    }
    func testProductTransportFailureConcealsOldRowsAndInternalDiagnostic() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); products.items = [product()]
        let model = native(repo, products: products); await model.resume(); await model.searchProducts()
        products.listError = offline; await model.searchProducts()
        XCTAssertTrue(model.productResults.isEmpty); XCTAssertFalse(model.hasCurrentProductRead); XCTAssertTrue(model.hasCurrentAccess)
        XCTAssertNotNil(model.visibleErrorMessage); XCTAssertFalse(model.visibleErrorMessage?.contains("Diagnóstico interno") == true)
    }
    func testCurrentProductDenialConcealsDraftAndPropagatesOnce() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); var denials = 0
        let scope = BusinessProformaAccessScope(onDenied: { denials += 1 })
        let model = native(repo, products: products, scope: scope); await model.resume(); fill(model, from: repo)
        products.listError = denied; await model.searchProducts(); await model.searchProducts()
        concealed(model); XCTAssertTrue(scope.isDenied); XCTAssertEqual(denials, 1); XCTAssertEqual(products.listCalls, 1)
    }
    func testCancelledProductResponseCannotPublish() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); let model = native(repo, products: products)
        await model.resume(); let held = ProformasFormHeld<BusinessProductsResponse>(); products.listHandler = { try await held.value() }
        let task = Task { await model.searchProducts() }; await fulfillment(of: [held.entered], timeout: 3)
        task.cancel(); held.resolve(.init(products: [product()])); await task.value
        XCTAssertTrue(model.productResults.isEmpty); XCTAssertFalse(model.isSearchingProducts); XCTAssertFalse(model.hasCurrentProductRead)
    }
    func testProductResponseAfterSuspendCannotRestoreRows() async throws {
        let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); let model = native(repo, products: products)
        await model.resume(); let held = ProformasFormHeld<BusinessProductsResponse>(); products.listHandler = { try await held.value() }
        let task = Task { await model.searchProducts() }; await fulfillment(of: [held.entered], timeout: 3)
        model.suspend(); held.resolve(.init(products: [product()])); await task.value; concealed(model)
    }
    func testCreationFactoryRequiresCurrentListRead() async throws {
        let repo = try ProformasFormRepository(); let list = parent(repo); let products = ProformasFormProducts()
        XCTAssertNil(list.makeCreationFormModel(productsRepository: products)); await list.resume()
        let seed = try XCTUnwrap(list.makeCreationFormModel(productsRepository: products)); let model = seed.makeNativeFormModel()
        await model.resume(); XCTAssertTrue(model.hasCurrentAccess); XCTAssertEqual(repo.calls, ["list"])
        list.suspend(); XCTAssertFalse(model.hasCurrentAccess); XCTAssertNil(list.makeCreationFormModel(productsRepository: products))
    }
    func testOldCreationScopeCannotDenyRenewedList() async throws {
        let repo = try ProformasFormRepository(); let list = parent(repo); let products = ProformasFormProducts()
        await list.resume(); let seed = try XCTUnwrap(list.makeCreationFormModel(productsRepository: products))
        let model = seed.makeNativeFormModel(); await model.resume(); await list.refresh()
        seed.accessScope.deny(); XCTAssertTrue(list.hasAuthorizedRead); XCTAssertFalse(list.isAccessDenied)
        XCTAssertFalse(model.hasCurrentAccess); await model.resume(); concealed(model)
    }
    func testCurrentCreationDenialRevokesItsList() async throws {
        let repo = try ProformasFormRepository(); let list = parent(repo); let products = ProformasFormProducts()
        await list.resume(); let seed = try XCTUnwrap(list.makeCreationFormModel(productsRepository: products))
        let model = seed.makeNativeFormModel(); await model.resume(); products.listError = denied; await model.searchProducts()
        XCTAssertTrue(list.isAccessDenied); XCTAssertFalse(list.hasAuthorizedRead); concealed(model)
    }
    func testEditParentRetirementRevokesFormWithoutNewGet() async throws {
        let repo = try ProformasFormRepository(); let list = parent(repo); await list.resume()
        let detailSeed = try XCTUnwrap(list.detailFromCurrentRead(for: repo.row)); let detail = detailSeed.makeNativeDetailModel()
        await detail.resume(); let formSeed = try XCTUnwrap(detail.makeEditFormModel(productsRepository: ProformasFormProducts()))
        let model = formSeed.makeNativeFormModel(); await model.resume(); XCTAssertTrue(model.hasCurrentAccess)
        detail.suspend(); XCTAssertFalse(model.hasCurrentAccess); await model.resume(); concealed(model)
        XCTAssertEqual(repo.getIDs.count, 2)
    }
    func testPickerLeaseIsSingleUseAndBlocksSaveWhilePresented() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); fill(model, from: repo); let lease = try XCTUnwrap(model.beginCustomerPicker())
        XCTAssertNil(model.beginCustomerPicker()); XCTAssertFalse(model.canSave)
        XCTAssertTrue(model.takeCustomerSelection(customer("new"), lease: lease)); XCTAssertTrue(model.canSave)
        XCTAssertFalse(model.takeCustomerSelection(customer("late"), lease: lease)); XCTAssertEqual(model.selectedCustomer?.id, "new")
    }
    func testReopenedPickerRejectsOldSelectionDenialAndClose() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); let old = try XCTUnwrap(model.beginCustomerPicker()); model.closeCustomerPicker(old)
        let current = try XCTUnwrap(model.beginCustomerPicker()); XCTAssertNotEqual(old.id, current.id)
        XCTAssertEqual(old.generation, current.generation); model.closeCustomerPicker(old)
        XCTAssertTrue(model.canUseCustomerPicker(current)); XCTAssertFalse(model.takeCustomerSelection(customer(), lease: old))
        model.receiveCustomerPickerDenial(denied, lease: old); XCTAssertFalse(model.isAccessDenied)
        XCTAssertTrue(model.takeCustomerSelection(customer(), lease: current))
    }
    func testPickerRejectsBlankIdAndFinalConsumer() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); let lease = try XCTUnwrap(model.beginCustomerPicker())
        XCTAssertFalse(model.takeCustomerSelection(customer(" "), lease: lease))
        XCTAssertFalse(model.takeCustomerSelection(customer("cus_final_consumer"), lease: lease))
        XCTAssertNil(model.selectedCustomer); XCTAssertTrue(model.canUseCustomerPicker(lease))
    }
    func testCurrentPickerDenialConcealsDraftAndRetiresLease() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); fill(model, from: repo); let lease = try XCTUnwrap(model.beginCustomerPicker())
        model.receiveCustomerPickerDenial(denied, lease: lease); concealed(model); XCTAssertTrue(model.isAccessDenied)
        XCTAssertFalse(model.takeCustomerSelection(customer(), lease: lease))
    }
    func testRetiredPickerCannotSelectOrDenyResumedForm() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); let lease = try XCTUnwrap(model.beginCustomerPicker()); model.suspend(); await model.resume()
        XCTAssertFalse(model.takeCustomerSelection(customer(), lease: lease)); model.receiveCustomerPickerDenial(denied, lease: lease)
        XCTAssertTrue(model.hasCurrentAccess); XCTAssertFalse(model.isAccessDenied)
    }
    func testPendingCreateFreezesPayloadAndAllowsOnlyOneWrite() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); fill(model, from: repo)
        let held = ProformasFormHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await model.save() }; await fulfillment(of: [held.entered], timeout: 3)
        XCTAssertTrue(model.isWritePending); XCTAssertFalse(model.canEditFields); XCTAssertNil(model.beginCustomerPicker())
        model.notes = "Después"; model.selectCustomer(customer("other")); model.removeLine(try XCTUnwrap(model.lines.first))
        let duplicate = await model.save(); XCTAssertNil(duplicate); XCTAssertEqual(model.lines.count, 1)
        let request = try XCTUnwrap(repo.createRequests.first)
        XCTAssertEqual(request.notes, "Antes"); XCTAssertEqual(request.customerId, "customer"); XCTAssertEqual(request.validUntil, "2026-10-01")
        XCTAssertEqual(request.branchId, "branch"); XCTAssertEqual(request.activityId, "activity"); XCTAssertEqual(request.lines.count, 1)
        XCTAssertEqual(repo.writeOrganizations, ["org"]); XCTAssertEqual(repo.writeRevisions, [revisions])
        XCTAssertEqual(repo.writeKeys.count, 1); XCTAssertFalse(repo.writeKeys[0].rawValue.isEmpty)
        held.resolve(repo.row); let result = await task.value; XCTAssertNotNil(result); XCTAssertFalse(model.isWritePending)
        XCTAssertEqual(repo.calls.filter { $0 == "create" }.count, 1)
    }
    func testSuspendRetainsPhysicalWriteLockAndDiscardsLateSuccess() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); fill(model, from: repo); let held = ProformasFormHeld<BusinessProforma>()
        repo.actionHandler = { _ in try await held.value() }; let task = Task { await model.save() }
        await fulfillment(of: [held.entered], timeout: 3); model.suspend(); await model.resume()
        XCTAssertTrue(model.isWritePending); XCTAssertTrue(model.isSaving); XCTAssertTrue(model.hasUnconfirmedSave)
        concealed(model); let duplicate = await model.save(); XCTAssertNil(duplicate)
        held.resolve(repo.row); let result = await task.value; XCTAssertNil(result)
        XCTAssertFalse(model.isWritePending); XCTAssertFalse(model.isSaving); XCTAssertTrue(model.hasUnconfirmedSave)
        await model.resume(); await model.authorizeIfNeeded(); concealed(model); XCTAssertEqual(repo.calls, ["create"])
    }
    func testLateWriteDenialAfterSuspendDoesNotRevokeParent() async throws {
        let repo = try ProformasFormRepository(); var denials = 0
        let model = native(repo, products: ProformasFormProducts(), scope: .init(onDenied: { denials += 1 }))
        await model.resume(); fill(model, from: repo); let held = ProformasFormHeld<BusinessProforma>()
        repo.actionHandler = { _ in try await held.value() }; let task = Task { await model.save() }
        await fulfillment(of: [held.entered], timeout: 3); model.suspend(); held.fail(denied)
        let result = await task.value; XCTAssertNil(result); XCTAssertEqual(denials, 0); XCTAssertFalse(model.isAccessDenied)
        XCTAssertTrue(model.hasUnconfirmedSave); XCTAssertFalse(model.isWritePending)
    }
    func testCancelledWriteCannotPublishOrDenyAndKeepsUncertainty() async throws {
        for fail in [false, true] {
            let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
            await model.resume(); fill(model, from: repo); let held = ProformasFormHeld<BusinessProforma>()
            repo.actionHandler = { _ in try await held.value() }; let task = Task { await model.save() }
            await fulfillment(of: [held.entered], timeout: 3); task.cancel()
            if fail { held.fail(denied) } else { held.resolve(repo.row) }
            let result = await task.value; XCTAssertNil(result); concealed(model)
            XCTAssertTrue(model.hasUnconfirmedSave); XCTAssertFalse(model.isWritePending); XCTAssertFalse(model.isAccessDenied)
        }
    }
    func testTransportFailureCannotBeClearedIntoAnotherPost() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); fill(model, from: repo); repo.actionErrors["create"] = offline
        let result = await model.save(); XCTAssertNil(result); XCTAssertTrue(model.hasUnconfirmedSave); XCTAssertFalse(model.canSave)
        XCTAssertFalse(model.visibleErrorMessage?.contains("Diagnóstico interno") == true)
        await model.authorizeIfNeeded(); await model.resume(); let retry = await model.save(); XCTAssertNil(retry)
        model.concealDraft(); await model.resume(); XCTAssertTrue(model.hasUnconfirmedSave); concealed(model)
        XCTAssertEqual(repo.calls, ["create"])
    }
    func testInvalidCreateReceiptLeavesSaveUnconfirmed() async throws {
        for response in [try ProformasFormFixture.row(id: " "), try ProformasFormFixture.row(org: "other"),
                         try ProformasFormFixture.row(branch: "other"), try ProformasFormFixture.row(activity: "other")] {
            let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
            await model.resume(); fill(model, from: repo); repo.actionHandler = { _ in response }
            let result = await model.save(); XCTAssertNil(result); XCTAssertTrue(model.hasUnconfirmedSave)
            XCTAssertFalse(model.hasCompletedSave); XCTAssertFalse(model.canSave); XCTAssertFalse(model.isWritePending)
        }
    }
    func testInvalidUpdateIdentityCannotPublishOrRepeat() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts(), edit: true)
        await model.resume(); let response = try ProformasFormFixture.row(id: "other"); repo.actionHandler = { _ in response }
        let result = await model.save(); XCTAssertNil(result); XCTAssertTrue(model.hasUnconfirmedSave)
        await model.resume(); let repeated = await model.save(); XCTAssertNil(repeated)
        XCTAssertEqual(repo.updateIDs, ["pf"]); XCTAssertEqual(repo.getIDs, ["pf"])
    }
    func testValidCreateCanReturnOnlyExactReceiptInItsGeneration() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); fill(model, from: repo); let generation = model.accessGeneration
        let saved = await model.save(); let result = try XCTUnwrap(saved)
        XCTAssertTrue(model.hasCompletedSave); XCTAssertFalse(model.hasUnconfirmedSave); XCTAssertFalse(model.canSave)
        XCTAssertTrue(model.canDeliverSaved(result, generation: generation))
        XCTAssertFalse(model.canDeliverSaved(try ProformasFormFixture.row(notes: "Other receipt"), generation: generation))
        XCTAssertFalse(model.canDeliverSaved(result, generation: generation &+ 1))
        let repeatSave = await model.save(); XCTAssertNil(repeatSave); XCTAssertEqual(repo.calls, ["create"])
        model.suspend(); await model.resume(); XCTAssertFalse(model.canDeliverSaved(result, generation: generation)); XCTAssertFalse(model.canSave)
    }
    func testValidUpdateFreezesCurrentReadCustomerAndReturnsOnce() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts(), edit: true)
        await model.resume(); model.notes = "Edición"; let generation = model.accessGeneration
        let saved = await model.save(); let result = try XCTUnwrap(saved)
        XCTAssertEqual(repo.updateIDs, ["pf"]); XCTAssertEqual(repo.updateRequests.first?.notes, "Edición")
        XCTAssertEqual(repo.updateRequests.first?.customerId, "customer"); XCTAssertTrue(model.canDeliverSaved(result, generation: generation))
        await model.resume(); let duplicate = await model.save(); XCTAssertNil(duplicate); XCTAssertEqual(repo.updateIDs.count, 1)
    }
    func testProductReplyDuringSaveCannotRepopulateOrDeny() async throws {
        for fail in [false, true] {
            let repo = try ProformasFormRepository(); let products = ProformasFormProducts(); let model = native(repo, products: products)
            await model.resume(); fill(model, from: repo); let read = ProformasFormHeld<BusinessProductsResponse>()
            products.listHandler = { try await read.value() }; let readTask = Task { await model.searchProducts() }
            await fulfillment(of: [read.entered], timeout: 3)
            let write = ProformasFormHeld<BusinessProforma>(); repo.actionHandler = { _ in try await write.value() }
            let saveTask = Task { await model.save() }; await fulfillment(of: [write.entered], timeout: 3)
            if fail { read.fail(denied) } else { read.resolve(.init(products: [product()])) }
            await readTask.value; XCTAssertTrue(model.productResults.isEmpty); XCTAssertFalse(model.isAccessDenied); XCTAssertTrue(model.isWritePending)
            write.resolve(repo.row); let result = await saveTask.value; XCTAssertNotNil(result)
        }
    }
    func testRetiredCreationWriteCannotDenyRenewedList() async throws {
        let repo = try ProformasFormRepository(); let list = parent(repo); await list.resume()
        let seed = try XCTUnwrap(list.makeCreationFormModel(productsRepository: ProformasFormProducts()))
        let model = seed.makeNativeFormModel(); await model.resume(); fill(model, from: repo)
        let held = ProformasFormHeld<BusinessProforma>(); repo.actionHandler = { _ in try await held.value() }
        let task = Task { await model.save() }; await fulfillment(of: [held.entered], timeout: 3)
        await list.refresh(); held.fail(denied); let result = await task.value
        XCTAssertNil(result); XCTAssertTrue(list.hasAuthorizedRead); XCTAssertFalse(list.isAccessDenied)
        XCTAssertTrue(model.hasUnconfirmedSave); XCTAssertFalse(model.isWritePending); concealed(model)
    }
    func testSaveCannotStartWhilePickerOwnsSelection() async throws {
        let repo = try ProformasFormRepository(); let model = native(repo, products: ProformasFormProducts())
        await model.resume(); fill(model, from: repo); let lease = try XCTUnwrap(model.beginCustomerPicker())
        let blocked = await model.save(); XCTAssertNil(blocked); XCTAssertTrue(repo.calls.isEmpty)
        model.closeCustomerPicker(lease); let result = await model.save(); XCTAssertNotNil(result); XCTAssertEqual(repo.calls, ["create"])
    }
}

@MainActor
private enum ProformasFormFixture {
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
private final class ProformasFormHeld<Value> {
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
private final class ProformasFormRepository: BusinessProformasRepository {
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
    var createRequests: [CreateBusinessProformaRequest] = []
    var updateRequests: [UpdateDraftBusinessProformaRequest] = []
    var updateIDs: [String] = []
    var writeOrganizations: [String] = []
    var writeRevisions: [BusinessRevisions] = []
    var writeKeys: [IdempotencyKey] = []
    init() throws {
        let initial = try ProformasFormFixture.row(); row = initial; rows = [initial]; conversion = try ProformasFormFixture.conversion()
    }
    private func action(_ name: String, status: BusinessProformaStatus) async throws -> BusinessProforma {
        calls.append(name)
        if let error = actionErrors[name] { throw error }
        if let actionHandler { return try await actionHandler(name) }
        row = try ProformasFormFixture.row(status: status)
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
        createRequests.append(request); writeOrganizations.append(organizationId)
        writeRevisions.append(revisions); writeKeys.append(idempotencyKey)
        return try await action("create", status: .draft)
    }
    func updateDraft(
        organizationId: String,
        proformaId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: UpdateDraftBusinessProformaRequest
    ) async throws -> BusinessProforma {
        updateRequests.append(request); updateIDs.append(proformaId); writeOrganizations.append(organizationId)
        writeRevisions.append(revisions); writeKeys.append(idempotencyKey)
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
        row = try ProformasFormFixture.row(status: .converted, saleId: conversion.saleId)
        return conversion
    }
    func downloadDocumentHtml(
        organizationId: String,
        proformaId: String
    ) async throws -> BusinessProformaDownloadedDocument {
        calls.append("download"); if let downloadHandler { return try await downloadHandler() }; if let downloadError { throw downloadError }; return ProformasFormFixture.document()
    }
}

@MainActor
private final class ProformasFormProducts: ProductsRepository {
    var items: [BusinessProduct] = []
    var listError: APIError?, taxError: APIError?, statusError: APIError?
    var listCalls = 0, statusCalls = 0
    var queries: [[String]] = []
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
        listCalls += 1; queries.append([organizationId, branchId, activityId, catalogRevision, query, status ?? "", String(limit)])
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

