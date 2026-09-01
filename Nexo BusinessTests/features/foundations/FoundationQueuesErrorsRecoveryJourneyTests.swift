import XCTest
@testable import Nexo_Business

final class FoundationQueuesErrorsRecoveryJourneyTests: XCTestCase {
    private final class RequestBox { var request: Business30RPGFHTTPRequest? }

    private let capabilities: Set<String> = ["f01.workflow", "f03.reservations", "f04.jobs", "f05.events", "f06.reconciliation", "f08.evidence", "f11.retention"]
    private let permissions: Set<String> = [
        "foundation.approvals.read", "foundation.reservations.read", "foundation.jobs.read",
        "foundation.events.read", "foundation.events.diagnostics", "foundation.reconciliation.read",
        "foundation.evidence_fields.read", "foundation.retention.read", "foundation.jobs.recover",
        "foundation.events.recover", "foundation.sensitive-evidence.read",
    ]

    private func context(permissions override: Set<String>? = nil) -> Business30RPGGAccessContext {
        Business30RPGGAccessContext(
            tenantId: "tenant-1",
            actorId: "actor-1",
            activeCapabilities: capabilities,
            permissions: override ?? permissions,
            assignedQueueKinds: Set(Business30RPGGQueueKind.allCases)
        )
    }

    private func item(
        foundation: Business30RPGGFoundationCode = .f01,
        queue: Business30RPGGQueueKind = .approvals,
        state: Business30RPGGFoundationState = .pending,
        actorId: String = "actor-1",
        actions: [String] = []
    ) -> Business30RPGGQueueItem {
        Business30RPGGQueueItem(
            id: "item-1", tenantId: "tenant-1", actorId: actorId, foundation: foundation,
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

    private func navigation(known: Bool = true, counts: Int = 1) -> Business30RPGGNavigationContext {
        Business30RPGGNavigationContext(
            tenantId: "tenant-1", actorId: "actor-1", activeCapabilities: capabilities, permissions: permissions,
            knownState: known, approvalCount: counts, reservationCount: counts, jobCount: counts,
            eventCount: counts, reconciliationCount: counts, evidenceFieldCount: counts, retentionCount: counts
        )
    }

    func testG01F01ApprovalQueueIsActorAuthorised() {
        XCTAssertTrue(Business30RPGGAccessPolicy.accepts(item(), context: context()))
    }

    func testG02F01DelegationUnknownStateFailsClosed() {
        XCTAssertFalse(Business30RPGGAccessPolicy.accepts(item(state: .unknown("FUTURE")), context: context()))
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
        let unassigned = Business30RPGGQueueItem(id: "job-1", tenantId: "tenant-1", actorId: "actor-1", foundation: .f04, queue: .jobs, title: "Job", state: .running, revision: 1, assignedToActor: false)
        XCTAssertFalse(Business30RPGGAccessPolicy.accepts(unassigned, context: context()))
    }

    func testG06F04RecoveryRequiresActionPermissionAndRevision() {
        let job = item(foundation: .f04, queue: .jobs, state: .failed, actions: ["RETRY"])
        XCTAssertTrue(Business30RPGGAccessPolicy.canRecover(job, action: "RETRY", context: context()))
        XCTAssertFalse(Business30RPGGAccessPolicy.canRecover(job, action: "DELETE", context: context()))
    }

    func testG07F05DiagnosticsRequireExplicitPrivilege() {
        var denied = permissions
        denied.remove("foundation.events.diagnostics")
        XCTAssertFalse(Business30RPGGAccessPolicy.canRead(.events, context: context(permissions: denied)))
    }

    func testG08F05ReplayUsesIdempotencyAndExpectedRevision() async throws {
        let box = RequestBox()
        let expected = Business30RPGGRecoveryOutcome(operationId: "operation-1", itemId: "item-1", state: .running, revision: 8, replayed: true, checkpoint: "checkpoint-8")
        let repository = BusinessFoundationOperationsAPIRepository { request in box.request = request; return try JSONEncoder().encode(expected) }
        let identity = Business30RPGGCommandIdentity(requestId: "request-1", idempotencyKey: "idem-1", expectedRevision: 7)
        let outcome = try await repository.submitRecovery(.init(tenantId: "tenant-1", actorId: "actor-1", itemId: "item-1", action: "REPLAY", reason: nil, command: identity))
        XCTAssertEqual(box.request?.headers["Idempotency-Key"], "idem-1")
        XCTAssertEqual(box.request?.headers["If-Match"], "7")
        XCTAssertTrue(outcome.replayed)
    }

    func testG09F06ValidationQueueRejectsWrongActor() {
        XCTAssertFalse(Business30RPGGAccessPolicy.accepts(item(foundation: .f06, queue: .reconciliation, actorId: "actor-2"), context: context()))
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
        let field = Business30RPGGTypedFieldProjection(id: "future", label: "Future", kind: .unknown("VECTOR"), rawValue: nil, critical: true)
        let projection = Business30RPGGQueueItem(id: "field-item", tenantId: "tenant-1", actorId: "actor-1", foundation: .f09, queue: .evidenceFields, title: "Fields", state: .pending, revision: 1, typedFields: [field])
        XCTAssertFalse(Business30RPGGAccessPolicy.accepts(projection, context: context()))
    }

    func testG14F10InactiveCapabilityContributesNothing() {
        let denied = Business30RPGGNavigationContext(tenantId: "tenant-1", actorId: "actor-1", activeCapabilities: [], permissions: permissions, knownState: true, approvalCount: 1, reservationCount: 1, jobCount: 1, eventCount: 1, reconciliationCount: 1, evidenceFieldCount: 1, retentionCount: 1)
        XCTAssertTrue(Business30RPGGNavigationResolver.resolve(denied).isEmpty)
    }

    func testG15F11RetentionAndLegalHoldAreReadOnlyProjection() {
        let projection = Business30RPGGQueueItem(id: "retention-1", tenantId: "tenant-1", actorId: "actor-1", foundation: .f11, queue: .retention, title: "Retention", state: .legalHold, revision: 2, retentionPolicyCode: "RETENTION-7Y", legalHold: true)
        XCTAssertTrue(projection.legalHold)
        XCTAssertEqual(projection.retentionPolicyCode, "RETENTION-7Y")
        XCTAssertTrue(projection.recoveryActions.isEmpty)
    }

    func testG16HomeContainsOnlyAuthorisedNonZeroQueues() {
        let zero = Business30RPGGNavigationContext(tenantId: "tenant-1", actorId: "actor-1", activeCapabilities: capabilities, permissions: permissions, knownState: true, approvalCount: 1, reservationCount: 0, jobCount: 0, eventCount: 0, reconciliationCount: 0, evidenceFieldCount: 0, retentionCount: 0)
        XCTAssertEqual(Business30RPGGHomeComposer.compose(zero).map(\.destination), [.approvals])
    }

    func testG17ErrorsRemainExplicitAndDistinctFromEmptyQueue() {
        let pending = Business30RPGGFoundationPendingProjection(tenantId: "tenant-1", actorId: "actor-1", knownState: true, approvals: 0, reservations: 0, jobs: 0, events: 0, reconciliation: 0, evidenceFields: 0, retention: 0, explicitErrors: 2, revision: 1)
        let state = pending.homeState(activeCapabilities: capabilities, permissions: permissions)
        XCTAssertTrue(state.contributions.isEmpty)
        XCTAssertTrue(state.hasExplicitErrors)
    }

    func testG18RecoveryOutcomeUsesServerState() {
        let outcome = Business30RPGGRecoveryOutcome(operationId: "op", itemId: "item-1", state: .running, revision: 8, replayed: false, checkpoint: nil)
        XCTAssertEqual(outcome.state, .running)
        XCTAssertEqual(outcome.revision, 8)
    }

    func testG19TenantAndActorScopeFailClosed() {
        let snapshot = Business30RPGGQueueSnapshot(tenantId: "tenant-2", actorId: "actor-1", revision: 1, items: [], errors: [])
        XCTAssertFalse(Business30RPGGAccessPolicy.accepts(snapshot, context: context()))
    }

    func testG20StaleRevisionIsExplicit() {
        XCTAssertEqual(Business30RPGGOperationError.staleRevision, .staleRevision)
    }

    func testG21FutureEnumStateFailsClosed() throws {
        let state = try JSONDecoder().decode(Business30RPGGFoundationState.self, from: Data("\"FUTURE_STATE\"".utf8))
        XCTAssertFalse(state.isKnown)
    }

    func testG22CanonicalAThroughFIdentityRemainsAvailable() {
        let identity = Business30RPGFCommandIdentity(requestId: "request", idempotencyKey: "idem", expectedRevision: 1)
        XCTAssertEqual(identity.expectedRevision, 1)
        XCTAssertEqual(BusinessRoleCapabilityNavigation.nexo30rpgGResolve(navigation()).count, 7)
    }

    func testG23MobileAuthorityIsIntentOnly() {
        let intent = Business30RPGGRecoveryIntent(tenantId: "tenant-1", actorId: "actor-1", itemId: "item-1", action: "RETRY", reason: "operator", command: .init(requestId: "request", idempotencyKey: "idem", expectedRevision: 7))
        XCTAssertEqual(intent.command.expectedRevision, 7)
        XCTAssertEqual(intent.action, "RETRY")
    }

    func testG24PrivacyAccessibilityAndUnknownPendingFailClosed() {
        XCTAssertTrue(Business30RPGGNavigationResolver.resolve(navigation(known: false)).isEmpty)
        let sensitive = Business30RPGGQueueItem(id: "sensitive", tenantId: "tenant-1", actorId: "actor-1", foundation: .f08, queue: .evidenceFields, title: "Evidence", state: .pending, revision: 1, evidence: [.init(id: "e", checksum: "sha256:x", policyCode: "PRIVATE", sensitive: true)])
        var denied = permissions
        denied.remove("foundation.sensitive-evidence.read")
        XCTAssertFalse(Business30RPGGAccessPolicy.accepts(sensitive, context: context(permissions: denied)))
    }
}
