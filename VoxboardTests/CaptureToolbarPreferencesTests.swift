import VoxboardShared
import XCTest
@testable import Voxboard

@MainActor
final class CaptureToolbarPreferencesTests: XCTestCase {
    func test_newExtractTextActionFollowsDocumentScanByDefault() throws {
        let order = CaptureToolbarPreferences.migratedActionOrder(from: nil)
        let scanIndex = try XCTUnwrap(order.firstIndex(of: .scanDocument))

        XCTAssertEqual(order[scanIndex + 1], .extractText)
    }

    func test_migrationPreservesCustomOrderAndInsertsExtractTextAfterScan() {
        let order = CaptureToolbarPreferences.migratedActionOrder(from: [
            "undo",
            "scanDocument",
            "addMedia",
            "undo",
            "retired-action",
        ])

        XCTAssertEqual(Array(order.prefix(4)), [
            .undo,
            .scanDocument,
            .extractText,
            .addMedia,
        ])
        XCTAssertEqual(order.filter { $0 == .undo }.count, 1)
        XCTAssertEqual(Set(order), Set(CaptureToolbarAction.allCases))
    }

    /// #244: the Quick actions sheet's Edit mode toggles pins in the same
    /// per-route store the route's pin editor uses.
    func testTogglePinUnpinsAndAppendsOnTheRouteRow() throws {
        let (defaults, suiteName) = try makeDefaults()
        let preferences = CaptureToolbarPreferences(defaults: defaults)
        let route = "route-\(UUID().uuidString)"
        preferences.setPinnedActions([.bold, .italic, .tag], forRoute: route)

        XCTAssertFalse(preferences.togglePin(.italic, forRoute: route))
        XCTAssertEqual(preferences.pinnedActions(forRoute: route), [.bold, .tag])

        XCTAssertTrue(preferences.togglePin(.dueDate, forRoute: route))
        XCTAssertEqual(preferences.pinnedActions(forRoute: route), [.bold, .tag, .dueDate])
        XCTAssertTrue(preferences.isPinned(.dueDate, forRoute: route))
        XCTAssertFalse(preferences.isPinned(.italic, forRoute: route))

        // Saved: a fresh instance on the same storage sees the same row.
        let reloaded = CaptureToolbarPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
        XCTAssertEqual(reloaded.pinnedActions(forRoute: route), [.bold, .tag, .dueDate])
    }

    func testTogglePinOnAnUncustomizedRouteStartsFromTheDefaultRow() throws {
        let (defaults, _) = try makeDefaults()
        let preferences = CaptureToolbarPreferences(defaults: defaults)
        let route = "route-\(UUID().uuidString)"
        let defaultRow = preferences.pinnedActions(forRoute: nil)
        let first = try XCTUnwrap(defaultRow.first)

        XCTAssertFalse(preferences.togglePin(first, forRoute: route))
        XCTAssertTrue(preferences.hasCustomPins(forRoute: route))
        XCTAssertEqual(preferences.pinnedActions(forRoute: route), Array(defaultRow.dropFirst()))
        // The global default row is untouched.
        XCTAssertEqual(preferences.pinnedActions(forRoute: nil), defaultRow)
    }

    func testTimestampFormatHasStableKeyRawValuesAndDefault() throws {
        XCTAssertEqual(
            CapturePreferenceKeys.timestampFormat,
            "capture.toolbar.timestampFormat.v1"
        )
        XCTAssertEqual(CaptureTimestampFormat.twelveHour.rawValue, "12-hour")
        XCTAssertEqual(CaptureTimestampFormat.twentyFourHour.rawValue, "24-hour")
        XCTAssertEqual(CaptureTimestampFormat.default, .twelveHour)

        let (defaults, _) = try makeDefaults()
        XCTAssertNil(defaults.object(forKey: CapturePreferenceKeys.timestampFormat))
        let preferences = CaptureToolbarPreferences(defaults: defaults)
        XCTAssertEqual(preferences.timestampFormat, .twelveHour)
    }

    func testUnknownTimestampFormatResolvesDefensivelyWithoutDeviceInference() throws {
        let (defaults, _) = try makeDefaults()
        defaults.set("automatic", forKey: CapturePreferenceKeys.timestampFormat)

        let preferences = CaptureToolbarPreferences(defaults: defaults)

        XCTAssertEqual(preferences.timestampFormat, .twelveHour)
        XCTAssertEqual(defaults.string(forKey: CapturePreferenceKeys.timestampFormat), "automatic")
    }

