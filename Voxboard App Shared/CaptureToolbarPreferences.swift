import Observation
import SwiftUI
import VoxboardShared

/// Settings → Autosave → Save new notes after (#605): the pause before a new
/// note is first written to the vault. Raw values are seconds. An open note
/// keeps saving as you type, whatever this says.
enum NewNoteSaveDelay: Int, CaseIterable, Identifiable {
    /// The app picks: a short pause, longer on Routes that use AI, shorter
    /// after an attachment.
    case automatic = 0
    case fiveSeconds = 5
    case tenSeconds = 10
    case thirtySeconds = 30

    var id: Int { rawValue }

    /// The chosen pause; nil while the app picks it.
    var duration: Duration? { self == .automatic ? nil : .seconds(rawValue) }

    static func load(from defaults: UserDefaults = .standard) -> NewNoteSaveDelay {
        NewNoteSaveDelay(rawValue: defaults.integer(forKey: CapturePreferenceKeys.newNoteSaveDelay)) ?? .automatic
    }
}

enum CapturePreferenceKeys {
    /// Completed only after a delivered note; independent of purchase access.
    static let firstNoteSaved = "capture.firstNote.saved.v1"
    static let confirmVoiceNoteBeforeAdding = "capture.voice.confirmBeforeAdding.v1"
    static let confirmPresetSend = "capture.voice.confirmPresetSend.v1"
    /// Live Notes autosave (iOS): the composer saves into the route's file as
    /// you type. Absent means on. Off is the classic Send-and-clear flow.
    static let autosave = "capture.liveNotes.autosave.v1"
    /// How long Autosave waits before a new note's first save (#605).
    /// `NewNoteSaveDelay` raw value; absent means automatic.
    static let newNoteSaveDelay = "capture.liveNotes.newNoteSaveDelay.v1"
    /// Text captions under the capture screen's bottom-bar buttons (#199).
    /// Absent means on (`CaptureBarButtonLabels.defaultValue`).
    static let showsBarButtonLabels = "capture.bar.showsButtonLabels.v1"
    /// Captions turned off one by one (#262): comma-separated
    /// `CaptureButtonLabel` raw values. Absent or empty means all shown.
    static let hiddenBarButtonLabels = "capture.bar.hiddenButtonLabels.v1"
    /// Persisted default recording result mode ("Add to Draft" vs
    /// "Send Immediately"). Stored as the `CaptureRecordingMode` raw value;
    /// absent means `.draft` (the fresh-install and 2.8 migration default).
    static let defaultRecordingResultMode = "capture.voice.defaultResult.v1"
    /// Explicit hour cycle for the Capture Bar's Insert Timestamp action.
    static let timestampFormat = "capture.toolbar.timestampFormat.v1"
    /// Phone route side rail (#160): `off`, `left` or `right`.
    static let routeSideRail = "capture.routes.sideRail.v1"
    /// Phone thumb layout: routes and actions in one rail on the Route Rail
    /// edge, Speak in the bottom corner, no header. Absent means on
    /// (`CaptureThumbLayout.defaultValue`).
    static let thumbLayout = "capture.layout.thumbRail.v1"
    /// Document scan output (#352): PDF page size (`DocumentScanPageSize` raw
    /// value), JPEG quality (0...1) and whether recognized text is added.
    static let scanPageSize = "capture.scan.pageSize.v1"
    static let scanJPEGQuality = "capture.scan.jpegQuality.v1"
    static let scanRecognizesText = "capture.scan.recognizesText.v1"
    /// Order and visibility of the thumb rail's buttons (#384): see
    /// `CaptureThumbRailLayout`. Absent means the default order, all shown.
    static let thumbRailButtons = "capture.layout.thumbRail.buttons.v1"
    /// Pre-3.0 rail keys, read once to restore the rail for users who had it open.
    static let legacyPresetQuickAccessRailExpanded = "capture.presets.quickAccess.railExpanded.v1"
    static let legacyPresetQuickAccessRailSide = "capture.presets.quickAccess.railSide.v1"
}

/// The phone capture screen's thumb layout. Everything sits in an L around
/// the bottom corner on the Route Rail side: routes nearest the corner, then
/// the note actions, then Files / Activity / Settings; Speak is the corner.
enum CaptureThumbLayout {
    static let defaultValue = true

    static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: CapturePreferenceKeys.thumbLayout) as? Bool ?? defaultValue
    }

    /// The thumb layout always has a rail; "Off" falls back to the right edge.
    static func railPlacement(for placement: CaptureRouteRailPlacement) -> CaptureRouteRailPlacement {
        placement == .off ? .right : placement
    }
}

/// A rail button the user can hold down to move or remove (#384). Raw values
/// are stored. New note / Send and Play follow the note's state, so they
/// stay put at the corner end of the column.
enum CaptureThumbRailButton: String, CaseIterable, Identifiable {
    case format
    case settings
    case activity
    case files
    case attach

