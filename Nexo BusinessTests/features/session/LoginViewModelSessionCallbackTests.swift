//
//  LoginViewModelSessionCallbackTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import XCTest
@testable import Nexo_Business

@MainActor
class LoginViewModelSessionCallbackTests: XCTestCase {
    func testLoginSuccessCallsSessionCallback() async {
        let repository = TestAuthRepository(result: .success(
            LoginResponse(
                accessToken: "access-token",
                refreshToken: "refresh-token",
                expiresAt: Date().addingTimeInterval(3600),
                user: AuthenticatedUser(
                    id: "usr_test",
                    email: "operador@nexo.test",
                    displayName: "Operador Test"
                )
            )
        ))
        var didCallCallback = false
        let viewModel = LoginViewModel(
            authRepository: repository,
            onLoginSucceeded: {
                didCallCallback = true
            }
        )
        viewModel.email = "operador@nexo.test"
        viewModel.password = "secret"

        await viewModel.login()

        XCTAssertTrue(viewModel.didLogin)
        XCTAssertTrue(didCallCallback)
        XCTAssertNil(viewModel.errorMessage)
    }

    func testLoginFailureDoesNotCallSessionCallback() async {
        let repository = TestAuthRepository(result: .failure(
            APIError.server(
                statusCode: 401,
                code: "invalid_credentials",
                message: "Invalid credentials",
                requestId: "req_login"
            )
        ))
        var didCallCallback = false
        let viewModel = LoginViewModel(
            authRepository: repository,
            onLoginSucceeded: {
                didCallCallback = true
            }
        )
        viewModel.email = "operador@nexo.test"
        viewModel.password = "bad-secret"

        await viewModel.login()

        XCTAssertFalse(viewModel.didLogin)
        XCTAssertFalse(didCallCallback)
        XCTAssertEqual(viewModel.errorMessage, "Tu sesión caducó. Vuelve a iniciar sesión.")
    }

    func testServerActiveSessionLimitCodeEnablesSafeRecovery() async {
        let repository = ControlledAuthRepository(loginBehavior: .activeSessionLimit)
        let viewModel = LoginViewModel(authRepository: repository)
        viewModel.email = "operator@example.test"
        viewModel.password = "fixture-password"

        await viewModel.login()
        await viewModel.login()

        XCTAssertTrue(viewModel.isSessionLimitReached)
        XCTAssertEqual(
            viewModel.sessionLimitMessage,
            "Ya alcanzaste el máximo de dispositivos activos. Puedes cerrar las sesiones anteriores e ingresar nuevamente."
        )
        XCTAssertNil(viewModel.errorMessage)
        let calls = await repository.loginCallCount()
        XCTAssertEqual(calls, 1)
    }

    func testConcurrentLoginAttemptsCreateOnlyOneRepositoryCall() async {
        let repository = ControlledAuthRepository(loginBehavior: .suspendedSuccess)
        var callbackCount = 0
        let viewModel = LoginViewModel(
            authRepository: repository,
            onLoginSucceeded: { callbackCount += 1 }
        )
        viewModel.email = "operator@example.test"
        viewModel.password = "fixture-password"

        let first = Task { await viewModel.login() }
        await repository.waitUntilLoginStarted()
        let second = Task { await viewModel.login() }
        for _ in 0..<20 { await Task.yield() }

        let inFlightCalls = await repository.loginCallCount()
        XCTAssertEqual(inFlightCalls, 1)

        await repository.completeAllLoginCalls()
        await first.value
        await second.value

        let finalCalls = await repository.loginCallCount()
        XCTAssertEqual(finalCalls, 1)
        XCTAssertEqual(callbackCount, 1)
        XCTAssertTrue(viewModel.didLogin)
        XCTAssertFalse(viewModel.isLoading)
    }

    func testCompletedLoginRejectsRepeatedSubmission() async {
        let repository = ControlledAuthRepository(loginBehavior: .immediateSuccess)
        var callbackCount = 0
        let viewModel = LoginViewModel(
            authRepository: repository,
            onLoginSucceeded: { callbackCount += 1 }
        )
        viewModel.email = "operator@example.test"
        viewModel.password = "fixture-password"

        await viewModel.login()
        await viewModel.login()

        let calls = await repository.loginCallCount()
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(callbackCount, 1)
        XCTAssertTrue(viewModel.didLogin)
    }

}

