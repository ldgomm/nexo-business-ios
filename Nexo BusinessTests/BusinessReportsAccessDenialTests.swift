import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessReportsAccessDenialTests: XCTestCase {
    private let offline = BusinessReportsAccessError.transport("Offline")
    private var denials: [Error] {
        [BusinessReportsAccessError.backendRejected(401), BusinessReportsAccessError.backendRejected(403),
         BusinessReportsAccessError.unauthenticated, APIError.missingAccessToken,
         APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil),
         BusinessReportsAccessError.backendRejected(401).failure,
         BusinessReportsAccessError.backendRejected(403).failure]
    }
    private func hidden<T>(_ model: BusinessReportPresentation<T>, file: StaticString = #filePath, line: UInt = #line) where T: Equatable & Sendable {
        XCTAssertTrue(model.isAccessDenied, file: file, line: line)
        XCTAssertNil(model.currentValue, file: file, line: line)
        XCTAssertEqual(model.state, .failed(BusinessReportReadBoundary.restricted), file: file, line: line)
    }

    func testCatalogueDenialsConcealPreviouslyLoadedDefinitionsAndParameters() async {
        for error in denials {
            let p = ReportsAccessRepository(); let model = BusinessReportsViewModel(repository: p)
            await model.load(context: ReportsAccessFixture.context())
            model.setAuthorisedParameter(key: "country", value: "EC"); XCTAssertEqual(model.selectedParameters["country"], "EC")
            p.catalogueError = error; await model.load(context: ReportsAccessFixture.context())
            hidden(model); XCTAssertTrue(model.selectedParameters.isEmpty)
        }
    }

    func testPaginationDenialsConcealAlreadyLoadedPages() async {
        for error in denials {
            let p = ReportsAccessRepository(); let model = BusinessReportsViewModel(repository: p)
            await model.load(context: ReportsAccessFixture.context())
            p.catalogueError = error; await model.loadNextPage(context: ReportsAccessFixture.context())
            hidden(model); XCTAssertEqual(p.catalogueCalls, 2)
        }
    }

    func testDailyDenialsRemoveSnapshotMetricsAndAmounts() async {
        for error in denials {
            let p = ReportsAccessRepository(); let model = DailyFinanceViewModel(repository: p)
            await model.load(businessDate: "2026-09-11", context: ReportsAccessFixture.context()); XCTAssertNotNil(model.currentSnapshot)
            p.dailyError = error; await model.load(businessDate: "2026-09-11", context: ReportsAccessFixture.context()); hidden(model)
        }
    }

    func testDrillDownDenialsRemoveExistingLineage() async {
        for error in denials {
            let p = ReportsAccessRepository(); let model = ReportDrillDownViewModel(repository: p)
            await model.load(snapshotId: "snapshot", lineId: "cash", context: ReportsAccessFixture.context()); XCTAssertNotNil(model.currentValue)
            p.drillError = error; await model.load(snapshotId: "snapshot", lineId: "cash", context: ReportsAccessFixture.context()); hidden(model)
        }
    }

    func testExportRequestDenialsRemoveOldDelivery() async {
        for error in denials {
            let p = ReportsAccessRepository(); let model = ReportExportViewModel(repository: p)
            await model.refresh(id: "job", context: ReportsAccessFixture.context()); XCTAssertNotNil(model.currentValue?.deliveryURL)
            p.requestError = error; await model.request(ReportsAccessFixture.request(), context: ReportsAccessFixture.context()); hidden(model)
        }
    }

    func testExportPollDenialsRemoveOldDelivery() async {
        for error in denials {
            let p = ReportsAccessRepository(); let model = ReportExportViewModel(repository: p)
            await model.refresh(id: "job", context: ReportsAccessFixture.context())
            p.jobError = error; await model.refresh(id: "job", context: ReportsAccessFixture.context()); hidden(model)
        }
    }

    func testSecurityScopeErrorsConcealAllComposedConsumers() async {
        let errors: [BusinessReportsAccessError] = [.crossTenantResponse, .crossActorResponse, .staleSecurityRevision, .missingSensitiveField("salary")]
        for error in errors {
            let p = ReportsAccessRepository(); let group = BusinessReportsComposition(repository: p).makeViewModels(); let context = ReportsAccessFixture.context()
            await group.reports.load(context: context); await group.dailyFinance.load(businessDate: "2026-09-11", context: context)
            await group.drillDown.load(snapshotId: "snapshot", lineId: "cash", context: context); await group.export.refresh(id: "job", context: context)
            p.catalogueError = error; await group.reports.load(context: context)
            hidden(group.reports); hidden(group.dailyFinance); hidden(group.drillDown); hidden(group.export)
        }
    }

    func testMissingLocalReadOrExportPermissionNeverCallsRepository() async {
        let p = ReportsAccessRepository(); let group = BusinessReportsComposition(repository: p).makeViewModels()
        let context = ReportsAccessFixture.context(permissions: [])
        await group.reports.load(context: context); await group.dailyFinance.load(businessDate: "2026-09-11", context: context)
        await group.drillDown.load(snapshotId: "snapshot", lineId: "cash", context: context)
        await group.export.request(ReportsAccessFixture.request(), context: context); await group.export.refresh(id: "job", context: context)
        XCTAssertEqual(p.totalCalls, 0); hidden(group.reports); hidden(group.dailyFinance); hidden(group.drillDown); hidden(group.export)
    }

    func testOrdinaryCatalogueTransportFailureKeepsOnlySameContextData() async {
        let p = ReportsAccessRepository(); let model = BusinessReportsViewModel(repository: p); let context = ReportsAccessFixture.context()
        await model.load(context: context); let previous = model.currentCatalogue
        p.catalogueError = offline; await model.load(context: context)
        XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.currentCatalogue, previous)
        if case .stale = model.state {} else { XCTFail("Expected a transport-only stale state") }
        await model.load(context: ReportsAccessFixture.context(actor: "other")); XCTAssertNil(model.currentCatalogue)
    }

    func testDailyTransportFailureCannotReuseAnotherDate() async {
        let p = ReportsAccessRepository(); let model = DailyFinanceViewModel(repository: p); let context = ReportsAccessFixture.context()
        await model.load(businessDate: "2026-09-11", context: context)
        p.dailyError = offline; await model.load(businessDate: "2026-09-11", context: context)
        XCTAssertNotNil(model.currentSnapshot)
        await model.load(businessDate: "2026-09-12", context: context); XCTAssertNil(model.currentSnapshot)
    }

    func testEverySecurityContextChangeInvalidatesSiblingData() async {
        let contexts = [ReportsAccessFixture.context(tenant: "other"), ReportsAccessFixture.context(actor: "other"),
            ReportsAccessFixture.context(session: "other"), ReportsAccessFixture.context(revision: "other"),
            ReportsAccessFixture.context(tokenSuffix: String(repeating: "o", count: 4)), ReportsAccessFixture.context(permissions: ["reports.read"]),
            ReportsAccessFixture.context(capabilities: ["reports", "other"]), ReportsAccessFixture.context(fields: ["other"]),
            ReportsAccessFixture.context(verticals: ["other"])]
        for next in contexts {
            let p = ReportsAccessRepository(); let group = BusinessReportsComposition(repository: p).makeViewModels()
            await group.dailyFinance.load(businessDate: "2026-09-11", context: ReportsAccessFixture.context())
            await group.export.refresh(id: "job", context: ReportsAccessFixture.context())
            await group.reports.load(context: next)
            XCTAssertNil(group.dailyFinance.currentValue); XCTAssertNil(group.export.currentValue)
        }
    }

    func testSiblingDenialInvalidatesAllPendingSuccessfulResponses() async {
        let p = ReportsAccessRepository(); let group = BusinessReportsComposition(repository: p).makeViewModels(); let context = ReportsAccessFixture.context()
        let daily = ReportsAccessHeld<BusinessReportSnapshot>(); let drill = ReportsAccessHeld<BusinessReportDrillDown>(); let job = ReportsAccessHeld<BusinessReportExportJob>()
        p.dailyHandler = { _ in try await daily.value() }; p.drillHandler = { _, _ in try await drill.value() }; p.jobHandler = { _ in try await job.value() }
        let first = Task { await group.dailyFinance.load(businessDate: "2026-09-11", context: context) }
        let second = Task { await group.drillDown.load(snapshotId: "snapshot", lineId: "cash", context: context) }
        let third = Task { await group.export.refresh(id: "job", context: context) }
        await fulfillment(of: [daily.entered, drill.entered, job.entered], timeout: 3)
        p.catalogueError = BusinessReportsAccessError.backendRejected(403); await group.reports.load(context: context)
        daily.resolve(ReportsAccessFixture.snapshot()); drill.resolve(ReportsAccessFixture.drill()); job.resolve(ReportsAccessFixture.job())
        await first.value; await second.value; await third.value
        hidden(group.dailyFinance); hidden(group.drillDown); hidden(group.export)
    }

    func testRecoveringOneConsumerDoesNotRestoreSiblingCachedValues() async {
        let p = ReportsAccessRepository(); let group = BusinessReportsComposition(repository: p).makeViewModels(); let context = ReportsAccessFixture.context()
        await group.reports.load(context: context); group.reports.setAuthorisedParameter(key: "country", value: "EC")
        await group.dailyFinance.load(businessDate: "2026-09-11", context: context); await group.export.refresh(id: "job", context: context)
        p.jobError = BusinessReportsAccessError.backendRejected(403); await group.export.refresh(id: "job", context: context)
        await group.reports.load(context: context)
        XCTAssertFalse(group.reports.isAccessDenied); XCTAssertNotNil(group.reports.currentCatalogue)
        XCTAssertNil(group.dailyFinance.currentValue); XCTAssertNil(group.export.currentValue); XCTAssertTrue(group.reports.selectedParameters.isEmpty)
    }

    func testFailedRecoveryRetainsConcealmentForTransportAndDecoding() async {
        for failure in [offline, .malformedResponse, .backendRejected(503)] {
            let p = ReportsAccessRepository(); let model = BusinessReportsViewModel(repository: p); let context = ReportsAccessFixture.context()
            await model.load(context: context); p.catalogueError = BusinessReportsAccessError.backendRejected(403); await model.load(context: context)
            p.catalogueError = failure; await model.load(context: context); hidden(model)
        }
    }

    func testLateCatalogueResultsCannotChangeNewActorState() async {
        for failure in [nil, BusinessReportsAccessError.backendRejected(403), offline] as [BusinessReportsAccessError?] {
            let p = ReportsAccessRepository(); let model = BusinessReportsViewModel(repository: p)
            let held = ReportsAccessHeld<BusinessReportCatalogue>(); p.catalogueHandler = { _ in try await held.value() }
            let old = Task { await model.load(context: ReportsAccessFixture.context()) }; await fulfillment(of: [held.entered], timeout: 3)
            p.catalogueHandler = nil; p.catalogue = ReportsAccessFixture.catalogue(title: "New actor")
            await model.load(context: ReportsAccessFixture.context(actor: "other"))
            if let failure { held.fail(failure) } else { held.resolve(ReportsAccessFixture.catalogue(title: "Old actor")) }
            await old.value
            XCTAssertEqual(model.currentCatalogue?.definitions.first?.title, "New actor"); XCTAssertFalse(model.isAccessDenied)
        }
    }

    func testNewDailyDateWinsOverOldSuccessAndFailure() async {
        for failure in [nil, BusinessReportsAccessError.backendRejected(403), offline] as [BusinessReportsAccessError?] {
            let p = ReportsAccessRepository(); let model = DailyFinanceViewModel(repository: p); let context = ReportsAccessFixture.context()
            let held = ReportsAccessHeld<BusinessReportSnapshot>(); p.dailyHandler = { _ in try await held.value() }
            let old = Task { await model.load(businessDate: "2026-09-11", context: context) }; await fulfillment(of: [held.entered], timeout: 3)
            p.dailyHandler = nil; await model.load(businessDate: "2026-09-12", context: context)
            if let failure { held.fail(failure) } else { held.resolve(ReportsAccessFixture.snapshot()) }
            await old.value
            XCTAssertEqual(model.currentSnapshot?.parameters["business_date"], "2026-09-12"); XCTAssertFalse(model.isAccessDenied)
        }
    }

    func testCatalogueAndDailyDuplicatesAreSingleFlight() async {
        let p = ReportsAccessRepository(); let group = BusinessReportsComposition(repository: p).makeViewModels(); let context = ReportsAccessFixture.context()
        let catalogue = ReportsAccessHeld<BusinessReportCatalogue>(); let daily = ReportsAccessHeld<BusinessReportSnapshot>()
        p.catalogueHandler = { _ in try await catalogue.value() }; p.dailyHandler = { _ in try await daily.value() }
        let first = Task { await group.reports.load(context: context) }; let second = Task { await group.dailyFinance.load(businessDate: "2026-09-11", context: context) }
        await fulfillment(of: [catalogue.entered, daily.entered], timeout: 3)
        await group.reports.load(context: context); await group.dailyFinance.load(businessDate: "2026-09-11", context: context)
        XCTAssertEqual(p.catalogueCalls, 1); XCTAssertEqual(p.dailyCalls, 1)
        catalogue.resolve(ReportsAccessFixture.catalogue()); daily.resolve(ReportsAccessFixture.snapshot())
        await first.value; await second.value
    }

    func testPagesMergeWithoutDuplicateIdentitiesAndStopRepeatedCursor() async {
        let p = ReportsAccessRepository(); let model = BusinessReportsViewModel(repository: p); let context = ReportsAccessFixture.context()
        await model.load(context: context); p.catalogue = ReportsAccessFixture.catalogue(title: "Updated")
        await model.loadNextPage(context: context)
        XCTAssertEqual(model.currentCatalogue?.definitions.count, 1)
        XCTAssertEqual(model.currentCatalogue?.definitions.first?.title, "Updated"); XCTAssertNil(model.currentCatalogue?.nextCursor)
        await model.loadNextPage(context: context); XCTAssertEqual(p.catalogueCalls, 2)
    }

    func testDifferentCatalogueRevisionCannotMergePages() async {
        let p = ReportsAccessRepository(); let model = BusinessReportsViewModel(repository: p); let context = ReportsAccessFixture.context()
        await model.load(context: context); p.catalogue = ReportsAccessFixture.catalogue(version: "other")
        await model.loadNextPage(context: context); hidden(model)
    }

    func testLatePaginationCannotRevokeFreshCatalogue() async {
        let p = ReportsAccessRepository(); let model = BusinessReportsViewModel(repository: p); let context = ReportsAccessFixture.context()
        await model.load(context: context)
        let held = ReportsAccessHeld<BusinessReportCatalogue>(); p.catalogueHandler = { _ in try await held.value() }
        let old = Task { await model.loadNextPage(context: context) }; await fulfillment(of: [held.entered], timeout: 3)
        p.catalogueHandler = nil; await model.load(context: context)
        held.fail(BusinessReportsAccessError.backendRejected(403)); await old.value
        XCTAssertNotNil(model.currentCatalogue); XCTAssertFalse(model.isAccessDenied)
    }

    func testParametersRequireAnAuthorizedDefinitionAndAllowedValue() async {
        let p = ReportsAccessRepository(); let model = BusinessReportsViewModel(repository: p)
        model.setAuthorisedParameter(key: "country", value: "EC"); XCTAssertTrue(model.selectedParameters.isEmpty)
        await model.load(context: ReportsAccessFixture.context())
        model.setAuthorisedParameter(key: "unknown", value: "secret"); model.setAuthorisedParameter(key: "country", value: "US")
        XCTAssertTrue(model.selectedParameters.isEmpty)
        model.setAuthorisedParameter(key: "country", value: "EC"); XCTAssertEqual(model.selectedParameters, ["country": "EC"])
        model.clearParameters(); XCTAssertTrue(model.selectedParameters.isEmpty)
    }

    func testUnauthorizedCatalogueDefinitionDoesNotExposeRows() async {
        let p = ReportsAccessRepository(); let model = BusinessReportsViewModel(repository: p)
        let definition = BusinessReportDefinition(id: "sensitive", version: "1", title: "Sensitive", canonicalModule: "payroll", sourceOwner: "workforce", requiredSensitiveFields: ["salary"])
        p.catalogue = .init(catalogueVersion: "1", definitions: [definition], nextCursor: nil, pageSize: 50, retainedUntil: nil)
        await model.load(context: ReportsAccessFixture.context()); hidden(model)
    }

    func testDailyWrongDateCannotRecoverDeniedAccess() async {
        let p = ReportsAccessRepository(); let model = DailyFinanceViewModel(repository: p); let context = ReportsAccessFixture.context()
        p.dailyError = BusinessReportsAccessError.backendRejected(403); await model.load(businessDate: "2026-09-11", context: context)
        p.dailyError = nil; p.dailyHandler = { _ in ReportsAccessFixture.snapshot(date: "2026-09-10") }
        await model.load(businessDate: "2026-09-11", context: context); hidden(model)
    }

    func testDailyPreservesEmptyPartialAndStaleServerStates() async {
        let p = ReportsAccessRepository(); let model = DailyFinanceViewModel(repository: p); let context = ReportsAccessFixture.context()
        for kind in 0..<3 {
            p.dailyHandler = { date in ReportsAccessFixture.snapshot(date: date, empty: kind == 0, partial: kind == 1, stale: kind == 2) }
            await model.load(businessDate: "2026-09-11", context: context)
            switch (kind, model.state) {
            case (0, .empty), (1, .partial(_, _)), (2, .stale(_, _)): break
            default: XCTFail("Server states must remain distinct")
            }
            if kind != 0 { XCTAssertEqual(model.currentSnapshot?.metrics.first?.authoritativeValue, "123.45") }
        }
    }

    func testDrillDownRequiresMatchingSnapshotLineAndRealLineage() async {
        let p = ReportsAccessRepository(); let model = ReportDrillDownViewModel(repository: p); let context = ReportsAccessFixture.context()
        for value in [ReportsAccessFixture.drill(snapshot: "other"), ReportsAccessFixture.drill(line: "other"), ReportsAccessFixture.drill(complete: false)] {
            p.drillHandler = { _, _ in value }
            await model.load(snapshotId: "snapshot", lineId: "cash", context: context); XCTAssertNil(model.currentValue)
        }
        p.drillHandler = nil; await model.load(snapshotId: "snapshot", lineId: "cash", context: context)
        XCTAssertNotNil(model.currentValue); XCTAssertFalse(model.isAccessDenied)
    }

    func testNewDrillLineSupersedesOldLineResponse() async {
        let p = ReportsAccessRepository(); let model = ReportDrillDownViewModel(repository: p); let context = ReportsAccessFixture.context()
        let held = ReportsAccessHeld<BusinessReportDrillDown>(); p.drillHandler = { _, _ in try await held.value() }
        let old = Task { await model.load(snapshotId: "snapshot", lineId: "cash", context: context) }; await fulfillment(of: [held.entered], timeout: 3)
        p.drillHandler = nil; await model.load(snapshotId: "snapshot", lineId: "sales", context: context)
        held.resolve(ReportsAccessFixture.drill()); await old.value
        XCTAssertEqual(model.currentValue?.lineId, "sales")
    }

    func testPostAcknowledgementCannotRecoverBeforeAuthorizedJobRead() async {
        let p = ReportsAccessRepository(); let model = ReportExportViewModel(repository: p); let context = ReportsAccessFixture.context()
        p.jobError = BusinessReportsAccessError.backendRejected(403); await model.refresh(id: "job", context: context)
        p.jobError = nil; let held = ReportsAccessHeld<BusinessReportExportJob>(); p.jobHandler = { _ in try await held.value() }
        let task = Task { await model.request(ReportsAccessFixture.request(), context: context) }; await fulfillment(of: [held.entered], timeout: 3)
        hidden(model); XCTAssertEqual(p.requestCalls, 1)
        held.resolve(ReportsAccessFixture.job()); await task.value
        XCTAssertFalse(model.isAccessDenied); XCTAssertNotNil(model.currentValue?.deliveryURL)
    }

    func testWrongPostIntentCannotStartAJobRead() async {
        let p = ReportsAccessRepository(); let model = ReportExportViewModel(repository: p)
        p.requestJob = ReportsAccessFixture.job(intent: "other")
        await model.request(ReportsAccessFixture.request(), context: ReportsAccessFixture.context())
        hidden(model); XCTAssertEqual(p.jobCalls, 0)
    }

    func testExportJobMustMatchRequestedIdentityAndIntent() async {
        for value in [ReportsAccessFixture.job(id: "other"), ReportsAccessFixture.job(intent: "other")] {
            let p = ReportsAccessRepository(); let model = ReportExportViewModel(repository: p)
            p.jobHandler = { _ in value }
            await model.request(ReportsAccessFixture.request(), context: ReportsAccessFixture.context()); hidden(model)
        }
    }

    func testFailedJobReadCannotRecoverAfterSuccessfulPost() async {
        let p = ReportsAccessRepository(); let model = ReportExportViewModel(repository: p); let context = ReportsAccessFixture.context()
        p.jobError = BusinessReportsAccessError.backendRejected(403); await model.refresh(id: "job", context: context)
        p.jobError = offline; await model.request(ReportsAccessFixture.request(), context: context); hidden(model)
        XCTAssertEqual(p.requestCalls, 1)
    }

    func testPendingExpiredAndFailedJobsCannotExposeDeliveryUrls() async {
        for state in [BusinessReportExportState.requested, .queued, .generating, .expired, .failed] {
            let p = ReportsAccessRepository(); let model = ReportExportViewModel(repository: p)
            p.jobHandler = { id in ReportsAccessFixture.job(id: id, state: state) }
            await model.refresh(id: "job", context: ReportsAccessFixture.context())
            XCTAssertNil(model.currentValue?.deliveryURL)
            if state == .expired || state == .failed { XCTAssertNil(model.currentValue) }
        }
    }

    func testAvailableJobWithoutFormulaSafetyCannotExposeDelivery() async {
        let p = ReportsAccessRepository(); let model = ReportExportViewModel(repository: p)
        p.jobHandler = { id in ReportsAccessFixture.job(id: id, formulaSafe: false) }
        await model.refresh(id: "job", context: ReportsAccessFixture.context()); hidden(model)
    }

    func testRepeatedExportIntentDoesNotDuplicatePost() async {
        let p = ReportsAccessRepository(); let model = ReportExportViewModel(repository: p); let context = ReportsAccessFixture.context()
        let held = ReportsAccessHeld<BusinessReportExportJob>(); p.requestHandler = { try await held.value() }
        let first = Task { await model.request(ReportsAccessFixture.request(), context: context) }; await fulfillment(of: [held.entered], timeout: 3)
        await model.request(ReportsAccessFixture.request(), context: context); XCTAssertEqual(p.requestCalls, 1)
        held.resolve(ReportsAccessFixture.job()); await first.value; XCTAssertEqual(p.jobCalls, 1)
    }

    func testLateExportPollCannotReplaceANewJob() async {
        let p = ReportsAccessRepository(); let model = ReportExportViewModel(repository: p); let context = ReportsAccessFixture.context()
        let held = ReportsAccessHeld<BusinessReportExportJob>(); p.jobHandler = { _ in try await held.value() }
        let old = Task { await model.refresh(id: "old", context: context) }; await fulfillment(of: [held.entered], timeout: 3)
        p.jobHandler = nil; await model.refresh(id: "new", context: context)
        held.resolve(ReportsAccessFixture.job(id: "old")); await old.value
        XCTAssertEqual(model.currentValue?.id, "new")
    }

    func testOldCompletionCannotStopAnotherDailyRequest() async {
        let p = ReportsAccessRepository(); let model = DailyFinanceViewModel(repository: p); let context = ReportsAccessFixture.context()
        let old = ReportsAccessHeld<BusinessReportSnapshot>(); let current = ReportsAccessHeld<BusinessReportSnapshot>()
        p.dailyHandler = { _ in try await old.value() }
        let first = Task { await model.load(businessDate: "2026-09-11", context: context) }; await fulfillment(of: [old.entered], timeout: 3)
        p.dailyHandler = { _ in try await current.value() }
        let second = Task { await model.load(businessDate: "2026-09-12", context: context) }; await fulfillment(of: [current.entered], timeout: 3)
        old.resolve(ReportsAccessFixture.snapshot()); await first.value; XCTAssertTrue(model.isLoading); XCTAssertNil(model.currentValue)
        current.resolve(ReportsAccessFixture.snapshot(date: "2026-09-12")); await second.value; XCTAssertFalse(model.isLoading)
    }

    func testCancelledReadCannotPublishSuccessOrLateDenial() async {
        for failure in [nil, BusinessReportsAccessError.backendRejected(403)] as [BusinessReportsAccessError?] {
            let p = ReportsAccessRepository(); let model = BusinessReportsViewModel(repository: p)
            let held = ReportsAccessHeld<BusinessReportCatalogue>(); p.catalogueHandler = { _ in try await held.value() }
            let task = Task { await model.load(context: ReportsAccessFixture.context()) }; await fulfillment(of: [held.entered], timeout: 3)
            task.cancel(); if let failure { held.fail(failure) } else { held.resolve(ReportsAccessFixture.catalogue()) }
            await task.value; XCTAssertNil(model.currentValue); XCTAssertFalse(model.isAccessDenied); XCTAssertFalse(model.isLoading)
        }
    }

    func testConcealPreventsPendingReadFromReopeningSurface() async {
        let p = ReportsAccessRepository(); let model = ReportDrillDownViewModel(repository: p)
        let held = ReportsAccessHeld<BusinessReportDrillDown>(); p.drillHandler = { _, _ in try await held.value() }
        let task = Task { await model.load(snapshotId: "snapshot", lineId: "cash", context: ReportsAccessFixture.context()) }
        await fulfillment(of: [held.entered], timeout: 3); model.conceal(); held.resolve(ReportsAccessFixture.drill()); await task.value
        XCTAssertNil(model.currentValue); XCTAssertFalse(model.isLoading)
    }

    func testChangingSharedBoundaryDoesNotRecoverOldParametersOrRead() async {
        let p = ReportsAccessRepository(); let model = BusinessReportsViewModel(repository: p); let context = ReportsAccessFixture.context()
        await model.load(context: context); model.setAuthorisedParameter(key: "country", value: "EC")
        let held = ReportsAccessHeld<BusinessReportCatalogue>(); p.catalogueHandler = { _ in try await held.value() }
        let task = Task { await model.load(context: context) }; await fulfillment(of: [held.entered], timeout: 3)
        let boundary = BusinessReportReadBoundary(); boundary.bind(context); model.useAccessBoundary(boundary)
        p.catalogueHandler = nil; await model.load(context: context)
        held.resolve(ReportsAccessFixture.catalogue(title: "Old")); await task.value
        XCTAssertTrue(model.selectedParameters.isEmpty); XCTAssertEqual(model.currentCatalogue?.definitions.first?.title, "Report")
    }
}

