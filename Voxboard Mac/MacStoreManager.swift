import Foundation
import StoreKit
import VoxboardShared

/// StoreKit 2 manager for subscriptions and lifetime purchases.
@Observable
@MainActor
final class MacStoreManager {
    static let unlockProductID = VoxboardPurchaseProduct.individual.rawValue
    static let familyProductID = VoxboardPurchaseProduct.family.rawValue
    static let familyUpgradeProductID = VoxboardPurchaseProduct.familyUpgrade.rawValue

    private(set) var productsByID: [String: Product] = [:]
    private(set) var trialEligibleProductIDs: Set<String> = []

    func offersFreeTrial(_ product: VoxboardPurchaseProduct) -> Bool {
        trialEligibleProductIDs.contains(product.rawValue)
    }
    private(set) var isEntitlementStateReady = false
    /// Verified, unexpired products from the last entitlement sync.
    private(set) var currentEntitlementProducts: [VoxboardPurchaseProduct] = []
    var purchasingProductID: String?
    var isRestoring = false
    var errorMessage: String?
    private(set) var lastRestoreDiagnostics: PurchaseRestoreDiagnostics?
    /// The result of the last Restore Purchases, shown until dismissed.
    /// Restore never ends without one (#307).
    var restoreOutcome: PurchaseRestoreOutcome?

    /// A subscription on this Apple Account that will still renew (#519).
    private(set) var renewingSubscription: RenewingSubscription?
    /// True while a Lifetime or grandfathered owner holds a current permanent purchase.
    private(set) var ownsLifetime = false
    /// Set after a Lifetime purchase or Restore with a subscription still
    /// renewing: the view opens Apple's cancel flow, then clears it.
    var requestsSubscriptionCancelFlow = false
    /// The one-time launch notice for a Lifetime owner with a renewing subscription.
    var showsLifetimeCancelNotice = false
    @ObservationIgnored var lifetimeCancelNoticeStore = LifetimeCancelNoticeStore()

    /// The person is about to buy Lifetime with a renewing subscription.
    func warnsAboutSubscription(buying product: VoxboardPurchaseProduct) -> Bool {
        LifetimeSubscriptionCancellation.warnsBeforePurchase(buying: product, renewing: renewingSubscription)
    }

    /// Opens the cancel flow when Lifetime is owned and a subscription still renews.
    private func offerCancelFlowIfNeeded() {
        if LifetimeSubscriptionCancellation.offersCancelFlow(ownsLifetime: ownsLifetime, renewing: renewingSubscription) {
            requestsSubscriptionCancelFlow = true
        }
    }

    /// Shows the notice once per renewal; dismissing it records the renewal date.
    func evaluateLifetimeCancelNotice() {
        showsLifetimeCancelNotice = lifetimeCancelNoticeStore.shouldShow(
            ownsLifetime: ownsLifetime, renewing: renewingSubscription
        )
    }

    func dismissLifetimeCancelNotice() {
        lifetimeCancelNoticeStore.dismiss(renewing: renewingSubscription)
        showsLifetimeCancelNotice = false
    }

    var isPurchasing: Bool { purchasingProductID != nil }
    var product: Product? { product(for: .individual) }
    var familyProduct: Product? { product(for: .family) }
    var familyUpgradeProduct: Product? { product(for: .familyUpgrade) }

    private let usageTracker: UsageTracker
    @ObservationIgnored private var transactionListenerTask: Task<Void, Never>?
    @ObservationIgnored private var lastEntitlementObservations: [PurchaseEntitlementObservation] = []

    init(usageTracker: UsageTracker) {
        self.usageTracker = usageTracker
    }

    func start() {
        if usageTracker.isLegacyAccessClassificationPending {
            // The original paid-app migration was iOS-only. Mac access must be
            // backed by a current StoreKit transaction.
            usageTracker.completeLegacyAccessClassification(isOriginalPaidAppOwner: false)
        }
        if transactionListenerTask == nil {
            transactionListenerTask = Task { [weak self] in
                for await result in Transaction.updates {
                    guard let self,
                          case .verified(let transaction) = result,
                          let product = VoxboardPurchaseProduct(rawValue: transaction.productID) else {
                        continue
                    }
                    await transaction.finish()
                    let additionalProducts = transaction.revocationDate == nil ? [product] : []
                    await self.syncCurrentEntitlements(including: additionalProducts)
                }
            }
        }
        Task { await prepareForPurchases() }
    }

