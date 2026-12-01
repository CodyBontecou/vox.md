import Foundation
import StoreKit
import UserNotifications
import VoxboardShared

/// Manages subscriptions and lifetime individual / Family Sharing purchases.
@Observable
@MainActor
final class StoreManager {

    // MARK: - Product IDs

    static let unlockProductID = VoxboardPurchaseProduct.individual.rawValue
    static let familyProductID = VoxboardPurchaseProduct.family.rawValue
    static let familyUpgradeProductID = VoxboardPurchaseProduct.familyUpgrade.rawValue

    /// The paywall's trial timeline promises a reminder on this day of the
    /// seven-day trial; `TrialReminder` schedules it two days before the end.
    nonisolated static let trialReminderDay = 5

    // MARK: - Migration

    /// The highest build number that was shipped as a paid ($4.99) app.
    private static let lastPaidBuildNumber = 4

    // MARK: - State

    private(set) var productsByID: [String: Product] = [:]
    private(set) var trialEligibleProductIDs: Set<String> = []

    func offersFreeTrial(_ product: VoxboardPurchaseProduct) -> Bool {
        trialEligibleProductIDs.contains(product.rawValue)
    }
    private(set) var isEntitlementStateReady = false
    /// Verified, unexpired products from the last entitlement sync (Settings' plan row).
    private(set) var currentEntitlementProducts: [VoxboardPurchaseProduct] = []
    var purchasingProductID: String?
    var isRestoring = false
    var errorMessage: String?
    private(set) var lastRestoreDiagnostics: PurchaseRestoreDiagnostics?

    var isPurchasing: Bool { purchasingProductID != nil }
    var product: Product? { product(for: .individual) }
    var familyProduct: Product? { product(for: .family) }
    var familyUpgradeProduct: Product? { product(for: .familyUpgrade) }

    // MARK: - Dependencies

    private let usageTracker: UsageTracker
    @ObservationIgnored private var transactionListenerTask: Task<Void, Never>?
    @ObservationIgnored private var hasVerifiedAppTransaction = false
    @ObservationIgnored private var lastEntitlementObservations: [PurchaseEntitlementObservation] = []

    // MARK: - Init / Deinit

    init(usageTracker: UsageTracker) {
        self.usageTracker = usageTracker
    }

    func start() {
        if transactionListenerTask == nil {
            transactionListenerTask = listenForTransactions()
        }
        Task { await prepareForPurchases() }
    }

    func prepareForPurchases() async {
        await verifyAppTransactionIfNeeded()
        await syncCurrentEntitlements()
        await loadProducts()
    }

    deinit {
        transactionListenerTask?.cancel()
    }

    // MARK: - Legacy Paid-App Migration

    /// Uses Apple's signed AppTransaction to distinguish original paid-app
    /// owners from users whose old `hasUnlocked` Boolean came from StoreKit.
    private func verifyAppTransactionIfNeeded(forceRefresh: Bool = false) async {
        let defaults = AppConstants.sharedDefaults ?? UserDefaults.standard
        let flagKey = "v3_verifiedLegacyPaidAccessMigrationDone"
        if defaults.bool(forKey: flagKey) {
            hasVerifiedAppTransaction = true
            return
        }

        do {
            let verification: VerificationResult<AppTransaction>
            if forceRefresh {
                verification = try await AppTransaction.refresh()
            } else {
                verification = try await AppTransaction.shared
            }
            guard case .verified(let appTransaction) = verification,
                  appTransaction.bundleID == Bundle.main.bundleIdentifier else {
                errorMessage = String(localized: "Could not verify your App Store purchase history. Try Restore Purchases.")
                return
            }

            let isOriginalPaidAppOwner: Bool
            if let originalBuild = Int(appTransaction.originalAppVersion) {
                isOriginalPaidAppOwner = originalBuild <= Self.lastPaidBuildNumber
                if isOriginalPaidAppOwner {
                    print("[StoreManager] Granting verified paid-app access (build \(originalBuild))")
                }
            } else if appTransaction.environment != .production {
                // Sandbox/TestFlight commonly reports the placeholder `1.0`
                // instead of the production CFBundleVersion. Never grandfather
                // that placeholder, but allow purchase testing to continue.
                isOriginalPaidAppOwner = false
            } else {
                errorMessage = String(localized: "Could not verify your App Store purchase history. Try Restore Purchases.")
                return
            }
            usageTracker.completeLegacyAccessClassification(
                isOriginalPaidAppOwner: isOriginalPaidAppOwner
            )
            defaults.set(true, forKey: flagKey)
            hasVerifiedAppTransaction = true
        } catch {
            print("[StoreManager] App transaction verification failed: \(error)")
            errorMessage = String(localized: "Could not verify your App Store purchase history. Try Restore Purchases.")
        }
    }

