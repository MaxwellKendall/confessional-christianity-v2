import Testing
@testable import DomainKit

/// TKL-1252: a sign-in failure is shown in the app's own words. Before this, an Amplify
/// `AuthError` fell through to `errorDescription`, so signing out and straight back in put
/// "There is already a user in signedIn state. SignOut the user first before calling signIn"
/// on the sign-in sheet in red.
@Suite struct AuthCopyTests {
    @Test func wrongCodeAsksForTheCodeAgain() {
        #expect(AuthCopy.message(for: .wrongCode) == "That code isn't right. Check the email and try again.")
    }

    @Test func expiredCodeAsksForANewOne() {
        #expect(AuthCopy.message(for: .expiredCode) == "That code has expired. Send a new one.")
    }

    @Test func staleSessionReadsAsTryAgain() {
        #expect(AuthCopy.message(for: .staleSession) == "Couldn't finish signing in. Try again.")
    }

    @Test func otherIsGeneric() {
        #expect(AuthCopy.message(for: .other) == "Something went wrong. Try again.")
    }

    /// The bug itself: the SDK's own words must never reach a reader, whatever the kind.
    @Test(arguments: [AuthFailureKind.wrongCode, .expiredCode, .staleSession, .other])
    func noMessageCarriesDeveloperText(kind: AuthFailureKind) {
        let message = AuthCopy.message(for: kind)
        for leak in ["signedIn", "SignOut", "signIn", "Amplify", "Cognito", "AuthError", "nil"] {
            #expect(!message.contains(leak), "\(kind) copy leaks \"\(leak)\": \(message)")
        }
    }

    /// Every kind says something, as a finished sentence.
    @Test(arguments: [AuthFailureKind.wrongCode, .expiredCode, .staleSession, .other])
    func everyKindReadsAsASentence(kind: AuthFailureKind) {
        let message = AuthCopy.message(for: kind)
        #expect(!message.isEmpty)
        #expect(message.hasSuffix("."))
        #expect(message.first?.isUppercase == true)
    }
}
