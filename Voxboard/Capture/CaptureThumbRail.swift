import SwiftUI
import VoxboardShared

/// Phone thumb layout: one column on the Route Rail edge, read from the
/// bottom corner up. While typing, Hide keyboard sits lowest (#303); routes
/// come next, nearest the corner (first route lowest), then
/// the coordinator's actions (New note or Send, Attach, and at rest Files,
/// Activity and Settings). Speak is the corner itself, in the bottom row.
///
/// The column is one strip of orbs that runs the screen's full height with
/// no backdrop, like the bottom bar (#403): it rests just above Speak and,
/// when it holds more than fits (many routes), scrolls up under the header
/// and down under Speak and past it.
///
/// Presentation only: the coordinator passes values, actions and a concrete
/// section, so the rail cannot widen `QuickCaptureView`'s metadata.
struct CaptureThumbRail: View {
    static let width: CGFloat = 52
    static let tileSize: CGFloat = 36
    static let tileHitHeight: CGFloat = 46
    static let selectedNameHeight: CGFloat = 14

    let profiles: [CapturePresetProfile]
    let selectedID: String?
    let routesEnabled: Bool
    /// Names the selected route under its tile (the bar-labels setting).
    let showsRouteName: Bool
    /// The coordinator's actions, with or without their captions.
    let actions: (_ captioned: Bool) -> CaptureViewSection
    let select: (String) -> Void
    /// Drawn under the routes, nearest Speak's corner: Hide keyboard while
    /// typing (#303), so it sits right above Speak instead of in the strip.
    var cornerControl: CaptureViewSection? = nil
    /// Where the column rests: clear of the header above and of the bottom
    /// bar (Speak) below. Scrolled, the orbs pass into both.
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0

    @State private var viewportHeight: CGFloat = 0

    #if DEBUG
    @State private var layoutProblems: [String]?
    @State private var speakProblems: [String]?
    #endif

    /// The corner control is pinned under the scrolling routes, so the
    /// scroll area itself only clears Speak when nothing is pinned.
    private var scrollBottomInset: CGFloat { cornerControl == nil ? bottomInset : 0 }

    var body: some View {
        VStack(spacing: Geist.Spacing.two) {
            routesScroll
            if let cornerControl {
                // Outside the scroll view: with many routes, Hide keyboard
                // must never scroll out of view.
                cornerControl
                    .fixedSize(horizontal: false, vertical: true)
                    .captureThumbRailFrame(.control, "corner control")
                    .padding(.bottom, bottomInset)
            }
        }
        .overlay(alignment: .bottom) {
            // The strip Speak covers: the selected route must rest above it,
            // with or without a pinned corner control.
            Color.clear
                .frame(height: bottomInset)
                .allowsHitTesting(false)
                .captureThumbRailFrame(.speakClearance, "Speak")
        }
        .frame(width: Self.width)
        .modifier(layoutProbe)
    }

