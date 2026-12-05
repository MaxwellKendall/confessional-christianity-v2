import Amplify
import AWSCognitoAuthPlugin
import AWSPluginsCore
import Foundation

protocol AmplifyAuthClient: Sendable {
    func signUp(username: String, email: String) async throws -> AuthSignUpResult
    func resendSignUpCode(for username: String) async throws -> AuthCodeDeliveryDetails
    func confirmSignUp(for username: String, confirmationCode: String) async throws -> AuthSignUpResult
    func autoSignIn() async throws -> AuthSignInResult
    func signIn(username: String) async throws -> AuthSignInResult
    func confirmSignIn(challengeResponse: String) async throws -> AuthSignInResult
    func idToken(forceRefresh: Bool) async throws -> String?
    /// Amplify's own result: `AWSCognitoSignOutResult`, whose `.failed` leaves the user signed in (TKL-1255).
    func signOut() async -> AuthSignOutResult
    /// TKL-963: CUSTOM_AUTH without SRP, answered by `confirmSignIn` (native Apple).
    func signInCustom(username: String) async throws -> AuthSignInResult
    /// TKL-963: the hosted sign-in page, straight to one provider.
    func signInWithWebUI(provider: AuthProvider, options: AuthWebUISignInRequest.Options) async throws -> AuthSignInResult
    func accessToken() async throws -> String?
}

private struct LiveAmplifyAuthClient: AmplifyAuthClient {
    private static let emailCode = AuthSignInRequest.Options(
        pluginOptions: AWSAuthSignInOptions(authFlowType: .userAuth(preferredFirstFactor: .emailOTP)))

    func signUp(username: String, email: String) async throws -> AuthSignUpResult {
        try await Amplify.Auth.signUp(
            username: username,
            password: nil,
            options: .init(userAttributes: [.init(.email, value: email)]))
    }

    func resendSignUpCode(for username: String) async throws -> AuthCodeDeliveryDetails {
        try await Amplify.Auth.resendSignUpCode(for: username)
    }

    func confirmSignUp(for username: String, confirmationCode: String) async throws -> AuthSignUpResult {
        try await Amplify.Auth.confirmSignUp(for: username, confirmationCode: confirmationCode)
    }

    func autoSignIn() async throws -> AuthSignInResult {
        try await Amplify.Auth.autoSignIn()
    }

    func signIn(username: String) async throws -> AuthSignInResult {
        try await Amplify.Auth.signIn(username: username, options: Self.emailCode)
    }

    func confirmSignIn(challengeResponse: String) async throws -> AuthSignInResult {
        try await Amplify.Auth.confirmSignIn(challengeResponse: challengeResponse)
    }

    func idToken(forceRefresh: Bool) async throws -> String? {
        let session = try await Amplify.Auth.fetchAuthSession(options: .init(forceRefresh: forceRefresh))
        guard session.isSignedIn, let tokens = session as? AuthCognitoTokensProvider else { return nil }
        return try tokens.getCognitoTokens().get().idToken
    }

    func signOut() async -> AuthSignOutResult { await Amplify.Auth.signOut() }

    func signInCustom(username: String) async throws -> AuthSignInResult {
        try await Amplify.Auth.signIn(
            username: username,
            options: .init(pluginOptions: AWSAuthSignInOptions(authFlowType: .customWithoutSRP)))
    }

    func signInWithWebUI(provider: AuthProvider, options: AuthWebUISignInRequest.Options) async throws -> AuthSignInResult {
        #if os(iOS) || os(macOS) || os(visionOS)
        try await Amplify.Auth.signInWithWebUI(for: provider, options: options)
        #else
        throw StudioAuthError.unsupported("The hosted sign-in page")
        #endif
    }

    func accessToken() async throws -> String? {
        let session = try await Amplify.Auth.fetchAuthSession()
        guard session.isSignedIn, let tokens = session as? AuthCognitoTokensProvider else { return nil }
        return try tokens.getCognitoTokens().get().accessToken
    }
}

