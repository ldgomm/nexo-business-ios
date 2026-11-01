//
//  BusinessDocumentModelsDecodingTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 11/6/26.
//

import XCTest
@testable import Nexo_Business

class BusinessDocumentModelsDecodingTests: XCTestCase {
    func testDecodesBusinessDocumentsResponse() throws {
        let json = #"""
        {
          "documents": [
            {
              "id": "doc_1",
              "saleId": "sale_1",
              "type": "internal_ticket",
              "status": "generated",
              "number": "T-001",
              "createdAt": "2026-05-29T12:00:00Z"
            },
            {
              "id": "doc_2",
              "saleId": "sale_1",
              "type": "physical_sale_note",
              "status": "registered",
              "number": "001-001-000000123",
              "customerEmail": "cliente@nexo.test",
              "createdAt": "2026-05-29T12:05:00Z"
            }
          ]
        }
        """#.data(using: .utf8)!

        let response = try JSONDecoder.nexoDefault.decode(BusinessDocumentsResponse.self, from: json)

        XCTAssertEqual(response.documents.count, 2)
        XCTAssertEqual(response.documents[0].id, "doc_1")
        XCTAssertEqual(response.documents[1].customerEmail, "cliente@nexo.test")
    }

    func testDecodesBusinessDocumentResponseWithSaleMissing() throws {
        let json = #"""
        {
          "document": {
            "id": "doc_1",
            "saleId": "sale_1",
            "type": "internal_ticket",
            "status": "generated",
            "number": "T-001"
          },
          "idempotencyReplayed": true
        }
        """#.data(using: .utf8)!

        let response = try JSONDecoder.nexoDefault.decode(BusinessDocumentResponse.self, from: json)

        XCTAssertEqual(response.document.id, "doc_1")
        XCTAssertEqual(response.idempotencyReplayed, true)
        XCTAssertNil(response.sale)
    }

    func testDecodesBusinessElectronicDocumentIssueResponse() throws {
        let json = #"""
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
            "authorizationNumber": "1234567890",
            "numeroAutorizacion": "1234567890",
            "status": "AUTHORIZED",
            "sriStatus": "AUTHORIZED",
            "environment": "test",
            "issuedAt": "2026-06-11T14:00:00Z",
            "authorizedAt": "2026-06-11T14:00:30Z",
            "rideGeneratedAt": "2026-06-11T14:00:40Z",
            "deliveredAt": null,
            "customerEmail": "cliente@nexo.test",
            "pdfUrl": null,
            "xmlUrl": null,
            "hasRide": true,
            "hasXml": true,
            "hasErrors": false,
            "lastSriReceptionStatus": "RECIBIDA",
            "lastSriAuthorizationStatus": "AUTORIZADO",
            "lastErrorMessage": null,
            "createdAt": "2026-06-11T14:00:00Z",
            "updatedAt": "2026-06-11T14:00:40Z"
          },
          "authorized": true,
          "stoppedBeforeSri": false,
          "receptionStatus": "RECIBIDA",
          "authorizationStatus": "AUTORIZADO",
          "replayed": false
        }
        """#.data(using: .utf8)!

        let response = try JSONDecoder.nexoDefault.decode(BusinessElectronicDocumentIssueResponse.self, from: json)

        XCTAssertEqual(response.document.id, "edoc_1")
        XCTAssertEqual(response.document.type, "electronic_invoice")
        XCTAssertEqual(response.document.number, "001-001-000000123")
        XCTAssertEqual(response.document.accessKey, "1234567890123456789012345678901234567890123456789")
        XCTAssertEqual(response.document.authorizationNumber, "1234567890")
        XCTAssertEqual(response.document.status, "AUTHORIZED")
        XCTAssertEqual(response.document.customerEmail, "cliente@nexo.test")
        XCTAssertEqual(response.authorized, true)
        XCTAssertEqual(response.stoppedBeforeSri, false)
        XCTAssertEqual(response.receptionStatus, "RECIBIDA")
        XCTAssertEqual(response.authorizationStatus, "AUTORIZADO")
        XCTAssertEqual(response.idempotencyReplayed, false)
    }

    func testDecodesElectronicDocumentVaultListTimelineAndArtifact() throws {
        let listJSON = #"""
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
              "status": "AUTHORIZED",
              "sriStatus": "AUTORIZADO",
              "environment": "test",
              "issueDate": "2026-06-11T14:00:00Z",
              "hasRide": true,
              "hasXml": true,
              "customerName": "Cliente Demo",
              "total": "12.50"
            }
          ],
          "total": 1,
          "hasMore": false
        }
        """#.data(using: .utf8)!

        let list = try JSONDecoder.nexoDefault.decode(BusinessElectronicDocumentsResponse.self, from: listJSON)
        XCTAssertEqual(list.documents.count, 1)
        XCTAssertEqual(list.documents[0].documentId, "edoc_1")
        XCTAssertEqual(list.documents[0].displayNumber, "001-001-000000123")
        XCTAssertEqual(list.documents[0].hasRide, true)
        XCTAssertEqual(list.documents[0].hasXml, true)

        let timelineJSON = #"""
        {
          "documentId": "edoc_1",
          "events": [
            { "id": "evt_1", "action": "AUTHORIZED", "message": "Autorizado", "actorUserId": "usr_1", "occurredAt": "2026-06-11T14:00:30Z" }
          ]
        }
        """#.data(using: .utf8)!

        let timeline = try JSONDecoder.nexoDefault.decode(BusinessElectronicDocumentTimelineResponse.self, from: timelineJSON)
        XCTAssertEqual(timeline.events.first?.type, "AUTHORIZED")
        XCTAssertEqual(timeline.events.first?.actor, "usr_1")

        let artifactJSON = #"""
        {
          "artifact": {
            "kind": "authorized_xml",
            "fileName": "001-001-000000123-authorized.xml",
            "contentType": "application/xml",
            "sizeBytes": 128,
            "sha256": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
          },
          "xml": {
            "kind": "authorized_xml",
            "fileName": "001-001-000000123-authorized.xml",
            "contentType": "application/xml",
            "sizeBytes": 128,
            "sha256": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
          }
        }
        """#.data(using: .utf8)!

        let artifact = try JSONDecoder.nexoDefault.decode(BusinessDocumentArtifactEnvelopeResponse.self, from: artifactJSON)
        XCTAssertEqual(artifact.xml?.kind, .authorizedXml)
        XCTAssertEqual(artifact.xml?.kind.publicRawValue, "authorizedXml")
        XCTAssertEqual(artifact.xml?.kind.displayName, "XML autorizado")
        XCTAssertEqual(artifact.artifact?.fileName, "001-001-000000123-authorized.xml")
    }
    
    func testBusinessDocumentArtifactKindDecodesPublicLegacyAndUnknownValues() throws {
        let publicJSON = #"""
        {
          "kind": "authorizedXml",
          "fileName": "001-001-000000123-authorized.xml",
          "contentType": "application/xml"
        }
        """#.data(using: .utf8)!

        let legacyJSON = #"""
        {
          "kind": "authorized_xml",
          "fileName": "001-001-000000123-authorized.xml",
          "contentType": "application/xml"
        }
        """#.data(using: .utf8)!

        let unknownJSON = #"""
        {
          "kind": "creditNoteAuthorizedXml",
          "fileName": "001-001-000000123-credit-note.xml",
          "contentType": "application/xml"
        }
        """#.data(using: .utf8)!

        let publicArtifact = try JSONDecoder.nexoDefault.decode(BusinessDocumentArtifact.self, from: publicJSON)
        let legacyArtifact = try JSONDecoder.nexoDefault.decode(BusinessDocumentArtifact.self, from: legacyJSON)
        let unknownArtifact = try JSONDecoder.nexoDefault.decode(BusinessDocumentArtifact.self, from: unknownJSON)

        XCTAssertEqual(publicArtifact.kind, .authorizedXml)
        XCTAssertEqual(legacyArtifact.kind, .authorizedXml)
        XCTAssertEqual(publicArtifact.kind.displayName, "XML autorizado")
        XCTAssertEqual(legacyArtifact.kind.displayName, "XML autorizado")
        XCTAssertEqual(unknownArtifact.kind.displayName, "Archivo")

        if case .unknown(let rawValue) = unknownArtifact.kind {
            XCTAssertEqual(rawValue, "creditNoteAuthorizedXml")
        } else {
            XCTFail("Expected unknown artifact kind")
        }
    }

    func testBusinessDocumentTextSanitizerHidesInternalStorageAndSecrets() {
        XCTAssertNil(BusinessDocumentTextSanitizer.sanitizedMessage("Archivo en electronic-invoicing/org/doc/ride_pdf/file.pdf"))
        XCTAssertNil(BusinessDocumentTextSanitizer.sanitizedMessage("objectKey=org/doc/authorized_xml.xml"))
        XCTAssertNil(BusinessDocumentTextSanitizer.sanitizedMessage("password de firma inválido"))
        XCTAssertNil(BusinessDocumentTextSanitizer.sanitizedMessage("/var/lib/nexo/signature.p12"))
        XCTAssertNil(BusinessDocumentTextSanitizer.sanitizedMessage("token abc123"))
        XCTAssertEqual(BusinessDocumentTextSanitizer.sanitizedMessage("RIDE generado correctamente."), "RIDE generado correctamente.")
    }

    func testBusinessDocumentTimelineUsesHumanTitleAndSanitizesUnsafeMessage() throws {
        let json = #"""
        {
          "documentId": "edoc_1",
          "events": [
            {
              "id": "evt_1",
              "type": "SRI_RECEPTION_TRANSPORT_FAILED",
              "title": "technical backend title",
              "message": "falló /var/lib/nexo/electronic-invoicing/doc/sri_request.xml",
              "actor": "usr_1",
              "createdAt": "2026-06-11T14:00:30Z",
              "severity": "error"
            },
            {
              "id": "evt_2",
              "type": "FUTURE_EVENT_TYPE",
              "title": "signed_xml exposed",
              "message": "Evento visible",
              "actor": "usr_2",
              "createdAt": "2026-06-11T14:01:30Z",
              "severity": "info"
            }
          ]
        }
        """#.data(using: .utf8)!

        let response = try JSONDecoder.nexoDefault.decode(BusinessElectronicDocumentTimelineResponse.self, from: json)

        XCTAssertEqual(response.events[0].title, "No se pudo conectar con recepción SRI.")
        XCTAssertNil(response.events[0].message)

        XCTAssertEqual(response.events[1].title, "Evento registrado.")
        XCTAssertEqual(response.events[1].message, "Evento visible")
    }


    func testDecodesOperationalActionsAndRetrySummaryTolerantly() throws {
        let json = #"""
        {
          "document": {
            "id": "edoc_1",
            "documentId": "edoc_1",
            "organizationId": "org_1",
            "saleId": "sale_1",
            "documentType": "electronic_invoice",
            "displayNumber": "001-001-000000123",
            "accessKey": "1234567890123456789012345678901234567890123456789",
            "status": "RETURNED",
            "sriStatus": "DEVUELTA",
            "environment": "test",
            "availableActions": [
              "download_ride",
              "download_xml",
              "retry_reception",
              "retry_authorization",
              "resend_email",
              "regenerate_ride",
              "future_action"
            ],
            "retrySummary": {
              "canRetryReception": true,
              "canRetryAuthorization": true,
              "canResendEmail": true,
              "canRegenerateRide": false,
              "receptionRetryCount": 2
            }
          }
        }
        """#.data(using: .utf8)!

        let response = try JSONDecoder.nexoDefault.decode(BusinessElectronicDocumentDetailEnvelopeResponse.self, from: json)

        XCTAssertTrue(response.document.allows(.downloadRide))
        XCTAssertTrue(response.document.allows(.retryReception))
        XCTAssertTrue(response.document.allows(.retryAuthorization))
        XCTAssertTrue(response.document.allows(.resendEmail))
        XCTAssertTrue(response.document.allows(.regenerateRide))
        XCTAssertTrue(response.document.retrySummary.canRetryReception)
        XCTAssertEqual(response.document.retrySummary.receptionRetryCount, 2)
        XCTAssertTrue(response.document.availableActions.contains(.unknown("future_action")))
    }


    func testDecodesOperationalFieldsOnBusinessDocumentListItem() throws {
        let json = #"""
        {
          "documents": [
            {
              "id": "edoc_1",
              "documentId": "edoc_1",
              "saleId": "sale_1",
              "documentType": "electronic_invoice",
              "displayNumber": "001-001-000000123",
              "status": "DELIVERY_FAILED",
              "sriStatus": "DELIVERY_FAILED",
              "customerEmail": null,
              "deliveryEmailTo": "cliente@nexo.test",
              "emailStatus": "failed",
              "availableActions": ["view_detail", "download_ride", "download_xml", "resend_email"],
              "lastErrorSummary": {
                "message": "Email sender returned false.",
                "category": "email"
              },
              "retrySummary": {
                "canResendEmail": true,
                "emailAttempts": 1
              }
            }
          ]
        }
        """#.data(using: .utf8)!

        let response = try JSONDecoder.nexoDefault.decode(BusinessElectronicDocumentsResponse.self, from: json)
        let document = try XCTUnwrap(response.documents.first)

        XCTAssertEqual(document.effectiveCustomerEmail, "cliente@nexo.test")
        XCTAssertEqual(document.emailStatus, "failed")
        XCTAssertTrue(document.availableActions.contains(.resendEmail))
        XCTAssertEqual(document.retrySummary?.canResendEmail, true)
        XCTAssertEqual(document.retrySummary?.emailAttempts, 1)
        XCTAssertEqual(document.lastErrorSummary?.message, "Email sender returned false.")
        XCTAssertEqual(
            BusinessDocumentEmailStatusPresentation.displayName(
                document.emailStatus,
                recipient: document.effectiveCustomerEmail,
                sentAt: document.deliveredAt
            ),
            "No se pudo enviar"
        )
    }

}


final class BusinessScopedDocumentsDecodingTests: XCTestCase {
    private func row() -> [String: Any] {
        ["id": "doc", "saleId": "sale", "organizationId": "org", "branchId": "branch", "activityId": "activity",
         "type": "internal_ticket", "status": "issued", "number": NSNull(), "accessKey": NSNull(), "createdAt": "2026-10-25T16:01:02.123456Z"]
    }
    private func decode(_ rows: [[String: Any]], total: Any? = nil, more: Any = false) throws -> BusinessScopedDocumentsResponse {
        try JSONDecoder.nexoDefault.decode(BusinessScopedDocumentsResponse.self, from: JSONSerialization.data(withJSONObject:
            ["documents": rows, "total": total ?? rows.count, "hasMore": more]))
    }
    func testExactPageBindsOrganizationBranchActivityAndOptionalSale() throws {
        let page = try decode([row()])
        XCTAssertTrue(page.matches(organizationId: "org", branchId: "branch", activityId: "activity", saleId: "sale", limit: 250))
        for (o,b,a,s) in [("other","branch","activity","sale"),("org","other","activity","sale"),
            ("org","branch","other","sale"),("org","branch","activity","other")] {
            XCTAssertFalse(page.matches(organizationId: o, branchId: b, activityId: a, saleId: s, limit: 250))
        }
        XCTAssertEqual(page.documents[0].displayNumber, "Ticket interno")
        XCTAssertEqual(page.documents[0].statusTitle, "Emitido")
    }
    func testNullNumberAndAccessKeyAllowedButKeysRequired() throws {
        XCTAssertNoThrow(try decode([row()]))
        for key in ["number", "accessKey"] {
            var r = row(); r.removeValue(forKey: key); XCTAssertThrowsError(try decode([r]))
            r = row(); r[key] = 42; XCTAssertThrowsError(try decode([r]))
        }
    }
    func testEveryIdentityAndMetadataFieldIsRequiredAndTyped() {
        for key in ["id", "saleId", "organizationId", "branchId", "activityId", "type", "status", "createdAt"] {
            var r = row(); r.removeValue(forKey: key); XCTAssertThrowsError(try decode([r]), key)
            let invalid: [Any] = [NSNull(), "", "   ", 42, true]
            for value in invalid {
                r = row(); r[key] = value; XCTAssertThrowsError(try decode([r]), key)
            }
        }
    }
    func testBlankControlAndOversizedIdentityRejected() {
        for key in ["id", "saleId", "organizationId", "branchId", "activityId"] {
            for value in [" id", "a b", "a\nb", "a\u{0000}b", String(repeating: "x", count: 129)] {
                var r = row(); r[key] = value; XCTAssertThrowsError(try decode([r]))
            }
        }
    }
    func testFractionalAndWholeISO8601DatesAcceptedWithoutFallback() throws {
        for value in ["2026-10-25T16:01:02Z", "2026-10-25T16:01:02.123Z", "2026-10-25T16:01:02.123456Z",
                      "2026-10-25T11:01:02.123456-05:00"] {
            var r = row(); r["createdAt"] = value
            XCTAssertEqual(try decode([r]).documents[0].createdAt, BusinessDocumentsReadContract.timestamp(value))
        }
        for value in ["yesterday", "2026-10-25", "2026-10-25T16:01:02", "2026-10-25T16:01:02Z trailing", "2026-99-99T16:01:02Z"] {
            var r = row(); r["createdAt"] = value; XCTAssertThrowsError(try decode([r]))
        }
    }
    func testDuplicateDocumentsAndInconsistentPaginationRejected() throws {
        XCTAssertThrowsError(try decode([row(), row()]))
        let invalid: [(Any, Any)] = [(-1,false),(0,false),(2,false),(1,true),("1",false),(true,false),(1,"false")]
        for (total, more) in invalid {
            XCTAssertThrowsError(try decode([row()], total: total, more: more))
        }
        let page = try decode([row()], total: 2, more: true)
        XCTAssertTrue(page.matches(organizationId: "org", branchId: "branch", activityId: "activity", saleId: nil, limit: 1))
        XCTAssertFalse(page.matches(organizationId: "org", branchId: "branch", activityId: "activity", saleId: nil, limit: 250))
    }
    func testEmptyAndCappedPagesAreHonestAboutTotal() throws {
        let empty = try decode([])
        XCTAssertTrue(empty.matches(organizationId: "org", branchId: "branch", activityId: "activity", saleId: nil, limit: 250))
        let rows = (0..<250).map { i -> [String: Any] in var r = row(); r["id"] = "doc-\(i)"; return r }
        let capped = try decode(rows, total: 251, more: true)
        XCTAssertEqual(capped.documents.count, 250); XCTAssertEqual(capped.total, 251); XCTAssertTrue(capped.hasMore)
        XCTAssertTrue(capped.matches(organizationId: "org", branchId: "branch", activityId: "activity", saleId: nil, limit: 250))
    }
    func testLegacyAliasesMissingPaginationAndUnexpectedPayloadCannotProveRead() {
        let invalid: [[String: Any]] = [["items": [row()], "total": 1, "hasMore": false], ["documents": [row()]],
            ["documents": [row()], "total": 1, "hasMore": false, "permissions": ["*"]],
            ["documents": NSNull(), "total": 0, "hasMore": false]]
        for raw in invalid {
            XCTAssertThrowsError(try JSONDecoder.nexoDefault.decode(BusinessScopedDocumentsResponse.self,
                from: JSONSerialization.data(withJSONObject: raw)))
        }
        var r = row(); r["availableActions"] = ["download"]; XCTAssertThrowsError(try decode([r]))
    }
}

@MainActor
enum ScopedElectronicFixture {
    static func row(_ changes: [String: Any] = [:]) -> [String: Any] {
        var value: [String: Any] = ["id":"ed1", "documentId":"ed1", "organizationId":"org1", "branchId":"br1", "activityId":"act1", "saleId":"sale1",
            "documentType":"electronic_invoice", "type":"electronic_invoice", "displayNumber":"001-001-000000001", "number":"001-001-000000001",
            "accessKey":String(repeating:"1",count:49), "claveAcceso":String(repeating:"1",count:49), "authorizationNumber":NSNull(), "numeroAutorizacion":NSNull(),
            "customerName":"Cliente de prueba", "customer":"Cliente de prueba", "customerIdentification":"0000000000", "customerEmail":NSNull(),
            "total":"12.340000", "grandTotal":"12.340000", "currency":"USD", "status":"draft", "sriStatus":"draft", "environment":"test",
            "issueDate":"2026-10-26T01:02:03.123456Z", "issuedAt":"2026-10-26T01:02:03.123456Z", "updatedAt":"2026-10-26T01:02:03.123456Z",
            "authorizedAt":NSNull(), "hasRide":false, "hasXml":false, "emailSentAt":NSNull(), "lastErrorMessage":NSNull(), "emailStatus":NSNull(),
            "availableActions":[], "lastErrorSummary":NSNull(), "retrySummary":NSNull(), "operationalFlags":[]]
        value.merge(changes) { _, new in new }; return value
    }
    static func page(_ rows: [[String: Any]]? = nil, total: Int? = nil, hasMore: Bool = false) -> [String: Any] {
        let rows = rows ?? [row()]; return ["documents":rows, "total":total ?? rows.count, "hasMore":hasMore]
    }
    static func detail(_ row: [String: Any]? = nil) -> [String: Any] {
        let row = row ?? self.row()
        let names: Set<String> = ["id", "documentId", "organizationId", "branchId", "activityId", "saleId", "documentType", "displayNumber", "accessKey", "authorizationNumber",
            "customerName", "customerIdentification", "customerEmail", "total", "currency", "status", "sriStatus", "environment", "issueDate", "authorizedAt", "updatedAt"]
        var value = row.filter { names.contains($0.key) }; value["summary"] = row
        value["artifacts"] = ["ride":NSNull(), "signedXml":NSNull(), "authorizedXml":NSNull(), "xml":NSNull()]
        value["email"] = ["recipient":NSNull(), "status":NSNull(), "sentAt":NSNull(), "lastError":NSNull(), "attempts":0]
        value["sri"] = ["environment":row["environment"]!, "receptionStatus":NSNull(), "authorizationStatus":row["status"]!, "authorizationNumber":row["authorizationNumber"]!,
            "accessKey":row["accessKey"]!, "receivedAt":NSNull(), "authorizedAt":NSNull(), "lastCheckedAt":NSNull(), "retryCount":0, "nextRetryAt":NSNull()]
        value["timeline"] = []; value["errors"] = []; value["warnings"] = []
        return ["document":value]
    }
    static func decode<T: Decodable>(_ type: T.Type, _ json: [String: Any]) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: json))
    }
}

@MainActor
final class BusinessScopedElectronicDocumentsDecodingTests: XCTestCase {
    func testExactListAndDetailBindCanonicalContextAndDocument() throws {
        let page = try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentsResponse.self, ScopedElectronicFixture.page())
        XCTAssertTrue(page.matches(organizationId:"org1",branchId:"br1",activityId:"act1",saleId:"sale1",limit:250))
        let detail = try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentDetail.self, ScopedElectronicFixture.detail())
        XCTAssertTrue(detail.matches(organizationId:"org1",branchId:"br1",activityId:"act1",saleId:"sale1",documentId:"ed1"))
        XCTAssertFalse(detail.matches(organizationId:"org1",branchId:"br1",activityId:"act1",saleId:nil,documentId:"other"))
        XCTAssertEqual(detail.summary.total,Decimal(string:"12.34"));XCTAssertEqual(detail.summary.formattedTotal,"12.34 USD")
    }
    func testEveryMissingAndExtraSummaryKeyFailsClosed() {
        for key in ScopedElectronicFixture.row().keys {
            var row = ScopedElectronicFixture.row();row.removeValue(forKey:key)
            XCTAssertThrowsError(try ScopedElectronicFixture.decode(BusinessScopedElectronicDocument.self,row),key)
        }
        XCTAssertThrowsError(try ScopedElectronicFixture.decode(BusinessScopedElectronicDocument.self,ScopedElectronicFixture.row(["pdfUrl":"private"])))
    }
    func testAliasesMustAgreeWithCanonicalValues() {
        for key in ["documentId","type","number","claveAcceso","customer","sriStatus","grandTotal","issuedAt","numeroAutorizacion"] {
            XCTAssertThrowsError(try ScopedElectronicFixture.decode(BusinessScopedElectronicDocument.self,ScopedElectronicFixture.row([key:"wrong"])),key)
        }
    }
    func testLifecycleReadCannotCarryActionsFilesOrDeliveryData() {
        for (key,value) in [("hasRide",true as Any),("hasXml",true),("availableActions",["retry"]),("operationalFlags",["retry"]),
            ("customerEmail","private@example.invalid"),("retrySummary",["count":1]),("lastErrorMessage","private")] {
            XCTAssertThrowsError(try ScopedElectronicFixture.decode(BusinessScopedElectronicDocument.self,ScopedElectronicFixture.row([key:value])),key)
        }
    }
    func testIdentifiersAmountsAndFiscalMetadataAreTypedAndBounded() {
        for (key,value) in [("branchId","" as Any),("activityId","a\nb"),("organizationId",String(repeating:"a",count:129)),("saleId",3),
            ("total","-1"),("total","NaN"),("total",true),("total","1.0000001"),("currency","usd"),("environment","unknown"),
            ("accessKey","123"),("displayNumber","bad"),("customerName","")] {
            XCTAssertThrowsError(try ScopedElectronicFixture.decode(BusinessScopedElectronicDocument.self,ScopedElectronicFixture.row([key:value])),key)
        }
    }
    func testWholeFractionalAndOffsetDatesDecodeExactly() throws {
        for date in ["2026-10-26T01:02:03Z","2026-10-26T01:02:03.123456Z","2026-10-25T20:02:03.123456-05:00"] {
            let d = try ScopedElectronicFixture.decode(BusinessScopedElectronicDocument.self,ScopedElectronicFixture.row(["issueDate":date,"issuedAt":date,"updatedAt":date]))
            XCTAssertEqual(d.issueDate,BusinessDocumentsReadContract.timestamp(date))
        }
        XCTAssertThrowsError(try ScopedElectronicFixture.decode(BusinessScopedElectronicDocument.self,ScopedElectronicFixture.row(["updatedAt":"invalid"])))
    }
    func testEmptyAndCappedPagesPreservePaginationWithoutInventingRows() throws {
        let empty=try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentsResponse.self,ScopedElectronicFixture.page([]))
        XCTAssertTrue(empty.matches(organizationId:"org1",branchId:"br1",activityId:"act1",saleId:nil,limit:250))
        let capped=try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentsResponse.self,ScopedElectronicFixture.page(total:2,hasMore:true))
        XCTAssertTrue(capped.matches(organizationId:"org1",branchId:"br1",activityId:"act1",saleId:nil,limit:1))
        XCTAssertFalse(capped.matches(organizationId:"org1",branchId:"br1",activityId:"act1",saleId:nil,limit:250))
    }
    func testDuplicateRowsMissingCountsAndDishonestPaginationAreRejected() {
        for json in [ScopedElectronicFixture.page([ScopedElectronicFixture.row(),ScopedElectronicFixture.row()]),ScopedElectronicFixture.page(total:0),
            ScopedElectronicFixture.page(total:2),["documents":[]],["items":[],"total":0,"hasMore":false]] {
            XCTAssertThrowsError(try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentsResponse.self,json))
        }
    }
    func testForeignOrganizationBranchActivityOrSaleDoesNotMatchRequest() throws {
        for key in ["organizationId","branchId","activityId","saleId"] {
            let page=try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentsResponse.self,ScopedElectronicFixture.page([ScopedElectronicFixture.row([key:"other"])]))
            XCTAssertFalse(page.matches(organizationId:"org1",branchId:"br1",activityId:"act1",saleId:"sale1",limit:250))
        }
    }
    func testDetailRequiresEveryFieldAndAgreementWithItsSummary() {
        let original=ScopedElectronicFixture.detail()["document"] as! [String:Any]
        for key in original.keys {
            var d=original;d.removeValue(forKey:key)
            XCTAssertThrowsError(try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentDetail.self,["document":d]),key)
        }
        for key in ["id","organizationId","branchId","activityId","saleId","status","total","issueDate"] {
            var d=original;d[key]="other"
            XCTAssertThrowsError(try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentDetail.self,["document":d]),key)
        }
    }
    func testDetailRejectsArtifactsDeliveryTimelineAndUnexpectedActions() {
        for (key,value) in [("artifacts",["ride":"private"] as Any),("email",["recipient":"private"]),
            ("timeline",["private"]),("availableActions",["issue"]),("warnings",["private"])] {
            var d=ScopedElectronicFixture.detail()["document"] as! [String:Any];d[key]=value
            XCTAssertThrowsError(try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentDetail.self,["document":d]),key)
        }
    }
    func testDetailSriStateMustMatchSummaryWithoutRetryAuthority() {
        for (key,value) in [("authorizationStatus","authorized" as Any),("environment","production"),("accessKey","wrong"),("retryCount",1),("lastCheckedAt","invalid")] {
            var d=ScopedElectronicFixture.detail()["document"] as! [String:Any];var sri=d["sri"] as! [String:Any];sri[key]=value;d["sri"]=sri
            XCTAssertThrowsError(try ScopedElectronicFixture.decode(BusinessScopedElectronicDocumentDetail.self,["document":d]),key)
        }
    }
}
