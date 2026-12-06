import SwiftUI
import VoxboardShared

/// Phone thumb layout: one column on the Route Rail edge, read from the
/// bottom corner up. While typing, Hide keyboard sits lowest (#303); routes
/// come next, nearest the corner (first route lowest), then
/// the coordinator's actions (New note or Send, Attach, and at rest Files,
/// Activity and Settings). Speak is the corner itself, in the bottom row.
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

    /// The last-resort rail: part of the column is scrolled out above it.
    @State private var columnHidesTop = false

    #if DEBUG
    @State private var layoutProblems: [String]?
    #endif

    var body: some View {
        // Read from the bottom corner up, the rail keeps every tile whole
        // (#239). In order, the first that fits: every control captioned;
        // the same without captions (they cost a line per control, so the
        // Watch retry card or a long route list can push the column past the
        // room); then the routes scroll in a window of whole tiles, as many
        // as fit, snapping tile by tile. Letting the routes shrink to any
        // height cut a tile in half under the divider and the controls above
        // it, which read as the rail's controls overlapping.
        ViewThatFits(in: .vertical) {
            column(captioned: showsRouteName, routes: .all)
            if showsRouteName {
                column(captioned: false, routes: .all)
            }
            ForEach(Self.routeWindowSizes(routeCount: profiles.count), id: \.self) { tiles in
                column(captioned: false, routes: .window(tiles))
            }
            // Not even one route tile fits beside the actions (keyboard up
            // on a small phone): the whole column scrolls as one, anchored
            // at the corner (#256), so the routes never shrink under the
            // actions with a tile cut in half against New note.
            scrollingColumn
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .modifier(layoutProbe)
    }

    #if DEBUG
    private var layoutProbe: CaptureThumbRailLayoutProbe {
        CaptureThumbRailLayoutProbe(problems: $layoutProblems)
    }
    #else
    private var layoutProbe: EmptyModifier { EmptyModifier() }
    #endif

    /// The tallest the routes get: every tile, plus the selected route's name.
    static func routesContentHeight(routeCount: Int, showsRouteName: Bool) -> CGFloat {
        CGFloat(routeCount) * tileHitHeight + (showsRouteName ? selectedNameHeight : 0)
    }

    /// Scrolling windows to try when not every route fits, largest first:
    /// one tile fewer than all of them, down to a single tile.
    static func routeWindowSizes(routeCount: Int) -> [Int] {
        guard routeCount > 1 else { return [] }
        return Array((1..<routeCount).reversed())
    }

    /// How much of the route list a rail layout shows.
    private enum RouteLayout {
        /// Every tile, no scrolling.
        case all
        /// A scrolling window exactly this many whole tiles tall.
        case window(Int)
    }

    private func column(captioned: Bool, routes layout: RouteLayout) -> some View {
        VStack(spacing: Geist.Spacing.two) {
            Spacer(minLength: 0)
            actions(captioned)
                .fixedSize(horizontal: false, vertical: true)
            if profiles.count > 1 {
                Rectangle()
                    .fill(Geist.border)
                    .frame(width: 28, height: 1)
                    .accessibilityHidden(true)
                    .captureThumbRailFrame(.divider, "divider")
                switch layout {
                case .all:
                    routeStack(showsName: captioned)
                        .fixedSize(horizontal: false, vertical: true)
                        .captureThumbRailFrame(.routesViewport, "routes")
                        .routeRailAccessibility(name: selectedName, enabled: routesEnabled)
                case .window(let tiles):
                    routes(showsName: false)
                        .frame(height: CGFloat(tiles) * Self.tileHitHeight)
                }
            }
            if let cornerControl {
                cornerControl
                    .fixedSize(horizontal: false, vertical: true)
                    .captureThumbRailFrame(.control, "corner control")
            }
        }
    }

    /// Actions, divider and routes in one scroll view, resting at the
    /// corner so New note and every route tile are whole. The edge where
    /// controls scroll out fades, and only while something is out there:
    /// scrolled to the top, the first control is drawn in full.
    private var scrollingColumn: some View {
        VStack(spacing: Geist.Spacing.two) {
            scrollingActionsAndRoutes
            // Pinned under the scroll view so it is always on screen (#303).
            if let cornerControl {
                cornerControl
                    .fixedSize(horizontal: false, vertical: true)
                    .captureThumbRailFrame(.control, "corner control")
            }
        }
    }

    private var scrollingActionsAndRoutes: some View {
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                VStack(spacing: Geist.Spacing.two) {
                    actions(false)
                        .fixedSize(horizontal: false, vertical: true)
                    if profiles.count > 1 {
                        Rectangle()
                            .fill(Geist.border)
                            .frame(width: 28, height: 1)
                            .accessibilityHidden(true)
                            .captureThumbRailFrame(.divider, "divider")
                        routeStack(showsName: false)
                            .routeRailAccessibility(name: selectedName, enabled: routesEnabled)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .captureThumbRailFrame(.routesViewport, "routes")
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.automatic)
            .scrollIndicatorsFlash(onAppear: true)
            .scrollDismissesKeyboard(.never)
            .scrollBounceBehavior(.basedOnSize)
            .modifier(TopOverflowTracking(hidesTop: $columnHidesTop))
            .onAppear { scroller.scrollTo(selectedID) }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: columnHidesTop ? 24 : 0)
                    Color.black
                }
            }
            .onChange(of: selectedID) { _, id in
                withAnimation(.snappy) { scroller.scrollTo(id) }
            }
        }
    }

    private func routeStack(showsName: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(profiles.enumerated()).reversed(), id: \.element.id) { index, profile in
                tile(profile, index: index, showsName: showsName)
                    .id(profile.id)
                    .accessibilitySortPriority(Double(profiles.count - index))
            }
        }
    }

    private func routes(showsName: Bool) -> some View {
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                routeStack(showsName: showsName)
                    .scrollTargetLayout()
            }
            .captureThumbRailFrame(.routesViewport, "routes")
            .defaultScrollAnchor(.bottom)
            // Snaps to whole tiles, so a window never rests on half a tile.
            .scrollTargetBehavior(.viewAligned)
            // The window hides routes; the indicator shows there are more.
            .scrollIndicators(.automatic)
            .scrollIndicatorsFlash(onAppear: true)
            .scrollDismissesKeyboard(.never)
            .scrollBounceBehavior(.basedOnSize)
            // The window can appear after the selection changed (the rail
            // switches layouts as room comes and goes): show the selected
            // tile, not whatever the corner anchor leaves in view.
            .onAppear { scroller.scrollTo(selectedID) }
            .onChange(of: selectedID) { _, id in
                withAnimation(.snappy) { scroller.scrollTo(id) }
            }
        }
        .routeRailAccessibility(name: selectedName, enabled: routesEnabled)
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
            .captureThumbRailFrame(.tile, profile.accessibilityName)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: profile.accessibilityName))
        .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("capture_route_rail_\(profile.id)")
    }
}

