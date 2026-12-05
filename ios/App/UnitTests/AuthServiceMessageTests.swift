// Selective imports: DomainKit and Amplify both name a type `AuthError`.
import enum Amplify.AuthError
import AWSCognitoAuthPlugin
import enum DomainKit.AuthCopy
import enum DomainKit.AuthFailureKind
import StudioAuth
import XCTest
@testable import ConfessionalChristianity

/// TKL-1252: a real Amplify error is classified into the app's own words. Signing out and straight back in used to
/// put Amplify's `invalidState` text on the sign-in sheet.
@MainActor
final class AuthServiceMessageTests: XCTestCase {
    /// The error the reader saw on TestFlight build 24, word for word.
    private let alreadySignedIn = AuthError.invalidState(
        "There is already a user in signedIn state. SignOut the user first before calling signIn",
        "Call Amplify.Auth.signOut()",
        nil)

    func testInvalidStateIsAStaleSession() {
        XCTAssertEqual(AuthService.failureKind(alreadySignedIn), .staleSession)
    }

    func testInvalidStateShowsTheAppsOwnCopy() {
        let message = AuthService.message(for: alreadySignedIn)
        XCTAssertEqual(message, AuthCopy.message(for: .staleSession))
        XCTAssertEqual(message, "Couldn't finish signing in. Try again.")
        for leak in ["signedIn", "SignOut", "signIn", "Amplify"] {
            XCTAssertFalse(message.contains(leak), "leaks \(leak): \(message)")
        }
    }

    /// StudioKit's failed sign-out (TKL-1255) reads the same as a stale session.
    func testFailedSignOutShowsTheStaleSessionCopy() {
        XCTAssertEqual(AuthService.message(for: StudioAuthError.signOutFailed), AuthCopy.message(for: .staleSession))
    }

    func testCognitoCodeErrorsAreClassified() {
        let mismatch = AuthError.service("Invalid code", "", AWSCognitoAuthError.codeMismatch)
        let expired = AuthError.service("Expired", "", AWSCognitoAuthError.codeExpired)
        XCTAssertEqual(AuthService.failureKind(mismatch), .wrongCode)
        XCTAssertEqual(AuthService.failureKind(expired), .expiredCode)
    }

    /// Anything unanticipated is generic, never the SDK's description.
    func testAnUnknownErrorIsGeneric() {
        let unknown = AuthError.unknown("Some internal SDK failure", nil)
        XCTAssertEqual(AuthService.message(for: unknown), AuthCopy.message(for: .other))
    }
}