@MainActor
private final class ReportsAccessHeld<Value> {
    let entered = XCTestExpectation(description: "Request suspended")
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?
    func value() async throws -> Value {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending in continuation = pending; entered.fulfill() }
    }
    func resolve(_ value: Value) { finish(.success(value)) }
    func fail(_ error: Error) { finish(.failure(error)) }
    private func finish(_ value: Result<Value, Error>) {
        result = value; continuation?.resume(with: value); continuation = nil
    }
}

@MainActor
private enum ReportsAccessFixture {
    static func context(tenant: String = "tenant", actor: String = "actor", session: String = "session", revision: String = "revision", tokenSuffix: String = String(repeating: "b", count: 4),
                        permissions: Set<String> = ["reports.read", "reports.drill-down", "reports.export"], capabilities: Set<String> = ["reports"],
                        fields: Set<String> = [], verticals: Set<String> = []) -> BusinessReportSecurityContext {
        .init(isAuthenticated: true, accessToken: String(repeating: "t", count: 12) + tokenSuffix,
              tenantId: tenant, actorId: actor, sessionId: session, securityRevision: revision,
              capabilities: capabilities, permissions: permissions, sensitiveFields: fields, availableVerticals: verticals)
    }
    static func catalogue(title: String = "Report", version: String = "1") -> BusinessReportCatalogue {
        .init(catalogueVersion: version, definitions: [
            .init(id: "daily-finance", version: "1", title: title, canonicalModule: "finance", sourceOwner: "finance",
                  parameters: [.init(key: "country", label: "Country", kind: .enumeration, required: false, allowedValues: ["EC"])])
        ], nextCursor: "next", pageSize: 50, retainedUntil: nil)
    }
    static func snapshot(date: String = "2026-09-11", empty: Bool = false, partial: Bool = false, stale: Bool = false) -> BusinessReportSnapshot {
        .init(reportDefinitionId: "daily-finance", reportDefinitionVersion: "1", snapshotId: "snapshot", snapshotVersion: "1",
              asOf: "2026-09-11T15:00:00Z", timezoneId: "America/Guayaquil", localeTag: "es-EC", currencyCode: "USD",
              parameters: ["business_date": date], immutable: true, checksum: "fixture-checksum", lines: [],
              metrics: empty ? [] : [.init(id: "cash", label: "Caja", authoritativeValue: "123.45", displayValue: "$123.45", equationLabel: nil,
                                          currencyCode: "USD", unitOfMeasureCode: nil, sourceReference: "cash")],
              budgetActualForecast: [], stale: stale, partial: partial, missingSections: partial ? ["forecast"] : [])
    }
    static func drill(snapshot: String = "snapshot", line: String = "cash", complete: Bool = true) -> BusinessReportDrillDown {
        .init(snapshotId: snapshot, lineId: line, sourceOwner: "cash", canonicalSource: complete ? "cash" : "",
              asOf: "2026-09-11T15:00:00Z", timezoneId: "America/Guayaquil", lines: [],
              evidence: complete ? [.init(id: "evidence", kind: .sourceFact, canonicalOwner: "cash", canonicalReference: "cash", checksum: nil, retainedUntil: nil)] : [],
              complete: complete, missingReason: nil)
    }
    static func request() -> BusinessReportExportRequest {
        .init(logicalIntentId: "intent", reportDefinitionId: "daily-finance", snapshotId: "snapshot", format: .csv, parameters: ["business_date": "2026-09-11"], formulaSafeRequired: true)
    }
    static func job(id: String = "job", intent: String = "intent", state: BusinessReportExportState = .available, formulaSafe: Bool = true) -> BusinessReportExportJob {
        .init(id: id, logicalIntentId: intent, state: state,
              manifest: .init(format: .csv, checksum: "fixture-checksum", rowCount: 1, byteCount: 100, partCount: 1, formulaSafe: formulaSafe,
                              generatedAt: "2026-09-11T15:00:00Z", expiresAt: "2026-09-12T15:00:00Z"),
              deliveryURL: "https://example.invalid/" + id + ".csv", failureCode: nil, failureMessage: nil)
    }
}

