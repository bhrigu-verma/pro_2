import SwiftUI
import StoreKit

// MARK: - PaywallView
// Beautiful, not pushy paywall. Emphasizes privacy pitch.
// Prices loaded from StoreKit (never hardcoded). Dismiss always available.

struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var storeManager: StoreManager
    
    @State private var selectedProduct: ProductInfo?
    @State private var isPurchasing = false
    @State private var errorMessage: String?
    
    var body: some View {
        VStack(spacing: 0) {
            // Close button
            HStack {
                Spacer()
                Button(action: { dismiss() }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .padding()
            }
            
            ScrollView {
                VStack(spacing: 32) {
                    // Header
                    headerSection
                    
                    // Privacy pitch
                    privacySection
                    
                    // Feature comparison
                    featureComparison
                    
                    // Pricing cards
                    pricingCards
                    
                    // CTA button
                    purchaseButton
                    
                    // Restore purchases
                    restoreButton
                    
                    // Error message
                    if let error = errorMessage {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.horizontal, 40)
                .padding(.bottom, 40)
            }
        }
        .frame(width: 560, height: 680)
        .background(.regularMaterial)
        .task {
            // Pre-select the yearly plan
            if let yearly = storeManager.products.first(where: { $0.id == BuildConfiguration.ProductID.proYearly }) {
                selectedProduct = yearly
            } else {
                selectedProduct = storeManager.products.first
            }
        }
    }
    
    // MARK: - Header
    
    private var headerSection: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(.blue.gradient)
            
            Text("Upgrade to MeetingMind Pro")
                .font(.title.bold())
            
            Text("Unlock powerful transcription, unlimited meetings, and AI-powered analysis.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }
    
    // MARK: - Privacy Section
    
    private var privacySection: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.title2)
                .foregroundStyle(.green)
            
            VStack(alignment: .leading, spacing: 4) {
                Text("Your recordings stay on your Mac forever")
                    .font(.headline)
                
                Text("Audio never leaves your device. Only text transcripts are sent to Claude for analysis — and only when you ask.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(.green.opacity(0.08))
                .strokeBorder(.green.opacity(0.2))
        )
    }
    
    // MARK: - Feature Comparison
    
    private var featureComparison: some View {
        VStack(spacing: 12) {
            featureRow("Record meetings", free: true, pro: true)
            featureRow("Live transcription (Apple Speech)", free: true, pro: true)
            featureRow("5 free meetings", free: true, pro: true)
            featureRow("Unlimited meetings", free: false, pro: true)
            featureRow("High-accuracy Whisper transcription", free: false, pro: true)
            featureRow("Claude-powered analysis", free: false, pro: true)
            featureRow("AI Q&A about your meetings", free: false, pro: true)
            featureRow("Export to Markdown & PDF", free: false, pro: true)
        }
    }
    
    private func featureRow(_ name: String, free: Bool, pro: Bool) -> some View {
        HStack {
            Text(name)
                .font(.callout)
            Spacer()
            checkmark(enabled: free)
                .frame(width: 50)
            checkmark(enabled: pro)
                .frame(width: 50)
        }
    }
    
    private func checkmark(enabled: Bool) -> some View {
        Image(systemName: enabled ? "checkmark.circle.fill" : "minus.circle")
            .foregroundStyle(enabled ? .green : .secondary.opacity(0.4))
    }
    
    // MARK: - Pricing Cards
    
    private var pricingCards: some View {
        HStack(spacing: 12) {
            ForEach(storeManager.products.sorted(by: { $0.product.price < $1.product.price })) { product in
                pricingCard(for: product)
            }
        }
    }
    
    private func pricingCard(for product: ProductInfo) -> some View {
        let isSelected = selectedProduct?.id == product.id
        let isYearly = product.id == BuildConfiguration.ProductID.proYearly
        
        return VStack(spacing: 8) {
            if isYearly {
                Text("BEST VALUE")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.blue))
            }
            
            Text(displayName(for: product))
                .font(.headline)
            
            Text(product.displayPrice)
                .font(.title2.bold())
            
            Text(priceSubtitle(for: product))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(isSelected ? .blue.opacity(0.1) : .clear)
                .strokeBorder(isSelected ? .blue : .secondary.opacity(0.3), lineWidth: isSelected ? 2 : 1)
        )
        .onTapGesture {
            selectedProduct = product
        }
    }
    
    private func displayName(for product: ProductInfo) -> String {
        switch product.id {
        case BuildConfiguration.ProductID.proMonthly: return "Monthly"
        case BuildConfiguration.ProductID.proYearly: return "Yearly"
        case BuildConfiguration.ProductID.proLifetime: return "Lifetime"
        default: return product.displayName
        }
    }
    
    private func priceSubtitle(for product: ProductInfo) -> String {
        switch product.id {
        case BuildConfiguration.ProductID.proMonthly: return "per month"
        case BuildConfiguration.ProductID.proYearly: return "per year"
        case BuildConfiguration.ProductID.proLifetime: return "one-time purchase"
        default: return ""
        }
    }
    
    // MARK: - Purchase Button
    
    private var purchaseButton: some View {
        Button(action: purchase) {
            if isPurchasing {
                ProgressView()
                    .controlSize(.small)
            } else {
                Text("Continue")
                    .font(.headline)
            }
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(selectedProduct == nil || isPurchasing)
    }
    
    // MARK: - Restore Button
    
    private var restoreButton: some View {
        Button("Restore Purchases") {
            Task {
                await storeManager.restorePurchases()
                if case .pro = storeManager.proStatus {
                    dismiss()
                }
            }
        }
        .buttonStyle(.plain)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    
    // MARK: - Actions
    
    private func purchase() {
        guard let productInfo = selectedProduct else { return }
        isPurchasing = true
        errorMessage = nil
        
        Task {
            let success = await storeManager.purchase(productInfo.product)
            isPurchasing = false
            
            if success {
                dismiss()
            } else {
                errorMessage = "Purchase could not be completed. Please try again."
            }
        }
    }
}
