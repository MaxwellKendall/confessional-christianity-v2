// Pure sign-in logic for the app's Cognito account (infra/, TKL-850): email
// validation, the emailed code format, and the state machine the app's
// AuthService drives. No networking here — AuthService (app target) performs
// the Amplify calls and feeds their outcomes back in as events, so every
// transition is unit-testable on the host Mac.
//
// A returning email gets an 8-digit sign-in code (Cognito's fixed EMAIL_OTP
// length); a first-time email gets a 6-digit sign-up confirmation code, and
// once it is confirmed the app signs in automatically (`.signingIn`).
import Foundation
import CryptoKit

public enum EmailAddress {
    /// The studio pool's canonical form of the address if it looks deliverable, else nil:
    /// trimmed, lowercased and, for Gmail, folded (see `canonical`).
    /// Deliberately modest: one "@", a non-empty local part without spaces,
    /// and a dotted domain with no empty labels. Cognito does the real check.
    public static func normalized(_ raw: String) -> String? {
        let email = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !email.contains(where: { $0.isWhitespace }) else { return nil }
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return nil }
        let labels = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return nil }
        return canonical(email)
    }

    /// TKL-1239: one Gmail mailbox, one account. Gmail ignores dots in the local part and everything after a "+",
    /// so `gmail.com`/`googlemail.com` addresses fold to `<local without dots, before any +>@gmail.com`; other domains
    /// keep their local part. The studio pool refuses any other Gmail form at sign-up. Copy of studio-platform's
    /// StudioEmail.canonical / `@studio/auth/email` (StudioKit is a private package this one can't depend on), held to
    /// the same vectors: test/fixtures/canonical-email.json.
    static func canonical(_ email: String) -> String {
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1] == "gmail.com" || parts[1] == "googlemail.com" else { return email }
        let local = parts[0].split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)[0].replacingOccurrences(of: ".", with: "")
        return local.isEmpty ? email : "\(local)@gmail.com"
    }
}

public enum OTPCode {
    /// Sign-up confirmation codes are 6 digits, EMAIL_OTP sign-in codes 8.
    public static let lengths: Set<Int> = [6, 8]

    /// The code with spaces and dashes removed, if it is six or eight ASCII digits.
    public static func normalized(_ raw: String) -> String? {
        let code = raw.filter { !$0.isWhitespace && $0 != "-" }
        guard lengths.contains(code.count), code.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return code
    }
}

/// What the emailed code is for, which decides the call that checks it.
public enum CodePurpose: Equatable, Sendable {
    /// An existing account: `confirmSignIn` with the 8-digit code.
    case signIn
    /// A first-time email: `confirmSignUp` with the 6-digit code, then auto sign-in.
    case signUp
}

/// TKL-965: the other ways into the studio pool besides an emailed code.
public enum SignInProvider: String, Equatable, Sendable, CaseIterable {
    /// Native Sign in with Apple (StudioAuth's custom auth through the studio's appleStart).
    case apple
    /// Google through the studio pool's hosted sign-in page.
    case google
}

public struct AuthUser: Equatable, Hashable, Sendable {
    public let id: String
    /// The account's own address in the pool. For a native Apple account it is the studio's reserved
    /// `<sha256(sub)>@apple-signin.invalid`; deletion (`AccountDeletionPlan`) and sync go by it, never by `appleEmail`.
    public let email: String?
    /// TKL-1254: the address Apple returned at sign-in (shared, or Hide My Email's private relay), kept on this
    /// iPhone (`AppleAccountEmail`). Display only; it never signs anyone in.
    public let appleEmail: String?

    public init(id: String, email: String?, appleEmail: String? = nil) {
        self.id = id
        self.email = email
        self.appleEmail = appleEmail
    }

    /// True when the account is a native Apple one under the studio's reserved address.
    public var isReservedAppleAddress: Bool { AccountDeletionPlan.needsApple(email: email) }

    /// The address to show for the account, if there is one to show: the reserved Apple address never is.
    public var displayEmail: String? {
        if let email, !email.isEmpty, !isReservedAppleAddress { return email }
        // An Apple account, or one restored before its own address was read back: Apple's address if there is one.
        guard let appleEmail, !appleEmail.isEmpty else { return nil }
        return appleEmail
    }