    // MARK: - Products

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
            if hasMissingOffer {
                errorMessage = String(localized: "Some purchase options are temporarily unavailable.")
            } else if isEntitlementStateReady {
                errorMessage = nil
            }
        } catch {
            print("[StoreManager] Failed to load products: \(error)")
            errorMessage = String(localized: "Purchases are not available right now.")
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

    // MARK: - Purchase

    func purchase(
        _ purchaseProduct: VoxboardPurchaseProduct,
        context: PaywallContext = .limit
    ) async {
        guard !isPurchasing, !isRestoring else { return }
        purchasingProductID = purchaseProduct.rawValue
        defer { purchasingProductID = nil }
        // Persisted access can be stale after reinstall, refund, or a Family
        // Sharing change. Verify and reconcile before deciding which price applies.
        await verifyAppTransactionIfNeeded()
        await syncCurrentEntitlements()

        guard isEntitlementStateReady else {
            errorMessage = String(localized: "Could not verify purchase eligibility. Try Restore Purchases.")
            return
        }

        guard usageTracker.purchaseOptions.contains(purchaseProduct) else {
            errorMessage = purchaseProduct == .familyUpgrade
                ? String(localized: "The Family upgrade is available to existing Unlimited owners.")
                : String(localized: "This purchase is not available for your current access level.")
            return
        }

        guard let product = product(for: purchaseProduct) else {
            errorMessage = String(localized: "Product not available")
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
                        throw StoreError.unrecognizedProduct
                    }
                    guard transaction.revocationDate == nil, !transaction.isUpgraded,
                          transaction.expirationDate.map({ $0 > Date() }) ?? true else {
                        throw StoreError.failedVerification
                    }
                    usageTracker.applyVerifiedPurchase(verifiedProduct)
                    if transaction.offer?.paymentMode == .freeTrial, let trialEnd = transaction.expirationDate {
                        Task { await TrialReminder.schedule(trialEndsAt: trialEnd) }
                    }
                    await transaction.finish()
                    await syncCurrentEntitlements(including: [verifiedProduct])
                } catch {
                    errorMessage = String(localized: "Purchase verification failed")
                }
            case .userCancelled:
                break
            case .pending:
                errorMessage = String(localized: "Purchase pending approval")
            @unknown default:
                break
            }
        } catch {
            errorMessage = String(localized: "Purchase failed: \(error.localizedDescription)")
        }
    }

    /// Backward-compatible entry point for the original individual unlock.
    func purchase(context: PaywallContext = .limit) async {
        await purchase(.individual, context: context)
    }

    // MARK: - Restore / Entitlements

    func restorePurchases(context: PaywallContext = .restore) async {
        guard !isRestoring, !isPurchasing else { return }
        isRestoring = true
        errorMessage = nil
        defer { isRestoring = false }

        do {
            try await AppStore.sync()
            await verifyAppTransactionIfNeeded(forceRefresh: true)
            let restoredProducts = await syncCurrentEntitlements()
            let restored = !restoredProducts.isEmpty
                || (usageTracker.hasUnlocked && !usageTracker.isLegacyAccessClassificationPending)

            if restored {
                errorMessage = nil
            } else {
                errorMessage = usageTracker.isLegacyAccessClassificationPending
                    ? String(localized: "Could not verify your previous purchase. Please try again.")
                    : String(localized: "No Vox.md Unlimited purchase was found.")
            }
            await recordRestoreDiagnostics(syncSucceeded: true, syncError: nil)
        } catch {
            errorMessage = String(localized: "Restore failed: \(error.localizedDescription)")
            await recordRestoreDiagnostics(
                syncSucceeded: false,
                syncError: String(describing: type(of: error))
            )
        }
    }

    /// App Group defaults are removed on uninstall, while StoreKit and shared
    /// family entitlements persist. Reconcile before quota-gated launch work.
    @discardableResult
    func syncCurrentEntitlements(
        including additionalProducts: [VoxboardPurchaseProduct] = []
    ) async -> [VoxboardPurchaseProduct] {
        var currentProducts = additionalProducts.filter { !$0.isSubscription }
        var expirationDates: [Date] = []
        var observations: [PurchaseEntitlementObservation] = []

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
        currentEntitlementProducts = currentProducts
        usageTracker.reconcileStoreEntitlements(currentProducts, expirationDate: expirationDates.max())
        if !usageTracker.hasUnlocked, !usageTracker.hasHadUnlimitedAccess,
           await Self.hasEndedSubscription() {
            // Reinstalls clear the App Group; StoreKit still knows about an
            // ended trial or subscription, so open read-only, not first-run.
            usageTracker.recordPreviousUnlimitedAccess()
        }
        isEntitlementStateReady = hasVerifiedAppTransaction || !currentProducts.isEmpty
        return currentProducts
    }

    /// True when StoreKit holds a verified, non-revoked subscription
    /// transaction (including a free trial) for this Apple Account.
    private static func hasEndedSubscription() async -> Bool {
        for product in VoxboardPurchaseProduct.allCases where product.isSubscription {
            guard case .verified(let transaction)? = await Transaction.latest(for: product.rawValue),
                  transaction.revocationDate == nil else { continue }
            return true
        }
        return false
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
            platform: "iOS",
            syncSucceeded: syncSucceeded,
            syncError: syncError,
            requestedProductIDs: VoxboardPurchaseProduct.allCases.map(\.rawValue),
            loadedProductIDs: Array(productsByID.keys),
            storefrontCountryCode: storefront?.countryCode,
            observations: observations
        )
        lastRestoreDiagnostics = diagnostics
        // Privacy-safe (no account or transaction IDs); the support email
        // footer includes it so a failed restore can be diagnosed from one email.
        UserDefaults.standard.set(diagnostics.summary, forKey: FeedbackHelper.lastRestoreSummaryKey)
        KeyboardDebugLog.shared.log("[StoreManager] Restore diagnostics \(diagnostics.summary)")
    }

    private func listenForTransactions() -> Task<Void, Never> {
        Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else { return }
                guard case .verified(let transaction) = result,
                      let product = VoxboardPurchaseProduct(rawValue: transaction.productID) else {
                    continue
                }
                await transaction.finish()
                let additionalProducts = transaction.revocationDate == nil ? [product] : []
                await self.syncCurrentEntitlements(including: additionalProducts)
            }
        }
    }

    // MARK: - Verification

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified:
            throw StoreError.failedVerification
        case .verified(let safe):
            return safe
        }
    }
}

// MARK: - Errors

enum StoreError: LocalizedError {
    case failedVerification
    case unrecognizedProduct

    var errorDescription: String? {
        switch self {
        case .failedVerification:
            String(localized: "Transaction verification failed")
        case .unrecognizedProduct:
            String(localized: "The transaction did not match a Vox.md product")
        }
    }
}

// MARK: - Trial reminder

/// Local notification two days before a free trial converts, as the
/// paywall's trial timeline promises. Permission is requested only after a
/// trial actually starts; if it is declined, nothing else changes.
enum TrialReminder {
    static let identifier = "vox.trialReminder"

    static func schedule(trialEndsAt trialEnd: Date) async {
        guard let fireDate = Calendar.current.date(byAdding: .day, value: StoreManager.trialReminderDay - 7, to: trialEnd),
              fireDate > Date() else { return }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your Vox.md trial ends in 2 days")
        content.body = String(localized: "Your plan starts on \(trialEnd.formatted(.dateTime.month(.abbreviated).day())) unless you cancel in Settings.")
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: fireDate.timeIntervalSinceNow, repeats: false)
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }
}
