import Amplify
import AWSCognitoAuthPlugin
import XCTest
@testable import StudioAuth

/// Records the Amplify calls for native Apple, hosted Google and deletion.
final class ProviderAmplifyClient: AmplifyAuthClient, @unchecked Sendable {
    var events: [String] = []
    var token: String?
    var access: String? = "access-1"
    var customStep: AuthSignInStep = .confirmSignInWithCustomChallenge(nil)
    var answerAccepted = true
    var webUIResult: Result<AuthSignInResult, Error> = .success(AuthSignInResult(nextStep: .done))

    func signUp(username: String, email: String) async throws -> AuthSignUpResult { fatalError("unused") }
    func resendSignUpCode(for username: String) async throws -> AuthCodeDeliveryDetails { fatalError("unused") }
    func confirmSignUp(for username: String, confirmationCode: String) async throws -> AuthSignUpResult { fatalError("unused") }
    func autoSignIn() async throws -> AuthSignInResult { fatalError("unused") }
    func signIn(username: String) async throws -> AuthSignInResult { fatalError("unused") }

    func signInCustom(username: String) async throws -> AuthSignInResult {
        events.append("signInCustom:\(username)")
        return AuthSignInResult(nextStep: customStep)
    }

    func confirmSignIn(challengeResponse: String) async throws -> AuthSignInResult {
        events.append("confirmSignIn:\(challengeResponse)")
        guard answerAccepted else { throw AuthError.notAuthorized("Incorrect username or password.", "", nil) }
        token = FakeBackend.jwt(["products": ["confessional": "plus"]])
        return AuthSignInResult(nextStep: .done)
    }

    func signInWithWebUI(provider: AuthProvider, options: AuthWebUISignInRequest.Options) async throws -> AuthSignInResult {
        let privateSession = (options.pluginOptions as? AWSAuthWebUISignInOptions)?.preferPrivateSession ?? false
        events.append("webUI:\(provider)\(privateSession ? ":private" : "")")
        let result = try webUIResult.get()
        if result.isSignedIn { token = FakeBackend.jwt(["products": [String: String]()]) }
        return result
    }

    func idToken(forceRefresh: Bool) async throws -> String? { token }
    func accessToken() async throws -> String? { token == nil ? nil : access }
    func signOut() async -> AuthSignOutResult { events.append("signOut"); token = nil; return AWSCognitoSignOutResult.complete }
}

/// A canned HTTP server: answers each request with the next queued response.
final class FakeHTTP: HTTPClient, @unchecked Sendable {
    var requests: [URLRequest] = []
    var responses: [(Int, String)] = []
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        requests.append(request)
        let (status, body) = responses.isEmpty ? (500, "{}") : responses.removeFirst()
        return (Data(body.utf8), status)
    }
}

private let endpoints = StudioEndpoints(
    product: "confessional",
    appleStartUrl: URL(string: "https://apple.example/")!,
    deleteAccountUrl: URL(string: "https://delete.example/")!)

private func json(_ request: URLRequest) -> [String: String] {
    (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: String]) ?? [:]
}