    /// What Settings shows for the account: its address, or "Apple ID" for an Apple account whose address Apple
    /// didn't return on this iPhone.
    public var accountLabel: String {
        if let displayEmail { return displayEmail }
        return isReservedAppleAddress ? "Apple ID" : "Signed in"
    }
}

/// TKL-1254: the line that confirms a sign-in worked, shown once the sign-in sheet closes.
public enum SignInConfirmation {
    /// The user to confirm when `to` finishes a sign-in the person started (a code, Apple or Google). A session
    /// restored at launch or refreshed while signed in is not a sign-in, so it gets no confirmation.
    public static func user(from: AuthPhase, to: AuthPhase) -> AuthUser? {
        guard let user = to.user else { return nil }
        switch from {
        case .verifying, .signingIn, .signingInWithProvider: return user
        default: return nil
        }
    }

    public static func message(for user: AuthUser) -> String {
        if let email = user.displayEmail { return "Signed in as \(email)" }
        return user.isReservedAppleAddress ? "Signed in with Apple" : "Signed in"
    }
}

public enum AuthPhase: Equatable, Sendable {
    /// Launch: the persisted session hasn't been checked yet.
    case restoring
    case guest
    case sendingCode(email: String)
    case awaitingCode(email: String, purpose: CodePurpose = .signIn)
    case verifying(email: String, code: String, purpose: CodePurpose = .signIn)
    /// Sign-up confirmed; the automatic sign-in that follows is in flight.
    case signingIn(email: String)
    /// TKL-965: Apple's sheet or Google's hosted page is open, or its result is being exchanged.
    case signingInWithProvider(SignInProvider)
    case signedIn(AuthUser)

    public var user: AuthUser? {
        if case .signedIn(let user) = self { return user }
        return nil
    }

    public var isSignedIn: Bool { user != nil }

    /// True while a network auth call is in flight (sending a code, verifying a
    /// code, or finishing post-sign-up auto sign-in).
    public var isInFlight: Bool {
        switch self {
        case .sendingCode, .verifying, .signingIn, .signingInWithProvider: true
        default: false
        }
    }

    /// True when the sign-in sheet may be dismissed without stranding an
    /// in-flight call that could finish later and persist a signed-in session.
    public var canDismissSignIn: Bool { !isInFlight }

    /// True when the user may cancel code entry and switch to another email.
    /// Matches the exact phase where `AuthMachine.handle(.cancel)` succeeds.
    public var canCancelCode: Bool {
        if case .awaitingCode = self { return true }
        return false
    }

    /// The address a code is being sent to, or was sent to and is being
    /// entered or verified for. Show and verify this, not an editable field.
    public var pendingEmail: String? {
        switch self {
        case .sendingCode(let email), .awaitingCode(let email, _), .verifying(let email, _, _), .signingIn(let email): email
        default: nil
        }
    }
}

public enum AuthError: Equatable, Sendable {
    case invalidEmail
    case invalidCode
    case sendFailed(String)
    case verifyFailed(String)
    /// TKL-965: Apple or Google sign-in failed (not cancelled).
    case providerFailed(String)
}

/// Why a sign-in attempt failed, in the app's terms rather than the SDK's (TKL-1252).
/// `AuthService` classifies the Amplify error; the words come from `AuthCopy`.
public enum AuthFailureKind: Equatable, Sendable, CaseIterable {
    /// The emailed code didn't match.
    case wrongCode
    /// The emailed code is too old.
    case expiredCode
    /// A session from an earlier sign-in was still live when this one started. The app
    /// signs out before every sign-in, so this means that sign-out hadn't landed yet.
    case staleSession
    /// Anything else the SDK reported. Its own text is never shown.
    case other
}

