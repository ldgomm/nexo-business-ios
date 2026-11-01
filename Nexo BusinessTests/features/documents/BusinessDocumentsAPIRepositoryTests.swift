//
//  BusinessDocumentsAPIRepositoryTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 16/6/26.
//

import XCTest
@testable import Nexo_Business

class BusinessDocumentsAPIRepositoryTests: XCTestCase {

    func testListUsesCanonicalElectronicDocumentsRouteFilteredBySale() async throws {
        let apiClient = CapturingDocumentsAPIClient(responseJSON: #"{"documents":[]}"#)
        let repository = BusinessDocumentsAPIRepository(apiClient: apiClient)

        _ = try await repository.list(
            organizationId: "org_1",
            saleId: "sale_1"
        )

        let request = try XCTUnwrap(apiClient.capturedRequests.last)
        XCTAssertEqual(request.method, .get)
        XCTAssertEqual(request.path, "/api/v1/business/electronic-documents")
        XCTAssertEqual(request.headers[BusinessHeaders.organizationId], "org_1")

        let query = Dictionary(uniqueKeysWithValues: request.queryItems.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["saleId"], "sale_1")
        XCTAssertEqual(query["limit"], "25")
    }


    func testIssueElectronicInvoiceUsesCanonicalRouteAndBusinessHeaders() async throws {
        let apiClient = CapturingDocumentsAPIClient(responseJSON: Self.electronicIssueResponseJSON)
        let repository = BusinessDocumentsAPIRepository(apiClient: apiClient)

        _ = try await repository.issueElectronicInvoice(
            organizationId: "org_1",
            saleId: "sale_1",
            branchId: "br_1",
            activityId: "act_1",
            revisions: BusinessRevisions(catalogRevision: "cat_rev_1", taxConfigurationRevision: "tax_rev_1"),
            idempotencyKey: IdempotencyKey(rawValue: "document-electronic-invoice-1"),
            request: IssueBusinessElectronicDocumentRequest(signatureId: "sig_1")
        )

        let request = try XCTUnwrap(apiClient.capturedRequests.last)
        XCTAssertEqual(request.method, .post)
        XCTAssertEqual(request.path, "/api/v1/business/sales/sale_1/electronic-documents/invoice")
        XCTAssertEqual(request.headers[BusinessHeaders.organizationId], "org_1")
        XCTAssertEqual(request.headers[BusinessHeaders.branchId], "br_1")
        XCTAssertEqual(request.headers[BusinessHeaders.activityId], "act_1")
        XCTAssertEqual(request.headers[BusinessHeaders.catalogRevision], "cat_rev_1")
        XCTAssertEqual(request.headers[BusinessHeaders.taxConfigurationRevision], "tax_rev_1")
        XCTAssertEqual(request.headers[BusinessHeaders.idempotencyKey], "document-electronic-invoice-1")
        XCTAssertEqual(request.headers["X-Idempotency-Key"], "document-electronic-invoice-1")
        XCTAssertNotNil(request.body)
    }

    func testRetryElectronicInvoiceReceptionUsesCanonicalRouteAndIdempotencyHeader() async throws {
        let apiClient = CapturingDocumentsAPIClient(responseJSON: Self.electronicIssueResponseJSON)
        let repository = BusinessDocumentsAPIRepository(apiClient: apiClient)

        _ = try await repository.retryElectronicInvoiceReception(
            organizationId: "org_1",
            documentId: "edoc_1",
            branchId: "br_1",
            activityId: "act_1",
            idempotencyKey: IdempotencyKey(rawValue: "document-electronic-invoice-retry-1"),
            request: RetryBusinessElectronicInvoiceReceptionRequest(queryAuthorizationImmediately: true)
        )

        let request = try XCTUnwrap(apiClient.capturedRequests.last)
        XCTAssertEqual(request.method, .post)
        XCTAssertEqual(request.path, "/api/v1/business/electronic-documents/edoc_1/retry-reception")
        XCTAssertEqual(request.headers[BusinessHeaders.organizationId], "org_1")
        XCTAssertEqual(request.headers[BusinessHeaders.branchId], "br_1")
        XCTAssertEqual(request.headers[BusinessHeaders.activityId], "act_1")
        XCTAssertEqual(request.headers[BusinessHeaders.idempotencyKey], "document-electronic-invoice-retry-1")
        XCTAssertEqual(request.headers["X-Idempotency-Key"], "document-electronic-invoice-retry-1")
        XCTAssertNil(request.headers[BusinessHeaders.catalogRevision])
        XCTAssertNil(request.headers[BusinessHeaders.taxConfigurationRevision])
        XCTAssertNotNil(request.body)
    }

    func testBusinessOperationalMutationsUseCanonicalRoutesAndIdempotencyHeaders() async throws {
        let apiClient = CapturingDocumentsAPIClient(responseJSON: Self.actionResponseJSON)
        let repository = BusinessDocumentsAPIRepository(apiClient: apiClient)

        _ = try await repository.retryElectronicInvoiceAuthorization(
            organizationId: "org_1",
            documentId: "edoc_1",
            branchId: "br_1",
            activityId: "act_1",
            idempotencyKey: IdempotencyKey(rawValue: "document-retry-authorization-1"),
            request: RetryBusinessElectronicInvoiceAuthorizationRequest(reason: "manual")
        )

        _ = try await repository.regenerateElectronicDocumentRide(
            organizationId: "org_1",
            documentId: "edoc_1",
            branchId: "br_1",
            activityId: "act_1",
            idempotencyKey: IdempotencyKey(rawValue: "document-regenerate-ride-1"),
            request: RegenerateBusinessElectronicDocumentRideRequest(reason: "manual")
        )

        XCTAssertEqual(apiClient.capturedRequests[0].path, "/api/v1/business/electronic-documents/edoc_1/retry-authorization")
        XCTAssertEqual(apiClient.capturedRequests[0].headers[BusinessHeaders.idempotencyKey], "document-retry-authorization-1")
        XCTAssertEqual(apiClient.capturedRequests[0].headers["X-Idempotency-Key"], "document-retry-authorization-1")
        XCTAssertEqual(apiClient.capturedRequests[1].path, "/api/v1/business/electronic-documents/edoc_1/ride")
        XCTAssertEqual(apiClient.capturedRequests[1].headers[BusinessHeaders.idempotencyKey], "document-regenerate-ride-1")
        XCTAssertEqual(apiClient.capturedRequests[1].headers["X-Idempotency-Key"], "document-regenerate-ride-1")
    }

    func testBusinessVaultRoutesUseCanonicalElectronicDocumentsPaths() async throws {
        let apiClient = CapturingDocumentsAPIClient(responseJSON: Self.electronicDocumentsListJSON)
        let repository = BusinessDocumentsAPIRepository(apiClient: apiClient)

        _ = try await repository.listElectronicDocuments(
            organizationId: "org_1",
            filters: BusinessElectronicDocumentFilters(saleId: "sale_1", status: "AUTHORIZED", environment: "test", limit: 50)
        )

        apiClient.responseData = Data(Self.electronicDetailJSON.utf8)
        _ = try await repository.electronicDocumentDetail(organizationId: "org_1", documentId: "edoc_1")

        apiClient.responseData = Data(Self.artifactEnvelopeJSON.utf8)
        _ = try await repository.electronicDocumentRide(organizationId: "org_1", documentId: "edoc_1")
        _ = try await repository.electronicDocumentXml(organizationId: "org_1", documentId: "edoc_1", authorizedOnly: true)

        apiClient.responseData = Data(Self.timelineJSON.utf8)
        _ = try await repository.electronicDocumentTimeline(organizationId: "org_1", documentId: "edoc_1", limit: 25)

        apiClient.responseData = Data(Self.emailResponseJSON.utf8)
        _ = try await repository.resendElectronicDocumentEmail(
            organizationId: "org_1",
            documentId: "edoc_1",
            idempotencyKey: IdempotencyKey(rawValue: "document-resend-email-1"),
            request: BusinessDocumentEmailResendRequest(
                recipientOverride: "cliente@example.com",
                reason: "Reenvío solicitado por cliente"
            )
        )

        let paths = apiClient.capturedRequests.map(\.path)
        XCTAssertEqual(paths[0], "/api/v1/business/electronic-documents")
        XCTAssertEqual(paths[1], "/api/v1/business/electronic-documents/edoc_1")
        XCTAssertEqual(paths[2], "/api/v1/business/electronic-documents/edoc_1/ride")
        XCTAssertEqual(paths[3], "/api/v1/business/electronic-documents/edoc_1/xml")
        XCTAssertEqual(paths[4], "/api/v1/business/electronic-documents/edoc_1/timeline")
        XCTAssertEqual(paths[5], "/api/v1/business/electronic-documents/edoc_1/resend-email")
        let legacyInvoices = "electronic-" + "invoices"
        XCTAssertTrue(apiClient.capturedRequests.allSatisfy { !$0.path.contains(legacyInvoices) })
        let legacyIssue = "documents/" + "electronic-invoice"
        XCTAssertTrue(apiClient.capturedRequests.allSatisfy { !$0.path.contains(legacyIssue) })
        XCTAssertEqual(apiClient.capturedRequests[5].headers[BusinessHeaders.idempotencyKey], "document-resend-email-1")
        XCTAssertEqual(apiClient.capturedRequests[5].headers["X-Idempotency-Key"], "document-resend-email-1")
        XCTAssertNotNil(apiClient.capturedRequests[5].body)
    }



    func testBusinessVaultDownloadsUseCanonicalFileRoutesAndWriteTempFiles() async throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("nexo-business-documents-api-tests-\(UUID().uuidString)", isDirectory: true)
        let apiClient = CapturingDocumentsAPIClient(responseJSON: Self.artifactEnvelopeJSON)
        let repository = BusinessDocumentsAPIRepository(
            apiClient: apiClient,
            temporaryFileStore: BusinessDocumentTemporaryFileStore(baseDirectory: tempDirectory)
        )

        apiClient.dataResponse = APIDataResponse(
            data: Data("%PDF-1.4 ride".utf8),
            statusCode: 200,
            headers: [
                "Content-Type": "application/pdf",
                "Content-Disposition": "attachment; filename=\"../private/tmp/001-001-000000123_RIDE.pdf\"",
                "X-Nexo-Artifact-Kind": "ride",
                "X-Nexo-Artifact-Sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
            ]
        )
        let ride = try await repository.downloadElectronicDocumentRideFile(
            organizationId: "org_1",
            documentId: "edoc_1"
        )

        apiClient.dataResponse = APIDataResponse(
            data: Data("<autorizacion></autorizacion>".utf8),
            statusCode: 200,
            headers: [
                "Content-Type": "application/xml; charset=UTF-8",
                "Content-Disposition": "attachment; filename=\"..\\internal\\001-001-000000123_authorized.xml\"",
                "X-Nexo-Artifact-Kind": "authorizedXml",
                "X-Nexo-Artifact-Sha256": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
            ]
        )
        let xml = try await repository.downloadElectronicDocumentXmlFile(
            organizationId: "org_1",
            documentId: "edoc_1",
            authorizedOnly: true
        )

        XCTAssertEqual(apiClient.capturedDataRequests.map(\.path), [
            "/api/v1/business/electronic-documents/edoc_1/ride/file",
            "/api/v1/business/electronic-documents/edoc_1/xml/file"
        ])
        XCTAssertEqual(apiClient.capturedDataRequests[0].headers[BusinessHeaders.organizationId], "org_1")
        XCTAssertEqual(apiClient.capturedDataRequests[1].queryItems, [URLQueryItem(name: "authorizedOnly", value: "true")])
        XCTAssertEqual(ride.contentType, "application/pdf")
        XCTAssertEqual(ride.fileName, "001-001-000000123_RIDE.pdf")
        XCTAssertEqual(ride.safeFileName, "001-001-000000123_RIDE.pdf")
        XCTAssertEqual(ride.sha256, "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        XCTAssertTrue(FileManager.default.fileExists(atPath: ride.localURL.path))
        XCTAssertEqual(try Data(contentsOf: ride.localURL), Data("%PDF-1.4 ride".utf8))
        XCTAssertEqual(xml.contentType, "application/xml; charset=UTF-8")
        XCTAssertEqual(xml.fileName, "001-001-000000123_authorized.xml")
        XCTAssertEqual(xml.preparedSummaryText, "XML autorizado · 001-001-000000123_authorized.xml · 29 bytes")
        XCTAssertTrue(FileManager.default.fileExists(atPath: xml.localURL.path))
        XCTAssertEqual(try Data(contentsOf: xml.localURL), Data("<autorizacion></autorizacion>".utf8))
        XCTAssertFalse(ride.localURL.absoluteString.contains("objectKey"))
        XCTAssertFalse(xml.localURL.absoluteString.contains("bucket"))

        try? FileManager.default.removeItem(at: tempDirectory)
    }

    private static let electronicIssueResponseJSON = #"""
    {
      "document": {
        "id": "edoc_1",
        "documentId": "edoc_1",
        "organizationId": "org_1",
        "branchId": "br_1",
        "emissionPointId": "ep_1",
        "saleId": "sale_1",
        "documentType": "electronic_invoice",
        "type": "electronic_invoice",
        "displayNumber": "001-001-000000123",
        "number": "001-001-000000123",
        "accessKey": "1234567890123456789012345678901234567890123456789",
        "claveAcceso": "1234567890123456789012345678901234567890123456789",
        "authorizationNumber": null,
        "numeroAutorizacion": null,
        "status": "RECEIVED_BY_SRI",
        "sriStatus": "RECEIVED_BY_SRI",
        "environment": "test",
        "issuedAt": "2026-06-11T14:00:00Z",
        "authorizedAt": null,
        "rideGeneratedAt": null,
        "deliveredAt": null,
        "customerEmail": "cliente@nexo.test",
        "pdfUrl": null,
        "xmlUrl": null,
        "hasRide": false,
        "hasXml": true,
        "hasErrors": false,
        "lastSriReceptionStatus": "RECIBIDA",
        "lastSriAuthorizationStatus": null,
        "lastErrorMessage": null,
        "createdAt": "2026-06-11T14:00:00Z",
        "updatedAt": "2026-06-11T14:00:30Z"
      },
      "authorized": false,
      "stoppedBeforeSri": false,
      "receptionStatus": "RECIBIDA",
      "authorizationStatus": null,
      "replayed": false
    }
    """#

    private static let electronicDocumentsListJSON = #"""
    {
      "documents": [
        {
          "id": "edoc_1",
          "documentId": "edoc_1",
          "organizationId": "org_1",
          "saleId": "sale_1",
          "documentType": "electronic_invoice",
          "displayNumber": "001-001-000000123",
          "accessKey": "1234567890123456789012345678901234567890123456789",
          "authorizationNumber": "1234567890123456789012345678901234567890123456789",
          "status": "AUTHORIZED",
          "sriStatus": "AUTORIZADO",
          "environment": "test",
          "issueDate": "2026-06-11T14:00:00Z",
          "authorizedAt": "2026-06-11T14:00:30Z",
          "updatedAt": "2026-06-11T14:00:40Z",
          "hasRide": true,
          "hasXml": true,
          "emailSentAt": "2026-06-11T14:01:00Z",
          "lastErrorMessage": null
        }
      ],
      "total": 1,
      "hasMore": false
    }
    """#

    private static let electronicDetailJSON = #"""
    {
      "document": {
        "id": "edoc_1",
        "documentId": "edoc_1",
        "summary": {
          "id": "edoc_1",
          "saleId": "sale_1",
          "documentType": "electronic_invoice",
          "displayNumber": "001-001-000000123",
          "accessKey": "1234567890123456789012345678901234567890123456789",
          "status": "AUTHORIZED",
          "environment": "test",
          "issueDate": "2026-06-11T14:00:00Z",
          "hasRide": true,
          "hasXml": true
        },
        "organizationId": "org_1",
        "saleId": "sale_1",
        "documentType": "electronic_invoice",
        "displayNumber": "001-001-000000123",
        "accessKey": "1234567890123456789012345678901234567890123456789",
        "status": "AUTHORIZED",
        "sriStatus": "AUTORIZADO",
        "environment": "test",
        "issueDate": "2026-06-11T14:00:00Z",
        "sri": { "environment": "test", "authorizationStatus": "AUTORIZADO" },
        "artifacts": {},
        "email": {},
        "timeline": [],
        "errors": [],
        "warnings": []
      }
    }
    """#

    private static let artifactEnvelopeJSON = #"""
    {
      "artifact": {
        "kind": "ride",
        "fileName": "001-001-000000123.pdf",
        "contentType": "application/pdf",
        "sizeBytes": 1234,
        "sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      },
      "ride": {
        "kind": "ride",
        "fileName": "001-001-000000123.pdf",
        "contentType": "application/pdf",
        "sizeBytes": 1234,
        "sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      }
    }
    """#

    private static let timelineJSON = #"""
    {
      "documentId": "edoc_1",
      "events": [
        { "id": "evt_1", "action": "AUTHORIZED", "message": "Autorizado", "actorUserId": "usr_1", "occurredAt": "2026-06-11T14:00:30Z" }
      ]
    }
    """#

    private static let emailResponseJSON = #"""
    {
      "documentId": "edoc_1",
      "accepted": true,
      "recipient": "cliente@example.com",
      "message": "Email resend requested.",
      "requestedAt": "2026-06-11T15:00:00Z"
    }
    """#

    private static let actionResponseJSON = #"""
    {
      "documentId": "edoc_1",
      "accepted": true,
      "status": "queued",
      "message": "Action queued.",
      "requestedAt": "2026-06-11T15:00:00Z",
      "idempotencyReplayed": false
    }
    """#
}

private struct CapturedDocumentsAPIRequest: Equatable {
    let method: HTTPMethod
    let path: String
    let headers: [String: String]
    let queryItems: [URLQueryItem]
    let body: Data?
}

private class CapturingDocumentsAPIClient: APIDataClient, @unchecked Sendable {
    var responseData: Data
    var dataResponse = APIDataResponse(data: Data(), statusCode: 200, headers: [:])
    private(set) var capturedRequests: [CapturedDocumentsAPIRequest] = []
    private(set) var capturedDataRequests: [CapturedDocumentsAPIRequest] = []

    init(responseJSON: String) {
        self.responseData = Data(responseJSON.utf8)
    }

    func send<Response>(_ request: APIRequest<Response>) async throws -> Response where Response: Decodable {
        capturedRequests.append(
            CapturedDocumentsAPIRequest(
                method: request.method,
                path: request.path,
                headers: request.headers,
                queryItems: request.queryItems,
                body: request.body
            )
        )

        if Response.self == EmptyResponse.self {
            return EmptyResponse() as! Response
        }

        return try JSONDecoder.nexoDefault.decode(Response.self, from: responseData)
    }

    func sendData(_ request: APIRequest<EmptyResponse>) async throws -> APIDataResponse {
        capturedDataRequests.append(
            CapturedDocumentsAPIRequest(
                method: request.method,
                path: request.path,
                headers: request.headers,
                queryItems: request.queryItems,
                body: request.body
            )
        )
        return dataResponse
    }
}

@MainActor
private final class ScopedElectronicAPIClient: APIClient, @unchecked Sendable {
    struct Request {
        let path: String;let query: [URLQueryItem];let headers: [String:String];let body: Data?;let retry: Bool;let auth: Bool
    }
    var reply: [String:Any]
    var error: APIError?
    var requests: [Request] = []
    init(_ reply: [String:Any]) { self.reply=reply }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        XCTAssertEqual(request.method,.get)
        requests.append(Request(path:request.path,query:request.queryItems,headers:request.headers,body:request.body,retry:request.allowsAutomaticRetry,auth:request.requiresAuth))
        if let error {throw error}
        return try JSONDecoder.nexoDefault.decode(Response.self,from:JSONSerialization.data(withJSONObject:reply))
    }
}

@MainActor
final class BusinessScopedElectronicDocumentsRepositoryTests: XCTestCase {
    func testListUsesExplicitScopeSaleLimitAndNeverRetries() async throws {
        let api=ScopedElectronicAPIClient(ScopedElectronicFixture.page());let repo=BusinessDocumentsAPIRepository(apiClient:api)
        _ = try await repo.listScopedElectronicDocuments(organizationId:"org1",branchId:"br1",activityId:"act1",saleId:"sale1",limit:7)
        let r=try XCTUnwrap(api.requests.first);XCTAssertEqual(api.requests.count,1)
        XCTAssertEqual(r.path,"/api/v1/business/electronic-documents")
        XCTAssertEqual(Dictionary(uniqueKeysWithValues:r.query.map{($0.name,$0.value ?? "")}),["branchId":"br1","activityId":"act1","saleId":"sale1","limit":"7"])
        XCTAssertEqual(r.headers,[BusinessHeaders.organizationId:"org1",BusinessHeaders.branchId:"br1",BusinessHeaders.activityId:"act1","Cache-Control":"no-cache"])
        XCTAssertNil(r.body);XCTAssertFalse(r.retry);XCTAssertTrue(r.auth)
    }
    func testDetailPinsIdentifierSaleAndScopeWithoutArtifactRequest() async throws {
        let api=ScopedElectronicAPIClient(ScopedElectronicFixture.detail());let repo=BusinessDocumentsAPIRepository(apiClient:api)
        _ = try await repo.scopedElectronicDocument(organizationId:"org1",branchId:"br1",activityId:"act1",saleId:"sale1",documentId:"ed1")
        let r=try XCTUnwrap(api.requests.first);XCTAssertEqual(api.requests.count,1)
        XCTAssertEqual(r.path,"/api/v1/business/electronic-documents/ed1")
        XCTAssertEqual(Dictionary(uniqueKeysWithValues:r.query.map{($0.name,$0.value ?? "")}),["branchId":"br1","activityId":"act1","saleId":"sale1"])
        XCTAssertEqual(r.headers[BusinessHeaders.branchId],"br1");XCTAssertEqual(r.headers[BusinessHeaders.activityId],"act1")
        XCTAssertEqual(r.headers["Cache-Control"],"no-cache");XCTAssertNil(r.body);XCTAssertFalse(r.retry);XCTAssertTrue(r.auth)
    }
    func testInvalidScopeAndLimitNeverReachTransport() async {
        let api=ScopedElectronicAPIClient(ScopedElectronicFixture.page());let repo=BusinessDocumentsAPIRepository(apiClient:api)
        for (org,branch,activity,sale,limit) in [("","br1","act1",nil as String?,7),("org1"," ","act1",nil,7),("org1","br1","a\nb",nil,7),("org1","br1","act1","",7),("org1","br1","act1",nil,0),("org1","br1","act1",nil,251)] {
            do {_ = try await repo.listScopedElectronicDocuments(organizationId:org,branchId:branch,activityId:activity,saleId:sale,limit:limit);XCTFail()}catch {XCTAssertEqual(error as? APIError,.invalidURL)}
        };XCTAssertTrue(api.requests.isEmpty)
    }
    func testDetailIdentifierCannotInjectPathQueryOrFragment() async {
        let api=ScopedElectronicAPIClient(ScopedElectronicFixture.detail());let repo=BusinessDocumentsAPIRepository(apiClient:api)
        for id in ["","a/b","a?x","a#x","a%2Fb","a b",String(repeating:"x",count:129)] {
            do {_ = try await repo.scopedElectronicDocument(organizationId:"org1",branchId:"br1",activityId:"act1",documentId:id);XCTFail()}catch{XCTAssertEqual(error as? APIError,.invalidURL)}
        };XCTAssertTrue(api.requests.isEmpty)
    }
    func testResponseWithForeignScopeNeverEscapesRepository() async {
        for key in ["organizationId","branchId","activityId","saleId"] {
            let api=ScopedElectronicAPIClient(ScopedElectronicFixture.page([ScopedElectronicFixture.row([key:"other"])]));let repo=BusinessDocumentsAPIRepository(apiClient:api)
            do {_ = try await repo.listScopedElectronicDocuments(organizationId:"org1",branchId:"br1",activityId:"act1",saleId:"sale1");XCTFail(key)}catch{XCTAssertTrue(error is APIError)}
        }
    }
    func testDetailWithDifferentIdentifierIsRejected() async {
        let api=ScopedElectronicAPIClient(ScopedElectronicFixture.detail(ScopedElectronicFixture.row(["id":"ed2","documentId":"ed2"])));let repo=BusinessDocumentsAPIRepository(apiClient:api)
        do {_ = try await repo.scopedElectronicDocument(organizationId:"org1",branchId:"br1",activityId:"act1",documentId:"ed1");XCTFail()}catch{XCTAssertTrue(error is APIError)}
    }
    func testDenialsPropagateWithoutFallbackOrRetry() async {
        for code in [401,403] {
            let api=ScopedElectronicAPIClient([:]);let error=APIError.server(statusCode:code,code:"ELECTRONIC_DOCUMENTS_SCOPE_DENIED",message:"Denied",requestId:nil);api.error=error
            let repo=BusinessDocumentsAPIRepository(apiClient:api)
            do {_ = try await repo.listScopedElectronicDocuments(organizationId:"org1",branchId:"br1",activityId:"act1");XCTFail()}catch{XCTAssertEqual(error as? APIError,api.error)}
            do {_ = try await repo.scopedElectronicDocument(organizationId:"org1",branchId:"br1",activityId:"act1",documentId:"ed1");XCTFail()}catch{XCTAssertEqual(error as? APIError,api.error)}
            XCTAssertEqual(api.requests.count,2)
        }
    }
    func testRepeatedListCallsAlwaysReachHTTP() async throws {
        let api=ScopedElectronicAPIClient(ScopedElectronicFixture.page([]));let repo=BusinessDocumentsAPIRepository(apiClient:api)
        for _ in 0..<2 {_ = try await repo.listScopedElectronicDocuments(organizationId:"org1",branchId:"br1",activityId:"act1")}
        XCTAssertEqual(api.requests.count,2)
    }
}

@MainActor
private final class ControlledElectronicRepository: BusinessElectronicDocumentsScopedReadRepository {
    var page: BusinessScopedElectronicDocumentsResponse
    var detail: BusinessScopedElectronicDocumentDetail
    var error: APIError?
    var lists=0, details=0
    var holdNext=false
    private var started=false
    private var waiter: CheckedContinuation<Void,Never>?
    private var pending: CheckedContinuation<Void,Never>?
    init() throws {
        page=try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentsResponse.self,ScopedElectronicFixture.page())
        detail=try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentDetail.self,ScopedElectronicFixture.detail())
    }
    func waitUntilStarted() async {if started{return};await withCheckedContinuation{waiter=$0}}
    func release() {pending?.resume();pending=nil}
    private func hold() async {if holdNext {holdNext=false;await withCheckedContinuation{pending=$0;started=true;waiter?.resume();waiter=nil}}}
    func listScopedElectronicDocuments(organizationId:String,branchId:String,activityId:String,saleId:String?,limit:Int) async throws -> BusinessScopedElectronicDocumentsResponse {
        lists+=1;let result=page;let failure=error;await hold();if let failure{throw failure};return result
    }
    func scopedElectronicDocument(organizationId:String,branchId:String,activityId:String,saleId:String?,documentId:String) async throws -> BusinessScopedElectronicDocumentDetail {
        details+=1;let result=detail;let failure=error;await hold();if let failure{throw failure};return result
    }
}

@MainActor
final class BusinessScopedElectronicDocumentsLifetimeTests: XCTestCase {
    private func list(_ r:ControlledElectronicRepository,available:Bool=true,current:@escaping ()->Bool={true},surface:@escaping ()->Bool={true}) -> BusinessScopedElectronicDocumentsViewModel {
        BusinessScopedElectronicDocumentsViewModel(organizationId:"org1",branchId:"br1",activityId:"act1",saleId:"sale1",repository:r,readAvailable:available,isContextCurrent:current,isSurfaceActive:surface)
    }
    private func detail(_ r:ControlledElectronicRepository,available:Bool=true,current:@escaping ()->Bool={true},surface:@escaping ()->Bool={true}) -> BusinessScopedElectronicDocumentDetailViewModel {
        BusinessScopedElectronicDocumentDetailViewModel(organizationId:"org1",branchId:"br1",activityId:"act1",saleId:"sale1",documentId:"ed1",repository:r,readAvailable:available,isContextCurrent:current,isSurfaceActive:surface)
    }
    func testSuccessfulListAndDetailPublishOnlyScopedReadData() async throws {
        let r=try ControlledElectronicRepository();let l=list(r),d=detail(r);await l.resume();await d.resume()
        XCTAssertEqual(l.documents.map(\.id),["ed1"]);XCTAssertEqual(d.document?.id,"ed1");XCTAssertTrue(l.hasAuthorizedRead);XCTAssertTrue(d.hasAuthorizedRead)
    }
    func testMissingReadAvailabilityPreventsBothRequests() async throws {
        let r=try ControlledElectronicRepository();let l=list(r,available:false),d=detail(r,available:false);await l.resume();await d.resume()
        XCTAssertEqual(r.lists+r.details,0);XCTAssertTrue(l.documents.isEmpty);XCTAssertNil(d.document)
    }
    func testListAndDetailDenialRemovePreviouslyPublishedData() async throws {
        for status in [401,403] {
            let r=try ControlledElectronicRepository();let l=list(r),d=detail(r);await l.resume();await d.resume()
            r.error = .server(statusCode:status,code:"ELECTRONIC_DOCUMENTS_SCOPE_DENIED",message:"Denied",requestId:nil)
            await l.load();await d.load();XCTAssertTrue(l.isAccessDenied);XCTAssertTrue(d.isAccessDenied)
            XCTAssertTrue(l.documents.isEmpty);XCTAssertNil(d.document);XCTAssertFalse(l.hasAuthorizedRead);XCTAssertFalse(d.hasAuthorizedRead)
        }
    }
    func testContextChangeHidesBothViewsSynchronouslyAndInvalidationIsPermanent() async throws {
        var current=true;let r=try ControlledElectronicRepository();let l=list(r,current:{current}),d=detail(r,current:{current})
        await l.resume();await d.resume();current=false;XCTAssertTrue(l.documents.isEmpty);XCTAssertNil(d.document)
        l.invalidateContext();d.invalidateContext();current=true;await l.resume();await d.resume()
        XCTAssertTrue(l.documents.isEmpty);XCTAssertNil(d.document);XCTAssertEqual(r.lists+r.details,2)
    }
    func testSurfaceSuspensionHidesAndClearsBothViews() async throws {
        var active=true;let r=try ControlledElectronicRepository();let l=list(r,surface:{active}),d=detail(r,surface:{active})
        await l.resume();await d.resume();active=false;XCTAssertTrue(l.documents.isEmpty);XCTAssertNil(d.document)
        l.suspend();d.suspend();active=true;XCTAssertTrue(l.documents.isEmpty);XCTAssertNil(d.document)
        await l.resume();await d.resume();XCTAssertEqual(r.lists+r.details,4)
    }
    func testListReloadClearsRowsBeforeHTTPCompletes() async throws {
        let r=try ControlledElectronicRepository();let l=list(r);await l.resume();r.holdNext=true
        let task=Task{await l.load()};await r.waitUntilStarted();XCTAssertTrue(l.documents.isEmpty);XCTAssertTrue(l.isLoading)
        r.release();await task.value;XCTAssertEqual(l.documents.count,1)
    }
    func testDetailReloadClearsPayloadBeforeHTTPCompletes() async throws {
        let r=try ControlledElectronicRepository();let d=detail(r);await d.resume();r.holdNext=true
        let task=Task{await d.load()};await r.waitUntilStarted();XCTAssertNil(d.document);XCTAssertTrue(d.isLoading)
        r.release();await task.value;XCTAssertNotNil(d.document)
    }
    func testInFlightListCannotRepopulateAfterSuspension() async throws {
        let r=try ControlledElectronicRepository();let l=list(r);r.holdNext=true
        let task=Task{await l.resume()};await r.waitUntilStarted();l.suspend();r.release();await task.value
        XCTAssertTrue(l.documents.isEmpty);XCTAssertFalse(l.hasAuthorizedRead)
    }
    func testInFlightDetailCannotRepopulateAfterContextInvalidation() async throws {
        let r=try ControlledElectronicRepository();let d=detail(r);r.holdNext=true
        let task=Task{await d.resume()};await r.waitUntilStarted();d.invalidateContext();r.release();await task.value
        XCTAssertNil(d.document);XCTAssertFalse(d.hasAuthorizedRead)
    }
    func testCancelledListAndDetailNeverPublishHeldResponse() async throws {
        let r=try ControlledElectronicRepository();let l=list(r);r.holdNext=true
        let task=Task{await l.resume()};await r.waitUntilStarted();task.cancel();r.release();await task.value;XCTAssertTrue(l.documents.isEmpty)
        let rd=try ControlledElectronicRepository();let d=detail(rd);rd.holdNext=true
        let other=Task{await d.resume()};await rd.waitUntilStarted();other.cancel();rd.release();await other.value;XCTAssertNil(d.document)
    }
    func testOldListCompletionCannotReplaceNewResult() async throws {
        let r=try ControlledElectronicRepository();let l=list(r);r.holdNext=true
        let old=Task{await l.resume()};await r.waitUntilStarted()
        r.page=try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentsResponse.self,ScopedElectronicFixture.page([]));await l.load()
        r.release();await old.value;XCTAssertTrue(l.documents.isEmpty);XCTAssertTrue(l.hasAuthorizedRead);XCTAssertEqual(l.total,0)
    }
    func testOldDetailCompletionCannotRestoreDataAfterNewDenial() async throws {
        let r=try ControlledElectronicRepository();let d=detail(r);r.holdNext=true
        let old=Task{await d.resume()};await r.waitUntilStarted();r.error = .server(statusCode:403,code:"DENIED",message:"Denied",requestId:nil)
        await d.load();r.release();await old.value;XCTAssertNil(d.document);XCTAssertTrue(d.isAccessDenied)
    }
    func testMalformedScopedRepositoryDataCannotPublishEvenWithSuccessfulTransport() async throws {
        let r=try ControlledElectronicRepository()
        r.page=try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentsResponse.self,ScopedElectronicFixture.page([ScopedElectronicFixture.row(["branchId":"other"])]))
        r.detail=try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentDetail.self,ScopedElectronicFixture.detail(ScopedElectronicFixture.row(["id":"other","documentId":"other"])))
        let l=list(r),d=detail(r);await l.resume();await d.resume();XCTAssertTrue(l.documents.isEmpty);XCTAssertNil(d.document)
        XCTAssertNotNil(l.errorMessage);XCTAssertNotNil(d.errorMessage)
    }
}
