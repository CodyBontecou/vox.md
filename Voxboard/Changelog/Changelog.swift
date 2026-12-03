import Foundation

// MARK: - Model

/// A parsed `CHANGELOG.md` (Keep a Changelog shape). Pure value types, no UI.
struct Changelog: Equatable {
    var releases: [ChangelogRelease]

    /// Releases at or below `version`, newest first.
    func releases(upTo version: String) -> [ChangelogRelease] {
        releases.filter { ChangelogVersion.compare($0.version, version) != .orderedDescending }
    }

    /// Releases newer than `lastSeen` and at or below `current`, newest first.
    /// With no `lastSeen` (a fresh install), only the current version's release.
    func releases(after lastSeen: String?, upTo current: String) -> [ChangelogRelease] {
        guard let lastSeen else {
            return releases.filter { ChangelogVersion.compare($0.version, current) == .orderedSame }
        }
        return releases(upTo: current).filter {
            ChangelogVersion.compare($0.version, lastSeen) == .orderedDescending
        }
    }
}

struct ChangelogRelease: Equatable, Identifiable {
    var version: String
    /// The date as written (`2026-11-21`), if any.
    var date: String?
    var sections: [ChangelogSection]

    var id: String { version }

    var hasMedia: Bool { sections.contains { $0.entries.contains { $0.media != nil } } }

    /// "Nov 21, 2026" for a `YYYY-MM-DD` date, otherwise the raw text.
    var displayDate: String? {
        guard let date else { return nil }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        guard let parsed = parser.date(from: date) else { return date }
        let output = DateFormatter()
        output.timeZone = TimeZone(identifier: "UTC")
        output.dateStyle = .medium
        output.timeStyle = .none
        return output.string(from: parsed)
    }
}

struct ChangelogSection: Equatable {
    enum Kind: Equatable {
        case added, changed, fixed, removed, security, deprecated
        case other(String)

        init(heading: String) {
            switch heading.trimmingCharacters(in: .whitespaces).lowercased() {
            case "added", "new", "new features", "features": self = .added
            case "changed", "improved", "improvements": self = .changed
            case "fixed", "fixes", "bug fixes": self = .fixed
            case "removed": self = .removed
            case "security": self = .security
            case "deprecated": self = .deprecated
            default: self = .other(heading.trimmingCharacters(in: .whitespaces))
            }
        }

        /// Display order: Added, Changed, Fixed, then Removed, Security, Deprecated, others.
        var order: Int {
            switch self {
            case .added: 0
            case .changed: 1
            case .fixed: 2
            case .removed: 3
            case .security: 4
            case .deprecated: 5
            case .other: 6
            }
        }

        var label: String {
            switch self {
            case .added: "Added"
            case .changed: "Changed"
            case .fixed: "Fixed"
            case .removed: "Removed"
            case .security: "Security"
            case .deprecated: "Deprecated"
            case .other(let title): title
            }
        }
    }

    var kind: Kind
    var entries: [ChangelogEntry]
}

struct ChangelogEntry: Equatable {
    var text: String
    var media: ChangelogMedia?
}

struct ChangelogMedia: Equatable {
    enum MediaType: String, Equatable {
        case image, gif, video

        var badge: String {
            switch self {
            case .image: "IMAGE"
            case .gif: "GIF"
            case .video: "VIDEO"
            }
        }

        var noun: String {
            switch self {
            case .image: "image"
            case .gif: "GIF"
            case .video: "video"
            }
        }
    }

    var type: MediaType
    /// Path as written; resolved against the app bundle by its file name.
    var path: String
    var alt: String
    /// The author's default: closed behind a "Show video" toggle.
    var collapsed: Bool
    /// Width / height, if given.
    var aspect: Double?
    var duration: String?
}

// MARK: - Version comparison

enum ChangelogVersion {
    /// Numeric dotted-version comparison: "2.10" > "2.8", "3.0" == "3.0.0".
    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = components(lhs), b = components(rhs)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x < y { return .orderedAscending }
            if x > y { return .orderedDescending }
        }
        return .orderedSame
    }

    private static func components(_ version: String) -> [Int] {
        version
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            .split(separator: ".")
            .map { part in Int(part.prefix { $0.isNumber }) ?? 0 }
    }
}

// MARK: - Parser