/// The sign-in sheet's words for a failure. Nothing here is ever taken from an SDK error:
/// before TKL-1252 an unclassified `AuthError` fell through to its `errorDescription`, which
/// put "There is already a user in signedIn state. SignOut the user first before calling
/// signIn" in front of a reader trying to sign back in.
public enum AuthCopy {
    public static func message(for kind: AuthFailureKind) -> String {
        switch kind {
        case .wrongCode: "That code isn't right. Check the email and try again."
        case .expiredCode: "That code has expired. Send a new one."
        case .staleSession: "Couldn't finish signing in. Try again."
        case .other: "Something went wrong. Try again."
        }
    }
}

public enum AuthEvent: Equatable, Sendable {
    /// Result of reading the persisted session at launch.
    case restored(AuthUser?)
    case requestCode(String)
    /// A sign-in code went out (the account exists).
    case codeSent
    /// A sign-up code went out (first time this email is used).
    case signUpCodeSent
    /// Enter a code for `email` without sending one (e.g. after a relaunch).
    case enterCodeFor(String)
    case sendFailed(String)
    case submitCode(String)
    /// The sign-up code was accepted; auto sign-in follows.
    case signUpConfirmed
    case verified(AuthUser)
    case verifyFailed(String)
    case cancel
    case signedOut
    /// The SDK reports the session is gone (expired refresh token, revoked).
    case sessionEnded
    /// The SDK reports a (new or refreshed) session for this user.
    case sessionUpdated(AuthUser)
    /// TKL-965: Apple or Google sign-in starts (from the email form or the code form).
    case startProvider(SignInProvider)
    /// The person closed Apple's sheet or Google's page: back to guest, no error.
    case providerCancelled
    case providerFailed(String)
    /// The studio deleted the account (or this app's access to it); the local session is gone.
    case accountDeleted
}

public struct AuthMachine: Equatable, Sendable {
    public private(set) var phase: AuthPhase
    public private(set) var lastError: AuthError?

    public init(phase: AuthPhase = .restoring) {
        self.phase = phase
    }

    /// Applies `event`; returns false (and leaves the phase alone) when the
    /// event isn't valid in the current phase or its input is rejected.
    @discardableResult
    public mutating func handle(_ event: AuthEvent) -> Bool {
        switch (phase, event) {
        case (.restoring, .restored(let user)):
            phase = user.map(AuthPhase.signedIn) ?? .guest

        case (.guest, .requestCode(let raw)), (.awaitingCode, .requestCode(let raw)):
            guard let email = EmailAddress.normalized(raw) else {
                lastError = .invalidEmail
                return false
            }
            lastError = nil
            phase = .sendingCode(email: email)

        case (.guest, .enterCodeFor(let raw)), (.awaitingCode, .enterCodeFor(let raw)):
            guard let email = EmailAddress.normalized(raw) else {
                lastError = .invalidEmail
                return false
            }
            lastError = nil
            phase = .awaitingCode(email: email)

        case (.sendingCode(let email), .codeSent):
            phase = .awaitingCode(email: email, purpose: .signIn)

        case (.sendingCode(let email), .signUpCodeSent):
            phase = .awaitingCode(email: email, purpose: .signUp)

        case (.sendingCode, .sendFailed(let message)):
            lastError = .sendFailed(message)
            phase = .guest

        case (.awaitingCode(let email, let purpose), .submitCode(let raw)):
            guard let code = OTPCode.normalized(raw) else {
                lastError = .invalidCode
                return false
            }
            lastError = nil
            phase = .verifying(email: email, code: code, purpose: purpose)

        case (.verifying(let email, _, .signUp), .signUpConfirmed):
            phase = .signingIn(email: email)

        case (.guest, .startProvider(let provider)), (.awaitingCode, .startProvider(let provider)):
            lastError = nil
            phase = .signingInWithProvider(provider)

        case (.signingInWithProvider, .providerCancelled):
            lastError = nil
            phase = .guest

        case (.signingInWithProvider, .providerFailed(let message)):
            lastError = .providerFailed(message)
            phase = .guest

        case (.signedIn, .accountDeleted):
            lastError = nil
            phase = .guest

        case (.verifying, .verified(let user)), (.signingIn, .verified(let user)), (.signingInWithProvider, .verified(let user)):
            lastError = nil
            phase = .signedIn(user)

        case (.verifying(let email, _, let purpose), .verifyFailed(let message)):
            lastError = .verifyFailed(message)
            phase = .awaitingCode(email: email, purpose: purpose)

        case (.signingIn, .verifyFailed(let message)):
            // The account exists now; a new code request takes the sign-in path.
            lastError = .verifyFailed(message)
            phase = .guest

        case (.awaitingCode, .cancel):
            lastError = nil
            phase = .guest

        case (.signedIn, .signedOut), (.signedIn, .sessionEnded):
            phase = .guest

        case (_, .sessionUpdated(let user)):
            lastError = nil
            phase = .signedIn(user)

        default:
            return false
        }
        return true
    }
}

