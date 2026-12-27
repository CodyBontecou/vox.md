import AVFoundation
import ImageIO
import PDFKit
import QuickLook
import QuickLookThumbnailing
import MapKit
import SwiftUI
import UIKit

/// Obsidian-style live preview for the formatted editor: YAML frontmatter
/// shows as a Properties panel and image, video and audio embed lines
/// (`![](photo.jpg)`, `![[clip.mov]]`, `![[clip.m4a]]`) as a viewer or
/// player; recordings get a compact audio card (#385). A line holding only a map
/// link (or frontmatter coordinates) shows a map that opens in Maps, and PDF,
/// document, spreadsheet and archive embeds a file card that opens in Quick Look
/// (#568). The Markdown itself is never changed; a block shows its source again
/// while the caret is inside it.
enum MarkdownRichBlocks {
    struct Property: Equatable {
        var key: String
        var values: [String]
    }

    struct Frontmatter: Equatable {
        /// From the opening `---` through the closing `---` (no trailing newline).
        var range: NSRange
        /// The closing `---` line, which carries the room for the panel.
        var closingLineRange: NSRange
        var properties: [Property]
    }

    enum EmbedKind: Equatable {
        /// `map` is a location link line, not a file.
        case audio, image, video, file, map

        init?(path: String) {
            switch (path as NSString).pathExtension.lowercased() {
            case "wav", "m4a", "mp3", "aac", "caf", "aif", "aiff", "flac", "ogg": self = .audio
            case "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp": self = .image
            case "mov", "mp4", "m4v", "webm": self = .video
            case "pdf", "doc", "docx", "rtf", "pages", "odt", "xls", "xlsx", "csv", "numbers", "ods",
                 "ppt", "pptx", "key", "odp", "zip", "7z", "rar", "tar", "gz":
                self = .file
            default: return nil
            }
        }
    }

    /// A place a note points at: a map link line or frontmatter coordinates.
    struct Location: Equatable {
        var latitude: Double
        var longitude: Double
        var label: String?
    }

    struct Embed: Equatable {
        /// The whole line holding only the embed (no newline).
        var range: NSRange
        /// The file path, or for `.map` the link's URL.
        var target: String
        var kind: EmbedKind
        /// The pin of a `.map` block.
        var locations: [Location] = []
    }

    static func frontmatter(in string: NSString) -> Frontmatter? {
        guard string.length >= 3, string.hasPrefix("---") else { return nil }
        let firstLine = string.lineRange(for: NSRange(location: 0, length: 0))
        guard string.substring(with: firstLine).trimmingCharacters(in: .whitespacesAndNewlines) == "---" else {
            return nil
        }
        var location = NSMaxRange(firstLine)
        var bodyLines: [String] = []
        while location < string.length {
            let line = string.lineRange(for: NSRange(location: location, length: 0))
            let text = string.substring(with: line).trimmingCharacters(in: .newlines)
            if text.trimmingCharacters(in: .whitespaces) == "---" {
                var closing = line
                if string.substring(with: closing).hasSuffix("\n") { closing.length -= 1 }
                return Frontmatter(
                    range: NSRange(location: 0, length: NSMaxRange(closing)),
                    closingLineRange: closing,
                    properties: properties(fromYAMLLines: bodyLines)
                )
            }
            bodyLines.append(text)
            location = NSMaxRange(line)
        }
        return nil
    }

