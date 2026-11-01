import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessElectronicDetailAccessDenialTests: XCTestCase {
    private let forbidden = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let unauthorized = APIError.server(statusCode: 401, code: nil, message: "Unauthorized", requestId: nil)
    private let offline = APIError.transport("Offline")
    private var denials: [APIError] { [forbidden, unauthorized, .missingAccessToken] }
    private enum Action: CaseIterable { case email, reception, authorize, regenerate }
    private enum Download: CaseIterable { case previewRide, shareRide, previewXml, shareXml, signedXml }

    private func model(_ p: ElectronicDetailAccessRepository, initial: BusinessElectronicDocumentDetail? = nil, permissions: Set<String> = ["*"], onMutation: (() async -> Void)? = nil, onDenied: @escaping (APIError) -> Void = { _ in }) throws -> BusinessElectronicDocumentDetailViewModel {
        let prepared: BusinessElectronicDocumentDetail
        if let initial { prepared = initial } else { prepared = try ElectronicDetailAccessFixture.detail() }
        return BusinessElectronicDocumentDetailViewModel(organizationId: "org_test", documentId: "document_test", effectivePermissions: permissions, documentsRepository: p, initialDetail: prepared, onDocumentMutated: onMutation, onAccessDenied: onDenied)
    }
    private func action(_ a: Action, _ value: BusinessElectronicDocumentDetailViewModel) async {
        switch a {
        case .email: await value.resendEmail()
        case .reception: await value.retryReception()
        case .authorize: await value.retryAuthorization()
        case .regenerate: await value.regenerateRide()
        }
    }
    private func download(_ a: Download, _ value: BusinessElectronicDocumentDetailViewModel) async {
        switch a {
        case .previewRide: await value.previewRide()
        case .shareRide: await value.shareRide()
        case .previewXml: await value.previewXml()
        case .shareXml: await value.shareXml()
        case .signedXml: await value.previewXml(authorizedOnly: false)
        }
    }
    private func concealment(_ value: BusinessElectronicDocumentDetailViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(value.isAccessDenied, file: file, line: line)
        XCTAssertNil(value.detail, file: file, line: line)
        XCTAssertTrue(value.timeline.isEmpty, file: file, line: line)
        XCTAssertNil(value.lastArtifact, file: file, line: line)
        XCTAssertNil(value.lastDownloadedFile, file: file, line: line)
        XCTAssertNil(value.lastPreparedFileSummary, file: file, line: line)
        XCTAssertNil(value.previewFile, file: file, line: line)
        XCTAssertNil(value.shareFile, file: file, line: line)
        XCTAssertNil(value.resolvedCustomer, file: file, line: line)
        XCTAssertNil(value.customerResolveMessage, file: file, line: line)
        XCTAssertEqual(value.recipientOverride, "", file: file, line: line)
        XCTAssertEqual(value.emailReason, "", file: file, line: line)
        XCTAssertEqual(value.retryReason, "", file: file, line: line)
        XCTAssertEqual(value.rideRegenerationReason, "", file: file, line: line)
        XCTAssertNil(value.infoMessage, file: file, line: line)
        XCTAssertFalse(value.canDownloadRide, file: file, line: line)
        XCTAssertFalse(value.canDownloadXml, file: file, line: line)
        XCTAssertFalse(value.canDownloadSignedXml, file: file, line: line)
        XCTAssertFalse(value.canSendEmail, file: file, line: line)
        XCTAssertFalse(value.canViewTimeline, file: file, line: line)
        XCTAssertFalse(value.hasOperationalActions, file: file, line: line)
        XCTAssertNil(value.operationalMessage, file: file, line: line)
        XCTAssertTrue(value.operationalSummaryRows.isEmpty, file: file, line: line)
    }

    func testDetailDenialsConcealPreparedFilesCustomerAndDrafts() async throws {
        for error in denials {
            let p = try ElectronicDetailAccessRepository(); var callbacks = 0
            let value = try model(p, onDenied: { _ in callbacks += 1 })
            await value.previewRide(); await value.shareXml()
            await value.resolveCustomer(using: ElectronicDetailAccessCustomers())
            XCTAssertNotNil(value.previewFile); XCTAssertNotNil(value.shareFile); XCTAssertNotNil(value.resolvedCustomer)
            value.recipientOverride = "Otro destinatario"
            p.detailFailure = error
            await value.load()
            concealment(value); XCTAssertEqual(callbacks, 1); XCTAssertFalse(value.isLoading)
        }
    }

    func testTimelineDenialsConcealEntireDocument() async throws {
        for error in denials {
            let p = try ElectronicDetailAccessRepository(); let value = try model(p)
            p.timelineFailure = error
            await value.loadTimeline()
            concealment(value); XCTAssertEqual(p.timelineCalls, 1); XCTAssertFalse(value.isLoadingTimeline)
        }
    }

    func testEveryDownloadDenialConcealsDocument() async throws {
        for operation in Download.allCases { for error in denials {
            let p = try ElectronicDetailAccessRepository(); let value = try model(p)
            p.fileFailure = error; await download(operation, value)
            concealment(value); XCTAssertEqual(p.fileCalls, 1); XCTAssertFalse(value.isPerformingAction)
        } }
    }

    func testEveryMutationDenialConcealsDocument() async throws {
        for operation in Action.allCases { for error in denials {
            let p = try ElectronicDetailAccessRepository(); let value = try model(p)
            p.commandFailure = error; await action(operation, value)
            concealment(value); XCTAssertEqual(p.commandCalls, 1); XCTAssertFalse(value.isPerformingAction)
        } }
    }

    func testMissingLocalPermissionHidesInitialDetailBeforeAppear() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try model(p, permissions: [])
        concealment(value); await value.load(); concealment(value)
        XCTAssertEqual(p.detailCalls, 0)
    }

    func testInitialDetailMustMatchDocumentAndOrganization() throws {
        for detail in [try ElectronicDetailAccessFixture.detail(id: "other"), try ElectronicDetailAccessFixture.detail(org: "other")] {
            let value = try model(try ElectronicDetailAccessRepository(), initial: detail)
            XCTAssertNil(value.detail); XCTAssertTrue(value.timeline.isEmpty)
        }
    }

    func testDeniedActionsTimelineAndCustomerCannotRestoreFromCachedPermissions() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try model(p); let c = ElectronicDetailAccessCustomers()
        value.recordAccessFailure(forbidden)
        for a in Action.allCases { await action(a, value) }
        for d in Download.allCases { await download(d, value) }
        await value.loadTimeline(); await value.resolveCustomer(using: c)
        concealment(value)
        XCTAssertEqual([p.commandCalls, p.fileCalls, p.timelineCalls, p.detailCalls, c.calls], [0, 0, 0, 0, 0])
    }

    func testFreshDetailReadRecoversWithoutOldFilesCustomerOrDrafts() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try model(p)
        await value.previewRide(); value.recordAccessFailure(forbidden)
        p.detail = try ElectronicDetailAccessFixture.detail(total: "42.00")
        await value.load()
        XCTAssertFalse(value.isAccessDenied); XCTAssertEqual(value.detail?.total, "42.00")
        XCTAssertEqual(p.detailCalls, 1); XCTAssertNil(value.previewFile); XCTAssertNil(value.lastDownloadedFile)
        XCTAssertNil(value.resolvedCustomer); XCTAssertEqual(value.emailReason, ""); XCTAssertEqual(value.recipientOverride, "")
    }

    func testWrongDocumentOrOrganizationCannotRecover() async throws {
        for detail in [try ElectronicDetailAccessFixture.detail(id: "other"), try ElectronicDetailAccessFixture.detail(org: "other")] {
            let p = try ElectronicDetailAccessRepository(); let value = try model(p)
            value.recordAccessFailure(forbidden); p.detail = detail; await value.load(); concealment(value)
        }
    }

    func testFailedRecoveryKeepsSensitiveDataHidden() async throws {
        for error in denials + [offline, APIError.server(statusCode: 422, code: nil, message: "Validation", requestId: nil)] {
            let p = try ElectronicDetailAccessRepository(); let value = try model(p)
            value.recordAccessFailure(forbidden); p.detailFailure = error; await value.load(); concealment(value)
        }
    }

    func testLateDetailSuccessAndFailureCannotUndoDenial() async throws {
        for success in [true, false] {
            let p = try ElectronicDetailAccessRepository(); let value = try model(p)
            let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
            p.detailHandler = { try await held.value() }; let task = Task { await value.load() }
            await fulfillment(of: [held.entered], timeout: 3); value.recordAccessFailure(forbidden)
            if success { held.resolve(.init(document: p.detail)) } else { held.fail(offline) }
            await task.value; concealment(value)
            XCTAssertEqual(value.errorMessage, BusinessReadAccessState.restrictedMessage)
        }
    }

    func testLateTimelineCannotReplaceRecoveredDetailOrError() async throws {
        for success in [true, false] {
            let p = try ElectronicDetailAccessRepository(); let value = try model(p)
            let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentTimelineResponse>()
            p.timelineHandler = { try await held.value() }; let task = Task { await value.loadTimeline() }
            await fulfillment(of: [held.entered], timeout: 3); value.recordAccessFailure(forbidden); await value.load()
            if success { held.resolve(.init(documentId: "document_test", events: [.init(id: "old", type: "old")])) } else { held.fail(forbidden) }
            await task.value
            XCTAssertFalse(value.isAccessDenied); XCTAssertFalse(value.timeline.contains { $0.id == "old" }); XCTAssertNil(value.errorMessage)
        }
    }

    func testLateDownloadsCannotReopenSheetsAfterRecovery() async throws {
        for d in Download.allCases {
            let p = try ElectronicDetailAccessRepository(); let value = try model(p)
            let held = ElectronicDetailAccessHeld<BusinessDocumentDownloadedFile>()
            p.fileHandler = { try await held.value() }; let task = Task { await self.download(d, value) }
            await fulfillment(of: [held.entered], timeout: 3); value.recordAccessFailure(forbidden); await value.load()
            held.resolve(ElectronicDetailAccessFixture.file()); await task.value
            XCTAssertFalse(value.isAccessDenied); XCTAssertNil(value.previewFile); XCTAssertNil(value.shareFile)
            XCTAssertNil(value.lastDownloadedFile); XCTAssertNil(value.infoMessage); XCTAssertFalse(value.isPerformingAction)
        }
    }

    func testLateDownloadFailuresCannotRevokeRecoveredAccess() async throws {
        for d in Download.allCases {
            let p = try ElectronicDetailAccessRepository(); let value = try model(p)
            let held = ElectronicDetailAccessHeld<BusinessDocumentDownloadedFile>()
            p.fileHandler = { try await held.value() }; let task = Task { await self.download(d, value) }
            await fulfillment(of: [held.entered], timeout: 3); value.recordAccessFailure(forbidden); await value.load()
            held.fail(forbidden); await task.value
            XCTAssertFalse(value.isAccessDenied); XCTAssertNil(value.errorMessage)
        }
    }

    func testLateMutationsCannotRefreshOrNotifyAfterRecovery() async throws {
        for a in Action.allCases {
            let p = try ElectronicDetailAccessRepository(); var callbacks = 0
            let value = try model(p, onMutation: { callbacks += 1 })
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await self.action(a, value) }
            await fulfillment(of: [held.entered], timeout: 3); value.recordAccessFailure(forbidden); await value.load()
            held.resolve(()); await task.value
            XCTAssertFalse(value.isAccessDenied); XCTAssertNil(value.infoMessage)
            XCTAssertEqual([p.detailCalls, p.timelineCalls, callbacks], [1, 0, 0]); XCTAssertFalse(value.isPerformingAction)
        }
    }

    func testLateMutationDenialsCannotInvalidateRecoveredDocument() async throws {
        for a in Action.allCases {
            let p = try ElectronicDetailAccessRepository(); let value = try model(p)
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await self.action(a, value) }
            await fulfillment(of: [held.entered], timeout: 3); value.recordAccessFailure(forbidden); await value.load()
            held.fail(forbidden); await task.value
            XCTAssertFalse(value.isAccessDenied); XCTAssertNil(value.errorMessage); XCTAssertEqual(p.detailCalls, 1)
        }
    }

    func testOneMutationAtATimeAlsoBlocksDownloads() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try model(p)
        let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
        let task = Task { await value.resendEmail() }; await fulfillment(of: [held.entered], timeout: 3)
        for a in Action.allCases { await action(a, value) }; for d in Download.allCases { await download(d, value) }
        XCTAssertEqual([p.commandCalls, p.fileCalls], [1, 0]); held.resolve(()); await task.value
        XCTAssertFalse(value.isPerformingAction)
    }

    func testDetailReadIsSingleFlightAndBlocksNewCommands() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try model(p)
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        p.detailHandler = { try await held.value() }; let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3); await value.load(); await value.loadTimeline(); await value.resendEmail(); await value.previewRide()
        XCTAssertEqual([p.detailCalls, p.timelineCalls, p.commandCalls, p.fileCalls], [1, 0, 0, 0])
        held.resolve(.init(document: p.detail)); await task.value
    }

    func testTimelineReadIsSingleFlightAndBlocksNewCommands() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try model(p)
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentTimelineResponse>()
        p.timelineHandler = { try await held.value() }; let task = Task { await value.loadTimeline() }
        await fulfillment(of: [held.entered], timeout: 3); await value.loadTimeline(); await value.resendEmail(); await value.previewRide()
        XCTAssertEqual([p.timelineCalls, p.commandCalls, p.fileCalls], [1, 0, 0])
        held.resolve(.init(documentId: "document_test", events: [])); await task.value
    }

    func testMutationArgumentsAndIdempotencyArePreserved() async throws {
        for a in Action.allCases {
            let p = try ElectronicDetailAccessRepository(); let value = try model(p)
            value.recipientOverride = "  destino de prueba  "; value.emailReason = "Motivo correo"; value.retryReason = "Motivo reintento"; value.rideRegenerationReason = "Motivo RIDE"
            await action(a, value)
            XCTAssertEqual(p.lastOrganization, "org_test"); XCTAssertEqual(p.lastDocument, "document_test")
            let prefix: String
            switch a {
            case .email: prefix = "document-resend-email-"; XCTAssertEqual(p.emailRequest?.recipientOverride, "destino de prueba"); XCTAssertEqual(p.emailRequest?.reason, "Motivo correo"); XCTAssertEqual(p.emailRequest?.allowResend, true)
            case .reception: prefix = "document-retry-reception-"; XCTAssertEqual(p.lastReason, "Motivo reintento"); XCTAssertEqual(p.lastFlag, true)
            case .authorize:
                prefix = "document-retry-authorization-"
                XCTAssertEqual(p.lastReason, "Motivo reintento")
            case .regenerate: prefix = "document-regenerate-ride-"; XCTAssertEqual(p.lastReason, "Motivo RIDE"); XCTAssertEqual(p.lastFlag, true)
            }
            XCTAssertTrue(p.lastKey?.rawValue.hasPrefix(prefix) == true)
        }
    }

    func testReadPermissionDoesNotGrantDocumentCommands() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try model(p, permissions: ["documents.electronic_invoice.view"])
        for a in Action.allCases { await action(a, value) }; for d in Download.allCases { await download(d, value) }
        XCTAssertEqual([p.commandCalls, p.fileCalls], [0, 0]); XCTAssertNotNil(value.detail)
    }

    func testBackendAvailabilityStillRequiredForFileActions() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try model(p, initial: try ElectronicDetailAccessFixture.detail(actions: false))
        XCTAssertFalse(value.canDownloadRide); XCTAssertFalse(value.canDownloadXml); XCTAssertFalse(value.canSendEmail)
        for d in Download.allCases { await download(d, value) }; XCTAssertEqual(p.fileCalls, 0)
    }

    func testAuthorizedFilePreparationPreservesPreviewShareAndXmlSelection() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try model(p)
        await value.downloadRide(); XCTAssertEqual(value.previewFile?.kind, .ride)
        await value.shareXml(); XCTAssertEqual(value.shareFile?.kind, .authorizedXml); XCTAssertEqual(p.lastAuthorizedOnly, true)
        await value.downloadXml(authorizedOnly: false); XCTAssertEqual(value.previewFile?.kind, .signedXml); XCTAssertEqual(p.lastAuthorizedOnly, false)
        XCTAssertNotNil(value.lastPreparedFileSummary); XCTAssertFalse(value.isPerformingAction)
    }

    func testSuccessfulMutationsRefreshDetailTimelineAndNotifyOnce() async throws {
        for a in Action.allCases {
            let p = try ElectronicDetailAccessRepository(); var callbacks = 0; let value = try model(p, onMutation: { callbacks += 1 })
            await action(a, value)
            XCTAssertEqual([p.commandCalls, p.detailCalls, p.timelineCalls, callbacks], [1, 1, 1, 1])
            XCTAssertNotNil(value.detail); XCTAssertFalse(value.isPerformingAction)
        }
    }

    func testPostMutationDetailDenialStopsTimelineAndParentNotification() async throws {
        for a in Action.allCases {
            let p = try ElectronicDetailAccessRepository(); var callbacks = 0; let value = try model(p, onMutation: { callbacks += 1 })
            p.detailFailure = forbidden; await action(a, value)
            concealment(value); XCTAssertEqual([p.timelineCalls, callbacks], [0, 0])
        }
    }

    func testPostMutationTimelineDenialStopsParentNotification() async throws {
        for a in Action.allCases {
            let p = try ElectronicDetailAccessRepository(); var callbacks = 0; let value = try model(p, onMutation: { callbacks += 1 })
            p.timelineFailure = forbidden; await action(a, value)
            concealment(value); XCTAssertEqual(callbacks, 0)
        }
    }

    func testMutationResponseForOtherDocumentCannotRefreshOrNotify() async throws {
        for a in Action.allCases {
            let p = try ElectronicDetailAccessRepository(); var callbacks = 0; let value = try model(p, onMutation: { callbacks += 1 })
            p.responseDocument = "other"; await action(a, value)
            XCTAssertEqual([p.detailCalls, p.timelineCalls, callbacks], [0, 0, 0]); XCTAssertNil(value.infoMessage)
        }
    }

    func testTransientMutationFailureKeepsAuthorizedDocumentAndDrafts() async throws {
        for a in Action.allCases {
            let p = try ElectronicDetailAccessRepository(); let value = try model(p)
            value.recipientOverride = "Destino"; p.commandFailure = offline; await action(a, value)
            XCTAssertFalse(value.isAccessDenied); XCTAssertNotNil(value.detail); XCTAssertEqual(value.recipientOverride, "Destino")
            XCTAssertNotNil(value.errorMessage); XCTAssertFalse(value.isPerformingAction)
        }
    }

    func testWrongTimelineDocumentCannotReplaceCurrentEvents() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try model(p); let before = value.timeline
        p.timelineDocument = "other"; await value.loadTimeline()
        XCTAssertEqual(value.timeline, before); XCTAssertNotNil(value.errorMessage)
    }

    func testNonDenialDoesNotInvalidateGenerationOrCachedDetail() throws {
        let value = try model(try ElectronicDetailAccessRepository()); let generation = value.accessGeneration
        XCTAssertFalse(value.recordAccessFailure(offline)); XCTAssertEqual(value.accessGeneration, generation); XCTAssertNotNil(value.detail)
    }

    func testCustomerLookupRequiresMatchingCustomer() async throws {
        let identifications: [String?] = ["test_identification", nil]
        for identification in identifications {
            let p = try ElectronicDetailAccessRepository(); let c = ElectronicDetailAccessCustomers()
            let value = try model(p, initial: try ElectronicDetailAccessFixture.detail(identification: identification))
            XCTAssertEqual(value.detail?.customerIdentification, identification)
            c.customers = [.init(id: "other", displayName: "Persona distinta", identificationType: .cedula, identificationNumber: "")]
            await value.resolveCustomer(using: c); XCTAssertNil(value.resolvedCustomer); XCTAssertNotNil(value.customerResolveMessage)
            c.customers = [ElectronicDetailAccessFixture.customer]; await value.resolveCustomer(using: c)
            XCTAssertEqual(value.resolvedCustomer?.id, "customer_test"); XCTAssertEqual(c.lastLimit, 5); XCTAssertEqual(c.lastOrganization, "org_test")
        }
    }

    func testCustomerLookupDenialsPropagateAndConcealDetail() async throws {
        for error in denials {
            let p = try ElectronicDetailAccessRepository(); let c = ElectronicDetailAccessCustomers(); var callbacks = 0
            let value = try model(p, onDenied: { _ in callbacks += 1 }); c.failure = error; await value.resolveCustomer(using: c)
            concealment(value); XCTAssertEqual(callbacks, 1); XCTAssertFalse(value.isResolvingCustomer)
        }
    }

    func testLateCustomerSuccessCannotRestoreAfterDenial() async throws {
        let p = try ElectronicDetailAccessRepository(); let c = ElectronicDetailAccessCustomers(); let value = try model(p)
        let held = ElectronicDetailAccessHeld<CustomersSearchResponse>(); c.handler = { try await held.value() }
        let task = Task { await value.resolveCustomer(using: c) }; await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden); held.resolve(.init(customers: [ElectronicDetailAccessFixture.customer])); await task.value; concealment(value)
    }

    func testLateCustomerDenialCannotInvalidateRecoveredDocument() async throws {
        let p = try ElectronicDetailAccessRepository(); let c = ElectronicDetailAccessCustomers(); let value = try model(p)
        let held = ElectronicDetailAccessHeld<CustomersSearchResponse>(); c.handler = { try await held.value() }
        let task = Task { await value.resolveCustomer(using: c) }; await fulfillment(of: [held.entered], timeout: 3)
        value.recordAccessFailure(forbidden); await value.load(); held.fail(forbidden); await task.value
        XCTAssertFalse(value.isAccessDenied); XCTAssertNil(value.errorMessage); XCTAssertNil(value.resolvedCustomer)
    }

    func testCustomerLookupIsSingleFlightAndDiscardsChangedDetail() async throws {
        let p = try ElectronicDetailAccessRepository(); let c = ElectronicDetailAccessCustomers(); let value = try model(p)
        let held = ElectronicDetailAccessHeld<CustomersSearchResponse>(); c.handler = { try await held.value() }
        let task = Task { await value.resolveCustomer(using: c) }; await fulfillment(of: [held.entered], timeout: 3)
        await value.resolveCustomer(using: c); XCTAssertEqual(c.calls, 1)
        p.detail = try ElectronicDetailAccessFixture.detail(total: "42.00"); await value.load()
        held.resolve(.init(customers: [ElectronicDetailAccessFixture.customer])); await task.value
        XCTAssertNil(value.resolvedCustomer); XCTAssertEqual(value.detail?.total, "42.00")
    }

    func testVaultFactoryRejectsUnlistedAndDeniedDocuments() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = vault(p)
        XCTAssertNil(value.makeDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        await value.load(); XCTAssertNotNil(value.makeDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        value.recordAccessFailure(forbidden); XCTAssertNil(value.makeDetailViewModel(for: ElectronicDetailAccessFixture.document()))
    }

    func testChildDenialConcealsVaultAndInvalidatesNavigation() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = vault(p); await value.load()
        let generation = value.accessGeneration; let child = try XCTUnwrap(value.makeDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        p.detailFailure = forbidden; await child.load()
        XCTAssertTrue(value.isAccessDenied); XCTAssertTrue(value.documents.isEmpty); XCTAssertFalse(value.canPresentResult(from: generation))
    }

    func testOldVaultChildCannotInvalidateRecoveredParent() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = vault(p); await value.load()
        let child = try XCTUnwrap(value.makeDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        value.recordAccessFailure(forbidden); await value.load(); child.recordAccessFailure(forbidden)
        XCTAssertFalse(value.isAccessDenied); XCTAssertFalse(value.documents.isEmpty)
    }

    func testChildDenialPropagatesThroughSaleDocumentsToOrigin() async throws {
        let p = try ElectronicDetailAccessRepository(); var callbacks = 0
        let value = saleDocuments(p, onDenied: { _ in callbacks += 1 }); await value.load()
        let child = try XCTUnwrap(value.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        p.detailFailure = forbidden; await child.load()
        XCTAssertTrue(value.isAccessDenied); XCTAssertNil(value.sale); XCTAssertTrue(value.documents.isEmpty); XCTAssertEqual(callbacks, 1)
    }

    func testOldSaleDocumentsChildCannotInvalidateRecoveredParent() async throws {
        let p = try ElectronicDetailAccessRepository(); var callbacks = 0
        let value = saleDocuments(p, onDenied: { _ in callbacks += 1 }); await value.load()
        let child = try XCTUnwrap(value.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        value.recordAccessFailure(forbidden); await value.load(); child.recordAccessFailure(forbidden)
        XCTAssertFalse(value.isAccessDenied); XCTAssertNotNil(value.sale); XCTAssertEqual(callbacks, 1)
    }

    func testOldVaultMutationCannotRefreshRecoveredParent() async throws {
        let p = try ElectronicDetailAccessRepository(); let parent = vault(p); await parent.load()
        let child = try XCTUnwrap(parent.makeDetailViewModel(for: ElectronicDetailAccessFixture.document())); await child.load()
        parent.recordAccessFailure(forbidden); await parent.load(); let calls = p.listCalls
        await child.retryAuthorization(); XCTAssertEqual(p.listCalls, calls)
    }

    private func nativeDetail(_ p: ElectronicDetailAccessRepository,
                              context: @escaping () -> Bool = { true },
                              onMutation: (() async -> Void)? = nil,
                              onDenied: @escaping (APIError) -> Void = { _ in }) throws -> BusinessElectronicDocumentDetailViewModel {
        BusinessElectronicDocumentDetailViewModel(organizationId: "org_test", documentId: "document_test",
            effectivePermissions: ["*"], documentsRepository: p, initialDetail: p.detail,
            isContextCurrent: context, onDocumentMutated: onMutation, onAccessDenied: onDenied).makeNativeElectronicDetailModel()
    }

    private func nativeDetailHidden(_ value: BusinessElectronicDocumentDetailViewModel,
                                    file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(value.hasAuthorizedRead, file: file, line: line)
        XCTAssertNil(value.detail, file: file, line: line)
        XCTAssertTrue(value.timeline.isEmpty, file: file, line: line)
        XCTAssertNil(value.previewFile, file: file, line: line)
        XCTAssertNil(value.shareFile, file: file, line: line)
        XCTAssertNil(value.lastDownloadedFile, file: file, line: line)
        XCTAssertNil(value.lastArtifact, file: file, line: line)
        XCTAssertNil(value.customerForNavigation, file: file, line: line)
        XCTAssertNil(value.resolvedCustomer, file: file, line: line)
        XCTAssertFalse(value.canSendEmail, file: file, line: line)
        XCTAssertFalse(value.canDownloadRide, file: file, line: line)
        XCTAssertFalse(value.hasOperationalActions, file: file, line: line)
    }

    func testNativeDetailCopyRequiresItsOwnReadAndDropsSeedFilesAndDraft() async throws {
        let p = try ElectronicDetailAccessRepository(); let seed = try model(p)
        await seed.previewRide(); seed.recipientOverride = "seed recipient"
        let value = seed.makeNativeElectronicDetailModel(); nativeDetailHidden(value)
        XCTAssertEqual(value.recipientOverride, ""); XCTAssertEqual(p.detailCalls, 0)
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(p.detailCalls, 1)
        XCTAssertNil(value.previewFile); XCTAssertNotNil(seed.previewFile)
    }

    func testNativeDetailCannotDispatchAnyActionBeforeOwnRead() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p)
        for operation in Action.allCases { await action(operation, value) }
        for operation in Download.allCases { await download(operation, value) }
        await value.loadTimeline()
        XCTAssertEqual([p.commandCalls, p.fileCalls, p.timelineCalls], [0, 0, 0]); nativeDetailHidden(value)
    }

    func testNativeDetailSuspendedReadKeepsPhysicalSlotUntilSettlement() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p)
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        p.detailHandler = { try await held.value() }; let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3)
        value.suspend(); value.resume(); await value.load()
        XCTAssertTrue(value.isLoading); XCTAssertEqual(p.detailCalls, 1)
        held.resolve(.init(document: p.detail)); await task.value
        nativeDetailHidden(value); XCTAssertFalse(value.isLoading)
        p.detailHandler = nil; await value.load(); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(p.detailCalls, 2)
    }

    func testNativeDetailPermanentRetirementCannotBeResumed() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
        value.invalidateContext(); value.resume(); await value.load(); await value.retryAuthorization()
        nativeDetailHidden(value); XCTAssertEqual([p.detailCalls, p.commandCalls], [1, 0])
        XCTAssertFalse(value.nativeContextIsCurrent)
    }

    func testNativeDetailParentLossDiscardsLateRead() async throws {
        let p = try ElectronicDetailAccessRepository(); var current = true
        let value = try nativeDetail(p, context: { current })
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        p.detailHandler = { try await held.value() }; let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3); current = false
        held.resolve(.init(document: p.detail)); await task.value; nativeDetailHidden(value)
        XCTAssertNil(value.errorMessage)
    }

    func testNativeDetailRetiredReadDenialCannotNotifyParent() async throws {
        let p = try ElectronicDetailAccessRepository(); var callbacks = 0
        let value = try nativeDetail(p, onDenied: { _ in callbacks += 1 })
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        p.detailHandler = { try await held.value() }; let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3); value.invalidateContext()
        held.fail(forbidden); await task.value
        nativeDetailHidden(value); XCTAssertEqual(callbacks, 0); XCTAssertFalse(value.isAccessDenied)
    }

    func testNativeDetailCancelledReadNeverPublishes() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p)
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        p.detailHandler = { try await held.value() }; let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 3); task.cancel()
        held.resolve(.init(document: p.detail)); await task.value; nativeDetailHidden(value)
        XCTAssertNil(value.errorMessage); XCTAssertFalse(value.isLoading)
    }

    func testNativeDetailForeignIdentityCannotAuthorize() async throws {
        for response in [try ElectronicDetailAccessFixture.detail(id: "other_document"),
                         try ElectronicDetailAccessFixture.detail(org: "other_org")] {
            let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p)
            p.detail = response; await value.load(); nativeDetailHidden(value)
            XCTAssertNotNil(value.errorMessage); XCTAssertEqual(p.detailCalls, 1)
        }
        for identifier in ["", " document_test ", "document\n"] {
            let p = try ElectronicDetailAccessRepository()
            let value = BusinessElectronicDocumentDetailViewModel(organizationId: "org_test", documentId: identifier,
                effectivePermissions: ["*"], documentsRepository: p).makeNativeElectronicDetailModel()
            await value.load(); nativeDetailHidden(value); XCTAssertEqual(p.detailCalls, 0)
        }
    }

    func testNativeDetailFailedRefreshRemovesOldReadAndPreparedFiles() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
        await value.previewRide(); await value.shareXml(); XCTAssertNotNil(value.shareFile)
        p.detailFailure = offline; await value.load(); nativeDetailHidden(value)
        XCTAssertNotNil(value.errorMessage); XCTAssertFalse(value.isAccessDenied)
    }

    func testNativeDetailDenialRecoversOnlyThroughFreshOwnRead() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
        p.detailFailure = forbidden; await value.load(); concealment(value)
        p.detailFailure = nil; await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertNil(value.previewFile); XCTAssertNil(value.customerForNavigation); XCTAssertEqual(value.recipientOverride, "")
    }

    func testNativeDetailTimelineRetainsPhysicalSlotAcrossSuspend() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentTimelineResponse>()
        p.timelineHandler = { try await held.value() }; let task = Task { await value.loadTimeline() }
        await fulfillment(of: [held.entered], timeout: 3); value.suspend(); value.resume(); await value.load()
        XCTAssertTrue(value.isLoadingTimeline); XCTAssertEqual(p.detailCalls, 1)
        held.resolve(.init(documentId: "document_test", events: [.init(id: "late", type: "late")]))
        await task.value; nativeDetailHidden(value); XCTAssertFalse(value.isLoadingTimeline)
    }

    func testNativeDetailCancelledTimelineCannotPublish() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentTimelineResponse>()
        p.timelineHandler = { try await held.value() }; let task = Task { await value.loadTimeline() }
        await fulfillment(of: [held.entered], timeout: 3); task.cancel()
        held.resolve(.init(documentId: "document_test", events: [.init(id: "late", type: "late")]))
        await task.value; nativeDetailHidden(value)
    }

    func testNativeDetailTimelineParentLossDenialDoesNotPropagate() async throws {
        let p = try ElectronicDetailAccessRepository(); var current = true; var denials = 0
        let value = try nativeDetail(p, context: { current }, onDenied: { _ in denials += 1 }); await value.load()
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentTimelineResponse>()
        p.timelineHandler = { try await held.value() }; let task = Task { await value.loadTimeline() }
        await fulfillment(of: [held.entered], timeout: 3); current = false
        held.fail(forbidden); await task.value; nativeDetailHidden(value); XCTAssertEqual(denials, 0)
    }

    func testNativeDetailEveryLateFileIsHiddenAfterSuspend() async throws {
        for operation in Download.allCases {
            let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
            let held = ElectronicDetailAccessHeld<BusinessDocumentDownloadedFile>()
            p.fileHandler = { try await held.value() }; let task = Task { await self.download(operation, value) }
            await fulfillment(of: [held.entered], timeout: 3); value.suspend()
            XCTAssertTrue(value.isPerformingAction); held.resolve(ElectronicDetailAccessFixture.file()); await task.value
            nativeDetailHidden(value); XCTAssertFalse(value.isPerformingAction); XCTAssertNil(value.infoMessage)
        }
    }

    func testNativeDetailEveryCancelledFileCannotOpenPreviewOrShare() async throws {
        for operation in Download.allCases {
            let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
            let held = ElectronicDetailAccessHeld<BusinessDocumentDownloadedFile>()
            p.fileHandler = { try await held.value() }; let task = Task { await self.download(operation, value) }
            await fulfillment(of: [held.entered], timeout: 3); task.cancel()
            held.resolve(ElectronicDetailAccessFixture.file()); await task.value
            nativeDetailHidden(value); XCTAssertFalse(value.isPerformingAction)
        }
    }

    func testNativeDetailLateFileDenialCannotRevokeNewRead() async throws {
        let p = try ElectronicDetailAccessRepository(); var callbacks = 0
        let value = try nativeDetail(p, onDenied: { _ in callbacks += 1 }); await value.load()
        let held = ElectronicDetailAccessHeld<BusinessDocumentDownloadedFile>()
        p.fileHandler = { try await held.value() }; let task = Task { await value.previewRide() }
        await fulfillment(of: [held.entered], timeout: 3); value.suspend(); value.resume()
        held.fail(forbidden); await task.value; p.fileHandler = nil; await value.load()
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(callbacks, 0); XCTAssertNil(value.errorMessage)
    }

    func testNativeDetailCurrentDownloadsStillPreparePreviewAndShare() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
        await value.previewRide(); XCTAssertNotNil(value.previewFile)
        await value.shareXml(authorizedOnly: false); XCTAssertNotNil(value.shareFile)
        XCTAssertEqual(p.fileCalls, 2); XCTAssertEqual(p.lastAuthorizedOnly, false); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testNativeDetailRetirementClearsFilesAndUserDrafts() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
        await value.previewRide(); await value.shareXml(); value.recipientOverride = "private draft"
        value.emailReason = "private reason"; value.retryReason = "private retry"; value.rideRegenerationReason = "private ride"
        value.invalidateContext(); nativeDetailHidden(value)
        XCTAssertEqual([value.recipientOverride, value.emailReason, value.retryReason, value.rideRegenerationReason], ["", "", "", ""])
    }

    func testNativeDetailEveryCurrentMutationRefreshesAndNotifiesOnce() async throws {
        for operation in Action.allCases {
            let p = try ElectronicDetailAccessRepository(); var callbacks = 0
            let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
            await action(operation, value)
            XCTAssertEqual([p.commandCalls, p.detailCalls, p.timelineCalls, callbacks], [1, 2, 1, 1])
            XCTAssertTrue(value.hasAuthorizedRead); XCTAssertFalse(value.isPerformingAction)
        }
    }

    func testNativeDetailEverySuspendedMutationStopsRefreshAndNotification() async throws {
        for operation in Action.allCases {
            let p = try ElectronicDetailAccessRepository(); var callbacks = 0
            let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await self.action(operation, value) }
            await fulfillment(of: [held.entered], timeout: 3); value.suspend()
            held.resolve(()); await task.value; nativeDetailHidden(value)
            XCTAssertEqual([p.commandCalls, p.detailCalls, p.timelineCalls, callbacks], [1, 1, 0, 0])
        }
    }

    func testNativeDetailEveryCancelledMutationStopsRefreshAndNotification() async throws {
        for operation in Action.allCases {
            let p = try ElectronicDetailAccessRepository(); var callbacks = 0
            let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await self.action(operation, value) }
            await fulfillment(of: [held.entered], timeout: 3); task.cancel(); held.resolve(()); await task.value
            nativeDetailHidden(value); XCTAssertEqual([p.detailCalls, p.timelineCalls, callbacks], [1, 0, 0])
        }
    }

    func testNativeDetailMutationParentLossDenialCannotNotifyOrigin() async throws {
        let p = try ElectronicDetailAccessRepository(); var current = true; var callbacks = 0
        let value = try nativeDetail(p, context: { current }, onDenied: { _ in callbacks += 1 }); await value.load()
        let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
        let task = Task { await value.retryAuthorization() }
        await fulfillment(of: [held.entered], timeout: 3); current = false; held.fail(forbidden); await task.value
        nativeDetailHidden(value); XCTAssertEqual(callbacks, 0); XCTAssertFalse(value.isAccessDenied)
    }

    func testNativeDetailMutationRefreshCannotPublishAfterRetirement() async throws {
        let p = try ElectronicDetailAccessRepository(); var callbacks = 0
        let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        p.detailHandler = { try await held.value() }; let task = Task { await value.regenerateRide() }
        await fulfillment(of: [held.entered], timeout: 3); value.invalidateContext()
        held.resolve(.init(document: p.detail)); await task.value; nativeDetailHidden(value)
        XCTAssertEqual([p.timelineCalls, callbacks], [0, 0]); XCTAssertFalse(value.isPerformingAction)
    }

    func testNativeDetailMutationForeignRefreshCannotNotifyParent() async throws {
        let p = try ElectronicDetailAccessRepository(); var callbacks = 0
        let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
        p.detail = try ElectronicDetailAccessFixture.detail(id: "other_document"); await value.retryReception()
        nativeDetailHidden(value); XCTAssertEqual([p.commandCalls, p.detailCalls, p.timelineCalls, callbacks], [1, 2, 0, 0])
    }

    func testNativeDetailMutationTimelineRetirementStopsParentNotification() async throws {
        let p = try ElectronicDetailAccessRepository(); var callbacks = 0
        let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentTimelineResponse>()
        p.timelineHandler = { try await held.value() }; let task = Task { await value.resendEmail() }
        await fulfillment(of: [held.entered], timeout: 3); value.suspend()
        held.resolve(.init(documentId: "document_test", events: [])); await task.value
        nativeDetailHidden(value); XCTAssertEqual(callbacks, 0); XCTAssertFalse(value.isPerformingAction)
    }

    func testNativeDetailCommandSlotBlocksReadAndOtherCommandsUntilSettlement() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
        let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
        let task = Task { await value.retryReception() }; await fulfillment(of: [held.entered], timeout: 3)
        await value.load(); await value.loadTimeline(); await value.regenerateRide(); await value.previewRide()
        value.suspend(); value.resume(); await value.load()
        XCTAssertEqual([p.commandCalls, p.detailCalls, p.timelineCalls, p.fileCalls], [1, 1, 0, 0])
        XCTAssertTrue(value.isPerformingAction); held.resolve(()); await task.value
        p.commandHandler = nil; await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testNativeDetailQueuedActionFromPreviousReadCannotBegin() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
        let generation = value.nativeGeneration; await value.load()
        XCTAssertFalse(value.canBeginNativeTask(generation)); XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(p.commandCalls, 0); XCTAssertTrue(value.canBeginNativeTask(value.nativeGeneration))
    }

    func testNativeDetailCustomerLookupCannotRestoreAfterSuspend() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
        let customers = ElectronicDetailAccessCustomers(); let held = ElectronicDetailAccessHeld<CustomersSearchResponse>()
        customers.handler = { try await held.value() }; let task = Task { await value.resolveCustomer(using: customers) }
        await fulfillment(of: [held.entered], timeout: 3); value.suspend()
        held.resolve(.init(customers: [ElectronicDetailAccessFixture.customer])); await task.value
        nativeDetailHidden(value); XCTAssertFalse(value.isResolvingCustomer)
    }

    func testNativeDetailCustomerDenialAfterRetirementCannotNotifyParent() async throws {
        let p = try ElectronicDetailAccessRepository(); var callbacks = 0
        let value = try nativeDetail(p, onDenied: { _ in callbacks += 1 }); await value.load()
        let customers = ElectronicDetailAccessCustomers(); let held = ElectronicDetailAccessHeld<CustomersSearchResponse>()
        customers.handler = { try await held.value() }; let task = Task { await value.resolveCustomer(using: customers) }
        await fulfillment(of: [held.entered], timeout: 3); value.invalidateContext(); held.fail(forbidden); await task.value
        nativeDetailHidden(value); XCTAssertEqual(callbacks, 0)
    }

    func testNativeDetailVerifiedCustomerRequestKeepsPhysicalSlotAcrossReadReplacement() async throws {
        let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p); await value.load()
        let customers = ElectronicDetailAccessCustomers(); let held = ElectronicDetailAccessHeld<CustomersSearchResponse>()
        customers.handler = { try await held.value() }
        let task = Task { await value.resolveCustomerForNavigation(using: customers,
            salesRepository: ElectronicDetailAccessSales(), branchId: "branch_test") }
        await fulfillment(of: [held.entered], timeout: 3); value.suspend(); value.resume(); await value.load()
        await value.resolveCustomerForNavigation(using: customers, salesRepository: ElectronicDetailAccessSales(), branchId: "branch_test")
        XCTAssertEqual(customers.calls, 1)
        held.resolve(.init(customers: [ElectronicDetailAccessFixture.customer])); await task.value
        XCTAssertNil(value.customerForNavigation); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testNativeDetailVaultRouteExpiresOnEveryParentRead() async throws {
        let p = try ElectronicDetailAccessRepository(); let parent = vault(p); await parent.load()
        let seed = try XCTUnwrap(parent.makeDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        let value = seed.makeNativeElectronicDetailModel(); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        await parent.load(); XCTAssertFalse(value.hasAuthorizedRead); let calls = p.commandCalls
        XCTAssertFalse(value.recordAccessFailure(forbidden)); XCTAssertFalse(parent.isAccessDenied)
        await value.retryAuthorization(); nativeDetailHidden(value); XCTAssertEqual(p.commandCalls, calls)
    }

    func testNativeDetailSaleDocumentsParentDenialInvalidatesChildRead() async throws {
        let p = try ElectronicDetailAccessRepository(); let parent = saleDocuments(p, onDenied: { _ in }); await parent.load()
        let seed = try XCTUnwrap(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        let value = seed.makeNativeElectronicDetailModel(); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        parent.recordAccessFailure(forbidden); XCTAssertFalse(value.hasAuthorizedRead)
        await value.previewRide(); nativeDetailHidden(value); XCTAssertEqual(p.fileCalls, 0)
    }

    func testNativeDetailExpiredCopyCannotAffectReplacementCopy() async throws {
        let p = try ElectronicDetailAccessRepository(); var callbacks = 0
        let old = try nativeDetail(p, onDenied: { _ in callbacks += 1 })
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        p.detailHandler = { try await held.value() }; let task = Task { await old.load() }
        await fulfillment(of: [held.entered], timeout: 3); old.invalidateContext(); p.detailHandler = nil
        let current = try nativeDetail(p); await current.load(); held.fail(forbidden); await task.value
        nativeDetailHidden(old); XCTAssertTrue(current.hasAuthorizedRead); XCTAssertEqual(callbacks, 0)
    }

    func testNativeDetailPermissionsAndBackendActionsRemainRequired() async throws {
        let p = try ElectronicDetailAccessRepository(); let seed = try model(p, permissions: ["documents.electronic_invoice.view"])
        let value = seed.makeNativeElectronicDetailModel(); await value.load()
        for operation in Action.allCases { await action(operation, value) }
        XCTAssertEqual(p.commandCalls, 0); XCTAssertFalse(value.hasOperationalActions)
        let unrestricted = try nativeDetail(p); p.detail = try ElectronicDetailAccessFixture.detail(actions: false)
        await unrestricted.load(); XCTAssertTrue(unrestricted.hasAuthorizedRead); XCTAssertFalse(unrestricted.canDownloadRide)
    }

    private func detailJournal() throws -> (SaleCommandOutcomeStore, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("electronic-detail-journal-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return (SaleCommandOutcomeStore(directory: folder, namespace: "electronic-detail-tests"), folder)
    }

    private func detailJournalCycle(_ store: SaleCommandOutcomeStore, sale: String = "sale_test", org: String = "org_test") throws {
        let owner = UUID()
        let snapshot = try store.snapshot(organizationId: org, saleId: sale)
        try store.begin(organizationId: org, saleId: sale, owner: owner, command: .cancel,
            idempotencyKey: .generate(prefix: "detail-journal-test"), expectedSnapshot: snapshot)
        try store.complete(organizationId: org, saleId: sale, owner: owner)
    }

    private func detailJournalBytes(_ folder: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            result[file.lastPathComponent] = try Data(contentsOf: file)
        }
        return result
    }

    private func journalScopedDetail(sale: String? = "sale_test", summarySale: String? = "sale_test",
                                     summaryDocument: String = "document_test", summaryOrg: String = "org_test") throws -> BusinessElectronicDocumentDetail {
        var summary: [String: Any] = ["id": summaryDocument, "organizationId": summaryOrg,
            "type": "electronic_invoice", "status": "authorized"]
        if let summarySale { summary["saleId"] = summarySale }
        var object: [String: Any] = ["id": "document_test", "documentId": "document_test", "organizationId": "org_test",
            "status": "authorized", "sriStatus": "authorized", "summary": summary]
        if let sale { object["saleId"] = sale }
        return try JSONDecoder.nexoDefault.decode(BusinessElectronicDocumentDetail.self,
            from: JSONSerialization.data(withJSONObject: object))
    }

    func testJournalRepositoryWitnessAndNativeCopyUseTheSameStore() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        p.commandOutcomeStore = store; let repository: BusinessDocumentsRepository = p
        XCTAssertTrue(repository.commandOutcomeStore === store)
        let value = try nativeDetail(p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        try detailJournalCycle(store); nativeDetailHidden(value)
        XCTAssertFalse(value.canBeginNativeTask(value.nativeGeneration))
    }

    func testJournalPendingClaimImmediatelyHidesFilesTimelineAndCustomerProof() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load(); await value.previewRide(); await value.shareXml()
        await value.resolveCustomer(using: ElectronicDetailAccessCustomers())
        await value.resolveCustomerForNavigation(using: ElectronicDetailAccessCustomers(), salesRepository: ElectronicDetailAccessSales(), branchId: "branch_test")
        XCTAssertNotNil(value.previewFile); XCTAssertNotNil(value.shareFile); XCTAssertNotNil(value.customerForNavigation)
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: UUID(), command: .edit,
            idempotencyKey: .generate(prefix: "detail-pending-test"))
        let bytes = try detailJournalBytes(folder)
        nativeDetailHidden(value); XCTAssertFalse(value.canPresentResult(from: value.accessGeneration))
        XCTAssertNil(value.infoMessage); XCTAssertNil(value.lastPreparedFileSummary)
        XCTAssertEqual(try detailJournalBytes(folder), bytes)
    }

    func testJournalCompletedCycleRequiresAnotherOwnRead() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load(); let generation = value.nativeGeneration
        try detailJournalCycle(store); let bytes = try detailJournalBytes(folder)
        nativeDetailHidden(value); await value.load()
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(p.detailCalls, 2)
        XCTAssertFalse(value.canBeginNativeTask(generation)); XCTAssertEqual(try detailJournalBytes(folder), bytes)
    }

    func testJournalInitialGetCannotSpanAnEntireSuccessfulCycle() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        p.detailHandler = { try await held.value() }; let value = try nativeDetail(p)
        let task = Task { await value.load() }; await fulfillment(of: [held.entered], timeout: 2)
        try detailJournalCycle(store); held.resolve(.init(document: p.detail)); await task.value
        nativeDetailHidden(value); XCTAssertFalse(value.isAccessDenied)
        p.detailHandler = nil; await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testJournalPendingBeforeInitialGetCannotBeClearedByGetCompletion() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let owner = UUID(); try store.begin(organizationId: "org_test", saleId: "sale_test", owner: owner,
            command: .confirm, idempotencyKey: .generate(prefix: "detail-initial-test"))
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        p.detailHandler = { try await held.value() }; let value = try nativeDetail(p)
        let task = Task { await value.load() }; await fulfillment(of: [held.entered], timeout: 2)
        try store.complete(organizationId: "org_test", saleId: "sale_test", owner: owner)
        held.resolve(.init(document: p.detail)); await task.value
        nativeDetailHidden(value); XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
    }

    func testJournalInitialGetCannotPublishWhileReturnedSaleIsPending() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: UUID(), command: .cancel,
            idempotencyKey: .generate(prefix: "detail-pending-read"))
        let bytes = try detailJournalBytes(folder); let value = try nativeDetail(p); await value.load()
        nativeDetailHidden(value); XCTAssertEqual(p.detailCalls, 1)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(try detailJournalBytes(folder), bytes)
    }

    func testJournalKnownPendingSaleStopsRefreshBeforeDispatch() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load()
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: UUID(), command: .receivableCollection,
            idempotencyKey: .generate(prefix: "detail-collection-test"))
        let bytes = try detailJournalBytes(folder); await value.load(); await value.load()
        nativeDetailHidden(value); XCTAssertEqual(p.detailCalls, 1); XCTAssertEqual(try detailJournalBytes(folder), bytes)
    }

    func testJournalUnavailableDirectoryStopsInitialGet() async throws {
        let p = try ElectronicDetailAccessRepository()
        p.commandOutcomeStore = SaleCommandOutcomeStore(directory: nil, namespace: "unavailable-detail")
        let value = try nativeDetail(p); await value.load(); nativeDetailHidden(value)
        XCTAssertEqual(p.detailCalls, 0); XCTAssertNotNil(value.errorMessage); XCTAssertFalse(value.isAccessDenied)
    }

    func testJournalCorruptTargetRecordCannotBecomeAnUnblockedRead() async throws {
        let (store, folder) = try detailJournal(); try detailJournalCycle(store)
        let path = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        try Data("invalid journal record".utf8).write(to: path)
        let bytes = try detailJournalBytes(folder); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load(); nativeDetailHidden(value)
        XCTAssertEqual(try detailJournalBytes(folder), bytes); XCTAssertFalse(value.isAccessDenied)
    }

    func testJournalUnknownRecordFormatInvalidatesAnExistingRead() async throws {
        let (store, folder) = try detailJournal(); try detailJournalCycle(store)
        let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store; let value = try nativeDetail(p)
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let path = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        record["format"] = 99; try JSONSerialization.data(withJSONObject: record).write(to: path)
        let bytes = try detailJournalBytes(folder); nativeDetailHidden(value); await value.load()
        nativeDetailHidden(value); XCTAssertEqual(p.detailCalls, 1); XCTAssertEqual(try detailJournalBytes(folder), bytes)
    }

    func testJournalResponseMustIdentifyOneConsistentSaleAndDocument() async throws {
        let samples: [(name: String, sale: String?, summarySale: String?, document: String,
                       organization: String, decoderRejects: Bool)] = [
            ("empty sale", "", "", "document_test", "org_test", true),
            ("absent sale", nil, nil, "document_test", "org_test", false),
            ("absent summary sale", "sale_test", nil, "document_test", "org_test", false),
            ("control character", "sale\n_test", "sale\n_test", "document_test", "org_test", false),
            ("different sale", "sale_test", "other_sale", "document_test", "org_test", false),
            ("different document", "sale_test", "sale_test", "other_document", "org_test", false),
            ("different organization", "sale_test", "sale_test", "document_test", "other_org", false)
        ]
        for sample in samples {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
            p.commandOutcomeStore = store
            var decodeAttempted = false
            var decodedResponse: BusinessElectronicDocumentDetail?
            var decodeFailure: Error?
            p.detailHandler = {
                decodeAttempted = true
                do {
                    let document = try self.journalScopedDetail(sale: sample.sale, summarySale: sample.summarySale,
                        summaryDocument: sample.document, summaryOrg: sample.organization)
                    decodedResponse = document
                    return BusinessElectronicDocumentDetailEnvelopeResponse(document: document)
                } catch {
                    decodeFailure = error
                    throw error
                }
            }
            let value = try nativeDetail(p); await value.load()
            XCTAssertTrue(decodeAttempted, sample.name)
            if sample.decoderRejects {
                XCTAssertTrue(decodeFailure is DecodingError, sample.name)
                XCTAssertNil(decodedResponse, sample.name)
            } else {
                XCTAssertNil(decodeFailure, sample.name)
                XCTAssertNotNil(decodedResponse, sample.name)
            }
            nativeDetailHidden(value)
            XCTAssertEqual(p.detailCalls, 1, sample.name)
            XCTAssertTrue(try detailJournalBytes(folder).isEmpty, sample.name)
            XCTAssertEqual(p.commandCalls, 0, sample.name)
            XCTAssertFalse(value.isAccessDenied, sample.name)
        }

        // Surrounding whitespace is normalized by the wire decoder. The accepted
        // response must still bind to the canonical sale's journal record.
        let canonical = try journalScopedDetail(sale: " sale_test", summarySale: " sale_test")
        XCTAssertEqual(canonical.saleId, "sale_test")
        XCTAssertEqual(canonical.summary.saleId, "sale_test")
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        p.commandOutcomeStore = store; p.detail = canonical
        let value = try nativeDetail(p); await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(p.detailCalls, 1)
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: UUID(), command: .edit,
            idempotencyKey: .generate(prefix: "canonical-detail-test"))
        let bytes = try detailJournalBytes(folder)
        nativeDetailHidden(value); await value.load(); nativeDetailHidden(value)
        XCTAssertEqual(p.detailCalls, 1)
        XCTAssertEqual(p.commandCalls, 0)
        XCTAssertEqual(try detailJournalBytes(folder), bytes)
    }

    func testJournalDocumentCannotSwitchItsSaleAfterSuccessfulOwnRead() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        value.suspend(); value.resume(); p.detail = try journalScopedDetail(sale: "other_sale", summarySale: "other_sale")
        await value.load(); nativeDetailHidden(value)
        p.detail = try ElectronicDetailAccessFixture.detail(); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testJournalStoreReplacementWhileGetIsHeldRejectsResponse() async throws {
        for replaceWithNil in [false, true] {
            let (store, _) = try detailJournal(); let (other, _) = try detailJournal()
            let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
            p.detailHandler = { try await held.value() }; let value = try nativeDetail(p)
            let task = Task { await value.load() }; await fulfillment(of: [held.entered], timeout: 2)
            p.commandOutcomeStore = replaceWithNil ? nil : other
            held.resolve(.init(document: p.detail)); await task.value; nativeDetailHidden(value)
            p.detailHandler = nil; await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        }
    }

    func testJournalStoreAddedAfterReadRequiresFreshGet() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); let value = try nativeDetail(p)
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        p.commandOutcomeStore = store; nativeDetailHidden(value); await value.resendEmail()
        XCTAssertEqual(p.commandCalls, 0); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testJournalReconstructedStoreCompletionInvalidatesTheOriginalReader() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load()
        let reconstructed = SaleCommandOutcomeStore(directory: folder, namespace: "electronic-detail-tests")
        try detailJournalCycle(reconstructed); nativeDetailHidden(value)
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testJournalOtherSaleAndOrganizationDoNotInvalidateCurrentRead() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load(); let generation = value.nativeGeneration
        try detailJournalCycle(store, sale: "other_sale"); try detailJournalCycle(store, org: "other_org")
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.canBeginNativeTask(generation))
        await value.previewRide(); XCTAssertNotNil(value.previewFile)
    }

    func testJournalGetMaySpanAnUnrelatedSuccessfulCycle() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        p.detailHandler = { try await held.value() }; let value = try nativeDetail(p)
        let task = Task { await value.load() }; await fulfillment(of: [held.entered], timeout: 2)
        try detailJournalCycle(store, sale: "other_sale"); held.resolve(.init(document: p.detail)); await task.value
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(p.detailCalls, 1)
    }

    func testJournalTimelineSpanningCycleCannotPublishOrReleaseItsSlotEarly() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load()
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentTimelineResponse>(); p.timelineHandler = { try await held.value() }
        let task = Task { await value.loadTimeline() }; await fulfillment(of: [held.entered], timeout: 2)
        try detailJournalCycle(store); value.retireOutdatedJournalRead(); await value.load()
        XCTAssertTrue(value.isLoadingTimeline); XCTAssertEqual(p.detailCalls, 1)
        held.resolve(.init(documentId: "document_test", events: [.init(id: "obsolete_event", type: "read")]))
        await task.value; nativeDetailHidden(value); XCTAssertFalse(value.isLoadingTimeline)
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testJournalEveryHeldDownloadRejectsAChangedStamp() async throws {
        for operation in Download.allCases {
            let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            let value = try nativeDetail(p); await value.load()
            let held = ElectronicDetailAccessHeld<BusinessDocumentDownloadedFile>(); p.fileHandler = { try await held.value() }
            let task = Task { await download(operation, value) }; await fulfillment(of: [held.entered], timeout: 2)
            try detailJournalCycle(store); value.retireOutdatedJournalRead(); await value.load()
            XCTAssertTrue(value.isPerformingAction); XCTAssertEqual(p.detailCalls, 1)
            held.resolve(ElectronicDetailAccessFixture.file()); await task.value
            nativeDetailHidden(value); XCTAssertFalse(value.isPerformingAction); XCTAssertEqual(p.fileCalls, 1)
        }
    }

    func testJournalLateFileDenialCannotRevokeTheParentAfterCycle() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        var denials = 0; let value = try nativeDetail(p, onDenied: { _ in denials += 1 }); await value.load()
        let held = ElectronicDetailAccessHeld<BusinessDocumentDownloadedFile>(); p.fileHandler = { try await held.value() }
        let task = Task { await value.shareXml() }; await fulfillment(of: [held.entered], timeout: 2)
        try detailJournalCycle(store); held.fail(forbidden); await task.value
        nativeDetailHidden(value); XCTAssertEqual(denials, 0); XCTAssertFalse(value.isAccessDenied)
    }

    func testJournalEveryCommandIsBlockedBeforeDispatchAfterAnotherWriter() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            let value = try nativeDetail(p); await value.load(); try detailJournalCycle(store)
            let bytes = try detailJournalBytes(folder); await action(operation, value)
            nativeDetailHidden(value); XCTAssertEqual(p.commandCalls, 0); XCTAssertEqual(try detailJournalBytes(folder), bytes)
        }
    }

    func testJournalEveryHeldCommandCannotRefreshAfterForeignCompletedStamp() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            var callbacks = 0; let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await action(operation, value) }; await fulfillment(of: [held.entered], timeout: 2)
            // Inject a different completed owner; public begin correctly rejects an existing pending claim.
            try replaceElectronicJournalRecord(folder) { $0["owner"] = UUID().uuidString; $0["format"] = 2; $0["completed"] = true }
            let bytes = try detailJournalBytes(folder); value.retireOutdatedJournalRead()
            await value.load(); XCTAssertTrue(value.isPerformingAction); XCTAssertEqual(p.detailCalls, 1)
            held.resolve(()); await task.value; nativeDetailHidden(value)
            XCTAssertEqual(p.detailCalls, 1); XCTAssertEqual(p.timelineCalls, 0); XCTAssertEqual(callbacks, 0)
            XCTAssertEqual(try detailJournalBytes(folder), bytes); XCTAssertFalse(value.isPerformingAction)
        }
    }

    func testJournalHeldCommandCannotCompleteSomeOtherPendingOwner() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load()
        let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
        let task = Task { await value.retryAuthorization() }; await fulfillment(of: [held.entered], timeout: 2)
        let otherOwner = UUID()
        try replaceElectronicJournalRecord(folder) { $0["owner"] = otherOwner.uuidString }
        let bytes = try detailJournalBytes(folder); held.resolve(()); await task.value; nativeDetailHidden(value)
        XCTAssertEqual(try detailJournalBytes(folder), bytes)
        XCTAssertEqual(try store.snapshot(organizationId: "org_test", saleId: "sale_test"),
            SaleCommandOutcomeStore.Snapshot(owner: otherOwner, isPending: true))
    }

    func testJournalCustomerLookupCannotPublishAcrossCycle() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load(); let customers = ElectronicDetailAccessCustomers()
        let held = ElectronicDetailAccessHeld<CustomersSearchResponse>(); customers.handler = { try await held.value() }
        let task = Task { await value.resolveCustomer(using: customers) }; await fulfillment(of: [held.entered], timeout: 2)
        try detailJournalCycle(store); held.resolve(.init(customers: customers.customers)); await task.value
        nativeDetailHidden(value); XCTAssertFalse(value.isResolvingCustomer)
    }

    func testJournalVerifiedCustomerProofCannotCrossACompletedCycle() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load(); let customers = ElectronicDetailAccessCustomers()
        let held = ElectronicDetailAccessHeld<CustomersSearchResponse>(); customers.handler = { try await held.value() }
        let task = Task { await value.resolveCustomerForNavigation(using: customers, salesRepository: ElectronicDetailAccessSales(), branchId: "branch_test") }
        await fulfillment(of: [held.entered], timeout: 2); try detailJournalCycle(store)
        held.resolve(.init(customers: customers.customers)); await task.value
        nativeDetailHidden(value); value.retireOutdatedJournalRead(); await value.load()
        customers.handler = nil
        await value.resolveCustomerForNavigation(using: customers, salesRepository: ElectronicDetailAccessSales(), branchId: "branch_test")
        XCTAssertNotNil(value.customerForNavigation); XCTAssertEqual(customers.calls, 2)
    }

    func testJournalUnchangedCurrentReadDenialStillRevokesAndCanRecover() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        var denials = 0; let value = try nativeDetail(p, onDenied: { _ in denials += 1 })
        p.detailFailure = forbidden; await value.load(); XCTAssertTrue(value.isAccessDenied); XCTAssertEqual(denials, 1)
        p.detailFailure = nil; await value.load(); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(denials, 1)
    }

    func testJournalFirstGetDenialAfterCycleCannotNotifyTheParent() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>(); p.detailHandler = { try await held.value() }
        var denials = 0; let value = try nativeDetail(p, onDenied: { _ in denials += 1 })
        let task = Task { await value.load() }; await fulfillment(of: [held.entered], timeout: 2)
        try detailJournalCycle(store); held.fail(forbidden); await task.value
        nativeDetailHidden(value); XCTAssertFalse(value.isAccessDenied); XCTAssertEqual(denials, 0)
    }

    func testJournalFailedUnknownSaleReadConservativelyRejectsUnrelatedChangedBoundary() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>(); p.detailHandler = { try await held.value() }
        var denials = 0; let value = try nativeDetail(p, onDenied: { _ in denials += 1 })
        let task = Task { await value.load() }; await fulfillment(of: [held.entered], timeout: 2)
        try detailJournalCycle(store, sale: "other_sale"); held.fail(forbidden); await task.value
        nativeDetailHidden(value); XCTAssertEqual(denials, 0); XCTAssertFalse(value.isAccessDenied)
    }

    func testJournalElectronicCommandsPersistAndCompleteTheSameOwnerAndKey() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); try detailJournalCycle(store)
            let before = try electronicJournalRecord(folder); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            var callbacks = 0; var pending: [String: Any] = [:]
            let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
            p.commandHandler = { pending = try self.electronicJournalRecord(folder) }
            await action(operation, value); let completed = try electronicJournalRecord(folder)
            XCTAssertEqual(p.commandCalls, 1); XCTAssertEqual(p.detailCalls, 2); XCTAssertEqual(p.timelineCalls, 1)
            XCTAssertEqual(callbacks, 1); XCTAssertTrue(value.hasAuthorizedRead)
            XCTAssertNotEqual(pending["owner"] as? String, before["owner"] as? String)
            XCTAssertEqual(pending["owner"] as? String, completed["owner"] as? String)
            XCTAssertEqual(pending["idempotencyKey"] as? String, completed["idempotencyKey"] as? String)
            XCTAssertNil(pending["completed"]); XCTAssertEqual(completed["completed"] as? Bool, true)
        }
    }

    func testJournalMutationRefreshGetCannotSpanAnotherWriterCycle() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        var callbacks = 0; let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>(); p.detailHandler = { try await held.value() }
        let task = Task { await value.resendEmail() }; await fulfillment(of: [held.entered], timeout: 2)
        try detailJournalCycle(store); held.resolve(.init(document: p.detail)); await task.value
        nativeDetailHidden(value); XCTAssertEqual(p.commandCalls, 1); XCTAssertEqual(p.detailCalls, 2)
        XCTAssertEqual(p.timelineCalls, 0); XCTAssertEqual(callbacks, 0)
    }

    func testJournalMutationRefreshTimelineCannotNotifyAfterAnotherWriterCycle() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        var callbacks = 0; let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentTimelineResponse>(); p.timelineHandler = { try await held.value() }
        let task = Task { await value.regenerateRide() }; await fulfillment(of: [held.entered], timeout: 2)
        try detailJournalCycle(store); held.resolve(.init(documentId: "document_test", events: [])); await task.value
        nativeDetailHidden(value); XCTAssertEqual(callbacks, 0); XCTAssertEqual(p.commandCalls, 1)
    }

    func testJournalViewRetirementClearsDraftsAndQueuedActionWithoutWriting() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load(); let generation = value.nativeGeneration
        value.recipientOverride = "draft recipient"; value.emailReason = "draft reason"
        try detailJournalCycle(store); let bytes = try detailJournalBytes(folder); value.retireOutdatedJournalRead()
        nativeDetailHidden(value); XCTAssertEqual(value.recipientOverride, ""); XCTAssertEqual(value.emailReason, "")
        XCTAssertEqual(value.retryReason, ""); XCTAssertEqual(value.rideRegenerationReason, "")
        XCTAssertFalse(value.canBeginNativeTask(generation)); XCTAssertEqual(try detailJournalBytes(folder), bytes)
        XCTAssertEqual(p.commandCalls, 0)
    }


    private func vault(_ p: ElectronicDetailAccessRepository) -> BusinessElectronicDocumentsViewModel {
        BusinessElectronicDocumentsViewModel(organizationId: "org_test", effectivePermissions: ["*"], documentsRepository: p)
    }
    private func saleDocuments(_ p: ElectronicDetailAccessRepository, onDenied: @escaping (APIError) -> Void) -> BusinessDocumentsViewModel {
        BusinessDocumentsViewModel(organizationId: "org_test", sale: ElectronicDetailAccessFixture.sale(), effectivePermissions: ["*"], documentsRepository: p, salesRepository: ElectronicDetailAccessSales(), onAccessDenied: onDenied)
    }

    private func routeSaleParent(_ sales: ElectronicRouteSales,
        context: @escaping () -> Bool = { true }, permissions: Set<String> = ["*"],
        denied: @escaping (APIError) -> Void = { _ in }) -> SaleDetailViewModel {
        SaleDetailViewModel(organizationId: "org_test", saleId: "sale_test",
            revisions: BusinessRevisions(catalogRevision: "cat_test", taxConfigurationRevision: "tax_test"),
            initialSale: sales.sale, effectivePermissions: permissions, salesRepository: sales,
            readBranchId: "branch_test", isContextCurrent: context, onAccessDenied: denied).makeNativeReadModel()
    }

    private func routeDocumentsParent(_ sales: ElectronicRouteSales, _ documents: ElectronicDetailAccessRepository,
        context: @escaping () -> Bool = { true }, permissions: Set<String> = ["*"],
        denied: @escaping (APIError) -> Void = { _ in }) -> BusinessDocumentsViewModel {
        BusinessDocumentsViewModel(organizationId: "org_test", sale: sales.sale,
            effectivePermissions: permissions, documentsRepository: documents, salesRepository: sales,
            isContextCurrent: context, onAccessDenied: denied).makeNativeDocumentModel()
    }

    private func routeSaleChild(_ parent: SaleDetailViewModel, _ documents: ElectronicDetailAccessRepository) throws -> BusinessElectronicDocumentDetailViewModel {
        let seed = try XCTUnwrap(parent.makeElectronicDocumentDetailViewModel(
            for: ElectronicDetailAccessFixture.document(), documentsRepository: documents))
        return seed.makeNativeElectronicDetailModel()
    }

    private func routeDocumentsChild(_ parent: BusinessDocumentsViewModel, _ documents: ElectronicDetailAccessRepository,
        onMutation: (() async -> Void)? = nil) throws -> BusinessElectronicDocumentDetailViewModel {
        let seed = try XCTUnwrap(parent.makeElectronicDocumentDetailViewModel(
            for: ElectronicDetailAccessFixture.document(), onDocumentMutated: onMutation))
        return seed.makeNativeElectronicDetailModel()
    }

    func testSaleElectronicRouteRequiresFreshParentAndIndependentChildRead() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeSaleParent(sales)
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document(), documentsRepository: p))
        XCTAssertNil(parent.activeSaleElectronicDetailContext); XCTAssertEqual(p.detailCalls, 0)
        await parent.load(); let value = try routeSaleChild(parent, p); nativeDetailHidden(value)
        XCTAssertEqual(sales.calls, 1); XCTAssertEqual(p.detailCalls, 0)
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(p.detailCalls, 1)
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testSaleElectronicRouteRejectsForgedDocumentAndMissingPermissions() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeSaleParent(sales); await parent.load()
        let forged = BusinessDocument(id: "document_test", saleId: "sale_test", type: "electronic_invoice", status: "authorized", number: "ALTERED")
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: forged, documentsRepository: p)); XCTAssertNil(parent.activeSaleElectronicDetailContext)
        let foreign = BusinessDocument(id: "document_test", saleId: "sale_other", type: "electronic_invoice", status: "authorized", number: "TEST-001")
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: foreign, documentsRepository: p)); XCTAssertNil(parent.activeSaleElectronicDetailContext)
        let restricted = routeSaleParent(sales, permissions: ["sales.view"])
        await restricted.load()
        XCTAssertNil(restricted.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document(), documentsRepository: p))
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testSaleElectronicRouteSurvivesPendingJournalWithoutAuthorizingChild() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeSaleParent(sales); await parent.load()
        let value = try routeSaleChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let context = try XCTUnwrap(parent.activeSaleElectronicDetailContext)
        let owner = UUID(); try store.begin(organizationId: "org_test", saleId: "sale_test", owner: owner,
            command: .cancel, idempotencyKey: .generate(prefix: "route-test"))
        let before = try detailJournalBytes(folder)
        XCTAssertTrue(parent.saleElectronicDetailContextIsCurrent(context)); nativeDetailHidden(value)
        for operation in Action.allCases { await action(operation, value) }
        await value.load(); XCTAssertEqual(p.detailCalls, 1); XCTAssertEqual(p.commandCalls, 0)
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document(), documentsRepository: p))
        XCTAssertTrue(parent.saleElectronicDetailContextIsCurrent(context)); XCTAssertEqual(try detailJournalBytes(folder), before)

    }

    func testSaleElectronicRouteAllowsFreshChildReadAfterCompletedCycle() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeSaleParent(sales); await parent.load()
        let value = try routeSaleChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let context = try XCTUnwrap(parent.activeSaleElectronicDetailContext)
        try detailJournalCycle(store); let before = try detailJournalBytes(folder)
        XCTAssertTrue(parent.saleElectronicDetailContextIsCurrent(context)); nativeDetailHidden(value)
        XCTAssertFalse(parent.canPresentResult(from: parent.accessGeneration))
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(p.detailCalls, 2)
        XCTAssertEqual(sales.calls, 1); XCTAssertTrue(parent.saleElectronicDetailContextIsCurrent(context))
        XCTAssertEqual(try detailJournalBytes(folder), before)

    }

    func testSaleElectronicRouteExcludesOtherParentActions() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeSaleParent(sales); await parent.load()
        let value = try routeSaleChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let context = try XCTUnwrap(parent.activeSaleElectronicDetailContext)
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document(), documentsRepository: p))
        XCTAssertFalse(parent.canPresentResult(from: parent.accessGeneration))
        XCTAssertFalse(parent.isCurrentSale(sales.sale))
        XCTAssertNil(parent.makeBusinessDocumentsViewModel(documentsRepository: p))
        XCTAssertNil(parent.beginSaleEdit(for: sales.sale))
        XCTAssertFalse(parent.applySaleUpdate(sales.sale, generation: parent.accessGeneration))
        XCTAssertTrue(parent.saleElectronicDetailContextIsCurrent(context)); XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testSaleElectronicRouteDismissalRetiresBeforeAwaitingParentGet() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeSaleParent(sales); await parent.load()
        let value = try routeSaleChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let context = try XCTUnwrap(parent.activeSaleElectronicDetailContext)
        let held = ElectronicDetailAccessHeld<BusinessSaleDetailResponse>(); sales.handler = { try await held.value() }
        let task = Task { await parent.finishSaleElectronicDetail(context) }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertNil(parent.activeSaleElectronicDetailContext); XCTAssertFalse(parent.hasAuthorizedRead); nativeDetailHidden(value)
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document(), documentsRepository: p))
        held.resolve(.init(sale: sales.sale)); await task.value
        XCTAssertTrue(parent.hasAuthorizedRead); XCTAssertEqual(sales.calls, 2)
        XCTAssertFalse(parent.saleElectronicDetailContextIsCurrent(context)); XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testSaleElectronicRouteOldDismissalCannotRetireReplacement() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeSaleParent(sales); await parent.load()
        let value = try routeSaleChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let context = try XCTUnwrap(parent.activeSaleElectronicDetailContext)
        await parent.load(); let replacement = try routeSaleChild(parent, p); await replacement.load()
        let newer = try XCTUnwrap(parent.activeSaleElectronicDetailContext); XCTAssertNotEqual(context.id, newer.id)
        let calls = sales.calls; await parent.finishSaleElectronicDetail(context)
        XCTAssertEqual(sales.calls, calls); XCTAssertTrue(parent.saleElectronicDetailContextIsCurrent(newer))
        nativeDetailHidden(value); XCTAssertTrue(replacement.hasAuthorizedRead)
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testSaleElectronicRouteParentReloadRejectsHeldChildGet() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeSaleParent(sales); await parent.load(); let value = try routeSaleChild(parent, p)
        let context = try XCTUnwrap(parent.activeSaleElectronicDetailContext)
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        p.detailHandler = { try await held.value() }; let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2); await parent.load()
        held.resolve(.init(document: p.detail)); await task.value
        nativeDetailHidden(value); XCTAssertFalse(parent.saleElectronicDetailContextIsCurrent(context)); XCTAssertTrue(parent.hasAuthorizedRead)
        XCTAssertEqual(sales.calls, 2); XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testSaleElectronicRouteSuspensionDenialAndInvalidationRetireOwnership() async throws {
        for retirement in 0..<3 {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
            let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
            let parent = routeSaleParent(sales); await parent.load()
            let value = try routeSaleChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
            let context = try XCTUnwrap(parent.activeSaleElectronicDetailContext)
            if retirement == 0 { parent.suspend() }
            else if retirement == 1 { parent.recordAccessFailure(forbidden) }
            else { parent.invalidateContext() }
            XCTAssertNil(parent.activeSaleElectronicDetailContext); XCTAssertFalse(parent.saleElectronicDetailContextIsCurrent(context)); nativeDetailHidden(value)
            await parent.resume(); XCTAssertFalse(parent.saleElectronicDetailContextIsCurrent(context)); nativeDetailHidden(value)
            XCTAssertTrue(try detailJournalBytes(folder).isEmpty)
        }

    }

    func testSaleElectronicRouteCurrentChildDenialPropagatesAndRetires() async throws {
        for error in denials {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
            let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
            var callbacks = 0; let parent = routeSaleParent(sales, denied: { _ in callbacks += 1 }); await parent.load()
            let value = try routeSaleChild(parent, p); await value.load()
            let context = try XCTUnwrap(parent.activeSaleElectronicDetailContext); p.timelineFailure = error
            await value.loadTimeline(); XCTAssertEqual(callbacks, 1); XCTAssertTrue(parent.isAccessDenied)
            XCTAssertFalse(parent.saleElectronicDetailContextIsCurrent(context)); XCTAssertNil(parent.activeSaleElectronicDetailContext); nativeDetailHidden(value)
            XCTAssertTrue(try detailJournalBytes(folder).isEmpty)
        }

    }

    func testSaleElectronicRouteFailedReturnReadCannotReuseParentSnapshot() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeSaleParent(sales); await parent.load()
        let value = try routeSaleChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let context = try XCTUnwrap(parent.activeSaleElectronicDetailContext)
        sales.failure = offline; await parent.finishSaleElectronicDetail(context)
        XCTAssertNil(parent.activeSaleElectronicDetailContext); XCTAssertFalse(parent.hasAuthorizedRead); nativeDetailHidden(value)
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document(), documentsRepository: p)); XCTAssertEqual(sales.calls, 2)
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testSaleElectronicRouteScopeChangeSuppressesLateDenial() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        var currentScope = true; let parent = routeSaleParent(sales, context: { currentScope }); await parent.load()
        let value = try routeSaleChild(parent, p); await value.load(); let context = try XCTUnwrap(parent.activeSaleElectronicDetailContext)
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentTimelineResponse>()
        p.timelineHandler = { try await held.value() }; let task = Task { await value.loadTimeline() }
        await fulfillment(of: [held.entered], timeout: 2); currentScope = false
        XCTAssertFalse(parent.saleElectronicDetailContextIsCurrent(context)); parent.invalidateContext(); currentScope = true
        held.fail(forbidden); await task.value; nativeDetailHidden(value)
        XCTAssertFalse(parent.saleElectronicDetailContextIsCurrent(context)); XCTAssertNil(parent.activeSaleElectronicDetailContext)
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testSaleElectronicRouteSuccessfulCommandsKeepChildAndDeferParentRefresh() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
            let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
            let parent = routeSaleParent(sales); await parent.load()
            
            let value = try routeSaleChild(parent, p)
            await value.load(); let context = try XCTUnwrap(parent.activeSaleElectronicDetailContext)
            await action(operation, value); XCTAssertEqual(p.commandCalls, 1); XCTAssertTrue(value.hasAuthorizedRead)
            XCTAssertTrue(parent.saleElectronicDetailContextIsCurrent(context)); XCTAssertEqual(sales.calls, 1)
            
            XCTAssertEqual(try electronicJournalRecord(folder)["completed"] as? Bool, true)
            XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            await parent.finishSaleElectronicDetail(context); XCTAssertEqual(sales.calls, 2); nativeDetailHidden(value)
        }

    }

    func testDocumentsElectronicRouteRequiresFreshParentAndIndependentChildRead() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeDocumentsParent(sales, p)
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        XCTAssertNil(parent.activeElectronicDetailContext); XCTAssertEqual(p.detailCalls, 0)
        await parent.load(); let value = try routeDocumentsChild(parent, p); nativeDetailHidden(value)
        XCTAssertEqual(sales.calls, 1); XCTAssertEqual(p.detailCalls, 0)
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(p.detailCalls, 1)
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testDocumentsElectronicRouteRejectsForgedDocumentAndMissingPermissions() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeDocumentsParent(sales, p); await parent.load()
        let forged = BusinessDocument(id: "document_test", saleId: "sale_test", type: "electronic_invoice", status: "authorized", number: "ALTERED")
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: forged)); XCTAssertNil(parent.activeElectronicDetailContext)
        let foreign = BusinessDocument(id: "document_test", saleId: "sale_other", type: "electronic_invoice", status: "authorized", number: "TEST-001")
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: foreign)); XCTAssertNil(parent.activeElectronicDetailContext)
        let restricted = routeDocumentsParent(sales, p, permissions: [])
        await restricted.load()
        XCTAssertNil(restricted.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testDocumentsElectronicRouteSurvivesPendingJournalWithoutAuthorizingChild() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeDocumentsParent(sales, p); await parent.load()
        let value = try routeDocumentsChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let context = try XCTUnwrap(parent.activeElectronicDetailContext)
        let owner = UUID(); try store.begin(organizationId: "org_test", saleId: "sale_test", owner: owner,
            command: .cancel, idempotencyKey: .generate(prefix: "route-test"))
        let before = try detailJournalBytes(folder)
        XCTAssertTrue(parent.electronicDetailContextIsCurrent(context)); nativeDetailHidden(value)
        for operation in Action.allCases { await action(operation, value) }
        await value.load(); XCTAssertEqual(p.detailCalls, 1); XCTAssertEqual(p.commandCalls, 0)
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        XCTAssertTrue(parent.electronicDetailContextIsCurrent(context)); XCTAssertEqual(try detailJournalBytes(folder), before)

    }

    func testDocumentsElectronicRouteAllowsFreshChildReadAfterCompletedCycle() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeDocumentsParent(sales, p); await parent.load()
        let value = try routeDocumentsChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let context = try XCTUnwrap(parent.activeElectronicDetailContext)
        try detailJournalCycle(store); let before = try detailJournalBytes(folder)
        XCTAssertTrue(parent.electronicDetailContextIsCurrent(context)); nativeDetailHidden(value)
        XCTAssertFalse(parent.canPresentResult(from: parent.accessGeneration))
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(p.detailCalls, 2)
        XCTAssertEqual(sales.calls, 1); XCTAssertTrue(parent.electronicDetailContextIsCurrent(context))
        XCTAssertEqual(try detailJournalBytes(folder), before)

    }

    func testDocumentsElectronicRouteExcludesOtherParentActions() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeDocumentsParent(sales, p); await parent.load()
        let value = try routeDocumentsChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let context = try XCTUnwrap(parent.activeElectronicDetailContext)
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        XCTAssertFalse(parent.canPresentResult(from: parent.accessGeneration))
        XCTAssertTrue(parent.isBusy); XCTAssertFalse(parent.canGenerateInternalTicket)
        XCTAssertFalse(parent.canRegisterPhysicalSaleNote); XCTAssertFalse(parent.canIssueElectronicInvoice)
        await parent.generateInternalTicket(); await parent.registerPhysicalSaleNote(); await parent.issueElectronicInvoice()
        XCTAssertFalse(parent.hasPendingDocumentCommand)
        XCTAssertTrue(parent.electronicDetailContextIsCurrent(context)); XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testDocumentsElectronicRouteDismissalRetiresBeforeAwaitingParentGet() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeDocumentsParent(sales, p); await parent.load()
        let value = try routeDocumentsChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let context = try XCTUnwrap(parent.activeElectronicDetailContext)
        let held = ElectronicDetailAccessHeld<BusinessSaleDetailResponse>(); sales.handler = { try await held.value() }
        let task = Task { await parent.finishElectronicDetail(context) }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertNil(parent.activeElectronicDetailContext); XCTAssertFalse(parent.hasAuthorizedRead); nativeDetailHidden(value)
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document()))
        held.resolve(.init(sale: sales.sale)); await task.value
        XCTAssertTrue(parent.hasAuthorizedRead); XCTAssertEqual(sales.calls, 2)
        XCTAssertFalse(parent.electronicDetailContextIsCurrent(context)); XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testDocumentsElectronicRouteOldDismissalCannotRetireReplacement() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeDocumentsParent(sales, p); await parent.load()
        let value = try routeDocumentsChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let context = try XCTUnwrap(parent.activeElectronicDetailContext)
        await parent.load(); let replacement = try routeDocumentsChild(parent, p); await replacement.load()
        let newer = try XCTUnwrap(parent.activeElectronicDetailContext); XCTAssertNotEqual(context.id, newer.id)
        let calls = sales.calls; await parent.finishElectronicDetail(context)
        XCTAssertEqual(sales.calls, calls); XCTAssertTrue(parent.electronicDetailContextIsCurrent(newer))
        nativeDetailHidden(value); XCTAssertTrue(replacement.hasAuthorizedRead)
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testDocumentsElectronicRouteParentReloadRejectsHeldChildGet() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeDocumentsParent(sales, p); await parent.load(); let value = try routeDocumentsChild(parent, p)
        let context = try XCTUnwrap(parent.activeElectronicDetailContext)
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentDetailEnvelopeResponse>()
        p.detailHandler = { try await held.value() }; let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2); await parent.load()
        held.resolve(.init(document: p.detail)); await task.value
        nativeDetailHidden(value); XCTAssertFalse(parent.electronicDetailContextIsCurrent(context)); XCTAssertTrue(parent.hasAuthorizedRead)
        XCTAssertEqual(sales.calls, 2); XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testDocumentsElectronicRouteSuspensionDenialAndInvalidationRetireOwnership() async throws {
        for retirement in 0..<3 {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
            let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
            let parent = routeDocumentsParent(sales, p); await parent.load()
            let value = try routeDocumentsChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
            let context = try XCTUnwrap(parent.activeElectronicDetailContext)
            if retirement == 0 { parent.suspend() }
            else if retirement == 1 { parent.recordAccessFailure(forbidden) }
            else { parent.invalidateContext() }
            XCTAssertNil(parent.activeElectronicDetailContext); XCTAssertFalse(parent.electronicDetailContextIsCurrent(context)); nativeDetailHidden(value)
            await parent.resume(); XCTAssertFalse(parent.electronicDetailContextIsCurrent(context)); nativeDetailHidden(value)
            XCTAssertTrue(try detailJournalBytes(folder).isEmpty)
        }

    }

    func testDocumentsElectronicRouteCurrentChildDenialPropagatesAndRetires() async throws {
        for error in denials {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
            let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
            var callbacks = 0; let parent = routeDocumentsParent(sales, p, denied: { _ in callbacks += 1 }); await parent.load()
            let value = try routeDocumentsChild(parent, p); await value.load()
            let context = try XCTUnwrap(parent.activeElectronicDetailContext); p.timelineFailure = error
            await value.loadTimeline(); XCTAssertEqual(callbacks, 1); XCTAssertTrue(parent.isAccessDenied)
            XCTAssertFalse(parent.electronicDetailContextIsCurrent(context)); XCTAssertNil(parent.activeElectronicDetailContext); nativeDetailHidden(value)
            XCTAssertTrue(try detailJournalBytes(folder).isEmpty)
        }

    }

    func testDocumentsElectronicRouteFailedReturnReadCannotReuseParentSnapshot() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeDocumentsParent(sales, p); await parent.load()
        let value = try routeDocumentsChild(parent, p); await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        let context = try XCTUnwrap(parent.activeElectronicDetailContext)
        sales.failure = offline; await parent.finishElectronicDetail(context)
        XCTAssertNil(parent.activeElectronicDetailContext); XCTAssertFalse(parent.hasAuthorizedRead); nativeDetailHidden(value)
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document())); XCTAssertEqual(sales.calls, 2)
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testDocumentsElectronicRouteScopeChangeSuppressesLateDenial() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        var currentScope = true; let parent = routeDocumentsParent(sales, p, context: { currentScope }); await parent.load()
        let value = try routeDocumentsChild(parent, p); await value.load(); let context = try XCTUnwrap(parent.activeElectronicDetailContext)
        let held = ElectronicDetailAccessHeld<BusinessElectronicDocumentTimelineResponse>()
        p.timelineHandler = { try await held.value() }; let task = Task { await value.loadTimeline() }
        await fulfillment(of: [held.entered], timeout: 2); currentScope = false
        XCTAssertFalse(parent.electronicDetailContextIsCurrent(context)); parent.invalidateContext(); currentScope = true
        held.fail(forbidden); await task.value; nativeDetailHidden(value)
        XCTAssertFalse(parent.electronicDetailContextIsCurrent(context)); XCTAssertNil(parent.activeElectronicDetailContext)
        XCTAssertTrue(try detailJournalBytes(folder).isEmpty)

    }

    func testDocumentsElectronicRouteSuccessfulCommandsKeepChildAndDeferParentRefresh() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
            let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
            let parent = routeDocumentsParent(sales, p); await parent.load()
            var callbacks = 0
            let value = try routeDocumentsChild(parent, p, onMutation: { callbacks += 1; await parent.load() })
            await value.load(); let context = try XCTUnwrap(parent.activeElectronicDetailContext)
            await action(operation, value); XCTAssertEqual(p.commandCalls, 1); XCTAssertTrue(value.hasAuthorizedRead)
            XCTAssertTrue(parent.electronicDetailContextIsCurrent(context)); XCTAssertEqual(sales.calls, 1)
            XCTAssertEqual(callbacks, 0); XCTAssertEqual(p.listCalls, 1)
            XCTAssertEqual(try electronicJournalRecord(folder)["completed"] as? Bool, true)
            XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            await parent.finishElectronicDetail(context); XCTAssertEqual(sales.calls, 2); nativeDetailHidden(value)
        }

    }

    func testDocumentsElectronicRoutePassiveResumeDoesNotRetireOwnedChild() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeDocumentsParent(sales, p); await parent.load()
        let value = try routeDocumentsChild(parent, p); await value.load()
        let context = try XCTUnwrap(parent.activeElectronicDetailContext); try detailJournalCycle(store)
        await parent.resume(); XCTAssertEqual(sales.calls, 1); XCTAssertEqual(p.listCalls, 1)
        XCTAssertTrue(parent.electronicDetailContextIsCurrent(context)); nativeDetailHidden(value)
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead)

    }

    func testNestedElectronicRouteSurvivesJournalChangeThroughBothParents() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeSaleParent(sales); await parent.load()
        let seed = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p))
        let documents = seed.makeNativeDocumentModel(); await documents.load()
        let outer = try XCTUnwrap(parent.activeSaleDocumentsContext)
        let value = try routeDocumentsChild(documents, p); await value.load()
        let inner = try XCTUnwrap(documents.activeElectronicDetailContext); try detailJournalCycle(store)
        let before = try detailJournalBytes(folder)
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(outer))
        XCTAssertTrue(documents.electronicDetailContextIsCurrent(inner)); nativeDetailHidden(value)
        await value.load(); XCTAssertTrue(value.hasAuthorizedRead)
        await documents.finishElectronicDetail(inner); XCTAssertTrue(documents.hasAuthorizedRead)
        XCTAssertTrue(parent.saleDocumentsContextIsCurrent(outer)); nativeDetailHidden(value)
        XCTAssertEqual(try detailJournalBytes(folder), before)

    }

    func testNestedElectronicRouteCurrentDenialReachesSaleAndRetiresBothParents() async throws {
        let p = try ElectronicDetailAccessRepository(); let sales = ElectronicRouteSales(); var denials = 0
        let parent = routeSaleParent(sales, denied: { _ in denials += 1 }); await parent.load()
        let seed = try XCTUnwrap(parent.makeBusinessDocumentsViewModel(documentsRepository: p))
        let documents = seed.makeNativeDocumentModel(); await documents.load()
        let value = try routeDocumentsChild(documents, p); await value.load()
        p.timelineFailure = forbidden; await value.loadTimeline()
        XCTAssertEqual(denials, 1); XCTAssertTrue(parent.isAccessDenied); XCTAssertTrue(documents.isAccessDenied)
        XCTAssertNil(parent.activeSaleDocumentsContext); XCTAssertNil(documents.activeElectronicDetailContext)
        nativeDetailHidden(value)

    }

    func testSaleElectronicRouteDismissalDoesNotResolvePendingJournal() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeSaleParent(sales); await parent.load(); let value = try routeSaleChild(parent, p); await value.load()
        let context = try XCTUnwrap(parent.activeSaleElectronicDetailContext)
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: UUID(),
            command: .cancel, idempotencyKey: .generate(prefix: "route-return"))
        let before = try detailJournalBytes(folder); await parent.finishSaleElectronicDetail(context)
        XCTAssertNil(parent.activeSaleElectronicDetailContext); nativeDetailHidden(value)
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document(), documentsRepository: p)); XCTAssertEqual(try detailJournalBytes(folder), before)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(sales.calls, 2)

    }

    func testDocumentsElectronicRouteDismissalDoesNotResolvePendingJournal() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository()
        let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store; p.commandOutcomeStore = store
        let parent = routeDocumentsParent(sales, p); await parent.load(); let value = try routeDocumentsChild(parent, p); await value.load()
        let context = try XCTUnwrap(parent.activeElectronicDetailContext)
        try store.begin(organizationId: "org_test", saleId: "sale_test", owner: UUID(),
            command: .cancel, idempotencyKey: .generate(prefix: "route-return"))
        let before = try detailJournalBytes(folder); await parent.finishElectronicDetail(context)
        XCTAssertNil(parent.activeElectronicDetailContext); nativeDetailHidden(value)
        XCTAssertNil(parent.makeElectronicDocumentDetailViewModel(for: ElectronicDetailAccessFixture.document())); XCTAssertEqual(try detailJournalBytes(folder), before)
        XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(sales.calls, 1)

    }

    private func electronicJournalRecord(_ folder: URL) throws -> [String: Any] {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let file = try XCTUnwrap(files.first)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    private func replaceElectronicJournalRecord(_ folder: URL, transform: (inout [String: Any]) -> Void) throws {
        var record = try electronicJournalRecord(folder)
        transform(&record)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        try JSONSerialization.data(withJSONObject: record).write(to: file, options: .atomic)
    }

    func testElectronicJournalPersistsAllFourCommandKindsAndWireKeysBeforeDispatch() async throws {
        let commands: [SaleCommandOutcomeStore.Command] = [.electronicEmail, .electronicReception, .electronicAuthorization, .electronicRide]
        for (index, operation) in Action.allCases.enumerated() {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            let value = try nativeDetail(p); await value.load()
            p.commandHandler = {
                let record = try self.electronicJournalRecord(folder)
                XCTAssertEqual(record["command"] as? String, commands[index].rawValue)
                XCTAssertEqual(record["format"] as? Int, 1); XCTAssertNil(record["completed"])
                XCTAssertEqual(record["idempotencyKey"] as? String, p.lastKey?.rawValue)
                XCTAssertEqual(p.lastOrganization, "org_test"); XCTAssertEqual(p.lastDocument, "document_test")
                self.nativeDetailHidden(value); XCTAssertTrue(value.isPerformingAction)
            }
            await action(operation, value)
            XCTAssertEqual(p.commandCalls, 1); XCTAssertEqual(try electronicJournalRecord(folder)["format"] as? Int, 2)
            XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        }
    }

    func testElectronicJournalViewWithdrawalDoesNotInvalidateItsOwnHeldCommand() async throws {
        for operation in Action.allCases {
            let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            var callbacks = 0; let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await action(operation, value) }; await fulfillment(of: [held.entered], timeout: 2)
            let generation = value.nativeGeneration; nativeDetailHidden(value); value.retireOutdatedJournalRead()
            XCTAssertEqual(value.nativeGeneration, generation); XCTAssertTrue(value.nativeContextIsCurrent)
            await value.load(); await value.loadTimeline()
            for other in Action.allCases { await action(other, value) }
            for other in Download.allCases { await download(other, value) }
            XCTAssertEqual([p.commandCalls, p.detailCalls, p.timelineCalls, p.fileCalls], [1, 1, 0, 0])
            held.resolve(()); await task.value
            XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(callbacks, 1); XCTAssertFalse(value.isPerformingAction)
        }
    }

    func testElectronicJournalFreezesEmailRecipientReasonAndFlagBeforeRetirement() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load()
        value.recipientOverride = "  destino inicial  "; value.emailReason = "  motivo inicial  "
        let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
        let task = Task { await value.resendEmail() }; await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertEqual(value.recipientOverride, ""); XCTAssertEqual(value.emailReason, "")
        value.recipientOverride = "destino cambiado"; value.emailReason = "motivo cambiado"
        let key = p.lastKey; held.resolve(()); await task.value
        XCTAssertEqual(p.emailRequest?.recipientOverride, "destino inicial"); XCTAssertEqual(p.emailRequest?.reason, "motivo inicial")
        XCTAssertEqual(p.emailRequest?.allowResend, true); XCTAssertEqual(p.lastKey, key)
    }

    func testElectronicJournalFreezesReceptionAuthorizationAndRideRequests() async throws {
        for operation in [Action.reception, .authorize, .regenerate] {
            let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            let value = try nativeDetail(p); await value.load()
            value.retryReason = "motivo inicial"; value.rideRegenerationReason = "RIDE inicial"
            let branch = value.detail?.summary.branchId
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await action(operation, value) }; await fulfillment(of: [held.entered], timeout: 2)
            value.retryReason = "cambiado"; value.rideRegenerationReason = "cambiado"
            held.resolve(()); await task.value
            XCTAssertEqual(p.lastReason, operation == .regenerate ? "RIDE inicial" : "motivo inicial")
            XCTAssertEqual(p.lastBranch, branch); XCTAssertNil(p.lastActivity)
            if operation != .authorize { XCTAssertEqual(p.lastFlag, true) }
        }
    }

    func testElectronicJournalTransportFailuresKeepDurablePendingAndPreventResend() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            var callbacks = 0; let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
            p.commandFailure = offline; await action(operation, value); let bytes = try detailJournalBytes(folder)
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test")); nativeDetailHidden(value)
            p.commandFailure = nil; await value.load(); value.emailReason = "otra solicitud"
            for other in Action.allCases { await action(other, value) }
            XCTAssertEqual(p.commandCalls, 1); XCTAssertEqual(p.detailCalls, 1); XCTAssertEqual(callbacks, 0)
            XCTAssertEqual(try detailJournalBytes(folder), bytes); XCTAssertFalse(value.isPerformingAction)
        }
    }

    func testElectronicJournalDenialsNotifyOnlyCurrentOwnerAndLeavePending() async throws {
        for operation in Action.allCases { for error in denials {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            var callbacks = 0; let value = try nativeDetail(p, onDenied: { _ in callbacks += 1 }); await value.load()
            p.commandFailure = error; await action(operation, value)
            XCTAssertTrue(value.isAccessDenied); XCTAssertEqual(callbacks, 1); nativeDetailHidden(value)
            XCTAssertTrue(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
            XCTAssertNil(try electronicJournalRecord(folder)["completed"]); XCTAssertFalse(value.isPerformingAction)
        } }
    }

    func testElectronicJournalTaskCancellationRetainsPendingAndPhysicalSlotUntilSettlement() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            var callbacks = 0; let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await action(operation, value) }; await fulfillment(of: [held.entered], timeout: 2)
            let bytes = try detailJournalBytes(folder); task.cancel(); await value.load()
            XCTAssertTrue(value.isPerformingAction); XCTAssertEqual(p.detailCalls, 1)
            held.resolve(()); await task.value
            nativeDetailHidden(value); XCTAssertEqual(callbacks, 0); XCTAssertFalse(value.isPerformingAction)
            XCTAssertEqual(try detailJournalBytes(folder), bytes)
        }
    }

    func testElectronicJournalCancellationErrorNeverCompletesOrRefreshes() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load(); p.commandHandler = { throw CancellationError() }
        await value.retryAuthorization(); nativeDetailHidden(value)
        XCTAssertNil(try electronicJournalRecord(folder)["completed"]); XCTAssertEqual(p.detailCalls, 1)
    }

    func testElectronicJournalSuspendResumeCannotAcceptHeldSuccess() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            let value = try nativeDetail(p); await value.load()
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await action(operation, value) }; await fulfillment(of: [held.entered], timeout: 2)
            let bytes = try detailJournalBytes(folder); value.suspend(); value.resume(); await value.load()
            XCTAssertTrue(value.isPerformingAction); held.resolve(()); await task.value
            nativeDetailHidden(value); XCTAssertEqual(p.detailCalls, 1); XCTAssertEqual(try detailJournalBytes(folder), bytes)
            await value.load(); XCTAssertEqual(p.detailCalls, 1)
        }
    }

    func testElectronicJournalPermanentInvalidationRejectsLateDenialWithoutParentNotification() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            var callbacks = 0; let value = try nativeDetail(p, onDenied: { _ in callbacks += 1 }); await value.load()
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await action(operation, value) }; await fulfillment(of: [held.entered], timeout: 2)
            let bytes = try detailJournalBytes(folder); value.invalidateContext(); held.fail(forbidden); await task.value
            nativeDetailHidden(value); XCTAssertEqual(callbacks, 0); XCTAssertFalse(value.isAccessDenied)
            XCTAssertEqual(try detailJournalBytes(folder), bytes)
        }
    }

    func testElectronicJournalParentScopeLossLeavesPendingWithoutRefresh() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            var current = true; var callbacks = 0
            let value = try nativeDetail(p, context: { current }, onMutation: { callbacks += 1 }); await value.load()
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await action(operation, value) }; await fulfillment(of: [held.entered], timeout: 2)
            let bytes = try detailJournalBytes(folder); current = false; held.resolve(()); await task.value
            nativeDetailHidden(value); XCTAssertEqual(callbacks, 0); XCTAssertEqual(p.detailCalls, 1)
            XCTAssertEqual(try detailJournalBytes(folder), bytes)
        }
    }

    func testElectronicJournalStoreReplacementCannotCompleteEitherStore() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); let (replacement, otherFolder) = try detailJournal()
            let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            let value = try nativeDetail(p); await value.load()
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await action(operation, value) }; await fulfillment(of: [held.entered], timeout: 2)
            let bytes = try detailJournalBytes(folder); p.commandOutcomeStore = replacement
            held.resolve(()); await task.value; nativeDetailHidden(value)
            XCTAssertEqual(try detailJournalBytes(folder), bytes); XCTAssertTrue(try detailJournalBytes(otherFolder).isEmpty)
            XCTAssertEqual(p.detailCalls, 1)
        }
    }

    func testElectronicJournalMissingStoreAfterDispatchCannotFallBackToLegacyCompletion() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load()
        let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
        let task = Task { await value.retryAuthorization() }; await fulfillment(of: [held.entered], timeout: 2)
        let bytes = try detailJournalBytes(folder); p.commandOutcomeStore = nil
        held.resolve(()); await task.value; nativeDetailHidden(value)
        XCTAssertEqual(try detailJournalBytes(folder), bytes); XCTAssertEqual(p.detailCalls, 1)
    }

    func testElectronicJournalMismatchedAcknowledgementDocumentLeavesEveryCommandPending() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            let value = try nativeDetail(p); await value.load(); p.responseDocument = "different_document"
            await action(operation, value); nativeDetailHidden(value)
            XCTAssertNil(try electronicJournalRecord(folder)["completed"]); XCTAssertEqual(p.detailCalls, 1)
            XCTAssertNil(value.infoMessage)
        }
    }

    func testElectronicJournalRejectedAcknowledgementsDoNotCompleteEmailAuthorizationOrRide() async throws {
        for operation in [Action.email, .authorize, .regenerate] {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            let value = try nativeDetail(p); await value.load(); p.responseAccepted = false
            await action(operation, value); nativeDetailHidden(value)
            XCTAssertNil(try electronicJournalRecord(folder)["completed"]); XCTAssertEqual(p.detailCalls, 1)
        }
    }

    func testElectronicJournalReceptionAcknowledgementMustMatchSaleOrganizationBranchAndType() async throws {
        let samples = [
            BusinessDocument(id: "document_test", saleId: "other_sale", type: "electronic_invoice", status: "authorized"),
            BusinessDocument(id: "document_test", saleId: "sale_test", type: "electronic_invoice", status: "authorized", organizationId: "other_org"),
            BusinessDocument(id: "document_test", saleId: "sale_test", type: "electronic_invoice", status: "authorized", branchId: "other_branch"),
            BusinessDocument(id: "document_test", saleId: "sale_test", type: "internal_ticket", status: "authorized")]
        for response in samples {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            let value = try nativeDetail(p); await value.load(); p.receptionDocument = response
            await value.retryReception(); nativeDetailHidden(value)
            XCTAssertNil(try electronicJournalRecord(folder)["completed"]); XCTAssertEqual(p.detailCalls, 1)
        }
    }

    func testElectronicJournalCompetingModelCannotDispatchAndNeedsNewReadAfterCompletion() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let other = try ElectronicDetailAccessRepository(); other.commandOutcomeStore = store
        let value = try nativeDetail(p), second = try nativeDetail(other); await value.load(); await second.load()
        let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
        let task = Task { await value.retryAuthorization() }; await fulfillment(of: [held.entered], timeout: 2)
        for operation in Action.allCases { await action(operation, second) }
        nativeDetailHidden(second); XCTAssertEqual(other.commandCalls, 0)
        held.resolve(()); await task.value
        await second.retryAuthorization(); XCTAssertEqual(other.commandCalls, 0)
        await second.load(); await second.retryAuthorization(); XCTAssertEqual(other.commandCalls, 1)
    }

    func testElectronicJournalClaimBlocksEveryOtherParticipatingWriter() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load()
        let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
        let task = Task { await value.retryAuthorization() }; await fulfillment(of: [held.entered], timeout: 2)
        for command in [SaleCommandOutcomeStore.Command.confirm, .cancel, .edit, .receivableCollection, .internalTicket,
                        .physicalSaleNote, .electronicInvoice, .electronicEmail, .electronicReception, .electronicAuthorization, .electronicRide] {
            XCTAssertThrowsError(try store.begin(organizationId: "org_test", saleId: "sale_test", owner: UUID(),
                command: command, idempotencyKey: .generate(prefix: "competing-writer")))
        }
        held.resolve(()); await task.value; XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testElectronicJournalFreshProcessReadsPendingWithoutReplayingCommand() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load(); p.commandFailure = offline; await value.retryAuthorization()
        let bytes = try detailJournalBytes(folder)
        let other = try ElectronicDetailAccessRepository()
        other.commandOutcomeStore = SaleCommandOutcomeStore(directory: folder, namespace: "electronic-detail-tests")
        let second = try nativeDetail(other); await second.load(); await second.load()
        for operation in Action.allCases { await action(operation, second) }
        nativeDetailHidden(second); XCTAssertEqual(other.commandCalls, 0); XCTAssertEqual(try detailJournalBytes(folder), bytes)
    }

    func testElectronicJournalRefreshFailureKeepsCompletedLocalStampWithoutReplay() async throws {
        for operation in Action.allCases {
            let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            var callbacks = 0; let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
            p.detailFailure = offline; await action(operation, value); nativeDetailHidden(value)
            XCTAssertEqual(try electronicJournalRecord(folder)["completed"] as? Bool, true)
            XCTAssertEqual(callbacks, 0); XCTAssertEqual(p.commandCalls, 1)
            p.detailFailure = nil; await value.load(); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(p.commandCalls, 1)
        }
    }

    func testElectronicJournalTimelineFailureDoesNotNotifyParentOrReplayCompletedCommand() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        var callbacks = 0; let value = try nativeDetail(p, onMutation: { callbacks += 1 }); await value.load()
        p.timelineFailure = offline; await value.retryAuthorization()
        XCTAssertEqual(callbacks, 0); XCTAssertEqual(p.commandCalls, 1); XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(try electronicJournalRecord(folder)["completed"] as? Bool, true)
    }

    func testElectronicJournalCompletedStampExistsBeforeRefreshGetAndTimeline() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load()
        p.detailHandler = {
            XCTAssertEqual(try self.electronicJournalRecord(folder)["completed"] as? Bool, true)
            return .init(document: p.detail)
        }
        p.timelineHandler = {
            XCTAssertEqual(try self.electronicJournalRecord(folder)["completed"] as? Bool, true)
            return .init(documentId: "document_test", events: [])
        }
        await value.retryAuthorization(); XCTAssertEqual(p.detailCalls, 2); XCTAssertEqual(p.timelineCalls, 1)
    }

    func testElectronicJournalCorruptRecordDuringDispatchCannotBeOverwritten() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load()
        let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
        let task = Task { await value.retryAuthorization() }; await fulfillment(of: [held.entered], timeout: 2)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        try Data("unreadable record".utf8).write(to: file, options: .atomic)
        let bytes = try detailJournalBytes(folder); held.resolve(()); await task.value
        XCTAssertEqual(try detailJournalBytes(folder), bytes); nativeDetailHidden(value); XCTAssertEqual(p.detailCalls, 1)
    }

    func testElectronicJournalForeignOwnerDenialCannotNotifyOrComplete() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        var callbacks = 0; let value = try nativeDetail(p, onDenied: { _ in callbacks += 1 }); await value.load()
        let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
        let task = Task { await value.retryAuthorization() }; await fulfillment(of: [held.entered], timeout: 2)
        try replaceElectronicJournalRecord(folder) { $0["owner"] = UUID().uuidString }
        let bytes = try detailJournalBytes(folder); held.fail(forbidden); await task.value
        XCTAssertEqual(callbacks, 0); XCTAssertFalse(value.isAccessDenied); XCTAssertEqual(try detailJournalBytes(folder), bytes)
    }

    func testElectronicJournalUnavailablePathBeforeDispatchMakesNoRequest() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load()
        try FileManager.default.removeItem(at: folder); try Data("occupied path".utf8).write(to: folder)
        for operation in Action.allCases { await action(operation, value) }
        XCTAssertEqual(p.commandCalls, 0); nativeDetailHidden(value)
        XCTAssertEqual(try Data(contentsOf: folder), Data("occupied path".utf8))
    }

    func testElectronicJournalUnrelatedSaleClaimDoesNotPreventCurrentCompletion() async throws {
        let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load(); let otherOwner = UUID()
        p.commandHandler = {
            try store.begin(organizationId: "org_test", saleId: "other_sale", owner: otherOwner,
                command: .edit, idempotencyKey: .generate(prefix: "other-sale"))
        }
        await value.retryAuthorization(); XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(store.isBlocked(organizationId: "org_test", saleId: "sale_test"))
        XCTAssertEqual(try store.snapshot(organizationId: "org_test", saleId: "other_sale"),
            SaleCommandOutcomeStore.Snapshot(owner: otherOwner, isPending: true))
    }

    func testElectronicJournalPermissionsBackendActionsAndEmailReasonRequiredBeforeClaim() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try model(p, permissions: ["documents.electronic_invoice.view"]).makeNativeElectronicDetailModel(); await value.load()
        for operation in Action.allCases { await action(operation, value) }
        let second = try nativeDetail(p); await second.load(); second.emailReason = "  \n "; await second.resendEmail()
        p.detail = try ElectronicDetailAccessFixture.detail(actions: false); await second.load()
        for operation in Action.allCases { await action(operation, second) }
        XCTAssertEqual(p.commandCalls, 0); XCTAssertTrue(try detailJournalBytes(folder).isEmpty)
    }

    func testElectronicJournalEverySuccessfulNewRequestUsesNewOwnerAndKey() async throws {
        let (store, folder) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
        let value = try nativeDetail(p); await value.load()
        var keys = Set<String>(), owners = Set<String>()
        for operation in Action.allCases {
            value.emailReason = "solicitud revisada"; await action(operation, value)
            let record = try electronicJournalRecord(folder)
            XCTAssertTrue(keys.insert(try XCTUnwrap(record["idempotencyKey"] as? String)).inserted)
            XCTAssertTrue(owners.insert(try XCTUnwrap(record["owner"] as? String)).inserted)
        }
        XCTAssertEqual(p.commandCalls, 4); XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testElectronicJournalParentRoutesSurvivePendingAndRecoverOnlyAfterExactDismissal() async throws {
        for saleRoute in [true, false] {
            let (store, _) = try detailJournal(); let p = try ElectronicDetailAccessRepository(); p.commandOutcomeStore = store
            let sales = ElectronicRouteSales(); sales.commandOutcomeStore = store
            let saleParent = routeSaleParent(sales), docsParent = routeDocumentsParent(sales, p)
            let value: BusinessElectronicDocumentDetailViewModel
            if saleRoute { await saleParent.load(); value = try routeSaleChild(saleParent, p) }
            else { await docsParent.load(); value = try routeDocumentsChild(docsParent, p) }
            await value.load()
            let held = ElectronicDetailAccessHeld<Void>(); p.commandHandler = { try await held.value() }
            let task = Task { await value.retryAuthorization() }; await fulfillment(of: [held.entered], timeout: 2)
            if saleRoute {
                XCTAssertTrue(saleParent.saleElectronicDetailContextIsCurrent(try XCTUnwrap(saleParent.activeSaleElectronicDetailContext)))
            } else {
                let context = try XCTUnwrap(docsParent.activeElectronicDetailContext); await docsParent.resume()
                XCTAssertTrue(docsParent.electronicDetailContextIsCurrent(context))
            }
            nativeDetailHidden(value); held.resolve(()); await task.value; XCTAssertTrue(value.hasAuthorizedRead)
            XCTAssertEqual(sales.calls, 1)
            if saleRoute { await saleParent.finishSaleElectronicDetail(try XCTUnwrap(saleParent.activeSaleElectronicDetailContext)) }
            else { await docsParent.finishElectronicDetail(try XCTUnwrap(docsParent.activeElectronicDetailContext)) }
            XCTAssertEqual(sales.calls, 2); nativeDetailHidden(value)
        }
    }

}