// MARK: - Account deletion (TKL-965, App Review 5.1.1(v))

/// Why deleting didn't happen. Nothing was deleted in either case.
public enum DeletionFailure: Equatable, Sendable {
    /// The session was refused (401): sign in again first.
    case signInAgain
    /// The studio endpoint's message, e.g. Apple's token couldn't be revoked, or the network.
    case message(String)
    /// TKL-965: Apple's sheet was cancelled or failed, so no fresh authorization was sent; nothing was deleted.
    case appleNotConfirmed
}

public enum AccountDeletionPhase: Equatable, Sendable {
    case idle
    /// The confirmation that says what is removed is showing.
    case confirming
    /// TKL-965: an Apple user's fresh Sign in with Apple is up; its authorization code goes with the deletion so
    /// Apple's tokens are revoked before anything is deleted.
    case confirmingWithApple
    case deleting
    /// Shown inline under the confirmation, with Retry.
    case failed(DeletionFailure)
    /// Deleted; the app signs out, clears synced state and is a guest.
    case done

    public var isInFlight: Bool { self == .deleting || self == .confirmingWithApple }

    public var failureMessage: String? {
        guard case .failed(let failure) = self else { return nil }
        switch failure {
        case .signInAgain: return "Sign in again, then delete your account."
        case .message(let message): return message
        case .appleNotConfirmed: return "Deleting needs Sign in with Apple to confirm it's you. Nothing was deleted."
        }
    }
}

public enum AccountDeletionEvent: Equatable, Sendable {
    case request
    case confirm
    case cancel
    case succeeded
    case failed(DeletionFailure)
    case retry
    /// Confirm for an Apple user: ask Apple for a fresh authorization first.
    case confirmWithApple
    /// Retry for an Apple user: ask Apple again (a code can't be reused).
    case retryWithApple
    /// The endpoint answered that it needs a fresh Apple authorization (nothing was deleted).
    case appleRequired
    /// Apple's sheet returned an authorization code; the deletion request goes now.
    case appleConfirmed
}

public struct AccountDeletionMachine: Equatable, Sendable {
    public private(set) var phase: AccountDeletionPhase

    public init(phase: AccountDeletionPhase = .idle) { self.phase = phase }

    @discardableResult
    public mutating func handle(_ event: AccountDeletionEvent) -> Bool {
        switch (phase, event) {
        case (.idle, .request), (.done, .request):
            phase = .confirming
        case (.confirming, .confirm), (.failed, .retry), (.confirmingWithApple, .appleConfirmed):
            phase = .deleting
        case (.confirming, .confirmWithApple), (.failed, .retryWithApple), (.deleting, .appleRequired):
            phase = .confirmingWithApple
        case (.confirmingWithApple, .failed(let failure)):
            phase = .failed(failure)
        case (.confirming, .cancel), (.failed, .cancel):
            phase = .idle
        case (.deleting, .succeeded):
            phase = .done
        case (.deleting, .failed(let failure)):
            phase = .failed(failure)
        default:
            return false
        }
        return true
    }
}

public enum AccountDeletionPlan {
    /// Native Apple accounts live under the studio's reserved address (`<sha256(sub)>@apple-signin.invalid`), so
    /// their deletion starts with a fresh Sign in with Apple. Anyone else whose account turns out to need it gets
    /// `.appleRequired` from the endpoint.
    public static func needsApple(email: String?) -> Bool {
        email?.lowercased().hasSuffix("@apple-signin.invalid") == true
    }
}