    /// The small YAML subset notes use: `key: value`, `key: [a, b]`, and
    /// `key:` followed by `- item` lines.
    static func properties(fromYAMLLines lines: [String]) -> [Property] {
        var result: [Property] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if trimmed.hasPrefix("- "), !result.isEmpty {
                result[result.count - 1].values.append(unquote(String(trimmed.dropFirst(2))))
                continue
            }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
            let raw = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            var values: [String] = []
            if raw.hasPrefix("["), raw.hasSuffix("]") {
                values = raw.dropFirst().dropLast().split(separator: ",")
                    .map { unquote(String($0).trimmingCharacters(in: .whitespaces)) }
                    .filter { !$0.isEmpty }
            } else if !raw.isEmpty {
                values = [unquote(raw)]
            }
            result.append(Property(key: key, values: values))
        }
        return result
    }

    private static func unquote(_ value: String) -> String {
        var value = value
        if value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" {
            value = String(value.dropFirst().dropLast())
        }
        return value
    }

    private static let wikiEmbed = try! NSRegularExpression(pattern: #"^\s*!\[\[((?:\\.|[^\]|#\\])+)(?:[|#](?:\\.|[^\]\\])*)?\]\]\s*$"#)
    private static let markdownEmbed = try! NSRegularExpression(pattern: #"^\s*!\[[^\]]*\]\(<?([^)>]+?)>?\)\s*$"#)

    /// Embed lines (an embed alone on its line) for audio, images and video,
    /// plus lines holding only a map link.
    static func embeds(in string: NSString) -> [Embed] {
        var result: [Embed] = []
        var location = 0
        while location < string.length {
            let line = string.lineRange(for: NSRange(location: location, length: 0))
            var content = line
            if string.substring(with: content).hasSuffix("\n") { content.length -= 1 }
            let text = string.substring(with: content)
            let local = NSRange(location: 0, length: (text as NSString).length)
            for pattern in [wikiEmbed, markdownEmbed] {
                guard let match = pattern.firstMatch(in: text, range: local),
                      let targetRange = Range(match.range(at: 1), in: text) else { continue }
                let rawTarget = String(text[targetRange]).replacingOccurrences(of: "\\]", with: "]")
                let target = rawTarget.trimmingCharacters(in: .whitespaces)
                    .removingPercentEncoding ?? rawTarget
                if let kind = EmbedKind(path: target) {
                    result.append(Embed(range: content, target: target, kind: kind))
                }
                break
            }
            if result.last?.range != content, let map = mapLink(in: text) {
                result.append(Embed(range: content, target: map.url, kind: .map, locations: [map.location]))
            }
            location = NSMaxRange(line)
        }
        return result
    }

    // MARK: Locations

    private static let linkLine = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]\s+)?\[((?:\\.|[^\]\\])*)\]\(<?([^)>\s]+)>?\)\s*$"#)
    private static let bareLinkLine = try! NSRegularExpression(pattern: #"^\s*(?:[-*+]\s+)?<?((?:https?://|geo:)[^\s>]+)>?\s*$"#)
    private static let coordinatePair = try! NSRegularExpression(pattern: #"^\s*["']?(-?\d{1,3}\.\d+)\s*,\s*(-?\d{1,3}\.\d+)["']?\s*$"#)

    /// A line holding only a link to a place (`[Café](https://www.google.com/maps?q=…)`,
    /// as Insert Location writes it, or a bare Apple Maps, Google Maps,
    /// OpenStreetMap or `geo:` link).
    static func mapLink(in line: String) -> (url: String, location: Location)? {
        let lower = line.lowercased()
        guard lower.contains("map") || lower.contains("geo:") else { return nil }
        let ns = line as NSString
        let range = NSRange(location: 0, length: ns.length)
        var label: String?
        var urlText: String?
        if let match = linkLine.firstMatch(in: line, range: range) {
            // Insert Location backslash-escapes `[`, `]` and `\` in the label.
            label = ns.substring(with: match.range(at: 1))
                .replacingOccurrences(of: #"\\([\[\]\\])"#, with: "$1", options: .regularExpression)
            urlText = ns.substring(with: match.range(at: 2))
        } else if let match = bareLinkLine.firstMatch(in: line, range: range) {
            urlText = ns.substring(with: match.range(at: 1))
        }
        guard let urlText, var location = coordinates(fromMapURL: urlText) else { return nil }
        let trimmed = label?.trimmingCharacters(in: .whitespaces) ?? ""
        if !trimmed.isEmpty { location.label = trimmed }
        return (urlText, location)
    }

    /// Coordinates from the map links Vox.md writes (and the common forms
    /// people paste): Google `?q=`/`query=`/`/@lat,lon`, Apple `?ll=`/`?q=`,
    /// OpenStreetMap `?mlat=&mlon=`, and `geo:lat,lon`.
    static func coordinates(fromMapURL text: String) -> Location? {
        let lower = text.lowercased()
        if lower.hasPrefix("geo:") {
            let body = text.dropFirst(4).split(whereSeparator: { $0 == ";" || $0 == "?" }).first.map(String.init) ?? ""
            return location(fromPair: body, label: nil)
        }
        guard let components = URLComponents(string: text), let host = components.host?.lowercased() else { return nil }
        let items = components.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if host.hasSuffix("maps.apple.com") || host.hasSuffix("maps.apple") {
            let label = value("q").flatMap { location(fromPair: $0, label: nil) == nil ? $0 : nil }
            if let ll = value("ll") ?? value("sll") ?? value("coordinate"), let found = location(fromPair: ll, label: label) { return found }
            return value("q").flatMap { location(fromPair: $0, label: nil) }
        }
        if host.contains("google.") && (host.hasPrefix("maps.") || components.path.hasPrefix("/maps")) {
            for name in ["q", "query", "ll", "center", "destination"] {
                if let found = value(name).flatMap({ location(fromPair: $0, label: nil) }) { return found }
            }
            if let at = components.path.range(of: "/@") {
                let pair = components.path[at.upperBound...].split(separator: ",").prefix(2).joined(separator: ",")
                return location(fromPair: pair, label: nil)
            }
            return nil
        }
        if host.hasSuffix("openstreetmap.org") {
            if let lat = value("mlat"), let lon = value("mlon") { return location(fromPair: "\(lat),\(lon)", label: nil) }
            if let fragment = components.fragment, fragment.hasPrefix("map=") {
                let parts = fragment.dropFirst(4).split(separator: "/")
                if parts.count >= 3 { return location(fromPair: "\(parts[1]),\(parts[2])", label: nil) }
            }
        }
        return nil
    }

    static func location(fromPair pair: String, label: String?) -> Location? {
        let range = NSRange(location: 0, length: (pair as NSString).length)
        guard let match = coordinatePair.firstMatch(in: pair, range: range),
              let latitude = Double((pair as NSString).substring(with: match.range(at: 1))),
              let longitude = Double((pair as NSString).substring(with: match.range(at: 2))),
              (-90...90).contains(latitude), (-180...180).contains(longitude),
              !(latitude == 0 && longitude == 0) else { return nil }
        return Location(latitude: latitude, longitude: longitude, label: label)
    }

    /// Keys whose bare `lat, lon` value is a place. Anything else
    /// (`score: 3.5, 4.5`) stays a plain property.
    private static let placeKeys: Set<String> = [
        "coordinates", "coordinate", "coords", "coord", "location", "gps", "geo", "geolocation",
        "position", "latlon", "latlng", "lat_lon", "lat_lng", "ll",
    ]
    /// Keys that belong to one place's entry in the frontmatter.
    private static let placeEntryKeys: Set<String> = [
        "latitude", "lat", "longitude", "lon", "lng", "place", "name", "label", "city", "id",
    ]

    /// Places in the frontmatter, as location presets write them (a
    /// `coordinates: "lat, lon"` pair, `latitude`/`longitude` keys, or a map
    /// link), one per list item, so a daily note shows every stop.
    static func locations(inFrontmatter string: NSString, _ frontmatter: Frontmatter) -> [Location] {
        let lines = string.substring(with: frontmatter.range).components(separatedBy: "\n").dropFirst()
        var result: [Location] = []
        var latitude: Double?
        var longitude: Double?
        var label: String?
        var fromLink: Location?
        func flush() {
            if let latitude, let longitude,
               let found = location(fromPair: "\(latitude),\(longitude)", label: label) {
                result.append(found)
            } else if var fromLink {
                fromLink.label = fromLink.label ?? label
                result.append(fromLink)
            }
            latitude = nil; longitude = nil; label = nil; fromLink = nil
        }
        for line in lines {
            var trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" { break }
            let isItem = trimmed.hasPrefix("- ")
            if isItem {
                flush()
                trimmed = String(trimmed.dropFirst(2))
            }
            if isItem, let found = coordinates(fromMapURL: unquote(trimmed)) {
                fromLink = found
                continue
            }
            guard let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            // A new top-level key that isn't part of a place ends the previous one.
            if !isItem, !line.hasPrefix(" "), !line.hasPrefix("\t"),
               !placeEntryKeys.contains(key), !placeKeys.contains(key) { flush() }
            let value = unquote(trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces))
            guard !value.isEmpty else { continue }
            switch key {
            case "latitude", "lat": latitude = Double(value)
            case "longitude", "lon", "lng": longitude = Double(value)
            case "place", "name", "label": label = value
            case "city": label = label ?? value
            default:
                guard fromLink == nil else { break }
                if placeKeys.contains(key), let pair = location(fromPair: value, label: nil) {
                    fromLink = pair
                } else if value.lowercased().contains("map") || value.lowercased().hasPrefix("geo:") {
                    fromLink = coordinates(fromMapURL: value)
                }
            }
        }
        flush()
        var seen = Set<String>()
        return result.filter { seen.insert(String(format: "%.5f,%.5f", $0.latitude, $0.longitude)).inserted }
    }

    /// Obsidian keeps a block as source while the caret is on it.
    static func isRevealed(_ block: NSRange, by selection: NSRange) -> Bool {
        let end = NSMaxRange(block)
        if selection.length == 0 {
            return selection.location >= block.location && selection.location <= end
        }
        return NSIntersectionRange(block, selection).length > 0
            || (selection.location <= block.location && NSMaxRange(selection) >= end)
    }
}

// MARK: - Views

/// Shared card chrome for embed and properties widgets.
class MarkdownRichCardView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(Geist.card)
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = UIColor(Geist.border).cgColor
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        layer.borderColor = UIColor(Geist.border).cgColor
    }

    static func label(_ size: CGFloat, weight: UIFont.Weight = .regular, mono: Bool = false, color: Color = Geist.text) -> UILabel {
        let label = UILabel()
        let name = mono ? "GeistMono-Regular" : (weight == .semibold ? "Geist-SemiBold" : "Geist-Regular")
        label.font = UIFont(name: name, size: size) ?? .systemFont(ofSize: size, weight: weight)
        label.textColor = UIColor(color)
        label.adjustsFontForContentSizeCategory = false
        return label
    }
}