    func prepareForPurchases() async {
        await refreshBetaBuildAccess()
        await syncCurrentEntitlements()
        evaluateLifetimeCancelNotice()
        await loadProducts()
    }

    deinit {
        transactionListenerTask?.cancel()
    }

    func loadProducts() async {
        do {
            let products = try await Product.products(
                for: VoxboardPurchaseProduct.allCases.map(\.rawValue)
            )
            productsByID = Dictionary(uniqueKeysWithValues: products.map { ($0.id, $0) })
            trialEligibleProductIDs = []
            for product in products {
                if let subscription = product.subscription,
                   let offer = subscription.introductoryOffer,
                   offer.paymentMode == .freeTrial,
                   offer.periodCount == 1,
                   ((offer.period.unit == .day && offer.period.value == 7)
                    || (offer.period.unit == .week && offer.period.value == 1)),
                   await subscription.isEligibleForIntroOffer {
                    trialEligibleProductIDs.insert(product.id)
                }
            }
            let hasMissingOffer = usageTracker.purchaseOptions.contains {
                productsByID[$0.rawValue] == nil
            }
            errorMessage = hasMissingOffer
                ? "Some purchase options are temporarily unavailable."
                : nil
        } catch {
            errorMessage = String(localized: "Could not load purchases: \(error.localizedDescription)")
        }
    }

    func product(for purchaseProduct: VoxboardPurchaseProduct) -> Product? {
        productsByID[purchaseProduct.rawValue]
    }

    func displayPrice(for purchaseProduct: VoxboardPurchaseProduct) -> String? {
        product(for: purchaseProduct)?.displayPrice
    }

    var displayPrice: String? { displayPrice(for: .individual) }
    var familyDisplayPrice: String? { displayPrice(for: .family) }
    var familyUpgradeDisplayPrice: String? { displayPrice(for: .familyUpgrade) }

