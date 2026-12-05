import Amplify
import AWSCognitoAuthPlugin
import XCTest
@testable import StudioAuth

final class FakeBackend: AuthBackend, @unchecked Sendable {
    var sent: [String] = []
    var confirmed: [String] = []
    var token: String?
    var signedOut = false
    func sendCode(to email: String) async throws { sent.append(email) }
    func confirm(code: String) async throws -> ConfirmResult {
        confirmed.append(code)
        token = FakeBackend.jwt(["products": ["confessional": "plus"]])
        return .signedIn
    }
    func idToken(forceRefresh: Bool) async throws -> String? { token }
    func signOut() async throws { signedOut = true; token = nil }

    static func jwt(_ payload: [String: Any]) -> String {
        let b64 = { (d: Data) in d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
        return [b64(Data(#"{"alg":"RS256"}"#.utf8)), b64(try! JSONSerialization.data(withJSONObject: payload)), "sig"].joined(separator: ".")
    }
}

/// Simulates the Cognito user pool + Amplify in-memory session state across app relaunches.
final class SimulatedPool: @unchecked Sendable {
    enum UserStatus { case unconfirmed(code: String), confirmed }
    var users: [String: UserStatus] = [:]
    var pendingOTP: [String: String] = [:]
    var nextSignUpCode = 111111
    var nextOTPCode = 12345678
    var throwUserNotConfirmedOnSignIn = false
    /// Operations (e.g. "autoSignIn", "signIn") that fail once with a transient network error.
    var failOnce: Set<String> = []
    var events: [String] = []
    /// TKL-1255: what each sign-out answers, in order; empty means `.complete`.
    var signOutResults: [AWSCognitoSignOutResult] = []

    func transientFailure(_ operation: String) throws {
        if failOnce.remove(operation) != nil {
            throw AuthError.service("The network connection was lost.", "", URLError(.networkConnectionLost))
        }
    }

    func nextCode6() -> String {
        let c = String(format: "%06d", nextSignUpCode)
        nextSignUpCode += 1
        return c
    }

    func nextCode8() -> String {
        let c = String(format: "%08d", nextOTPCode)
        nextOTPCode += 1
        return c
    }
}

/// Per-launch Amplify client backed by a shared `SimulatedPool`. Relaunching creates a new instance
/// with `inProcessSignUpSession = nil`, matching Amplify losing its in-memory autoSignIn session.
final class SimulatedAmplifyClient: AmplifyAuthClient, @unchecked Sendable {
    private let pool: SimulatedPool
    private var inProcessSignUpSession: String?
    private var activeSignInEmail: String?
    private var signedInToken: String?

    init(pool: SimulatedPool) { self.pool = pool }

    func signUp(username: String, email: String) async throws -> AuthSignUpResult {
        pool.events.append("signUp:\(username)")
        if pool.users[username] != nil {
            throw AuthError.service("User already exists", "", AWSCognitoAuthError.usernameExists)
        }
        let code = pool.nextCode6()
        pool.users[username] = .unconfirmed(code: code)
        inProcessSignUpSession = "signup-session-\(username)"
        return AuthSignUpResult(.confirmUser(.init(destination: .email(email)), nil, "sub-\(username)"), userID: "sub-\(username)")
    }

    func resendSignUpCode(for username: String) async throws -> AuthCodeDeliveryDetails {
        pool.events.append("resendSignUpCode:\(username)")
        guard case .unconfirmed = pool.users[username] else {
            throw AuthError.service("User is already confirmed", "", AWSCognitoAuthError.invalidParameter)
        }
        let code = pool.nextCode6()
        pool.users[username] = .unconfirmed(code: code)
        return AuthCodeDeliveryDetails(destination: .email(username))
    }

    func confirmSignUp(for username: String, confirmationCode: String) async throws -> AuthSignUpResult {
        pool.events.append("confirmSignUp:\(username):\(confirmationCode)")
        guard case .unconfirmed(let expected) = pool.users[username] else {
            throw AuthError.service("Invalid state", "", AWSCognitoAuthError.invalidParameter)
        }
        guard confirmationCode == expected else {
            throw AuthError.service("Code mismatch", "", AWSCognitoAuthError.codeMismatch)
        }
        pool.users[username] = .confirmed
        if let session = inProcessSignUpSession {
            return AuthSignUpResult(.completeAutoSignIn(session), userID: "sub-\(username)")
        }
        return AuthSignUpResult(.done, userID: "sub-\(username)")
    }

    func autoSignIn() async throws -> AuthSignInResult {
        pool.events.append("autoSignIn")
        try pool.transientFailure("autoSignIn")
        guard inProcessSignUpSession != nil else {
            throw AuthError.invalidState("No autoSignIn session", "", nil)
        }
        inProcessSignUpSession = nil
        signedInToken = FakeBackend.jwt(["products": [String: String]()])
        return AuthSignInResult(nextStep: .done)
    }

    func signIn(username: String) async throws -> AuthSignInResult {
        pool.events.append("signIn:\(username)")
        try pool.transientFailure("signIn")
        guard let status = pool.users[username] else {
            // Cognito preventUserExistenceErrors fakes an OTP challenge for unknown users.
            activeSignInEmail = username
            return AuthSignInResult(nextStep: .confirmSignInWithOTP(.init(destination: .email(username))))
        }
        switch status {
        case .unconfirmed:
            if pool.throwUserNotConfirmedOnSignIn {
                throw AuthError.service("User is not confirmed", "", AWSCognitoAuthError.userNotConfirmed)
            }
            return AuthSignInResult(nextStep: .confirmSignUp(nil))
        case .confirmed:
            let code = pool.nextCode8()
            pool.pendingOTP[username] = code
            activeSignInEmail = username
            return AuthSignInResult(nextStep: .confirmSignInWithOTP(.init(destination: .email(username))))
        }
    }

    func confirmSignIn(challengeResponse: String) async throws -> AuthSignInResult {
        pool.events.append("confirmSignIn:\(challengeResponse)")
        guard let email = activeSignInEmail, pool.pendingOTP[email] == challengeResponse else {
            throw AuthError.service("Code mismatch", "", AWSCognitoAuthError.codeMismatch)
        }
        pool.pendingOTP[email] = nil
        activeSignInEmail = nil
        signedInToken = FakeBackend.jwt(["products": ["confessional": "plus"]])
        return AuthSignInResult(nextStep: .done)
    }

    func idToken(forceRefresh: Bool) async throws -> String? { signedInToken }

    func signOut() async -> AuthSignOutResult {
        pool.events.append("signOut")
        let result = pool.signOutResults.isEmpty ? .complete : pool.signOutResults.removeFirst()
        // `.failed` is the one outcome where Amplify keeps the user (`signedOutLocally` false).
        if result.signedOutLocally {
            signedInToken = nil
            activeSignInEmail = nil
        }
        return result
    }

    func signInCustom(username: String) async throws -> AuthSignInResult { fatalError("email-code tests only") }
    func signInWithWebUI(provider: AuthProvider, options: AuthWebUISignInRequest.Options) async throws -> AuthSignInResult { fatalError("email-code tests only") }
    func accessToken() async throws -> String? { signedInToken }
}

final class CodeTests: XCTestCase {
    func testAcceptsSixOrEightDigits() {
        XCTAssertEqual(SignInCode.normalize(" 123 456 "), "123456")
        XCTAssertEqual(SignInCode.normalize("12345678"), "12345678")
        XCTAssertNil(SignInCode.normalize("1234567"))
        XCTAssertNil(SignInCode.normalize("12345"))
        XCTAssertNil(SignInCode.normalize("12a456"))
    }
}

final class ProductsClaimTests: XCTestCase {
    func testReadsProductsFromIDToken() {
        XCTAssertEqual(ProductsClaim.read(FakeBackend.jwt(["products": ["confessional": "plus", "remix": "pro"]])), ["confessional": "plus", "remix": "pro"])
    }
    func testEmptyWhenMissingOrMalformed() {
        XCTAssertEqual(ProductsClaim.read(FakeBackend.jwt(["sub": "u1"])), [:])
        XCTAssertEqual(ProductsClaim.read("garbage"), [:])
    }
}

@MainActor
final class FlowTests: XCTestCase {
    func testSendConfirmSignOut() async throws {
        let backend = FakeBackend()
        let auth = StudioAuth(backend: backend)
        await auth.restore()
        XCTAssertEqual(auth.state, .signedOut)

        try await auth.sendCode(to: "  A@B.com ")
        XCTAssertEqual(backend.sent, ["a@b.com"])
        XCTAssertEqual(auth.state, .awaitingCode(email: "a@b.com"))

        do { try await auth.confirm(code: "12"); XCTFail("short code accepted") } catch StudioAuthError.badCode {}
        try await auth.confirm(code: "123 456")
        XCTAssertEqual(backend.confirmed, ["123456"])
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))

        try await auth.signOut()
        XCTAssertTrue(backend.signedOut)
        XCTAssertEqual(auth.state, .signedOut)
    }

    func testRestoreAndRefreshReadTheSession() async {
        let backend = FakeBackend()
        backend.token = FakeBackend.jwt(["products": [String: String]()])
        let auth = StudioAuth(backend: backend)
        await auth.restore()
        XCTAssertEqual(auth.state, .signedIn(products: [:]))
        backend.token = FakeBackend.jwt(["products": ["remix": "pro"]])
        await auth.refresh()
        XCTAssertEqual(auth.state, .signedIn(products: ["remix": "pro"]))
    }
}

@MainActor
final class AmplifyBackendTests: XCTestCase {
    func testNewUserSameLaunchAutoSignIn() async throws {
        let pool = SimulatedPool()
        let auth = StudioAuth(backend: AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)))

        try await auth.sendCode(to: "new@example.com")
        XCTAssertEqual(auth.state, .awaitingCode(email: "new@example.com"))

        guard case .unconfirmed(let code) = pool.users["new@example.com"] else {
            return XCTFail("expected unconfirmed user")
        }
        let result = try await auth.confirm(code: code)
        XCTAssertEqual(result, .signedIn)
        XCTAssertEqual(auth.state, .signedIn(products: [:]))
        XCTAssertEqual(pool.events, [
            "signUp:new@example.com",
            "confirmSignUp:new@example.com:\(code)",
            "autoSignIn",
        ])
    }

