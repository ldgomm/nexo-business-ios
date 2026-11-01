import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessCashReadLifetimeTests: XCTestCase {
    private let denied = APIError.server(statusCode: 403, code: nil, message: "Forbidden", requestId: nil)
    private let offline = APIError.transport("Offline")

    private func makeModel(_ repository: CashLifetimeRepository, permissions: Set<String> = ["*"],
        organization: String = "org_test", branch: String = "branch_test",
        capabilities: CashCapabilities? = nil,
        context: @escaping () -> Bool = { true }, surface: @escaping () -> Bool = { true },
        onDenied: @escaping (APIError) -> Void = { _ in }) -> CashDashboardViewModel {
        CashDashboardViewModel(organizationId: organization, branchId: branch, permissions: permissions,
            cashCapabilities: capabilities, cashRepository: repository,
            isContextCurrent: context, onAccessDenied: onDenied)
            .makeNativeCashModel(isSurfaceActive: surface)
    }

    private func assertHidden(_ value: CashDashboardViewModel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(value.hasAuthorizedRead, file: file, line: line)
        XCTAssertNil(value.currentSession, file: file, line: line)
        XCTAssertNil(value.lastMovement, file: file, line: line)
        XCTAssertNil(value.successMessage, file: file, line: line)
        XCTAssertEqual(value.openingAmount, "", file: file, line: line)
        XCTAssertEqual(value.countedAmount, "", file: file, line: line)
        XCTAssertEqual(value.movementAmount, "", file: file, line: line)
        XCTAssertEqual(value.movementNote, "", file: file, line: line)
        XCTAssertFalse(value.showsMovementConfirmation, file: file, line: line)
        XCTAssertFalse(value.showsCloseConfirmation, file: file, line: line)
        XCTAssertFalse(value.canOpen, file: file, line: line)
        XCTAssertFalse(value.canClose, file: file, line: line)
        XCTAssertFalse(value.canRegisterMovement, file: file, line: line)
        XCTAssertEqual(value.currentExpectedDisplay, "Saldo sin verificar", file: file, line: line)
    }

    private func prepareMovement(_ value: CashDashboardViewModel, amount: String = "2.00") {
        value.movementType = .inflow
        value.movementAmount = amount
        value.movementNote = " Ajuste contado "
        value.prepareMovementConfirmation()
    }

    func testNativeCopyDiscardsSeedSessionDraftsAndMessages() async {
        let repo = CashLifetimeRepository()
        let seed = CashDashboardViewModel(organizationId: "org_test", branchId: "branch_test", permissions: ["*"],
            initialSession: CashLifetimeFixture.session(), cashRepository: repo)
        seed.openingAmount = "900.00"
        seed.countedAmount = "800.00"
        seed.movementAmount = "700.00"
        seed.successMessage = "Old result"
        let value = seed.makeNativeCashModel()
        assertHidden(value)
        XCTAssertEqual(repo.readCalls, 0)
        await value.resume()
        XCTAssertEqual(repo.readCalls, 1)
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.countedAmount, "20.00")
        XCTAssertNil(value.successMessage)
    }

    func testAbsentCurrentSessionIsOnlyKnownAfterOwnSuccessfulRead() async {
        let repo = CashLifetimeRepository()
        repo.session = nil
        let value = makeModel(repo)
        assertHidden(value)
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.state, .loaded(nil))
        XCTAssertTrue(value.canOpen)
        XCTAssertEqual(repo.lastReadOrganization, "org_test")
        XCTAssertEqual(repo.lastReadBranch, "branch_test")
    }

    func testReadRejectsBlankIdentityForeignBranchAndUnknownStatus() async {
        for session in [CashLifetimeFixture.session(id: " "), CashLifetimeFixture.session(branch: "other"),
            CashLifetimeFixture.session(branch: ""), CashLifetimeFixture.session(status: "paused")] {
            let repo = CashLifetimeRepository()
            repo.session = session
            let value = makeModel(repo)
            await value.load()
            assertHidden(value)
            XCTAssertNotNil(value.errorMessage)
        }
    }

    func testReadRejectsMalformedMoneyAndMixedCurrencies() async {
        for session in [CashLifetimeFixture.session(expected: "2junk"),
            CashLifetimeFixture.session(expected: "NaN"), CashLifetimeFixture.session(currency: ""),
            CashSession(id: "cash_test", branchId: "branch_test", status: "open", openedAt: nil, closedAt: nil,
                openingAmount: MoneyAmount(amount: "20.00"), countedAmount: nil,
                expectedAmount: MoneyAmount(amount: "20.00", currency: "EUR"))] {
            let repo = CashLifetimeRepository()
            repo.session = session
            let value = makeModel(repo)
            await value.load()
            assertHidden(value)
        }
    }

    func testKnownClosedSessionAllowsOpeningWithoutClaimingItIsOpen() async {
        let repo = CashLifetimeRepository()
        repo.session = CashLifetimeFixture.session(status: "closed")
        let value = makeModel(repo)
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.isOpen)
        XCTAssertTrue(value.canOpen)
        XCTAssertFalse(value.canClose)
        XCTAssertFalse(value.canRegisterMovement)
    }

    func testResumeDoesNotDuplicateCurrentRead() async {
        let repo = CashLifetimeRepository()
        let held = CashLifetimeHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }
        let value = makeModel(repo)
        let first = Task { await value.resume() }
        await fulfillment(of: [held.entered], timeout: 2)
        await value.resume()
        await value.loadIfNeeded()
        XCTAssertEqual(repo.readCalls, 1)
        held.resolve(CashCurrentSessionResponse(session: CashLifetimeFixture.session()))
        await first.value
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testReplacementReadWinsOverLateSuccess() async {
        let repo = CashLifetimeRepository()
        let held = CashLifetimeHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }
        let value = makeModel(repo)
        let old = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        repo.readHandler = nil
        repo.session = CashLifetimeFixture.session(id: "new_cash")
        await value.load()
        held.resolve(CashCurrentSessionResponse(session: CashLifetimeFixture.session()))
        await old.value
        XCTAssertEqual(value.currentSession?.id, "new_cash")
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testLateDenialCannotPoisonReplacementRead() async {
        let repo = CashLifetimeRepository()
        let held = CashLifetimeHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }
        var callbacks = 0
        let value = makeModel(repo, onDenied: { _ in callbacks += 1 })
        let old = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        repo.readHandler = nil
        await value.load()
        held.fail(denied)
        await old.value
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertEqual(callbacks, 0)
    }

    func testOldDeferCannotClearReplacementSpinner() async {
        let repo = CashLifetimeRepository()
        let first = CashLifetimeHeld<CashCurrentSessionResponse>()
        let second = CashLifetimeHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await first.value() }
        let value = makeModel(repo)
        let old = Task { await value.load() }
        await fulfillment(of: [first.entered], timeout: 2)
        repo.readHandler = { try await second.value() }
        let fresh = Task { await value.load() }
        await fulfillment(of: [second.entered], timeout: 2)
        first.resolve(CashCurrentSessionResponse(session: nil))
        await old.value
        XCTAssertTrue(value.isLoading)
        assertHidden(value)
        second.resolve(CashCurrentSessionResponse(session: CashLifetimeFixture.session()))
        await fresh.value
        XCTAssertFalse(value.isLoading)
        XCTAssertTrue(value.hasAuthorizedRead)
    }

    func testRefreshImmediatelyRetiresBalancesDraftsAndConfirmation() async {
        let repo = CashLifetimeRepository()
        let value = makeModel(repo)
        await value.load()
        prepareMovement(value)
        XCTAssertTrue(value.showsMovementConfirmation)
        let held = CashLifetimeHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }
        let refresh = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        assertHidden(value)
        held.resolve(CashCurrentSessionResponse(session: CashLifetimeFixture.session()))
        await refresh.value
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.showsMovementConfirmation)
        XCTAssertEqual(value.movementAmount, "")
    }

    func testTransportFailureCannotRetainEarlierCashRead() async {
        let repo = CashLifetimeRepository()
        let value = makeModel(repo)
        await value.load()
        repo.readFailure = offline
        await value.load()
        assertHidden(value)
        XCTAssertFalse(value.isAccessDenied)
        XCTAssertNotNil(value.errorMessage)
    }

    func testCancelledReadCannotPublishEvenWhenRepositoryReturnsSuccess() async {
        let repo = CashLifetimeRepository()
        let held = CashLifetimeHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }
        let value = makeModel(repo)
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel()
        held.resolve(CashCurrentSessionResponse(session: CashLifetimeFixture.session()))
        await task.value
        assertHidden(value)
        XCTAssertFalse(value.isLoading)
    }

    func testDenialClearsReadAndOnlySuccessfulFreshReadRestoresIt() async {
        let repo = CashLifetimeRepository()
        var callbacks = 0
        let value = makeModel(repo, onDenied: { _ in callbacks += 1 })
        await value.load()
        repo.readFailure = denied
        await value.load()
        assertHidden(value)
        XCTAssertTrue(value.isAccessDenied)
        XCTAssertEqual(callbacks, 1)
        repo.readFailure = offline
        await value.load()
        XCTAssertTrue(value.isAccessDenied)
        assertHidden(value)
        repo.readFailure = nil
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.isAccessDenied)
    }

    func testContextLossHidesImmediatelyAndInvalidationIsPermanent() async {
        let repo = CashLifetimeRepository()
        var current = true
        let value = makeModel(repo, context: { current })
        await value.load()
        prepareMovement(value)
        current = false
        assertHidden(value)
        value.invalidateContext()
        current = true
        await value.resume()
        assertHidden(value)
        XCTAssertEqual(repo.readCalls, 1)
    }

    func testSurfaceLossHidesBeforeCallbackAndResumeRequiresFreshRead() async {
        let repo = CashLifetimeRepository()
        var visible = true
        let value = makeModel(repo, surface: { visible })
        await value.load()
        visible = false
        assertHidden(value)
        value.suspend()
        visible = true
        assertHidden(value)
        await value.resume()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(repo.readCalls, 2)
    }

    func testSuspendedReadCannotRepopulateSurface() async {
        let repo = CashLifetimeRepository()
        let held = CashLifetimeHeld<CashCurrentSessionResponse>()
        repo.readHandler = { try await held.value() }
        let value = makeModel(repo)
        let task = Task { await value.load() }
        await fulfillment(of: [held.entered], timeout: 2)
        value.suspend()
        held.resolve(CashCurrentSessionResponse(session: CashLifetimeFixture.session()))
        await task.value
        assertHidden(value)
        repo.readHandler = nil
        await value.resume()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(repo.readCalls, 2)
    }

    func testInvalidScopeMissingPermissionAndInactiveContextDoNotIssueRequests() async {
        let repo = CashLifetimeRepository()
        let values = [makeModel(repo, organization: " "), makeModel(repo, branch: ""),
            makeModel(repo, permissions: []), makeModel(repo, context: { false }), makeModel(repo, surface: { false })]
        for value in values {
            await value.load()
            await value.openCash()
            await value.closeCash()
            await value.registerMovement()
            assertHidden(value)
        }
        XCTAssertEqual(repo.readCalls + repo.openCalls + repo.closeCalls + repo.movementCalls, 0)
    }

    func testOpenOnlyPermissionNeverInventsAnEmptyReadOrExposesSession() async {
        let repo = CashLifetimeRepository()
        let value = makeModel(repo, permissions: ["cash.session.open"])
        await value.load()
        XCTAssertEqual(repo.readCalls, 0)
        XCTAssertFalse(value.hasAuthorizedRead)
        XCTAssertNotEqual(value.state, .loaded(nil))
        XCTAssertTrue(value.canOpen)
        value.openingAmount = "20.00"
        await value.openCash()
        XCTAssertEqual(repo.openCalls, 1)
        XCTAssertNil(value.currentSession)
        XCTAssertFalse(value.hasAuthorizedRead)
        XCTAssertFalse(value.canOpen)
        XCTAssertNotNil(value.successMessage)
        XCTAssertEqual(repo.readCalls, 0)
    }

    func testOpenOnlyDenialCannotBeClearedBySkippingRead() async {
        let repo = CashLifetimeRepository()
        repo.openFailure = denied
        let value = makeModel(repo, permissions: ["cash.session.open"])
        await value.load()
        await value.openCash()
        XCTAssertTrue(value.isAccessDenied)
        await value.load()
        await value.openCash()
        assertHidden(value)
        XCTAssertEqual(repo.openCalls, 1)
        XCTAssertEqual(repo.readCalls, 0)
    }

    func testAllCommandsAreBlockedBeforeOwnRead() async {
        let repo = CashLifetimeRepository()
        let value = makeModel(repo)
        value.openingAmount = "20.00"
        prepareMovement(value)
        value.prepareCloseConfirmation()
        await value.openCash()
        await value.registerMovement()
        await value.closeCash()
        XCTAssertEqual(repo.openCalls + repo.movementCalls + repo.closeCalls, 0)
        assertHidden(value)
    }

    func testOpenCapturesCanonicalAmountNoteAndMutationIdentity() async {
        let repo = CashLifetimeRepository()
        repo.session = nil
        let value = makeModel(repo)
        await value.load()
        value.openingAmount = " 20,00 "
        value.openingNote = " Turno mañana "
        await value.openCash()
        XCTAssertEqual(repo.lastOpenRequest?.openingAmount, "20.00")
        XCTAssertEqual(repo.lastOpenRequest?.note, "Turno mañana")
        XCTAssertEqual(repo.lastOpenRequest?.branchId, "branch_test")
        XCTAssertNotNil(repo.lastOpenRequest?.requestId)
        XCTAssertTrue(repo.lastOpenKey?.rawValue.hasPrefix("cash-open-") == true)
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertTrue(value.isOpen)
        XCTAssertNotNil(value.successMessage)
    }

    func testInvalidAmountsCannotReachAnyCommandRepository() async {
        for amount in ["-1", "", "NaN", "2junk", "1e3", "--1", "1.2.3"] {
            let repo = CashLifetimeRepository()
            repo.session = nil
            let value = makeModel(repo)
            await value.load()
            value.openingAmount = amount
            await value.openCash()
            repo.session = CashLifetimeFixture.session()
            await value.load()
            prepareMovement(value, amount: amount)
            await value.registerMovement()
            value.countedAmount = amount
            value.prepareCloseConfirmation()
            await value.closeCash()
            XCTAssertEqual(repo.openCalls + repo.movementCalls + repo.closeCalls, 0, amount)
        }
    }

    func testOpenRejectsForeignScopeWrongAmountClosedStatusAndEmptyIdentity() async {
        for session in [CashLifetimeFixture.session(branch: "foreign"), CashLifetimeFixture.session(opening: "21.00"),
            CashLifetimeFixture.session(status: "closed"), CashLifetimeFixture.session(id: "")] {
            let repo = CashLifetimeRepository()
            repo.session = nil
            repo.openHandler = { CashSessionResponse(session: session) }
            let value = makeModel(repo)
            await value.load()
            value.openingAmount = "20.00"
            await value.openCash()
            assertHidden(value)
            XCTAssertNotNil(value.errorMessage)
        }
    }

    func testMovementRequiresCurrentUncancelledConfirmation() async {
        let repo = CashLifetimeRepository()
        let value = makeModel(repo)
        await value.load()
        value.movementAmount = "2.00"
        await value.registerMovement()
        XCTAssertEqual(repo.movementCalls, 0)
        prepareMovement(value)
        value.cancelMovementConfirmation()
        await value.registerMovement()
        XCTAssertEqual(repo.movementCalls, 0)
        prepareMovement(value)
        value.showsMovementConfirmation = false
        await value.registerMovement()
        XCTAssertEqual(repo.movementCalls, 1)
    }

    func testChangedMovementDraftInvalidatesConfirmation() async {
        let repo = CashLifetimeRepository()
        let value = makeModel(repo)
        await value.load()
        prepareMovement(value)
        value.movementAmount = "3.00"
        XCTAssertFalse(value.showsMovementConfirmation)
        await value.registerMovement()
        XCTAssertEqual(repo.movementCalls, 0)
        XCTAssertNotNil(value.errorMessage)
    }

    func testMovementPublishesOnlyMatchingSessionReceiptAndImmutableRequest() async {
        let repo = CashLifetimeRepository()
        let value = makeModel(repo)
        await value.load()
        prepareMovement(value)
        await value.registerMovement()
        XCTAssertEqual(repo.lastMovementSession, "cash_test")
        XCTAssertEqual(repo.lastMovementRequest?.amount, "2.00")
        XCTAssertEqual(repo.lastMovementRequest?.note, "Ajuste contado")
        XCTAssertEqual(repo.lastMovementRequest?.type, .inflow)
        XCTAssertTrue(repo.lastMovementKey?.rawValue.hasPrefix("cash-movement-") == true)
        XCTAssertNotNil(repo.lastMovementRequest?.requestId)
        XCTAssertEqual(value.lastMovement?.id, "movement_test")
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.movementAmount, "")
    }

    func testMovementWithoutReturnedSessionDoesNotInventUpdatedBalance() async {
        let repo = CashLifetimeRepository()
        repo.movementHandler = { CashMovementResponse(movement: CashLifetimeFixture.movement()) }
        let value = makeModel(repo)
        await value.load()
        prepareMovement(value)
        await value.registerMovement()
        XCTAssertFalse(value.hasAuthorizedRead)
        XCTAssertNil(value.currentSession)
        XCTAssertNotNil(value.lastMovement)
        XCTAssertNotNil(value.successMessage)
        XCTAssertFalse(value.canClose)
        XCTAssertFalse(value.canRegisterMovement)
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertNil(value.lastMovement)
    }

    func testMovementRejectsWrongRelationTypeAmountCurrencyOrIdentifier() async {
        for movement in [CashLifetimeFixture.movement(session: "other"), CashLifetimeFixture.movement(type: .outflow),
            CashLifetimeFixture.movement(amount: "3.00"), CashLifetimeFixture.movement(currency: "EUR"),
            CashLifetimeFixture.movement(id: " ")] {
            let repo = CashLifetimeRepository()
            repo.movementHandler = { CashMovementResponse(movement: movement, session: CashLifetimeFixture.session()) }
            let value = makeModel(repo)
            await value.load()
            prepareMovement(value)
            await value.registerMovement()
            assertHidden(value)
            XCTAssertNotNil(value.errorMessage)
        }
    }

    func testMovementRejectsReplacedForeignOrClosedReturnedSession() async {
        for session in [CashLifetimeFixture.session(id: "other"), CashLifetimeFixture.session(branch: "other"),
            CashLifetimeFixture.session(status: "closed")] {
            let repo = CashLifetimeRepository()
            repo.movementHandler = { CashMovementResponse(movement: CashLifetimeFixture.movement(), session: session) }
            let value = makeModel(repo)
            await value.load()
            prepareMovement(value)
            await value.registerMovement()
            assertHidden(value)
        }
    }

    func testCloseConfirmationPreservesEnteredCountAndCapturesRequestIdentity() async {
        let repo = CashLifetimeRepository()
        repo.closeHandler = { CashSessionResponse(session: CashLifetimeFixture.session(status: "closed", counted: "17.00")) }
        let value = makeModel(repo)
        await value.load()
        value.countedAmount = "17,00"
        value.closingNote = " Diferencia revisada "
        value.prepareCloseConfirmation()
        XCTAssertEqual(value.countedAmount, "17,00")
        XCTAssertTrue(value.showsCloseConfirmation)
        value.showsCloseConfirmation = false
        await value.closeCash()
        XCTAssertEqual(repo.lastCloseSession, "cash_test")
        XCTAssertEqual(repo.lastCloseRequest?.countedAmount, "17.00")
        XCTAssertEqual(repo.lastCloseRequest?.note, "Diferencia revisada")
        XCTAssertNotNil(repo.lastCloseRequest?.requestId)
        XCTAssertTrue(repo.lastCloseKey?.rawValue.hasPrefix("cash-close-") == true)
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertFalse(value.isOpen)
    }

    func testCloseCannotUseCancelledOrChangedConfirmation() async {
        let repo = CashLifetimeRepository()
        let value = makeModel(repo)
        await value.load()
        value.prepareCloseConfirmation()
        value.cancelCloseConfirmation()
        await value.closeCash()
        value.prepareCloseConfirmation()
        value.countedAmount = "19.00"
        await value.closeCash()
        XCTAssertEqual(repo.closeCalls, 0)
    }

    func testCloseRejectsWrongIdentityBranchStatusOrCount() async {
        for session in [CashLifetimeFixture.session(id: "other", status: "closed"),
            CashLifetimeFixture.session(branch: "other", status: "closed"),
            CashLifetimeFixture.session(), CashLifetimeFixture.session(status: "closed", counted: "19.00")] {
            let repo = CashLifetimeRepository()
            repo.closeHandler = { CashSessionResponse(session: session) }
            let value = makeModel(repo)
            await value.load()
            value.prepareCloseConfirmation()
            await value.closeCash()
            assertHidden(value)
        }
    }

    func testUnsupportedCommandCurrencyDoesNotSendDefaultCurrencyAmounts() async {
        let repo = CashLifetimeRepository()
        repo.session = CashLifetimeFixture.session(currency: "EUR")
        let value = makeModel(repo)
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(value.currentExpectedAmount?.currency, "EUR")
        prepareMovement(value)
        value.prepareCloseConfirmation()
        await value.registerMovement()
        await value.closeCash()
        XCTAssertFalse(value.canClose)
        XCTAssertFalse(value.canRegisterMovement)
        XCTAssertEqual(repo.movementCalls + repo.closeCalls, 0)
        repo.session = CashLifetimeFixture.session(status: "closed", currency: "EUR")
        await value.load()
        await value.openCash()
        XCTAssertFalse(value.canOpen)
        XCTAssertEqual(repo.openCalls, 0)
    }

    func testMissingMoneyDoesNotInventAnExpectedAmountForCommands() async {
        let repo = CashLifetimeRepository()
        repo.session = CashSession(id: "cash_test", branchId: "branch_test", status: "open", openedAt: nil,
            closedAt: nil, openingAmount: nil, countedAmount: nil)
        let value = makeModel(repo)
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertNil(value.currentExpectedAmount)
        XCTAssertEqual(value.currentExpectedDisplay, "Saldo sin verificar")
        XCTAssertEqual(value.closingDifferenceDisplay, "Diferencia sin verificar")
        XCTAssertEqual(value.countedAmount, "")
        XCTAssertFalse(value.canClose)
        XCTAssertFalse(value.canRegisterMovement)
    }

    func testCapabilitiesRemainAuthoritativeOverLegacyPermissions() async {
        let repo = CashLifetimeRepository()
        let readOnly = CashCapabilities(canViewCurrent: true, canOpen: false, canClose: false,
            canRegisterInflow: false, canRegisterOutflow: false, canAdjust: false)
        let value = makeModel(repo, capabilities: readOnly)
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        prepareMovement(value)
        value.prepareCloseConfirmation()
        await value.closeCash()
        await value.registerMovement()
        XCTAssertFalse(value.canClose)
        XCTAssertFalse(value.canRegisterMovement)
        XCTAssertEqual(repo.closeCalls + repo.movementCalls, 0)
        let allowed = makeModel(repo, permissions: [], capabilities: CashCapabilities(canViewCurrent: true,
            canOpen: true, canClose: true, canRegisterInflow: true, canRegisterOutflow: true, canAdjust: true))
        await allowed.load()
        XCTAssertTrue(allowed.canClose)
    }

    func testParentAndDestinationContextChecksCompose() async {
        let repo = CashLifetimeRepository()
        var parent = true
        var destination = true
        let seed = CashDashboardViewModel(organizationId: "org_test", branchId: "branch_test", permissions: ["*"],
            cashRepository: repo, isContextCurrent: { parent })
        let value = seed.makeNativeCashModel(isContextCurrent: { destination })
        await value.load()
        destination = false
        assertHidden(value)
        destination = true
        parent = false
        assertHidden(value)
        await value.load()
        XCTAssertEqual(repo.readCalls, 1)
    }

    func testReplayedSuccessIsReportedWithoutSendingAnotherMutation() async {
        let repo = CashLifetimeRepository()
        repo.session = nil
        repo.openHandler = { CashSessionResponse(session: CashLifetimeFixture.session(), idempotencyReplayed: true) }
        let value = makeModel(repo)
        await value.load()
        value.openingAmount = "20.00"
        await value.openCash()
        XCTAssertEqual(repo.openCalls, 1)
        XCTAssertEqual(value.successMessage, "Operación recuperada sin duplicarla.")
        await value.openCash()
        XCTAssertEqual(repo.openCalls, 1)
    }

    func testCurrentMutationDenialRetiresResultsAndPropagatesOnce() async {
        let repo = CashLifetimeRepository()
        repo.movementFailure = denied
        var callbacks = 0
        let value = makeModel(repo, onDenied: { _ in callbacks += 1 })
        await value.load()
        prepareMovement(value)
        await value.registerMovement()
        assertHidden(value)
        XCTAssertTrue(value.isAccessDenied)
        XCTAssertEqual(callbacks, 1)
        XCTAssertFalse(value.hasPendingOperation)
    }

    func testMutationTransportFailureRequiresExplicitReadAndNeverRetriesAutomatically() async {
        let repo = CashLifetimeRepository()
        repo.movementFailure = offline
        let value = makeModel(repo)
        await value.load()
        prepareMovement(value)
        await value.registerMovement()
        assertHidden(value)
        prepareMovement(value)
        await value.registerMovement()
        XCTAssertEqual(repo.movementCalls, 1)
        XCTAssertEqual(repo.readCalls, 1)
        repo.movementFailure = nil
        await value.load()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(repo.movementCalls, 1)
    }

    func testOpenPendingLockSurvivesRefreshSuspendAndResume() async {
        let repo = CashLifetimeRepository()
        repo.session = nil
        let held = CashLifetimeHeld<CashSessionResponse>()
        repo.openHandler = { try await held.value() }
        let value = makeModel(repo)
        await value.load()
        value.openingAmount = "20.00"
        let task = Task { await value.openCash() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(value.hasPendingOperation)
        value.openingAmount = "99.00"
        await value.load()
        value.suspend()
        await value.resume()
        value.openingAmount = "20.00"
        await value.openCash()
        XCTAssertTrue(value.hasPendingOperation)
        XCTAssertTrue(value.isMutating)
        XCTAssertEqual(repo.openCalls, 1)
        XCTAssertEqual(repo.readCalls, 1)
        XCTAssertEqual(repo.lastOpenRequest?.openingAmount, "20.00")
        held.resolve(CashSessionResponse(session: CashLifetimeFixture.session()))
        await task.value
        assertHidden(value)
        XCTAssertFalse(value.hasPendingOperation)
        XCTAssertFalse(value.isMutating)
        await value.resume()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(repo.readCalls, 2)
    }

    func testCancelledOpenKeepsPendingLockUntilIgnoredCancellationReturns() async {
        let repo = CashLifetimeRepository()
        repo.session = nil
        let held = CashLifetimeHeld<CashSessionResponse>()
        repo.openHandler = { try await held.value() }
        let value = makeModel(repo)
        await value.load()
        value.openingAmount = "20.00"
        let task = Task { await value.openCash() }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel()
        XCTAssertTrue(value.hasPendingOperation)
        value.openingAmount = "20.00"
        await value.openCash()
        XCTAssertEqual(repo.openCalls, 1)
        held.resolve(CashSessionResponse(session: CashLifetimeFixture.session()))
        await task.value
        assertHidden(value)
        XCTAssertFalse(value.hasPendingOperation)
        XCTAssertFalse(value.isMutating)
    }

    func testOpenLateDenialCannotPropagateAfterParentContextRetires() async {
        let repo = CashLifetimeRepository()
        repo.session = nil
        let held = CashLifetimeHeld<CashSessionResponse>()
        repo.openHandler = { try await held.value() }
        var current = true
        var callbacks = 0
        let value = makeModel(repo, context: { current }, onDenied: { _ in callbacks += 1 })
        await value.load()
        value.openingAmount = "20.00"
        let task = Task { await value.openCash() }
        await fulfillment(of: [held.entered], timeout: 2)
        current = false
        assertHidden(value)
        value.invalidateContext()
        held.fail(denied)
        await task.value
        current = true
        await value.resume()
        assertHidden(value)
        XCTAssertEqual(callbacks, 0)
        XCTAssertEqual(repo.readCalls, 1)
        XCTAssertFalse(value.hasPendingOperation)
    }

    func testMovementPendingLockSurvivesRefreshSuspendAndResume() async {
        let repo = CashLifetimeRepository()
        let held = CashLifetimeHeld<CashMovementResponse>()
        repo.movementHandler = { try await held.value() }
        let value = makeModel(repo)
        await value.load()
        prepareMovement(value)
        let task = Task { await value.registerMovement() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(value.hasPendingOperation)
        value.movementAmount = "99.00"
        await value.load()
        value.suspend()
        await value.resume()
        prepareMovement(value)
        await value.registerMovement()
        XCTAssertTrue(value.hasPendingOperation)
        XCTAssertTrue(value.isMutating)
        XCTAssertEqual(repo.movementCalls, 1)
        XCTAssertEqual(repo.readCalls, 1)
        XCTAssertEqual(repo.lastMovementRequest?.amount, "2.00")
        held.resolve(CashMovementResponse(movement: CashLifetimeFixture.movement(), session: CashLifetimeFixture.session()))
        await task.value
        assertHidden(value)
        XCTAssertFalse(value.hasPendingOperation)
        XCTAssertFalse(value.isMutating)
        await value.resume()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(repo.readCalls, 2)
    }

    func testCancelledMovementKeepsPendingLockUntilIgnoredCancellationReturns() async {
        let repo = CashLifetimeRepository()
        let held = CashLifetimeHeld<CashMovementResponse>()
        repo.movementHandler = { try await held.value() }
        let value = makeModel(repo)
        await value.load()
        prepareMovement(value)
        let task = Task { await value.registerMovement() }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel()
        XCTAssertTrue(value.hasPendingOperation)
        prepareMovement(value)
        await value.registerMovement()
        XCTAssertEqual(repo.movementCalls, 1)
        held.resolve(CashMovementResponse(movement: CashLifetimeFixture.movement(), session: CashLifetimeFixture.session()))
        await task.value
        assertHidden(value)
        XCTAssertFalse(value.hasPendingOperation)
        XCTAssertFalse(value.isMutating)
    }

    func testMovementLateDenialCannotPropagateAfterParentContextRetires() async {
        let repo = CashLifetimeRepository()
        let held = CashLifetimeHeld<CashMovementResponse>()
        repo.movementHandler = { try await held.value() }
        var current = true
        var callbacks = 0
        let value = makeModel(repo, context: { current }, onDenied: { _ in callbacks += 1 })
        await value.load()
        prepareMovement(value)
        let task = Task { await value.registerMovement() }
        await fulfillment(of: [held.entered], timeout: 2)
        current = false
        assertHidden(value)
        value.invalidateContext()
        held.fail(denied)
        await task.value
        current = true
        await value.resume()
        assertHidden(value)
        XCTAssertEqual(callbacks, 0)
        XCTAssertEqual(repo.readCalls, 1)
        XCTAssertFalse(value.hasPendingOperation)
    }

    func testClosePendingLockSurvivesRefreshSuspendAndResume() async {
        let repo = CashLifetimeRepository()
        let held = CashLifetimeHeld<CashSessionResponse>()
        repo.closeHandler = { try await held.value() }
        let value = makeModel(repo)
        await value.load()
        value.prepareCloseConfirmation()
        let task = Task { await value.closeCash() }
        await fulfillment(of: [held.entered], timeout: 2)
        XCTAssertTrue(value.hasPendingOperation)
        value.countedAmount = "99.00"
        await value.load()
        value.suspend()
        await value.resume()
        value.prepareCloseConfirmation()
        await value.closeCash()
        XCTAssertTrue(value.hasPendingOperation)
        XCTAssertTrue(value.isMutating)
        XCTAssertEqual(repo.closeCalls, 1)
        XCTAssertEqual(repo.readCalls, 1)
        XCTAssertEqual(repo.lastCloseRequest?.countedAmount, "20.00")
        held.resolve(CashSessionResponse(session: CashLifetimeFixture.session(status: "closed")))
        await task.value
        assertHidden(value)
        XCTAssertFalse(value.hasPendingOperation)
        XCTAssertFalse(value.isMutating)
        await value.resume()
        XCTAssertTrue(value.hasAuthorizedRead)
        XCTAssertEqual(repo.readCalls, 2)
    }

    func testCancelledCloseKeepsPendingLockUntilIgnoredCancellationReturns() async {
        let repo = CashLifetimeRepository()
        let held = CashLifetimeHeld<CashSessionResponse>()
        repo.closeHandler = { try await held.value() }
        let value = makeModel(repo)
        await value.load()
        value.prepareCloseConfirmation()
        let task = Task { await value.closeCash() }
        await fulfillment(of: [held.entered], timeout: 2)
        task.cancel()
        XCTAssertTrue(value.hasPendingOperation)
        value.prepareCloseConfirmation()
        await value.closeCash()
        XCTAssertEqual(repo.closeCalls, 1)
        held.resolve(CashSessionResponse(session: CashLifetimeFixture.session(status: "closed")))
        await task.value
        assertHidden(value)
        XCTAssertFalse(value.hasPendingOperation)
        XCTAssertFalse(value.isMutating)
    }

    func testCloseLateDenialCannotPropagateAfterParentContextRetires() async {
        let repo = CashLifetimeRepository()
        let held = CashLifetimeHeld<CashSessionResponse>()
        repo.closeHandler = { try await held.value() }
        var current = true
        var callbacks = 0
        let value = makeModel(repo, context: { current }, onDenied: { _ in callbacks += 1 })
        await value.load()
        value.prepareCloseConfirmation()
        let task = Task { await value.closeCash() }
        await fulfillment(of: [held.entered], timeout: 2)
        current = false
        assertHidden(value)
        value.invalidateContext()
        held.fail(denied)
        await task.value
        current = true
        await value.resume()
        assertHidden(value)
        XCTAssertEqual(callbacks, 0)
        XCTAssertEqual(repo.readCalls, 1)
        XCTAssertFalse(value.hasPendingOperation)
    }

    func testAlreadyCancelledCommandsDoNotStartRepositoryRequests() async {
        let repo = CashLifetimeRepository()
        repo.session = nil
        let value = makeModel(repo)
        await value.load()
        value.openingAmount = "20.00"
        let open = Task { await value.openCash() }
        open.cancel()
        await open.value
        repo.session = CashLifetimeFixture.session()
        await value.load()
        prepareMovement(value)
        let movement = Task { await value.registerMovement() }
        movement.cancel()
        await movement.value
        value.prepareCloseConfirmation()
        let close = Task { await value.closeCash() }
        close.cancel()
        await close.value
        XCTAssertEqual(repo.openCalls + repo.movementCalls + repo.closeCalls, 0)
        XCTAssertTrue(value.hasAuthorizedRead)
    }

}

private enum CashLifetimeFixture {
    static func session(id: String = "cash_test", branch: String = "branch_test", status: String = "open",
        opening: String = "20.00", expected: String = "20.00", counted: String? = nil, currency: String = "USD") -> CashSession {
        CashSession(id: id, branchId: branch, status: status, openedAt: nil, closedAt: nil,
            openingAmount: MoneyAmount(amount: opening, currency: currency),
            countedAmount: counted.map { MoneyAmount(amount: $0, currency: currency) },
            expectedAmount: MoneyAmount(amount: expected, currency: currency))
    }
    static func movement(id: String = "movement_test", session: String = "cash_test", type: CashMovementType = .inflow,
        amount: String = "2.00", currency: String = "USD") -> CashMovement {
        CashMovement(id: id, cashSessionId: session, type: type, amount: MoneyAmount(amount: amount, currency: currency),
            note: "Ajuste contado", status: "registered", createdAt: nil)
    }
}

@MainActor
private final class CashLifetimeHeld<Value> {
    let entered = XCTestExpectation(description: "Repository request suspended")
    private var continuation: CheckedContinuation<Value, Error>?
    private var result: Result<Value, Error>?
    func value() async throws -> Value {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { pending in
            continuation = pending
            entered.fulfill()
        }
    }
    func resolve(_ value: Value) { finish(.success(value)) }
    func fail(_ error: Error) { finish(.failure(error)) }
    private func finish(_ result: Result<Value, Error>) {
        self.result = result
        continuation?.resume(with: result)
        continuation = nil
    }
}

@MainActor
private final class CashLifetimeRepository: CashRepository {
    var session: CashSession? = CashLifetimeFixture.session()
    var readFailure: APIError?
    var openFailure: APIError?
    var movementFailure: APIError?
    var closeFailure: APIError?
    var readCalls = 0
    var openCalls = 0
    var movementCalls = 0
    var closeCalls = 0
    var lastReadOrganization: String?
    var lastReadBranch: String?
    var lastMovementKey: IdempotencyKey?
    var lastMovementRequest: RegisterCashMovementRequest?
    var lastMovementSession: String?
    var lastCloseKey: IdempotencyKey?
    var lastCloseRequest: CloseCashSessionRequest?
    var lastCloseSession: String?
    var lastOpenKey: IdempotencyKey?
    var lastOpenRequest: OpenCashSessionRequest?
    var readHandler: (() async throws -> CashCurrentSessionResponse)?
    var openHandler: (() async throws -> CashSessionResponse)?
    var movementHandler: (() async throws -> CashMovementResponse)?
    var closeHandler: (() async throws -> CashSessionResponse)?
    func current(
        organizationId: String,
        branchId: String
    ) async throws -> CashCurrentSessionResponse {
        readCalls += 1
        lastReadOrganization = organizationId
        lastReadBranch = branchId
        if let readHandler { return try await readHandler() }
        if let readFailure { throw readFailure }
        return CashCurrentSessionResponse(session: session)
    }

    func open(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: OpenCashSessionRequest
    ) async throws -> CashSessionResponse {
        openCalls += 1
        lastOpenKey = idempotencyKey
        lastOpenRequest = request
        if let openHandler { return try await openHandler() }
        if let openFailure { throw openFailure }
        return CashSessionResponse(session: CashLifetimeFixture.session())
    }

    func registerMovement(
        organizationId: String,
        cashSessionId: String,
        idempotencyKey: IdempotencyKey,
        request: RegisterCashMovementRequest
    ) async throws -> CashMovementResponse {
        movementCalls += 1
        lastMovementKey = idempotencyKey
        lastMovementRequest = request
        lastMovementSession = cashSessionId
        if let movementHandler { return try await movementHandler() }
        if let movementFailure { throw movementFailure }
        return CashMovementResponse(movement: CashLifetimeFixture.movement(), session: CashLifetimeFixture.session())
    }

    func close(
        organizationId: String,
        cashSessionId: String,
        idempotencyKey: IdempotencyKey,
        request: CloseCashSessionRequest
    ) async throws -> CashSessionResponse {
        closeCalls += 1
        lastCloseKey = idempotencyKey
        lastCloseRequest = request
        lastCloseSession = cashSessionId
        if let closeHandler { return try await closeHandler() }
        if let closeFailure { throw closeFailure }
        return CashSessionResponse(session: CashLifetimeFixture.session(status: "closed"))
    }

}

