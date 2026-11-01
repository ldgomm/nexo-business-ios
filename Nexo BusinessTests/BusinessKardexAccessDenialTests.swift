import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessKardexAccessDenialTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Acceso restringido", requestId: nil)
    private let offline = APIError.transport("Sin conexión")
    private var denials: [APIError] {
        [forbidden, .missingAccessToken, .server(statusCode: 401, code: nil, message: "Sesión requerida", requestId: nil)]
    }

    private func hidden(_ model: InventoryDashboardViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(model.isAccessDenied, file: file, line: line)
        XCTAssertTrue(model.items.isEmpty, file: file, line: line)
        XCTAssertNil(model.totalCount, file: file, line: line)
        XCTAssertNil(model.downloadedKardexFile, file: file, line: line)
        XCTAssertFalse(model.canExportConsolidatedKardex, file: file, line: line)
        XCTAssertFalse(model.hasMore, file: file, line: line)
    }

    private func hidden(_ model: InventoryItemDetailViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(model.isAccessDenied, file: file, line: line)
        XCTAssertFalse(model.isItemVisible, file: file, line: line)
        XCTAssertTrue(model.movements.isEmpty, file: file, line: line)
        XCTAssertNil(model.downloadedKardexFile, file: file, line: line)
        XCTAssertFalse(model.canExportOperationalKardex, file: file, line: line)
        XCTAssertFalse(model.canAdjust, file: file, line: line)
    }

    func testKardexRequiresAnAuthorizedInventoryReadBeforeFirstDownload() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports()
        let list = KardexAccessFixture.dashboard(p, e); let detail = KardexAccessFixture.detail(p, e)
        await list.exportConsolidatedKardex(); await detail.exportOperationalKardex()
        XCTAssertEqual(e.calls, 0)
        await list.load(); await detail.refreshStock()
        await list.exportConsolidatedKardex(); await detail.exportOperationalKardex()
        XCTAssertEqual(e.calls, 2); XCTAssertNotNil(list.downloadedKardexFile); XCTAssertNotNil(detail.downloadedKardexFile)
    }

    func testConsolidatedDownloadDenialsRemoveRowsCountsCursorAndPreviousFile() async {
        for error in denials {
            let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.dashboard(p, e)
            await model.load(); await model.exportConsolidatedKardex(); XCTAssertNotNil(model.downloadedKardexFile)
            e.failure = error; await model.exportConsolidatedKardex(); hidden(model)
            XCTAssertNil(model.nextCursor); XCTAssertNil(model.infoMessage)
        }
    }

    func testItemDownloadDenialsRemoveMovementsFileAndAdjustmentDraft() async {
        for error in denials {
            let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e)
            await model.refreshStock(); await model.exportOperationalKardex(); XCTAssertNotNil(model.downloadedKardexFile)
            model.adjustmentNote = "Nota anterior"; e.failure = error
            await model.exportOperationalKardex(); hidden(model); XCTAssertTrue(model.adjustmentNote.isEmpty); XCTAssertNil(model.infoMessage)
        }
    }

    func testCurrentChildDenialConcealsTheOriginListAndItsKardex() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let parent = KardexAccessFixture.dashboard(p, e)
        await parent.load(); let child = parent.makeDetailViewModel(for: KardexAccessFixture.item())
        await child.refreshStock(); await parent.exportConsolidatedKardex()
        e.failure = forbidden; await child.exportOperationalKardex(); hidden(child); hidden(parent)
    }

    func testAnOldChildDenialCannotRevokeARefreshedOriginList() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let parent = KardexAccessFixture.dashboard(p, e)
        await parent.load(); let child = parent.makeDetailViewModel(for: KardexAccessFixture.item()); await child.refreshStock()
        await parent.refresh(); await parent.exportConsolidatedKardex()
        e.failure = forbidden; await child.exportOperationalKardex()
        hidden(child); XCTAssertFalse(parent.isAccessDenied); XCTAssertNotNil(parent.downloadedKardexFile); XCTAssertEqual(parent.items.count, 1)
    }

    func testAnOldChildReadCannotOverwriteARefreshedRestrictedProjection() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let parent = KardexAccessFixture.dashboard(p, e)
        await parent.load(); let child = parent.makeDetailViewModel(for: KardexAccessFixture.item())
        let held = KardexAccessHeld<InventoryStockLookupResponse>(); p.lookupHandler = { try await held.value() }
        let task = Task { await child.refreshStock() }; await fulfillment(of: [held.entered], timeout: 3)
        p.page = KardexAccessFixture.page(item: KardexAccessFixture.item(fields: ["stock.quantity"]))
        await parent.refresh(); held.resolve(.init(item: KardexAccessFixture.item())); await task.value
        XCTAssertEqual(parent.items.first?.fieldAccess, Set(["stock.quantity"]))
        XCTAssertNil(parent.items.first?.averageCost); XCTAssertNil(parent.totalCount)
    }

    func testConsolidatedRecoveryNeedsFreshListThenFreshDownload() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.dashboard(p, e)
        await model.load(); e.failure = forbidden; await model.exportConsolidatedKardex()
        e.failure = nil; model.clearKardex(); await model.exportConsolidatedKardex(); hidden(model); XCTAssertEqual(e.calls, 1)
        await model.refresh(); XCTAssertFalse(model.isAccessDenied); XCTAssertNil(model.downloadedKardexFile)
        await model.exportConsolidatedKardex(); XCTAssertEqual(e.calls, 2); XCTAssertNotNil(model.downloadedKardexFile)
    }

    func testItemRecoveryNeedsFreshStockThenFreshDownload() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e)
        await model.refreshStock(); e.failure = forbidden; await model.exportOperationalKardex()
        e.failure = nil; model.clearKardex(); await model.exportOperationalKardex(); hidden(model); XCTAssertEqual(e.calls, 1)
        await model.refreshStock(); XCTAssertTrue(model.isItemVisible); XCTAssertNil(model.downloadedKardexFile)
        await model.exportOperationalKardex(); XCTAssertEqual(e.calls, 2); XCTAssertNotNil(model.downloadedKardexFile)
    }

    func testFailedReadCannotRecoverDeniedListOrDetail() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports()
        let list = KardexAccessFixture.dashboard(p, e); let detail = KardexAccessFixture.detail(p, e)
        await list.load(); await detail.refreshStock(); e.failure = forbidden
        await list.exportConsolidatedKardex(); await detail.exportOperationalKardex()
        p.listFailure = offline; p.lookupFailure = offline; e.failure = nil
        await list.refresh(); await detail.refreshStock(); hidden(list); hidden(detail)
        await list.exportConsolidatedKardex(); await detail.exportOperationalKardex(); XCTAssertEqual(e.calls, 2)
    }

    func testPartialFieldsNeverAuthorizeKardexEvenWithWildcardPermissions() async {
        let projections: [Set<String>] = [["stock.quantity"], ["stock.cost"], ["stock.identity", "stock.quantity"]]
        for fields in projections {
            let p = KardexAccessInventory(); let e = KardexAccessExports(); let item = KardexAccessFixture.item(fields: fields)
            p.page = KardexAccessFixture.page(item: item); p.lookup = .init(item: item)
            let list = KardexAccessFixture.dashboard(p, e); let detail = KardexAccessFixture.detail(p, e)
            await list.load(); await detail.refreshStock(); await list.exportConsolidatedKardex(); await detail.exportOperationalKardex()
            XCTAssertEqual(e.calls, 0); XCTAssertNil(list.totalCount); XCTAssertEqual(p.movementCalls, 0)
        }
    }

    func testRestrictedRefreshInvalidatesBothPendingKardexResponses() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let list = KardexAccessFixture.dashboard(p, e); let detail = KardexAccessFixture.detail(p, e)
        await list.load(); await detail.refreshStock()
        let first = KardexAccessHeld<BusinessExportDownloadedFile>(); let second = KardexAccessHeld<BusinessExportDownloadedFile>()
        e.consolidatedHandler = { try await first.value() }; e.itemHandler = { try await second.value() }
        let a = Task { await list.exportConsolidatedKardex() }; let b = Task { await detail.exportOperationalKardex() }
        await fulfillment(of: [first.entered, second.entered], timeout: 3)
        let limited = KardexAccessFixture.item(fields: ["stock.quantity"])
        p.page = KardexAccessFixture.page(item: limited); p.lookup = .init(item: limited)
        await list.refresh(); await detail.refreshStock()
        first.resolve(KardexAccessFixture.file()); second.resolve(KardexAccessFixture.file()); await a.value; await b.value
        XCTAssertNil(list.downloadedKardexFile); XCTAssertNil(detail.downloadedKardexFile)
        XCTAssertNil(detail.item.averageCost); XCTAssertFalse(list.canExportConsolidatedKardex); XCTAssertFalse(detail.canExportOperationalKardex)
    }

    func testDownloadTransportFailureDropsOldFileWithoutRevokingAuthorizedRows() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let list = KardexAccessFixture.dashboard(p, e); let detail = KardexAccessFixture.detail(p, e)
        await list.load(); await detail.refreshStock(); await list.exportConsolidatedKardex(); await detail.exportOperationalKardex()
        e.failure = offline; await list.exportConsolidatedKardex(); await detail.exportOperationalKardex()
        XCTAssertNil(list.downloadedKardexFile); XCTAssertNil(detail.downloadedKardexFile)
        XCTAssertFalse(list.isAccessDenied); XCTAssertTrue(detail.isItemVisible); XCTAssertEqual(list.items.count, 1)
        XCTAssertNil(list.infoMessage); XCTAssertNil(detail.infoMessage)
    }

    func testAResponseWithoutALocalFileCannotBeShared() async throws {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let list = KardexAccessFixture.dashboard(p, e); let detail = KardexAccessFixture.detail(p, e)
        let remote = try XCTUnwrap(URL(string: "https://example.invalid/kardex.csv"))
        e.file = .init(localURL: remote, fileName: "kardex.csv", contentType: "text/csv", sizeBytes: 20)
        await list.load(); await detail.refreshStock(); await list.exportConsolidatedKardex(); await detail.exportOperationalKardex()
        XCTAssertNil(list.downloadedKardexFile); XCTAssertNil(detail.downloadedKardexFile)
        XCTAssertNotNil(list.errorMessage); XCTAssertNotNil(detail.errorMessage)
    }

    func testOldConsolidatedSuccessAndFailuresCannotChangeARefreshedList() async {
        for failure in [nil, forbidden, offline] as [APIError?] {
            let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.dashboard(p, e)
            await model.load(); let held = KardexAccessHeld<BusinessExportDownloadedFile>(); e.consolidatedHandler = { try await held.value() }
            let task = Task { await model.exportConsolidatedKardex() }; await fulfillment(of: [held.entered], timeout: 3)
            await model.refresh(); e.consolidatedHandler = nil; e.file = KardexAccessFixture.file("new")
            await model.exportConsolidatedKardex()
            if let failure { held.fail(failure) } else { held.resolve(KardexAccessFixture.file("old")) }; await task.value
            XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.downloadedKardexFile?.fileName, "new.csv"); XCTAssertNil(model.errorMessage)
        }
    }

    func testOldItemSuccessAndFailuresCannotChangeARefreshedDetail() async {
        for failure in [nil, forbidden, offline] as [APIError?] {
            let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e)
            await model.refreshStock(); let held = KardexAccessHeld<BusinessExportDownloadedFile>(); e.itemHandler = { try await held.value() }
            let task = Task { await model.exportOperationalKardex() }; await fulfillment(of: [held.entered], timeout: 3)
            await model.refreshStock(); e.itemHandler = nil; e.file = KardexAccessFixture.file("new"); await model.exportOperationalKardex()
            if let failure { held.fail(failure) } else { held.resolve(KardexAccessFixture.file("old")) }; await task.value
            XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.downloadedKardexFile?.fileName, "new.csv"); XCTAssertNil(model.errorMessage)
        }
    }

    func testClearedConsolidatedCompletionCannotStopANewDownload() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.dashboard(p, e); await model.load()
        let old = KardexAccessHeld<BusinessExportDownloadedFile>(); let current = KardexAccessHeld<BusinessExportDownloadedFile>()
        e.consolidatedHandler = { try await old.value() }; let a = Task { await model.exportConsolidatedKardex() }; await fulfillment(of: [old.entered], timeout: 3)
        model.clearKardex(); e.consolidatedHandler = { try await current.value() }
        let b = Task { await model.exportConsolidatedKardex() }; await fulfillment(of: [current.entered], timeout: 3)
        old.fail(forbidden); await a.value; XCTAssertTrue(model.isExportingKardex); XCTAssertNil(model.downloadedKardexFile); XCTAssertFalse(model.isAccessDenied)
        current.resolve(KardexAccessFixture.file()); await b.value; XCTAssertFalse(model.isExportingKardex); XCTAssertNotNil(model.downloadedKardexFile)
    }

    func testClearedItemCompletionCannotStopANewDownload() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e); await model.refreshStock()
        let old = KardexAccessHeld<BusinessExportDownloadedFile>(); let current = KardexAccessHeld<BusinessExportDownloadedFile>()
        e.itemHandler = { try await old.value() }; let a = Task { await model.exportOperationalKardex() }; await fulfillment(of: [old.entered], timeout: 3)
        model.clearKardex(); e.itemHandler = { try await current.value() }; let b = Task { await model.exportOperationalKardex() }
        await fulfillment(of: [current.entered], timeout: 3); old.resolve(KardexAccessFixture.file("old")); await a.value
        XCTAssertTrue(model.isExportingKardex); XCTAssertNil(model.downloadedKardexFile)
        current.resolve(KardexAccessFixture.file("new")); await b.value; XCTAssertEqual(model.downloadedKardexFile?.fileName, "new.csv")
    }

    func testSearchAndStatusChangesInvalidateDataAndDoNotRecoverDeniedAccess() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.dashboard(p, e)
        await model.load(); await model.exportConsolidatedKardex()
        model.searchQuery = "other"; model.searchQuery = ""; XCTAssertTrue(model.items.isEmpty); XCTAssertNil(model.downloadedKardexFile)
        await model.load(); model.stockStatus = .lowStock; XCTAssertTrue(model.items.isEmpty); XCTAssertFalse(model.canExportConsolidatedKardex)
        model.receiveAccessDenial(); model.stockStatus = .all; model.searchQuery = "item"; hidden(model)
    }

    func testPaginationWithdrawsKardexAndBlocksDownloadsUntilReadCompletes() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.dashboard(p, e)
        await model.load(); await model.exportConsolidatedKardex()
        let held = KardexAccessHeld<InventoryItemsResponse>(); p.listHandler = { try await held.value() }
        let task = Task { await model.loadMore() }; await fulfillment(of: [held.entered], timeout: 3)
        XCTAssertNil(model.downloadedKardexFile); await model.exportConsolidatedKardex(); XCTAssertEqual(e.calls, 1)
        held.fail(forbidden); await task.value; hidden(model)
    }

    func testCurrentChildProjectionChangeDropsAggregatesAndTheOldFile() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let parent = KardexAccessFixture.dashboard(p, e)
        await parent.load(); let child = parent.makeDetailViewModel(for: KardexAccessFixture.item()); await parent.exportConsolidatedKardex()
        p.lookup = .init(item: KardexAccessFixture.item(fields: ["stock.quantity"]))
        await child.refreshStock(); XCTAssertNil(parent.totalCount); XCTAssertNil(parent.lowStockCount); XCTAssertNil(parent.outOfStockCount)
        XCTAssertNil(parent.downloadedKardexFile); XCTAssertFalse(parent.canExportConsolidatedKardex); XCTAssertTrue(parent.hasScopedProjection)
    }

    func testRepeatedConsolidatedRequestIsSingleFlight() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.dashboard(p, e); await model.load()
        let held = KardexAccessHeld<BusinessExportDownloadedFile>(); e.consolidatedHandler = { try await held.value() }
        let task = Task { await model.exportConsolidatedKardex() }; await fulfillment(of: [held.entered], timeout: 3)
        await model.exportConsolidatedKardex(); XCTAssertEqual(e.calls, 1); XCTAssertNil(model.errorMessage)
        held.resolve(KardexAccessFixture.file()); await task.value
    }

    func testRepeatedItemRequestIsSingleFlight() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e); await model.refreshStock()
        let held = KardexAccessHeld<BusinessExportDownloadedFile>(); e.itemHandler = { try await held.value() }
        let task = Task { await model.exportOperationalKardex() }; await fulfillment(of: [held.entered], timeout: 3)
        await model.exportOperationalKardex(); XCTAssertEqual(e.calls, 1); XCTAssertNil(model.errorMessage)
        held.resolve(KardexAccessFixture.file()); await task.value
    }

    func testKardexKeepsExactScopeAndThirtyDayPeriod() async throws {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let list = KardexAccessFixture.dashboard(p, e); let detail = KardexAccessFixture.detail(p, e)
        await list.load(); await detail.refreshStock(); await list.exportConsolidatedKardex(); await detail.exportOperationalKardex()
        let consolidated = try XCTUnwrap(e.consolidatedArguments); let item = try XCTUnwrap(e.itemArguments)
        XCTAssertEqual(consolidated["organization"], "org"); XCTAssertEqual(consolidated["branch"], "branch"); XCTAssertEqual(consolidated["activity"], "activity")
        XCTAssertNil(consolidated["warehouse"]); XCTAssertNil(consolidated["type"])
        XCTAssertEqual(item["organization"], "org"); XCTAssertEqual(item["branch"], "branch"); XCTAssertEqual(item["item"], "product"); XCTAssertEqual(item["warehouse"], "warehouse")
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Guayaquil"))
        let formatter = DateFormatter(); formatter.calendar = calendar; formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = calendar.timeZone; formatter.dateFormat = "yyyy-MM-dd"
        for arguments in [consolidated, item] {
            let start = try XCTUnwrap(formatter.date(from: try XCTUnwrap(arguments["from"]))); let end = try XCTUnwrap(formatter.date(from: try XCTUnwrap(arguments["to"])))
            XCTAssertEqual(calendar.dateComponents([.day], from: start, to: end).day, 29)
        }
    }

    func testCancelledConsolidatedResponseCannotPublishOrRevoke() async {
        for failure in [nil, forbidden] as [APIError?] {
            let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.dashboard(p, e); await model.load()
            let held = KardexAccessHeld<BusinessExportDownloadedFile>(); e.consolidatedHandler = { try await held.value() }
            let task = Task { await model.exportConsolidatedKardex() }; await fulfillment(of: [held.entered], timeout: 3); task.cancel()
            if let failure { held.fail(failure) } else { held.resolve(KardexAccessFixture.file()) }; await task.value
            XCTAssertNil(model.downloadedKardexFile); XCTAssertFalse(model.isExportingKardex); XCTAssertFalse(model.isAccessDenied)
        }
    }

    func testCancelledItemResponseCannotPublishOrRevoke() async {
        for failure in [nil, forbidden] as [APIError?] {
            let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e); await model.refreshStock()
            let held = KardexAccessHeld<BusinessExportDownloadedFile>(); e.itemHandler = { try await held.value() }
            let task = Task { await model.exportOperationalKardex() }; await fulfillment(of: [held.entered], timeout: 3); task.cancel()
            if let failure { held.fail(failure) } else { held.resolve(KardexAccessFixture.file()) }; await task.value
            XCTAssertNil(model.downloadedKardexFile); XCTAssertFalse(model.isExportingKardex); XCTAssertFalse(model.isAccessDenied)
        }
    }

    func testConcealInvalidatesPendingListAndStockReads() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let list = KardexAccessFixture.dashboard(p, e); let detail = KardexAccessFixture.detail(p, e)
        let page = KardexAccessHeld<InventoryItemsResponse>(); let lookup = KardexAccessHeld<InventoryStockLookupResponse>()
        p.listHandler = { try await page.value() }; p.lookupHandler = { try await lookup.value() }
        let a = Task { await list.load() }; let b = Task { await detail.refreshStock() }; await fulfillment(of: [page.entered, lookup.entered], timeout: 3)
        list.conceal(); detail.conceal(); page.resolve(KardexAccessFixture.page()); lookup.resolve(.init(item: KardexAccessFixture.item())); await a.value; await b.value
        XCTAssertTrue(list.items.isEmpty); XCTAssertFalse(detail.isItemVisible); XCTAssertFalse(list.canExportConsolidatedKardex); XCTAssertFalse(detail.canExportOperationalKardex)
    }

    func testLateAdjustmentSuccessCannotRestoreDeniedAccess() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e); await model.refreshStock()
        let held = KardexAccessHeld<InventoryAdjustmentResponse>(); p.adjustHandler = { try await held.value() }
        let task = Task { await model.adjust() }; await fulfillment(of: [held.entered], timeout: 3)
        p.lookupFailure = forbidden; await model.refreshStock(); held.resolve(.init(item: KardexAccessFixture.item(quantity: "99"))); await task.value
        hidden(model); XCTAssertEqual(model.item.available.quantity, "12"); XCTAssertNil(model.infoMessage); XCTAssertFalse(model.isAdjusting)
    }

    func testLateAdjustmentFailureCannotRevokeANewStockRead() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e); await model.refreshStock()
        let held = KardexAccessHeld<InventoryAdjustmentResponse>(); p.adjustHandler = { try await held.value() }
        let task = Task { await model.adjust() }; await fulfillment(of: [held.entered], timeout: 3)
        p.lookup = .init(item: KardexAccessFixture.item(quantity: "20")); await model.refreshStock()
        held.fail(forbidden); await task.value; XCTAssertTrue(model.isItemVisible); XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.item.available.quantity, "20")
    }

    func testDenialWhileConfirmingAdjustmentConcealsAndStopsMovementRead() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let parent = KardexAccessFixture.dashboard(p, e); await parent.load()
        let model = parent.makeDetailViewModel(for: KardexAccessFixture.item()); await model.refreshStock(); let previousCalls = p.movementCalls
        p.lookupFailure = forbidden; await model.adjust(); hidden(model); hidden(parent)
        XCTAssertEqual(p.adjustCalls, 1); XCTAssertEqual(p.movementCalls, previousCalls); XCTAssertNil(model.infoMessage)
    }

    func testAdjustmentConfirmationRejectsMissingOrMismatchedItem() async {
        let values: [InventoryItem?] = [nil, KardexAccessFixture.item(id: "other"), KardexAccessFixture.item(branch: "other"), KardexAccessFixture.item(product: "other")]
        for value in values {
            let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e)
            p.lookup = .init(item: value); await model.adjust(); hidden(model); XCTAssertEqual(p.movementCalls, 0)
        }
    }

    func testOldAdjustmentConfirmationCannotOverwriteNewScopedStock() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e)
        let held = KardexAccessHeld<InventoryStockLookupResponse>(); p.lookupHandler = { try await held.value() }
        let task = Task { await model.adjust() }; await fulfillment(of: [held.entered], timeout: 3)
        p.lookupHandler = nil; p.lookup = .init(item: KardexAccessFixture.item(fields: ["stock.quantity"]))
        await model.refreshStock(); held.resolve(.init(item: KardexAccessFixture.item(quantity: "99"))); await task.value
        XCTAssertEqual(model.item.fieldAccess, Set(["stock.quantity"])); XCTAssertNil(model.item.averageCost); XCTAssertTrue(model.movements.isEmpty)
    }

    func testRestrictedAdjustmentConfirmationCannotRestoreIdentityOrMovements() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e)
        p.lookup = .init(item: KardexAccessFixture.item(fields: ["stock.quantity"]))
        await model.adjust(); XCTAssertTrue(model.isItemVisible); XCTAssertNil(model.item.sku); XCTAssertNil(model.item.averageCost)
        XCTAssertEqual(model.item.displayName, "Identidad restringida"); XCTAssertFalse(model.canAdjust); XCTAssertEqual(p.movementCalls, 0)
    }

    func testCancelledAdjustmentCannotPublishSuccessOrStartConfirmation() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e)
        let held = KardexAccessHeld<InventoryAdjustmentResponse>(); p.adjustHandler = { try await held.value() }
        let task = Task { await model.adjust() }; await fulfillment(of: [held.entered], timeout: 3); task.cancel()
        held.resolve(.init(item: KardexAccessFixture.item(quantity: "99"))); await task.value
        XCTAssertEqual(model.item.available.quantity, "12"); XCTAssertEqual(p.lookupCalls, 0); XCTAssertNil(model.infoMessage); XCTAssertFalse(model.isAdjusting)
    }

    func testSuccessfulAdjustmentRetiresKardexAndConfirmsTheNewBalance() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e)
        await model.refreshStock(); await model.exportOperationalKardex(); XCTAssertNotNil(model.downloadedKardexFile)
        let updated = KardexAccessFixture.item(quantity: "20"); p.adjustment = .init(item: updated, movement: KardexAccessFixture.movement(), catalogRevision: "new-revision")
        p.lookup = .init(item: updated); model.adjustmentQuantity = "8"; await model.adjust()
        XCTAssertNil(model.downloadedKardexFile); XCTAssertEqual(model.item.available.quantity, "20"); XCTAssertEqual(model.catalogRevision, "new-revision")
        XCTAssertEqual(model.infoMessage, "Inventario actualizado correctamente."); XCTAssertTrue(model.canExportOperationalKardex)
    }

    func testOldMovementsCannotRestoreFieldsAfterARestrictedRead() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.detail(p, e)
        let held = KardexAccessHeld<InventoryMovementsResponse>(); p.movementHandler = { try await held.value() }
        let task = Task { await model.loadMovements() }; await fulfillment(of: [held.entered], timeout: 3)
        p.lookup = .init(item: KardexAccessFixture.item(fields: ["stock.quantity"])); await model.refreshStock()
        held.resolve(.init(movements: [KardexAccessFixture.movement()])); await task.value
        XCTAssertTrue(model.movements.isEmpty); XCTAssertFalse(model.canViewMovements); XCTAssertNil(model.item.averageCost)
    }

    func testOriginDenialCannotBeBypassedByAnItemUpdate() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let model = KardexAccessFixture.dashboard(p, e)
        await model.load(); model.receiveAccessDenial(); model.updateItem(KardexAccessFixture.item(quantity: "99")); hidden(model)
        XCTAssertFalse(model.canAdjust)
    }

    func testCancelledInventoryReadsCannotRecoverDeniedAccess() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports(); let list = KardexAccessFixture.dashboard(p, e); let detail = KardexAccessFixture.detail(p, e)
        list.receiveAccessDenial(); p.lookupFailure = forbidden; await detail.refreshStock(); p.lookupFailure = nil
        let page = KardexAccessHeld<InventoryItemsResponse>(); let lookup = KardexAccessHeld<InventoryStockLookupResponse>()
        p.listHandler = { try await page.value() }; p.lookupHandler = { try await lookup.value() }
        let a = Task { await list.refresh() }; let b = Task { await detail.refreshStock() }; await fulfillment(of: [page.entered, lookup.entered], timeout: 3)
        a.cancel(); b.cancel(); page.resolve(KardexAccessFixture.page()); lookup.resolve(.init(item: KardexAccessFixture.item())); await a.value; await b.value
        hidden(list); hidden(detail); XCTAssertFalse(list.isLoading); XCTAssertFalse(detail.isRefreshingStock)
    }

    func testInventoryReadPermissionAloneDoesNotAuthorizeAnyKardexDownload() async {
        let p = KardexAccessInventory(); let e = KardexAccessExports()
        let list = KardexAccessFixture.dashboard(p, e, permissions: ["business.inventory.view"])
        let detail = KardexAccessFixture.detail(p, e, permissions: ["business.inventory.view"])
        await list.load(); await detail.refreshStock(); await list.exportConsolidatedKardex(); await detail.exportOperationalKardex()
        XCTAssertEqual(e.calls, 0); XCTAssertFalse(list.isAccessDenied); XCTAssertTrue(detail.isItemVisible)
    }
}

