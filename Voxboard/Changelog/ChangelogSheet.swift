import AVFoundation
import Combine
import ImageIO
import SwiftUI
import UIKit

/// Plain-text What's New sheet driven by `CHANGELOG.md`.
///
/// Launch mode lists the releases newer than the last seen version; "Full changelog"
/// (or opening it from Settings) lists every shipped release.
struct ChangelogSheet: View {
    let appName: String
    let launchReleases: [ChangelogRelease]
    let allReleases: [ChangelogRelease]
    let startsWithAllVersions: Bool
    /// Runs when Continue is tapped, before the dismiss animation.
    var onContinue: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var showsAllVersions = false
    @State private var collapsedVersions: Set<String> = []
    @State private var mediaOverrides: [String: Bool] = [:]
    /// The viewer's Media switch: 0 = never flipped (author defaults), 1 = on, 2 = off.
    @AppStorage("changelog.mediaPreference") private var mediaPreference = 0

    init(
        appName: String,
        launchReleases: [ChangelogRelease],
        allReleases: [ChangelogRelease],
        startsWithAllVersions: Bool,
        onContinue: @escaping () -> Void = {}
    ) {
        self.onContinue = onContinue
        self.appName = appName
        self.launchReleases = launchReleases
        self.allReleases = allReleases
        self.startsWithAllVersions = startsWithAllVersions
        _showsAllVersions = State(initialValue: startsWithAllVersions)
    }

    private var isShowingAll: Bool { showsAllVersions || launchReleases.isEmpty }

    private var releases: [ChangelogRelease] { isShowingAll ? allReleases : launchReleases }

    private var hasMedia: Bool { releases.contains(where: \.hasMedia) }

    private var mediaSwitch: Binding<Bool> {
        Binding(
            get: {
                switch mediaPreference {
                case 1: return true
                case 2: return false
                default:
                    return releases.contains { release in
                        release.sections.contains { $0.entries.contains { $0.media?.collapsed == false } }
                    }
                }
            },
            set: { isOn in
                mediaPreference = isOn ? 1 : 2
                mediaOverrides = [:]
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(ChangelogColors.rule).frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(releases) { release in
                        releaseView(release)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .accessibilityIdentifier("changelog.list")
            Rectangle().fill(ChangelogColors.rule).frame(height: 1)
            footer
        }
        .background(ChangelogColors.background.ignoresSafeArea())
        .presentationDragIndicator(.visible)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isShowingAll
                     ? String(localized: "\(appName) changelog")
                     : String(localized: "\(appName) updated"))
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(ChangelogColors.muted)
                Text(isShowingAll ? String(localized: "All versions") : String(localized: "What's new"))
                    .font(.system(.title, design: .monospaced).weight(.bold))
                    .foregroundStyle(ChangelogColors.text)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("changelog.title")
            }
            Spacer(minLength: 0)
            if hasMedia {
                Toggle(isOn: mediaSwitch) {
                    Text("Media")
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(ChangelogColors.muted)
                }
                .toggleStyle(.switch)
                .tint(ChangelogColors.switchTrack)
                .fixedSize()
                .accessibilityLabel("Show media")
                .accessibilityIdentifier("changelog.mediaSwitch")
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 16)
    }

    // MARK: Release