/// The real backend: the studio pool's USER_AUTH + EMAIL_OTP flow through amplify-swift, plus (TKL-963) native
/// Apple, hosted Google and deletion. Call `AmplifyBackend.configure(outputsJSON:)` once at launch with the product's
/// amplify_outputs.<stage>.json, and pass its studio_auth.<stage>.json as `endpoints`.
public final class AmplifyBackend: AuthBackend, StudioSession, @unchecked Sendable {
    private enum Mode { case signUp, signIn }

    private let client: AmplifyAuthClient
    private let endpoints: StudioEndpoints?
    private let http: HTTPClient
    private var pendingEmail: String?
    private var mode: Mode = .signIn

    /// `endpoints` nil: email codes only (Apple and deletion answer `.unsupported`).
    public convenience init(endpoints: StudioEndpoints? = nil) {
        self.init(client: LiveAmplifyAuthClient(), endpoints: endpoints, http: URLSessionHTTP())
    }

    init(client: AmplifyAuthClient, endpoints: StudioEndpoints? = nil, http: HTTPClient = URLSessionHTTP()) {
        self.client = client
        self.endpoints = endpoints
        self.http = http
    }

    public static func configure(outputsJSON: Data) throws {
        try Amplify.add(plugin: AWSCognitoAuthPlugin())
        try Amplify.configure(with: .data(outputsJSON))
    }

    public func sendCode(to email: String) async throws {
        let email = StudioEmail.canonical(email)  // TKL-1239: the pool takes only the canonical Gmail form
        pendingEmail = nil
        // Sign up first: the pool hides whether a user exists (it fakes a challenge for an unknown one), so
        // "already exists" is the only reliable signal. New addresses get a confirmation code by email.
        do {
            _ = try await client.signUp(username: email, email: email)
            pendingEmail = email
            mode = .signUp
            return
        } catch let error as AuthError where Self.cognitoError(error) == .usernameExists {
            // Existing account (confirmed or unconfirmed): continue with sign-in below.
        }
        do {
            let result = try await client.signIn(username: email)
            switch result.nextStep {
            case .confirmSignInWithOTP:
                pendingEmail = email
                mode = .signIn
            case .confirmSignUp:
                // Signed up earlier (e.g. before an app relaunch) and never confirmed: send a fresh signup code.
                _ = try await client.resendSignUpCode(for: email)
                pendingEmail = email
                mode = .signUp
            default:
                throw AuthError.unknown("Unexpected step \(result.nextStep)", nil)
            }
        } catch let error as AuthError where Self.cognitoError(error) == .userNotConfirmed {
            _ = try await client.resendSignUpCode(for: email)
            pendingEmail = email
            mode = .signUp
        }
    }

    public func confirm(code: String) async throws -> ConfirmResult {
        guard let email = pendingEmail else { throw StudioAuthError.noPendingSignIn }
        switch mode {
        case .signUp:
            let up = try await client.confirmSignUp(for: email, confirmationCode: code)
            mode = .signIn
            if case .completeAutoSignIn = up.nextStep {
                do {
                    let signInResult = try await client.autoSignIn()
                    guard signInResult.isSignedIn else {
                        pendingEmail = nil
                        throw AuthError.unknown("Unexpected step \(signInResult.nextStep)", nil)
                    }
                    pendingEmail = nil
                    return .signedIn
                } catch {
                    pendingEmail = nil
                    throw error
                }
            }
            // Account is now confirmed, but Cognito returned no auto-sign-in session (e.g. after relaunch).
            // Immediately initiate EMAIL_OTP sign-in so the user can complete sign-in with the emailed OTP.
            do {
                let signInResult = try await client.signIn(username: email)
                if signInResult.isSignedIn {
                    pendingEmail = nil
                    return .signedIn
                }
                guard case .confirmSignInWithOTP = signInResult.nextStep else {
                    pendingEmail = nil
                    throw AuthError.unknown("Unexpected step \(signInResult.nextStep)", nil)
                }
                return .awaitingSignInCode
            } catch {
                pendingEmail = nil
                throw error
            }
        case .signIn:
            let result = try await client.confirmSignIn(challengeResponse: code)
            guard result.isSignedIn else {
                throw AuthError.unknown("Unexpected step \(result.nextStep)", nil)
            }
            pendingEmail = nil
            return .signedIn
        }
    }

