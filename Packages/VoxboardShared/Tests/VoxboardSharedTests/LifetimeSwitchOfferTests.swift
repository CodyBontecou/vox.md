import XCTest
@testable import VoxboardShared

final class LifetimeSwitchOfferTests: XCTestCase {
    func testIndividualSubscriberSwitchesToLifetime() {
        XCTAssertEqual(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: [.individualYearly]), .individual)
        XCTAssertEqual(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: [.individualWeekly]), .individual)
    }

    func testFamilySubscriberSwitchesToFamilyLifetime() {
        XCTAssertEqual(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: [.familyYearly]), .family)
        XCTAssertEqual(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: [.individualYearly, .familyWeekly]), .family)
    }

    func testLifetimeOwnersAndNonSubscribersGetNoOffer() {
        XCTAssertNil(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: [.individual]))
        XCTAssertNil(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: [.individualYearly, .individual]))
        XCTAssertNil(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: [VoxboardPurchaseProduct]()))
    }
}

final class SubscriptionDateKindTests: XCTestCase {
    func testEndsOnlyWhenAutoRenewIsOff() {
        XCTAssertEqual(SubscriptionDateKind(willAutoRenew: false), .ends)
        XCTAssertEqual(SubscriptionDateKind(willAutoRenew: true), .renews)
        XCTAssertEqual(SubscriptionDateKind(willAutoRenew: nil), .renews)
    }
}

final class LifetimeCancelPromptTests: XCTestCase {
    func testPromptsOnlyWhenSubscriptionStillRenews() {
        XCTAssertTrue(LifetimeCancelPrompt.shouldPrompt(hadSubscription: true, willAutoRenew: true))
        XCTAssertTrue(LifetimeCancelPrompt.shouldPrompt(hadSubscription: true, willAutoRenew: nil))
        XCTAssertFalse(LifetimeCancelPrompt.shouldPrompt(hadSubscription: true, willAutoRenew: false))
        XCTAssertFalse(LifetimeCancelPrompt.shouldPrompt(hadSubscription: false, willAutoRenew: true))
    }
}
