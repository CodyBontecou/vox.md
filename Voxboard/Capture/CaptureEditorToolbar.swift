import SwiftUI
import VoxboardShared

enum CaptureEditorToolbarCommand: Equatable {
    case undo
    case bold
    case italic
    case hashtag
    case heading(Int)
    case markdownLink
    case checklist
    case bulletList
    case paste
    case internalLink
    case timestamp
    case date
    case lowercase
    case uppercase
    case sentenceCase
    case capitalizeWords
    case slugify
}

/// Signal quick-actions bar: rests above the Capture footer while the keyboard
/// is down (`isResting`) and rides on the keyboard while typing.
///
/// The row shows the pins of the composer's current route
/// (`CaptureToolbarPreferences.pinnedActions(forRoute:)`, falling back to the
/// global default row). The trailing "•••" opens a panel with every action
/// grouped MARKDOWN / INSERT / EDIT, plus the separate ATTACH (media) group
/// and the keyboard-dismiss control.
struct CaptureEditorToolbar: View {
    var command: (CaptureEditorToolbarCommand) -> Void
    var showDueDate: () -> Void
    var insertLocation: () -> Void
    var showSketch: () -> Void
    var showCamera: () -> Void
    var showPhotos: () -> Void
    var showScreenshots: () -> Void
    var showLinkPrompt: () -> Void
    var showFiles: () -> Void
    var showScan: () -> Void
    var captureTextPages: () -> Void
    var chooseTextPhotos: () -> Void
    var canExtractText: Bool
    var canCaptureTextPages: Bool
    var isProcessingMedia: Bool
    var isFindingLocation: Bool
    @Bindable var preferences: CaptureToolbarPreferences
    /// Hides the keyboard. Shown inside the "•••" panel (per design the row
    /// itself ends with "•••" only).
    var dismissKeyboard: (() -> Void)? = nil
    /// Opens the editor for this bar's pins. Shown as "Configure" at the top
    /// of the "•••" panel; the panel closes first.
    var configure: (() -> Void)? = nil
    /// The composer's current route (`CapturePreset.id`). `nil` uses the
    /// global default row.
    var routeID: String? = nil
    /// Shows the "•••" panel in place of the system keyboard (design: the
    /// panel replaces the keys while the bar stays pinned above it). Pass nil
    /// to restore the keyboard. When omitted, the panel expands inline.
    var presentAllActionsInKeyboardArea: ((AnyView?) -> Void)? = nil
    /// Regular-width editor header: the row sits inline on the page (no bar
    /// background or rule) and "•••" opens the full panel as a popover.
    var isInline = false
    /// Keyboard down (CaptureRestActions board): the row rests bare above the
    /// footer, and "•••" expands the panel inline instead of into the keyboard
    /// area. Both states sit on the page background, so the bar keeps its look
    /// when the keyboard comes and goes.
    var isResting = false
    /// Thumb layout: chips, "•••" and Hide keyboard are drawn like the rail's
    /// route tiles (`SignalCircleButtonStyle(ringed:)`).
    var usesRingedControls = false
    /// Thumb layout with the Route Rail on the leading edge: Speak sits in
    /// the leading corner, so the row mirrors and puts Hide keyboard and
    /// "•••" next to it, with the divider and the pins after them.
    var placesControlsLeading = false
    /// Thumb layout: the bottom bar's corner controls (Speak, with Record new
    /// as its companion). Both stay pinned on the thumb's side, outside the
    /// scrolling strip, so Record is always on screen (#312); "•••" holds
    /// the opposite end (#280) and only the pins scroll sideways (#236).
    /// Leading or trailing follows `placesControlsLeading`.
    var cornerAccessory: CaptureViewSection? = nil
    /// Rides at the near end of the scrolling strip, next to the corner
    /// (Record new, or Save while the vault is offline).
    var cornerCompanion: CaptureViewSection? = nil
    /// Lifts the pins and "•••" so their discs line up with
    /// the corner's buttons when those carry a caption underneath.
    var accessoryCaptionInset: CGFloat = 0
    /// Thumb layout: with the keyboard down the bar keeps only the corner
    /// (Speak, Record new); the pins and "•••" come up with the keyboard, as
    /// an extension of it, so a note being read is all text (#403).
    var hidesActionsAtRest = false

