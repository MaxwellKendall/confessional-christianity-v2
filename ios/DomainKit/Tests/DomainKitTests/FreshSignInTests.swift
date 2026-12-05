import Testing
@testable import DomainKit

/// TKL-1252: no sign-in starts on top of a live session: a session an earlier sign-in or a
/// late sign-out left behind is signed out first, and one that won't clear stops the sign-in.
/// TKL-1257: that sign-out is a network round trip, so it runs only when there is a session
/// to clear (or when the sign-in is refused for one the local check couldn't see).

/// Behaves like Amplify: a sign-in while a user is signed in is refused, and sign-out
/// clears the user unless `signOutLeavesSession` (Amplify's `.failed`, which StudioKit
/// turns into a throw, TKL-1255). `hiddenSession` is a session the local check misses.
private final class FakeAmplify: FreshSignInBackend, @unchecked Sendable {
    struct AlreadySignedIn: Error {}
    struct SignOutFailed: Error {}
    struct Offline: Error {}

    var events: [String] = []
    var signedIn = false
    var hiddenSession = false
    var signOutLeavesSession = false
    var signInFailsOffline = false

    func hasSession() async -> Bool {
        events.append("hasSession")
        return signedIn
    }

    func signOut() async throws {
        events.append("signOut")
        if signOutLeavesSession { throw SignOutFailed() }
        signedIn = false
        hiddenSession = false
    }

    func refusesForLiveSession(_ error: Error) -> Bool { error is AlreadySignedIn }

    private func signIn(_ event: String, staysSignedIn: Bool) throws {
        events.append(event)
        if signedIn || hiddenSession { throw AlreadySignedIn() }
        if signInFailsOffline { throw Offline() }
        if staysSignedIn { signedIn = true }
    }

    func sendCode(to email: String) async throws { try signIn("sendCode:\(email)", staysSignedIn: false) }
    func signInWithApple(_ proof: String) async throws { try signIn("apple:\(proof)", staysSignedIn: true) }
    func signInWithGoogle() async throws { try signIn("google", staysSignedIn: true) }

    /// The calls that go over the network (`hasSession` reads the Keychain).
    var networkCalls: [String] { events.filter { $0 != "hasSession" } }
}

private let requests: [FreshSignIn.Request<String>] = [.emailCode("a@b.co"), .apple("token"), .google]

@Suite struct FreshSignInTests {
    /// TKL-1257: from a signed-out start (a guest, the common case) the sign-in is the only call.
    @Test(arguments: requests)
    func aSignedOutStartIssuesNoSignOut(request: FreshSignIn.Request<String>) async throws {
        let backend = FakeAmplify()
        try await FreshSignIn.start(request, on: backend)
        #expect(backend.networkCalls == [FreshSignInTests.event(for: request)])
    }

    /// The TKL-1252 bug: a session still held (sign-out not landed, or an earlier sign-in) used
    /// to refuse the sign-in with "There is already a user in signedIn state". It is signed out first.
    @Test(arguments: requests)
    func aLeftoverSessionIsSignedOutFirst(request: FreshSignIn.Request<String>) async throws {
        let backend = FakeAmplify()
        backend.signedIn = true
        try await FreshSignIn.start(request, on: backend)
        #expect(backend.networkCalls == ["signOut", FreshSignInTests.event(for: request)])
    }

    /// A session the local check can't see (a half-finished sign-in) still never refuses the
    /// sign-in: the refusal signs out and tries once more.
    @Test(arguments: requests)
    func aSessionTheCheckMissedSignsOutAndRetriesOnce(request: FreshSignIn.Request<String>) async throws {
        let backend = FakeAmplify()
        backend.hiddenSession = true
        try await FreshSignIn.start(request, on: backend)
        let event = FreshSignInTests.event(for: request)
        #expect(backend.networkCalls == [event, "signOut", event])
    }

    /// Any other failure (offline) is the caller's: no sign-out, no retry.
    @Test(arguments: requests)
    func anOrdinaryFailureIsNotRetried(request: FreshSignIn.Request<String>) async {
        let backend = FakeAmplify()
        backend.signInFailsOffline = true
        await #expect(throws: FakeAmplify.Offline.self) {
            try await FreshSignIn.start(request, on: backend)
        }
        #expect(backend.networkCalls == [FreshSignInTests.event(for: request)])
    }

    /// Sign in, sign out, sign straight back in with no delay between them.
    @Test(arguments: requests)
    func signOutThenImmediatelySignInSucceeds(request: FreshSignIn.Request<String>) async throws {
        let backend = FakeAmplify()
        try await FreshSignIn.start(.apple("first"), on: backend)
        try await backend.signOut()
        try await FreshSignIn.start(request, on: backend)
        #expect(backend.networkCalls.suffix(2) == ["signOut", FreshSignInTests.event(for: request)])
    }

    /// A sign-out that leaves the session (Amplify's `.failed`) stops the sign-in: no
    /// sign-in call starts on top of a live session, and the caller gets the error.
    @Test(arguments: requests)
    func aFailedSignOutStartsNoSignIn(request: FreshSignIn.Request<String>) async {
        let backend = FakeAmplify()
        backend.signedIn = true
        backend.signOutLeavesSession = true
        await #expect(throws: FakeAmplify.SignOutFailed.self) {
            try await FreshSignIn.start(request, on: backend)
        }
        #expect(backend.networkCalls == ["signOut"])
    }

    /// The same when the retry's sign-out fails: the sign-in is not tried again.
    @Test(arguments: requests)
    func aFailedRetrySignOutStartsNoSecondSignIn(request: FreshSignIn.Request<String>) async {
        let backend = FakeAmplify()
        backend.hiddenSession = true
        backend.signOutLeavesSession = true
        await #expect(throws: FakeAmplify.SignOutFailed.self) {
            try await FreshSignIn.start(request, on: backend)
        }
        #expect(backend.networkCalls == [FreshSignInTests.event(for: request), "signOut"])
    }

    static func event(for request: FreshSignIn.Request<String>) -> String {
        switch request {
        case .emailCode(let email): "sendCode:\(email)"
        case .apple(let proof): "apple:\(proof)"
        case .google: "google"
        }
    }
}