    var id: String { rawValue }

    /// Settings holds the list that restores removed buttons, and the thumb
    /// layout has no header to reach it from, so it can move but never leave.
    var isRemovable: Bool { self != .settings }

    var title: String {
        switch self {
        case .format: String(localized: "Format")
        case .settings: String(localized: "Settings")
        case .activity: String(localized: "Activity")
        case .files: String(localized: "Files")
        case .attach: String(localized: "Attach")
        }
    }
}

/// The order (top to bottom) and visibility of the thumb rail's buttons,
/// stored as one comma-separated string such as `"settings,-activity,files"`:
/// a leading `-` marks a removed button. Unknown names (from a newer build)
/// are dropped; buttons missing from the string are shown after the listed
/// ones, in default order.
enum CaptureThumbRailLayout {
    struct Entry: Equatable {
        let button: CaptureThumbRailButton
        var isShown: Bool
    }

    /// Every button, in stored order, including removed ones.
    static func entries(from stored: String) -> [Entry] {
        var seen = Set<CaptureThumbRailButton>()
        var result: [Entry] = []
        for token in stored.split(separator: ",") {
            let hidden = token.hasPrefix("-")
            guard let button = CaptureThumbRailButton(rawValue: String(hidden ? token.dropFirst() : token)),
                  seen.insert(button).inserted else { continue }
            result.append(Entry(button: button, isShown: !hidden || !button.isRemovable))
        }
        for button in CaptureThumbRailButton.allCases where seen.insert(button).inserted {
            result.append(Entry(button: button, isShown: true))
        }
        return result
    }

    static func storedValue(for entries: [Entry]) -> String {
        entries.map { ($0.isShown ? "" : "-") + $0.button.rawValue }.joined(separator: ",")
    }

    /// The buttons on the rail, top to bottom.
    static func shown(from stored: String) -> [CaptureThumbRailButton] {
        entries(from: stored).filter(\.isShown).map(\.button)
    }

    static func removed(from stored: String) -> [CaptureThumbRailButton] {
        entries(from: stored).filter { !$0.isShown }.map(\.button)
    }

    /// Takes `button` off the rail; it can be put back from Settings.
    static func removing(_ button: CaptureThumbRailButton, from stored: String) -> String {
        guard button.isRemovable else { return stored }
        var all = entries(from: stored)
        if let index = all.firstIndex(where: { $0.button == button }) { all[index].isShown = false }
        return storedValue(for: all)
    }

    static func restoring(_ button: CaptureThumbRailButton, in stored: String) -> String {
        var all = entries(from: stored)
        if let index = all.firstIndex(where: { $0.button == button }) { all[index].isShown = true }
        return storedValue(for: all)
    }

    /// Moves `button` past its neighbour among the shown buttons (`offset`
    /// -1 is up, 1 is down). No change at either end.
    static func moving(_ button: CaptureThumbRailButton, by offset: Int, in stored: String) -> String {
        var all = entries(from: stored)
        let shownIndices = all.indices.filter { all[$0].isShown }
        guard let position = shownIndices.firstIndex(where: { all[$0].button == button }) else { return stored }
        let target = position + offset
        guard shownIndices.indices.contains(target) else { return stored }
        all.swapAt(shownIndices[position], shownIndices[target])
        return storedValue(for: all)
    }

    static func canMove(_ button: CaptureThumbRailButton, by offset: Int, in stored: String) -> Bool {
        let shown = shown(from: stored)
        guard let index = shown.firstIndex(of: button) else { return false }
        return shown.indices.contains(index + offset)
    }
}

/// Captions under the bottom-bar buttons (Attach, Speak, New note, Send)
/// so their actions are learnable; on unless turned off in Settings.
enum CaptureBarButtonLabels {
    static let defaultValue = true

    static func areShown(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: CapturePreferenceKeys.showsBarButtonLabels) as? Bool ?? defaultValue
    }

    /// The captions turned off one by one, read from the stored string.
    /// Unknown names (from a newer build) are ignored.
    static func hiddenLabels(from stored: String) -> Set<CaptureButtonLabel> {
        Set(stored.split(separator: ",").compactMap { CaptureButtonLabel(rawValue: String($0)) })
    }

    /// The stored string for `hidden`, in rail order so it stays stable.
    static func storedValue(hiding hidden: Set<CaptureButtonLabel>) -> String {
        CaptureButtonLabel.allCases.filter(hidden.contains).map(\.rawValue).joined(separator: ",")
    }

    /// A caption shows when labels are on and that one is not turned off.
    static func isShown(_ label: CaptureButtonLabel, labelsShown: Bool, hiddenStorage: String) -> Bool {
        labelsShown && !hiddenLabels(from: hiddenStorage).contains(label)
    }

    static func isShown(_ label: CaptureButtonLabel, in defaults: UserDefaults) -> Bool {
        isShown(
            label,
            labelsShown: areShown(in: defaults),
            hiddenStorage: defaults.string(forKey: CapturePreferenceKeys.hiddenBarButtonLabels) ?? ""
        )
    }
}

