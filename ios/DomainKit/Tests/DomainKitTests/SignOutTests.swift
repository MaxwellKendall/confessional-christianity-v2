import Foundation
import Testing
@testable import DomainKit

/// TKL-1258: what the sign-out confirmation says, and when.
@Suite struct GoogleSignOutPageTests {
    /// A Cognito ID token's payload, unsigned (only the claims are read).
    private func token(_ claims: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: claims)
        let payload = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "eyJhbGciOiJSUzI1NiJ9.\(payload).sig"
    }

    private var google: String {
        token(["sub": "u-1", "identities": [["providerName": "Google", "userId": "1093"]]])
    }

    @Test func aGoogleSessionFromBeforeThePrivateSignInOpensThePage() {
        #expect(GoogleSignOutPage.opens(idToken: google, userId: "u-1", privateSignInUserId: nil))
        #expect(GoogleSignOutPage.opens(idToken: google, userId: "u-1", privateSignInUserId: "someone-else"))
    }

    @Test func aPrivateGoogleSignInOpensNothing() {
        #expect(!GoogleSignOutPage.opens(idToken: google, userId: "u-1", privateSignInUserId: "u-1"))
    }

    /// Email-code and Apple sessions never had a hosted page to log out of. Apple's linked identity is
    /// `SignInWithApple`, not Google.
    @Test func emailAndAppleSessionsOpenNothing() {
        let email = token(["sub": "u-1", "email": "a@example.com"])
        let apple = token(["sub": "u-1", "identities": [["providerName": "SignInWithApple"]]])
        #expect(!GoogleSignOutPage.opens(idToken: email, userId: "u-1", privateSignInUserId: nil))
        #expect(!GoogleSignOutPage.opens(idToken: apple, userId: "u-1", privateSignInUserId: nil))
    }

    @Test func noTokenOrAnUnreadableOneOpensNothing() {
        #expect(!GoogleSignOutPage.opens(idToken: nil, userId: "u-1", privateSignInUserId: nil))
        #expect(!GoogleSignOutPage.opens(idToken: "not-a-jwt", userId: "u-1", privateSignInUserId: nil))
    }
}

@Suite struct SignOutCopyTests {
    /// The notice says a page opens, why, and that iOS's "sign in" wording on it only signs out.
    @Test func theGoogleNoticeExplainsThePage() {
        let notice = SignOutCopy.googlePageNotice
        #expect(notice.contains("Google"))
        #expect(notice.contains("sign in"))
        #expect(notice.contains("signs you out"))
    }

    @Test func theFailureSaysYouAreStillSignedIn() {
        #expect(SignOutCopy.failed.contains("still signed in"))
    }
}
