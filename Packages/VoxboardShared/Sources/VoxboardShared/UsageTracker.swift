import Foundation
import StoreKit

/// Tracks transcription and successful-Capture usage, plus shared paid access.
/// Transcription and UI mirrors live
/// in App Group defaults; authoritative Capture accounting is coordinated by
/// `CaptureDeliveryUsageStore` within the app's local data.
@Observable
public final class UsageTracker {

    // MARK: - Constants

    #if DEBUG
    /// `-VoxScreenshotUnlocked` (DEBUG only): see `accessLevel`.
    static let debugScreenshotUnlocked = ProcessInfo.processInfo.arguments.contains("-VoxScreenshotUnlocked")
    /// In-memory unlock for this process only (screenshots and QA). It never
    /// reaches the App Group: `persist()` writes `entitledAccessLevel`, so the
    /// keyboard extension and later launches keep the real entitlement.
    var debugForcesUnlockedAccess = UsageTracker.debugScreenshotUnlocked
    #endif

    // MARK: - TestFlight / sandbox builds

    /// App Group mirror of `hasBetaBuildAccess`, for the keyboard and other
    /// extensions, which can't read the app's AppTransaction cheaply.
    static let betaBuildAccessKey = "betaBuildAccessV1"
    /// Extensions trust the mirror; the app only trusts this launch's check.
    private static let isAppExtension = Bundle.main.bundleURL.pathExtension == "appex"
    /// This process's own beta-build check, once the store manager has run it.
    /// nil until then, so a stale mirror (e.g. an App Store install over a
    /// TestFlight one) never unlocks the app itself.
    static var processBetaBuildAccess: Bool?

    /// TestFlight and other sandbox installs unlock Unlimited (#307). App Store
    /// purchases are invisible in the sandbox, so paying testers would
    /// otherwise be stuck behind the paywall. Set each launch from the signed
    /// AppTransaction environment; it never becomes a real entitlement and is
    /// not persisted as one, so production builds are unaffected.
    public private(set) var hasBetaBuildAccess = false

    /// Unlimited comes only from the beta build, not from a purchase.
    public var hasBetaBuildAccessOnly: Bool {
        hasBetaBuildAccess && !hasEntitledUnlimitedAccess
    }

    /// Paid access from a purchase, subscription or the original paid app,
    /// ignoring beta-build and DEBUG unlocks.
    public var hasEntitledUnlimitedAccess: Bool { entitledAccessLevel.hasUnlimitedAccess }

    /// Transcription minutes are no longer metered on their own: a voice note
    /// counts as one of the free notes below.
    public static let freeMinutesLimit: Double = 0
    /// Free notes (voice, typed or shared, from the app) before a plan is
    /// needed, for an install that never had paid access. The paid trial is
    /// StoreKit's; this only lets someone save real notes before they see it.
    /// `CaptureDeliveryUsageStore` is the authoritative count.
    public static let freeCaptureLimit: Int = 3
    private static let usageSecondsKey = "totalTranscriptionSeconds"
    private static let usageReceiptBaselineKey = "transcriptionUsageReceiptBaselineV1"
    private static let usageReceiptsKey = "transcriptionUsageReceiptsV1"
    static let hasUnlockedKey = "hasUnlocked"
    static let accessLevelKey = "unlimitedAccessLevelV1"
    private static let permanentAccessLevelKey = "permanentUnlimitedAccessLevelV1"
    private static let legacyAccessClassificationPendingKey = "legacyUnlimitedAccessClassificationPendingV1"

    // MARK: - Observable State

    public var totalSecondsUsed: Double = 0
    public var successfulCapturesUsed: Int = 0
    private var storedAccessLevel: VoxboardAccessLevel = .free
    private var storeAccessExpiration: Date?
    private var lifetimeStoreAccess: VoxboardAccessLevel = .free
    private static let lifetimeStoreAccessKey = "lifetimeStoreAccessV1"
    private static let storeAccessExpirationKey = "storeAccessExpirationV1"
    static let hasHadUnlimitedAccessKey = "hasHadUnlimitedAccessV1"

    /// True once this installation has had paid access (a trial, subscription
    /// or purchase), or StoreKit shows an ended subscription. Never cleared, so
    /// an expired user can be told apart from one who never had access.
    public private(set) var hasHadUnlimitedAccess = false

