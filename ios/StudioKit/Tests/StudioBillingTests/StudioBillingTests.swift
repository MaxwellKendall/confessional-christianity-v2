import XCTest
@testable import StudioBilling

// TKL-964: StoreKit 2 purchase with appAccountToken = studio user ID, registration with StudioBilling before the
// transaction is finished, restore, and access read from the token's products claim.

private func jwt(_ payload: [String: Any]) -> String {
    let body = try! JSONSerialization.data(withJSONObject: payload).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    return "e30.\(body).sig"
}

private let sam = UUID(uuidString: "6F1C2A3B-4D5E-4F60-8A7B-9C0D1E2F3A4B")!

private final class FakeSession: StudioSession, @unchecked Sendable {
    var products: [String: String] = [:]
    var signedIn = true
    var refreshes = 0
    func idToken(forceRefresh: Bool) async throws -> String? {
        if forceRefresh { refreshes += 1 }
        return signedIn ? jwt(["sub": sam.uuidString.lowercased(), "products": products]) : nil
    }
    func accessToken() async throws -> String? { signedIn ? "access-1" : nil }
}

private final class FakeStore: AppStoreClient, @unchecked Sendable {
    var outcome: PurchaseOutcome = .cancelled
    var tokens: [UUID] = []
    var finished: [String] = []
    var entitlements: [StoreTransaction] = []
    var synced = 0
    func purchase(productID: String, appAccountToken: UUID) async throws -> PurchaseOutcome {
        tokens.append(appAccountToken)
        return outcome
    }
    func finish(_ transaction: StoreTransaction) async { finished.append(transaction.id) }
    func currentEntitlements() async -> [StoreTransaction] { entitlements }
    func sync() async throws { synced += 1 }
}

private final class FakeAPI: BillingAPI, @unchecked Sendable {
    var registered: [(StoreTransaction, String)] = []
    var fail = false
    var onRegister: (() -> Void)?
    func register(_ transaction: StoreTransaction, accessToken: String) async throws {
        if fail { throw BillingFailure.server("down") }
        registered.append((transaction, accessToken))
        onRegister?()
    }
    func checkout(plan: String, interval: String, accessToken: String) async throws -> URL { URL(string: "https://checkout.test/\(plan)-\(interval)")! }
    func portal(accessToken: String) async throws -> URL? { nil }
}

@MainActor
final class StudioBillingTests: XCTestCase {
    private var session: FakeSession!
    private var store: FakeStore!
    private var api: FakeAPI!
    private var billing: StudioBilling!
    private let txn = StoreTransaction(id: "2000", productID: "com.confessionalchristianity.app.plus.monthly", jws: "jws-1")

    override func setUp() async throws {
        session = FakeSession()
        store = FakeStore()
        api = FakeAPI()
        billing = StudioBilling(product: "confessional", session: session, store: store, api: api)
    }

    func testAccessComesFromTheTokensProductsClaim() async {
        session.products = ["confessional": "plus", "remix": "pro"]
        await billing.refresh()
        XCTAssertEqual(billing.plan, "plus")
        session.products = ["remix": "pro"]
        await billing.refresh()
        XCTAssertNil(billing.plan)
    }

    func testPurchaseSetsAppAccountTokenRegistersThenFinishesAndRefreshes() async throws {
        store.outcome = .purchased(txn)
        api.onRegister = { [session] in session!.products = ["confessional": "plus"] }
        let result = try await billing.purchase(productID: txn.productID)
        XCTAssertEqual(result, .purchased(plan: "plus"))
        XCTAssertEqual(store.tokens, [sam])
        XCTAssertEqual(api.registered.map(\.0), [txn])
        XCTAssertEqual(api.registered.map(\.1), ["access-1"])
        XCTAssertEqual(store.finished, ["2000"])
        XCTAssertGreaterThan(session.refreshes, 0)
        XCTAssertEqual(billing.plan, "plus")
    }

    func testCancelledAndPendingPurchasesRegisterNothing() async throws {
        store.outcome = .cancelled
        let cancelled = try await billing.purchase(productID: txn.productID)
        XCTAssertEqual(cancelled, .cancelled)
        store.outcome = .pending
        let pending = try await billing.purchase(productID: txn.productID)
        XCTAssertEqual(pending, .pending)
        XCTAssertTrue(api.registered.isEmpty)
    }

    func testAFailedRegistrationLeavesTheTransactionUnfinishedForTheNextTry() async {
        store.outcome = .purchased(txn)
        api.fail = true
        do {
            _ = try await billing.purchase(productID: txn.productID)
            XCTFail("expected a failure")
        } catch {}
        XCTAssertTrue(store.finished.isEmpty)
    }

    func testPurchasingNeedsASignedInStudioUser() async {
        session.signedIn = false
        do {
            _ = try await billing.purchase(productID: txn.productID)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error as? BillingFailure, .signedOut)
        }
        XCTAssertTrue(store.tokens.isEmpty)
    }

    func testRestoreSyncsAndRegistersEveryCurrentEntitlement() async throws {
        let other = StoreTransaction(id: "3000", productID: "com.confessionalchristianity.app.plus.yearly", jws: "jws-2")
        store.entitlements = [txn, other]
        try await billing.restore()
        XCTAssertEqual(store.synced, 1)
        XCTAssertEqual(api.registered.map(\.0.id), ["2000", "3000"])
    }

    func testCheckoutURLForTheWeb() async throws {
        let url = try await billing.checkoutURL(plan: "plus", interval: "year")
        XCTAssertEqual(url.absoluteString, "https://checkout.test/plus-year")
    }

    func testHTTPAPIRequestShape() throws {
        let api = HTTPBillingAPI(baseURL: URL(string: "https://billing.example/")!)
        let request = try api.request("/appstore/register", body: ["transaction": "jws-1"], accessToken: "a1")
        XCTAssertEqual(request.url?.absoluteString, "https://billing.example/appstore/register")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer a1")
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: String]
        XCTAssertEqual(body, ["transaction": "jws-1"])
    }
}
