import Foundation
import StudioCore
import XCTest
@testable import StudioAuth

/// TKL-1239: one Gmail mailbox, one account. Vectors shared with packages/auth and the pool's PreSignUp trigger.
final class CanonicalEmailTests: XCTestCase {
    struct Vectors: Decodable {
        let canonical: [[String]]
        let sameIdentity: [[String]]
        let differentIdentities: [[String]]
    }

    static func vectors() throws -> Vectors {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("testdata/canonical-email.json")
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    func testSharedVectors() throws {
        let v = try Self.vectors()
        XCTAssertFalse(v.canonical.isEmpty)
        for pair in v.canonical { XCTAssertEqual(StudioEmail.canonical(pair[0]), pair[1], pair[0]) }
        for group in v.sameIdentity { XCTAssertEqual(Set(group.map(StudioEmail.canonical)).count, 1, "\(group)") }
        for group in v.differentIdentities { XCTAssertEqual(Set(group.map(StudioEmail.canonical)).count, group.count, "\(group)") }
    }
}

@MainActor
final class CanonicalSignInTests: XCTestCase {
    func testStudioAuthSendsTheCanonicalGmailAddress() async throws {
        let backend = FakeBackend()
        let auth = StudioAuth(backend: backend)
        try await auth.sendCode(to: " Maxwell.N.Kendall+notes@googlemail.com ")
        XCTAssertEqual(backend.sent, ["maxwellnkendall@gmail.com"])
        XCTAssertEqual(auth.state, .awaitingCode(email: "maxwellnkendall@gmail.com"))
    }

    func testBothGmailFormsReachTheSamePoolUser() async throws {
        let pool = SimulatedPool()
        let auth = StudioAuth(backend: AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)))
        try await auth.sendCode(to: "maxwell.n.kendall@gmail.com")
        guard case .unconfirmed(let code) = pool.users["maxwellnkendall@gmail.com"] else { return XCTFail("expected the canonical user") }
        _ = try await auth.confirm(code: code)
        try await auth.signOut()

        try await auth.sendCode(to: "maxwellnkendall@gmail.com")
        XCTAssertEqual(Array(pool.users.keys), ["maxwellnkendall@gmail.com"])
        XCTAssertTrue(pool.events.contains("signIn:maxwellnkendall@gmail.com"), "\(pool.events)")
    }

    func testAmplifyBackendCanonicalizesWhenCalledDirectly() async throws {
        let pool = SimulatedPool()
        try await AmplifyBackend(client: SimulatedAmplifyClient(pool: pool)).sendCode(to: "Max.Well@GMAIL.com")
        XCTAssertEqual(Array(pool.users.keys), ["maxwell@gmail.com"])
    }

    func testOtherDomainsKeepTheirDots() async throws {
        let backend = FakeBackend()
        try await StudioAuth(backend: backend).sendCode(to: "First.Last@Outlook.com")
        XCTAssertEqual(backend.sent, ["first.last@outlook.com"])
    }
}
