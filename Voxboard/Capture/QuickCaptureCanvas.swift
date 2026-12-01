import SwiftUI
import QuickLook

/// A fixed viewport keeps the high-priority editor from collapsing guidance.
/// Larger text scrolls inside it; the composer and Send remain on screen.
struct QuickCaptureFirstNoteGuide: View {
    let step: FirstNoteGuide.Step
    let action: () -> Void
    let dismiss: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var needsMoreRoom: Bool {
        if case .saved = step { return true }
        return dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        ScrollView {
            FirstNoteGuide(step: step, action: action, dismiss: dismiss)
        }
        .frame(height: needsMoreRoom ? 240 : 180)
    }
}

struct FirstNoteDocument: Identifiable {
    let id = UUID()
    let noteURL: URL
    let rootURL: URL
}

/// Quick Look opens the actual saved file while retaining its folder access.
struct FirstNoteDocumentPreview: UIViewControllerRepresentable {
    let document: FirstNoteDocument

    func makeCoordinator() -> Coordinator { Coordinator(document: document) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        private let document: FirstNoteDocument
        private let didAccess: Bool

        init(document: FirstNoteDocument) {
            self.document = document
            didAccess = document.rootURL.startAccessingSecurityScopedResource()
        }

        deinit {
            if didAccess { document.rootURL.stopAccessingSecurityScopedResource() }
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
            document.noteURL as NSURL
        }
    }
}

/// Layout only. Slots are deliberately concrete, not `Content: View` generics:
/// a new feature inside a slot cannot enlarge the canvas's metadata type.
struct QuickCaptureCanvas: View {
    let showsDestination: Bool
    let showsWatchStatus: Bool
    let showsAttachments: Bool
    let header: CaptureViewSection
    let ocrProgress: CaptureViewSection
    let destination: CaptureViewSection
    let watchStatus: CaptureViewSection
    let composer: CaptureViewSection
    let attachments: CaptureViewSection
    let controls: CaptureViewSection
    let keyboardGuidance: CaptureViewSection
    let error: CaptureViewSection
    let fileExport: CaptureViewSection
    let sentToast: CaptureViewSection
    var showsPreview = false
    var preview = CaptureViewSection { EmptyView() }
    /// iPhone: the header floats over the editor, which runs to the top and
    /// scrolls beneath it (`QuickCaptureFloatingChrome`).
    var floatingChrome: QuickCaptureFloatingChrome.State? = nil
    var floatingChromeHeightChanged: (CGFloat) -> Void = { _ in }
    /// iPhone: the bottom bar (with any attachments) floats over the editor
    /// on glass, and the note keeps running beneath it. The bar stays in the
    /// keyboard-aware safe area; the editor only ignores the room it takes.
    var floatsControls = false
    /// How far the floating bar covers the editor's bottom edge: the bar
    /// plus, with the keyboard away, the home-indicator strip under it.
    var controlsCoverChanged: (CGFloat) -> Void = { _ in }
    @State private var workspaceMaxY: CGFloat = 0
    @State private var bottomBarMinY: CGFloat = 0

    var body: some View {
        ZStack(alignment: .top) {
            Geist.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                if floatingChrome == nil {
                    topStack
                }
                AdaptiveCaptureWorkspace(
                    showsPreview: showsPreview,
                    primary: CaptureViewSection { composer.layoutPriority(1) },
                    preview: preview
                )
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { maxY in
                    workspaceMaxY = maxY
                    reportControlsCover()
                }
                if showsAttachments, !floatsControls {
                    attachments
                }
            }
            // Runs under the floating bar (its inset is container safe
            // area); the keyboard region is still respected.
            .ignoresSafeArea(.container, edges: floatsControls ? .bottom : [])
            if let floatingChrome {
                QuickCaptureFloatingChrome(
                    state: floatingChrome,
                    content: CaptureViewSection { topStack },
                    heightChanged: floatingChromeHeightChanged
                )
            }
            // zIndex belongs to the outer siblings, not inside erased wrappers.
            keyboardGuidance.zIndex(5)
            fileExport.zIndex(4)
            sentToast.zIndex(4)
        }
        // Keep the controls in the keyboard-aware safe area; a retained first
        // responder can cover controls placed inside the flexible editor stack.
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            if showsAttachments, floatsControls {
                attachments
            }
            controls
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { minY in
            bottomBarMinY = minY
            reportControlsCover()
        }
    }

    private func reportControlsCover() {
        guard floatsControls else { return }
        controlsCoverChanged(max(0, workspaceMaxY - bottomBarMinY))
    }

    private var topStack: some View {
        VStack(spacing: 0) {
            header
            // Inline under the header (Signal "Capture states"): a
            // floating error used to cover the route picker, Activity
            // and Settings until it was dismissed.
            error
            ocrProgress
            if showsDestination {
                destination
                    .padding(.horizontal, Geist.Spacing.four)
                    .padding(.bottom, Geist.Spacing.two)
            }
            if showsWatchStatus {
                watchStatus
                    .padding(.horizontal, Geist.Spacing.four)
                    .padding(.bottom, Geist.Spacing.two)
            }
        }
    }
}