    @State private var showsAllActions = false
    /// Full-screen panel: an action picked there runs once the sheet is gone,
    /// so actions that present their own sheet (Sketch, Due date, Files…) can.
    @State private var pendingSheetAction: (() -> Void)?
    /// Full-screen panel's Edit mode: a tile toggles its pin instead of
    /// running.
    @State private var isEditingPins = false
    /// Room the bottom bar's scrolling strip is given; the row fills it.
    @State private var stripViewportWidth: CGFloat = 0

    private var usesFullScreenPanel: Bool {
        Self.usesFullScreenPanel(
            usesRingedControls: usesRingedControls,
            isResting: isResting,
            isInline: isInline
        )
    }

    /// Thumb layout at rest: the rail and the round Speak corner leave too
    /// little room for the inline panel, so "•••" opens every action, and the
    /// bar's configuration, as a full-height sheet instead. Typing keeps the
    /// panel in the keyboard area; the classic bar and the iPad header keep
    /// their inline panel / popover.
    static func usesFullScreenPanel(usesRingedControls: Bool, isResting: Bool, isInline: Bool) -> Bool {
        usesRingedControls && isResting && !isInline
    }

    private var rowHeight: CGFloat {
        usesRingedControls ? SignalCircleButtonStyle.ringedHitSide : 40
    }

    private var usesKeyboardAreaPanel: Bool {
        presentAllActionsInKeyboardArea != nil && !isResting
    }

    /// The capture controls sit on a glass backdrop that shows the note
    /// moving beneath; the band must not paint over it.
    @Environment(\.captureControlsAreGlass) private var controlsAreGlass

    private var showsBand: Bool {
        !isInline && (!isResting || (showsAllActions && !usesFullScreenPanel))
    }

    private var pinnedActions: [CaptureToolbarAction] {
        preferences.pinnedActions(forRoute: routeID)
    }

    private var pinnedChips: some View {
        HStack(spacing: usesRingedControls ? 0 : 6) {
            ForEach(pinnedActions) { action in
                actionControl(action, style: .chip)
                    .accessibilityIdentifier("capture_quick_action_\(action.rawValue)")
            }
        }
    }

