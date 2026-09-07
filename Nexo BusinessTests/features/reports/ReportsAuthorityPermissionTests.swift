//
//  ReportsAuthorityPermissionTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation
import XCTest
@testable import Nexo_Business

final class ReportsAuthorityPermissionTests: XCTestCase {
    private let policy = BusinessReportAccessPolicy()

    private func context(
        authenticated: Bool = true,
        tenantId: String = "tenant-a",
        actorId: String = "actor-a",
        capabilities: Set<String> = ["reports"],
        permissions: Set<String> = ["reports.read", "reports.drill-down", "reports.export"],
        sensitiveFields: Set<String> = ["workforce.compensation"]
    ) -> BusinessReportSecurityContext {
        BusinessReportSecurityContext(
            isAuthenticated: authenticated,
            accessToken: authenticated ? "test-access-token" : "",
            tenantId: tenantId,
            actorId: actorId,
            sessionId: "session-a",
            securityRevision: "revision-7",
            capabilities: capabilities,
            permissions: permissions,
            sensitiveFields: sensitiveFields,
            availableVerticals: ["retail"]
        )
    }

    func testJ01AuthenticatedSessionIsRequired() {
        XCTAssertThrowsError(try policy.authoriseRead(context: context(authenticated: false))) { error in
            XCTAssertEqual(error as? BusinessReportsAccessError, .unauthenticated)
        }
    }

    func testJ02TenantAndActorAreRequired() {
        XCTAssertThrowsError(try policy.authoriseRead(context: context(tenantId: ""))) { error in
            XCTAssertEqual(error as? BusinessReportsAccessError, .missingTenant)
        }
        XCTAssertThrowsError(try policy.authoriseRead(context: context(actorId: ""))) { error in
            XCTAssertEqual(error as? BusinessReportsAccessError, .missingActor)
        }
    }

    func testJ03ReportsCapabilityIsRequired() {
        XCTAssertFalse(policy.canPresentNavigation(context: context(capabilities: [])))
        XCTAssertThrowsError(try policy.authoriseRead(context: context(capabilities: []))) { error in
            XCTAssertEqual(error as? BusinessReportsAccessError, .missingCapability("reports"))
        }
    }

    func testJ04PermissionsAreIndependentlyEnforced() {
        XCTAssertThrowsError(try policy.authoriseDrillDown(context: context(permissions: ["reports.read"]))) { error in
            XCTAssertEqual(error as? BusinessReportsAccessError, .missingPermission("reports.drill-down"))
        }
        XCTAssertThrowsError(try policy.authoriseExport(context: context(permissions: ["reports.read"]), formulaSafe: true)) { error in
            XCTAssertEqual(error as? BusinessReportsAccessError, .missingPermission("reports.export"))
        }
    }

    func testJ05SensitiveFieldsRemainScoped() {
        let definition = BusinessReportDefinition(
            id: "payroll-register",
            version: "3",
            title: "Payroll register",
            canonicalModule: "payroll",
            sourceOwner: "workforce-domain",
            requiredSensitiveFields: ["workforce.compensation"]
        )
        XCTAssertThrowsError(try policy.authoriseRead(context: context(sensitiveFields: []), definition: definition)) { error in
            XCTAssertEqual(error as? BusinessReportsAccessError, .missingSensitiveField("workforce.compensation"))
        }
    }

    func testJ14ExportPermissionIsDistinct() {
        let readOnly = context(permissions: ["reports.read"])
        XCTAssertNoThrow(try policy.authoriseRead(context: readOnly))
        XCTAssertThrowsError(try policy.authoriseExport(context: readOnly, formulaSafe: true))
    }

    func testJ16FormulaSafetyIsAuthoritative() {
        XCTAssertThrowsError(try policy.authoriseExport(context: context(), formulaSafe: false)) { error in
            XCTAssertEqual(error as? BusinessReportsAccessError, .unsafeExportFormula)
        }
    }

    func testJ23CrossTenantActorAndRevisionResponsesAreRejected() {
        let payload = BusinessReportCatalogue(
            catalogueVersion: "1",
            definitions: [],
            nextCursor: nil,
            pageSize: 50,
            retainedUntil: nil
        )
        let validContext = context()
        let crossTenant = BusinessReportAuthorityEnvelope(
            tenantId: "tenant-b",
            actorId: "actor-a",
            securityRevision: "revision-7",
            generatedAt: "2026-08-28T21:00:00Z",
            payload: payload
        )
        XCTAssertThrowsError(try policy.validateResponseScope(crossTenant, context: validContext)) { error in
            XCTAssertEqual(error as? BusinessReportsAccessError, .crossTenantResponse)
        }
        let crossActor = BusinessReportAuthorityEnvelope(
            tenantId: "tenant-a",
            actorId: "actor-b",
            securityRevision: "revision-7",
            generatedAt: "2026-08-28T21:00:00Z",
            payload: payload
        )
        XCTAssertThrowsError(try policy.validateResponseScope(crossActor, context: validContext)) { error in
            XCTAssertEqual(error as? BusinessReportsAccessError, .crossActorResponse)
        }
        let staleRevision = BusinessReportAuthorityEnvelope(
            tenantId: "tenant-a",
            actorId: "actor-a",
            securityRevision: "revision-6",
            generatedAt: "2026-08-28T21:00:00Z",
            payload: payload
        )
        XCTAssertThrowsError(try policy.validateResponseScope(staleRevision, context: validContext)) { error in
            XCTAssertEqual(error as? BusinessReportsAccessError, .staleSecurityRevision)
        }
    }

    func testJ24StableExportIdentityAndNoLocalSuccessInference() {
        let first = BusinessReportExportRequest(
            logicalIntentId: "intent-1",
            reportDefinitionId: "daily-finance",
            snapshotId: "snapshot-1",
            format: .xlsx,
            parameters: ["country": "MX", "business_date": "2026-08-28"],
            formulaSafeRequired: true
        )
        let reordered = BusinessReportExportRequest(
            logicalIntentId: "intent-1",
            reportDefinitionId: "daily-finance",
            snapshotId: "snapshot-1",
            format: .xlsx,
            parameters: ["business_date": "2026-08-28", "country": "MX"],
            formulaSafeRequired: true
        )
        let changed = BusinessReportExportRequest(
            logicalIntentId: "intent-2",
            reportDefinitionId: "daily-finance",
            snapshotId: "snapshot-1",
            format: .xlsx,
            parameters: first.parameters,
            formulaSafeRequired: true
        )
        let firstKey = BusinessReportExportIdentity.idempotencyKey(context: context(), request: first)
        XCTAssertEqual(firstKey, BusinessReportExportIdentity.idempotencyKey(context: context(), request: reordered))
        XCTAssertNotEqual(firstKey, BusinessReportExportIdentity.idempotencyKey(context: context(), request: changed))
        XCTAssertNotEqual(BusinessReportExportState.requested, .available)
    }
}
