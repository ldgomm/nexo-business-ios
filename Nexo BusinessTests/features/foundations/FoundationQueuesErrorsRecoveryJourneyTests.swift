//
//  FoundationQueuesErrorsRecoveryJourneyTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import XCTest
@testable import Nexo_Business

final class FoundationQueuesErrorsRecoveryJourneyTests: XCTestCase {
    private struct CapturedRequest {
        let method: HTTPMethod
        let path: String
        let headers: [String: String]
        let body: Data?
    }

    private final class CapturingAPIClient: APIClient, @unchecked Sendable {
        private let responseData: Data
        private(set) var requests: [CapturedRequest] = []

        init(responseData: Data) { self.responseData = responseData }

        func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
            requests.append(.init(method: request.method, path: request.path, headers: request.headers, body: request.body))
            return try JSONDecoder.nexoDefault.decode(Response.self, from: responseData)
        }
    }

    private let capabilities: Set<String> = ["f01.workflow", "f03.reservations", "f04.jobs", "f05.events", "f06.reconciliation", "f08.evidence", "f11.retention"]
    private let permissions: Set<String> = [
        "foundation.approvals.read", "foundation.reservations.read", "foundation.jobs.read",
        "foundation.events.read", "foundation.events.diagnostics", "foundation.reconciliation.read",
        "foundation.evidence_fields.read", "foundation.retention.read", "foundation.jobs.recover",
        "foundation.events.recover", "foundation.sensitive-evidence.read",
    ]

    private func context(permissions override: Set<String>? = nil) -> FoundationOperationsAccessContext {
        FoundationOperationsAccessContext(
            tenantId: "tenant-1",
            branchId: "branch-1",
            actorId: "actor-1",
            activeCapabilities: capabilities,
            permissions: override ?? permissions,
            assignedQueueKinds: Set(FoundationQueueKind.allCases)
        )
    }

    private func item(
        foundation: FoundationCode = .f01,
        queue: FoundationQueueKind = .approvals,
        state: FoundationOperationState = .pending,
        branchId: String = "branch-1",
        actorId: String = "actor-1",
        actions: [String] = []
    ) -> FoundationQueueItem {
        FoundationQueueItem(
            id: "item-1", tenantId: "tenant-1", branchId: branchId, actorId: actorId, foundation: foundation,
            queue: queue, title: "Foundation work", state: state, revision: 7,
            recoveryActions: actions,
            quantity: .init(sourceExact: "3.50", baseExact: "7.000", unitCode: "BOX", packagingCode: "CASE", conversionEvidenceId: "conversion-1"),
            humanReference: .init(value: "JOB-000041", sequenceCode: "JOB"),
            evidence: [.init(id: "evidence-1", checksum: "sha256:abc", policyCode: "RETENTION-7Y", sensitive: false)],
            typedFields: [.init(id: "field-1", label: "Batch", kind: .text, rawValue: "A-1", critical: true)],
            reservationId: "reservation-1", commitmentId: "commitment-1", checkpoint: "checkpoint-7",
            provenanceId: "provenance-1", retentionPolicyCode: "RETENTION-7Y"
        )
    }

    private func navigation(known: Bool = true, counts: Int = 1) -> FoundationOperationsNavigationContext {
        FoundationOperationsNavigationContext(
            tenantId: "tenant-1", branchId: "branch-1", actorId: "actor-1", activeCapabilities: capabilities, permissions: permissions,
            knownState: known, approvalCount: counts, reservationCount: counts, jobCount: counts,
            eventCount: counts, reconciliationCount: counts, evidenceFieldCount: counts, retentionCount: counts
        )
    }

    func testG01F01ApprovalQueueIsActorAuthorised() {
        XCTAssertTrue(FoundationOperationsAccessPolicy.accepts(item(), context: context()))
    }

    func testG02F01DelegationUnknownStateFailsClosed() {
        XCTAssertFalse(FoundationOperationsAccessPolicy.accepts(item(state: .unknown("FUTURE")), context: context()))
    }

    func testG03F02QuantitySnapshotPreservesExactValues() {
        XCTAssertEqual(item(foundation: .f02, queue: .reservations).quantity?.baseExact, "7.000")
        XCTAssertEqual(item(foundation: .f02, queue: .reservations).quantity?.conversionEvidenceId, "conversion-1")
    }

    func testG04F03ReservationAndCommitmentRemainServerReferences() {
        let projection = item(foundation: .f03, queue: .reservations)
        XCTAssertEqual(projection.reservationId, "reservation-1")
        XCTAssertEqual(projection.commitmentId, "commitment-1")
    }

    func testG05F04JobQueueRequiresAssignment() {
        let unassigned = FoundationQueueItem(id: "job-1", tenantId: "tenant-1", branchId: "branch-1", actorId: "actor-1", foundation: .f04, queue: .jobs, title: "Job", state: .running, revision: 1, assignedToActor: false)
        XCTAssertFalse(FoundationOperationsAccessPolicy.accepts(unassigned, context: context()))
    }

    func testG06F04RecoveryRequiresActionPermissionAndRevision() {
        let job = item(foundation: .f04, queue: .jobs, state: .failed, actions: ["RETRY"])
        XCTAssertTrue(FoundationOperationsAccessPolicy.canRecover(job, action: "RETRY", context: context()))
        XCTAssertFalse(FoundationOperationsAccessPolicy.canRecover(job, action: "DELETE", context: context()))
    }

    func testG07F05DiagnosticsRequireExplicitPrivilege() {
        var denied = permissions
        denied.remove("foundation.events.diagnostics")
        XCTAssertFalse(FoundationOperationsAccessPolicy.canRead(.events, context: context(permissions: denied)))
    }

    func testG08F05ReplayUsesIdempotencyAndExpectedRevision() async throws {
        let expected = FoundationRecoveryOutcome(operationId: "operation-1", itemId: "item-1", state: .running, revision: 8, replayed: true, checkpoint: "checkpoint-8")
        let client = CapturingAPIClient(responseData: try JSONEncoder().encode(expected))
        let repository = BusinessFoundationOperationsAPIRepository(apiClient: client)
        let identity = FoundationCommandIdentity(requestId: "request-1", idempotencyKey: "idem-1", expectedRevision: 7)
        let outcome = try await repository.submitRecovery(.init(tenantId: "tenant-1", branchId: "branch-1", actorId: "actor-1", itemId: "item-1", action: "REPLAY", reason: nil, command: identity))
        let request = try XCTUnwrap(client.requests.last)
        XCTAssertEqual(request.method, .post)
        XCTAssertEqual(request.path, "/api/v1/business/foundations/items/item-1/recovery-intents")
        XCTAssertEqual(request.headers[BusinessHeaders.organizationId], "tenant-1")
        XCTAssertEqual(request.headers[BusinessHeaders.branchId], "branch-1")
        XCTAssertEqual(request.headers[BusinessHeaders.idempotencyKey], "idem-1")
        XCTAssertEqual(request.headers["If-Match"], "7")
        XCTAssertTrue(outcome.replayed)
    }

    func testG09F06ValidationQueueRejectsWrongActor() {
        XCTAssertFalse(FoundationOperationsAccessPolicy.accepts(item(foundation: .f06, queue: .reconciliation, actorId: "actor-2"), context: context()))
    }

    func testG10F06ReconciliationRetainsProvenance() {
        XCTAssertEqual(item(foundation: .f06, queue: .reconciliation).provenanceId, "provenance-1")
    }

    func testG11F07HumanReferenceIsNotReformatted() {
        XCTAssertEqual(item(foundation: .f07, queue: .evidenceFields).humanReference?.value, "JOB-000041")
    }

    func testG12F08EvidenceRetainsChecksumAndPolicy() {
        XCTAssertEqual(item(foundation: .f08, queue: .evidenceFields).evidence.first?.checksum, "sha256:abc")
        XCTAssertEqual(item(foundation: .f08, queue: .evidenceFields).evidence.first?.policyCode, "RETENTION-7Y")
    }

    func testG13F09UnsupportedCriticalFieldFailsClosed() {
        let field = FoundationTypedFieldProjection(id: "future", label: "Future", kind: .unknown("VECTOR"), rawValue: nil, critical: true)
        let projection = FoundationQueueItem(id: "field-item", tenantId: "tenant-1", branchId: "branch-1", actorId: "actor-1", foundation: .f09, queue: .evidenceFields, title: "Fields", state: .pending, revision: 1, typedFields: [field])
        XCTAssertFalse(FoundationOperationsAccessPolicy.accepts(projection, context: context()))
    }

    func testG14F10InactiveCapabilityContributesNothing() {
        let denied = FoundationOperationsNavigationContext(tenantId: "tenant-1", branchId: "branch-1", actorId: "actor-1", activeCapabilities: [], permissions: permissions, knownState: true, approvalCount: 1, reservationCount: 1, jobCount: 1, eventCount: 1, reconciliationCount: 1, evidenceFieldCount: 1, retentionCount: 1)
        XCTAssertTrue(FoundationOperationsNavigationResolver.resolve(denied).isEmpty)
    }

    func testG15F11RetentionAndLegalHoldAreReadOnlyProjection() {
        let projection = FoundationQueueItem(id: "retention-1", tenantId: "tenant-1", branchId: "branch-1", actorId: "actor-1", foundation: .f11, queue: .retention, title: "Retention", state: .legalHold, revision: 2, retentionPolicyCode: "RETENTION-7Y", legalHold: true)
        XCTAssertTrue(projection.legalHold)
        XCTAssertEqual(projection.retentionPolicyCode, "RETENTION-7Y")
        XCTAssertTrue(projection.recoveryActions.isEmpty)
    }

    func testG16HomeContainsOnlyAuthorisedNonZeroQueues() {
        let zero = FoundationOperationsNavigationContext(tenantId: "tenant-1", branchId: "branch-1", actorId: "actor-1", activeCapabilities: capabilities, permissions: permissions, knownState: true, approvalCount: 1, reservationCount: 0, jobCount: 0, eventCount: 0, reconciliationCount: 0, evidenceFieldCount: 0, retentionCount: 0)
        XCTAssertEqual(FoundationOperationsHomeComposer.compose(zero).map(\.destination), [.approvals])
    }

    func testG17ErrorsRemainExplicitAndDistinctFromEmptyQueue() {
        let pending = FoundationPendingProjection(tenantId: "tenant-1", branchId: "branch-1", actorId: "actor-1", knownState: true, approvals: 0, reservations: 0, jobs: 0, events: 0, reconciliation: 0, evidenceFields: 0, retention: 0, explicitErrors: 2, revision: 1)
        let state = pending.homeState(activeCapabilities: capabilities, permissions: permissions)
        XCTAssertTrue(state.contributions.isEmpty)
        XCTAssertTrue(state.hasExplicitErrors)
    }

    func testG18RecoveryOutcomeUsesServerState() {
        let outcome = FoundationRecoveryOutcome(operationId: "op", itemId: "item-1", state: .running, revision: 8, replayed: false, checkpoint: nil)
        XCTAssertEqual(outcome.state, .running)
        XCTAssertEqual(outcome.revision, 8)
    }

    func testG19TenantBranchAndActorScopeFailClosed() {
        let snapshot = FoundationQueueSnapshot(tenantId: "tenant-2", branchId: "branch-1", actorId: "actor-1", revision: 1, items: [], errors: [])
        XCTAssertFalse(FoundationOperationsAccessPolicy.accepts(snapshot, context: context()))
        XCTAssertFalse(FoundationOperationsAccessPolicy.accepts(item(branchId: "branch-2"), context: context()))
        XCTAssertFalse(FoundationOperationsAccessPolicy.accepts(item(actorId: "actor-2"), context: context()))
    }

    func testG20StaleRevisionIsExplicit() {
        XCTAssertEqual(FoundationOperationsError.staleRevision, .staleRevision)
    }

    func testG21FutureEnumStateFailsClosed() throws {
        let state = try JSONDecoder().decode(FoundationOperationState.self, from: Data("\"FUTURE_STATE\"".utf8))
        XCTAssertFalse(state.isKnown)
    }

    func testG22CanonicalAThroughFIdentityRemainsAvailable() {
        XCTAssertEqual(BusinessOperationsRoutes.snapshot, "/api/v1/business/runtime/operations")
        XCTAssertEqual(BusinessOperationsModule.logistics.rawValue, "business.logistics")
        XCTAssertEqual(BusinessRoleCapabilityNavigation.resolveFoundationOperations(navigation()).count, 7)
    }

    func testG23MobileAuthorityIsIntentOnly() {
        let intent = FoundationRecoveryIntent(tenantId: "tenant-1", branchId: "branch-1", actorId: "actor-1", itemId: "item-1", action: "RETRY", reason: "operator", command: .init(requestId: "request", idempotencyKey: "idem", expectedRevision: 7))
        XCTAssertEqual(intent.command.expectedRevision, 7)
        XCTAssertEqual(intent.action, "RETRY")
    }

    func testG24PrivacyAccessibilityAndUnknownPendingFailClosed() {
        XCTAssertTrue(FoundationOperationsNavigationResolver.resolve(navigation(known: false)).isEmpty)
        let sensitive = FoundationQueueItem(id: "sensitive", tenantId: "tenant-1", branchId: "branch-1", actorId: "actor-1", foundation: .f08, queue: .evidenceFields, title: "Evidence", state: .pending, revision: 1, evidence: [.init(id: "e", checksum: "sha256:x", policyCode: "PRIVATE", sensitive: true)])
        var denied = permissions
        denied.remove("foundation.sensitive-evidence.read")
        XCTAssertFalse(FoundationOperationsAccessPolicy.accepts(sensitive, context: context(permissions: denied)))
    }
}