    public func idToken(forceRefresh: Bool) async throws -> String? {
        try await client.idToken(forceRefresh: forceRefresh)
    }

    /// TKL-964: the access token StudioBilling's endpoints take as Bearer.
    public func accessToken() async throws -> String? {
        try await client.accessToken()
    }

    /// appleStart finds or creates the user for Apple's token, then the pool's one custom challenge is answered with
    /// the same token and raw nonce (infra/lambda/apple/auth.mjs).
    public func signInWithApple(_ credential: AppleCredential) async throws {
        guard let url = endpoints?.appleStartUrl else { throw StudioAuthError.unsupported("Sign in with Apple") }
        var start = ["identityToken": credential.identityToken, "nonce": credential.nonce]
        if let code = credential.authorizationCode { start["authorizationCode"] = code }
        let data = try await http.postJSON(url, body: start)
        guard let username = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["username"] as? String,
              !username.isEmpty else { throw StudioAuthError.server("Sign in with Apple is unavailable. Try again.") }
        pendingEmail = nil
        let result = try await client.signInCustom(username: username)
        guard case .confirmSignInWithCustomChallenge = result.nextStep else {
            throw AuthError.unknown("Unexpected step \(result.nextStep)", nil)
        }
        let answer = try JSONSerialization.data(
            withJSONObject: ["identityToken": credential.identityToken, "nonce": credential.nonce], options: [.sortedKeys])
        let done = try await client.confirmSignIn(challengeResponse: String(decoding: answer, as: UTF8.self))
        guard done.isSignedIn else { throw AuthError.unknown("Unexpected step \(done.nextStep)", nil) }
    }

    /// TKL-1258: Google signs in in a private browser session. After a hosted sign-in that shares Safari's cookies,
    /// Amplify's sign-out opens the hosted logout page (worded by iOS as "…wants to use … to sign in"), and a page that
    /// can't finish leaves the user signed in (TKL-1252). A private sign-in leaves no shared cookie, so sign-out only
    /// revokes the tokens and never opens a browser; iOS also skips its consent alert on sign-in. The cost: Safari
    /// doesn't remember the Google account between sign-ins.
    static let googleSignInOptions = AuthWebUISignInRequest.Options.preferPrivateSession()

    public func signInWithGoogle() async throws {
        pendingEmail = nil
        let result = try await client.signInWithWebUI(provider: .google, options: Self.googleSignInOptions)
        guard result.isSignedIn else { throw AuthError.unknown("Unexpected step \(result.nextStep)", nil) }
    }

    public func deleteAccount(apple: AppleDeletionProof?) async throws -> DeletionResult {
        guard let url = endpoints?.deleteAccountUrl else { throw StudioAuthError.unsupported("Account deletion") }
        guard let token = try await client.accessToken() else { throw StudioAuthError.signInAgain }
        let body = apple.map { ["appleAuthorizationCode": $0.authorizationCode, "bundleId": $0.bundleId] }
        let data = try await http.postJSON(url, body: body, bearer: token, unauthorized: .signInAgain)
        struct Reply: Decodable { let deleted: DeletionResult }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw StudioAuthError.server("Deletion answered unexpectedly. Try again.")
        }
        return reply.deleted
    }

    /// TKL-1255: `.complete` and `.partial` (offline: the token revoke, global sign-out or hosted logout failed)
    /// both clear the local session. `.failed` doesn't: Amplify keeps the user and refuses the next sign-in with
    /// "There is already a user in signedIn state". That one is tried once more, then thrown as `.signOutFailed`.
    public func signOut() async throws {
        pendingEmail = nil
        for _ in 0..<2 {
            if Self.signedOutLocally(await client.signOut()) { return }
        }
        throw StudioAuthError.signOutFailed
    }

    static func signedOutLocally(_ result: AuthSignOutResult) -> Bool {
        (result as? AWSCognitoSignOutResult)?.signedOutLocally ?? true
    }

    private static func cognitoError(_ error: AuthError) -> AWSCognitoAuthError? {
        if case .service(_, _, let underlying) = error { return underlying as? AWSCognitoAuthError }
        return nil
    }
}
