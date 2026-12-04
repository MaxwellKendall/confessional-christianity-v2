import Combine
import Foundation
@_exported import StudioCore

/// Outcome of confirming an emailed code.
public enum ConfirmResult: Equatable, Sendable {
    /// Sign-in completed and the session is active.
    case signedIn
    /// The account is now confirmed; a follow-up sign-in code was emailed.
    case awaitingSignInCode
}

/// What StudioAuth needs from the identity service. `AmplifyBackend` is the real one (Cognito via amplify-swift).
public protocol AuthBackend: Sendable {
    /// Emails a sign-in code (signing the address up first if it's new).
    func sendCode(to email: String) async throws
    /// Completes the sign-in started by `sendCode`.
    func confirm(code: String) async throws -> ConfirmResult
    /// The current ID token, nil when signed out. `forceRefresh` fetches fresh tokens (new claims).
    func idToken(forceRefresh: Bool) async throws -> String?
    /// Ends the local session. Throws (`.signOutFailed`) when it is still there afterwards (TKL-1255): signing in
    /// on top of it would fail, so callers must not treat the person as signed out.
    func signOut() async throws
    /// TKL-963: native Sign in with Apple (custom auth through appleStart).
    func signInWithApple(_ credential: AppleCredential) async throws
    /// TKL-963: Google through the pool's hosted sign-in page.
    func signInWithGoogle() async throws
    /// TKL-963: deletes this app's access, and the account when no other studio app uses it. Doesn't sign out.
    /// TKL-965: an Apple user sends `apple`, a fresh authorization from the native sheet, so the endpoint can revoke
    /// Apple's tokens before anything is deleted; without it the endpoint may answer `.appleReauthRequired`.
    func deleteAccount(apple: AppleDeletionProof?) async throws -> DeletionResult
}

/// Backends that only do email codes (tests, previews) get these.
public extension AuthBackend {
    func signInWithApple(_ credential: AppleCredential) async throws { throw StudioAuthError.unsupported("Sign in with Apple") }
    func signInWithGoogle() async throws { throw StudioAuthError.unsupported("Google sign-in") }
    func deleteAccount(apple: AppleDeletionProof?) async throws -> DeletionResult { throw StudioAuthError.unsupported("Account deletion") }
    func deleteAccount() async throws -> DeletionResult { try await deleteAccount(apple: nil) }
}

public enum StudioAuthError: Error, Equatable, LocalizedError {
    case badCode
    case noPendingSignIn
    /// The session is gone or was refused: sign in again first.
    case signInAgain
    /// This app isn't set up for the method (no endpoint in its studio_auth config).
    case unsupported(String)
    /// A studio endpoint refused, with its message.
    case server(String)
    /// TKL-965: deleting an Apple user needs a fresh Sign in with Apple first (nothing was deleted).
    case appleReauthRequired
    /// TKL-1255: signing out left the session on this device (Amplify's `.failed`), so nothing new can sign in yet.
    case signOutFailed

    public var errorDescription: String? {
        switch self {
        case .badCode: "Enter the 6- or 8-digit code from your email."
        case .noPendingSignIn: "No active sign-in code. Request a new code to continue."
        case .signInAgain: "Sign in again to continue."
        case .unsupported(let method): "\(method) isn't available in this app."
        case .server(let message): message
        case .appleReauthRequired: "Confirm with Apple to delete your account."
        case .signOutFailed: "Couldn't sign out on this device. Try again."
        }
    }
}

/// Sign-in codes are 6 digits (sign-in) or 8 (some Cognito email paths); spaces are ignored.
public enum SignInCode {
    public static func normalize(_ raw: String) -> String? {
        let digits = raw.filter { !$0.isWhitespace }
        guard [6, 8].contains(digits.count), digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber) else { return nil }
        return digits
    }
}

/// Email-code sign-in to the studio pool, as one observable state.
@MainActor
public final class StudioAuth: ObservableObject {
    public enum State: Equatable, Sendable {
        case unknown
        case signedOut
        case awaitingCode(email: String)
        case signedIn(products: [String: String])
    }