@MainActor
private final class KardexAccessHeld<Value> {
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
private enum KardexAccessFixture {
    static func item(id: String = "balance", branch: String = "branch", product: String = "product", quantity: String = "12", fields: Set<String>? = nil) -> InventoryItem {
        let identity = fields == nil || fields?.contains("stock.identity") == true
        let counts = fields == nil || fields?.contains("stock.quantity") == true
        let costs = fields == nil || fields?.contains("stock.cost") == true
        return .init(id: id, branchId: branch, catalogItemId: product, name: identity ? "Producto" : "", sku: identity ? "SKU" : nil,
            available: .init(quantity: counts ? quantity : ""), warehouseId: "warehouse", averageCost: costs ? "4" : nil, fieldAccess: fields)
    }
    static func page(item: InventoryItem? = nil) -> InventoryItemsResponse {
        .init(items: [item ?? self.item()], totalCount: 8, lowStockCount: 4, outOfStockCount: 2, nextCursor: "next", hasMore: true)
    }
    static func movement() -> InventoryMovement {
        .init(id: "movement", inventoryItemId: "balance", type: "increase", quantity: .init(quantity: "1"), reason: "Prueba")
    }
    static func file(_ name: String = "kardex") -> BusinessExportDownloadedFile {
        .init(localURL: URL(fileURLWithPath: "/tmp/" + name + ".csv"), fileName: name + ".csv", contentType: "text/csv", sizeBytes: 20)
    }
    static func dashboard(_ p: KardexAccessInventory, _ e: KardexAccessExports, permissions: Set<String> = ["*"]) -> InventoryDashboardViewModel {
        .init(organizationId: "org", branchId: "branch", activityId: "activity", catalogRevision: "revision", effectivePermissions: permissions, inventoryRepository: p, exportsRepository: e)
    }
    static func detail(_ p: KardexAccessInventory, _ e: KardexAccessExports, permissions: Set<String> = ["*"]) -> InventoryItemDetailViewModel {
        .init(organizationId: "org", branchId: "branch", catalogRevision: "revision", item: item(), effectivePermissions: permissions, inventoryRepository: p, exportsRepository: e)
    }
}

@MainActor
private final class KardexAccessInventory: InventoryRepository {
    var page = KardexAccessFixture.page()
    var lookup = InventoryStockLookupResponse(item: KardexAccessFixture.item())
    var adjustment = InventoryAdjustmentResponse(item: KardexAccessFixture.item(), movement: KardexAccessFixture.movement())
    var listFailure: Error?; var lookupFailure: Error?
    var listHandler: (() async throws -> InventoryItemsResponse)?
    var lookupHandler: (() async throws -> InventoryStockLookupResponse)?
    var movementHandler: (() async throws -> InventoryMovementsResponse)?
    var adjustHandler: (() async throws -> InventoryAdjustmentResponse)?
    var listCalls = 0; var lookupCalls = 0; var movementCalls = 0; var adjustCalls = 0