/// Parses Keep a Changelog markdown. Never throws: unknown or malformed lines are ignored.
enum ChangelogParser {
    static func parse(_ markdown: String) -> Changelog {
        var releases: [ChangelogRelease] = []
        var current: ChangelogRelease?
        var skippingRelease = false
        var sectionKind: ChangelogSection.Kind?
        var sections: [ChangelogSection] = []
        var entry: ChangelogEntry?
        var inFence = false

        func flushEntry() {
            guard let finished = entry else { return }
            entry = nil
            let text = displayText(finished.text)
            guard !text.isEmpty, let kind = sectionKind else { return }
            let cleaned = ChangelogEntry(text: text, media: finished.media)
            if let index = sections.firstIndex(where: { $0.kind == kind }) {
                sections[index].entries.append(cleaned)
            } else {
                sections.append(ChangelogSection(kind: kind, entries: [cleaned]))
            }
        }

        func flushRelease() {
            flushEntry()
            if var release = current {
                release.sections = sections
                    .enumerated()
                    .sorted { ($0.element.kind.order, $0.offset) < ($1.element.kind.order, $1.offset) }
                    .map(\.element)
                if !release.sections.isEmpty { releases.append(release) }
            }
            current = nil
            sections = []
            sectionKind = nil
        }

        for rawLine in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = rawLine.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") { inFence.toggle(); continue }
            if inFence { continue }

            if trimmed.hasPrefix("## ") && !trimmed.hasPrefix("### ") {
                flushRelease()
                guard let header = parseVersionHeader(String(trimmed.dropFirst(3))) else {
                    skippingRelease = true
                    continue
                }
                // The bundled changelogs have no Unreleased section (scripts/check-changelog-versions.py
                // rejects one); a stray one is still never shown.
                skippingRelease = header.version.lowercased() == "unreleased"
                if !skippingRelease {
                    current = ChangelogRelease(version: header.version, date: header.date, sections: [])
                }
                continue
            }
            if trimmed.hasPrefix("# ") && !trimmed.hasPrefix("## ") {
                flushRelease()
                skippingRelease = true
                continue
            }
            guard !skippingRelease, current != nil else { continue }

            if trimmed.hasPrefix("### ") {
                flushEntry()
                sectionKind = ChangelogSection.Kind(heading: String(trimmed.dropFirst(4)))
                continue
            }
            guard sectionKind != nil else { continue }

            let isIndented = line.first == " "
            if !isIndented, trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                flushEntry()
                entry = ChangelogEntry(text: String(trimmed.dropFirst(2)), media: nil)
                continue
            }
            if trimmed.isEmpty {
                continue
            }
            guard entry != nil else { continue }
            if trimmed.hasPrefix("!["), let media = parseMedia(trimmed) {
                if entry?.media == nil { entry?.media = media }
                continue
            }
            if isIndented {
                // A wrapped continuation line of the same bullet.
                entry?.text += " " + trimmed
            } else {
                flushEntry()
            }
        }
        flushRelease()
        return Changelog(releases: releases)
    }

    // MARK: Pieces

    /// `[3.0.4] - 2026-11-21`, `3.0.4 - 2026-11-21`, `[3.0.4]`, `[Unreleased]`.
    static func parseVersionHeader(_ text: String) -> (version: String, date: String?)? {
        var rest = text.trimmingCharacters(in: .whitespaces)
        var version: String
        if rest.hasPrefix("[") {
            guard let close = rest.firstIndex(of: "]") else { return nil }
            version = String(rest[rest.index(after: rest.startIndex)..<close])
            rest = String(rest[rest.index(after: close)...])
            // Drop a reference-link target: `[1.0](https://…)`.
            if rest.hasPrefix("("), let end = rest.firstIndex(of: ")") {
                rest = String(rest[rest.index(after: end)...])
            }
        } else {
            let parts = rest.split(separator: " ", maxSplits: 1)
            guard let first = parts.first else { return nil }
            version = String(first)
            rest = parts.count > 1 ? String(parts[1]) : ""
        }
        version = version.trimmingCharacters(in: .whitespaces)
        guard !version.isEmpty else { return nil }
        if version.lowercased() != "unreleased" {
            let stripped = version.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            guard stripped.first?.isNumber == true else { return nil }
            version = stripped
        }
        let date = rest
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-–— "))
            .trimmingCharacters(in: .whitespaces)
        return (version, date.isEmpty ? nil : date)
    }

    /// `![alt](path "flags")` → media. Returns nil for anything else.
    static func parseMedia(_ line: String) -> ChangelogMedia? {
        guard line.hasPrefix("!["),
              let altEnd = line.range(of: "]("),
              line.hasSuffix(")") else { return nil }
        let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<altEnd.lowerBound])
        var inner = String(line[altEnd.upperBound..<line.index(before: line.endIndex)])
            .trimmingCharacters(in: .whitespaces)
        var flags: [String] = []
        if let quote = inner.firstIndex(of: "\"") {
            let title = inner[inner.index(after: quote)...].replacingOccurrences(of: "\"", with: "")
            flags = title.split(separator: " ").map { String($0).lowercased() }
            inner = String(inner[..<quote]).trimmingCharacters(in: .whitespaces)
        }
        let path = inner.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        guard !path.isEmpty else { return nil }

        var type: ChangelogMedia.MediaType?
        var collapsed = false
        var aspect: Double?
        var duration: String?
        for flag in flags {
            switch flag {
            case "image": type = .image
            case "gif": type = .gif
            case "video": type = .video
            case "collapsed": collapsed = true
            default:
                if flag.hasPrefix("aspect=") {
                    aspect = parseAspect(String(flag.dropFirst("aspect=".count)))
                } else if flag.hasPrefix("duration=") {
                    let value = String(flag.dropFirst("duration=".count))
                    duration = value.isEmpty ? nil : value
                }
            }
        }
        if type == nil {
            switch (path as NSString).pathExtension.lowercased() {
            case "gif": type = .gif
            case "mp4", "mov", "m4v": type = .video
            default: type = .image
            }
        }
        return ChangelogMedia(
            type: type ?? .image,
            path: path,
            alt: displayText(alt),
            collapsed: collapsed,
            aspect: aspect,
            duration: duration
        )
    }

    private static func parseAspect(_ text: String) -> Double? {
        let parts = text.split(whereSeparator: { $0 == ":" || $0 == "/" || $0 == "x" })
        if parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]), w > 0, h > 0 {
            return w / h
        }
        if let value = Double(text), value > 0 { return value }
        return nil
    }

    /// Plain display text: drops PR/issue refs like ` (#452)`, link URLs, inline-code
    /// backticks and emphasis markers.
    static func displayText(_ text: String) -> String {
        var result = text
        // Links: [text](url) → text (images are handled separately).
        result = result.replacingOccurrences(
            of: #"(?<!!)\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression
        )
        // PR / issue references: " (#452)", " (#452, #460)", " ([#452])".
        result = result.replacingOccurrences(
            of: #"\s*\(\s*\[?#\d+\]?(\s*,\s*\[?#\d+\]?)*\s*\)"#, with: "", options: .regularExpression
        )
        // Inline code and emphasis.
        result = result.replacingOccurrences(of: "`", with: "")
        result = result.replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: #"__(.+?)__"#, with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Loading

enum ChangelogLoader {
    /// `CHANGELOG.<lang>.md` for the first preferred language that has one, else `CHANGELOG.md`.
    static func load(
        bundle: Bundle = .main,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> Changelog {
        for name in resourceNames(preferredLanguages: preferredLanguages) {
            if let url = bundle.url(forResource: name, withExtension: "md"),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                let changelog = ChangelogParser.parse(text)
                if !changelog.releases.isEmpty { return changelog }
            }
        }
        return Changelog(releases: [])
    }

    /// e.g. ["pt-BR", "de"] → ["CHANGELOG.pt-BR", "CHANGELOG.pt", "CHANGELOG.de", "CHANGELOG"].
    static func resourceNames(preferredLanguages: [String]) -> [String] {
        var names: [String] = []
        for language in preferredLanguages {
            let parts = language.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
            guard let code = parts.first?.lowercased(), !code.isEmpty else { continue }
            if code == "en" { break }
            var candidates: [String] = []
            if parts.count > 1 { candidates.append("CHANGELOG.\(code)-\(parts[1...].joined(separator: "-"))") }
            if parts.count > 2 { candidates.append("CHANGELOG.\(code)-\(parts[1])") }
            candidates.append("CHANGELOG.\(code)")
            for candidate in candidates where !names.contains(candidate) { names.append(candidate) }
        }
        names.append("CHANGELOG")
        return names
    }

    /// Bundle resources are flattened, so the media path resolves by file name.
    static func mediaURL(for media: ChangelogMedia, bundle: Bundle = .main) -> URL? {
        let fileName = (media.path as NSString).lastPathComponent
        let name = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        if let url = bundle.url(forResource: name, withExtension: ext) { return url }
        let directory = (media.path as NSString).deletingLastPathComponent
        if !directory.isEmpty, let url = bundle.url(forResource: name, withExtension: ext, subdirectory: directory) {
            return url
        }
        return nil
    }
}