/// `![[photo.jpg]]` as an image viewer, downsampled to the card's width.
final class MarkdownImageEmbedView: MarkdownRichCardView {
    static let maximumHeight: CGFloat = 280
    private let imageView = UIImageView()
    private let missing = MarkdownRichCardView.label(12, mono: true, color: Geist.muted)
    private(set) var url: URL?
    var aspectRatio: CGFloat?
    var onAspectRatioChange: ((CGFloat) -> Void)?
    /// Called on a tap, with the image file, to open it full screen.
    var onOpen: ((URL) -> Void)?
    /// A full-size button over the card: a tap gesture would lose to the text
    /// view's own gestures (as with the map card).
    private let overlay = UIButton(type: .custom)

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFit
        imageView.backgroundColor = UIColor(Geist.well)
        missing.textAlignment = .center
        missing.numberOfLines = 2
        addSubview(imageView)
        addSubview(missing)
        addSubview(overlay)
        overlay.addTarget(self, action: #selector(open), for: .touchUpInside)
        overlay.isAccessibilityElement = true
        overlay.accessibilityTraits = .button
        overlay.accessibilityHint = String(localized: "Opens full screen")
        overlay.accessibilityIdentifier = "markdown_image_embed"
    }

    @objc private func open() {
        guard let url else { return }
        onOpen?(url)
    }