    private var pinnedRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            pinnedChips
                .padding(placesControlsLeading ? .trailing : .leading, 4)
        }
        .accessibilityLabel("Quick actions")
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Geist.Palette.gray500)
            .frame(width: 1, height: 24)
            .accessibilityHidden(true)
    }

    private var moreButton: some View {
        Button {
            if usesFullScreenPanel {
                showsAllActions = true
            } else if usesKeyboardAreaPanel, let presentAllActionsInKeyboardArea {
                showsAllActions.toggle()
                presentAllActionsInKeyboardArea(
                    showsAllActions ? AnyView(keyboardAreaPanel) : nil
                )
            } else {
                withAnimation(.snappy(duration: 0.2)) { showsAllActions.toggle() }
            }
        } label: {
            if usesRingedControls {
                Image(systemName: "ellipsis")
            } else {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(showsAllActions ? Geist.bg : Geist.text)
                    .frame(width: 44, height: 40)
                    .background(
                        showsAllActions ? Geist.text : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(MoreButtonStyle(ringed: usesRingedControls, isOpen: showsAllActions))
        .accessibilityLabel("All quick actions")
        .accessibilityValue(showsAllActions ? Text("Expanded") : Text("Collapsed"))
        .accessibilityIdentifier("capture_quick_actions_more")
        .popover(isPresented: inlinePanelIsPresented, arrowEdge: .top) {
            allActionsPanelContent
                .frame(width: 380)
                .frame(maxHeight: 420)
                .background(Geist.Palette.gray100)
                .presentationCompactAdaptation(.popover)
                .accessibilityLabel("All quick actions")
        }
    }

    /// While typing, the band ends (or, mirrored, starts) with a
    /// keyboard-down button.
    @ViewBuilder
    private var hideKeyboardButton: some View {
        if !isResting, !isInline, let dismissKeyboard {
            Button(action: dismissKeyboard) {
                if usesRingedControls {
                    Image(systemName: "keyboard.chevron.compact.down")
                } else {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Geist.text)
                        .frame(width: 44, height: 40)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(MoreButtonStyle(ringed: usesRingedControls, isOpen: false))
            .accessibilityLabel("Hide keyboard")
            .accessibilityIdentifier("capture_hide_keyboard")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let cornerAccessory, !isInline {
                if isResting, hidesActionsAtRest {
                    restingCornerRow(corner: cornerAccessory)
                } else {
                    wholeRowStrip(corner: cornerAccessory)
                }
            } else {
                standardRow
            }

            if showsAllActions, !usesKeyboardAreaPanel, !isInline, !usesFullScreenPanel {
                allActionsPanel
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // On the toolbar, not on "•••": the thumb bar's strip swaps between
        // its fitting and scrolling layouts as pins change (#236), which
        // rebuilds "•••" and would drop the sheet mid-edit and reset Edit.
        .sheet(isPresented: fullScreenPanelIsPresented, onDismiss: runPendingSheetAction) {
            fullScreenPanel
        }
        .onChange(of: isResting) {
            // The keyboard came up or went down: close whichever panel was
            // open so it never lingers inline over the keys, or stays
            // installed as the text view's input view after it resigns.
            guard showsAllActions else { return }
            showsAllActions = false
            presentAllActionsInKeyboardArea?(nil)
        }
        .onDisappear {
            // Recording or a layout change can remove the bar; never leave the
            // panel installed as the text view's input view.
            if showsAllActions { presentAllActionsInKeyboardArea?(nil) }
        }
    }

    /// Side inset of the bar. The classic layout's action bar below it insets
    /// by `Geist.Spacing.four`, so the row matches it and the edges line up
    /// while the keyboard is up; the thumb layout lines up with the rail.
    private var barEdgeInset: CGFloat {
        usesRingedControls ? Geist.Spacing.two : Geist.Spacing.four
    }

    /// The row everywhere but the thumb layout's bottom bar: only the pins
    /// scroll; "•••" (and Hide keyboard) stay put beside them (#252 order).
    private var standardRow: some View {
        HStack(spacing: 6) {
            if placesControlsLeading {
                hideKeyboardButton
                moreButton
                rowDivider
                pinnedRow
            } else {
                pinnedRow
                rowDivider
                moreButton
                hideKeyboardButton
            }
        }
        .frame(height: rowHeight)
        .padding(.horizontal, isInline ? 0 : barEdgeInset)
        .padding(.vertical, isInline ? 0 : (usesRingedControls ? 5 : 8))
        // Same page black as the resting row, so the bar doesn't change
        // colour when the keyboard comes up.
        .background(showsBand && !controlsAreGlass ? Geist.bg : Color.clear)
    }

    // MARK: Whole-row strip (thumb layout, #236, #280, #403)

    enum WholeRowSlot: Hashable {
        case corner, companion, pins, more
    }

    /// The bar's order, start to end. The corner (Speak) holds the thumb's
    /// side; Record new, the pins and "•••" follow as one row of orbs, with
    /// "•••" at the far end (#403: no divider, no separate group). Hide
    /// keyboard is in the rail (#303). Rail on the right: the mirror image.
    static func wholeRowSlots(placesControlsLeading: Bool) -> [WholeRowSlot] {
        let thumbFirst: [WholeRowSlot] = [.corner, .companion, .pins, .more]
        return placesControlsLeading ? thumbFirst : thumbFirst.reversed()
    }

    /// Whether a slot rides in the scrolling strip. Speak and Record new
    /// (#312) and "•••" (#280) stay put at the bar's ends; only the pins
    /// scroll.
    static func wholeRowSlotScrolls(_ slot: WholeRowSlot) -> Bool {
        switch slot {
        case .corner, .companion, .more: false
        case .pins: true
        }
    }

    /// Speak and Record new are pinned on the thumb's side and "•••" at the
    /// other end, all always on screen (#280, #312). Only the pins between
    /// them scroll (#236) when wider than the room left; the strip opens on
    /// the thumb's end.
    private func wholeRowStrip(corner: CaptureViewSection) -> some View {
        HStack(alignment: .bottom, spacing: Geist.Spacing.two) {
            if placesControlsLeading {
                pinnedCorner(corner)
            } else {
                staticMoreControls
            }
            // A plain scroll view, not ViewThatFits: inside an HStack the
            // stack probes ViewThatFits with an unbounded width, it picks the
            // unscrolled row, and the whole bar is laid out as wide as every
            // pin together, pushing the screen's content off to the side.
            // The scroll view takes only the room the pinned controls leave;
            // the row is padded out to that width so short rows still hug the
            // thumb's end.
            ScrollView(.horizontal, showsIndicators: false) {
                scrollingRow(fillsWidth: true)
                    .frame(minWidth: stripViewportWidth, alignment: placesControlsLeading ? .leading : .trailing)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stripViewportWidth = $0 }
            .frame(maxWidth: .infinity)
            .clipped()
            .modifier(KeepsNearEndInView(anchor: placesControlsLeading ? .leading : .trailing))
            .accessibilityIdentifier("capture_bottom_bar_strip")
            if placesControlsLeading {
                staticMoreControls
            } else {
                pinnedCorner(corner)
            }
        }
        // The strip runs to the screen edge, past Speak, so the orbs come out
        // on Speak's far side as they scroll; only the rows are inset.
        // Contain first: an id set on the container alone would replace the
        // ids of Speak, Record new and "•••" inside it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("capture_bottom_bar")
        .background(showsBand && !controlsAreGlass ? Geist.bg : Color.clear)
    }

    /// Speak and Record new at their natural size; the strip gives way to
    /// them, never the reverse (#312).
    private func pinnedCorner(_ corner: CaptureViewSection) -> some View {
        HStack(alignment: .bottom, spacing: Geist.Spacing.two) {
            if placesControlsLeading {
                corner
                if let cornerCompanion { cornerCompanion }
            } else {
                if let cornerCompanion { cornerCompanion }
                corner
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("capture_bottom_bar_pinned")
        .layoutPriority(1)
    }

    /// "•••", pinned at the end of the bar away from Speak.
    private var staticMoreControls: some View {
        HStack(spacing: 6) {
            if placesControlsLeading {
                pinnedChips
                moreButton
            } else {
                moreButton
                pinnedChips
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick actions")
        .frame(height: rowHeight)
        .alignmentGuide(.captureOrbCenter) { $0[VerticalAlignment.center] }
        // Only the orbs get the band's vertical padding, so Speak sits as
        // low and the bar stays as tall as the row it replaced.
        .padding(.vertical, usesRingedControls ? 5 : 8)
        .padding(.bottom, accessoryCaptionInset)
    }

    /// The scrolling part: the pins, between the pinned corner and "•••".
    private func scrollingRow(fillsWidth: Bool) -> some View {
        HStack(alignment: .bottom, spacing: Geist.Spacing.two) {
            if fillsWidth, !placesControlsLeading {
                Spacer(minLength: 0)
            }
            pinnedChips
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Quick actions")
                .frame(height: rowHeight)
                .padding(.vertical, usesRingedControls ? 5 : 8)
                .padding(.bottom, accessoryCaptionInset)
            if fillsWidth, placesControlsLeading {
                Spacer(minLength: 0)
            }
        }
    }

    /// Keyboard down with `hidesActionsAtRest`: only Speak and its companion,
    /// in the same pinned corner as in `wholeRowStrip`.
    private func restingCornerRow(corner: CaptureViewSection) -> some View {
        HStack(alignment: .bottom, spacing: Geist.Spacing.two) {
            if placesControlsLeading {
                pinnedCorner(corner)
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                pinnedCorner(corner)
            }
        }
        .padding(.horizontal, Geist.Spacing.two)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("capture_bottom_bar")
    }

    private func closeAllActions() {
        guard showsAllActions else { return }
        showsAllActions = false
        presentAllActionsInKeyboardArea?(nil)
    }

    private var fullScreenPanelIsPresented: Binding<Bool> {
        Binding(
            get: { usesFullScreenPanel && showsAllActions },
            set: { if !$0 { showsAllActions = false } }
        )
    }

    /// Runs `action` now, or, from the full-screen panel, closes the sheet and
    /// runs it once the sheet has gone.
    private func perform(_ action: @escaping () -> Void) {
        if usesFullScreenPanel, showsAllActions {
            pendingSheetAction = action
            showsAllActions = false
        } else {
            action()
        }
    }

    private func runPendingSheetAction() {
        let action = pendingSheetAction
        pendingSheetAction = nil
        action?()
    }

    private var inlinePanelIsPresented: Binding<Bool> {
        Binding(
            get: { isInline && showsAllActions },
            set: { if !$0 { showsAllActions = false } }
        )
    }

    /// The panel as hosted in the keyboard area (fills the keyboard frame).
    private var keyboardAreaPanel: some View {
        allActionsPanelContent
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Geist.bg.ignoresSafeArea())
            .accessibilityLabel("All quick actions")
    }

    // MARK: All-actions panel

    private var allActionsPanel: some View {
        allActionsPanelContent
            .frame(maxHeight: 236)
            .background(Geist.bg)
            .accessibilityLabel("All quick actions")
    }

    private var allActionsPanelContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(CaptureQuickActionGroup.allCases) { group in
                    HStack {
                        Text(group.title)
                            .font(Geist.mono(size: 10.5, relativeTo: .caption2))
                            .tracking(0.6)
                            .foregroundStyle(Geist.muted)
                        Spacer()
                        if group == CaptureQuickActionGroup.allCases.first, let configure {
                            Button {
                                closeAllActions()
                                configure()
                            } label: {
                                Label("Configure", systemImage: "slider.horizontal.3")
                                    .font(Geist.mono(size: 11, relativeTo: .caption2, medium: true))
                                    .foregroundStyle(Geist.text)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .overlay(
                                        Capsule().stroke(Geist.border, lineWidth: 1)
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Choose which actions sit on the bar")
                            .accessibilityIdentifier("capture_quick_actions_configure")
                        }
                        if group == .markdown, !isResting, let dismissKeyboard {
                            Button(action: dismissKeyboard) {
                                Label("Hide keyboard", systemImage: "keyboard.chevron.compact.down")
                                    .labelStyle(.iconOnly)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Geist.text)
                                    .frame(width: 44, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Dismiss keyboard")
                        }
                    }
                    .padding(.horizontal, 4)

                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4),
                        spacing: 6
                    ) {
                        ForEach(group.actions) { action in
                            actionControl(action, style: .tile)
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    // MARK: Full-screen panel (thumb layout at rest)

    /// Every action in roomy tiles, with the bar's pins and their editor in
    /// the same sheet (Configure pushes instead of stacking a second sheet).
    private var fullScreenPanel: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    onTheBarSection
                    ForEach(CaptureQuickActionGroup.allCases) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            sheetSectionTitle(group.title)
                            LazyVGrid(
                                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                                spacing: 8
                            ) {
                                ForEach(group.actions) { action in
                                    sheetTile(action)
                                        .accessibilityIdentifier("capture_quick_actions_tile_\(action.rawValue)")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Geist.bg.ignoresSafeArea())
            .navigationTitle(Text("Quick actions"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isEditingPins {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Done") { showsAllActions = false }
                            .accessibilityIdentifier("capture_quick_actions_sheet_done")
                    }
                }
                if routeID != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(isEditingPins ? "Done" : "Edit") {
                            withAnimation(.snappy(duration: 0.2)) { isEditingPins.toggle() }
                        }
                        .fontWeight(isEditingPins ? .semibold : .regular)
                        .accessibilityHint(isEditingPins
                            ? Text("Stop choosing which actions sit on the bar")
                            : Text("Tap actions to pin or unpin them on the bar"))
                        .accessibilityIdentifier("capture_quick_actions_sheet_edit")
                    }
                }
            }
        }
        .onDisappear { isEditingPins = false }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("capture_quick_actions_sheet")
    }

    /// A grid tile: runs its action, or in Edit mode toggles its pin and
    /// shows a pinned / unpinned mark.
    @ViewBuilder
    private func sheetTile(_ action: CaptureToolbarAction) -> some View {
        if isEditingPins, let routeID {
            let isPinned = preferences.isPinned(action, forRoute: routeID)
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    _ = preferences.togglePin(action, forRoute: routeID)
                }
            } label: {
                actionLabel(action, style: .sheetTile)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: isPinned ? "pin.circle.fill" : "plus.circle")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(isPinned ? Geist.text : Geist.muted)
                            .padding(6)
                            .accessibilityHidden(true)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(isPinned ? Geist.text : Color.clear, lineWidth: 1.5)
                    )
                    .accessibilityElement(children: .ignore)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(action.accessibilityLabel)
            .accessibilityValue(isPinned ? Text("Pinned") : Text("Not pinned"))
            .accessibilityHint(isPinned ? Text("Unpins it from the bar") : Text("Pins it to the bar"))
        } else {
            actionControl(action, style: .sheetTile)
        }
    }

    /// The pinned row as it sits on the bar, plus Configure.
    private var onTheBarSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sheetSectionTitle("ON THE BAR")
                Spacer()
                configureControl
            }
            if pinnedActions.isEmpty {
                Text("Nothing pinned. Everything stays under •••.")
                    .font(Geist.body(.subheadline))
                    .foregroundStyle(Geist.muted)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(pinnedActions) { action in
                            Group {
                                if isEditingPins, let routeID {
                                    Button {
                                        withAnimation(.snappy(duration: 0.2)) {
                                            _ = preferences.togglePin(action, forRoute: routeID)
                                        }
                                    } label: {
                                        actionLabel(action, style: .chip)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityHint("Unpins it from the bar")
                                } else {
                                    actionControl(action, style: .chip)
                                }
                            }
                            .accessibilityIdentifier("capture_quick_actions_sheet_pin_\(action.rawValue)")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var configureControl: some View {
        let label = Label("Configure", systemImage: "slider.horizontal.3")
            .font(Geist.mono(size: 11, relativeTo: .caption2, medium: true))
            .foregroundStyle(Geist.text)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .overlay(Capsule().stroke(Geist.border, lineWidth: 1))
            .contentShape(Capsule())
        if let routeID {
            NavigationLink {
                RouteQuickActionsView(
                    presetID: routeID,
                    preferences: preferences,
                    showsLargeTitle: false
                )
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityHint("Choose which actions sit on the bar")
            .accessibilityIdentifier("capture_quick_actions_configure")
        } else if let configure {
            Button {
                perform(configure)
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityHint("Choose which actions sit on the bar")
            .accessibilityIdentifier("capture_quick_actions_configure")
        }
    }

    private func sheetSectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(Geist.mono(size: 11, relativeTo: .caption2))
            .tracking(0.6)
            .foregroundStyle(Geist.muted)
            .padding(.horizontal, 4)
    }

    // MARK: Actions

    private enum ControlStyle { case chip, tile, sheetTile }

    @ViewBuilder
    private func actionControl(_ action: CaptureToolbarAction, style: ControlStyle) -> some View {
        switch action {
        case .addMedia:
            Menu {
                Button { perform(showSketch) } label: {
                    Label("Sketch", systemImage: "pencil.tip")
                }
                Button { perform(showCamera) } label: {
                    Label("Camera", systemImage: "camera")
                }
                Button { perform(showPhotos) } label: {
                    Label("Photo", systemImage: "photo")
                }
                Button { perform(showScreenshots) } label: {
                    Label("Screenshot", systemImage: "rectangle.inset.filled.and.person.filled")
                }
                Divider()
                Button { perform(showLinkPrompt) } label: {
                    Label("Web Link", systemImage: "link")
                }
            } label: {
                actionLabel(action, style: style)
            }
            .disabled(isProcessingMedia)

        case .addFiles:
            actionButton(action, style: style, perform: showFiles)
                .disabled(isProcessingMedia)

        case .scanDocument:
            actionButton(action, style: style, perform: showScan)
                .disabled(isProcessingMedia)

        case .extractText:
            Menu {
                Button { perform(captureTextPages) } label: {
                    Label("Capture Journal Pages", systemImage: "camera.viewfinder")
                }
                .disabled(!canCaptureTextPages)
                Button { perform(chooseTextPhotos) } label: {
                    Label("Choose Journal Photos", systemImage: "photo.on.rectangle")
                }
            } label: {
                actionLabel(action, style: style)
            }
            .disabled(isProcessingMedia || !canExtractText)

        case .sketch:
            actionButton(action, style: style, perform: showSketch)

        case .undo:
            actionButton(action, style: style) { command(.undo) }

        case .formatMarkdown:
            Menu {
                Button("Bold") { perform { command(.bold) } }
                Button("Italic") { perform { command(.italic) } }
                Button("Hashtag") { perform { command(.hashtag) } }
                Divider()
                ForEach(1...6, id: \.self) { level in
                    Button("Heading \(level)") { perform { command(.heading(level)) } }
                }
            } label: {
                actionLabel(action, style: style)
            }

        case .heading:
            Menu {
                ForEach(1...6, id: \.self) { level in
                    Button("Heading \(level)") { perform { command(.heading(level)) } }
                }
            } label: {
                actionLabel(action, style: style)
            } primaryAction: {
                perform { command(.heading(2)) }
            }

        case .bold:
            actionButton(action, style: style) { command(.bold) }

        case .italic:
            actionButton(action, style: style) { command(.italic) }

        case .tag:
            actionButton(action, style: style) { command(.hashtag) }

        case .markdownLink:
            actionButton(action, style: style) { command(.markdownLink) }

        case .dueDate:
            actionButton(action, style: style, perform: showDueDate)

        case .checklist:
            actionButton(action, style: style) { command(.checklist) }

        case .bulletList:
            actionButton(action, style: style) { command(.bulletList) }

        case .paste:
            actionButton(action, style: style) { command(.paste) }

        case .internalLink:
            actionButton(action, style: style) { command(.internalLink) }

        case .currentLocation:
            actionButton(action, style: style, perform: insertLocation)
                .disabled(isFindingLocation)
                .opacity(isFindingLocation ? 0.5 : 1)

        case .timestamp:
            actionButton(action, style: style) { command(.timestamp) }

        case .date:
            actionButton(action, style: style) { command(.date) }

        case .textCase:
            Menu {
                Button("Lowercase") { perform { command(.lowercase) } }
                Button("Uppercase") { perform { command(.uppercase) } }
                Button("Sentence case") { perform { command(.sentenceCase) } }
                Button("Capitalize case") { perform { command(.capitalizeWords) } }
                Button("Slugify case") { perform { command(.slugify) } }
            } label: {
                actionLabel(action, style: style)
            }
        }
    }

    private func actionButton(
        _ action: CaptureToolbarAction,
        style: ControlStyle,
        perform: @escaping () -> Void
    ) -> some View {
        Button {
            self.perform(perform)
        } label: {
            actionLabel(action, style: style)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func actionLabel(_ action: CaptureToolbarAction, style: ControlStyle) -> some View {
        switch style {
        case .chip where usesRingedControls:
            ringedGlyph(action)
                .foregroundStyle(Geist.text)
                .frame(width: SignalCircleButtonStyle.ringedDiameter - 6,
                       height: SignalCircleButtonStyle.ringedDiameter - 6)
                .background(Geist.well, in: Circle())
                .padding(3)
                .background(Geist.bg, in: Circle())
                .overlay(Circle().stroke(Geist.border, lineWidth: 1))
                .frame(width: SignalCircleButtonStyle.ringedHitSide,
                       height: SignalCircleButtonStyle.ringedHitSide)
                .contentShape(Rectangle())
                .accessibilityLabel(action.accessibilityLabel)
        case .chip:
            glyphView(action, size: 13)
                .padding(.horizontal, action.isMedia ? 0 : 10)
                .foregroundStyle(Geist.text)
                .frame(minWidth: 40, minHeight: 40)
                .background(Geist.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Geist.border, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityLabel(action.accessibilityLabel)
        case .tile:
            VStack(spacing: 1) {
                glyphView(action, size: 13)
                    .foregroundStyle(Geist.text)
                Text(action.shortTitle)
                    .font(Geist.caption(.caption2))
                    .foregroundStyle(Geist.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Geist.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Geist.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(action.accessibilityLabel)
        case .sheetTile:
            VStack(spacing: 4) {
                glyphView(action, size: 16)
                    .foregroundStyle(Geist.text)
                Text(action.shortTitle)
                    .font(Geist.caption(.footnote))
                    .foregroundStyle(Geist.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(Geist.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Geist.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(action.accessibilityLabel)
        }
    }

    /// The glyph shrunk to fit a 30pt disc ("10:42", "[ ]( )" scale down).
    @ViewBuilder
    private func ringedGlyph(_ action: CaptureToolbarAction) -> some View {
        if let text = CaptureQuickActionGlyph.text(for: action, timestampFormat: preferences.timestampFormat) {
            Text(verbatim: text)
                .font(Geist.mono(size: 11, relativeTo: .footnote, medium: true))
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .padding(.horizontal, 3)
        } else if let systemImage = action.systemImage {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
        }
    }

    @ViewBuilder
    private func glyphView(_ action: CaptureToolbarAction, size: CGFloat) -> some View {
        if let text = CaptureQuickActionGlyph.text(for: action, timestampFormat: preferences.timestampFormat) {
            Text(verbatim: text)
                .font(Geist.mono(size: size, relativeTo: .footnote, medium: true))
                .lineLimit(1)
                .fixedSize()
        } else if let systemImage = action.systemImage {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
        }
    }
}

/// Design text glyphs, with live values for Time ("10:42") and Date ("11-01").
enum CaptureQuickActionGlyph {
    static func text(
        for action: CaptureToolbarAction,
        timestampFormat: CaptureTimestampFormat,
        now: Date = .now
    ) -> String? {
        switch action {
        case .timestamp:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = timestampFormat == .twentyFourHour ? "HH:mm" : "h:mm"
            return formatter.string(from: now)
        case .date:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "MM-dd"
            return formatter.string(from: now)
        default:
            return action.textIcon
        }
    }
}

/// "•••" and Hide keyboard: plain in the classic bar; in the thumb layout a
/// ringed disc like the rail's route tiles, filled ink while the panel is open.
private struct MoreButtonStyle: ButtonStyle {
    let ringed: Bool
    let isOpen: Bool

    func makeBody(configuration: Configuration) -> some View {
        if ringed {
            configuration.label
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isOpen ? Geist.bg : Geist.text)
                .frame(width: SignalCircleButtonStyle.ringedDiameter - 6,
                       height: SignalCircleButtonStyle.ringedDiameter - 6)
                .background(isOpen ? Geist.text : Geist.well, in: Circle())
                .padding(3)
                .background(Geist.bg, in: Circle())
                .overlay(Circle().stroke(Geist.border, lineWidth: 1))
                .frame(width: SignalCircleButtonStyle.ringedHitSide,
                       height: SignalCircleButtonStyle.ringedHitSide)
                .contentShape(Rectangle())
                .opacity(configuration.isPressed ? 0.75 : 1)
        } else {
            configuration.label
        }
    }
}

/// Opens the thumb bar's strip on Speak's end and, where the OS allows,
/// returns to it when the strip's content changes size (Record new showing up
/// as a note opens), so the controls next to Speak stay in reach.
private struct KeepsNearEndInView: ViewModifier {
    let anchor: UnitPoint

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content
                .defaultScrollAnchor(anchor, for: .initialOffset)
                .defaultScrollAnchor(anchor, for: .sizeChanges)
        } else {
            content.defaultScrollAnchor(anchor)
        }
    }
}

extension VerticalAlignment {
    private enum CaptureOrbCenter: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat {
            context[VerticalAlignment.center]
        }
    }

    /// The centre of a bottom-bar disc, ignoring any caption under it.
    static let captureOrbCenter = VerticalAlignment(CaptureOrbCenter.self)
}
