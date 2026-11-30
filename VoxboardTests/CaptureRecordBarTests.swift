import VoxboardShared
import XCTest
@testable import Voxboard

/// Hans, 2026-11-26: with the route rail on, the header stopped needing its
/// own route switcher, and the mic-plus "Record new note" button read as a
/// second Speak button. These cover the two decisions behind the fix.
@MainActor
final class CaptureRecordBarTests: XCTestCase {
    private let profiles = [
        CapturePresetProfile(id: "inbox", name: "Inbox", symbolName: "tray"),
        CapturePresetProfile(id: "work", name: "Work", symbolName: "briefcase"),
        CapturePresetProfile(id: "journal", name: "Journal", symbolName: "book"),
    ]

    func testRailReplacesHeaderPillsOnlyWhenItIsDrawn() {
        XCTAssertTrue(QuickCaptureView.routeRailReplacesHeaderPills(railShown: true, routeCount: 3))
        // The rail draws nothing for a single route, so the header keeps it.
        XCTAssertFalse(QuickCaptureView.routeRailReplacesHeaderPills(railShown: true, routeCount: 1))
        XCTAssertFalse(QuickCaptureView.routeRailReplacesHeaderPills(railShown: false, routeCount: 3))
    }

    func testHeaderKeepsOnlySelectedPillWithItsRouteTone() {
        let only = CaptureRoutePillsRow.visibleRoutes(profiles, selectedID: "work", showsOnlySelected: true)
        XCTAssertEqual(only.map(\.element.id), ["work"])
        // Same position as in the rail, so the tile keeps the rail's colour.
        XCTAssertEqual(only.map(\.offset), [1])

        let all = CaptureRoutePillsRow.visibleRoutes(profiles, selectedID: "work", showsOnlySelected: false)
        XCTAssertEqual(all.map(\.element.id), ["inbox", "work", "journal"])
    }

    func testSpeakOffersNewNoteOnlyFromAnOpenLiveNote() {
        // Live Notes with a note open: Speak's trailing icon records into a new note.
        XCTAssertTrue(QuickCaptureView.speakOffersNewNote(liveNotesEnabled: true, canRecordNewNote: true))
        // Live Notes on a blank note: Speak already records into a new note.
        XCTAssertFalse(QuickCaptureView.speakOffersNewNote(liveNotesEnabled: true, canRecordNewNote: false))
        // Without Live Notes there is no note to leave.
        XCTAssertFalse(QuickCaptureView.speakOffersNewNote(liveNotesEnabled: false, canRecordNewNote: true))
    }

    func testButtonLabelsDefaultOnAndPersistWhenTurnedOff() throws {
        XCTAssertEqual(CapturePreferenceKeys.showsBarButtonLabels, "capture.bar.showsButtonLabels.v1")
        let suiteName = "CaptureRecordBarTests-\(UUID().uuidString)"
        let suite = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { suite.removePersistentDomain(forName: suiteName) }

        // Fresh install: nothing stored, labels show.
        XCTAssertTrue(CaptureBarButtonLabels.areShown(in: suite))
        suite.set(false, forKey: CapturePreferenceKeys.showsBarButtonLabels)
        XCTAssertFalse(CaptureBarButtonLabels.areShown(in: suite))
        suite.set(true, forKey: CapturePreferenceKeys.showsBarButtonLabels)
        XCTAssertTrue(CaptureBarButtonLabels.areShown(in: suite))
    }

    func testEachButtonLabelCanBeTurnedOffOnItsOwn() throws {
        XCTAssertEqual(CapturePreferenceKeys.hiddenBarButtonLabels, "capture.bar.hiddenButtonLabels.v1")
        let suiteName = "CaptureRecordBarTests-\(UUID().uuidString)"
        let suite = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { suite.removePersistentDomain(forName: suiteName) }

        // Fresh install: every caption shows.
        for label in CaptureButtonLabel.allCases {
            XCTAssertTrue(CaptureBarButtonLabels.isShown(label, in: suite), label.rawValue)
        }

        // Turning one off leaves the rest.
        suite.set(
            CaptureBarButtonLabels.storedValue(hiding: [.speak, .format]),
            forKey: CapturePreferenceKeys.hiddenBarButtonLabels
        )
        XCTAssertFalse(CaptureBarButtonLabels.isShown(.speak, in: suite))
        XCTAssertFalse(CaptureBarButtonLabels.isShown(.format, in: suite))
        XCTAssertTrue(CaptureBarButtonLabels.isShown(.settings, in: suite))
        XCTAssertTrue(CaptureBarButtonLabels.isShown(.route, in: suite))

        // The master switch still hides them all.
        suite.set(false, forKey: CapturePreferenceKeys.showsBarButtonLabels)
        for label in CaptureButtonLabel.allCases {
            XCTAssertFalse(CaptureBarButtonLabels.isShown(label, in: suite), label.rawValue)
        }
    }

    func testHiddenButtonLabelsRoundTripInRailOrder() {
        let all = Set(CaptureButtonLabel.allCases)
        let stored = CaptureBarButtonLabels.storedValue(hiding: all)
        XCTAssertEqual(stored, CaptureButtonLabel.allCases.map(\.rawValue).joined(separator: ","))
        XCTAssertEqual(CaptureBarButtonLabels.hiddenLabels(from: stored), all)
        XCTAssertEqual(CaptureBarButtonLabels.storedValue(hiding: [.speak, .format]), "format,speak")
        XCTAssertEqual(CaptureBarButtonLabels.hiddenLabels(from: ""), [])
        // A name from a newer build is ignored.
        XCTAssertEqual(CaptureBarButtonLabels.hiddenLabels(from: "files,someday"), [.files])
    }
}
