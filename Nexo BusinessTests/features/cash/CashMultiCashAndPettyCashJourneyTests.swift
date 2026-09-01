import XCTest
@testable import Nexo_Business

@MainActor
final class CashMultiCashAndPettyCashJourneyTests: XCTestCase {
    func testCashAndPettyCashNavigationRequiresCapabilityAndPermission() {
        let allowed = BusinessRoleCapabilityNavigation.cashOperations(
            cashCapabilityAvailable: true,
            pettyCashCapabilityAvailable: true,
            effectivePermissions: ["cash.sessions.view", "petty_cash.actor.operate"]
        )
        XCTAssertTrue(allowed.canAccessCash)
        XCTAssertTrue(allowed.canAccessPettyCash)

        let denied = BusinessRoleCapabilityNavigation.cashOperations(
            cashCapabilityAvailable: true,
            pettyCashCapabilityAvailable: true,
            effectivePermissions: ["sales.orders.view"]
        )
        XCTAssertFalse(denied.canAccessCash)
        XCTAssertFalse(denied.canAccessPettyCash)
    }

    func testSingleRegisterMayResolveButSeveralRegistersRequireExplicitSelection() {
        let personal = register(id: "register_personal", kind: .personal)
        XCTAssertEqual(
            BusinessCashWorkspaceProjection(registers: [personal]).resolvedRegister?.id,
            "register_personal"
        )
        let central = register(id: "register_central", kind: .centralCashier)
        XCTAssertNil(BusinessCashWorkspaceProjection(registers: [personal, central]).resolvedRegister)
        XCTAssertEqual(
            BusinessCashWorkspaceProjection(
                registers: [personal, central],
                selectedRegisterId: "register_central"
            ).resolvedRegister?.id,
            "register_central"
        )
    }

    func testCentralCashierPreservesSellerAndCollectorDimensions() {
        let session = openSession(
            registerId: "register_central",
            soldByUserId: "seller_a",
            collectedByUserId: "cashier_b"
        )
        XCTAssertEqual(session.soldByUserId, "seller_a")
        XCTAssertEqual(session.collectedByUserId, "cashier_b")
        XCTAssertNotEqual(session.soldByUserId, session.collectedByUserId)
    }

    func testVarianceAndApprovalArePresentedExactlyAsReturnedByBackend() {
        let session = BusinessCashSessionProjection(
            id: "session_1",
            registerId: "register_1",
            status: .closing,
            currencyCode: "USD",
            expectedAmount: "100.01",
            countedAmount: "98.97",
            differenceAmount: "-1.04",
            approvalState: .pending,
            revision: "cash-revision-7"
        )
        XCTAssertEqual(session.expectedAmount, "100.01")
        XCTAssertEqual(session.countedAmount, "98.97")
        XCTAssertEqual(session.differenceAmount, "-1.04")
        XCTAssertEqual(session.approvalState, .pending)
    }

    func testCashPaymentRequiresAuthoritativeOpenSessionAndKeepsOrderLink() {
        let workspace = BusinessCashWorkspaceProjection(
            registers: [register(id: "register_1", kind: .shared)],
            selectedRegisterId: "register_1",
            session: openSession(registerId: "register_1")
        )
        let decision = BusinessPaymentCashAuthorityPolicy.decide(
            method: .cash,
            orderId: "order_30rpg_b",
            soldByUserId: "seller_a",
            collectedByUserId: "cashier_b",
            workspace: workspace
        )
        guard case .authorised(let attribution) = decision else {
            return XCTFail("Expected authoritative cash attribution")
        }
        XCTAssertEqual(attribution.orderId, "order_30rpg_b")
        XCTAssertEqual(attribution.registerId, "register_1")
        XCTAssertEqual(attribution.cashSessionId, "session_1")
        XCTAssertEqual(attribution.soldByUserId, "seller_a")
        XCTAssertEqual(attribution.collectedByUserId, "cashier_b")
    }

    func testNonCashPaymentNeverInventsCashRegisterOrSession() {
        let decision = BusinessPaymentCashAuthorityPolicy.decide(
            method: .transfer,
            orderId: "order_1",
            soldByUserId: "seller_a",
            collectedByUserId: "cashier_b",
            workspace: nil
        )
        guard case .authorised(let attribution) = decision else {
            return XCTFail("Expected non-cash payment to remain independent of cash")
        }
        XCTAssertNil(attribution.registerId)
        XCTAssertNil(attribution.cashSessionId)
    }