/// Where the pending Apple name is kept (UserDefaults in the app).
public protocol KeyValueStore: AnyObject, Sendable {
    func string(forKey key: String) -> String?
    func set(_ value: String?, forKey key: String)
}

/// TKL-965 / TKL-1245: Apple sends a person's name only on their first authorization. It is kept here until the
/// account's `name` attribute is saved, and saving is tried again on the next launch if it failed.
///
/// TKL-1257 [verify] finding 2: the name is bound to the account that supplied it (its user id) and written only
/// while that account is the signed-in one, so a relaunch into another account on the same iPhone never writes one
/// person's name to another's profile. A name kept by an earlier build has no account; its owner is unknown, so it
/// is dropped unwritten.
public struct PendingAppleName: Sendable {
    public static let key = "AuthPendingAppleName"
    public static let accountKey = "AuthPendingAppleNameAccount"
    private let store: KeyValueStore

    public init(store: KeyValueStore) { self.store = store }

    public static func formatted(_ name: PersonNameComponents?) -> String? {
        guard let name else { return nil }
        let text = PersonNameComponentsFormatter.localizedString(from: name, style: .default)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    public var value: String? { store.string(forKey: Self.key) }
    /// The user id of the account the kept name belongs to.
    public var account: String? { store.string(forKey: Self.accountKey) }

    /// Keeps a name from Apple for `account`; a later authorization without one leaves the kept name alone.
    public func keep(_ name: String?, account: String?) {
        guard let name, !name.isEmpty, let account, !account.isEmpty else { return }
        store.set(name, forKey: Self.key)
        store.set(account, forKey: Self.accountKey)
    }

    public func saved() {
        store.set(nil, forKey: Self.key)
        store.set(nil, forKey: Self.accountKey)
    }

    /// Writes the kept name with `write` (the signed-in account's `name` attribute) when `currentAccount` (the
    /// signed-in user id, read locally) is the account it was kept for; clears it once written. A failed write, or
    /// another account (or none) signed in, keeps it: the account works without it, so nothing waits on this
    /// (TKL-1257). Returns false when a kept name wasn't written.
    @discardableResult
    public func save(
        currentAccount: @Sendable () async -> String?, with write: @Sendable (String) async throws -> Void
    ) async -> Bool {
        guard let name = value else { return true }
        guard let owner = account else {
            saved()
            return true
        }
        guard await currentAccount() == owner else { return false }
        do {
            try await write(name)
        } catch {
            return false
        }
        // A newer name kept while the write was in flight stays for the next save.
        if value == name, account == owner { saved() }
        return true
    }
}

/// TKL-1254: Apple returns a person's address with the first authorization only (and in its identity token's
/// `email` claim, when they shared one). It is kept here at sign-in, bound to the Apple account it came from (the
/// studio's reserved address for that Apple subject), then attached to the account's id once the sign-in finishes,
/// so a relaunch in between still attaches it. It is attached only to that same account: a failed lookup followed
/// by a different Apple ID, or a relaunch into another account, never shows one person's address under another's
/// account ([verify] finding 2). It stays on this iPhone: the account's own address in the pool is the reserved one,
/// which keeps the canonical-email rule (TKL-1239) and Apple deletion untouched.
public struct AppleAccountEmail: Sendable {
    public static let pendingKey = "AuthPendingAppleEmail"
    public static let pendingAccountKey = "AuthPendingAppleEmailAccount"
    public static let userKey = "AuthAppleEmailUserId"
    public static let emailKey = "AuthAppleEmail"
    private let store: KeyValueStore

    public init(store: KeyValueStore) { self.store = store }

    /// The studio pool's address for the Apple account with this subject: lowercase hex sha256 of the subject at
    /// `apple-signin.invalid` (studio-platform `infra/lambda/apple/provision.mjs`, `appleAddress`).
    public static func reservedAddress(appleSubject: String) -> String {
        let digest = SHA256.hash(data: Data(appleSubject.utf8))
        return digest.map { String(format: "%02x", $0) }.joined() + "@apple-signin.invalid"
    }

