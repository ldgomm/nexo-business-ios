//
//  BusinessVerticalSeparationTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import XCTest
@testable import Nexo_Business

final class BusinessVerticalSeparationTests: XCTestCase {
    func testH15RestaurantRemainsSeparateFromRetail() {
        assertSeparated("restaurant")
    }

    func testH16TechnicalServiceRemainsSeparateFromRetail() {
        assertSeparated("technical_service")
    }

    func testH17HealthAndDentalRemainSeparateFromRetail() {
        assertSeparated("health_dental")
    }

    func testH18FitnessAndGymRemainSeparateFromRetail() {
        assertSeparated("fitness_gym")
    }

    private func assertSeparated(_ verticalCode: String) {
        let composition = BusinessCapabilityComposition(
            tenantId: "org_1",
            profile: BusinessProfileDefinition(code: "retail", version: 1),
            bundle: BusinessCapabilityBundle(
                code: "retail.full",
                version: 1,
                members: [BusinessCapabilityBundleMember(code: "retail.basic")]
            ),
            verticalContributions: [
                BusinessVerticalCapabilityContribution(
                    code: verticalCode,
                    requiredCapabilities: ["vertical.\(verticalCode).basic"],
                    menuEntries: ["menu.\(verticalCode)"],
                    routes: ["route.\(verticalCode)"]
                )
            ]
        )
        let resolution = BusinessCapabilityCompositionResolver.resolve(composition, expectedTenantId: "org_1")
        XCTAssertEqual(resolution.uiSnapshot(forVertical: verticalCode), .empty)
        XCTAssertFalse(BusinessCapabilityRoutePolicy(resolution: resolution).allows(.vertical(verticalCode)))
        XCTAssertEqual(resolution.activeCapabilityCodes, ["retail.basic"])
    }
}
