import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessExportAccessDenialTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let offline = APIError.transport("Offline")
    private var denials: [APIError] {
        [forbidden, .server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil), .missingAccessToken]
    }
    private let date = Date(timeIntervalSince1970: 1_789_142_400)
    private func model(_ p: ExportAccessRepository, permissions: Set<String> = ["*"], org: String = "org_test", branch: String = "branch_test") -> BusinessExportsViewModel {
        let fixedDate = date
        return BusinessExportsViewModel(organizationId: org, branchId: branch, effectivePermissions: permissions, exportsRepository: p, nowProvider: { fixedDate })
    }
    private func hidden(_ value: BusinessExportsViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(value.isAccessDenied, file: file, line: line)
        XCTAssertTrue(value.exports.isEmpty, file: file, line: line)
        XCTAssertNil(value.summary, file: file, line: line)
        XCTAssertNil(value.downloadedFile, file: file, line: line)
        XCTAssertNil(value.successMessage, file: file, line: line)
        XCTAssertFalse(value.canExport, file: file, line: line)
        XCTAssertFalse(value.canGenerateOperationalReport, file: file, line: line)
        XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage, file: file, line: line)
        for kind in BusinessExportChartKind.allCases { XCTAssertTrue(value.chartPoints(for: kind).isEmpty, file: file, line: line) }
        if case .failed(let message) = value.state { XCTAssertEqual(message, BusinessReadAccessState.restrictedMessage, file: file, line: line) }
        else { XCTFail("Denied catalogue must not retain loaded rows", file: file, line: line) }
    }

    func testCatalogDenialConcealsPreviouslyLoadedSummaryAndZip() async {
        for error in denials {
            let p = ExportAccessRepository(); let value = model(p)
            await value.load(); await value.generateAndDownloadOperationalZip()
            XCTAssertNotNil(value.summary); XCTAssertNotNil(value.downloadedFile)
            p.catalogFailure = error; await value.load(); hidden(value)
            XCTAssertFalse(value.isLoading)
        }
    }

    func testSummaryDenialsConcealCatalogChartsAndZip() async {
        for error in denials {
            let p = ExportAccessRepository(); let value = model(p)
            await value.load(); await value.generateAndDownloadOperationalZip()
            p.summaryFailure = error; await value.loadSummary(); hidden(value)
            XCTAssertFalse(value.isLoadingSummary)
        }
    }

    func testDownloadDenialsConcealEntireExportSurface() async {
        for error in denials {
            let p = ExportAccessRepository(); let value = model(p); await value.load()
            p.fileFailure = error; await value.generateAndDownloadOperationalZip(); hidden(value)
            XCTAssertFalse(value.isGenerating)
        }
    }

    func testNoLocalPermissionCannotReadOrGenerate() async {
        let p = ExportAccessRepository(); let value = model(p, permissions: [])
        await value.load(); await value.loadSummary(); await value.generateAndDownloadOperationalZip()
        hidden(value); XCTAssertEqual(p.counts, [0, 0, 0])
    }

    func testGenerationRequiresAnAuthorizedCatalogAndSummary() async {
        let p = ExportAccessRepository(); let value = model(p)
        XCTAssertTrue(value.canExport); XCTAssertFalse(value.canGenerateOperationalReport)
        await value.generateAndDownloadOperationalZip(); XCTAssertEqual(p.counts, [0, 0, 0])
        await value.loadSummary(); XCTAssertEqual(p.counts, [1, 1, 0])
        XCTAssertTrue(value.canGenerateOperationalReport)
    }

    func testSummaryAndDownloadCannotRecoverAnObservedDenial() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load()
        value.recordAccessFailure(forbidden)
        await value.loadSummary(); await value.generateAndDownloadOperationalZip(); await value.generateAndDownloadDailyZip()
        hidden(value); XCTAssertEqual(p.counts, [1, 1, 0])
    }

    func testFreshCatalogAndSummaryRecoverWithoutOldZip() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); await value.generateAndDownloadOperationalZip()
        value.recordAccessFailure(forbidden); p.total = "42.00"; p.catalogTitle = "Lectura nueva"
        await value.load()
        XCTAssertFalse(value.isAccessDenied); XCTAssertNil(value.downloadedFile)
        XCTAssertEqual(value.summary?.totals.grandTotal.amount, "42.00")
        XCTAssertEqual(value.exports.first?.title, "Lectura nueva")
        XCTAssertTrue(value.canGenerateOperationalReport); XCTAssertNil(value.errorMessage)
        XCTAssertEqual(p.counts, [2, 2, 1])
    }

    func testFailedCatalogRecoveryCannotReadSummaryOrExposeOldData() async {
        for error in denials + [offline] {
            let p = ExportAccessRepository(); let value = model(p); await value.load(); value.recordAccessFailure(forbidden)
            p.catalogFailure = error; await value.load(); hidden(value)
            XCTAssertEqual(p.summaryCalls, 1)
        }
    }

    func testCatalogSuccessAloneCannotRecoverAfterSummaryFailure() async {
        for error in denials + [offline] {
            let p = ExportAccessRepository(); let value = model(p); await value.load(); value.recordAccessFailure(forbidden)
            p.summaryFailure = error; await value.load(); hidden(value)
            XCTAssertEqual(p.counts, [2, 2, 0])
        }
    }

    func testWrongSummaryPeriodCannotRecoverAccess() async {
        for wrongFrom in [true, false] {
            let p = ExportAccessRepository(); let value = model(p); value.recordAccessFailure(forbidden)
            p.summaryHandler = { from, to, _ in ExportAccessFixture.summary(from: wrongFrom ? "other" : from, to: wrongFrom ? to : "other") }
            await value.load(); hidden(value)
        }
    }

    func testAuthorizedEmptySummaryRecoversWithoutEnablingGeneration() async {
        let p = ExportAccessRepository(); let value = model(p); value.recordAccessFailure(forbidden)
        p.hasData = false; await value.load()
        XCTAssertFalse(value.isAccessDenied); XCTAssertEqual(value.summary?.hasData, false)
        XCTAssertFalse(value.canGenerateOperationalReport); XCTAssertNotNil(value.successMessage)
        await value.generateAndDownloadOperationalZip(); XCTAssertEqual(p.fileCalls, 0)
    }

    func testLateCatalogCannotReadSummaryAfterDenial() async {
        let p = ExportAccessRepository(); let value = model(p); let held = ExportAccessHeld<BusinessExportsCatalogResponse>()
        p.catalogHandler = { try await held.value() }; let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3); value.recordAccessFailure(forbidden)
        held.resolve(.init(exports: [ExportAccessFixture.descriptor])); await task.value
        hidden(value); XCTAssertEqual(p.summaryCalls, 0); XCTAssertFalse(value.isLoading)
    }

    func testLateSummarySuccessAndFailureCannotUndoDenial() async {
        for success in [true, false] {
            let p = ExportAccessRepository(); let value = model(p); await value.load()
            let held = ExportAccessHeld<BusinessOperationalSummaryResponse>()
            let from = value.periodFromString; let to = value.periodToString
            p.summaryHandler = { _, _, _ in try await held.value() }; let task = Task { await value.loadSummary() }
            await fulfillment(of: [held.entered], timeout: 3); value.recordAccessFailure(forbidden)
            if success { held.resolve(ExportAccessFixture.summary(from: from, to: to)) } else { held.fail(offline) }
            await task.value; hidden(value); XCTAssertFalse(value.isLoadingSummary)
        }
    }

    func testLateDownloadCannotRestoreShareReferenceAfterDenial() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load()
        let held = ExportAccessHeld<BusinessExportDownloadedFile>()
        p.fileHandler = { try await held.value() }; let task = Task { await value.generateAndDownloadOperationalZip() }
        await fulfillment(of: [held.entered], timeout: 3); value.recordAccessFailure(forbidden)
        held.resolve(ExportAccessFixture.file); await task.value; hidden(value)
    }

    func testLateDownloadSuccessOrFailureCannotChangeRecoveredAccess() async {
        let failures: [APIError?] = [nil, forbidden, .server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil), .missingAccessToken, offline]
        for failure in failures {
            let p = ExportAccessRepository(); let value = model(p); await value.load()
            let held = ExportAccessHeld<BusinessExportDownloadedFile>()
            p.fileHandler = { try await held.value() }; let task = Task { await value.generateAndDownloadOperationalZip() }
            await fulfillment(of: [held.entered], timeout: 3)
            value.recordAccessFailure(forbidden); p.total = "42.00"; await value.load()
            XCTAssertFalse(value.isAccessDenied)
            if let failure { held.fail(failure) } else { held.resolve(ExportAccessFixture.file) }
            await task.value
            XCTAssertFalse(value.isAccessDenied); XCTAssertNil(value.downloadedFile); XCTAssertNil(value.errorMessage)
            XCTAssertEqual(value.summary?.totals.grandTotal.amount, "42.00")
        }
    }

    func testCatalogLoadingIsSingleFlightAndBlocksGeneration() async {
        let p = ExportAccessRepository(); let value = model(p); let held = ExportAccessHeld<BusinessExportsCatalogResponse>()
        p.catalogHandler = { try await held.value() }; let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.load(); await value.loadSummary(); await value.generateAndDownloadOperationalZip()
        XCTAssertEqual(p.counts, [1, 0, 0]); held.resolve(.init(exports: [ExportAccessFixture.descriptor])); await task.value
        XCTAssertEqual(p.counts, [1, 1, 0]); XCTAssertTrue(value.canGenerateOperationalReport)
    }

    func testSummaryLoadingIsSingleFlightAndBlocksGeneration() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load()
        let held = ExportAccessHeld<BusinessOperationalSummaryResponse>(); let from = value.periodFromString; let to = value.periodToString
        p.summaryHandler = { _, _, _ in try await held.value() }; let task = Task { await value.loadSummary() }
        await fulfillment(of: [held.entered], timeout: 3)
        await value.load(); await value.loadSummary(); await value.generateAndDownloadOperationalZip()
        XCTAssertEqual(p.counts, [1, 2, 0]); XCTAssertFalse(value.canGenerateOperationalReport)
        held.resolve(ExportAccessFixture.summary(from: from, to: to)); await task.value; XCTAssertTrue(value.canGenerateOperationalReport)
    }

    func testZipGenerationIsSingleFlight() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); let held = ExportAccessHeld<BusinessExportDownloadedFile>()
        p.fileHandler = { try await held.value() }; let task = Task { await value.generateAndDownloadOperationalZip() }
        await fulfillment(of: [held.entered], timeout: 3); await value.generateAndDownloadOperationalZip()
        XCTAssertEqual(p.fileCalls, 1); held.resolve(ExportAccessFixture.file); await task.value
        XCTAssertNotNil(value.downloadedFile); XCTAssertFalse(value.isGenerating)
    }

    func testPeriodChangedDuringCatalogUsesLatestSelection() async {
        let p = ExportAccessRepository(); let value = model(p); let held = ExportAccessHeld<BusinessExportsCatalogResponse>()
        p.catalogHandler = { try await held.value() }; let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3); value.selectedPreset = .yesterday
        held.resolve(.init(exports: [ExportAccessFixture.descriptor])); await task.value
        XCTAssertEqual(value.summary?.period.from, value.periodFromString); XCTAssertEqual(value.summary?.period.to, value.periodToString)
        XCTAssertEqual(p.summaryCalls, 1)
    }

    func testPeriodChangedDuringSummaryReadsLatestWithoutPublishingOldData() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load()
        let held = ExportAccessHeld<BusinessOperationalSummaryResponse>(); let from = value.periodFromString; let to = value.periodToString
        p.summaryHandler = { _, _, _ in try await held.value() }; let task = Task { await value.loadSummary() }
        await fulfillment(of: [held.entered], timeout: 3); value.selectedPreset = .yesterday
        XCTAssertNil(value.summary); p.summaryHandler = nil; p.total = "42.00"
        held.resolve(ExportAccessFixture.summary(from: from, to: to)); await task.value
        XCTAssertEqual(p.summaryCalls, 3); XCTAssertEqual(value.summary?.period.from, value.periodFromString)
        XCTAssertEqual(value.summary?.totals.grandTotal.amount, "42.00")
    }

    func testPeriodAwayAndBackStillDiscardsEarlierRead() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load()
        let held = ExportAccessHeld<BusinessOperationalSummaryResponse>(); let from = value.periodFromString; let to = value.periodToString
        p.summaryHandler = { _, _, _ in try await held.value() }; let task = Task { await value.loadSummary() }
        await fulfillment(of: [held.entered], timeout: 3); value.selectedPreset = .yesterday; value.selectedPreset = .thisMonth
        p.summaryHandler = nil; p.total = "42.00"; held.resolve(ExportAccessFixture.summary(from: from, to: to)); await task.value
        XCTAssertEqual(p.summaryCalls, 3); XCTAssertEqual(value.summary?.totals.grandTotal.amount, "42.00")
    }

    func testPeriodChangeClearsSummaryZipAndChartsImmediately() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); await value.generateAndDownloadOperationalZip()
        XCTAssertFalse(value.chartPoints(for: .salesByDay).isEmpty)
        value.selectedPreset = .yesterday
        XCTAssertNil(value.summary); XCTAssertNil(value.downloadedFile); XCTAssertNil(value.successMessage)
        XCTAssertTrue(value.chartPoints(for: .salesByDay).isEmpty); XCTAssertFalse(value.canGenerateOperationalReport)
    }

    func testInactiveCustomDatesDoNotInvalidateCurrentReport() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); await value.generateAndDownloadOperationalZip()
        let before = value.summary; let file = value.downloadedFile
        value.customStartDate = date.addingTimeInterval(-86_400)
        value.customEndDate = date.addingTimeInterval(-86_400)
        XCTAssertEqual(value.summary, before); XCTAssertEqual(value.downloadedFile, file)
    }

    func testPeriodChangedDuringZipCannotPublishFileForOldSelection() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); let held = ExportAccessHeld<BusinessExportDownloadedFile>()
        p.fileHandler = { try await held.value() }; let task = Task { await value.generateAndDownloadOperationalZip() }
        await fulfillment(of: [held.entered], timeout: 3); value.selectedPreset = .yesterday; await value.loadSummary()
        held.resolve(ExportAccessFixture.file); await task.value
        XCTAssertNil(value.downloadedFile); XCTAssertNil(value.successMessage); XCTAssertNotNil(value.summary)
    }

    func testDenialFromPreviousPeriodAlsoConcealsCurrentPeriod() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); let held = ExportAccessHeld<BusinessExportDownloadedFile>()
        p.fileHandler = { try await held.value() }; let task = Task { await value.generateAndDownloadOperationalZip() }
        await fulfillment(of: [held.entered], timeout: 3); value.selectedPreset = .yesterday; await value.loadSummary()
        XCTAssertNotNil(value.summary); held.fail(forbidden); await task.value; hidden(value)
    }

    func testRefreshInvalidatesZipAlreadyInFlight() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); let held = ExportAccessHeld<BusinessExportDownloadedFile>()
        p.fileHandler = { try await held.value() }; let task = Task { await value.generateAndDownloadOperationalZip() }
        await fulfillment(of: [held.entered], timeout: 3); p.total = "42.00"; await value.load()
        held.resolve(ExportAccessFixture.file); await task.value
        XCTAssertNil(value.downloadedFile); XCTAssertEqual(value.summary?.totals.grandTotal.amount, "42.00")
    }

    func testClearingShareReferenceInvalidatesPendingDownload() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); let held = ExportAccessHeld<BusinessExportDownloadedFile>()
        p.fileHandler = { try await held.value() }; let task = Task { await value.generateAndDownloadOperationalZip() }
        await fulfillment(of: [held.entered], timeout: 3); value.clearDownloadedFile()
        held.resolve(ExportAccessFixture.file); await task.value
        XCTAssertNil(value.downloadedFile); XCTAssertNil(value.successMessage); XCTAssertTrue(value.canGenerateOperationalReport)
    }

    func testTransientReadFailuresPreserveAuthorizedSummary() async {
        for catalog in [true, false] {
            let p = ExportAccessRepository(); let value = model(p); await value.load(); let before = value.summary
            if catalog { p.catalogFailure = offline; await value.load() }
            else { p.summaryFailure = offline; await value.loadSummary() }
            XCTAssertFalse(value.isAccessDenied); XCTAssertEqual(value.summary, before)
            XCTAssertFalse(value.exports.isEmpty); XCTAssertNotNil(value.errorMessage)
        }
    }

    func testTransientZipFailureKeepsAuthorizedSummaryWithoutFile() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); p.fileFailure = offline
        await value.generateAndDownloadOperationalZip()
        XCTAssertFalse(value.isAccessDenied); XCTAssertNotNil(value.summary); XCTAssertNil(value.downloadedFile)
        XCTAssertNotNil(value.errorMessage); XCTAssertTrue(value.canGenerateOperationalReport)
    }

    func testInvalidPeriodBlocksAllRequestsAndClearsPriorData() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); await value.generateAndDownloadOperationalZip()
        let counts = p.counts; value.selectedPreset = .custom
        value.customEndDate = date.addingTimeInterval(86_400)
        await value.load(); await value.loadSummary(); await value.generateAndDownloadOperationalZip()
        XCTAssertEqual(p.counts, counts); XCTAssertNotNil(value.validationMessage)
        XCTAssertNil(value.summary); XCTAssertNil(value.downloadedFile)
    }

    func testMissingContextBlocksReadsAndDownloads() async {
        for missingOrg in [true, false] {
            let p = ExportAccessRepository(); let value = model(p, org: missingOrg ? "" : "org_test", branch: missingOrg ? "branch_test" : "")
            await value.load(); await value.loadSummary(); await value.generateAndDownloadOperationalZip()
            XCTAssertEqual(p.counts, [0, 0, 0]); XCTAssertNotNil(value.errorMessage); XCTAssertNil(value.summary)
        }
    }

    func testDownloadArgumentsMatchAuthorizedSummaryAndContext() async {
        let p = ExportAccessRepository(); let value = model(p); value.selectedPreset = .last7Days
        await value.load(); await value.generateAndDownloadOperationalZip()
        XCTAssertEqual(p.lastOrg, "org_test"); XCTAssertEqual(p.lastBranch, "branch_test")
        XCTAssertEqual(p.downloadPeriod, [value.periodFromString, value.periodToString, value.periodLabel])
        XCTAssertEqual(value.summary?.period.from, p.downloadPeriod.first)
        XCTAssertEqual(value.downloadedFile, ExportAccessFixture.file); XCTAssertEqual(p.legacyCalls, 0)
    }

    func testDailyAliasUsesGuardedOperationalExport() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); await value.generateAndDownloadDailyZip()
        XCTAssertEqual(p.fileCalls, 1); XCTAssertEqual(p.legacyCalls, 0); XCTAssertNotNil(value.downloadedFile)
        value.recordAccessFailure(forbidden); await value.generateAndDownloadDailyZip(); hidden(value); XCTAssertEqual(p.fileCalls, 1)
    }

    func testCancelledCatalogCannotLeaveLoadingStateOrStartSummary() async {
        let p = ExportAccessRepository(); let value = model(p); let held = ExportAccessHeld<BusinessExportsCatalogResponse>()
        p.catalogHandler = { try await held.value() }; let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3); task.cancel()
        held.resolve(.init(exports: [ExportAccessFixture.descriptor])); await task.value
        XCTAssertFalse(value.isLoading); XCTAssertEqual(p.summaryCalls, 0); XCTAssertNil(value.summary)
        if case .loading = value.state { XCTFail("Cancelled catalogue must release its loading state") }
    }

    func testWrongPeriodDoesNotReplaceAuthorizedSummary() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); let before = value.summary
        p.summaryHandler = { _, _, _ in ExportAccessFixture.summary(from: "other", to: "other") }; await value.loadSummary()
        XCTAssertEqual(value.summary, before); XCTAssertFalse(value.isAccessDenied); XCTAssertNotNil(value.errorMessage)
    }

    func testTransientFailureForPreviousPeriodStillReadsLatestPeriod() async {
        let p = ExportAccessRepository(); let value = model(p); await value.load(); let held = ExportAccessHeld<BusinessOperationalSummaryResponse>()
        p.summaryHandler = { _, _, _ in try await held.value() }; let task = Task { await value.loadSummary() }
        await fulfillment(of: [held.entered], timeout: 3); value.selectedPreset = .yesterday; p.summaryHandler = nil
        held.fail(offline); await task.value
        XCTAssertEqual(value.summary?.period.from, value.periodFromString); XCTAssertNil(value.errorMessage); XCTAssertEqual(p.summaryCalls, 3)
    }
}