    func configure(target: String, url: URL?) {
        overlay.accessibilityLabel = (target as NSString).lastPathComponent
        overlay.isHidden = url == nil
        guard url != self.url else { return }
        self.url = url
        imageView.image = nil
        missing.text = url == nil ? String(localized: "\((target as NSString).lastPathComponent) not found") : nil
        guard let url else { return }
        let maxPixel = max(UIScreen.main.bounds.width, 400) * UIScreen.main.scale
        Task.detached(priority: .utility) {
            let image = Self.downsample(url, maxPixel: maxPixel)
            await MainActor.run { [weak self] in
                guard let self, self.url == url, let image else { return }
                self.imageView.image = image
                let ratio = image.size.height / max(image.size.width, 1)
                if self.aspectRatio != ratio {
                    self.aspectRatio = ratio
                    self.onAspectRatioChange?(ratio)
                }
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = bounds
        missing.frame = bounds.insetBy(dx: 12, dy: 8)
        overlay.frame = bounds
        bringSubviewToFront(overlay)
    }

    nonisolated static func downsample(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// `![[clip.mov]]` as a video viewer: tap to play or pause.
final class MarkdownVideoEmbedView: MarkdownRichCardView {
    static let height: CGFloat = 220
    private let playerLayer = AVPlayerLayer()
    private let button = UIButton(type: .system)
    private let missing = MarkdownRichCardView.label(12, mono: true, color: Geist.muted)
    private var player: AVPlayer?
    private var url: URL?
    private var endObserver: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        playerLayer.videoGravity = .resizeAspect
        layer.addSublayer(playerLayer)
        button.tintColor = .white
        button.setImage(UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)), for: .normal)
        button.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        button.layer.cornerRadius = 28
        button.addTarget(self, action: #selector(toggle), for: .touchUpInside)
        button.accessibilityIdentifier = "markdown_video_embed_play"
        missing.textAlignment = .center
        missing.textColor = .lightGray
        addSubview(missing)
        addSubview(button)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggle)))
    }

    func configure(target: String, url: URL?) {
        button.accessibilityLabel = String(localized: "Play \((target as NSString).lastPathComponent)")
        guard url != self.url else { return }
        self.url = url
        player?.pause()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        player = url.map { AVPlayer(url: $0) }
        playerLayer.player = player
        button.isHidden = player == nil
        missing.text = url == nil ? String(localized: "\((target as NSString).lastPathComponent) not found") : nil
        if let item = player?.currentItem {
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
            ) { [weak self] _ in
                self?.player?.seek(to: .zero)
                self?.button.isHidden = false
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        playerLayer.frame = bounds
        button.frame = CGRect(x: (bounds.width - 56) / 2, y: (bounds.height - 56) / 2, width: 56, height: 56)
        missing.frame = bounds.insetBy(dx: 12, dy: 8)
    }

    @objc private func toggle() {
        guard let player else { return }
        if player.timeControlStatus == .playing {
            player.pause()
            button.isHidden = false
        } else {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            player.play()
            button.isHidden = true
        }
    }

    override func removeFromSuperview() {
        player?.pause()
        super.removeFromSuperview()
    }
}

/// `![[report.pdf]]` as a file card: Quick Look thumbnail, name, and kind,
/// pages and size. A full-size button over the card opens Quick Look.
final class MarkdownFileEmbedView: MarkdownRichCardView, QLPreviewControllerDataSource {
    static let height: CGFloat = 84
    private let thumbnail = UIImageView()
    private let title = MarkdownRichCardView.label(12.5, weight: .semibold)
    private let detail = MarkdownRichCardView.label(11, mono: true, color: Geist.muted)
    private let button = UIButton(type: .custom)
    private var url: URL?
    private var name = ""
    /// A missing file leaves `url` nil, the same as before the first call.
    private var isConfigured = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        thumbnail.contentMode = .scaleAspectFit
        thumbnail.backgroundColor = UIColor(Geist.well)
        thumbnail.layer.cornerRadius = 6
        thumbnail.clipsToBounds = true
        title.lineBreakMode = .byTruncatingMiddle
        detail.lineBreakMode = .byTruncatingTail
        button.addTarget(self, action: #selector(open), for: .touchUpInside)
        button.accessibilityIdentifier = "markdown_file_embed_open"
        title.isAccessibilityElement = true
        detail.isAccessibilityElement = true
        detail.accessibilityIdentifier = "markdown_file_embed_detail"
        [thumbnail, title, detail, button].forEach(addSubview)
    }

