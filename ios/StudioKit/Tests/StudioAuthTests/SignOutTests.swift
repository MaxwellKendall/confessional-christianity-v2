import Amplify
import AWSCognitoAuthPlugin
import XCTest
@testable import StudioAuth

/// TKL-1255: a sign-out that leaves Amplify holding the user (`AWSCognitoSignOutResult.failed`) must not look like
/// one that worked, or the next sign-in is refused with "There is already a user in signedIn state".
private let partial = AWSCognitoSignOutResult.partial(revokeTokenError: nil, globalSignOutError: nil, hostedUIError: nil)
private let failed = AWSCognitoSignOutResult.failed(.service("Keychain unavailable", "", nil))

@MainActor
final class SignOutOutcomeTests: XCTestCase {
    /// A signed-in StudioAuth over the real AmplifyBackend and a simulated Amplify.
    private func signedIn() async throws -> (StudioAuth, SimulatedPool) {
        let pool = SimulatedPool()
        pool.users["reader@example.com"] = .confirmed
        let auth = StudioAuth(backend: AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)))
        try await auth.sendCode(to: "reader@example.com")
        try await auth.confirm(code: XCTUnwrap(pool.pendingOTP["reader@example.com"]))
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
        pool.events = []
        return (auth, pool)
    }

    func testCompleteSignOutEndsSignedOut() async throws {
        let (auth, pool) = try await signedIn()
        pool.signOutResults = [.complete]
        try await auth.signOut()
        XCTAssertEqual(auth.state, .signedOut)
        XCTAssertEqual(pool.events, ["signOut"])
    }

    func testPartialSignOutEndsSignedOut() async throws {
        // Offline: the token revoke or global sign-out failed, but the local session is gone.
        let (auth, pool) = try await signedIn()
        pool.signOutResults = [partial]
        try await auth.signOut()
        XCTAssertEqual(auth.state, .signedOut)
        XCTAssertEqual(pool.events, ["signOut"])
    }

    func testFailedSignOutIsRetriedOnce() async throws {
        let (auth, pool) = try await signedIn()
        pool.signOutResults = [failed, .complete]
        try await auth.signOut()
        XCTAssertEqual(auth.state, .signedOut)
        XCTAssertEqual(pool.events, ["signOut", "signOut"])
    }

    func testFailedSignOutKeepsTheSessionAndSaysSo() async throws {
        let (auth, pool) = try await signedIn()
        pool.signOutResults = [failed, failed]
        do { try await auth.signOut(); XCTFail("a failed sign-out was reported as done") }
        catch let error as StudioAuthError { XCTAssertEqual(error, .signOutFailed) }
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
    }

    func testNoSignInIsAttemptedAgainstALiveSession() async throws {
        let (auth, pool) = try await signedIn()
        pool.signOutResults = [failed, failed, failed, failed]
        try? await auth.signOut()
        pool.events = []

        do { try await auth.sendCode(to: "reader@example.com"); XCTFail("sign-in started over a live session") }
        catch let error as StudioAuthError { XCTAssertEqual(error, .signOutFailed) }
        XCTAssertEqual(pool.events, ["signOut", "signOut"], "only sign-out attempts, no signUp/signIn")
        XCTAssertEqual(auth.state, .signedIn(products: ["confessional": "plus"]))
    }

    func testSignInClearsALeftoverSessionFirst() async throws {
        let (auth, pool) = try await signedIn()
        pool.signOutResults = [failed, failed]  // this sign-out fails; the next one (before sign-in) works
        try? await auth.signOut()
        pool.events = []

        try await auth.sendCode(to: "reader@example.com")
        XCTAssertEqual(pool.events, ["signOut", "signUp:reader@example.com", "signIn:reader@example.com"])
        XCTAssertEqual(auth.state, .awaitingCode(email: "reader@example.com"))
    }

    func testAmplifyBackendThrowsOnlyWhenTheSessionStays() async throws {
        for (results, throwsError) in [([AWSCognitoSignOutResult.complete], false), ([partial], false),
                                       ([failed, failed], true)] {
            let pool = SimulatedPool()
            pool.signOutResults = results
            let backend = AmplifyBackend(client: SimulatedAmplifyClient(pool: pool))
            do {
                try await backend.signOut()
                XCTAssertFalse(throwsError, "\(results)")
            } catch let error as StudioAuthError {
                XCTAssertTrue(throwsError, "\(results)")
                XCTAssertEqual(error, .signOutFailed)
            }
        }
    }
}