    func testTimestampSetterPersistsEveryExplicitChoiceAcrossReload() throws {
        let (defaults, suiteName) = try makeDefaults()
        let preferences = CaptureToolbarPreferences(defaults: defaults)

        preferences.setTimestampFormat(.twentyFourHour)
        XCTAssertEqual(defaults.string(forKey: CapturePreferenceKeys.timestampFormat), "24-hour")

        var reopened = CaptureToolbarPreferences(
            defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName))
        )
        XCTAssertEqual(reopened.timestampFormat, .twentyFourHour)

        reopened.setTimestampFormat(.twelveHour)
        reopened = CaptureToolbarPreferences(
            defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName))
        )
        XCTAssertEqual(reopened.timestampFormat, .twelveHour)
        XCTAssertEqual(defaults.string(forKey: CapturePreferenceKeys.timestampFormat), "12-hour")
    }

    func testMacSurfaceDefaultAppliesOnlyWithoutCustomPinsOrDefaultRow() throws {
        let (defaults, _) = try makeDefaults()
        let preferences = CaptureToolbarPreferences(defaults: defaults)
        let mac = CaptureToolbarAction.macWorkspaceDefault

        XCTAssertEqual(mac, [.timestamp, .checklist, .internalLink, .heading, .bulletList,
                             .tag, .bold, .italic, .currentLocation, .textCase])
        XCTAssertFalse(preferences.hasCustomizedDefaultRow)
        XCTAssertEqual(preferences.pinnedActions(forRoute: "route", surfaceDefault: mac), mac)
        // iOS keeps its own default row.
        XCTAssertEqual(preferences.pinnedActions(forRoute: "route"), CaptureToolbarAction.allCases)

        preferences.setPinnedActions([.bold], forRoute: "route")
        XCTAssertEqual(preferences.pinnedActions(forRoute: "route", surfaceDefault: mac), [.bold])
        XCTAssertEqual(preferences.pinnedActions(forRoute: "other", surfaceDefault: mac), mac)

        preferences.setVisible(false, for: .undo)
        XCTAssertTrue(preferences.hasCustomizedDefaultRow)
        XCTAssertEqual(preferences.pinnedActions(forRoute: "other", surfaceDefault: mac), preferences.visibleActions)

        preferences.setSyncsQuickActionsAcrossSurfaces(false)
        XCTAssertEqual(preferences.pinnedActions(forRoute: "route", surfaceDefault: mac), mac)
    }

    func testToolbarResetLeavesEachTimestampChoiceIndependent() throws {
        for format in CaptureTimestampFormat.allCases {
            let (defaults, suiteName) = try makeDefaults()
            let preferences = CaptureToolbarPreferences(defaults: defaults)
            preferences.setTimestampFormat(format)
            preferences.setVisible(false, for: .timestamp)

            preferences.reset()

            let reopened = CaptureToolbarPreferences(
                defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName))
            )
            XCTAssertTrue(reopened.isVisible(.timestamp))
            XCTAssertEqual(reopened.timestampFormat, format)
        }
    }

    func testPersistedTimestampSelectionReachesDeterministicComposerConsumer() throws {
        let (defaults, suiteName) = try makeDefaults()
        defaults.set(CaptureTimestampFormat.twentyFourHour.rawValue,
                     forKey: CapturePreferenceKeys.timestampFormat)
        let preferences = CaptureToolbarPreferences(
            defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName))
        )
        let timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = CaptureInsertionFormatter(
            calendar: calendar,
            locale: Locale(identifier: "en_US_POSIX"),
            timeZone: timeZone
        )
        let date = try XCTUnwrap(calendar.date(from: DateComponents(
            timeZone: timeZone,
            year: 2026,
            month: 1,
            day: 2,
            hour: 15,
            minute: 4
        )))

        XCTAssertEqual(
            QuickCaptureView.timestampInsertion(
                at: date,
                formatter: formatter,
                preferences: preferences
            ),
            "15:04 2026-01-02"
        )

        preferences.setTimestampFormat(.twelveHour)
        XCTAssertEqual(
            QuickCaptureView.timestampInsertion(
                at: date,
                formatter: formatter,
                preferences: preferences
            ),
            "3:04 PM 2026-01-02"
        )
    }

    private func makeDefaults() throws -> (UserDefaults, String) {
        let suiteName = "CaptureToolbarPreferencesTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return (defaults, suiteName)
    }
}
