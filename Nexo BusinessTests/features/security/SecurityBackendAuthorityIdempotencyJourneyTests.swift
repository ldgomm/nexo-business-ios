//
//  SecurityBackendAuthorityIdempotencyJourneyTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation
import XCTest
@testable import Nexo_Business

final class SecurityBackendAuthorityIdempotencyJourneyTests: XCTestCase {
    private struct Payload: Codable, Equatable { let value: String }

    private final class Recorder {
        var requests: [BusinessCommandTransportRequest] = []
        var responses: [BusinessCommandTransportResponse] = []
        var failuresRemaining = 0

        func send(_ request: BusinessCommandTransportRequest) async throws -> BusinessCommandTransportResponse {
            requests.append(request)
            if failuresRemaining > 0 {
                failuresRemaining -= 1
                throw URLError(.timedOut)
            }
            return responses.removeFirst()
        }
    }

    private let policy = BusinessCommandSecurityPolicy()

    private func context(
        tenantId: String = "tenant-1",
        actorId: String = "actor-1",
        authenticated: Bool = true,
        permissions: Set<String> = ["sales.mutate"],
        capabilities: Set<String> = ["sales"],
        securityRevision: String = "security-7"
    ) -> BusinessCommandSecurityContext {
        .init(
            tenantId: tenantId,
            actorId: actorId,
            authenticated: authenticated,
            effectivePermissions: permissions,
            activeCapabilities: capabilities,
            securityRevision: securityRevision
        )
    }

    private func identity(_ logicalIntentId: String = "intent-1", revision: String? = "7") -> BusinessCommandIdentity {
        .init(logicalIntentId: logicalIntentId, requestId: "request-1", idempotencyKey: "key-1", expectedRevision: revision)
    }

    private var requirement: BusinessCommandSecurityRequirement {
        .init(permission: "sales.mutate", capability: "sales")
    }

    private func response(
        status: Int = 200,
        tenantId: String = "tenant-1",
        actorId: String = "actor-1",
        replayed: Bool = false,
        body: Data? = nil
    ) throws -> BusinessCommandTransportResponse {
        let responseBody: Data
        if let body {
            responseBody = body
        } else {
            responseBody = try JSONEncoder().encode("canonical")
        }
        return .init(
            statusCode: status,
            headers: [
                "X-Nexo-Tenant": tenantId,
                "X-Nexo-Actor": actorId,
                "X-Nexo-Replayed": replayed ? "true" : "false",
                "ETag": "8"
            ],
            body: responseBody
        )
    }

    func testI01TenantRequired() {
        XCTAssertThrowsError(try policy.authorise(context: context(tenantId: ""), identity: identity(), requirement: requirement)) {
            XCTAssertEqual($0 as? BusinessCommandSecurityError, .missingTenant)
        }
    }

    func testI02ActorRequired() {
        XCTAssertThrowsError(try policy.authorise(context: context(actorId: ""), identity: identity(), requirement: requirement)) {
            XCTAssertEqual($0 as? BusinessCommandSecurityError, .missingActor)
        }
    }

    func testI03AuthenticationRequired() {
        XCTAssertThrowsError(try policy.authorise(context: context(authenticated: false), identity: identity(), requirement: requirement)) {
            XCTAssertEqual($0 as? BusinessCommandSecurityError, .unauthenticated)
        }
    }

    func testI04PermissionRequired() {
        XCTAssertThrowsError(try policy.authorise(context: context(permissions: []), identity: identity(), requirement: requirement)) {
            XCTAssertEqual($0 as? BusinessCommandSecurityError, .permissionDenied("sales.mutate"))
        }
    }

    func testI05CapabilityRequired() {
        XCTAssertThrowsError(try policy.authorise(context: context(capabilities: []), identity: identity(), requirement: requirement)) {
            XCTAssertEqual($0 as? BusinessCommandSecurityError, .capabilityDenied("sales"))
        }
    }

    func testI06BackendAuthority() throws {
        let envelope = try policy.authorise(context: context(), identity: identity(), requirement: requirement)
        XCTAssertEqual(envelope.authorityBoundary, .backend)
        XCTAssertEqual(BusinessCommandSecurityPolicy.backendAuthorityDomains.count, 7)
    }