@MainActor
private enum ElectronicDetailAccessFixture {
    static let customer = BusinessCustomer(id: "customer_test", displayName: "Cliente de prueba", identificationType: .cedula, identificationNumber: "test_identification")
    static func detail(id: String = "document_test", org: String = "org_test", total: String = "11.50", actions: Bool = true, identification: String? = "test_identification") throws -> BusinessElectronicDocumentDetail {
        var object: [String: Any] = ["id": id, "documentId": id, "organizationId": org, "saleId": "sale_test", "total": total, "status": "authorized", "sriStatus": "authorized", "customerName": "Cliente de prueba", "customerEmail": "destino de prueba", "timeline": [["id": "fresh_event", "type": "issued"]]]
        if let identification { object["customerIdentification"] = identification }
        if actions {
            let available: [BusinessElectronicDocumentAction] = [.downloadRide, .downloadXml, .resendEmail, .retryReception, .retryAuthorization, .regenerateRide]
            object["availableActions"] = available.map(\.publicRawValue)
            object["artifacts"] = ["ride": ["kind": "ride", "fileName": "test.pdf"], "authorizedXml": ["kind": "authorizedXml", "fileName": "test.xml"], "signedXml": ["kind": "signedXml", "fileName": "signed.xml"]]
        }
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder.nexoDefault.decode(BusinessElectronicDocumentDetail.self, from: data)
    }
    static func file(kind: BusinessDocumentArtifactKind = .ride) -> BusinessDocumentDownloadedFile {
        BusinessDocumentDownloadedFile(localURL: URL(fileURLWithPath: "/tmp/denial-test-" + UUID().uuidString), fileName: "test.document", contentType: "application/octet-stream", sizeBytes: 0, sha256: nil, kind: kind)
    }
    static func document(_ id: String = "document_test") -> BusinessDocument {
        BusinessDocument(id: id, saleId: "sale_test", type: "electronic_invoice", status: "authorized", number: "TEST-001")
    }
    static func sale() -> BusinessSale {
        BusinessSale(id: "sale_test", organizationId: "org_test", branchId: "branch_test", activityId: "activity_test", customerId: "customer_test", customerName: "Cliente de prueba", status: "confirmed", paymentStatus: "paid", documentStatus: "not_required", totals: SaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "10.00"), discountTotal: MoneyAmount(amount: "0.00"), taxTotal: MoneyAmount(amount: "1.50"), grandTotal: MoneyAmount(amount: "11.50")), items: [])
    }
}

