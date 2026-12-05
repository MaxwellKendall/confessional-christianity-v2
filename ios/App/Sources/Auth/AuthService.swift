// The app's account session on the studio pool (TKL-965; ~/dev/studio-platform, vendored
// StudioKit at ios/StudioKit): sign in with an emailed code, Apple (native) or Google
// (hosted page), sign out, delete the account, and a fresh access token for API calls.
// The transitions live in DomainKit's AuthMachine and AccountDeletionMachine
// (unit-tested); this class only makes StudioAuth's `AmplifyBackend` calls and feeds
// their outcomes back in.
//
// Email sign-in is passwordless (`USER_AUTH` + `EMAIL_OTP`): `AmplifyBackend.sendCode`
// signs a new address up first (6-digit confirmation code, then auto sign-in) and
// sends an existing one an 8-digit sign-in code. Apple goes through the studio's
// appleStart and the pool's custom challenge; appleStart keeps Apple's refresh token
// (from the authorization code) so deletion can revoke it. Google opens the pool's
// hosted page, which returns to `confessional://auth`.
//
// Amplify persists and refreshes the session in the Keychain; it is restored
// on launch. A missing or invalid amplify_outputs file leaves the app a guest
// with no sign-in entry point (`isConfigured`).
@preconcurrency import Amplify
import enum Amplify.AuthError
import AWSCognitoAuthPlugin
import AWSPluginsCore
import AuthenticationServices
import Foundation
import Observation
import os
import StudioAuth
import DomainKit

@MainActor
@Observable
final class AuthService {
    /// Debug builds use Studio-dev, Release Studio-prod (TKL-965, TKL-1041): the studio pool's confessional
    /// client. Each configuration bundles only its own files (project.yml).
    #if DEBUG
    static let outputsResource = "amplify_outputs.dev"
    static let endpointsResource = "studio_auth.dev"
    #else
    static let outputsResource = "amplify_outputs.prod"
    static let endpointsResource = "studio_auth.prod"
    #endif

    private(set) var machine = AuthMachine()
    private(set) var deletion = AccountDeletionMachine()

    var phase: AuthPhase { machine.phase }
    var user: DomainKit.AuthUser? { machine.phase.user }
    var lastError: DomainKit.AuthError? { machine.lastError }
    /// False when the bundle lacks a valid amplify_outputs file: the app stays
    /// a guest and Settings shows no sign-in row.
    let isConfigured: Bool

    @ObservationIgnored private var hubToken: UnsubscribeToken?
    @ObservationIgnored private var restoreTask: Task<Void, Never>?
    @ObservationIgnored private var backend: AmplifyBackend?
    /// StudioKit's sign-out, which throws when Amplify still holds the session (TKL-1255). A seam for the app-path
    /// tests (TKL-1258).
    @ObservationIgnored private var performSignOut: @Sendable () async throws -> Void = {}
    /// Shown under Settings' Sign out when the last sign-out didn't happen (TKL-1258).
    private(set) var signOutError: String?
    /// The sign-out confirmation warns that Google's logout page opens (TKL-1258, `GoogleSignOutPage`).
    private(set) var signOutOpensGooglePage = false
    /// The raw nonce of the Apple request in flight; Apple was asked with its SHA-256.
    @ObservationIgnored private var appleNonce: String?
    #if DEBUG
    /// Offline UI-test hook: `-SignInStubVerifyDelay <seconds>` stubs send/verify
    /// with a real delay so tests can verify controls stay locked during slow
    /// verification without hitting Cognito or sending emails.
    @ObservationIgnored private let stubVerifyDelaySeconds: Double?
    @ObservationIgnored private let stubPurpose: CodePurpose
    #endif