    func configure(target: String, url: URL?) {
        let name = (target as NSString).lastPathComponent
        self.name = name
        button.isEnabled = url != nil
        button.accessibilityLabel = url == nil
            ? String(localized: "\(name) not found")
            : name
        guard !isConfigured || url != self.url else { return }
        isConfigured = true
        self.url = url
        thumbnail.image = nil
        title.text = url == nil ? String(localized: "\(name) not found") : name
        title.accessibilityIdentifier = url == nil ? "markdown_file_embed_title_missing" : "markdown_file_embed_title"
        detail.text = url == nil ? nil : Self.kindName(for: target)
        guard let url else { return }
        let scale = UIScreen.main.scale
        let side = Self.height - 20
        Task.detached(priority: .utility) {
            let summary = Self.summary(of: url)
            await MainActor.run { [weak self] in
                guard let self, self.url == url else { return }
                self.detail.text = summary
            }
            let request = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: side, height: side), scale: scale, representationTypes: .all
            )
            let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).uiImage
            await MainActor.run { [weak self] in
                guard let self, self.url == url else { return }
                self.thumbnail.image = image
            }
        }
    }

    nonisolated static func kindName(for path: String) -> String {
        (path as NSString).pathExtension.uppercased()
    }

    /// "PDF · 3 pages · 120 KB".
    nonisolated static func summary(of url: URL) -> String {
        var parts = [kindName(for: url.path)]
        if url.pathExtension.lowercased() == "pdf", let count = PDFDocument(url: url)?.pageCount, count > 0 {
            parts.append(String(localized: "\(count) pages"))
        }
        if let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = bounds.height - 20
        thumbnail.frame = CGRect(x: 10, y: 10, width: side, height: side)
        let textX = side + 22
        let width = max(0, bounds.width - textX - 12)
        title.frame = CGRect(x: textX, y: bounds.midY - 18, width: width, height: 18)
        detail.frame = CGRect(x: textX, y: bounds.midY + 2, width: width, height: 16)
        button.frame = bounds
    }

    @objc private func open() {
        guard url != nil, let presenter = Self.presenter(from: self) else { return }
        let controller = QLPreviewController()
        controller.dataSource = self
        presenter.present(controller, animated: true)
    }

    private static func presenter(from view: UIView) -> UIViewController? {
        var responder: UIResponder? = view
        while let next = responder?.next {
            if let controller = next as? UIViewController {
                var top = controller
                while let presented = top.presentedViewController { top = presented }
                return top
            }
            responder = next
        }
        return nil
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { url == nil ? 0 : 1 }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
        (url ?? URL(fileURLWithPath: "/")) as NSURL
    }
}

