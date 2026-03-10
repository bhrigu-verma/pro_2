import Foundation
import StoreKit

// MARK: - StoreManager
// StoreKit 2 integration for subscriptions and one-time purchases.
// Handles trial tracking, pro status, and subscription lifecycle.
//
// Key design decisions:
// - StoreKit 2 async/await API
// - Trial count tracked in both UserDefaults AND verified against DB
// - Pro status from Transaction.currentEntitlements
// - Handles subscription expiration gracefully

/// Pro subscription status
enum ProStatus: Sendable, Equatable {
    case trial(meetingsRemaining: Int)
    case pro(expiresAt: Date?, isLifetime: Bool)
    case expired
    
    static func == (lhs: ProStatus, rhs: ProStatus) -> Bool {
        switch (lhs, rhs) {
        case (.trial(let a), .trial(let b)): return a == b
        case (.pro(let aDate, let aLife), .pro(let bDate, let bLife)): return aDate == bDate && aLife == bLife
        case (.expired, .expired): return true
        default: return false
        }
    }
    
    var isPro: Bool {
        switch self {
        case .pro: return true
        case .trial(let remaining): return remaining > 0
        case .expired: return false
        }
    }
    
    var canStartNewRecording: Bool {
        switch self {
        case .pro: return true
        case .trial(let remaining): return remaining > 0
        case .expired: return false
        }
    }
    
    var displayDescription: String {
        switch self {
        case .trial(let remaining):
            return remaining > 0 ? "\(remaining) free meeting\(remaining == 1 ? "" : "s") remaining" : "Free trial ended"
        case .pro(let expires, let isLifetime):
            if isLifetime { return "Pro (Lifetime)" }
            if let date = expires {
                let formatter = DateFormatter()
                formatter.dateStyle = .medium
                return "Pro (until \(formatter.string(from: date)))"
            }
            return "Pro"
        case .expired:
            return "Subscription expired"
        }
    }
}

/// StoreKit product info for UI
struct ProductInfo: Identifiable, Sendable {
    let id: String
    let displayName: String
    let displayPrice: String
    let description: String
    let product: Product
    
    var isSubscription: Bool {
        product.type == .autoRenewable
    }
}

/// Manages StoreKit purchases and trial
@MainActor
final class StoreManager: ObservableObject {
    
    // MARK: - Published Properties
    
    @Published private(set) var proStatus: ProStatus = .trial(meetingsRemaining: BuildConfiguration.Trial.freeMeetingLimit)
    @Published private(set) var products: [ProductInfo] = []
    @Published private(set) var isLoading = false
    @Published var purchaseError: String?
    
    // MARK: - Properties
    
    private var transactionListener: Task<Void, Error>?
    private let meetingRepo = MeetingRepository()
    
    // MARK: - Initialization
    
    init() {
        transactionListener = listenForTransactions()
        Task {
            await loadProducts()
            await updateProStatus()
        }
    }
    
    deinit {
        transactionListener?.cancel()
    }
    
    // MARK: - Product Loading
    
    func loadProducts() async {
        isLoading = true
        defer { isLoading = false }
        
        do {
            let storeProducts = try await Product.products(for: BuildConfiguration.ProductID.allProducts)
            
            products = storeProducts.map { product in
                ProductInfo(
                    id: product.id,
                    displayName: product.displayName,
                    displayPrice: product.displayPrice,
                    description: product.description,
                    product: product
                )
            }.sorted { a, b in
                // Sort: monthly, yearly, lifetime
                let order = BuildConfiguration.ProductID.allProducts
                let aIndex = order.firstIndex(of: a.id) ?? 0
                let bIndex = order.firstIndex(of: b.id) ?? 0
                return aIndex < bIndex
            }
            
            Log.storekit.info("Loaded \(self.products.count) products")
        } catch {
            Log.storekit.error("Failed to load products: \(error.localizedDescription)")
        }
    }
    
    // MARK: - Purchase
    
    func purchase(_ product: Product) async -> Bool {
        isLoading = true
        purchaseError = nil
        defer { isLoading = false }
        
        do {
            let result = try await product.purchase()
            
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                await transaction.finish()
                await updateProStatus()
                Log.storekit.info("Purchase successful: \(product.id)")
                return true
                
            case .userCancelled:
                Log.storekit.info("Purchase cancelled by user")
                return false
                
            case .pending:
                Log.storekit.info("Purchase pending approval")
                return false
                
            @unknown default:
                return false
            }
        } catch {
            purchaseError = error.localizedDescription
            Log.storekit.error("Purchase failed: \(error.localizedDescription)")
            return false
        }
    }
    
    // MARK: - Restore Purchases
    
    func restorePurchases() async {
        isLoading = true
        defer { isLoading = false }
        
        do {
            try await AppStore.sync()
            await updateProStatus()
            Log.storekit.info("Purchases restored")
        } catch {
            Log.storekit.error("Restore failed: \(error.localizedDescription)")
            purchaseError = "Failed to restore purchases: \(error.localizedDescription)"
        }
    }
    
    // MARK: - Pro Status
    
    func updateProStatus() async {
        // Check for active entitlements
        for await result in Transaction.currentEntitlements {
            if let transaction = try? checkVerified(result) {
                // Has an active entitlement
                let isLifetime = transaction.productID == BuildConfiguration.ProductID.lifetimePurchase
                proStatus = .pro(expiresAt: transaction.expirationDate, isLifetime: isLifetime)
                return
            }
        }
        
        // No active entitlement — check trial status
        await updateTrialStatus()
    }
    
    /// Update trial status by counting completed meetings
    func updateTrialStatus() async {
        do {
            let completedCount = try await meetingRepo.completedMeetingCount()
            let remaining = max(0, BuildConfiguration.Trial.freeMeetingLimit - completedCount)
            
            // Also update UserDefaults (but DB is the source of truth)
            UserDefaults.standard.set(completedCount, forKey: BuildConfiguration.UserDefaultsKey.trialMeetingCount)
            
            proStatus = .trial(meetingsRemaining: remaining)
        } catch {
            // If we can't read the DB, fall back to UserDefaults
            let storedCount = UserDefaults.standard.integer(forKey: BuildConfiguration.UserDefaultsKey.trialMeetingCount)
            let remaining = max(0, BuildConfiguration.Trial.freeMeetingLimit - storedCount)
            proStatus = .trial(meetingsRemaining: remaining)
        }
    }
    
    // MARK: - Transaction Listener
    
    private func listenForTransactions() -> Task<Void, Error> {
        Task.detached { [weak self] in
            for await result in Transaction.updates {
                if let transaction = try? self?.checkVerified(result) {
                    await transaction.finish()
                    await MainActor.run {
                        Task {
                            await self?.updateProStatus()
                        }
                    }
                }
            }
        }
    }
    
    // MARK: - Verification
    
    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified(_, let error):
            throw error
        case .verified(let value):
            return value
        }
    }
}