    /// The trial or subscription has ended: the app opens read-only (Library
    /// readable, Speak locked, "See plans" opens the paywall) instead of the
    /// first-run onboarding paywall gate.
    public var hasAccessEnded: Bool { !hasUnlocked && hasHadUnlimitedAccess }

    public var accessLevel: VoxboardAccessLevel {
        #if DEBUG
        // App Store screenshots: show the unlocked app for this launch only.
        // Nothing is purchased or persisted, and Release builds ignore the flag.
        if debugForcesUnlockedAccess {
            return VoxboardAccessLevel.highest(entitledAccessLevel, .individual)
        }
        #endif
        if hasBetaBuildAccess {
            return VoxboardAccessLevel.highest(entitledAccessLevel, .individual)
        }
        return entitledAccessLevel
    }

    /// The real entitlement, without the DEBUG screenshot override. Everything that
    /// is written to defaults derives from this, never from `accessLevel`.
    private var entitledAccessLevel: VoxboardAccessLevel {
        if let storeAccessExpiration, storeAccessExpiration <= Date() {
            return VoxboardAccessLevel.highest(permanentAccessLevel, lifetimeStoreAccess)
        }
        return storedAccessLevel
    }
    public private(set) var isLegacyAccessClassificationPending = false
    /// Renewal/expiry date of the current StoreKit subscription, if any.
    public var subscriptionExpirationDate: Date? { storeAccessExpiration }
    public private(set) var hasCurrentIndividualStoreEntitlement = false

    private let defaults: UserDefaults?
    private var permanentAccessLevel: VoxboardAccessLevel = .free

    // MARK: - Derived

    /// Source-compatible paid-state check used throughout the app and extensions.
    public var hasUnlocked: Bool { accessLevel.hasUnlimitedAccess }
    /// Permanent access that does not depend on a StoreKit entitlement, e.g.
    /// for owners of the original paid app. Persisted, so it works offline.
    public var hasGrandfatheredAccess: Bool { permanentAccessLevel.hasUnlimitedAccess }
    public var hasFamilyAccess: Bool { accessLevel.includesFamilySharing }
    /// Entitled to Unlimited without Family: the paywall shows an unlocked
    /// status card (including for a restored or 2.x lifetime unlock).
    public var showsUnlockedStatus: Bool { hasUnlocked && !hasFamilyAccess }
    public var isEligibleForFamilyUpgrade: Bool {
        accessLevel == .individual
            && (permanentAccessLevel == .individual || hasCurrentIndividualStoreEntitlement)
    }
    /// Owns a permanent purchase (Lifetime, or the original paid app).
    public var ownsLifetimeAccess: Bool {
        lifetimeStoreAccess.hasUnlimitedAccess || permanentAccessLevel.hasUnlimitedAccess
    }
    public var purchaseOptions: [VoxboardPurchaseProduct] {
        // Lifetime owners never see subscription offers (#519).
        LifetimeSubscriptionCancellation.removingSubscriptionOffers(
            from: unfilteredPurchaseOptions, ownsLifetime: ownsLifetimeAccess
        )
    }
    private var unfilteredPurchaseOptions: [VoxboardPurchaseProduct] {
        if accessLevel == .individual {
            if isEligibleForFamilyUpgrade { return [.familyUpgrade] }
            return isLegacyAccessClassificationPending ? [] : VoxboardPurchaseProduct.purchaseOptions(for: .free)
        }
        guard !isLegacyAccessClassificationPending else { return [] }
        return VoxboardPurchaseProduct.purchaseOptions(for: accessLevel)
    }
    public var minutesUsed: Double { totalSecondsUsed / 60.0 }
    public var secondsRemaining: Double { max(0, Self.freeMinutesLimit * 60 - totalSecondsUsed) }
    public var minutesRemaining: Double { secondsRemaining / 60.0 }
    public var capturesRemaining: Int { max(0, Self.freeCaptureLimit - successfulCapturesUsed) }

    /// The free notes are for installs that never had paid access. Once a
    /// trial, subscription or purchase existed (even ended), the app is paid
    /// or read-only, never back on free notes.
    public var isEligibleForFreeNotes: Bool {
        !hasUnlocked && !hasHadUnlimitedAccess
    }

    /// Free notes this install can still save; 0 when it has (or had) paid access.
    public var freeNotesRemaining: Int {
        isEligibleForFreeNotes ? capturesRemaining : 0
    }

