//
//  BusinessAccountingReviewContractTests.swift
//  Nexo BusinessTests
//
//  Created by José Ruiz on 3/8/26.
//

import XCTest
@testable import Nexo_Business

@MainActor
class BusinessAccountingReviewContractTests: XCTestCase {
    private let requestedScope = BusinessAccountingReviewScope(
        organizationId: "org_synthetic",
        branchId: "branch_1",
        activityId: "activity_1",
        periodId: "period_2026_08"
    )

    func testLoadsAuthoritativeSnapshotWithoutRecalculatingBackendTotals() async {
        let expected = BusinessAccountingReviewFixtures.snapshot(
            pendingSuggestedEntries: 99
        )
        XCTAssertEqual(expected.suggestedEntries.count, 1)

        let repository = BusinessAccountingReviewRepositoryStub(snapshot: expected)
        let viewModel = makeViewModel(repository: repository)

        await viewModel.load()

        XCTAssertEqual(viewModel.snapshot, expected)
        XCTAssertEqual(viewModel.snapshot?.dashboard.pendingSuggestedEntries, 99)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(repository.loadedScopes, [requestedScope])
    }

    func testRejectsSnapshotThatIsNotPostedJournalAuthority() async {
        let repository = BusinessAccountingReviewRepositoryStub(
            snapshot: BusinessAccountingReviewFixtures.snapshot(
                authoritativeTotals: false,
                sourceOfTruth: "CLIENT_CALCULATION"
            )
        )
        let viewModel = makeViewModel(repository: repository)

        await viewModel.load()

        XCTAssertNil(viewModel.snapshot)
        XCTAssertEqual(
            viewModel.errorMessage,
            "No fue posible cargar una revisión contable íntegra y autorizada."
        )
    }

    func testRejectsSnapshotWithoutExactlyFourFinancialStatements() async {
        let repository = BusinessAccountingReviewRepositoryStub(
            snapshot: BusinessAccountingReviewFixtures.snapshot(
                statements: Array(BusinessAccountingReviewFixtures.allStatements().dropLast())
            )
        )
        let viewModel = makeViewModel(repository: repository)

        await viewModel.load()

        XCTAssertNil(viewModel.snapshot)
        XCTAssertNotNil(viewModel.errorMessage)
    }

    func testRejectsCashAttributionWhenUserLacksSessionPermission() async {
        let repository = BusinessAccountingReviewRepositoryStub(
            snapshot: BusinessAccountingReviewFixtures.snapshot()
        )
        let viewModel = BusinessAccountingReviewViewModel(
            scope: requestedScope,
            effectivePermissions: [
                BusinessAccountingReviewPermission.reconciliationView,
                BusinessAccountingReviewPermission.cashBankView
            ],
            repository: repository
        )

        await viewModel.load()

        XCTAssertNil(viewModel.snapshot)
        XCTAssertNotNil(viewModel.errorMessage)
    }

    func testCashAttributionRequiresFinanceAndCashSessionPermission() {
        let denied = BusinessAccountingReviewAccessPolicy(
            effectivePermissions: [
                BusinessAccountingReviewPermission.cashBankView
            ]
        )
        let allowed = BusinessAccountingReviewAccessPolicy(
            effectivePermissions: [
                BusinessAccountingReviewPermission.cashBankView,
                BusinessAccountingReviewPermission.cashSessionHistoryView
            ]
        )

        XCTAssertFalse(denied.canViewCashAttribution)
        XCTAssertTrue(allowed.canViewCashAttribution)
    }

    func testMissingSurfacePermissionStopsBeforeRepository() async {
        let repository = BusinessAccountingReviewRepositoryStub(
            snapshot: BusinessAccountingReviewFixtures.snapshot()
        )
        let viewModel = BusinessAccountingReviewViewModel(
            scope: requestedScope,
            effectivePermissions: [],
            repository: repository
        )

        await viewModel.load()

        XCTAssertTrue(repository.loadedScopes.isEmpty)
        XCTAssertNil(viewModel.snapshot)
        XCTAssertEqual(
            viewModel.errorMessage,
            "No tienes permiso para consultar la revisión contable."
        )
    }

    func testRuntimeUnavailableFailsClosed() async {
        let repository = BusinessAccountingReviewRepositoryStub(
            snapshotResult: .failure(.runtimeEndpointUnavailable)
        )
        let viewModel = makeViewModel(repository: repository)

        await viewModel.load()

        XCTAssertNil(viewModel.snapshot)
        XCTAssertTrue(viewModel.errorMessage?.contains("cierre runtime de 29R") == true)
    }

