import Foundation

/// The paid access granted to this installation and its shared app extensions.
public enum VoxboardAccessLevel: String, Codable, CaseIterable, Sendable {
    case free
    case individual
    case family

    public var hasUnlimitedAccess: Bool {
        self != .free
    }

    public var includesFamilySharing: Bool {
        self == .family
    }

    static func highest(_ lhs: Self, _ rhs: Self) -> Self {
        rank(lhs) >= rank(rhs) ? lhs : rhs
    }

    private static func rank(_ level: Self) -> Int {
        switch level {
        case .free: 0
        case .individual: 1
        case .family: 2
        }
    }
}

/// Store products that can grant Vox.md Unlimited access.
public enum VoxboardPurchaseProduct: String, CaseIterable, Sendable {
    /// The original individual lifetime unlock.
    case individual = "bontecou.Voxboard.unlock"
    /// A direct lifetime unlock that supports Apple's Family Sharing.
    case family = "bontecou.Voxboard.family"
    /// The discounted Family Sharing upgrade for existing individual owners.
    case familyUpgrade = "bontecou.Voxboard.familyUpgrade"

    case individualWeekly = "bontecou.Voxboard.individual.weekly"
    case individualYearly = "bontecou.Voxboard.individual.yearly"
    case familyWeekly = "bontecou.Voxboard.family.weekly"
    case familyYearly = "bontecou.Voxboard.family.yearly"

    public var isSubscription: Bool {
        switch self {
        case .individualWeekly, .individualYearly, .familyWeekly, .familyYearly: true
        default: false
        }
    }

    public var billingLabel: String {
        switch self {
        case .individualWeekly, .familyWeekly: String(localized: "per week")
        case .individualYearly, .familyYearly: String(localized: "per year")
        default: String(localized: "one time")
        }
    }

    public var grantedAccessLevel: VoxboardAccessLevel {
        switch self {
        case .individual, .individualWeekly, .individualYearly:
            .individual
        case .family, .familyUpgrade, .familyWeekly, .familyYearly:
            .family
        }
    }

    /// Products the app should present for the current access level.
    public static func purchaseOptions(for accessLevel: VoxboardAccessLevel) -> [Self] {
        switch accessLevel {
        case .free:
            [.individualWeekly, .individualYearly, .individual, .familyWeekly, .familyYearly, .family]
        case .individual:
            [.familyUpgrade]
        case .family:
            []
        }
    }

    /// The Lifetime a current subscriber can switch to: Lifetime for an
    /// individual plan, Family Lifetime for a Family plan. Lifetime is a
    /// one-time purchase, so Apple's subscription screen never lists it.
    /// Nil when the person already owns a one-time product or has no subscription.
    public static func lifetimeSwitchOffer(for entitlements: some Sequence<Self>) -> Self? {
        let products = Array(entitlements)
        guard !products.contains(where: { !$0.isSubscription }) else { return nil }
        let subscriptions = products.filter(\.isSubscription)
        guard !subscriptions.isEmpty else { return nil }
        return subscriptions.contains { $0.grantedAccessLevel == .family } ? .family : .individual
    }

    public static func strongest(in products: some Sequence<Self>) -> Self? {
        products.max { productPriority($0) < productPriority($1) }
    }

    private static func productPriority(_ product: Self) -> Int {
        switch product {
        case .individualWeekly: 1
        case .individualYearly: 2
        case .individual: 3
        case .familyWeekly: 4
        case .familyYearly: 5
        case .familyUpgrade: 6
        case .family: 7
        }
    }
}

/// Privacy-safe StoreKit evidence retained for support diagnostics. It never
/// contains an Apple Account identifier, transaction identifier, or purchase date.
public struct PurchaseEntitlementObservation: Codable, Equatable, Sendable {
    public var productID: String
    public var isVerified: Bool
    public var isRecognized: Bool
    public var isRevoked: Bool
    public var isUpgraded: Bool
    public var ownershipType: String
    public var environment: String
    public var verificationError: String?

    public init(
        productID: String,
        isVerified: Bool,
        isRecognized: Bool,
        isRevoked: Bool,
        isUpgraded: Bool,
        ownershipType: String,
        environment: String,
        verificationError: String? = nil
    ) {
        self.productID = productID
        self.isVerified = isVerified
        self.isRecognized = isRecognized
        self.isRevoked = isRevoked
        self.isUpgraded = isUpgraded
        self.ownershipType = ownershipType
        self.environment = environment
        self.verificationError = verificationError
    }
}

