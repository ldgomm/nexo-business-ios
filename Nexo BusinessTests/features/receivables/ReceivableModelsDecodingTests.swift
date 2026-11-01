//
//  ReceivableModelsDecodingTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import XCTest
@testable import Nexo_Business

class ReceivableModelsDecodingTests: XCTestCase {
    func testDecodesReceivableResponseContract() throws {
        let json = #"""
        {
          "receivable": {
            "id": "recv_001",
            "saleId": "sale_001",
            "customerId": "cus_001",
            "status": "pending",
            "amount": {
              "amount": "11.50",
              "currency": "USD"
            },
            "balance": {
              "amount": "11.50",
              "currency": "USD"
            },
            "dueDate": "2026-06-05T00:00:00Z",
            "createdAt": "2026-05-29T10:00:00Z"
          },
          "idempotencyReplayed": false
        }
        """#.data(using: .utf8)!

        let response = try JSONDecoder.nexoDefault.decode(
            ReceivableResponse.self,
            from: json
        )

        XCTAssertEqual(response.receivable.id, "recv_001")
        XCTAssertEqual(response.receivable.customerId, "cus_001")
        XCTAssertEqual(response.receivable.status, "pending")
        XCTAssertEqual(response.receivable.amount.amount, "11.50")
        XCTAssertEqual(response.receivable.balance?.amount, "11.50")
    }
    func testDecodesCustomerSnapshotAndAvoidsGenericCustomerName() throws {
        let json = #"""
        {
          "id": "recv_002",
          "saleId": "sale_7b0b42da31",
          "customerId": "cus_001",
          "customerName": "Cliente identificado",
          "customerSnapshot": {
            "id": "cus_001",
            "name": "José Ruiz"
          },
          "status": "open",
          "amount": {
            "amount": "27.60",
            "currency": "USD"
          },
          "balance": {
            "amount": "27.60",
            "currency": "USD"
          }
        }
        """#.data(using: .utf8)!

        let receivable = try JSONDecoder.nexoDefault.decode(ReceivableRecord.self, from: json)

        XCTAssertEqual(receivable.customerSnapshot?.displayName, "José Ruiz")
        XCTAssertEqual(receivable.displayCustomerName, "José Ruiz")
        XCTAssertEqual(receivable.displaySaleReference, "SALE-7B0B42DA31")
    }


    func testFinalConsumerReceivableIsTreatedAsMissingCustomer() {
        let receivable = ReceivableRecord(
            id: "recv_final",
            saleId: "sale_final",
            customerId: "cus_final_consumer",
            customerName: "Consumidor final",
            status: "open",
            amount: MoneyAmount(amount: "10.00"),
            balance: MoneyAmount(amount: "10.00")
        )

        XCTAssertTrue(receivable.isMissingCustomer)
        XCTAssertNil(receivable.customer360Seed)
        XCTAssertEqual(receivable.displayCustomerName, "Cliente por revisar")
    }

    func testMissingCustomerNameUsesReviewCopyInsteadOfGenericIdentifiedCopy() {
        let receivable = ReceivableRecord(
            id: "recv_003",
            saleId: "sale_001",
            customerId: "cus_001",
            status: "open",
            amount: MoneyAmount(amount: "10.00"),
            balance: MoneyAmount(amount: "10.00")
        )

        XCTAssertEqual(receivable.displayCustomerName, "Cliente por revisar")
        XCTAssertFalse(receivable.hasResolvableCustomerName)
    }

}


final class ReceivablesScopedReadEnvelopeTests: XCTestCase {
    private func row() -> [String: Any] {
        ["id": "r", "organizationId": "org", "branchId": "b", "saleId": "s", "customerId": "c", "status": "partially_collected",
         "originalAmount": ["amount": "12.345678", "currency": "USD"], "paidAmount": ["amount": "2.123456", "currency": "USD"],
         "remainingAmount": ["amount": "10.222222", "currency": "USD"], "balanceDue": ["amount": "10.222222", "currency": "USD"],
         "createdAt": "2026-10-25T01:02:03.123456Z", "dueAt": NSNull()]
    }
    private func decode(_ body: [String: Any]) throws -> ReceivablesListResponse {
        try JSONDecoder.nexoDefault.decode(ReceivablesListResponse.self, from: JSONSerialization.data(withJSONObject: body))
    }
    private func bound(_ value: ReceivablesListResponse) -> Bool {
        value.isBoundReceivablesRead(organizationId: "org", branchId: "b", status: "partial", limit: 1)
    }
    private func payload(_ row: [String: Any]) -> [String: Any] { ["receivables": [row], "total": 1, "hasMore": false] }
    func testStrictDecimalAndTimestampDecodePreservesContext() throws {
        let value = try decode(payload(row())); XCTAssertTrue(bound(value))
        let record = try XCTUnwrap(value.receivables.first)
        XCTAssertEqual(record.organizationId, "org"); XCTAssertEqual(record.effectiveBalance.amount, "10.222222")
        XCTAssertNotNil(record.createdAt); XCTAssertNil(record.dueDate)
        XCTAssertTrue(record.withCustomerName("Nombre").isBoundReceivablesRead(organizationId: "org", branchId: "b"))
    }
    func testEmptyEnvelopeIsValidButMissingOrNullEnvelopeIsNot() throws {
        XCTAssertTrue(bound(try decode(["receivables": [], "total": 0, "hasMore": false])))
        let malformed: [[String: Any]] = [[:], ["total": 0], ["receivables": NSNull()], ["receivables": "bad"]]
        for raw in malformed {
            XCTAssertThrowsError(try decode(raw))
        }
    }
    func testLegacyArrayAndAliasDecodeWithoutInventingScopedFields() throws {
        for key in ["items", "results", "data"] { XCTAssertEqual(try decode([key: [row()]]).receivables.count, 1) }
        let value = try JSONDecoder.nexoDefault.decode(ReceivablesListResponse.self, from: JSONSerialization.data(withJSONObject: [row()]))
        XCTAssertEqual(value.total, 1); XCTAssertEqual(value.hasMore, false)
        var legacy = row(); legacy.removeValue(forKey: "organizationId")
        XCTAssertFalse(bound(try decode(payload(legacy))))
    }
    func testMissingRequiredReadFieldsCannotValidate() throws {
        for key in ["organizationId", "branchId", "saleId", "customerId", "status", "createdAt", "originalAmount", "paidAmount", "remainingAmount"] {
            var r = row(); r.removeValue(forKey: key)
            XCTAssertFalse(bound(try decode(payload(r))), key)
        }
    }
    func testForeignOrganizationBranchAndCustomerSnapshotAreRejected() throws {
        for key in ["organizationId", "branchId"] {
            var r = row(); r[key] = "other"; XCTAssertFalse(bound(try decode(payload(r))))
        }
        var r = row(); r["customerSnapshot"] = ["id": "other"]
        XCTAssertFalse(bound(try decode(payload(r))))
    }
    func testInvalidMoneyCannotBeDisplayed() throws {
        for amount in ["NaN", "Infinity", "-1.00", "1.00junk", "1e2", "1,00"] {
            var r = row(); r["remainingAmount"] = ["amount": amount, "currency": "USD"]
            XCTAssertFalse(bound(try decode(payload(r))), amount)
        }
    }
    func testCurrencyAndBalanceAliasesMustAgree() throws {
        for key in ["paidAmount", "remainingAmount", "balanceDue"] {
            var r = row(); r[key] = ["amount": "10.222222", "currency": "EUR"]
            XCTAssertFalse(bound(try decode(payload(r))))
        }
        for key in ["amount", "balance", "balanceDue"] {
            var r = row(); r[key] = ["amount": "999", "currency": "USD"]
            XCTAssertFalse(bound(try decode(payload(r))))
        }
    }
    func testArithmeticAndUnknownStatusCannotValidate() throws {
        var r = row(); r["paidAmount"] = ["amount": "11", "currency": "USD"]
        XCTAssertFalse(bound(try decode(payload(r))))
        r = row(); r["status"] = "unknown"; XCTAssertFalse(bound(try decode(payload(r))))
    }
    func testInvalidTimestampFailsDecoding() {
        for key in ["createdAt", "dueAt"] {
            var r = row(); r[key] = "not-a-date"; XCTAssertThrowsError(try decode(payload(r)))
        }
    }
    func testAliasesPreserveRequestedStatusSet() {
        XCTAssertEqual(ReceivablesReadContract.statuses("open,partially_paid,partially_collected,overdue"), ["open", "partially_collected", "overdue"])
        XCTAssertEqual(ReceivablesReadContract.statuses("paid,collected,closed,settled"), ["settled"])
        XCTAssertEqual(ReceivablesReadContract.statuses("cancelled,voided,written_off"), ["canceled", "written_off"])
        for status in ["", "all,open", "open,", " open", "unknown"] { XCTAssertNil(ReceivablesReadContract.statuses(status)) }
    }
    func testCountsLimitsCursorAndDuplicateRowsAreChecked() throws {
        let values: [[String: Any]] = [["receivables": [row()], "total": 1, "hasMore": true],
            ["receivables": [row()], "total": -1, "hasMore": false],
            ["receivables": [row()], "total": 2, "hasMore": false],
            ["receivables": [row()], "total": 1, "hasMore": false, "nextCursor": "unverified"],
            ["receivables": [row(), row()], "total": 2, "hasMore": true]]
        for value in values { XCTAssertFalse(bound(try decode(value))) }
        let value = try decode(payload(row()))
        for limit in [0, 251] { XCTAssertFalse(value.isBoundReceivablesRead(organizationId: "org", branchId: "b", limit: limit)) }
    }
}