/// One caption under a capture-screen button, each of which can be turned
/// off on its own in Settings › Capture Bar (#262). Listed top to bottom as
/// the thumb rail shows them, then the bottom corner.
enum CaptureButtonLabel: String, CaseIterable, Identifiable {
    case format
    case settings
    case activity
    case files
    case attach
    case play
    case newNote
    case send
    case route
    case recordNew
    case speak

    var id: String { rawValue }

    var title: String {
        switch self {
        case .format: String(localized: "Format")
        case .settings: String(localized: "Settings")
        case .activity: String(localized: "Activity")
        case .files: String(localized: "Files")
        case .attach: String(localized: "Attach")
        case .play: String(localized: "Play")
        case .newNote: String(localized: "New note")
        case .send: String(localized: "Send")
        case .route: String(localized: "Route Name")
        case .recordNew: String(localized: "Record new")
        case .speak: String(localized: "Speak")
        }
    }
}

/// Where the phone capture screen shows its vertical route rail: a thumb-reach
/// column of routes beside the record controls, on top of the header pills.
/// Expressed as physical screen edges; `overlayAlignment` maps them around RTL.
enum CaptureRouteRailPlacement: String, CaseIterable, Hashable, Identifiable {
    case off
    case left
    case right

    var id: String { rawValue }

    /// An explicit choice wins. Without one, users who had the pre-3.0 rail
    /// expanded get it back on the edge they chose; everyone else keeps the
    /// current layout.
    static func resolve(from defaults: UserDefaults) -> Self {
        if let stored = defaults.string(forKey: CapturePreferenceKeys.routeSideRail).flatMap(Self.init(rawValue:)) {
            return stored
        }
        guard defaults.bool(forKey: CapturePreferenceKeys.legacyPresetQuickAccessRailExpanded) else { return .off }
        return defaults.string(forKey: CapturePreferenceKeys.legacyPresetQuickAccessRailSide)
            .flatMap(Self.init(rawValue:))
            .flatMap { $0 == .off ? nil : $0 } ?? .left
    }

    func overlayAlignment(for layoutDirection: LayoutDirection) -> Alignment {
        switch (self, layoutDirection) {
        case (.left, .rightToLeft), (.right, .leftToRight):
            return .bottomTrailing
        default:
            return .bottomLeading
        }
    }
}

/// The quick actions users can place in the capture bar. The catalog (raw
/// values, design glyphs, groups) lives in `VoxboardShared.CaptureQuickAction`
/// so the keyboard extension can read the same pins from the App Group.
typealias CaptureToolbarAction = CaptureQuickAction

extension CaptureQuickAction {
    var title: LocalizedStringKey {
        switch self {
        case .addMedia: "Add Media"
        case .addFiles: "Add Files"
        case .scanDocument: "Scan Document"
        case .extractText: "Extract Text"
        case .undo: "Undo"
        case .formatMarkdown: "Format Markdown"
        case .markdownLink: "Markdown Link"
        case .dueDate: "Set Due Date"
        case .checklist: "Checklist"
        case .bulletList: "Bullet List"
        case .paste: "Paste"
        case .internalLink: "Internal Link"
        case .sketch: "Sketch"
        case .currentLocation: "Current Location"
        case .timestamp: "Insert Timestamp"
        case .date: "Insert Date"
        case .textCase: "Change Text Case"
        case .heading: "Heading"
        case .bold: "Bold"
        case .italic: "Italic"
        case .tag: "Tag"
        }
    }

    /// Short label used under glyphs (design: "Task", "Link note" …).
    var shortTitle: LocalizedStringKey {
        switch self {
        case .checklist: "Task"
        case .bulletList: "Bullet"
        case .heading: "Heading"
        case .bold: "Bold"
        case .italic: "Italic"
        case .markdownLink: "Web link"
        case .internalLink: "Link note"
        case .tag: "Tag"
        case .formatMarkdown: "Format"
        case .timestamp: "Time"
        case .date: "Date"
        case .dueDate: "Due date"
        case .currentLocation: "Location"
        case .textCase: "Text case"
        case .paste: "Paste"
        case .undo: "Undo"
        case .addMedia: "Media"
        case .addFiles: "Files"
        case .scanDocument: "Scan"
        case .extractText: "Extract text"
        case .sketch: "Sketch"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .addMedia: String(localized: "Add media")
        case .addFiles: String(localized: "Add files")
        case .scanDocument: String(localized: "Scan document")
        case .extractText: String(localized: "Extract text from journal images")
        case .undo: String(localized: "Undo")
        case .formatMarkdown: String(localized: "Format Markdown")
        case .markdownLink: String(localized: "Markdown link")
        case .dueDate: String(localized: "Set due date")
        case .checklist: String(localized: "Checklist")
        case .bulletList: String(localized: "Bullet list")
        case .paste: String(localized: "Paste")
        case .internalLink: String(localized: "Internal link")
        case .sketch: String(localized: "Sketch")
        case .currentLocation: String(localized: "Insert current location")
        case .timestamp: String(localized: "Insert timestamp")
        case .date: String(localized: "Insert date")
        case .textCase: String(localized: "Change text case")
        case .heading: String(localized: "Heading")
        case .bold: String(localized: "Bold")
        case .italic: String(localized: "Italic")
        case .tag: String(localized: "Tag")
        }
    }