private enum ExportAccessFixture {
    static var descriptor: BusinessExportDescriptor { .init(id: "operational_test", kind: "operational_intelligent", title: "Informe de prueba") }
    static var file: BusinessExportDownloadedFile {
        .init(localURL: URL(fileURLWithPath: "/tmp/export-access-fixture.zip"), fileName: "fixture.zip", contentType: "application/zip", sizeBytes: 10)
    }
    static func summary(from: String, to: String, hasData: Bool = true, total: String = "11.50") -> BusinessOperationalSummaryResponse {
        let money = BusinessExportMoney(amount: total, currency: "USD")
        let zero = BusinessExportMoney(amount: "0.00", currency: "USD")
        return BusinessOperationalSummaryResponse(
            period: .init(from: from, to: to, label: "Prueba", timezone: "America/Guayaquil", isSingleDay: from == to, isPartialMonth: true, daysInPeriod: 1, daysWithData: hasData ? 1 : 0),
            hasData: hasData,
            totals: .init(saleCount: 1, closedSaleCount: 1, canceledSaleCount: 0, itemCount: 1, grandTotal: money, paidTotal: money, receivableTotal: zero, pendingReceivables: zero, pendingReceivablesCount: 0, cashInTotal: money, cashOutTotal: zero, netCashMovement: money, cashDifferenceTotal: zero, documentCount: 1, authorizedDocumentCount: 1, pendingDocumentCount: 0, taxTotal: zero),
            comparisons: [],
            charts: .init(salesByDay: [.init(date: from, label: from, saleCount: 1, grandTotal: money, paidTotal: money)], topItems: [], paymentStatuses: [], documentStatuses: [], cashMovementTypes: []),
            alerts: [], availableExports: ["zip"], recommendedSummary: ["Resumen de prueba"]
        )
    }
}

