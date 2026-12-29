import XCTest
@testable import VoxboardShared

final class LifetimeSubscriptionCancellationTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "LifetimeSubscriptionCancellationTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func renewing(_ date: Date) -> RenewingSubscription {
        RenewingSubscription(productID: VoxboardPurchaseProduct.individualYearly.rawValue, renewalDate: date)
    }

    func testSubscriberBuyingLifetimeIsWarnedAndOfferedTheCancelFlow() {
        let sub = renewing(Date(timeIntervalSince1970: 1_000))
        XCTAssertTrue(LifetimeSubscriptionCancellation.warnsBeforePurchase(buying: .individual, renewing: sub))
        XCTAssertTrue(LifetimeSubscriptionCancellation.warnsBeforePurchase(buying: .family, renewing: sub))
        XCTAssertFalse(LifetimeSubscriptionCancellation.warnsBeforePurchase(buying: .individualYearly, renewing: sub))
        XCTAssertFalse(LifetimeSubscriptionCancellation.warnsBeforePurchase(buying: .individual, renewing: nil))
        XCTAssertTrue(LifetimeSubscriptionCancellation.offersCancelFlow(ownsLifetime: true, renewing: sub))
        XCTAssertFalse(LifetimeSubscriptionCancellation.offersCancelFlow(ownsLifetime: false, renewing: sub))
        XCTAssertFalse(LifetimeSubscriptionCancellation.offersCancelFlow(ownsLifetime: true, renewing: nil))
    }

    func testLaunchNoticeShowsOnceUntilTheSubscriptionRenewsAgain() {
        let store = LifetimeCancelNoticeStore(defaults: defaults)
        let first = renewing(Date(timeIntervalSince1970: 1_000))
        XCTAssertTrue(store.shouldShow(ownsLifetime: true, renewing: first))
        store.dismiss(renewing: first)
        XCTAssertFalse(store.shouldShow(ownsLifetime: true, renewing: first))
        XCTAssertTrue(store.shouldShow(ownsLifetime: true, renewing: renewing(Date(timeIntervalSince1970: 2_000))))
    }

    func testNoNoticeWithoutLifetimeOrRenewal() {
        let store = LifetimeCancelNoticeStore(defaults: defaults)
        XCTAssertFalse(store.shouldShow(ownsLifetime: false, renewing: renewing(Date())))
        XCTAssertFalse(store.shouldShow(ownsLifetime: true, renewing: nil))
    }

    func testLifetimeOwnerNeverSeesSubscriptionOffers() {
        let tracker = UsageTracker(defaults: defaults)
        tracker.reconcileStoreEntitlements([.individual])
        XCTAssertTrue(tracker.ownsLifetimeAccess)
        XCTAssertEqual(tracker.purchaseOptions, [.familyUpgrade])
        tracker.reconcileStoreEntitlements([.family])
        XCTAssertTrue(tracker.purchaseOptions.isEmpty)

        let subscriber = UsageTracker(defaults: defaults)
        subscriber.reconcileStoreEntitlements([.individualYearly], expirationDate: Date().addingTimeInterval(86_400))
        XCTAssertFalse(subscriber.ownsLifetimeAccess)
        XCTAssertTrue(subscriber.purchaseOptions.contains(.individual))
    }

    func testRemovingSubscriptionOffers() {
        let all = VoxboardPurchaseProduct.purchaseOptions(for: .free)
        XCTAssertEqual(
            LifetimeSubscriptionCancellation.removingSubscriptionOffers(from: all, ownsLifetime: true),
            [.individual, .family]
        )
        XCTAssertEqual(LifetimeSubscriptionCancellation.removingSubscriptionOffers(from: all, ownsLifetime: false), all)
    }
}