    public var hasFreeNotesRemaining: Bool { freeNotesRemaining > 0 }

    /// Recording and transcribing in the app need paid access or a free note.
    /// The keyboard and the Watch stay paid-only (`hasUnlocked`).
    public var isAtLimit: Bool {
        !hasUnlocked && !hasFreeNotesRemaining
    }

    /// Capture needs the same access as recording in the app.
    public var isCaptureAtLimit: Bool {
        !hasUnlocked && !hasFreeNotesRemaining
    }

    /// 0…1 fraction of free transcription consumed.
    public var fractionUsed: Double {
        Self.freeMinutesLimit > 0 ? min(1.0, totalSecondsUsed / (Self.freeMinutesLimit * 60)) : 1
    }

    /// 0…1 fraction of the free notes used.
    public var captureFractionUsed: Double {
        Self.freeCaptureLimit > 0 ? min(1.0, Double(successfulCapturesUsed) / Double(Self.freeCaptureLimit)) : 1
    }

    // MARK: - Init

    public init(defaults: UserDefaults? = AppConstants.sharedDefaults) {
        self.defaults = defaults
        reload()
    }

    // MARK: - Mutation

    /// Add `seconds` to the cumulative counter. A queued delivery ID makes the
    /// write idempotent across retry/relaunch; legacy and interactive callers
    /// can continue to omit it.
    public func addUsage(seconds: Double, deliveryID: UUID? = nil) {
        guard let defaults else {
            totalSecondsUsed += seconds
            persist()
            return
        }
        guard let deliveryID else {
            totalSecondsUsed += seconds
            if defaults.object(forKey: Self.usageReceiptBaselineKey) != nil {
                // Once the idempotent ledger exists, unidentified interactive
                // and Watch usage belongs in its baseline; otherwise reload
                // would reconstruct from an older baseline and lose it.
                defaults.set(
                    defaults.double(forKey: Self.usageReceiptBaselineKey) + seconds,
                    forKey: Self.usageReceiptBaselineKey
                )
            }
            persist()
            return
        }

        var receipts = defaults.dictionary(forKey: Self.usageReceiptsKey) as? [String: Double] ?? [:]
        let key = deliveryID.uuidString.lowercased()
        guard receipts[key] == nil else { return }
        let baseline: Double
        if defaults.object(forKey: Self.usageReceiptBaselineKey) == nil {
            baseline = totalSecondsUsed
            defaults.set(baseline, forKey: Self.usageReceiptBaselineKey)
        } else {
            baseline = defaults.double(forKey: Self.usageReceiptBaselineKey)
        }
        receipts[key] = seconds
        // Persist the receipt ledger first. If the process exits before the
        // mirrored total write, reload derives the exact value from this ledger.
        defaults.set(receipts, forKey: Self.usageReceiptsKey)
        totalSecondsUsed = baseline + receipts.values.reduce(0, +)
        persist()
    }

    /// Preserve the original unlock behavior for paid-app migrations and callers
    /// that granted lifetime individual access before access levels were introduced.
    public func unlock() {
        grantPermanentIndividualAccess()
    }

    /// Grants grandfathered access that does not depend on a StoreKit entitlement.
    public func grantPermanentIndividualAccess() {
        permanentAccessLevel = VoxboardAccessLevel.highest(permanentAccessLevel, .individual)
        storedAccessLevel = VoxboardAccessLevel.highest(entitledAccessLevel, .individual)
        isLegacyAccessClassificationPending = false
        persist()
    }

    /// Completes classification of the entitlement Boolean used by older builds.
    /// Only confirmed owners of the original paid app receive permanent access;
    /// StoreKit purchasers remain governed by their current transaction.
    public func completeLegacyAccessClassification(isOriginalPaidAppOwner: Bool) {
        if isOriginalPaidAppOwner {
            permanentAccessLevel = VoxboardAccessLevel.highest(permanentAccessLevel, .individual)
            storedAccessLevel = VoxboardAccessLevel.highest(entitledAccessLevel, .individual)
        }
        isLegacyAccessClassificationPending = false
        persist()
    }

    /// Applies a newly verified transaction immediately. Launch and restore flows
    /// should subsequently reconcile against `Transaction.currentEntitlements`.
    public func applyVerifiedPurchase(_ product: VoxboardPurchaseProduct) {
        // Subscription access must include its verified expiration via reconciliation.
        guard !product.isSubscription else { return }
        storedAccessLevel = VoxboardAccessLevel.highest(entitledAccessLevel, product.grantedAccessLevel)
        if product == .individual {
            hasCurrentIndividualStoreEntitlement = true
        }
        persist()
    }