    /// SF Symbol, used only where the design has no text glyph (media and
    /// legacy list rows).
    var systemImage: String? {
        switch self {
        case .addMedia: "photo"
        case .addFiles: "paperclip"
        case .scanDocument: "doc.viewfinder"
        case .extractText: "text.viewfinder"
        case .undo: "arrow.uturn.backward"
        case .formatMarkdown: "textformat"
        case .markdownLink: "link"
        case .dueDate: "alarm"
        case .checklist: "checkmark.square"
        case .bulletList: "list.bullet"
        case .paste: "clipboard"
        case .internalLink: nil
        case .sketch: "pencil.tip"
        case .currentLocation: "location"
        case .timestamp: "clock"
        case .date: "calendar"
        case .textCase: nil
        case .heading, .bold, .italic, .tag: nil
        }
    }

    /// Mono text glyph for chips. `nil` for media actions, which keep SF
    /// Symbols (the design has no text glyph for them).
    var textIcon: String? {
        isMedia ? nil : glyph
    }
}

extension CaptureQuickActionGroup {
    var title: LocalizedStringKey {
        switch self {
        case .markdown: "MARKDOWN"
        case .insert: "INSERT"
        case .edit: "EDIT"
        case .media: "ATTACH"
        }
    }
}

/// Capture Bar preferences.
///
/// Two layers of quick-action pins:
/// - **Default row** (`orderedActions` minus `hiddenActions`, i.e.
///   `visibleActions`): the original global Capture Bar configuration. It is
///   the fallback for every route without its own pins.
/// - **Per-route pins** (`pinnedActions(forRoute:)`): an ordered list per
///   `CapturePreset.id`, stored in App Group defaults via
///   `CaptureQuickActionPins` so the keyboard, iPad and Mac read the same row.
///
/// Use `CaptureToolbarPreferences.shared` from views that are not handed an
/// instance (e.g. `RouteQuickActionsView`).
@MainActor
@Observable
final class CaptureToolbarPreferences {
    private struct StoredConfiguration: Codable {
        var order: [String]
        var hidden: [String]
    }

    static let storageKey = "capture.toolbar.configuration.v1"

    /// App-wide instance (standard defaults + App Group pins).
    static let shared = CaptureToolbarPreferences()

    private let defaults: UserDefaults
    private let pinDefaults: UserDefaults?
    private(set) var orderedActions: [CaptureToolbarAction]
    private(set) var hiddenActions: Set<CaptureToolbarAction>
    private(set) var confirmsVoiceNotesBeforeAdding: Bool
    private(set) var timestampFormat: CaptureTimestampFormat
    private(set) var routeRailPlacement: CaptureRouteRailPlacement
    /// Ordered pins for routes the user customized. Routes absent here use
    /// `visibleActions`.
    private(set) var routePins: [String: [CaptureToolbarAction]]
    /// "Same actions on Mac, iPad and keyboard". Default `true`.
    private(set) var syncsQuickActionsAcrossSurfaces: Bool

    // Avoid an actor-isolated synthesized destructor; this type owns no
    // main-actor resources that require isolated teardown.
    nonisolated deinit {}

    /// - Parameters:
    ///   - defaults: storage for the global Capture Bar settings.
    ///   - pinDefaults: storage for per-route pins. When omitted, `.standard`
    ///     uses the App Group (`AppConstants.sharedDefaults`); any other
    ///     `defaults` (tests) keeps the pins in that same suite.
    init(defaults: UserDefaults = .standard, pinDefaults: UserDefaults? = nil) {
        self.defaults = defaults
        let resolvedPinDefaults = pinDefaults
            ?? (defaults === UserDefaults.standard ? (AppConstants.sharedDefaults ?? defaults) : defaults)
        self.pinDefaults = resolvedPinDefaults

        let stored = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(StoredConfiguration.self, from: $0) }