    func listItems(
        organizationId: String,
        branchId: String,
        activityId: String,
        catalogRevision: String,
        query: String,
        stockStatus: InventoryItemStockStatus,
        limit: Int
    ) async throws -> InventoryItemsResponse {
        listCalls += 1
        if let listHandler { return try await listHandler() }
        if let listFailure { throw listFailure }; return page
    }

    func listItems(
        organizationId: String,
        branchId: String,
        activityId: String,
        catalogRevision: String,
        query: String,
        stockStatus: InventoryItemStockStatus,
        cursor: String?,
        limit: Int
    ) async throws -> InventoryItemsResponse {
        listCalls += 1
        if let listHandler { return try await listHandler() }
        if let listFailure { throw listFailure }; return page
    }

    func listMovements(
        organizationId: String,
        branchId: String,
        catalogItemId: String,
        limit: Int
    ) async throws -> InventoryMovementsResponse {
        movementCalls += 1
        if let movementHandler { return try await movementHandler() }
        return .init(movements: [KardexAccessFixture.movement()])
    }

    func lookupStock(
        organizationId: String,
        branchId: String,
        itemId: String,
        catalogRevision: String
    ) async throws -> InventoryStockLookupResponse {
        lookupCalls += 1
        if let lookupHandler { return try await lookupHandler() }
        if let lookupFailure { throw lookupFailure }; return lookup
    }

