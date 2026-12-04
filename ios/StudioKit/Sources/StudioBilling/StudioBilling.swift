import Combine
import Foundation
@_exported import StudioCore

/// One App Store transaction as StoreKit 2 signed it (`jwsRepresentation`), to register with StudioBilling.
public struct StoreTransaction: Equatable, Sendable {
    public let id: String
    public let productID: String
    public let jws: String
    public init(id: String, productID: String, jws: String) {
        self.id = id
        self.productID = productID
        self.jws = jws
    }
}

public enum PurchaseOutcome: Equatable, Sendable {
    case purchased(StoreTransaction)
    case cancelled
    /// Waiting on Ask to Buy or Strong Customer Authentication; `Transaction.updates` delivers it later.
    case pending
}

/// What StudioBilling needs from StoreKit. `StoreKitClient` is the real one.
public protocol AppStoreClient: Sendable {
    func purchase(productID: String, appAccountToken: UUID) async throws -> PurchaseOutcome
    func finish(_ transaction: StoreTransaction) async
    func currentEntitlements() async -> [StoreTransaction]
    /// `AppStore.sync()`: asks the App Store for this Apple ID's purchases (Restore Purchases).
    func sync() async throws
}

/// StudioBilling's endpoints (infra/lambda/billing/http.ts). `HTTPBillingAPI` is the real one.
public protocol BillingAPI: Sendable {
    func register(_ transaction: StoreTransaction, accessToken: String) async throws
    func checkout(plan: String, interval: String, accessToken: String) async throws -> URL
    func portal(accessToken: String) async throws -> URL?
}

public enum BillingFailure: Error, Equatable, LocalizedError {
    case signedOut
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .signedOut: "Sign in to buy or restore."
        case .server(let message): message
        }
    }
}

/// TKL-964: one product's purchases, for any studio app. The App Store purchase carries the studio user ID as
/// `appAccountToken` (so App Store Server Notifications find the user), is registered with StudioBilling before it is
/// finished (an unfinished transaction is offered again by StoreKit, so a failed registration is retried), and access
/// is read back from the token's `products` claim, the same place every server reads it.
@MainActor
public final class StudioBilling: ObservableObject {
    public enum Result: Equatable, Sendable {
        case purchased(plan: String?)
        case cancelled
        case pending
    }

    /// The product's slug in products.json (the app client's name).
    public let product: String
    /// The plan the token says this user has for `product`, nil without one.
    @Published public private(set) var plan: String?

    private let session: StudioSession
    private let store: AppStoreClient
    private let api: BillingAPI

    public init(product: String, session: StudioSession, store: AppStoreClient, api: BillingAPI) {
        self.product = product
        self.session = session
        self.store = store
        self.api = api
    }

    /// Fetches fresh tokens so `plan` is current (after a purchase, a restore or a web checkout).
    public func refresh() async {
        let token = try? await session.idToken(forceRefresh: true)
        plan = token.flatMap { ProductsClaim.read($0)[product] }
    }

    public func purchase(productID: String) async throws -> Result {
        guard let idToken = try await session.idToken(forceRefresh: false), let user = TokenClaims.userID(idToken) else {
            throw BillingFailure.signedOut
        }
        switch try await store.purchase(productID: productID, appAccountToken: user) {
        case .cancelled: return .cancelled
        case .pending: return .pending
        case .purchased(let transaction):
            try await register(transaction)
            await refresh()
            return .purchased(plan: plan)
        }
    }

    /// Restore Purchases: syncs with the App Store and registers every subscription this Apple ID has.
    public func restore() async throws {
        try await store.sync()
        for transaction in await store.currentEntitlements() {
            try await register(transaction)
        }
        await refresh()
    }

    /// Registers a transaction StoreKit delivered outside `purchase` (from `Transaction.updates`), then finishes it.
    public func handle(_ transaction: StoreTransaction) async throws {
        try await register(transaction)
        await refresh()
    }

    /// Stripe Checkout for the web (or an app that may link out).
    public func checkoutURL(plan: String, interval: String) async throws -> URL {
        try await api.checkout(plan: plan, interval: interval, accessToken: accessToken())
    }

    /// Stripe's Customer Portal, nil before the user has bought on the web.
    public func portalURL() async throws -> URL? {
        try await api.portal(accessToken: accessToken())
    }

    private func accessToken() async throws -> String {
        guard let token = try await session.accessToken() else { throw BillingFailure.signedOut }
        return token
    }

    private func register(_ transaction: StoreTransaction) async throws {
        try await api.register(transaction, accessToken: accessToken())
        await store.finish(transaction)
    }
}

/// StudioBilling over HTTPS (output BillingUrl of StudioBilling-<stage>).
public struct HTTPBillingAPI: BillingAPI {
    public let baseURL: URL
    private let urlSession: URLSession

    public init(baseURL: URL, urlSession: URLSession = .shared) {
        self.baseURL = baseURL
        self.urlSession = urlSession
    }

    func request(_ path: String, body: [String: String], accessToken: String) throws -> URLRequest {
        var request = URLRequest(url: baseURL.appendingPathComponent(String(path.drop(while: { $0 == "/" }))))
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private func send(_ path: String, _ body: [String: String], _ accessToken: String) async throws -> [String: Any] {
        let (data, response) = try await urlSession.data(for: request(path, body: body, accessToken: accessToken))
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw BillingFailure.server(json["error"] as? String ?? "Something went wrong. Try again.")
        }
        return json
    }

    public func register(_ transaction: StoreTransaction, accessToken: String) async throws {
        _ = try await send("/appstore/register", ["transaction": transaction.jws], accessToken)
    }

    public func checkout(plan: String, interval: String, accessToken: String) async throws -> URL {
        let json = try await send("/checkout", ["plan": plan, "interval": interval], accessToken)
        guard let url = (json["url"] as? String).flatMap(URL.init(string:)) else { throw BillingFailure.server("No checkout URL") }
        return url
    }

    public func portal(accessToken: String) async throws -> URL? {
        (try await send("/portal", [:], accessToken)["url"] as? String).flatMap(URL.init(string:))
    }
}
