import Foundation
import Testing
@testable import DomainKit

/// TKL-1239: one Gmail mailbox, one account. Vectors: the repo's test/fixtures/canonical-email.json (copied from
/// studio-platform testdata/canonical-email.json), shared with the web form's test.
@Suite struct CanonicalEmailTests {
    struct Vectors: Decodable {
        let canonical: [[String]]
        let sameIdentity: [[String]]
        let differentIdentities: [[String]]
    }

    static func vectors() throws -> Vectors {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url.appendingPathComponent("test/fixtures/canonical-email.json")))
    }

    @Test func sharedVectors() throws {
        let v = try Self.vectors()
        #expect(!v.canonical.isEmpty)
        for pair in v.canonical { #expect(EmailAddress.normalized(pair[0]) == pair[1], "\(pair[0])") }
        for group in v.sameIdentity { #expect(Set(group.compactMap(EmailAddress.normalized)).count == 1) }
        for group in v.differentIdentities { #expect(Set(group.compactMap(EmailAddress.normalized)).count == group.count) }
    }

    @Test func signInFormUsesTheCanonicalGmailAddress() {
        #expect(EmailAddress.normalized(" Maxwell.N.Kendall+notes@googlemail.com ") == "maxwellnkendall@gmail.com")
        #expect(EmailAddress.normalized("first.last@outlook.com") == "first.last@outlook.com")
    }
}