public struct PurchaseRestoreDiagnostics: Codable, Equatable, Sendable {
    public var platform: String
    public var syncSucceeded: Bool
    public var syncError: String?
    public var requestedProductIDs: [String]
    public var loadedProductIDs: [String]
    public var storefrontCountryCode: String?
    public var observations: [PurchaseEntitlementObservation]

    public init(
        platform: String,
        syncSucceeded: Bool,
        syncError: String? = nil,
        requestedProductIDs: [String],
        loadedProductIDs: [String],
        storefrontCountryCode: String? = nil,
        observations: [PurchaseEntitlementObservation]
    ) {
        self.platform = platform
        self.syncSucceeded = syncSucceeded
        self.syncError = syncError
        self.requestedProductIDs = requestedProductIDs.sorted()
        self.loadedProductIDs = loadedProductIDs.sorted()
        self.storefrontCountryCode = storefrontCountryCode
        self.observations = observations.sorted { lhs, rhs in
            if lhs.productID == rhs.productID {
                return lhs.ownershipType < rhs.ownershipType
            }
            return lhs.productID < rhs.productID
        }
    }

    public var summary: String {
        let entitlementSummary = observations.map { observation in
            [
                observation.productID,
                observation.isVerified ? "verified" : "unverified",
                observation.isRecognized ? "recognized" : "unknown",
                observation.isRevoked ? "revoked" : "active",
                observation.isUpgraded ? "upgraded" : "current",
                observation.ownershipType,
                observation.environment,
                observation.verificationError.map { "error=\($0)" },
            ]
            .compactMap { $0 }
            .joined(separator: ",")
        }
        return [
            "platform=\(platform)",
            "sync=\(syncSucceeded ? "success" : "failure")",
            syncError.map { "syncError=\($0)" },
            "storefront=\(storefrontCountryCode ?? "unknown")",
            "requested=[\(requestedProductIDs.joined(separator: ","))]",
            "loaded=[\(loadedProductIDs.joined(separator: ","))]",
            "entitlements=[\(entitlementSummary.joined(separator: ";"))]",
        ]
        .compactMap { $0 }
        .joined(separator: " ")
    }
}

/// What Restore Purchases found. Every restore ends in one of these, and the
/// store managers always show it (#307): a restore must never end silently.
public enum PurchaseRestoreOutcome: Equatable, Sendable {
    /// A purchase or subscription is active after the restore.
    case restored
    /// Nothing was found, but this TestFlight/sandbox build unlocks Unlimited
    /// anyway. App Store purchases are not visible to beta builds.
    case betaBuild
    /// The App Store has no Vox.md Unlimited purchase for this account.
    case nothingFound
    /// Older access could not be verified yet; trying again may help.
    case unverified
    /// The App Store sync itself failed.
    case failed(String)

    public static func resolve(
        foundEntitlements: Bool,
        hasEntitledAccess: Bool,
        isLegacyAccessClassificationPending: Bool,
        hasBetaBuildAccess: Bool
    ) -> PurchaseRestoreOutcome {
        if foundEntitlements || (hasEntitledAccess && !isLegacyAccessClassificationPending) {
            return .restored
        }
        if hasBetaBuildAccess { return .betaBuild }
        return isLegacyAccessClassificationPending ? .unverified : .nothingFound
    }

    /// The outcome is good news; failures are also kept in `errorMessage`.
    public var isSuccess: Bool {
        switch self {
        case .restored, .betaBuild: true
        case .nothingFound, .unverified, .failed: false
        }
    }
}

/// Whether a subscription's date reads "Ends" (auto-renew turned off) or
/// "Renews". Unknown renewal status keeps the "Renews" wording.
public enum SubscriptionDateKind: Equatable, Sendable {
    case renews, ends

    public init(willAutoRenew: Bool?) {
        self = willAutoRenew == false ? .ends : .renews
    }
}

/// After a Lifetime purchase, whether to ask the person to cancel the
/// subscription that still bills them. Only when one still renews; unknown
/// renewal status counts as renewing so nobody keeps paying unseen.
public enum LifetimeCancelPrompt {
    public static func shouldPrompt(hadSubscription: Bool, willAutoRenew: Bool?) -> Bool {
        hadSubscription && willAutoRenew != false
    }
}
