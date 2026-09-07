//
//  BusinessFoundationOperationsContextVisibilityTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation
import XCTest
@testable import Nexo_Business

final class BusinessFoundationOperationsContextVisibilityTests: XCTestCase {
    func testServerFoundationCapabilityMakesTheQueuesEntryVisible() throws {
        let context = try decodeContext(includeFoundationCapability: true)
        let selection = BusinessOperationalSelection(
            organizationId: "org-foundation-runtime",
            branchId: "branch-foundation-runtime",
            activityId: "activity-foundation-runtime"
        )

        let access = BusinessFoundationOperationsContextResolver.access(
            context,
            operationalSelection: selection
        )

        XCTAssertEqual(access.activeCapabilities, ["f04.jobs"])
        XCTAssertTrue(FoundationOperationsAccessPolicy.canRead(.jobs, context: access))
        XCTAssertFalse(FoundationOperationsAccessPolicy.canRead(.reservations, context: access))
        XCTAssertTrue(
            BusinessFoundationOperationsContextResolver.hasVisibleModule(
                context,
                operationalSelection: selection
            )
        )
    }

    func testMissingFoundationCapabilityRemainsFailClosed() throws {
        let context = try decodeContext(includeFoundationCapability: false)
        let selection = BusinessOperationalSelection(
            organizationId: "org-foundation-runtime",
            branchId: "branch-foundation-runtime",
            activityId: "activity-foundation-runtime"
        )

        XCTAssertFalse(
            BusinessFoundationOperationsContextResolver.hasVisibleModule(
                context,
                operationalSelection: selection
            )
        )
    }

    private func decodeContext(includeFoundationCapability: Bool) throws -> BusinessContextResponse {
        let capabilityField = includeFoundationCapability
            ? #", "foundationCapabilities": ["f04.jobs"]"#
            : ""
        let json = #"""
        {
          "user": {
            "id": "actor-foundation-runtime",
            "displayName": "Foundation Operator",
            "email": "foundation.operator@example.invalid"
          },
          "organization": {
            "id": "org-foundation-runtime",
            "commercialName": "Foundation Runtime",
            "legalName": "Foundation Runtime",
            "taxId": "TEST-FOUNDATION",
            "countryCode": "EC"
          },
          "branches": [],
          "activities": [],
          "activeModules": [],
          "effectivePermissions": ["foundation.jobs.read"]\#(capabilityField),
          "catalogRevision": "catalog-foundation-runtime",
          "taxConfigurationRevision": "tax-foundation-runtime",
          "readiness": {
            "status": "ready",
            "score": 100,
            "blockers": [],
            "warnings": []
          }
        }
        """#
        return try JSONDecoder().decode(BusinessContextResponse.self, from: Data(json.utf8))
    }
}
