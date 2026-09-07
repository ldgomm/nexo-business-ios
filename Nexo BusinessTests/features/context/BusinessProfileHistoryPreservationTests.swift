//
//  BusinessProfileHistoryPreservationTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import XCTest
@testable import Nexo_Business

final class BusinessProfileHistoryPreservationTests: XCTestCase {
    func testH19ProfileChangeDoesNotAlterCanonicalHistoryIdentityOrRecords() {
        let before = BusinessCanonicalHistoryIdentity(
            organizationId: "org_1",
            branchId: "branch_1",
            recordIds: ["sale_1", "payment_1", "document_1"]
        )
        let after = BusinessCanonicalHistoryIdentity(
            organizationId: "org_1",
            branchId: "branch_1",
            recordIds: ["sale_1", "payment_1", "document_1"]
        )
        XCTAssertTrue(BusinessProfileHistoryPreservationPolicy.preserves(before: before, after: after))
        XCTAssertFalse(
            BusinessProfileHistoryPreservationPolicy.preserves(
                before: before,
                after: BusinessCanonicalHistoryIdentity(
                    organizationId: "org_2",
                    branchId: "branch_1",
                    recordIds: before.recordIds
                )
            )
        )
    }
}