        orderedActions = Self.migratedActionOrder(from: stored?.order)
        var hidden = Set(stored?.hidden.compactMap(CaptureToolbarAction.init(rawValue:)) ?? [])
        if let storedOrder = stored?.order {
            // Saved bars predate the split Markdown chips; keep those bars as
            // they were (the chips stay reachable under •••).
            for action in CaptureToolbarAction.introducedInSignalRedesign
            where !storedOrder.contains(action.rawValue) {
                hidden.insert(action)
            }
        }
        hiddenActions = hidden
        confirmsVoiceNotesBeforeAdding = defaults.bool(forKey: CapturePreferenceKeys.confirmVoiceNoteBeforeAdding)
        timestampFormat = defaults.string(forKey: CapturePreferenceKeys.timestampFormat)
            .flatMap(CaptureTimestampFormat.init(rawValue:))
            ?? .default
        routeRailPlacement = CaptureRouteRailPlacement.resolve(from: defaults)
        let sharedPins = CaptureQuickActionPins.load(from: resolvedPinDefaults)
        routePins = sharedPins.routePins
        syncsQuickActionsAcrossSurfaces = sharedPins.syncsAcrossSurfaces
        persist()
        mirrorTimestampFormat()
    }

    /// Re-reads pins whenever another process (keyboard, share extension)
    /// saves them. Call once for the app-wide instance; the observer lives
    /// for the process.
    static func observeSharedPinChanges() {
        guard !isObservingSharedPinChanges else { return }
        isObservingSharedPinChanges = true
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in
                Task { @MainActor in
                    CaptureToolbarPreferences.shared.reloadSharedPins()
                }
            },
            CaptureQuickActionPins.darwinDidChangeNotificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    private static var isObservingSharedPinChanges = false

    /// Mirrors the Insert Timestamp hour cycle to the App Group so the
    /// keyboard's Time quick action follows the app setting.
    private func mirrorTimestampFormat() {
        guard let pinDefaults, pinDefaults !== defaults else { return }
        pinDefaults.set(timestampFormat.rawValue, forKey: CaptureQuickActionPins.sharedTimestampFormatKey)
    }

    nonisolated static func migratedActionOrder(from storedRawValues: [String]?) -> [CaptureToolbarAction] {
        var seen = Set<CaptureToolbarAction>()
        var order: [CaptureToolbarAction] = []
        for rawValue in storedRawValues ?? [] {
            guard let action = CaptureToolbarAction(rawValue: rawValue),
                  seen.insert(action).inserted else { continue }
            order.append(action)
        }

        for action in CaptureToolbarAction.allCases {
            guard seen.insert(action).inserted else { continue }
            // Keep newly introduced OCR discoverable for existing custom bars
            // instead of silently appending it beyond the initial viewport.
            if action == .extractText,
               let scanIndex = order.firstIndex(of: .scanDocument) {
                order.insert(action, at: scanIndex + 1)
            } else {
                order.append(action)
            }
        }
        return order
    }

    /// The global default row (fallback for routes without their own pins).
    var visibleActions: [CaptureToolbarAction] {
        orderedActions.filter { !hiddenActions.contains($0) }
    }

    func isVisible(_ action: CaptureToolbarAction) -> Bool {
        !hiddenActions.contains(action)
    }

    func setVisible(_ isVisible: Bool, for action: CaptureToolbarAction) {
        if isVisible {
            hiddenActions.remove(action)
        } else {
            hiddenActions.insert(action)
        }
        persist()
    }

    func moveActions(from source: IndexSet, to destination: Int) {
        orderedActions.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    // MARK: Per-route pins

    /// Ordered pinned row for a route (`CapturePreset.id`); `nil` or an
    /// uncustomized route returns the global default row.
    func pinnedActions(forRoute routeID: String?) -> [CaptureToolbarAction] {
        if let routeID, let pins = routePins[routeID] { return pins }
        return visibleActions
    }

    /// Like `pinnedActions(forRoute:)`, but a surface with its own design row
    /// (the Mac workspace) shows `surfaceDefault` when the person has neither
    /// pinned actions for the route nor customized the default row, or when
    /// "Same actions on Mac, iPad and keyboard" is off.
    func pinnedActions(
        forRoute routeID: String?,
        surfaceDefault: [CaptureToolbarAction]
    ) -> [CaptureToolbarAction] {
        guard syncsQuickActionsAcrossSurfaces else { return surfaceDefault }
        if let routeID, let pins = routePins[routeID] { return pins }
        return hasCustomizedDefaultRow ? visibleActions : surfaceDefault
    }

    /// `false` while the default row is still the built-in one: every action
    /// in catalog order with nothing hidden, or a pre-redesign bar whose only
    /// hidden actions are the chips added by the Signal redesign.
    var hasCustomizedDefaultRow: Bool {
        guard orderedActions == CaptureToolbarAction.allCases else { return true }
        return !(hiddenActions.isEmpty || hiddenActions == CaptureToolbarAction.introducedInSignalRedesign)
    }

    /// Every action not pinned on the route, in catalog group order.
    func unpinnedActions(forRoute routeID: String?) -> [CaptureToolbarAction] {
        let pinned = Set(pinnedActions(forRoute: routeID))
        return CaptureQuickActionGroup.allCases
            .flatMap(\.actions)
            .filter { !pinned.contains($0) }
    }

    func hasCustomPins(forRoute routeID: String) -> Bool {
        routePins[routeID] != nil
    }

    func isPinned(_ action: CaptureToolbarAction, forRoute routeID: String?) -> Bool {
        pinnedActions(forRoute: routeID).contains(action)
    }

    /// Replaces a route's pins (creates the override if needed).
    func setPinnedActions(_ actions: [CaptureToolbarAction], forRoute routeID: String) {
        var seen = Set<CaptureToolbarAction>()
        routePins[routeID] = actions.filter { seen.insert($0).inserted }
        persistPins()
    }

    /// Appends `action` to the route's row (copying the default row first).
    func pin(_ action: CaptureToolbarAction, forRoute routeID: String) {
        var pins = pinnedActions(forRoute: routeID)
        guard !pins.contains(action) else { return }
        pins.append(action)
        setPinnedActions(pins, forRoute: routeID)
    }

    func unpin(_ action: CaptureToolbarAction, forRoute routeID: String) {
        setPinnedActions(pinnedActions(forRoute: routeID).filter { $0 != action }, forRoute: routeID)
    }

    /// Pins `action` on the route's row, or unpins it if it is already there
    /// (the Quick actions sheet's edit mode). Returns whether it is now pinned.
    @discardableResult
    func togglePin(_ action: CaptureToolbarAction, forRoute routeID: String) -> Bool {
        if isPinned(action, forRoute: routeID) {
            unpin(action, forRoute: routeID)
            return false
        }
        pin(action, forRoute: routeID)
        return true
    }

    func movePinnedActions(from source: IndexSet, to destination: Int, forRoute routeID: String) {
        var pins = pinnedActions(forRoute: routeID)
        pins.move(fromOffsets: source, toOffset: destination)
        setPinnedActions(pins, forRoute: routeID)
    }

    /// Drops the route's override so it follows the global default row again.
    func resetPins(forRoute routeID: String) {
        routePins[routeID] = nil
        persistPins()
    }

    func setSyncsQuickActionsAcrossSurfaces(_ syncs: Bool) {
        syncsQuickActionsAcrossSurfaces = syncs
        persistPins()
    }

    /// Re-reads App Group pins (e.g. after another process changed them).
    func reloadSharedPins() {
        let sharedPins = CaptureQuickActionPins.load(from: pinDefaults)
        if routePins != sharedPins.routePins { routePins = sharedPins.routePins }
        if syncsQuickActionsAcrossSurfaces != sharedPins.syncsAcrossSurfaces {
            syncsQuickActionsAcrossSurfaces = sharedPins.syncsAcrossSurfaces
        }
    }

    func setConfirmsVoiceNotesBeforeAdding(_ shouldConfirm: Bool) {
        confirmsVoiceNotesBeforeAdding = shouldConfirm
        defaults.set(shouldConfirm, forKey: CapturePreferenceKeys.confirmVoiceNoteBeforeAdding)
    }

    func setRouteRailPlacement(_ placement: CaptureRouteRailPlacement) {
        routeRailPlacement = placement
        defaults.set(placement.rawValue, forKey: CapturePreferenceKeys.routeSideRail)
    }

    func setTimestampFormat(_ format: CaptureTimestampFormat) {
        timestampFormat = format
        defaults.set(format.rawValue, forKey: CapturePreferenceKeys.timestampFormat)
        mirrorTimestampFormat()
    }

    /// Resets the global default row. Per-route pins are left alone; use
    /// `resetPins(forRoute:)` for those.
    func reset() {
        orderedActions = CaptureToolbarAction.allCases
        hiddenActions = []
        persist()
    }

    private func persist() {
        let configuration = StoredConfiguration(
            order: orderedActions.map(\.rawValue),
            hidden: hiddenActions.map(\.rawValue).sorted()
        )
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: Self.storageKey)
        }
        persistPins()
    }

    /// Mirrors the default row and writes route pins to the App Group.
    private func persistPins() {
        CaptureQuickActionPins(
            defaultPins: visibleActions,
            routePins: routePins,
            syncsAcrossSurfaces: syncsQuickActionsAcrossSurfaces
        ).save(to: pinDefaults)
    }
}

