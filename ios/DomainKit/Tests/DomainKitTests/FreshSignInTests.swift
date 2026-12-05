import Testing
@testable import DomainKit

/// TKL-1252: every sign-in method signs out first, so a session an earlier sign-in or a
/// late sign-out left behind can't refuse it, and a session that won't clear stops the
/// sign-in rather than starting one on top of it.

/// Behaves like Amplify: a sign-in while a user is signed in is refused, and sign-out
/// clears the user unless `signOutLeavesSession` (Amplify's `.failed`, which StudioKit
/// turns into a throw, TKL-1255).
private final class FakeAmplify: FreshSignInBackend, @unchecked Sendable {
    struct AlreadySignedIn: Error {}
    struct SignOutFailed: Error {}

    var events: [String] = []
    var signedIn = false
    var signOutLeavesSession = false

    func signOut() async throws {
        events.append("signOut")
        if signOutLeavesSession { throw SignOutFailed() }
        signedIn = false
    }

    func sendCode(to email: String) async throws {
        events.append("sendCode:\(email)")
        if signedIn { throw AlreadySignedIn() }
    }

    func signInWithApple(_ proof: String) async throws {
        events.append("apple:\(proof)")
        if signedIn { throw AlreadySignedIn() }
        signedIn = true
    }

    func signInWithGoogle() async throws {
        events.append("google")
        if signedIn { throw AlreadySignedIn() }
        signedIn = true
    }
}

private let requests: [FreshSignIn.Request<String>] = [.emailCode("a@b.co"), .apple("token"), .google]

@Suite struct FreshSignInTests {
    @Test(arguments: requests)
    func signOutPrecedesTheSignIn(request: FreshSignIn.Request<String>) async throws {
        let backend = FakeAmplify()
        try await FreshSignIn.start(request, on: backend)
        #expect(backend.events.count == 2)
        #expect(backend.events.first == "signOut")
        #expect(backend.events.last == FreshSignInTests.event(for: request))
    }

    /// The bug: a session still held (sign-out not landed, or an earlier sign-in) used to
    /// refuse the sign-in with "There is already a user in signedIn state".
    @Test(arguments: requests)
    func aLeftoverSessionDoesNotRefuseTheSignIn(request: FreshSignIn.Request<String>) async throws {
        let backend = FakeAmplify()
        backend.signedIn = true
        try await FreshSignIn.start(request, on: backend)
        #expect(backend.events == ["signOut", FreshSignInTests.event(for: request)])
    }

    /// Sign in, sign out, sign straight back in with no delay between them.
    @Test(arguments: requests)
    func signOutThenImmediatelySignInSucceeds(request: FreshSignIn.Request<String>) async throws {
        let backend = FakeAmplify()
        try await FreshSignIn.start(.apple("first"), on: backend)
        try await backend.signOut()
        try await FreshSignIn.start(request, on: backend)
        #expect(backend.events.suffix(2) == ["signOut", FreshSignInTests.event(for: request)])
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
        #expect(backend.events == ["signOut"])
    }

    static func event(for request: FreshSignIn.Request<String>) -> String {
        switch request {
        case .emailCode(let email): "sendCode:\(email)"
        case .apple(let proof): "apple:\(proof)"
        case .google: "google"
        }
    }
}