    private var routesScroll: some View {
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                VStack(spacing: Geist.Spacing.two) {
                    Spacer(minLength: 0)
                    actions(showsRouteName)
                        .fixedSize(horizontal: false, vertical: true)
                    if profiles.count > 1 {
                        Rectangle()
                            .fill(Geist.border)
                            .frame(width: 28, height: 1)
                            .accessibilityHidden(true)
                            .captureThumbRailFrame(.divider, "divider")
                        routeStack(showsName: showsRouteName)
                            .routeRailAccessibility(name: selectedName, enabled: routesEnabled)
                    }
                }
                .frame(maxWidth: .infinity)
                // A short column rests at the bottom, just above Speak.
                .frame(minHeight: max(0, viewportHeight - topInset - scrollBottomInset), alignment: .bottom)
            }
            .contentMargins(.top, topInset, for: .scrollContent)
            .contentMargins(.bottom, scrollBottomInset, for: .scrollContent)
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.never)
            .scrollBounceBehavior(.basedOnSize)
            // Pinned under a corner control, routes must not draw over it.
            .scrollClipDisabled(cornerControl == nil)
            .captureThumbRailFrame(.routesViewport, "routes")
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
            .onAppear { scroller.scrollTo(selectedID) }
            // Speak's top is measured after the first layout and moves with
            // the keyboard and dock, so the first scroll can land the selected
            // route under Speak. Bring it clear again once the insets settle.
            .onChange(of: bottomInset) { _, _ in scroller.scrollTo(selectedID) }
            .onChange(of: topInset) { _, _ in scroller.scrollTo(selectedID) }
            .onChange(of: viewportHeight) { _, _ in scroller.scrollTo(selectedID) }
            .onChange(of: selectedID) { _, id in
                withAnimation(.snappy) { scroller.scrollTo(id) }
            }
        }
    }

    #if DEBUG
    private var layoutProbe: CaptureThumbRailLayoutProbe {
        CaptureThumbRailLayoutProbe(problems: $layoutProblems, speakProblems: $speakProblems)
    }
    #else
    private var layoutProbe: EmptyModifier { EmptyModifier() }
    #endif

    private func routeStack(showsName: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(profiles.enumerated()).reversed(), id: \.element.id) { index, profile in
                tile(profile, index: index, showsName: showsName)
                    .id(profile.id)
                    .accessibilitySortPriority(Double(profiles.count - index))
            }
        }
    }

    private var selectedName: String {
        profiles.first { $0.id == selectedID }?.accessibilityName ?? ""
    }

    private func tile(_ profile: CapturePresetProfile, index: Int, showsName: Bool) -> some View {
        let isOn = profile.id == selectedID
        return Button {
            guard routesEnabled, !isOn else { return }
            select(profile.id)
        } label: {
            VStack(spacing: 2) {
                SignalRouteTile(
                    letter: profile.routeTileLetter,
                    size: Self.tileSize - 6,
                    circular: true,
                    tone: SignalRouteTileTone.forRoute(at: index)
                )
                .padding(3)
                .background(Geist.bg, in: Circle())
                .overlay(Circle().stroke(isOn ? Geist.text : Geist.border, lineWidth: isOn ? 2 : 1))
                if isOn, showsName {
                    Text(verbatim: profile.accessibilityName)
                        .font(Geist.label(.caption2).weight(.semibold))
                        .foregroundStyle(Geist.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .truncationMode(.tail)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        // Within the rail: it sits against the screen edge.
                        .frame(width: Self.width, height: Self.selectedNameHeight)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: Self.width, height: Self.tileHitHeight + (isOn && showsName ? Self.selectedNameHeight : 0))
            .contentShape(Rectangle())
            .captureThumbRailFrame(isOn ? .selectedTile : .tile, profile.accessibilityName)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: profile.accessibilityName))
        .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("capture_route_rail_\(profile.id)")
    }
}

private extension View {
    /// The route tiles read as one "Route" group, scrolling or not.
    func routeRailAccessibility(name: String, enabled: Bool) -> some View {
        disabled(!enabled)
            .opacity(enabled ? 1 : 0.45)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Route"))
            .accessibilityValue(Text(verbatim: name))
            .accessibilityIdentifier("capture_route_rail")
    }
}

/// A rail or corner control with an optional caption under it.
struct CaptureThumbRailItem: View {
    let control: CaptureViewSection
    let caption: String?

    var body: some View {
        VStack(spacing: 2) {
            control
                .captureThumbRailFrame(.control, caption ?? "control")
                .alignmentGuide(.captureOrbCenter) { $0[VerticalAlignment.center] }
            if let caption {
                CaptureBarCaptionText(title: caption)
                    .frame(width: CaptureThumbRail.width + 12)
                    .transition(.opacity)
                    .captureThumbRailFrame(.caption, "\(caption) caption")
            }
        }
    }
}

/// Speak as a round button for the thumb layout's corner.
struct CaptureSpeakRoundLabel: View {
    let systemImage: String
    let diameter: CGFloat
    let isDimmed: Bool
    let showsProgress: Bool

    var body: some View {
        ZStack {
            if showsProgress {
                ProgressView()
                    .tint(isDimmed ? Geist.muted : Geist.bg)
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: diameter * 0.38, weight: .semibold))
            }
        }
        .foregroundStyle(isDimmed ? Geist.muted : Geist.bg)
        .frame(width: diameter, height: diameter)
        .background(isDimmed ? Geist.well : Geist.text, in: Circle())
        .contentShape(Circle())
    }
}

// MARK: - Layout check (#239)

/// One drawn piece of the rail, in the rail's coordinate space.
struct CaptureThumbRailFrame: Equatable {
    enum Kind: Equatable {
        case control
        case caption
        case divider
        case tile
        /// The selected route's tile (with its name): it rests above Speak.
        case selectedTile
        /// The strip at the viewport's foot that Speak covers.
        case speakClearance
        /// The routes' visible area; a tile is drawn only inside it.
        case routesViewport
    }

    let kind: Kind
    let name: String
    let rect: CGRect
}

/// What the rail draws must not collide: no control over a caption or the
/// divider, no route tile cut part-way by the routes' scroll window, and at
/// least one route tile showing.
/// The DEBUG build publishes the result for e2e tests
/// (`capture_thumb_rail_layout_check`), since accessibility frames ignore
/// scroll clipping.
enum CaptureThumbRailLayoutCheck {
    static let coordinateSpace = "captureThumbRail"

