#if canImport(StoreKit)
import Foundation
import StoreKit

/// TKL-964: StoreKit 2 for StudioBilling. Only transactions StoreKit verified are passed on; StudioBilling's server
/// checks Apple's signature again before it writes access.
public actor StoreKitClient: AppStoreClient {
    private var unfinished: [String: Transaction] = [:]

    public init() {}

    public func purchase(productID: String, appAccountToken: UUID) async throws -> PurchaseOutcome {
        guard let product = try await Product.products(for: [productID]).first else {
            throw BillingFailure.server("That product isn't available.")
        }
        switch try await product.purchase(options: [.appAccountToken(appAccountToken)]) {
        case .success(let verification):
            return .purchased(try keep(verification))
        case .userCancelled:
            return .cancelled
        case .pending:
            return .pending
        @unknown default:
            return .cancelled
        }
    }

    public func finish(_ transaction: StoreTransaction) async {
        await unfinished.removeValue(forKey: transaction.id)?.finish()
    }

    public func currentEntitlements() async -> [StoreTransaction] {
        var out: [StoreTransaction] = []
        for await verification in Transaction.currentEntitlements {
            if let kept = try? keep(verification) { out.append(kept) }
        }
        return out
    }

    public func sync() async throws { try await AppStore.sync() }

    /// Transactions delivered outside a purchase (renewals, Ask to Buy, another device): pass each to
    /// `StudioBilling.handle`. Start once at launch.
    public func updates() -> AsyncStream<StoreTransaction> {
        AsyncStream { continuation in
            let task = Task {
                for await verification in Transaction.updates {
                    if let kept = try? self.keep(verification) { continuation.yield(kept) }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func keep(_ verification: VerificationResult<Transaction>) throws -> StoreTransaction {
        guard case .verified(let transaction) = verification else { throw BillingFailure.server("The App Store couldn't verify that purchase.") }
        unfinished[String(transaction.id)] = transaction
        return StoreTransaction(id: String(transaction.id), productID: transaction.productID, jws: verification.jwsRepresentation)
    }
}
#endif