    /// Grants or removes TestFlight/sandbox access for this launch (see
    /// `hasBetaBuildAccess`) and mirrors it for extensions. Only the store
    /// manager calls this, from a verified AppTransaction.
    public func setBetaBuildAccess(_ granted: Bool) {
        hasBetaBuildAccess = granted
        Self.processBetaBuildAccess = granted
        defaults?.set(granted, forKey: Self.betaBuildAccessKey)
    }

    /// True when the signed AppTransaction comes from a sandbox install:
    /// TestFlight, or a development build without a local StoreKit file.
    /// Local StoreKit testing (`.xcode`) and the App Store (`.production`)
    /// keep the paywall.
    public static func isBetaBuild(environment: AppStore.Environment) -> Bool {
        environment == .sandbox
    }

    /// Records StoreKit evidence of an earlier subscription or trial (e.g. an
    /// expired transaction after a reinstall cleared the App Group).
    public func recordPreviousUnlimitedAccess() {
        guard !hasHadUnlimitedAccess else { return }
        hasHadUnlimitedAccess = true
        persist()
    }

    /// Replaces StoreKit-derived access with the complete current entitlement set,
    /// while retaining access granted to owners of the original paid app.
    public func reconcileStoreEntitlements(
        _ products: some Sequence<VoxboardPurchaseProduct>,
        expirationDate: Date? = nil
    ) {
        let currentProducts = products.filter {
            !$0.isSubscription || (expirationDate.map { $0 > Date() } ?? false)
        }
        hasCurrentIndividualStoreEntitlement = currentProducts.contains(.individual)
        lifetimeStoreAccess = currentProducts.filter { !$0.isSubscription }.reduce(.free) {
            VoxboardAccessLevel.highest($0, $1.grantedAccessLevel)
        }
        let storeAccess = currentProducts.reduce(VoxboardAccessLevel.free) { level, product in
            VoxboardAccessLevel.highest(level, product.grantedAccessLevel)
        }
        let reconciledAccess = VoxboardAccessLevel.highest(permanentAccessLevel, storeAccess)
        if isLegacyAccessClassificationPending,
           entitledAccessLevel == .individual,
           reconciledAccess == .free {
            // Preserve the old entitlement provisionally if the receipt is not
            // available yet. A completed modern-app classification will clear it.
        } else {
            storedAccessLevel = reconciledAccess
        }
        storeAccessExpiration = expirationDate
        persist()
    }

    /// Re-read values from disk (call when the app becomes active to pick up any
    /// changes written by the keyboard extension).
    public func reload() {
        if let defaults,
           defaults.object(forKey: Self.usageReceiptBaselineKey) != nil {
            let baseline = defaults.double(forKey: Self.usageReceiptBaselineKey)
            let receipts = defaults.dictionary(forKey: Self.usageReceiptsKey) as? [String: Double] ?? [:]
            totalSecondsUsed = baseline + receipts.values.reduce(0, +)
        } else {
            totalSecondsUsed = defaults?.double(forKey: Self.usageSecondsKey) ?? 0
        }
        let mirroredCaptures = defaults?.integer(
            forKey: AppConstants.captureUsageMirrorKey
        ) ?? 0
        successfulCapturesUsed = mirroredCaptures

        storeAccessExpiration = defaults?.object(forKey: Self.storeAccessExpirationKey) as? Date
        lifetimeStoreAccess = Self.persistedAccessLevel(forKey: Self.lifetimeStoreAccessKey, defaults: defaults) ?? .free
        permanentAccessLevel = Self.persistedAccessLevel(
            forKey: Self.permanentAccessLevelKey,
            defaults: defaults
        ) ?? .free
        isLegacyAccessClassificationPending = defaults?.bool(
            forKey: Self.legacyAccessClassificationPendingKey
        ) ?? false
        hasHadUnlimitedAccess = defaults?.bool(forKey: Self.hasHadUnlimitedAccessKey) ?? false
        if Self.isAppExtension {
            hasBetaBuildAccess = Self.processBetaBuildAccess
                ?? defaults?.bool(forKey: Self.betaBuildAccessKey) ?? false
        }

        if let persistedLevel = Self.persistedAccessLevel(
            forKey: Self.accessLevelKey,
            defaults: defaults
        ) {
            storedAccessLevel = VoxboardAccessLevel.highest(permanentAccessLevel, persistedLevel)
        } else if defaults?.bool(forKey: Self.hasUnlockedKey) == true {
            // `hasUnlocked` represented both the original paid app and StoreKit
            // purchasers. Keep access while StoreManager classifies its source.
            storedAccessLevel = .individual
            isLegacyAccessClassificationPending = true
            persist()
        } else {
            storedAccessLevel = permanentAccessLevel
        }
        // Builds before this flag still left evidence: a stored subscription
        // expiration or a paid access level.
        if !hasHadUnlimitedAccess, storeAccessExpiration != nil || storedAccessLevel.hasUnlimitedAccess {
            hasHadUnlimitedAccess = true
            defaults?.set(true, forKey: Self.hasHadUnlimitedAccessKey)
        }
    }