    func testReviewDecisionSendsOnlyBackendCommandAndReloads() async throws {
        let repository = BusinessAccountingReviewRepositoryStub(
            snapshot: BusinessAccountingReviewFixtures.snapshot(),
            receipt: BusinessAccountingReviewDecisionReceipt(
                commandId: "cmd_1",
                workItemId: "work_1",
                version: 5,
                status: .reviewed,
                sourceRevision: "revision_2"
            )
        )
        let identity = BusinessMutationIdentity(
            requestId: "request_1",
            idempotencyKey: IdempotencyKey(rawValue: "request_1")
        )
        let viewModel = makeViewModel(
            repository: repository,
            identityProvider: { _ in identity }
        )
        await viewModel.load()
        let entry = try XCTUnwrap(viewModel.snapshot?.suggestedEntries.first)

        await viewModel.submit(
            decision: .recommendApproval,
            for: entry,
            reason: "  Evidence reviewed against the posted journal.  "
        )

        XCTAssertEqual(repository.loadedScopes.count, 2)
        XCTAssertEqual(repository.submittedIdentities, [identity])
        XCTAssertEqual(
            repository.submittedCommands,
            [
                BusinessAccountingReviewDecisionCommand(
                    workItemId: "work_1",
                    expectedVersion: 4,
                    decision: .recommendApproval,
                    reason: "Evidence reviewed against the posted journal.",
                    evidenceIds: ["evidence_1"]
                )
            ]
        )
        XCTAssertTrue(viewModel.actionMessage?.contains("REVIEWED") == true)
    }

    func testDecisionRequiresReasonBeforeRepositoryCall() async throws {
        let repository = BusinessAccountingReviewRepositoryStub(
            snapshot: BusinessAccountingReviewFixtures.snapshot()
        )
        let viewModel = makeViewModel(repository: repository)
        await viewModel.load()
        let entry = try XCTUnwrap(viewModel.snapshot?.suggestedEntries.first)

        await viewModel.submit(
            decision: .reject,
            for: entry,
            reason: "   "
        )

        XCTAssertTrue(repository.submittedCommands.isEmpty)
        XCTAssertTrue(viewModel.errorMessage?.contains("1 a 4000") == true)
    }

    func testDecisionRequiresPermissionAndBackendCapability() async {
        let repository = BusinessAccountingReviewRepositoryStub(
            snapshot: BusinessAccountingReviewFixtures.snapshot(
                capabilities: BusinessAccountingReviewCapabilities()
            )
        )
        let viewModel = makeViewModel(repository: repository)
        await viewModel.load()

        XCTAssertFalse(viewModel.canPerform(.requestEvidence))
        XCTAssertFalse(viewModel.canPerform(.recommendApproval))
        XCTAssertFalse(viewModel.canPerform(.reject))
    }

    func testInvalidDecisionReceiptDoesNotClaimSuccess() async throws {
        let repository = BusinessAccountingReviewRepositoryStub(
            snapshot: BusinessAccountingReviewFixtures.snapshot(),
            receipt: BusinessAccountingReviewDecisionReceipt(
                commandId: "cmd_1",
                workItemId: "different_work_item",
                version: 5,
                status: .reviewed,
                sourceRevision: "revision_2"
            )
        )
        let viewModel = makeViewModel(repository: repository)
        await viewModel.load()
        let entry = try XCTUnwrap(viewModel.snapshot?.suggestedEntries.first)

        await viewModel.submit(
            decision: .recommendApproval,
            for: entry,
            reason: "Reviewed"
        )

        XCTAssertNil(viewModel.actionMessage)
        XCTAssertEqual(
            viewModel.errorMessage,
            "El backend rechazó o no confirmó la decisión."
        )
    }