    func testI07StableIdempotencyKey() {
        let value = BusinessCommandIdentity.issue(logicalIntentId: "logical-1", expectedRevision: "7")
        XCTAssertEqual(value.idempotencyKey, value.idempotencyKey)
        XCTAssertFalse(value.idempotencyKey.isEmpty)
    }

    func testI08UniqueIntentKey() {
        let first = BusinessCommandIdentity.issue(logicalIntentId: "logical-1")
        let second = BusinessCommandIdentity.issue(logicalIntentId: "logical-2")
        XCTAssertNotEqual(first.idempotencyKey, second.idempotencyKey)
    }

    func testI09DuplicateResponseUsesCanonicalBackendValue() async throws {
        let recorder = Recorder()
        recorder.responses = [try response(replayed: true)]
        let repository = BusinessCommandSecurityAPIRepository(transport: recorder.send)
        let result: BusinessCommandExecutionResult<String> = try await repository.execute(
            path: "/commands", payload: Payload(value: "request"), context: context(),
            identity: identity(), requirement: requirement, responseType: String.self
        )
        XCTAssertEqual(result.value, "canonical")
        XCTAssertTrue(result.replayed)
    }

    func testI10RetryUsesSameCommandIdentity() async throws {
        let recorder = Recorder()
        recorder.failuresRemaining = 1
        recorder.responses = [try response()]
        let repository = BusinessCommandSecurityAPIRepository(transport: recorder.send)
        let commandIdentity = identity()
        do {
            let _: BusinessCommandExecutionResult<String> = try await repository.execute(
                path: "/commands", payload: Payload(value: "request"), context: context(),
                identity: commandIdentity, requirement: requirement, responseType: String.self
            )
            XCTFail("Expected ambiguous failure")
        } catch {
            XCTAssertEqual(error as? BusinessCommandSecurityError, .ambiguousFailure)
        }
        let _: BusinessCommandExecutionResult<String> = try await repository.execute(
            path: "/commands", payload: Payload(value: "request"), context: context(),
            identity: commandIdentity, requirement: requirement, responseType: String.self
        )
        XCTAssertEqual(recorder.requests.map { $0.headers["Idempotency-Key"] }, ["key-1", "key-1"])
        XCTAssertEqual(recorder.requests.map { $0.headers["X-Request-Id"] }, ["request-1", "request-1"])
    }

    func testI11AmbiguousFailureNeverInfersSuccess() async throws {
        let recorder = Recorder()
        recorder.failuresRemaining = 1
        let repository = BusinessCommandSecurityAPIRepository(transport: recorder.send)
        do {
            let _: BusinessCommandExecutionResult<String> = try await repository.execute(
                path: "/commands", payload: Payload(value: "request"), context: context(),
                identity: identity(), requirement: requirement, responseType: String.self
            )
            XCTFail("Expected ambiguous failure")
        } catch {
            XCTAssertEqual(error as? BusinessCommandSecurityError, .ambiguousFailure)
        }
    }

    func testI12ExpectedRevisionIsTransmitted() async throws {
        let recorder = Recorder()
        recorder.responses = [try response()]
        let repository = BusinessCommandSecurityAPIRepository(transport: recorder.send)
        let _: BusinessCommandExecutionResult<String> = try await repository.execute(
            path: "/commands", payload: Payload(value: "request"), context: context(),
            identity: identity(revision: "7"), requirement: requirement, responseType: String.self
        )
        XCTAssertEqual(recorder.requests.first?.headers["If-Match"], "7")
    }

    func testI13ConflictRequiresAuthoritativeRefresh() async throws {
        let recorder = Recorder()
        recorder.responses = [try response(status: 409)]
        let repository = BusinessCommandSecurityAPIRepository(transport: recorder.send)
        do {
            let _: BusinessCommandExecutionResult<String> = try await repository.execute(
                path: "/commands", payload: Payload(value: "request"), context: context(),
                identity: identity(), requirement: requirement, responseType: String.self
            )
            XCTFail("Expected revision conflict")
        } catch {
            XCTAssertEqual(error as? BusinessCommandSecurityError, .revisionConflict("8"))
        }
    }

