import AVFoundation
import Combine
import Photos
import PhotosUI
import StoreKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
import VoxboardShared

private enum KeyboardLaunchPhase: Equatable {
    case starting
    case ready
    case error
}

private struct KeyboardReturnGuidance: Equatable, Identifiable {
    let id = UUID()
    var phase: KeyboardLaunchPhase
}

private struct InitialComposerFocusTaskID: Equatable {
    let isPending: Bool
    let hasCompletedInitialLoad: Bool
    let defersForReleaseNotes: Bool
}

enum CaptureRecordingMode: String, CaseIterable, Identifiable {
    case draft
    case preset

    var id: Self { self }

    /// Resolves the persisted recording result mode. A missing or invalid
    /// stored value maps to `.draft` ("Add to Draft") — the default for new
    /// installs and the migration default for existing users upgrading to
    /// 2.8, where the recording result previously reset every launch.
    init(persistedRawValue: String?) {
        self = Self(rawValue: persistedRawValue ?? "") ?? .draft
    }
}

/// Rolling live-recording waveform: the newest levels read in the recording
/// red, older history fades to grey (Signal live recording artboard).
private struct CaptureRecordingWaveform: View {
    let levels: [Float]
    var isPaused = false

    private let minFraction: CGFloat = 0.08
    private let maxHeight: CGFloat = 56
    private let barWidth: CGFloat = 3
    private let barSpacing: CGFloat = 3

    var body: some View {
        HStack(spacing: barSpacing) {
            ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                Capsule()
                    .fill(color(for: index))
                    .frame(
                        width: barWidth,
                        height: maxHeight * max(minFraction, CGFloat(level))
                    )
                    .animation(.easeInOut(duration: 0.08), value: level)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: maxHeight)
        .accessibilityHidden(true)
    }

    private func color(for index: Int) -> Color {
        guard !isPaused else { return Geist.Palette.gray500 }
        return index >= levels.count - 14 ? Geist.recording : Geist.Palette.gray500
    }
}

struct QuickCaptureView: View {
    @Bindable var viewModel: QuickCaptureViewModel
    @Bindable var persistentRecorder: PersistentRecorder
    @Binding var pendingKeyboardLaunch: Bool
    @Binding var pendingWidgetRecord: Bool
    let captureToolbarPreferences: CaptureToolbarPreferences
    let openSettings: () -> Void
    /// Regular-width arrangement (iPad, Duo inner, wide Split View). See
    /// `CaptureComposerLayout`; `.compact` is the phone layout.
    let layout: CaptureComposerLayout
    /// Lets a route pane beside the composer trigger Send.
    let commands: CaptureComposerCommands?

    @Environment(TranscriptStore.self) private var transcriptStore
    @Environment(UsageTracker.self) private var usageTracker
    @Environment(StoreManager.self) private var storeManager
    @Environment(WatchRecordingPipeline.self) private var watchRecordingPipeline
    @Environment(\.defersCaptureInputFocusForReleaseNotes) private var defersCaptureInputFocusForReleaseNotes
    @Environment(\.releaseNotesArePresented) private var releaseNotesArePresented
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone
    @Environment(\.adaptiveHingeState) private var hingeState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var workspaceWidth: CGFloat = 0
    @State private var previewIsEnabled = false

    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var selectedScreenshots: [PhotosPickerItem] = []
    @State private var selectedOCRPhotos: [PhotosPickerItem] = []
    @State private var showsPhotoPicker = false
    @State private var showsScreenshotPicker = false
    @State private var showsOCRPhotoPicker = false
    @State private var showsCamera = false
    @State private var showsFileImporter = false
    @State private var showsScanner = false
    @State private var showsJournalPageCapture = false
    @State private var showsSketch = false
    @State private var showsLinkPrompt = false
    @State private var showsCaptureHistory = false
    @State private var showsVaultFiles = false
    /// Raw/formatted Markdown in the editor, remembered across launches.
    @AppStorage("capture.editor.showsRawMarkdown") private var showsRawMarkdown = false
    @State private var showsRoutePicker = false
    #if DEBUG
    @State private var debugBannerHeight: CGFloat?
    @State private var debugComposerHeight: CGFloat?
    #endif
    @State private var showsDueDate = false
    @State private var showsQuickActionsEditor = false
    @State private var showsInternalLinks = false
    @State private var showsPaywall = false
    @State private var paywallContext: PaywallContext = .limit
    @State private var showsAudioImporter = false
    @State private var showsVoiceCaptureDetails = false
    @State private var showsRecordingControlHelp = false
    @State private var showsWatchRecordingQueue = false
    /// Durable recording result mode ("Add to Draft" vs "Send Immediately").
    /// `recordingMode` seeds from this persisted value at first render and
    /// writes back through the details-bar picker binding, so the choice
    /// survives relaunches instead of resetting to "Send Immediately".
    @AppStorage(CapturePreferenceKeys.defaultRecordingResultMode)
    private var persistedRecordingResultMode = CaptureRecordingMode.draft.rawValue
    @State private var recordingMode: CaptureRecordingMode = .init(
        persistedRawValue: UserDefaults.standard.string(
            forKey: CapturePreferenceKeys.defaultRecordingResultMode
        )
    )
    /// A per-preset manual choice for the Audio switch. `nil` follows the
    /// preset's own "Save audio" setting; cleared whenever the preset changes.
    @State private var attachRecordingAudioOverride: Bool?
    @State private var lastStartedRecordingMode: CaptureRecordingMode = .preset
    @State private var microphonePermissionTask: Task<Void, Never>?
    /// One Lock Screen / widget launch at a time; a duplicate delivery of the
    /// same press is dropped instead of racing the first start (#115).
    @State private var widgetRecordLaunches = WidgetRecordingLaunchCoordinator()
    /// A draft launch is waiting for earlier work on the composer to finish.
    @State private var isWidgetRecordWaitingForComposer = false
    @State private var showsMicrophoneSettings = false
    @State private var showsFirstNoteFolderPicker = false
    @State private var isSavingFirstNoteFolder = false
    @State private var firstNoteReceipt: CaptureReceipt?
    @State private var firstNoteDocument: FirstNoteDocument?
    @AppStorage(CapturePreferenceKeys.firstNoteSaved, store: AppConstants.sharedDefaults)
    private var hasSavedFirstNote = false
    /// The plans are offered once, right after the first free note is saved.
    @AppStorage("vox.freeNotesOfferShown.v1", store: AppConstants.sharedDefaults)
    private var hasOfferedPlansAfterFreeNote = false
    /// Waiting to offer the plans until nothing else (What's New) covers the screen.
    @State private var freeNoteOfferPending = false
    @State private var setupChoseFolder = false
    @State private var keyboardLaunchPhase: KeyboardLaunchPhase?
    @State private var keyboardReturnGuidance: KeyboardReturnGuidance?
    @State private var fileExportToast: FileExportToast?
    @State private var flows: [CapturePreset] = CapturePresetStore.loadFlows()
    @State private var selectedFlowId: String = CapturePresetStore.selectedFlowId()
    @State private var observedPresetData: Data?
    @State private var linkText = ""
    private var isProcessingMedia: Bool {
        get { viewModel.isProcessingMedia }
        nonmutating set { viewModel.isProcessingMedia = newValue }
    }
    @State private var isExtractingText = false
    @State private var isFindingLocation = false
    @State private var locationRequestTask: Task<Void, Never>?
    @State private var showsSentToast = false
    /// Waits out a success toast before the App Store review prompt may ask.
    @State private var reviewPromptTask: Task<Void, Never>?
    @State private var sentUndoSnapshot: SentCaptureUndoSnapshot?
    @State private var sentToastPresentationID: UUID?
    @State private var showsPresetSendConfirmation = false
    @AppStorage(CapturePreferenceKeys.confirmPresetSend) private var confirmsPresetSend = false
    @AppStorage(CapturePreferenceKeys.showsBarButtonLabels)
    private var showsBarButtonLabels = CaptureBarButtonLabels.defaultValue
    @AppStorage(CapturePreferenceKeys.hiddenBarButtonLabels)
    private var hiddenBarButtonLabels = ""
    @AppStorage(CapturePreferenceKeys.thumbRailButtons)
    private var thumbRailButtons = ""
    @AppStorage(CapturePreferenceKeys.thumbLayout)
    private var thumbLayoutEnabled = CaptureThumbLayout.defaultValue
    @State private var composerSelection = NSRange(location: 0, length: 0)
    @State private var composerIsFocused = false
    /// The editor's text height, so the iPad Pencil card can sit right under it.
    @State private var composerContentHeight: CGFloat = 0
    /// The editor's on-screen height, so the quote can step aside when the
    /// keyboard and attachments leave no room beside the Route prompt.
    @State private var composerViewportHeight: CGFloat = .infinity
    /// iPhone: the floating header's height (the editor's top inset) and
    /// whether the writer is scrolling text beneath it.
    @State private var floatingChromeHeight: CGFloat = 0
    /// Thumb layout (#303): the canvas height and where the bottom bar (or,
    /// while recording, the dock) starts in it, so the rail comes down to
    /// sit right above Speak instead of stopping above the attachments and
    /// path line.
    @State private var captureCanvasHeight: CGFloat = 0
    @State private var thumbBarTopY: CGFloat?
    /// The rail's bottom edge in the canvas: it runs past the canvas (#403).
    @State private var thumbRailMaxY: CGFloat?
    @State private var captureControlsTopY: CGFloat?
    @State private var controlsHeight: CGFloat = 0
    @State private var floatingChromeState = QuickCaptureFloatingChrome.State()
    /// True while an on-screen keyboard (or the ••• panel in its place) is up.
    /// A hardware keyboard only shows the accessory bar, which stays false.
    @State private var hasPerformedInitialLoad = false
    @State private var hasCompletedInitialLoad = false
    @State private var initialComposerFocusIsPending = false
    @State private var composerController = MarkdownComposerController()
    /// Play in the bar: replays the open note's recordings (#206).
    @State private var noteRecordingPlayer = NoteRecordingPlayer()
    /// The open note embeds a recording Play can replay (checked off the
    /// render path: a video embed counts only when its file is audio-only).
    @State private var noteHasRecording = false
    @State private var locationService = CaptureLocationService()
    @State private var inspirationQuote = InspirationQuote.fallback
    @State private var hasLoadedInspirationQuote = false
    @State private var recordingAudioLevels: [Float] = Array(repeating: 0, count: Self.recordingWaveformBarCount)
    @State private var showsAttachSheet = false
    @State private var pendingAttachAction: CaptureAttachAction?
    /// Push-to-talk: the Speak capsule records while held and stops on release.
    @State private var speakLongPressTask: Task<Void, Never>?
    @State private var speakLongPressFired = false
    @State private var isSpeakPressed = false
    @State private var vaultIsReachable = true
    @State private var showsVaultRegrantPicker = false
    @State private var pendingCaptureCount = 0
    @State private var recentPhotos = CaptureRecentPhotosModel()
    @State private var showsWhiteboardScanner = false
    @State private var showsWhiteboardCamera = false

    private static let recordingWaveformBarCount = 44

    init(
        viewModel: QuickCaptureViewModel,
        persistentRecorder: PersistentRecorder,
        pendingKeyboardLaunch: Binding<Bool>,
        pendingWidgetRecord: Binding<Bool>,
        captureToolbarPreferences: CaptureToolbarPreferences,
        openSettings: @escaping () -> Void,
        layout: CaptureComposerLayout = .compact,
        commands: CaptureComposerCommands? = nil
    ) {
        self.viewModel = viewModel
        self.persistentRecorder = persistentRecorder
        _pendingKeyboardLaunch = pendingKeyboardLaunch
        _pendingWidgetRecord = pendingWidgetRecord
        self.captureToolbarPreferences = captureToolbarPreferences
        self.openSettings = openSettings
        self.layout = layout
        self.commands = commands
        #if DEBUG
        let screenshotStory = RootDestination.localizationScreenshotStory
        _showsVoiceCaptureDetails = State(
            initialValue: screenshotStory == "02-live-recording"
                || screenshotStory == "05-live-recording"
        )
        #endif
    }

    // State and effects live here; presentation crosses concrete section
    // boundaries. See docs/capture-view-regression-tests.md before adding UI.
    var body: CaptureViewSection { presentedContent }

    private var captureContent: CaptureViewSection {
        CaptureViewSection {
            QuickCaptureCanvas(
                showsDestination: !isLocalizationScreenshot
                    && (showsFirstNoteGuide || routeNeedsVaultGuidance),
                showsWatchStatus: watchRecordingPipeline.hasVisibleItems,
                showsAttachments: !viewModel.draft.additionalPayloads.isEmpty,
                header: captureHeader,
                ocrProgress: captureOCRProgressBanner,
                destination: destinationGuidance,
                watchStatus: watchRecordingStatusCard,
                composer: composerWithInlineTools,
                attachments: attachmentStrip,
                controls: captureControls,
                keyboardGuidance: keyboardGuidanceOverlay,
                error: captureErrorOverlay,
                fileExport: fileExportOverlay,
                sentToast: sentToastOverlay,
                showsPreview: showsInlinePreview,
                preview: draftPreview,
                floatingChrome: floatsCaptureHeader ? floatingChromeState : nil,
                floatingChromeHeightChanged: { height in
                    if abs(floatingChromeHeight - height) > 0.5 { floatingChromeHeight = height }
                },
                floatingChromeSolidEdge: !usesThumbLayout,
                controlsOverlapNote: controlsAreGlass,
                controlsHeightChanged: { controlsHeight = $0 },
                // Thumb layout: the rail spans the editor, the attachments and
                // the path line (#303), and scrolls under the header and the
                // bottom bar (#403).
                rail: usesThumbLayout ? thumbRail : nil,
                railAlignment: railPlacement.overlayAlignment(for: layoutDirection)
            )
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { captureCanvasHeight = $0 }
            .coordinateSpace(.named(Self.captureCanvasSpace))
            .overlay { liveRecordingScreen }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { workspaceWidth = $0 }
            // The Signal header (route pill, Activity, Settings) replaces the
            // empty navigation bar on the capture root.
            .toolbar(.hidden, for: .navigationBar)
            .onAppear(perform: registerComposerCommands)
            .onChange(of: viewModel.canSubmit && !captureSubmissionIsBlocked, initial: true) { _, canSend in
                commands?.canSend = canSend
            }
        }
    }

    // MARK: Regular-width layout

    /// Exposes Send to a route pane beside the composer (`CaptureComposerCommands`).
    private func registerComposerCommands() {
        commands?.send = {
            if captureSubmissionRequiresUnlock {
                presentPaywall(context: .captureLimit)
            } else {
                sendComposerCapture()
            }
        }
    }

    /// Phone: the header floats and the note scrolls beneath it. The iPad
    /// panes keep their fixed header row.
    private var floatsCaptureHeader: Bool {
        layout == .compact
    }

    /// Phone: the controls are liquid glass over the note.
    private var controlsAreGlass: Bool { layout == .compact }

    /// The editor's bottom inset: room for the glass controls when no
    /// attachment strip sits between them and the note.
    private var composerBottomInset: CGFloat {
        controlsAreGlass && viewModel.draft.additionalPayloads.isEmpty ? controlsHeight : 0
    }

    /// The editor's top inset: room for the floating header.
    private var composerTopInset: CGFloat {
        floatsCaptureHeader ? floatingChromeHeight : 0
    }

    private var showsInlinePencil: Bool {
        layout.isRegular && UIDevice.current.userInterfaceIdiom == .pad
    }

    /// iPad keeps an inline "Draw with Pencil" canvas directly under the text
    /// (iPad board): the editor is as tall as its text, up to the room left
    /// above the card, and scrolls past that.
    private var composerWithInlineTools: CaptureViewSection {
        CaptureViewSection {
            if showsInlinePencil {
                VStack(alignment: .leading, spacing: 0) {
                    composer
                        .frame(minHeight: 96, maxHeight: max(96, composerContentHeight))
                        .layoutPriority(1)
                    AdaptivePencilSketchArea(viewModel: viewModel)
                        .padding(.horizontal, layout == .regularSidebar ? 28 : 20)
                        .padding(.bottom, Geist.Spacing.two)
                    // Empty room under the card still means "write here".
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { composerIsFocused = true }
                        .accessibilityHidden(true)
                }
            } else {
                // Phone route rail (#160): overlaid so the editor frame and
                // the controls below keep their layout. The thumb layout's
                // rail is overlaid on the whole canvas (`captureContent`).
                composer
                    .overlay(alignment: railPlacement.overlayAlignment(for: layoutDirection)) {
                        if !usesThumbLayout {
                            routeSideRail
                        }
                    }
            }
        }
    }

    /// The rail is the route switcher when it is drawn (it needs 2+ routes),
    /// so the header stops repeating every route and only names the active one.
    private var routeRailReplacesHeaderPills: Bool {
        Self.routeRailReplacesHeaderPills(railShown: showsRouteSideRail, routeCount: enabledFlows.count)
    }

    static func routeRailReplacesHeaderPills(railShown: Bool, routeCount: Int) -> Bool {
        railShown && routeCount > 1
    }

    private var showsRouteSideRail: Bool {
        layout == .compact
            && captureToolbarPreferences.routeRailPlacement != .off
            && !isLocalizationScreenshot
            && !usesThumbLayout
    }

    /// Phone thumb layout: no header row or bottom bar; routes and actions in
    /// one rail, Speak in the bottom corner (`CaptureThumbRail`).
    private var usesThumbLayout: Bool {
        Self.usesThumbLayout(
            enabled: thumbLayoutEnabled,
            layout: layout,
            isCoverScreen: isCoverScreen,
            isLocalizationScreenshot: isLocalizationScreenshot
        )
    }

    /// iPhone only: iPad panes and the Duo cover screen keep their layout,
    /// and App Store screenshot runs keep the layout they were scripted for.
    static func usesThumbLayout(
        enabled: Bool,
        layout: CaptureComposerLayout,
        isCoverScreen: Bool,
        isLocalizationScreenshot: Bool
    ) -> Bool {
        enabled && layout == .compact && !isCoverScreen && !isLocalizationScreenshot
    }

    /// The edge the rail sits on. The thumb layout always has one.
    private var railPlacement: CaptureRouteRailPlacement {
        usesThumbLayout
            ? CaptureThumbLayout.railPlacement(for: captureToolbarPreferences.routeRailPlacement)
            : captureToolbarPreferences.routeRailPlacement
    }

    /// True when the rail, and so Speak's corner, is on the trailing edge.
    private var railIsTrailing: Bool {
        railPlacement.overlayAlignment(for: layoutDirection) == .bottomTrailing
    }

    /// Keeps text clear of the rail: its column plus padding, minus the
    /// editor's own 20pt gutter.
    private var routeSideRailGutter: UIEdgeInsets {
        guard let railWidth = routeSideRailWidth else { return .zero }
        return Self.sideRailGutter(railWidth: railWidth, placement: railPlacement)
    }

    /// The width of the rail that overlays must stay clear of, if there is one.
    private var routeSideRailWidth: CGFloat? {
        if usesThumbLayout { return CaptureThumbRail.width }
        guard showsRouteSideRail, enabledFlows.count > 1 else { return nil }
        return CaptureRouteSideRail.hitTargetSide
    }

    /// Insets for the live-note banner so its card ends before the rail (#679).
    /// `liveNoteBannerSection` applies exactly this, and the tests call it.
    static func liveNoteBannerInsets(
        railWidth: CGFloat?, placement: CaptureRouteRailPlacement, isRTL: Bool
    ) -> EdgeInsets {
        guard let railWidth else { return EdgeInsets() }
        return sideRailContentInsets(
            gutter: sideRailGutter(railWidth: railWidth, placement: placement), isRTL: isRTL
        )
    }

    /// The rail's column plus padding, minus the editor's own 20pt gutter, on
    /// the physical edge the rail sits on.
    static func sideRailGutter(railWidth: CGFloat, placement: CaptureRouteRailPlacement) -> UIEdgeInsets {
        let extra = railWidth + 2 * Geist.Spacing.one - 16
        switch placement {
        case .left: return UIEdgeInsets(top: 0, left: extra, bottom: 0, right: 0)
        case .right: return UIEdgeInsets(top: 0, left: 0, bottom: 0, right: extra)
        case .off: return .zero
        }
    }

    /// The rail gutter as SwiftUI insets for overlays drawn over the editor
    /// (the empty-note quote, the live-note banner). The gutter is a physical
    /// edge, so map it.
    private var routeSideRailContentInsets: EdgeInsets {
        Self.sideRailContentInsets(gutter: routeSideRailGutter, isRTL: layoutDirection == .rightToLeft)
    }

    static func sideRailContentInsets(gutter: UIEdgeInsets, isRTL: Bool) -> EdgeInsets {
        EdgeInsets(
            top: 0,
            leading: isRTL ? gutter.right : gutter.left,
            bottom: 0,
            trailing: isRTL ? gutter.left : gutter.right
        )
    }

    private var routeSideRail: CaptureViewSection {
        CaptureViewSection {
            if showsRouteSideRail {
                CaptureRouteSideRail(
                    profiles: enabledFlows.map(\.captureProfile),
                    selectedID: viewModel.draft.voxID ?? selectedFlow.id,
                    isEnabled: viewModel.canSelectCapturePreset,
                    select: { id in
                        guard let flow = flows.first(where: { $0.id == id }) else { return }
                        selectFlow(flow)
                    }
                )
                .padding(.horizontal, Geist.Spacing.one)
                .transition(.opacity)
            }
        }
    }

    // MARK: Thumb layout