    func purchase(
        _ purchaseProduct: VoxboardPurchaseProduct,
        context: PaywallContext = .settings
    ) async {
        guard !isPurchasing, !isRestoring else { return }
        purchasingProductID = purchaseProduct.rawValue
        defer { purchasingProductID = nil }
        // A new purchase replaces the last restore result, so its own errors show.
        restoreOutcome = nil
        // Resolve reinstall, refund, and Family Sharing changes before applying
        // the discounted-upgrade eligibility rule.
        await syncCurrentEntitlements()

        // A subscriber may switch to Lifetime even though plans are not offered (#523).
        let isLifetimeSwitch = purchaseProduct == VoxboardPurchaseProduct.lifetimeSwitchOffer(for: currentEntitlementProducts)
        guard isLifetimeSwitch || usageTracker.purchaseOptions.contains(purchaseProduct) else {
            errorMessage = purchaseProduct == .familyUpgrade
                ? String(localized: "The Family upgrade is available to existing Unlimited owners.")
                : String(localized: "This purchase is not available for your current access level.")
            return
        }

        guard let product = product(for: purchaseProduct) else {
            errorMessage = String(localized: "Purchase is not available right now.")
            return
        }

        errorMessage = nil

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                do {
                    let transaction = try checkVerified(verification)
                    guard let verifiedProduct = VoxboardPurchaseProduct(rawValue: transaction.productID) else {
                        throw MacStoreError.unrecognizedProduct
                    }
                    guard transaction.revocationDate == nil, !transaction.isUpgraded,
                          transaction.expirationDate.map({ $0 > Date() }) ?? true else {
                        throw MacStoreError.unrecognizedProduct
                    }
                    usageTracker.applyVerifiedPurchase(verifiedProduct)
                    AppMilestoneRecorder.shared.record(.purchaseDone, AppMilestoneLabels.plan(verifiedProduct))
                    if #available(macOS 14.2, *), transaction.offer?.paymentMode == .freeTrial {
                        AppMilestoneRecorder.shared.record(.trialStart)
                    }
                    await transaction.finish()
                    await syncCurrentEntitlements(including: [verifiedProduct])
                    offerCancelFlowIfNeeded()
                } catch {
                    errorMessage = String(localized: "Purchase verification failed.")
                }
            case .pending:
                errorMessage = String(localized: "Purchase pending approval.")
            case .userCancelled:
                break
            @unknown default:
                errorMessage = String(localized: "Unknown purchase result.")
            }
        } catch {
            errorMessage = String(localized: "Purchase failed: \(error.localizedDescription)")
        }
    }

    /// Backward-compatible entry point for the original individual unlock.
    func purchase() async {
        await purchase(.individual)
    }

    func restore() async {
        guard !isRestoring, !isPurchasing else { return }
        isRestoring = true
        errorMessage = nil
        restoreOutcome = nil
        defer { isRestoring = false }

        do {
            try await AppStore.sync()
            await refreshBetaBuildAccess()
            let restoredProducts = await syncCurrentEntitlements()
            offerCancelFlowIfNeeded()
            let outcome = PurchaseRestoreOutcome.resolve(
                foundEntitlements: !restoredProducts.isEmpty,
                hasEntitledAccess: usageTracker.hasEntitledUnlimitedAccess,
                isLegacyAccessClassificationPending: false,
                hasBetaBuildAccess: usageTracker.hasBetaBuildAccess
            )
            if outcome == .nothingFound {
                errorMessage = String(localized: "No Vox.md Unlimited purchase was found.")
            }
            if outcome == .restored { AppMilestoneRecorder.shared.record(.purchaseDone, "restored") }
            restoreOutcome = outcome
            await recordRestoreDiagnostics(syncSucceeded: true, syncError: nil)
        } catch {
            errorMessage = String(localized: "Restore failed: \(error.localizedDescription)")
            restoreOutcome = .failed(error.localizedDescription)
            await recordRestoreDiagnostics(
                syncSucceeded: false,
                syncError: String(describing: type(of: error))
            )
        }
    }

    /// TestFlight (sandbox) installs can't see App Store purchases, so they
    /// unlock Unlimited for the launch (#307). Production and local StoreKit
    /// (`.xcode`) installs keep the paywall. When the AppTransaction can't be
    /// read, the current value stands (locked unless a check already passed).
    private func refreshBetaBuildAccess() async {
        do {
            let verification = try await AppTransaction.shared
            guard case .verified(let appTransaction) = verification,
                  appTransaction.bundleID == Bundle.main.bundleIdentifier else { return }
            usageTracker.setBetaBuildAccess(
                UsageTracker.isBetaBuild(environment: appTransaction.environment)
            )
        } catch {
            print("[MacStoreManager] App transaction unavailable: \(error)")
        }
    }

    @discardableResult
    func syncCurrentEntitlements(
        including additionalProducts: [VoxboardPurchaseProduct] = []
    ) async -> [VoxboardPurchaseProduct] {
        var currentProducts = additionalProducts.filter { !$0.isSubscription }
        var expirationDates: [Date] = []
        var observations: [PurchaseEntitlementObservation] = []
        var renewing: RenewingSubscription?

        for await result in Transaction.currentEntitlements {
            switch result {
            case .verified(let transaction):
                let product = VoxboardPurchaseProduct(rawValue: transaction.productID)
                observations.append(PurchaseEntitlementObservation(
                    productID: transaction.productID,
                    isVerified: true,
                    isRecognized: product != nil,
                    isRevoked: transaction.revocationDate != nil,
                    isUpgraded: transaction.isUpgraded,
                    ownershipType: String(describing: transaction.ownershipType),
                    environment: String(describing: transaction.environment)
                ))
                guard transaction.revocationDate == nil, !transaction.isUpgraded,
                      transaction.expirationDate.map({ $0 > Date() }) ?? true,
                      let product else { continue }
                if let expiration = transaction.expirationDate { expirationDates.append(expiration) }
                if !currentProducts.contains(product) {
                    currentProducts.append(product)
                }
                if let candidate = await LifetimeSubscriptionCancellation.renewingSubscription(for: transaction),
                   (candidate.renewalDate ?? .distantPast) >= (renewing?.renewalDate ?? .distantPast) {
                    renewing = candidate
                }
                await transaction.finish()
            case .unverified(let transaction, let error):
                observations.append(PurchaseEntitlementObservation(
                    productID: transaction.productID,
                    isVerified: false,
                    isRecognized: VoxboardPurchaseProduct(rawValue: transaction.productID) != nil,
                    isRevoked: transaction.revocationDate != nil,
                    isUpgraded: transaction.isUpgraded,
                    ownershipType: String(describing: transaction.ownershipType),
                    environment: String(describing: transaction.environment),
                    verificationError: String(describing: type(of: error))
                ))
            }
        }

        lastEntitlementObservations = observations
        renewingSubscription = renewing
        ownsLifetime = currentProducts.contains { !$0.isSubscription } || usageTracker.hasGrandfatheredAccess
        currentEntitlementProducts = currentProducts
        usageTracker.reconcileStoreEntitlements(currentProducts, expirationDate: expirationDates.max())
        isEntitlementStateReady = true
        return currentProducts
    }

    private func recordRestoreDiagnostics(syncSucceeded: Bool, syncError: String?) async {
        let storefront = await Storefront.current
        var observations = lastEntitlementObservations
        for product in VoxboardPurchaseProduct.allCases
        where !observations.contains(where: { $0.productID == product.rawValue }) {
            guard let latest = await Transaction.latest(for: product.rawValue) else { continue }
            switch latest {
            case .verified(let transaction):
                observations.append(PurchaseEntitlementObservation(
                    productID: transaction.productID,
                    isVerified: true,
                    isRecognized: true,
                    isRevoked: transaction.revocationDate != nil,
                    isUpgraded: transaction.isUpgraded,
                    ownershipType: String(describing: transaction.ownershipType),
                    environment: String(describing: transaction.environment)
                ))
            case .unverified(let transaction, let error):
                observations.append(PurchaseEntitlementObservation(
                    productID: transaction.productID,
                    isVerified: false,
                    isRecognized: true,
                    isRevoked: transaction.revocationDate != nil,
                    isUpgraded: transaction.isUpgraded,
                    ownershipType: String(describing: transaction.ownershipType),
                    environment: String(describing: transaction.environment),
                    verificationError: String(describing: type(of: error))
                ))
            }
        }
        let diagnostics = PurchaseRestoreDiagnostics(
            platform: "macOS",
            syncSucceeded: syncSucceeded,
            syncError: syncError,
            requestedProductIDs: VoxboardPurchaseProduct.allCases.map(\.rawValue),
            loadedProductIDs: Array(productsByID.keys),
            storefrontCountryCode: storefront?.countryCode,
            observations: observations
        )
        lastRestoreDiagnostics = diagnostics
        KeyboardDebugLog.shared.log("[MacStoreManager] Restore diagnostics \(diagnostics.summary)")
    }

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified(_, let error):
            throw error
        case .verified(let safe):
            return safe
        }
    }
}

