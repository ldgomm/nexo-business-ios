import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessSalesHistoryFilterSerializationTests: XCTestCase {
    private func values(_ request: SalesHistorySearchRequest, zone: String) throws -> [String: String] {
        let repository = SalesHistoryAPIRepository(apiClient: HistoryFilterClient())
        let items = repository.queryItems(for: request, timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
        XCTAssertEqual(Set(items.map(\.name)).count, items.count)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    private func instant(_ text: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: text))
    }

    private func assertDay(_ text: String, zone: String, expected: String,
                           file: StaticString = #filePath, line: UInt = #line) throws {
        let query = try values(.init(branchId: "branch_test", date: instant(text)), zone: zone)
        XCTAssertEqual(query["date"], expected, file: file, line: line)
        XCTAssertEqual(query["timezone"], zone, file: file, line: line)
    }

    func testDefaultFiltersKeepBranchLimitAndZoneWithoutDate() throws {
        XCTAssertEqual(try values(.init(branchId: "branch_test"), zone: "America/Guayaquil"),
                       ["branchId": "branch_test", "limit": "50", "timezone": "America/Guayaquil"])
    }

    func testPositiveOffsetKeepsSelectedLocalDay() throws {
        try assertDay("2026-10-07T10:15:00Z", zone: "Pacific/Kiritimati", expected: "2026-10-08")
    }

    func testNegativeOffsetKeepsPreviousLocalDayAfterUtcMidnight() throws {
        try assertDay("2026-10-09T02:30:00Z", zone: "America/Guayaquil", expected: "2026-10-08")
    }

    func testFractionalOffsetKeepsLocalMidnight() throws {
        try assertDay("2026-10-07T18:45:00Z", zone: "Asia/Kathmandu", expected: "2026-10-08")
    }

    func testUtcDayIsUnchanged() throws {
        try assertDay("2026-10-08T23:59:59Z", zone: "Etc/UTC", expected: "2026-10-08")
    }

    func testSpringTransitionKeepsBothEndsOfShortLocalDay() throws {
        try assertDay("2026-03-08T05:00:00Z", zone: "America/New_York", expected: "2026-03-08")
        try assertDay("2026-03-09T03:59:59Z", zone: "America/New_York", expected: "2026-03-08")
    }

    func testAutumnTransitionKeepsBothEndsOfLongLocalDay() throws {
        try assertDay("2026-11-01T04:00:00Z", zone: "America/New_York", expected: "2026-11-01")
        try assertDay("2026-11-02T04:59:59Z", zone: "America/New_York", expected: "2026-11-01")
    }

    func testLeapDayRemainsInGregorianWireFormat() throws {
        try assertDay("2024-03-01T02:30:00Z", zone: "America/Guayaquil", expected: "2024-02-29")
    }

    func testYearBoundaryUsesCalendarYearOfLocalDay() throws {
        try assertDay("2026-01-01T04:59:59Z", zone: "America/Guayaquil", expected: "2025-12-31")
    }

    func testSuccessiveRequestsDoNotReuseAnotherZone() throws {
        let repository = SalesHistoryAPIRepository(apiClient: HistoryFilterClient())
        let request = SalesHistorySearchRequest(branchId: "branch_test", date: try instant("2026-10-08T02:30:00Z"))
        for (zone, expected) in [("America/Guayaquil", "2026-10-07"), ("Asia/Tokyo", "2026-10-08"),
                                 ("America/Guayaquil", "2026-10-07")] {
            let items = repository.queryItems(for: request, timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
            XCTAssertEqual(items.first { $0.name == "date" }?.value, expected)
            XCTAssertEqual(items.first { $0.name == "timezone" }?.value, zone)
        }
    }

    func testExplicitStatusUnionAndLimitReachQueryUnchanged() throws {
        let query = try values(.init(branchId: "branch_test", status: .closed,
                                     statusValues: ["draft", "pending", "confirmed"], limit: 30), zone: "Etc/UTC")
        XCTAssertEqual(query["status"], "draft,pending,confirmed")
        XCTAssertEqual(query["limit"], "30")
    }

    func testEmptyStatusUnionUsesSelectedStatus() throws {
        XCTAssertEqual(try values(.init(branchId: "branch_test", status: .ready, statusValues: []),
                                  zone: "Etc/UTC")["status"], "ready")
    }

    func testWhitespaceSearchIsOmittedAndTextSearchIsTrimmed() throws {
        XCTAssertNil(try values(.init(branchId: "branch_test", query: " \n\t "), zone: "Etc/UTC")["q"])
        XCTAssertEqual(try values(.init(branchId: "branch_test", query: "  café 100%_ & + /?  "),
                                  zone: "Etc/UTC")["q"], "café 100%_ & + /?")
    }

    func testUrlComponentsRoundTripPreservesLiteralSearchAndBranch() throws {
        let repository = SalesHistoryAPIRepository(apiClient: HistoryFilterClient())
        let request = SalesHistorySearchRequest(branchId: "branch_+&%", query: "café 100%_ & + /?",
                                               status: .confirmed, limit: 1)
        var components = URLComponents(string: "https://example.invalid/api/v1/business/sales")!
        components.queryItems = repository.queryItems(for: request, timeZone: try XCTUnwrap(TimeZone(identifier: "Etc/UTC")))
        let decoded = try XCTUnwrap(URLComponents(url: XCTUnwrap(components.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(decoded.queryItems, components.queryItems)
        XCTAssertEqual(decoded.queryItems?.first { $0.name == "q" }?.value, request.query)
        XCTAssertEqual(decoded.queryItems?.first { $0.name == "branchId" }?.value, request.branchId)
    }

    func testSearchSendsAuthenticatedScopedGetWithCurrentZone() async throws {
        let client = HistoryFilterClient()
        let repository = SalesHistoryAPIRepository(apiClient: client)
        let request = SalesHistorySearchRequest(branchId: "branch_test", query: "sale_test", status: .confirmed,
                                               date: try instant("2026-10-08T02:30:00Z"), limit: 25)
        let before = TimeZone.current
        let response = try await repository.searchSales(organizationId: "org_test", request: request)
        XCTAssertEqual(TimeZone.current, before, "The system zone changed during this test")
        XCTAssertEqual(client.calls, 1)
        XCTAssertEqual(client.path, "/api/v1/business/sales")
        XCTAssertEqual(client.method, "GET")
        XCTAssertEqual(client.headers, [BusinessHeaders.organizationId: "org_test"])
        XCTAssertEqual(client.requiresAuth, true)
        XCTAssertNil(client.body)
        XCTAssertEqual(client.queryItems, repository.queryItems(for: request, timeZone: before))
        XCTAssertEqual(response, BusinessSalesHistoryResponse(sales: [], total: 0, hasMore: false))
    }

    func testRepositoryPropagatesDenialWithoutAnotherRead() async throws {
        let client = HistoryFilterClient()
        client.failure = APIError.server(statusCode: 403, code: "forbidden", message: "Denied", requestId: nil)
        let repository = SalesHistoryAPIRepository(apiClient: client)
        do {
            _ = try await repository.searchSales(organizationId: "org_test", request: .init(branchId: "branch_test"))
            XCTFail("Expected the existing access denial")
        } catch let error as APIError {
            if case .server(let status, _, _, _) = error { XCTAssertEqual(status, 403) }
            else { XCTFail("Unexpected API error") }
        }
        XCTAssertEqual(client.calls, 1)
    }
}

private final class HistoryFilterClient: APIClient, @unchecked Sendable {
    var failure: APIError?
    private(set) var calls = 0
    private(set) var method: String?
    private(set) var path: String?
    private(set) var headers: [String: String] = [:]
    private(set) var queryItems: [URLQueryItem] = []
    private(set) var body: Data?
    private(set) var requiresAuth: Bool?

    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        calls += 1
        method = request.method.rawValue
        path = request.path
        headers = request.headers
        queryItems = request.queryItems
        body = request.body
        requiresAuth = request.requiresAuth
        if let failure { throw failure }
        return try JSONDecoder().decode(Response.self, from: Data(#"{"sales":[],"total":0,"hasMore":false}"#.utf8))
    }
}