    func testExistingConfirmedUserSignsInWithOTP() async throws {
        let pool = SimulatedPool()
        pool.users["returning@example.com"] = .confirmed
        let auth = StudioAuth(backend: AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)))

        try await auth.sendCode(to: "returning@example.com")
        XCTAssertEqual(auth.state, .awaitingCode(email: "returning@example.com"))

        let otp = try XCTUnwrap(pool.pendingOTP["returning@example.com"])
        let result = try await auth.confirm(code: otp)
        XCTAssertEqual(result, .signedIn)
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
    }

    func testUnconfirmedUserAfterRelaunchResendsCodeConfirmsAndSignsIn() async throws {
        let pool = SimulatedPool()

        // Launch 1: new user requests a sign-up code, then closes the app before confirming.
        let firstLaunch = StudioAuth(backend: AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)))
        try await firstLaunch.sendCode(to: "relaunch@example.com")
        XCTAssertEqual(firstLaunch.state, .awaitingCode(email: "relaunch@example.com"))
        guard case .unconfirmed(let originalCode) = pool.users["relaunch@example.com"] else {
            return XCTFail("expected unconfirmed user after first launch")
        }

        // Launch 2: fresh StudioAuth + AmplifyBackend + Amplify client (no in-memory sign-up session).
        let secondLaunch = StudioAuth(backend: AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)))
        try await secondLaunch.sendCode(to: "relaunch@example.com")
        XCTAssertEqual(secondLaunch.state, .awaitingCode(email: "relaunch@example.com"))

        guard case .unconfirmed(let replacementCode) = pool.users["relaunch@example.com"] else {
            return XCTFail("expected replacement code to be generated")
        }
        XCTAssertNotEqual(replacementCode, originalCode)

        // Confirming the replacement code confirms the account and automatically emails a sign-in OTP.
        let firstConfirm = try await secondLaunch.confirm(code: replacementCode)
        XCTAssertEqual(firstConfirm, .awaitingSignInCode)
        XCTAssertEqual(secondLaunch.state, .awaitingCode(email: "relaunch@example.com"))

        // Confirming the emailed sign-in OTP completes sign-in.
        let otp = try XCTUnwrap(pool.pendingOTP["relaunch@example.com"])
        let secondConfirm = try await secondLaunch.confirm(code: otp)
        XCTAssertEqual(secondConfirm, .signedIn)
        XCTAssertEqual(secondLaunch.state, .signedIn(products: ["confessional": "plus"]))
        XCTAssertEqual(pool.events, [
            "signUp:relaunch@example.com",
            "signUp:relaunch@example.com",
            "signIn:relaunch@example.com",
            "resendSignUpCode:relaunch@example.com",
            "confirmSignUp:relaunch@example.com:\(replacementCode)",
            "signIn:relaunch@example.com",
            "confirmSignIn:\(otp)",
        ])
    }

    func testUnconfirmedUserThrowingUserNotConfirmedRecovers() async throws {
        let pool = SimulatedPool()
        pool.users["err@example.com"] = .unconfirmed(code: "111111")
        pool.throwUserNotConfirmedOnSignIn = true
        let auth = StudioAuth(backend: AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)))

        try await auth.sendCode(to: "err@example.com")
        XCTAssertEqual(auth.state, .awaitingCode(email: "err@example.com"))
        guard case .unconfirmed(let replacementCode) = pool.users["err@example.com"] else {
            return XCTFail("expected replacement code")
        }

        let step1 = try await auth.confirm(code: replacementCode)
        XCTAssertEqual(step1, .awaitingSignInCode)
        let otp = try XCTUnwrap(pool.pendingOTP["err@example.com"])
        let step2 = try await auth.confirm(code: otp)
        XCTAssertEqual(step2, .signedIn)
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
    }

    func testWrongReplacementCodeAllowsRetry() async throws {
        let pool = SimulatedPool()
        pool.users["retry@example.com"] = .unconfirmed(code: "111111")
        let auth = StudioAuth(backend: AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)))

        try await auth.sendCode(to: "retry@example.com")
        guard case .unconfirmed(let replacementCode) = pool.users["retry@example.com"] else {
            return XCTFail("expected replacement code")
        }

        do {
            _ = try await auth.confirm(code: "999999")
            XCTFail("wrong code should fail")
        } catch {}
        XCTAssertEqual(auth.state, .awaitingCode(email: "retry@example.com"))

        let step1 = try await auth.confirm(code: replacementCode)
        XCTAssertEqual(step1, .awaitingSignInCode)
        let otp = try XCTUnwrap(pool.pendingOTP["retry@example.com"])
        let step2 = try await auth.confirm(code: otp)
        XCTAssertEqual(step2, .signedIn)
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
    }

    /// TKL-1035: the signup code is accepted, then a temporary network error hits auto-sign-in. The user asks
    /// for a new code from the same screen and signs in without relaunching.
    func testTransientAutoSignInFailureAfterConfirmationCanRequestNewCode() async throws {
        let pool = SimulatedPool()
        let auth = StudioAuth(backend: AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)))
        try await auth.sendCode(to: "flaky@example.com")
        guard case .unconfirmed(let code) = pool.users["flaky@example.com"] else { return XCTFail("expected unconfirmed user") }

        pool.failOnce = ["autoSignIn"]
        do { _ = try await auth.confirm(code: code); XCTFail("transient failure should surface") } catch {}
        guard case .confirmed = pool.users["flaky@example.com"] else { return XCTFail("signup should be confirmed") }
        XCTAssertEqual(auth.state, .awaitingCode(email: "flaky@example.com"))

        try await auth.resendCode()
        XCTAssertEqual(auth.state, .awaitingCode(email: "flaky@example.com"))
        let otp = try XCTUnwrap(pool.pendingOTP["flaky@example.com"])
        let result = try await auth.confirm(code: otp)
        XCTAssertEqual(result, .signedIn)
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
    }

    /// TKL-1035: confirmed after a relaunch (no auto-sign-in session), then the follow-up OTP request fails.
    func testTransientSignInFailureAfterConfirmationCanRequestNewCode() async throws {
        let pool = SimulatedPool()
        pool.users["late@example.com"] = .unconfirmed(code: "111111")
        let auth = StudioAuth(backend: AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)))
        try await auth.sendCode(to: "late@example.com")
        guard case .unconfirmed(let code) = pool.users["late@example.com"] else { return XCTFail("expected replacement code") }

        pool.failOnce = ["signIn"]
        do { _ = try await auth.confirm(code: code); XCTFail("transient failure should surface") } catch {}
        XCTAssertNil(pool.pendingOTP["late@example.com"])
        XCTAssertEqual(auth.state, .awaitingCode(email: "late@example.com"))

        try await auth.resendCode()
        let otp = try XCTUnwrap(pool.pendingOTP["late@example.com"])
        let result = try await auth.confirm(code: otp)
        XCTAssertEqual(result, .signedIn)
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
    }

    /// A backend that has lost its challenge (e.g. after a transient confirmation error) returns the user
    /// to the email form on the next confirm attempt instead of stranding them on a dead code form.
    func testConfirmAfterTransientConfirmationFailureReturnsToSignedOutAndCanRestart() async throws {
        let pool = SimulatedPool()
        let auth = StudioAuth(backend: AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)))
        try await auth.sendCode(to: "gone@example.com")
        guard case .unconfirmed(let code) = pool.users["gone@example.com"] else { return XCTFail("expected unconfirmed user") }

        pool.failOnce = ["autoSignIn"]
        do { _ = try await auth.confirm(code: code); XCTFail("transient failure should surface") } catch {}
        XCTAssertEqual(auth.state, .awaitingCode(email: "gone@example.com"))

        // Retrying confirm without a live challenge surfaces noPendingSignIn without calling confirmSignIn.
        let eventsBeforeRetry = pool.events
        do { _ = try await auth.confirm(code: code); XCTFail("should throw") } catch StudioAuthError.noPendingSignIn {}
        XCTAssertEqual(pool.events, eventsBeforeRetry)
        XCTAssertEqual(auth.state, .signedOut)

        // From signedOut, requesting a new OTP signs the confirmed user in without relaunching.
        try await auth.sendCode(to: "gone@example.com")
        let otp = try XCTUnwrap(pool.pendingOTP["gone@example.com"])
        let result = try await auth.confirm(code: otp)
        XCTAssertEqual(result, .signedIn)
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
    }

    func testCancelFromAwaitingCodeReturnsToSignedOutAndAllowsRestart() async throws {
        let pool = SimulatedPool()
        pool.users["cancel@example.com"] = .confirmed
        let auth = StudioAuth(backend: AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)))
        try await auth.sendCode(to: "cancel@example.com")
        XCTAssertEqual(auth.state, .awaitingCode(email: "cancel@example.com"))

        await auth.cancel()
        XCTAssertEqual(auth.state, .signedOut)

        try await auth.sendCode(to: "cancel@example.com")
        let otp = try XCTUnwrap(pool.pendingOTP["cancel@example.com"])
        let result = try await auth.confirm(code: otp)
        XCTAssertEqual(result, .signedIn)
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))

        // Cancel is a no-op once signed in.
        await auth.cancel()
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
    }

    func testResendWithoutPendingSignInThrows() async {
        let auth = StudioAuth(backend: FakeBackend())
        await auth.restore()
        do { try await auth.resendCode(); XCTFail("should throw") } catch StudioAuthError.noPendingSignIn {} catch { XCTFail("\(error)") }
    }
}
