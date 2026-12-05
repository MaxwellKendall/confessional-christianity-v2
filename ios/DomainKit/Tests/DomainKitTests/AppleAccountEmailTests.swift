import Foundation
import Testing
@testable import DomainKit

// TKL-1254: Apple's account lives under the studio pool's reserved `<sha256(sub)>@apple-signin.invalid`, which isn't an
// address to show anyone. Settings shows the address Apple returned instead (shared or Hide My Email), kept on this
// iPhone against the account's id, and "Apple ID" only when Apple returned none.
@Suite struct AppleAccountEmailTests {
    final class Memory: KeyValueStore, @unchecked Sendable {
        var values: [String: String] = [:]
        func string(forKey key: String) -> String? { values[key] }
        func set(_ value: String?, forKey key: String) { values[key] = value }
    }

    private let reserved = "3f9a0c@apple-signin.invalid"

    @Test(arguments: [
        ("anna@example.com", "anna@example.com"),
        ("x7k2p9q4mn@privaterelay.appleid.com", "x7k2p9q4mn@privaterelay.appleid.com"),
        (nil, "Apple ID"),
    ] as [(String?, String)])
    func settingsShowsTheAddressAppleReturned(appleEmail: String?, label: String) {
        let user = AuthUser(id: "sub-1", email: reserved, appleEmail: appleEmail)
        #expect(user.accountLabel == label)
    }

    @Test func anEmailAccountIgnoresAnyAppleAddress() {
        let user = AuthUser(id: "sub-1", email: "parent@example.com", appleEmail: "other@example.com")
        #expect(user.accountLabel == "parent@example.com")
        #expect(user.displayEmail == "parent@example.com")
    }

    @Test func anAccountRestoredWithoutItsOwnAddressShowsApplesOne() {
        #expect(AuthUser(id: "sub-1", email: nil, appleEmail: "anna@example.com").accountLabel == "anna@example.com")
    }

    @Test func theReservedAddressIsNeverShownAndStillMeansApple() {
        let user = AuthUser(id: "sub-1", email: reserved)
        #expect(user.displayEmail == nil)
        // Deletion and sync still see the account's own address (no regression for reserved-address accounts).
        #expect(user.email == reserved)
        #expect(AccountDeletionPlan.needsApple(email: AuthUser(id: "sub-1", email: reserved, appleEmail: "a@b.com").email))
    }

    @Test func keptAtSignInThenAttachedToTheAccount() {
        let store = Memory()
        let kept = AppleAccountEmail(store: store)
        kept.keep(" Anna@Example.com ")
        #expect(kept.pending == "anna@example.com")
        kept.attach(to: "sub-1")
        #expect(kept.pending == nil)
        #expect(kept.email(for: "sub-1") == "anna@example.com")
        #expect(kept.email(for: "sub-2") == nil)
    }

    @Test func survivesARelaunchBeforeItIsAttached() {
        let store = Memory()
        AppleAccountEmail(store: store).keep("x7k2p9q4mn@privaterelay.appleid.com")
        // Relaunch: a new instance over the same store finds it and attaches it to the restored account.
        let relaunched = AppleAccountEmail(store: store)
        #expect(relaunched.pending == "x7k2p9q4mn@privaterelay.appleid.com")
        relaunched.attach(to: "sub-1")
        #expect(AppleAccountEmail(store: store).email(for: "sub-1") == "x7k2p9q4mn@privaterelay.appleid.com")
    }

    @Test func aSignInWithoutAnAddressKeepsTheOneAlreadyAttached() {
        let store = Memory()
        let kept = AppleAccountEmail(store: store)
        kept.keep("anna@example.com")
        kept.attach(to: "sub-1")
        kept.keep(nil)
        kept.keep("")
        kept.keep(reserved)
        kept.attach(to: "sub-1")
        #expect(kept.email(for: "sub-1") == "anna@example.com")
    }

    @Test func forgetClearsBoth() {
        let store = Memory()
        let kept = AppleAccountEmail(store: store)
        kept.keep("anna@example.com")
        kept.attach(to: "sub-1")
        kept.keep("b@example.com")
        kept.forget()
        #expect(kept.pending == nil)
        #expect(kept.email(for: "sub-1") == nil)
    }

    private func token(_ claims: [String: Any]) -> String {
        let payload = try! JSONSerialization.data(withJSONObject: claims)
        let b64 = payload.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "eyJhbGciOiJSUzI1NiJ9.\(b64).c2ln"
    }

    @Test func readsTheEmailClaimFromApplesIdentityToken() {
        #expect(AppleIdentityToken.email(token(["sub": "001", "email": "Anna@Example.com"])) == "anna@example.com")
        #expect(AppleIdentityToken.email(token(["sub": "001", "email": "x7k2@privaterelay.appleid.com", "is_private_email": "true"]))
            == "x7k2@privaterelay.appleid.com")
        #expect(AppleIdentityToken.email(token(["sub": "001"])) == nil)
        #expect(AppleIdentityToken.email(token(["sub": "001", "email": ""])) == nil)
        #expect(AppleIdentityToken.email("not-a-jwt") == nil)
        #expect(AppleIdentityToken.email("a.%%%.c") == nil)
    }
}

// TKL-1254: signing in ends in a visible confirmation, not a loading state that just stops.
@Suite struct SignInConfirmationTests {
    private let apple = AuthUser(id: "sub-1", email: "3f9a@apple-signin.invalid", appleEmail: "anna@example.com")

    @Test(arguments: [
        AuthPhase.signingInWithProvider(.apple), .signingInWithProvider(.google),
        .verifying(email: "a@b.com", code: "123456"), .signingIn(email: "a@b.com"),
    ])
    func aFinishedSignInIsConfirmed(from: AuthPhase) {
        #expect(SignInConfirmation.user(from: from, to: .signedIn(apple)) == apple)
    }

    @Test(arguments: [AuthPhase.restoring, .signedIn(AuthUser(id: "sub-1", email: "a@b.com")), .guest])
    func aRestoredOrRefreshedSessionIsNotASignIn(from: AuthPhase) {
        #expect(SignInConfirmation.user(from: from, to: .signedIn(apple)) == nil)
    }

    @Test func notSignedInIsNeverConfirmed() {
        #expect(SignInConfirmation.user(from: .signingInWithProvider(.apple), to: .guest) == nil)
    }

    @Test(arguments: [
        (AuthUser(id: "1", email: "3f9a@apple-signin.invalid", appleEmail: "anna@example.com"), "Signed in as anna@example.com"),
        (AuthUser(id: "1", email: "3f9a@apple-signin.invalid"), "Signed in with Apple"),
        (AuthUser(id: "1", email: "parent@gmail.com"), "Signed in as parent@gmail.com"),
        (AuthUser(id: "1", email: nil), "Signed in"),
    ])
    func saysWhoIsSignedIn(user: AuthUser, line: String) {
        #expect(SignInConfirmation.message(for: user) == line)
    }
}
