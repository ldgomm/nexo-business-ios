//
//  BusinessContextDecodingTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 2/6/26.
//

import XCTest
@testable import Nexo_Business

class BusinessContext16CDecodingTests: XCTestCase {
    func testDecodesBackendRealContextShapeAndComputesCompatibilityFields() throws {
        let json = #"""
        {
          "user": { "id": "usr_1", "displayName": "Operador", "email": "op@nexo.test" },
          "organization": {
            "id": "org_1",
            "commercialName": "Altos del Murco",
            "legalName": "Altos del Murco",
            "taxId": "1790000000001",
            "countryCode": "EC"
          },
          "branches": [
            { "id": "br_1", "name": "Matriz", "code": "001", "status": "active" }
          ],
          "activeBranchId": "br_1",
          "activities": [
            {
              "id": "act_1",
              "activityType": "restaurant",
              "workflowMode": "quick_sale",
              "status": "active",
              "requiresScheduling": false
            }
          ],
          "activeModules": ["core.sales", "core.cash"],
          "effectivePermissions": ["sales.create", "cash.open"],
          "catalogRevision": "catrev_1",
          "taxConfigurationRevision": "taxrev_1",
          "moduleReadiness": {
            "core.sales": { "status": "ready", "blockers": [], "warnings": [] }
          },
          "environment": "staging",
          "serverTime": "2026-05-29T00:00:00Z"
        }
        """#.data(using: .utf8)!

        let context = try JSONDecoder.nexoDefault.decode(BusinessContextResponse.self, from: json)

        XCTAssertEqual(context.activeBranchId, "br_1")
        XCTAssertEqual(context.revisions.catalogRevision, "catrev_1")
        XCTAssertEqual(context.revisions.taxConfigurationRevision, "taxrev_1")
        XCTAssertEqual(context.readiness.status, "ready")
        XCTAssertEqual(context.activities.first?.code, "restaurant")
        XCTAssertEqual(context.activities.first?.name, "Restaurant")
        XCTAssertTrue(context.capabilities.sales.canCreate)
        XCTAssertTrue(context.capabilities.sales.canPreview)
        XCTAssertTrue(context.capabilities.cash.canOpen)
        XCTAssertFalse(context.capabilities.cash.canClose)
    }

    func testDecodesBackend17GBusinessCapabilities() throws {
        let json = #"""
        {
          "user": { "id": "usr_1", "displayName": "Cajero", "email": "cashier@nexo.test" },
          "organization": {
            "id": "org_1",
            "commercialName": "Altos del Murco",
            "legalName": "Altos del Murco",
            "taxId": "1790000000001",
            "countryCode": "EC"
          },
          "branches": [
            { "id": "br_1", "name": "Matriz", "code": "001", "status": "active" }
          ],
          "activities": [
            {
              "id": "act_1",
              "activityType": "restaurant",
              "workflowMode": "quick_sale",
              "status": "active"
            }
          ],
          "activeModules": ["core.sales", "core.cash", "core.reports", "core.customers"],
          "effectivePermissions": ["sales.create", "cash.session.open", "reports.dashboard.view", "customers.view"],
          "capabilities": {
            "sales": {
              "canView": true,
              "canCreate": true,
              "canPreview": true,
              "canConfirm": true,
              "canCancel": false
            },
            "cash": {
              "canViewCurrent": true,
              "canViewHistory": false,
              "canOpen": true,
              "canClose": true,
              "canRegisterInflow": true,
              "canRegisterOutflow": false,
              "canAdjust": false
            },
            "payments": {
              "canView": true,
              "canCollect": true,
              "canRegister": true,
              "canMarkAsCredit": true,
              "canRefund": false,
              "canReverse": false
            },
            "receivables": {
              "canView": true,
              "canCreate": false,
              "canRegisterPayment": false,
              "canCollect": false
            },
            "documents": {
              "canView": true,
              "canGenerateInternalTicket": true,
              "canRegisterPhysicalSaleNote": true,
              "canIssueElectronicInvoice": false,
              "canDownloadPdf": false,
              "canDownloadXml": false
            },
            "reports": {
              "canViewDashboard": true,
              "canViewToday": true,
              "canViewSales": true,
              "canViewCash": true,
              "canViewTax": false,
              "canViewDocuments": true
            },
            "catalog": {
              "canView": true,
              "canManageLocal": false,
              "canChangePrice": false,
              "canChangeTaxProfile": false
            },
            "customers": {
              "canView": true,
              "canCreate": false,
              "canUpdate": false
            },
            "inventory": {
              "canView": false,
              "canViewMovements": false,
              "canAdjust": false
            }
          },
          "revisions": {
            "catalogRevision": "catrev_altos_staging_1",
            "taxConfigurationRevision": "taxrev_altos_staging_3"
          },
          "readiness": {
            "status": "ready",
            "score": 100,
            "blockers": [],
            "warnings": []
          }
        }
        """#.data(using: .utf8)!

        let context = try JSONDecoder.nexoDefault.decode(BusinessContextResponse.self, from: json)
        let gate = BusinessCapabilityGate(capabilities: context.capabilities)

        XCTAssertEqual(context.revisions.catalogRevision, "catrev_altos_staging_1")
        XCTAssertEqual(context.revisions.taxConfigurationRevision, "taxrev_altos_staging_3")
        XCTAssertTrue(context.capabilities.sales.canCreate)
        XCTAssertTrue(context.capabilities.cash.canOpen)
        XCTAssertTrue(context.capabilities.cash.canClose)
        XCTAssertTrue(context.capabilities.documents.canGenerateInternalTicket)
        XCTAssertTrue(context.capabilities.reports.canViewToday)
        XCTAssertTrue(context.capabilities.customers.canView)
        XCTAssertFalse(context.capabilities.inventory.canView)
        XCTAssertTrue(gate.canAccessSales)
        XCTAssertTrue(gate.canAccessCash)
        XCTAssertTrue(gate.canAccessToday)
        XCTAssertTrue(gate.canAccessHistory)
        XCTAssertTrue(gate.canAccessCustomers)
        XCTAssertFalse(gate.canAccessInventory)
    }
}


@MainActor
final class BusinessTodayScopedDiscoveryTests: XCTestCase {
    private func context(
        branch: String? = "branch", status: String = "active",
        modules: Set<ModuleCode> = [.coreReports], permissions: Set<String> = []
    ) -> BusinessContextResponse {
        BusinessContextResponse(
            user: BusinessUser(id: "user", displayName: "Prueba", email: ""),
            organization: BusinessOrganization(id: "org", commercialName: "Prueba", legalName: "Prueba", taxId: "", countryCode: "EC"),
            branches: [BusinessBranch(id: "branch", name: "Matriz", code: nil, status: status)],
            activities: [], activeModules: modules, effectivePermissions: permissions,
            revisions: BusinessRevisions(catalogRevision: "catalog", taxConfigurationRevision: "tax"),
            readiness: BusinessReadiness(status: "ready", score: 100, blockers: [], warnings: []),
            activeBranchId: branch
        )
    }

    private func repository(_ stub: TodayDiscoveryAPIStub) -> BusinessContextAPIRepository {
        BusinessContextAPIRepository(apiClient: stub, now: { Date(timeIntervalSince1970: 1792843200) })
    }

    func testAuthorizedBranchReadShowsOnlyTodayWithoutGlobalPermission() async throws {
        let original=context();let api=TodayDiscoveryAPIStub(context: original)
        let result=try await repository(api).getContext(organizationId: "org")
        XCTAssertTrue(result.capabilities.reports.canViewToday)
        XCTAssertTrue(BusinessCapabilityGate(capabilities: result.capabilities).canAccessToday)
        XCTAssertEqual(result.effectivePermissions, original.effectivePermissions)
        XCTAssertFalse(result.capabilities.reports.canViewDashboard)
        XCTAssertFalse(result.capabilities.reports.canViewSales)
        XCTAssertFalse(result.capabilities.reports.canViewCash)
        XCTAssertFalse(result.capabilities.reports.canViewDocuments)
        XCTAssertFalse(result.capabilities.sales.canCreate)
        XCTAssertFalse(result.capabilities.cash.canOpen)
        XCTAssertFalse(result.capabilities.payments.canCollect)
        XCTAssertEqual(result.branches, original.branches)
        XCTAssertEqual(result.revisions, original.revisions)
        XCTAssertEqual(api.dailyHeaders?[BusinessHeaders.organizationId], "org")
        XCTAssertEqual(api.dailyQuery.first(where: { $0.name == "branchId" })?.value, "branch")
        XCTAssertEqual(api.dailyQuery.filter({ $0.name == "date" }).count, 1)
    }

    func testFieldDenialDoesNotCreateTodayAccess() async throws {
        let original=context();let api=TodayDiscoveryAPIStub(context: original)
        api.dailyFailure=APIError.server(statusCode:403,code:"DAILY_REPORT_SCOPE_DENIED",message:"Denegado",requestId:nil)
        let result=try await repository(api).getContext(organizationId:"org")
        XCTAssertEqual(result,original)
    }

    func testExpiredSessionPropagatesUnauthorized() async {
        let api=TodayDiscoveryAPIStub(context:context())
        api.dailyFailure=APIError.server(statusCode:401,code:"ACCESS_TOKEN_INVALID",message:"Sesión vencida",requestId:nil)
        do { _=try await repository(api).getContext(organizationId:"org");XCTFail("Expected unauthorized") }
        catch let error as APIError { XCTAssertTrue(error.isUnauthorized) }
        catch { XCTFail("Unexpected error") }
    }

    func testMissingTokenPropagatesWithoutHint() async {
        let api=TodayDiscoveryAPIStub(context:context());api.dailyFailure=APIError.missingAccessToken
        do { _=try await repository(api).getContext(organizationId:"org");XCTFail("Expected missing token") }
        catch let error as APIError { XCTAssertEqual(error,.missingAccessToken) }
        catch { XCTFail("Unexpected error") }
    }

    func testCancellationDuringDiscoveryPropagates() async {
        let api=TodayDiscoveryAPIStub(context:context());api.dailyFailure=CancellationError()
        do { _=try await repository(api).getContext(organizationId:"org");XCTFail("Expected cancellation") }
        catch is CancellationError {} catch { XCTFail("Unexpected error") }
    }

    func testUnavailableOrMalformedReportDoesNotCreateHint() async throws {
        for failure in [APIError.transport("Unavailable"),APIError.decodingFailed("Invalid response")] {
            let original=context();let api=TodayDiscoveryAPIStub(context:original);api.dailyFailure=failure
            let result=try await repository(api).getContext(organizationId:"org")
            XCTAssertEqual(result,original)
        }
    }

    func testWrongBranchAndWrongDateDoNotCreateHint() async throws {
        for wrongBranch in [true,false] {
            let original=context();let api=TodayDiscoveryAPIStub(context:original)
            if wrongBranch { api.responseBranch="other" } else { api.responseDate="2000-01-01" }
            let result=try await repository(api).getContext(organizationId:"org")
            XCTAssertEqual(result,original)
        }
    }

    func testUnknownMissingOrInactiveBranchNeverDispatchesDailyRead() async throws {
        for original in [context(branch:nil),context(branch:"other"),context(status:"inactive")] {
            let api=TodayDiscoveryAPIStub(context:original)
            let result=try await repository(api).getContext(organizationId:"org")
            XCTAssertEqual(result,original);XCTAssertEqual(api.dailyReads,0)
        }
    }

    func testDisabledModuleNeverDispatchesDailyRead() async throws {
        let original=context(modules:[]);let api=TodayDiscoveryAPIStub(context:original)
        let result=try await repository(api).getContext(organizationId:"org")
        XCTAssertEqual(result,original);XCTAssertEqual(api.dailyReads,0)
    }

    func testExistingFullAccessDoesNotAddDiscoveryRequests() async throws {
        let original=context(permissions:["*"]);let api=TodayDiscoveryAPIStub(context:original)
        let result=try await repository(api).getContext(organizationId:"org")
        XCTAssertEqual(result,original);XCTAssertEqual(api.dailyReads,0)
    }

    func testInventoryDenialDoesNotPreventAuthorizedTodayRead() async throws {
        let api=TodayDiscoveryAPIStub(context:context(modules:[.coreReports,.coreInventoryBasic]))
        let result=try await repository(api).getContext(organizationId:"org")
        XCTAssertEqual(api.inventoryReads,1);XCTAssertEqual(api.dailyReads,1)
        XCTAssertTrue(result.capabilities.reports.canViewToday);XCTAssertFalse(result.capabilities.inventory.canView)
    }

    func testExistingInventoryAccessDoesNotSkipTodayDiscovery() async throws {
        let original=context().withVerifiedInventoryRead();let api=TodayDiscoveryAPIStub(context:original)
        let result=try await repository(api).getContext(organizationId:"org")
        XCTAssertTrue(result.capabilities.inventory.canView);XCTAssertTrue(result.capabilities.reports.canViewToday)
        XCTAssertEqual(result.effectivePermissions,original.effectivePermissions)
    }

    func testRefreshAfterRevocationDoesNotReusePreviousHint() async throws {
        let original=context();let api=TodayDiscoveryAPIStub(context:original);let repo=repository(api)
        let first=try await repo.getContext(organizationId:"org")
        XCTAssertTrue(first.capabilities.reports.canViewToday)
        api.dailyFailure=APIError.server(statusCode:403,code:nil,message:"Denegado",requestId:nil)
        let refreshed=try await repo.getContext(organizationId:"org")
        XCTAssertEqual(refreshed,original);XCTAssertFalse(refreshed.capabilities.reports.canViewToday)
    }

    func testWrongOrganizationContextCannotDispatchProbes() async {
        let api=TodayDiscoveryAPIStub(context:context())
        do { _=try await repository(api).getContext(organizationId:"other");XCTFail("Expected organization mismatch") }
        catch let error as APIError { if case .decodingFailed = error {} else { XCTFail("Unexpected error") } }
        catch { XCTFail("Unexpected error") }
        XCTAssertEqual(api.dailyReads,0);XCTAssertEqual(api.inventoryReads,0)
    }

    func testTodayHintCannotChangeTheSelectedBranch() {
        let original=context()
        XCTAssertEqual(original.withVerifiedTodayRead(branchId:"other"),original)
    }
}

private final class TodayDiscoveryAPIStub: APIClient, @unchecked Sendable {
    let context: BusinessContextResponse
    var dailyFailure: Error?
    var responseBranch: String?
    var responseDate: String?
    var dailyReads=0
    var inventoryReads=0
    var dailyHeaders: [String:String]?
    var dailyQuery: [URLQueryItem]=[]
    init(context: BusinessContextResponse) { self.context=context }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        if request.path == "/api/v1/business/context" { return context as! Response }
        if request.path == BusinessInventoryRoutes.stock {
            inventoryReads+=1
            throw APIError.server(statusCode:403,code:nil,message:"Denegado",requestId:nil)
        }
        guard request.path == BusinessDailyReportRoutes.daily else { throw APIError.invalidURL }
        dailyReads+=1;dailyHeaders=request.headers;dailyQuery=request.queryItems
        if let dailyFailure { throw dailyFailure }
        let day=request.queryItems.first(where: { $0.name == "date" })?.value ?? ""
        return BusinessDailyReportResponse(report:BusinessDailyReport(
            businessDate:responseDate ?? day,branchId:responseBranch ?? "branch"
        )) as! Response
    }
}

@MainActor
final class BusinessSalesScopedDiscoveryTests: XCTestCase {
    func testAuthorizedDiscoveryExposesOnlyBranchHistory() async throws {
        let api = ScopedSalesAPIStub()
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(result.hasVerifiedSalesRead(for: "branch"))
        XCTAssertFalse(result.hasVerifiedSalesRead(for: "other"))
        XCTAssertEqual(result.capabilities, api.context.capabilities)
        XCTAssertEqual(result.effectivePermissions, [])
        let gate = BusinessCapabilityGate(capabilities: result.capabilities, verifiedSalesRead: result.hasVerifiedSalesRead(for: "branch"))
        let navigation = BusinessNavigationComposition(moduleGate: ModuleGate(activeModules: result.activeModules), capabilityGate: gate)
        XCTAssertTrue(navigation.showsHistory)
        XCTAssertFalse(navigation.showsSales); XCTAssertFalse(navigation.showsToday)
        XCTAssertFalse(navigation.showsCash); XCTAssertFalse(navigation.showsReports)
        let roles = BusinessRoleCapabilityNavigation(context: result)
        XCTAssertEqual(roles.orderedDestinations, [.history])
        XCTAssertTrue(roles.authorisedPendingScopes.isEmpty)
        XCTAssertEqual(api.listQueries.first?.first(where: { $0.name == "branchId" })?.value, "branch")
        XCTAssertEqual(api.listQueries.first?.first(where: { $0.name == "limit" })?.value, "1")
        XCTAssertEqual(api.listOrganizations, ["org"])
    }
    func testAuthorizedEmptyListStillDiscoversHistory() async throws {
        let api = ScopedSalesAPIStub(); api.rows = []
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(result.hasVerifiedSalesRead(for: "branch"))
    }
    func testFieldRestrictedListNeverCreatesHint() async throws {
        let api = ScopedSalesAPIStub(); api.listFailure = scopedSalesDenial(403)
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertEqual(result, api.context)
    }
    func testUnauthorizedAndMissingTokenPropagate() async {
        for failure in [scopedSalesDenial(401), APIError.missingAccessToken] {
            let api = ScopedSalesAPIStub(); api.listFailure = failure
            do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Expected authentication failure") }
            catch let error as APIError { XCTAssertTrue(error.isUnauthorized || error == .missingAccessToken) }
            catch { XCTFail("Unexpected failure") }
        }
    }
    func testCancellationPropagates() async {
        let api = ScopedSalesAPIStub(); api.listFailure = CancellationError()
        do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Expected cancellation") }
        catch is CancellationError {} catch { XCTFail("Unexpected failure") }
    }
    func testTransportAndDecodeFailureDoNotCreateHint() async throws {
        for failure in [APIError.transport("Unavailable"), .decodingFailed("Malformed")] {
            let api = ScopedSalesAPIStub(); api.listFailure = failure
            let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertEqual(result, api.context)
        }
    }
    func testForeignBranchOrganizationAndActivityCannotCreateHint() async throws {
        for sale in [scopedSalesRow(branch: "other"), scopedSalesRow(organization: "other"), scopedSalesRow(activity: "other")] {
            let api = ScopedSalesAPIStub(); api.rows = [sale]
            let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(result.hasVerifiedSalesRead(for: "branch"))
        }
    }
    func testBlankIdentityAndOverLimitResponseCannotCreateHint() async throws {
        for rows in [[scopedSalesRow(id: " ")], [scopedSalesRow(), scopedSalesRow(id: "second")]] {
            let api = ScopedSalesAPIStub(); api.rows = rows
            let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(result.hasVerifiedSalesRead(for: "branch"))
        }
    }
    func testMissingInactiveUnknownAndDuplicateBranchMakeNoSalesRequest() async throws {
        for context in [scopedSalesContext(branch: nil), scopedSalesContext(branch: "other"),
                        scopedSalesContext(status: "inactive"), scopedSalesContext(duplicateBranch: true)] {
            let api = ScopedSalesAPIStub(context: context)
            _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertTrue(api.listQueries.isEmpty)
        }
    }
    func testMissingModuleCannotDiscoverOrDisplayHistory() async throws {
        let context = scopedSalesContext(modules: [])
        let api = ScopedSalesAPIStub(context: context)
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertEqual(result, context); XCTAssertTrue(api.listQueries.isEmpty)
        XCTAssertEqual(context.withVerifiedSalesRead(branchId: "branch"), context)
        let navigation = BusinessNavigationComposition(moduleGate: ModuleGate(activeModules: []),
            capabilityGate: BusinessCapabilityGate(capabilities: context.capabilities, verifiedSalesRead: true))
        XCTAssertFalse(navigation.showsHistory)
    }
    func testExistingGlobalReadDoesNotProbeSales() async throws {
        let context = scopedSalesContext(permissions: ["business.sales.view"])
        let api = ScopedSalesAPIStub(context: context)
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertEqual(result, context); XCTAssertTrue(api.listQueries.isEmpty)
    }
    func testRefreshAfterRevocationDropsPriorHint() async throws {
        let api = ScopedSalesAPIStub(); let repository = BusinessContextAPIRepository(apiClient: api)
        let first = try await repository.getContext(organizationId: "org")
        XCTAssertTrue(first.hasVerifiedSalesRead(for: "branch"))
        api.listFailure = scopedSalesDenial(403)
        let next = try await repository.getContext(organizationId: "org")
        XCTAssertFalse(next.hasVerifiedSalesRead(for: "branch"))
    }
    func testWrongOrganizationCannotDispatchSalesProbe() async {
        let api = ScopedSalesAPIStub()
        do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "other"); XCTFail("Expected mismatch") }
        catch {}
        XCTAssertTrue(api.listQueries.isEmpty)
    }
    func testServerCannotInjectLocalHintThroughDecodedContext() throws {
        let data = #"{"user":{"id":"user","displayName":"Prueba","email":""},"organization":{"id":"org","commercialName":"Prueba","legalName":"Prueba","taxId":"","countryCode":"EC"},"branches":[{"id":"branch","name":"Matriz","status":"active"}],"activeBranchId":"branch","activeModules":["core.sales"],"effectivePermissions":[],"verifiedSalesReadBranchId":"branch"}"#.data(using: .utf8)!
        let context = try JSONDecoder.nexoDefault.decode(BusinessContextResponse.self, from: data)
        XCTAssertNil(context.verifiedSalesReadBranchId)
        XCTAssertFalse(context.hasVerifiedSalesRead(for: "branch"))
    }
    func testInventoryAndTodayDenialsDoNotBlockAuthorizedHistory() async throws {
        let api = ScopedSalesAPIStub(context: scopedSalesContext(modules: [.coreSales, .coreInventoryBasic, .coreReports]))
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(result.hasVerifiedSalesRead(for: "branch"))
        XCTAssertFalse(result.capabilities.inventory.canView); XCTAssertFalse(result.capabilities.reports.canViewToday)
    }
}

@MainActor
final class BusinessSalesScopedReadLifetimeTests: XCTestCase {
    private func history(_ api: ScopedSalesAPIStub, hint: String? = "branch", current: @escaping () -> Bool = { true }) -> SalesHistoryViewModel {
        SalesHistoryViewModel(organizationId: "org", branchId: "branch", revisions: scopedSalesRevisions,
            effectivePermissions: [], historyRepository: SalesHistoryAPIRepository(apiClient: api),
            documentsRepository: MockBusinessDocumentsRepository(), scopedReadBranchId: hint, isContextCurrent: current)
    }
    private func detail(_ api: ScopedSalesAPIStub, hint: String? = "branch", branch: String? = "branch") -> SaleDetailViewModel {
        SaleDetailViewModel(organizationId: "org", saleId: "sale", revisions: scopedSalesRevisions,
            effectivePermissions: [], salesRepository: SalesAPIRepository(apiClient: api),
            readBranchId: branch, scopedReadBranchId: hint).makeNativeReadModel()
    }
    func testHistoryUsesFreshReadWithoutGlobalPermissions() async {
        let api = ScopedSalesAPIStub(); let model = history(api)
        XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.sales.isEmpty)
        await model.load()
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(model.sales.map(\.id), ["sale"])
        XCTAssertEqual(api.listQueries.last?.first(where: { $0.name == "limit" })?.value, "25")
        XCTAssertTrue(model.effectivePermissions.isEmpty)
    }
    func testNoHintAndMismatchedHintCannotRead() async {
        for hint in [nil as String?, "other", " "] {
            let api = ScopedSalesAPIStub(); let model = history(api, hint: hint)
            await model.load(); XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(api.listQueries.isEmpty)
        }
    }
    func testInactiveParentCannotReadScopedHistory() async {
        let api = ScopedSalesAPIStub(); let model = history(api, current: { false })
        await model.load(); XCTAssertTrue(api.listQueries.isEmpty); XCTAssertTrue(model.sales.isEmpty)
    }
    func testFieldDenialAndExpiredSessionConcealHistory() async {
        for status in [403, 401] {
            let api = ScopedSalesAPIStub(); let model = history(api)
            await model.load(); XCTAssertTrue(model.hasAuthorizedRead)
            api.listFailure = scopedSalesDenial(status); await model.load()
            XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.hasAuthorizedRead)
            XCTAssertTrue(model.sales.isEmpty); XCTAssertNil(model.total); XCTAssertNil(model.selectedSale)
        }
    }
    func testForeignRowsCannotPublishThroughScopedHistory() async {
        for row in [scopedSalesRow(branch: "foreign"), scopedSalesRow(organization: "foreign")] {
            let api = ScopedSalesAPIStub(); api.rows = [row]; let model = history(api)
            await model.load(); XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.sales.isEmpty)
        }
    }
    func testSuspendRequiresAnotherAuthorizedRead() async {
        let api = ScopedSalesAPIStub(); let model = history(api); await model.load()
        model.suspend(); XCTAssertTrue(model.sales.isEmpty); XCTAssertFalse(model.hasAuthorizedRead)
        api.listFailure = scopedSalesDenial(403); await model.resume()
        XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.sales.isEmpty)
    }
    func testContextInvalidationConcealsRowsAndChildren() async throws {
        let api = ScopedSalesAPIStub(); let model = history(api); await model.load()
        XCTAssertTrue(model.select(try XCTUnwrap(model.sales.first)))
        let child = try XCTUnwrap(model.makeSelectedSaleDetailViewModel(salesRepository: SalesAPIRepository(apiClient: api))).makeNativeReadModel()
        await child.load(); XCTAssertTrue(child.hasAuthorizedRead)
        model.invalidateContext()
        XCTAssertTrue(model.sales.isEmpty); XCTAssertNil(child.sale); XCTAssertFalse(child.contextIsCurrent)
    }
    func testSelectedDetailReadsActualEndpointWithoutWriteAuthority() async throws {
        let api = ScopedSalesAPIStub(); let model = history(api); await model.load()
        XCTAssertTrue(model.select(try XCTUnwrap(model.sales.first)))
        let child = try XCTUnwrap(model.makeSelectedSaleDetailViewModel(salesRepository: SalesAPIRepository(apiClient: api))).makeNativeReadModel()
        XCTAssertNil(child.sale)
        await child.load(); XCTAssertTrue(child.hasAuthorizedRead); XCTAssertEqual(api.detailReads, 1)
        XCTAssertEqual(child.sale?.id, "sale"); XCTAssertTrue(child.effectivePermissions.isEmpty)
        XCTAssertFalse(child.canConfirm); XCTAssertFalse(child.canCancel); XCTAssertFalse(child.canEditSale)
        XCTAssertFalse(child.canCollect); XCTAssertFalse(child.canIssueElectronicInvoice(for: scopedSalesRow()))
        _ = await child.confirm(); await child.cancel()
        XCTAssertEqual(api.writeCalls, 0)
    }
    func testNoAuthorizedListCannotManufactureDetailRead() async {
        let api = ScopedSalesAPIStub(); let model = history(api)
        let child = model.makeSaleDetailViewModel(for: scopedSalesRow(), salesRepository: SalesAPIRepository(apiClient: api)).makeNativeReadModel()
        await child.load(); XCTAssertNil(child.sale); XCTAssertEqual(api.detailReads, 0)
    }
    func testDetailDenialRetiresParentSelectionAndRows() async throws {
        let api = ScopedSalesAPIStub(); let model = history(api); await model.load()
        XCTAssertTrue(model.select(try XCTUnwrap(model.sales.first)))
        let child = try XCTUnwrap(model.makeSelectedSaleDetailViewModel(salesRepository: SalesAPIRepository(apiClient: api))).makeNativeReadModel()
        api.detailFailure = scopedSalesDenial(403); await child.load()
        XCTAssertNil(child.sale); XCTAssertTrue(model.isAccessDenied); XCTAssertTrue(model.sales.isEmpty); XCTAssertNil(model.selectedSale)
    }
    func testDetailRequiresMatchingNonblankBranchHint() async {
        for pair in [(nil as String?, "branch" as String?), ("other", "branch"), ("branch", nil), (" ", " ")] {
            let api = ScopedSalesAPIStub(); let model = detail(api, hint: pair.0, branch: pair.1)
            await model.load(); XCTAssertNil(model.sale); XCTAssertEqual(api.detailReads, 0)
        }
    }
    func testDetailForeignBranchOrganizationAndIdentityCannotPublish() async {
        for row in [scopedSalesRow(branch: "foreign"), scopedSalesRow(organization: "foreign"), scopedSalesRow(id: "other")] {
            let api = ScopedSalesAPIStub(); api.detailRow = row; let model = detail(api)
            await model.load(); XCTAssertNil(model.sale); XCTAssertFalse(model.hasAuthorizedRead)
        }
    }
    func testDetailRefreshRevocationDropsPreviouslyVisibleSale() async {
        let api = ScopedSalesAPIStub(); let model = detail(api); await model.load()
        XCTAssertTrue(model.hasAuthorizedRead)
        api.detailFailure = scopedSalesDenial(401); await model.refresh()
        XCTAssertNil(model.sale); XCTAssertTrue(model.isAccessDenied)
    }
    func testHistoryRefreshFailureCannotKeepScopedSnapshot() async {
        let api = ScopedSalesAPIStub(); let model = history(api); await model.load()
        api.listFailure = APIError.transport("Unavailable"); await model.load()
        XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.sales.isEmpty)
    }
    func testFilterChangeRetiresScopedSelection() async throws {
        let api = ScopedSalesAPIStub(); let model = history(api); await model.load()
        XCTAssertTrue(model.select(try XCTUnwrap(model.sales.first)))
        model.query = "other"
        XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.sales.isEmpty); XCTAssertNil(model.selectedSale)
    }
}

private var scopedSalesRevisions: BusinessRevisions { BusinessRevisions(catalogRevision: "catalog", taxConfigurationRevision: "tax") }
private func scopedSalesDenial(_ status: Int) -> APIError {
    APIError.server(statusCode: status, code: status == 401 ? "ACCESS_TOKEN_INVALID" : "SALES_SCOPE_DENIED", message: "Denegado", requestId: nil)
}
private func scopedSalesRow(id: String = "sale", organization: String = "org", branch: String = "branch", activity: String = "activity") -> BusinessSale {
    BusinessSale(id: id, organizationId: organization, branchId: branch, activityId: activity,
        status: "draft", paymentStatus: "unpaid", documentStatus: "not_required",
        totals: BusinessSaleTotals(subtotalWithoutTaxes: MoneyAmount(amount: "12.00"), discountTotal: MoneyAmount(amount: "0.00"),
            taxTotal: MoneyAmount(amount: "0.00"), grandTotal: MoneyAmount(amount: "12.00")))
}
private func scopedSalesContext(branch: String? = "branch", status: String = "active", duplicateBranch: Bool = false,
    modules: Set<ModuleCode> = [.coreSales], permissions: Set<String> = []) -> BusinessContextResponse {
    let branchRow = BusinessBranch(id: "branch", name: "Matriz", code: nil, status: status)
    return BusinessContextResponse(user: BusinessUser(id: "user", displayName: "Prueba", email: ""),
        organization: BusinessOrganization(id: "org", commercialName: "Prueba", legalName: "Prueba", taxId: "", countryCode: "EC"),
        branches: duplicateBranch ? [branchRow, branchRow] : [branchRow], activities: [], activeModules: modules,
        effectivePermissions: permissions, revisions: scopedSalesRevisions,
        readiness: BusinessReadiness(status: "ready", score: 100, blockers: [], warnings: []),
        activeBranchId: branch, activeActivityId: "activity")
}
private final class ScopedSalesAPIStub: APIClient, @unchecked Sendable {
    let context: BusinessContextResponse
    var rows: [BusinessSale] = [scopedSalesRow()]
    var detailRow = scopedSalesRow()
    var listFailure: Error?
    var detailFailure: Error?
    var listQueries: [[URLQueryItem]] = []
    var listOrganizations: [String] = []
    var detailReads = 0
    var writeCalls = 0
    init(context: BusinessContextResponse = scopedSalesContext()) { self.context = context }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        if request.path == "/api/v1/business/context" { return context as! Response }
        if request.path == BusinessInventoryRoutes.stock || request.path == BusinessDailyReportRoutes.daily {
            throw scopedSalesDenial(403)
        }
        if request.path == BusinessSalesHistoryRoutes.sales {
            listQueries.append(request.queryItems)
            listOrganizations.append(request.headers[BusinessHeaders.organizationId] ?? "")
            if let listFailure { throw listFailure }
            return BusinessSalesHistoryResponse(sales: rows, total: rows.count, hasMore: false) as! Response
        }
        if request.path == BusinessSalesRoutes.detail(saleId: "sale") {
            detailReads += 1
            if let detailFailure { throw detailFailure }
            return BusinessSaleDetailResponse(sale: detailRow) as! Response
        }
        writeCalls += 1
        throw APIError.invalidURL
    }
}

@MainActor
final class BusinessCashScopedDiscoveryTests: XCTestCase {
    func testAuthorizedDiscoveryEnablesOnlyCashForSelectedBranch() async throws {
        let api = ScopedCashAPIStub()
        let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(context.hasVerifiedCashRead(for: "branch")); XCTAssertFalse(context.hasVerifiedCashRead(for: "other"))
        XCTAssertEqual(context.capabilities, api.context.capabilities); XCTAssertTrue(context.effectivePermissions.isEmpty)
        let gate = BusinessCapabilityGate(capabilities: context.capabilities, verifiedCashRead: context.hasVerifiedCashRead(for: "branch"))
        let nav = BusinessNavigationComposition(moduleGate: ModuleGate(activeModules: context.activeModules), capabilityGate: gate)
        XCTAssertTrue(nav.showsCash); XCTAssertFalse(nav.showsToday); XCTAssertFalse(nav.showsHistory)
        XCTAssertFalse(nav.showsSales); XCTAssertFalse(nav.showsReports); XCTAssertFalse(gate.canViewCash)
        let role = BusinessRoleCapabilityNavigation(context: context)
        XCTAssertEqual(role.orderedDestinations, [.cash]); XCTAssertTrue(role.authorisedPendingScopes.isEmpty)
        XCTAssertEqual(api.listLimits, [1]); XCTAssertEqual(api.listBranches, ["branch"])
        XCTAssertEqual(api.organizations, ["org"]); XCTAssertEqual(api.currentReads, 0)
    }
    func testRecognizedEmptySessionsPermitDiscovery() async throws {
        let api = ScopedCashAPIStub(); api.sessions = []
        let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(context.hasVerifiedCashRead(for: "branch"))
    }
    func testForbiddenFieldScopeDoesNotCreateHint() async throws {
        let api = ScopedCashAPIStub(); api.listFailure = scopedCashDenial(403)
        let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertEqual(context, api.context)
    }
    func testAuthenticationFailuresPropagate() async {
        for failure in [scopedCashDenial(401), APIError.missingAccessToken] {
            let api = ScopedCashAPIStub(); api.listFailure = failure
            do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Expected authentication failure") }
            catch let error as APIError { XCTAssertTrue(error.isUnauthorized || error == .missingAccessToken) }
            catch { XCTFail("Unexpected error") }
        }
    }
    func testCancellationPropagates() async {
        let api = ScopedCashAPIStub(); api.listFailure = CancellationError()
        do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Expected cancellation") }
        catch is CancellationError {} catch { XCTFail("Unexpected error") }
    }
    func testTransportAndDecodeFailuresCannotCreateHint() async throws {
        for failure in [APIError.transport("offline"), .decodingFailed("bad envelope")] {
            let api = ScopedCashAPIStub(); api.listFailure = failure
            let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertEqual(context, api.context)
        }
    }
    func testForeignBranchOrOrganizationCannotCreateHint() async throws {
        for session in [scopedCashSession(branch: "other"), scopedCashSession(organization: "other")] {
            let api = ScopedCashAPIStub(); api.sessions = [session]
            let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(context.hasVerifiedCashRead(for: "branch"))
        }
    }
    func testBlankIdentityInvalidAmountAndOverLimitDoNotCreateHint() async throws {
        for rows in [[scopedCashSession(id: " ")], [scopedCashSession(amount: "NaN")], [scopedCashSession(), scopedCashSession(id: "second")]] {
            let api = ScopedCashAPIStub(); api.sessions = rows
            let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(context.hasVerifiedCashRead(for: "branch"))
        }
    }
    func testMissingInactiveUnknownDuplicateBranchSkipsProbe() async throws {
        for context in [scopedCashContext(branch: nil), scopedCashContext(branch: "other"), scopedCashContext(status: "inactive"), scopedCashContext(duplicate: true)] {
            let api = ScopedCashAPIStub(context: context)
            _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertTrue(api.listLimits.isEmpty)
        }
    }
    func testMissingModuleCannotCreateOrUseHint() async throws {
        let api = ScopedCashAPIStub(context: scopedCashContext(modules: []))
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertEqual(result.withVerifiedCashRead(branchId: "branch"), result); XCTAssertTrue(api.listLimits.isEmpty)
        XCTAssertFalse(BusinessNavigationComposition(moduleGate: ModuleGate(activeModules: []),
            capabilityGate: BusinessCapabilityGate(capabilities: result.capabilities, verifiedCashRead: true)).showsCash)
    }
    func testGlobalCurrentAndHistoryReadSkipProbe() async throws {
        let api = ScopedCashAPIStub(context: scopedCashContext(capabilities: CashCapabilities(canViewCurrent: true, canViewHistory: true)))
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertEqual(result, api.context); XCTAssertTrue(api.listLimits.isEmpty)
    }
    func testRefreshDropsOldHintAfterRevocation() async throws {
        let api = ScopedCashAPIStub(); let repository = BusinessContextAPIRepository(apiClient: api)
        let first = try await repository.getContext(organizationId: "org")
        XCTAssertTrue(first.hasVerifiedCashRead(for: "branch"))
        api.listFailure = scopedCashDenial(403)
        let next = try await repository.getContext(organizationId: "org")
        XCTAssertFalse(next.hasVerifiedCashRead(for: "branch"))
    }
    func testForeignContextSkipsCashProbe() async {
        let api = ScopedCashAPIStub()
        do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "other"); XCTFail("Expected mismatch") } catch {}
        XCTAssertTrue(api.listLimits.isEmpty)
    }
    func testWireContextCannotInjectLocalHint() throws {
        let json = #"{"user":{"id":"user","displayName":"Prueba","email":""},"organization":{"id":"org","commercialName":"Prueba","legalName":"Prueba","taxId":"","countryCode":"EC"},"branches":[{"id":"branch","name":"Matriz","status":"active"}],"activeBranchId":"branch","activeModules":["core.cash"],"effectivePermissions":[],"verifiedCashReadBranchId":"branch"}"#
        let context = try JSONDecoder.nexoDefault.decode(BusinessContextResponse.self, from: Data(json.utf8))
        XCTAssertNil(context.verifiedCashReadBranchId)
    }
    func testOtherReadDenialsDoNotBlockCashDiscovery() async throws {
        let api = ScopedCashAPIStub(context: scopedCashContext(modules: [.coreCash, .coreSales, .coreReports, .coreInventoryBasic]))
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(result.hasVerifiedCashRead(for: "branch")); XCTAssertFalse(result.capabilities.inventory.canView)
        XCTAssertFalse(result.capabilities.reports.canViewToday); XCTAssertFalse(result.hasVerifiedSalesRead(for: "branch"))
    }
}

@MainActor
final class BusinessCashScopedCurrentTests: XCTestCase {
    func testDiscoveryIsNotReusedAsCurrentReadAndNoWritesAreEnabled() async throws {
        let api = ScopedCashAPIStub()
        _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        let model = scopedCashModel(api)
        XCTAssertNil(model.currentSession); XCTAssertFalse(model.hasAuthorizedRead)
        await model.load()
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(api.currentReads, 1)
        XCTAssertFalse(model.canOpen); XCTAssertFalse(model.canClose); XCTAssertFalse(model.canRegisterMovement)
        XCTAssertFalse(model.shouldShowOpenSection); XCTAssertFalse(model.shouldShowCloseSection); XCTAssertFalse(model.shouldShowMovementSection)
        model.prepareCloseConfirmation(); model.prepareMovementConfirmation()
        await model.openCash(); await model.closeCash(); await model.registerMovement()
        XCTAssertEqual(api.writeCalls, 0)
    }
    func testNoHintOrMismatchedHintCannotRead() async {
        for hint in [nil as String?, "other", " "] {
            let api = ScopedCashAPIStub(); let model = scopedCashModel(api, hint: hint)
            await model.load(); XCTAssertFalse(model.hasAuthorizedRead); XCTAssertEqual(api.currentReads, 0)
            XCTAssertNil(model.makeHistoryReadModel())
        }
    }
    func testClosingSessionCanBeReadButCannotOpenOrClose() async {
        let api = ScopedCashAPIStub(); api.current = scopedCashSession(status: "closing")
        let model = scopedCashModel(api, capabilities: CashCapabilities(canViewCurrent: true, canViewHistory: true, canOpen: true, canClose: true))
        await model.load()
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(model.currentSession?.status, "closing")
        XCTAssertFalse(model.canOpen); XCTAssertFalse(model.canClose); XCTAssertFalse(model.canRegisterMovement)
    }
    func testForeignCurrentCannotPublish() async {
        for row in [scopedCashSession(branch: "other"), scopedCashSession(organization: "other"), scopedCashSession(status: "unknown"), scopedCashSession(amount: "NaN")] {
            let api = ScopedCashAPIStub(); api.current = row; let model = scopedCashModel(api)
            await model.load(); XCTAssertNil(model.currentSession); XCTAssertFalse(model.hasAuthorizedRead)
        }
    }
    func testNullCurrentIsAuthorizedEmptyRead() async {
        let api = ScopedCashAPIStub(); api.current = nil; let model = scopedCashModel(api)
        await model.load(); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertNil(model.currentSession); XCTAssertFalse(model.canOpen)
    }
    func testRevokedCurrentConcealsHistoryImmediately() async throws {
        let api = ScopedCashAPIStub(); let model = scopedCashModel(api); let history = try XCTUnwrap(model.makeHistoryReadModel())
        await model.load(); await history.load(); XCTAssertFalse(history.sessions.isEmpty)
        api.currentFailure = scopedCashDenial(401); await model.load()
        XCTAssertTrue(model.isAccessDenied); XCTAssertNil(model.currentSession); XCTAssertTrue(history.sessions.isEmpty)
    }
    func testMovementDenialRetiresCurrentAndAllHistory() async throws {
        let api = ScopedCashAPIStub(); let model = scopedCashModel(api); let history = try XCTUnwrap(model.makeHistoryReadModel())
        await model.load(); await history.load(); let row = try XCTUnwrap(history.sessions.first)
        api.movementFailure = scopedCashDenial(403); await history.select(row)
        XCTAssertTrue(model.isAccessDenied); XCTAssertNil(model.currentSession); XCTAssertTrue(history.sessions.isEmpty); XCTAssertNil(history.selectedSession)
    }
    func testHistoryOnlyPermissionDoesNotRequireCurrentEndpoint() async throws {
        let api = ScopedCashAPIStub(); let model = scopedCashModel(api, hint: nil, capabilities: CashCapabilities(canViewHistory: true))
        let history = try XCTUnwrap(model.makeHistoryReadModel()); await model.load(); await history.load()
        XCTAssertFalse(model.canView); XCTAssertTrue(model.canViewHistory); XCTAssertTrue(history.hasAuthorizedRead); XCTAssertEqual(api.currentReads, 0)
    }
    func testSuspendedParentConcealsHistoryAndRequiresFreshReads() async throws {
        let api = ScopedCashAPIStub(); let model = scopedCashModel(api); let history = try XCTUnwrap(model.makeHistoryReadModel())
        await model.load(); await history.load(); model.suspend()
        XCTAssertTrue(history.sessions.isEmpty); XCTAssertNil(model.currentSession)
        await model.resume(); await history.resume()
        XCTAssertEqual(api.currentReads, 2); XCTAssertEqual(api.listLimits, [20, 20]); XCTAssertTrue(history.hasAuthorizedRead)
    }
}

@MainActor
final class BusinessCashScopedHistoryLifetimeTests: XCTestCase {
    private func model(_ api: ScopedCashAPIStub, context: @escaping () -> Bool = { true }, surface: @escaping () -> Bool = { true },
        generation: @escaping () -> UInt64 = { 0 }, denial: @escaping (APIError) -> Void = { _ in }) -> CashHistoryReadViewModel {
        CashHistoryReadViewModel(organizationId: "org", branchId: "branch", repository: CashAPIRepository(apiClient: api),
            isContextCurrent: context, isSurfaceActive: surface, parentGeneration: generation, onAccessDenied: denial)
    }
    func testHistoryAndSelectedMovementsUseBoundReadRequests() async throws {
        let api = ScopedCashAPIStub(); let value = model(api); await value.load()
        let row = try XCTUnwrap(value.sessions.first); await value.select(row)
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.movementsLoaded); XCTAssertEqual(value.movements, api.movements)
        XCTAssertEqual(api.listLimits, [20]); XCTAssertEqual(api.listBranches, ["branch"])
        XCTAssertEqual(api.movementLimits, [100]); XCTAssertEqual(api.movementSessions, ["session"]); XCTAssertEqual(api.writeCalls, 0)
    }
    func testEmptySessionsAreAuthorizedWithoutSelection() async {
        let api = ScopedCashAPIStub(); api.sessions = []; let value = model(api); await value.load()
        XCTAssertTrue(value.hasAuthorizedRead); XCTAssertTrue(value.sessions.isEmpty); XCTAssertNil(value.selectedSession)
    }
    func testMalformedForeignDuplicateAndOverLimitSessionsStayHidden() async {
        let bad: [[CashSession]] = [[scopedCashSession(branch: "other")], [scopedCashSession(organization: "other")],
            [scopedCashSession(id: " ")], [scopedCashSession(status: "unknown")], [scopedCashSession(amount: "NaN")],
            [scopedCashSession(), scopedCashSession()], (0..<21).map { scopedCashSession(id: "s\($0)") }]
        for rows in bad {
            let api = ScopedCashAPIStub(); api.sessions = rows; let value = model(api); await value.load()
            XCTAssertFalse(value.hasAuthorizedRead); XCTAssertTrue(value.sessions.isEmpty); XCTAssertNotNil(value.errorMessage)
        }
    }
    func testUnauthorizedAndForbiddenHistoryClearPriorRows() async {
        for status in [401, 403] {
            let api = ScopedCashAPIStub(); var denied = false; let value = model(api, denial: { _ in denied = true })
            await value.load(); api.listFailure = scopedCashDenial(status); await value.load()
            XCTAssertTrue(denied); XCTAssertTrue(value.isAccessDenied); XCTAssertTrue(value.sessions.isEmpty); XCTAssertNil(value.selectedSession)
        }
    }
    func testTransportFailureCannotRetainOldRowsOrSelection() async throws {
        let api = ScopedCashAPIStub(); let value = model(api); await value.load(); await value.select(try XCTUnwrap(value.sessions.first))
        api.listFailure = APIError.transport("offline"); await value.load()
        XCTAssertFalse(value.hasAuthorizedRead); XCTAssertTrue(value.sessions.isEmpty); XCTAssertTrue(value.movements.isEmpty); XCTAssertNil(value.selectedSession)
    }
    func testForgedOrUnloadedSelectionCannotRequestMovements() async {
        let api = ScopedCashAPIStub(); let value = model(api)
        await value.select(scopedCashSession()); await value.load(); await value.select(scopedCashSession(id: "other"))
        await value.select(scopedCashSession(amount: "999"))
        XCTAssertTrue(api.movementLimits.isEmpty); XCTAssertNil(value.selectedSession)
    }
    func testForeignSessionBranchOrganizationAndInvalidMovementStayHidden() async throws {
        let bad: [[CashMovement]] = [[scopedCashMovement(session: "other")], [scopedCashMovement(branch: "other")],
            [scopedCashMovement(organization: "other")], [scopedCashMovement(id: " ")], [scopedCashMovement(amount: "NaN")],
            [scopedCashMovement(), scopedCashMovement()], (0..<101).map { scopedCashMovement(id: "m\($0)") }]
        for rows in bad {
            let api = ScopedCashAPIStub(); api.movements = rows; let value = model(api); await value.load()
            await value.select(try XCTUnwrap(value.sessions.first))
            XCTAssertTrue(value.movements.isEmpty); XCTAssertFalse(value.movementsLoaded); XCTAssertNotNil(value.movementErrorMessage)
        }
    }
    func testEmptyMovementsAreVerifiedEmpty() async throws {
        let api = ScopedCashAPIStub(); api.movements = []; let value = model(api); await value.load()
        await value.select(try XCTUnwrap(value.sessions.first))
        XCTAssertTrue(value.movementsLoaded); XCTAssertTrue(value.movements.isEmpty)
        api.envelopeSession = "foreign"; await value.loadMovements()
        XCTAssertFalse(value.movementsLoaded); XCTAssertNotNil(value.movementErrorMessage)
    }
    func testMovementRefreshFailureDropsPriorRows() async throws {
        let api = ScopedCashAPIStub(); let value = model(api); await value.load(); await value.select(try XCTUnwrap(value.sessions.first))
        api.movementFailure = APIError.transport("offline"); await value.loadMovements()
        XCTAssertTrue(value.movements.isEmpty); XCTAssertFalse(value.movementsLoaded); XCTAssertTrue(value.hasAuthorizedRead)
    }
    func testMissingTokenRetiresEntireHistory() async throws {
        let api = ScopedCashAPIStub(); let value = model(api); await value.load(); api.movementFailure = APIError.missingAccessToken
        await value.select(try XCTUnwrap(value.sessions.first)); XCTAssertTrue(value.isAccessDenied); XCTAssertTrue(value.sessions.isEmpty)
    }
    func testSuspendAndResumeRequireFreshHistory() async {
        let api = ScopedCashAPIStub(); let value = model(api); await value.load(); value.suspend()
        XCTAssertTrue(value.sessions.isEmpty); await value.resume(); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(api.listLimits, [20, 20])
    }
    func testInvalidatedContextCannotResume() async {
        let api = ScopedCashAPIStub(); let value = model(api); await value.load(); value.invalidateContext(); await value.resume()
        XCTAssertTrue(value.sessions.isEmpty); XCTAssertEqual(api.listLimits, [20])
    }
    func testInactiveContextAndSurfaceMakeNoRead() async {
        for context in [true, false] {
            let api = ScopedCashAPIStub(); let value = model(api, context: { context }, surface: { !context }); await value.load()
            XCTAssertTrue(api.listLimits.isEmpty)
        }
    }
    func testParentGenerationHidesSelectionBeforeAnyCallback() async throws {
        let api = ScopedCashAPIStub(); var generation: UInt64 = 1; let value = model(api, generation: { generation })
        await value.load(); await value.select(try XCTUnwrap(value.sessions.first)); generation += 1
        XCTAssertTrue(value.sessions.isEmpty); XCTAssertTrue(value.movements.isEmpty); XCTAssertNil(value.selectedSession)
        await value.resume(); XCTAssertTrue(value.hasAuthorizedRead); XCTAssertEqual(api.listLimits, [20, 20])
    }
    func testLateHistoryCannotPublishAfterSuspend() async {
        let api = ScopedCashAPIStub(); let gate = CashScopedHistoryGate(); api.historyGate = gate
        let value = model(api); let task = Task { await value.load() }; await gate.waitUntilStarted()
        value.suspend(); await gate.release(); await task.value
        XCTAssertFalse(value.hasAuthorizedRead); XCTAssertTrue(value.sessions.isEmpty); XCTAssertFalse(value.isLoading)
    }
    func testLateHistoryCannotPublishAfterCancellation() async {
        let api = ScopedCashAPIStub(); let gate = CashScopedHistoryGate(); api.historyGate = gate
        let value = model(api); let task = Task { await value.load() }; await gate.waitUntilStarted()
        task.cancel(); await gate.release(); await task.value
        XCTAssertFalse(value.hasAuthorizedRead); XCTAssertTrue(value.sessions.isEmpty); XCTAssertFalse(value.isLoading)
    }
    func testLateMovementsCannotRestoreClearedSelection() async throws {
        let api = ScopedCashAPIStub(); let gate = CashScopedHistoryGate(); api.movementGate = gate
        let value = model(api); await value.load(); let row = try XCTUnwrap(value.sessions.first)
        let task = Task { await value.select(row) }; await gate.waitUntilStarted(); value.clearSelection()
        await gate.release(); await task.value
        XCTAssertNil(value.selectedSession); XCTAssertTrue(value.movements.isEmpty); XCTAssertFalse(value.isLoadingMovements)
    }
    func testLateHistoryCannotPublishAfterParentChange() async {
        let api = ScopedCashAPIStub(); let gate = CashScopedHistoryGate(); api.historyGate = gate
        var generation: UInt64 = 1; let value = model(api, generation: { generation })
        let task = Task { await value.load() }; await gate.waitUntilStarted(); generation += 1
        await gate.release(); await task.value; XCTAssertFalse(value.hasAuthorizedRead); XCTAssertTrue(value.sessions.isEmpty)
    }
}

private func scopedCashDenial(_ status: Int) -> APIError {
    .server(statusCode: status, code: status == 401 ? "ACCESS_TOKEN_INVALID" : "CASH_SCOPE_DENIED", message: "Denegado", requestId: nil)
}
private func scopedCashSession(id: String = "session", organization: String = "org", branch: String = "branch", status: String = "open", amount: String = "12.00") -> CashSession {
    CashSession(id: id, branchId: branch, status: status, openedAt: nil, closedAt: nil,
        openingAmount: MoneyAmount(amount: amount), countedAmount: nil, expectedAmount: MoneyAmount(amount: amount), organizationId: organization)
}
private func scopedCashMovement(id: String = "movement", organization: String = "org", branch: String = "branch", session: String = "session", amount: String = "12.00") -> CashMovement {
    CashMovement(id: id, cashSessionId: session, type: .inflow, amount: MoneyAmount(amount: amount), note: nil, organizationId: organization, branchId: branch)
}
private func scopedCashContext(branch: String? = "branch", status: String = "active", duplicate: Bool = false,
    modules: Set<ModuleCode> = [.coreCash], capabilities: CashCapabilities = CashCapabilities()) -> BusinessContextResponse {
    let row = BusinessBranch(id: "branch", name: "Matriz", code: nil, status: status)
    return BusinessContextResponse(user: BusinessUser(id: "user", displayName: "Prueba", email: ""),
        organization: BusinessOrganization(id: "org", commercialName: "Prueba", legalName: "Prueba", taxId: "", countryCode: "EC"),
        branches: duplicate ? [row, row] : [row], activities: [], activeModules: modules, effectivePermissions: [],
        capabilities: BusinessCapabilities(cash: capabilities), revisions: scopedSalesRevisions,
        readiness: BusinessReadiness(status: "ready", score: 100, blockers: [], warnings: []), activeBranchId: branch, activeActivityId: "activity")
}
@MainActor
private func scopedCashModel(_ api: ScopedCashAPIStub, hint: String? = "branch", capabilities: CashCapabilities = CashCapabilities()) -> CashDashboardViewModel {
    CashDashboardViewModel(organizationId: "org", branchId: "branch", permissions: [], cashCapabilities: capabilities,
        scopedReadBranchId: hint, cashRepository: CashAPIRepository(apiClient: api)).makeNativeCashModel()
}
private actor CashScopedHistoryGate {
    private var started = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var pending: CheckedContinuation<Void, Never>?
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { waiter = $0 }
    }
    func hold() async {
        await withCheckedContinuation { continuation in
            pending = continuation; started = true; waiter?.resume(); waiter = nil
        }
    }
    func release() { pending?.resume(); pending = nil }
}
private final class ScopedCashAPIStub: APIClient, @unchecked Sendable {
    let context: BusinessContextResponse
    var sessions = [scopedCashSession()]
    var current: CashSession? = scopedCashSession()
    var movements = [scopedCashMovement()]
    var envelopeSession: String? = "session"
    var listFailure: Error?
    var currentFailure: Error?
    var movementFailure: Error?
    var listLimits: [Int] = [], listBranches: [String] = [], organizations: [String] = []
    var movementLimits: [Int] = [], movementSessions: [String] = []
    var currentReads = 0, writeCalls = 0
    var historyGate: CashScopedHistoryGate?
    var movementGate: CashScopedHistoryGate?
    init(context: BusinessContextResponse = scopedCashContext()) { self.context = context }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        guard request.method == .get else { writeCalls += 1; throw APIError.invalidURL }
        if request.path == "/api/v1/business/context" { return context as! Response }
        if request.path == BusinessCashRoutes.sessions {
            listLimits.append(Int(request.queryItems.first(where: { $0.name == "limit" })?.value ?? "") ?? 0)
            listBranches.append(request.queryItems.first(where: { $0.name == "branchId" })?.value ?? "")
            organizations.append(request.headers[BusinessHeaders.organizationId] ?? "")
            if let historyGate { await historyGate.hold() }
            if let listFailure { throw listFailure }
            return CashSessionsResponse(sessions: sessions) as! Response
        }
        if request.path == BusinessCashRoutes.current {
            currentReads += 1
            if let currentFailure { throw currentFailure }
            return CashCurrentSessionResponse(session: current) as! Response
        }
        if request.path.hasPrefix("/api/v1/business/cash/") && request.path.hasSuffix("/movements") {
            movementLimits.append(Int(request.queryItems.first(where: { $0.name == "limit" })?.value ?? "") ?? 0)
            movementSessions.append(String(request.path.split(separator: "/").dropLast().last ?? ""))
            if let movementGate { await movementGate.hold() }
            if let movementFailure { throw movementFailure }
            return CashMovementsResponse(movements: movements, cashSessionId: envelopeSession) as! Response
        }
        throw scopedCashDenial(403)
    }
}


@MainActor
final class BusinessReceivablesScopedDiscoveryTests: XCTestCase {
    func testOnlyReceivablesNavigationIsEnabledByBranchProbe() async throws {
        let api = ScopedReceivablesAPIStub()
        let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(context.hasVerifiedReceivablesRead(for: "branch")); XCTAssertFalse(context.hasVerifiedReceivablesRead(for: "other"))
        XCTAssertEqual(context.capabilities, api.context.capabilities); XCTAssertTrue(context.effectivePermissions.isEmpty)
        let gate = BusinessCapabilityGate(capabilities: context.capabilities, verifiedReceivablesRead: context.hasVerifiedReceivablesRead(for: "branch"))
        let nav = BusinessNavigationComposition(moduleGate: ModuleGate(activeModules: context.activeModules), capabilityGate: gate)
        XCTAssertTrue(nav.showsReceivables); XCTAssertFalse(nav.showsHistory); XCTAssertFalse(nav.showsSales)
        XCTAssertFalse(nav.showsCash); XCTAssertFalse(nav.showsToday); XCTAssertFalse(gate.canViewReceivables)
        let role = BusinessRoleCapabilityNavigation(context: context)
        XCTAssertEqual(role.orderedDestinations, [.receivables]); XCTAssertTrue(role.authorisedPendingScopes.isEmpty)
        XCTAssertEqual(api.reads.map(\.limit), [1]); XCTAssertEqual(api.reads.map(\.branch), ["branch"])
        XCTAssertNil(api.reads[0].status); XCTAssertNil(api.reads[0].customer)
    }
    func testEmptyAuthorizedListPermitsNavigation() async throws {
        let api = ScopedReceivablesAPIStub(); api.rows = []
        let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(context.hasVerifiedReceivablesRead(for: "branch"))
    }
    func testForbiddenFieldScopeCannotCreateNavigationEvidence() async throws {
        let api = ScopedReceivablesAPIStub(); api.failure = scopedReceivablesDenial(403)
        let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertEqual(context, api.context)
    }
    func testAuthenticationFailurePropagates() async {
        for error in [scopedReceivablesDenial(401), APIError.missingAccessToken] {
            let api = ScopedReceivablesAPIStub(); api.failure = error
            do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Missing authentication denial") }
            catch let error as APIError { XCTAssertTrue(error.isUnauthorized || error == .missingAccessToken) }
            catch { XCTFail("Wrong error") }
        }
    }
    func testCancellationPropagates() async {
        let api = ScopedReceivablesAPIStub(); api.failure = CancellationError()
        do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Missing cancellation") }
        catch is CancellationError {} catch { XCTFail("Wrong error") }
    }
    func testTransportAndDecodeFailuresDoNotCreateEvidence() async throws {
        for error in [APIError.transport("offline"), .decodingFailed("invalid")] {
            let api = ScopedReceivablesAPIStub(); api.failure = error
            let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertEqual(result, api.context)
        }
    }
    func testForeignAndIncompleteRowsCannotCreateEvidence() async throws {
        for pair in [("organizationId", "other"), ("branchId", "other"), ("id", ""), ("status", "unknown")] {
            let api = ScopedReceivablesAPIStub(); var row = scopedReceivableRow(); row[pair.0] = pair.1
            api.responseOverride = ["receivables": [row], "total": 1, "hasMore": false]
            let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(result.hasVerifiedReceivablesRead(for: "branch"))
        }
        let api = ScopedReceivablesAPIStub(); api.rows[0].removeValue(forKey: "organizationId")
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertFalse(result.hasVerifiedReceivablesRead(for: "branch"))
    }
    func testMissingInactiveForeignAndDuplicateBranchSkipProbe() async throws {
        for c in [scopedReceivablesContext(branch: nil), scopedReceivablesContext(branch: "other"),
                  scopedReceivablesContext(status: "inactive"), scopedReceivablesContext(duplicate: true)] {
            let api = ScopedReceivablesAPIStub(context: c)
            _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertTrue(api.reads.isEmpty)
        }
    }
    func testMissingModuleCannotCreateOrUseHint() async throws {
        let api = ScopedReceivablesAPIStub(context: scopedReceivablesContext(modules: []))
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertEqual(result.withVerifiedReceivablesRead(branchId: "branch"), result); XCTAssertTrue(api.reads.isEmpty)
        XCTAssertFalse(BusinessNavigationComposition(moduleGate: ModuleGate(activeModules: []),
            capabilityGate: BusinessCapabilityGate(capabilities: result.capabilities, verifiedReceivablesRead: true)).showsReceivables)
    }
    func testGlobalReadSkipsProbe() async throws {
        let api = ScopedReceivablesAPIStub(context: scopedReceivablesContext(capabilities: ReceivableCapabilities(canView: true)))
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertEqual(result, api.context); XCTAssertTrue(api.reads.isEmpty)
    }
    func testRefreshDropsRevokedEvidence() async throws {
        let api = ScopedReceivablesAPIStub(); let repo = BusinessContextAPIRepository(apiClient: api)
        let first = try await repo.getContext(organizationId: "org"); XCTAssertTrue(first.hasVerifiedReceivablesRead(for: "branch"))
        api.failure = scopedReceivablesDenial(403)
        let second = try await repo.getContext(organizationId: "org"); XCTAssertFalse(second.hasVerifiedReceivablesRead(for: "branch"))
    }
    func testForeignContextNeverProbes() async {
        let api = ScopedReceivablesAPIStub()
        do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "other"); XCTFail("Expected mismatch") } catch {}
        XCTAssertTrue(api.reads.isEmpty)
    }
    func testWireCannotInjectLocalEvidence() throws {
        let raw = #"{"user":{"id":"user","displayName":"Prueba","email":""},"organization":{"id":"org","commercialName":"Prueba","legalName":"Prueba","taxId":"","countryCode":"EC"},"branches":[{"id":"branch","name":"Matriz","status":"active"}],"activeBranchId":"branch","activeModules":["core.receivables"],"effectivePermissions":[],"verifiedReceivablesReadBranchId":"branch"}"#
        let context = try JSONDecoder.nexoDefault.decode(BusinessContextResponse.self, from: Data(raw.utf8))
        XCTAssertNil(context.verifiedReceivablesReadBranchId)
    }
    func testOtherReadDenialsDoNotBlockReceivablesDiscovery() async throws {
        let api = ScopedReceivablesAPIStub(context: scopedReceivablesContext(modules: [.coreReceivables, .coreCash, .coreSales, .coreReports, .coreInventoryBasic]))
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(result.hasVerifiedReceivablesRead(for: "branch")); XCTAssertFalse(result.hasVerifiedCashRead(for: "branch"))
        XCTAssertFalse(result.hasVerifiedSalesRead(for: "branch")); XCTAssertFalse(result.capabilities.inventory.canView)
        XCTAssertFalse(result.capabilities.reports.canViewToday)
    }
}

@MainActor
final class BusinessReceivablesScopedListTests: XCTestCase {
    func testDiscoveryRequiresFreshListAndNeverEnablesCollection() async throws {
        let api = ScopedReceivablesAPIStub()
        _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        let model = scopedReceivablesModel(api); XCTAssertFalse(model.hasAuthorizedRead)
        await model.resume(); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(model.receivables.count, 1)
        XCTAssertEqual(api.reads.map(\.limit), [1, 100]); XCTAssertEqual(api.reads[1].status, ReceivablesListFilter.active.queryValue)
        XCTAssertFalse(model.canCollect); XCTAssertFalse(model.select(try XCTUnwrap(model.receivables.first)))
        XCTAssertNil(model.selectedReceivable); XCTAssertEqual(api.writeCalls, 0)
    }
    func testMissingOrWrongHintMakesNoRequest() async {
        for hint in [nil as String?, "other", " "] {
            let api = ScopedReceivablesAPIStub(); let model = scopedReceivablesModel(api, hint: hint)
            await model.resume(); XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(api.reads.isEmpty)
        }
    }
    func testGlobalPermissionStillUsesSelectedBranch() async {
        let api = ScopedReceivablesAPIStub(); let model = scopedReceivablesModel(api, hint: nil, permissions: ["receivables.view"])
        await model.resume(); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(api.reads.map(\.branch), ["branch"])
        XCTAssertFalse(model.canCollect)
    }
    func testFiltersCustomerAndNoCachePolicyReachRepository() async {
        let api = ScopedReceivablesAPIStub(); let model = scopedReceivablesModel(api, customer: "customer")
        model.selectedFilter = .all; await model.resume()
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(api.reads[0].customer, "customer")
        XCTAssertEqual(api.reads[0].status, ReceivablesListFilter.all.queryValue)
        XCTAssertTrue(api.validReadTransport); XCTAssertEqual(api.writeCalls, 0)
    }
    func testInvalidQueryFailsBeforeTransport() async {
        let api = ScopedReceivablesAPIStub(); let repo = ReceivablesAPIRepository(apiClient: api)
        let queries: [(String, String, String?, String?, Int)] = [
            ("", "branch", nil, nil, 1), ("org", " ", nil, nil, 1), ("org", "branch", "", nil, 1),
            ("org", "branch", "x y", nil, 1), ("org", "branch", nil, "open,,paid", 1),
            ("org", "branch", nil, "unknown", 1), ("org", "branch", nil, nil, 0), ("org", "branch", nil, nil, 251)]
        for q in queries {
            do { _ = try await repo.listScoped(organizationId: q.0, branchId: q.1, customerId: q.2, status: q.3, limit: q.4); XCTFail("Expected invalid query") }
            catch {}
        }
        XCTAssertTrue(api.reads.isEmpty)
    }
    func testEmptyReadIsAuthorizedWithoutStaleTotals() async {
        let api = ScopedReceivablesAPIStub(); let model = scopedReceivablesModel(api); await model.resume()
        api.rows = []; await model.refresh()
        XCTAssertTrue(model.hasAuthorizedRead); XCTAssertTrue(model.receivables.isEmpty); XCTAssertEqual(model.total, 0); XCTAssertEqual(model.hasMore, false)
    }
    func testBoundedListPreservesFilteredTotalAndHasMore() async {
        let api = ScopedReceivablesAPIStub(); api.rows = (0..<101).map { scopedReceivableRow(id: "r\($0)") }
        let model = scopedReceivablesModel(api); await model.resume()
        XCTAssertEqual(model.receivables.count, 100); XCTAssertEqual(model.total, 101); XCTAssertEqual(model.hasMore, true)
        model.query = "unmatched"; XCTAssertEqual(model.visibleReceivables.count, 0); XCTAssertEqual(model.total, 101)
    }
    func testDeniedAndMissingTokenReadsRetirePriorData() async {
        for failure in [scopedReceivablesDenial(401), scopedReceivablesDenial(403), APIError.missingAccessToken] {
            let api = ScopedReceivablesAPIStub(); let model = scopedReceivablesModel(api); await model.resume()
            api.failure = failure; await model.refresh()
            XCTAssertTrue(model.isAccessDenied); XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.receivables.isEmpty)
            XCTAssertNil(model.total); XCTAssertNil(model.hasMore); XCTAssertNil(model.selectedReceivable)
        }
    }
    func testTransportAndDecodeFailureHideOldRows() async {
        for failure in [APIError.transport("offline"), .decodingFailed("invalid")] {
            let api = ScopedReceivablesAPIStub(); let model = scopedReceivablesModel(api); await model.resume()
            api.failure = failure; await model.refresh()
            XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.receivables.isEmpty); XCTAssertNotNil(model.errorMessage)
        }
    }
    func testForeignMissingAndMalformedRecordsCannotPublish() async {
        var rows = [[String: Any]]()
        for pair in [("organizationId", "foreign"), ("branchId", "foreign"), ("id", ""), ("status", "bogus"), ("createdAt", "bad-date")] {
            var row = scopedReceivableRow(); row[pair.0] = pair.1; rows.append(row)
        }
        for key in ["branchId", "organizationId", "originalAmount", "paidAmount", "remainingAmount", "status", "createdAt"] {
            var row = scopedReceivableRow(); row.removeValue(forKey: key); rows.append(row)
        }
        for row in rows {
            let api = ScopedReceivablesAPIStub(); api.responseOverride = ["receivables": [row], "total": 1, "hasMore": false]
            let model = scopedReceivablesModel(api); await model.resume()
            XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.receivables.isEmpty)
        }
    }
    func testDuplicateRowsAndBadCountsCannotPublish() async {
        let row = scopedReceivableRow()
        let bad: [[String: Any]] = [
            ["receivables": [row, row], "total": 2, "hasMore": false],
            ["receivables": [row], "total": 2, "hasMore": false],
            ["receivables": [row], "total": 1, "hasMore": true],
            ["receivables": [row], "total": -1, "hasMore": false],
            ["receivables": [row], "hasMore": false], ["total": 0, "hasMore": false]]
        for body in bad {
            let api = ScopedReceivablesAPIStub(); api.responseOverride = body; let model = scopedReceivablesModel(api); await model.resume()
            XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.receivables.isEmpty)
        }
    }
    func testResponseMustMatchCustomerAndStatusFilter() async {
        for customer in [nil as String?, "other"] {
            let api = ScopedReceivablesAPIStub(); api.responseOverride = ["receivables": [scopedReceivableRow()], "total": 1, "hasMore": false]
            let model = scopedReceivablesModel(api, customer: customer)
            if customer == nil { model.selectedFilter = .settled }
            await model.resume(); XCTAssertFalse(model.hasAuthorizedRead)
        }
    }
    func testFilterChangeImmediatelyHidesPreviousRead() async {
        let api = ScopedReceivablesAPIStub(); let model = scopedReceivablesModel(api); await model.resume()
        model.selectedFilter = .settled; XCTAssertTrue(model.receivables.isEmpty); XCTAssertNil(model.total)
        await model.refresh(); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertTrue(model.receivables.isEmpty)
        XCTAssertEqual(api.reads.map(\.status), [ReceivablesListFilter.active.queryValue, ReceivablesListFilter.settled.queryValue])
    }
    func testSuspensionRequiresFreshReadOnReturn() async {
        let api = ScopedReceivablesAPIStub(); let model = scopedReceivablesModel(api); await model.resume(); model.query = "customer"
        model.suspend(); XCTAssertTrue(model.receivables.isEmpty); XCTAssertEqual(model.query, "")
        await model.resume(); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(api.reads.count, 2)
    }
    func testContextInvalidationCannotResumeOrPublish() async {
        let api = ScopedReceivablesAPIStub(); let model = scopedReceivablesModel(api); await model.resume(); model.invalidateContext()
        await model.resume(); XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.receivables.isEmpty); XCTAssertEqual(api.reads.count, 1)
    }
    func testSurfaceAndContextChangesImmediatelyConcealRows() async {
        let api = ScopedReceivablesAPIStub(); var active = true; var current = true
        let model = scopedReceivablesModel(api, current: { current }, surface: { active }); await model.resume()
        active = false; XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.receivables.isEmpty)
        await model.resume(); XCTAssertEqual(api.reads.count, 1)
        active = true; await model.resume(); XCTAssertEqual(api.reads.count, 2)
        current = false; XCTAssertTrue(model.receivables.isEmpty); await model.resume(); XCTAssertEqual(api.reads.count, 2)
    }
    func testLateReadCannotPublishAfterSuspend() async {
        let api = ScopedReceivablesAPIStub(); let barrier = ReceivablesScopedReadBarrier(); api.barrier = barrier
        let model = scopedReceivablesModel(api); let task = Task { await model.resume() }; await barrier.waitUntilStarted()
        model.suspend(); await barrier.release(); await task.value
        XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.receivables.isEmpty)
    }
    func testLateReadCannotPublishAfterContextChange() async {
        let api = ScopedReceivablesAPIStub(); let barrier = ReceivablesScopedReadBarrier(); api.barrier = barrier
        var current = true; let model = scopedReceivablesModel(api, current: { current })
        let task = Task { await model.resume() }; await barrier.waitUntilStarted(); current = false
        await barrier.release(); await task.value; XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.receivables.isEmpty)
    }
    func testLateReadCannotPublishAfterFilterChange() async {
        let api = ScopedReceivablesAPIStub(); let barrier = ReceivablesScopedReadBarrier(); api.barrier = barrier
        let model = scopedReceivablesModel(api); let task = Task { await model.resume() }; await barrier.waitUntilStarted()
        model.selectedFilter = .settled; await barrier.release(); await task.value
        XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.receivables.isEmpty)
    }
    func testCanceledReadCannotPublish() async {
        let api = ScopedReceivablesAPIStub(); let barrier = ReceivablesScopedReadBarrier(); api.barrier = barrier
        let model = scopedReceivablesModel(api); let task = Task { await model.resume() }; await barrier.waitUntilStarted()
        task.cancel(); await barrier.release(); await task.value
        XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.receivables.isEmpty)
    }
    func testOldResponseCannotReplaceNewerRefresh() async {
        let api = ScopedReceivablesAPIStub(); let barrier = ReceivablesScopedReadBarrier(); api.barrier = barrier
        let model = scopedReceivablesModel(api); let task = Task { await model.resume() }; await barrier.waitUntilStarted()
        api.barrier = nil; api.rows = [scopedReceivableRow(id: "new")]; await model.refresh()
        await barrier.release(); await task.value; XCTAssertEqual(model.receivables.map(\.id), ["new"])
    }
}

private func scopedReceivablesDenial(_ status: Int) -> APIError {
    .server(statusCode: status, code: status == 401 ? "ACCESS_TOKEN_INVALID" : "RECEIVABLES_SCOPE_DENIED", message: "Denegado", requestId: nil)
}
private func scopedReceivableRow(id: String = "receivable") -> [String: Any] {
    ["id": id, "organizationId": "org", "branchId": "branch", "saleId": "sale", "customerId": "customer", "customerName": "Prueba",
     "status": "open", "originalAmount": ["amount": "12.34", "currency": "USD"], "paidAmount": ["amount": "0.00", "currency": "USD"],
     "remainingAmount": ["amount": "12.34", "currency": "USD"], "balanceDue": ["amount": "12.34", "currency": "USD"],
     "createdAt": "2026-10-25T01:02:03.123456Z", "dueAt": NSNull()]
}
private func scopedReceivablesContext(branch: String? = "branch", status: String = "active", duplicate: Bool = false,
    modules: Set<ModuleCode> = [.coreReceivables], capabilities: ReceivableCapabilities = ReceivableCapabilities()) -> BusinessContextResponse {
    let row = BusinessBranch(id: "branch", name: "Matriz", code: nil, status: status)
    return BusinessContextResponse(user: BusinessUser(id: "user", displayName: "Prueba", email: ""),
        organization: BusinessOrganization(id: "org", commercialName: "Prueba", legalName: "Prueba", taxId: "", countryCode: "EC"),
        branches: duplicate ? [row, row] : [row], activities: [], activeModules: modules, effectivePermissions: [],
        capabilities: BusinessCapabilities(receivables: capabilities), revisions: scopedSalesRevisions,
        readiness: BusinessReadiness(status: "ready", score: 100, blockers: [], warnings: []), activeBranchId: branch, activeActivityId: "activity")
}
@MainActor
private func scopedReceivablesModel(_ api: ScopedReceivablesAPIStub, hint: String? = "branch", permissions: Set<String> = [],
    customer: String? = nil, current: @escaping () -> Bool = { true }, surface: @escaping () -> Bool = { true }) -> ReceivablesListViewModel {
    ReceivablesListViewModel(organizationId: "org", branchId: "branch", customerId: customer, effectivePermissions: permissions,
        scopedReadBranchId: hint, receivablesRepository: ReceivablesAPIRepository(apiClient: api))
        .makeNativeReceivablesModel(isContextCurrent: current, isSurfaceActive: surface)
}
private actor ReceivablesScopedReadBarrier {
    private var started = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var pending: CheckedContinuation<Void, Never>?
    func waitUntilStarted() async { if started { return }; await withCheckedContinuation { waiter = $0 } }
    func hold() async {
        await withCheckedContinuation { continuation in pending = continuation; started = true; waiter?.resume(); waiter = nil }
    }
    func release() { pending?.resume(); pending = nil }
}
private final class ScopedReceivablesAPIStub: APIClient, @unchecked Sendable {
    struct Read { let branch: String; let limit: Int; let customer: String?; let status: String? }
    let context: BusinessContextResponse
    var rows = [scopedReceivableRow()]
    var responseOverride: [String: Any]?
    var failure: Error?
    var reads: [Read] = []
    var writeCalls = 0
    var validReadTransport = true
    var barrier: ReceivablesScopedReadBarrier?
    init(context: BusinessContextResponse = scopedReceivablesContext()) { self.context = context }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        guard request.method == .get else { writeCalls += 1; throw APIError.invalidURL }
        if request.path == "/api/v1/business/context" { return context as! Response }
        guard request.path == BusinessReceivablesRoutes.list else { throw scopedReceivablesDenial(403) }
        let q = Dictionary(uniqueKeysWithValues: request.queryItems.map { ($0.name, $0.value ?? "") })
        let limit = Int(q["limit"] ?? "") ?? 0
        reads.append(Read(branch: q["branchId"] ?? "", limit: limit, customer: q["customerId"], status: q["status"]))
        validReadTransport = validReadTransport && request.headers[BusinessHeaders.organizationId] == "org"
            && request.headers[BusinessHeaders.branchId] == q["branchId"] && request.headers["Cache-Control"] == "no-cache"
            && !request.allowsAutomaticRetry && request.requiresAuth && request.body == nil
        let statuses = ReceivablesReadContract.statuses(q["status"]) ?? []
        let matched = rows.filter { (q["customerId"] == nil || $0["customerId"] as? String == q["customerId"])
            && statuses.contains($0["status"] as? String ?? "") }
        let body: [String: Any] = responseOverride ?? ["receivables": Array(matched.prefix(limit)), "total": matched.count, "hasMore": matched.count > limit, "nextCursor": NSNull()]
        let data = try JSONSerialization.data(withJSONObject: body)
        if let barrier { await barrier.hold() }
        if let failure { throw failure }
        return try JSONDecoder.nexoDefault.decode(Response.self, from: data)
    }
}


@MainActor
final class BusinessCatalogScopedDiscoveryTests: XCTestCase {
    func testBranchAndActivityDiscoveryOpensOnlyCatalog() async throws {
        let api = ScopedCatalogAPIStub()
        let c = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(c.hasVerifiedCatalogRead(branchId: "branch", activityId: "activity"))
        XCTAssertFalse(c.hasVerifiedCatalogRead(branchId: "other", activityId: "activity"))
        XCTAssertFalse(c.hasVerifiedCatalogRead(branchId: "branch", activityId: "other"))
        XCTAssertEqual(c.capabilities, api.context.capabilities); XCTAssertTrue(c.effectivePermissions.isEmpty)
        let gate = BusinessCapabilityGate(capabilities: c.capabilities, verifiedCatalogRead: c.hasVerifiedCatalogRead(branchId: "branch", activityId: "activity"))
        let nav = BusinessNavigationComposition(moduleGate: ModuleGate(activeModules: c.activeModules), capabilityGate: gate)
        XCTAssertTrue(nav.showsCatalog); XCTAssertFalse(nav.showsSales); XCTAssertFalse(nav.showsCash); XCTAssertFalse(nav.showsInventory)
        XCTAssertFalse(nav.showsReceivables); XCTAssertFalse(nav.showsToday); XCTAssertFalse(c.capabilities.catalog.canView)
        XCTAssertEqual(api.reads.map(\.limit), [1]); XCTAssertEqual(api.reads.map(\.query), [""])
        XCTAssertTrue(api.validReadTransport); XCTAssertEqual(api.writeCalls, 0)
    }
    func testEmptyAuthorizedDiscoveryPermitsNavigation() async throws {
        let api = ScopedCatalogAPIStub(); api.rows = []
        let c = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(c.hasVerifiedCatalogRead(branchId: "branch", activityId: "activity"))
    }
    func testFieldDenialAndTransientErrorsCannotCreateHint() async throws {
        for error in [scopedCatalogDenial(403), APIError.transport("offline"), .decodingFailed("bad")] {
            let api = ScopedCatalogAPIStub(); api.failure = error
            let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertEqual(result, api.context)
        }
    }
    func testAuthenticationAndCancellationPropagate() async {
        for failure in [scopedCatalogDenial(401) as Error, APIError.missingAccessToken, CancellationError()] {
            let api = ScopedCatalogAPIStub(); api.failure = failure
            do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Missing denial") }
            catch is CancellationError { XCTAssertTrue(failure is CancellationError) }
            catch let error as APIError { XCTAssertTrue(error.isUnauthorized || error == .missingAccessToken) }
            catch { XCTFail("Unexpected error") }
        }
    }
    func testInvalidBranchActivityAndModuleSkipProbe() async throws {
        for context in [scopedCatalogContext(branch: nil), scopedCatalogContext(branch: "other"), scopedCatalogContext(branchStatus: "inactive"),
            scopedCatalogContext(duplicateBranch: true), scopedCatalogContext(activity: nil), scopedCatalogContext(activity: "other"),
            scopedCatalogContext(activityStatus: "inactive"), scopedCatalogContext(duplicateActivity: true), scopedCatalogContext(modules: [])] {
            let api = ScopedCatalogAPIStub(context: context)
            let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertEqual(result.withVerifiedCatalogRead(branchId: "branch", activityId: "activity"), result)
            XCTAssertTrue(api.reads.isEmpty)
        }
    }
    func testGlobalCapabilitySkipsDiscovery() async throws {
        let api = ScopedCatalogAPIStub(context: scopedCatalogContext(capability: CatalogCapabilities(canView: true)))
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertEqual(result, api.context); XCTAssertTrue(api.reads.isEmpty)
    }
    func testRefreshDropsRevokedHint() async throws {
        let api = ScopedCatalogAPIStub(); let repo = BusinessContextAPIRepository(apiClient: api)
        let first = try await repo.getContext(organizationId: "org"); XCTAssertNotNil(first.verifiedCatalogReadBranchId)
        api.failure = scopedCatalogDenial(403)
        let next = try await repo.getContext(organizationId: "org"); XCTAssertNil(next.verifiedCatalogReadBranchId)
    }
    func testOtherModuleDenialsDoNotBlockCatalog() async throws {
        let api = ScopedCatalogAPIStub(context: scopedCatalogContext(modules: [.coreCatalog, .coreInventoryBasic, .coreReports, .coreSales, .coreCash, .coreReceivables]))
        let c = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertNotNil(c.verifiedCatalogReadBranchId); XCTAssertNil(c.verifiedReceivablesReadBranchId)
        XCTAssertNil(c.verifiedCashReadBranchId); XCTAssertNil(c.verifiedSalesReadBranchId)
    }
    func testForeignContextCannotProbe() async {
        let api = ScopedCatalogAPIStub()
        do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "foreign"); XCTFail("Missing denial") } catch {}
        XCTAssertTrue(api.reads.isEmpty)
    }
    func testWireCannotInjectLocalCatalogEvidence() throws {
        let raw = #"{"user":{"id":"u","displayName":"Prueba","email":""},"organization":{"id":"org","commercialName":"Prueba","legalName":"Prueba","taxId":"","countryCode":"EC"},"branches":[],"activeModules":["core.catalog"],"effectivePermissions":[],"verifiedCatalogReadBranchId":"branch","verifiedCatalogReadActivityId":"activity"}"#
        let c = try JSONDecoder.nexoDefault.decode(BusinessContextResponse.self, from: Data(raw.utf8))
        XCTAssertNil(c.verifiedCatalogReadBranchId); XCTAssertNil(c.verifiedCatalogReadActivityId)
    }
    func testForeignMalformedAndMissingBindingCannotCreateHint() async throws {
        for row in invalidScopedCatalogRows() {
            let api = ScopedCatalogAPIStub(); api.override = scopedCatalogEnvelope([row])
            let c = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertNil(c.verifiedCatalogReadBranchId)
        }
    }
}

@MainActor
final class BusinessCatalogScopedListTests: XCTestCase {
    func testFreshReadRequiredAndNoTaxInventoryOrWritesGranted() async throws {
        let api = ScopedCatalogAPIStub(); _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        let model = scopedCatalogModel(api); XCTAssertFalse(model.hasAuthorizedRead)
        await model.resume(); XCTAssertTrue(model.hasAuthorizedRead); XCTAssertEqual(model.visibleProducts.count, 1)
        XCTAssertEqual(api.reads.map(\.limit), [1, 100]); XCTAssertTrue(model.visibleTaxProfiles.isEmpty)
        XCTAssertNil(model.defaultProductTaxProfileCode); XCTAssertFalse(model.canManageProducts)
        let item = try XCTUnwrap(model.visibleProducts.first); XCTAssertTrue(model.canSelect(item))
        await model.activate(item); await model.deactivate(item); XCTAssertFalse(model.replace(item))
        XCTAssertEqual(api.writeCalls, 0); XCTAssertEqual(api.unexpectedReads, 0)
    }
    func testMissingWrongAndBlankHintsCannotRequest() async {
        for hint in [nil as String?, "other", " "] {
            let api = ScopedCatalogAPIStub(); let m = scopedCatalogModel(api, hint: hint); await m.resume()
            XCTAssertFalse(m.hasAuthorizedRead); XCTAssertTrue(api.reads.isEmpty)
        }
    }
    func testExactGlobalReadPermissionStillUsesScopedTransportWithoutWrites() async {
        let api = ScopedCatalogAPIStub(); let m = scopedCatalogModel(api, hint: nil, permissions: ["business.catalog.view"])
        await m.resume(); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertFalse(m.canManageProducts); XCTAssertTrue(api.validReadTransport)
        for permission in ["*", "catalog.view", "business.catalog.edit", "catalog.cost.view"] {
            let other = ScopedCatalogAPIStub(); await scopedCatalogModel(other, hint: nil, permissions: [permission]).resume()
            XCTAssertTrue(other.reads.isEmpty)
        }
    }
    func testSearchAndStatusFiltersReachStrictRepository() async {
        let api = ScopedCatalogAPIStub(); api.rows = [scopedCatalogRow(), scopedCatalogRow(id: "second", name: "Otro", status: "active")]
        let m = scopedCatalogModel(api); m.query = "Servicio"; m.filter = .disabled; await m.resume()
        XCTAssertEqual(m.visibleProducts.map(\.id), ["item"]); XCTAssertEqual(api.reads.last?.query, "Servicio")
        m.filter = .active; XCTAssertTrue(m.visibleProducts.isEmpty); await m.load()
        XCTAssertTrue(m.hasAuthorizedRead); XCTAssertTrue(m.visibleProducts.isEmpty); XCTAssertEqual(m.visibleTotal, 0)
        XCTAssertTrue(api.validReadTransport)
    }
    func testTotalsAndLimitDoNotClaimWholeCatalogWasShown() async {
        let api = ScopedCatalogAPIStub(); api.rows = (0..<101).map { scopedCatalogRow(id: "item\($0)") }
        let m = scopedCatalogModel(api); await m.resume()
        XCTAssertEqual(m.visibleProducts.count, 100); XCTAssertEqual(m.visibleTotal, 101); XCTAssertTrue(m.visibleHasMore)
        m.query = "other"; XCTAssertEqual(m.visibleTotal, 0); XCTAssertFalse(m.visibleHasMore)
    }
    func testDenialsRetireRowsAndChildAuthority() async {
        for error in [scopedCatalogDenial(401), scopedCatalogDenial(403), APIError.missingAccessToken] {
            let api = ScopedCatalogAPIStub(); let m = scopedCatalogModel(api); await m.resume()
            api.failure = error; await m.load()
            XCTAssertTrue(m.isAccessDenied); XCTAssertTrue(m.visibleProducts.isEmpty); XCTAssertFalse(m.canOpenChildren)
            XCTAssertEqual(m.visibleTotal, 0); XCTAssertFalse(m.visibleHasMore)
        }
    }
    func testTransportAndDecodingFailuresConcealPriorRows() async {
        for error in [APIError.transport("private payload"), .decodingFailed("private payload")] {
            let api = ScopedCatalogAPIStub(); let m = scopedCatalogModel(api); await m.resume()
            api.failure = error; await m.load(); XCTAssertTrue(m.visibleProducts.isEmpty); XCTAssertFalse(m.hasAuthorizedRead)
            XCTAssertFalse(m.errorMessage?.contains("private payload") == true)
        }
    }
    func testMalformedForeignAndMissingBindingCannotPublish() async {
        for row in invalidScopedCatalogRows() {
            let api = ScopedCatalogAPIStub(); api.override = scopedCatalogEnvelope([row])
            let m = scopedCatalogModel(api); await m.resume(); XCTAssertFalse(m.hasAuthorizedRead); XCTAssertTrue(m.visibleProducts.isEmpty)
        }
    }
    func testSuspensionRequiresFreshRead() async {
        let api = ScopedCatalogAPIStub(); let m = scopedCatalogModel(api); await m.resume(); m.query = "Servicio"
        m.suspend(); XCTAssertTrue(m.visibleProducts.isEmpty); XCTAssertEqual(m.query, "")
        await m.resume(); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertEqual(api.reads.count, 2)
    }
    func testContextInvalidationCannotResume() async {
        let api = ScopedCatalogAPIStub(); let m = scopedCatalogModel(api); await m.resume(); m.invalidateContext(); await m.resume()
        XCTAssertTrue(m.visibleProducts.isEmpty); XCTAssertEqual(api.reads.count, 1)
    }
    func testParentAndSurfaceChangesImmediatelyHideData() async {
        var current = true; var active = true; let api = ScopedCatalogAPIStub()
        let m = scopedCatalogModel(api, current: { current }, surface: { active }); await m.resume()
        active = false; XCTAssertTrue(m.visibleProducts.isEmpty); await m.resume(); XCTAssertEqual(api.reads.count, 1)
        active = true; await m.resume(); current = false; XCTAssertTrue(m.visibleProducts.isEmpty)
        await m.resume(); XCTAssertEqual(api.reads.count, 2)
    }
    func testLateResponsesCannotPublishAfterFilterSuspendContextOrCancellation() async {
        for mode in 0..<4 {
            let api = ScopedCatalogAPIStub(); let barrier = CatalogScopedReadBarrier(); api.barrier = barrier
            var current = true; let m = scopedCatalogModel(api, current: { current })
            let task = Task { await m.resume() }; await barrier.waitUntilStarted()
            switch mode { case 0: m.filter = .active; case 1: m.suspend(); case 2: current = false; default: task.cancel() }
            await barrier.release(); await task.value; XCTAssertFalse(m.hasAuthorizedRead); XCTAssertTrue(m.visibleProducts.isEmpty)
        }
    }
    func testOldReadCannotReplaceNewerResult() async {
        let api = ScopedCatalogAPIStub(); let barrier = CatalogScopedReadBarrier(); api.barrier = barrier
        let m = scopedCatalogModel(api); let task = Task { await m.resume() }; await barrier.waitUntilStarted()
        api.barrier = nil; api.rows = [scopedCatalogRow(id: "new")]; await m.load()
        await barrier.release(); await task.value; XCTAssertEqual(m.visibleProducts.map(\.id), ["new"])
    }
}

@MainActor
final class BusinessCatalogScopedDetailTests: XCTestCase {
    func testDetailUsesFreshReadWithoutInventoryOrEditing() async throws {
        let api = ScopedCatalogAPIStub(); let m = try scopedCatalogDetail(api)
        XCTAssertNil(m.product); await m.load(); XCTAssertEqual(m.product?.id, "item")
        XCTAssertEqual(api.reads.map(\.query), ["Servicio"]); XCTAssertEqual(api.unexpectedReads, 0)
        XCTAssertNil(m.inventoryItem); XCTAssertFalse(m.hasVerifiedStockLookup); XCTAssertFalse(m.canReadInventory)
        XCTAssertFalse(m.canEdit); XCTAssertFalse(m.canOpenInventory); XCTAssertFalse(m.canChangeStatus(active: true))
        let changed = await m.changeStatus(active: true); XCTAssertNil(changed); XCTAssertEqual(api.writeCalls, 0)
        XCTAssertFalse(m.canPublish(try XCTUnwrap(m.product)))
    }
    func testHintCannotShowCapturedProductWithoutFreshGrant() async throws {
        let api = ScopedCatalogAPIStub(); api.failure = scopedCatalogDenial(403); var denials = 0
        let m = try scopedCatalogDetail(api, denied: { denials += 1 }); await m.load()
        XCTAssertNil(m.product); XCTAssertTrue(m.isAccessDenied); XCTAssertEqual(denials, 1)
    }
    func testMissingTargetDoesNotShowAnotherProduct() async throws {
        let api = ScopedCatalogAPIStub(); api.rows = [scopedCatalogRow(id: "other")]
        let m = try scopedCatalogDetail(api); await m.load(); XCTAssertNil(m.product); XCTAssertEqual(api.unexpectedReads, 0)
    }
    func testForeignAndMalformedDetailCannotPublish() async throws {
        for row in invalidScopedCatalogRows() {
            let api = ScopedCatalogAPIStub(); api.override = scopedCatalogEnvelope([row])
            let m = try scopedCatalogDetail(api); await m.load(); XCTAssertNil(m.product)
        }
    }
    func testRevocationConcealsPriorDetailAndNotifiesParent() async throws {
        let api = ScopedCatalogAPIStub(); var denials = 0; let m = try scopedCatalogDetail(api, denied: { denials += 1 })
        await m.load(); XCTAssertNotNil(m.product); api.failure = scopedCatalogDenial(401); await m.load()
        XCTAssertNil(m.product); XCTAssertEqual(denials, 1); XCTAssertFalse(m.canEdit)
    }
    func testParentChangeAndSuspensionConcealImmediately() async throws {
        let api = ScopedCatalogAPIStub(); var current = true; let m = try scopedCatalogDetail(api, current: { current })
        await m.load(); current = false; XCTAssertNil(m.product); current = true; m.suspend(); XCTAssertNil(m.product)
        await m.resume(); XCTAssertNotNil(m.product); XCTAssertEqual(api.reads.count, 2)
    }
    func testLateDetailCannotPublishAfterParentLossOrCancellation() async throws {
        for cancel in [false, true] {
            let api = ScopedCatalogAPIStub(); let barrier = CatalogScopedReadBarrier(); api.barrier = barrier
            var current = true; let m = try scopedCatalogDetail(api, current: { current })
            let task = Task { await m.load() }; await barrier.waitUntilStarted()
            if cancel { task.cancel() } else { current = false }
            await barrier.release(); await task.value; XCTAssertNil(m.product); XCTAssertEqual(api.unexpectedReads, 0)
        }
    }
}

@MainActor
final class BusinessCatalogScopedTransportTests: XCTestCase {
    func testBothReadRoutesBindBranchActivityAndDisableRetry() async throws {
        let api = ScopedCatalogAPIStub(); api.rows = [scopedCatalogRow(status: "active")]
        let p = try await ProductsAPIRepository(apiClient: api).listScopedProducts(organizationId: "org", branchId: "branch", activityId: "activity", catalogRevision: "rev", query: "Servicio", status: "active", limit: 20)
        let c = try await CatalogAPIRepository(apiClient: api).searchScoped(organizationId: "org", branchId: "branch", activityId: "activity", catalogRevision: "rev", query: "Servicio", limit: 20)
        XCTAssertEqual(p.products, c.items); XCTAssertEqual(c.items.count, 1); XCTAssertTrue(api.validReadTransport)
        XCTAssertEqual(api.reads.map(\.path), [BusinessProductsRoutes.products, BusinessCatalogRoutes.items])
    }
    func testInvalidRequestsFailBeforeTransport() async {
        let api = ScopedCatalogAPIStub(); let repo = ProductsAPIRepository(apiClient: api)
        for args in [("", "branch", "activity", "", "all", 1), ("org", " ", "activity", "", "all", 1),
            ("org", "branch", "a b", "", "all", 1), ("org", "branch", "activity", "\n", "all", 1),
            ("org", "branch", "activity", String(repeating: "x", count: 257), "all", 1),
            ("org", "branch", "activity", "", "unknown", 1), ("org", "branch", "activity", "", "all", 0), ("org", "branch", "activity", "", "all", 251)] {
            do { _ = try await repo.listScopedProducts(organizationId: args.0, branchId: args.1, activityId: args.2, catalogRevision: "", query: args.3, status: args.4, limit: args.5); XCTFail("Invalid request accepted") } catch {}
        }
        XCTAssertTrue(api.reads.isEmpty)
    }
    func testLegacyEnvelopeCannotActAsScopedProof() async {
        let api = ScopedCatalogAPIStub(); api.override = ["items": [scopedCatalogRow()]]
        let m = scopedCatalogModel(api); await m.resume(); XCTAssertFalse(m.hasAuthorizedRead)
    }
}

private func scopedCatalogDenial(_ status: Int) -> APIError {
    .server(statusCode: status, code: status == 401 ? "ACCESS_TOKEN_INVALID" : "CATALOG_SCOPE_DENIED", message: "Denegado", requestId: nil)
}
private func scopedCatalogRow(id: String = "item", name: String = "Servicio", status: String = "draft") -> [String: Any] {
    ["id": id, "organizationId": "org", "branchId": "branch", "activityId": "activity", "name": name, "localName": name,
     "displayName": name, "searchableText": name, "sku": "SKU", "status": status, "localStatus": status, "type": "service",
     "price": ["amount": "12.34", "currency": "USD"], "localPrice": ["amount": "12.34", "currency": "USD"],
     "updatedAt": "2026-10-25T01:02:03.123456Z", "canActivate": true, "canDeactivate": true]
}
private func scopedCatalogEnvelope(_ rows: [[String: Any]], total: Int? = nil, limit: Int = 100) -> [String: Any] {
    ["items": Array(rows.prefix(limit)), "products": Array(rows.prefix(limit)), "total": total ?? rows.count,
     "hasMore": (total ?? rows.count) > limit, "currency": "USD"]
}
private func invalidScopedCatalogRows() -> [[String: Any]] {
    var rows = [[String: Any]]()
    for (key, value) in [("organizationId", "foreign"), ("branchId", "foreign"), ("activityId", "foreign"), ("id", ""), ("name", ""), ("status", "unknown"), ("type", "unknown"), ("updatedAt", "bad")] {
        var row = scopedCatalogRow(); row[key] = value; rows.append(row)
    }
    for key in ["organizationId", "branchId", "activityId", "localName", "searchableText", "updatedAt", "price", "localPrice"] {
        var row = scopedCatalogRow(); row.removeValue(forKey: key); rows.append(row)
    }
    return rows
}
private func scopedCatalogContext(branch: String? = "branch", branchStatus: String = "active", duplicateBranch: Bool = false,
    activity: String? = "activity", activityStatus: String = "active", duplicateActivity: Bool = false,
    modules: Set<ModuleCode> = [.coreCatalog], capability: CatalogCapabilities = CatalogCapabilities()) -> BusinessContextResponse {
    let b = BusinessBranch(id: "branch", name: "Matriz", code: nil, status: branchStatus)
    let a = BusinessActivity(id: "activity", code: "retail", name: "Prueba", activityType: "retail", workflowMode: "retail", status: activityStatus)
    return BusinessContextResponse(user: BusinessUser(id: "user", displayName: "Prueba", email: ""),
        organization: BusinessOrganization(id: "org", commercialName: "Prueba", legalName: "Prueba", taxId: "", countryCode: "EC"),
        branches: duplicateBranch ? [b, b] : [b], activities: duplicateActivity ? [a, a] : [a], activeModules: modules,
        effectivePermissions: [], capabilities: BusinessCapabilities(catalog: capability), revisions: scopedSalesRevisions,
        readiness: BusinessReadiness(status: "ready", score: 100, blockers: [], warnings: []), activeBranchId: branch, activeActivityId: activity)
}
@MainActor
private func scopedCatalogModel(_ api: ScopedCatalogAPIStub, hint: String? = "branch", permissions: Set<String> = [],
    current: @escaping () -> Bool = { true }, surface: @escaping () -> Bool = { true }) -> ProductsListViewModel {
    ProductsListViewModel(organizationId: "org", branchId: "branch", activityId: "activity", catalogRevision: "rev",
        repository: ProductsAPIRepository(apiClient: api), inventoryRepository: InventoryAPIRepository(apiClient: api),
        effectivePermissions: permissions, scopedReadBranchId: hint, isContextCurrent: current, isSurfaceActive: surface)
}
@MainActor
private func scopedCatalogDetail(_ api: ScopedCatalogAPIStub, current: @escaping () -> Bool = { true }, denied: @escaping () -> Void = {}) throws -> ProductDetailViewModel {
    let row = try JSONDecoder.nexoDefault.decode(BusinessProduct.self, from: JSONSerialization.data(withJSONObject: scopedCatalogRow()))
    return ProductDetailViewModel(product: row, organizationId: "org", branchId: "branch", activityId: "activity", catalogRevision: "rev",
        repository: ProductsAPIRepository(apiClient: api), inventoryRepository: InventoryAPIRepository(apiClient: api),
        effectivePermissions: [], isContextCurrent: current, onAccessDenied: denied, scopedReadBranchId: "branch")
}
private actor CatalogScopedReadBarrier {
    private var started = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var pending: CheckedContinuation<Void, Never>?
    func waitUntilStarted() async { if started { return }; await withCheckedContinuation { waiter = $0 } }
    func hold() async { await withCheckedContinuation { pending = $0; started = true; waiter?.resume(); waiter = nil } }
    func release() { pending?.resume(); pending = nil }
}
private final class ScopedCatalogAPIStub: APIClient, @unchecked Sendable {
    struct Read { let path: String; let query: String; let status: String; let limit: Int }
    let context: BusinessContextResponse
    var rows = [scopedCatalogRow()]
    var override: [String: Any]?
    var failure: Error?
    var reads: [Read] = []
    var writeCalls = 0
    var unexpectedReads = 0
    var validReadTransport = true
    var barrier: CatalogScopedReadBarrier?
    init(context: BusinessContextResponse = scopedCatalogContext()) { self.context = context }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        guard request.method == .get else { writeCalls += 1; throw APIError.invalidURL }
        if request.path == "/api/v1/business/context" { return context as! Response }
        guard [BusinessProductsRoutes.products, BusinessCatalogRoutes.items].contains(request.path) else {
            if ![BusinessInventoryRoutes.stock, BusinessDailyReportRoutes.daily, BusinessSalesHistoryRoutes.sales, BusinessCashRoutes.sessions, BusinessReceivablesRoutes.list].contains(request.path) { unexpectedReads += 1 }
            throw scopedCatalogDenial(403)
        }
        let q = Dictionary(uniqueKeysWithValues: request.queryItems.map { ($0.name, $0.value ?? "") })
        let limit = Int(q["limit"] ?? "") ?? 0; let query = q["q"] ?? ""; let status = q["status"] ?? "all"
        reads.append(.init(path: request.path, query: query, status: status, limit: limit))
        validReadTransport = validReadTransport && Set(q.keys) == ["branchId", "activityId", "q", "status", "limit"]
            && q["branchId"] == "branch" && q["activityId"] == "activity"
            && request.headers[BusinessHeaders.organizationId] == "org" && request.headers[BusinessHeaders.branchId] == "branch"
            && request.headers[BusinessHeaders.activityId] == "activity" && request.headers["Cache-Control"] == "no-cache"
            && !request.allowsAutomaticRetry && request.requiresAuth && request.body == nil
        let matched = rows.filter {
            let state = $0["status"] as? String ?? ""
            return (status == "all" || (status == "disabled" ? state != "active" : state == status))
                && (query.isEmpty || ($0["name"] as? String ?? "").lowercased().contains(query.lowercased()))
        }
        let body = override ?? scopedCatalogEnvelope(matched, limit: limit)
        let data = try JSONSerialization.data(withJSONObject: body)
        if let barrier { await barrier.hold() }
        if let failure { throw failure }
        return try JSONDecoder.nexoDefault.decode(Response.self, from: data)
    }
}


@MainActor
final class BusinessDocumentsScopedDiscoveryTests: XCTestCase {
    func testBranchActivityProbeOpensOnlyDocumentsNavigation() async throws {
        let api = ScopedDocumentsAPIStub()
        let c = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(c.hasVerifiedDocumentsRead(branchId: "branch", activityId: "activity"))
        XCTAssertFalse(c.hasVerifiedDocumentsRead(branchId: "other", activityId: "activity"))
        XCTAssertFalse(c.hasVerifiedDocumentsRead(branchId: "branch", activityId: "other"))
        XCTAssertTrue(c.effectivePermissions.isEmpty); XCTAssertEqual(c.capabilities, api.context.capabilities)
        let gate = BusinessCapabilityGate(capabilities: c.capabilities,
            verifiedDocumentsRead: c.hasVerifiedDocumentsRead(branchId: "branch", activityId: "activity"))
        let nav = BusinessNavigationComposition(moduleGate: ModuleGate(activeModules: c.activeModules), capabilityGate: gate)
        XCTAssertTrue(nav.showsDocuments); XCTAssertFalse(gate.canViewDocuments); XCTAssertFalse(gate.canAccessToday)
        XCTAssertFalse(nav.showsToday); XCTAssertFalse(nav.showsSales); XCTAssertFalse(nav.showsCatalog)
        XCTAssertFalse(nav.showsReceivables); XCTAssertFalse(nav.showsCash); XCTAssertFalse(nav.showsInventory); XCTAssertFalse(nav.showsHistory)
        XCTAssertEqual(api.reads.map(\.limit), [1]); XCTAssertTrue(api.validReadTransport); XCTAssertEqual(api.writeCalls, 0)
    }
    func testAuthorizedEmptyResponseAllowsFreshListRead() async throws {
        let api = ScopedDocumentsAPIStub(); api.rows = []
        let c = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(c.hasVerifiedDocumentsRead(branchId: "branch", activityId: "activity"))
    }
    func testFieldDenialTransportAndMalformedResponsesCannotCreateEvidence() async throws {
        for error in [scopedDocumentsDenial(403), APIError.transport("offline"), .decodingFailed("bad")] {
            let api = ScopedDocumentsAPIStub(); api.failure = error
            let c = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertEqual(c, api.context)
        }
        for row in invalidScopedDocumentRows() {
            let api = ScopedDocumentsAPIStub(); api.override = scopedDocumentsPage([row])
            let c = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertNil(c.verifiedDocumentsReadBranchId)
        }
    }
    func testAuthenticationAndCancellationPropagate() async {
        for failure in [scopedDocumentsDenial(401) as Error, APIError.missingAccessToken, CancellationError()] {
            let api = ScopedDocumentsAPIStub(); api.failure = failure
            do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Missing denial") }
            catch is CancellationError { XCTAssertTrue(failure is CancellationError) }
            catch let error as APIError { XCTAssertTrue(error.isUnauthorized || error == .missingAccessToken) }
            catch { XCTFail("Unexpected error") }
        }
    }
    func testInactiveMissingDuplicateOrUnselectedContextSkipsProbe() async throws {
        for context in [scopedDocumentsContext(branch: nil), scopedDocumentsContext(branch: "other"),
            scopedDocumentsContext(branchStatus: "inactive"), scopedDocumentsContext(duplicateBranch: true),
            scopedDocumentsContext(activity: nil), scopedDocumentsContext(activity: "other"),
            scopedDocumentsContext(activityStatus: "inactive"), scopedDocumentsContext(duplicateActivity: true), scopedDocumentsContext(modules: [])] {
            let api = ScopedDocumentsAPIStub(context: context)
            let c = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertEqual(c.withVerifiedDocumentsRead(branchId: "branch", activityId: "activity"), c)
            XCTAssertTrue(api.reads.isEmpty)
        }
    }
    func testGlobalCapabilityPreservedWithoutScopedProbe() async throws {
        let api = ScopedDocumentsAPIStub(context: scopedDocumentsContext(capability: DocumentCapabilities(canView: true)))
        let c = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertEqual(c, api.context); XCTAssertTrue(api.reads.isEmpty)
    }
    func testRefreshDropsRevokedEvidence() async throws {
        let api = ScopedDocumentsAPIStub(); let repository = BusinessContextAPIRepository(apiClient: api)
        let first = try await repository.getContext(organizationId: "org"); XCTAssertNotNil(first.verifiedDocumentsReadBranchId)
        api.failure = scopedDocumentsDenial(403)
        let second = try await repository.getContext(organizationId: "org"); XCTAssertNil(second.verifiedDocumentsReadBranchId)
    }
    func testOtherModuleDenialsDoNotBlockDocuments() async throws {
        let api = ScopedDocumentsAPIStub(context: scopedDocumentsContext(modules: [.coreDocuments, .coreCatalog, .coreSales, .coreCash, .coreInventoryBasic, .coreReceivables, .coreReports]))
        let c = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertNotNil(c.verifiedDocumentsReadBranchId); XCTAssertNil(c.verifiedCatalogReadBranchId)
        XCTAssertTrue(c.effectivePermissions.isEmpty); XCTAssertEqual(api.unexpectedReads, 0)
    }
    func testForeignOrganizationCannotProbe() async {
        let api = ScopedDocumentsAPIStub()
        do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "other"); XCTFail("Missing denial") } catch {}
        XCTAssertTrue(api.reads.isEmpty)
    }
    func testWireCannotInjectLocalReadEvidenceOrCommandCapabilities() throws {
        let data = Data(#"{"user":{"id":"u","displayName":"Prueba","email":""},"organization":{"id":"org","commercialName":"Prueba","legalName":"Prueba","taxId":"","countryCode":"EC"},"branches":[],"activeModules":["core.documents"],"effectivePermissions":[],"verifiedDocumentsReadBranchId":"branch","verifiedDocumentsReadActivityId":"activity"}"#.utf8)
        let c = try JSONDecoder.nexoDefault.decode(BusinessContextResponse.self, from: data)
        XCTAssertNil(c.verifiedDocumentsReadBranchId); XCTAssertNil(c.verifiedDocumentsReadActivityId)
        XCTAssertFalse(c.capabilities.documents.canView); XCTAssertFalse(c.capabilities.documents.canIssueElectronicInvoice)
        XCTAssertFalse(c.capabilities.documents.canDownloadPdf); XCTAssertFalse(c.capabilities.documents.canDownloadXml)
    }
}

@MainActor
final class BusinessDocumentsScopedReadLifetimeTests: XCTestCase {
    func testFreshReadRequiredBeforeAnyDocumentOrCountIsVisible() async {
        let api = ScopedDocumentsAPIStub(); let m = scopedDocumentsModel(api)
        XCTAssertTrue(m.documents.isEmpty); XCTAssertFalse(m.hasAuthorizedRead); XCTAssertEqual(m.total, 0)
        await m.resume()
        XCTAssertTrue(m.hasAuthorizedRead); XCTAssertEqual(m.documents.map(\.id), ["doc"]); XCTAssertEqual(m.total, 1)
        XCTAssertEqual(api.reads.map(\.limit), [250]); XCTAssertEqual(api.writeCalls, 0); XCTAssertEqual(api.unexpectedReads, 0)
    }
    func testMissingEvidenceAndInactiveParentsCannotRequest() async {
        for m in [scopedDocumentsModel(ScopedDocumentsAPIStub(), available: false),
            scopedDocumentsModel(ScopedDocumentsAPIStub(), current: { false }), scopedDocumentsModel(ScopedDocumentsAPIStub(), surface: { false })] {
            await m.resume(); XCTAssertFalse(m.hasAuthorizedRead); XCTAssertTrue(m.documents.isEmpty); XCTAssertTrue(m.isAccessDenied)
        }
        let api = ScopedDocumentsAPIStub(); await scopedDocumentsModel(api, available: false).resume(); XCTAssertTrue(api.reads.isEmpty)
    }
    func testOptionalSaleFilterIsVerifiedAndTransported() async {
        let api = ScopedDocumentsAPIStub(); let m = scopedDocumentsModel(api, sale: "sale")
        await m.resume(); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertEqual(api.reads.first?.sale, "sale")
        api.rows[0]["saleId"] = "other"; await m.load(); XCTAssertTrue(m.documents.isEmpty); XCTAssertFalse(m.hasAuthorizedRead)
    }
    func testUnauthorizedForbiddenAndMissingTokenRemovePriorRows() async {
        for error in [scopedDocumentsDenial(401), scopedDocumentsDenial(403), APIError.missingAccessToken] {
            let api = ScopedDocumentsAPIStub(); let m = scopedDocumentsModel(api); await m.resume(); XCTAssertTrue(m.hasAuthorizedRead)
            api.failure = error; await m.load(); XCTAssertTrue(m.documents.isEmpty); XCTAssertEqual(m.total, 0)
            XCTAssertFalse(m.hasAuthorizedRead); XCTAssertTrue(m.isAccessDenied); XCTAssertNotNil(m.errorMessage)
        }
    }
    func testTransportAndDecodingFailureRemovePriorRowsWithoutSuccessFallback() async {
        for error in [APIError.transport("offline"), .decodingFailed("bad")] {
            let api = ScopedDocumentsAPIStub(); let m = scopedDocumentsModel(api); await m.resume()
            api.failure = error; await m.load(); XCTAssertTrue(m.documents.isEmpty); XCTAssertFalse(m.hasAuthorizedRead)
            XCTAssertNotNil(m.errorMessage); XCTAssertFalse(m.isLoading)
        }
    }
    func testForeignOrMalformedPagesNeverPublish() async {
        for row in invalidScopedDocumentRows() {
            let api = ScopedDocumentsAPIStub(); api.override = scopedDocumentsPage([row]); let m = scopedDocumentsModel(api)
            await m.resume(); XCTAssertTrue(m.documents.isEmpty); XCTAssertFalse(m.hasAuthorizedRead)
        }
    }
    func testSuspensionClearsDataAndResumeNeedsFreshHTTPRead() async {
        let api = ScopedDocumentsAPIStub(); let m = scopedDocumentsModel(api); await m.resume()
        m.suspend(); XCTAssertTrue(m.documents.isEmpty); XCTAssertEqual(m.total, 0)
        await m.resume(); XCTAssertTrue(m.hasAuthorizedRead); XCTAssertEqual(api.reads.count, 2)
    }
    func testInvalidatedContextCannotResume() async {
        let api = ScopedDocumentsAPIStub(); let m = scopedDocumentsModel(api); await m.resume()
        m.invalidateContext(); await m.resume(); XCTAssertTrue(m.documents.isEmpty); XCTAssertEqual(api.reads.count, 1)
    }
    func testParentOrSurfaceLossImmediatelyHidesData() async {
        var current = true; var surface = true
        let api = ScopedDocumentsAPIStub(); let m = scopedDocumentsModel(api, current: { current }, surface: { surface })
        await m.resume(); current = false; XCTAssertTrue(m.documents.isEmpty); XCTAssertEqual(m.total, 0)
        current = true; surface = false; XCTAssertTrue(m.documents.isEmpty); XCTAssertFalse(m.hasMore)
    }
    func testLoadingHidesPreviousDataUntilFreshResponse() async {
        let api = ScopedDocumentsAPIStub(); let m = scopedDocumentsModel(api); await m.resume()
        let barrier = DocumentsScopedReadBarrier(); api.barrier = barrier
        let task = Task { await m.load() }; await barrier.waitUntilStarted()
        XCTAssertTrue(m.documents.isEmpty); XCTAssertTrue(m.isLoading)
        await barrier.release(); await task.value; XCTAssertTrue(m.hasAuthorizedRead)
    }
    func testLateResponsesCannotPublishAfterSuspensionContextLossOrCancellation() async {
        for mode in 0..<4 {
            var current = true; let api = ScopedDocumentsAPIStub(); let barrier = DocumentsScopedReadBarrier(); api.barrier = barrier
            let m = scopedDocumentsModel(api, current: { current }); let task = Task { await m.resume() }
            await barrier.waitUntilStarted()
            switch mode { case 0: m.suspend(); case 1: m.invalidateContext(); case 2: current = false; default: task.cancel() }
            await barrier.release(); await task.value
            XCTAssertTrue(m.documents.isEmpty); XCTAssertFalse(m.hasAuthorizedRead); XCTAssertFalse(m.isLoading)
        }
    }
    func testOlderResponseCannotReplaceNewerRead() async {
        let api = ScopedDocumentsAPIStub(); let barrier = DocumentsScopedReadBarrier(); api.barrier = barrier
        let m = scopedDocumentsModel(api); let first = Task { await m.resume() }; await barrier.waitUntilStarted()
        api.barrier = nil; api.rows[0]["id"] = "new"; await m.load()
        XCTAssertEqual(m.documents.map(\.id), ["new"])
        await barrier.release(); await first.value; XCTAssertEqual(m.documents.map(\.id), ["new"])
    }
    func testTotalsIndicateCappedListWithoutInventingCompleteCoverage() async {
        let api = ScopedDocumentsAPIStub()
        api.rows = (0..<251).map { i in scopedDocumentRow(id: "doc-\(i)") }
        let m = scopedDocumentsModel(api); await m.resume()
        XCTAssertEqual(m.documents.count, 250); XCTAssertEqual(m.total, 251); XCTAssertTrue(m.hasMore)
    }
}

@MainActor
final class BusinessDocumentsScopedTransportTests: XCTestCase {
    func testMetadataRouteBindsHeadersFiltersAndDisablesRetries() async throws {
        let api = ScopedDocumentsAPIStub(); let repo = BusinessDocumentsAPIRepository(apiClient: api)
        _ = try await repo.listScopedDocuments(organizationId: "org", branchId: "branch", activityId: "activity", saleId: nil, limit: 1)
        _ = try await repo.listScopedDocuments(organizationId: "org", branchId: "branch", activityId: "activity", saleId: "sale", limit: 250)
        XCTAssertTrue(api.validReadTransport); XCTAssertEqual(api.reads.map(\.sale), [nil, "sale"])
        XCTAssertEqual(api.writeCalls, 0); XCTAssertEqual(api.unexpectedReads, 0)
    }
    func testInvalidRequestFailsBeforeTransport() async {
        let api = ScopedDocumentsAPIStub(); let repo = BusinessDocumentsAPIRepository(apiClient: api)
        for (o,b,a,s,l) in [("","branch","activity",nil as String?,1),("org"," ","activity",nil,1),
            ("org","branch","activity\n",nil,1),("org","branch","activity","",1),("org","branch","activity",nil,0),
            ("org","branch","activity",nil,251),("org","branch","activity",String(repeating: "x", count: 129),1)] {
            do { _ = try await repo.listScopedDocuments(organizationId: o, branchId: b, activityId: a, saleId: s, limit: l); XCTFail("Missing validation") }
            catch { XCTAssertEqual(error as? APIError, .invalidURL) }
        }
        XCTAssertTrue(api.reads.isEmpty)
    }
    func testMalformedOrLegacyEnvelopeCannotMasqueradeAsAuthorizedEmptyList() async {
        let api = ScopedDocumentsAPIStub(); api.override = ["documents": []]
        do { _ = try await BusinessDocumentsAPIRepository(apiClient: api).listScopedDocuments(organizationId: "org",
            branchId: "branch", activityId: "activity", saleId: nil, limit: 250); XCTFail("Missing validation") } catch {}
        XCTAssertEqual(api.reads.count, 1)
    }
    func testCancellationBeforeRequestDoesNotSendHTTP() async {
        let api = ScopedDocumentsAPIStub(); let barrier = DocumentsScopedReadBarrier()
        let task = Task {
            await barrier.hold()
            do { _ = try await BusinessDocumentsAPIRepository(apiClient: api).listScopedDocuments(organizationId: "org",
                branchId: "branch", activityId: "activity", saleId: nil, limit: 250); XCTFail("Missing cancellation") }
            catch is CancellationError {} catch { XCTFail("Unexpected error") }
        }
        await barrier.waitUntilStarted(); task.cancel(); await barrier.release(); await task.value
        XCTAssertTrue(api.reads.isEmpty)
    }
}

private func scopedDocumentsDenial(_ code: Int) -> APIError {
    .server(statusCode: code, code: "DOCUMENTS_SCOPE_DENIED", message: "Denied", requestId: nil)
}
private func scopedDocumentRow(id: String = "doc") -> [String: Any] {
    ["id": id, "saleId": "sale", "organizationId": "org", "branchId": "branch", "activityId": "activity", "type": "internal_ticket",
     "status": "issued", "number": NSNull(), "accessKey": NSNull(), "createdAt": "2026-10-25T16:01:02.123456Z"]
}
private func scopedDocumentsPage(_ rows: [[String: Any]], limit: Int = 250) -> [String: Any] {
    ["documents": Array(rows.prefix(limit)), "total": rows.count, "hasMore": rows.count > limit]
}
private func invalidScopedDocumentRows() -> [[String: Any]] {
    ["organizationId", "branchId", "activityId", "id", "saleId", "createdAt"].map { key in
        var r = scopedDocumentRow(); r[key] = ["id", "saleId"].contains(key) ? "" : "foreign"; return r
    }
}
private func scopedDocumentsContext(branch: String? = "branch", branchStatus: String = "active", duplicateBranch: Bool = false,
    activity: String? = "activity", activityStatus: String = "active", duplicateActivity: Bool = false,
    modules: Set<ModuleCode> = [.coreDocuments], capability: DocumentCapabilities = DocumentCapabilities()) -> BusinessContextResponse {
    let b = BusinessBranch(id: "branch", name: "Matriz", code: nil, status: branchStatus)
    let a = BusinessActivity(id: "activity", code: "retail", name: "Prueba", activityType: "retail", workflowMode: "retail", status: activityStatus)
    return BusinessContextResponse(user: BusinessUser(id: "user", displayName: "Prueba", email: ""),
        organization: BusinessOrganization(id: "org", commercialName: "Prueba", legalName: "Prueba", taxId: "", countryCode: "EC"),
        branches: duplicateBranch ? [b, b] : [b], activities: duplicateActivity ? [a, a] : [a], activeModules: modules,
        effectivePermissions: [], capabilities: BusinessCapabilities(documents: capability), revisions: scopedSalesRevisions,
        readiness: BusinessReadiness(status: "ready", score: 100, blockers: [], warnings: []), activeBranchId: branch, activeActivityId: activity)
}
@MainActor
private func scopedDocumentsModel(_ api: ScopedDocumentsAPIStub, available: Bool = true, sale: String? = nil,
    current: @escaping () -> Bool = { true }, surface: @escaping () -> Bool = { true }) -> BusinessScopedDocumentsViewModel {
    BusinessScopedDocumentsViewModel(organizationId: "org", branchId: "branch", activityId: "activity", saleId: sale,
        repository: BusinessDocumentsAPIRepository(apiClient: api), readAvailable: available, isContextCurrent: current, isSurfaceActive: surface)
}
private actor DocumentsScopedReadBarrier {
    private var started = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var pending: CheckedContinuation<Void, Never>?
    func waitUntilStarted() async { if started { return }; await withCheckedContinuation { waiter = $0 } }
    func hold() async { await withCheckedContinuation { pending = $0; started = true; waiter?.resume(); waiter = nil } }
    func release() { pending?.resume(); pending = nil }
}
private final class ScopedDocumentsAPIStub: APIClient, @unchecked Sendable {
    struct Read { let limit: Int; let sale: String? }
    let context: BusinessContextResponse
    var rows = [scopedDocumentRow()]
    var override: [String: Any]?
    var failure: Error?
    var reads: [Read] = []
    var validReadTransport = true
    var writeCalls = 0
    var unexpectedReads = 0
    var barrier: DocumentsScopedReadBarrier?
    init(context: BusinessContextResponse = scopedDocumentsContext()) { self.context = context }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        guard request.method == .get else { writeCalls += 1; throw APIError.invalidURL }
        if request.path == "/api/v1/business/context" { return context as! Response }
        guard request.path == BusinessDocumentsRoutes.scopedDocuments else {
            if ![BusinessInventoryRoutes.stock, BusinessDailyReportRoutes.daily, BusinessSalesHistoryRoutes.sales,
                 BusinessCashRoutes.sessions, BusinessReceivablesRoutes.list, BusinessProductsRoutes.products].contains(request.path) { unexpectedReads += 1 }
            throw scopedDocumentsDenial(403)
        }
        guard Set(request.queryItems.map(\.name)).count == request.queryItems.count else { throw APIError.invalidURL }
        let q = Dictionary(uniqueKeysWithValues: request.queryItems.map { ($0.name, $0.value ?? "") })
        let limit = Int(q["limit"] ?? "") ?? 0
        reads.append(.init(limit: limit, sale: q["saleId"]))
        validReadTransport = validReadTransport && Set(q.keys) == (q["saleId"] == nil ? Set(["branchId", "activityId", "limit"]) : Set(["branchId", "activityId", "limit", "saleId"]))
            && q["branchId"] == "branch" && q["activityId"] == "activity" && request.headers[BusinessHeaders.organizationId] == "org"
            && request.headers[BusinessHeaders.branchId] == "branch" && request.headers[BusinessHeaders.activityId] == "activity"
            && request.headers["Cache-Control"] == "no-cache" && !request.allowsAutomaticRetry && request.requiresAuth && request.body == nil
        let data = try JSONSerialization.data(withJSONObject: override ?? scopedDocumentsPage(rows, limit: limit))
        if let barrier { await barrier.hold() }
        if let failure { throw failure }
        return try JSONDecoder.nexoDefault.decode(Response.self, from: data)
    }
}


@MainActor
final class BusinessPayablesScopedDiscoveryTests: XCTestCase {
    func testSuccessfulDiscoveryIsBranchBoundWithoutGlobalPermissions() async throws {
        let api = ScopedPayablesDiscoveryClient(); let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(context.hasVerifiedPayablesRead(for: "branch")); XCTAssertFalse(context.hasVerifiedPayablesRead(for: "foreign"))
        XCTAssertEqual(context.effectivePermissions, api.context.effectivePermissions)
        XCTAssertFalse(BusinessProcurementAccessPolicy(activeModules: context.activeModules, effectivePermissions: context.effectivePermissions).canRecordSupplierPayment)
        XCTAssertEqual(api.payableReads, 1); XCTAssertTrue(api.validTransport)
    }
    func testForbiddenOrMalformedDiscoveryDoesNotExposeEntry() async throws {
        for malformed in [false, true] {
            let api = ScopedPayablesDiscoveryClient(); api.malformed = malformed
            if !malformed { api.failure = APIError.server(statusCode: 403, code: "PAYABLES_SCOPE_DENIED", message: "Acceso restringido", requestId: nil) }
            let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(context.hasVerifiedPayablesRead(for: "branch")); XCTAssertTrue(context.effectivePermissions.isEmpty)
        }
    }
    func testRevokedOrMissingTokenPropagatesOutOfDiscovery() async {
        for error in [APIError.missingAccessToken, APIError.server(statusCode: 401, code: "ACCESS_TOKEN_INVALID", message: "Acceso restringido", requestId: nil)] {
            let api = ScopedPayablesDiscoveryClient(); api.failure = error
            do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Revoked context accepted") }
            catch { XCTAssertEqual(error as? APIError, api.failure as? APIError) }
        }
    }
    func testMissingModuleInactiveDuplicateOrMissingBranchSkipsDiscovery() async throws {
        for context in [scopedDocumentsContext(modules: []), scopedDocumentsContext(branch: nil, modules: [.modulePurchases]),
                        scopedDocumentsContext(branchStatus: "inactive", modules: [.modulePurchases]),
                        scopedDocumentsContext(duplicateBranch: true, modules: [.modulePurchases])] {
            let api = ScopedPayablesDiscoveryClient(); api.context = context
            let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(result.hasVerifiedPayablesRead(for: "branch")); XCTAssertEqual(api.payableReads, 0)
        }
    }
    func testEmptyAuthorizedDiscoveryStillOpensReadOnlyEntry() async throws {
        let api = ScopedPayablesDiscoveryClient(); api.empty = true
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(result.hasVerifiedPayablesRead(for: "branch")); XCTAssertTrue(result.effectivePermissions.isEmpty)
    }
    func testVerificationCannotBeDecodedFromServerJSON() throws {
        let body: [String:Any] = [
            "user":["id":"user", "displayName":"Prueba", "email":""],
            "organization":["id":"org", "commercialName":"Prueba", "legalName":"Prueba", "taxId":"", "countryCode":"EC"],
            "branches":[["id":"branch", "name":"Matriz", "status":"active"]],
            "activities":[], "activeBranchId":"branch", "activeModules":[ModuleCode.modulePurchases.rawValue],
            "effectivePermissions":[], "catalogRevision":"cat", "taxConfigurationRevision":"tax",
            "verifiedPayablesReadBranchId":"branch"]
        let decoded = try JSONDecoder.nexoDefault.decode(BusinessContextResponse.self, from: JSONSerialization.data(withJSONObject: body))
        XCTAssertFalse(decoded.hasVerifiedPayablesRead(for: "branch")); XCTAssertTrue(decoded.effectivePermissions.isEmpty)
    }
}
@MainActor
private final class ScopedPayablesDiscoveryClient: APIClient, @unchecked Sendable {
    var context = scopedDocumentsContext(modules: [.modulePurchases])
    var failure: Error?
    var malformed = false, empty = false, validTransport = true
    var payableReads = 0
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        guard request.method == .get, request.body == nil else { throw APIError.invalidURL }
        if request.path == "/api/v1/business/context" { return context as! Response }
        guard request.path == BusinessProcurementRoutes.payables else {
            throw APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Acceso restringido", requestId: nil)
        }
        payableReads += 1
        validTransport = validTransport && request.requiresAuth && !request.allowsAutomaticRetry &&
            request.headers[BusinessHeaders.organizationId] == "org" && request.headers[BusinessHeaders.branchId] == "branch" &&
            request.headers["Cache-Control"] == "no-cache" &&
            Dictionary(uniqueKeysWithValues: request.queryItems.map { ($0.name, $0.value ?? "") }) == ["branchId":"branch", "limit":"1"]
        if let failure { throw failure }
        var row = scopedPayableTestRow(); if malformed { row["branchId"] = "foreign" }
        return try JSONDecoder.nexoDefault.decode(Response.self, from: JSONSerialization.data(withJSONObject: scopedPayableTestPage(empty ? [] : [row])))
    }
}


@MainActor
final class BusinessPurchaseReceiptsScopedDiscoveryTests: XCTestCase {
    func testSuccessfulDiscoveryIsBranchBoundWithoutGlobalPermissions() async throws {
        let api = ScopedPurchaseReceiptsDiscoveryClient(); let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(context.hasVerifiedPurchaseReceiptsRead(for: "branch")); XCTAssertFalse(context.hasVerifiedPurchaseReceiptsRead(for: "foreign"))
        XCTAssertEqual(context.effectivePermissions, api.context.effectivePermissions)
        XCTAssertFalse(BusinessProcurementAccessPolicy(activeModules: context.activeModules, effectivePermissions: context.effectivePermissions).canRecordSupplierPayment)
        XCTAssertFalse(context.hasVerifiedSupplierDocumentsRead(for: "branch")); XCTAssertEqual(api.targetReads, 1); XCTAssertTrue(api.validTransport)
    }
    func testForbiddenOrMalformedDiscoveryDoesNotExposeEntry() async throws {
        for malformed in [false, true] {
            let api = ScopedPurchaseReceiptsDiscoveryClient(); api.malformed = malformed
            if !malformed { api.failure = APIError.server(statusCode: 403, code: "PROCUREMENT_LIST_SCOPE_DENIED", message: "Acceso restringido", requestId: nil) }
            let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(context.hasVerifiedPurchaseReceiptsRead(for: "branch")); XCTAssertTrue(context.effectivePermissions.isEmpty)
        }
    }
    func testRevokedOrMissingTokenPropagatesOutOfDiscovery() async {
        for error in [APIError.missingAccessToken, APIError.server(statusCode: 401, code: "ACCESS_TOKEN_INVALID", message: "Acceso restringido", requestId: nil)] {
            let api = ScopedPurchaseReceiptsDiscoveryClient(); api.failure = error
            do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Revoked context accepted") }
            catch { XCTAssertEqual(error as? APIError, api.failure as? APIError) }
        }
    }
    func testMissingModuleInactiveDuplicateOrMissingBranchSkipsDiscovery() async throws {
        for context in [scopedDocumentsContext(modules: []), scopedDocumentsContext(branch: nil, modules: [.modulePurchases]),
                        scopedDocumentsContext(branchStatus: "inactive", modules: [.modulePurchases]),
                        scopedDocumentsContext(duplicateBranch: true, modules: [.modulePurchases])] {
            let api = ScopedPurchaseReceiptsDiscoveryClient(); api.context = context
            let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(result.hasVerifiedPurchaseReceiptsRead(for: "branch")); XCTAssertEqual(api.targetReads, 0)
        }
    }
    func testEmptyAuthorizedDiscoveryStillOpensReadOnlyEntry() async throws {
        let api = ScopedPurchaseReceiptsDiscoveryClient(); api.empty = true
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(result.hasVerifiedPurchaseReceiptsRead(for: "branch")); XCTAssertTrue(result.effectivePermissions.isEmpty)
    }
    func testVerificationCannotBeDecodedFromServerJSON() throws {
        let body: [String:Any] = [
            "user":["id":"user", "displayName":"Prueba", "email":""],
            "organization":["id":"org", "commercialName":"Prueba", "legalName":"Prueba", "taxId":"", "countryCode":"EC"],
            "branches":[["id":"branch", "name":"Matriz", "status":"active"]],
            "activities":[], "activeBranchId":"branch", "activeModules":[ModuleCode.modulePurchases.rawValue],
            "effectivePermissions":[], "catalogRevision":"cat", "taxConfigurationRevision":"tax",
            "verifiedPurchaseReceiptsReadBranchId":"branch"]
        let decoded = try JSONDecoder.nexoDefault.decode(BusinessContextResponse.self, from: JSONSerialization.data(withJSONObject: body))
        XCTAssertFalse(decoded.hasVerifiedPurchaseReceiptsRead(for: "branch")); XCTAssertTrue(decoded.effectivePermissions.isEmpty)
    }
}
@MainActor
private final class ScopedPurchaseReceiptsDiscoveryClient: APIClient, @unchecked Sendable {
    var context = scopedDocumentsContext(modules: [.modulePurchases])
    var failure: Error?
    var malformed = false, empty = false, validTransport = true
    var targetReads = 0
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        guard request.method == .get, request.body == nil else { throw APIError.invalidURL }
        if request.path == "/api/v1/business/context" { return context as! Response }
        guard request.path == BusinessProcurementRoutes.purchaseReceipts else {
            throw APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Acceso restringido", requestId: nil)
        }
        targetReads += 1
        validTransport = validTransport && request.requiresAuth && !request.allowsAutomaticRetry &&
            request.headers[BusinessHeaders.organizationId] == "org" && request.headers[BusinessHeaders.branchId] == "branch" &&
            request.headers["Cache-Control"] == "no-cache" &&
            Dictionary(uniqueKeysWithValues: request.queryItems.map { ($0.name, $0.value ?? "") }) == ["branchId":"branch", "limit":"1"]
        if let failure { throw failure }
        var row = scopedPurchaseReadRow("receipts"); if malformed { row["branchId"] = "foreign" }
        return try JSONDecoder.nexoDefault.decode(Response.self, from: JSONSerialization.data(withJSONObject: scopedPurchaseReadPage("receipts", rows: empty ? [] : [row])))
    }
}


@MainActor
final class BusinessSupplierDocumentsScopedDiscoveryTests: XCTestCase {
    func testSuccessfulDiscoveryIsBranchBoundWithoutGlobalPermissions() async throws {
        let api = ScopedSupplierDocumentsDiscoveryClient(); let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(context.hasVerifiedSupplierDocumentsRead(for: "branch")); XCTAssertFalse(context.hasVerifiedSupplierDocumentsRead(for: "foreign"))
        XCTAssertEqual(context.effectivePermissions, api.context.effectivePermissions)
        XCTAssertFalse(BusinessProcurementAccessPolicy(activeModules: context.activeModules, effectivePermissions: context.effectivePermissions).canRecordSupplierPayment)
        XCTAssertFalse(context.hasVerifiedPurchaseReceiptsRead(for: "branch")); XCTAssertEqual(api.targetReads, 1); XCTAssertTrue(api.validTransport)
    }
    func testForbiddenOrMalformedDiscoveryDoesNotExposeEntry() async throws {
        for malformed in [false, true] {
            let api = ScopedSupplierDocumentsDiscoveryClient(); api.malformed = malformed
            if !malformed { api.failure = APIError.server(statusCode: 403, code: "PROCUREMENT_LIST_SCOPE_DENIED", message: "Acceso restringido", requestId: nil) }
            let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(context.hasVerifiedSupplierDocumentsRead(for: "branch")); XCTAssertTrue(context.effectivePermissions.isEmpty)
        }
    }
    func testRevokedOrMissingTokenPropagatesOutOfDiscovery() async {
        for error in [APIError.missingAccessToken, APIError.server(statusCode: 401, code: "ACCESS_TOKEN_INVALID", message: "Acceso restringido", requestId: nil)] {
            let api = ScopedSupplierDocumentsDiscoveryClient(); api.failure = error
            do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Revoked context accepted") }
            catch { XCTAssertEqual(error as? APIError, api.failure as? APIError) }
        }
    }
    func testMissingModuleInactiveDuplicateOrMissingBranchSkipsDiscovery() async throws {
        for context in [scopedDocumentsContext(modules: []), scopedDocumentsContext(branch: nil, modules: [.modulePurchases]),
                        scopedDocumentsContext(branchStatus: "inactive", modules: [.modulePurchases]),
                        scopedDocumentsContext(duplicateBranch: true, modules: [.modulePurchases])] {
            let api = ScopedSupplierDocumentsDiscoveryClient(); api.context = context
            let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(result.hasVerifiedSupplierDocumentsRead(for: "branch")); XCTAssertEqual(api.targetReads, 0)
        }
    }
    func testEmptyAuthorizedDiscoveryStillOpensReadOnlyEntry() async throws {
        let api = ScopedSupplierDocumentsDiscoveryClient(); api.empty = true
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(result.hasVerifiedSupplierDocumentsRead(for: "branch")); XCTAssertTrue(result.effectivePermissions.isEmpty)
    }
    func testVerificationCannotBeDecodedFromServerJSON() throws {
        let body: [String:Any] = [
            "user":["id":"user", "displayName":"Prueba", "email":""],
            "organization":["id":"org", "commercialName":"Prueba", "legalName":"Prueba", "taxId":"", "countryCode":"EC"],
            "branches":[["id":"branch", "name":"Matriz", "status":"active"]],
            "activities":[], "activeBranchId":"branch", "activeModules":[ModuleCode.modulePurchases.rawValue],
            "effectivePermissions":[], "catalogRevision":"cat", "taxConfigurationRevision":"tax",
            "verifiedSupplierDocumentsReadBranchId":"branch"]
        let decoded = try JSONDecoder.nexoDefault.decode(BusinessContextResponse.self, from: JSONSerialization.data(withJSONObject: body))
        XCTAssertFalse(decoded.hasVerifiedSupplierDocumentsRead(for: "branch")); XCTAssertTrue(decoded.effectivePermissions.isEmpty)
    }
}
@MainActor
private final class ScopedSupplierDocumentsDiscoveryClient: APIClient, @unchecked Sendable {
    var context = scopedDocumentsContext(modules: [.modulePurchases])
    var failure: Error?
    var malformed = false, empty = false, validTransport = true
    var targetReads = 0
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        guard request.method == .get, request.body == nil else { throw APIError.invalidURL }
        if request.path == "/api/v1/business/context" { return context as! Response }
        guard request.path == BusinessProcurementRoutes.supplierDocuments else {
            throw APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Acceso restringido", requestId: nil)
        }
        targetReads += 1
        validTransport = validTransport && request.requiresAuth && !request.allowsAutomaticRetry &&
            request.headers[BusinessHeaders.organizationId] == "org" && request.headers[BusinessHeaders.branchId] == "branch" &&
            request.headers["Cache-Control"] == "no-cache" &&
            Dictionary(uniqueKeysWithValues: request.queryItems.map { ($0.name, $0.value ?? "") }) == ["branchId":"branch", "limit":"1"]
        if let failure { throw failure }
        var row = scopedPurchaseReadRow("documents"); if malformed { row["branchId"] = "foreign" }
        return try JSONDecoder.nexoDefault.decode(Response.self, from: JSONSerialization.data(withJSONObject: scopedPurchaseReadPage("documents", rows: empty ? [] : [row])))
    }
}


private func scopedOrderPaymentReadRow(_ kind: String, id: String = "record") -> [String: Any] {
    var row: [String: Any] = ["id":id,"branchId":"branch","supplierId":"supplier","version":1,
        "createdAt":"2026-10-27T12:00:00.123456Z","createdBy":"user",
        "updatedAt":"2026-10-27T12:00:00.123456Z","updatedBy":"user","currency":"USD"]
    if kind == "orders" {
        let terms: [String: Any] = ["mode":"IMMEDIATE"]
        row.merge(["orderNumber":"PO-1","status":"DRAFT","lines":[],"attachmentIds":[],"expectedDate":"2026-10-27",
            "supplierSnapshot":["supplierId":"supplier","legalName":"Supplier","paymentTerms":terms,"defaultCurrency":"USD"],
            "paymentTermsSnapshot":terms]) { _, value in value }
    } else {
        row.merge(["paymentNumber":"PAY-1","paymentDate":"2026-10-27","status":"RECORDED",
            "amount":["amount":"10.123456","currency":"USD"],"allocations":[]]) { _, value in value }
    }
    return row
}
private func scopedOrderPaymentReadPage(_ kind: String, rows: [[String: Any]]? = nil) -> [String: Any] {
    [kind == "orders" ? "purchaseOrders" : "supplierPayments": rows ?? [scopedOrderPaymentReadRow(kind)], "nextCursor":NSNull(), "hasMore":false]
}
@MainActor
private final class ScopedOrderPaymentReadsTestClient: APIClient, @unchecked Sendable {
    struct Read {
        let method: HTTPMethod, path: String, query: [String:String], headers: [String:String], body: Data?, requiresAuth: Bool, retry: Bool
    }
    let kind: String
    var response: [String: Any]
    var failure: Error?
    var barrier: ScopedPayablesBarrier?
    var requests: [Read] = []
    init(kind: String) { self.kind = kind; self.response = scopedOrderPaymentReadPage(kind) }
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        guard Set(request.queryItems.map(\.name)).count == request.queryItems.count else { throw APIError.invalidURL }
        requests.append(Read(method: request.method, path: request.path, query: Dictionary(uniqueKeysWithValues: request.queryItems.map { ($0.name, $0.value ?? "") }),
            headers: request.headers, body: request.body, requiresAuth: request.requiresAuth, retry: request.allowsAutomaticRetry))
        let path = kind == "orders" ? BusinessProcurementRoutes.purchaseOrders : BusinessProcurementRoutes.supplierPayments
        guard request.path == path, request.method == .get else { throw APIError.invalidURL }
        if let barrier { await barrier.hold() }
        if let failure { throw failure }
        return try JSONDecoder.nexoDefault.decode(Response.self, from: JSONSerialization.data(withJSONObject: response))
    }
}

@MainActor
final class BusinessPurchaseOrdersScopedDiscoveryTests: XCTestCase {
    func testSuccessfulDiscoveryIsBranchBoundWithoutGlobalPermissions() async throws {
        let api = ScopedPurchaseOrdersDiscoveryClient(); let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(context.hasVerifiedPurchaseOrdersRead(for: "branch")); XCTAssertFalse(context.hasVerifiedPurchaseOrdersRead(for: "foreign"))
        XCTAssertEqual(context.effectivePermissions, api.context.effectivePermissions)
        XCTAssertFalse(BusinessProcurementAccessPolicy(activeModules: context.activeModules, effectivePermissions: context.effectivePermissions).canRecordSupplierPayment)
        XCTAssertFalse(context.hasVerifiedSupplierPaymentsRead(for: "branch")); XCTAssertEqual(api.targetReads, 1); XCTAssertTrue(api.validTransport)
    }
    func testForbiddenOrMalformedDiscoveryDoesNotExposeEntry() async throws {
        for malformed in [false, true] {
            let api = ScopedPurchaseOrdersDiscoveryClient(); api.malformed = malformed
            if !malformed { api.failure = APIError.server(statusCode: 403, code: "PROCUREMENT_LIST_SCOPE_DENIED", message: "Acceso restringido", requestId: nil) }
            let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(context.hasVerifiedPurchaseOrdersRead(for: "branch")); XCTAssertTrue(context.effectivePermissions.isEmpty)
        }
    }
    func testRevokedOrMissingTokenPropagatesOutOfDiscovery() async {
        for error in [APIError.missingAccessToken, APIError.server(statusCode: 401, code: "ACCESS_TOKEN_INVALID", message: "Acceso restringido", requestId: nil)] {
            let api = ScopedPurchaseOrdersDiscoveryClient(); api.failure = error
            do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Revoked context accepted") }
            catch { XCTAssertEqual(error as? APIError, api.failure as? APIError) }
        }
    }
    func testMissingModuleInactiveDuplicateOrMissingBranchSkipsDiscovery() async throws {
        for context in [scopedDocumentsContext(modules: []), scopedDocumentsContext(branch: nil, modules: [.modulePurchases]),
                        scopedDocumentsContext(branchStatus: "inactive", modules: [.modulePurchases]),
                        scopedDocumentsContext(duplicateBranch: true, modules: [.modulePurchases])] {
            let api = ScopedPurchaseOrdersDiscoveryClient(); api.context = context
            let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(result.hasVerifiedPurchaseOrdersRead(for: "branch")); XCTAssertEqual(api.targetReads, 0)
        }
    }
    func testEmptyAuthorizedDiscoveryStillOpensReadOnlyEntry() async throws {
        let api = ScopedPurchaseOrdersDiscoveryClient(); api.empty = true
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(result.hasVerifiedPurchaseOrdersRead(for: "branch")); XCTAssertTrue(result.effectivePermissions.isEmpty)
    }
    func testVerificationCannotBeDecodedFromServerJSON() throws {
        let body: [String:Any] = [
            "user":["id":"user", "displayName":"Prueba", "email":""],
            "organization":["id":"org", "commercialName":"Prueba", "legalName":"Prueba", "taxId":"", "countryCode":"EC"],
            "branches":[["id":"branch", "name":"Matriz", "status":"active"]],
            "activities":[], "activeBranchId":"branch", "activeModules":[ModuleCode.modulePurchases.rawValue],
            "effectivePermissions":[], "catalogRevision":"cat", "taxConfigurationRevision":"tax",
            "verifiedPurchaseOrdersReadBranchId":"branch"]
        let decoded = try JSONDecoder.nexoDefault.decode(BusinessContextResponse.self, from: JSONSerialization.data(withJSONObject: body))
        XCTAssertFalse(decoded.hasVerifiedPurchaseOrdersRead(for: "branch")); XCTAssertTrue(decoded.effectivePermissions.isEmpty)
    }
}
@MainActor
private final class ScopedPurchaseOrdersDiscoveryClient: APIClient, @unchecked Sendable {
    var context = scopedDocumentsContext(modules: [.modulePurchases])
    var failure: Error?
    var malformed = false, empty = false, validTransport = true
    var targetReads = 0
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        guard request.method == .get, request.body == nil else { throw APIError.invalidURL }
        if request.path == "/api/v1/business/context" { return context as! Response }
        guard request.path == BusinessProcurementRoutes.purchaseOrders else {
            throw APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Acceso restringido", requestId: nil)
        }
        targetReads += 1
        validTransport = validTransport && request.requiresAuth && !request.allowsAutomaticRetry &&
            request.headers[BusinessHeaders.organizationId] == "org" && request.headers[BusinessHeaders.branchId] == "branch" &&
            request.headers["Cache-Control"] == "no-cache" &&
            Dictionary(uniqueKeysWithValues: request.queryItems.map { ($0.name, $0.value ?? "") }) == ["branchId":"branch", "limit":"1"]
        if let failure { throw failure }
        var row = scopedOrderPaymentReadRow("orders"); if malformed { row["branchId"] = "foreign" }
        return try JSONDecoder.nexoDefault.decode(Response.self, from: JSONSerialization.data(withJSONObject: scopedOrderPaymentReadPage("orders", rows: empty ? [] : [row])))
    }
}

@MainActor
final class BusinessSupplierPaymentsScopedDiscoveryTests: XCTestCase {
    func testSuccessfulDiscoveryIsBranchBoundWithoutGlobalPermissions() async throws {
        let api = ScopedSupplierPaymentsDiscoveryClient(); let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(context.hasVerifiedSupplierPaymentsRead(for: "branch")); XCTAssertFalse(context.hasVerifiedSupplierPaymentsRead(for: "foreign"))
        XCTAssertEqual(context.effectivePermissions, api.context.effectivePermissions)
        XCTAssertFalse(BusinessProcurementAccessPolicy(activeModules: context.activeModules, effectivePermissions: context.effectivePermissions).canRecordSupplierPayment)
        XCTAssertFalse(context.hasVerifiedPurchaseOrdersRead(for: "branch")); XCTAssertEqual(api.targetReads, 1); XCTAssertTrue(api.validTransport)
    }
    func testForbiddenOrMalformedDiscoveryDoesNotExposeEntry() async throws {
        for malformed in [false, true] {
            let api = ScopedSupplierPaymentsDiscoveryClient(); api.malformed = malformed
            if !malformed { api.failure = APIError.server(statusCode: 403, code: "PROCUREMENT_LIST_SCOPE_DENIED", message: "Acceso restringido", requestId: nil) }
            let context = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(context.hasVerifiedSupplierPaymentsRead(for: "branch")); XCTAssertTrue(context.effectivePermissions.isEmpty)
        }
    }
    func testRevokedOrMissingTokenPropagatesOutOfDiscovery() async {
        for error in [APIError.missingAccessToken, APIError.server(statusCode: 401, code: "ACCESS_TOKEN_INVALID", message: "Acceso restringido", requestId: nil)] {
            let api = ScopedSupplierPaymentsDiscoveryClient(); api.failure = error
            do { _ = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org"); XCTFail("Revoked context accepted") }
            catch { XCTAssertEqual(error as? APIError, api.failure as? APIError) }
        }
    }
    func testMissingModuleInactiveDuplicateOrMissingBranchSkipsDiscovery() async throws {
        for context in [scopedDocumentsContext(modules: []), scopedDocumentsContext(branch: nil, modules: [.modulePurchases]),
                        scopedDocumentsContext(branchStatus: "inactive", modules: [.modulePurchases]),
                        scopedDocumentsContext(duplicateBranch: true, modules: [.modulePurchases])] {
            let api = ScopedSupplierPaymentsDiscoveryClient(); api.context = context
            let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
            XCTAssertFalse(result.hasVerifiedSupplierPaymentsRead(for: "branch")); XCTAssertEqual(api.targetReads, 0)
        }
    }
    func testEmptyAuthorizedDiscoveryStillOpensReadOnlyEntry() async throws {
        let api = ScopedSupplierPaymentsDiscoveryClient(); api.empty = true
        let result = try await BusinessContextAPIRepository(apiClient: api).getContext(organizationId: "org")
        XCTAssertTrue(result.hasVerifiedSupplierPaymentsRead(for: "branch")); XCTAssertTrue(result.effectivePermissions.isEmpty)
    }
    func testVerificationCannotBeDecodedFromServerJSON() throws {
        let body: [String:Any] = [
            "user":["id":"user", "displayName":"Prueba", "email":""],
            "organization":["id":"org", "commercialName":"Prueba", "legalName":"Prueba", "taxId":"", "countryCode":"EC"],
            "branches":[["id":"branch", "name":"Matriz", "status":"active"]],
            "activities":[], "activeBranchId":"branch", "activeModules":[ModuleCode.modulePurchases.rawValue],
            "effectivePermissions":[], "catalogRevision":"cat", "taxConfigurationRevision":"tax",
            "verifiedSupplierPaymentsReadBranchId":"branch"]
        let decoded = try JSONDecoder.nexoDefault.decode(BusinessContextResponse.self, from: JSONSerialization.data(withJSONObject: body))
        XCTAssertFalse(decoded.hasVerifiedSupplierPaymentsRead(for: "branch")); XCTAssertTrue(decoded.effectivePermissions.isEmpty)
    }
}
@MainActor
private final class ScopedSupplierPaymentsDiscoveryClient: APIClient, @unchecked Sendable {
    var context = scopedDocumentsContext(modules: [.modulePurchases])
    var failure: Error?
    var malformed = false, empty = false, validTransport = true
    var targetReads = 0
    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        guard request.method == .get, request.body == nil else { throw APIError.invalidURL }
        if request.path == "/api/v1/business/context" { return context as! Response }
        guard request.path == BusinessProcurementRoutes.supplierPayments else {
            throw APIError.server(statusCode: 403, code: "ACCESS_DENIED", message: "Acceso restringido", requestId: nil)
        }
        targetReads += 1
        validTransport = validTransport && request.requiresAuth && !request.allowsAutomaticRetry &&
            request.headers[BusinessHeaders.organizationId] == "org" && request.headers[BusinessHeaders.branchId] == "branch" &&
            request.headers["Cache-Control"] == "no-cache" &&
            Dictionary(uniqueKeysWithValues: request.queryItems.map { ($0.name, $0.value ?? "") }) == ["branchId":"branch", "limit":"1"]
        if let failure { throw failure }
        var row = scopedOrderPaymentReadRow("payments"); if malformed { row["branchId"] = "foreign" }
        return try JSONDecoder.nexoDefault.decode(Response.self, from: JSONSerialization.data(withJSONObject: scopedOrderPaymentReadPage("payments", rows: empty ? [] : [row])))
    }
}

@MainActor
final class BusinessPurchaseOrdersScopedNativeTests: XCTestCase {
    private func model(_ api: ScopedOrderPaymentReadsTestClient, scope: String? = "branch", modules: Set<ModuleCode> = [.modulePurchases],
                       permissions: Set<String> = []) -> BusinessPurchaseOrdersViewModel {
        BusinessPurchaseOrdersViewModel(organizationId: "org", branchId: "branch", activeModules: modules,
            effectivePermissions: permissions, repository: BusinessProcurementAPIRepository(apiClient: api), scopedReadBranchId: scope)
    }
    func testReadStartsOnlyWhileVisibleWithoutCommandAuthority() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "orders"); let m = model(api)
        await m.loadIfNeeded(); XCTAssertTrue(api.requests.isEmpty)
        await m.resumeScopedRead(contextAvailable: true)
        XCTAssertTrue(m.hasLoaded); XCTAssertEqual(m.purchaseOrders.count, 1); XCTAssertFalse(m.canOpenDetail); XCTAssertFalse(m.canCreate)
        XCTAssertTrue(m.accessPolicy.effectivePermissions.isEmpty); XCTAssertEqual(api.requests.count, 1)
        
    }
    func testReferencesAreNeverFetchedByScopedListEvenWithOtherPermissions() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "orders")
        let m = model(api, permissions: [BusinessProcurementPermission.suppliersView, BusinessProcurementPermission.purchaseOrdersView])
        await m.resumeScopedRead(contextAvailable: true)
        XCTAssertTrue(m.hasLoaded); XCTAssertEqual(api.requests.count, 1); XCTAssertEqual(api.requests.first?.path, BusinessProcurementRoutes.purchaseOrders)
    }
    func testMissingModuleWrongScopeAndUnavailableContextDoNotRead() async {
        for (scope, modules) in [("foreign", Set([ModuleCode.modulePurchases])), ("branch", Set<ModuleCode>())] {
            let api = ScopedOrderPaymentReadsTestClient(kind: "orders"); let m = model(api, scope: scope, modules: modules)
            await m.resumeScopedRead(contextAvailable: true); XCTAssertFalse(m.canView); XCTAssertTrue(api.requests.isEmpty)
        }
        let api = ScopedOrderPaymentReadsTestClient(kind: "orders"); let m = model(api)
        await m.resumeScopedRead(contextAvailable: false); await m.refresh(); XCTAssertTrue(api.requests.isEmpty)
    }
    func testTransportBindsOrganizationBranchFiltersAndDisablesRetry() async throws {
        let api = ScopedOrderPaymentReadsTestClient(kind: "orders"); let m = model(api)
        m.expectedFrom = "2026-10-27"; m.expectedTo = "2026-10-27"; m.statusFilter = .draft
        await m.resumeScopedRead(contextAvailable: true); XCTAssertTrue(m.hasLoaded, m.errorMessage ?? "")
        let r = try XCTUnwrap(api.requests.first)
        XCTAssertEqual(r.method, .get); XCTAssertNil(r.body); XCTAssertTrue(r.requiresAuth); XCTAssertFalse(r.retry)
        XCTAssertEqual(r.headers[BusinessHeaders.organizationId], "org"); XCTAssertEqual(r.headers[BusinessHeaders.branchId], "branch")
        XCTAssertEqual(r.headers["Cache-Control"], "no-cache"); XCTAssertEqual(r.query, ["branchId":"branch", "limit":"50", "status":"DRAFT", "expectedFrom":"2026-10-27", "expectedTo":"2026-10-27"])
    }
    func testInvalidRequestFiltersFailBeforeTransport() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "orders"); let repo = BusinessProcurementAPIRepository(apiClient: api)
        for f in [BusinessProcurementPurchaseOrderFilters(branchId: "foreign"), .init(branchId: "branch", limit: 251),
                  .init(branchId: "branch", cursor: "bad cursor"), .init(branchId: "branch", expectedFrom: "2026-02-30"), .init(branchId: "branch", expectedTo: "2026-01-01T00:00:00Z")] {
            do { _ = try await repo.listScopedPurchaseOrders(organizationId: "org", branchId: "branch", filters: f); XCTFail("Invalid request accepted") }
            catch { XCTAssertEqual(error as? APIError, .invalidURL) }
        }
        XCTAssertTrue(api.requests.isEmpty)
    }
    func testForeignBranchDuplicatesMalformedValuesAndInconsistentCursorAreRejected() async {
        for kind in ["branch", "duplicate", "date", "cursor", "value"] {
            let api = ScopedOrderPaymentReadsTestClient(kind: "orders"); var row = scopedOrderPaymentReadRow("orders")
            if kind == "branch" { row["branchId"] = "foreign" }
            if kind == "date" { row["expectedDate"] = "2026-02-30" }
            if kind == "value" { row["supplierId"] = "" }
            api.response = scopedOrderPaymentReadPage("orders", rows: kind == "duplicate" ? [row, row] : [row])
            if kind == "cursor" { api.response["hasMore"] = true }
            let m = model(api); await m.resumeScopedRead(contextAvailable: true)
            XCTAssertFalse(m.hasLoaded, kind); XCTAssertTrue(m.purchaseOrders.isEmpty, kind); XCTAssertNotNil(m.errorMessage, kind)
        }
    }
    func testDenialRevocationAndMissingTokenClearVisibleRowsAndCursor() async {
        for error in [APIError.server(statusCode: 401, code: "ACCESS_TOKEN_INVALID", message: "Acceso restringido", requestId: nil),
            APIError.server(statusCode: 403, code: "PROCUREMENT_LIST_SCOPE_DENIED", message: "Acceso restringido", requestId: nil), APIError.missingAccessToken] {
            let api = ScopedOrderPaymentReadsTestClient(kind: "orders"); let m = model(api)
            await m.resumeScopedRead(contextAvailable: true); XCTAssertTrue(m.hasLoaded)
            api.failure = error; await m.refresh()
            XCTAssertFalse(m.hasLoaded); XCTAssertTrue(m.isAccessDenied); XCTAssertTrue(m.purchaseOrders.isEmpty)
            XCTAssertNil(m.nextCursor)
        }
    }
    func testSuspensionClearsAndResumeRequiresFreshRead() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "orders"); let m = model(api)
        await m.resumeScopedRead(contextAvailable: true); m.suspendScopedRead()
        XCTAssertTrue(m.purchaseOrders.isEmpty); await m.refresh(); XCTAssertEqual(api.requests.count, 1)
        await m.resumeScopedRead(contextAvailable: true); XCTAssertTrue(m.hasLoaded); XCTAssertEqual(api.requests.count, 2)
    }
    func testLateResponseCannotRestoreAfterSuspensionOrFilterChange() async {
        for suspend in [true, false] {
            let api = ScopedOrderPaymentReadsTestClient(kind: "orders"); let barrier = ScopedPayablesBarrier(); api.barrier = barrier
            let m = model(api); let task = Task { await m.resumeScopedRead(contextAvailable: true) }
            await barrier.waitUntilStarted()
            if suspend { m.suspendScopedRead() } else { m.statusFilter = .cancelled }
            await barrier.release(); await task.value
            XCTAssertFalse(m.hasLoaded); XCTAssertTrue(m.purchaseOrders.isEmpty)
        }
    }
    func testPaginationUsesCursorAndDropsItWhenFiltersChange() async throws {
        let api = ScopedOrderPaymentReadsTestClient(kind: "orders")
        api.response = scopedOrderPaymentReadPage("orders", rows: (0..<50).map { scopedOrderPaymentReadRow("orders", id: "row_\($0)") })
        api.response["hasMore"] = true; api.response["nextCursor"] = "next_cursor"
        let m = model(api); await m.resumeScopedRead(contextAvailable: true); XCTAssertTrue(m.hasMore)
        let last = try XCTUnwrap(m.purchaseOrders.last)
        api.response = scopedOrderPaymentReadPage("orders", rows: [scopedOrderPaymentReadRow("orders", id: "row_50")])
        await m.loadNextPageIfNeeded(currentOrder: last)
        XCTAssertEqual(m.purchaseOrders.count, 51); XCTAssertEqual(api.requests.last?.query["cursor"], "next_cursor")
        m.statusFilter = .cancelled
        XCTAssertTrue(m.purchaseOrders.isEmpty); XCTAssertNil(m.nextCursor)
    }
    func testRepeatedPageIsRejectedInsteadOfHidingPaginationDrift() async throws {
        let api = ScopedOrderPaymentReadsTestClient(kind: "orders")
        api.response = scopedOrderPaymentReadPage("orders", rows: (0..<50).map { scopedOrderPaymentReadRow("orders", id: "row_\($0)") })
        api.response["hasMore"] = true; api.response["nextCursor"] = "next_cursor"
        let m = model(api); await m.resumeScopedRead(contextAvailable: true)
        let last = try XCTUnwrap(m.purchaseOrders.last)
        api.response = scopedOrderPaymentReadPage("orders", rows: [scopedOrderPaymentReadRow("orders", id: "row_49")])
        await m.loadNextPageIfNeeded(currentOrder: last)
        XCTAssertFalse(m.hasLoaded); XCTAssertTrue(m.purchaseOrders.isEmpty); XCTAssertNotNil(m.errorMessage)
    }
    func testResponseOutsideRequestedFilterIsRejected() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "orders"); let m = model(api)
        m.statusFilter = .cancelled; await m.resumeScopedRead(contextAvailable: true)
        XCTAssertFalse(m.hasLoaded); XCTAssertTrue(m.purchaseOrders.isEmpty)
    }
}

@MainActor
final class BusinessSupplierPaymentsScopedNativeTests: XCTestCase {
    private func model(_ api: ScopedOrderPaymentReadsTestClient, scope: String? = "branch", modules: Set<ModuleCode> = [.modulePurchases],
                       permissions: Set<String> = []) -> BusinessSupplierPaymentsViewModel {
        BusinessSupplierPaymentsViewModel(organizationId: "org", branchId: "branch", activeModules: modules,
            effectivePermissions: permissions, repository: BusinessProcurementAPIRepository(apiClient: api), scopedReadBranchId: scope)
    }
    func testReadStartsOnlyWhileVisibleWithoutCommandAuthority() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "payments"); let m = model(api)
        await m.loadIfNeeded(); XCTAssertTrue(api.requests.isEmpty)
        await m.resumeScopedRead(contextAvailable: true)
        XCTAssertTrue(m.hasLoaded); XCTAssertEqual(m.supplierPayments.count, 1); XCTAssertFalse(m.canOpenDetail)
        XCTAssertTrue(m.accessPolicy.effectivePermissions.isEmpty); XCTAssertEqual(api.requests.count, 1)
        
    }
    func testReferencesAreNeverFetchedByScopedListEvenWithOtherPermissions() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "payments")
        let m = model(api, permissions: [BusinessProcurementPermission.suppliersView, BusinessProcurementPermission.purchaseOrdersView])
        await m.resumeScopedRead(contextAvailable: true)
        XCTAssertTrue(m.hasLoaded); XCTAssertEqual(api.requests.count, 1); XCTAssertEqual(api.requests.first?.path, BusinessProcurementRoutes.supplierPayments)
    }
    func testMissingModuleWrongScopeAndUnavailableContextDoNotRead() async {
        for (scope, modules) in [("foreign", Set([ModuleCode.modulePurchases])), ("branch", Set<ModuleCode>())] {
            let api = ScopedOrderPaymentReadsTestClient(kind: "payments"); let m = model(api, scope: scope, modules: modules)
            await m.resumeScopedRead(contextAvailable: true); XCTAssertFalse(m.canView); XCTAssertTrue(api.requests.isEmpty)
        }
        let api = ScopedOrderPaymentReadsTestClient(kind: "payments"); let m = model(api)
        await m.resumeScopedRead(contextAvailable: false); await m.refresh(); XCTAssertTrue(api.requests.isEmpty)
    }
    func testTransportBindsOrganizationBranchFiltersAndDisablesRetry() async throws {
        let api = ScopedOrderPaymentReadsTestClient(kind: "payments"); let m = model(api)
        m.paymentFrom = "2026-10-27"; m.paymentTo = "2026-10-27"; m.statusFilter = .recorded
        await m.resumeScopedRead(contextAvailable: true); XCTAssertTrue(m.hasLoaded, m.errorMessage ?? "")
        let r = try XCTUnwrap(api.requests.first)
        XCTAssertEqual(r.method, .get); XCTAssertNil(r.body); XCTAssertTrue(r.requiresAuth); XCTAssertFalse(r.retry)
        XCTAssertEqual(r.headers[BusinessHeaders.organizationId], "org"); XCTAssertEqual(r.headers[BusinessHeaders.branchId], "branch")
        XCTAssertEqual(r.headers["Cache-Control"], "no-cache"); XCTAssertEqual(r.query, ["branchId":"branch", "limit":"50", "status":"RECORDED", "paymentFrom":"2026-10-27", "paymentTo":"2026-10-27"])
    }
    func testInvalidRequestFiltersFailBeforeTransport() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "payments"); let repo = BusinessProcurementAPIRepository(apiClient: api)
        for f in [BusinessProcurementSupplierPaymentFilters(branchId: "foreign"), .init(branchId: "branch", limit: 251),
                  .init(branchId: "branch", cursor: "bad cursor"), .init(branchId: "branch", paymentFrom: "2026-02-30"), .init(branchId: "branch", paymentTo: "2026-01-01T00:00:00Z")] {
            do { _ = try await repo.listScopedSupplierPayments(organizationId: "org", branchId: "branch", filters: f); XCTFail("Invalid request accepted") }
            catch { XCTAssertEqual(error as? APIError, .invalidURL) }
        }
        XCTAssertTrue(api.requests.isEmpty)
    }
    func testForeignBranchDuplicatesMalformedValuesAndInconsistentCursorAreRejected() async {
        for kind in ["branch", "duplicate", "date", "cursor", "value"] {
            let api = ScopedOrderPaymentReadsTestClient(kind: "payments"); var row = scopedOrderPaymentReadRow("payments")
            if kind == "branch" { row["branchId"] = "foreign" }
            if kind == "date" { row["paymentDate"] = "2026-02-30" }
            if kind == "value" { row["supplierId"] = "" }
            api.response = scopedOrderPaymentReadPage("payments", rows: kind == "duplicate" ? [row, row] : [row])
            if kind == "cursor" { api.response["hasMore"] = true }
            let m = model(api); await m.resumeScopedRead(contextAvailable: true)
            XCTAssertFalse(m.hasLoaded, kind); XCTAssertTrue(m.supplierPayments.isEmpty, kind); XCTAssertNotNil(m.errorMessage, kind)
        }
    }
    func testDenialRevocationAndMissingTokenClearVisibleRowsAndCursor() async {
        for error in [APIError.server(statusCode: 401, code: "ACCESS_TOKEN_INVALID", message: "Acceso restringido", requestId: nil),
            APIError.server(statusCode: 403, code: "PROCUREMENT_LIST_SCOPE_DENIED", message: "Acceso restringido", requestId: nil), APIError.missingAccessToken] {
            let api = ScopedOrderPaymentReadsTestClient(kind: "payments"); let m = model(api)
            await m.resumeScopedRead(contextAvailable: true); XCTAssertTrue(m.hasLoaded)
            api.failure = error; await m.refresh()
            XCTAssertFalse(m.hasLoaded); XCTAssertTrue(m.isAccessDenied); XCTAssertTrue(m.supplierPayments.isEmpty)
            XCTAssertNil(m.nextCursor); XCTAssertNil(m.referenceWarning)
        }
    }
    func testSuspensionClearsAndResumeRequiresFreshRead() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "payments"); let m = model(api)
        await m.resumeScopedRead(contextAvailable: true); m.suspendScopedRead()
        XCTAssertTrue(m.supplierPayments.isEmpty); await m.refresh(); XCTAssertEqual(api.requests.count, 1)
        await m.resumeScopedRead(contextAvailable: true); XCTAssertTrue(m.hasLoaded); XCTAssertEqual(api.requests.count, 2)
    }
    func testLateResponseCannotRestoreAfterSuspensionOrFilterChange() async {
        for suspend in [true, false] {
            let api = ScopedOrderPaymentReadsTestClient(kind: "payments"); let barrier = ScopedPayablesBarrier(); api.barrier = barrier
            let m = model(api); let task = Task { await m.resumeScopedRead(contextAvailable: true) }
            await barrier.waitUntilStarted()
            if suspend { m.suspendScopedRead() } else { m.statusFilter = .voided }
            await barrier.release(); await task.value
            XCTAssertFalse(m.hasLoaded); XCTAssertTrue(m.supplierPayments.isEmpty)
        }
    }
    func testPaginationUsesCursorAndDropsItWhenFiltersChange() async throws {
        let api = ScopedOrderPaymentReadsTestClient(kind: "payments")
        api.response = scopedOrderPaymentReadPage("payments", rows: (0..<50).map { scopedOrderPaymentReadRow("payments", id: "row_\($0)") })
        api.response["hasMore"] = true; api.response["nextCursor"] = "next_cursor"
        let m = model(api); await m.resumeScopedRead(contextAvailable: true); XCTAssertTrue(m.hasMore)
        let last = try XCTUnwrap(m.supplierPayments.last)
        api.response = scopedOrderPaymentReadPage("payments", rows: [scopedOrderPaymentReadRow("payments", id: "row_50")])
        await m.loadNextPageIfNeeded(currentPayment: last)
        XCTAssertEqual(m.supplierPayments.count, 51); XCTAssertEqual(api.requests.last?.query["cursor"], "next_cursor")
        m.statusFilter = .voided
        XCTAssertTrue(m.supplierPayments.isEmpty); XCTAssertNil(m.nextCursor)
    }
    func testRepeatedPageIsRejectedInsteadOfHidingPaginationDrift() async throws {
        let api = ScopedOrderPaymentReadsTestClient(kind: "payments")
        api.response = scopedOrderPaymentReadPage("payments", rows: (0..<50).map { scopedOrderPaymentReadRow("payments", id: "row_\($0)") })
        api.response["hasMore"] = true; api.response["nextCursor"] = "next_cursor"
        let m = model(api); await m.resumeScopedRead(contextAvailable: true)
        let last = try XCTUnwrap(m.supplierPayments.last)
        api.response = scopedOrderPaymentReadPage("payments", rows: [scopedOrderPaymentReadRow("payments", id: "row_49")])
        await m.loadNextPageIfNeeded(currentPayment: last)
        XCTAssertFalse(m.hasLoaded); XCTAssertTrue(m.supplierPayments.isEmpty); XCTAssertNotNil(m.errorMessage)
    }
    func testResponseOutsideRequestedFilterIsRejected() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "payments"); let m = model(api)
        m.statusFilter = .voided; await m.resumeScopedRead(contextAvailable: true)
        XCTAssertFalse(m.hasLoaded); XCTAssertTrue(m.supplierPayments.isEmpty)
    }
}

@MainActor
final class BusinessOrderPaymentScopedContractTests: XCTestCase {
    func testCanonicalPaymentMethodsMatchServerVocabulary() {
        let values = BusinessSupplierPaymentsViewModel.MethodFilter.allCases.compactMap(\.apiValue)
        XCTAssertEqual(Set(values), BusinessOrderPaymentReadsContract.paymentMethods)
        XCTAssertEqual(values.count, 6); XCTAssertFalse(values.contains("CARD")); XCTAssertFalse(values.contains("CHECK"))
    }
    func testScopedPaymentCannotInferProtectedMethodEvenWithOtherPermissions() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "payments")
        let m = BusinessSupplierPaymentsViewModel(organizationId: "org", branchId: "branch", activeModules: [.modulePurchases],
            effectivePermissions: [BusinessProcurementPermission.suppliersView, BusinessProcurementPermission.supplierPaymentsSensitiveView],
            repository: BusinessProcurementAPIRepository(apiClient: api), scopedReadBranchId: "branch")
        XCTAssertFalse(m.canFilterByMethod); m.methodFilter = .bankTransfer
        await m.resumeScopedRead(contextAvailable: true)
        XCTAssertTrue(api.requests.isEmpty); XCTAssertFalse(m.hasLoaded); XCTAssertNotNil(m.errorMessage)
    }
    func testGlobalBasicPaymentReadCannotSendProtectedMethodFilter() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "payments")
        let m = BusinessSupplierPaymentsViewModel(organizationId: "org", branchId: "branch", activeModules: [.modulePurchases],
            effectivePermissions: [BusinessProcurementPermission.supplierPaymentsView], repository: BusinessProcurementAPIRepository(apiClient: api))
        m.methodFilter = .bankTransfer; await m.search()
        XCTAssertFalse(m.canFilterByMethod); XCTAssertTrue(api.requests.isEmpty); XCTAssertFalse(m.hasLoaded)
    }
    func testProtectedFieldsRemainAbsentWithoutInventedValues() async {
        let api = ScopedOrderPaymentReadsTestClient(kind: "payments")
        let m = BusinessSupplierPaymentsViewModel(organizationId: "org", branchId: "branch", activeModules: [.modulePurchases],
            effectivePermissions: [], repository: BusinessProcurementAPIRepository(apiClient: api), scopedReadBranchId: "branch")
        await m.resumeScopedRead(contextAvailable: true)
        XCTAssertTrue(m.hasLoaded); XCTAssertNil(m.supplierPayments.first?.payment.method)
        XCTAssertNil(m.supplierPayments.first?.payment.reference); XCTAssertNil(m.supplierPayments.first?.payment.attachmentIds)
        XCTAssertEqual(m.supplierPayments.first?.payment.amount.amount, "10.123456")
        let orders = ScopedOrderPaymentReadsTestClient(kind: "orders")
        let o = BusinessPurchaseOrdersViewModel(organizationId: "org", branchId: "branch", activeModules: [.modulePurchases],
            effectivePermissions: [], repository: BusinessProcurementAPIRepository(apiClient: orders), scopedReadBranchId: "branch")
        await o.resumeScopedRead(contextAvailable: true)
        XCTAssertTrue(o.hasLoaded); XCTAssertNil(o.purchaseOrders.first?.total); XCTAssertFalse(o.canCreate)
    }
    func testWrongCurrencyNegativeMoneyAndUnknownMethodCannotBecomeVisible() async {
        for corruption in ["currency", "amount", "method", "allocation"] {
            let api = ScopedOrderPaymentReadsTestClient(kind: "payments"); var row = scopedOrderPaymentReadRow("payments")
            if corruption == "currency" { row["amount"] = ["amount":"10", "currency":"EUR"] }
            if corruption == "amount" { row["amount"] = ["amount":"-10", "currency":"USD"] }
            if corruption == "method" { row["method"] = "CHECK" }
            if corruption == "allocation" { row["allocations"] = [["id":"a", "payableId":"p", "amount":["amount":"1", "currency":"USD"],
                "payableBalanceBefore":["amount":"2", "currency":"USD"], "payableBalanceAfter":["amount":"1", "currency":"USD"],
                "status":"ACTIVE", "createdAt":"invalid", "createdBy":"system"]] }
            api.response = scopedOrderPaymentReadPage("payments", rows: [row])
            let m = BusinessSupplierPaymentsViewModel(organizationId: "org", branchId: "branch", activeModules: [.modulePurchases],
                effectivePermissions: [], repository: BusinessProcurementAPIRepository(apiClient: api), scopedReadBranchId: "branch")
            await m.resumeScopedRead(contextAvailable: true); XCTAssertFalse(m.hasLoaded, corruption); XCTAssertTrue(m.supplierPayments.isEmpty)
        }
    }
    func testNumberQueryCannotMatchOnlyProtectedReferenceOrSupplierName() async {
        for kind in ["orders", "payments"] {
            let api = ScopedOrderPaymentReadsTestClient(kind: kind); let repo = BusinessProcurementAPIRepository(apiClient: api)
            do {
                if kind == "orders" { _ = try await repo.listScopedPurchaseOrders(organizationId: "org", branchId: "branch", filters: .init(branchId: "branch", query: "Supplier")) }
                else { _ = try await repo.listScopedSupplierPayments(organizationId: "org", branchId: "branch", filters: .init(branchId: "branch", query: "hidden-reference")) }
                XCTFail("Response outside query accepted")
            } catch { XCTAssertNotNil(error as? APIError) }
        }
    }
}

import SwiftUI
import UIKit
import Observation

@MainActor
@Observable
private final class ProductsLifecycleTestState {
    var scene: ScenePhase = .active
    var surface = true
    var current = true
    var presented = true
}

@MainActor
private struct ProductsLifecycleTestHost: View {
    let state: ProductsLifecycleTestState
    let model: ProductsListViewModel
    var body: some View {
        NavigationStack {
            if state.presented { ProductsListView(viewModel: model) }
            else { Text("Fuera de Productos") }
        }
        .environment(\.scenePhase, state.scene)
    }
}

@MainActor
final class BusinessProductsVisibleLifecycleTests: XCTestCase {
    private func host(_ state: ProductsLifecycleTestState, _ model: ProductsListViewModel) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: ProductsLifecycleTestHost(state: state, model: model))
        window.makeKeyAndVisible()
        window.rootViewController?.view.layoutIfNeeded()
        return window
    }
    private func eventually(_ predicate: @escaping @MainActor () -> Bool,
        file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<250 {
            if predicate() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(predicate(), "Visible catalog state did not settle", file: file, line: line)
    }
    private func settle() async { try? await Task.sleep(for: .milliseconds(150)) }

    func testActualProductsViewLoadsAguaOnFirstAppearanceWithoutTaxOrWrites() async throws {
        let state = ProductsLifecycleTestState(), api = ScopedCatalogAPIStub()
        api.rows = [scopedCatalogRow(name: "Agua", status: "active")]
        let model = scopedCatalogModel(api, current: { state.current }, surface: { state.surface })
        let window = try host(state, model); defer { window.isHidden = true; window.rootViewController = nil }
        await eventually { model.hasAuthorizedRead }
        XCTAssertEqual(model.visibleProducts.map(\.name), ["Agua"])
        XCTAssertFalse(model.canManageProducts); XCTAssertEqual(api.writeCalls, 0); XCTAssertEqual(api.unexpectedReads, 0)
        XCTAssertTrue(api.validReadTransport)
    }
    func testInitialInactiveSceneLoadsWhenItBecomesActive() async throws {
        let state = ProductsLifecycleTestState(); state.scene = .inactive
        let api = ScopedCatalogAPIStub()
        let actual = scopedCatalogModel(api, current: { state.current }, surface: { state.surface })
        let window = try host(state, actual); defer { window.isHidden = true; window.rootViewController = nil }
        await settle(); XCTAssertTrue(api.reads.isEmpty); XCTAssertFalse(actual.hasAuthorizedRead)
        state.scene = .active; await eventually { actual.hasAuthorizedRead }
        XCTAssertEqual(api.writeCalls, 0)
    }
    func testLateParentActivationStartsTheVisibleRead() async throws {
        let state = ProductsLifecycleTestState(); state.surface = false
        let api = ScopedCatalogAPIStub()
        let model = scopedCatalogModel(api, current: { state.current }, surface: { state.surface })
        let window = try host(state, model); defer { window.isHidden = true; window.rootViewController = nil }
        await settle(); XCTAssertTrue(api.reads.isEmpty)
        state.surface = true; await eventually { model.hasAuthorizedRead }
        XCTAssertEqual(api.reads.last?.limit, 100)
    }
    func testLeavingAndReturningRequiresFreshReadAndRejectsRevocation() async throws {
        let state = ProductsLifecycleTestState(), api = ScopedCatalogAPIStub()
        let model = scopedCatalogModel(api, current: { state.current }, surface: { state.surface })
        let window = try host(state, model); defer { window.isHidden = true; window.rootViewController = nil }
        await eventually { model.hasAuthorizedRead }
        state.presented = false; await eventually { !model.hasAuthorizedRead && model.products.isEmpty }
        let calls = api.reads.count; api.failure = scopedCatalogDenial(403)
        state.presented = true; await eventually { model.isAccessDenied && api.reads.count > calls }
        XCTAssertTrue(model.visibleProducts.isEmpty); XCTAssertFalse(model.canOpenChildren)
    }
    func testForegroundReturnDropsRowsThenHandlesExpiredSession() async throws {
        let state = ProductsLifecycleTestState(), api = ScopedCatalogAPIStub()
        let model = scopedCatalogModel(api, current: { state.current }, surface: { state.surface })
        let window = try host(state, model); defer { window.isHidden = true; window.rootViewController = nil }
        await eventually { model.hasAuthorizedRead }
        state.scene = .background; await eventually { model.products.isEmpty && !model.hasAuthorizedRead }
        api.failure = scopedCatalogDenial(401); state.scene = .active
        await eventually { model.isAccessDenied }; XCTAssertTrue(model.visibleProducts.isEmpty)
    }
    func testCancelledInitialReadCannotPublishAndNextAppearanceRecovers() async throws {
        let state = ProductsLifecycleTestState(), api = ScopedCatalogAPIStub()
        let barrier = CatalogScopedReadBarrier(); api.barrier = barrier
        let model = scopedCatalogModel(api, current: { state.current }, surface: { state.surface })
        let window = try host(state, model); defer { window.isHidden = true; window.rootViewController = nil }
        await eventually { !api.reads.isEmpty }
        state.presented = false; await settle(); api.barrier = nil; await barrier.release()
        await settle(); XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(model.visibleProducts.isEmpty)
        state.presented = true; await eventually { model.hasAuthorizedRead }
        XCTAssertGreaterThanOrEqual(api.reads.count, 2)
    }
    func testInvalidatedContextNeverReopensOnForegroundReturn() async throws {
        let state = ProductsLifecycleTestState(), api = ScopedCatalogAPIStub()
        let model = scopedCatalogModel(api, current: { state.current }, surface: { state.surface })
        let window = try host(state, model); defer { window.isHidden = true; window.rootViewController = nil }
        await eventually { model.hasAuthorizedRead }
        state.current = false; await eventually { model.isAccessDenied && model.products.isEmpty }
        let count = api.reads.count; state.scene = .background; await settle(); state.scene = .active
        await settle(); XCTAssertEqual(api.reads.count, count); XCTAssertFalse(model.hasAuthorizedRead)
    }
}


#if DEBUG
@MainActor
final class BusinessCatalogGateDiagnosticTests: XCTestCase {
    private func frame(_ event: String = "lifecycle", visible: Bool = true,
        active: Bool = true, denied: Bool = false, authorized: Bool = false) -> NexoCatalogGateDiagnostics.Frame {
        NexoCatalogGateDiagnostics.Frame(timestamp: 1_793_491_200, event: event,
            visible: visible, scenePhase: "active", surfaceActive: active,
            contextCurrent: !denied, authorizedRead: authorized, loading: false,
            accessDenied: denied, visibleCount: authorized ? 1 : 0,
            containsAgua: authorized, generation: 1, taskCancelled: false)
    }
    func testPersistedTraceReportsBlockedGateWithoutChangingIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("trace.json")
        let expected = frame(active: false)
        try NexoCatalogGateDiagnostics.persist(frames: [expected], to: destination)
        let value = try JSONDecoder().decode(NexoCatalogGateDiagnostics.Envelope.self, from: Data(contentsOf: destination))
        XCTAssertEqual(value.schema, 317); XCTAssertEqual(value.frames, [expected])
        XCTAssertFalse(value.frames[0].surfaceActive); XCTAssertFalse(value.frames[0].authorizedRead)
        let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }
    func testTraceIsBoundedAndRetainsLatestStateInOrder() throws {
        let frames = (0..<150).map { frame("event_\($0)") }
        let data = try NexoCatalogGateDiagnostics.encoded(frames: frames)
        let value = try JSONDecoder().decode(NexoCatalogGateDiagnostics.Envelope.self, from: data)
        XCTAssertEqual(value.frames.count, 96)
        XCTAssertEqual(value.frames.first?.event, "event_54")
        XCTAssertEqual(value.frames.last?.event, "event_149")
        XCTAssertLessThan(data.count, 512 * 1024)
    }
    func testExportContainsOnlyTheExplicitNonSensitiveFields() throws {
        let data = try NexoCatalogGateDiagnostics.encoded(frames: [frame()])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["schema", "buildTag", "runID", "frames"])
        let rows = try XCTUnwrap(object["frames"] as? [[String: Any]])
        XCTAssertEqual(Set(try XCTUnwrap(rows.first).keys), ["timestamp", "event", "visible", "scenePhase",
            "surfaceActive", "contextCurrent", "authorizedRead", "loading", "accessDenied", "visibleCount",
            "containsAgua", "generation", "taskCancelled"])
    }
    func testDeniedAndHiddenStatesRemainDistinguishableFromVisibleSuccess() throws {
        let frames = [frame(visible: false), frame(denied: true), frame(authorized: true)]
        let data = try NexoCatalogGateDiagnostics.encoded(frames: frames)
        let value = try JSONDecoder().decode(NexoCatalogGateDiagnostics.Envelope.self, from: data)
        XCTAssertEqual(value.frames, frames)
        XCTAssertFalse(value.frames[0].visible)
        XCTAssertTrue(value.frames[1].accessDenied); XCTAssertFalse(value.frames[1].containsAgua)
        XCTAssertTrue(value.frames[2].containsAgua); XCTAssertTrue(value.frames[2].authorizedRead)
    }
}
#endif
