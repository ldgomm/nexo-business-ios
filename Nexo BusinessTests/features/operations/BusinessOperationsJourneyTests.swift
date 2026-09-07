//
//  BusinessOperationsJourneyTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation
import XCTest
@testable import Nexo_Business

final class BusinessOperationsJourneyTests: XCTestCase {
    func testModuleVisibilityRequiresActivationAndReadPermission() {
        XCTAssertEqual(
            BusinessOperationsAccessPolicy.visibleModules(
                .init(
                    activeModules: ["business.logistics", "business.production"],
                    effectivePermissions: ["logistics.read"]
                )
            ),
            [.logistics]
        )
        XCTAssertTrue(
            BusinessOperationsAccessPolicy.visibleModules(
                .init(activeModules: [], effectivePermissions: ["*"])
            ).isEmpty
        )
    }

    func testUnknownAndUnrelatedPermissionsDoNotExposeOperations() {
        let context = BusinessOperationsAccessContext(
            activeModules: ["business.logistics", "business.future"],
            effectivePermissions: ["sales.read", "business.future.read"]
        )
        XCTAssertTrue(BusinessOperationsAccessPolicy.visibleModules(context).isEmpty)
        XCTAssertFalse(
            BusinessOperationsAccessPolicy.canExecute(
                .recordDelivery,
                module: .logistics,
                context: context
            )
        )
    }

    func testCommandPermissionRemainsActionScoped() {
        let context = BusinessOperationsAccessContext(
            activeModules: ["business.logistics", "business.commercial_imports"],
            effectivePermissions: ["logistics.read", "imports.read", "logistics.execute"]
        )
        XCTAssertTrue(
            BusinessOperationsAccessPolicy.canExecute(.recordDelivery, module: .logistics, context: context)
        )
        XCTAssertFalse(
            BusinessOperationsAccessPolicy.canExecute(
                .allocateLandedCost,
                module: .commercialImports,
                context: context
            )
        )
    }

    func testSnapshotDecodingPreservesServerPrecisionAndAuthority() throws {
        let snapshot = try JSONDecoder.nexoDefault.decode(
            BusinessOperationsSnapshot.self,
            from: Data(Self.snapshotJSON.utf8)
        )
        XCTAssertEqual(snapshot.authoritativeSource, "POSTGRESQL")
        XCTAssertFalse(snapshot.clientCalculationAllowed)
        XCTAssertEqual(snapshot.items[0].quantityExact, "6.000000000001")
        XCTAssertEqual(snapshot.items[0].amountExact, "80.125000")
        XCTAssertEqual(snapshot.items[0].commandPayload["pendingReservationExact"], "4.750000000001")
    }

    func testRepositoryUsesCanonicalRoutesScopeAndIdempotencyHeaders() async throws {
        let client = CapturingOperationsAPIClient(responseJSON: Self.outcomeJSON)
        let repository = BusinessOperationsAPIRepository(apiClient: client)
        let scope = BusinessOperationsScope(
            organizationId: "org_runtime",
            branchId: "branch_runtime",
            activityId: "activity_runtime"
        )

        _ = try await repository.submit(
            scope: scope,
            request: .init(
                action: .reserveMaterial,
                resourceId: "1d610d22-ea6b-41e3-9585-c2a30af65fbb",
                payload: ["quantityExact": "4.750000000001"]
            ),
            idempotencyKey: .init(rawValue: "business-operations-reserve-1"),
            correlationId: "correlation-operations-1"
        )

        let request = try XCTUnwrap(client.requests.last)
        XCTAssertEqual(request.method, .post)
        XCTAssertEqual(request.path, "/api/v1/business/runtime/operations/commands")
        XCTAssertEqual(request.headers[BusinessHeaders.organizationId], "org_runtime")
        XCTAssertEqual(request.headers[BusinessHeaders.branchId], "branch_runtime")
        XCTAssertEqual(request.headers[BusinessHeaders.activityId], "activity_runtime")
        XCTAssertEqual(request.headers[BusinessHeaders.idempotencyKey], "business-operations-reserve-1")
        XCTAssertEqual(request.headers[BusinessHeaders.correlationId], "correlation-operations-1")

        let body = try XCTUnwrap(request.body)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(object["action"] as? String, "RESERVE_MATERIAL")
        XCTAssertEqual(
            (object["payload"] as? [String: String])?["quantityExact"],
            "4.750000000001"
        )
    }

    @MainActor
    func testViewModelRejectsClientCalculatedSnapshot() async {
        let repository = OperationsRepositoryStub(
            snapshot: Self.snapshot(clientCalculationAllowed: true),
            outcome: nil
        )
        let model = BusinessOperationsViewModel(
            scope: .init(organizationId: "org", branchId: "branch", activityId: "activity"),
            access: .init(
                activeModules: ["business.production"],
                effectivePermissions: ["production.read"]
            ),
            repository: repository
        )
        await model.load()
        XCTAssertNil(model.snapshot)
        XCTAssertNotNil(model.errorMessage)
    }