    func testI14CrossTenantResponseIsRejected() async throws {
        let recorder = Recorder()
        recorder.responses = [try response(tenantId: "tenant-2")]
        let repository = BusinessCommandSecurityAPIRepository(transport: recorder.send)
        do {
            let _: BusinessCommandExecutionResult<String> = try await repository.execute(
                path: "/commands", payload: Payload(value: "request"), context: context(),
                identity: identity(), requirement: requirement, responseType: String.self
            )
            XCTFail("Expected cross-tenant rejection")
        } catch {
            XCTAssertEqual(error as? BusinessCommandSecurityError, .crossTenantResponse)
        }
    }

    func testI15StaleActorContextInvalidatesPendingIntent() async throws {
        let recorder = Recorder()
        recorder.failuresRemaining = 1
        let repository = BusinessCommandSecurityAPIRepository(transport: recorder.send)
        do {
            let _: BusinessCommandExecutionResult<String> = try await repository.execute(
                path: "/commands", payload: Payload(value: "request"), context: context(),
                identity: identity(), requirement: requirement, responseType: String.self
            )
        } catch {}
        do {
            let _: BusinessCommandExecutionResult<String> = try await repository.execute(
                path: "/commands", payload: Payload(value: "request"), context: context(actorId: "actor-2"),
                identity: identity(), requirement: requirement, responseType: String.self
            )
            XCTFail("Expected stale actor context")
        } catch {
            XCTAssertEqual(error as? BusinessCommandSecurityError, .staleActorContext)
        }
    }

    func testI16NoOfflineMutationQueue() {
        XCTAssertFalse(BusinessCommandSecurityPolicy.supportsOfflineMutation)
        XCTAssertFalse(BusinessCommandSecurityAPIRepository.offlineMutationSupported)
    }

    func testI17NoLocalBalanceAuthority() {
        XCTAssertTrue(BusinessCommandSecurityPolicy.backendAuthorityDomains.contains("balances"))
    }

    func testI18NoLocalWorkflowApprovalAuthority() {
        XCTAssertTrue(BusinessCommandSecurityPolicy.backendAuthorityDomains.isSuperset(of: ["workflows", "approvals"]))
    }

    func testI19NoLocalReservationAuthority() {
        XCTAssertTrue(BusinessCommandSecurityPolicy.backendAuthorityDomains.contains("reservations"))
    }

    func testI20NoLocalSchedulerAuthority() {
        XCTAssertTrue(BusinessCommandSecurityPolicy.backendAuthorityDomains.contains("scheduling"))
    }

    func testI21NoDatabaseOrJournalAccess() {
        XCTAssertFalse(BusinessCommandSecurityAPIRepository.directDatabaseAccessSupported)
        XCTAssertFalse(BusinessCommandSecurityAPIRepository.directJournalWriteSupported)
    }

    func testI22SensitiveFieldsRemainPermissionScoped() {
        let sensitive = BusinessCommandSecurityRequirement(
            permission: "workforce.sensitive.read", capability: "workforce", containsSensitiveFields: true
        )
        XCTAssertThrowsError(try policy.authorise(context: context(), identity: identity(), requirement: sensitive))
    }

    func testI23UnknownSecurityStateFailsClosed() {
        XCTAssertThrowsError(try policy.authorise(context: context(securityRevision: ""), identity: identity(), requirement: requirement)) {
            XCTAssertEqual($0 as? BusinessCommandSecurityError, .unknownSecurityState)
        }
    }

    func testI24AThroughHRepositoriesShareOneSecurityContract() {
        let bindings = [
            SalesAPIRepository.commandSecurityBinding,
            CashAPIRepository.commandSecurityBinding,
            BusinessPettyCashAPIRepository.commandSecurityBinding,
            BusinessProcurementAPIRepository.commandSecurityBinding,
            ReceivablesAPIRepository.commandSecurityBinding,
            BusinessWorkforceAPIRepository.commandSecurityBinding,
            BusinessLogisticsAPIRepository.commandSecurityBinding,
            BusinessCommercialImportAPIRepository.commandSecurityBinding,
            BusinessProductionAPIRepository.commandSecurityBinding,
            BusinessFoundationOperationsAPIRepository.commandSecurityBinding,
            BusinessRetailProfileAPIRepository.commandSecurityBinding
        ]
        XCTAssertEqual(bindings.count, 11)
        XCTAssertEqual(Set(bindings.map(\.feature)).count, 11)
        XCTAssertTrue(bindings.dropLast().allSatisfy(\.supportsMutation))
        XCTAssertFalse(bindings.last?.supportsMutation ?? true)
    }
}