@MainActor
private final class ElectronicDetailAccessHeld<Value> {
    let entered = XCTestExpectation(description: "Repository request suspended")
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?
    func value() async throws -> Value {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending in continuation = pending; entered.fulfill() }
    }
    func resolve(_ value: Value) { finish(.success(value)) }
    func fail(_ error: Error) { finish(.failure(error)) }
    private func finish(_ result: Result<Value, Error>) { self.result = result; continuation?.resume(with: result); continuation = nil }
}

@MainActor
private final class ElectronicDetailAccessRepository: BusinessDocumentFileDownloadingRepository {
    var commandOutcomeStore: SaleCommandOutcomeStore?
    var detail: BusinessElectronicDocumentDetail
    init() throws { detail = try ElectronicDetailAccessFixture.detail() }
    var detailFailure: APIError?
    var timelineFailure: APIError?
    var commandFailure: APIError?
    var fileFailure: APIError?
    var detailCalls = 0
    var timelineCalls = 0
    var commandCalls = 0
    var fileCalls = 0
    var listCalls = 0
    var lastOrganization: String?
    var lastDocument: String?
    var lastKey: IdempotencyKey?
    var lastReason: String?
    var lastFlag: Bool?
    var lastAuthorizedOnly: Bool?
    var emailRequest: BusinessDocumentEmailResendRequest?
    var responseAccepted = true
    var receptionDocument: BusinessDocument?
    var lastBranch: String?
    var lastActivity: String?
    var responseDocument = "document_test"
    var timelineDocument = "document_test"
    var detailHandler: (() async throws -> BusinessElectronicDocumentDetailEnvelopeResponse)?
    var timelineHandler: (() async throws -> BusinessElectronicDocumentTimelineResponse)?
    var commandHandler: (() async throws -> Void)?
    var fileHandler: (() async throws -> BusinessDocumentDownloadedFile)?
    func list(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessDocumentsResponse {
        throw APIError.transport("Unused test operation")
    }

    func generateInternalTicket(
        organizationId: String,
        saleId: String,
        idempotencyKey: IdempotencyKey,
        request: GenerateInternalTicketRequest
    ) async throws -> BusinessDocumentResponse {
        throw APIError.transport("Unused test operation")
    }

    func registerPhysicalSaleNote(
        organizationId: String,
        saleId: String,
        idempotencyKey: IdempotencyKey,
        request: RegisterPhysicalSaleNoteRequest
    ) async throws -> BusinessDocumentResponse {
        throw APIError.transport("Unused test operation")
    }

    func issueElectronicInvoice(
        organizationId: String,
        saleId: String,
        branchId: String,
        activityId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: IssueBusinessElectronicDocumentRequest
    ) async throws -> BusinessElectronicDocumentIssueResponse {
        throw APIError.transport("Unused test operation")
    }

    func retryElectronicInvoiceReception(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RetryBusinessElectronicInvoiceReceptionRequest
    ) async throws -> BusinessElectronicDocumentIssueResponse {
        lastBranch = branchId; lastActivity = activityId
        commandCalls += 1
        lastOrganization = organizationId; lastDocument = documentId; lastKey = idempotencyKey
        if let commandFailure { throw commandFailure }
        if let commandHandler { try await commandHandler() }
        lastReason = request.reason; lastFlag = request.queryAuthorizationImmediately
        return BusinessElectronicDocumentIssueResponse(document: receptionDocument ?? ElectronicDetailAccessFixture.document(responseDocument), authorized: true, stoppedBeforeSri: false)
    }

    func retryElectronicInvoiceAuthorization(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RetryBusinessElectronicInvoiceAuthorizationRequest
    ) async throws -> BusinessElectronicDocumentActionResponse {
        lastBranch = branchId; lastActivity = activityId
        commandCalls += 1
        lastOrganization = organizationId; lastDocument = documentId; lastKey = idempotencyKey
        if let commandFailure { throw commandFailure }
        if let commandHandler { try await commandHandler() }
        lastReason = request.reason
        return BusinessElectronicDocumentActionResponse(documentId: responseDocument, accepted: responseAccepted, message: "Solicitado")
    }

    func regenerateElectronicDocumentRide(
        organizationId: String,
        documentId: String,
        branchId: String?,
        activityId: String?,
        idempotencyKey: IdempotencyKey,
        request: RegenerateBusinessElectronicDocumentRideRequest
    ) async throws -> BusinessElectronicDocumentActionResponse {
        lastBranch = branchId; lastActivity = activityId
        commandCalls += 1
        lastOrganization = organizationId; lastDocument = documentId; lastKey = idempotencyKey
        if let commandFailure { throw commandFailure }
        if let commandHandler { try await commandHandler() }
        lastReason = request.reason; lastFlag = request.forceRegenerateRide
        return BusinessElectronicDocumentActionResponse(documentId: responseDocument, accepted: responseAccepted, message: "Solicitado")
    }

    func listElectronicDocuments(
        organizationId: String,
        filters: BusinessElectronicDocumentFilters
    ) async throws -> BusinessElectronicDocumentsResponse {
        listCalls += 1
        return BusinessElectronicDocumentsResponse(documents: [ElectronicDetailAccessFixture.document()])
    }

    func electronicDocumentDetail(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessElectronicDocumentDetailEnvelopeResponse {
        detailCalls += 1
        if let detailHandler { return try await detailHandler() }
        if let detailFailure { throw detailFailure }
        return BusinessElectronicDocumentDetailEnvelopeResponse(document: detail)
    }

    func electronicDocumentRide(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessDocumentArtifactEnvelopeResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentXml(
        organizationId: String,
        documentId: String,
        authorizedOnly: Bool
    ) async throws -> BusinessDocumentArtifactEnvelopeResponse {
        throw APIError.transport("Unused test operation")
    }

    func electronicDocumentTimeline(
        organizationId: String,
        documentId: String,
        limit: Int
    ) async throws -> BusinessElectronicDocumentTimelineResponse {
        timelineCalls += 1
        if let timelineHandler { return try await timelineHandler() }
        if let timelineFailure { throw timelineFailure }
        return BusinessElectronicDocumentTimelineResponse(documentId: timelineDocument, events: [.init(id: "timeline_event", type: "read")])
    }

    func resendElectronicDocumentEmail(
        organizationId: String,
        documentId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessDocumentEmailResendRequest
    ) async throws -> BusinessDocumentEmailResendResponse {
        commandCalls += 1
        lastOrganization = organizationId; lastDocument = documentId; lastKey = idempotencyKey
        if let commandFailure { throw commandFailure }
        if let commandHandler { try await commandHandler() }
        emailRequest = request
        return BusinessDocumentEmailResendResponse(documentId: responseDocument, accepted: responseAccepted, recipient: request.recipientOverride, message: "Enviado", requestedAt: nil)
    }

    func downloadElectronicDocumentRideFile(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessDocumentDownloadedFile {
        fileCalls += 1
        if let fileFailure { throw fileFailure }
        if let fileHandler { return try await fileHandler() }
        return ElectronicDetailAccessFixture.file()
    }

    func downloadElectronicDocumentXmlFile(
        organizationId: String,
        documentId: String,
        authorizedOnly: Bool
    ) async throws -> BusinessDocumentDownloadedFile {
        lastAuthorizedOnly = authorizedOnly
        fileCalls += 1
        if let fileFailure { throw fileFailure }
        if let fileHandler { return try await fileHandler() }
        return ElectronicDetailAccessFixture.file(kind: authorizedOnly ? .authorizedXml : .signedXml)
    }

}

@MainActor
private final class ElectronicDetailAccessCustomers: CustomersRepository {
    var customers = [ElectronicDetailAccessFixture.customer]
    var failure: APIError?
    var calls = 0
    var lastLimit: Int?
    var lastOrganization: String?
    var handler: (() async throws -> CustomersSearchResponse)?
    func search(
        organizationId: String,
        query: String,
        limit: Int
    ) async throws -> CustomersSearchResponse {
        calls += 1; lastLimit = limit; lastOrganization = organizationId
        if let handler { return try await handler() }
        if let failure { throw failure }
        return CustomersSearchResponse(customers: customers)
    }

    func create(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: CreateCustomerRequest
    ) async throws -> CustomerResponse {
        throw APIError.transport("Unused test operation")
    }

}

@MainActor
private final class ElectronicDetailAccessSales: SalesRepository {

    func preview(
        organizationId: String,
        revisions: BusinessRevisions,
        request: SalesPreviewRequest
    ) async throws -> SalesPreviewResponse {
        throw APIError.transport("Unused test operation")
    }

    func quickSale(
        organizationId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: QuickSaleRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func bulkAddItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkAddSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func bulkUpdateItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkUpdateSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func bulkRemoveItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkRemoveSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func updateCustomer(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: UpdateSaleCustomerRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func getSale(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessSaleDetailResponse {
        return BusinessSaleDetailResponse(sale: ElectronicDetailAccessFixture.sale())
    }

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest
    ) async throws -> ConfirmSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func cancel(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CancelSaleRequest
    ) async throws -> CancelSaleResponse {
        throw APIError.transport("Unused test operation")
    }

}


@MainActor
private final class ElectronicRouteSales: SalesRepository {
    var commandOutcomeStore: SaleCommandOutcomeStore?
    var sale = ElectronicDetailAccessFixture.sale().replacingElectronicDocument(ElectronicDetailAccessFixture.document())
    var calls = 0
    var failure: APIError?
    var handler: (() async throws -> BusinessSaleDetailResponse)?

    func preview(
        organizationId: String,
        revisions: BusinessRevisions,
        request: SalesPreviewRequest
    ) async throws -> SalesPreviewResponse {
        throw APIError.transport("Unused test operation")
    }

    func quickSale(
        organizationId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: QuickSaleRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func bulkAddItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkAddSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func bulkUpdateItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkUpdateSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func bulkRemoveItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkRemoveSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func updateCustomer(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: UpdateSaleCustomerRequest
    ) async throws -> QuickSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func getSale(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessSaleDetailResponse {
        calls += 1
        if let handler { return try await handler() }
        if let failure { throw failure }
        return BusinessSaleDetailResponse(sale: sale)
    }

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest
    ) async throws -> ConfirmSaleResponse {
        throw APIError.transport("Unused test operation")
    }

    func cancel(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CancelSaleRequest
    ) async throws -> CancelSaleResponse {
        throw APIError.transport("Unused test operation")
    }

}

