import Foundation
import VoxboardShared

/// Wording for the Restore Purchases result, shared by iOS and Mac (#307).
/// Restore always ends in one of these messages, never silently.
extension PurchaseRestoreOutcome {
    var title: String {
        switch self {
        case .restored: String(localized: "Purchases Restored")
        case .betaBuild: String(localized: "Unlocked in the Beta")
        case .nothingFound: String(localized: "No Purchase Found")
        case .unverified: String(localized: "Could Not Verify Purchase")
        case .failed: String(localized: "Restore Failed")
        }
    }

    var message: String {
        switch self {
        case .restored:
            String(localized: "Vox.md Unlimited is active on this device.")
        case .betaBuild:
            String(localized: "TestFlight builds can't see App Store purchases, so Vox.md Unlimited is free while you test. Your App Store purchase is safe and works in the App Store version.")
        case .nothingFound:
            String(localized: "No Vox.md Unlimited purchase was found for this Apple Account.")
        case .unverified:
            String(localized: "Could not verify your previous purchase. Please try again.")
        case .failed(let reason):
            String(localized: "The App Store could not be reached: \(reason)")
        }
    }
}