/// `![[clip.m4a]]` as a compact audio player: play/pause, scrubber and time.
final class MarkdownAudioEmbedView: MarkdownRichCardView {
    static let height: CGFloat = 64
    private let button = UIButton(type: .system)
    private let title = MarkdownRichCardView.label(12.5, weight: .semibold)
    private let time = MarkdownRichCardView.label(11, mono: true, color: Geist.muted)
    private let slider = UISlider()
    private var player: AVPlayer?
    private var url: URL?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var otherAudioObserver: NSObjectProtocol?
    private var isScrubbing = false
    private var name = ""
    /// Tapping the title shows the embed's Markdown under the caret.
    var onReveal: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.isUserInteractionEnabled = true
        title.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(reveal)))
        button.tintColor = UIColor(Geist.accent)
        button.addTarget(self, action: #selector(toggle), for: .touchUpInside)
        button.accessibilityIdentifier = "markdown_audio_embed_play"
        slider.minimumTrackTintColor = UIColor(Geist.accent)
        slider.setThumbImage(UIImage(systemName: "circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10)), for: .normal)
        slider.addTarget(self, action: #selector(scrubBegan), for: .touchDown)
        slider.addTarget(self, action: #selector(scrubChanged), for: .valueChanged)
        slider.addTarget(self, action: #selector(scrubEnded), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        slider.accessibilityIdentifier = "markdown_audio_embed_slider"
        time.accessibilityIdentifier = "markdown_audio_embed_time"
        title.lineBreakMode = .byTruncatingMiddle
        time.textAlignment = .right
        [button, title, slider, time].forEach(addSubview)
        updateButton()
    }

    func configure(target: String, url: URL?) {
        let name = (target as NSString).lastPathComponent
        title.text = url == nil ? String(localized: "\(name) not found") : name
        title.isAccessibilityElement = true
        title.accessibilityLabel = title.text
        title.accessibilityIdentifier = url == nil ? "markdown_audio_embed_title_missing" : "markdown_audio_embed_title"
        self.name = name
        if otherAudioObserver == nil {
            // Another card or the bar's Play started: pause this one.
            otherAudioObserver = NotificationCenter.default.addObserver(
                forName: .voxNoteAudioWillPlay, object: nil, queue: .main
            ) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, note.object as AnyObject? !== self, self.isPlaying else { return }
                    self.player?.pause()
                    self.updateButton()
                }
            }
        }
        updateButton()
        button.isEnabled = url != nil
        slider.isEnabled = url != nil
        guard url != self.url else { return }
        teardownPlayer()
        self.url = url
        slider.value = 0
        assetDuration = 0
        guard let url else { time.text = nil; updateButton(); return }
        let player = AVPlayer(url: url)
        self.player = player
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.player?.seek(to: .zero)
                self?.refresh()
            }
        }
        refresh()
        // While paused no time observer fires, so show the length (and let
        // the scrubber seek) as soon as the file reports it.
        if let asset = player.currentItem?.asset {
            Task { @MainActor [weak self] in
                if let loaded = try? await asset.load(.duration), loaded.seconds.isFinite {
                    self?.assetDuration = loaded.seconds
                }
                self?.refresh()
            }
        }
    }

    /// The file's length from its asset; the item reports it only once it is ready.
    private var assetDuration: Double = 0

    private var duration: Double {
        if let seconds = player?.currentItem?.duration.seconds, seconds.isFinite, seconds > 0 { return seconds }
        return assetDuration
    }

    private func refresh() {
        let current = player?.currentTime().seconds ?? 0
        if !isScrubbing, duration > 0 { slider.value = Float(min(1, max(0, current / duration))) }
        time.text = Self.format(isScrubbing ? Double(slider.value) * duration : current)
            + (duration > 0 ? " / " + Self.format(duration) : "")
        updateButton()
    }

    static func format(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private var isPlaying: Bool { player?.timeControlStatus == .playing || player?.rate ?? 0 > 0 }

    private func updateButton() {
        let name = isPlaying ? "pause.circle.fill" : "play.circle.fill"
        button.setImage(UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 34)), for: .normal)
        let file = self.name
        button.accessibilityLabel = isPlaying ? String(localized: "Pause \(file)") : String(localized: "Play \(file)")
    }

    @objc private func toggle() {
        guard let player else { return }
        if isPlaying {
            player.pause()
        } else {
            NotificationCenter.default.post(name: .voxNoteAudioWillPlay, object: self)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            player.play()
        }
        updateButton()
    }

    @objc private func reveal() { onReveal?() }
    @objc private func scrubBegan() { isScrubbing = true }
    @objc private func scrubChanged() { refresh() }
    @objc private func scrubEnded() {
        isScrubbing = false
        guard duration > 0 else { return }
        // Refresh once the seek lands: while paused no time observer fires,
        // and reading the time now would snap the scrubber back.
        player?.seek(to: CMTime(seconds: Double(slider.value) * duration, preferredTimescale: 600)) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        button.frame = CGRect(x: 10, y: (bounds.height - 44) / 2, width: 44, height: 44)
        let left = button.frame.maxX + 6
        let right = bounds.width - 14
        let timeWidth: CGFloat = 92
        title.frame = CGRect(x: left, y: 8, width: max(0, right - left - timeWidth - 6), height: 18)
        time.frame = CGRect(x: right - timeWidth, y: 8, width: timeWidth, height: 18)
        slider.frame = CGRect(x: left, y: 30, width: max(0, right - left), height: 24)
    }

    private func teardownPlayer() {
        player?.pause()
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player = nil
    }

    override func removeFromSuperview() {
        if let otherAudioObserver { NotificationCenter.default.removeObserver(otherAudioObserver) }
        otherAudioObserver = nil
        teardownPlayer()
        url = nil
        super.removeFromSuperview()
    }
}

/// A place as a map: a location link line, or the frontmatter's coordinates
/// under the Properties panel (every place pinned). Tap to open it in Maps.
/// The tap target is a full-size button over the card, because a tap gesture
/// loses to UITextView's own gestures. Without a map image (offline) the card
/// keeps a pin on a plain background and the place name.
final class MarkdownMapEmbedView: MarkdownRichCardView {
    static let height: CGFloat = 168
    static let captionHeight: CGFloat = 36
    private let mapImage = UIImageView()
    private let placeholder = UIImageView(image: UIImage(systemName: "mappin.circle.fill"))
    private let caption = MarkdownRichCardView.label(12.5, weight: .semibold)
    private let coordinatesLabel = MarkdownRichCardView.label(11, mono: true, color: Geist.muted)
    private let openIcon = UIImageView(image: UIImage(systemName: "arrow.up.right"))
    private let overlay = UIButton(type: .custom)
    private var locations: [MarkdownRichBlocks.Location] = []
    private var snapshotKey: String?
    private var snapshotter: MKMapSnapshotter?

    override init(frame: CGRect) {
        super.init(frame: frame)
        mapImage.contentMode = .scaleAspectFill
        mapImage.clipsToBounds = true
        mapImage.backgroundColor = UIColor(Geist.well)
        placeholder.tintColor = UIColor(Geist.accent)
        placeholder.contentMode = .center
        placeholder.isAccessibilityElement = true
        placeholder.accessibilityLabel = String(localized: "No map image")
        placeholder.accessibilityIdentifier = "markdown_map_placeholder"
        placeholder.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 30, weight: .regular)
        caption.lineBreakMode = .byTruncatingTail
        coordinatesLabel.textAlignment = .right
        openIcon.tintColor = UIColor(Geist.muted)
        openIcon.contentMode = .center
        openIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        [mapImage, placeholder, caption, coordinatesLabel, openIcon, overlay].forEach(addSubview)
        overlay.addTarget(self, action: #selector(open), for: .touchUpInside)
        overlay.isAccessibilityElement = true
        overlay.accessibilityTraits = .button
        overlay.accessibilityHint = String(localized: "Opens in Maps")
        overlay.accessibilityIdentifier = "markdown_map_embed"
    }

