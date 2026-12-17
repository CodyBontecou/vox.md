import Foundation
import StoreKit

/// A subscription on the Apple Account that will renew again.
public struct RenewingSubscription: Equatable, Sendable {
    public var productID: String
    /// End of the current period: the next renewal happens then.
    public var renewalDate: Date?

    public init(productID: String, renewalDate: Date?) {
        self.productID = productID
        self.renewalDate = renewalDate
    }
}

/// Decides when a Lifetime owner must be asked to cancel a subscription that is
/// still renewing (#519). Apple does not let an app cancel for the person, so the
/// app opens Apple's cancel flow and says Lifetime access is active either way.
public enum LifetimeSubscriptionCancellation {
    /// Buying Lifetime now would leave a renewing subscription behind: warn first.
    public static func warnsBeforePurchase(
        buying product: VoxboardPurchaseProduct,
        renewing: RenewingSubscription?
    ) -> Bool {
        renewing != nil && !product.isSubscription
    }

    /// Open Apple's cancel flow right after a Lifetime purchase or Restore.
    public static func offersCancelFlow(
        ownsLifetime: Bool,
        renewing: RenewingSubscription?
    ) -> Bool {
        ownsLifetime && renewing != nil
    }

    /// The renewing subscription behind a verified current entitlement, if it
    /// will renew and the person paid for it themselves (a Family Sharing
    /// subscription belongs to the organizer, who cannot be asked from here).
    public static func renewingSubscription(for transaction: Transaction) async -> RenewingSubscription? {
        guard let product = VoxboardPurchaseProduct(rawValue: transaction.productID), product.isSubscription,
              transaction.ownershipType == .purchased,
              transaction.revocationDate == nil,
              let status = await transaction.subscriptionStatus,
              case .verified(let renewalInfo) = status.renewalInfo,
              renewalInfo.willAutoRenew else { return nil }
        switch status.state {
        case .subscribed, .inGracePeriod, .inBillingRetryPeriod:
            return RenewingSubscription(productID: transaction.productID, renewalDate: transaction.expirationDate)
        default:
            return nil
        }
    }

    /// Lifetime owners never see subscription offers.
    public static func removingSubscriptionOffers(
        from options: [VoxboardPurchaseProduct],
        ownsLifetime: Bool
    ) -> [VoxboardPurchaseProduct] {
        ownsLifetime ? options.filter { !$0.isSubscription } : options
    }
}

/// Remembers the launch notice was dismissed, so it is shown once. It returns
/// only when the subscription renewed again (a later renewal date).
public struct LifetimeCancelNoticeStore {
    private static let dismissedKey = "lifetimeCancelNoticeDismissedRenewalV1"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func shouldShow(ownsLifetime: Bool, renewing: RenewingSubscription?) -> Bool {
        guard ownsLifetime, let renewing else { return false }
        guard let dismissed = defaults.object(forKey: Self.dismissedKey) as? Date else { return true }
        guard let renewalDate = renewing.renewalDate else { return false }
        return renewalDate > dismissed
    }

    /// Forgets a dismissal (DEBUG e2e launches).
    public func reset() {
        defaults.removeObject(forKey: Self.dismissedKey)
    }

    public func dismiss(renewing: RenewingSubscription?) {
        defaults.set(renewing?.renewalDate ?? Date(), forKey: Self.dismissedKey)
        // Written through now: the app can be killed right after the person answers.
        defaults.synchronize()
    }
}
