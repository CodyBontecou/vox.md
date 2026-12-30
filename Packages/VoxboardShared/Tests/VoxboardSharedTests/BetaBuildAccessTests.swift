import StoreKit
import XCTest
@testable import VoxboardShared

/// TestFlight / sandbox installs unlock Unlimited; App Store installs keep the
/// paywall, and Restore always has a result (#307).
final class BetaBuildAccessTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "BetaBuildAccessTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        UsageTracker.processBetaBuildAccess = nil
    }

    override func tearDown() {
        UsageTracker.processBetaBuildAccess = nil
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testOnlySandboxEnvironmentIsABetaBuild() {
        XCTAssertTrue(UsageTracker.isBetaBuild(environment: .sandbox))
        XCTAssertFalse(UsageTracker.isBetaBuild(environment: .production))
        // Local StoreKit testing keeps the paywall so purchase flows stay testable.
        XCTAssertFalse(UsageTracker.isBetaBuild(environment: .xcode))
    }

    func testProductionBuildKeepsPaywallForNonPurchasers() {
        defaults.set(UsageTracker.freeCaptureLimit, forKey: AppConstants.captureUsageMirrorKey)
        let tracker = UsageTracker(defaults: defaults)
        tracker.setBetaBuildAccess(false)
        XCTAssertFalse(tracker.hasUnlocked)
        XCTAssertTrue(tracker.isAtLimit)
        XCTAssertTrue(tracker.isCaptureAtLimit)
        XCTAssertFalse(tracker.hasBetaBuildAccessOnly)
        XCTAssertTrue(UsageTracker.isAtLimit(defaults: defaults, readsBetaBuildMirror: false))
        XCTAssertTrue(UsageTracker.isAtLimit(defaults: defaults, readsBetaBuildMirror: true))
    }

    func testBetaBuildUnlocksWithoutBecomingAnEntitlement() {
        let tracker = UsageTracker(defaults: defaults)
        tracker.setBetaBuildAccess(true)
        XCTAssertTrue(tracker.hasUnlocked)
        XCTAssertFalse(tracker.isAtLimit)
        XCTAssertFalse(tracker.isCaptureAtLimit)
        XCTAssertEqual(tracker.accessLevel, .individual)
        XCTAssertTrue(tracker.hasBetaBuildAccessOnly)
        XCTAssertFalse(tracker.hasEntitledUnlimitedAccess)
        XCTAssertFalse(tracker.hasAccessEnded)
        // Testers can still try sandbox purchases.
        XCTAssertFalse(tracker.purchaseOptions.isEmpty)
        // Nothing paid is persisted: an App Store install over the beta, which
        // has not run its own check yet, starts locked.
        tracker.reconcileStoreEntitlements([])
        XCTAssertFalse(defaults.bool(forKey: UsageTracker.hasUnlockedKey))
        XCTAssertFalse(defaults.bool(forKey: UsageTracker.hasHadUnlimitedAccessKey))
        UsageTracker.processBetaBuildAccess = nil
        let relaunched = UsageTracker(defaults: defaults)
        XCTAssertFalse(relaunched.hasUnlocked)
        XCTAssertTrue(UsageTracker.isAtLimit(defaults: defaults, readsBetaBuildMirror: false))
    }

    func testExtensionsFollowTheAppsBetaCheck() {
        let tracker = UsageTracker(defaults: defaults)
        tracker.setBetaBuildAccess(true)
        UsageTracker.processBetaBuildAccess = nil // as in the keyboard's process
        XCTAssertFalse(UsageTracker.isAtLimit(defaults: defaults, readsBetaBuildMirror: true))

        tracker.setBetaBuildAccess(false) // App Store version launched
        UsageTracker.processBetaBuildAccess = nil
        XCTAssertTrue(UsageTracker.isAtLimit(defaults: defaults, readsBetaBuildMirror: true))
    }

    func testThisLaunchsCheckOverridesAStaleMirror() {
        defaults.set(true, forKey: UsageTracker.betaBuildAccessKey)
        UsageTracker.processBetaBuildAccess = false
        XCTAssertTrue(UsageTracker.isAtLimit(defaults: defaults, readsBetaBuildMirror: true))
    }

    func testBetaAccessDoesNotHidePurchasedAccess() {
        let tracker = UsageTracker(defaults: defaults)
        tracker.reconcileStoreEntitlements([.family])
        tracker.setBetaBuildAccess(true)
        XCTAssertEqual(tracker.accessLevel, .family)
        XCTAssertFalse(tracker.hasBetaBuildAccessOnly)
        tracker.setBetaBuildAccess(false)
        XCTAssertEqual(tracker.accessLevel, .family)
    }

    func testRestoreAlwaysHasAnOutcome() {
        XCTAssertEqual(PurchaseRestoreOutcome.resolve(
            foundEntitlements: true, hasEntitledAccess: true,
            isLegacyAccessClassificationPending: false, hasBetaBuildAccess: true
        ), .restored)
        XCTAssertEqual(PurchaseRestoreOutcome.resolve(
            foundEntitlements: false, hasEntitledAccess: true,
            isLegacyAccessClassificationPending: false, hasBetaBuildAccess: false
        ), .restored)
        // A lifetime owner in TestFlight: the sandbox has no purchase.
        XCTAssertEqual(PurchaseRestoreOutcome.resolve(
            foundEntitlements: false, hasEntitledAccess: false,
            isLegacyAccessClassificationPending: false, hasBetaBuildAccess: true
        ), .betaBuild)
        XCTAssertEqual(PurchaseRestoreOutcome.resolve(
            foundEntitlements: false, hasEntitledAccess: false,
            isLegacyAccessClassificationPending: false, hasBetaBuildAccess: false
        ), .nothingFound)
        XCTAssertEqual(PurchaseRestoreOutcome.resolve(
            foundEntitlements: false, hasEntitledAccess: true,
            isLegacyAccessClassificationPending: true, hasBetaBuildAccess: false
        ), .unverified)
        XCTAssertTrue(PurchaseRestoreOutcome.betaBuild.isSuccess)
        XCTAssertFalse(PurchaseRestoreOutcome.nothingFound.isSuccess)
        XCTAssertFalse(PurchaseRestoreOutcome.failed("offline").isSuccess)
    }
}