    /// The id of the card's tap target (the line card and the frontmatter map differ).
    var buttonIdentifier: String {
        get { overlay.accessibilityIdentifier ?? "" }
        set { overlay.accessibilityIdentifier = newValue }
    }

    func configure(_ locations: [MarkdownRichBlocks.Location]) {
        self.locations = locations
        let named = locations.compactMap(\.label)
        if locations.count > 1 {
            caption.text = String(localized: "\(locations.count) places")
            coordinatesLabel.text = named.prefix(2).joined(separator: ", ")
        } else if let only = locations.first {
            caption.text = only.label ?? String(localized: "Location")
            coordinatesLabel.text = String(format: "%.4f, %.4f", only.latitude, only.longitude)
        }
        overlay.accessibilityLabel = String(localized: "Map") + ", " + (caption.text ?? "")
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let mapHeight = max(0, bounds.height - Self.captionHeight)
        mapImage.frame = CGRect(x: 0, y: 0, width: bounds.width, height: mapHeight)
        placeholder.frame = mapImage.frame
        placeholder.isHidden = mapImage.image != nil
        let right = bounds.width - 32
        let coordinatesWidth = min(150, bounds.width * 0.42)
        caption.frame = CGRect(x: 14, y: mapHeight + 9, width: max(0, right - 14 - coordinatesWidth - 6), height: 18)
        coordinatesLabel.frame = CGRect(x: right - coordinatesWidth, y: mapHeight + 10, width: coordinatesWidth, height: 16)
        openIcon.frame = CGRect(x: bounds.width - 30, y: mapHeight + 6, width: 24, height: 24)
        overlay.frame = bounds
        bringSubviewToFront(overlay)
        renderSnapshot(size: mapImage.bounds.size)
    }

    private var region: MKCoordinateRegion? {
        guard !locations.isEmpty else { return nil }
        if locations.count == 1, let only = locations.first {
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: only.latitude, longitude: only.longitude),
                latitudinalMeters: 900, longitudinalMeters: 900
            )
        }
        let lats = locations.map(\.latitude), lons = locations.map(\.longitude)
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2, longitude: (lons.min()! + lons.max()!) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: min(180, max(0.01, (lats.max()! - lats.min()!) * 1.5)),
            longitudeDelta: min(360, max(0.01, (lons.max()! - lons.min()!) * 1.5))
        )
        return MKCoordinateRegion(center: center, span: span)
    }

    private func renderSnapshot(size: CGSize) {
        guard size.width > 1, size.height > 1, let region else { return }
        #if DEBUG
        // `-VoxDebugMapsOffline`: no map image, as with no network.
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugMapsOffline") { return }
        #endif
        let style = traitCollection.userInterfaceStyle
        let key = "\(locations)|\(Int(size.width))x\(Int(size.height))|\(style.rawValue)"
        guard key != snapshotKey else { return }
        snapshotKey = key
        snapshotter?.cancel()
        let options = MKMapSnapshotter.Options()
        options.region = region
        options.size = size
        options.traitCollection = traitCollection
        options.pointOfInterestFilter = .includingAll
        let snapshotter = MKMapSnapshotter(options: options)
        self.snapshotter = snapshotter
        let pins = locations
        let accent = UIColor(Geist.accent)
        // A failed snapshot (no network) leaves the placeholder and place name.
        snapshotter.start { [weak self] snapshot, _ in
            guard let snapshot else { return }
            let image = UIGraphicsImageRenderer(size: snapshot.image.size).image { _ in
                snapshot.image.draw(at: .zero)
                for pin in pins {
                    let point = snapshot.point(for: CLLocationCoordinate2D(latitude: pin.latitude, longitude: pin.longitude))
                    let dot = CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16)
                    UIColor.white.setFill()
                    UIBezierPath(ovalIn: dot.insetBy(dx: -2.5, dy: -2.5)).fill()
                    accent.setFill()
                    UIBezierPath(ovalIn: dot).fill()
                }
            }
            DispatchQueue.main.async {
                guard let self, self.snapshotKey == key else { return }
                self.mapImage.image = image
                self.placeholder.isHidden = true
            }
        }
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if previous?.userInterfaceStyle != traitCollection.userInterfaceStyle { setNeedsLayout() }
    }

    /// What Maps is asked to show: one item per place, named by its label.
    static func mapItems(for locations: [MarkdownRichBlocks.Location]) -> [MKMapItem] {
        locations.map { location in
            let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)))
            item.name = location.label
            return item
        }
    }

    @objc private func open() {
        let items = Self.mapItems(for: locations)
        guard !items.isEmpty else { return }
        var options: [String: Any] = [:]
        if let region {
            options[MKLaunchOptionsMapCenterKey] = NSValue(mkCoordinate: region.center)
            options[MKLaunchOptionsMapSpanKey] = NSValue(mkCoordinateSpan: region.span)
        }
        MKMapItem.openMaps(with: items, launchOptions: options)
    }

    override func removeFromSuperview() {
        snapshotter?.cancel()
        super.removeFromSuperview()
    }
}