/// The iPhone capture header floating over the note. Text scrolls up beneath
/// it; while the writer drags or flings, the header gets out of the way, and
/// once the note comes to rest it returns over a blurred scroll edge so the
/// text under it stays legible (the iOS 26 scroll-edge pattern, drawn here so
/// it also runs on iOS 17.6).
struct QuickCaptureFloatingChrome: View {
    struct State: Equatable {
        /// The writer is dragging or flinging the note.
        var isScrolling = false
        /// Text currently sits under the header.
        var hasContentBeneath = false

        var isHidden: Bool { isScrolling && hasContentBeneath }
    }

    let state: State
    let content: CaptureViewSection
    let heightChanged: (CGFloat) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .background(alignment: .top) {
                QuickCaptureScrollEdgeBackdrop()
                    .opacity(state.hasContentBeneath ? 1 : 0)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heightChanged($0) }
            .offset(y: state.isHidden && !reduceMotion ? -18 : 0)
            .opacity(state.isHidden ? 0 : 1)
            .blur(radius: state.isHidden && !reduceMotion ? 6 : 0)
            // Hidden chrome must not catch taps meant for the note under it.
            .allowsHitTesting(!state.isHidden)
            .accessibilityHidden(state.isHidden)
            // Leaves quickly when a scroll starts; settles back more slowly.
            .animation(
                state.isHidden ? .easeOut(duration: 0.18) : .spring(response: 0.42, dampingFraction: 0.86),
                value: state.isHidden
            )
            .animation(.easeInOut(duration: 0.2), value: state.hasContentBeneath)
    }
}

/// A material that holds firm behind the header and dissolves into the note
/// at its lower edge, like a soft scroll edge effect.
struct QuickCaptureScrollEdgeBackdrop: View {
    var body: some View {
        Rectangle()
            .fill(.regularMaterial)
            .overlay(Geist.bg.opacity(0.55))
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.78),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .padding(.bottom, -14)
    }
}

/// The iPhone capture bar's ground: Liquid Glass (iOS 26+) so the note shows
/// through as it scrolls beneath, with a dark tint that keeps the bar's
/// controls legible over text. Earlier systems get a tinted material.
struct CaptureGlassBarBackground: View {
    static let cornerRadius: CGFloat = 28
    static let tint = 0.35
    /// Light mode: the regular glass frosts almost to opaque over a light
    /// page (#264 review), so light mode uses the clear glass under a page
    /// wash that fades the note beneath the bar's controls. (A tint on the
    /// clear glass barely shows, so the wash is its own layer on top.)
    static let lightWash = 0.65
    @Environment(\.colorScheme) private var colorScheme

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: Self.cornerRadius,
            topTrailingRadius: Self.cornerRadius,
            style: .continuous
        )
    }

    var body: some View {
        Group {
            if #available(iOS 26, *) {
                if colorScheme == .light {
                    Color.clear
                        .glassEffect(.clear, in: shape)
                        .overlay(shape.fill(Geist.bg.opacity(Self.lightWash)))
                } else {
                    Color.clear
                        .glassEffect(.regular.tint(Geist.bg.opacity(Self.tint)), in: shape)
                }
            } else {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(shape.fill(Geist.bg.opacity(colorScheme == .light ? 0.35 : 0.55)))
                    .overlay(shape.stroke(.white.opacity(0.12), lineWidth: 0.5))
            }
        }
        // Down past the home indicator when the keyboard is away; behind
        // the keys when it is up.
        .ignoresSafeArea(.container, edges: .bottom)
        // Taps between the bar's buttons stay on the bar instead of
        // landing in the note beneath it.
        .contentShape(shape)
        .onTapGesture {}
        .accessibilityHidden(true)
    }
}

struct QuickCaptureOCRProgress: View {
    var message: LocalizedStringKey = "Extracting text on this device…"

    init(_ message: LocalizedStringKey = "Extracting text on this device…") {
        self.message = message
    }

    var body: some View {
        HStack(spacing: Geist.Spacing.two) {
            ProgressView().controlSize(.small)
            Text(message)
                .font(Geist.caption())
                .foregroundStyle(Geist.muted)
            Spacer()
        }
        .padding(.horizontal, Geist.Spacing.four)
        .frame(minHeight: Geist.ControlHeight.medium)
        .background(Geist.card, in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).stroke(Geist.border, lineWidth: 1))
        .padding(.horizontal, Geist.Spacing.four)
        .padding(.bottom, Geist.Spacing.two)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("capture_ocr_progress")
    }
}