    func testAPIRepositoryUsesScopedAuthoritativeRoutesAndIdempotency() async throws {
        let client = BusinessAccountingReviewAPIClientSpy(
            snapshot: BusinessAccountingReviewFixtures.snapshot(),
            receipt: BusinessAccountingReviewDecisionReceipt(
                commandId: "cmd_1",
                workItemId: "work_1",
                version: 5,
                status: .reviewed,
                sourceRevision: "revision_2"
            )
        )
        let repository = BusinessAccountingReviewAPIRepository(apiClient: client)

        _ = try await repository.loadSnapshot(scope: requestedScope)
        let identity = BusinessMutationIdentity(
            requestId: "request_1",
            idempotencyKey: IdempotencyKey(rawValue: "idempotency_1")
        )
        _ = try await repository.submitDecision(
            scope: requestedScope,
            identity: identity,
            command: BusinessAccountingReviewDecisionCommand(
                workItemId: "work_1",
                expectedVersion: 4,
                decision: .requestEvidence,
                reason: "Need invoice",
                evidenceIds: ["evidence_1"]
            )
        )

        XCTAssertEqual(client.requests.count, 2)
        XCTAssertEqual(
            client.requests[0].path,
            "/api/v1/business/accounting/review/snapshot"
        )
        XCTAssertEqual(client.requests[0].method.rawValue, "GET")
        XCTAssertEqual(
            Set(client.requests[0].queryItems.map { "\($0.name)=\($0.value ?? "")" }),
            Set([
                "branchId=branch_1",
                "activityId=activity_1",
                "periodId=period_2026_08"
            ])
        )
        XCTAssertEqual(
            client.requests[1].path,
            "/api/v1/business/accounting/review/decisions"
        )
        XCTAssertEqual(client.requests[1].method.rawValue, "POST")
        XCTAssertEqual(client.requests[1].headers[BusinessHeaders.requestId], "request_1")
        XCTAssertEqual(
            client.requests[1].headers[BusinessHeaders.idempotencyKey],
            "idempotency_1"
        )
        XCTAssertEqual(
            client.requests[1].headers[BusinessHeaders.organizationId],
            "org_synthetic"
        )
        XCTAssertNotNil(client.requests[1].body)
    }

    func testSnapshotRepresentsAllEleven29RRObligations() {
        let snapshot = BusinessAccountingReviewFixtures.snapshot()

        XCTAssertFalse(snapshot.dashboard.status.isEmpty)
        XCTAssertFalse(snapshot.suggestedEntries.isEmpty)
        XCTAssertFalse(snapshot.books.daybookRows.isEmpty)
        XCTAssertFalse(snapshot.books.ledgerAccounts.isEmpty)
        XCTAssertFalse(snapshot.books.trialBalanceRows.isEmpty)
        XCTAssertFalse(snapshot.supportingLedgerExceptions.isEmpty)
        XCTAssertFalse(snapshot.reconciliations.isEmpty)
        XCTAssertFalse(snapshot.closeChecklist.items.isEmpty)
        XCTAssertEqual(snapshot.financialStatements.count, 4)
        XCTAssertFalse(snapshot.suggestedEntries[0].drillDown.evidenceIds.isEmpty)
        XCTAssertFalse(snapshot.presentation.localeIdentifier.isEmpty)
        XCTAssertTrue(snapshot.authoritativeTotals)
        XCTAssertNotNil(snapshot.reconciliations[0].cashAttribution)
    }

    private func makeViewModel(
        repository: BusinessAccountingReviewRepositoryStub,
        identityProvider: @escaping @Sendable (String) -> BusinessMutationIdentity = {
            BusinessMutationIdentity.generate(prefix: $0)
        }
    ) -> BusinessAccountingReviewViewModel {
        BusinessAccountingReviewViewModel(
            scope: requestedScope,
            effectivePermissions: ["*"],
            repository: repository,
            identityProvider: identityProvider
        )
    }
}

private enum BusinessAccountingReviewFixtures {
    static func amount(_ value: String) -> BusinessAccountingReviewAmount {
        BusinessAccountingReviewAmount(
            exactValue: value,
            currencyCode: "USD",
            displayValue: "USD \(value)"
        )
    }

    static func drillDown(_ suffix: String = "1") -> BusinessAccountingDrillDown {
        BusinessAccountingDrillDown(
            sourceFactIds: ["fact_\(suffix)"],
            journalEntryIds: ["journal_\(suffix)"],
            evidenceIds: ["evidence_\(suffix)"],
            sourceDocumentReferences: ["document_\(suffix)"],
            immutableRevision: "revision_\(suffix)"
        )
    }

    static func allStatements() -> [BusinessAccountingFinancialStatement] {
        BusinessAccountingFinancialStatementKind.allCases.map { kind in
            BusinessAccountingFinancialStatement(
                kind: kind,
                status: "READY",
                equationStatus: "PASS",
                method: kind == .cashFlows ? "INDIRECT" : nil,
                periodLabel: "August 2026",
                comparativePeriodLabel: "August 2025",
                lines: [
                    BusinessAccountingFinancialStatementLine(
                        id: "line_\(kind.rawValue)",
                        code: "1000",
                        label: "Synthetic line",
                        currentAmount: amount("10.00"),
                        comparativeAmount: amount("9.00"),
                        classification: "CURRENT",
                        drillDown: drillDown(kind.rawValue.lowercased())
                    )
                ],
                backendTotalLines: 1,
                sourceRevision: "statement_revision_\(kind.rawValue)"
            )
        }
    }