    init(bundle: Bundle = .main) {
        #if DEBUG
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "SignInStubVerifyDelay") != nil {
            stubVerifyDelaySeconds = max(0, defaults.double(forKey: "SignInStubVerifyDelay"))
            stubPurpose = defaults.string(forKey: "SignInStubPurpose") == "signUp" ? .signUp : .signIn
            isConfigured = true
            machine.handle(.restored(nil))
            return
        }
        stubVerifyDelaySeconds = nil
        stubPurpose = .signIn
        #endif
        isConfigured = Self.configureAmplify(bundle: bundle)
        guard isConfigured else {
            machine.handle(.restored(nil))
            return
        }
        let backend = AmplifyBackend(endpoints: Self.endpoints(bundle: bundle))
        self.backend = backend
        performSignOut = { try await backend.signOut() }
        listen()
        restoreTask = Task { await restore() }
    }

    #if DEBUG
    /// App-path tests (TKL-1258): signed in as `user`, with `signOut` standing in for StudioKit's. No Amplify.
    init(testingSignedInAs user: DomainKit.AuthUser, signOut: @escaping @Sendable () async throws -> Void) {
        stubVerifyDelaySeconds = nil
        stubPurpose = .signIn
        isConfigured = true
        performSignOut = signOut
        machine.handle(.restored(user))
    }
    #endif

    /// Emails a code to `email`: a sign-up code the first time the address is
    /// used, otherwise a sign-in code.
    func sendCode(email: String) async {
        guard isConfigured else { return }
        guard machine.handle(.requestCode(email)), case .sendingCode(let normalized) = machine.phase else { return }
        #if DEBUG
        if stubVerifyDelaySeconds != nil {
            machine.handle(stubPurpose == .signUp ? .signUpCodeSent : .codeSent)
            return
        }
        #endif
        guard let backend else { return }
        do {
            // A half-finished sign-in, or a session a failed sign-out left behind, blocks a new one. StudioKit
            // throws when it can't clear it (TKL-1255), so no sign-in starts on top of a live session.
            // StudioAuth signs a new address up (6-digit code) or sends an existing one an 8-digit code;
            // it doesn't say which, so the code form asks for "the code" (OTPCode takes either length).
            try await FreshSignIn.start(.emailCode(normalized), on: backend)
            machine.handle(.codeSent)
        } catch {
            machine.handle(.sendFailed(Self.message(for: error)))
        }
    }

    /// Checks the emailed code for `email` and signs in.
    func verify(email: String, code: String) async {
        guard isConfigured else { return }
        guard case .awaitingCode(let current, _) = machine.phase, current == EmailAddress.normalized(email) else { return }
        guard machine.handle(.submitCode(code)),
              case .verifying(let normalized, let token, let purpose) = machine.phase else { return }
        #if DEBUG
        if let delay = stubVerifyDelaySeconds {
            try? await Task.sleep(for: .seconds(delay))
            if token == "000000" || token == "00000000" {
                machine.handle(.verifyFailed("That code isn't right. Check the email and try again."))
                return
            }
            if purpose == .signUp {
                machine.handle(.signUpConfirmed)
                try? await Task.sleep(for: .seconds(delay))
            }
            machine.handle(.verified(DomainKit.AuthUser(id: "stub-user", email: normalized)))
            return
        }
        #endif
        guard let backend else { return }
        do {
            switch try await backend.confirm(code: token) {
            case .signedIn:
                await finishSignIn(email: normalized)
            case .awaitingSignInCode:
                // The new account is confirmed and StudioAuth emailed a sign-in code: back to the code form.
                machine.handle(.verifyFailed("Your account is ready. We emailed you a new code to sign in."))
            }
        } catch {
            machine.handle(.verifyFailed(Self.message(for: error)))
        }
    }

    /// Verifies `code` for the address the code was sent to (the phase's
    /// address), so an edited email field can't retarget it.
    func verifyCode(_ code: String) async {
        guard case .awaitingCode(let email, _) = machine.phase else { return }
        await verify(email: email, code: code)
    }

    /// Back from "enter code" to guest without signing in. Returns false when
    /// cancellation is not allowed in the current phase (e.g. while verifying).
    @discardableResult
    func cancelCode() -> Bool {
        machine.handle(.cancel)
    }

    /// Signs out on this device, then `clearingLocalData` removes the synced data and the app becomes a guest.
    /// A *partial* sign-out (the token revoke or global sign-out failed, e.g. offline) still clears the local
    /// session, so this works offline. A *failed* one doesn't: Amplify still holds the account, and StudioKit retries
    /// once and then throws (TKL-1255). Then nothing is cleared, the app stays signed in and Settings says so
    /// (`signOutError`), rather than showing a guest that the next launch would restore as signed in (TKL-1258).
    /// Returns whether the app signed out.
    @discardableResult
    func signOut(clearingLocalData: @MainActor () -> Void) async -> Bool {
        guard isConfigured else { return false }
        #if DEBUG
        if stubVerifyDelaySeconds != nil {
            clearingLocalData()
            machine.handle(.signedOut)
            return true
        }
        #endif
        do {
            try await performSignOut()
        } catch {
            Logger(subsystem: "com.confessionalchristianity.app", category: "auth")
                .error("sign-out left the session behind; still signed in (TKL-1258)")
            signOutError = SignOutCopy.failed
            return false
        }
        signOutError = nil
        signOutOpensGooglePage = false
        clearingLocalData()
        Self.clearCachedEmail()
        appleEmail.forget()
        machine.handle(.signedOut)
        return true
    }

    /// Reads the session's ID token (Keychain, refreshed only if expired) to decide whether the sign-out
    /// confirmation warns about Google's logout page (TKL-1258). Settings calls it when it shows the account.
    func refreshSignOutNotice() async {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "SignOutGooglePage") {
            signOutOpensGooglePage = true
            return
        }
        if stubVerifyDelaySeconds != nil { return }
        #endif
        guard isConfigured, let user = machine.phase.user else { return }
        var idToken: String?
        if let session = try? await Amplify.Auth.fetchAuthSession(),
           let tokens = session as? AuthCognitoTokensProvider {
            idToken = try? tokens.getCognitoTokens().get().idToken
        }
        signOutOpensGooglePage = GoogleSignOutPage.opens(
            idToken: idToken, userId: user.id,
            privateSignInUserId: UserDefaults.standard.string(forKey: Self.googlePrivateSignInKey))
    }

    /// After a deletion: signs out, logging (not surfacing) a sign-out that left the session behind. The account is
    /// already gone on the server, so its tokens can't be used, and the next sign-in signs out first (TKL-1255).
    private static func signOutLogging(_ backend: AmplifyBackend?) async {
        guard let backend else { return }
        do {
            try await backend.signOut()
        } catch {
            Logger(subsystem: "com.confessionalchristianity.app", category: "auth")
                .error("sign-out after deletion left the session behind; the next sign-in signs out first (TKL-1255)")
        }
    }

    /// The account this iPhone last signed in to with Google's private sign-in (TKL-1258): its sign-out opens no page.
    private static let googlePrivateSignInKey = "GooglePrivateSignInUserId"

    // MARK: - Apple and Google (TKL-965)

    /// Fills in Apple's request: name and email, and the SHA-256 of a fresh nonce (the raw one goes to the studio).
    func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        let raw = AppleNonce.random()
        appleNonce = raw
        // The form locks while Apple's sheet is up; cancelling it comes back through `completeApple`.
        machine.handle(.startProvider(.apple))
        request.requestedScopes = [.fullName, .email]
        request.nonce = AppleNonce.sha256(raw)
    }

    /// Apple's sheet closed. Cancelling returns to guest with no error.
    func completeApple(_ result: Result<ASAuthorization, Error>) async {
        guard isConfigured, machine.phase == .signingInWithProvider(.apple) else { return }
        let raw = appleNonce
        appleNonce = nil
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code == .canceled {
                machine.handle(.providerCancelled)
            } else {
                machine.handle(.providerFailed("Sign in with Apple didn't finish. Try again."))
            }
        case .success(let authorization):
            guard let apple = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = apple.identityToken, let raw else {
                machine.handle(.providerFailed("Sign in with Apple didn't finish. Try again."))
                return
            }
            let credential = AppleCredential(
                identityToken: String(decoding: tokenData, as: UTF8.self),
                nonce: raw,
                authorizationCode: apple.authorizationCode.map { String(decoding: $0, as: UTF8.self) })
            // TKL-1254: Apple's credential carries the address on the first authorization only; its identity token
            // carries it every time the person shared one.
            let email = apple.email ?? AppleIdentityToken.email(credential.identityToken)
            await signInWithApple(credential, fullName: apple.fullName, email: email)
        }
    }

    /// Exchanges an Apple credential through the studio's appleStart. Split from `completeApple` for the stub.
    func signInWithApple(_ credential: AppleCredential, fullName: PersonNameComponents?, email: String?) async {
        #if DEBUG
        if let delay = stubVerifyDelaySeconds {
            try? await Task.sleep(for: .seconds(delay))
            appleEmail.forget()
            appleEmail.keep(email, account: "3f9a@apple-signin.invalid")
            machine.handle(.verified(withAppleEmail(DomainKit.AuthUser(id: "stub-apple", email: "3f9a@apple-signin.invalid"))))
            return
        }
        #endif
        guard let backend else { return }
        let started = ContinuousClock.now
        do {
            // TKL-1257: appleStart is the one network call before the sign-in is confirmed. A session from an
            // earlier sign-in is signed out first, as in `sendCode` (TKL-1252, TKL-1255), but only when there is
            // one. The confirmation reads only the local session (no GetUser). Apple's name (first authorization
            // only, TKL-1245) is kept for this account, then written after the confirmation.
            let subject = AppleIdentityToken.subject(credential.identityToken)
            try await AppleSignIn.run(
                credential, on: backend, appleSubject: subject, name: PendingAppleName.formatted(fullName),
                names: pendingName, currentAccount: Self.signedInAccount,
                confirm: { user in
                    guard let user else {
                        machine.handle(.providerFailed("Sign-in didn't finish. Try again."))
                        return
                    }
                    // The address (TKL-1254): bound to this Apple ID's reserved account, so it never attaches
                    // to another.
                    appleEmail.keep(email, account: subject.map(AppleAccountEmail.reservedAddress(appleSubject:)))
                    let confirmed = withAppleEmail(user)
                    Self.cacheEmail(confirmed.email, for: confirmed.id)
                    machine.handle(.verified(confirmed))
                    // The device measurement (TKL-1257): Apple's sheet closing to the confirmed state.
                    let elapsed = ContinuousClock.now - started
                    Logger(subsystem: "com.confessionalchristianity.app", category: "auth")
                        .notice("apple sign-in confirmed in \(Int(elapsed / .milliseconds(1)), privacy: .public) ms")
                },
                writeName: Self.writeName)
        } catch {
            machine.handle(.providerFailed(Self.message(for: error)))
        }
    }

    #if DEBUG
    /// Screenshot hook (TKL-1254): `-SignInStubVerifyDelay 1 -SignInStubApple <address|none>` signs in with a stubbed
    /// Apple account, as if Apple's sheet had returned that address (`none`: no address), without Apple's sheet.
    func stubAppleSignIn(email: String?) async {
        guard stubVerifyDelaySeconds != nil, machine.handle(.startProvider(.apple)) else { return }
        await signInWithApple(AppleCredential(identityToken: "", nonce: "", authorizationCode: nil), fullName: nil, email: email)
    }
    #endif

    /// Google through the studio pool's hosted page, which returns to confessional://auth.
    func signInWithGoogle() async {
        guard isConfigured, machine.handle(.startProvider(.google)) else { return }
        #if DEBUG
        if stubVerifyDelaySeconds != nil {
            machine.handle(.verified(DomainKit.AuthUser(id: "stub-google", email: "parent@gmail.com")))
            return
        }
        #endif
        guard let backend else { return }
        do {
            // A session from an earlier sign-in blocks a new one, as in `sendCode` (TKL-1252, TKL-1255).
            try await FreshSignIn.start(.google, on: backend)
            await finishProviderSignIn()
            if let user = machine.phase.user {
                UserDefaults.standard.set(user.id, forKey: Self.googlePrivateSignInKey)
            }
        } catch let error as AuthError where Self.isCancel(error) {
            machine.handle(.providerCancelled)
        } catch {
            machine.handle(.providerFailed(Self.message(for: error)))
        }
    }

    // MARK: - Account deletion (TKL-965, App Review 5.1.1(v))

    /// Opens the confirmation that says what is removed.
    func requestDeletion() { deletion.handle(.request) }

    /// Closes the confirmation (or its error) without deleting.
    func cancelDeletion() { deletion.handle(.cancel) }

    /// Deletes the account through the studio's deletion endpoint (Apple tokens are revoked there first; if that
    /// fails nothing is deleted). On success `onDeleted` clears the synced state on this iPhone, then the app
    /// signs out locally and is a guest. Retry from the inline error calls this again.
    ///
    /// An Apple user (TKL-965) first runs a fresh Sign in with Apple; its authorization code goes with the request so
    /// the endpoint revokes Apple's tokens before deleting anything. Each attempt, Retry included, asks Apple again.
    /// If the endpoint answers that it needs Apple for an account not known to be Apple's, Apple is asked then.
    func deleteAccount(onDeleted: @MainActor () -> Void) async {
        let isApple = AccountDeletionPlan.needsApple(email: user?.email) || Self.stubbedAppleUser
        let started = isApple
            ? deletion.handle(.confirmWithApple) || deletion.handle(.retryWithApple)
            : deletion.handle(.confirm) || deletion.handle(.retry)
        guard started else { return }
        do {
            var proof: AppleDeletionProof?
            if isApple {
                guard let fresh = await appleDeletionProof() else { return }
                proof = fresh
            }
            do {
                try await performDeletion(apple: proof)
            } catch StudioAuthError.appleReauthRequired where proof == nil {
                guard deletion.handle(.appleRequired), let fresh = await appleDeletionProof() else { return }
                try await performDeletion(apple: fresh)
            }
        } catch StudioAuthError.signInAgain {
            deletion.handle(.failed(.signInAgain))
            return
        } catch StudioAuthError.appleReauthRequired {
            deletion.handle(.failed(.appleNotConfirmed))
            return
        } catch {
            deletion.handle(.failed(.message(Self.message(for: error))))
            return
        }
        deletion.handle(.succeeded)
        onDeleted()
        await Self.signOutLogging(backend)
        Self.clearCachedEmail()
        appleEmail.forget()
        machine.handle(.accountDeleted)
    }

    private func performDeletion(apple: AppleDeletionProof?) async throws {
        #if DEBUG
        if let stub = UserDefaults.standard.string(forKey: "DeleteAccountStub") {
            try? await Task.sleep(for: .seconds(1))
            switch stub {
            case "fail": throw StudioAuthError.server("Couldn't reach the server. Nothing was deleted. Try again.")
            case "unauthorized": throw StudioAuthError.signInAgain
            case "appleRevokeFailed" where apple != nil:
                throw StudioAuthError.server("Apple didn't confirm. Nothing was deleted. Try again.")
            default: return
            }
        }
        #endif
        _ = try await requireBackend().deleteAccount(apple: apple)
    }

    /// A fresh Sign in with Apple for deleting: the code Apple issues to this app, or nil (the deletion shows
    /// "Nothing was deleted" with Retry) when the sheet is cancelled or fails.
    private func appleDeletionProof() async -> AppleDeletionProof? {
        do {
            let code: String
            #if DEBUG
            if let stub = UserDefaults.standard.string(forKey: "DeleteAccountAppleStub") {
                try? await Task.sleep(for: .seconds(1))
                guard stub == "confirm" else { throw AppleReauthorizer.Failure.noCode }
                code = "stub-apple-code"
            } else {
                code = try await AppleReauthorizer().authorizationCode()
            }
            #else
            code = try await AppleReauthorizer().authorizationCode()
            #endif
            deletion.handle(.appleConfirmed)
            return AppleDeletionProof(authorizationCode: code, bundleId: Bundle.main.bundleIdentifier ?? "")
        } catch {
            deletion.handle(.failed(.appleNotConfirmed))
            return nil
        }
    }

    /// DEBUG: `-DeleteAccountAppleStub confirm|cancel` treats the signed-in account as an Apple one.
    private static var stubbedAppleUser: Bool {
        #if DEBUG
        UserDefaults.standard.string(forKey: "DeleteAccountAppleStub") != nil
        #else
        false
        #endif
    }

    private func requireBackend() throws -> AmplifyBackend {
        guard let backend else { throw StudioAuthError.unsupported("Account deletion") }
        return backend
    }

    /// A valid access token (refreshed if needed), or nil when signed out or
    /// the session can't be refreshed. Waits for initial session restoration first.
    func accessToken(forceRefresh: Bool = false) async -> String? {
        await restoreTask?.value
        guard isConfigured, machine.phase.isSignedIn else { return nil }
        #if DEBUG
        // The stubs never configure Amplify; a stubbed sign-in has no token (sync then just doesn't run).
        if stubVerifyDelaySeconds != nil { return nil }
        #endif
        guard let session = try? await Amplify.Auth.fetchAuthSession(options: .init(forceRefresh: forceRefresh)),
              let tokens = session as? AuthCognitoTokensProvider else { return nil }
        return try? tokens.getCognitoTokens().get().accessToken
    }

    // MARK: - Private

    private static let cachedUserIdKey = "AuthCachedUserId"
    private static let cachedUserEmailKey = "AuthCachedUserEmail"

    private func finishSignIn(email: String) async {
        guard let user = await Self.currentUser(fallbackEmail: email) else {
            machine.handle(.verifyFailed("Sign-in didn't finish. Try again."))
            return
        }
        Self.cacheEmail(user.email, for: user.id)
        machine.handle(.verified(user))
    }

    private func finishProviderSignIn() async {
        guard let user = await Self.currentUser().map(withAppleEmail) else {
            machine.handle(.providerFailed("Sign-in didn't finish. Try again."))
            return
        }
        Self.cacheEmail(user.email, for: user.id)
        machine.handle(.verified(user))
    }

    /// Apple's address, kept on this iPhone against the account's id (TKL-1254). Not cleared by the Hub's signedOut
    /// event: the sign-out an Apple sign-in starts with (when a session is held) could deliver it after this sign-in
    /// kept the address.
    @ObservationIgnored private let appleEmail = AppleAccountEmail(store: DefaultsKeyValueStore())

    /// `user` with Apple's address, attaching one kept by the sign-in that just finished (or by one a relaunch cut
    /// short) to this account first.
    private func withAppleEmail(_ user: DomainKit.AuthUser) -> DomainKit.AuthUser {
        appleEmail.attach(to: user.id, accountEmail: user.email)
        return DomainKit.AuthUser(id: user.id, email: user.email, appleEmail: appleEmail.email(for: user.id))
    }

    /// Apple's first-time name, kept on this iPhone until the account's `name` attribute is saved (TKL-1245).
    @ObservationIgnored private let pendingName = PendingAppleName(store: DefaultsKeyValueStore())

    /// Saves the kept Apple name to `name`. On failure it stays kept and the next launch tries again; the account
    /// works without it, so no sign-in waits on it (TKL-1257).
    private func savePendingName() async {
        await pendingName.save(currentAccount: { await Self.signedInAccount()?.id }, with: Self.writeName)
    }

    /// The signed-in account from Amplify's Keychain (no network).
    @Sendable private static func signedInAccount() async -> SignedInAccount? {
        guard let user = try? await Amplify.Auth.getCurrentUser() else { return nil }
        return SignedInAccount(id: user.userId, username: user.username)
    }

    @Sendable private static func writeName(_ name: String) async throws {
        do {
            _ = try await Amplify.Auth.update(userAttribute: AuthUserAttribute(.name, value: name))
        } catch {
            Logger(subsystem: "com.confessionalchristianity.app", category: "auth")
                .error("name not saved yet; will retry: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// Restores the signed-in state strictly from local Keychain + cached email
    /// (zero network calls on launch, offline or online). Token refresh happens
    /// lazily when `accessToken(forceRefresh:)` is called for an authenticated API request.
    private func restore() async {
        guard let user = try? await Amplify.Auth.getCurrentUser() else {
            Self.clearCachedEmail()
            machine.handle(.restored(nil))
            return
        }
        let email = Self.cachedEmail(for: user.userId) ?? (user.username.contains("@") ? user.username : nil)
        machine.handle(.restored(withAppleEmail(DomainKit.AuthUser(id: user.userId, email: email))))
        // A name Apple sent that couldn't be saved at sign-in: try again, off the launch path.
        if pendingName.value != nil { Task { await savePendingName() } }
    }

    private func listen() {
        hubToken = Amplify.Hub.listen(to: .auth) { [weak self] payload in
            let name = payload.eventName
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch name {
                case HubPayload.EventName.Auth.sessionExpired, HubPayload.EventName.Auth.signedOut,
                     HubPayload.EventName.Auth.userDeleted:
                    Self.clearCachedEmail()
                    self.machine.handle(.sessionEnded)
                default:
                    break
                }
            }
        }
    }

    private static func currentUser(fallbackEmail: String? = nil) async -> DomainKit.AuthUser? {
        guard let user = try? await Amplify.Auth.getCurrentUser() else { return nil }
        let attributes = (try? await Amplify.Auth.fetchUserAttributes()) ?? []
        // The pool's username is the account's address, so it stands in when the attributes can't be read
        // (TKL-1254: Apple's kept address attaches only to the account it was kept for).
        let email = attributes.first { $0.key == .email }?.value ?? fallbackEmail
            ?? (user.username.contains("@") ? user.username : nil)
        return DomainKit.AuthUser(id: user.userId, email: email)
    }

    private static func cacheEmail(_ email: String?, for userId: String) {
        UserDefaults.standard.set(userId, forKey: cachedUserIdKey)
        if let email {
            UserDefaults.standard.set(email, forKey: cachedUserEmailKey)
        } else {
            UserDefaults.standard.removeObject(forKey: cachedUserEmailKey)
        }
    }

    private static func cachedEmail(for userId: String) -> String? {
        guard UserDefaults.standard.string(forKey: cachedUserIdKey) == userId else { return nil }
        return UserDefaults.standard.string(forKey: cachedUserEmailKey)
    }

    private static func clearCachedEmail() {
        UserDefaults.standard.removeObject(forKey: cachedUserIdKey)
        UserDefaults.standard.removeObject(forKey: cachedUserEmailKey)
    }

    /// Amplify can be configured once per process.
    private static var configured: Bool?

    private static func configureAmplify(bundle: Bundle) -> Bool {
        if let configured { return configured }
        let ok: Bool
        if let url = bundle.url(forResource: outputsResource, withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            ok = (try? AmplifyBackend.configure(outputsJSON: data)) != nil
        } else {
            ok = false
        }
        configured = ok
        return ok
    }

    /// StudioKit's appleStart and deletion endpoints; without them Apple and deletion answer "unsupported".
    private static func endpoints(bundle: Bundle) -> StudioEndpoints? {
        guard let url = bundle.url(forResource: endpointsResource, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? StudioEndpoints.load(data)
    }

    private static func isCancel(_ error: AuthError) -> Bool {
        if case .service(_, _, let underlying) = error, let cognito = underlying as? AWSCognitoAuthError,
           cognito == .userCancelled { return true }
        return false
    }

    private static func cognitoError(_ error: AuthError) -> AWSCognitoAuthError? {
        if case .service(_, _, let underlying) = error { return underlying as? AWSCognitoAuthError }
        return nil
    }

    /// What the sheet says. The SDK's own words are never shown (TKL-1252): an unclassified
    /// `AuthError` used to fall through to `errorDescription`, which is how "There is already a
    /// user in signedIn state. SignOut the user first before calling signIn" reached a reader.
    /// `StudioAuthError`'s messages are the studio's own copy, so they stay. Internal for
    /// `AuthServiceMessageTests`.
    static func message(for error: Error) -> String {
        if let error = error as? AuthError { return AuthCopy.message(for: failureKind(error)) }
        // A session that wouldn't sign out before a sign-in (TKL-1255) reads as any other stale session.
        if let error = error as? StudioAuthError, error == .signOutFailed { return AuthCopy.message(for: .staleSession) }
        if let error = error as? StudioAuthError { return error.errorDescription ?? AuthCopy.message(for: .other) }
        return AuthCopy.message(for: .other)
    }

    static func failureKind(_ error: AuthError) -> AuthFailureKind {
        switch cognitoError(error) {
        case .codeMismatch: return .wrongCode
        case .codeExpired: return .expiredCode
        default: break
        }
        if case .invalidState = error { return .staleSession }
        return .other
    }
}

/// Every sign-in goes through DomainKit's `FreshSignIn` (TKL-1252), which signs out first only when a session is
/// held (TKL-1257). StudioKit's backend has the sign-in and sign-out calls; the session check and the refusal test
/// are Amplify's own.
extension AmplifyBackend: @retroactive FreshSignInBackend {
    public typealias AppleProof = AppleCredential

    /// Reads the Keychain only: `getCurrentUser` makes no network call (the same check `restore` uses at launch).
    public func hasSession() async -> Bool {
        (try? await Amplify.Auth.getCurrentUser()) != nil
    }

    /// Amplify refuses a sign-in over a held user with `invalidState` (TKL-1252).
    public func refusesForLiveSession(_ error: Error) -> Bool {
        if case .invalidState = error as? AuthError { return true }
        return false
    }
}