/// Pure presentation: restoration and the five-second window stay owned by the
/// coordinator. A nominal View keeps the Undo branch out of the canvas's type.
struct QuickCaptureSentToast: View {
    let offersUndo: Bool
    let undo: () -> Void

    var body: some View {
        HStack(spacing: Geist.Spacing.three) {
            Label("Capture Sent", systemImage: "checkmark.circle.fill")
            if offersUndo {
                Button(action: undo) {
                    Text("Undo")
                        .fontWeight(.semibold)
                        .underline()
                        .padding(.horizontal, Geist.Spacing.two)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Undo send and restore the Capture to this draft")
                .accessibilityHint("The note already sent to your vault is kept.")
                .accessibilityIdentifier("capture_sent_toast_undo")
            }
        }
        .font(Geist.label())
        .foregroundStyle(Geist.bg)
        .padding(.horizontal, Geist.Spacing.four + 2)
        .frame(height: Geist.ControlHeight.medium)
        .background(Geist.text)
        .clipShape(Capsule(style: .continuous))
        .padding(.top, 12)
        .transition(.move(edge: .top).combined(with: .opacity))
        // Keep the Undo action individually discoverable to accessibility.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("capture_sent_toast")
    }
}

// MARK: - Signal capture presentation

/// The wide ink "Speak" capsule shown in the idle capture bar. Presentation
/// only: the coordinator owns the tap/long-press gesture and accessibility.
struct CaptureSpeakCapsuleLabel: View {
    let title: String
    let systemImage: String
    let modeSymbol: String?
    /// Room kept clear at the trailing end for an overlaid control (Speak's
    /// options chevron); the title centers in what is left.
    var contentTrailingInset: CGFloat = 0
    var isDimmed = false
    var showsProgress = false

    var body: some View {
        // A narrow bar at large text sizes (375pt with Play, #206) keeps the
        // icon rather than an ellipsis; the button's own label still says
        // what it does.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                glyph
                Text(verbatim: title)
                    .font(.custom("Geist-SemiBold", size: 17, relativeTo: .body))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let modeSymbol {
                    Image(systemName: modeSymbol)
                        .font(.system(size: 12, weight: .semibold))
                        .opacity(0.7)
                }
            }
            glyph
        }
        .foregroundStyle(isDimmed ? Geist.muted : Geist.bg)
        .padding(.trailing, contentTrailingInset * 2)
        .frame(maxWidth: .infinity)
        .frame(height: Geist.ControlHeight.hero)
        .background(isDimmed ? Geist.well : Geist.text, in: Capsule(style: .continuous))
        .contentShape(Capsule(style: .continuous))
    }

    @ViewBuilder private var glyph: some View {
        if showsProgress {
            ProgressView()
                .controlSize(.small)
                .tint(isDimmed ? Geist.muted : Geist.bg)
        } else {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .semibold))
        }
    }
}

/// Big ring Stop control used in the live recording panel.
struct CaptureStopRingLabel: View {
    var diameter: CGFloat = 88

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Geist.text, lineWidth: 3)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Geist.recording)
                .frame(width: diameter * 0.39, height: diameter * 0.39)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
    }
}

/// Segmented "Add to draft / Send on stop" capsule from the live recording
/// artboard, bound to the existing persisted recording result mode.
struct CaptureRecordingModeSegment: View {
    @Binding var isDraft: Bool
    let isLocked: Bool

    var body: some View {
        HStack(spacing: 4) {
            segment(String(localized: "Add to draft"), selected: isDraft) { isDraft = true }
            segment(String(localized: "Send on stop"), selected: !isDraft) { isDraft = false }
        }
        .padding(4)
        .background(Geist.Palette.gray200, in: Capsule(style: .continuous))
        .disabled(isLocked)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "When I stop"))
    }

    private func segment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.custom(selected ? "Geist-SemiBold" : "Geist-Medium", size: 14, relativeTo: .subheadline))
                .foregroundStyle(selected ? Geist.bg : Geist.muted)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(selected ? Geist.text : Color.clear, in: Capsule(style: .continuous))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Recording header: red dot, mono 44pt timer and a quiet status line.
