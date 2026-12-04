import Foundation

/// TKL-1239: one Gmail mailbox, one studio account. Gmail ignores dots in the local part and everything after a "+",
/// so those fold to one address at gmail.com; every other domain keeps its local part as typed. Same rule as
/// packages/auth `canonicalEmail` and the pool's PreSignUp trigger (which refuses a non-canonical Gmail sign-up);
/// all are tested against testdata/canonical-email.json.
public enum StudioEmail {
    private static let gmail: Set<String> = ["gmail.com", "googlemail.com"]

    /// The address the studio pool knows this person by: trimmed, lowercased, and folded for Gmail.
    public static func canonical(_ raw: String) -> String {
        let email = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, gmail.contains(String(parts[1])) else { return email }
        let local = parts[0].split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)[0].replacingOccurrences(of: ".", with: "")
        return local.isEmpty ? email : "\(local)@gmail.com"
    }
}