    @Published public private(set) var state: State = .unknown
    private let backend: AuthBackend
    /// TKL-1255: a sign-out failed, so the backend may still hold a session even where `state` says otherwise.
    private var sessionMayRemain = false

    public init(backend: AuthBackend) { self.backend = backend }

    /// Session restore at launch.
    public func restore() async { await load(forceRefresh: false) }
    /// Fetches fresh tokens, e.g. after a purchase or grant, so `products` is current.
    public func refresh() async { await load(forceRefresh: true) }

    public func sendCode(to email: String) async throws {
        let email = StudioEmail.canonical(email)  // TKL-1239: one Gmail mailbox, one account
        try await clearLeftoverSession()
        try await backend.sendCode(to: email)
        state = .awaitingCode(email: email)
    }

    /// Emails a fresh code to the address on the code form, e.g. after a temporary error ended the last challenge.
    public func resendCode() async throws {
        guard case .awaitingCode(let email) = state else { throw StudioAuthError.noPendingSignIn }
        try await backend.sendCode(to: email)
        state = .awaitingCode(email: email)
    }

    /// Leaves the code form for the email form.
    public func cancel() async {
        guard case .awaitingCode = state else { return }
        await signOutRemembering()
        state = .signedOut
    }

    @discardableResult
    public func confirm(code: String) async throws -> ConfirmResult {
        guard case .awaitingCode(let email) = state else { throw StudioAuthError.noPendingSignIn }
        guard let code = SignInCode.normalize(code) else { throw StudioAuthError.badCode }
        let outcome: ConfirmResult
        do {
            outcome = try await backend.confirm(code: code)
        } catch StudioAuthError.noPendingSignIn {
            // The backend has no challenge to answer: a dead code form would strand the user.
            state = .signedOut
            throw StudioAuthError.noPendingSignIn
        }
        switch outcome {
        case .signedIn:
            await load(forceRefresh: false)
        case .awaitingSignInCode:
            state = .awaitingCode(email: email)
        }
        return outcome
    }

    /// Throws `.signOutFailed` when the session survived (TKL-1255); `state` then stays as it was.
    public func signOut() async throws {
        do {
            try await backend.signOut()
        } catch {
            sessionMayRemain = true
            throw error
        }
        sessionMayRemain = false
        state = .signedOut
    }

    /// Native Sign in with Apple. From the code form, the pending email sign-in is dropped first.
    public func signInWithApple(_ credential: AppleCredential) async throws {
        try await dropPendingCode()
        try await backend.signInWithApple(credential)
        await load(forceRefresh: false)
    }

    /// Google, through the hosted sign-in page.
    public func signInWithGoogle() async throws {
        try await dropPendingCode()
        try await backend.signInWithGoogle()
        await load(forceRefresh: false)
    }

    /// Deletes the account from this app (the whole account when no other studio app uses it), then signs out.
    /// On failure the session stays as it was.
    @discardableResult
    public func deleteAccount(apple: AppleDeletionProof? = nil) async throws -> DeletionResult {
        guard case .signedIn = state else { throw StudioAuthError.signInAgain }
        let result = try await backend.deleteAccount(apple: apple)
        // The account is gone either way; a session left behind is cleared before the next sign-in (TKL-1255).
        await signOutRemembering()
        state = .signedOut
        return result
    }

    private func dropPendingCode() async throws {
        guard case .awaitingCode = state else { return try await clearLeftoverSession() }
        try await signOut()
    }

    /// TKL-1255: never start a sign-in on top of a live session (Amplify refuses it with `invalidState`).
    private func clearLeftoverSession() async throws {
        var signedIn: Bool { if case .signedIn = state { true } else { false } }
        guard sessionMayRemain || signedIn else { return }
        try await signOut()
    }

    private func signOutRemembering() async {
        do { try await backend.signOut(); sessionMayRemain = false } catch { sessionMayRemain = true }
    }

    private func load(forceRefresh: Bool) async {
        let token = try? await backend.idToken(forceRefresh: forceRefresh)
        state = token.map { .signedIn(products: ProductsClaim.read($0)) } ?? .signedOut
    }
}