    func adjust(
        organizationId: String,
        branchId: String,
        catalogItemId: String,
        catalogRevision: String,
        idempotencyKey: IdempotencyKey,
        request: InventoryAdjustmentRequest
    ) async throws -> InventoryAdjustmentResponse {
        adjustCalls += 1
        if let adjustHandler { return try await adjustHandler() }; return adjustment
    }
}

@MainActor
private final class KardexAccessExports: BusinessExportsRepository {
    var calls = 0
    var failure: Error?
    var file = KardexAccessFixture.file()
    var consolidatedArguments: [String: String]?
    var itemArguments: [String: String]?
    var consolidatedHandler: (() async throws -> BusinessExportDownloadedFile)?
    var itemHandler: (() async throws -> BusinessExportDownloadedFile)?

    func catalog(organizationId: String) async throws -> BusinessExportsCatalogResponse {
        throw APIError.transport("Operación ajena al Kardex de esta prueba.")
    }

    func operationalSummary(
        organizationId: String,
        branchId: String?,
        from: String,
        to: String,
        label: String?
    ) async throws -> BusinessOperationalSummaryResponse {
        throw APIError.transport("Operación ajena al Kardex de esta prueba.")
    }

    func downloadOperationalZip(
        organizationId: String,
        branchId: String?,
        from: String,
        to: String,
        label: String?
    ) async throws -> BusinessExportDownloadedFile {
        throw APIError.transport("Operación ajena al Kardex de esta prueba.")
    }

