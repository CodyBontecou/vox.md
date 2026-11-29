import SwiftUI
import VoxboardShared

/// Phone thumb layout: one column on the Route Rail edge, read from the
/// bottom corner up. Routes sit nearest the corner (first route lowest), then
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

    var body: some View {
        // Read from the bottom corner up, the rail keeps every tile whole:
        // first with captions, then without them (they cost a line per
        // control, so the Watch retry card or a long route list can push the
        // column past the room), and only then do the routes scroll (keyboard
        // up, recording dock showing, small phones). Letting the routes
        // shrink while the captioned actions kept their size clipped a route
        // tile under the divider and the caption above it (#239).
        ViewThatFits(in: .vertical) {
            column(captioned: showsRouteName, scrollsRoutes: false)
            if showsRouteName {
                column(captioned: false, scrollsRoutes: false)
            }
            column(captioned: false, scrollsRoutes: true)
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    /// The tallest the routes get: every tile, plus the selected route's name.
    static func routesContentHeight(routeCount: Int, showsRouteName: Bool) -> CGFloat {
        CGFloat(routeCount) * tileHitHeight + (showsRouteName ? selectedNameHeight : 0)
    }

    private func column(captioned: Bool, scrollsRoutes: Bool) -> some View {
        VStack(spacing: Geist.Spacing.two) {
            Spacer(minLength: 0)
            actions(captioned)
                .fixedSize(horizontal: false, vertical: true)
            if profiles.count > 1 {
                Rectangle()
                    .fill(Geist.border)
                    .frame(width: 28, height: 1)
                    .accessibilityHidden(true)
                if scrollsRoutes {
                    routes(showsName: captioned)
                        .frame(maxHeight: routesContentHeight(showsName: captioned))
                        .layoutPriority(1)
                } else {
                    routeStack(showsName: captioned)
                        .fixedSize(horizontal: false, vertical: true)
                        .routeRailAccessibility(name: selectedName, enabled: routesEnabled)
                }
            }
        }
    }

    private func routesContentHeight(showsName: Bool) -> CGFloat {
        Self.routesContentHeight(routeCount: profiles.count, showsRouteName: showsName)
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
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.never)
            .scrollBounceBehavior(.basedOnSize)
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
            if let caption {
                CaptureBarCaptionText(title: caption)
                    .frame(width: CaptureThumbRail.width + 12)
                    .transition(.opacity)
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