@MainActor
private final class ExportAccessHeld<Value> {
    let entered = XCTestExpectation(description: "Export request suspended")
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?
    func value() async throws -> Value {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending in continuation = pending; entered.fulfill() }
    }
    func resolve(_ value: Value) { finish(.success(value)) }
    func fail(_ error: Error) { finish(.failure(error)) }
    private func finish(_ result: Result<Value, Error>) { self.result = result; continuation?.resume(with: result); continuation = nil }
}

@MainActor
private final class ExportAccessRepository: BusinessExportsRepository {
    var catalogCalls = 0
    var summaryCalls = 0
    var fileCalls = 0
    var legacyCalls = 0
    var counts: [Int] { [catalogCalls, summaryCalls, fileCalls] }
    var catalogTitle = "Informe de prueba"
    var total = "11.50"
    var hasData = true
    var catalogFailure: APIError?
    var summaryFailure: APIError?
    var fileFailure: APIError?
    var catalogHandler: (() async throws -> BusinessExportsCatalogResponse)?
    var summaryHandler: ((String, String, String?) async throws -> BusinessOperationalSummaryResponse)?
    var fileHandler: (() async throws -> BusinessExportDownloadedFile)?
    var lastOrg: String?
    var lastBranch: String?
    var downloadPeriod: [String] = []

