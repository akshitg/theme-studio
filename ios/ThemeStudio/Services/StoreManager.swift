import Foundation
import StoreKit

/// StoreKit 2 manager handling credit packs and Pro monthly passes for managed AI themes.
@MainActor
final class StoreManager: ObservableObject {
    static let productIDs = [
        "com.themestudio.credits.10",
        "com.themestudio.credits.30",
        "com.themestudio.pro.monthly",
    ]

    @Published var products: [Product] = []
    @Published var isPurchasing = false
    @Published var lastError: String?

    func loadProducts() async {
        do {
            products = try await Product.products(for: Self.productIDs)
                .sorted { $0.price < $1.price }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func purchase(_ product: Product, apiClient: ThemeAPIClient) async -> Int? {
        isPurchasing = true
        defer { isPurchasing = false }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                let updatedBalance = try await apiClient.redeemCredits(
                    productID: product.id,
                    transactionID: String(transaction.id)
                )
                await transaction.finish()
                return updatedBalance
            case .userCancelled, .pending:
                return nil
            @unknown default:
                return nil
            }
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let safe):
            return safe
        case .unverified(_, let error):
            throw error
        }
    }
}