@MainActor
private final class ReportsAccessRepository: BusinessReportsRepository {
    var catalogueCalls = 0; var dailyCalls = 0; var drillCalls = 0; var requestCalls = 0; var jobCalls = 0
    var totalCalls: Int { catalogueCalls + dailyCalls + drillCalls + requestCalls + jobCalls }
    var catalogue = ReportsAccessFixture.catalogue()
    var requestJob = ReportsAccessFixture.job()
    var catalogueError: Error?; var dailyError: Error?; var drillError: Error?; var requestError: Error?; var jobError: Error?
    var catalogueHandler: ((String?) async throws -> BusinessReportCatalogue)?
    var dailyHandler: ((String) async throws -> BusinessReportSnapshot)?
    var drillHandler: ((String, String) async throws -> BusinessReportDrillDown)?
    var requestHandler: (() async throws -> BusinessReportExportJob)?
    var jobHandler: ((String) async throws -> BusinessReportExportJob)?

    func fetchCatalogue(
        context: BusinessReportSecurityContext,
        cursor: String?,
        pageSize: Int
    ) async throws -> BusinessReportCatalogue {
        catalogueCalls += 1
        if let catalogueHandler { return try await catalogueHandler(cursor) }
        if let catalogueError { throw catalogueError }; return catalogue
    }
    func fetchSnapshot(
        reportDefinitionId: String,
        parameters: [String: String],
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportSnapshot {
        throw BusinessReportsAccessError.transport("Unused test operation")
    }
    func fetchDailyFinance(
        businessDate: String,
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportSnapshot {
        dailyCalls += 1
        if let dailyHandler { return try await dailyHandler(businessDate) }
        if let dailyError { throw dailyError }; return ReportsAccessFixture.snapshot(date: businessDate)
    }
    func fetchDrillDown(
        snapshotId: String,
        lineId: String,
        cursor: String?,
        pageSize: Int,
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportDrillDown {
        drillCalls += 1
        if let drillHandler { return try await drillHandler(snapshotId, lineId) }
        if let drillError { throw drillError }; return ReportsAccessFixture.drill(snapshot: snapshotId, line: lineId)
    }
    func requestExport(
        _ request: BusinessReportExportRequest,
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportExportJob {
        requestCalls += 1
        if let requestHandler { return try await requestHandler() }
        if let requestError { throw requestError }; return requestJob
    }
    func fetchExportJob(
        id: String,
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportExportJob {
        jobCalls += 1
        if let jobHandler { return try await jobHandler(id) }
        if let jobError { throw jobError }; return ReportsAccessFixture.job(id: id)
    }
}