    private var thumbRail: CaptureViewSection {
        CaptureViewSection {
            CaptureThumbRail(
                profiles: enabledFlows.map(\.captureProfile),
                selectedID: viewModel.draft.voxID ?? selectedFlow.id,
                routesEnabled: viewModel.canSelectCapturePreset,
                showsRouteName: showsCaption(.route),
                actions: { captioned in thumbRailActions(captioned: captioned) },
                select: { id in
                    guard let flow = flows.first(where: { $0.id == id }) else { return }
                    selectFlow(flow)
                },
                cornerControl: thumbRailCornerControl,
                // Rests below the floating header, right above the bottom row.
                topInset: composerTopInset + Geist.Spacing.two,
                bottomInset: thumbRailBottomInset
            )
            .padding(.horizontal, Geist.Spacing.one)
            .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .named(Self.captureCanvasSpace)).maxY
            } action: { thumbRailMaxY = $0 }
        }
    }

    static let captureCanvasSpace = "quickCaptureCanvas"

    /// The rail's distance from the canvas bottom: it stops just above the
    /// bottom bar (or the recording dock), with the attachments and path
    /// line beside it.
    private var thumbRailBottomInset: CGFloat {
        let floor = usesInlineRecordingDock ? captureControlsTopY : (thumbBarTopY ?? captureControlsTopY)
        // The rail runs past the canvas into the home indicator area, so
        // measure from its own bottom.
        return Self.thumbRailBottomInset(canvasHeight: thumbRailMaxY ?? captureCanvasHeight, floorY: floor)
    }

    static func thumbRailBottomInset(canvasHeight: CGFloat, floorY: CGFloat?) -> CGFloat {
        guard let floorY, canvasHeight > 0 else { return Geist.Spacing.one }
        return max(0, canvasHeight - floorY) + Geist.Spacing.one
    }

    /// Room kept free on the rail's side for what sits beside the rail in the
    /// thumb layout (attachments, path line, cards above the bottom bar).
    private var thumbRailClearance: CGFloat {
        usesThumbLayout ? CaptureThumbRail.width + Geist.Spacing.one : 0
    }

    private var thumbRailEdge: Edge.Set {
        railIsTrailing ? .trailing : .leading
    }

    /// While typing, Hide keyboard sits at the rail's foot, right above
    /// Speak (#303), not in the bottom strip.
    private var thumbRailCornerControl: CaptureViewSection? {
        guard composerIsFocused, !usesInlineRecordingDock else { return nil }
        return CaptureViewSection {
            Button(action: toggleKeyboard) {
                Image(systemName: "keyboard.chevron.compact.down")
            }
            .buttonStyle(SignalCircleButtonStyle(ringed: true))
            .accessibilityLabel("Hide keyboard")
            .accessibilityIdentifier("capture_hide_keyboard")
        }
    }

    /// Top to bottom: Aa (raw/formatted Markdown), Settings, Activity, Files (at rest only: they give way
    /// while typing, as the header buttons did, and while recording, when the
    /// dock takes the room), Attach, Play (a note with a recording, #206), then
    /// New note or Send nearest the routes.
    /// `captioned` is false when the rail runs short of room and drops the
    /// captions to keep every control whole (`CaptureThumbRail`).
    private func thumbRailActions(captioned: Bool) -> CaptureViewSection {
        CaptureViewSection {
            VStack(spacing: Geist.Spacing.two) {
                keyboardListeningIndicator
                ForEach(CaptureThumbRailLayout.shown(from: thumbRailButtons)) { button in
                    thumbRailButton(button, captioned: captioned)
                }
                if showsNoteRecordingControl {
                    CaptureThumbRailItem(
                        control: noteRecordingControl,
                        caption: noteRecordingPlayer.isPlaying ? railCaption("Pause", .play, captioned: captioned) : railCaption("Play", .play, captioned: captioned)
                    )
                    .transition(.opacity)
                }
                thumbRailPrimaryAction(captioned: captioned)
            }
        }
    }

    /// One customizable rail button, when it applies right now. Holding it
    /// down offers to move or remove it (#384).
    private func thumbRailButton(_ button: CaptureThumbRailButton, captioned: Bool) -> CaptureViewSection {
        let atRest = !composerIsFocused && !persistentRecorder.isAppRecordingSegmentActive
        return CaptureViewSection {
            switch button {
            case .format where !persistentRecorder.isAppRecordingSegmentActive:
                editableRailItem(button, control: thumbMarkdownModeToggle, caption: railCaption("Format", .format, captioned: captioned))
            case .settings where atRest:
                editableRailItem(button, control: settingsButton, caption: railCaption("Settings", .settings, captioned: captioned))
            case .activity where atRest:
                editableRailItem(button, control: activityButton, caption: railCaption("Activity", .activity, captioned: captioned))
            case .files where atRest && viewModel.liveNotesEnabled:
                editableRailItem(button, control: filesButton, caption: railCaption("Files", .files, captioned: captioned))
            case .attach where !captureFooterIsVaultUnreachable:
                editableRailItem(button, control: attachControl, caption: railCaption("Attach", .attach, captioned: captioned))
            default:
                EmptyView()
            }
        }
    }

    private func editableRailItem(
        _ button: CaptureThumbRailButton,
        control: CaptureViewSection,
        caption: String?
    ) -> CaptureViewSection {
        CaptureViewSection {
            CaptureThumbRailItem(control: control, caption: caption)
                .contextMenu {
                    Button {
                        thumbRailButtons = CaptureThumbRailLayout.moving(button, by: -1, in: thumbRailButtons)
                    } label: {
                        Label("Move up", systemImage: "arrow.up")
                    }
                    .disabled(!CaptureThumbRailLayout.canMove(button, by: -1, in: thumbRailButtons))
                    Button {
                        thumbRailButtons = CaptureThumbRailLayout.moving(button, by: 1, in: thumbRailButtons)
                    } label: {
                        Label("Move down", systemImage: "arrow.down")
                    }
                    .disabled(!CaptureThumbRailLayout.canMove(button, by: 1, in: thumbRailButtons))
                    if button.isRemovable {
                        Button(role: .destructive) {
                            thumbRailButtons = CaptureThumbRailLayout.removing(button, from: thumbRailButtons)
                        } label: {
                            Label("Remove from rail", systemImage: "xmark")
                        }
                    }
                }
        }
    }

    private func thumbRailPrimaryAction(captioned: Bool) -> CaptureViewSection {
        CaptureViewSection {
            if viewModel.liveNotesEnabled, !viewModel.selectedRouteIsRemoteOnly {
                if footerShowsSend {
                    CaptureThumbRailItem(control: newNoteControl, caption: railCaption("New note", .newNote, captioned: captioned))
                }
            } else if footerShowsSend, !captureFooterIsVaultUnreachable {
                CaptureThumbRailItem(control: sendRouteControl, caption: railCaption("Send", .send, captioned: captioned))
            }
        }
    }

    /// `captioned` has no default: a rail control has to follow the rail
    /// when it drops its captions for room (#239); the bottom row keeps them.
    private func railCaption(_ title: String.LocalizationValue, _ label: CaptureButtonLabel, captioned: Bool) -> String? {
        showsCaption(label) && captioned ? String(localized: title) : nil
    }

    /// The bottom row: the route's quick actions, then Record new and Speak,
    /// with Speak in the corner under the rail.
    private var thumbActionBar: CaptureViewSection {
        CaptureViewSection {
            VStack(spacing: Geist.Spacing.two) {
                Group {
                    if !composerIsFocused, captureHintRowHasContent {
                        captureHintRow
                    }
                    if Self.thumbShowsPathLine(
                        status: viewModel.liveNoteStatus,
                        needsSaveNow: viewModel.liveNoteStatus == .idle && viewModel.canSaveNewLiveNoteNow,
                        isAppending: viewModel.noteMode.map(Self.thumbLayoutShowsNoteMode) ?? false
                    ) {
                        thumbPathLine
                    }
                }
                .padding(.horizontal, Geist.Spacing.two)
                // Beside the rail, which comes down to the bottom row (#303).
                .padding(thumbRailEdge, thumbRailClearance)
                // Speak and Record new stay pinned in their corner (#312) and
                // "•••" at the other end (#280); only the pins scroll
                // between them (#236).
                thumbScrollingBar
                    .onGeometryChange(for: CGFloat.self) {
                        $0.frame(in: .named(Self.captureCanvasSpace)).minY
                    } action: { thumbBarTopY = $0 }
                    .onDisappear { thumbBarTopY = nil }
            }
            .padding(.top, Geist.Spacing.one)
            .padding(.bottom, Geist.Spacing.two)
            .overlay(alignment: .top) {
                // Hangs upward beside the rail, never over its route tiles.
                liveNoteClosedToast
                    .padding(.horizontal, Geist.Spacing.two)
                    .padding(railIsTrailing ? .trailing : .leading, CaptureThumbRail.width)
                    .frame(height: 0, alignment: .bottom)
            }
        }
    }

    /// Thumb layout: the screen is the note, so the file name and "Saved"
    /// go (#403). The line comes back when it says something the screen
    /// doesn't: a new note's Save button (#303), a save that is stuck, or
    /// "Appending to <note>", where the text lands in a note not shown.
    static func thumbShowsPathLine(status: LiveNoteStatus, needsSaveNow: Bool, isAppending: Bool = false) -> Bool {
        if needsSaveNow || isAppending { return true }
        switch status {
        case .idle, .saving, .saved: return false
        case .conflict, .unreachable, .missing, .failed: return true
        }
    }

    private var thumbScrollingBar: CaptureViewSection {
        quickActionsToolbar(
            isInline: false,
            isResting: !composerIsFocused,
            cornerAccessory: thumbSpeakCorner,
            cornerCompanion: thumbSecondaryCornerControl,
            accessoryCaptionInset: thumbCornerHasCaption ? 14 : 0,
            hidesActionsAtRest: true
        )
    }

    /// Speak, pinned in the outer corner under the rail (#280).
    private var thumbSpeakCorner: CaptureViewSection {
        CaptureViewSection {
            CaptureThumbRailItem(control: voiceCaptureButton, caption: thumbSpeakCaption)
        }
    }

    /// Vault offline: Save (queue) sits by Speak; with a note open, Record new.
    private var thumbSecondaryCornerControl: CaptureViewSection {
        CaptureViewSection {
            if captureFooterIsVaultUnreachable {
                // Centred on the strip's discs (`captureOrbCenter`).
                queueSaveControl
            } else if showsSpeakNewNoteButton {
                CaptureThumbRailItem(control: thumbRecordNewControl, caption: railCaption("Record new", .recordNew, captioned: true))
                    .transition(.opacity)
            }
        }
    }

    /// The corner's controls sit on Speak's circle; others pad down to it
    /// while a caption hangs under the corner.
    private var thumbCornerHasCaption: Bool {
        showsCaption(.speak) || (showsSpeakNewNoteButton && showsCaption(.recordNew))
    }

    private var thumbSpeakCaption: String? {
        guard showsCaption(.speak) else { return nil }
        return speakShowsTranscribing
            ? String(localized: "Transcribing")
            : String(localized: "Speak")
    }

    private var thumbSpeakDiameter: CGFloat {
        composerIsFocused ? 48 : 56
    }

    /// Record into a new note, as its own round button beside Speak.
    private var thumbRecordNewControl: CaptureViewSection {
        CaptureViewSection {
            Button(action: recordNewNote) {
                Image(systemName: "note.text.badge.plus")
                    .accessibilityLabel("Record into a new note")
            }
            .buttonStyle(SignalCircleButtonStyle(ringed: usesThumbLayout))
            .disabled(isProcessingMedia || persistentRecorder.ownsCaptureRoute)
            .accessibilityInputLabels([Text("Record new"), Text("Record into a new note")])
            .accessibilityHint(Text("Closes this file, starts a blank note and starts recording"))
            .accessibilityIdentifier("capture_speak_record_new_note")
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }
    }

    private var captureHeader: CaptureViewSection {
        CaptureViewSection {
            switch layout {
            case .compact:
                compactCaptureHeader
            case .regularPane:
                VStack(alignment: .leading, spacing: 14) {
                    compactCaptureHeader
                    quickActionsToolbar(isInline: true)
                        .padding(.horizontal, 20)
                        .padding(.bottom, Geist.Spacing.two)
                }
            case .regularSidebar:
                // Routes live in the sidebar: the path line and the inline
                // quick actions share one 64pt editor header.
                HStack(spacing: Geist.Spacing.three) {
                    VStack(alignment: .leading, spacing: 0) {
                        noteModeLine
                        routeDestinationLine
                    }
                    .frame(minWidth: 120, alignment: .leading)
                    .layoutPriority(1)
                    Spacer(minLength: Geist.Spacing.two)
                    quickActionsToolbar(isInline: true)
                        .frame(minWidth: 200, maxWidth: 400)
                }
                .padding(.horizontal, 24)
                .frame(height: 64)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Geist.border).frame(height: 1)
                }
                .padding(.bottom, Geist.Spacing.three)
            }
        }
    }

    private var compactCaptureHeader: CaptureViewSection {
        CaptureViewSection {
            VStack(alignment: .leading, spacing: 2) {
                // Thumb layout: routes and actions live in the rail, so the
                // header is only the path line.
                if !usesThumbLayout {
                    HStack(alignment: .top, spacing: Geist.Spacing.three) {
                        // One route bar everywhere (resting, typing, cover
                        // screen): no dropdown menu to open first.
                        routePillsRow
                        Spacer(minLength: 0)
                        captureHeaderActions
                    }
                }
                // Full width under the actions row, so the vault/folder
                // prefix is kept wherever it fits (Main board). The thumb
                // layout moves the path line above its bottom row (#254), so
                // the note starts at the top of the screen.
                if !usesThumbLayout {
                    noteModeLine
                    routeDestinationLine
                }
                liveNoteBannerSection
            }
            .padding(.horizontal, 20)
            .padding(.top, Geist.Spacing.two)
            .padding(.bottom, Geist.Spacing.three)
        }
    }

    private var captureHeaderActions: CaptureViewSection {
        CaptureViewSection {
            HStack(spacing: Geist.Spacing.two) {
                if isKeyboardListeningActive {
                    Button(action: togglePersistentListening) {
                        Image(systemName: "headphones")
                    }
                    .buttonStyle(SignalCircleButtonStyle(foreground: Geist.accentText))
                    .accessibilityLabel(
                        CaptureRecordingControlSemantics.keyboardListeningLabel(isListening: true)
                    )
                    .accessibilityHint(
                        CaptureRecordingControlSemantics.keyboardListeningActionHint(isListening: true)
                    )
                    .help(CaptureRecordingControlSemantics.keyboardListeningHelp)
                    .accessibilityIdentifier("capture_keyboard_listening_status")
                }

                if showsTypingDoneButton {
                    // While typing, Activity and Settings give way to Done
                    // (CaptureKeyboard / CaptureRestActions boards).
                    Button(action: dismissComposer) {
                        Text("Done")
                            .font(Geist.body(.subheadline).weight(.semibold))
                            .foregroundStyle(Geist.accentText)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("capture_done_typing")
                } else {
                    if viewModel.liveNotesEnabled {
                        filesButton
                    }
                    activityButton
                    settingsButton
                }
            }
        }
    }

    private var settingsButton: CaptureViewSection {
        CaptureViewSection {
            Button {
                dismissComposer()
                openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .accessibilityLabel("Settings")
            }
            .buttonStyle(SignalCircleButtonStyle(ringed: usesThumbLayout))
            .accessibilityIdentifier("capture_settings")
        }
    }

    /// Keyboard listening's headphones indicator, on its own for the rail.
    private var keyboardListeningIndicator: CaptureViewSection {
        CaptureViewSection {
            if isKeyboardListeningActive {
                Button(action: togglePersistentListening) {
                    Image(systemName: "headphones")
                }
                .buttonStyle(SignalCircleButtonStyle(foreground: Geist.accentText, ringed: usesThumbLayout))
                .accessibilityLabel(
                    CaptureRecordingControlSemantics.keyboardListeningLabel(isListening: true)
                )
                .accessibilityIdentifier("capture_keyboard_listening_status")
            }
        }
    }

    /// Phone only: the cover screen and the iPad panes keep their actions.
    private var showsTypingDoneButton: Bool {
        layout == .compact && composerIsFocused && !isCoverScreen
    }

    /// Raw/formatted Markdown: raw shows the file's source exactly.
    private var markdownModeToggle: CaptureViewSection {
        CaptureViewSection {
            Button {
                showsRawMarkdown.toggle()
            } label: {
                Text(verbatim: showsRawMarkdown ? "Aa" : "</>")
                    .font(Geist.mono(size: 11.5, relativeTo: .caption, medium: true))
                    .foregroundStyle(showsRawMarkdown ? Geist.accentText : Geist.muted)
                    .padding(.horizontal, 8)
                    .frame(minWidth: 36, minHeight: 24)
                    .background(showsRawMarkdown ? Geist.accentSoft : Geist.well, in: Capsule())
                    .contentShape(Rectangle())
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showsRawMarkdown ? Text("Show formatted Markdown") : Text("Show raw Markdown"))
            .accessibilityValue(showsRawMarkdown ? Text("Raw") : Text("Formatted"))
            .accessibilityIdentifier("capture_markdown_mode")
        }
    }

    /// Files: the vault tree (Live Notes).
    private var filesButton: CaptureViewSection {
        CaptureViewSection {
            Button {
                dismissComposer()
                showsVaultFiles = true
            } label: {
                Image(systemName: "folder")
                    .accessibilityLabel("Files")
            }
            .buttonStyle(SignalCircleButtonStyle(ringed: usesThumbLayout))
            .accessibilityIdentifier("capture_files")
        }
    }

    /// Live Notes problems with the open file, under the path line.
    private var liveNoteBannerSection: CaptureViewSection {
        CaptureViewSection {
            let status = viewModel.liveNoteStatus
            if viewModel.liveNotesEnabled,
               viewModel.liveNote?.showsProblem ?? status.needsAttention,
               status != .unreachable || vaultIsReachable {
                LiveNoteBanner(
                    status: status,
                    fileName: viewModel.liveNote?.binding.fileName,
                    resolve: { choice in Task { await viewModel.liveNote?.resolveConflict(choice) } },
                    reconnect: {
                        dismissComposer()
                        showsVaultRegrantPicker = true
                    },
                    recreate: { Task { await viewModel.liveNote?.recreateMissingFile() } },
                    dismiss: { viewModel.liveNote?.dismissProblem() }
                )
                .padding(.top, Geist.Spacing.two)
                // Keep the card clear of the rail (#679), on either side.
                .padding(Self.liveNoteBannerInsets(
                    railWidth: routeSideRailWidth,
                    placement: railPlacement,
                    isRTL: layoutDirection == .rightToLeft
                ))
            }
        }
    }

    /// Activity (recent captures) with an orange dot while queued captures
    /// have failed and need attention.
    private var activityButton: CaptureViewSection {
        CaptureViewSection {
            Button {
                dismissComposer()
                showsCaptureHistory = true
            } label: {
                Image(systemName: "clock")
                    .accessibilityLabel(activityAccessibilityLabel)
            }
            .buttonStyle(SignalCircleButtonStyle(ringed: usesThumbLayout))
            .overlay(alignment: .topTrailing) {
                if activityPendingCount > 0 {
                    Group {
                        if activityPendingCount > 1 {
                            Text(verbatim: activityPendingCount > 99 ? "99+" : "\(activityPendingCount)")
                                .font(.custom("Geist-SemiBold", fixedSize: 10))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 16, minHeight: 16)
                                .background(Geist.warning, in: Capsule())
                                .overlay(Capsule().stroke(Geist.card, lineWidth: 2))
                                .offset(x: usesThumbLayout ? -3 : 2, y: usesThumbLayout ? 3 : -2)
                        } else {
                            Circle()
                                .fill(Geist.warning)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().stroke(Geist.card, lineWidth: 2))
                                .offset(x: usesThumbLayout ? -10 : -6, y: usesThumbLayout ? 10 : 6)
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .accessibilityIdentifier("capture_activity")
        }
    }

    /// New note / Editing <note> / Appending to <note>, above the path (#201).
    private var noteModeLine: CaptureViewSection {
        CaptureViewSection {
            if let mode = viewModel.noteMode, !viewModel.selectedRouteIsRemoteOnly || viewModel.liveNote != nil,
               !usesThumbLayout || Self.thumbLayoutShowsNoteMode(mode) {
                CaptureNoteModeLabel(mode: mode)
                    .padding(.top, Geist.Spacing.one)
            }
        }
    }

    /// Mono destination path under the route pill. Tapping opens the one-off
    /// route picker, as the former route button did.
    private var routeDestinationLine: CaptureViewSection {
        CaptureViewSection {
            HStack(spacing: 6) {
                Button {
                    dismissComposer()
                    showsRoutePicker = true
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.hasAnyRouteOverride {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        // Keep the note's filename and heading; shorten the
                        // vault/folder prefix first ("…/ 2026-11-01.md · ## Notes").
                        let candidates = Self.pathLineCandidates(routeDestinationPath)
                        ViewThatFits(in: .horizontal) {
                            ForEach(Array(candidates.dropLast().enumerated()), id: \.offset) { _, candidate in
                                routePathText(candidate).fixedSize(horizontal: true, vertical: false)
                            }
                            routePathText(candidates.last ?? routeDestinationPath)
                                .truncationMode(.head)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: routeDestinationPath))
                        .accessibilityIdentifier("capture_route_path")
                        if viewModel.hasAnyRouteOverride {
                            SignalBadge(text: "Override")
                        }
                    }
                    .font(Geist.mono(size: 11.5, relativeTo: .caption))
                    .foregroundStyle(Geist.muted)
                    .padding(.leading, 4)
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Capture route \(routeLabel), \(viewModel.effectivePlacementLabel)")
                .disabled(!viewModel.canChangeCaptureRoute)

                if viewModel.hasAnyRouteOverride, viewModel.liveNote == nil {
                    Button {
                        viewModel.useVoxRouteDefaults()
                    } label: {
                        Image(systemName: "arrow.uturn.backward.circle")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Geist.muted)
                            .frame(width: 28, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Use Route destination defaults")
                    .disabled(!viewModel.canChangeCaptureRoute)
                }
                Spacer(minLength: 4)
                // Thumb layout: Aa lives in the rail (#254).
                if !usesThumbLayout {
                    markdownModeToggle
                }
                if viewModel.liveNoteStatus == .idle, viewModel.canSaveNewLiveNoteNow {
                    // A new note with content, not written yet: Save writes it
                    // now rather than waiting for the autosave (#303).
                    LiveNoteSaveNowButton(deadline: viewModel.newNoteSaveDeadline) {
                        Task { await viewModel.saveNewLiveNoteNow() }
                    }
                } else if viewModel.liveNotesEnabled,
                   Self.pathLineShowsLiveNoteStatus(viewModel.liveNoteStatus, usesThumbLayout: usesThumbLayout) {
                    LiveNoteStatusPill(status: viewModel.liveNoteStatus)
                }
            }
        }
    }

    /// Thumb layout (#254): the file name already says which note is open, so
    /// "New note" and "Editing <note>" go; "Appending to <note>" stays, since
    /// the text lands at the end of a note the editor doesn't show.
    static func thumbLayoutShowsNoteMode(_ mode: CaptureNoteMode) -> Bool {
        if case .appending = mode { return true }
        return false
    }

    /// Thumb layout (#254): the idle "Saves as you go" pill goes; saving,
    /// saved and problems still show beside the file name.
    static func pathLineShowsLiveNoteStatus(_ status: LiveNoteStatus, usesThumbLayout: Bool) -> Bool {
        !usesThumbLayout || status != .idle
    }

    /// Thumb layout: the mode line and file name, just above the bottom row.
    private var thumbPathLine: CaptureViewSection {
        CaptureViewSection {
            VStack(alignment: .leading, spacing: 2) {
                noteModeLine
                routeDestinationLine
            }
            .padding(.horizontal, Geist.Spacing.three)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Thumb layout: the raw/formatted Markdown toggle as a rail disc (#254).
    private var thumbMarkdownModeToggle: CaptureViewSection {
        CaptureViewSection {
            Button {
                showsRawMarkdown.toggle()
            } label: {
                Text(verbatim: "Aa")
                    .font(Geist.mono(size: 12, relativeTo: .caption, medium: true))
            }
            .buttonStyle(SignalCircleButtonStyle(
                filled: showsRawMarkdown ? Geist.accent : nil,
                ringed: true
            ))
            .accessibilityLabel(showsRawMarkdown ? Text("Show formatted Markdown") : Text("Show raw Markdown"))
            .accessibilityValue(showsRawMarkdown ? Text("Raw") : Text("Formatted"))
            .accessibilityIdentifier("capture_markdown_mode")
        }
    }

    private func routePathText(_ text: String) -> CaptureViewSection {
        CaptureViewSection {
            Text(verbatim: text)
                .strikethrough(!vaultIsReachable && viewModel.selectedDestination != nil
                    && !viewModel.selectedRouteIsRemoteOnly)
                .lineLimit(1)
        }
    }

    /// Progressively shorter forms of `Vault / Folder / note.md · ## Heading`:
    /// leading path components are replaced by "…" one at a time, so the
    /// filename and heading are the last to go.
    static func pathLineCandidates(_ line: String) -> [String] {
        let components = line.components(separatedBy: " / ")
        guard components.count > 1 else { return [line] }
        var candidates = [line]
        for dropped in 1..<components.count {
            candidates.append("…/ " + components[dropped...].joined(separator: " / "))
        }
        return candidates
    }

    private var routeDestinationPath: String {
        // Live Notes: the file the composer is editing, wherever it lives.
        if let relativePath = viewModel.liveNoteRelativePath {
            let vault = viewModel.liveNote.flatMap { session in
                viewModel.destinations.first(where: { $0.id == session.binding.destinationID })?.rootName
            }
            let parts = ([vault].compactMap { $0 }) + relativePath.split(separator: "/").map(String.init)
            return parts.joined(separator: " / ")
        }
        // Remote only: there is no vault path, only the endpoint.
        if viewModel.selectedRouteIsRemoteOnly { return routeLabel }
        // The iPad sidebar editor header shows only the note path, as in
        // `Meetings / 2026-11-01.md`; the phone shows vault, path and heading.
        if layout == .regularSidebar,
           let preview = viewModel.resolvedDestinationPreview,
           let separator = preview.range(of: " / ") {
            return preview[separator.upperBound...]
                .split(separator: "/", omittingEmptySubsequences: true)
                .joined(separator: " / ")
        }
        return viewModel.resolvedDestinationDisplayLine
            ?? viewModel.resolvedDestinationPreview
            ?? routeLabel
    }

    private var captureOCRProgressBanner: CaptureViewSection {
        CaptureViewSection {
            // Capture states C: route progress sits under the header, above
            // the note, as on the board.
            if let progress = persistentRecorder.lastRouteProgress,
               !persistentRecorder.isAppRecordingSegmentActive {
                CaptureRouteProgressCard(
                    progress: progress,
                    keepTranscriptOnly: { persistentRecorder.dismissRouteProgress(keepTranscriptOnly: true) },
                    retrySummary: { Task { await persistentRecorder.retryRouteProcessing() } }
                )
                .overlay(alignment: .topTrailing) {
                    Button {
                        persistentRecorder.dismissRouteProgress(keepTranscriptOnly: false)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Geist.muted)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss route progress")
                }
                .padding(.horizontal, Geist.Spacing.four)
                .padding(.bottom, Geist.Spacing.two)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if isWidgetRecordWaitingForComposer {
                // A Lock Screen / widget draft launch starts its new note as
                // soon as the previous recording has reached the draft (#115).
                // Cancel ends the wait without recording, so a composer that
                // stays busy never leaves a spinner the user can't dismiss.
                WidgetRecordLaunchWaitingBanner { widgetRecordLaunches.cancel() }
            }
            if isExtractingText {
                QuickCaptureOCRProgress()
            } else if viewModel.isDescribingImages {
                QuickCaptureOCRProgress("Describing images on this device…")
            }
        }
    }

    private var keyboardGuidanceOverlay: CaptureViewSection {
        CaptureViewSection {
            if let guidance = keyboardReturnGuidance {
                keyboardReturnGuidanceBanner(guidance.phase)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: guidance.id) {
                        await dismissKeyboardReturnGuidance(after: .seconds(6), id: guidance.id)
                    }
            }
        }
    }

    private var captureErrorOverlay: CaptureViewSection {
        CaptureViewSection {
            if let message = captureErrorMessage {
                errorBanner(message)
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var fileExportOverlay: CaptureViewSection {
        CaptureViewSection {
            if let toast = fileExportToast {
                FileExportToastView(fileName: toast.url.lastPathComponent) {
                    openExportedFileInFiles(toast.url)
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .frame(maxHeight: .infinity, alignment: .top)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private var sentToastOverlay: CaptureViewSection {
        CaptureViewSection {
            if showsSentToast {
                QuickCaptureSentToast(
                    offersUndo: sentUndoSnapshot?.offersUndo == true,
                    undo: restoreSentCaptureAsDraft
                )
            }
        }
    }

    /// Caret followers, split out of `draftLifecycleContent` so its modifier
    /// chain stays small enough for the type checker on CI.
    private var caretFollowingContent: CaptureViewSection {
        CaptureViewSection {
            captureContent
                .onChange(of: viewModel.recordedTranscriptCaretOffset) { previous, caret in
                    followRecordedTranscriptCaret(from: previous, to: caret)
                }
                .onChange(of: viewModel.liveNoteBoundCaret) { _, caret in
                    // The first save loaded the whole file: keep the caret,
                    // and so the scroll position, on the words just added.
                    guard let caret else { return }
                    composerSelection = NSRange(location: caret.utf16Offset, length: 0)
                }
                .onChange(of: viewModel.liveNoteExternalReload) { _, reload in
                    // The file changed elsewhere and was reloaded: keep the
                    // caret beside the same words, not at the same offset.
                    // `composerSelection` still holds the pre-reload caret here:
                    // the text view sets its selection during updateUIView, and
                    // UIKit doesn't report programmatic selection changes back
                    // through the delegate, so nothing rewrites the binding
                    // first (#297 review; the e2e test below fails otherwise).
                    // Mapping inside the text view and writing the binding
                    // back asynchronously reset the keyboard's capitalization
                    // (capture-route-label-suffix typed "groceries").
                    guard let reload else { return }
                    composerSelection = reload.mapping(composerSelection)
                }
        }
    }

    /// Play stops when the note, its recordings or the recorder change.
    private var noteRecordingPlaybackContent: CaptureViewSection {
        CaptureViewSection {
            caretFollowingContent
                // Typing, scrolling or switching views never stops it: you
                // can listen while fixing the transcript.
                .onChange(of: viewModel.liveNoteRelativePath) { _, _ in noteRecordingPlayer.stop() }
                // Edits move the words; the highlight follows them (#347).
                .onChange(of: viewModel.draft.text) { _, text in
                    guard noteRecordingPlayer.hasSession else { return }
                    updateNoteSpokenWords(in: text)
                }
                .onChange(of: persistentRecorder.isSegmentActive) { _, isActive in
                    if isActive { noteRecordingPlayer.stop() }
                }
                .task(id: NoteRecordingProbeID(
                    notePath: viewModel.liveNoteRelativePath,
                    text: viewModel.draft.text
                )) {
                    await refreshNoteHasRecording()
                }
        }
    }

    private var draftLifecycleContent: CaptureViewSection {
        CaptureViewSection {
            noteRecordingPlaybackContent
                .task {
                    await loadAndPresentRequestedInput()
                    handleCaptureNeedsUnlock(viewModel.needsCaptureUnlock)
                }
                .task(
                    id: InitialComposerFocusTaskID(
                        isPending: initialComposerFocusIsPending,
                        hasCompletedInitialLoad: hasCompletedInitialLoad,
                        defersForReleaseNotes: defersCaptureInputFocusForReleaseNotes
                    )
                ) {
                    await fulfillInitialComposerFocusIfReady()
                }
                .onChange(of: defersCaptureInputFocusForReleaseNotes) { _, isDeferring in
                    if isDeferring { dismissComposer() }
                }
                .onChange(of: viewModel.draft.text) { _, _ in
                    if !viewModel.hasLiveRecordedTranscriptPreview {
                        viewModel.scheduleDraftSave()
                    }
                }
                .onChange(of: viewModel.draft.voxID) { _, id in
                    viewModel.scheduleDraftSave()
                    if let id { selectedFlowId = id }
                }
                .onChange(of: viewModel.draft.destinationID) { _, _ in viewModel.scheduleDraftSave() }
                .onChange(of: viewModel.draft.destinationSelectionMode) { _, _ in viewModel.scheduleDraftSave() }
                .onChange(of: viewModel.draft.entryTemplateID) { _, _ in viewModel.scheduleDraftSave() }
                .onChange(of: viewModel.draft.placementOverride) { _, _ in viewModel.scheduleDraftSave() }
                .onChange(of: viewModel.draft.relativeNotePathOverride) { _, _ in viewModel.scheduleDraftSave() }
                .onChange(of: viewModel.errorMessage) { _, message in
                    guard let message else { return }
                    UIAccessibility.post(notification: .announcement, argument: message)
                }
                .onChange(of: viewModel.needsCaptureUnlock) { _, needsUnlock in
                    handleCaptureNeedsUnlock(needsUnlock)
                }
                .onChange(of: viewModel.lastReceipt) { _, receipt in
                    guard receipt != nil else { return }
                    if !hasSavedFirstNote {
                        hasSavedFirstNote = true
                        AppMilestoneRecorder.shared.recordAndFlush(.firstCapture)
                        if !setupChoseFolder {
                            firstNoteReceipt = receipt
                            dismissComposer()
                        }
                    }
                    usageTracker.reload()
                    Task { await presentSentToast(for: receipt) }
                    offerPlansAfterFirstFreeNote()
                }
                .task(id: freeNoteOfferTrigger) { await presentPendingFreeNoteOffer() }
                .onChange(of: selectedPhotos) { _, items in
                    guard !items.isEmpty else { return }
                    Task { await importPhotos(items, prefix: "photo") }
                }
                .onChange(of: selectedScreenshots) { _, items in
                    guard !items.isEmpty else { return }
                    Task { await importScreenshots(items) }
                }
                .onChange(of: selectedOCRPhotos) { _, items in
                    guard !items.isEmpty else { return }
                    Task { await importOCRPhotos(items) }
                }
                .onChange(of: viewModel.requestedInput) { _, input in
                    handleRequestedInputChange(input)
                }
        }
    }

    private var recordingLifecycleContent: CaptureViewSection {
        CaptureViewSection {
            draftLifecycleContent
                .onAppear(perform: prepareRecordingFeatures)
                .onChange(of: selectedFlowId) { _, _ in
                    // A new preset brings its own "Save audio" choice.
                    attachRecordingAudioOverride = nil
                }
                .onChange(of: pendingKeyboardLaunch) { _, isPending in
                    if isPending { consumePendingKeyboardLaunchIfNeeded() }
                }
                .onChange(of: pendingWidgetRecord) { _, isPending in
                    if isPending { consumePendingWidgetRecordIfNeeded() }
                }
                .onChange(of: persistentRecorder.needsUnlock) { _, needs in
                    handleRecorderNeedsUnlock(needs)
                }
                .onChange(of: persistentRecorder.lastFileExportEvent) { _, event in
                    handleFileExportEvent(event)
                }
                .onChange(of: persistentRecorder.lastURLDeliveryEvent) { _, event in
                    handleURLDeliveryEvent(event)
                }
                .onChange(of: URLDeliveryRuntime.coordinator.lastError) { _, message in
                    if let message, persistentRecorder.lastError == nil {
                        persistentRecorder.lastError = String(localized: "URL delivery needs attention. Open URL Deliveries in Settings. \(message)")
                    }
                }
                .onChange(of: persistentRecorder.lastSentAudioUndoSnapshot) { _, observedSnapshot in
                    guard let observedSnapshot,
                          let snapshot = persistentRecorder.consumeSentAudioUndoSnapshot(
                            id: observedSnapshot.id
                          ) else { return }
                    Task { await presentSentToast(replacingWith: snapshot) }
                }
                .onChange(of: persistentRecorder.lastInAppVoiceNoteDeliveryID) { _, deliveryID in
                    guard deliveryID != nil else { return }
                    offerReviewPromptAfterSuccess()
                }
                .onChange(of: persistentRecorder.lastError) { _, message in
                    guard let message else { return }
                    UIAccessibility.post(notification: .announcement, argument: message)
                }
                .onChange(of: persistentRecorder.isTranscribing) { _, isTranscribing in
                    handleTranscribingChange(isTranscribing)
                }
                .onChange(of: persistentRecorder.isSegmentActive) { _, isActive in
                    if !isActive { watchRecordingPipeline.resume() }
                }
                .onChange(of: watchRecordingPipeline.lastDeliveredRecordingID) { _, recordingID in
                    guard recordingID != nil else { return }
                    usageTracker.reload()
                    Task { await viewModel.refreshHistory() }
                    Task { await presentSentToast() }
                }
        }
    }

    private var lifecycleContent: CaptureViewSection {
        CaptureViewSection {
            recordingLifecycleContent
                .sheet(item: $firstNoteDocument) { document in
                    FirstNoteDocumentPreview(document: document)
                }
                .sheet(isPresented: $showsFirstNoteFolderPicker) {
                    CaptureFolderPicker(initialDirectoryURL: nil, onPick: { url in
                        showsFirstNoteFolderPicker = false
                        Task { await saveFirstNoteFolder(url) }
                    }, onCancel: { showsFirstNoteFolderPicker = false })
                }
                .alert("Microphone access is off", isPresented: $showsMicrophoneSettings) {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Allow microphone access in Settings to record. You can still type and save notes.")
                }
                .task(id: fileExportToast?.id) { await dismissExportToastAfterDelay() }
                .onChange(of: scenePhase) { _, phase in handleScenePhaseChange(phase) }
                .onChange(of: persistentRecorder.isAppRecordingSegmentActive) { _, isActive in
                    handleAppRecordingActiveChange(isActive)
                }
                .task(id: viewModel.selectedDestination?.rootBookmark) { refreshVaultReachability() }
                .task { await refreshPendingCaptureCountWhileVisible() }
                .onChange(of: viewModel.voxProfiles) { _, _ in reloadPresetsIfDefaultsChanged() }
                .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
                    .receive(on: RunLoop.main)) { _ in
                    reloadPresetsIfDefaultsChanged()
                }
                .onReceive(NotificationCenter.default.publisher(for: .captureInboxDecisionRequired)) { _ in
                    Task { await viewModel.processPendingInbox() }
                }
                .onDisappear(perform: handleCaptureDisappear)
                .onChange(of: FreshCaptureLaunchRouter.shared.generation) { _, _ in
                    dismissPresentationsForFreshCapture()
                }
        }
    }

    private var mediaPickerContent: CaptureViewSection {
        CaptureViewSection {
            lifecycleContent
                .photosPicker(
                    isPresented: $showsPhotoPicker,
                    selection: $selectedPhotos,
                    maxSelectionCount: 10,
                    matching: .images
                )
                .photosPicker(
                    isPresented: $showsScreenshotPicker,
                    selection: $selectedScreenshots,
                    maxSelectionCount: 10,
                    matching: .screenshots
                )
                .photosPicker(
                    isPresented: $showsOCRPhotoPicker,
                    selection: $selectedOCRPhotos,
                    maxSelectionCount: 10,
                    selectionBehavior: .ordered,
                    matching: .images
                )
                .sheet(isPresented: $showsFileImporter) {
                    CaptureFilePicker(
                        contentTypes: [.data],
                        allowsMultipleSelection: true,
                        onPick: { urls in
                            showsFileImporter = false
                            importFiles(urls)
                        },
                        onCancel: {
                            showsFileImporter = false
                            focusComposer()
                        }
                    )
                    .ignoresSafeArea()
                }
        }
    }

    private var locationDecisionContent: CaptureViewSection {
        CaptureViewSection {
            mediaPickerContent
                .confirmationDialog(
                    "Location",
                    isPresented: Binding(
                        get: { viewModel.locationDecision != nil },
                        set: { if !$0 { Task { await viewModel.cancelUnavailableLocation() } } }
                    ),
                    titleVisibility: .visible
                ) {
                    Button("Retry") {
                        sendOfferingReviewPrompt { await viewModel.retryUnavailableLocation() }
                    }
                    Button("Send Without Location") {
                        sendOfferingReviewPrompt { await viewModel.sendWithoutUnavailableLocation(alwaysForPreset: false) }
                    }
                    Button("Always Send Without Location for This Route") {
                        sendOfferingReviewPrompt { await viewModel.sendWithoutUnavailableLocation(alwaysForPreset: true) }
                    }
                    Button("Cancel", role: .cancel) {
                        discardSentUndoSnapshot()
                        Task { await viewModel.cancelUnavailableLocation() }
                    }
                } message: {
                    Text("Vox.md could not get an origin-time location. Your draft is preserved.")
                }
                .confirmationDialog(
                    inboxLocationDecisionTitle,
                    isPresented: Binding(
                        get: { viewModel.inboxLocationDecision != nil },
                        set: { _ in }
                    ),
                    titleVisibility: .visible
                ) {
                    Button("Send Without Location") {
                        Task { await viewModel.sendInboxRequestWithoutLocation() }
                    }
                    Button("Always Send Without Location for This Route") {
                        Task { await viewModel.sendInboxRequestWithoutLocation(alwaysForPreset: true) }
                    }
                    Button("Cancel and Discard Capture", role: .destructive) {
                        Task { await viewModel.discardInboxLocationRequest() }
                    }
                } message: {
                    Text(inboxLocationDecisionMessage)
                }
        }
    }

    private var presetSwitchDecisionContent: CaptureViewSection {
        CaptureViewSection {
            locationDecisionContent
                .alert(
                    "Switch Route?",
                    isPresented: Binding(
                        get: { viewModel.pendingPresetSwitch != nil },
                        set: { _ in }
                    ),
                    presenting: viewModel.pendingPresetSwitch
                ) { pending in
                    Button("Switch Route") {
                        Task { await viewModel.confirmPresetSwitch(id: pending.id) }
                    }
                    Button("Cancel", role: .cancel) {
                        viewModel.cancelPresetSwitch(id: pending.id)
                    }
                } message: { pending in
                    Text("Use \(pending.presetName) for this draft? Your text and attachments will be kept; one-off routing will reset.")
                }
        }
    }

    private var navigationSheetContent: CaptureViewSection {
        CaptureViewSection {
            presetSwitchDecisionContent
                .sheet(isPresented: $showsCaptureHistory) {
                    ActivityFeedView(
                        viewModel: viewModel,
                        persistentRecorder: persistentRecorder,
                        onNewCapture: {
                            showsCaptureHistory = false
                            focusComposer()
                        }
                    )
                    .environment(transcriptStore)
                    .environment(watchRecordingPipeline)
                }
                .sheet(isPresented: $showsVaultFiles) {
                    VaultFilesView(viewModel: viewModel) {
                        showsVaultFiles = false
                    }
                }
                .sheet(isPresented: $showsWatchRecordingQueue) {
                    WatchRecordingQueueView(pipeline: watchRecordingPipeline)
                }
                #if DEBUG
                .task {
                    // `-VoxDebugSeedWatchEnrichmentSkipped`: seed a delivered Watch
                    // recording whose enrichment was skipped and open the queue.
                    // `-VoxDebugOpenWatchQueue` opens the queue without seeding.
                    let arguments = ProcessInfo.processInfo.arguments
                    if arguments.contains("-VoxDebugOpenWatchQueue") {
                        showsWatchRecordingQueue = true
                    }
                    guard arguments.contains("-VoxDebugSeedWatchEnrichmentSkipped") else { return }
                    watchRecordingPipeline.debugSeedDeliveredWithSkippedEnrichment()
                    showsWatchRecordingQueue = true
                }
                #endif
                .sheet(isPresented: $showsRoutePicker, onDismiss: reloadFlows) {
                    CaptureRoutePickerView(viewModel: viewModel)
                }
                .sheet(isPresented: $showsDueDate) {
                    CaptureDueDateSheet { date, includesTime in
                        let token = insertionFormatter.dueDateToken(for: date, includeTime: includesTime)
                        applyComposerCommand(.replaceSelection(with: token))
                        focusComposer()
                    }
                }
                .sheet(isPresented: $showsQuickActionsEditor) {
                    NavigationStack {
                        RouteQuickActionsView(
                            presetID: selectedFlow.id,
                            preferences: captureToolbarPreferences
                        )
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Done") { showsQuickActionsEditor = false }
                                    .accessibilityIdentifier("capture_quick_actions_editor_done")
                            }
                        }
                    }
                    .presentationDetents([.large])
                }
                .sheet(isPresented: $showsInternalLinks) {
                    CaptureInternalLinkPicker(rootURL: viewModel.selectedRootURL()) { markdown in
                        applyComposerCommand(.replaceSelection(with: markdown))
                        focusComposer()
                    }
                }
                .sheet(isPresented: $showsPaywall) {
                    PaywallView(context: paywallContext)
                        .environment(usageTracker)
                        .environment(storeManager)
                }
                .fileImporter(
                    isPresented: $showsAudioImporter,
                    allowedContentTypes: [.audio, .movie],
                    allowsMultipleSelection: false,
                    onCompletion: handleAudioImport
                )
        }
    }

    private var cameraSheetContent: CaptureViewSection {
        CaptureViewSection {
            navigationSheetContent
                .sheet(isPresented: $showsCamera) {
                    CaptureCameraPicker(
                        onCapture: { data in
                            showsCamera = false
                            Task {
                                guard viewModel.requireCaptureRouteAvailable() else { return }
                                isProcessingMedia = true
                                await viewModel.stageImage(
                                    data: data,
                                    filename: "camera-\(captureTimestamp()).jpg",
                                    contentTypeIdentifier: UTType.jpeg.identifier
                                )
                                isProcessingMedia = false
                                focusComposer()
                            }
                        },
                        onCancel: {
                            showsCamera = false
                            focusComposer()
                        }
                    )
                    .ignoresSafeArea()
                }
                .sheet(isPresented: $showsScanner) {
                    CaptureDocumentScanner(
                        jpegQuality: DocumentScanOptions.load().jpegQuality,
                        onScan: { pages in
                            showsScanner = false
                            Task {
                                await processScan(pages)
                                focusComposer()
                            }
                        },
                        onCancel: {
                            showsScanner = false
                            focusComposer()
                        },
                        onError: { error in
                            showsScanner = false
                            viewModel.errorMessage = error.localizedDescription
                        }
                    )
                    .ignoresSafeArea()
                }
        }
    }

    private var drawingSheetContent: CaptureViewSection {
        CaptureViewSection {
            cameraSheetContent
                .sheet(isPresented: $showsJournalPageCapture) {
                    CaptureManualJournalPages(
                        maxPageCount: 10,
                        onCapture: { pages in
                            showsJournalPageCapture = false
                            Task { await processOCRScan(pages) }
                        },
                        onCancel: {
                            showsJournalPageCapture = false
                            focusComposer()
                        }
                    )
                }
                .sheet(isPresented: $showsSketch) {
                    CaptureSketchEditor(
                        onSave: { drawing, preview in
                            showsSketch = false
                            Task {
                                guard viewModel.requireCaptureRouteAvailable() else { return }
                                isProcessingMedia = true
                                await viewModel.stageSketch(drawingData: drawing, previewData: preview)
                                isProcessingMedia = false
                                focusComposer()
                            }
                        },
                        onCancel: {
                            showsSketch = false
                            focusComposer()
                        }
                    )
                }
        }
    }

    private var attachSheetContent: CaptureViewSection {
        CaptureViewSection {
            drawingSheetContent
                .sheet(isPresented: $showsAttachSheet, onDismiss: runPendingAttachAction) {
                    CaptureAttachSheet(
                        isProcessingMedia: isProcessingMedia,
                        canExtractText: canExtractJournalText,
                        isAvailable: isAttachActionAvailable,
                        choose: { action in
                            pendingAttachAction = action
                            showsAttachSheet = false
                        },
                        routeName: selectedFlow.visibleName ?? selectedFlow.accessibilityName,
                        destinationPath: routeDestinationPath,
                        recentPhotos: recentPhotos,
                        pickRecentPhotos: { assets in
                            showsAttachSheet = false
                            Task { await attachRecentPhotos(assets) }
                        },
                        paste: { providers in
                            showsAttachSheet = false
                            Task { await attachPastedItems(providers) }
                        }
                    )
                }
                .sheet(isPresented: $showsVaultRegrantPicker) {
                    CaptureFolderPicker(
                        initialDirectoryURL: nil,
                        onPick: { url in
                            showsVaultRegrantPicker = false
                            regrantVaultAccess(folderURL: url)
                        },
                        onCancel: { showsVaultRegrantPicker = false }
                    )
                    .ignoresSafeArea()
                }
                .sheet(isPresented: $showsWhiteboardScanner) {
                    CaptureDocumentScanner(
                        onScan: { pages in
                            showsWhiteboardScanner = false
                            Task { await stageWhiteboardImages(pages) }
                        },
                        onCancel: { showsWhiteboardScanner = false },
                        onError: { error in
                            showsWhiteboardScanner = false
                            viewModel.errorMessage = error.localizedDescription
                        }
                    )
                    .ignoresSafeArea()
                }
                .sheet(isPresented: $showsWhiteboardCamera) {
                    CaptureCameraPicker(
                        onCapture: { data in
                            showsWhiteboardCamera = false
                            Task { await stageWhiteboardImages([data]) }
                        },
                        onCancel: { showsWhiteboardCamera = false }
                    )
                    .ignoresSafeArea()
                }
        }
    }

    private var presentedContent: CaptureViewSection {
        CaptureViewSection {
            attachSheetContent
                .alert("Capture Link", isPresented: $showsLinkPrompt) {
                    TextField("https://example.com", text: $linkText)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    Button("Cancel", role: .cancel) { linkText = "" }
                    Button("Add") {
                        let value = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
                        linkText = ""
                        if let url = URL(string: value) {
                            Task { await viewModel.addURL(url) }
                        } else {
                            viewModel.errorMessage = String(localized: "Enter a valid link.")
                        }
                    }
                } message: {
                    Text("The link stays in your durable draft until the note is captured.")
                }
        }
    }

    /// One-tap pause/resume without opening the detail sheet.
    private var voiceCapturePauseToggle: CaptureViewSection {
        CaptureViewSection {
            Group {
                if persistentRecorder.isAppRecordingSegmentActive {
                    Button {
                        persistentRecorder.toggleInAppSegmentPause()
                    } label: {
                        Image(systemName: persistentRecorder.isSegmentPaused ? "play.fill" : "pause.fill")
                    }
                    .buttonStyle(SignalCircleButtonStyle(
                        diameter: 56,
                        filled: persistentRecorder.isSegmentPaused ? Geist.accent : Geist.Palette.gray200
                    ))
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel(
                        persistentRecorder.isSegmentPaused
                            ? String(localized: "Resume recording")
                            : String(localized: "Pause recording")
                    )
                    .accessibilityIdentifier("capture_recording_pause_compact")
                }
            }
            .animation(.easeInOut(duration: 0.18), value: persistentRecorder.isSegmentPaused)
        }
    }

    private var voiceCaptureButton: CaptureViewSection {
        CaptureViewSection {
            // The record-new-note icon sits on top of the capsule's trailing
            // end, outside the press gesture, so a tap there never also
            // records into the open note.
            // The thumb layout gives Record new its own button.
            ZStack(alignment: .trailing) {
                voiceCapturePressArea
                if showsSpeakNewNoteButton, !usesThumbLayout {
                    speakNewNoteButton
                        .transition(.opacity)
                }
            }
        }
    }

    /// Voice Control names for Speak, starting with the visible text.
    private var voiceCaptureInputLabels: [Text] {
        if persistentRecorder.isAppRecordingSegmentActive {
            return [Text("Stop"), Text(recordingStatusTitle)]
        }
        if speakShowsTranscribing {
            return [Text("Transcribing"), Text(recordingStatusTitle)]
        }
        if showsSpeakNewNoteButton {
            return [Text("Speak"), Text("Add to note"), Text(recordingStatusTitle)]
        }
        return [Text("Speak"), Text(recordingStatusTitle)]
    }

    private var voiceCapturePressArea: CaptureViewSection {
        CaptureViewSection {
            // One container keeps the press gesture alive while the label swaps
            // between idle, push-to-talk and recording presentations.
            ZStack {
                if persistentRecorder.isAppRecordingSegmentActive {
                    activeVoiceCaptureButtonLabel
                } else {
                    idleVoiceCaptureButtonLabel
                }
            }
            .frame(minWidth: 36, minHeight: 36)
            .contentShape(Capsule(style: .continuous))
            // Speak no longer scrolls with the thumb bar (#280), so it keeps
            // the zero-distance press everywhere.
            .gesture(voiceCaptureGesture)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(recordingStatusTitle)
            .accessibilityHint("Tap to start or stop. Long-press for detailed recording controls.")
            .accessibilityAction { handleVoiceCaptureTap() }
            .accessibilityAction(named: "Show detailed recording controls") {
                presentVoiceCaptureDetails()
            }
            .accessibilityAction(
                named: persistentRecorder.isSegmentPaused ? String(localized: "Resume") : String(localized: "Pause")
            ) {
                persistentRecorder.toggleInAppSegmentPause()
            }
            .accessibilityIdentifier("capture_voice_recording")
            .accessibilityInputLabels(voiceCaptureInputLabels)
            .opacity(isProcessingMedia ? 0.35 : 1)
            .task(id: persistentRecorder.isAppRecordingSegmentActive) {
                await updateRecordingAudioLevels()
            }
        }
    }

    private var activeVoiceCaptureButtonLabel: CaptureViewSection {
        CaptureViewSection {
            CaptureStopRingLabel()
        }
    }

    private var idleVoiceCaptureButtonLabel: CaptureViewSection {
        CaptureViewSection {
            Group {
                if usesThumbLayout {
                    CaptureSpeakRoundLabel(
                        systemImage: isCaptureReadOnly ? "lock.fill" : "mic",
                        diameter: thumbSpeakDiameter,
                        isDimmed: speakLabelIsDimmed,
                        showsProgress: speakShowsTranscribing
                    )
                } else {
                    CaptureSpeakCapsuleLabel(
                        title: speakShowsTranscribing
                            ? String(localized: "Transcribing")
                            : String(localized: "Speak"),
                        systemImage: isCaptureReadOnly ? "lock.fill" : "mic",
                        // With Live Notes speech always goes into the note, so the
                        // what-Stop-does glyph only shows without them; the trailing
                        // end is then free for the record-new-note icon.
                        modeSymbol: viewModel.liveNotesEnabled || speakShowsTranscribing || isCaptureReadOnly
                            ? nil : recordingResultModeSymbol,
                        contentTrailingInset: showsSpeakNewNoteButton ? Self.speakNewNoteButtonWidth / 2 : 0,
                        isDimmed: speakLabelIsDimmed,
                        showsProgress: speakShowsTranscribing
                    )
                }
            }
            .scaleEffect(isSpeakPressed && !reduceMotion ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: isSpeakPressed)
            .accessibilityHidden(true)
        }
    }

    /// Speak waits for the previous recording only when the next one can't
    /// start yet. With Live Notes it is ready again right after Stop: earlier
    /// recordings finish transcribing and saving in the background (#207),
    /// counted on the Activity button.
    private var speakShowsTranscribing: Bool {
        persistentRecorder.isAppRecordingTranscribing && !canStartNextDraftRecording
    }

    private var canStartNextDraftRecording: Bool {
        viewModel.liveNotesEnabled && viewModel.canStartDraftRecording
    }

    /// Trial ended (no paid access): capture stays readable but recording and
    /// sending need a plan. The Speak bar is shown disabled; tapping it opens
    /// the plans sheet.
    private var isCaptureReadOnly: Bool {
        usageTracker.isAtLimit && !isLocalizationScreenshot
    }

    private var speakLabelIsDimmed: Bool {
        (isMicrophoneDenied || isCaptureReadOnly) && !isLocalizationScreenshot
    }

    private var isMicrophoneDenied: Bool {
        AVAudioApplication.shared.recordPermission == .denied
    }

    /// Compact indicator pinned to the mic control showing the persisted
    /// recording result mode — `text.badge.plus` when stopping adds the
    /// transcript to the Capture draft, `paperplane.fill` when it runs the
    /// selected preset and sends immediately — so users can see what stop
    /// will do before pressing it.
    private var recordingResultModeSymbol: String {
        recordingMode == .draft ? "text.badge.plus" : "paperplane.fill"
    }

    static let speakNewNoteButtonWidth: CGFloat = 52

    /// Live Notes, note open: the trailing end of Speak is a one-tap "record
    /// into a new note" (Hans, 2026-11-26: the separate mic-plus button read
    /// as a second Speak button). Tapping the rest of Speak still records
    /// into the open note.
    /// Takes still transcribing or saving don't hide it (#207): they follow
    /// the closed note into its file.
    private var showsSpeakNewNoteButton: Bool {
        guard !persistentRecorder.isAppRecordingSegmentActive,
              !isCaptureReadOnly else { return false }
        return Self.speakOffersNewNote(
            liveNotesEnabled: viewModel.liveNotesEnabled,
            canRecordNewNote: viewModel.canRecordNewNote
        )
    }

    /// Only while a note is open to leave; on a blank note Speak already
    /// records into a new note, and without Live Notes there are no notes.
    static func speakOffersNewNote(liveNotesEnabled: Bool, canRecordNewNote: Bool) -> Bool {
        liveNotesEnabled && canRecordNewNote
    }

    private var speakNewNoteButton: CaptureViewSection {
        CaptureViewSection {
            Button(action: recordNewNote) {
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(Geist.bg.opacity(0.25))
                        .frame(width: 1, height: 22)
                    Image(systemName: "note.text.badge.plus")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .foregroundStyle(isMicrophoneDenied ? Geist.muted : Geist.bg)
                .frame(width: Self.speakNewNoteButtonWidth, height: Geist.ControlHeight.hero)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isProcessingMedia || !persistentRecorder.canStartAppRecording)
            .accessibilityLabel("Record into a new note")
            .accessibilityInputLabels([Text("Record new"), Text("Record into a new note")])
            .accessibilityHint(Text("Closes this file, starts a blank note and starts recording"))
            .accessibilityIdentifier("capture_speak_record_new_note")
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }
    }

    /// Tap starts or stops recording; a long press opens the detailed
    /// recording controls. There is no hold-to-talk.
    private var voiceCaptureGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { _ in beginSpeakPress() }
            .onEnded { _ in endSpeakPress() }
    }

    private func beginSpeakPress() {
        guard !isSpeakPressed else { return }
        isSpeakPressed = true
        speakLongPressFired = false
        speakLongPressTask?.cancel()
        speakLongPressTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, isSpeakPressed else { return }
            speakLongPressFired = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            presentVoiceCaptureDetails()
        }
    }

    private func endSpeakPress() {
        isSpeakPressed = false
        speakLongPressTask?.cancel()
        speakLongPressTask = nil
        guard !speakLongPressFired else {
            speakLongPressFired = false
            return
        }
        handleVoiceCaptureTap()
    }

    private func handleAppRecordingActiveChange(_ isActive: Bool) {
        if isActive {
            dismissComposer()
        } else {
            viewModel.recordedTranscriptRecordingDidStop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func presentVoiceCaptureDetails() {
        guard !isProcessingMedia else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            showsVoiceCaptureDetails = true
        }
    }

    private var voiceCaptureDetailsBar: CaptureViewSection {
        CaptureViewSection {
            VStack(spacing: 0) {
                recordingDetailsHeader
                GeistDivider()
                recordingDetailsOptions
            }
            .background(Geist.card, in: RoundedRectangle(cornerRadius: Geist.Radius.large, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Geist.Radius.large, style: .continuous)
                    .stroke(Geist.border, lineWidth: 1)
            )
            .padding(.horizontal, Geist.Spacing.four)
            .padding(.top, Geist.Spacing.two)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityIdentifier("capture_recording_details")
        }
    }

    private var recordingDetailsHeader: CaptureViewSection {
        CaptureViewSection {
            HStack(spacing: Geist.Spacing.three) {
                Image(systemName: recordingDetailsIcon)
                    .foregroundStyle(recordingDetailsColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(recordingDetailsTitle)
                        .font(Geist.label())
                        .foregroundStyle(Geist.text)
                    Text(recordingDetailsSubtitle)
                        .font(Geist.caption(.caption2))
                        .foregroundStyle(Geist.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: Geist.Spacing.two)
                voiceCapturePauseButton
                recordingPrimaryButton

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showsVoiceCaptureDetails = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide detailed recording controls")
            }
            .padding(.horizontal, Geist.Spacing.three)
            .padding(.vertical, Geist.Spacing.two)
        }
    }

    private var recordingDetailsOptions: CaptureViewSection {
        CaptureViewSection {
            VStack(alignment: .leading, spacing: Geist.Spacing.three) {
                Picker("Recording result", selection: recordingModeSelection) {
                    Text("Add to Draft").tag(CaptureRecordingMode.draft)
                    Text("Send Immediately").tag(CaptureRecordingMode.preset)
                }
                .pickerStyle(.segmented)
                .disabled(recordingOptionsAreLocked)
                .accessibilityIdentifier("capture_recording_mode")

                recordingDestinationOptions
                CaptureRecordingControlHelp(isPresented: $showsRecordingControlHelp)
                recordingDetailsStatus
            }
            .padding(Geist.Spacing.three)
        }
    }

    private func recordingDestinationLabel(_ flow: CapturePreset) -> CaptureViewSection {
        CaptureViewSection {
            HStack(spacing: 6) {
                CapturePresetIconView(symbolName: flow.symbolName, emoji: flow.emoji)
                if let name = flow.visibleName {
                    Text(name)
                        .lineLimit(1)
                }
            }
        }
    }

    private var recordingDestinationOptions: CaptureViewSection {
        CaptureViewSection {
            HStack(spacing: Geist.Spacing.three) {
                Menu {
                    ForEach(enabledFlows) { flow in
                        presetMenuButton(flow)
                    }
                } label: {
                    // Size the label to the widest route so picking another
                    // name doesn't shift the controls beside it.
                    ZStack(alignment: .leading) {
                        ForEach(enabledFlows) { flow in
                            recordingDestinationLabel(flow)
                                .hidden()
                                .accessibilityHidden(true)
                        }
                        recordingDestinationLabel(selectedFlow)
                    }
                    .font(Geist.label())
                    .padding(.horizontal, Geist.Spacing.three)
                    .frame(height: Geist.ControlHeight.medium)
                    .background(Geist.bg, in: Capsule(style: .continuous))
                }
                .disabled(!viewModel.canSelectCapturePreset)
                .accessibilityLabel("Route \(selectedFlow.accessibilityName)")

                if recordingMode == .draft {
                    Toggle(isOn: attachRecordingAudioSelection) {
                        Label("Audio", systemImage: "paperclip")
                            .font(Geist.caption())
                    }
                    .toggleStyle(GeistSwitchToggleStyle())
                    .disabled(recordingOptionsAreLocked)
                    .accessibilityLabel("Attach audio to Capture")
                    .accessibilityHint(CaptureRecordingControlSemantics.audioHelp)
                    .help(CaptureRecordingControlSemantics.audioHelp)
                }

                Spacer(minLength: 0)

                Button {
                    showsAudioImporter = true
                } label: {
                    Image(systemName: "waveform.badge.plus")
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .disabled(recordingOptionsAreLocked)
                .accessibilityLabel("Import audio or video")
                .accessibilityHint(CaptureRecordingControlSemantics.importAudioHelp)
                .help(CaptureRecordingControlSemantics.importAudioHelp)
                .accessibilityIdentifier("capture_audio_import")

                Button(action: togglePersistentListening) {
                    Image(systemName: persistentRecorder.isListening ? "headphones.circle.fill" : "headphones.circle")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(persistentRecorder.isListening ? Geist.Palette.blue700 : Geist.text)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .disabled(recordingOptionsAreLocked)
                .accessibilityLabel(
                    CaptureRecordingControlSemantics.keyboardListeningLabel(
                        isListening: persistentRecorder.isListening
                    )
                )
                .accessibilityHint(
                    CaptureRecordingControlSemantics.keyboardListeningActionHint(
                        isListening: persistentRecorder.isListening
                    )
                )
                .help(CaptureRecordingControlSemantics.keyboardListeningHelp)
                .accessibilityIdentifier("capture_keyboard_listening")
            }

        }
    }

    private var recordingDetailsStatus: CaptureViewSection {
        CaptureViewSection {
            if !usageTracker.hasUnlocked {
                recordingUsageMeter
            }

            if let phase = keyboardLaunchPhase {
                keyboardListeningStatusRow(phase)
            }

            if let result = persistentRecorder.lastTranscriptionResult {
                HStack(spacing: Geist.Spacing.two) {
                    Image(systemName: lastStartedRecordingMode == .draft ? "text.badge.plus" : "checkmark.circle.fill")
                    Text(
                        lastStartedRecordingMode == .draft
                            ? String(localized: "Transcript added to Capture")
                            : String(localized: "Sent with Route")
                    )
                    .font(Geist.caption())
                    Spacer()
                    Button("Copy") { UIPasteboard.general.string = result }
                        .font(Geist.caption())
                }
                .foregroundStyle(Geist.muted)

                if let reason = persistentRecorder.lastSpeakerDiarizationSkipReason {
                    Label(reason.displayText, systemImage: "exclamationmark.triangle")
                        .font(Geist.caption(.caption2))
                        .foregroundStyle(Geist.error)
                        .accessibilityIdentifier("speaker_diarization_skip_reason")
                }
            }
        }
    }

    private var voiceCapturePauseButton: CaptureViewSection {
        CaptureViewSection {
            if persistentRecorder.isAppRecordingSegmentActive {
                Button {
                    persistentRecorder.toggleInAppSegmentPause()
                } label: {
                    Label(
                        persistentRecorder.isSegmentPaused
                            ? String(localized: "Resume")
                            : String(localized: "Pause"),
                        systemImage: persistentRecorder.isSegmentPaused ? "play.fill" : "pause.fill"
                    )
                }
                .buttonStyle(GeistButtonStyle(variant: .secondary, size: .small))
                .accessibilityIdentifier("capture_recording_pause")
            }
        }
    }

    private var recordingPrimaryButton: CaptureViewSection {
        CaptureViewSection {
            if persistentRecorder.isAppRecordingSegmentActive {
                Button(action: { persistentRecorder.stopInAppSegment() }) {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(GeistButtonStyle(variant: .destructive, size: .small))
                .accessibilityIdentifier("capture_recording_stop")
            } else {
                Button(action: startInlineRecording) {
                    Label(
                        usageTracker.isAtLimit ? String(localized: "Unlock") : String(localized: "Record"),
                        systemImage: usageTracker.isAtLimit ? "lock.fill" : "mic.fill"
                    )
                }
                .buttonStyle(GeistButtonStyle(variant: usageTracker.isAtLimit ? .destructive : .primary, size: .small))
                .accessibilityIdentifier("capture_recording_start")
            }
        }
    }

    private var recordingUsageMeter: CaptureViewSection {
        CaptureViewSection {
            Button(action: { presentPaywall(context: .usageMeter) }) {
                HStack(spacing: Geist.Spacing.two) {
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Geist.Palette.gray200).frame(height: 2)
                            Rectangle()
                                .fill(usageTracker.isAtLimit ? Geist.error : Geist.text)
                                .frame(width: geometry.size.width * usageTracker.captureFractionUsed, height: 2)
                        }
                    }
                    .frame(height: 2)
                    Text(recordingUsageLabel)
                        .font(Geist.mono())
                        .foregroundStyle(usageTracker.isAtLimit ? Geist.error : Geist.muted)
                        .fixedSize()
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func keyboardListeningStatusRow(_ phase: KeyboardLaunchPhase) -> CaptureViewSection {
        CaptureViewSection {
            HStack(spacing: Geist.Spacing.two) {
                switch phase {
                case .starting:
                    ProgressView().controlSize(.small)
                    Text("Preparing keyboard listening…")
                case .ready:
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Geist.Palette.blue700)
                    Text("Keyboard listening is ready")
                case .error:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Geist.error)
                    Text("Keyboard listening could not start")
                }
                Spacer()
            }
            .font(Geist.caption())
        }
    }

    private func keyboardReturnGuidanceBanner(_ phase: KeyboardLaunchPhase) -> CaptureViewSection {
        CaptureViewSection {
            HStack(alignment: .top, spacing: Geist.Spacing.three) {
                Group {
                    switch phase {
                    case .starting:
                        ProgressView()
                            .controlSize(.small)
                    case .ready:
                        Image(systemName: "keyboard.fill")
                            .foregroundStyle(Geist.Palette.blue700)
                    case .error:
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Geist.error)
                    }
                }
                .frame(width: 20, height: 20)

                VStack(alignment: .leading, spacing: Geist.Spacing.one) {
                    Text(keyboardReturnGuidanceTitle(for: phase))
                        .font(Geist.label())
                        .foregroundStyle(Geist.text)
                    Text(keyboardReturnGuidanceMessage(for: phase))
                        .font(Geist.caption())
                        .foregroundStyle(Geist.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: Geist.Spacing.two)

                Button {
                    withAnimation(.easeIn(duration: 0.18)) {
                        keyboardReturnGuidance = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss keyboard listening message")
            }
            .padding(Geist.Spacing.three)
            .background(phase == .error ? Geist.Palette.red100 : Geist.Palette.blue100)
            .overlay {
                RoundedRectangle(cornerRadius: Geist.Radius.medium, style: .continuous)
                    .stroke(
                        phase == .error ? Geist.Palette.red400 : Geist.Palette.blue400,
                        lineWidth: 1
                    )
            }
            .clipShape(RoundedRectangle(cornerRadius: Geist.Radius.medium, style: .continuous))
            .accessibilityIdentifier("keyboard_return_guidance")
        }
    }

    private func keyboardReturnGuidanceTitle(for phase: KeyboardLaunchPhase) -> String {
        switch phase {
        case .starting:
            return String(localized: "Turning on keyboard listening")
        case .ready:
            return String(localized: "Keyboard listening is on")
        case .error:
            return String(localized: "Keyboard listening couldn't start")
        }
    }

    private func keyboardReturnGuidanceMessage(for phase: KeyboardLaunchPhase) -> String {
        switch phase {
        case .starting:
            return String(localized: "Vox.md opened to enable voice input. When it’s ready, return to your keyboard to use it.")
        case .ready:
            return String(localized: "Return to your keyboard to start using voice input.")
        case .error:
            return String(localized: "Check microphone access, then try again from your keyboard.")
        }
    }

    private func handleVoiceCaptureTap() {
        if persistentRecorder.isAppRecordingSegmentActive {
            // Never block stopping an app-owned recording because unrelated media
            // work happens to be finishing in the draft.
            persistentRecorder.stopInAppSegment()
        } else if !persistentRecorder.isSegmentActive,
                  !isProcessingMedia {
            startInlineRecording()
        }
    }

    private var canExtractJournalText: Bool {
        !persistentRecorder.isSegmentActive
            && !persistentRecorder.isTranscribing
            && !watchRecordingPipeline.isProcessing
            && !viewModel.hasLiveRecordedTranscriptPreview
    }

    private func requireIdleVoiceCaptureForOCR() -> Bool {
        guard canExtractJournalText else {
            viewModel.errorMessage = String(
                localized: "Finish the current voice capture before extracting journal text."
            )
            return false
        }
        return true
    }

    private var recordingOptionsAreLocked: Bool {
        !viewModel.canChangeCaptureRoute
    }

    private var recordingUsageLabel: String {
        let left = usageTracker.freeNotesRemaining
        if left == 1 { return String(localized: "1 free note left") }
        if left > 1 { return String(localized: "\(left) free notes left") }
        return usageTracker.isAtLimit
            ? String(localized: "Limit reached · Unlock")
            : String(localized: "Choose a plan")
    }

    private var captureControls: CaptureViewSection {
        CaptureViewSection {
            VStack(spacing: 0) {
                // Thumb layout: these sit beside the rail, which comes down
                // to the bottom row (#303).
                VStack(spacing: 0) {
                    if showsVoiceCaptureDetails, !usesInlineRecordingDock {
                        voiceCaptureDetailsBar
                    }
                    if isFindingLocation || viewModel.isResolvingLocation || persistentRecorder.isResolvingLocation {
                        locationProgressBar
                    }
                    entryLocationTokenHintSection
                    if isMicrophoneDenied, !composerIsFocused, !isLocalizationScreenshot,
                       !persistentRecorder.isAppRecordingSegmentActive {
                        CaptureMicrophoneOffCard(openSettings: openAppSettings)
                            .padding(.horizontal, Geist.Spacing.four)
                            .padding(.top, Geist.Spacing.three)
                    }
                }
                .padding(thumbRailEdge, thumbRailClearance)
                // CaptureRestActions board: the route's quick-action row is
                // always there, resting bare above Attach / Speak / Send.
                // While typing it sits on the keyboard as a band with a
                // keyboard-down button; Attach / Speak / Send stay below it.
                if usesInlineRecordingDock {
                    // Speak transforms the footer into the recording dock;
                    // the words stream into the editor at the cursor.
                    liveRecordingDock
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else if usesThumbLayout {
                    withPresetSendConfirmation(thumbActionBar)
                } else {
                    if layout == .compact {
                        captureQuickActionsBar
                    }
                    withPresetSendConfirmation(captureActionBar)
                }
            }
            .animation(
                reduceMotion ? nil : .easeInOut(duration: 0.22),
                value: usesInlineRecordingDock
            )
            .background { if !controlsAreGlass { Geist.bg } }
            .modifier(CaptureControlsGlassModifier(
                isOn: controlsAreGlass,
                // Thumb layout: no panel behind the controls, the recording
                // dock included; the dock's own black box is its backdrop.
                isClear: usesThumbLayout
            ))
            .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .named(Self.captureCanvasSpace)).minY
            } action: { captureControlsTopY = $0 }
        }
    }

    /// The route's quick actions: resting above the footer, or on the keyboard
    /// while typing.
    private var captureQuickActionsBar: CaptureViewSection {
        quickActionsToolbar(isInline: false, isResting: !composerIsFocused)
    }

    /// `isInline` places the row in the regular-width editor header instead of
    /// above the keyboard; its "•••" panel then opens as a popover.
    private func quickActionsToolbar(
        isInline: Bool,
        isResting: Bool = false,
        cornerAccessory: CaptureViewSection? = nil,
        cornerCompanion: CaptureViewSection? = nil,
        accessoryCaptionInset: CGFloat = 0,
        hidesActionsAtRest: Bool = false
    ) -> CaptureViewSection {
        CaptureViewSection {
            CaptureEditorToolbar(
                command: handleToolbarCommand,
                showDueDate: { showsDueDate = true },
                insertLocation: insertCurrentLocation,
                showSketch: { showsSketch = true },
                showCamera: { showsCamera = true },
                showPhotos: { showsPhotoPicker = true },
                showScreenshots: { showsScreenshotPicker = true },
                showLinkPrompt: { showsLinkPrompt = true },
                showFiles: presentFileImporter,
                showScan: { showsScanner = VNDocumentCameraViewController.isSupported },
                captureTextPages: {
                    showsJournalPageCapture = UIImagePickerController.isSourceTypeAvailable(.camera)
                },
                chooseTextPhotos: { showsOCRPhotoPicker = true },
                canExtractText: canExtractJournalText,
                canCaptureTextPages: UIImagePickerController.isSourceTypeAvailable(.camera),
                isProcessingMedia: isProcessingMedia,
                isFindingLocation: isFindingLocation,
                preferences: captureToolbarPreferences,
                dismissKeyboard: toggleKeyboard,
                configure: { showsQuickActionsEditor = true },
                routeID: selectedFlow.id,
                presentAllActionsInKeyboardArea: isInline ? nil : { panel in
                    composerController.setInputPanel(panel)
                },
                isInline: isInline,
                isResting: isResting,
                usesRingedControls: usesThumbLayout && !isInline,
                placesControlsLeading: !isInline && Self.quickActionsPlaceControlsLeading(
                    usesThumbLayout: usesThumbLayout,
                    railIsTrailing: railIsTrailing
                ),
                cornerAccessory: cornerAccessory,
                cornerCompanion: cornerCompanion,
                accessoryCaptionInset: accessoryCaptionInset,
                hidesActionsAtRest: hidesActionsAtRest
            )
        }
    }

    /// Phones record in place: the footer becomes `liveRecordingDock`.
    private var usesInlineRecordingDock: Bool {
        layout == .compact && persistentRecorder.isAppRecordingSegmentActive
    }

    private var liveRecordingDock: CaptureViewSection {
        CaptureViewSection {
            CaptureLiveRecordingDock(
                engineLabel: persistentRecorder.segmentEngineLabel,
                errorMessage: captureErrorMessage,
                duration: formatRecordingDuration(persistentRecorder.segmentDuration, padded: true),
                isPaused: persistentRecorder.isSegmentPaused,
                levels: recordingAudioLevels,
                isDraftMode: Binding(
                    get: { recordingMode == .draft },
                    set: { switchActiveRecordingMode(to: $0 ? .draft : .preset) }
                ),
                canSnapWhiteboard: UIImagePickerController.isSourceTypeAvailable(.camera)
                    || VNDocumentCameraViewController.isSupported,
                discard: discardActiveRecording,
                stop: { persistentRecorder.stopInAppSegment() },
                togglePause: { persistentRecorder.toggleInAppSegmentPause() },
                restart: restartActiveRecording,
                markMoment: markRecordingMoment,
                addTask: { viewModel.insertRecordingActionLine("- [ ] ") },
                snapWhiteboard: snapWhiteboardDuringRecording,
                isKeyboardVisible: composerIsFocused,
                dismissKeyboard: dismissComposer,
                liveNoteLine: viewModel.liveNoteRecordingLine?.text,
                liveNoteLineIsLive: viewModel.liveNoteRecordingLine?.isLive ?? false,
                placesStopLeading: Self.dockPlacesStopLeading(
                    usesThumbLayout: usesThumbLayout,
                    railIsTrailing: railIsTrailing
                )
            )
        }
    }

    /// Thumb layout: Stop sits in Speak's corner, under the Route Rail, so a
    /// leading rail (left, or right in a right-to-left language) puts it first.
    static func dockPlacesStopLeading(usesThumbLayout: Bool, railIsTrailing: Bool) -> Bool {
        usesThumbLayout && !railIsTrailing
    }

    /// Thumb layout: the quick-actions row mirrors with the rail, so "•••"
    /// stays beside Speak's corner and the pins run away from it.
    static func quickActionsPlaceControlsLeading(usesThumbLayout: Bool, railIsTrailing: Bool) -> Bool {
        usesThumbLayout && !railIsTrailing
    }

    enum ThumbStripItem: Hashable {
        /// `recordNew`: Record new, or Save (queue) while the vault is offline.
        case speak, recordNew, more, pins
    }

    /// The thumb layout's bottom bar, start to end: Speak and Record new
    /// pinned in the corner under the rail (#312), "•••" pinned at the other
    /// end, the pins scrolling between them (#236, #280). Hide keyboard is
    /// in the rail, above Speak (#303).
    static func thumbStripOrder(railIsTrailing: Bool) -> [ThumbStripItem] {
        let placesLeading = quickActionsPlaceControlsLeading(
            usesThumbLayout: true, railIsTrailing: railIsTrailing
        )
        return CaptureEditorToolbar.wholeRowSlots(placesControlsLeading: placesLeading)
            .flatMap { slot -> [ThumbStripItem] in
                switch slot {
                case .corner: return [.speak]
                case .companion: return [.recordNew]
                case .more: return [.more]
                case .pins: return [.pins]
                }
            }
    }

    /// Full-screen dark live recording surface for tap-to-record sessions on
    /// larger windows (iPad, a propped Duo); phones use `liveRecordingDock`.
    private var liveRecordingScreen: CaptureViewSection {
        CaptureViewSection {
            if persistentRecorder.isAppRecordingSegmentActive, layout != .compact {
                CaptureLiveRecordingScreen(
                    routeName: selectedFlow.visibleName ?? selectedFlow.accessibilityName,
                    routeSymbolName: selectedFlow.symbolName,
                    routeEmoji: selectedFlow.emoji,
                    routeTone: SignalRouteTileTone.forRoute(id: selectedFlow.id),
                    engineLabel: persistentRecorder.segmentEngineLabel,
                    errorMessage: captureErrorMessage,
                    speakerCount: persistentRecorder.liveSpeakerCount,
                    duration: formatRecordingDuration(persistentRecorder.segmentDuration, padded: true),
                    isPaused: persistentRecorder.isSegmentPaused,
                    levels: recordingAudioLevels,
                    lines: persistentRecorder.liveTranscriptLines,
                    volatileText: persistentRecorder.liveTranscriptVolatileText,
                    showsSpeakerLabels: persistentRecorder.segmentIdentifiesSpeakers,
                    isDraftMode: Binding(
                        get: { recordingMode == .draft },
                        set: { switchActiveRecordingMode(to: $0 ? .draft : .preset) }
                    ),
                    // Live recording board: the toggle stays active while
                    // recording and only changes what Stop does.
                    isModeLocked: false,
                    liveNoteLine: viewModel.liveNoteRecordingLine?.text,
                    liveNoteLineIsLive: viewModel.liveNoteRecordingLine?.isLive ?? false,
                    canSnapWhiteboard: UIImagePickerController.isSourceTypeAvailable(.camera)
                        || VNDocumentCameraViewController.isSupported,
                    discard: discardActiveRecording,
                    stop: { persistentRecorder.stopInAppSegment() },
                    togglePause: { persistentRecorder.toggleInAppSegmentPause() },
                    markMoment: markRecordingMoment,
                    addTask: { viewModel.insertRecordingActionLine("- [ ] ") },
                    snapWhiteboard: snapWhiteboardDuringRecording
                )
                // Full-screen: keep VoiceOver off the Capture chrome
                // (Activity, Settings) underneath while recording.
                .accessibilityAddTraits(.isModal)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .zIndex(10)
            }
        }
    }

    #if DEBUG
    @State private var spokenWordOnScreen = false
    private var spokenWordVisibilityProbe: ((Bool) -> Void)? {
        { visible in DispatchQueue.main.async { spokenWordOnScreen = visible } }
    }
    /// DEBUG e2e probe (#347): "<word>|on|ok" for the highlighted word, whether
    /// its pill is on screen (on/off) and whether the lit text is exactly one
    /// seeded word `nNNNN` (ok/bad). Invisible; read by the e2e tests.
    private var spokenWordProbe: CaptureViewSection {
        let text = viewModel.draft.text as NSString
        var word = ""
        if let range = noteRecordingPlayer.spokenWordRange, NSMaxRange(range) <= text.length {
            word = text.substring(with: range)
        }
        let isWholeWord = word.range(of: #"^n\d{4}$"#, options: .regularExpression) != nil
        let label = "\(word)|\(spokenWordOnScreen ? "on" : "off")|\(isWholeWord ? "ok" : "bad")"
        return CaptureViewSection {
            Text(verbatim: label)
                .font(.system(size: 1))
                .opacity(0.02)
                .frame(width: 20, height: 4)
                .allowsHitTesting(false)
                .accessibilityIdentifier("capture_spoken_word")
        }
    }
    #else
    private var spokenWordVisibilityProbe: ((Bool) -> Void)? { nil }
    #endif

    #if DEBUG
    /// DEBUG only: publishes the unconfigured-destination banner's share of the
    /// screen height and whether the editor keeps a usable height, because
    /// accessibility frames can't be asserted from an e2e test. Value:
    /// "ok" or the problems found; "pending" until the banner is laid out.
    private var bannerLayoutProblems: [String]? {
        guard let banner = debugBannerHeight, let editor = debugComposerHeight else { return nil }
        let share = banner / UIScreen.main.bounds.height
        var problems: [String] = []
        if share >= 0.5 { problems.append("banner takes \(Int(share * 100))% of the screen") }
        if editor < 100 { problems.append("editor is \(Int(editor)) pt tall") }
        return problems
    }

    private var bannerLayoutProbe: CaptureViewSection {
        CaptureViewSection {
            if let problems = bannerLayoutProblems {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: "Banner layout check"))
                    .accessibilityValue(Text(verbatim: (problems.isEmpty ? "ok" : problems.joined(separator: "; ")) + ((debugBannerHeight ?? 0) < 90 ? "; single row" : "; stacked")))
                    .accessibilityIdentifier("capture_banner_layout_check")
            }
        }
    }
    #endif

    private var composer: CaptureViewSection {
        CaptureViewSection {
            MarkdownComposerTextView(
                text: $viewModel.draft.text,
                selection: $composerSelection,
                isFocused: $composerIsFocused,
                controller: composerController,
                contentHeight: showsInlinePencil ? $composerContentHeight : nil,
                writerMovedCaret: { offset in
                    // Type while recording: speech follows the cursor.
                    guard persistentRecorder.isAppRecordingSegmentActive else { return }
                    viewModel.moveRecordedTranscriptInsertion(toUTF16Offset: offset)
                },
                highlightedEntry: viewModel.liveNoteHighlightedEntry,
                showsRawMarkdown: showsRawMarkdown,
                spokenWordRange: noteRecordingPlayer.spokenWordRange,
                spokenWordVisibilityDidChange: spokenWordVisibilityProbe,
                resolveEmbedURL: { [viewModel] target in viewModel.liveNoteEmbedURL(target) },
                topContentInset: composerTopInset,
                bottomContentInset: composerBottomInset,
                sideGutter: routeSideRailGutter,
                scrollActivityDidChange: { activity in
                    floatingChromeState = QuickCaptureFloatingChrome.State(
                        isScrolling: activity.isScrolling,
                        hasContentBeneath: activity.isBelowTop
                    )
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Geist.bg)
            #if DEBUG
            .overlay(alignment: .bottomTrailing) { spokenWordProbe }
            .background(GeometryReader { proxy in
                Color.clear.onAppear { debugComposerHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { _, height in debugComposerHeight = height }
            })
            .overlay(alignment: .topTrailing) { bannerLayoutProbe }
            #endif
            .overlay(alignment: .topLeading) {
                // An explicit leading ZStack: the overlay's implicit stack
                // centers its children, which drew the idle caret in the
                // middle of the Route prompt instead of before it.
                ZStack(alignment: .topLeading) {
                if let status = composerRecordingStatus {
                    // Recording into an empty draft: say so on the line where
                    // the live transcript starts; the words replace it.
                    Text(verbatim: status)
                        .font(Geist.body())
                        .foregroundStyle(Geist.faint)
                        .padding(.leading, composerIsFocused ? 27 : 31)
                        .padding(.trailing, 25)
                        .padding(.top, 12)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("composer.recordingStatus")
                } else if viewModel.draft.text.isEmpty, let prompt = composerPlaceholderPrompt {
                    // The Route's own empty prompt, above the centered quote.
                    Text(verbatim: prompt)
                        .font(Geist.body())
                        .foregroundStyle(Geist.faint)
                        .lineSpacing(4)
                        .padding(.leading, composerIsFocused ? 27 : 31)
                        .padding(.trailing, 25)
                        .padding(.top, 12)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                if viewModel.draft.text.isEmpty && !composerIsFocused {
                    BlinkingCaptureCaret()
                        .padding(.leading, 25)
                        .padding(.top, 12)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                }
                // The text starts below the floating header.
                .padding(.top, composerTopInset)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerViewportHeight = $0 }
            .overlay(alignment: .center) {
                // The quote sits mid-editor on empty drafts, as before the
                // redesign; the Route prompt keeps its own line at the top.
                if InspirationQuotePresentation.shouldShow(
                    forDraftText: viewModel.draft.text,
                    hasPrompt: composerPlaceholderPrompt != nil,
                    editorHeight: composerViewportHeight - composerTopInset,
                    isRecording: persistentRecorder.isAppRecordingSegmentActive
                ) {
                    inspirationPlaceholder
                        .padding(.top, composerTopInset)
                        .padding(routeSideRailContentInsets)
                        .task { await loadInspirationQuote() }
                }
            }
        }
    }

    /// Placeholder copy for an empty composer: only microphone-off guidance.
    /// Otherwise the empty composer is just the blinking caret.
    private var composerPlaceholderPrompt: String? {
        if isMicrophoneDenied, !isLocalizationScreenshot {
            return String(localized: "Type, paste or attach — or turn on the microphone to speak.")
        }
        return nil
    }

    private var composerRecordingStatus: String? {
        InspirationQuotePresentation.recordingStatus(
            forDraftText: viewModel.draft.text,
            isRecording: persistentRecorder.isAppRecordingSegmentActive,
            isPaused: persistentRecorder.isSegmentPaused,
            transcribes: persistentRecorder.activeSegmentTranscribes
        )
    }

    private var inspirationPlaceholder: CaptureViewSection {
        CaptureViewSection {
            VStack(spacing: Geist.Spacing.three) {
                VStack(spacing: Geist.Spacing.two) {
                    Text(verbatim: "“\(inspirationQuote.text)”")
                        .font(Geist.body(.title3))
                        .foregroundStyle(Geist.faint)
                        .multilineTextAlignment(.center)
                        .lineLimit(5)

                    Text(verbatim: "— \(inspirationQuote.author)")
                        .font(Geist.caption())
                        .foregroundStyle(Geist.faint)
                }
                // Taps on the quote reach the editor and open the keyboard.
                .allowsHitTesting(false)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("inspiration_quote")

                Link(
                    "ZenQuotes ↗",
                    destination: URL(string: "https://zenquotes.io/")!
                )
                .font(Geist.caption(.caption2))
                .foregroundStyle(Geist.faint)
                .accessibilityLabel("Inspirational quotes provided by ZenQuotes API")
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 28)
        }
    }

    private var hasDraftContent: Bool {
        !viewModel.draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !viewModel.draft.additionalPayloads.isEmpty
    }

    private var supportsInlinePreview: Bool {
        AdaptiveCaptureWorkspace.supportsPreview(width: workspaceWidth, dynamicTypeSize: dynamicTypeSize)
    }

    private var showsInlinePreview: Bool {
        supportsInlinePreview && previewIsEnabled && hasDraftContent
    }

    private var draftPreview: CaptureViewSection {
        CaptureViewSection {
            CaptureDraftPreview(
                text: viewModel.draft.text,
                presetName: selectedFlow.accessibilityName,
                destination: viewModel.resolvedDestinationPreview,
                attachmentCount: viewModel.draft.additionalPayloads.count,
                configureDestination: {
                    dismissComposer()
                    showsRoutePicker = true
                }
            )
        }
    }

    private var watchRecordingStatusCard: CaptureViewSection {
        CaptureViewSection {
            if let item = watchRecordingPipeline.currentItem {
                VStack(alignment: .leading, spacing: Geist.Spacing.two) {
                    HStack(spacing: Geist.Spacing.three) {
                        Button {
                            dismissComposer()
                            showsWatchRecordingQueue = true
                        } label: {
                            HStack(spacing: Geist.Spacing.three) {
                                Image(systemName: item.watchStatusSymbol)
                                    .foregroundStyle(item.phase == .failed ? Geist.error : Geist.text)
                                    .frame(width: 28, height: 28)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.watchStatusTitle)
                                        .font(Geist.label())
                                    Text(item.watchStatusSubtitle)
                                        .font(Geist.caption(.caption2))
                                        .foregroundStyle(item.phase == .failed ? Geist.error : Geist.muted)
                                        .lineLimit(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: Geist.Spacing.two)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if item.phase == .transcribing || item.phase == .delivering {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Button {
                            dismissComposer()
                            showsWatchRecordingQueue = true
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(Geist.caption(.caption2))
                                .foregroundStyle(Geist.faint)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Show Watch recording queue")
                    }

                    if item.isWaitingForTranscriptionUpgrade {
                        Button("Get Vox.md Unlimited") { presentPaywall(context: .limit) }
                            .frame(maxWidth: .infinity)
                            .buttonStyle(GeistButtonStyle(variant: .primary, size: .small))
                    } else if item.phase == .failed {
                        Button("Retry") { watchRecordingPipeline.retry(item) }
                            .frame(maxWidth: .infinity)
                            .buttonStyle(GeistButtonStyle(variant: .secondary, size: .small))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
                .padding(.horizontal, 14)
                .foregroundStyle(Geist.text)
                .geistCard(padding: 0)
                .accessibilityIdentifier("watch_recording_status")
            }
        }
    }

    /// A Remote-only Route never writes to a vault, so it needs neither the
    /// "Destination Not Configured" nor the vault-unreachable banner.
    private var routeNeedsVaultGuidance: Bool {
        !viewModel.selectedRouteIsRemoteOnly
            && (viewModel.selectedDestination == nil || !vaultIsReachable)
    }

    private var emptyDestinationBanner: CaptureViewSection {
        CaptureViewSection {
            if viewModel.selectedRouteIsRemoteOnly {
                EmptyView()
            } else if viewModel.selectedDestination != nil, !vaultIsReachable {
                CaptureVaultUnreachableBanner {
                    dismissComposer()
                    showsVaultRegrantPicker = true
                }
            } else {
                unconfiguredDestinationBanner
            }
        }
    }

    private var unconfiguredDestinationBanner: CaptureViewSection {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Geist.Spacing.two))
            : AnyLayout(HStackLayout(spacing: Geist.Spacing.three))
        return CaptureViewSection {
            Button {
                dismissComposer()
                showsRoutePicker = true
            } label: {
                layout {
                    Circle()
                        .fill(Geist.warning)
                        .frame(width: 10, height: 10)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Destination Not Configured")
                            .font(.custom("Geist-SemiBold", size: 15, relativeTo: .subheadline))
                        Text("Set up where this Route writes Markdown")
                            .font(Geist.caption())
                            .foregroundStyle(Geist.muted)
                            .lineLimit(stacked ? 2 : nil)
                    }
                    if !stacked { Spacer(minLength: Geist.Spacing.two) }
                    Text("Set Up")
                        .font(.custom("Geist-SemiBold", size: 13.5, relativeTo: .footnote))
                        .foregroundStyle(Geist.bg)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Geist.text, in: Capsule(style: .continuous))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
                .padding(.horizontal, 14)
                .foregroundStyle(Geist.text)
                .background(Geist.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Geist.Palette.amber400, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            #if DEBUG
            .background(GeometryReader { proxy in
                Color.clear.onAppear { debugBannerHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { _, height in debugBannerHeight = height }
            })
            #endif
            .accessibilityIdentifier("capture_destination_banner")
        }
    }

    /// Onboarding Setup already chose a folder and starter routes, so the
    /// first-note walkthrough (folder → write → saved) is only for people who
    /// skipped it.
    private var showsFirstNoteGuide: Bool {
        hasCompletedInitialLoad && !setupChoseFolder
            && (!hasSavedFirstNote || firstNoteReceipt != nil)
    }

    private var firstNoteStep: FirstNoteGuide.Step {
        if let receipt = firstNoteReceipt { return .saved(file: receipt.noteURL.lastPathComponent) }
        if let destination = viewModel.selectedDestination { return .writeNote(folder: destination.rootName) }
        return .chooseFolder
    }

    private var destinationGuidance: CaptureViewSection {
        CaptureViewSection {
            if showsFirstNoteGuide {
                QuickCaptureFirstNoteGuide(step: firstNoteStep, action: advanceFirstNote, dismiss: {
                    firstNoteReceipt = nil
                })
                .disabled(isSavingFirstNoteFolder || !viewModel.canChangeCaptureRoute)
            } else {
                emptyDestinationBanner
            }
        }
    }

    private func advanceFirstNote() {
        if let receipt = firstNoteReceipt {
            do {
                guard let destination = viewModel.destinations.first(where: { $0.id == receipt.destinationID }) else { return }
                let root = try CaptureBookmarkResolver.resolve(destination.rootBookmark)
                guard !root.isStale else { throw QuickCaptureViewModelError.staleDestination(destination.rootName) }
                firstNoteDocument = FirstNoteDocument(noteURL: receipt.noteURL, rootURL: root.url)
            } catch {
                viewModel.errorMessage = error.localizedDescription
            }
        } else if viewModel.selectedDestination == nil {
            dismissComposer()
            showsFirstNoteFolderPicker = true
        } else {
            focusComposer()
        }
    }

    private func saveFirstNoteFolder(_ url: URL) async {
        guard !usageTracker.isCaptureAtLimit, viewModel.selectedDestination == nil,
              !isSavingFirstNoteFolder else { return }
        isSavingFirstNoteFolder = true
        defer { isSavingFirstNoteFolder = false }
        do {
            try await viewModel.setUpFirstNoteFolder(url)
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private var locationProgressBar: CaptureViewSection {
        CaptureViewSection {
            HStack(spacing: Geist.Spacing.two) {
                ProgressView()
                    .controlSize(.small)
                Text("Finding Location…")
                    .font(Geist.caption())
                    .foregroundStyle(Geist.text)
                Spacer()
            }
            .padding(.horizontal, 20)
            .frame(minHeight: Geist.ControlHeight.small)
            .background(Geist.bg)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(String(localized: "Finding Location…"))
            .accessibilityIdentifier("capture_finding_preset_location")
        }
    }

    private var entryLocationTokenHintSection: CaptureViewSection {
        CaptureViewSection {
            if let hint = viewModel.entryLocationTokenHint {
                entryLocationTokenHintBar(hint)
            }
        }
    }

    /// Non-blocking hint shown when the resolved entry formatting uses the
    /// `{location}` token but the delivering Capture Preset has location off.
    /// One tap enables the preset's location capture instead of sending a
    /// capture whose token silently renders empty.
    private func entryLocationTokenHintBar(
        _ hint: QuickCaptureViewModel.EntryLocationTokenHint
    ) -> CaptureViewSection {
        CaptureViewSection {
            HStack(spacing: Geist.Spacing.two) {
                Label(
                    String(localized: "{location} needs Current Location for this Preset"),
                    systemImage: "location.slash"
                )
                .font(Geist.caption())
                .foregroundStyle(Geist.muted)
                .lineLimit(2)
                Spacer(minLength: 4)
                Button(String(localized: "Use Current Location")) {
                    Task { await viewModel.enableEntryLocationTokenForPreset() }
                }
                .font(Geist.caption())
                .buttonStyle(.borderless)
                .accessibilityLabel(
                    String(localized: "Use Current Location for \(hint.presetDisplayName)")
                )
            }
            .padding(.horizontal, 20)
            .frame(minHeight: Geist.ControlHeight.small)
            .background(Geist.bg)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("capture_entry_location_token_hint")
        }
    }

    private func presetMenuButton(_ flow: CapturePreset) -> CaptureViewSection {
        CaptureViewSection {
            Button {
                selectFlow(flow)
            } label: {
                // Native menu actions have a title + UIImage, not a SwiftUI
                // Text icon slot (UIKit UIAction.h). Keep emoji in the title;
                // symbol-only entries retain the native system-image fallback.
                if let emoji = CapturePresetEmoji.normalized(flow.emoji) {
                    if let name = flow.visibleName {
                        Text(verbatim: "\(emoji) \(name)")
                    } else {
                        Text(verbatim: emoji)
                    }
                } else {
                    Label(flow.visibleName ?? "", systemImage: flow.symbolName)
                }
            }
            .accessibilityLabel(Text(verbatim: flow.accessibilityName))
            .accessibilityAddTraits(viewModel.draft.voxID == flow.id ? .isSelected : [])
        }
    }

    private var selectedPresetActionName: String {
        selectedFlow.visibleName ?? String(localized: "this icon-only preset")
    }

    private var presetSendConfirmationTitle: String {
        if let name = selectedFlow.visibleName {
            return String(localized: "Send this Capture with \(name)?")
        }
        return String(localized: "Send this Capture with this icon-only route?")
    }

    private var sendRouteAccessibilityLabel: String {
        if viewModel.isSubmitting {
            return viewModel.isDescribingImages
                ? String(localized: "Describing images…")
                : String(localized: "Sending capture")
        }
        if captureSubmissionRequiresUnlock {
            return String(localized: "Unlock unlimited captures")
        }
        return String(localized: "Send to \(selectedFlow.visibleName ?? selectedFlow.accessibilityName)")
    }

    private func triggerSendRoute() {
        if captureSubmissionRequiresUnlock {
            presentPaywall(context: .captureLimit)
        } else {
            sendComposerCapture()
        }
    }

    /// Accent Send arrow on the phone; on the iPad sidebar layout a
    /// "Send ⌘↩" text pill, as on the iPad capture board.
    private var sendRouteControl: CaptureViewSection {
        CaptureViewSection {
            Group {
                if layout == .regularSidebar {
                    Button(action: triggerSendRoute) {
                        HStack(spacing: 6) {
                            if captureSubmissionRequiresUnlock {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            Text("Send")
                                .font(.custom("Geist-SemiBold", size: 16, relativeTo: .body))
                            Text(verbatim: "⌘↩")
                                .font(Geist.mono(size: 11, relativeTo: .caption2))
                                .foregroundStyle(Geist.onAccent.opacity(0.75))
                        }
                        .lineLimit(1)
                        .foregroundStyle(Geist.onAccent)
                        .padding(.horizontal, 22)
                        .frame(height: 56)
                        .background(Geist.accent, in: Capsule(style: .continuous))
                        .contentShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(sendRouteAccessibilityLabel)
                    .accessibilityHint(Text("Command Return"))
                } else {
                    Button(action: triggerSendRoute) {
                        Image(systemName: captureSubmissionRequiresUnlock ? "lock.fill" : "arrow.up")
                            .accessibilityLabel(sendRouteAccessibilityLabel)
                    }
                    .buttonStyle(SignalCircleButtonStyle(diameter: barControlDiameter, filled: Geist.accent, ringed: usesThumbLayout))
                }
            }
            .disabled(!viewModel.canSubmit || captureSubmissionIsBlocked)
            .opacity(viewModel.canSubmit && !captureSubmissionIsBlocked ? 1 : 0.35)
            .accessibilityIdentifier("quick_capture_submit")
            .accessibilityInputLabels([Text("Send"), Text(sendRouteAccessibilityLabel)])
            .keyboardShortcut(.return, modifiers: .command)
        }
    }

    /// Live Notes: the accent circle closes the open file and starts a blank
    /// note. Before the first save it saves first, so nothing is lost.
    private var newNoteControl: CaptureViewSection {
        CaptureViewSection {
            Button {
                Task {
                    let previouslyClosedNote = viewModel.lastClosedNote
                    await viewModel.startNewNote()
                    if viewModel.needsCaptureUnlock {
                        presentPaywall(context: .captureLimit)
                    } else if let closed = viewModel.lastClosedNote, closed != previouslyClosedNote {
                        // Finishing a note is the Live Notes success moment.
                        offerReviewPromptAfterSuccess()
                    }
                }
            } label: {
                Image(systemName: "square.and.pencil")
                    .accessibilityLabel("New note")
            }
            .buttonStyle(SignalCircleButtonStyle(diameter: barControlDiameter, filled: Geist.accent, ringed: usesThumbLayout))
            .disabled(!canStartNewNote)
            .opacity(canStartNewNote ? 1 : 0.35)
            .accessibilityHint(Text("Closes this file and starts a blank note"))
            .accessibilityIdentifier("capture_new_note")
            .keyboardShortcut("n", modifiers: .command)
        }
    }

    /// Live Notes, from an open note (Speak's options menu): closes it like
    /// New note, opens a blank note and starts recording into it through the
    /// regular Speak path (permission prompt, paywall, Live Activity).
    private func recordNewNote() {
        guard microphonePermissionTask == nil, persistentRecorder.canStartAppRecording else { return }
        if usageTracker.isAtLimit {
            presentPaywall(context: .recording)
            return
        }
        Task {
            guard await viewModel.prepareNewNoteForRecording() else {
                if viewModel.needsCaptureUnlock {
                    presentPaywall(context: .captureLimit)
                }
                return
            }
            startInlineRecording()
        }
    }

    /// Earlier takes still processing don't block it (#207); a recording
    /// that is still running does.
    private var canStartNewNote: Bool {
        viewModel.canCloseNoteForNewNote && !persistentRecorder.isAppRecordingSegmentActive
    }

    /// Vault unreachable (Signal "Capture states" A): the footer is Speak plus
    /// an outlined Save that queues the capture until access is back.
    private var captureFooterIsVaultUnreachable: Bool {
        viewModel.selectedDestination != nil && !vaultIsReachable && footerShowsSend
            && !viewModel.selectedRouteIsRemoteOnly
    }

    private var queueSaveControl: CaptureViewSection {
        CaptureViewSection {
            Button(action: triggerSendRoute) {
                HStack(spacing: 6) {
                    if captureSubmissionRequiresUnlock {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text("Save")
                        .font(.custom("Geist-SemiBold", size: 15, relativeTo: .subheadline))
                }
                .lineLimit(1)
                .foregroundStyle(Geist.text)
                .padding(.horizontal, 18)
                .frame(height: 52)
                .background(Geist.card, in: Capsule(style: .continuous))
                .overlay(Capsule(style: .continuous).stroke(Geist.border, lineWidth: 1))
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!viewModel.canSubmit || captureSubmissionIsBlocked)
            .opacity(viewModel.canSubmit && !captureSubmissionIsBlocked ? 1 : 0.35)
            .accessibilityLabel(captureSubmissionRequiresUnlock
                ? String(localized: "Unlock unlimited captures")
                : String(localized: "Save"))
            .accessibilityHint(Text("Keeps this capture waiting on this device until vault access is back."))
            .accessibilityIdentifier("quick_capture_submit")
            .keyboardShortcut(.return, modifiers: .command)
        }
    }

    /// The footer shows Send except in the two-pane layout (Duo inner
    /// screen, iPad portrait), where "Send to <route>" lives in the route pane.
    private var footerShowsSend: Bool {
        layout != .regularPane || commands == nil
    }

    /// The rail sits just above the quick-action row, so a toast inserted
    /// below that row would move the rail under the user's thumb (#160).
    private var floatsClosedNoteToast: Bool {
        showsRouteSideRail && layout == .compact
    }

    /// "<note> is in <route> · Reopen", shown for a few seconds after a
    /// route switch closes the open note.
    private var liveNoteClosedToast: CaptureViewSection {
        CaptureViewSection {
            if let closed = viewModel.lastClosedNote {
                LiveNoteClosedToast(note: closed) {
                    Task {
                        await viewModel.reopenClosedNote()
                        focusComposer()
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: closed.id) {
                    try? await Task.sleep(for: .seconds(6))
                    if viewModel.lastClosedNote == closed {
                        withAnimation { viewModel.lastClosedNote = nil }
                    }
                }
            }
        }
    }

    /// Bottom bar: Attach (+) | wide ink Speak capsule | accent Send arrow.
    private var captureActionBar: CaptureViewSection {
        CaptureViewSection {
            VStack(spacing: Geist.Spacing.three) {
                if !floatsClosedNoteToast {
                    liveNoteClosedToast
                }
                if !composerIsFocused, captureHintRowHasContent {
                    captureHintRow
                }
                // Controls line up on their centres; captions hang below.
                HStack(alignment: .captureBarControlCenter, spacing: captureBarSpacing) {
                    if !captureFooterIsVaultUnreachable {
                        CaptureBarLabeledControl(
                            control: attachControl,
                            caption: barCaption(String(localized: "Attach"), .attach)
                        )
                    }

                    if showsNoteRecordingControl {
                        CaptureBarLabeledControl(
                            control: noteRecordingControl,
                            caption: barCaption(noteRecordingPlayer.isPlaying
                                ? String(localized: "Pause")
                                : String(localized: "Play"), .play)
                        )
                        .transition(.opacity)
                    }

                    CaptureBarLabeledControl(control: voiceCaptureButton, caption: voiceCaptureCaption)

                    // Remote only has no note to keep editing; it always Sends.
                    if viewModel.liveNotesEnabled, !viewModel.selectedRouteIsRemoteOnly {
                        if footerShowsSend {
                            CaptureBarLabeledControl(
                                control: newNoteControl,
                                caption: barCaption(String(localized: "New note"), .newNote)
                            )
                        }
                    } else if captureFooterIsVaultUnreachable {
                        // Save already says what it does.
                        queueSaveControl
                    } else if footerShowsSend {
                        CaptureBarLabeledControl(
                            control: sendRouteControl,
                            // The iPad pill already reads "Send".
                            caption: layout == .regularSidebar ? nil : barCaption(String(localized: "Send"), .send)
                        )
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: showsSpeakNewNoteButton)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: showsNoteRecordingControl)
            }
            .padding(.horizontal, Geist.Spacing.four)
            .padding(.top, Geist.Spacing.three)
            // With the keyboard up there is no home-indicator inset below
            // the bar, so give it more room above the keys.
            .padding(.bottom, composerIsFocused ? Geist.Spacing.four : Geist.Spacing.two)
            // With the route rail on, the toast floats over the quick-action
            // row instead of pushing it (and the rail) up for a few seconds.
            .overlay(alignment: .top) {
                if floatsClosedNoteToast {
                    // A zero-height frame at the bar's top edge; the toast
                    // hangs upward from it over the quick-action row.
                    liveNoteClosedToast
                        .padding(.horizontal, Geist.Spacing.four)
                        .frame(height: 0, alignment: .bottom)
                }
            }
        }
    }

    /// Strictly opt-in confirmation (default off) for Preset sends. Attached
    /// to the bar so it also works when Send lives in the route pane or rail.
    private func withPresetSendConfirmation(_ content: CaptureViewSection) -> CaptureViewSection {
        CaptureViewSection {
            content
                .confirmationDialog(
                    presetSendConfirmationTitle,
                    isPresented: $showsPresetSendConfirmation,
                    titleVisibility: .visible
                ) {
                    Button(String(localized: "Send")) { submitComposerCapture() }
                    Button(String(localized: "Cancel"), role: .cancel) {}
                } message: {
                    Text("Optional confirmation for Route sends. Turn it off in Settings › Capture Bar.")
                }
        }
    }

    /// The thumb rail's circles are the header size; the bottom bar's are larger.
    private var barControlDiameter: CGFloat {
        usesThumbLayout ? Geist.ControlHeight.medium : Geist.ControlHeight.large
    }

    /// Four controls at accessibility text sizes leave Speak's captions too
    /// little room on a 375pt phone, so the bar closes up a little (#206).
    private var captureBarSpacing: CGFloat {
        showsNoteRecordingControl && dynamicTypeSize.isAccessibilitySize
            ? Geist.Spacing.two : Geist.Spacing.three
    }

    /// Play/Pause in the bar (#206). Shown while typing too, so you can
    /// listen while fixing the transcript; hidden only while recording or
    /// transcribing. See `showsNoteRecordingControl(...)` below.
    private var showsNoteRecordingControl: Bool {
        Self.showsNoteRecordingControl(
            liveNotesEnabled: viewModel.liveNotesEnabled,
            hasOpenNote: viewModel.liveNote != nil,
            noteHasRecording: noteHasRecording,
            isPlayingOrPaused: noteRecordingPlayer.hasSession,
            isRecording: persistentRecorder.isAppRecordingSegmentActive
                || persistentRecorder.isAppRecordingTranscribing
        )
    }

    /// Viewing a saved note whose recording file is there: Play replays it
    /// from the bar (#206), also while typing. It stays while playing or
    /// paused, so editing the embed line away never strands the audio.
    static func showsNoteRecordingControl(
        liveNotesEnabled: Bool,
        hasOpenNote: Bool,
        noteHasRecording: Bool,
        isPlayingOrPaused: Bool,
        isRecording: Bool
    ) -> Bool {
        liveNotesEnabled && hasOpenNote && !isRecording && (noteHasRecording || isPlayingOrPaused)
    }

    /// Re-checked on every edit. A recording's file is copied into the
    /// vault after its embed line is written, so a file that can't be found
    /// or read yet is retried (1, 2, 4, 8 s) before Play gives up on it.
    private func refreshNoteHasRecording() async {
        guard viewModel.liveNote != nil else {
            noteHasRecording = false
            return
        }
        let text = viewModel.draft.text
        let player = noteRecordingPlayer
        for delay in [1, 2, 4, 8, 0] {
            let answer = NoteRecordingPlayer.noteHasRecording(text) { [viewModel] embed in
                NoteRecordingPlayer.isRecording(
                    embed,
                    url: viewModel.liveNoteEmbedURL(embed.target),
                    isAudioOnly: player.isAudioOnly
                )
            }
            noteHasRecording = answer ?? false
            guard answer == nil, delay > 0 else { return }
            try? await Task.sleep(for: .seconds(delay))
            if Task.isCancelled { return }
        }
    }

    private var noteRecordingControl: CaptureViewSection {
        CaptureViewSection {
            Button(action: toggleNoteRecordingPlayback) {
                Image(systemName: noteRecordingPlayer.isPlaying ? "pause.fill" : "play.fill")
                    .accessibilityLabel(noteRecordingPlayer.isPlaying
                        ? String(localized: "Pause recording playback")
                        : String(localized: "Play this note’s recording"))
            }
            .buttonStyle(SignalCircleButtonStyle(diameter: barControlDiameter, ringed: usesThumbLayout))
            .accessibilityInputLabels(noteRecordingPlayer.isPlaying
                ? [Text("Pause"), Text("Pause recording playback")]
                : [Text("Play"), Text("Play recording")])
            .accessibilityIdentifier("capture_play_note_recording")
        }
    }

    private func toggleNoteRecordingPlayback() {
        let text = viewModel.draft.text
        let player = noteRecordingPlayer
        player.onFailure = { [viewModel] in
            // A file that is corrupt, or in iCloud and not downloaded yet.
            viewModel.errorMessage = String(localized: "Vox.md can’t play this note’s recording.")
        }
        let started = player.toggle(urls: NoteRecordingPlayer.recordingURLs(
            in: text,
            resolve: { viewModel.liveNoteEmbedURL($0) },
            isAudioOnly: { player.isAudioOnly($0) == true }
        ))
        if !started {
            viewModel.errorMessage = String(localized: "Vox.md can’t find this note’s recording in the vault.")
        }
        if player.hasSession { updateNoteSpokenWords(in: text) }
    }

    /// The transcript words of each recording being played, so the word
    /// being said is highlighted in the note (#347).
    private func updateNoteSpokenWords(in text: String) {
        let player = noteRecordingPlayer
        player.spokenWords = NoteSpokenWordTimeline.words(
            in: text,
            recordings: NoteRecordingPlayer.recordings(
                in: text,
                resolve: { viewModel.liveNoteEmbedURL($0) },
                isAudioOnly: { player.isAudioOnly($0) == true }
            ),
            queued: player.queuedURLs
        )
    }

    private var attachControl: CaptureViewSection {
        CaptureViewSection {
            Button {
                dismissComposer()
                showsAttachSheet = true
            } label: {
                Image(systemName: "plus")
                    .accessibilityLabel("Attach")
            }
            .buttonStyle(SignalCircleButtonStyle(diameter: barControlDiameter, ringed: usesThumbLayout))
            .disabled(isProcessingMedia)
            .accessibilityIdentifier("capture_attach")
        }
    }

    /// Visible names under the bar's controls (#199), on by default and
    /// turned off in Settings › Capture Bar. Kept out of the keyboard-up
    /// layout, which stays as it was.
    private var showsBarCaptions: Bool {
        showsBarButtonLabels && !composerIsFocused
    }

    /// One caption, unless it was turned off on its own in Settings (#262).
    private func showsCaption(_ label: CaptureButtonLabel) -> Bool {
        showsBarCaptions && !CaptureBarButtonLabels.hiddenLabels(from: hiddenBarButtonLabels).contains(label)
    }

    private func barCaption(_ title: String, _ label: CaptureButtonLabel) -> CaptureBarCaption? {
        showsCaption(label) ? CaptureBarCaption(title) : nil
    }

    /// Speak names itself; with a note open its two halves get captions
    /// (record into this note | record into a new one), and while
    /// recording the ring is captioned Stop.
    private var voiceCaptureCaption: CaptureBarCaption? {
        let showsSpeak = showsCaption(.speak)
        if persistentRecorder.isAppRecordingSegmentActive {
            return showsSpeak ? CaptureBarCaption(String(localized: "Stop")) : nil
        }
        if showsSpeakNewNoteButton {
            let showsRecordNew = showsCaption(.recordNew)
            guard showsSpeak || showsRecordNew else { return nil }
            // A turned-off half stays as a blank, so the other keeps its place.
            return CaptureBarCaption(
                showsSpeak ? String(localized: "Add to note") : "",
                trailing: showsRecordNew ? String(localized: "Record new") : "",
                trailingWidth: Self.speakNewNoteButtonWidth
            )
        }
        return nil
    }

    private var showsPendingCaptureHint: Bool {
        viewModel.selectedDestination != nil && !vaultIsReachable && pendingCaptureCount > 0
    }

    private var showsUnlockHint: Bool {
        !usageTracker.hasUnlocked && usageTracker.successfulCapturesUsed >= 7
    }

    /// The hint row only takes space when it has something to say; the
    /// idle "Tap to record" line is gone (long-press Speak for details).
    private var captureHintRowHasContent: Bool {
        showsPendingCaptureHint || isCaptureReadOnly || supportsInlinePreview || showsUnlockHint
    }

    private var captureHintRow: CaptureViewSection {
        CaptureViewSection {
            HStack(spacing: Geist.Spacing.two) {
                // "0 captures waiting" reads like an error; with nothing held
                // yet the regular hint stays.
                if showsPendingCaptureHint {
                    Text(pendingCaptureCount == 1
                        ? String(localized: "1 capture waiting · nothing is lost")
                        : String(localized: "\(pendingCaptureCount) captures waiting · nothing is lost"))
                        .font(Geist.caption())
                        .foregroundStyle(Geist.muted)
                } else if isCaptureReadOnly {
                    Text("Read-only · choose a plan to capture")
                        .font(Geist.caption())
                        .foregroundStyle(Geist.muted)
                }

                if supportsInlinePreview {
                    Button {
                        previewIsEnabled.toggle()
                    } label: {
                        Image(systemName: "rectangle.split.2x1")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(previewIsEnabled ? Geist.accentText : Geist.muted)
                            .frame(width: 28, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!hasDraftContent)
                    .accessibilityLabel(previewIsEnabled ? "Hide draft preview" : "Show draft preview")
                    .accessibilityIdentifier("capture_toggle_preview")
                }

                if showsUnlockHint {
                    Button {
                        presentPaywall(context: .usageMeter)
                    } label: {
                        Text(
                            usageTracker.isCaptureAtLimit
                                ? String(localized: "Unlock")
                                : String(localized: "Unlock Capture")
                        )
                        .font(Geist.mono(.caption2, medium: true))
                        .foregroundStyle(usageTracker.isCaptureAtLimit ? Geist.error : Geist.accentText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Unlock Capture")
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Staged attachments rendered inline under the composer: voice clips as
    /// playable chips, images and sketches as thumbnails, everything else as
    /// compact tiles. The Markdown text itself is unchanged.
    private var attachmentStrip: CaptureViewSection {
        CaptureViewSection {
            let indexed = Array(viewModel.draft.additionalPayloads.enumerated())
            let audio = indexed.filter { Self.isAudioPayload($0.element) }
            let visual = indexed.filter { Self.isVisualPayload($0.element) }
            let other = indexed.filter { !Self.isAudioPayload($0.element) && !Self.isVisualPayload($0.element) }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(audio, id: \.offset) { index, payload in
                    CaptureInlineAudioChip(
                        url: stagedAssetURL(for: payload),
                        label: payloadLabel(payload),
                        hasTranscript: audioHasTranscript(payload),
                        remove: { Task { await viewModel.removePayload(at: index) } }
                    )
                }
                if !visual.isEmpty {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                        spacing: 10
                    ) {
                        ForEach(visual, id: \.offset) { index, payload in
                            CaptureInlineImageTile(
                                url: stagedAssetURL(for: payload),
                                label: payloadLabel(payload),
                                isSketch: { if case .sketch = payload { return true } else { return false } }(),
                                remove: { Task { await viewModel.removePayload(at: index) } }
                            )
                        }
                    }
                }
                if !other.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(other, id: \.offset) { index, payload in
                                CaptureAttachmentTile(
                                    label: payloadLabel(payload),
                                    systemImage: payloadIcon(payload),
                                    isAudio: false
                                ) {
                                    Task { await viewModel.removePayload(at: index) }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(thumbRailEdge, thumbRailClearance)
            .padding(.vertical, Geist.Spacing.two)
            .background(Geist.bg)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Capture attachments")
        }
    }

    private static func isAudioPayload(_ payload: CapturePayload) -> Bool {
        switch payload {
        case .audio, .retainedAudio: return true
        default: return false
        }
    }

    private static func isVisualPayload(_ payload: CapturePayload) -> Bool {
        switch payload {
        case .image, .sketch: return true
        default: return false
        }
    }

    private func audioHasTranscript(_ payload: CapturePayload) -> Bool {
        if case .audio(_, let transcript) = payload {
            return transcript?.isEmpty == false
        }
        return false
    }

    private func stagedAssetURL(for payload: CapturePayload) -> URL? {
        let asset: CaptureAssetReference
        switch payload {
        case .audio(let reference, _), .retainedAudio(let reference, _), .image(let reference, _, _):
            asset = reference
        case .sketch(_, let preview, _, _):
            asset = preview
        default:
            return nil
        }
        return viewModel.sentCaptureUndoSourceDirectoryURL?.appendingPathComponent(asset.relativePath)
    }

    private var captureErrorMessage: String? {
        if isLocalizationScreenshot { return nil }
        return viewModel.errorMessage ?? persistentRecorder.lastError
    }

    private var isLocalizationScreenshot: Bool {
        #if DEBUG
        return RootDestination.localizationScreenshotStory != nil
        #else
        return false
        #endif
    }

    private func dismissCaptureError() {
        if viewModel.errorMessage != nil {
            viewModel.errorMessage = nil
        } else {
            persistentRecorder.lastError = nil
        }
    }

    private func errorBanner(_ message: String) -> CaptureViewSection {
        CaptureViewSection {
            CaptureStatusCard(
                title: nil,
                message: message,
                tint: Geist.recording,
                actionTitle: viewModel.errorMessage != nil && viewModel.failedInboxCount > 0
                    ? String(localized: "Retry queued captures")
                    : nil,
                action: { Task { await viewModel.retryFailedInbox() } },
                dismiss: dismissCaptureError
            )
        }
    }

    private var inboxLocationDecisionTitle: String {
        viewModel.inboxLocationDecision?.promptTitle
            ?? String(localized: "Send Capture Without Location?")
    }

    private var inboxLocationDecisionMessage: String {
        viewModel.inboxLocationDecision?.promptMessage ?? ""
    }

    private var routeLabel: String {
        if let override = viewModel.draft.relativeNotePathOverride {
            return URL(fileURLWithPath: override).deletingPathExtension().lastPathComponent
        }
        if viewModel.selectedRouteIsRemoteOnly {
            return viewModel.selectedRouteRemoteEndpointHost ?? String(localized: "Remote only")
        }
        return viewModel.selectedDestination?.rootName ?? String(localized: "Set up destination")
    }

    /// Every Send is a new Capture delivery, so it needs paid access for any
    /// draft — including a voice transcript recorded before access ended,
    /// which the delivery quota alone would let through. Locked, Send shows
    /// a lock and opens the paywall (`triggerSendRoute`).
    private var captureSubmissionRequiresUnlock: Bool {
        usageTracker.isCaptureAtLimit
    }

    private var captureSubmissionIsBlocked: Bool {
        !viewModel.canChangeCaptureRoute
    }

    private var isKeyboardListeningActive: Bool {
        persistentRecorder.isListening
            && AppConstants.sharedDefaults?.bool(forKey: AppConstants.autoListenEnabledKey) == true
    }

    private var insertionFormatter: CaptureInsertionFormatter {
        CaptureInsertionFormatter(calendar: calendar, locale: locale, timeZone: timeZone)
    }

    private func handleToolbarCommand(_ command: CaptureEditorToolbarCommand) {
        switch command {
        case .undo:
            composerController.undo()
        case .bold:
            applyComposerCommand(.toggleBold)
        case .italic:
            applyComposerCommand(.toggleItalic)
        case .hashtag:
            applyComposerCommand(.insertHashtag)
        case .heading(let level):
            applyComposerCommand(.heading(level: level))
        case .markdownLink:
            applyComposerCommand(.markdownLink())
        case .checklist:
            applyComposerCommand(.taskCheckbox)
        case .bulletList:
            applyComposerCommand(.bullet)
        case .paste:
            if let value = UIPasteboard.general.string {
                applyComposerCommand(.replaceSelection(with: value))
            }
        case .internalLink:
            dismissComposer()
            showsInternalLinks = true
        case .timestamp:
            applyComposerCommand(.replaceSelection(with: Self.timestampInsertion(
                formatter: insertionFormatter,
                preferences: captureToolbarPreferences
            )))
        case .date:
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = "yyyy-MM-dd"
            applyComposerCommand(.replaceSelection(with: formatter.string(from: Date())))
        case .lowercase:
            applyComposerCommand(.lowercase)
        case .uppercase:
            applyComposerCommand(.uppercase)
        case .sentenceCase:
            applyComposerCommand(.sentenceCase)
        case .capitalizeWords:
            applyComposerCommand(.capitalizeWords)
        case .slugify:
            applyComposerCommand(.slugify)
        }
    }

    /// Injectable seam for the real composer timestamp command. Tests provide a
    /// fixed instant while production keeps the caller's calendar/locale/zone.
    static func timestampInsertion(
        at date: Date = Date(),
        formatter: CaptureInsertionFormatter,
        preferences: CaptureToolbarPreferences
    ) -> String {
        formatter.currentTimestamp(at: date, format: preferences.timestampFormat)
    }

    private func applyComposerCommand(_ command: CaptureComposerCommand) {
        let result = CaptureComposerTextEditor().applying(
            command,
            to: composerController.text,
            selection: composerController.selection
        )
        composerController.replaceAll(with: result.text, selection: result.selection.nsRange)
        focusComposer()
    }

    private func handleRequestedInputChange(_ input: CaptureRequestedInput?) {
        guard let input, viewModel.requireCaptureRouteAvailable() else { return }
        presentRequestedInput(input)
        viewModel.requestedInput = nil
    }

    private func presentFileImporter() {
        dismissComposer()
        showsFileImporter = true
    }

    private func handleScenePhaseChange(_ phase: ScenePhase) {
        // A draft launch waiting for the composer must not outlive the visit.
        if phase == .background { widgetRecordLaunches.cancel() }
        // A success moment belongs to the visit; leaving the app ends it.
        if phase != .active { cancelReviewPrompt() }
        if phase == .active {
            reloadFlows()
            // Returning from Settings may have changed folder access.
            refreshVaultReachability()
            Task { await viewModel.renewStaleFolderAccess() }
            Task { await refreshPendingCaptureCount() }
            Task { await viewModel.liveNoteSceneDidBecomeActive() }
        }
        // Permission prompts make the scene temporarily inactive. Keep explicit
        // one-shot requests alive until the app actually backgrounds.
        guard phase == .background else { return }
        microphonePermissionTask?.cancel()
        locationRequestTask?.cancel()
        var backgroundTask = UIBackgroundTaskIdentifier.invalid
        let endBackgroundTask = {
            guard backgroundTask != .invalid else { return }
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
        // A first save can outlast the time iOS allows (AI, slow iCloud).
        // Without ending the task then, iOS kills the app; suspended, the
        // save finishes when the app is opened again.
        backgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "Save Capture draft",
            expirationHandler: endBackgroundTask
        )
        Task {
            defer { endBackgroundTask() }
            await viewModel.saveDraftNow()
            await viewModel.liveNoteSceneDidEnterBackground()
        }
    }

    private func handleCaptureDisappear() {
        cancelReviewPrompt()
        microphonePermissionTask?.cancel()
        widgetRecordLaunches.cancel()
        locationRequestTask?.cancel()
        initialComposerFocusIsPending = false
        sentToastPresentationID = nil
        showsSentToast = false
        discardSentUndoSnapshot()
        dismissComposer()
    }

    private func insertCurrentLocation() {
        guard locationRequestTask == nil else { return }
        isFindingLocation = true
        locationRequestTask = Task { @MainActor in
            defer {
                isFindingLocation = false
                locationRequestTask = nil
            }
            do {
                let location = try await locationService.requestCurrentLocation()
                try Task.checkCancellation()
                let markdown = try insertionFormatter.googleMapsLink(
                    latitude: location.latitude,
                    longitude: location.longitude,
                    label: location.label
                )
                applyComposerCommand(.replaceSelection(with: markdown))
            } catch is CancellationError {
                // Leaving Capture cancels the explicit one-shot request.
            } catch {
                viewModel.errorMessage = error.localizedDescription
            }
        }
    }

    private func isAttachActionAvailable(_ action: CaptureAttachAction) -> Bool {
        switch action {
        case .camera:
            return UIImagePickerController.isSourceTypeAvailable(.camera)
        case .scan:
            return VNDocumentCameraViewController.isSupported
        case .journal:
            return canExtractJournalText && UIImagePickerController.isSourceTypeAvailable(.camera)
        case .journalPhotos:
            return canExtractJournalText
        case .location:
            return !isFindingLocation
        case .sketch, .file, .link, .screenshot, .photos:
            return true
        }
    }

    /// Runs the tool picked in the Attach sheet once that sheet is gone, so the
    /// follow-up picker, camera or alert can present cleanly.
    private func runPendingAttachAction() {
        guard let action = pendingAttachAction else { return }
        pendingAttachAction = nil
        switch action {
        case .camera: showsCamera = true
        case .scan: showsScanner = VNDocumentCameraViewController.isSupported
        case .journal:
            showsJournalPageCapture = UIImagePickerController.isSourceTypeAvailable(.camera)
        case .journalPhotos: showsOCRPhotoPicker = true
        case .sketch: showsSketch = true
        case .file: presentFileImporter()
        case .link: showsLinkPrompt = true
        case .location: insertCurrentLocation()
        case .screenshot: showsScreenshotPicker = true
        case .photos: showsPhotoPicker = true
        }
    }

    private func toggleKeyboard() {
        if composerIsFocused {
            dismissComposer()
        } else {
            focusComposer()
        }
    }

    private func dismissComposer() {
        composerIsFocused = false
        composerController.dismissKeyboard()
    }

    /// Keeps the caret just after spoken words as they stream in at the
    /// cursor. While typing it follows only when the caret sat where the
    /// words land, so speech and typing interleave in order without
    /// stealing a cursor the writer placed elsewhere.
    private func followRecordedTranscriptCaret(from previous: Int?, to caret: Int?) {
        guard let caret else { return }
        if composerIsFocused {
            guard composerSelection.length == 0,
                  composerSelection.location == previous else { return }
        }
        composerSelection = NSRange(location: caret, length: 0)
    }

    /// The UTF-16 offset a new recording's words go to: the composer cursor,
    /// or the end when the cursor was never placed in an existing draft.
    private var recordingInsertionOffset: Int? {
        let end = composerSelection.location + composerSelection.length
        if end == 0, !composerIsFocused, !viewModel.draft.text.isEmpty { return nil }
        return end
    }

    private func loadInspirationQuote() async {
        guard !hasLoadedInspirationQuote else { return }
        let quote = await InspirationQuoteService.shared.nextQuote()
        guard !Task.isCancelled else { return }
        inspirationQuote = quote
        hasLoadedInspirationQuote = true
    }

    private func focusComposer() {
        composerIsFocused = true
    }

    /// Quick Capture / Lock Screen launch (#201): close the composer's
    /// navigation and read-only sheets (Activity, files, pickers, help,
    /// paywall). Sheets holding work that isn't saved yet stay open: sketch,
    /// journal page, camera and scanners, the link prompt, due date, quick
    /// actions and the route picker (it can hold a destination edit), and the
    /// send confirmation. Recording details and the microphone alert belong to
    /// the launch itself.
    private func dismissPresentationsForFreshCapture() {
        showsPhotoPicker = false
        showsScreenshotPicker = false
        showsOCRPhotoPicker = false
        showsFileImporter = false
        showsAudioImporter = false
        showsCaptureHistory = false
        showsVaultFiles = false
        showsWatchRecordingQueue = false
        showsInternalLinks = false
        showsPaywall = false
        showsRecordingControlHelp = false
        showsFirstNoteFolderPicker = false
        showsVaultRegrantPicker = false
        firstNoteDocument = nil
        pendingAttachAction = nil
        showsAttachSheet = false
    }

    private var isPresentingCaptureModal: Bool {
        showsPhotoPicker
            || showsScreenshotPicker
            || showsOCRPhotoPicker
            || showsCamera
            || showsFileImporter
            || showsScanner
            || showsJournalPageCapture
            || showsSketch
            || showsLinkPrompt
            || showsCaptureHistory
            || showsRoutePicker
            || showsFirstNoteFolderPicker
            || firstNoteDocument != nil
            || showsMicrophoneSettings
            || showsDueDate
            || showsQuickActionsEditor
            || showsInternalLinks
            || showsPaywall
            || showsAudioImporter
            || showsVoiceCaptureDetails
            || showsWatchRecordingQueue
            || viewModel.pendingPresetSwitch != nil
    }

    private func fulfillInitialComposerFocusIfReady() async {
        guard initialComposerFocusIsPending,
              hasCompletedInitialLoad,
              !defersCaptureInputFocusForReleaseNotes else { return }

        guard !isPresentingCaptureModal else {
            initialComposerFocusIsPending = false
            return
        }

        try? await Task.sleep(for: .milliseconds(180))
        guard !Task.isCancelled,
              initialComposerFocusIsPending,
              hasCompletedInitialLoad,
              !defersCaptureInputFocusForReleaseNotes else { return }

        guard !isPresentingCaptureModal else {
            initialComposerFocusIsPending = false
            return
        }

        initialComposerFocusIsPending = false
        focusComposer()
    }

    private func loadAndPresentRequestedInput() async {
        // Navigation restarts this task when Capture reappears. Auto-focusing on
        // every restart races the pop transition and can put the keyboard over
        // controls before SwiftUI has restored the keyboard safe area.
        let shouldAutoFocus = !hasPerformedInitialLoad
        hasPerformedInitialLoad = true
        if shouldAutoFocus {
            initialComposerFocusIsPending = true
        }

        await viewModel.load()
        guard !Task.isCancelled else { return }
        if viewModel.historyRecords.contains(where: { $0.outcome == .delivered }) {
            hasSavedFirstNote = true
        }
        setupChoseFolder = VoxVaultStore.stored() != nil
        if !hasSavedFirstNote, !setupChoseFolder { initialComposerFocusIsPending = false }
        reloadFlows()
        handleRequestedInputChange(viewModel.requestedInput)
        if shouldAutoFocus {
            hasCompletedInitialLoad = true
        }
    }

    private func presentRequestedInput(_ input: CaptureRequestedInput) {
        guard viewModel.requireCaptureRouteAvailable() else { return }
        initialComposerFocusIsPending = false
        dismissComposer()
        switch input {
        case .photos: showsPhotoPicker = true
        case .screenshots: showsScreenshotPicker = true
        case .camera: showsCamera = true
        case .files: presentFileImporter()
        case .scan: showsScanner = VNDocumentCameraViewController.isSupported
        case .sketch: showsSketch = true
        case .link: showsLinkPrompt = true
        case .voice:
            // External voice requests (Shortcuts "Record a Capture", deep
            // links) honor the persisted result mode instead of forcing the
            // draft flow, matching the in-app behavior the user configured.
            recordingMode = Self.externallyRequestedVoiceRecordingMode()
            startInlineRecording()
        }
    }

    private func presentSentToast(
        for receipt: CaptureReceipt? = nil,
        replacingWith suppliedSnapshot: SentCaptureUndoSnapshot? = nil
    ) async {
        if let suppliedSnapshot {
            replaceSentUndoSnapshot(with: suppliedSnapshot)
        } else if let receipt {
            // Undo is only offered when the receipt belongs to the composer
            // send that created the snapshot. Inbox receipts key different
            // request IDs and watch deliveries have no local snapshot.
            if sentUndoSnapshot?.requestID != receipt.requestID {
                discardSentUndoSnapshot()
            }
        } else {
            discardSentUndoSnapshot()
        }

        // Live Notes: the first save isn't a "send"; the Saved pill says it.
        if viewModel.liveNotesEnabled {
            discardSentUndoSnapshot()
            return
        }
        let presentationID = UUID()
        sentToastPresentationID = presentationID
        withAnimation(.easeOut(duration: 0.18)) { showsSentToast = true }
        let undoAvailable = sentUndoSnapshot?.offersUndo == true
        UIAccessibility.post(
            notification: .announcement,
            argument: undoAvailable
                ? String(localized: "Capture sent. Undo available for five seconds.")
                : String(localized: "Capture sent")
        )
        try? await Task.sleep(for: SentCaptureUndo.toastWindow)
        guard sentToastPresentationID == presentationID else { return }
        sentToastPresentationID = nil
        withAnimation(.easeIn(duration: 0.18)) { showsSentToast = false }
        discardSentUndoSnapshot()
        focusComposer()
    }

    private func replaceSentUndoSnapshot(with snapshot: SentCaptureUndoSnapshot) {
        guard sentUndoSnapshot?.id != snapshot.id else { return }
        sentUndoSnapshot?.discardCachedAudio()
        sentUndoSnapshot = snapshot
    }

    private func discardSentUndoSnapshot(matching snapshotID: UUID? = nil) {
        guard snapshotID == nil || sentUndoSnapshot?.id == snapshotID else { return }
        sentUndoSnapshot?.discardCachedAudio()
        sentUndoSnapshot = nil
    }

    /// Sends the composer Capture. When the opt-in preference is enabled, a
    /// preset send is confirmed before dispatch; draft content in the
    /// composer is otherwise never confirmed.
    private func sendComposerCapture() {
        guard viewModel.requireCaptureRouteAvailable() else { return }
        guard confirmsPresetSend else {
            submitComposerCapture()
            return
        }
        showsPresetSendConfirmation = true
    }

    private func submitComposerCapture() {
        guard viewModel.requireCaptureRouteAvailable() else { return }
        // Snapshot before submit(): successful delivery moves staged audio and
        // replaces the live draft, so this is the only safe preservation point.
        let snapshot = SentCaptureUndo.snapshot(
            draft: viewModel.draft,
            presetDisplayName: selectedFlow.accessibilityName,
            stagingDirectoryURL: viewModel.sentCaptureUndoSourceDirectoryURL,
            audioCacheRootURL: viewModel.sentCaptureUndoCacheRootURL
        )
        replaceSentUndoSnapshot(with: snapshot)
        Task {
            await viewModel.submit()
            if viewModel.lastHeldForVaultRequestID == snapshot.requestID {
                // Held in the inbox for an unreachable vault: update
                // "N captures waiting" right away.
                await refreshPendingCaptureCount()
                UIAccessibility.post(
                    notification: .announcement,
                    argument: String(localized: "Saved on this iPhone. It delivers when vault access is back.")
                )
            }
            if viewModel.lastReceipt?.requestID != snapshot.requestID,
               viewModel.locationDecision == nil {
                discardSentUndoSnapshot(matching: snapshot.id)
            }
            // A classic Send the user saw delivered. A Live Notes first save
            // keeps the note open for editing, so it is not a moment to ask.
            if viewModel.lastSentReceipt?.requestID == snapshot.requestID,
               viewModel.liveNote == nil {
                offerReviewPromptAfterSuccess()
            }
        }
    }

    /// Runs a user-initiated send and, if it delivered, may follow it with
    /// the App Store review prompt.
    private func sendOfferingReviewPrompt(_ send: @escaping @MainActor () async -> Void) {
        Task {
            let previousReceipt = viewModel.lastSentReceipt
            await send()
            if let receipt = viewModel.lastSentReceipt, receipt != previousReceipt,
               viewModel.liveNote == nil {
                offerReviewPromptAfterSuccess()
            }
        }
    }

    // MARK: - App Store review prompt

    /// Follows an in-app success the user saw (a Send, a finished note, a
    /// delivered voice note) with the system review prompt when the policy
    /// allows. Waits for the success toast to go; skips the moment if
    /// anything else is on screen. Never queued for a later launch.
    private func offerReviewPromptAfterSuccess() {
        reviewPromptTask?.cancel()
        reviewPromptTask = Task { @MainActor in
            await ReviewPromptManager.shared.offerAfterVisibleSuccess(
                isShowingSuccessFeedback: {
                    showsSentToast || fileExportToast != nil || viewModel.lastClosedNote != nil
                },
                hasActiveAccess: {
                    usageTracker.reload()
                    return usageTracker.hasUnlocked
                },
                isPresentationClear: { reviewPromptPresentationIsClear },
                requestReview: { requestReview() }
            )
        }
    }

    private func cancelReviewPrompt() {
        reviewPromptTask?.cancel()
        reviewPromptTask = nil
    }

    /// No sheet, alert, paywall, release notes, first-note celebration,
    /// recording or half-written next capture.
    private var reviewPromptPresentationIsClear: Bool {
        scenePhase == .active
            && ReviewPromptPresentation.keyWindowIsUncovered
            && !defersCaptureInputFocusForReleaseNotes
            && firstNoteReceipt == nil
            && firstNoteDocument == nil
            && !showsFirstNoteFolderPicker
            && !showsPaywall
            && viewModel.locationDecision == nil
            && viewModel.inboxLocationDecision == nil
            && !viewModel.isSubmitting
            && !viewModel.draft.hasCaptureContent
            && !persistentRecorder.isSegmentActive
            && !persistentRecorder.isAppRecordingSegmentActive
            && !persistentRecorder.isTranscribing
    }

    /// Restores the just-sent Capture into the composer as an editable draft.
    /// The note already written to the user's vault is intentionally kept.
    private func restoreSentCaptureAsDraft() {
        guard let snapshot = sentUndoSnapshot else { return }
        sentUndoSnapshot = nil
        sentToastPresentationID = nil
        withAnimation(.easeIn(duration: 0.18)) { showsSentToast = false }
        let sentVia = viewModel.historyRecords
            .first { $0.requestID == snapshot.requestID && $0.outcome == .delivered }?
            .destinationName
            ?? snapshot.presetDisplayName
        Task {
            let didRestore = await SentCaptureUndo.apply(snapshot, to: viewModel)
            focusComposer()
            guard didRestore else { return }
            UIAccessibility.post(
                notification: .announcement,
                argument: String(
                    localized: "Capture restored to this draft. The sent note remains in \(sentVia)."
                )
            )
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem], prefix: String) async {
        guard viewModel.requireCaptureRouteAvailable() else { selectedPhotos = []; return }
        isProcessingMedia = true
        defer {
            selectedPhotos = []
            isProcessingMedia = false
            focusComposer()
        }
        let firstNewPayloadIndex = viewModel.draft.additionalPayloads.count
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                let type = item.supportedContentTypes.first ?? .jpeg
                let ext = type.preferredFilenameExtension ?? "jpg"
                await viewModel.stageImage(
                    data: data,
                    filename: "\(prefix)-\(UUID().uuidString.lowercased()).\(ext)",
                    contentTypeIdentifier: type.identifier,
                    describeImmediately: false
                )
            } catch {
                viewModel.errorMessage = error.localizedDescription
            }
        }
        await viewModel.describeStagedImagesIfNeeded(from: firstNewPayloadIndex)
    }

    private func importOCRPhotos(_ items: [PhotosPickerItem]) async {
        guard viewModel.requireCaptureRouteAvailable(), requireIdleVoiceCaptureForOCR() else {
            selectedOCRPhotos = []
            focusComposer()
            return
        }
        isProcessingMedia = true
        isExtractingText = true
        UIAccessibility.post(
            notification: .announcement,
            argument: String(localized: "Extracting text on this device")
        )
        defer {
            selectedOCRPhotos = []
            isExtractingText = false
            isProcessingMedia = false
            focusComposer()
        }

        do {
            var pages: [Data] = []
            pages.reserveCapacity(items.count)
            for (index, item) in items.enumerated() {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw JournalImageOCRProcessorError.unreadableImage(page: index + 1)
                }
                pages.append(data)
            }
            try await extractJournalText(from: pages)
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func importScreenshots(_ items: [PhotosPickerItem]) async {
        guard viewModel.requireCaptureRouteAvailable() else { selectedScreenshots = []; return }
        isProcessingMedia = true
        defer {
            selectedScreenshots = []
            isProcessingMedia = false
            focusComposer()
        }
        let firstNewPayloadIndex = viewModel.draft.additionalPayloads.count
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                let type = item.supportedContentTypes.first ?? .png
                let ext = type.preferredFilenameExtension ?? "png"
                await viewModel.stageImage(
                    data: data,
                    filename: "screenshot-\(UUID().uuidString.lowercased()).\(ext)",
                    contentTypeIdentifier: type.identifier,
                    altText: String(localized: "Screenshot"), altTextOrigin: .placeholder,
                    describeImmediately: false
                )
            } catch {
                viewModel.errorMessage = error.localizedDescription
            }
        }
        await viewModel.describeStagedImagesIfNeeded(from: firstNewPayloadIndex)
    }

    private func importFiles(_ urls: [URL]) {
        Task {
            guard viewModel.requireCaptureRouteAvailable() else { return }
            isProcessingMedia = true
            defer {
                isProcessingMedia = false
                focusComposer()
            }
            do {
                var budget = CaptureInputBudget()
                try budget.reserveSharedItems(urls.count)
                let firstNewPayloadIndex = viewModel.draft.additionalPayloads.count
                for url in urls {
                    let values = try url.resourceValues(forKeys: [.contentTypeKey])
                    let type = values.contentType ?? .data
                    await viewModel.stageFile(
                        at: url,
                        filename: url.lastPathComponent,
                        contentTypeIdentifier: type.identifier,
                        embedAsImage: type.conforms(to: .image),
                        embedAsAudio: type.conforms(to: .audio),
                        describeImageImmediately: false
                    )
                }
                await viewModel.describeStagedImagesIfNeeded(from: firstNewPayloadIndex)
            } catch {
                viewModel.errorMessage = error.localizedDescription
            }
        }
    }

    private func processScan(_ pages: [Data]) async {
        guard viewModel.requireCaptureRouteAvailable() else { return }
        isProcessingMedia = true
        defer { isProcessingMedia = false }
        do {
            let scan = try await DocumentScanProcessor.process(
                pageImages: pages,
                options: DocumentScanOptions.load()
            )
            await viewModel.stageScan(
                pageImages: scan.pageImages,
                pdfData: scan.pdfData,
                extractedText: scan.extractedText
            )
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func processOCRScan(_ pages: [Data]) async {
        guard viewModel.requireCaptureRouteAvailable(), requireIdleVoiceCaptureForOCR() else {
            focusComposer()
            return
        }
        isProcessingMedia = true
        isExtractingText = true
        UIAccessibility.post(
            notification: .announcement,
            argument: String(localized: "Extracting text on this device")
        )
        defer {
            isExtractingText = false
            isProcessingMedia = false
            focusComposer()
        }

        do {
            try await extractJournalText(from: pages)
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func extractJournalText(from pages: [Data]) async throws {
        let markdown = try await JournalImageOCRProcessor.process(pageImages: pages)
        // Watch delivery can begin while a picker or Vision request is active.
        // Never merge two asynchronous transcript sources into the same draft.
        guard requireIdleVoiceCaptureForOCR() else { return }
        guard await viewModel.appendRecognizedText(markdown) else { return }
        UIAccessibility.post(
            notification: .announcement,
            argument: String(localized: "Extracted text added to Capture")
        )
    }

    // MARK: - Capture states, activity and recording actions

    /// A foldable's closed cover screen (DuoCoverCapture), as opposed to the
    /// phone layout (Main).
    private var isCoverScreen: Bool {
        layout == .compact
            && AdaptiveLayout.isCoverScreen(horizontalSizeClass: horizontalSizeClass, hinge: hingeState)
    }

    private var routePillsRow: CaptureViewSection {
        CaptureViewSection {
            CaptureRoutePillsRow(
                profiles: enabledFlows.map(\.captureProfile),
                selectedID: viewModel.draft.voxID ?? selectedFlow.id,
                isEnabled: viewModel.canSelectCapturePreset,
                pillHeight: isCoverScreen ? 44 : 40,
                showsOnlySelected: routeRailReplacesHeaderPills,
                select: { id in
                    guard let flow = flows.first(where: { $0.id == id }) else { return }
                    selectFlow(flow)
                }
            )
        }
    }

    /// Captures still on the way to the vault: queued inbox requests (pending,
    /// processing or failed) plus recordings still transcribing or saving in
    /// the background, several at once since #207.
    private var activityPendingCount: Int {
        pendingCaptureCount + max(
            persistentRecorder.recordingQueue.inFlightCount,
            persistentRecorder.isAppRecordingTranscribing ? 1 : 0
        )
    }

    private var activityAccessibilityLabel: String {
        if viewModel.failedInboxCount > 0 {
            return String(localized: "Activity, \(activityPendingCount) pending, \(viewModel.failedInboxCount) need attention")
        }
        if activityPendingCount > 0 {
            return String(localized: "Activity, \(activityPendingCount) pending")
        }
        return String(localized: "Activity")
    }

    private func refreshPendingCaptureCount() async {
        guard let root = AppConstants.captureDirectoryURL else { return }
        let inbox = CaptureInbox(rootDirectoryURL: root)
        var count = 0
        for state in [CaptureInboxState.pending, .processing, .failed] {
            count += (try? await inbox.requestIDs(in: state).count) ?? 0
        }
        if pendingCaptureCount != count { pendingCaptureCount = count }
    }

    private func refreshPendingCaptureCountWhileVisible() async {
        while !Task.isCancelled {
            await refreshPendingCaptureCount()
            try? await Task.sleep(for: .seconds(8))
        }
    }

    private func refreshVaultReachability() {
        guard let destination = viewModel.selectedDestination else {
            vaultIsReachable = true
            return
        }
        let reachable = CaptureVaultReachability.isReachable(destination)
        if vaultIsReachable != reachable {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { vaultIsReachable = reachable }
        }
    }

    private func regrantVaultAccess(folderURL: URL) {
        guard let destination = viewModel.selectedDestination else { return }
        Task {
            do {
                try await CaptureVaultReachability.regrant(destination: destination, folderURL: folderURL)
                await viewModel.refreshLibrary()
                refreshVaultReachability()
                await viewModel.liveNoteSceneDidBecomeActive()
                if vaultIsReachable {
                    await viewModel.retryFailedInbox()
                    await viewModel.processPendingInbox()
                    await refreshPendingCaptureCount()
                    UIAccessibility.post(
                        notification: .announcement,
                        argument: String(localized: "Vault access restored. Waiting captures are delivering.")
                    )
                }
            } catch {
                viewModel.errorMessage = error.localizedDescription
            }
        }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// Switches what Stop does for the recording in progress and keeps it as
    /// the default for the next recording, like the details-bar picker.
    private func switchActiveRecordingMode(to mode: CaptureRecordingMode) {
        guard mode != recordingMode else { return }
        recordingMode = mode
        persistedRecordingResultMode = mode.rawValue
        persistentRecorder.setActiveSegmentCompletionMode(selectedRecordingCompletionMode)
    }

    private func discardActiveRecording() {
        persistentRecorder.cancelSegment()
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Recording discarded"))
    }

    /// Discards the current take (audio and live words) and records a fresh
    /// one into the same spot, with the same route and Stop action.
    private func restartActiveRecording() {
        guard persistentRecorder.isAppRecordingSegmentActive else { return }
        viewModel.restartLiveRecordedTranscript()
        persistentRecorder.restartInAppSegment()
        UIAccessibility.post(notification: .announcement, argument: String(localized: "Recording restarted"))
    }

    /// Inserts a `⏱ 01:59` marker line for the current recording offset.
    private func markRecordingMoment() {
        let stamp = formatRecordingDuration(persistentRecorder.segmentDuration, padded: true)
        viewModel.insertRecordingActionLine("⏱ \(stamp) ")
    }

    private func snapWhiteboardDuringRecording() {
        if VNDocumentCameraViewController.isSupported {
            showsWhiteboardScanner = true
        } else if UIImagePickerController.isSourceTypeAvailable(.camera) {
            showsWhiteboardCamera = true
        }
    }

    /// Recording keeps running while the whiteboard is captured; the photo is
    /// staged beside the note with a moment marker for when it was taken.
    private func stageWhiteboardImages(_ pages: [Data]) async {
        guard !pages.isEmpty else { return }
        if persistentRecorder.isAppRecordingSegmentActive {
            let stamp = formatRecordingDuration(persistentRecorder.segmentDuration, padded: true)
            viewModel.insertRecordingActionLine("⏱ \(stamp) Whiteboard")
        }
        for (index, data) in pages.enumerated() {
            await viewModel.stageImage(
                data: data,
                filename: "whiteboard-\(captureTimestamp())\(pages.count > 1 ? "-\(index + 1)" : "").jpg",
                contentTypeIdentifier: UTType.jpeg.identifier,
                altText: String(localized: "Whiteboard"),
                altTextOrigin: .placeholder,
                describeImmediately: false
            )
        }
    }

    /// Stages the photos picked in the Attach sheet's recent strip, in pick
    /// order, then describes them together.
    private func attachRecentPhotos(_ assets: [PHAsset]) async {
        guard !assets.isEmpty, viewModel.requireCaptureRouteAvailable() else { return }
        isProcessingMedia = true
        defer {
            isProcessingMedia = false
            focusComposer()
        }
        let firstNewPayloadIndex = viewModel.draft.additionalPayloads.count
        var failedCount = 0
        for asset in assets {
            guard let (data, identifier) = await CaptureRecentPhotosModel.imageData(for: asset) else {
                failedCount += 1
                continue
            }
            await stagePhoto(data: data, typeIdentifier: identifier)
        }
        if failedCount > 0 {
            viewModel.errorMessage = assets.count == 1
                ? String(localized: "That photo could not be loaded.")
                : failedCount == 1
                    ? String(localized: "One photo could not be loaded.")
                    : String(localized: "\(failedCount) photos could not be loaded.")
        }
        await viewModel.describeStagedImagesIfNeeded(from: firstNewPayloadIndex)
    }

    /// The Attach sheet's clipboard card: a copied link joins the draft like
    /// the Link prompt; a copied image is staged like a photo.
    private func attachPastedItems(_ providers: [NSItemProvider]) async {
        guard viewModel.requireCaptureRouteAvailable() else { return }
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self), let url = await Self.loadURL(from: provider) {
                await viewModel.addURL(url)
                return
            }
            // A link copied as plain text (many apps copy it this way).
            if provider.canLoadObject(ofClass: String.self),
               let text = await Self.loadString(from: provider),
               let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
               let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                await viewModel.addURL(url)
                return
            }
            if let imageType = provider.registeredContentTypes.first(where: { $0.conforms(to: .image) }),
               let data = await Self.loadData(from: provider, type: imageType) {
                isProcessingMedia = true
                defer {
                    isProcessingMedia = false
                    focusComposer()
                }
                let firstNewPayloadIndex = viewModel.draft.additionalPayloads.count
                await stagePhoto(data: data, typeIdentifier: imageType.identifier)
                await viewModel.describeStagedImagesIfNeeded(from: firstNewPayloadIndex)
                return
            }
        }
        viewModel.errorMessage = String(localized: "Nothing on the clipboard could be added.")
    }

    private func stagePhoto(data: Data, typeIdentifier: String) async {
        let type = UTType(typeIdentifier) ?? .jpeg
        await viewModel.stageImage(
            data: data,
            filename: "photo-\(UUID().uuidString.lowercased()).\(type.preferredFilenameExtension ?? "jpg")",
            contentTypeIdentifier: type.identifier,
            describeImmediately: false
        )
    }

    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                continuation.resume(returning: url)
            }
        }
    }

    private static func loadString(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: String.self) { text, _ in
                continuation.resume(returning: text)
            }
        }
    }

    private static func loadData(from provider: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: type) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    // MARK: - Inline recording

    private var enabledFlows: [CapturePreset] {
        let enabled = flows.filter(\.isEnabled)
        return enabled.isEmpty ? CapturePresetStore.defaultFlows : enabled
    }

    private var selectedFlow: CapturePreset {
        enabledFlows.first(where: { $0.id == selectedFlowId }) ?? enabledFlows[0]
    }

    /// Whether a draft recording keeps its audio: the preset's "Save audio"
    /// setting unless the Audio switch was flipped for this preset.
    private var attachRecordingAudio: Bool {
        Self.draftRecordingAttachesAudio(
            presetAudioSaveMode: selectedFlow.audioSaveMode,
            presetTranscribes: selectedFlow.transcriptionEnabled,
            override: attachRecordingAudioOverride
        )
    }

    private var attachRecordingAudioSelection: Binding<Bool> {
        Binding(
            get: { attachRecordingAudio },
            set: { attachRecordingAudioOverride = $0 }
        )
    }

    /// Draft ("Add to Draft") recordings used to drop audio unless the Audio
    /// switch was turned on by hand each time, ignoring a preset set to save
    /// and embed it. The preset now decides; the switch only overrides.
    /// A route with "Transcribe Recordings" off keeps the audio, since an
    /// audio-only take is the only thing it can produce.
    static nonisolated func draftRecordingAttachesAudio(
        presetAudioSaveMode: CapturePresetAudioSaveMode,
        presetTranscribes: Bool = true,
        override: Bool?
    ) -> Bool {
        presetAudioSaveMode.draftRecordingAttachesAudio(presetTranscribes: presetTranscribes, override: override)
    }

    private var selectedRecordingCompletionMode: RecordingCompletionMode {
        Self.completionMode(
            for: recordingMode,
            attachAudio: attachRecordingAudio,
            flowID: selectedFlow.id
        )
    }

    /// Segmented-picker binding that keeps `recordingMode` and the persisted
    /// default (`capture.voice.defaultResult.v1`) in lockstep, so a change
    /// made in the details bar survives relaunches.
    private var recordingModeSelection: Binding<CaptureRecordingMode> {
        Binding(
            get: { recordingMode },
            set: { mode in
                guard viewModel.requireCaptureRouteAvailable() else { return }
                recordingMode = mode
                persistedRecordingResultMode = mode.rawValue
            }
        )
    }

    /// Maps the selected recording result mode onto the pipeline completion
    /// mode. Internal (and static) so unit tests can verify that the persisted
    /// default flows through to the actual capture behavior.
    static nonisolated func completionMode(
        for mode: CaptureRecordingMode,
        attachAudio: Bool,
        flowID: String
    ) -> RecordingCompletionMode {
        switch mode {
        case .draft:
            return .captureDraft(attachAudio: attachAudio)
        case .preset:
            return .runVox(flowID: flowID)
        }
    }

    /// Resolves the recording result mode for an externally triggered voice
    /// capture (Shortcuts intent, deep link): the persisted preference —
    /// defaulting to `.draft` ("Add to Draft") when unset — rather than a
    /// forced draft flow.
    static nonisolated func externallyRequestedVoiceRecordingMode(
        defaults: UserDefaults = .standard
    ) -> CaptureRecordingMode {
        CaptureRecordingMode(
            persistedRawValue: defaults.string(
                forKey: CapturePreferenceKeys.defaultRecordingResultMode
            )
        )
    }

    private var recordingDetailsTitle: String {
        if persistentRecorder.isAppRecordingSegmentActive {
            return persistentRecorder.isSegmentPaused
                ? String(localized: "Paused \(formatRecordingDuration(persistentRecorder.segmentDuration))")
                : String(localized: "Recording \(formatRecordingDuration(persistentRecorder.segmentDuration))")
        }
        if persistentRecorder.isAppRecordingTranscribing {
            if let percent = persistentRecorder.transcriptionProgress?.formattedWholePercentCompleted {
                return String(localized: "Transcribing \(percent)")
            }
            return String(localized: "Transcribing")
        }
        if persistentRecorder.isListening { return String(localized: "Keyboard Listening On") }
        return String(localized: "Voice Capture")
    }

    private var recordingDetailsSubtitle: String {
        if persistentRecorder.isAppRecordingSegmentActive {
            return persistentRecorder.isSegmentPaused
                ? String(localized: "Paused audio is excluded — resume to keep recording this note")
                : String(localized: "Composer remains available while you record")
        }
        if persistentRecorder.isTranscribing,
           let origin = persistentRecorder.appRecordingOriginDisplay {
            return origin.transcribingSubtitle
        }
        if persistentRecorder.isAppRecordingTranscribing {
            // Missing origin is not permission to label another draft's preset.
            return String(localized: "Transcribing")
        }
        if persistentRecorder.isListening {
            return String(localized: "Ready for the Vox.md keyboard in any app")
        }
        return recordingMode == .draft
            ? String(localized: "Transcript will be added to the editor")
            : String(localized: "Record and export with \(selectedPresetActionName)")
    }

    private var recordingDetailsIcon: String {
        if persistentRecorder.isAppRecordingSegmentActive {
            return persistentRecorder.isSegmentPaused ? "pause.circle.fill" : "record.circle.fill"
        }
        if persistentRecorder.isAppRecordingTranscribing { return "waveform.badge.magnifyingglass" }
        if persistentRecorder.isListening { return "headphones.circle.fill" }
        return "waveform.circle"
    }

    private var recordingDetailsColor: Color {
        if persistentRecorder.isAppRecordingSegmentActive {
            return persistentRecorder.isSegmentPaused ? Geist.Palette.blue700 : Geist.error
        }
        if persistentRecorder.isAppRecordingTranscribing || persistentRecorder.isListening {
            return Geist.Palette.blue700
        }
        return Geist.text
    }

    private var recordingStatusTitle: String {
        if persistentRecorder.isAppRecordingSegmentActive {
            return persistentRecorder.isSegmentPaused
                ? String(localized: "Paused, \(formatRecordingDuration(persistentRecorder.segmentDuration)) recorded. Tap to stop, or use Resume to continue.")
                : String(localized: "Stop voice recording, \(formatRecordingDuration(persistentRecorder.segmentDuration))")
        }
        if speakShowsTranscribing {
            if let percent = persistentRecorder.transcriptionProgress?.formattedWholePercentCompleted {
                return String(localized: "Transcribing voice capture, \(percent) complete")
            }
            return String(localized: "Transcribing voice capture")
        }
        if usageTracker.isAtLimit { return String(localized: "Unlock voice capture") }
        return recordingMode == .draft
            ? String(localized: "Start voice capture and add transcript to Capture")
            : String(localized: "Start voice capture and run \(selectedPresetActionName)")
    }

    private func prepareRecordingFeatures() {
        reloadFlows()
        consumePendingKeyboardLaunchIfNeeded()
        consumePendingWidgetRecordIfNeeded()
        watchRecordingPipeline.resume()
    }

    private func reloadPresetsIfDefaultsChanged() {
        let defaults = AppConstants.sharedDefaults
        // Ignore unrelated defaults (including draft autosaves). Compare before
        // calling store APIs so seeding/migrations cannot form an observer loop.
        guard defaults?.data(forKey: CapturePresetProfileStore.profilesKey) != observedPresetData else { return }
        reloadFlows()
    }

    private func reloadFlows() {
        flows = CapturePresetStore.loadFlows()
        observedPresetData = AppConstants.sharedDefaults?.data(forKey: CapturePresetProfileStore.profilesKey)
        viewModel.refreshVoxProfiles()
        let draftVoxID = viewModel.draft.voxID
        selectedFlowId = flows.contains(where: { $0.id == draftVoxID && $0.isEnabled })
            ? (draftVoxID ?? CapturePresetStore.generalId)
            : (viewModel.selectedVoxProfile?.id ?? CapturePresetStore.selectedFlowId())
    }

    @discardableResult
    private func selectFlow(_ flow: CapturePreset) -> Bool {
        guard viewModel.selectVox(flow.id) else { return false }
        selectedFlowId = flow.id
        WatchRecordingController.shared.publishState()
        return true
    }

    private func startInlineRecording() {
        guard microphonePermissionTask == nil else { return }
        // Live Notes: speech always goes into the open note.
        if viewModel.liveNotesEnabled { recordingMode = .draft }
        let routeIsAvailable = viewModel.liveNotesEnabled
            ? viewModel.requireDraftRecordingAvailable()
            : viewModel.requireCaptureRouteAvailable()
        guard routeIsAvailable,
              selectedFlow.id == viewModel.draft.voxID,
              CapturePresetStore.loadFlows().contains(where: { $0.id == selectedFlow.id && $0.isEnabled }) else { return }
        if usageTracker.isAtLimit {
            presentPaywall(context: .recording)
            return
        }
        let permission = AVAudioApplication.shared.recordPermission
        if permission == .undetermined {
            let flowID = selectedFlow.id
            let requestID = viewModel.draft.requestID
            microphonePermissionTask = Task {
                defer { microphonePermissionTask = nil }
                let granted = await AudioRecorder.requestMicrophonePermission()
                guard !Task.isCancelled, scenePhase != .background,
                      selectedFlow.id == flowID, viewModel.draft.requestID == requestID else { return }
                if granted {
                    // Re-enter through all route and paid-access guards after
                    // the system prompt; state may have changed while suspended.
                    microphonePermissionTask = nil
                    startInlineRecording()
                } else {
                    showsMicrophoneSettings = true
                }
            }
            return
        }
        guard permission == .granted else {
            showsMicrophoneSettings = true
            return
        }
        if viewModel.liveNotesEnabled {
            guard viewModel.canStartDraftRecording else { return }
        } else {
            guard !persistentRecorder.ownsCaptureRoute else { return }
        }

        lastStartedRecordingMode = recordingMode
        persistentRecorder.lastTranscriptionResult = nil
        viewModel.beginRecordedTranscriptInsertion(atUTF16Offset: recordingInsertionOffset)
        let started = persistentRecorder.startOneShotInAppSegment(
            flowId: selectedFlow.id,
            completionMode: selectedRecordingCompletionMode,
            draftRequestID: recordingMode == .draft ? viewModel.draft.requestID : nil
        )
        if started {
            let keepsAudio: Bool
            if case .captureDraft(let attachAudio) = selectedRecordingCompletionMode {
                keepsAudio = attachAudio
            } else {
                keepsAudio = false
            }
            viewModel.bindRecordedTranscriptSession(persistentRecorder.appRecordingSessionID, keepsAudio: keepsAudio)
        }
    }

    private func togglePersistentListening() {
        if persistentRecorder.isListening {
            persistentRecorder.stopListening()
            AppConstants.sharedDefaults?.set(false, forKey: AppConstants.autoListenEnabledKey)
            keyboardLaunchPhase = nil
            withAnimation(.easeIn(duration: 0.18)) {
                keyboardReturnGuidance = nil
            }
        } else {
            handleKeyboardLaunch()
        }
    }

    private func handleAudioImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first, viewModel.requireCaptureRouteAvailable(),
                  selectedFlow.id == viewModel.draft.voxID,
                  CapturePresetStore.loadFlows().contains(where: { $0.id == selectedFlow.id && $0.isEnabled }) else { return }
            if usageTracker.isAtLimit {
                presentPaywall(context: .recording)
                return
            }
            lastStartedRecordingMode = recordingMode
            persistentRecorder.lastTranscriptionResult = nil
            _ = persistentRecorder.importAudioFile(
                from: url,
                flowId: selectedFlow.id,
                completionMode: selectedRecordingCompletionMode,
                draftRequestID: recordingMode == .draft ? viewModel.draft.requestID : nil
            )
        case .failure(let error):
            persistentRecorder.lastError = error.localizedDescription
        }
    }

    private func presentPaywall(context: PaywallContext) {
        paywallContext = context
        showsPaywall = true
    }

    /// After the first free note lands, offer the plans once (closable): the
    /// offer follows a note that already worked, as Health.md's first export
    /// and Whereday's first place do. The last free note gates the app instead.
    private func offerPlansAfterFirstFreeNote() {
        guard usageTracker.isEligibleForFreeNotes, usageTracker.hasFreeNotesRemaining,
              usageTracker.successfulCapturesUsed > 0, !hasOfferedPlansAfterFreeNote else { return }
        freeNoteOfferPending = true
    }

    private var freeNoteOfferRules: FreeNoteOfferRules {
        FreeNoteOfferRules(
            keyboardUp: composerIsFocused,
            hasText: viewModel.hasDurableCaptureContent,
            recording: viewModel.isRecordingIntoComposer,
            transcribing: viewModel.hasLiveRecordedTranscriptPreview,
            saving: viewModel.isSubmitting || viewModel.isAutoFirstSaveInFlight,
            sheetOpen: releaseNotesArePresented || showsPaywall || anyPickerOrSheetIsOpen
        )
    }

    private var anyPickerOrSheetIsOpen: Bool {
        let flags: [Bool] = [
            showsPhotoPicker, showsScreenshotPicker, showsOCRPhotoPicker, showsCamera,
            showsFileImporter, showsScanner, showsJournalPageCapture, showsSketch,
            showsCaptureHistory, showsVaultFiles, showsWatchRecordingQueue, showsRoutePicker,
            showsDueDate, showsQuickActionsEditor, showsInternalLinks, showsAudioImporter,
            showsFirstNoteFolderPicker, showsAttachSheet, showsVaultRegrantPicker,
            showsWhiteboardScanner, showsWhiteboardCamera, firstNoteDocument != nil,
        ]
        return flags.contains(true)
    }

    /// One value the offer task restarts on: the pending flag, the quiet
    /// moment and the text, so typing restarts the short delay.
    private struct FreeNoteOfferTrigger: Hashable {
        var pending: Bool
        var quiet: Bool
        var text: String
    }

    private var freeNoteOfferTrigger: FreeNoteOfferTrigger {
        FreeNoteOfferTrigger(
            pending: freeNoteOfferPending,
            quiet: freeNoteOfferRules.isQuiet,
            text: viewModel.draft.text
        )
    }

    /// Presents the pending offer after a quiet moment. It counts as offered
    /// only when it is presented: a note saved behind What's New, a keyboard
    /// or a recording still gets it later.
    private func presentPendingFreeNoteOffer() async {
        guard freeNoteOfferRules.shouldPresent(
            pending: freeNoteOfferPending, alreadyShown: hasOfferedPlansAfterFreeNote
        ) else { return }
        // Let the "Sent" confirmation (or a dismissal) finish first.
        try? await Task.sleep(for: .seconds(1.2))
        guard !Task.isCancelled,
              freeNoteOfferRules.shouldPresent(
                pending: freeNoteOfferPending, alreadyShown: hasOfferedPlansAfterFreeNote),
              usageTracker.isEligibleForFreeNotes, usageTracker.hasFreeNotesRemaining
        else { return }
        freeNoteOfferPending = false
        hasOfferedPlansAfterFreeNote = true
        presentPaywall(context: .onboarding)
    }

    private func handleCaptureNeedsUnlock(_ needsUnlock: Bool) {
        guard needsUnlock else { return }
        viewModel.needsCaptureUnlock = false
        usageTracker.reload()
        guard !usageTracker.hasUnlocked else {
            Task { await viewModel.processPendingInbox() }
            return
        }
        presentPaywall(context: .captureLimit)
    }

    private func consumePendingKeyboardLaunchIfNeeded() {
        guard pendingKeyboardLaunch else { return }
        pendingKeyboardLaunch = false

        let guidance = KeyboardReturnGuidance(phase: .starting)
        withAnimation(.easeOut(duration: 0.18)) {
            keyboardReturnGuidance = guidance
        }
        handleKeyboardLaunch(guidanceID: guidance.id)
    }

    private func handleKeyboardLaunch(guidanceID: UUID? = nil) {
        keyboardLaunchPhase = .starting
        updateKeyboardReturnGuidance(.starting, id: guidanceID)
        Task { @MainActor in
            if !persistentRecorder.isListening {
                persistentRecorder.startListening()
            }
            let backendReady = await persistentRecorder.prepareTranscriptionBackend()
            let isReady = persistentRecorder.isListening && backendReady
            let completedPhase: KeyboardLaunchPhase = isReady ? .ready : .error
            keyboardLaunchPhase = completedPhase
            updateKeyboardReturnGuidance(completedPhase, id: guidanceID)
            UIAccessibility.post(
                notification: .announcement,
                argument: isReady
                    ? String(localized: "Keyboard listening is ready. Return to your keyboard to use it.")
                    : String(localized: "Keyboard listening could not start")
            )
            if isReady {
            }
            try? await Task.sleep(for: .seconds(2.5))
            if keyboardLaunchPhase == completedPhase { keyboardLaunchPhase = nil }
        }
    }

    private func updateKeyboardReturnGuidance(_ phase: KeyboardLaunchPhase, id: UUID?) {
        guard let id, var guidance = keyboardReturnGuidance, guidance.id == id else { return }
        guidance.phase = phase
        withAnimation(.easeInOut(duration: 0.18)) {
            keyboardReturnGuidance = guidance
        }
    }

    private func dismissKeyboardReturnGuidance(after delay: Duration, id: UUID) async {
        try? await Task.sleep(for: delay)
        guard !Task.isCancelled, keyboardReturnGuidance?.id == id else { return }
        withAnimation(.easeIn(duration: 0.18)) {
            keyboardReturnGuidance = nil
        }
    }

    private func consumePendingWidgetRecordIfNeeded() {
        guard pendingWidgetRecord else { return }
        pendingWidgetRecord = false
        let request = PendingQuickRecordingRequest.consume()
        guard AppConstants.lockScreenQuickRecordEnabled else { return }
        // The same press can reach the app more than once (launch flag,
        // notification, scene activation). The coordinator drops a copy that
        // would race the start in flight (that used to show "Finish the
        // current recording…" while the first copy recorded the reaction) and
        // lets a newer press replace a launch that is waiting.

        let isDraft = request.draftAttachAudio != nil
        let effects = WidgetRecordingLaunch.Effects(
            isRecording: { persistentRecorder.isSegmentActive },
            finishActiveRecording: { persistentRecorder.stopInAppSegment() },
            loadComposer: { await viewModel.load() },
            isComposerAvailable: { viewModel.canChangeCaptureRoute },
            setWaitingForComposer: { isWaiting in
                withAnimation(.easeInOut(duration: 0.18)) {
                    isWidgetRecordWaitingForComposer = isWaiting
                }
            },
            newNotePlan: {
                WidgetRecordingLaunch.newNotePlan(
                    hasOpenNote: viewModel.liveNote != nil,
                    hasContent: viewModel.draft.hasCaptureContent,
                    canCloseIntoNewNote: viewModel.canRecordNewNote
                )
            },
            prepareNewNote: { await viewModel.prepareNewNoteForRecording() },
            start: {
                let selection = WidgetRecordingFlowSelection.resolve(requestedFlowID: request.requestedFlowID)
                // Draft delivery preserves the composer's route; the requested
                // preset supplies only the frozen voice-processing policy.
                lastStartedRecordingMode = isDraft ? .draft : .preset
                persistentRecorder.lastTranscriptionResult = nil
                return persistentRecorder.startOneShotInAppSegment(
                    flowId: selection.flowID,
                    completionMode: request.completionMode(flowID: selection.flowID),
                    origin: .quickRecord,
                    draftRequestID: request.draftRequestID(in: viewModel.draft)
                )
            }
        )
        widgetRecordLaunches.launch(
            action: request.recordingAction,
            isDraftDelivery: isDraft,
            startsNewRecording: request.startsNewRecording,
            effects: effects
        )
    }

    private func handleRecorderNeedsUnlock(_ needsUnlock: Bool) {
        guard needsUnlock else { return }
        persistentRecorder.needsUnlock = false
        usageTracker.reload()
        if usageTracker.isAtLimit { presentPaywall(context: .limit) }
    }

    private func dismissExportToastAfterDelay() async {
        guard fileExportToast != nil else { return }
        try? await Task.sleep(for: .seconds(3.5))
        guard !Task.isCancelled else { return }
        fileExportToast = nil
    }

    private func handleFileExportEvent(_ event: FileExportEvent?) {
        guard let event else { return }
        switch event.result {
        case .success(let url):
            fileExportToast = FileExportToast(url: url)
        case .failure(let message):
            fileExportToast = nil
            persistentRecorder.lastError = String(localized: "Your transcript was saved locally, but file export failed. \(message)")
        }
    }

    private func handleURLDeliveryEvent(_ event: URLDeliveryEvent?) {
        guard let event else { return }
        switch event.result {
        case .delivered, .disabled, .queued, .retained:
            break
        case .failed(let message, _):
            if persistentRecorder.lastError == nil {
                persistentRecorder.lastError = String(localized: "Your transcript was saved locally, but URL delivery failed. \(message)")
            }
        }
    }

    private func handleTranscribingChange(_ isTranscribing: Bool) {
        guard !isTranscribing else { return }
        if lastStartedRecordingMode == .draft, persistentRecorder.lastTranscriptionResult != nil {
            UIAccessibility.post(notification: .announcement, argument: String(localized: "Transcript added to Capture"))
        }
        watchRecordingPipeline.resume()
    }

    private func openExportedFileInFiles(_ url: URL) {
        fileExportToast = nil
        let didScopeFile = url.startAccessingSecurityScopedResource()
        UIApplication.shared.open(url, options: [:]) { success in
            if didScopeFile { url.stopAccessingSecurityScopedResource() }
            guard !success else { return }
            let folderURL = url.deletingLastPathComponent()
            let didScopeFolder = folderURL.startAccessingSecurityScopedResource()
            UIApplication.shared.open(folderURL, options: [:]) { _ in
                if didScopeFolder { folderURL.stopAccessingSecurityScopedResource() }
            }
        }
    }

    private func updateRecordingAudioLevels() async {
        recordingAudioLevels = Array(repeating: 0, count: Self.recordingWaveformBarCount)
        guard persistentRecorder.isAppRecordingSegmentActive else { return }

        while !Task.isCancelled, persistentRecorder.isAppRecordingSegmentActive {
            if let level = TranscriptionIPC.readAudioLevel() {
                recordingAudioLevels.removeFirst()
                recordingAudioLevels.append(level)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }

        recordingAudioLevels = Array(repeating: 0, count: Self.recordingWaveformBarCount)
    }

    private func formatRecordingDuration(_ duration: TimeInterval, padded: Bool = false) -> String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: padded ? "%02d:%02d" : "%d:%02d", minutes, seconds)
    }

    private func captureTimestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }

    private func payloadIcon(_ payload: CapturePayload) -> String {
        switch payload {
        case .text: return "text.alignleft"
        case .url: return "link"
        case .audio, .retainedAudio: return "waveform"
        case .image: return "photo"
        case .file: return "doc"
        case .scannedDocument: return "doc.viewfinder"
        case .sketch: return "pencil.tip"
        }
    }

    private func payloadLabel(_ payload: CapturePayload) -> String {
        switch payload {
        case .text(let value): return value
        case .url(let url, let title): return title ?? url.absoluteString
        case .audio(let asset, _), .retainedAudio(let asset, _), .file(let asset):
            return asset.originalFilename
        case .image(let asset, let altText, let origin):
            return generatedAltTextLabel(altText, origin: origin) ?? asset.originalFilename
        case .scannedDocument(let pages, _, _):
            return String(localized: "Scan · \(pages.count) page(s)")
        case .sketch(_, _, let altText, let origin):
            return generatedAltTextLabel(altText, origin: origin) ?? String(localized: "Sketch")
        }
    }

    private func generatedAltTextLabel(_ altText: String?, origin: CaptureAltTextOrigin?) -> String? {
        guard origin == .generated else { return nil }
        return CaptureImageDescription.validated(altText)
    }
}

private struct BlinkingCaptureCaret: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 21
    @State private var isVisible = true

    var body: some View {
        RoundedRectangle(cornerRadius: 1, style: .continuous)
            .fill(colorScheme == .dark ? Color.white : Color.black)
            .frame(width: 2, height: height)
            .opacity(accessibilityReduceMotion || isVisible ? 1 : 0)
            .task(id: accessibilityReduceMotion) {
                isVisible = true
                guard !accessibilityReduceMotion else { return }

                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(530))
                    guard !Task.isCancelled else { return }
                    isVisible.toggle()
                }
            }
    }
}

private struct FileExportToast: Equatable {
    let id = UUID()
    let url: URL
}

private struct FileExportToastView: View {
    let fileName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Geist.Spacing.two) {
                Image(systemName: "checkmark.circle.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Export Ready")
                        .font(Geist.caption())
                        .foregroundStyle(Geist.muted)
                    Text(fileName)
                        .font(Geist.body())
                        .foregroundStyle(Geist.text)
                        .lineLimit(1)
                }
                Spacer()
                Text("Open File")
                    .font(Geist.label())
            }
            .padding(.vertical, Geist.Spacing.three)
            .padding(.horizontal, 14)
            .background(Geist.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Geist.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

/// Re-runs the Play availability check when the open note or its text changes.
private struct NoteRecordingProbeID: Equatable {
    let notePath: String?
    let text: String
}