    func downloadOperationalKardexCSV(
        organizationId: String,
        branchId: String,
        itemId: String,
        warehouseId: String?,
        from: String,
        to: String
    ) async throws -> BusinessExportDownloadedFile {
        calls += 1
        itemArguments = ["organization": organizationId, "branch": branchId, "item": itemId, "from": from, "to": to]
        itemArguments?["warehouse"] = warehouseId
        if let itemHandler { return try await itemHandler() }
        if let failure { throw failure }; return file
    }

    func downloadConsolidatedKardexCSV(
        organizationId: String,
        branchId: String,
        activityId: String,
        warehouseId: String?,
        movementType: String?,
        from: String,
        to: String
    ) async throws -> BusinessExportDownloadedFile {
        calls += 1
        consolidatedArguments = ["organization": organizationId, "branch": branchId, "activity": activityId, "from": from, "to": to]
        consolidatedArguments?["warehouse"] = warehouseId; consolidatedArguments?["type"] = movementType
        if let consolidatedHandler { return try await consolidatedHandler() }
        if let failure { throw failure }; return file
    }

    func downloadAccountantPackDraftZip(
        organizationId: String,
        branchId: String?,
        activityId: String?,
        year: Int,
        month: Int
    ) async throws -> BusinessExportDownloadedFile {
        throw APIError.transport("Operación ajena al Kardex de esta prueba.")
    }

    func dailyMetadata(
        organizationId: String,
        branchId: String?,
        businessDate: String?
    ) async throws -> BusinessExportGenerateResponse {
        throw APIError.transport("Operación ajena al Kardex de esta prueba.")
    }

    func generateDaily(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessExportGenerateRequest
    ) async throws -> BusinessExportGenerateResponse {
        throw APIError.transport("Operación ajena al Kardex de esta prueba.")
    }

    func downloadDailyZip(
        organizationId: String,
        branchId: String?,
        businessDate: String?
    ) async throws -> BusinessExportDownloadedFile {
        throw APIError.transport("Operación ajena al Kardex de esta prueba.")
    }
}