    /// The address from the sign-in in flight, not yet attached to an account.
    public var pending: String? { store.string(forKey: Self.pendingKey) }

    /// Starts this Apple sign-in's pending address: Apple's address for the reserved `account` it signs in to.
    /// Every Apple sign-in replaces what an earlier one left pending, so no address (or no account) leaves none.
    /// An address already attached to an account is left alone.
    public func keep(_ raw: String?, account: String?) {
        let account = account?.lowercased()
        guard let email = Self.cleaned(raw), let account, AccountDeletionPlan.needsApple(email: account) else {
            store.set(nil, forKey: Self.pendingKey)
            store.set(nil, forKey: Self.pendingAccountKey)
            return
        }
        store.set(email, forKey: Self.pendingKey)
        store.set(account, forKey: Self.pendingAccountKey)
    }

    /// Moves the pending address to `userId`'s account when that account is the one it was kept for
    /// (`accountEmail`, the account's own address). Another account drops it; an unknown address (a session restored
    /// before its address was cached) leaves it pending. Nothing pending leaves that account's address as it was.
    public func attach(to userId: String, accountEmail: String?) {
        guard let email = pending, let accountEmail, !accountEmail.isEmpty else { return }
        if accountEmail.lowercased() == store.string(forKey: Self.pendingAccountKey) {
            store.set(userId, forKey: Self.userKey)
            store.set(email, forKey: Self.emailKey)
        }
        store.set(nil, forKey: Self.pendingKey)
        store.set(nil, forKey: Self.pendingAccountKey)
    }

    public func email(for userId: String) -> String? {
        guard store.string(forKey: Self.userKey) == userId else { return nil }
        return store.string(forKey: Self.emailKey)
    }

    /// Signing out or deleting the account takes the address off this iPhone.
    public func forget() {
        store.set(nil, forKey: Self.pendingKey)
        store.set(nil, forKey: Self.pendingAccountKey)
        store.set(nil, forKey: Self.userKey)
        store.set(nil, forKey: Self.emailKey)
    }

    static func cleaned(_ raw: String?) -> String? {
        guard let email = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !email.isEmpty,
              email.contains("@"), !AccountDeletionPlan.needsApple(email: email) else { return nil }
        return email
    }
}

/// TKL-1254: the `email` claim of Apple's identity token. Apple puts it in every token (not only the first
/// authorization's credential) once the person shared an address, so a reinstall or a second iPhone still shows it.
/// The token was just issued to this app by Apple's own sheet and is verified by the studio; this only reads it.
public enum AppleIdentityToken {
    public static func email(_ token: String) -> String? {
        AppleAccountEmail.cleaned(claims(token)?["email"] as? String)
    }

    /// The `sub` claim: Apple's stable id for the person, which the studio's reserved address is derived from.
    public static func subject(_ token: String) -> String? {
        guard let sub = claims(token)?["sub"] as? String, !sub.isEmpty else { return nil }
        return sub
    }