    private func releaseView(_ release: ChangelogRelease) -> some View {
        let isOpen = !collapsedVersions.contains(release.version)
        return VStack(alignment: .leading, spacing: 14) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isOpen { collapsedVersions.insert(release.version) } else { collapsedVersions.remove(release.version) }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(release.version)
                        .font(.system(.body, design: .monospaced).weight(.bold))
                        .foregroundStyle(ChangelogColors.text)
                    if let date = release.displayDate {
                        Text(date)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(ChangelogColors.muted)
                    }
                    Spacer(minLength: 0)
                    Text(isOpen ? "[-]" : "[+]")
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(ChangelogColors.muted)
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(versionLabel(release))
            .accessibilityValue(isOpen ? String(localized: "Expanded") : String(localized: "Collapsed"))
            .accessibilityHint(isOpen
                               ? String(localized: "Collapses this version")
                               : String(localized: "Expands this version"))
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("changelog.version.\(release.version)")

            if isOpen {
                ForEach(Array(release.sections.enumerated()), id: \.offset) { sectionIndex, section in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.kind.localizedLabel.uppercased())
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .tracking(0.96)
                            .foregroundStyle(ChangelogColors.color(for: section.kind))
                            .accessibilityAddTraits(.isHeader)
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(section.entries.enumerated()), id: \.offset) { entryIndex, entry in
                                entryView(entry, key: "\(release.version).\(sectionIndex).\(entryIndex)")
                            }
                        }
                    }
                }
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    // MARK: Entry

    private func entryView(_ entry: ChangelogEntry, key: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("-")
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(ChangelogColors.muted)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.text)
                    .font(.body)
                    .foregroundStyle(ChangelogColors.text)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let media = entry.media {
                    mediaBlock(media, key: key)
                }
            }
        }
    }

    private func isMediaOpen(_ media: ChangelogMedia, key: String) -> Bool {
        if let override = mediaOverrides[key] { return override }
        switch mediaPreference {
        case 1: return true
        case 2: return false
        default: return !media.collapsed
        }
    }

    @ViewBuilder
    private func mediaBlock(_ media: ChangelogMedia, key: String) -> some View {
        let isOpen = isMediaOpen(media, key: key)
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { mediaOverrides[key] = !isOpen }
        } label: {
            HStack(spacing: 6) {
                Text(isOpen ? "v" : ">")
                Text(isOpen
                     ? media.type.hideLabel
                     : media.type.showLabel + (media.duration.map { " · \($0)" } ?? ""))
            }
            .font(.system(.footnote, design: .monospaced).weight(.medium))
            .foregroundStyle(ChangelogColors.link)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isOpen ? media.type.hideLabel : media.type.showLabel)
        .accessibilityValue(isOpen ? String(localized: "Expanded") : String(localized: "Collapsed"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("changelog.mediaToggle.\(key)")

        if isOpen {
            ChangelogMediaView(media: media, url: ChangelogLoader.mediaURL(for: media))
                .accessibilityIdentifier("changelog.media.\(key)")
                .padding(.top, 4)
                .padding(.bottom, 2)
        }
    }

    /// "Version 3.0.4, Nov 21, 2026" for VoiceOver.
    private func versionLabel(_ release: ChangelogRelease) -> String {
        guard let date = release.displayDate else { return String(localized: "Version \(release.version)") }
        return String(format: String(localized: "Version %1$@, %2$@"), release.version, date)
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 6) {
            Button {
                onContinue()
                dismiss()
            } label: {
                Text("Continue")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(ChangelogColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("changelog.continue")

            if !isShowingAll {
                Button("Full changelog") {
                    withAnimation(.easeInOut(duration: 0.2)) { showsAllVersions = true }
                }
                .font(.subheadline)
                .foregroundStyle(ChangelogColors.link)
                .frame(minHeight: 44)
                .accessibilityIdentifier("changelog.fullChangelog")
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }
}

// MARK: - Localized labels (changelog content itself stays English)

extension ChangelogSection.Kind {
    /// Section label in the app's language; an unknown heading is shown as written.
    var localizedLabel: String {
        switch self {
        case .added: String(localized: "Added")
        case .changed: String(localized: "Changed")
        case .fixed: String(localized: "Fixed")
        case .removed: String(localized: "Removed")
        case .security: String(localized: "Security")
        case .deprecated: String(localized: "Deprecated")
        case .other(let title): title
        }
    }
}

extension ChangelogMedia.MediaType {
    var showLabel: String {
        switch self {
        case .image: String(localized: "Show image")
        case .gif: String(localized: "Show GIF")
        case .video: String(localized: "Show video")
        }
    }

    var hideLabel: String {
        switch self {
        case .image: String(localized: "Hide image")
        case .gif: String(localized: "Hide GIF")
        case .video: String(localized: "Hide video")
        }
    }

    var localizedBadge: String {
        switch self {
        case .image: String(localized: "IMAGE")
        case .gif: "GIF"
        case .video: String(localized: "VIDEO")
        }
    }
}

// MARK: - Colors

enum ChangelogColors {
    static let background = Geist.bg
    static let text = Geist.text
    static let muted = Geist.muted
    static let rule = Geist.border
    static let mediaFill = Geist.surface2
    /// Button fill: the app's indigo in both modes (white text).
    static let accent = Geist.accent
    /// Accent text: indigo in light, the lifted lavender in dark (keeps 4.5:1).
    static let link = Geist.tint
    static let fixed = dynamic(light: 0xB4500A, dark: 0xF0A35E)
    /// "On" Media switch track: 4.2:1 against the dark sheet and 4.7:1 under the white
    /// knob (the lavender `link` tint was 2.3:1 with the knob). Indigo in light mode.
    static let switchTrack = dynamic(light: 0x2F3BE8, dark: 0x5560FF)

    static func color(for kind: ChangelogSection.Kind) -> Color {
        switch kind {
        case .added: link
        case .fixed: fixed
        default: muted
        }
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

// MARK: - Media

struct ChangelogMediaView: View {
    let media: ChangelogMedia
    let url: URL?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stillImage: UIImage? {
        guard media.type == .image || (media.type == .gif && url?.pathExtension.lowercased() == "gif"),
              let url else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    private var aspect: CGFloat {
        if let aspect = media.aspect { return CGFloat(aspect) }
        if let image = stillImage, image.size.height > 0 { return image.size.width / image.size.height }
        return 16.0 / 9.0
    }

    private var badge: String {
        if media.type == .video, let duration = media.duration { return "\(media.type.localizedBadge) \(duration)" }
        return media.type.localizedBadge
    }

    /// Tallest the box gets: a portrait clip stays at most 300pt tall and sits
    /// centered (letterboxed) in a box that still spans the text column.
    private static let maxHeight: CGFloat = 300

    var body: some View {
        ZStack(alignment: .topLeading) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(badge)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .tracking(0.44)
                .foregroundStyle(ChangelogColors.background)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(ChangelogColors.text, in: RoundedRectangle(cornerRadius: 4))
                .padding(8)
                .accessibilityHidden(true)
        }
        .modifier(ChangelogMediaFrame(aspect: aspect, maxHeight: Self.maxHeight))
        .background(ChangelogColors.mediaFill)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(ChangelogColors.rule, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(media.alt)
    }

    @ViewBuilder
    private var content: some View {
        if let url {
            switch media.type {
            case .image:
                if let image = stillImage {
                    Image(uiImage: image).resizable().scaledToFit()
                        .accessibilityLabel(media.alt)
                } else {
                    missing
                }
            case .gif where url.pathExtension.lowercased() == "gif":
                AnimatedGIFView(url: url, animates: !reduceMotion)
                    .accessibilityLabel(media.alt)
            case .gif, .video:
                ChangelogVideoView(url: url, isGIF: media.type == .gif, alt: media.alt, autoplay: !reduceMotion)
            }
        } else {
            missing
        }
    }

    private var missing: some View {
        Text(media.alt)
            .font(.caption)
            .foregroundStyle(ChangelogColors.muted)
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

/// Media spans the text column (the design's box is the column width). Square and
/// landscape media keep their ratio; portrait media is capped at `maxHeight` and
/// letterboxed inside the full-width box.
private struct ChangelogMediaFrame: ViewModifier {
    let aspect: CGFloat
    let maxHeight: CGFloat

    func body(content: Content) -> some View {
        if aspect >= 1 {
            content
                .frame(maxWidth: .infinity)
                .aspectRatio(aspect, contentMode: .fit)
        } else {
            content
                .frame(maxWidth: .infinity)
                .frame(height: maxHeight)
        }
    }
}

/// Inline player: loops muted (autoplay unless Reduce Motion is on); videos unmute on tap.
private struct ChangelogVideoView: View {
    let url: URL
    let isGIF: Bool
    let alt: String
    let autoplay: Bool

    @StateObject private var model = ChangelogPlayerModel()

    var body: some View {
        ZStack {
            PlayerLayerView(player: model.player)
            if !model.isPlaying {
                Circle()
                    .fill(ChangelogColors.text)
                    .frame(width: 52, height: 52)
                    .overlay(Image(systemName: "play.fill").font(.title3).foregroundStyle(ChangelogColors.background))
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.togglePlayback() }
        .overlay(alignment: .bottomTrailing) {
            if !isGIF {
                Button {
                    model.toggleMute()
                } label: {
                    Image(systemName: model.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(.black.opacity(0.55), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(8)
                .accessibilityLabel(model.isMuted ? String(localized: "Unmute") : String(localized: "Mute"))
                .accessibilityIdentifier("changelog.mute")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("changelog.video")
        .accessibilityLabel(alt)
        .accessibilityValue(model.isPlaying ? String(localized: "Playing") : String(localized: "Paused"))
        .accessibilityHint(model.isPlaying ? String(localized: "Pauses the video") : String(localized: "Plays the video"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: model.isMuted ? String(localized: "Unmute") : String(localized: "Mute")) {
            model.toggleMute()
        }
        .onAppear {
            model.load(url: url)
            if autoplay { model.play() }
        }
        .onDisappear { model.pause() }
    }
}

@MainActor
private final class ChangelogPlayerModel: ObservableObject {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    @Published private(set) var isPlaying = false
    @Published private(set) var isMuted = true

    func load(url: URL) {
        guard looper == nil else { return }
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
    }

    func play() { player.play(); isPlaying = true }
    func pause() { player.pause(); isPlaying = false }
    func togglePlayback() { isPlaying ? pause() : play() }

    func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted
        if !isMuted && !isPlaying { play() }
    }
}

private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: LayerView, context: Context) {
        uiView.playerLayer.player = player
    }
}

/// A real `.gif` file; shows the first frame when Reduce Motion is on.
private struct AnimatedGIFView: UIViewRepresentable {
    let url: URL
    let animates: Bool

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.image = Self.image(at: url, animated: animates)
        return view
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {}

    private static func image(at url: URL, animated: Bool) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        if !animated || count == 1 {
            return CGImageSourceCreateImageAtIndex(source, 0, nil).map { UIImage(cgImage: $0) }
        }
        var frames: [UIImage] = []
        var duration: Double = 0
        for index in 0..<count {
            guard let frame = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            frames.append(UIImage(cgImage: frame))
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            duration += max(delay, 0.02)
        }
        return UIImage.animatedImage(with: frames, duration: duration)
    }
}
