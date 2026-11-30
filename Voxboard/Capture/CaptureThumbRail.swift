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
    /// Captions are wider than the rail (`CaptureThumbRailItem`); the scroll
    /// view clips, so it reaches this far past each side of the rail.
    static let captionOverhang: CGFloat = 6

    let profiles: [CapturePresetProfile]
    let selectedID: String?
    let routesEnabled: Bool
    /// Names the selected route under its tile (the bar-labels setting).
    let showsRouteName: Bool
    let actions: CaptureViewSection
    let select: (String) -> Void

    /// The column's natural height, measured; the scroll view is no taller,
    /// so the editor stays tappable above a rail that fits.
    @State private var columnHeight: CGFloat?
    /// True while part of the column is scrolled out above the rail's top.
    @State private var hidesTop = false

    var body: some View {
        // Actions and routes are one column in one scroll view (#256). When
        // the column does not fit (keyboard up, recording dock or the
        // destination hint showing, small phones) the whole rail scrolls,
        // anchored at the corner, instead of the routes shrinking under the
        // actions and their top tile being cut off against New note.
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                column
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { columnHeight = $0 }
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.never)
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 1
            } action: { _, hidden in
                hidesTop = hidden
            }
            // Fades the cut edge, so a scrolled rail reads as one column.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: hidesTop ? 24 : 0)
                    Color.black
                }
            }
            .frame(width: Self.width + 2 * Self.captionOverhang)
            .frame(maxHeight: columnHeight)
            .padding(.horizontal, -Self.captionOverhang)
            .onChange(of: selectedID) { _, id in
                withAnimation(.snappy) { scroller.scrollTo(id) }
            }
        }
        .frame(width: Self.width)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private var column: some View {
        VStack(spacing: Geist.Spacing.two) {
            actions
            if profiles.count > 1 {
                Rectangle()
                    .fill(Geist.border)
                    .frame(width: 28, height: 1)
                    .accessibilityHidden(true)
                routes
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var routes: some View {
        VStack(spacing: 0) {
            ForEach(Array(profiles.enumerated()).reversed(), id: \.element.id) { index, profile in
                tile(profile, index: index)
                    .id(profile.id)
                    .accessibilitySortPriority(Double(profiles.count - index))
            }
        }
        .disabled(!routesEnabled)
        .opacity(routesEnabled ? 1 : 0.45)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Route"))
        .accessibilityValue(Text(verbatim: selectedName))
        .accessibilityIdentifier("capture_route_rail")
    }

    private var selectedName: String {
        profiles.first { $0.id == selectedID }?.accessibilityName ?? ""
    }

    private func tile(_ profile: CapturePresetProfile, index: Int) -> some View {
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
                if isOn, showsRouteName {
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
            .frame(width: Self.width, height: Self.tileHitHeight + (isOn && showsRouteName ? Self.selectedNameHeight : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: profile.accessibilityName))
        .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("capture_route_rail_\(profile.id)")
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
                    .frame(width: CaptureThumbRail.width + 2 * CaptureThumbRail.captionOverhang)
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
