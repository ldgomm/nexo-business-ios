import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessFinanceControlAccessDenialTests: XCTestCase {
    private let scope = BusinessFinanceControlScope(organizationId: "org_synthetic", branchId: "branch_1", activityId: "activity_1")
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Acceso restringido", requestId: nil)
    private let offline = APIError.transport("Sin conexión")
    private var denials: [APIError] {
        [forbidden, .missingAccessToken, .server(statusCode: 401, code: nil, message: "Sesión requerida", requestId: nil)]
    }

    private func model(_ repository: FinanceControlAccessRepository, scope: BusinessFinanceControlScope? = nil,
                       permissions: Set<String> = ["*"]) -> BusinessFinanceControlViewModel {
        BusinessFinanceControlViewModel(scope: scope ?? self.scope, effectivePermissions: permissions, repository: repository)
    }

    private func concealed(_ model: BusinessFinanceControlViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(model.snapshot, file: file, line: line)
        for surface in BusinessFinanceControlSurface.allCases {
            XCTAssertNil(model.authorizedSnapshot(for: surface, contextID: model.contextID), file: file, line: line)
        }
        XCTAssertNil(model.movement(id: "movement_1", contextID: model.contextID), file: file, line: line)
        XCTAssertFalse(model.allows(.uploadHistoricalImport), file: file, line: line)
        XCTAssertFalse(model.allows(.previewHistoricalImport), file: file, line: line)
        XCTAssertFalse(model.allows(.reviewReconciliation), file: file, line: line)
    }

    func testEveryAccessDenialConcealsAllDetailsAndActionCapabilities() async {
        for error in denials {
            let repository = FinanceControlAccessRepository(); let model = model(repository)
            await model.load(); XCTAssertNotNil(model.snapshot); XCTAssertTrue(model.allows(.uploadHistoricalImport))
            repository.failure = error; await model.load(); concealed(model)
            XCTAssertTrue(model.isAccessDenied); XCTAssertEqual(model.errorMessage, BusinessReadAccessState.restrictedMessage)
            XCTAssertFalse(model.isLoading)
        }
    }

    func testRefreshWithdrawsPreviousRowsAndActionsBeforeAwaitingNewRead() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        await model.load(); let held = FinanceControlAccessHeld<BusinessFinanceControlSnapshot>()
        repository.handler = { _ in try await held.value() }
        let task = Task { await model.load() }; await fulfillment(of: [held.entered], timeout: 3)
        concealed(model); XCTAssertTrue(model.isLoading)
        held.resolve(repository.snapshot); await task.value
        XCTAssertEqual(model.snapshot, repository.snapshot); XCTAssertTrue(model.allows(.uploadHistoricalImport))
    }

    func testFreshAuthorizedReadRecoversAllSurfacesAfterDenial() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        repository.failure = forbidden; await model.load(); XCTAssertTrue(model.isAccessDenied)
        repository.failure = nil; await model.loadIfNeeded()
        XCTAssertFalse(model.isAccessDenied); XCTAssertNil(model.errorMessage)
        for surface in BusinessFinanceControlSurface.allCases {
            XCTAssertEqual(model.authorizedSnapshot(for: surface, contextID: model.contextID), repository.snapshot)
        }
        XCTAssertEqual(repository.requestedScopes, [scope, scope])
    }

    func testTransportFailureCannotRecoverADeniedSnapshot() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        repository.failure = forbidden; await model.load()
        repository.failure = offline; await model.loadIfNeeded()
        concealed(model); XCTAssertTrue(model.isAccessDenied); XCTAssertNotNil(model.errorMessage)
    }

    func testInvalidSnapshotCannotRecoverDeniedAccess() async {
        let invalid: [BusinessFinanceControlSnapshot] = [
            BusinessFinanceControlTestFixtures.snapshot(organizationId: "other_org"),
            BusinessFinanceControlTestFixtures.snapshot(accountingStatus: .accountingPosted),
            BusinessFinanceControlTestFixtures.snapshot(authoritativeAccounting: true),
            BusinessFinanceControlTestFixtures.snapshot(functionalCurrency: ""),
            BusinessFinanceControlTestFixtures.snapshot(amountCurrency: "GBP"),
            BusinessFinanceControlTestFixtures.snapshot(maskedExternalReference: "unmasked-reference")
        ]
        for snapshot in invalid {
            let repository = FinanceControlAccessRepository(); let model = model(repository)
            repository.failure = forbidden; await model.load()
            repository.failure = nil; repository.snapshot = snapshot; await model.load()
            concealed(model); XCTAssertTrue(model.isAccessDenied)
        }
    }

    func testBlockedAndPendingAvailabilityCannotRecoverDeniedAccess() async {
        for availability in [BusinessFinanceAvailability.blocked, .runtimePending] {
            let repository = FinanceControlAccessRepository(); let model = model(repository)
            repository.failure = forbidden; await model.load()
            repository.failure = nil; repository.snapshot = FinanceControlAccessFixture.copy(repository.snapshot, availability: availability)
            await model.load(); concealed(model); XCTAssertTrue(model.isAccessDenied)
        }
    }

    func testPartialAvailabilityPreservesExactlyTheBackendValues() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        repository.snapshot = FinanceControlAccessFixture.copy(repository.snapshot, availability: .partial)
        await model.load()
        XCTAssertEqual(model.snapshot, repository.snapshot); XCTAssertFalse(model.isAccessDenied)
        XCTAssertEqual(model.snapshot?.coverage.readinessDecision, "BLOCKED")
        XCTAssertEqual(model.snapshot?.reconciliation.exactDifference.decimalValue, "0.00")
    }

    func testEmptyAuthorizedReadRecoversWithoutInventingRowsOrAggregates() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        repository.failure = forbidden; await model.load(); repository.failure = nil
        repository.snapshot = FinanceControlAccessFixture.copy(repository.snapshot, empty: true)
        await model.load()
        XCTAssertFalse(model.isAccessDenied); XCTAssertEqual(model.snapshot, repository.snapshot)
        XCTAssertTrue(model.snapshot?.movements.isEmpty == true)
        XCTAssertEqual(model.snapshot?.coverage.unresolvedCount, 2)
    }

    func testConcealDoesNotLiftDenialOrCreateAnAuthorizedCacheEntry() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        repository.failure = forbidden; await model.load(); model.conceal(); concealed(model)
        XCTAssertTrue(model.isAccessDenied)
        await model.loadIfNeeded(); XCTAssertEqual(repository.requestedScopes.count, 2); concealed(model)
    }

    func testConcealInvalidatesPendingSuccessDenialAndTransportFailure() async {
        for failure in [nil, forbidden, offline] as [APIError?] {
            let repository = FinanceControlAccessRepository(); let model = model(repository)
            let held = FinanceControlAccessHeld<BusinessFinanceControlSnapshot>()
            repository.handler = { _ in try await held.value() }
            let task = Task { await model.load() }; await fulfillment(of: [held.entered], timeout: 3)
            model.conceal()
            if let failure { held.fail(failure) } else { held.resolve(repository.snapshot) }
            await task.value; concealed(model); XCTAssertFalse(model.isAccessDenied)
            XCTAssertFalse(model.isLoading); XCTAssertNil(model.errorMessage)
        }
    }

    func testOldReadCannotOverwriteOrRevokeANewerAuthorizedRead() async {
        for failure in [nil, forbidden, offline] as [APIError?] {
            let repository = FinanceControlAccessRepository(); let model = model(repository)
            let original = repository.snapshot; let held = FinanceControlAccessHeld<BusinessFinanceControlSnapshot>()
            repository.handler = { _ in try await held.value() }
            let task = Task { await model.load() }; await fulfillment(of: [held.entered], timeout: 3)
            model.conceal(); repository.handler = nil
            repository.snapshot = FinanceControlAccessFixture.copy(original, revision: "revision_new")
            await model.load()
            if let failure { held.fail(failure) } else { held.resolve(original) }
            await task.value
            XCTAssertEqual(model.snapshot?.sourceRevision, "revision_new"); XCTAssertFalse(model.isAccessDenied)
            XCTAssertNil(model.errorMessage)
        }
    }

    func testOldReadCannotClearOrReplaceANewerDenial() async {
        for failure in [nil, forbidden, offline] as [APIError?] {
            let repository = FinanceControlAccessRepository(); let model = model(repository)
            let held = FinanceControlAccessHeld<BusinessFinanceControlSnapshot>()
            repository.handler = { _ in try await held.value() }
            let task = Task { await model.load() }; await fulfillment(of: [held.entered], timeout: 3)
            model.conceal(); repository.handler = nil; repository.failure = forbidden; await model.load()
            if let failure { held.fail(failure) } else { held.resolve(repository.snapshot) }
            await task.value; concealed(model); XCTAssertTrue(model.isAccessDenied)
            XCTAssertEqual(model.errorMessage, BusinessReadAccessState.restrictedMessage)
        }
    }

    func testAnOldCompletionCannotStopTheNewReadSpinner() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        let first = FinanceControlAccessHeld<BusinessFinanceControlSnapshot>()
        let second = FinanceControlAccessHeld<BusinessFinanceControlSnapshot>()
        repository.handler = { _ in try await first.value() }
        let a = Task { await model.load() }; await fulfillment(of: [first.entered], timeout: 3)
        model.conceal(); repository.handler = { _ in try await second.value() }
        let b = Task { await model.load() }; await fulfillment(of: [second.entered], timeout: 3)
        first.resolve(repository.snapshot); await a.value; XCTAssertTrue(model.isLoading); concealed(model)
        second.resolve(repository.snapshot); await b.value; XCTAssertFalse(model.isLoading); XCTAssertNotNil(model.snapshot)
    }

    func testCancelledReadsCannotPublishDataOrRevocation() async {
        for failure in [nil, forbidden] as [APIError?] {
            let repository = FinanceControlAccessRepository(); let model = model(repository)
            let held = FinanceControlAccessHeld<BusinessFinanceControlSnapshot>()
            repository.handler = { _ in try await held.value() }
            let task = Task { await model.load() }; await fulfillment(of: [held.entered], timeout: 3)
            task.cancel()
            if let failure { held.fail(failure) } else { held.resolve(repository.snapshot) }
            await task.value; concealed(model); XCTAssertFalse(model.isAccessDenied)
            XCTAssertFalse(model.isLoading); XCTAssertNil(model.errorMessage)
        }
    }

    func testCancelledRecoveryCannotLiftAnExistingDenial() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        repository.failure = forbidden; await model.load(); repository.failure = nil
        let held = FinanceControlAccessHeld<BusinessFinanceControlSnapshot>(); repository.handler = { _ in try await held.value() }
        let task = Task { await model.load() }; await fulfillment(of: [held.entered], timeout: 3)
        task.cancel(); held.resolve(repository.snapshot); await task.value
        concealed(model); XCTAssertTrue(model.isAccessDenied)
    }

    func testDuplicateReadersShareTheInFlightRead() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        let held = FinanceControlAccessHeld<BusinessFinanceControlSnapshot>(); repository.handler = { _ in try await held.value() }
        let task = Task { await model.load() }; await fulfillment(of: [held.entered], timeout: 3)
        await model.load(); await model.loadIfNeeded(); XCTAssertEqual(repository.requestedScopes.count, 1)
        held.resolve(repository.snapshot); await task.value; XCTAssertNotNil(model.snapshot)
    }

    func testLoadIfNeededCachesOnlyAnAuthorizedSuccessfulRead() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        repository.failure = offline; await model.loadIfNeeded(); await model.loadIfNeeded()
        XCTAssertEqual(repository.requestedScopes.count, 2)
        repository.failure = nil; await model.loadIfNeeded(); await model.loadIfNeeded()
        XCTAssertEqual(repository.requestedScopes.count, 3)
        model.conceal(); await model.loadIfNeeded(); XCTAssertEqual(repository.requestedScopes.count, 4)
    }

    func testOrganizationBranchAndActivityChangesInvalidateOpenDetailRoutes() async {
        let scopes: [BusinessFinanceControlScope] = [
            .init(organizationId: "other_org", branchId: "branch_1", activityId: "activity_1"),
            .init(organizationId: "org_synthetic", branchId: "branch_2", activityId: "activity_1"),
            .init(organizationId: "org_synthetic", branchId: "branch_1", activityId: "activity_2")
        ]
        for target in scopes {
            let repository = FinanceControlAccessRepository(); let model = model(repository)
            await model.load(); let oldContext = model.contextID
            model.updateContext(scope: target, effectivePermissions: ["*"]); concealed(model)
            XCTAssertNotEqual(model.contextID, oldContext)
            repository.snapshot = BusinessFinanceControlTestFixtures.snapshot(organizationId: target.organizationId)
            await model.load()
            XCTAssertEqual(repository.requestedScopes.last, target)
            XCTAssertNotNil(model.authorizedSnapshot(for: .movements, contextID: model.contextID))
            for surface in BusinessFinanceControlSurface.allCases {
                XCTAssertNil(model.authorizedSnapshot(for: surface, contextID: oldContext))
            }
            XCTAssertNil(model.movement(id: "movement_1", contextID: oldContext))
        }
    }

    func testReturningToTheSameScopeDoesNotReactivateOldRoutes() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        await model.load(); let originalContext = model.contextID
        model.updateContext(scope: .init(organizationId: "org_synthetic", branchId: "branch_2"), effectivePermissions: ["*"])
        model.updateContext(scope: scope, effectivePermissions: ["*"]); await model.load()
        XCTAssertNil(model.authorizedSnapshot(for: .cashAndBank, contextID: originalContext))
        XCTAssertNotNil(model.authorizedSnapshot(for: .cashAndBank, contextID: model.contextID))
    }

    func testPermissionChangesRequireANewReadAndInvalidateOldRoutes() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        await model.load(); let previousContext = model.contextID
        model.updateContext(scope: scope, effectivePermissions: [BusinessFinanceControlPermission.movementsView]); concealed(model)
        await model.load()
        XCTAssertNotNil(model.authorizedSnapshot(for: .movements, contextID: model.contextID))
        XCTAssertNil(model.authorizedSnapshot(for: .movements, contextID: previousContext))
        XCTAssertNil(model.authorizedSnapshot(for: .historicalImport, contextID: model.contextID))
        XCTAssertFalse(model.allows(.uploadHistoricalImport))
    }

    func testEquivalentNormalizedPermissionsPreserveAnAuthorizedContext() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        await model.load(); let previousContext = model.contextID
        model.updateContext(scope: scope, effectivePermissions: [" * ", "", " "])
        await model.loadIfNeeded()
        XCTAssertEqual(model.contextID, previousContext); XCTAssertEqual(repository.requestedScopes.count, 1)
        XCTAssertTrue(model.matchesContext(scope: scope, effectivePermissions: ["*"]))
    }

    func testResponsesFromOldContextsCannotChangeTheCurrentContext() async {
        for failure in [nil, forbidden, offline] as [APIError?] {
            let repository = FinanceControlAccessRepository(); let model = model(repository)
            let original = repository.snapshot; let held = FinanceControlAccessHeld<BusinessFinanceControlSnapshot>()
            repository.handler = { _ in try await held.value() }
            let task = Task { await model.load() }; await fulfillment(of: [held.entered], timeout: 3)
            model.updateContext(scope: .init(organizationId: "other_org"), effectivePermissions: ["*"])
            repository.handler = nil; repository.snapshot = BusinessFinanceControlTestFixtures.snapshot(organizationId: "other_org")
            await model.load()
            if let failure { held.fail(failure) } else { held.resolve(original) }
            await task.value
            XCTAssertEqual(model.snapshot?.scope.organizationId, "other_org"); XCTAssertFalse(model.isAccessDenied)
            XCTAssertNil(model.errorMessage)
        }
    }

    func testActionOnlyPermissionsCannotLoadFinancialData() async {
        let cases: [Set<String>] = [[], [BusinessFinanceControlPermission.historicalImportUpload],
                                  [BusinessFinanceControlPermission.reconciliationReview]]
        for permissions in cases {
            let repository = FinanceControlAccessRepository(); let model = model(repository, permissions: permissions)
            await model.load(); concealed(model); XCTAssertTrue(repository.requestedScopes.isEmpty)
        }
    }

    func testEmptyContextIdentifiersStopBeforeTheRepository() async {
        let scopes: [BusinessFinanceControlScope] = [
            .init(organizationId: " \n"), .init(organizationId: "org_synthetic", branchId: " "),
            .init(organizationId: "org_synthetic", activityId: "")
        ]
        for scope in scopes {
            let repository = FinanceControlAccessRepository(); let model = model(repository, scope: scope)
            await model.load(); concealed(model); XCTAssertTrue(repository.requestedScopes.isEmpty)
        }
    }

    func testAbsentOptionalScopeIdentifiersRemainSupported() async {
        let repository = FinanceControlAccessRepository()
        let expected = BusinessFinanceControlScope(organizationId: "org_synthetic")
        let model = model(repository, scope: expected); await model.load()
        XCTAssertEqual(repository.requestedScopes, [expected]); XCTAssertNotNil(model.snapshot)
    }

    func testOnlyThePermittedDetailSurfaceCanReadTheSnapshot() async {
        let cases: [(BusinessFinanceControlSurface, String)] = [
            (.configuration, BusinessFinanceControlPermission.configurationView),
            (.movements, BusinessFinanceControlPermission.movementsView),
            (.receivablesAndPayables, BusinessFinanceControlPermission.receivablesPayablesView),
            (.cashAndBank, BusinessFinanceControlPermission.cashBankView),
            (.historicalImport, BusinessFinanceControlPermission.historicalImportView),
            (.reconciliation, BusinessFinanceControlPermission.reconciliationView),
            (.coverageAndCutover, BusinessFinanceControlPermission.coverageView),
            (.unresolvedItems, BusinessFinanceControlPermission.unresolvedView)
        ]
        for (allowed, permission) in cases {
            let repository = FinanceControlAccessRepository(); let model = model(repository, permissions: [permission])
            await model.load()
            for surface in BusinessFinanceControlSurface.allCases {
                XCTAssertEqual(model.authorizedSnapshot(for: surface, contextID: model.contextID) != nil, surface == allowed)
            }
            XCTAssertFalse(model.allows(.uploadHistoricalImport)); XCTAssertFalse(model.allows(.reviewReconciliation))
        }
    }

    func testRefreshedCapabilitiesReplacePriorActionPermissions() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        await model.load(); XCTAssertTrue(model.allows(.uploadHistoricalImport)); XCTAssertTrue(model.allows(.reviewReconciliation))
        repository.snapshot = BusinessFinanceControlTestFixtures.snapshot(); await model.load()
        XCTAssertNotNil(model.snapshot); XCTAssertFalse(model.allows(.uploadHistoricalImport))
        XCTAssertFalse(model.allows(.previewHistoricalImport)); XCTAssertFalse(model.allows(.reviewReconciliation))
    }

    func testMovementDetailResolvesItsCurrentRowAndRejectsMissingOrDuplicateIDs() async throws {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        await model.load(); let row = try XCTUnwrap(repository.snapshot.movements.first)
        let changed = BusinessFinanceMovementSummary(id: row.id, businessDate: row.businessDate, title: "Current movement",
            subtitle: row.subtitle, direction: row.direction, amount: row.amount, lifecycleStatus: row.lifecycleStatus,
            evidenceCount: row.evidenceCount, sourceFactId: row.sourceFactId)
        repository.snapshot = FinanceControlAccessFixture.copy(repository.snapshot, movements: [changed]); await model.load()
        XCTAssertEqual(model.movement(id: row.id, contextID: model.contextID)?.title, "Current movement")
        repository.snapshot = FinanceControlAccessFixture.copy(repository.snapshot, movements: []); await model.load()
        XCTAssertNil(model.movement(id: row.id, contextID: model.contextID))
        repository.snapshot = FinanceControlAccessFixture.copy(repository.snapshot, movements: [row, row]); await model.load()
        XCTAssertNil(model.movement(id: row.id, contextID: model.contextID))
    }

    func testDeferredRuntimeFailureDoesNotSuppressTheNextRead() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        repository.failure = BusinessFinanceControlRepositoryError.runtimeEndpointUnavailable; await model.loadIfNeeded(); concealed(model)
        repository.failure = nil; await model.loadIfNeeded()
        XCTAssertNotNil(model.snapshot); XCTAssertEqual(repository.requestedScopes.count, 2)
    }

    func testCapturedAmountsCannotBeFormattedWithoutCurrentReadAccess() async throws {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        let amount = try XCTUnwrap(repository.snapshot.movements.first?.amount)
        XCTAssertEqual(model.formatted(amount), "No disponible")
        await model.load(); XCTAssertNotEqual(model.formatted(amount), "No disponible")
        model.conceal(); XCTAssertEqual(model.formatted(amount), "No disponible")
        repository.failure = forbidden; await model.load()
        XCTAssertEqual(model.formatted(amount), BusinessReadAccessState.restrictedMessage)
    }

    func testCancellationErrorDoesNotAuthorizeCacheOrInventADenial() async {
        let repository = FinanceControlAccessRepository(); let model = model(repository)
        repository.failure = CancellationError(); await model.loadIfNeeded(); concealed(model)
        XCTAssertFalse(model.isAccessDenied); XCTAssertNil(model.errorMessage)
        repository.failure = nil; await model.loadIfNeeded(); XCTAssertNotNil(model.snapshot)
        XCTAssertEqual(repository.requestedScopes.count, 2)
    }

    func testUnavailableReadWithdrawsPreviouslyAvailableFinancialData() async {
        for availability in [BusinessFinanceAvailability.blocked, .runtimePending] {
            let repository = FinanceControlAccessRepository(); let model = model(repository)
            await model.load(); XCTAssertNotNil(model.snapshot)
            repository.snapshot = FinanceControlAccessFixture.copy(repository.snapshot, availability: availability)
            await model.load(); concealed(model); XCTAssertFalse(model.isAccessDenied)
            XCTAssertNotNil(model.errorMessage)
        }
    }
}