/// YAML frontmatter as Obsidian's Properties panel. Tapping it shows the YAML.
final class MarkdownPropertiesView: MarkdownRichCardView {
    static let headerHeight: CGFloat = 34
    static let rowHeight: CGFloat = 30
    var onTap: (() -> Void)?
    var onToggle: (() -> Void)?
    private(set) var isExpanded = false
    private var rows: [UIView] = []
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
    private let header = MarkdownRichCardView.label(10.5, weight: .semibold, color: Geist.muted)

    static func height(for properties: [MarkdownRichBlocks.Property], expanded: Bool = false) -> CGFloat {
        guard expanded else { return headerHeight }
        return headerHeight + CGFloat(max(properties.count, 1)) * rowHeight + 8
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(Geist.Palette.gray100)
        header.attributedText = NSAttributedString(
            string: String(localized: "PROPERTIES"),
            attributes: [.kern: 0.8, .font: header.font!, .foregroundColor: UIColor(Geist.muted)]
        )
        addSubview(header)
        chevron.tintColor = UIColor(Geist.muted)
        chevron.contentMode = .center
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        addSubview(chevron)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = String(localized: "Expands or collapses the properties")
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "Show YAML")) { [weak self] _ in
                self?.onTap?()
                return true
            }
        ]
        accessibilityIdentifier = "markdown_properties"
    }

    /// Taps on the header row toggle the card; taps on the rows show the YAML.
    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        if gesture.location(in: self).y <= Self.headerHeight {
            onToggle?()
        } else {
            onTap?()
        }
    }

    func configure(_ properties: [MarkdownRichBlocks.Property], expanded: Bool) {
        isExpanded = expanded
        accessibilityValue = expanded ? String(localized: "Expanded") : String(localized: "Collapsed")
        chevron.transform = expanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
        // Collapsed, the header reads as a quiet label over the text, not a
        // bubble; the card's chrome comes back when it opens (#403).
        backgroundColor = expanded ? UIColor(Geist.Palette.gray100) : .clear
        layer.borderWidth = expanded ? 1 : 0
        rows.forEach { $0.removeFromSuperview() }
        rows = properties.map(Self.row(for:))
        rows.forEach(addSubview)
        accessibilityLabel = String(localized: "Properties") + ", " + properties
            .map { "\($0.key): \($0.values.joined(separator: ", "))" }
            .joined(separator: "; ")
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        chevron.bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        if isExpanded {
            header.frame = CGRect(x: 14, y: 10, width: bounds.width - 28 - 24, height: 16)
            chevron.center = CGPoint(x: bounds.width - 14 - 12, y: 18)
        } else {
            // No card: line up with the text (the text container's 5pt
            // line fragment padding) and keep the chevron by the label.
            let width = min(header.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: 16)).width, bounds.width - 5 - 24)
            header.frame = CGRect(x: 5, y: 10, width: width, height: 16)
            chevron.center = CGPoint(x: header.frame.maxX + 12, y: 18)
        }
        for (index, row) in rows.enumerated() {
            row.isHidden = !isExpanded
            row.frame = CGRect(
                x: 14, y: Self.headerHeight + CGFloat(index) * Self.rowHeight,
                width: bounds.width - 28, height: Self.rowHeight
            )
            row.setNeedsLayout()
        }
    }

    private static func row(for property: MarkdownRichBlocks.Property) -> UIView {
        let row = MarkdownPropertyRowView()
        row.key.text = property.key
        row.chips = property.values.map { value in
            let chip = MarkdownRichCardView.label(12.5, color: property.values.count > 1 || property.key == "tags" ? Geist.accentText : Geist.text)
            chip.text = property.key == "tags" && !value.hasPrefix("#") ? "#\(value)" : value
            if property.values.count > 1 || property.key == "tags" {
                chip.backgroundColor = UIColor(Geist.accentSoft)
                chip.layer.cornerRadius = 8
                chip.clipsToBounds = true
                chip.textAlignment = .center
            }
            return chip
        }
        row.chips.forEach(row.addSubview)
        return row
    }
}

private final class MarkdownPropertyRowView: UIView {
    let key = MarkdownRichCardView.label(12.5, mono: true, color: Geist.muted)
    var chips: [UILabel] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(key)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let keyWidth = min(110, bounds.width * 0.32)
        key.frame = CGRect(x: 0, y: 5, width: keyWidth, height: 20)
        var x = keyWidth + 8
        for chip in chips {
            let isPill = chip.backgroundColor != nil
            let width = min(chip.intrinsicContentSize.width + (isPill ? 14 : 0), bounds.width - x)
            guard width > 8 else { chip.isHidden = true; continue }
            chip.isHidden = false
            chip.frame = CGRect(x: x, y: isPill ? 4 : 5, width: width, height: isPill ? 22 : 20)
            x += width + 6
        }
    }
}