/// Tracks whether the column is scrolled past its top edge. Scroll geometry
/// needs iOS 18; on iOS 17 the top edge stays unfaded.
private struct TopOverflowTracking: ViewModifier {
    @Binding var hidesTop: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.visibleRect.minY > 0.5
            } action: { _, hidden in
                hidesTop = hidden
            }
        } else {
            content
        }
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

    static func problems(in frames: [CaptureThumbRailFrame]) -> [String] {
        let tolerance: CGFloat = 0.5
        let viewport = frames.first { $0.kind == .routesViewport }?.rect
        var drawn: [CaptureThumbRailFrame] = []
        var problems: [String] = []
        for frame in frames {
            switch frame.kind {
            case .routesViewport:
                continue
            case .tile:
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
        if frames.contains(where: { $0.kind == .tile }), !drawn.contains(where: { $0.kind == .tile }) {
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

    func body(content: Content) -> some View {
        content
            .coordinateSpace(.named(CaptureThumbRailLayoutCheck.coordinateSpace))
            .onPreferenceChange(CaptureThumbRailFramesKey.self) { frames in
                problems = CaptureThumbRailLayoutCheck.problems(in: frames)
            }
            .overlay(alignment: .top) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: "Rail layout check"))
                    .accessibilityValue(Text(verbatim: problems.map { $0.isEmpty ? "none" : $0.joined(separator: "; ") } ?? "pending"))
                    .accessibilityIdentifier("capture_thumb_rail_layout_check")
            }
    }
}
#endif
