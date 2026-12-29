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

    // MARK: - State

    private(set) var productsByID: [String: Product] = [:]
    private(set) var trialEligibleProductIDs: Set<String> = []

    func offersFreeTrial(_ product: VoxboardPurchaseProduct) -> Bool {
        trialEligibleProductIDs.contains(product.rawValue)
    }
    private(set) var isEntitlementStateReady = false
    /// Verified, unexpired products from the last entitlement sync (Settings' plan row).
    private(set) var currentEntitlementProducts: [VoxboardPurchaseProduct] = []
    /// False when the subscriber turned auto-renew off (it ends, not renews). Nil if unknown.
    private(set) var subscriptionWillAutoRenew: Bool?
    var purchasingProductID: String?
    var isRestoring = false
    var errorMessage: String?
    private(set) var lastRestoreDiagnostics: PurchaseRestoreDiagnostics?
    /// The result of the last Restore Purchases, shown to the person until
    /// they dismiss it. Restore never ends without one (#307).
    var restoreOutcome: PurchaseRestoreOutcome?
    /// True once this launch or restore newly unlocked premium for an owner of
    /// the original paid app. The root view thanks them, then clears it.
    var showsEarlySupporterUnlock = false

    /// A subscription on this Apple Account that will still renew (#519).
    private(set) var renewingSubscription: RenewingSubscription?
    /// True while a Lifetime or grandfathered owner holds a current permanent purchase.
    private(set) var ownsLifetime = false
    /// Set after a Lifetime purchase or Restore with a subscription still
    /// renewing: the view opens Apple's cancel flow, then clears it.
    var requestsSubscriptionCancelFlow = false
    /// Sticky for the session: the cancel flow was requested. DEBUG e2e markers read it.
    private(set) var cancelFlowWasRequested = false
    #if DEBUG
    /// The DEBUG e2e fixture replaces the App Store, so there is no account for Apple's sheet.
    var usesDebugFixture: Bool { Self.debugFixture != nil }
    #endif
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
            cancelFlowWasRequested = true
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

    /// A price is loaded for this product (a StoreKit product, or the DEBUG fixture's).
    func hasProduct(_ purchaseProduct: VoxboardPurchaseProduct) -> Bool {
        #if DEBUG
        if Self.debugFixture != nil { return Self.debugPrices[purchaseProduct] != nil }
        #endif
        return product(for: purchaseProduct) != nil
    }

    /// The price as a number, for the paywall's savings badge.
    func price(for purchaseProduct: VoxboardPurchaseProduct) -> Decimal? {
        #if DEBUG
        if Self.debugFixture != nil { return Self.debugPrices[purchaseProduct] }
        #endif
        return product(for: purchaseProduct)?.price
    }

    /// A yearly price spread over 52 weeks, in the storefront's currency format.
    func perWeekDisplayPrice(for purchaseProduct: VoxboardPurchaseProduct) -> String? {
        #if DEBUG
        if Self.debugFixture != nil {
            return Self.debugPrices[purchaseProduct].map { ($0 / 52).formatted(.currency(code: "USD")) }
        }
        #endif
        guard let storeProduct = product(for: purchaseProduct) else { return nil }
        return (storeProduct.price / 52).formatted(storeProduct.priceFormatStyle)
    }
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
        #if DEBUG
        if Self.debugFixture != nil {
            applyDebugFixture()
            evaluateLifetimeCancelNotice()
            return
        }
        #endif
        await refreshBetaBuildAccess()
        await verifyAppTransactionIfNeeded()
        await syncCurrentEntitlements()
        evaluateLifetimeCancelNotice()
        await loadProducts()
    }

    deinit {
        transactionListenerTask?.cancel()
    }

    // MARK: - Legacy Paid-App Migration

    /// Set once a signed AppTransaction has classified this install. The
    /// classification itself (permanent access) lives in `UsageTracker`, so
    /// grandfathered access keeps working offline.
    private static let legacyClassificationFlagKey = "v3_verifiedLegacyPaidAccessMigrationDone"

    #if DEBUG
    /// DEBUG-only stand-in for the App Store, for e2e tests (a simulator has no
    /// StoreKit account outside Xcode). `-VoxDebugEntitlement individual.yearly`
    /// (any product id after `bontecou.Voxboard.`) gives that entitlement,
    /// `-VoxDebugAutoRenew NO` turns its auto-renew off, and the Lifetime
    /// switch buys into the same stand-in. Never reaches StoreKit.
    struct DebugEntitlementSeed {
        var products: [VoxboardPurchaseProduct]
        var willAutoRenew: Bool
    }

    @ObservationIgnored private var debugEntitlementSeed: DebugEntitlementSeed? = {
        let defaults = UserDefaults.standard
        guard let id = defaults.string(forKey: "VoxDebugEntitlement"),
              let product = VoxboardPurchaseProduct(rawValue: "bontecou.Voxboard." + id) else { return nil }
        let renews = defaults.object(forKey: "VoxDebugAutoRenew") == nil || defaults.bool(forKey: "VoxDebugAutoRenew")
        return DebugEntitlementSeed(products: [product], willAutoRenew: renews)
    }()

    /// DEBUG-only stand-in for `AppTransaction.originalAppVersion`, e.g.
    /// `-VoxDebugOriginalAppVersion 4` (paid build) or `5` (freemium).
    /// Sandbox and TestFlight always report `1.0`, so this is the only way to
    /// exercise the early-supporter path before release. When set, it is used
    /// instead of the AppTransaction (simulators have no App Store account),
    /// as a production record with no purchase date.
    private static var debugOriginalAppVersion: String? {
        UserDefaults.standard.string(forKey: "VoxDebugOriginalAppVersion")
    }
    #endif

    /// Uses Apple's signed AppTransaction to grant permanent access to people
    /// who bought Vox.md while it was a paid download (`LegacyPaidAppOwnership`).
    ///
    /// Launch re-checks every time access is not yet granted; the result is
    /// cached by StoreKit, so this costs no network. Restore also re-checks and,
    /// if the cached transaction can't be read or verified, refreshes it from
    /// the App Store.
    private func verifyAppTransactionIfNeeded(isRestore: Bool = false) async {
        let defaults = AppConstants.sharedDefaults ?? UserDefaults.standard
        let wasClassified = defaults.bool(forKey: Self.legacyClassificationFlagKey)
        if usageTracker.hasGrandfatheredAccess {
            if !wasClassified { defaults.set(true, forKey: Self.legacyClassificationFlagKey) }
            hasVerifiedAppTransaction = true
            return
        }

        let record: (originalAppVersion: String, originalPurchaseDate: Date?, isProduction: Bool)
        #if DEBUG
        let debugOverride = Self.debugOriginalAppVersion
        #else
        let debugOverride: String? = nil
        #endif
        if let debugOverride {
            // No App Store account needed: simulators and Xcode runs have none.
            record = (debugOverride, nil, true)
        } else {
            var appTransaction = await Self.loadVerifiedAppTransaction(refresh: false)
            if appTransaction == nil, isRestore {
                appTransaction = await Self.loadVerifiedAppTransaction(refresh: true)
            }
            guard let appTransaction else {
                if wasClassified && !isRestore {
                    // Classified before; a later read failing at launch changes nothing.
                    hasVerifiedAppTransaction = true
                } else {
                    errorMessage = String(localized: "Could not verify your App Store purchase history. Try Restore Purchases.")
                }
                return
            }
            record = (
                appTransaction.originalAppVersion,
                appTransaction.originalPurchaseDate,
                appTransaction.environment == .production
            )
        }
        let isOriginalPaidAppOwner = LegacyPaidAppOwnership.isOriginalPaidAppOwner(
            originalAppVersion: record.originalAppVersion,
            originalPurchaseDate: record.originalPurchaseDate,
            isProduction: record.isProduction
        )
        if isOriginalPaidAppOwner {
            print("[StoreManager] Granting verified paid-app access (original build \(record.originalAppVersion))")
            if !usageTracker.hasUnlocked || usageTracker.isLegacyAccessClassificationPending {
                // Only announce access that is new to this person.
                showsEarlySupporterUnlock = true
            }
        }
        usageTracker.completeLegacyAccessClassification(
            isOriginalPaidAppOwner: isOriginalPaidAppOwner
        )
        defaults.set(true, forKey: Self.legacyClassificationFlagKey)
        hasVerifiedAppTransaction = true
    }

    // MARK: - TestFlight / Sandbox

    /// TestFlight (sandbox) installs can't see App Store purchases, so they
    /// unlock Unlimited for the launch (#307). Production and local StoreKit
    /// (`.xcode`) installs keep the paywall. When the AppTransaction can't be
    /// read, the current value stands (locked unless a check already passed).
    private func refreshBetaBuildAccess() async {
        guard let appTransaction = await Self.loadVerifiedAppTransaction(refresh: false) else { return }
        let isBetaBuild = UsageTracker.isBetaBuild(environment: appTransaction.environment)
        if isBetaBuild != usageTracker.hasBetaBuildAccess {
            print("[StoreManager] Beta build access: \(isBetaBuild) (\(appTransaction.environment.rawValue))")
        }
        usageTracker.setBetaBuildAccess(isBetaBuild)
    }

    /// The app's verified AppTransaction for this bundle, or nil when it can't
    /// be read or fails verification.
    private static func loadVerifiedAppTransaction(refresh: Bool) async -> AppTransaction? {
        do {
            let verification = refresh
                ? try await AppTransaction.refresh()
                : try await AppTransaction.shared
            guard case .verified(let appTransaction) = verification,
                  appTransaction.bundleID == Bundle.main.bundleIdentifier else {
                print("[StoreManager] App transaction failed verification (refresh: \(refresh))")
                return nil
            }
            return appTransaction
        } catch {
            print("[StoreManager] App transaction unavailable (refresh: \(refresh)): \(error)")
            return nil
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
        #if DEBUG
        if Self.debugFixture != nil {
            return Self.debugPrices[purchaseProduct].map { $0.formatted(.currency(code: "USD")) }
        }
        if debugEntitlementSeed != nil, !purchaseProduct.isSubscription { return "$49.99" }
        #endif
        return product(for: purchaseProduct)?.displayPrice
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
        #if DEBUG
        if debugEntitlementSeed != nil {
            // Same eligibility rule as a real purchase, without the App Store.
            guard purchaseProduct == VoxboardPurchaseProduct.lifetimeSwitchOffer(for: currentEntitlementProducts) else {
                errorMessage = String(localized: "This purchase is not available for your current access level.")
                return
            }
            usageTracker.applyVerifiedPurchase(purchaseProduct)
            debugEntitlementSeed = DebugEntitlementSeed(products: [purchaseProduct], willAutoRenew: true)
            await syncCurrentEntitlements()
            return
        }
        #endif
        purchasingProductID = purchaseProduct.rawValue
        defer { purchasingProductID = nil }
        #if DEBUG
        if Self.debugFixture != nil {
            debugPurchase(purchaseProduct)
            return
        }
        #endif
        // A new purchase replaces the last restore result, so its own errors show.
        restoreOutcome = nil
        // Persisted access can be stale after reinstall, refund, or a Family
        // Sharing change. Verify and reconcile before deciding which price applies.
        await verifyAppTransactionIfNeeded()
        await syncCurrentEntitlements()

        guard isEntitlementStateReady else {
            errorMessage = String(localized: "Could not verify purchase eligibility. Try Restore Purchases.")
            return
        }

        let isLifetimeSwitch = purchaseProduct == VoxboardPurchaseProduct.lifetimeSwitchOffer(for: currentEntitlementProducts)
        guard isLifetimeSwitch || usageTracker.purchaseOptions.contains(purchaseProduct) else {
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
                    AppMilestoneRecorder.shared.record(.purchaseDone, AppMilestoneLabels.plan(verifiedProduct))
                    if transaction.offer?.paymentMode == .freeTrial, let trialEnd = transaction.expirationDate {
                        AppMilestoneRecorder.shared.record(.trialStart)
                        Task { await TrialReminder.schedule(trialEndsAt: trialEnd) }
                    }
                    await transaction.finish()
                    await syncCurrentEntitlements(including: [verifiedProduct])
                    offerCancelFlowIfNeeded()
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
        restoreOutcome = nil
        defer { isRestoring = false }
        #if DEBUG
        if Self.debugFixture != nil {
            applyDebugFixture()
            offerCancelFlowIfNeeded()
            restoreOutcome = .restored
            return
        }
        #endif

        do {
            try await AppStore.sync()
            await refreshBetaBuildAccess()
            await verifyAppTransactionIfNeeded(isRestore: true)
            let restoredProducts = await syncCurrentEntitlements()
            offerCancelFlowIfNeeded()
            let outcome = PurchaseRestoreOutcome.resolve(
                foundEntitlements: !restoredProducts.isEmpty,
                hasEntitledAccess: usageTracker.hasEntitledUnlimitedAccess,
                isLegacyAccessClassificationPending: usageTracker.isLegacyAccessClassificationPending,
                hasBetaBuildAccess: usageTracker.hasBetaBuildAccess
            )
            if outcome == .restored { AppMilestoneRecorder.shared.record(.purchaseDone, "restored") }
            switch outcome {
            case .restored, .betaBuild, .failed:
                errorMessage = nil
            case .unverified:
                errorMessage = String(localized: "Could not verify your previous purchase. Please try again.")
            case .nothingFound:
                errorMessage = String(localized: "No Vox.md Unlimited purchase was found.")
            }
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

    /// App Group defaults are removed on uninstall, while StoreKit and shared
    /// family entitlements persist. Reconcile before quota-gated launch work.
    @discardableResult
    func syncCurrentEntitlements(
        including additionalProducts: [VoxboardPurchaseProduct] = []
    ) async -> [VoxboardPurchaseProduct] {
        #if DEBUG
        if Self.debugFixture != nil { return applyDebugFixture() }
        if let seed = debugEntitlementSeed {
            let expiry = seed.products.contains(where: \.isSubscription)
                ? Date().addingTimeInterval(30 * 86_400) : nil
            currentEntitlementProducts = seed.products
            subscriptionWillAutoRenew = seed.products.contains(where: \.isSubscription) ? seed.willAutoRenew : nil
            usageTracker.reconcileStoreEntitlements(seed.products, expirationDate: expiry)
            isEntitlementStateReady = true
            return seed.products
        }
        #endif
        var currentProducts = additionalProducts.filter { !$0.isSubscription }
        var expirationDates: [Date] = []
        var observations: [PurchaseEntitlementObservation] = []
        var renewing: RenewingSubscription?
        var willAutoRenew: Bool?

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
                if product.isSubscription {
                    var renews = transaction.expirationDate != nil
                    if let status = try? await self.product(for: product)?.subscription?.status.first,
                       case .verified(let info) = status.renewalInfo {
                        renews = info.willAutoRenew
                    }
                    willAutoRenew = (willAutoRenew ?? false) || renews
                }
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
        subscriptionWillAutoRenew = willAutoRenew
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

    #if DEBUG
    // MARK: - Debug store fixture

    /// DEBUG-only stand-in for the App Store, for e2e tests: a simulator app launched outside
    /// Xcode has no StoreKit catalog or account. `-VoxDebugStoreFixture subscriber` owns Yearly
    /// (renewing); `lifetimeRenewing` owns Yearly (renewing) and Lifetime. Purchases made on the
    /// paywall are recorded in memory only. `-VoxDebugResetLifetimeCancelNotice` forgets that the
    /// launch notice was dismissed.
    enum DebugFixture: String {
        case subscriber
        case lifetimeRenewing
    }

    static let debugFixture: DebugFixture? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-VoxDebugStoreFixture"),
              arguments.indices.contains(index + 1) else { return nil }
        return DebugFixture(rawValue: arguments[index + 1])
    }()

    static let debugPrices: [VoxboardPurchaseProduct: Decimal] = [
        .individualWeekly: 2.99, .individualYearly: 29.99, .individual: 49.99,
    ]

    /// Fixed and far in the future, so the dismissed notice is not "renewed again" on relaunch.
    private static let debugRenewalDate = Date(timeIntervalSince1970: 4_070_908_800)
    @ObservationIgnored private var debugOwnedProducts: Set<VoxboardPurchaseProduct>?

    @discardableResult
    private func applyDebugFixture() -> [VoxboardPurchaseProduct] {
        if debugOwnedProducts == nil {
            if ProcessInfo.processInfo.arguments.contains("-VoxDebugResetLifetimeCancelNotice") {
                lifetimeCancelNoticeStore.reset()
            }
            debugOwnedProducts = Self.debugFixture == .lifetimeRenewing ? [.individualYearly, .individual] : [.individualYearly]
        }
        let owned = debugOwnedProducts ?? []
        let products = VoxboardPurchaseProduct.allCases.filter { owned.contains($0) }
        renewingSubscription = owned.contains(.individualYearly)
            ? RenewingSubscription(productID: VoxboardPurchaseProduct.individualYearly.rawValue, renewalDate: Self.debugRenewalDate)
            : nil
        ownsLifetime = owned.contains(.individual)
        currentEntitlementProducts = products
        usageTracker.reconcileStoreEntitlements(products, expirationDate: Self.debugRenewalDate)
        hasVerifiedAppTransaction = true
        isEntitlementStateReady = true
        return products
    }

    private func debugPurchase(_ purchaseProduct: VoxboardPurchaseProduct) {
        applyDebugFixture()
        guard usageTracker.purchaseOptions.contains(purchaseProduct) else {
            errorMessage = String(localized: "This purchase is not available for your current access level.")
            return
        }
        errorMessage = nil
        debugOwnedProducts?.insert(purchaseProduct)
        applyDebugFixture()
        offerCancelFlowIfNeeded()
    }
    #endif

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