    @MainActor
    func testViewModelSubmitsServerProvidedQuantityAndAcceptsReplay() async {
        let item = Self.item
        let repository = OperationsRepositoryStub(
            snapshot: Self.snapshot(clientCalculationAllowed: false),
            outcome: .init(
                action: .reserveMaterial,
                resourceId: item.id,
                state: "RESERVED",
                effectId: "ba7029ef-e66c-4f56-b884-6038b3cb561a",
                effectCount: 1,
                idempotencyReplayed: true,
                correlationId: "correlation-operations-2",
                authoritativeSource: "POSTGRESQL"
            )
        )
        let model = BusinessOperationsViewModel(
            scope: .init(organizationId: "org", branchId: "branch", activityId: "activity"),
            access: .init(
                activeModules: ["business.production"],
                effectivePermissions: ["production.read", "production.execute"]
            ),
            repository: repository
        )

        await model.load()
        await model.submit(BusinessOperationAction.reserveMaterial, for: item)

        XCTAssertEqual(repository.lastRequest?.payload["quantityExact"], "4.750000000001")
        XCTAssertEqual(repository.submitCount, 1)
        XCTAssertTrue(model.outcomeMessage?.contains("no se duplicó") == true)
    }

    private static func snapshot(clientCalculationAllowed: Bool) -> BusinessOperationsSnapshot {
        .init(
            organizationId: "org",
            branchId: "branch",
            activityId: "activity",
            generatedAt: "2026-09-04T00:00:00Z",
            modules: [.production],
            items: [item],
            authoritativeSource: "POSTGRESQL",
            clientCalculationAllowed: clientCalculationAllowed
        )
    }

    private static let item = BusinessOperationItem(
        id: "1d610d22-ea6b-41e3-9585-c2a30af65fbb",
        module: .production,
        kind: "MATERIAL_REQUIREMENT",
        title: "Requerimiento de material",
        reference: "PRODUCTION-1",
        state: "PLANNED",
        quantityExact: "6.000000000001",
        baseQuantityExact: "6.000000000001",
        unitCode: "KG",
        amountExact: "80.125000",
        secondaryAmountExact: nil,
        currencyCode: "EUR",
        revision: 3,
        updatedAt: "2026-09-04T00:00:00Z",
        evidenceRequired: false,
        availableActions: [.reserveMaterial],
        commandPayload: ["pendingReservationExact": "4.750000000001"]
    )

    private static let snapshotJSON = #"""
    {
      "organizationId":"org","branchId":"branch","activityId":"activity",
      "generatedAt":"2026-09-04T00:00:00Z","modules":["business.production"],
      "items":[{
        "id":"1d610d22-ea6b-41e3-9585-c2a30af65fbb","module":"business.production",
        "kind":"MATERIAL_REQUIREMENT","title":"Requerimiento de material","reference":"PRODUCTION-1",
        "state":"PLANNED","quantityExact":"6.000000000001","baseQuantityExact":"6.000000000001",
        "unitCode":"KG","amountExact":"80.125000","secondaryAmountExact":null,"currencyCode":"EUR",
        "revision":3,"updatedAt":"2026-09-04T00:00:00Z","evidenceRequired":false,
        "availableActions":["RESERVE_MATERIAL"],
        "commandPayload":{"pendingReservationExact":"4.750000000001"}
      }],
      "authoritativeSource":"POSTGRESQL","clientCalculationAllowed":false
    }
    """#

    private static let outcomeJSON = #"""
    {
      "action":"RESERVE_MATERIAL","resourceId":"1d610d22-ea6b-41e3-9585-c2a30af65fbb",
      "state":"RESERVED","effectId":"ba7029ef-e66c-4f56-b884-6038b3cb561a","effectCount":1,
      "idempotencyReplayed":false,"correlationId":"correlation-operations-1",
      "authoritativeSource":"POSTGRESQL"
    }
    """#
}

private struct CapturedOperationsRequest {
    let method: HTTPMethod
    let path: String
    let headers: [String: String]
    let body: Data?
}

private final class CapturingOperationsAPIClient: APIClient, @unchecked Sendable {
    private let responseData: Data
    private(set) var requests: [CapturedOperationsRequest] = []

    init(responseJSON: String) {
        responseData = Data(responseJSON.utf8)
    }

    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        requests.append(
            .init(method: request.method, path: request.path, headers: request.headers, body: request.body)
        )
        return try JSONDecoder.nexoDefault.decode(Response.self, from: responseData)
    }
}

private final class OperationsRepositoryStub: BusinessOperationsRepository, @unchecked Sendable {
    private let loadedSnapshot: BusinessOperationsSnapshot
    private let loadedOutcome: BusinessOperationCommandOutcome?
    private(set) var lastRequest: BusinessOperationCommandRequest?
    private(set) var submitCount = 0

    init(snapshot: BusinessOperationsSnapshot, outcome: BusinessOperationCommandOutcome?) {
        loadedSnapshot = snapshot
        loadedOutcome = outcome
    }

    func loadSnapshot(scope: BusinessOperationsScope) async throws -> BusinessOperationsSnapshot {
        loadedSnapshot
    }

    func submit(
        scope: BusinessOperationsScope,
        request: BusinessOperationCommandRequest,
        idempotencyKey: IdempotencyKey,
        correlationId: String
    ) async throws -> BusinessOperationCommandOutcome {
        lastRequest = request
        submitCount += 1
        return try XCTUnwrap(loadedOutcome)
    }
}