#if os(iOS)
struct CaptureToolbarSettingsView: View {
    @Bindable var preferences: CaptureToolbarPreferences
    @State private var editMode: EditMode = .active

    var body: some View {
        List {
            Section {
                Toggle("Show Button Labels", isOn: $showsBarButtonLabels)
                    .tint(Geist.Palette.gray1000)
                    .accessibilityIdentifier("capture_show_button_labels")
                if showsBarButtonLabels {
                    ForEach(CaptureButtonLabel.allCases) { label in
                        Toggle(label.title, isOn: labelVisibilityBinding(for: label))
                            .tint(Geist.Palette.gray1000)
                            .padding(.leading, Geist.Spacing.four)
                            .accessibilityIdentifier("capture_show_button_label_\(label.rawValue)")
                    }
                }
            } header: {
                Text("Button Labels")
            } footer: {
                Text("Show a short name under the capture screen’s buttons. Turn off any you don’t need.")
            }

            if !CaptureThumbRailLayout.removed(from: thumbRailButtons).isEmpty {
                Section {
                    ForEach(CaptureThumbRailLayout.removed(from: thumbRailButtons)) { button in
                        Button {
                            thumbRailButtons = CaptureThumbRailLayout.restoring(button, in: thumbRailButtons)
                        } label: {
                            Label(button.title, systemImage: "plus.circle")
                        }
                        .accessibilityIdentifier("capture_rail_button_restore_\(button.rawValue)")
                    }
                } header: {
                    Text("Removed Rail Buttons")
                } footer: {
                    Text("Hold a button on the capture rail to move or remove it. Tap one here to put it back.")
                }
            }

            Section {
                ForEach(preferences.orderedActions) { action in
                    HStack(spacing: Geist.Spacing.three) {
                        actionIcon(action)
                            .frame(width: 24)
                            .accessibilityHidden(true)
                        Text(action.title)

                        Spacer()
                        Toggle("", isOn: visibilityBinding(for: action))
                            .labelsHidden()
                            .tint(Geist.Palette.gray1000)
                            .accessibilityLabel(action.title)
                    }
                }
                .onMove(perform: preferences.moveActions)
            } header: {
                Text("Default Quick Actions")
            } footer: {
                Text("Drag actions into the order you want. Turn off actions you do not want on the capture bar. Routes without their own quick actions use this row.")
            }

            Section {
                ForEach(routes) { route in
                    // Buttons stay tappable while the list is in edit mode
                    // (NavigationLink rows do not).
                    Button {
                        editingRouteID = route.id
                    } label: {
                        HStack(spacing: Geist.Spacing.three) {
                            CapturePresetIconView(symbolName: route.symbolName, emoji: route.emoji)
                                .frame(width: 24)
                            Text(verbatim: route.displayName)
                            Spacer()
                            Text(preferences.hasCustomPins(forRoute: route.id) ? "Custom" : "Default")
                                .font(Geist.mono(.caption))
                                .foregroundStyle(Geist.muted)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Geist.faint)
                        }
                        .foregroundStyle(Geist.text)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("capture_route_quick_actions_\(route.id)")
                }
            } header: {
                Text("Quick Actions per Route")
            } footer: {
                Text("Pin a different row for each route. It shows above the keyboard while that route is selected.")
            }

            Section {
                Toggle("Thumb Layout", isOn: $usesThumbLayout)
                    .tint(Geist.Palette.gray1000)
                    .accessibilityIdentifier("capture_thumb_layout")
            } header: {
                Text("Layout")
            } footer: {
                Text("On iPhone, keep routes, actions and Speak in one column on the Route Rail side, with Speak in the bottom corner under your thumb. Turn it off for the header and bottom bar.")
            }

            Section {
                Picker("Route Rail", selection: routeRailPlacementBinding) {
                    Text("Off").tag(CaptureRouteRailPlacement.off)
                    Text("Left").tag(CaptureRouteRailPlacement.left)
                    Text("Right").tag(CaptureRouteRailPlacement.right)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("capture_route_rail_placement")
            } header: {
                Text("Route Rail")
            } footer: {
                Text(usesThumbLayout
                    ? "Which edge the thumb layout sits on. Off uses the right edge."
                    : "On iPhone, show your routes in a column just above Speak so you can switch with one thumb. The route bar at the top stays.")
            }

            Section {
                Picker("Timestamp Format", selection: timestampFormatRawValueBinding) {
                    ForEach(CaptureTimestampFormat.allCases) { format in
                        Text(verbatim: format.rawValue).tag(format.rawValue)
                    }
                }
                .accessibilityIdentifier("capture_timestamp_format")
            } header: {
                Text("Insert Timestamp")
            } footer: {
                Text("The Capture Bar uses this explicit hour cycle instead of inferring it from the device setting.")
            }

            Section {
                Toggle(
                    "Review Before Adding",
                    isOn: voiceConfirmationBinding
                )
                .tint(Geist.Palette.gray1000)
                .accessibilityIdentifier("capture_voice_review_before_adding")
            } header: {
                Text("Voice Notes")
            } footer: {
                Text("Off by default. After you tap Done, Vox.md adds the recording and, when available, its on-device transcript to the current draft automatically. Turn this on to play, retry, copy, or review them before adding.")
            }

            Section {
                Toggle(
                    "Confirm Route Sends",
                    isOn: presetSendConfirmationBinding
                )
                .tint(Geist.Palette.gray1000)
                .accessibilityIdentifier("capture_preset_send_confirmation")
            } header: {
                Text("Routes")
            } footer: {
                Text("Off by default. Turn this on to confirm before a Capture is sent with a route. The sent-note toast also offers Undo for a few seconds after every composer send.")
            }

            Section {
                Picker("Page Size", selection: $scanPageSize) {
                    ForEach(DocumentScanPageSize.allCases) { size in
                        Text(size.title).tag(size.rawValue)
                    }
                }
                .accessibilityIdentifier("capture_scan_page_size")
                Picker("JPEG Quality", selection: $scanJPEGQuality) {
                    ForEach(DocumentScanOptions.jpegQualityChoices, id: \.self) { quality in
                        Text(verbatim: "\(Int((quality * 100).rounded()))%").tag(quality)
                    }
                }
                .accessibilityIdentifier("capture_scan_jpeg_quality")
                Toggle("Recognize Text", isOn: $scanRecognizesText)
                    .tint(Geist.Palette.gray1000)
                    .accessibilityIdentifier("capture_scan_recognize_text")
            } header: {
                Text("Scans")
            } footer: {
                Text("Exact Size makes each PDF page match the scanned document with no border; Letter and A4 center it on a page with a margin. Turn off Recognize Text to keep recognized text out of the note.")
            }

            Section {
                Button("Reset Quick Actions", role: .destructive) {
                    preferences.reset()
                }
            }
        }
        .navigationTitle("Capture Bar")
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.editMode, $editMode)
        .navigationDestination(item: $editingRouteID) { routeID in
            RouteQuickActionsView(presetID: routeID, preferences: preferences)
        }
        .onAppear {
            routes = CapturePresetStore.loadFlows(persistMigrations: false).filter(\.isEnabled)
        }
    }