private enum MacStoreError: LocalizedError {
    case unrecognizedProduct

    var errorDescription: String? {
        String(localized: "The transaction did not match a Vox.md product")
    }
}

// MARK: - Lifetime owners and subscriptions (#519)

import SwiftUI
import AppKit

/// Apple's subscriptions page. macOS has no in-app manage sheet.
private let macSubscriptionsURL = URL(string: "https://apps.apple.com/account/subscriptions")!

private struct MacLifetimeCancelPrompt: ViewModifier {
    @Bindable var storeManager: MacStoreManager

    func body(content: Content) -> some View {
        content
            .onChange(of: storeManager.requestsSubscriptionCancelFlow) { _, requested in
                guard requested else { return }
                storeManager.requestsSubscriptionCancelFlow = false
                NSWorkspace.shared.open(macSubscriptionsURL)
            }
            .alert(
                "Your subscription is still renewing",
                isPresented: $storeManager.showsLifetimeCancelNotice
            ) {
                Button("Cancel subscription") {
                    storeManager.dismissLifetimeCancelNotice()
                    NSWorkspace.shared.open(macSubscriptionsURL)
                }
                Button("Not now", role: .cancel) { storeManager.dismissLifetimeCancelNotice() }
            } message: {
                Text("You own Lifetime, so your access is active either way. Cancel your subscription so you aren't charged for it again.")
            }
    }
}

extension View {
    func macLifetimeCancelPrompt(storeManager: MacStoreManager) -> some View {
        modifier(MacLifetimeCancelPrompt(storeManager: storeManager))
    }
}