private class TestAuthRepository: AuthRepository, @unchecked Sendable {
    func recoverSessions(email: String, password: String) async throws -> Nexo_Business.LoginResponse {
        throw APIError.server(
            statusCode: 501,
            code: "test_double_not_implemented",
            message: "recoverSessions is not implemented for this test double.",
            requestId: "test_login_callback"
        )
    }
    
    func listSessions() async throws -> [Nexo_Business.AuthUserSession] {
        throw APIError.server(
            statusCode: 501,
            code: "test_double_not_implemented",
            message: "listSessions is not implemented for this test double.",
            requestId: "test_login_callback"
        )
    }
    
    func revokeSession(sessionId: String, reason: String) async throws -> Nexo_Business.RevokeAuthSessionResponse {
        throw APIError.server(
            statusCode: 501,
            code: "test_double_not_implemented",
            message: "revokeSession is not implemented for this test double.",
            requestId: "test_login_callback"
        )
    }
    
    func revokeAllSessions(reason: String) async throws -> Nexo_Business.RevokeAuthSessionResponse {
        throw APIError.server(
            statusCode: 501,
            code: "test_double_not_implemented",
            message: "revokeAllSessions is not implemented for this test double.",
            requestId: "test_login_callback"
        )
    }
    
    private let result: Result<LoginResponse, Error>

    init(result: Result<LoginResponse, Error>) {
        self.result = result
    }

    func login(email: String, password: String) async throws -> LoginResponse {
        try result.get()
    }

    func logout() async throws {}
}

@MainActor
private final class ControlledAuthRepository: AuthRepository {
    enum LoginBehavior: Sendable {
        case immediateSuccess
        case suspendedSuccess
        case activeSessionLimit
    }

    private let loginBehavior: LoginBehavior
    private let response: LoginResponse
    private var loginCalls = 0
    private var loginContinuations: [CheckedContinuation<LoginResponse, Never>] = []

    init(loginBehavior: LoginBehavior) {
        self.loginBehavior = loginBehavior
        self.response = LoginResponse(
            accessToken: "fixture-access",
            refreshToken: "fixture-refresh",
            expiresAt: Date().addingTimeInterval(3600),
            user: AuthenticatedUser(
                id: "usr_single_flight",
                email: "operator@example.test",
                displayName: "Operador Test"
            )
        )
    }

    func login(email: String, password: String) async throws -> LoginResponse {
        loginCalls += 1
        switch loginBehavior {
        case .immediateSuccess:
            return response
        case .suspendedSuccess:
            return await withCheckedContinuation { continuation in
                loginContinuations.append(continuation)
            }
        case .activeSessionLimit:
            throw APIError.server(
                statusCode: 403,
                code: "ACTIVE_SESSION_LIMIT_REACHED",
                message: "Solicitud rechazada.",
                requestId: "req_session_limit"
            )
        }
    }

    func waitUntilLoginStarted() async {
        while loginCalls == 0 {
            await Task.yield()
        }
    }

    func loginCallCount() -> Int {
        loginCalls
    }

    func completeAllLoginCalls() {
        let continuations = loginContinuations
        loginContinuations.removeAll()
        for continuation in continuations {
            continuation.resume(returning: response)
        }
    }

    func recoverSessions(email: String, password: String) async throws -> LoginResponse {
        response
    }

    func listSessions() async throws -> [AuthUserSession] {
        []
    }

    func revokeSession(sessionId: String, reason: String) async throws -> RevokeAuthSessionResponse {
        RevokeAuthSessionResponse(revokedSessions: 0, revokedRefreshTokens: 0)
    }

    func revokeAllSessions(reason: String) async throws -> RevokeAuthSessionResponse {
        RevokeAuthSessionResponse(revokedSessions: 0, revokedRefreshTokens: 0)
    }

    func logout() async throws {}
}
