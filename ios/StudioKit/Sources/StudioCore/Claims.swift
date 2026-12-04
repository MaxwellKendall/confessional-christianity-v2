import Foundation

/// Reads claims from a studio token's payload (the token is verified by Cognito/the server, not here).
public enum TokenClaims {
    public static func payload(_ jwt: String) -> [String: Any] {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return [:] }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
        guard let data = Data(base64Encoded: b64),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return payload
    }

    /// The studio user ID (Cognito `sub`, a UUID): StoreKit's appAccountToken.
    public static func userID(_ jwt: String) -> UUID? {
        (payload(jwt)["sub"] as? String).flatMap(UUID.init(uuidString:))
    }
}

/// Reads `products: {slug: plan}` from an ID token's payload.
public enum ProductsClaim {
    public static func read(_ jwt: String) -> [String: String] {
        guard let products = TokenClaims.payload(jwt)["products"] as? [String: Any] else { return [:] }
        return products.compactMapValues { $0 as? String }
    }
}

/// TKL-964: what StudioBilling needs from the signed-in session. `AmplifyBackend` (StudioAuth) is the real one.
public protocol StudioSession: Sendable {
    /// The current ID token, nil when signed out. `forceRefresh` fetches fresh tokens (new `products` claims).
    func idToken(forceRefresh: Bool) async throws -> String?
    /// The current access token (sent as Bearer to StudioBilling), nil when signed out.
    func accessToken() async throws -> String?
}