    static func snapshot(
        authoritativeTotals: Bool = true,
        sourceOfTruth: String = "POSTED_JOURNAL",
        pendingSuggestedEntries: Int = 1,
        capabilities: BusinessAccountingReviewCapabilities = .init(
            canViewEvidence: true,
            canViewCashAttribution: true,
            canRequestEvidence: true,
            canRecommendApproval: true,
            canReject: true
        ),
        statements: [BusinessAccountingFinancialStatement]? = nil
    ) -> BusinessAccountingReviewSnapshot {
        let suggestedEntry = BusinessAccountingSuggestedEntry(
            id: "suggested_1",
            workItemId: "work_1",
            expectedVersion: 4,
            businessDate: "2026-08-03",
            reference: "JE-0001",
            description: "Synthetic suggested entry",
            status: .reviewRequired,
            totalDebit: amount("10.00"),
            totalCredit: amount("10.00"),
            openEvidenceRequests: 0,
            drillDown: drillDown()
        )

        return BusinessAccountingReviewSnapshot(
            scope: BusinessAccountingResolvedScope(
                organizationId: "org_synthetic",
                legalEntityId: "entity_1",
                ledgerId: "ledger_1",
                branchId: "branch_1",
                activityId: "activity_1",
                periodId: "period_2026_08",
                periodLabel: "August 2026"
            ),
            presentation: BusinessAccountingPresentationContext(
                localeIdentifier: "en_GB",
                functionalCurrencyCode: "USD",
                accountingFrameworkCode: "IFRS_FOR_SMES",
                accountingFrameworkLabel: "IFRS for SMEs",
                fiscalYearLabel: "2026",
                timezoneIdentifier: "America/Guayaquil"
            ),
            professionalValidation: BusinessAccountingProfessionalValidation(
                status: .reviewRequired,
                foundationCheckpointStatus: "NOT_RUN",
                closeoutCheckpointStatus: "NOT_RUN",
                reviewerFramework: nil,
                message: "Qualified accountant review remains pending."
            ),
            capabilities: capabilities,
            authoritativeTotals: authoritativeTotals,
            sourceOfTruth: sourceOfTruth,
            dashboard: BusinessAccountingDashboard(
                status: "REVIEW_REQUIRED",
                pendingSuggestedEntries: pendingSuggestedEntries,
                supportingLedgerExceptions: 1,
                reconciliationExceptions: 1,
                closeBlockers: 1,
                financialStatementsReady: 4,
                financialStatementsRequired: 4,
                totalDebits: amount("999.00"),
                totalCredits: amount("999.00"),
                backendBalanceStatus: "PASS"
            ),
            suggestedEntries: [suggestedEntry],
            books: BusinessAccountingBooks(
                daybookRows: [
                    BusinessAccountingDaybookRow(
                        id: "daybook_1",
                        sequence: "1",
                        businessDate: "2026-08-03",
                        description: "Posted row",
                        debit: amount("10.00"),
                        credit: amount("10.00"),
                        status: "POSTED",
                        drillDown: drillDown("daybook")
                    )
                ],
                daybookTotalRows: 1,
                ledgerAccounts: [
                    BusinessAccountingLedgerAccount(
                        id: "ledger_account_1",
                        accountCode: "1101",
                        accountName: "Cash",
                        openingBalance: amount("0.00"),
                        debitMovement: amount("10.00"),
                        creditMovement: amount("0.00"),
                        closingBalance: amount("10.00"),
                        lineCount: 1
                    )
                ],
                ledgerTotalAccounts: 1,
                trialBalanceRows: [
                    BusinessAccountingTrialBalanceRow(
                        id: "trial_1",
                        accountCode: "1101",
                        accountName: "Cash",
                        debitBalance: amount("10.00"),
                        creditBalance: amount("0.00")
                    )
                ],
                trialBalanceTotalAccounts: 1,
                trialBalanceStatus: "PASS"
            ),
            supportingLedgerExceptions: [
                BusinessAccountingSupportingLedgerException(
                    id: "exception_1",
                    ledgerKind: "RECEIVABLE",
                    title: "Unmatched receivable",
                    explanation: "Review source document.",
                    severity: "BLOCKING",
                    difference: amount("1.00"),
                    drillDown: drillDown("exception")
                )
            ],
            reconciliations: [
                BusinessAccountingReconciliationItem(
                    id: "reconciliation_1",
                    title: "Cash reconciliation",
                    subjectKind: "CASH_SESSION",
                    status: "VARIANCE",
                    expectedAmount: amount("10.00"),
                    actualAmount: amount("9.00"),
                    difference: amount("1.00"),
                    cashAttribution: BusinessAccountingCashAttribution(
                        registerId: "register_1",
                        registerLabel: "Main register",
                        sessionId: "session_1",
                        sessionStatus: "CLOSED",
                        businessDate: "2026-08-03"
                    ),
                    drillDown: drillDown("reconciliation")
                )
            ],
            closeChecklist: BusinessAccountingCloseChecklist(
                status: "BLOCKED",
                completedItems: 9,
                requiredItems: 10,
                blockingItems: 1,
                items: [
                    BusinessAccountingCloseChecklistItem(
                        id: "close_1",
                        title: "Reconciliation complete",
                        status: "BLOCKED",
                        blocking: true,
                        explanation: "Resolve the cash variance.",
                        evidenceIds: ["evidence_close_1"]
                    )
                ]
            ),
            financialStatements: statements ?? allStatements(),
            generatedAt: "2026-08-03T20:00:00Z",
            sourceRevision: "snapshot_revision_1"
        )
    }
}