    private static func claims(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var base64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

public enum AccountDeletionCopy {
    public static let button = "Delete Account"
    public static let title = "Delete your account?"
    public static let confirmation = """
        This deletes your account and everything synced to it: your children and their catechism progress, \
        your Lord's Day notes and cards, and your reading place. It also clears the copies on this iPhone. \
        Children shared with another parent are removed for them too. This can't be undone.
        """
    public static let confirmButton = "Delete Account"
}

/// What a sign-in needs from the identity service (TKL-1252). StudioKit's `AmplifyBackend`
/// conforms in the app, with Apple's credential as `AppleProof`; tests use a fake.
public protocol FreshSignInBackend: Sendable {
    associatedtype AppleProof: Sendable
    /// Whether a session is held on this device, read locally (no network). TKL-1257.
    func hasSession() async -> Bool
    /// Ends the local session; throws when the session is still there afterwards (TKL-1255).
    func signOut() async throws
    /// Whether `error` is a sign-in refused because a session is still held (Amplify's
    /// `invalidState`: "There is already a user in signedIn state").
    func refusesForLiveSession(_ error: Error) -> Bool
    func sendCode(to email: String) async throws
    func signInWithApple(_ proof: AppleProof) async throws
    func signInWithGoogle() async throws
}

/// No sign-in starts on top of a live session (TKL-1252). Amplify refuses a sign-in while it
/// still holds a user ("There is already a user in signedIn state"), which a sign-out still in
/// flight, a half-finished earlier attempt or a failed sign-out all leave behind.
///
/// The sign-out is a network round trip, so it runs only when it has something to clear
/// (TKL-1257): when a session is held, or when the sign-in is refused for one the local check
/// couldn't see, after which the sign-in is tried once more. From a guest, the sign-in is the
/// only call. If a sign-out throws, no sign-in starts: the error goes to the caller, which shows
/// the stale-session copy.
public enum FreshSignIn {
    public enum Request<AppleProof: Sendable>: Sendable {
        case emailCode(String)
        case apple(AppleProof)
        case google
    }

    public static func start<Backend: FreshSignInBackend>(
        _ request: Request<Backend.AppleProof>, on backend: Backend
    ) async throws {
        let hadSession = await backend.hasSession()
        if hadSession { try await backend.signOut() }
        do {
            try await signIn(request, on: backend)
        } catch where !hadSession && backend.refusesForLiveSession(error) {
            try await backend.signOut()
            try await signIn(request, on: backend)
        }
    }

    private static func signIn<Backend: FreshSignInBackend>(
        _ request: Request<Backend.AppleProof>, on backend: Backend
    ) async throws {
        switch request {
        case .emailCode(let email): try await backend.sendCode(to: email)
        case .apple(let proof): try await backend.signInWithApple(proof)
        case .google: try await backend.signInWithGoogle()
        }
    }
}

/// The session Amplify holds after a sign-in, read locally from the Keychain (`getCurrentUser`, no network).
public struct SignedInAccount: Equatable, Sendable {
    public let id: String
    public let username: String
    public init(id: String, username: String) {
        self.id = id
        self.username = username
    }
}

/// Sign in with Apple after Apple's sheet closes (TKL-1257): the studio's appleStart exchange
/// (through `FreshSignIn`, so a sign-out only when a session is held), then `confirm` (the UI
/// leaves its loading state), and only then the name write, in a task the caller doesn't wait on.
///
/// The confirmation makes no request of its own ([verify] finding 1): the user id comes from the
/// local session (`currentAccount`), and the account's address is the studio's reserved address
/// for Apple's subject (studio-platform `provision.mjs` creates every Apple account under it), so
/// no `fetchUserAttributes` (Cognito GetUser) runs before the UI confirms. Without a subject the
/// pool username stands in when it is an address. No local session → `confirm(nil)`.
///
/// Apple sends the name on the first authorization only, so it is kept (TKL-1245) for the account
/// just signed in to, until written to that account; a failed write leaves it for the next launch.
/// `confirm` runs on the caller's actor.
public enum AppleSignIn {
    @discardableResult
    public static func run<Backend: FreshSignInBackend>(
        _ proof: Backend.AppleProof,
        on backend: Backend,
        isolation: isolated (any Actor)? = #isolation,
        appleSubject: String?,
        name: String?,
        names: PendingAppleName,
        currentAccount: @escaping @Sendable () async -> SignedInAccount?,
        confirm: (AuthUser?) async -> Void,
        writeName: @escaping @Sendable (String) async throws -> Void
    ) async throws -> Task<Void, Never> {
        try await FreshSignIn.start(.apple(proof), on: backend)
        guard let account = await currentAccount() else {
            await confirm(nil)
            return Task {}
        }
        let email = appleSubject.map(AppleAccountEmail.reservedAddress(appleSubject:))
            ?? (account.username.contains("@") ? account.username : nil)
        names.keep(name, account: account.id)
        await confirm(AuthUser(id: account.id, email: email))
        return Task { await names.save(currentAccount: { await currentAccount()?.id }, with: writeName) }
    }
}
