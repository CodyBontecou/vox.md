import Foundation

/// Decides whether an Apple Account bought Vox.md while it was a paid
/// ($4.99 upfront) download, from the fields of its signed `AppTransaction`.
///
/// Such early supporters get permanent Individual access, on the same terms
/// as the lifetime `bontecou.Voxboard.unlock` purchase. The iOS app was paid
/// through build 4 (1.0); build 5 (1.1, 2026-03-28) introduced the in-app
/// unlock and the free download. The Mac app launched later as a free
/// download, so the rule is iOS-only.
public enum LegacyPaidAppOwnership {
    /// The highest iOS build number (CFBundleVersion) sold as a paid app.
    public static let lastPaidBuildNumber = 4

    /// No freemium build existed before this instant (build 5 was created on
    /// 2026-03-28, US Eastern), so an original purchase earlier than this was
    /// a paid download. Deliberately conservative: it can only miss buyers
    /// between this date and the freemium release, who the build rule covers.
    public static let freemiumSwitchDate = Date(timeIntervalSince1970: 1_774_656_000) // 2026-03-28T00:00:00Z

    /// - Parameters:
    ///   - originalAppVersion: `AppTransaction.originalAppVersion`. On iOS this
    ///     is the CFBundleVersion (build number) of the first download.
    ///   - originalPurchaseDate: `AppTransaction.originalPurchaseDate`.
    ///   - isProduction: whether the transaction comes from the production App
    ///     Store. Sandbox and TestFlight always report the placeholder `1.0`
    ///     and the install date, so they never qualify.
    public static func isOriginalPaidAppOwner(
        originalAppVersion: String,
        originalPurchaseDate: Date?,
        isProduction: Bool
    ) -> Bool {
        guard isProduction else { return false }
        if let build = buildNumber(from: originalAppVersion), build <= lastPaidBuildNumber {
            return true
        }
        if let originalPurchaseDate, originalPurchaseDate < freemiumSwitchDate {
            return true
        }
        return false
    }

    /// The leading integer of a build string: `"4"` → 4, `"1.0"` → 1,
    /// `" 3 "` → 3. Returns nil when the string does not start with a number.
    static func buildNumber(from version: String) -> Int? {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        let leading = trimmed.prefix { $0.isASCII && $0.isNumber }
        guard !leading.isEmpty else { return nil }
        return Int(leading)
    }
}