    @State private var editingRouteID: String?
    @State private var routes: [CapturePreset] = CapturePresetStore.loadFlows(persistMigrations: false)
        .filter(\.isEnabled)

    private func visibilityBinding(for action: CaptureToolbarAction) -> Binding<Bool> {
        Binding(
            get: { preferences.isVisible(action) },
            set: { preferences.setVisible($0, for: action) }
        )
    }

    private func labelVisibilityBinding(for label: CaptureButtonLabel) -> Binding<Bool> {
        Binding(
            get: { !CaptureBarButtonLabels.hiddenLabels(from: hiddenBarButtonLabels).contains(label) },
            set: { isShown in
                var hidden = CaptureBarButtonLabels.hiddenLabels(from: hiddenBarButtonLabels)
                if isShown { hidden.remove(label) } else { hidden.insert(label) }
                hiddenBarButtonLabels = CaptureBarButtonLabels.storedValue(hiding: hidden)
            }
        )
    }

    private var voiceConfirmationBinding: Binding<Bool> {
        Binding(
            get: { preferences.confirmsVoiceNotesBeforeAdding },
            set: { preferences.setConfirmsVoiceNotesBeforeAdding($0) }
        )
    }

    private var routeRailPlacementBinding: Binding<CaptureRouteRailPlacement> {
        Binding(
            get: { preferences.routeRailPlacement },
            set: { preferences.setRouteRailPlacement($0) }
        )
    }

