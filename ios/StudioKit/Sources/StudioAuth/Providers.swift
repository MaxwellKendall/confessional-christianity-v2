import CryptoKit
import Foundation

/// TKL-963: the studio endpoints beside the pool, from `outputs/<product>/studio_auth.<stage>.json` (`npm run outputs`).
public struct StudioEndpoints: Decodable, Equatable, Sendable {
    public let product: String
    /// appleStart (infra/lambda/apple/start.mjs): POST `{identityToken, nonce, authorizationCode}` → `{username}`.
    public let appleStartUrl: URL?
    /// Account deletion (infra/lambda/delete-account): POST with `Authorization: Bearer <access token>` → `{deleted}`.
    public let deleteAccountUrl: URL?

    public init(product: String, appleStartUrl: URL?, deleteAccountUrl: URL?) {
        self.product = product
        self.appleStartUrl = appleStartUrl
        self.deleteAccountUrl = deleteAccountUrl
    }

    public static func load(_ data: Data) throws -> StudioEndpoints {
        try JSONDecoder().decode(StudioEndpoints.self, from: data)
    }
}

/// What Sign in with Apple returned. `nonce` is the raw nonce; Apple was asked with `AppleNonce.sha256(nonce)`.
/// TKL-965: a fresh Sign in with Apple taken just before deleting an Apple user, so the deletion endpoint can revoke
/// Apple's tokens first (App Store 5.1.1(v)). `bundleId` is the app's, which Apple issued the code to.
public struct AppleDeletionProof: Equatable, Sendable {
    public let authorizationCode: String
    public let bundleId: String

    public init(authorizationCode: String, bundleId: String) {
        self.authorizationCode = authorizationCode
        self.bundleId = bundleId
    }
}

public struct AppleCredential: Equatable, Sendable {
    public let identityToken: String
    public let nonce: String
    /// Lets the server keep Apple's refresh token, so deleting the account can revoke it.
    public let authorizationCode: String?

    public init(identityToken: String, nonce: String, authorizationCode: String?) {
        self.identityToken = identityToken
        self.nonce = nonce
        self.authorizationCode = authorizationCode
    }
}

/// The nonce pair for an Apple request: send `sha256(raw)` to Apple, `raw` to the studio (it checks the token's claim).
public enum AppleNonce {
    public static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }

    public static func sha256(_ raw: String) -> String {
        SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// What deletion removed: only this app's access (another studio app still uses the account) or the whole account.
public enum DeletionResult: String, Decodable, Equatable, Sendable {
    case product
    case user
}

/// The HTTP the endpoints need: one request, its body and status code.
public protocol HTTPClient: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, Int)
}

public struct URLSessionHTTP: HTTPClient {
    private let session: URLSession
    public init(session: URLSession = .shared) { self.session = session }
    public func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

extension HTTPClient {
    /// POSTs JSON. A non-2xx answer becomes `.server(<its error>)`, or `unauthorized` for a 401 when given.
    func postJSON(_ url: URL, body: [String: String]?, bearer: String? = nil, unauthorized: StudioAuthError? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) }
        let (data, status) = try await send(request)
        if (200..<300).contains(status) { return data }
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let message = json?["error"] as? String
        if status == 401, let unauthorized { throw unauthorized }
        if json?["code"] as? String == "apple_reauth_required" { throw StudioAuthError.appleReauthRequired }
        throw StudioAuthError.server(message ?? "The server answered \(status). Try again.")
    }
}