    func testIdempotentRetryReusesExactCommandIdentity() async {
        let spy = CashAuthoritySpy(workspace: BusinessCashWorkspaceProjection(
            registers: [register(id: "register_1", kind: .personal)],
            selectedRegisterId: "register_1",
            session: openSession(registerId: "register_1")
        ))
        let viewModel = BusinessCashAuthorityViewModel(repository: spy)
        let identity = BusinessCashCommandIdentity(requestId: "request-1", idempotencyKey: "command-1")
        let intent = BusinessCashCommandIntent.close(sessionId: "session_1", countedAmount: "90.00")
        await viewModel.submit(intent: intent, identity: identity)
        await viewModel.submit(intent: intent, identity: identity)
        XCTAssertEqual(spy.identities, [identity, identity])
        XCTAssertEqual(viewModel.lastSubmittedIdentity, identity)
    }

    func testPettyCashScopeAndUnknownLifecycleRemainBackendOwned() throws {
        let json = Data("\"future_state\"".utf8)
        let decoded = try JSONDecoder().decode(BusinessPettyCashLifecycleState.self, from: json)
        XCTAssertEqual(decoded, .unknown("future_state"))
        let fund = BusinessPettyCashFundProjection(
            id: "fund_1",
            displayName: "Operations",
            currencyCode: "USD",
            availableAmount: "42.15",
            custodianUserId: "custodian_1",
            canSubmit: true
        )
        let workspace = BusinessPettyCashWorkspaceProjection(
            funds: [fund],
            selectedFundId: "fund_1",
            items: []
        )
        XCTAssertEqual(workspace.selectedFund?.custodianUserId, "custodian_1")
        XCTAssertEqual(workspace.selectedFund?.availableAmount, "42.15")
    }

    func testUnknownCashStateFailsClosedAndStaysExplicit() throws {
        let json = Data("\"future_cash_state\"".utf8)
        let decoded = try JSONDecoder().decode(BusinessCashSessionStatus.self, from: json)
        XCTAssertEqual(decoded, .unknown("future_cash_state"))
        let denied = BusinessPaymentCashAuthorityPolicy.decide(
            method: .unknown("future_method"),
            orderId: nil,
            soldByUserId: nil,
            collectedByUserId: nil,
            workspace: nil
        )
        guard case .denied(let reason) = denied else { return XCTFail("Unknown state must fail closed") }
        XCTAssertTrue(reason.contains("future_method"))
    }

    private func register(id: String, kind: BusinessCashRegisterKind) -> BusinessCashRegisterProjection {
        BusinessCashRegisterProjection(
            id: id,
            displayName: id,
            kind: kind,
            canSelect: true,
            canOpen: true,
            canCollect: true,
            canClose: true
        )
    }

    private func openSession(
        registerId: String,
        soldByUserId: String? = nil,
        collectedByUserId: String? = nil
    ) -> BusinessCashSessionProjection {
        BusinessCashSessionProjection(
            id: "session_1",
            registerId: registerId,
            status: .open,
            currencyCode: "USD",
            soldByUserId: soldByUserId,
            collectedByUserId: collectedByUserId,
            revision: "cash-revision-1"
        )
    }
}

private final class CashAuthoritySpy: BusinessCashAuthorityRepository, @unchecked Sendable {
    private(set) var workspace: BusinessCashWorkspaceProjection
    private(set) var identities: [BusinessCashCommandIdentity] = []

    init(workspace: BusinessCashWorkspaceProjection) {
        self.workspace = workspace
    }

    func loadWorkspace() async throws -> BusinessCashWorkspaceProjection {
        workspace
    }

    func selectRegister(id: String) async throws -> BusinessCashWorkspaceProjection {
        workspace = BusinessCashWorkspaceProjection(
            registers: workspace.registers,
            selectedRegisterId: id,
            session: workspace.session,
            serverRevision: workspace.serverRevision
        )
        return workspace
    }

    func submit(
        intent: BusinessCashCommandIntent,
        identity: BusinessCashCommandIdentity
    ) async throws -> BusinessCashWorkspaceProjection {
        identities.append(identity)
        return workspace
    }
}