    /// The selected route (tile and name) must not rest in the strip Speak
    /// covers. Other routes may pass under Speak while the rail scrolls, so
    /// this is separate from `problems(in:)`.
    static func selectedRouteUnderSpeak(in frames: [CaptureThumbRailFrame]) -> [String] {
        let tolerance: CGFloat = 0.5
        guard let speak = frames.first(where: { $0.kind == .speakClearance })?.rect,
              speak.height > tolerance else { return [] }
        // Only what the routes' window still draws counts: a tile scrolled out
        // of it (clipped above Hide keyboard) is not under Speak.
        let viewport = frames.first { $0.kind == .routesViewport }?.rect
        return frames.filter { $0.kind == .selectedTile }.compactMap { frame in
            let drawn = viewport.map { frame.rect.intersection($0) } ?? frame.rect
            let under = drawn.intersection(speak)
            return !under.isNull && under.height > tolerance ? "\(frame.name) tile is under Speak" : nil
        }
    }

    static func problems(in frames: [CaptureThumbRailFrame]) -> [String] {
        let tolerance: CGFloat = 0.5
        let viewport = frames.first { $0.kind == .routesViewport }?.rect
        var drawn: [CaptureThumbRailFrame] = []
        var problems: [String] = []
        for frame in frames {
            switch frame.kind {
            case .routesViewport, .speakClearance:
                continue
            case .tile, .selectedTile:
                let visible = viewport.map { frame.rect.intersection($0) } ?? frame.rect
                // Scrolled fully out of the window: not drawn.
                guard !visible.isNull, visible.height > tolerance else { continue }
                if visible.height < frame.rect.height - tolerance {
                    problems.append("\(frame.name) tile is cut off")
                }
                drawn.append(CaptureThumbRailFrame(kind: .tile, name: frame.name, rect: visible))
            case .control, .caption, .divider:
                drawn.append(frame)
            }
        }
        // Routes squeezed to nothing: the rail lost its route switcher.
        if frames.contains(where: { $0.kind == .tile || $0.kind == .selectedTile }), !drawn.contains(where: { $0.kind == .tile }) {
            problems.append("no route tile shows")
        }
        for first in drawn.indices {
            for second in drawn.indices where second > first {
                let overlap = drawn[first].rect.intersection(drawn[second].rect)
                if !overlap.isNull, overlap.width > tolerance, overlap.height > tolerance {
                    problems.append("\(drawn[first].name) overlaps \(drawn[second].name)")
                }
            }
        }
        return problems
    }
}

private struct CaptureThumbRailFramesKey: PreferenceKey {
    static let defaultValue: [CaptureThumbRailFrame] = []

    static func reduce(value: inout [CaptureThumbRailFrame], nextValue: () -> [CaptureThumbRailFrame]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    /// DEBUG only: reports this piece's frame to the rail's layout check.
    /// Outside the rail (Speak, Record new) nothing collects it.
    @ViewBuilder
    func captureThumbRailFrame(_ kind: CaptureThumbRailFrame.Kind, _ name: String) -> some View {
        #if DEBUG
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: CaptureThumbRailFramesKey.self,
                    value: [CaptureThumbRailFrame(
                        kind: kind,
                        name: name,
                        rect: proxy.frame(in: .named(CaptureThumbRailLayoutCheck.coordinateSpace))
                    )]
                )
            }
        }
        #else
        self
        #endif
    }
}

#if DEBUG
/// Publishes the rail's layout check as an accessibility value: "none", or
/// the problems found, e.g. "Journal tile is cut off".
private struct CaptureThumbRailLayoutProbe: ViewModifier {
    @Binding var problems: [String]?
    @Binding var speakProblems: [String]?

    func body(content: Content) -> some View {
        content
            .coordinateSpace(.named(CaptureThumbRailLayoutCheck.coordinateSpace))
            .onPreferenceChange(CaptureThumbRailFramesKey.self) { frames in
                problems = CaptureThumbRailLayoutCheck.problems(in: frames)
                speakProblems = CaptureThumbRailLayoutCheck.selectedRouteUnderSpeak(in: frames)
            }
            .overlay(alignment: .top) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: "Rail layout check"))
                    .accessibilityValue(Text(verbatim: problems.map { $0.isEmpty ? "none" : $0.joined(separator: "; ") } ?? "pending"))
                    .accessibilityIdentifier("capture_thumb_rail_layout_check")
            }
            .overlay(alignment: .bottom) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: "Rail Speak check"))
                    .accessibilityValue(Text(verbatim: speakProblems.map { $0.isEmpty ? "clear" : $0.joined(separator: "; ") } ?? "pending"))
                    .accessibilityIdentifier("capture_thumb_rail_speak_check")
            }
    }
}
#endif