    func catalog(organizationId: String) async throws -> BusinessExportsCatalogResponse {
        catalogCalls += 1
        if let catalogHandler { return try await catalogHandler() }
        if let catalogFailure { throw catalogFailure }
        return .init(exports: [.init(id: "operational_test", kind: "operational_intelligent", title: catalogTitle)])
    }
    func operationalSummary(
        organizationId: String,
        branchId: String?,
        from: String,
        to: String,
        label: String?
    ) async throws -> BusinessOperationalSummaryResponse {
        summaryCalls += 1
        if let summaryHandler { return try await summaryHandler(from, to, label) }
        if let summaryFailure { throw summaryFailure }
        return ExportAccessFixture.summary(from: from, to: to, hasData: hasData, total: total)
    }
    func downloadOperationalZip(
        organizationId: String,
        branchId: String?,
        from: String,
        to: String,
        label: String?
    ) async throws -> BusinessExportDownloadedFile {
        fileCalls += 1; lastOrg = organizationId; lastBranch = branchId; downloadPeriod = [from, to, label ?? ""]
        if let fileHandler { return try await fileHandler() }
        if let fileFailure { throw fileFailure }
        return ExportAccessFixture.file
    }
    func downloadOperationalKardexCSV(
        organizationId: String,
        branchId: String,
        itemId: String,
        warehouseId: String?,
        from: String,
        to: String
    ) async throws -> BusinessExportDownloadedFile {
        legacyCalls += 1; throw APIError.transport("Unused test operation")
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
        legacyCalls += 1; throw APIError.transport("Unused test operation")
    }
    func downloadAccountantPackDraftZip(
        organizationId: String,
        branchId: String?,
        activityId: String?,
        year: Int,
        month: Int
    ) async throws -> BusinessExportDownloadedFile {
        legacyCalls += 1; throw APIError.transport("Unused test operation")
    }
    func dailyMetadata(
        organizationId: String,
        branchId: String?,
        businessDate: String?
    ) async throws -> BusinessExportGenerateResponse {
        legacyCalls += 1; throw APIError.transport("Unused test operation")
    }
    func generateDaily(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessExportGenerateRequest
    ) async throws -> BusinessExportGenerateResponse {
        legacyCalls += 1; throw APIError.transport("Unused test operation")
    }
    func downloadDailyZip(
        organizationId: String,
        branchId: String?,
        businessDate: String?
    ) async throws -> BusinessExportDownloadedFile {
        legacyCalls += 1; throw APIError.transport("Unused test operation")
    }
}