struct CaptureLiveTimerHeader: View {
    let duration: String
    let status: String
    let isPaused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle()
                .fill(isPaused ? Geist.muted : Geist.recording)
                .frame(width: 10, height: 10)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 6 }
            Text(verbatim: duration)
                .font(.custom("GeistMono-Medium", size: 44, relativeTo: .largeTitle))
                .monospacedDigit()
                .tracking(-0.9)
                .foregroundStyle(Geist.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(verbatim: status)
                .font(Geist.caption())
                .foregroundStyle(Geist.muted)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Rounded tile for one staged attachment. Audio clips use a wider voice card.
struct CaptureAttachmentTile: View {
    let label: String
    let systemImage: String
    let isAudio: Bool
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isAudio ? Geist.bg : Geist.text)
                .frame(width: 36, height: 36)
                .background(isAudio ? Geist.text : Geist.well, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                if isAudio {
                    CaptureStaticWaveform()
                }
                Text(verbatim: label)
                    .font(Geist.mono(size: 11.5, relativeTo: .caption))
                    .foregroundStyle(Geist.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: isAudio ? 200 : 150, alignment: .leading)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Geist.muted)
                    .frame(width: 28, height: 28)
                    .background(Geist.bg, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(label)")
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: 64)
        .background(Geist.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Geist.border, lineWidth: 1)
        )
    }
}

private struct CaptureStaticWaveform: View {
    private static let heights: [CGFloat] = [6, 10, 16, 9, 20, 14, 18, 12, 8, 16, 18, 14, 10, 6, 12, 18, 14, 8, 14, 16, 12, 8]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(Self.heights.enumerated()), id: \.offset) { _, height in
                Capsule()
                    .fill(Geist.Palette.gray500)
                    .frame(width: 3, height: height)
            }
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }
}

/// Small Signal status card used for capture errors and setup prompts.
struct CaptureStatusCard: View {
    let title: String?
    let message: String
    var tint: Color = Geist.warning
    var actionTitle: String?
    var action: (() -> Void)?
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(tint)
                .frame(width: 10, height: 10)
                .padding(.top, 5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                if let title {
                    Text(verbatim: title)
                        .font(.custom("Geist-SemiBold", size: 15, relativeTo: .subheadline))
                        .foregroundStyle(Geist.text)
                }
                Text(verbatim: message)
                    .font(Geist.caption(.subheadline))
                    .foregroundStyle(title == nil ? Geist.text : Geist.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let actionTitle, let action {
                    Button(action: action) {
                        Text(verbatim: actionTitle)
                            .font(.custom("Geist-SemiBold", size: 13.5, relativeTo: .footnote))
                            .foregroundStyle(Geist.bg)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .background(Geist.text, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Geist.muted)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss error")
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(Geist.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Geist.Palette.amber400, lineWidth: 1)
        )
    }
}

extension VerticalAlignment {
    private enum CaptureBarControlCenter: AlignmentID {
        static func defaultValue(in dimensions: ViewDimensions) -> CGFloat {
            dimensions[VerticalAlignment.center]
        }
    }

    /// Lines the capture bar's controls up on their centres, so a caption
    /// under one control does not push it off the others' line.
    static let captureBarControlCenter = VerticalAlignment(CaptureBarControlCenter.self)
}

/// Visible name(s) under a capture-bar control (#199). `trailing` names an
/// overlaid control at the trailing end (Speak's record-new-note icon) and
/// sits under it, `trailingWidth` wide.
struct CaptureBarCaption: Equatable {
    let title: String
    var trailing: String?
    var trailingWidth: CGFloat = 0

    init(_ title: String, trailing: String? = nil, trailingWidth: CGFloat = 0) {
        self.title = title
        self.trailing = trailing
        self.trailingWidth = trailingWidth
    }
}

/// A capture-bar control with its caption underneath. The caption is hidden
/// from VoiceOver: the control's own label (and Voice Control input labels)
/// carry the same words.
struct CaptureBarLabeledControl: View {
    let control: CaptureViewSection
    let caption: CaptureBarCaption?

    var body: some View {
        VStack(spacing: Geist.Spacing.one) {
            control
                // Circles sit in a Speak-high box so every caption shares a line.
                .frame(minHeight: Geist.ControlHeight.hero)
                .alignmentGuide(.captureBarControlCenter) { $0[VerticalAlignment.center] }
            if let caption {
                Group {
                    if let trailing = caption.trailing {
                        // Only inside Speak, which is already full width:
                        // a flexible caption elsewhere would widen its column.
                        // A small gap so the two never read as one when
                        // Speak is narrow (four controls at 375pt, #206).
                        HStack(spacing: Geist.Spacing.one) {
                            CaptureBarCaptionText(title: caption.title)
                                .frame(maxWidth: .infinity)
                            // A little wider than the icon, so it keeps full
                            // size; it stays inside Speak's trailing end.
                            CaptureBarCaptionText(title: trailing)
                                .frame(width: caption.trailingWidth + Geist.Spacing.four)
                        }
                    } else {
                        CaptureBarCaptionText(title: caption.title)
                    }
                }
                .transition(.opacity)
            }
        }
    }
}

struct CaptureBarCaptionText: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .font(Geist.label(.caption2))
            .foregroundStyle(Geist.muted)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            // They grow with Dynamic Type up to here; any larger and the
            // narrow ones ("Record new") would truncate. VoiceOver reads the
            // controls' own labels at any size.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
    }
}