private final class BusinessAccountingReviewRepositoryStub:
    BusinessAccountingReviewRepository,
    @unchecked Sendable
{
    let snapshotResult: Result<
        BusinessAccountingReviewSnapshot,
        BusinessAccountingReviewRepositoryError
    >
    let receiptResult: Result<
        BusinessAccountingReviewDecisionReceipt,
        BusinessAccountingReviewRepositoryError
    >

    var loadedScopes: [BusinessAccountingReviewScope] = []
    var submittedScopes: [BusinessAccountingReviewScope] = []
    var submittedIdentities: [BusinessMutationIdentity] = []
    var submittedCommands: [BusinessAccountingReviewDecisionCommand] = []

    init(
        snapshot: BusinessAccountingReviewSnapshot,
        receipt: BusinessAccountingReviewDecisionReceipt = BusinessAccountingReviewDecisionReceipt(
            commandId: "cmd_default",
            workItemId: "work_1",
            version: 5,
            status: .reviewed,
            sourceRevision: "revision_default"
        )
    ) {
        self.snapshotResult = .success(snapshot)
        self.receiptResult = .success(receipt)
    }

    init(
        snapshotResult: Result<
            BusinessAccountingReviewSnapshot,
            BusinessAccountingReviewRepositoryError
        >
    ) {
        self.snapshotResult = snapshotResult
        self.receiptResult = .failure(.runtimeEndpointUnavailable)
    }

    func loadSnapshot(
        scope: BusinessAccountingReviewScope
    ) async throws -> BusinessAccountingReviewSnapshot {
        loadedScopes.append(scope)
        return try snapshotResult.get()
    }

    func submitDecision(
        scope: BusinessAccountingReviewScope,
        identity: BusinessMutationIdentity,
        command: BusinessAccountingReviewDecisionCommand
    ) async throws -> BusinessAccountingReviewDecisionReceipt {
        submittedScopes.append(scope)
        submittedIdentities.append(identity)
        submittedCommands.append(command)
        return try receiptResult.get()
    }
}

private struct BusinessAccountingReviewRecordedRequest {
    let method: HTTPMethod
    let path: String
    let queryItems: [URLQueryItem]
    let headers: [String: String]
    let body: Data?
}

private final class BusinessAccountingReviewAPIClientSpy:
    APIClient,
    @unchecked Sendable
{
    let snapshot: BusinessAccountingReviewSnapshot
    let receipt: BusinessAccountingReviewDecisionReceipt
    var requests: [BusinessAccountingReviewRecordedRequest] = []

    init(
        snapshot: BusinessAccountingReviewSnapshot,
        receipt: BusinessAccountingReviewDecisionReceipt
    ) {
        self.snapshot = snapshot
        self.receipt = receipt
    }

    func send<Response: Decodable>(
        _ request: APIRequest<Response>
    ) async throws -> Response {
        requests.append(
            BusinessAccountingReviewRecordedRequest(
                method: request.method,
                path: request.path,
                queryItems: request.queryItems,
                headers: request.headers,
                body: request.body
            )
        )

        if Response.self == BusinessAccountingReviewSnapshot.self {
            return snapshot as! Response
        }
        if Response.self == BusinessAccountingReviewDecisionReceipt.self {
            return receipt as! Response
        }
        throw BusinessAccountingReviewRepositoryError.invalidResponse
    }
}