final class EndpointsTests: XCTestCase {
    func testDecodesTheGeneratedFile() throws {
        let data = Data(#"{"product":"remix","appleStartUrl":"https://a.example/","deleteAccountUrl":"https://d.example/"}"#.utf8)
        let decoded = try StudioEndpoints.load(data)
        XCTAssertEqual(decoded, StudioEndpoints(product: "remix", appleStartUrl: URL(string: "https://a.example/"), deleteAccountUrl: URL(string: "https://d.example/")))
    }

    func testNonceHashMatchesTheServer() {
        // infra/lambda/apple/token.mjs: claims.nonce === sha256(raw nonce), lowercase hex.
        XCTAssertEqual(AppleNonce.sha256("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let a = AppleNonce.random(), b = AppleNonce.random()
        XCTAssertNotEqual(a, b)
        XCTAssertGreaterThanOrEqual(a.count, 32)
    }
}

final class AppleBackendTests: XCTestCase {
    func testStartsThenAnswersTheCustomChallenge() async throws {
        let client = ProviderAmplifyClient()
        let http = FakeHTTP()
        http.responses = [(200, #"{"username":"abc@apple-signin.invalid"}"#)]
        let backend = AmplifyBackend(client: client, endpoints: endpoints, http: http)

        try await backend.signInWithApple(AppleCredential(identityToken: "id.tok.en", nonce: "raw-nonce", authorizationCode: "code-1"))

        XCTAssertEqual(http.requests.count, 1)
        XCTAssertEqual(http.requests[0].url, endpoints.appleStartUrl)
        XCTAssertEqual(http.requests[0].httpMethod, "POST")
        XCTAssertEqual(json(http.requests[0]), ["identityToken": "id.tok.en", "nonce": "raw-nonce", "authorizationCode": "code-1"])
        XCTAssertEqual(client.events.first, "signInCustom:abc@apple-signin.invalid")
        let answer = try XCTUnwrap(client.events.last?.dropFirst("confirmSignIn:".count))
        let decoded = try JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: String]
        XCTAssertEqual(decoded, ["identityToken": "id.tok.en", "nonce": "raw-nonce"])
    }

    func testRefusedTokenIsAnErrorAndNeverSignsIn() async {
        let client = ProviderAmplifyClient()
        let http = FakeHTTP()
        http.responses = [(401, #"{"error":"Apple's token wasn't accepted."}"#)]
        let backend = AmplifyBackend(client: client, endpoints: endpoints, http: http)
        do {
            try await backend.signInWithApple(AppleCredential(identityToken: "t", nonce: "n", authorizationCode: nil))
            XCTFail("refused token signed in")
        } catch let error as StudioAuthError {
            XCTAssertEqual(error, .server("Apple's token wasn't accepted."))
        } catch { XCTFail("\(error)") }
        XCTAssertEqual(client.events, [])
    }

    func testWithoutEndpointsAppleIsUnsupported() async {
        let backend = AmplifyBackend(client: ProviderAmplifyClient(), endpoints: nil, http: FakeHTTP())
        do {
            try await backend.signInWithApple(AppleCredential(identityToken: "t", nonce: "n", authorizationCode: nil))
            XCTFail("no endpoint, yet signed in")
        } catch let error as StudioAuthError {
            XCTAssertEqual(error, .unsupported("Sign in with Apple"))
        } catch { XCTFail("\(error)") }
    }

    func testUnexpectedStepAfterStartIsAnError() async {
        let client = ProviderAmplifyClient()
        client.customStep = .done
        let http = FakeHTTP()
        http.responses = [(200, #"{"username":"u"}"#)]
        let backend = AmplifyBackend(client: client, endpoints: endpoints, http: http)
        do {
            try await backend.signInWithApple(AppleCredential(identityToken: "t", nonce: "n", authorizationCode: nil))
            XCTFail("signed in without answering the challenge")
        } catch {}
    }
}

final class GoogleBackendTests: XCTestCase {
    func testOpensTheHostedPageForGoogle() async throws {
        let client = ProviderAmplifyClient()
        let backend = AmplifyBackend(client: client, endpoints: endpoints, http: FakeHTTP())
        try await backend.signInWithGoogle()
        XCTAssertEqual(client.events, ["webUI:google:private"])
    }

    /// TKL-1258: a hosted sign-in that shares Safari's cookies makes Amplify's sign-out open the hosted logout page,
    /// which iOS words as a sign-in ("…wants to use … to sign in"), and a page that can't finish leaves the user signed
    /// in (TKL-1252). A private sign-in leaves no shared cookie, so the sign-out goes straight to revoking the tokens.
    func testGoogleSignsInPrivatelySoSignOutOpensNoBrowser() async throws {
        let client = ProviderAmplifyClient()
        let backend = AmplifyBackend(client: client, endpoints: endpoints, http: FakeHTTP())
        try await backend.signInWithGoogle()
        try await backend.signOut()
        XCTAssertEqual(client.events, ["webUI:google:private", "signOut"])
        let options = AmplifyBackend.googleSignInOptions
        XCTAssertEqual((options.pluginOptions as? AWSAuthWebUISignInOptions)?.preferPrivateSession, true)
    }

    func testCancelledHostedPageIsAnError() async {
        let client = ProviderAmplifyClient()
        client.webUIResult = .failure(AuthError.service("cancelled", "", AWSCognitoAuthError.userCancelled))
        let backend = AmplifyBackend(client: client, endpoints: endpoints, http: FakeHTTP())
        do { try await backend.signInWithGoogle(); XCTFail("cancel signed in") } catch {}
    }
}

final class DeleteBackendTests: XCTestCase {
    func testPostsTheAccessTokenAndReadsTheResult() async throws {
        let client = ProviderAmplifyClient()
        client.token = "id"
        let http = FakeHTTP()
        http.responses = [(200, #"{"deleted":"user","product":"confessional"}"#)]
        let backend = AmplifyBackend(client: client, endpoints: endpoints, http: http)

        let result = try await backend.deleteAccount()

        XCTAssertEqual(result, .user)
        XCTAssertEqual(http.requests[0].url, endpoints.deleteAccountUrl)
        XCTAssertEqual(http.requests[0].httpMethod, "POST")
        XCTAssertEqual(http.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer access-1")
    }

    func testOtherProductRemainingKeepsTheUser() async throws {
        let client = ProviderAmplifyClient()
        client.token = "id"
        let http = FakeHTTP()
        http.responses = [(200, #"{"deleted":"product","product":"confessional"}"#)]
        let result = try await AmplifyBackend(client: client, endpoints: endpoints, http: http).deleteAccount()
        XCTAssertEqual(result, .product)
    }

    func testSignedOutCannotDelete() async {
        let http = FakeHTTP()
        let backend = AmplifyBackend(client: ProviderAmplifyClient(), endpoints: endpoints, http: http)
        do { _ = try await backend.deleteAccount(); XCTFail("deleted while signed out") } catch let error as StudioAuthError {
            XCTAssertEqual(error, .signInAgain)
        } catch { XCTFail("\(error)") }
        XCTAssertTrue(http.requests.isEmpty)
    }

    /// TKL-965: an Apple user's deletion carries a fresh authorization code from the native sheet, for revocation.
    func testSendsTheAppleCodeAndBundleID() async throws {
        let client = ProviderAmplifyClient()
        client.token = "id"
        let http = FakeHTTP()
        http.responses = [(200, #"{"deleted":"user","product":"confessional"}"#)]
        let backend = AmplifyBackend(client: client, endpoints: endpoints, http: http)

        _ = try await backend.deleteAccount(apple: AppleDeletionProof(authorizationCode: "code-1", bundleId: "com.example.app"))

        let body = try XCTUnwrap(http.requests[0].httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(json, ["appleAuthorizationCode": "code-1", "bundleId": "com.example.app"])
    }

    func testNoAppleProofSendsNoBody() async throws {
        let client = ProviderAmplifyClient()
        client.token = "id"
        let http = FakeHTTP()
        http.responses = [(200, #"{"deleted":"user","product":"confessional"}"#)]
        _ = try await AmplifyBackend(client: client, endpoints: endpoints, http: http).deleteAccount()
        XCTAssertNil(http.requests[0].httpBody)
    }

    /// The endpoint wants a fresh Apple authorization (none sent, none kept, or Apple refused it): nothing was deleted.
    func testAppleReauthRequiredIsItsOwnError() async {
        let client = ProviderAmplifyClient()
        client.token = "id"
        let http = FakeHTTP()
        http.responses = [(409, #"{"code":"apple_reauth_required","error":"Confirm with Apple to delete your account."}"#)]
        do { _ = try await AmplifyBackend(client: client, endpoints: endpoints, http: http).deleteAccount(); XCTFail("409 accepted") }
        catch let error as StudioAuthError { XCTAssertEqual(error, .appleReauthRequired) } catch { XCTFail("\(error)") }
    }

    func testAppleRevokeFailedShowsTheServerMessage() async {
        let client = ProviderAmplifyClient()
        client.token = "id"
        let http = FakeHTTP()
        http.responses = [(502, #"{"code":"apple_revoke_failed","error":"Apple didn't confirm. Nothing was deleted. Try again."}"#)]
        do { _ = try await AmplifyBackend(client: client, endpoints: endpoints, http: http).deleteAccount(); XCTFail("502 accepted") }
        catch let error as StudioAuthError {
            XCTAssertEqual(error, .server("Apple didn't confirm. Nothing was deleted. Try again."))
        } catch { XCTFail("\(error)") }
    }

    func testRefusedDeletionIsAnError() async {
        let client = ProviderAmplifyClient()
        client.token = "id"
        let http = FakeHTTP()
        http.responses = [(401, #"{"error":"Sign in again."}"#)]
        do { _ = try await AmplifyBackend(client: client, endpoints: endpoints, http: http).deleteAccount(); XCTFail("401 accepted") }
        catch let error as StudioAuthError { XCTAssertEqual(error, .signInAgain) } catch { XCTFail("\(error)") }
    }
}

/// StudioAuth's state across the new methods, on a fake backend.
final class ProviderFakeBackend: AuthBackend, @unchecked Sendable {
    var token: String?
    var calls: [String] = []
    var deletion: Result<DeletionResult, Error> = .success(.user)
    func sendCode(to email: String) async throws {}
    func confirm(code: String) async throws -> ConfirmResult { .signedIn }
    func idToken(forceRefresh: Bool) async throws -> String? { token }
    func signOut() async throws { calls.append("signOut"); token = nil }
    func signInWithApple(_ credential: AppleCredential) async throws {
        calls.append("apple")
        token = FakeBackend.jwt(["products": ["confessional": "plus"]])
    }
    func signInWithGoogle() async throws {
        calls.append("google")
        token = FakeBackend.jwt(["products": [String: String]()])
    }
    var appleProofs: [AppleDeletionProof?] = []
    func deleteAccount(apple: AppleDeletionProof?) async throws -> DeletionResult {
        calls.append("delete")
        appleProofs.append(apple)
        return try deletion.get()
    }
}

@MainActor
final class ProviderFlowTests: XCTestCase {
    func testAppleSignsIn() async throws {
        let backend = ProviderFakeBackend()
        let auth = StudioAuth(backend: backend)
        try await auth.signInWithApple(AppleCredential(identityToken: "t", nonce: "n", authorizationCode: nil))
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
    }

    func testAppleFromTheCodeFormDropsThePendingCode() async throws {
        let backend = ProviderFakeBackend()
        let auth = StudioAuth(backend: backend)
        try await auth.sendCode(to: "a@b.com")
        try await auth.signInWithApple(AppleCredential(identityToken: "t", nonce: "n", authorizationCode: nil))
        XCTAssertEqual(backend.calls, ["signOut", "apple"])
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
    }

    func testGoogleSignsIn() async throws {
        let backend = ProviderFakeBackend()
        let auth = StudioAuth(backend: backend)
        try await auth.signInWithGoogle()
        XCTAssertEqual(auth.state, .signedIn(products: [:]))
    }

    func testDeleteSignsOutLocally() async throws {
        let backend = ProviderFakeBackend()
        let auth = StudioAuth(backend: backend)
        try await auth.signInWithGoogle()
        let result = try await auth.deleteAccount()
        XCTAssertEqual(result, .user)
        XCTAssertEqual(backend.calls, ["google", "delete", "signOut"])
        XCTAssertEqual(auth.state, .signedOut)
    }

    func testFailedDeleteKeepsTheSession() async throws {
        let backend = ProviderFakeBackend()
        backend.deletion = .failure(StudioAuthError.server("Try again."))
        let auth = StudioAuth(backend: backend)
        try await auth.signInWithGoogle()
        do { _ = try await auth.deleteAccount(); XCTFail("failure reported as success") } catch {}
        XCTAssertEqual(auth.state, .signedIn(products: [:]))
        XCTAssertFalse(backend.calls.contains("signOut"))
    }

    func testDeletePassesTheAppleProof() async throws {
        let backend = ProviderFakeBackend()
        let auth = StudioAuth(backend: backend)
        try await auth.signInWithApple(AppleCredential(identityToken: "t", nonce: "n", authorizationCode: "c0"))
        let proof = AppleDeletionProof(authorizationCode: "c1", bundleId: "com.example.app")
        _ = try await auth.deleteAccount(apple: proof)
        XCTAssertEqual(backend.appleProofs, [proof])
    }

    func testAppleReauthRequiredKeepsTheSession() async throws {
        let backend = ProviderFakeBackend()
        backend.deletion = .failure(StudioAuthError.appleReauthRequired)
        let auth = StudioAuth(backend: backend)
        try await auth.signInWithApple(AppleCredential(identityToken: "t", nonce: "n", authorizationCode: nil))
        do { _ = try await auth.deleteAccount(); XCTFail("reauth reported as success") } catch let error as StudioAuthError {
            XCTAssertEqual(error, .appleReauthRequired)
        }
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
    }

    func testDeleteWhileSignedOutThrows() async {
        let auth = StudioAuth(backend: ProviderFakeBackend())
        await auth.restore()
        do { _ = try await auth.deleteAccount(); XCTFail("deleted while signed out") } catch let error as StudioAuthError {
            XCTAssertEqual(error, .signInAgain)
        } catch { XCTFail("\(error)") }
    }

    func testBackendsWithoutProvidersSayUnsupported() async {
        let auth = StudioAuth(backend: FakeBackend())
        do { try await auth.signInWithGoogle(); XCTFail("unsupported succeeded") } catch let error as StudioAuthError {
            XCTAssertEqual(error, .unsupported("Google sign-in"))
        } catch { XCTFail("\(error)") }
    }
}