    private var timestampFormatRawValueBinding: Binding<String> {
        Binding(
            get: { preferences.timestampFormat.rawValue },
            set: {
                preferences.setTimestampFormat(
                    CaptureTimestampFormat(rawValue: $0) ?? .default
                )
            }
        )
    }

    @AppStorage(CapturePreferenceKeys.confirmPresetSend)
    private var confirmsPresetSend = false

    @AppStorage(CapturePreferenceKeys.showsBarButtonLabels)
    private var showsBarButtonLabels = CaptureBarButtonLabels.defaultValue

    @AppStorage(CapturePreferenceKeys.hiddenBarButtonLabels)
    private var hiddenBarButtonLabels = ""

    @AppStorage(CapturePreferenceKeys.thumbRailButtons)
    private var thumbRailButtons = ""

    @AppStorage(CapturePreferenceKeys.thumbLayout)
    private var usesThumbLayout = CaptureThumbLayout.defaultValue

    @AppStorage(CapturePreferenceKeys.scanPageSize)
    private var scanPageSize = DocumentScanPageSize.letter.rawValue

    @AppStorage(CapturePreferenceKeys.scanJPEGQuality)
    private var scanJPEGQuality = Double(DocumentScanOptions.defaultJPEGQuality)

    @AppStorage(CapturePreferenceKeys.scanRecognizesText)
    private var scanRecognizesText = true

    private var presetSendConfirmationBinding: Binding<Bool> {
        Binding(
            get: { confirmsPresetSend },
            set: { confirmsPresetSend = $0 }
        )
    }

    @ViewBuilder
    private func actionIcon(_ action: CaptureToolbarAction) -> some View {
        if let systemImage = action.systemImage {
            Image(systemName: systemImage)
                .foregroundStyle(Geist.text)
        } else {
            Text(action.textIcon ?? "")
                .font(Geist.mono(.footnote, medium: true))
                .foregroundStyle(Geist.text)
        }
    }
}
#endif
