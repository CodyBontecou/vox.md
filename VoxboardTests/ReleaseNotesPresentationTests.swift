import XCTest
@testable import Voxboard

final class ReleaseNotesPresentationTests: XCTestCase {
    private let changelog = ChangelogParser.parse("""
    ## [Unreleased]
    ### Added
    - Not shipped yet.

    ## [2.10] - 2026-10-05
    ### Added
    - Ten.

    ## [2.8] - 2026-09-06
    ### Changed
    - Eight.

    ## [2.2] - 2026-08-18
    ### Fixed
    - Two.
    """)

    private func present(_ current: String, seen: String?, enabled: Bool = true) -> Bool {
        VoxboardReleaseNotes.shouldPresentCurrentVersion(
            changelog: changelog,
            currentAppVersion: current,
            latestSeenAppVersion: seen,
            releaseNotesEnabled: enabled
        )
    }

    func testRecordingUpdateIsPresentedAfterUpgradingFromPreviousVersion() {
        XCTAssertTrue(present("2.10", seen: "2.9"))
    }

    func testRecordingUpdateIsNotRepeatedAfterBeingSeen() {
        XCTAssertFalse(present("2.10", seen: "2.10"))
    }

    func testUnseenCurrentVersionWithNotesIsPresented() {
        XCTAssertTrue(present("2.2", seen: nil))
    }

    func testSeenCurrentVersionIsNotPresented() {
        XCTAssertFalse(present("2.2", seen: "2.2"))
    }

    func testVersionWithoutNotesIsNotPresentedOnFreshInstall() {
        XCTAssertFalse(present("9.9.9", seen: nil))
    }

    func testDisabledReleaseNotesAreNotPresented() {
        XCTAssertFalse(present("2.2", seen: nil, enabled: false))
    }

    func testUpgradeShowsEveryVersionNewerThanLastSeen() {
        let releases = VoxboardReleaseNotes.releasesForLaunch(
            changelog: changelog,
            currentAppVersion: "2.10",
            latestSeenAppVersion: "2.2",
            releaseNotesEnabled: true
        )
        XCTAssertEqual(releases.map(\.version), ["2.10", "2.8"])
    }

    func testUpgradeToVersionWithoutEntryStillShowsSkippedVersions() {
        let releases = VoxboardReleaseNotes.releasesForLaunch(
            changelog: changelog,
            currentAppVersion: "2.11",
            latestSeenAppVersion: "2.8",
            releaseNotesEnabled: true
        )
        XCTAssertEqual(releases.map(\.version), ["2.10"])
    }

    /// Launch sheet and full history use the same gate: nothing newer than the running
    /// version (a changelog written ahead of a release must not leak into an older build).
    func testLaunchSheetOmitsVersionsNewerThanRunning() {
        let releases = VoxboardReleaseNotes.releasesForLaunch(
            changelog: changelog,
            currentAppVersion: "2.8",
            latestSeenAppVersion: "2.2",
            releaseNotesEnabled: true
        )
        XCTAssertEqual(releases.map(\.version), ["2.8"])
        XCTAssertTrue(VoxboardReleaseNotes.releasesForLaunch(
            changelog: changelog,
            currentAppVersion: "2.8",
            latestSeenAppVersion: "2.8",
            releaseNotesEnabled: true
        ).isEmpty)
        // A downgrade (last seen is newer) shows nothing.
        XCTAssertTrue(VoxboardReleaseNotes.releasesForLaunch(
            changelog: changelog,
            currentAppVersion: "2.8",
            latestSeenAppVersion: "2.10",
            releaseNotesEnabled: true
        ).isEmpty)
    }

    func testFullHistoryOmitsVersionsNewerThanInstalled() {
        XCTAssertEqual(changelog.releases(upTo: "2.8").map(\.version), ["2.8", "2.2"])
    }

    func testBundledChangelogParsesAndHasMedia() {
        let bundled = ChangelogLoader.load(bundle: Bundle.main, preferredLanguages: ["en"])
        XCTAssertFalse(bundled.releases.isEmpty, "Voxboard/CHANGELOG.md should ship in the app bundle")
        XCTAssertFalse(bundled.releases.contains { $0.version.lowercased() == "unreleased" })
        let media = bundled.releases.flatMap(\.sections).flatMap(\.entries).compactMap(\.media)
        XCTAssertFalse(media.isEmpty)
        for item in media {
            XCTAssertNotNil(ChangelogLoader.mediaURL(for: item, bundle: Bundle.main), item.path)
        }
    }

    func testReleaseNotesKeepTheNoteletSeenKey() {
        XCTAssertEqual(VoxboardReleaseNotes.latestSeenAppVersionKey, "Notelet.LatestSeenAppVersion")
    }
}
