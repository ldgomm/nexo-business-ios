import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessFoundationAccessDenialTests: XCTestCase {
    private var context: FoundationOperationsAccessContext { FoundationAccessFixture.context() }
    private var denials: [Error] {
        [APIError.missingAccessToken,
         APIError.server(statusCode: 401, code: nil, message: "Expired", requestId: nil),
         APIError.server(statusCode: 403, code: nil, message: "Denied", requestId: nil),
         FoundationOperationsError.denied, FoundationOperationsError.tenantMismatch,
         FoundationOperationsError.branchMismatch, FoundationOperationsError.actorMismatch]
    }
    private func model(_ repo: FoundationAccessRepository, scope: FoundationReadAccessScope? = nil,
                       context: FoundationOperationsAccessContext? = nil) -> FoundationOperationsAccessStore {
        .init(repository: repo, context: context ?? self.context, accessScope: scope)
    }
    private func concealed(_ m: FoundationOperationsAccessStore, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(m.hasAuthorizedRead, file: file, line: line)
        XCTAssertTrue(m.items.isEmpty, file: file, line: line)
        XCTAssertTrue(m.serverErrors.isEmpty, file: file, line: line)
        XCTAssertNil(m.lastOutcome, file: file, line: line)
    }
    private func recover(_ m: FoundationOperationsAccessStore) async {
        await m.recover(FoundationAccessFixture.item(), action: "RETRY", identity: FoundationAccessFixture.identity())
    }

    func testRealAuthorizationFailuresAndContextMismatchesAreClassified() {
        for error in denials { XCTAssertTrue(FoundationReadAccessScope.isDenial(error)) }
        XCTAssertFalse(FoundationReadAccessScope.isDenial(CancellationError()))
        XCTAssertFalse(FoundationReadAccessScope.isDenial(FoundationOperationsError.staleRevision))
        XCTAssertFalse(FoundationReadAccessScope.isDenial(APIError.server(statusCode: 500, code: nil, message: "Unavailable", requestId: nil)))
    }
    func testEachQueueRequiresCapabilityPermissionAndAssignmentBeforeRead() async {
        for queue in FoundationQueueKind.allCases {
            let required = FoundationOperationsAccessPolicy.readPermission(for: queue)
            let contexts = [FoundationAccessFixture.context(capabilities: [], permissions: ["*"]),
                FoundationAccessFixture.context(permissions: []),
                FoundationAccessFixture.context(permissions: [required], assigned: [])]
            for context in contexts {
                let repo = FoundationAccessRepository()
                let m = FoundationOperationsAccessStore(repository: repo, context: context, queues: [queue])
                await m.load(); concealed(m); XCTAssertEqual(m.error, .denied); XCTAssertTrue(repo.calls.isEmpty)
            }
        }
    }
    func testEventsRequireDiagnosticsPermissionEvenWithReadPermission() async {
        let repo = FoundationAccessRepository()
        let m = FoundationEventsReplayViewModel(repository: repo,
            context: FoundationAccessFixture.context(permissions: ["foundation.events.read"]))
        await m.refresh(); XCTAssertFalse(m.hasAuthorizedRead); XCTAssertEqual(m.error, .denied)
        XCTAssertTrue(repo.calls.isEmpty)
    }
    func testSevenConsumersOnlyPublishTheirOwnQueue() async {
        let repo = FoundationAccessRepository()
        repo.rows = FoundationQueueKind.allCases.map { FoundationAccessFixture.item(id: $0.rawValue, queue: $0) }
        let approvals = FoundationApprovalsViewModel(repository: repo, context: context)
        let reservations = FoundationReservationsViewModel(repository: repo, context: context)
        let jobs = FoundationJobsRecoveryViewModel(repository: repo, context: context)
        let events = FoundationEventsReplayViewModel(repository: repo, context: context)
        let reconciliation = FoundationReconciliationViewModel(repository: repo, context: context)
        let evidence = FoundationEvidenceFieldsViewModel(repository: repo, context: context)
        let retention = FoundationRetentionStatusViewModel(repository: repo, context: context)
        await approvals.refresh(); await reservations.refresh(); await jobs.refresh(); await events.refresh()
        await reconciliation.refresh(); await evidence.refresh(); await retention.refresh()
        XCTAssertEqual(approvals.items.map(\.queue), [.approvals]); XCTAssertEqual(reservations.items.map(\.queue), [.reservations])
        XCTAssertEqual(jobs.items.map(\.queue), [.jobs]); XCTAssertEqual(events.items.map(\.queue), [.events])
        XCTAssertEqual(reconciliation.items.map(\.queue), [.reconciliation]); XCTAssertEqual(evidence.items.map(\.queue), [.evidenceFields])
        XCTAssertEqual(retention.items.map(\.queue), [.retention]); XCTAssertEqual(repo.calls.count, 7)
    }
    func testNativeSurfaceRetainsExactBackendQuantitiesEvidenceAndScope() async {
        let repo = FoundationAccessRepository(); let m = BusinessFoundationOperationsViewModel(access: context, repository: repo)
        XCTAssertFalse(m.hasAuthorizedRead); await m.load()
        XCTAssertEqual(m.items, repo.rows); XCTAssertEqual(m.items(for: .jobs), repo.rows)
        XCTAssertEqual(m.serverErrors, ["Backend diagnostic"])
        XCTAssertEqual(m.items.first?.quantity?.baseExact, "7.000")
        XCTAssertEqual(m.items.first?.humanReference?.value, "JOB-000041")
        XCTAssertEqual(m.items.first?.evidence.first?.checksum, "sha256:abc")
        XCTAssertEqual(m.items.first?.checkpoint, "checkpoint-7")
        XCTAssertEqual(repo.contexts, [context.tenantId + ":" + context.branchId + ":" + context.actorId])
    }
    func testAuthorizedEmptyQueueIsDistinctFromNoRead() async {
        let repo = FoundationAccessRepository(); repo.rows = []; let m = model(repo)
        concealed(m); await m.load(); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertTrue(m.items.isEmpty); XCTAssertNil(m.error)
    }
    func testRealAPIUnauthorizedAndForbiddenInvalidateSharedConsumers() async {
        for code in [401, 403] {
            let scope = FoundationReadAccessScope(); let sibling = model(FoundationAccessRepository(), scope: scope)
            await sibling.load()
            let api = FoundationAccessAPIClient(data: Data(), failure: APIError.server(statusCode: code, code: nil, message: "Private server error", requestId: nil))
            let m = BusinessFoundationOperationsViewModel(access: context, repository: BusinessFoundationOperationsAPIRepository(apiClient: api), accessScope: scope)
            await m.load(); XCTAssertFalse(m.hasAuthorizedRead); XCTAssertEqual(m.error, .denied)
            concealed(sibling); XCTAssertTrue(scope.isDenied)
        }
    }
    func testRealAPINestedOwnerMismatchInvalidatesSharedConsumer() async throws {
        for row in [FoundationAccessFixture.item(tenant: "foreign"), FoundationAccessFixture.item(branch: "foreign"), FoundationAccessFixture.item(actor: "foreign")] {
            let scope = FoundationReadAccessScope(); let sibling = model(FoundationAccessRepository(), scope: scope); await sibling.load()
            let api = FoundationAccessAPIClient(data: try JSONEncoder().encode(FoundationAccessFixture.snapshot([row])))
            let m = BusinessFoundationOperationsViewModel(access: context, repository: BusinessFoundationOperationsAPIRepository(apiClient: api), accessScope: scope)
            await m.load(); XCTAssertEqual(m.error, .denied); concealed(sibling); XCTAssertTrue(scope.isDenied)
        }
    }
    func testEveryDenialClearsExistingQueueAndDiagnostics() async {
        for error in denials {
            let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
            repo.listHandler = { throw error }; await m.load(); concealed(m); XCTAssertEqual(m.error, .denied)
            XCTAssertTrue(m.accessScope.isDenied)
        }
    }
    func testFreshSiblingReadCannotReviveInvalidatedNativeRowsOrOutcome() async {
        let scope = FoundationReadAccessScope(); let repo = FoundationAccessRepository()
        let m = BusinessFoundationOperationsViewModel(access: context, repository: repo, accessScope: scope)
        await m.load(); await m.recover(FoundationAccessFixture.item(), action: "RETRY")
        XCTAssertNotNil(m.outcomeMessage)
        let otherRepo = FoundationAccessRepository(); let other = model(otherRepo, scope: scope)
        otherRepo.listHandler = { throw FoundationOperationsError.denied }; await other.load()
        XCTAssertTrue(m.items.isEmpty); XCTAssertNil(m.outcomeMessage)
        otherRepo.listHandler = nil; await other.load()
        XCTAssertTrue(other.hasAuthorizedRead); XCTAssertFalse(m.hasAuthorizedRead); XCTAssertNil(m.outcomeMessage)
        await m.load(); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertNil(m.outcomeMessage)
    }
    func testTransportAndCancellationCannotRecoverDeniedAccess() async {
        let repo = FoundationAccessRepository(); let m = model(repo); m.accessScope.deny()
        for error in [FoundationOperationsError.transport("Secret detail"), CancellationError()] as [Error] {
            repo.listHandler = { throw error }; await m.load(); concealed(m); XCTAssertTrue(m.accessScope.isDenied)
        }
        repo.listHandler = nil; await m.load(); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertFalse(m.accessScope.isDenied)
    }
    func testRefreshConcealsRowsBeforePendingResponse() async {
        let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
        let gate = FoundationAccessGate<FoundationQueueSnapshot>(); repo.listHandler = { try await gate.value() }
        let task = Task { await m.load() }; await fulfillment(of: [gate.entered], timeout: 2)
        concealed(m); XCTAssertTrue(m.isLoading)
        gate.resolve(FoundationAccessFixture.snapshot()); await task.value; XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testClosingSurfaceDiscardsLateListAndRequiresOwnReopenRead() async {
        let repo = FoundationAccessRepository(); let m = BusinessFoundationOperationsViewModel(access: context, repository: repo)
        let gate = FoundationAccessGate<FoundationQueueSnapshot>(); repo.listHandler = { try await gate.value() }
        let task = Task { await m.load() }; await fulfillment(of: [gate.entered], timeout: 2)
        m.clearSensitiveProjections(); gate.resolve(FoundationAccessFixture.snapshot()); await task.value
        XCTAssertFalse(m.hasAuthorizedRead); XCTAssertTrue(m.items.isEmpty); XCTAssertFalse(m.isLoading)
        repo.listHandler = nil; await m.load(); XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testCancelledListCannotPublishSuccessfulLateResponse() async {
        let repo = FoundationAccessRepository(); let m = model(repo); let gate = FoundationAccessGate<FoundationQueueSnapshot>()
        repo.listHandler = { try await gate.value() }; let task = Task { await m.load() }
        await fulfillment(of: [gate.entered], timeout: 2); task.cancel(); gate.resolve(FoundationAccessFixture.snapshot()); await task.value
        concealed(m); XCTAssertNil(m.error); XCTAssertFalse(m.isLoading)
    }
    func testSupersededListSuccessCannotReplaceNewSnapshot() async {
        let repo = FoundationAccessRepository(); let m = model(repo); let gate = FoundationAccessGate<FoundationQueueSnapshot>()
        repo.listHandler = { try await gate.value() }; let task = Task { await m.load() }
        await fulfillment(of: [gate.entered], timeout: 2)
        repo.listHandler = nil; repo.rows = [FoundationAccessFixture.item(id: "job:new")]; await m.load()
        gate.resolve(FoundationAccessFixture.snapshot()); await task.value
        XCTAssertEqual(m.items.map(\.id), ["job:new"]); XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testSupersededListDenialCannotInvalidateNewSnapshot() async {
        let repo = FoundationAccessRepository(); let m = model(repo); let gate = FoundationAccessGate<FoundationQueueSnapshot>()
        repo.listHandler = { try await gate.value() }; let task = Task { await m.load() }
        await fulfillment(of: [gate.entered], timeout: 2); repo.listHandler = nil; await m.load()
        gate.fail(FoundationOperationsError.denied); await task.value
        XCTAssertTrue(m.hasAuthorizedRead); XCTAssertFalse(m.accessScope.isDenied)
    }
    func testReadStartedBeforeSharedDenialCannotRecoverAccess() async {
        let scope = FoundationReadAccessScope(); let repo = FoundationAccessRepository(); let m = model(repo, scope: scope)
        let gate = FoundationAccessGate<FoundationQueueSnapshot>(); repo.listHandler = { try await gate.value() }
        let task = Task { await m.load() }; await fulfillment(of: [gate.entered], timeout: 2)
        let otherRepo = FoundationAccessRepository(); otherRepo.listHandler = { throw FoundationOperationsError.denied }
        await model(otherRepo, scope: scope).load()
        gate.resolve(FoundationAccessFixture.snapshot()); await task.value; concealed(m); XCTAssertTrue(scope.isDenied)
    }
    func testChangedContextCannotPresentOrRequestUsingOldModel() async {
        for changed in [FoundationAccessFixture.context(tenant: "other"), FoundationAccessFixture.context(branch: "other"),
                        FoundationAccessFixture.context(actor: "other"), FoundationAccessFixture.context(permissions: [])] {
            let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
            XCTAssertFalse(m.canPresent(context: changed)); await m.load(context: changed)
            concealed(m); XCTAssertEqual(repo.calls, ["list"])
        }
    }
    func testUnsafeDuplicateAndEmptyItemReferencesFailClosed() async {
        let badIds = ["", "../job", "job/other", "job%2Fother", "job#other", "job?other", "job with space", String(repeating: "x", count: 161)]
        let sets = badIds.map { [FoundationAccessFixture.item(id: $0)] } + [[FoundationAccessFixture.item(), FoundationAccessFixture.item()]]
        for rows in sets {
            let repo = FoundationAccessRepository(); repo.rows = rows; let m = model(repo); await m.load(); concealed(m)
            XCTAssertEqual(m.error, .invalidResponse); XCTAssertEqual(repo.calls, ["list"])
        }
    }
    func testUnknownStatesAndCriticalFieldsCannotPublishPartialQueue() async {
        let bad = [FoundationAccessFixture.item(id: "bad", state: .unknown("future")),
            FoundationAccessFixture.item(id: "bad", fields: [.init(id: "secret", label: "Field", kind: .unknown("future"), rawValue: "hidden", critical: true)])]
        for row in bad {
            let repo = FoundationAccessRepository(); repo.rows.append(row); let m = model(repo); await m.load()
            concealed(m); XCTAssertEqual(m.error, .invalidResponse)
        }
    }
    func testUnassignedAndSensitiveEvidenceRowsStayHidden() async {
        let repo = FoundationAccessRepository()
        repo.rows = [FoundationAccessFixture.item(), FoundationAccessFixture.item(id: "unassigned", assigned: false),
            FoundationAccessFixture.item(id: "sensitive", sensitive: true)]
        let m = model(repo, context: FoundationAccessFixture.context(permissions: ["foundation.jobs.read"]))
        await m.load(); XCTAssertEqual(m.items.map(\.id), ["job:00000000-0000-0000-0000-000000000001"])
        XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testNoCommandBeforeOwnReadOrWithInventedReference() async {
        let repo = FoundationAccessRepository(); let m = model(repo); await recover(m)
        concealed(m); XCTAssertTrue(repo.calls.isEmpty)
        await m.load(); await m.recover(FoundationAccessFixture.item(id: "job:foreign"), action: "RETRY", identity: FoundationAccessFixture.identity())
        concealed(m); XCTAssertEqual(repo.calls, ["list"])
    }
    func testReadPermissionDoesNotGrantRecoveryAndUnadvertisedActionCannotPost() async {
        let repo = FoundationAccessRepository()
        let m = model(repo, context: FoundationAccessFixture.context(permissions: ["foundation.jobs.read"]))
        await m.load(); XCTAssertTrue(m.recoveryActions(for: FoundationAccessFixture.item()).isEmpty)
        await recover(m); XCTAssertEqual(repo.calls, ["list"])
        let other = model(repo); await other.load()
        await other.recover(FoundationAccessFixture.item(), action: "DELETE", identity: FoundationAccessFixture.identity())
        XCTAssertEqual(repo.calls, ["list", "list"])
    }
    func testRecoveryWaitsForOwnDetailPreflightBeforePost() async {
        let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
        let gate = FoundationAccessGate<FoundationQueueItem>(); repo.itemHandler = { _ in try await gate.value() }
        let task = Task { await self.recover(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        XCTAssertEqual(repo.calls, ["list", "item:job:00000000-0000-0000-0000-000000000001"])
        XCTAssertTrue(m.recoveryActions(for: FoundationAccessFixture.item()).isEmpty)
        repo.itemHandler = nil; gate.resolve(FoundationAccessFixture.item()); await task.value
        XCTAssertNotNil(m.lastOutcome)
    }
    func testChangedPreflightRevisionOrProjectionCannotUseOldCommandIdentity() async {
        for fresh in [FoundationAccessFixture.item(revision: 8), FoundationAccessFixture.item(title: "Changed"),
                      FoundationAccessFixture.item(state: .running), FoundationAccessFixture.item(actions: [])] {
            let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
            repo.itemHandler = { _ in fresh }; await recover(m); concealed(m)
            XCTAssertTrue(repo.intents.isEmpty); XCTAssertEqual(m.error, .staleRevision)
        }
    }
    func testForeignPreflightIdentityOrOwnershipCannotDispatchCommand() async {
        for fresh in [FoundationAccessFixture.item(id: "job:other"), FoundationAccessFixture.item(tenant: "other"),
                      FoundationAccessFixture.item(branch: "other"), FoundationAccessFixture.item(actor: "other"),
                      FoundationAccessFixture.item(queue: .events), FoundationAccessFixture.item(foundation: .f01)] {
            let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
            repo.itemHandler = { _ in fresh }; await recover(m); concealed(m); XCTAssertTrue(repo.intents.isEmpty)
        }
    }
    func testInvalidIdentityCannotStartDetailReadOrPost() async {
        for identity in [FoundationAccessFixture.identity(revision: 6), FoundationCommandIdentity(requestId: "", idempotencyKey: "key-long-enough", expectedRevision: 7),
                         FoundationCommandIdentity(requestId: "request", idempotencyKey: " ", expectedRevision: 7)] {
            let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
            await m.recover(FoundationAccessFixture.item(), action: "RETRY", identity: identity)
            concealed(m); XCTAssertEqual(m.error, .staleRevision); XCTAssertEqual(repo.calls, ["list"])
        }
    }
    func testCommandAcknowledgementNeedsFreshDetailAndQueueBeforePresentation() async {
        let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
        let gate = FoundationAccessGate<FoundationQueueItem>()
        repo.itemHandler = { _ in if repo.intents.isEmpty { return FoundationAccessFixture.item() }; return try await gate.value() }
        let task = Task { await self.recover(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        concealed(m); XCTAssertEqual(repo.intents.first?.command, FoundationAccessFixture.identity())
        XCTAssertEqual(repo.intents.first?.tenantId, context.tenantId); XCTAssertEqual(repo.intents.first?.actorId, context.actorId)
        XCTAssertEqual(repo.intents.first?.branchId, context.branchId); XCTAssertNil(repo.intents.first?.reason)
        gate.resolve(FoundationAccessFixture.item(state: .pending, revision: 8)); await task.value
        XCTAssertTrue(m.hasAuthorizedRead); XCTAssertEqual(m.items.first?.state, .pending)
        XCTAssertEqual(m.lastOutcome?.revision, 8); XCTAssertEqual(repo.calls.count, 5)
    }
    func testEveryCommandDenialInvalidatesSiblingsAndCannotAutoRecover() async {
        for error in denials {
            let scope = FoundationReadAccessScope(); let repo = FoundationAccessRepository(); let m = model(repo, scope: scope)
            let sibling = model(FoundationAccessRepository(), scope: scope); await sibling.load(); await m.load()
            repo.commandHandler = { _ in throw error }; await recover(m)
            concealed(m); concealed(sibling); XCTAssertTrue(scope.isDenied); XCTAssertEqual(repo.calls.count, 3)
        }
    }
    func testWrongAcknowledgementIdRevisionStateAndOperationIdAreRejected() async {
        for outcome in [FoundationAccessFixture.outcome(id: "other"), FoundationAccessFixture.outcome(revision: 6),
                        FoundationAccessFixture.outcome(state: .unknown("future")), FoundationAccessFixture.outcome(operationId: " ")] {
            let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
            repo.commandHandler = { _ in outcome }; await recover(m); concealed(m)
            XCTAssertEqual(m.error, .invalidResponse); XCTAssertEqual(repo.calls.count, 3)
        }
    }
    func testPostflightDetailDenialConcealsSuccessfulCommand() async {
        let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
        repo.itemHandler = { _ in if repo.intents.isEmpty { return FoundationAccessFixture.item() }; throw FoundationOperationsError.denied }
        await recover(m); concealed(m); XCTAssertTrue(m.accessScope.isDenied); XCTAssertEqual(repo.calls.count, 4)
    }
    func testPostflightRequiresMatchingReferenceRevisionAndState() async {
        for after in [FoundationAccessFixture.item(id: "other"), FoundationAccessFixture.item(branch: "other"),
                      FoundationAccessFixture.item(revision: 7), FoundationAccessFixture.item(state: .failed, revision: 8)] {
            let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
            repo.itemHandler = { _ in repo.intents.isEmpty ? FoundationAccessFixture.item() : after }
            await recover(m); concealed(m); XCTAssertEqual(repo.calls.count, 4)
        }
    }
    func testPostflightQueueDenialCannotUseAcknowledgementAsReadGrant() async {
        let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
        repo.listHandler = { throw FoundationOperationsError.denied }
        await recover(m); concealed(m); XCTAssertTrue(m.accessScope.isDenied); XCTAssertEqual(repo.calls.count, 5)
    }
    func testPostflightQueueMustNotRegressDetailRevisionOrState() async {
        for listed in [FoundationAccessFixture.item(), FoundationAccessFixture.item(state: .failed, revision: 8)] {
            let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
            repo.listHandler = { FoundationAccessFixture.snapshot([listed]) }
            await recover(m); concealed(m); XCTAssertEqual(repo.calls.count, 5)
        }
    }
    func testSupersededCommandDenialCannotInvalidateNewRead() async {
        let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
        let gate = FoundationAccessGate<FoundationRecoveryOutcome>(); repo.commandHandler = { _ in try await gate.value() }
        let task = Task { await self.recover(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        await m.load(); gate.fail(FoundationOperationsError.denied); await task.value
        XCTAssertTrue(m.hasAuthorizedRead); XCTAssertFalse(m.accessScope.isDenied); XCTAssertNil(m.lastOutcome)
    }
    func testClosingDuringCommandDiscardsLateOutcomeAndSkipsFollowupReads() async {
        let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
        let gate = FoundationAccessGate<FoundationRecoveryOutcome>(); repo.commandHandler = { _ in try await gate.value() }
        let task = Task { await self.recover(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        m.clearSensitiveProjections(); gate.resolve(FoundationAccessFixture.outcome()); await task.value
        concealed(m); XCTAssertEqual(repo.calls.count, 3); XCTAssertFalse(m.isLoading)
    }
    func testCancellationDuringCommandSkipsFollowupAndConceals() async {
        let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
        let gate = FoundationAccessGate<FoundationRecoveryOutcome>(); repo.commandHandler = { _ in try await gate.value() }
        let task = Task { await self.recover(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        task.cancel(); gate.resolve(FoundationAccessFixture.outcome()); await task.value
        concealed(m); XCTAssertEqual(repo.calls.count, 3); XCTAssertNil(m.error)
    }
    func testSharedDenialDuringCommandCannotPublishLateSuccess() async {
        let scope = FoundationReadAccessScope(); let repo = FoundationAccessRepository(); let m = model(repo, scope: scope); await m.load()
        let gate = FoundationAccessGate<FoundationRecoveryOutcome>(); repo.commandHandler = { _ in try await gate.value() }
        let task = Task { await self.recover(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        let otherRepo = FoundationAccessRepository(); otherRepo.listHandler = { throw FoundationOperationsError.denied }
        await model(otherRepo, scope: scope).load()
        gate.resolve(FoundationAccessFixture.outcome()); await task.value; concealed(m)
        XCTAssertTrue(scope.isDenied); XCTAssertEqual(repo.calls.count, 3)
    }
    func testDuplicateRecoveryWhileCommandPendingDoesNotResend() async {
        let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
        let gate = FoundationAccessGate<FoundationRecoveryOutcome>(); repo.commandHandler = { _ in try await gate.value() }
        let task = Task { await self.recover(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        await recover(m); XCTAssertEqual(repo.intents.count, 1)
        m.clearSensitiveProjections(); gate.resolve(FoundationAccessFixture.outcome()); await task.value
    }
    func testJobsAndEventsConsumersRequireOwnReadAndHideInvalidatedOutcomes() async {
        let scope = FoundationReadAccessScope(); let repo = FoundationAccessRepository()
        let jobs = FoundationJobsRecoveryViewModel(repository: repo, context: context, accessScope: scope)
        await jobs.refresh(); await jobs.recover(FoundationAccessFixture.item(), action: "RETRY", identity: FoundationAccessFixture.identity())
        XCTAssertEqual(jobs.outcomes.count, 1)
        let events = FoundationEventsReplayViewModel(repository: repo, context: context, accessScope: scope)
        await events.requestReplay(FoundationAccessFixture.item(queue: .events, actions: ["REPLAY"]), identity: FoundationAccessFixture.identity())
        XCTAssertEqual(repo.intents.count, 1); XCTAssertTrue(jobs.outcomes.isEmpty); XCTAssertNil(events.lastOutcome)
        await events.refresh(); XCTAssertFalse(jobs.hasAuthorizedRead); XCTAssertTrue(jobs.outcomes.isEmpty)
    }
    func testReplayOnlyUsesAdvertisedActionAndFreshMatchingReads() async {
        let repo = FoundationAccessRepository()
        let event = FoundationAccessFixture.item(id: "event:one", queue: .events, actions: ["REPLAY"])
        repo.rows = [event]; let m = FoundationEventsReplayViewModel(repository: repo, context: context)
        await m.refresh(); await m.requestReplay(event, identity: FoundationAccessFixture.identity())
        XCTAssertEqual(repo.intents.first?.action, "REPLAY"); XCTAssertEqual(repo.calls.count, 5)
        XCTAssertEqual(m.lastOutcome?.itemId, event.id); XCTAssertTrue(m.hasAuthorizedRead)
        m.clearSensitiveProjections(); XCTAssertNil(m.lastOutcome); XCTAssertTrue(m.items.isEmpty)
    }
    func testAPITransportPreservesRoutesScopeRevisionAndIdempotency() async throws {
        let identity = FoundationAccessFixture.identity(); let row = FoundationAccessFixture.item()
        let api = FoundationAccessAPIClient(data: try JSONEncoder().encode(FoundationAccessFixture.outcome()))
        let repo = BusinessFoundationOperationsAPIRepository(apiClient: api)
        _ = try await repo.submitRecovery(.init(tenantId: context.tenantId, branchId: context.branchId, actorId: context.actorId,
            itemId: row.id, action: "RETRY", reason: nil, command: identity))
        let request = try XCTUnwrap(api.requests.first)
        XCTAssertEqual(request.method, .post); XCTAssertEqual(request.path, "/api/v1/business/foundations/items/" + row.id + "/recovery-intents")
        XCTAssertEqual(request.headers[BusinessHeaders.organizationId], context.tenantId)
        XCTAssertEqual(request.headers[BusinessHeaders.branchId], context.branchId); XCTAssertEqual(request.headers["X-Nexo-Actor-ID"], context.actorId)
        XCTAssertEqual(request.headers[BusinessHeaders.idempotencyKey], identity.idempotencyKey)
        XCTAssertEqual(request.headers[BusinessHeaders.correlationId], identity.requestId); XCTAssertEqual(request.headers["If-Match"], "7")
        let body = try JSONDecoder().decode(FoundationRecoveryIntent.self, from: try XCTUnwrap(request.body))
        XCTAssertEqual(body.command, identity); XCTAssertEqual(body.itemId, row.id)
    }
    func testGenericTransportErrorDoesNotExposeServerMessageOrOldDiagnostic() async {
        let repo = FoundationAccessRepository(); let m = model(repo); await m.load()
        repo.listHandler = { throw APIError.server(statusCode: 500, code: nil, message: "Sensitive server payload", requestId: nil) }
        await m.load(); concealed(m); XCTAssertEqual(m.error, .transport("No se pudieron cargar las operaciones."))
        XCTAssertFalse(m.accessScope.isDenied)
    }
}

@MainActor
private enum FoundationAccessFixture {
    static func context(tenant: String = "tenant", branch: String = "branch", actor: String = "actor",
                        capabilities: Set<String> = ["*"], permissions: Set<String> = ["*"],
                        assigned: Set<FoundationQueueKind>? = nil) -> FoundationOperationsAccessContext {
        .init(tenantId: tenant, branchId: branch, actorId: actor, activeCapabilities: capabilities,
              permissions: permissions, assignedQueueKinds: assigned ?? Set(FoundationQueueKind.allCases))
    }
    static func item(id: String = "job:00000000-0000-0000-0000-000000000001", tenant: String = "tenant", branch: String = "branch", actor: String = "actor",
                     queue: FoundationQueueKind = .jobs, foundation: FoundationCode = .f04, title: String = "Job",
                     state: FoundationOperationState = .failed, revision: Int = 7, assigned: Bool = true,
                     actions: [String] = ["RETRY"], sensitive: Bool = false, fields: [FoundationTypedFieldProjection]? = nil) -> FoundationQueueItem {
        .init(id: id, tenantId: tenant, branchId: branch, actorId: actor, foundation: foundation, queue: queue,
            title: title, state: state, revision: revision, assignedToActor: assigned, recoveryActions: actions,
            quantity: .init(sourceExact: "3.50", baseExact: "7.000", unitCode: "BOX", packagingCode: "CASE", conversionEvidenceId: "conversion-1"),
            humanReference: .init(value: "JOB-000041", sequenceCode: "JOB"),
            evidence: [.init(id: "evidence-1", checksum: "sha256:abc", policyCode: "RETENTION-7Y", sensitive: sensitive)],
            typedFields: fields ?? [.init(id: "field-1", label: "Batch", kind: .text, rawValue: "A-1", critical: true)],
            reservationId: "reservation-1", commitmentId: "commitment-1", checkpoint: "checkpoint-7", provenanceId: "provenance-1", retentionPolicyCode: "RETENTION-7Y")
    }
    static func snapshot(_ rows: [FoundationQueueItem]? = nil) -> FoundationQueueSnapshot {
        .init(tenantId: "tenant", branchId: "branch", actorId: "actor", revision: 9, items: rows ?? [item()], errors: ["Backend diagnostic"])
    }
    static func identity(revision: Int = 7) -> FoundationCommandIdentity {
        .init(requestId: "request-foundation", idempotencyKey: "key-foundation-revision-7", expectedRevision: revision)
    }
    static func outcome(id: String = "job:00000000-0000-0000-0000-000000000001", state: FoundationOperationState = .pending,
                        revision: Int = 8, operationId: String = "operation-foundation") -> FoundationRecoveryOutcome {
        .init(operationId: operationId, itemId: id, state: state, revision: revision, replayed: false, checkpoint: "server-retry:8")
    }
}

@MainActor
private final class FoundationAccessGate<Value> {
    let entered = XCTestExpectation(description: "foundation response held")
    private var continuation: CheckedContinuation<Value, Error>?
    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation = $0; entered.fulfill() }
    }
    func resolve(_ value: Value) {
        guard let continuation else { XCTFail("Expected a suspended foundation request"); return }
        self.continuation = nil; continuation.resume(returning: value)
    }
    func fail(_ error: Error) {
        guard let continuation else { XCTFail("Expected a suspended foundation request"); return }
        self.continuation = nil; continuation.resume(throwing: error)
    }
}

@MainActor
private final class FoundationAccessRepository: FoundationOperationsRepository {
    var rows = [FoundationAccessFixture.item()]
    var calls: [String] = []
    var contexts: [String] = []
    var intents: [FoundationRecoveryIntent] = []
    var listHandler: (() async throws -> FoundationQueueSnapshot)?
    var itemHandler: ((String) async throws -> FoundationQueueItem)?
    var commandHandler: ((FoundationRecoveryIntent) async throws -> FoundationRecoveryOutcome)?
    func loadQueues(tenantId: String, branchId: String, actorId: String) async throws -> FoundationQueueSnapshot {
        calls.append("list"); contexts.append(tenantId + ":" + branchId + ":" + actorId)
        if let listHandler { return try await listHandler() }
        return FoundationAccessFixture.snapshot(rows)
    }
    func loadItem(id: String, tenantId: String, branchId: String, actorId: String) async throws -> FoundationQueueItem {
        calls.append("item:" + id)
        if let itemHandler { return try await itemHandler(id) }
        guard let row = rows.first(where: { $0.id == id }) else { throw FoundationOperationsError.invalidResponse }
        return row
    }
    func submitRecovery(_ intent: FoundationRecoveryIntent) async throws -> FoundationRecoveryOutcome {
        calls.append("command"); intents.append(intent)
        if let commandHandler { return try await commandHandler(intent) }
        let outcome = FoundationAccessFixture.outcome(id: intent.itemId)
        guard let row = rows.first(where: { $0.id == intent.itemId }) else { throw FoundationOperationsError.invalidResponse }
        rows = [FoundationAccessFixture.item(id: row.id, queue: row.queue, foundation: row.foundation, state: outcome.state,
            revision: outcome.revision, actions: row.recoveryActions)]
        return outcome
    }
}

private final class FoundationAccessAPIClient: APIClient, @unchecked Sendable {
    struct Request {
        let method: HTTPMethod
        let path: String
        let headers: [String: String]
        let body: Data?
    }
    let data: Data
    let failure: Error?
    private(set) var requests: [Request] = []
    init(data: Data, failure: Error? = nil) { self.data = data; self.failure = failure }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        requests.append(.init(method: request.method, path: request.path, headers: request.headers, body: request.body))
        if let failure { throw failure }
        return try JSONDecoder.nexoDefault.decode(Response.self, from: data)
    }
}
