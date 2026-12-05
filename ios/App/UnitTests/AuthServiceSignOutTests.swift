import DomainKit
import StudioAuth
import XCTest
@testable import ConfessionalChristianity

/// TKL-1258 (the TKL-1252 guarantee, on the app's own path): the app reports a sign-out only when the session is
/// really gone. A sign-out StudioKit couldn't finish (`signOutFailed`: Amplify still holds the account, as when
/// Google's logout page is cancelled twice) keeps the app signed in, keeps this iPhone's synced data, and says so.
@MainActor
final class AuthServiceSignOutTests: XCTestCase {
    private let user = DomainKit.AuthUser(id: "u-1", email: "parent@example.com")

    func testAFailedSignOutStaysSignedInAndKeepsLocalData() async {
        let auth = AuthService(testingSignedInAs: user, signOut: { throw StudioAuthError.signOutFailed })
        var cleared = 0
        let signedOut = await auth.signOut(clearingLocalData: { cleared += 1 })
        XCTAssertFalse(signedOut)
        XCTAssertEqual(auth.phase, .signedIn(user))
        XCTAssertEqual(cleared, 0, "local data cleared while the account is still signed in")
        XCTAssertEqual(auth.signOutError, SignOutCopy.failed)
    }

    func testASignOutThatClearedTheSessionBecomesAGuest() async {
        let auth = AuthService(testingSignedInAs: user, signOut: {})
        var cleared = 0
        let signedOut = await auth.signOut(clearingLocalData: { cleared += 1 })
        XCTAssertTrue(signedOut)
        XCTAssertEqual(auth.phase, .guest)
        XCTAssertEqual(cleared, 1)
        XCTAssertNil(auth.signOutError)
    }

    /// Retry after a failure: the error goes once the sign-out lands.
    func testRetryAfterAFailureClearsTheError() async {
        let attempts = Attempts()
        let auth = AuthService(testingSignedInAs: user, signOut: {
            if await attempts.next() == 1 { throw StudioAuthError.signOutFailed }
        })
        _ = await auth.signOut(clearingLocalData: {})
        XCTAssertNotNil(auth.signOutError)
        let signedOut = await auth.signOut(clearingLocalData: {})
        XCTAssertTrue(signedOut)
        XCTAssertNil(auth.signOutError)
        XCTAssertEqual(auth.phase, .guest)
    }
}

private actor Attempts {
    private var count = 0
    func next() -> Int { count += 1; return count }
}
