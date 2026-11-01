//
//  CashModelsDecodingTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import XCTest
@testable import Nexo_Business

class CashModelsDecodingTests: XCTestCase {
    func testDecodesCurrentSessionResponseWithOpenSession() throws {
        let json = #"""
        {
          "session": {
            "id": "cash_1",
            "branchId": "br_1",
            "status": "open",
            "openedAt": null,
            "closedAt": null,
            "openingAmount": { "amount": "20.00", "currency": "USD" },
            "countedAmount": null,
            "expectedAmount": { "amount": "20.00", "currency": "USD" },
            "differenceAmount": null
          }
        }
        """#.data(using: .utf8)!
        
        let response = try JSONDecoder.nexoDefault.decode(
            CashCurrentSessionResponse.self,
            from: json
        )
        
        XCTAssertEqual(response.session?.id, "cash_1")
        XCTAssertEqual(response.session?.status, "open")
        XCTAssertEqual(response.session?.openingAmount?.amount, "20.00")
    }
    
    func testDecodesCurrentSessionResponseWithoutOpenSession() throws {
        let json = #"""
        {
          "session": null
        }
        """#.data(using: .utf8)!
        
        let response = try JSONDecoder.nexoDefault.decode(
            CashCurrentSessionResponse.self,
            from: json
        )
        
        XCTAssertNil(response.session)
    }

    func testDecodesCurrentSessionResponseWithCashSessionNull() throws {
        let json = #"""
        {
          "cashSession": null
        }
        """#.data(using: .utf8)!

        let response = try JSONDecoder.nexoDefault.decode(
            CashCurrentSessionResponse.self,
            from: json
        )

        XCTAssertNil(response.session)
    }

}


final class CashPostgresMovementDecodingTests: XCTestCase {
    private func decode(_ direction: String?, type: String = "manual") throws -> CashMovement {
        var value: [String: Any] = ["id": "m1", "cashSessionId": "c1", "type": type,
            "amount": ["amount": "12.345678", "currency": "USD"], "notes": "note",
            "occurredAt": "2026-10-25T01:02:03.123456Z"]
        if let direction { value["direction"] = direction }
        return try JSONDecoder.nexoDefault.decode(CashMovement.self, from: JSONSerialization.data(withJSONObject: value))
    }
    func testPostgresIncomingDirection() throws { XCTAssertEqual(try decode("in").type, .inflow) }
    func testPostgresOutgoingDirection() throws { XCTAssertEqual(try decode("out").type, .outflow) }
    func testUppercaseIncomingDirection() throws { XCTAssertEqual(try decode("IN").type, .inflow) }
    func testUppercaseOutgoingDirection() throws { XCTAssertEqual(try decode("OUT").type, .outflow) }
    func testLegacyInflowRemainsInflow() throws { XCTAssertEqual(try decode("inflow").type, .inflow) }
    func testLegacyOutflowRemainsOutflow() throws { XCTAssertEqual(try decode("outflow").type, .outflow) }
    func testLegacyTypeFallback() throws { XCTAssertEqual(try decode(nil,type: "inflow").type, .inflow) }
    func testDirectionHasPrecedenceOverType() throws { XCTAssertEqual(try decode("out",type: "inflow").type, .outflow) }
    func testAdjustmentRemainsAdjustment() throws { XCTAssertEqual(try decode("adjustment").type, .adjustment) }
    func testUnknownDirectionRetainsFallback() throws { XCTAssertEqual(try decode("other").type, .adjustment) }
    func testMovementKeepsAmountDateNoteAndSession() throws {
        let value = try decode("in")
        XCTAssertEqual(value.amount.amount, "12.345678"); XCTAssertEqual(value.amount.currency, "USD")
        XCTAssertEqual(value.cashSessionId, "c1"); XCTAssertEqual(value.note, "note"); XCTAssertNotNil(value.createdAt)
    }
}

final class CashScopedReadEnvelopeTests: XCTestCase {
    func testCurrentRecognizedNullIsValidEmpty() throws {
        for key in ["session", "cashSession"] {
            let response = try JSONDecoder.nexoDefault.decode(CashCurrentSessionResponse.self, from: Data("{\"\(key)\":null}".utf8))
            XCTAssertNil(response.session)
        }
    }
    func testCurrentMalformedOrMissingEnvelopeCannotBecomeEmpty() {
        for json in ["{}", "null", "[]", "{\"cashSession\":{}}", "{\"session\":false}", "{\"session\":{\"id\":7}}"] {
            XCTAssertThrowsError(try JSONDecoder.nexoDefault.decode(CashCurrentSessionResponse.self, from: Data(json.utf8)))
        }
    }
    func testHistoryAliasesRequireActualArrays() throws {
        for key in ["sessions", "cashSessions", "items", "results", "data"] {
            XCTAssertTrue(try JSONDecoder.nexoDefault.decode(CashSessionsResponse.self, from: Data("{\"\(key)\":[]}".utf8)).sessions.isEmpty)
            for value in ["null", "{}", "false", "[{}]"] {
                XCTAssertThrowsError(try JSONDecoder.nexoDefault.decode(CashSessionsResponse.self, from: Data("{\"\(key)\":\(value)}".utf8)))
            }
        }
        XCTAssertThrowsError(try JSONDecoder.nexoDefault.decode(CashSessionsResponse.self, from: Data("{}".utf8)))
    }
    func testMovementAliasesRequireActualArrays() throws {
        for key in ["movements", "cashMovements", "items", "results", "data"] {
            XCTAssertTrue(try JSONDecoder.nexoDefault.decode(CashMovementsResponse.self, from: Data("{\"\(key)\":[]}".utf8)).movements.isEmpty)
            for value in ["null", "{}", "false", "[{}]"] {
                XCTAssertThrowsError(try JSONDecoder.nexoDefault.decode(CashMovementsResponse.self, from: Data("{\"\(key)\":\(value)}".utf8)))
            }
        }
        XCTAssertThrowsError(try JSONDecoder.nexoDefault.decode(CashMovementsResponse.self, from: Data("{}".utf8)))
    }
    func testCurrentBareAndLegacyAliasesPreserveBinding() throws {
        let row = #"{"id":"s","organizationId":"org","branchId":"branch","status":"CLOSING","openingBalance":{"amount":"1.00","currency":"USD"}}"#
        for json in [row, "{\"session\":\(row)}", "{\"cashSession\":\(row)}"] {
            let session = try XCTUnwrap(JSONDecoder.nexoDefault.decode(CashCurrentSessionResponse.self, from: Data(json.utf8)).session)
            XCTAssertTrue(session.isBoundCashRead(organizationId: "org", branchId: "branch"))
            XCTAssertFalse(session.isBoundCashRead(organizationId: "foreign", branchId: "branch"))
            XCTAssertEqual(session.organizationId, "org")
        }
    }
    func testMissingStatusCannotBindAnOpenSession() throws {
        let row = try JSONDecoder.nexoDefault.decode(CashSession.self, from: Data(#"{"id":"s","branchId":"branch"}"#.utf8))
        XCTAssertFalse(row.isBoundCashRead(organizationId: "org", branchId: "branch"))
    }
    func testMovementCarriesOrganizationAndBranchWithoutChangingDirection() throws {
        let json = #"{"id":"m","cashSessionId":"s","organizationId":"org","branchId":"branch","type":"manual","direction":"OUT","amount":{"amount":"1.00","currency":"USD"}}"#
        let row = try JSONDecoder.nexoDefault.decode(CashMovement.self, from: Data(json.utf8))
        XCTAssertEqual(row.type, .outflow)
        XCTAssertTrue(row.isBoundCashRead(organizationId: "org", branchId: "branch", sessionId: "s"))
        XCTAssertFalse(row.isBoundCashRead(organizationId: "foreign", branchId: "branch", sessionId: "s"))
        XCTAssertFalse(row.isBoundCashRead(organizationId: "org", branchId: "foreign", sessionId: "s"))
        XCTAssertFalse(row.isBoundCashRead(organizationId: "org", branchId: "branch", sessionId: "foreign"))
    }
    func testAmountValidationRejectsNonfiniteOrMixedCurrencies() {
        for amount in ["NaN", "inf", "1,00", " 1.00", "1e100", ""] {
            let row = CashSession(id: "s", branchId: "branch", status: "open", openedAt: nil, closedAt: nil,
                openingAmount: MoneyAmount(amount: amount), countedAmount: nil)
            XCTAssertFalse(row.isBoundCashRead(organizationId: "org", branchId: "branch"))
        }
        let row = CashSession(id: "s", branchId: "branch", status: "closed", openedAt: nil, closedAt: nil,
            openingAmount: MoneyAmount(amount: "1", currency: "USD"), countedAmount: MoneyAmount(amount: "1", currency: "EUR"))
        XCTAssertFalse(row.isBoundCashRead(organizationId: "org", branchId: "branch"))
    }
}