    // MARK: - Fast static check (no @Observable overhead)

    /// Cheap check suitable for use in the keyboard extension without creating a
    /// full `UsageTracker` instance.
    public static var staticIsAtLimit: Bool {
        #if DEBUG
        // Same in-process unlock as `accessLevel`, so a DEBUG QA run can
        // deliver captures (the capture quota reads this, not `accessLevel`).
        if debugScreenshotUnlocked { return false }
        #endif
        return isAtLimit(defaults: AppConstants.sharedDefaults, readsBetaBuildMirror: isAppExtension)
    }

    /// Cheap check for `CaptureDeliveryUsageStore`: true while this install
    /// never had paid access, so its captures (voice included) count against
    /// the free notes. Ended trials and subscriptions get no free notes.
    public static var staticIsEligibleForFreeNotes: Bool {
        !(AppConstants.sharedDefaults?.bool(forKey: hasHadUnlimitedAccessKey) ?? false)
    }

    static func isAtLimit(defaults: UserDefaults?, readsBetaBuildMirror: Bool) -> Bool {
        let betaBuildAccess = processBetaBuildAccess
            ?? (readsBetaBuildMirror && (defaults?.bool(forKey: betaBuildAccessKey) ?? false))
        if betaBuildAccess { return false }
        if let expiration = defaults?.object(forKey: storeAccessExpirationKey) as? Date,
           expiration <= Date() {
            let permanent = persistedAccessLevel(forKey: permanentAccessLevelKey, defaults: defaults) ?? .free
            let lifetime = persistedAccessLevel(forKey: lifetimeStoreAccessKey, defaults: defaults) ?? .free
            return !VoxboardAccessLevel.highest(permanent, lifetime).hasUnlimitedAccess
        }
        return !(defaults?.bool(forKey: hasUnlockedKey) ?? false)
    }

    // MARK: - Private

    private static func persistedAccessLevel(
        forKey key: String,
        defaults: UserDefaults?
    ) -> VoxboardAccessLevel? {
        guard let rawValue = defaults?.string(forKey: key) else { return nil }
        return VoxboardAccessLevel(rawValue: rawValue)
    }

    private func persist() {
        defaults?.set(totalSecondsUsed, forKey: Self.usageSecondsKey)
        defaults?.set(storedAccessLevel.rawValue, forKey: Self.accessLevelKey)
        defaults?.set(storeAccessExpiration, forKey: Self.storeAccessExpirationKey)
        defaults?.set(lifetimeStoreAccess.rawValue, forKey: Self.lifetimeStoreAccessKey)
        defaults?.set(permanentAccessLevel.rawValue, forKey: Self.permanentAccessLevelKey)
        defaults?.set(
            isLegacyAccessClassificationPending,
            forKey: Self.legacyAccessClassificationPendingKey
        )
        // Keep the legacy mirror for extensions and older app builds. It mirrors the
        // real entitlement: a DEBUG in-memory unlock must not leak into it.
        let persistedUnlocked = entitledAccessLevel.hasUnlimitedAccess
        defaults?.set(persistedUnlocked, forKey: Self.hasUnlockedKey)
        if persistedUnlocked || storeAccessExpiration != nil { hasHadUnlimitedAccess = true }
        if hasHadUnlimitedAccess {
            defaults?.set(true, forKey: Self.hasHadUnlimitedAccessKey)
        }
    }
}
