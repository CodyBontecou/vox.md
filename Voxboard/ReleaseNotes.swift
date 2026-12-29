import SwiftUI
import VoxboardShared

// MARK: - In-app release notes (What's New), driven by Voxboard/CHANGELOG.md

enum VoxboardReleaseNotes {
    /// The "last seen version" key. It is the key the Notelet package used, kept
    /// so people who already saw the current version's notes don't see them again.
    static let latestSeenAppVersionKey = "Notelet.LatestSeenAppVersion"

    static var userDefaults: UserDefaults { AppConstants.sharedDefaults ?? .standard }

    static var releaseNotesEnabled: Bool {
        !ProcessInfo.processInfo.arguments.contains("--disable-release-notes")
    }

    static var currentAppVersion: String {
        #if DEBUG
        if let override = launchArgumentValue("--changelog-app-version") { return override }
        #endif
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    static var latestSeenAppVersion: String? {
        userDefaults.string(forKey: latestSeenAppVersionKey)
    }

    static func markCurrentVersionAsSeen() {
        userDefaults.set(currentAppVersion, forKey: latestSeenAppVersionKey)
    }

    static let changelog: Changelog = ChangelogLoader.load()

    /// Releases to show after an update: everything newer than the last seen version.
    static var releasesForLaunch: [ChangelogRelease] {
        releasesForLaunch(
            changelog: changelog,
            currentAppVersion: currentAppVersion,
            latestSeenAppVersion: latestSeenAppVersion,
            releaseNotesEnabled: releaseNotesEnabled
        )
    }

    /// Every shipped release, for Settings and "Full changelog".
    static var allReleases: [ChangelogRelease] {
        changelog.releases(upTo: currentAppVersion)
    }

    static var shouldPresentCurrentVersion: Bool {
        !releasesForLaunch.isEmpty
    }

    static func shouldPresentCurrentVersion(
        changelog: Changelog = VoxboardReleaseNotes.changelog,
        currentAppVersion: String,
        latestSeenAppVersion: String?,
        releaseNotesEnabled: Bool
    ) -> Bool {
        !releasesForLaunch(
            changelog: changelog,
            currentAppVersion: currentAppVersion,
            latestSeenAppVersion: latestSeenAppVersion,
            releaseNotesEnabled: releaseNotesEnabled
        ).isEmpty
    }

    static func releasesForLaunch(
        changelog: Changelog,
        currentAppVersion: String,
        latestSeenAppVersion: String?,
        releaseNotesEnabled: Bool
    ) -> [ChangelogRelease] {
        guard releaseNotesEnabled, latestSeenAppVersion != currentAppVersion else { return [] }
        return changelog.releases(after: latestSeenAppVersion, upTo: currentAppVersion)
    }

    #if DEBUG
    /// QA: `--changelog-last-seen <version>` pretends the app was updated from that
    /// version (`none` clears it, like a fresh install). Applied once at launch.
    static func applyDebugLaunchOverrides() {
        guard let value = launchArgumentValue("--changelog-last-seen") else { return }
        if value == "none" {
            userDefaults.removeObject(forKey: latestSeenAppVersionKey)
        } else {
            userDefaults.set(value, forKey: latestSeenAppVersionKey)
        }
    }

    static var debugForcedColorScheme: ColorScheme? {
        switch launchArgumentValue("--force-appearance") {
        case "dark": .dark
        case "light": .light
        default: nil
        }
    }

    private static func launchArgumentValue(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
    #endif
}

private struct DefersCaptureInputFocusForReleaseNotesKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ReleaseNotesArePresentedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var defersCaptureInputFocusForReleaseNotes: Bool {
        get { self[DefersCaptureInputFocusForReleaseNotesKey.self] }
        set { self[DefersCaptureInputFocusForReleaseNotesKey.self] = newValue }
    }

    /// True while the What's New sheet is up. Other sheets wait for it: SwiftUI
    /// can't present a second sheet over it and drops the request silently.
    var releaseNotesArePresented: Bool {
        get { self[ReleaseNotesArePresentedKey.self] }
        set { self[ReleaseNotesArePresentedKey.self] = newValue }
    }
}

/// Shows the changelog once after an update, then marks the version as seen.
private struct VoxboardReleaseNotesSheet: ViewModifier {
    let onDismiss: () -> Void
    @State private var launchReleases = VoxboardReleaseNotes.releasesForLaunch
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                isPresented = !launchReleases.isEmpty
            }
            .sheet(isPresented: $isPresented, onDismiss: handleDismiss) {
                ChangelogSheet(
                    appName: "Vox.md",
                    launchReleases: launchReleases,
                    allReleases: VoxboardReleaseNotes.allReleases,
                    startsWithAllVersions: false,
                    // Record it right away: `onDismiss` waits for the dismiss animation.
                    onContinue: VoxboardReleaseNotes.markCurrentVersionAsSeen
                )
            }
    }

    private func handleDismiss() {
        VoxboardReleaseNotes.markCurrentVersionAsSeen()
        onDismiss()
    }
}

extension View {
    func voxboardReleaseNotesSheet(onDismiss: @escaping () -> Void = { }) -> some View {
        modifier(VoxboardReleaseNotesSheet(onDismiss: onDismiss))
    }
}
