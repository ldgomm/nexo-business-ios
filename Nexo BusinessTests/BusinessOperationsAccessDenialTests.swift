import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessOperationsAccessDenialTests: XCTestCase {
    private var denials: [Error] {
        [APIError.missingAccessToken,
         APIError.server(statusCode: 401, code: nil, message: "private expired session", requestId: nil),
         APIError.server(statusCode: 403, code: nil, message: "private denied operation", requestId: nil)]
    }
    private func model(_ repo: OperationsAccessRepository, shared: BusinessOperationsReadAccessScope? = nil,
                       scope: BusinessOperationsScope? = nil, access: BusinessOperationsAccessContext? = nil) -> BusinessOperationsViewModel {
        BusinessOperationsViewModel(scope: scope ?? OperationsAccessFixture.scope(),
            access: access ?? OperationsAccessFixture.access(), repository: repo, accessScope: shared)
    }
    private func concealed(_ m: BusinessOperationsViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(m.hasAuthorizedRead, file: file, line: line)
        XCTAssertNil(m.snapshot, file: file, line: line)
        XCTAssertNil(m.outcomeMessage, file: file, line: line)
        for module in BusinessOperationsModule.allCases { XCTAssertTrue(m.items(for: module).isEmpty, file: file, line: line) }
        XCTAssertFalse(m.canSubmit(.reserveMaterial, for: OperationsAccessFixture.item()), file: file, line: line)
    }
    private func submit(_ m: BusinessOperationsViewModel) async {
        await m.submit(.reserveMaterial, for: OperationsAccessFixture.item())
    }

    func testInactiveModulesAndMissingReadPermissionsPerformNoHTTP() async {
        for access in [OperationsAccessFixture.access(modules: [], permissions: ["*"]),
                       OperationsAccessFixture.access(permissions: []),
                       OperationsAccessFixture.access(permissions: ["sales.read"])] {
            let repo = OperationsAccessRepository(); let m = model(repo, access: access)
            await m.load(); concealed(m); XCTAssertTrue(repo.calls.isEmpty); XCTAssertTrue(m.accessScope.isDenied)
        }
    }
    func testMissingOrganizationBranchOrActivityPerformsNoHTTP() async {
        for scope in [OperationsAccessFixture.scope(organization: ""), OperationsAccessFixture.scope(branch: " "),
                      OperationsAccessFixture.scope(activity: "")] {
            let repo = OperationsAccessRepository(); let m = model(repo, scope: scope)
            await m.load(); concealed(m); XCTAssertTrue(repo.calls.isEmpty)
        }
    }
    func testNativePresentationRequiresOwnReadInMatchingContext() async {
        let repo = OperationsAccessRepository(); let m = model(repo)
        concealed(m); XCTAssertFalse(m.canPresent(scope: OperationsAccessFixture.scope(), access: OperationsAccessFixture.access()))
        await m.load(); XCTAssertTrue(m.canPresent(scope: OperationsAccessFixture.scope(), access: OperationsAccessFixture.access()))
        XCTAssertFalse(m.canPresent(scope: OperationsAccessFixture.scope(branch: "other"), access: OperationsAccessFixture.access()))
        XCTAssertFalse(m.canPresent(scope: OperationsAccessFixture.scope(), access: OperationsAccessFixture.access(permissions: [])))
        XCTAssertEqual(m.snapshot?.items.first?.quantityExact, "6.000000000001")
        XCTAssertEqual(m.snapshot?.items.first?.amountExact, "80.125000")
    }
    func testAuthorizedEmptyReadIsDistinctFromUnloadedOrDenied() async {
        let repo = OperationsAccessRepository(); repo.rows = []; let m = model(repo)
        concealed(m); await m.load(); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertEqual(m.snapshot?.items, [])
        XCTAssertNil(m.errorMessage); XCTAssertNil(m.outcomeMessage)
    }
    func testEveryRealDenialConcealsExistingProjectionAndOutcome() async {
        for error in denials {
            let repo = OperationsAccessRepository(); let m = model(repo); await m.load(); await submit(m)
            XCTAssertNotNil(m.outcomeMessage)
            repo.readHandler = { throw error }; await m.load(); concealed(m)
            XCTAssertTrue(m.accessScope.isDenied); XCTAssertEqual(m.errorMessage, BusinessReadAccessState.restrictedMessage)
        }
    }
    func testRealAPIUnauthorizedAndForbiddenInvalidateSharedConsumers() async {
        for code in [401, 403] {
            let shared = BusinessOperationsReadAccessScope(); let sibling = model(OperationsAccessRepository(), shared: shared)
            await sibling.load()
            let api = OperationsAccessAPIClient(data: Data(), failure: APIError.server(statusCode: code, code: nil, message: "private error", requestId: nil))
            let m = BusinessOperationsViewModel(scope: OperationsAccessFixture.scope(), access: OperationsAccessFixture.access(),
                repository: BusinessOperationsAPIRepository(apiClient: api), accessScope: shared)
            await m.load(); concealed(m); concealed(sibling); XCTAssertTrue(shared.isDenied)
            XCTAssertEqual(api.requests.count, 1)
        }
    }
    func testForeignOrganizationBranchAndActivityInvalidateSharedRead() async {
        for bad in [OperationsAccessFixture.snapshot(organization: "foreign"), OperationsAccessFixture.snapshot(branch: "foreign"),
                    OperationsAccessFixture.snapshot(activity: "foreign")] {
            let shared = BusinessOperationsReadAccessScope(); let sibling = model(OperationsAccessRepository(), shared: shared)
            await sibling.load(); let repo = OperationsAccessRepository(); repo.readHandler = { bad }
            let m = model(repo, shared: shared); await m.load(); concealed(m); concealed(sibling); XCTAssertTrue(shared.isDenied)
        }
    }
    func testUnpermittedAndUndeclaredItemModulesAreDenied() async {
        for bad in [OperationsAccessFixture.snapshot(modules: [.production, .logistics]),
                    OperationsAccessFixture.snapshot(rows: [OperationsAccessFixture.item(action: .recordDelivery)])] {
            let repo = OperationsAccessRepository(); repo.readHandler = { bad }
            let m = model(repo, access: OperationsAccessFixture.access(modules: ["business.production"]))
            await m.load(); concealed(m); XCTAssertTrue(m.accessScope.isDenied)
        }
    }
    func testDuplicateModulesResourcesAndActionsRejectWholeProjection() async {
        let row = OperationsAccessFixture.item()
        for bad in [OperationsAccessFixture.snapshot(modules: [.production, .production]),
                    OperationsAccessFixture.snapshot(rows: [row, row]),
                    OperationsAccessFixture.snapshot(rows: [OperationsAccessFixture.item(actions: [.reserveMaterial, .reserveMaterial])])] {
            let repo = OperationsAccessRepository(); repo.readHandler = { bad }; let m = model(repo)
            await m.load(); concealed(m); XCTAssertNotNil(m.errorMessage)
        }
    }
    func testMalformedAuthorityIdentityRevisionOrTimestampRejectsProjection() async {
        for bad in [OperationsAccessFixture.snapshot(source: "CLIENT"), OperationsAccessFixture.snapshot(calculated: true),
                    OperationsAccessFixture.snapshot(generated: ""),
                    OperationsAccessFixture.snapshot(rows: [OperationsAccessFixture.item(id: "not-a-uuid")]),
                    OperationsAccessFixture.snapshot(rows: [OperationsAccessFixture.item(revision: -1)]),
                    OperationsAccessFixture.snapshot(rows: [OperationsAccessFixture.item(updated: "")]),
                    OperationsAccessFixture.snapshot(rows: [OperationsAccessFixture.item(state: "")])] {
            let repo = OperationsAccessRepository(); repo.readHandler = { bad }; let m = model(repo)
            await m.load(); concealed(m); XCTAssertNotNil(m.errorMessage)
        }
    }
    func testKindAndActionMustBelongToReturnedModuleAndResource() async {
        for item in [OperationsAccessFixture.item(kind: "DELIVERY"),
                     OperationsAccessFixture.item(kind: "UNKNOWN"),
                     OperationsAccessFixture.item(actions: [.recordDelivery]),
                     OperationsAccessFixture.item(kind: "PRODUCTION_ORDER", actions: [.reserveMaterial])] {
            let repo = OperationsAccessRepository(); repo.rows = [item]; let m = model(repo)
            await m.load(); concealed(m); await m.submit(item.availableActions[0], for: item)
            XCTAssertTrue(repo.commands.isEmpty)
        }
    }
    func testSevenBackendKindsAndNullableRevisionsRemainReadable() async {
        let bindings: [(BusinessOperationsModule, String)] = [(.logistics, "RECEIPT"), (.logistics, "DELIVERY"),
            (.logistics, "TRANSPORT_TRIP"), (.commercialImports, "COMMERCIAL_IMPORT"), (.commercialImports, "LANDED_COST"),
            (.production, "PRODUCTION_ORDER"), (.production, "MATERIAL_REQUIREMENT")]
        let repo = OperationsAccessRepository(); repo.modules = BusinessOperationsModule.allCases
        repo.rows = bindings.map { OperationsAccessFixture.item(id: UUID().uuidString, module: $0.0, kind: $0.1, revision: nil, actions: []) }
        let m = model(repo); await m.load(); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertEqual(m.snapshot?.items, repo.rows)
    }
    func testSharedRecoveryCannotReviveAnotherConsumersOldReadOrOutcome() async {
        let shared = BusinessOperationsReadAccessScope(); let repo = OperationsAccessRepository(); let m = model(repo, shared: shared)
        await m.load(); await submit(m); XCTAssertNotNil(m.outcomeMessage)
        let otherRepo = OperationsAccessRepository(); let other = model(otherRepo, shared: shared)
        otherRepo.readHandler = { throw APIError.missingAccessToken }; await other.load(); concealed(m)
        otherRepo.readHandler = nil; await other.load(); XCTAssertTrue(other.hasAuthorizedRead); concealed(m)
        await m.load(); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertNil(m.outcomeMessage)
    }
    func testTransportErrorsAndCancellationCannotRecoverDenialOrLeakServerText() async {
        let repo = OperationsAccessRepository(); let m = model(repo); m.accessScope.deny()
        for error in [APIError.server(statusCode: 500, code: nil, message: "Secret quantity 123", requestId: nil), CancellationError()] as [Error] {
            repo.readHandler = { throw error }; await m.load(); concealed(m); XCTAssertTrue(m.accessScope.isDenied)
            XCTAssertFalse(m.errorMessage?.contains("123") == true)
        }
        repo.readHandler = nil; await m.load(); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertFalse(m.accessScope.isDenied)
    }
    func testRefreshConcealsRowsAndConfirmationWhileReadIsPending() async {
        let repo = OperationsAccessRepository(); let m = model(repo); await m.load(); await submit(m)
        let gate = OperationsAccessGate<BusinessOperationsSnapshot>(); repo.readHandler = { try await gate.value() }
        let task = Task { await m.load() }; await fulfillment(of: [gate.entered], timeout: 2)
        concealed(m); XCTAssertTrue(m.isLoading)
        gate.resolve(OperationsAccessFixture.snapshot()); await task.value; XCTAssertTrue(m.hasAuthorizedRead); XCTAssertNil(m.outcomeMessage)
    }
    func testClosedSurfaceDiscardsLateReadAndRequiresFreshReopenRead() async {
        let repo = OperationsAccessRepository(); let m = model(repo); let gate = OperationsAccessGate<BusinessOperationsSnapshot>()
        repo.readHandler = { try await gate.value() }; let task = Task { await m.load() }
        await fulfillment(of: [gate.entered], timeout: 2); m.clearSensitiveProjections()
        gate.resolve(OperationsAccessFixture.snapshot()); await task.value; concealed(m); XCTAssertFalse(m.isLoading)
        repo.readHandler = nil; await m.load(); XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testCancelledReadCannotPublishSuccessfulLateResponse() async {
        let repo = OperationsAccessRepository(); let m = model(repo); let gate = OperationsAccessGate<BusinessOperationsSnapshot>()
        repo.readHandler = { try await gate.value() }; let task = Task { await m.load() }
        await fulfillment(of: [gate.entered], timeout: 2); task.cancel()
        gate.resolve(OperationsAccessFixture.snapshot()); await task.value; concealed(m); XCTAssertFalse(m.isLoading)
    }
    func testSupersededSuccessAndDenialCannotReplaceNewAuthorizedRead() async {
        for denied in [false, true] {
            let repo = OperationsAccessRepository(); let m = model(repo); let gate = OperationsAccessGate<BusinessOperationsSnapshot>()
            repo.readHandler = { try await gate.value() }; let task = Task { await m.load() }
            await fulfillment(of: [gate.entered], timeout: 2); repo.readHandler = nil
            repo.rows = [OperationsAccessFixture.item(title: "Current")]; await m.load()
            if denied { gate.fail(APIError.missingAccessToken) } else { gate.resolve(OperationsAccessFixture.snapshot()) }
            await task.value; XCTAssertEqual(m.snapshot?.items.first?.title, "Current"); XCTAssertFalse(m.accessScope.isDenied)
        }
    }
    func testConcurrentSharedDenialDiscardsPendingSuccessfulRead() async {
        let shared = BusinessOperationsReadAccessScope(); let repo = OperationsAccessRepository(); let m = model(repo, shared: shared)
        let gate = OperationsAccessGate<BusinessOperationsSnapshot>(); repo.readHandler = { try await gate.value() }
        let task = Task { await m.load() }; await fulfillment(of: [gate.entered], timeout: 2)
        shared.deny(); gate.resolve(OperationsAccessFixture.snapshot()); await task.value; concealed(m); XCTAssertTrue(shared.isDenied)
    }
    func testContextChangePermanentlyInvalidatesOldModelAndPendingRead() async {
        for change in [0, 1, 2, 3, 4] {
            let repo = OperationsAccessRepository(); let m = model(repo); let gate = OperationsAccessGate<BusinessOperationsSnapshot>()
            repo.readHandler = { try await gate.value() }; let task = Task { await m.load() }
            await fulfillment(of: [gate.entered], timeout: 2)
            if change == 0 { await m.load(scope: OperationsAccessFixture.scope(organization: "other")) }
            if change == 1 { await m.load(scope: OperationsAccessFixture.scope(branch: "other")) }
            if change == 2 { await m.load(scope: OperationsAccessFixture.scope(activity: "other")) }
            if change == 3 { await m.load(access: OperationsAccessFixture.access(permissions: [])) }
            if change == 4 { await m.load(access: OperationsAccessFixture.access(modules: [])) }
            gate.resolve(OperationsAccessFixture.snapshot()); await task.value; concealed(m)
            repo.readHandler = nil; await m.load(); concealed(m); XCTAssertEqual(repo.calls, ["read"])
        }
    }
    func testUnloadedOrReadOnlyConsumerCannotSubmitOrRecoverThroughCommand() async {
        for loaded in [false, true] {
            let repo = OperationsAccessRepository(); let m = model(repo, access: OperationsAccessFixture.access(permissions: ["production.read"]))
            if loaded { await m.load() }
            await submit(m); concealed(m); XCTAssertTrue(repo.commands.isEmpty)
            XCTAssertEqual(repo.calls.count, loaded ? 1 : 0)
        }
    }
    func testForeignAndModifiedRowsCannotStartCommandPreflight() async {
        for row in [OperationsAccessFixture.item(id: "00000000-0000-0000-0000-000000000002"),
                    OperationsAccessFixture.item(title: "Forged"), OperationsAccessFixture.item(revision: 99),
                    OperationsAccessFixture.item(payload: ["pendingReservationExact": "999"])] {
            let repo = OperationsAccessRepository(); let m = model(repo); await m.load()
            await m.submit(.reserveMaterial, for: row); concealed(m); XCTAssertEqual(repo.calls, ["read"])
        }
    }
    func testUnadvertisedActionCannotStartPreflight() async {
        let repo = OperationsAccessRepository(); let m = model(repo); await m.load()
        await m.submit(.recordMaterialIssue, for: OperationsAccessFixture.item())
        concealed(m); XCTAssertEqual(repo.calls, ["read"])
    }
    func testChangedRevisionPayloadOrMissingResourceAtPreflightPreventsPOST() async {
        for rows in [[OperationsAccessFixture.item(revision: 4)], [OperationsAccessFixture.item(payload: ["pendingReservationExact": "2.0"])], []] {
            let repo = OperationsAccessRepository(); let m = model(repo); await m.load(); repo.rows = rows
            await submit(m); concealed(m); XCTAssertEqual(repo.calls, ["read", "read"]); XCTAssertTrue(repo.commands.isEmpty)
        }
    }
    func testEveryPreflightDenialStopsPOSTAndInvalidatesSharedProjection() async {
        for error in denials {
            let shared = BusinessOperationsReadAccessScope(); let sibling = model(OperationsAccessRepository(), shared: shared)
            await sibling.load(); let repo = OperationsAccessRepository(); let m = model(repo, shared: shared); await m.load()
            repo.readHandler = { throw error }; await submit(m); concealed(m); concealed(sibling)
            XCTAssertTrue(repo.commands.isEmpty); XCTAssertEqual(repo.calls.count, 2)
        }
    }
    func testAllFiveActionsUseExactBackendPayloadsAndStableIdempotency() async {
        for action in OperationsAccessFixture.actions {
            let row = OperationsAccessFixture.item(action: action); let repo = OperationsAccessRepository()
            repo.rows = [row]; repo.modules = [row.module]; let m = model(repo); await m.load()
            XCTAssertTrue(m.canSubmit(action, for: row)); await m.submit(action, for: row)
            XCTAssertEqual(repo.calls, ["read", "read", "command", "read"])
            XCTAssertEqual(repo.commands.first?.action, action); XCTAssertEqual(repo.commands.first?.resourceId, row.id)
            let expected: [String: String]
            switch action {
            case .recordDelivery:
                expected = ["evidenceThreadId": "00000000-0000-0000-0000-000000000003", "recipientLabel": "Recepción verificada",
                    "capturedAt": "2026-09-11T00:00:00Z", "checksumSha256": String(repeating: "a", count: 64)]
            case .allocateLandedCost: expected = [:]
            case .reserveMaterial: expected = ["quantityExact": "4.750000000001"]
            case .recordMaterialIssue: expected = ["quantityExact": "1.250000000001"]
            case .recordFinishedGoods: expected = ["quantityExact": "6.000000000001", "evidenceThreadId": "00000000-0000-0000-0000-000000000003"]
            }
            XCTAssertEqual(repo.commands.first?.payload, expected)
            XCTAssertEqual(repo.keys.first, "business-operations-\(action.rawValue.lowercased())-\(row.id)")
            XCTAssertEqual(repo.scopes, Array(repeating: OperationsAccessFixture.scope(), count: 4))
            XCTAssertTrue(m.hasAuthorizedRead); XCTAssertNotNil(m.outcomeMessage)
        }
    }
    func testNullableRevisionMaterialAndCostActionsRemainSupported() async {
        for action in [BusinessOperationAction.reserveMaterial, .recordMaterialIssue, .allocateLandedCost] {
            let repo = OperationsAccessRepository(); let row = OperationsAccessFixture.item(action: action, revision: nil)
            repo.rows = [row]; repo.modules = [row.module]; let m = model(repo); await m.load(); await m.submit(action, for: row)
            XCTAssertEqual(repo.commands.count, 1); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertNotNil(m.outcomeMessage)
        }
    }
    func testMissingRequiredBackendPayloadPreventsEveryAffectedWrite() async {
        for action in [BusinessOperationAction.recordDelivery, .reserveMaterial, .recordMaterialIssue, .recordFinishedGoods] {
            let row = OperationsAccessFixture.item(action: action, payload: [:]); let repo = OperationsAccessRepository()
            repo.rows = [row]; repo.modules = [row.module]; let m = model(repo); await m.load(); await m.submit(action, for: row)
            concealed(m); XCTAssertTrue(repo.commands.isEmpty); XCTAssertEqual(repo.calls.count, 2)
        }
    }
    func testBlankProductionQuantityCannotBeSent() async {
        let repo = OperationsAccessRepository(); let row = OperationsAccessFixture.item(action: .recordFinishedGoods, quantity: " ")
        repo.rows = [row]; let m = model(repo); await m.load(); await m.submit(.recordFinishedGoods, for: row)
        concealed(m); XCTAssertTrue(repo.commands.isEmpty)
    }
    func testEveryCommandDenialStopsPostflightAndInvalidatesSharedConsumers() async {
        for error in denials {
            let shared = BusinessOperationsReadAccessScope(); let sibling = model(OperationsAccessRepository(), shared: shared); await sibling.load()
            let repo = OperationsAccessRepository(); let m = model(repo, shared: shared); await m.load()
            repo.commandHandler = { _, _ in throw error }; await submit(m); concealed(m); concealed(sibling)
            XCTAssertEqual(repo.calls, ["read", "read", "command"]); XCTAssertTrue(shared.isDenied)
        }
    }
    func testAcknowledgementRequiresOwnMatchingPostflightReadBeforeConfirmation() async {
        let repo = OperationsAccessRepository(); let m = model(repo); await m.load()
        let gate = OperationsAccessGate<BusinessOperationsSnapshot>()
        repo.commandHandler = { request, correlation in
            repo.readHandler = { try await gate.value() }
            return OperationsAccessFixture.outcome(action: request.action, id: request.resourceId, correlation: correlation)
        }
        let task = Task { await self.submit(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        concealed(m); XCTAssertTrue(m.isLoading); XCTAssertEqual(repo.commands.count, 1)
        gate.resolve(OperationsAccessFixture.snapshot(rows: [OperationsAccessFixture.item(revision: 4)])); await task.value
        XCTAssertEqual(m.snapshot?.items.first?.revision, 4); XCTAssertNotNil(m.outcomeMessage)
    }
    func testPostflightDenialConcealsAcknowledgementAndInvalidatesSharedRead() async {
        for error in denials {
            let shared = BusinessOperationsReadAccessScope(); let sibling = model(OperationsAccessRepository(), shared: shared); await sibling.load()
            let repo = OperationsAccessRepository(); let m = model(repo, shared: shared); await m.load()
            repo.commandHandler = { request, correlation in
                repo.readHandler = { throw error }
                return OperationsAccessFixture.outcome(action: request.action, id: request.resourceId, correlation: correlation)
            }
            await submit(m); concealed(m); concealed(sibling); XCTAssertTrue(shared.isDenied); XCTAssertEqual(repo.calls.count, 4)
        }
    }
    func testMismatchedOutcomeActionResourceAuthorityEffectOrCorrelationStopsReadback() async {
        for bad in [OperationsAccessFixture.outcome(action: .recordMaterialIssue),
                    OperationsAccessFixture.outcome(id: "00000000-0000-0000-0000-000000000002"),
                    OperationsAccessFixture.outcome(source: "CLIENT"), OperationsAccessFixture.outcome(effect: "bad"),
                    OperationsAccessFixture.outcome(count: 0), OperationsAccessFixture.outcome(state: ""),
                    OperationsAccessFixture.outcome(correlation: "wrong")] {
            let repo = OperationsAccessRepository(); let m = model(repo); await m.load(); repo.commandHandler = { _, _ in bad }
            await submit(m); concealed(m); XCTAssertEqual(repo.calls, ["read", "read", "command"])
        }
    }
    func testHistoricalReplayCorrelationStillRequiresFreshMatchingRead() async {
        let repo = OperationsAccessRepository(); let m = model(repo); await m.load()
        repo.commandHandler = { _, _ in OperationsAccessFixture.outcome(replayed: true, correlation: "original-correlation") }
        await submit(m); XCTAssertTrue(m.outcomeMessage?.contains("no se duplicó") == true)
        XCTAssertEqual(repo.calls, ["read", "read", "command", "read"])
    }
    func testForeignPostflightScopeCannotPublishEvenWithValidAcknowledgement() async {
        let repo = OperationsAccessRepository(); let m = model(repo); await m.load()
        repo.commandHandler = { request, correlation in
            repo.readHandler = { OperationsAccessFixture.snapshot(activity: "other") }
            return OperationsAccessFixture.outcome(action: request.action, id: request.resourceId, correlation: correlation)
        }
        await submit(m); concealed(m); XCTAssertTrue(m.accessScope.isDenied)
    }
    func testMissingChangedKindAndRegressedPostflightResourceCannotConfirm() async {
        for rows in [[], [OperationsAccessFixture.item(kind: "PRODUCTION_ORDER", actions: [])],
                     [OperationsAccessFixture.item(revision: 2)], [OperationsAccessFixture.item(revision: nil)]] {
            let repo = OperationsAccessRepository(); let m = model(repo); await m.load()
            repo.commandHandler = { request, correlation in
                repo.rows = rows
                return OperationsAccessFixture.outcome(action: request.action, id: request.resourceId, correlation: correlation)
            }
            await submit(m); concealed(m); XCTAssertNotNil(m.errorMessage); XCTAssertEqual(repo.commands.count, 1)
        }
    }
    func testTransportFailureAfterAcknowledgementConcealsPriorDataAndConfirmation() async {
        let repo = OperationsAccessRepository(); let m = model(repo); await m.load()
        repo.commandHandler = { request, correlation in
            repo.readHandler = { throw APIError.server(statusCode: 500, code: nil, message: "private stock=123", requestId: nil) }
            return OperationsAccessFixture.outcome(action: request.action, id: request.resourceId, correlation: correlation)
        }
        await submit(m); concealed(m); XCTAssertFalse(m.errorMessage?.contains("123") == true)
        XCTAssertFalse(m.accessScope.isDenied)
    }
    func testConcurrentCommandDoesNotDuplicatePreflightOrPOST() async {
        let repo = OperationsAccessRepository(); let m = model(repo); await m.load()
        let gate = OperationsAccessGate<BusinessOperationsSnapshot>(); repo.readHandler = { try await gate.value() }
        let task = Task { await self.submit(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        await submit(m); XCTAssertEqual(repo.calls, ["read", "read"]); XCTAssertEqual(m.activeResourceIds, [OperationsAccessFixture.item().id])
        repo.readHandler = nil; gate.resolve(OperationsAccessFixture.snapshot()); await task.value
        XCTAssertEqual(repo.commands.count, 1); XCTAssertTrue(m.activeResourceIds.isEmpty)
    }
    func testCloseOrCancellationBeforePreflightReturnsPreventsPOST() async {
        for cancel in [false, true] {
            let repo = OperationsAccessRepository(); let m = model(repo); await m.load()
            let gate = OperationsAccessGate<BusinessOperationsSnapshot>(); repo.readHandler = { try await gate.value() }
            let task = Task { await self.submit(m) }; await fulfillment(of: [gate.entered], timeout: 2)
            if cancel { task.cancel() } else { m.clearSensitiveProjections() }
            gate.resolve(OperationsAccessFixture.snapshot()); await task.value; concealed(m); XCTAssertTrue(repo.commands.isEmpty)
        }
    }
    func testLateCommandSuccessAfterCloseCancellationOrSharedDenialCannotReadBack() async {
        for reason in [0, 1, 2] {
            let repo = OperationsAccessRepository(); let m = model(repo); await m.load()
            let gate = OperationsAccessGate<BusinessOperationCommandOutcome>(); repo.commandHandler = { _, _ in try await gate.value() }
            let task = Task { await self.submit(m) }; await fulfillment(of: [gate.entered], timeout: 2)
            if reason == 0 { m.clearSensitiveProjections() }
            if reason == 1 { task.cancel() }
            if reason == 2 { m.accessScope.deny() }
            gate.resolve(OperationsAccessFixture.outcome()); await task.value; concealed(m)
            XCTAssertEqual(repo.calls, ["read", "read", "command"])
        }
    }
    func testLateCommandDenialCannotInvalidateAReopenedAuthorizedSurface() async {
        let repo = OperationsAccessRepository(); let m = model(repo); await m.load()
        let gate = OperationsAccessGate<BusinessOperationCommandOutcome>(); repo.commandHandler = { _, _ in try await gate.value() }
        let task = Task { await self.submit(m) }; await fulfillment(of: [gate.entered], timeout: 2)
        m.clearSensitiveProjections(); await m.load(); XCTAssertTrue(m.hasAuthorizedRead)
        gate.fail(APIError.missingAccessToken); await task.value
        XCTAssertTrue(m.hasAuthorizedRead); XCTAssertFalse(m.accessScope.isDenied); XCTAssertNil(m.outcomeMessage)
    }
    func testClosedOrDeniedSurfaceDiscardsLatePostflightSuccess() async {
        for denied in [false, true] {
            let repo = OperationsAccessRepository(); let m = model(repo); await m.load()
            let gate = OperationsAccessGate<BusinessOperationsSnapshot>()
            repo.commandHandler = { request, correlation in
                repo.readHandler = { try await gate.value() }
                return OperationsAccessFixture.outcome(action: request.action, id: request.resourceId, correlation: correlation)
            }
            let task = Task { await self.submit(m) }; await fulfillment(of: [gate.entered], timeout: 2)
            if denied { m.accessScope.deny() } else { m.clearSensitiveProjections() }
            gate.resolve(OperationsAccessFixture.snapshot()); await task.value; concealed(m)
        }
    }
    func testRealSnapshotRepositoryUsesCanonicalScopedGETAndPreservesPrecision() async throws {
        let api = OperationsAccessAPIClient(data: Data(OperationsAccessFixture.snapshotJSON.utf8))
        let m = BusinessOperationsViewModel(scope: OperationsAccessFixture.scope(), access: OperationsAccessFixture.access(),
            repository: BusinessOperationsAPIRepository(apiClient: api))
        await m.load(); XCTAssertTrue(m.hasAuthorizedRead)
        XCTAssertEqual(m.snapshot?.items.first?.quantityExact, "6.000000000001")
        XCTAssertNil(m.snapshot?.items.first?.revision)
        let request = try XCTUnwrap(api.requests.first)
        XCTAssertEqual(request.method, .get); XCTAssertEqual(request.path, "/api/v1/business/runtime/operations")
        XCTAssertEqual(request.headers[BusinessHeaders.organizationId], "org")
        XCTAssertEqual(request.headers[BusinessHeaders.branchId], "branch")
        XCTAssertEqual(request.headers[BusinessHeaders.activityId], "activity")
        XCTAssertNil(request.body)
    }
    func testRealRepositoryDecodedForeignScopeCannotGrantAccess() async {
        let data = Data(OperationsAccessFixture.snapshotJSON.replacingOccurrences(of: "\"branch\"", with: "\"foreign\"").utf8)
        let api = OperationsAccessAPIClient(data: data)
        let m = BusinessOperationsViewModel(scope: OperationsAccessFixture.scope(), access: OperationsAccessFixture.access(),
            repository: BusinessOperationsAPIRepository(apiClient: api))
        await m.load(); concealed(m); XCTAssertTrue(m.accessScope.isDenied)
    }
}

@MainActor
private enum OperationsAccessFixture {
    static let actions: [BusinessOperationAction] = [.recordDelivery, .allocateLandedCost, .reserveMaterial, .recordMaterialIssue, .recordFinishedGoods]
    static func scope(organization: String = "org", branch: String = "branch", activity: String = "activity") -> BusinessOperationsScope {
        .init(organizationId: organization, branchId: branch, activityId: activity)
    }
    static func access(modules: Set<String> = ["business.production", "business.logistics", "business.commercial_imports"],
                       permissions: Set<String> = ["*"]) -> BusinessOperationsAccessContext {
        .init(activeModules: modules, effectivePermissions: permissions)
    }
    static func item(action: BusinessOperationAction = .reserveMaterial,
                     id: String = "00000000-0000-0000-0000-000000000001", module: BusinessOperationsModule? = nil,
                     kind: String? = nil, title: String = "Material", state: String = "PLANNED",
                     revision: Int? = 3, quantity: String? = "6.000000000001", updated: String = "2026-09-11T00:00:00Z",
                     actions: [BusinessOperationAction]? = nil, payload: [String: String]? = nil) -> BusinessOperationItem {
        let binding: (BusinessOperationsModule, String)
        switch action {
        case .recordDelivery: binding = (.logistics, "DELIVERY")
        case .allocateLandedCost: binding = (.commercialImports, "LANDED_COST")
        case .reserveMaterial, .recordMaterialIssue: binding = (.production, "MATERIAL_REQUIREMENT")
        case .recordFinishedGoods: binding = (.production, "PRODUCTION_ORDER")
        }
        return .init(id: id, module: module ?? binding.0, kind: kind ?? binding.1, title: title, reference: "OPERATION-1",
            state: state, quantityExact: quantity, baseQuantityExact: "6.000000000001", unitCode: "KG", amountExact: "80.125000",
            secondaryAmountExact: nil, currencyCode: "EUR", revision: revision, updatedAt: updated, evidenceRequired: false,
            availableActions: actions ?? [action], commandPayload: payload ?? ["pendingReservationExact": "4.750000000001",
                "pendingIssueExact": "1.250000000001", "evidenceThreadId": "00000000-0000-0000-0000-000000000003",
                "recipientLabel": "Recepción verificada", "capturedAt": "2026-09-11T00:00:00Z", "checksumSha256": String(repeating: "a", count: 64),
                "proofCount": "1", "materialCostExact": "80.125000"])
    }
    static func snapshot(rows: [BusinessOperationItem]? = nil, organization: String = "org", branch: String = "branch",
                         activity: String = "activity", modules: [BusinessOperationsModule] = [.production],
                         source: String = "POSTGRESQL", calculated: Bool = false, generated: String = "2026-09-11T00:00:00Z") -> BusinessOperationsSnapshot {
        .init(organizationId: organization, branchId: branch, activityId: activity, generatedAt: generated,
            modules: modules, items: rows ?? [item()], authoritativeSource: source, clientCalculationAllowed: calculated)
    }
    static func outcome(action: BusinessOperationAction = .reserveMaterial, id: String = "00000000-0000-0000-0000-000000000001",
                        state: String = "RESERVED", effect: String = "00000000-0000-0000-0000-000000000004", count: Int = 1,
                        replayed: Bool = false, correlation: String? = nil, source: String = "POSTGRESQL") -> BusinessOperationCommandOutcome {
        .init(action: action, resourceId: id, state: state, effectId: effect, effectCount: count,
            idempotencyReplayed: replayed, correlationId: correlation, authoritativeSource: source)
    }
    static let snapshotJSON = #"""
    {"organizationId":"org","branchId":"branch","activityId":"activity","generatedAt":"2026-09-11T00:00:00Z",
     "modules":["business.production"],"authoritativeSource":"POSTGRESQL","clientCalculationAllowed":false,
     "items":[{"id":"00000000-0000-0000-0000-000000000001","module":"business.production","kind":"MATERIAL_REQUIREMENT",
      "title":"Material","reference":"OPERATION-1","state":"PLANNED","quantityExact":"6.000000000001",
      "baseQuantityExact":"6.000000000001","unitCode":"KG","amountExact":"80.125000","secondaryAmountExact":null,
      "currencyCode":"EUR","revision":null,"updatedAt":"2026-09-11T00:00:00Z","evidenceRequired":false,
      "availableActions":["RESERVE_MATERIAL"],"commandPayload":{"pendingReservationExact":"4.750000000001"}}]}
    """#
}

@MainActor
private final class OperationsAccessGate<Value> {
    let entered = XCTestExpectation(description: "operations response held")
    private var continuation: CheckedContinuation<Value, Error>?
    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { continuation = $0; entered.fulfill() }
    }
    func resolve(_ value: Value) {
        guard let continuation else { XCTFail("Expected a suspended operations request"); return }
        self.continuation = nil; continuation.resume(returning: value)
    }
    func fail(_ error: Error) {
        guard let continuation else { XCTFail("Expected a suspended operations request"); return }
        self.continuation = nil; continuation.resume(throwing: error)
    }
}

@MainActor
private final class OperationsAccessRepository: BusinessOperationsRepository {
    var rows = [OperationsAccessFixture.item()]
    var modules: [BusinessOperationsModule] = [.production]
    var calls: [String] = []
    var scopes: [BusinessOperationsScope] = []
    var commands: [BusinessOperationCommandRequest] = []
    var keys: [String] = []
    var readHandler: (() async throws -> BusinessOperationsSnapshot)?
    var commandHandler: ((BusinessOperationCommandRequest, String) async throws -> BusinessOperationCommandOutcome)?
    func loadSnapshot(scope: BusinessOperationsScope) async throws -> BusinessOperationsSnapshot {
        calls.append("read"); scopes.append(scope)
        if let readHandler { return try await readHandler() }
        return OperationsAccessFixture.snapshot(rows: rows, modules: modules)
    }
    func submit(scope: BusinessOperationsScope, request: BusinessOperationCommandRequest,
                idempotencyKey: IdempotencyKey, correlationId: String) async throws -> BusinessOperationCommandOutcome {
        calls.append("command"); scopes.append(scope); commands.append(request); keys.append(idempotencyKey.rawValue)
        if let commandHandler { return try await commandHandler(request, correlationId) }
        return OperationsAccessFixture.outcome(action: request.action, id: request.resourceId, correlation: correlationId)
    }
}

private final class OperationsAccessAPIClient: APIClient, @unchecked Sendable {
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
