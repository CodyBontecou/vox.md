import XCTest
@testable import VoxboardShared

/// The early-supporter rule (#283): people who bought Vox.md while it was a
/// paid download get premium without a new purchase.
final class LegacyPaidAppOwnershipTests: XCTestCase {
    private let afterSwitch = LegacyPaidAppOwnership.freemiumSwitchDate.addingTimeInterval(86_400 * 30)
    private let beforeSwitch = LegacyPaidAppOwnership.freemiumSwitchDate.addingTimeInterval(-86_400 * 30)

    private func isOwner(_ version: String, _ date: Date?, production: Bool = true) -> Bool {
        LegacyPaidAppOwnership.isOriginalPaidAppOwner(
            originalAppVersion: version,
            originalPurchaseDate: date,
            isProduction: production
        )
    }

    func testLastPaidBuildIsFour() {
        XCTAssertEqual(LegacyPaidAppOwnership.lastPaidBuildNumber, 4)
    }

    func testFreemiumSwitchDateIsStartOfMarch28UTC() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: LegacyPaidAppOwnership.freemiumSwitchDate
        )
        XCTAssertEqual(components, DateComponents(year: 2026, month: 3, day: 28, hour: 0, minute: 0, second: 0))
    }

    func testPaidBuildsQualifyEvenWithALaterPurchaseDate() {
        for build in 1...4 {
            XCTAssertTrue(isOwner("\(build)", afterSwitch), "build \(build)")
        }
    }

    func testBoundaryBuildFourQualifiesAndFiveDoesNot() {
        XCTAssertTrue(isOwner("4", afterSwitch))
        XCTAssertFalse(isOwner("5", afterSwitch))
    }

    func testFreemiumBuildsDoNotQualify() {
        for build in ["5", "6", "38", "62", "100"] {
            XCTAssertFalse(isOwner(build, afterSwitch), "build \(build)")
        }
    }

    func testPurchaseBeforeTheSwitchQualifiesWhateverTheVersionReads() {
        XCTAssertTrue(isOwner("62", beforeSwitch))
        XCTAssertTrue(isOwner("", beforeSwitch))
        XCTAssertTrue(isOwner("unknown", beforeSwitch))
    }

    func testPurchaseDateBoundaryIsExclusive() {
        let date = LegacyPaidAppOwnership.freemiumSwitchDate
        XCTAssertTrue(isOwner("62", date.addingTimeInterval(-1)))
        XCTAssertFalse(isOwner("62", date))
    }

    func testDottedPaidBuildStringsQualify() {
        // Paid builds may have reported a dotted CFBundleVersion.
        XCTAssertTrue(isOwner("1.0", afterSwitch))
        XCTAssertTrue(isOwner("4.0.1", afterSwitch))
        XCTAssertTrue(isOwner(" 3 ", afterSwitch))
        XCTAssertFalse(isOwner("5.0", afterSwitch))
    }

    func testUnreadableVersionWithoutAnEarlyDateDoesNotQualify() {
        XCTAssertFalse(isOwner("", afterSwitch))
        XCTAssertFalse(isOwner("abc", nil))
    }

    func testSandboxAndTestFlightNeverQualify() {
        // Sandbox reports the placeholder "1.0" for every tester.
        XCTAssertFalse(isOwner("1.0", afterSwitch, production: false))
        XCTAssertFalse(isOwner("4", beforeSwitch, production: false))
    }

    func testBuildNumberParsing() {
        XCTAssertEqual(LegacyPaidAppOwnership.buildNumber(from: "4"), 4)
        XCTAssertEqual(LegacyPaidAppOwnership.buildNumber(from: "62"), 62)
        XCTAssertEqual(LegacyPaidAppOwnership.buildNumber(from: "1.0"), 1)
        XCTAssertNil(LegacyPaidAppOwnership.buildNumber(from: ""))
        XCTAssertNil(LegacyPaidAppOwnership.buildNumber(from: "v4"))
        XCTAssertNil(LegacyPaidAppOwnership.buildNumber(from: "٤")) // non-ASCII digit
    }

    // MARK: - Granting and caching

    func testGrantedEarlySupporterAccessPersistsForOfflineLaunches() throws {
        let suiteName = "LegacyPaidAppOwnershipTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tracker = UsageTracker(defaults: defaults)
        XCTAssertFalse(tracker.hasUnlocked)
        XCTAssertFalse(tracker.hasGrandfatheredAccess)

        tracker.completeLegacyAccessClassification(isOriginalPaidAppOwner: isOwner("4", afterSwitch))
        XCTAssertTrue(tracker.hasUnlocked)
        XCTAssertTrue(tracker.hasGrandfatheredAccess)
        XCTAssertEqual(tracker.accessLevel, .individual)

        // Next launch, no StoreKit entitlements (offline or never bought the IAP).
        let relaunched = UsageTracker(defaults: defaults)
        relaunched.reconcileStoreEntitlements([])
        XCTAssertTrue(relaunched.hasUnlocked)
        XCTAssertTrue(relaunched.hasGrandfatheredAccess)
        // The keyboard extension reads this mirror.
        XCTAssertTrue(defaults.bool(forKey: UsageTracker.hasUnlockedKey))
    }

    func testEarlySupporterGetsSameTermsAsLifetimeIncludingFamilyUpgrade() throws {
        let suiteName = "LegacyPaidAppOwnershipTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tracker = UsageTracker(defaults: defaults)
        tracker.completeLegacyAccessClassification(isOriginalPaidAppOwner: true)
        XCTAssertTrue(tracker.isEligibleForFamilyUpgrade)
        XCTAssertEqual(tracker.purchaseOptions, [.familyUpgrade])
    }

    func testNewUserKeepsThePaywall() throws {
        let suiteName = "LegacyPaidAppOwnershipTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tracker = UsageTracker(defaults: defaults)
        tracker.completeLegacyAccessClassification(isOriginalPaidAppOwner: isOwner("62", afterSwitch))
        tracker.reconcileStoreEntitlements([])
        XCTAssertFalse(tracker.hasUnlocked)
        XCTAssertFalse(tracker.hasGrandfatheredAccess)
    }

    func testLifetimeBuyerIsUnaffected() throws {
        let suiteName = "LegacyPaidAppOwnershipTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tracker = UsageTracker(defaults: defaults)
        tracker.applyVerifiedPurchase(.individual)
        tracker.completeLegacyAccessClassification(isOriginalPaidAppOwner: isOwner("62", afterSwitch))
        tracker.reconcileStoreEntitlements([.individual])
        XCTAssertTrue(tracker.hasUnlocked)
        XCTAssertEqual(tracker.accessLevel, .individual)
        XCTAssertFalse(tracker.hasGrandfatheredAccess)
        XCTAssertTrue(tracker.isEligibleForFamilyUpgrade)
    }
}