@MainActor
private final class FinanceControlAccessRepository: BusinessFinanceControlRepository {
    var snapshot = BusinessFinanceControlTestFixtures.snapshot(capabilities: .init(
        canUploadHistoricalImport: true, canPreviewHistoricalImport: true, canReviewReconciliation: true))
    var failure: Error?
    var handler: ((BusinessFinanceControlScope) async throws -> BusinessFinanceControlSnapshot)?
    private(set) var requestedScopes: [BusinessFinanceControlScope] = []

    func loadSnapshot(scope: BusinessFinanceControlScope) async throws -> BusinessFinanceControlSnapshot {
        requestedScopes.append(scope)
        if let handler { return try await handler(scope) }
        if let failure { throw failure }
        return snapshot
    }
}

@MainActor
private final class FinanceControlAccessHeld<Value> {
    let entered = XCTestExpectation(description: "Financial read suspended")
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
private enum FinanceControlAccessFixture {
    static func copy(_ snapshot: BusinessFinanceControlSnapshot, availability: BusinessFinanceAvailability? = nil,
                     revision: String? = nil, movements: [BusinessFinanceMovementSummary]? = nil,
                     empty: Bool = false) -> BusinessFinanceControlSnapshot {
        .init(scope: snapshot.scope, availability: availability ?? snapshot.availability,
              accountingStatus: snapshot.accountingStatus, authoritativeAccounting: snapshot.authoritativeAccounting,
              configuration: snapshot.configuration, movements: empty ? [] : (movements ?? snapshot.movements),
              openItems: empty ? [] : snapshot.openItems, cashAndBank: empty ? [] : snapshot.cashAndBank,
              historicalImports: empty ? [] : snapshot.historicalImports, reconciliation: snapshot.reconciliation,
              coverage: snapshot.coverage, unresolvedItems: empty ? [] : snapshot.unresolvedItems,
              capabilities: snapshot.capabilities, generatedAt: snapshot.generatedAt, sourceRevision: revision ?? snapshot.sourceRevision)
    }
}
