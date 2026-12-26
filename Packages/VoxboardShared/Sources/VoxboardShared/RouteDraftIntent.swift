import Foundation
import VoxboardCaptureCore

// The on-device model is unreliable at the small decisions in a Route (it
// appends when asked to prepend, puts every token in a path, fills entry text
// nobody asked for). Those decisions come from the person's own words, so this
// pre-pass reads the description and overrides the model's guesses where the
// words are clear (#501). It never invents settings the words don't support.

public enum RouteDraftIntent {
    public struct Result: Equatable, Sendable {
        public var delivery: RouteDraftDelivery
        public var processing: RouteDraftProcessing
    }

    /// `current` is set when editing: with no cue in the words, the model's
    /// answer (the full settings after the change) stays.
    public static func refine(
        description: String,
        delivery: RouteDraftDelivery,
        processing: RouteDraftProcessing,
        current: Bool
    ) -> Result {
        let text = description.lowercased()
        var d = delivery
        var p = processing

        // Describing a new Route: the words decide the note, path and entry text.
        // Editing: the Route's own settings stay unless the words clearly ask
        // for a change (a heading, top or bottom, only some properties).
        if !current {
            refineNote(description: description, text: text, delivery: &d)
            refinePeriod(text: text, delivery: &d)
            refinePath(text: text, delivery: &d)
            if !hasEntryTextCue(text) {
                d.entryPrefix = ""
                d.entrySuffix = ""
            }
        }
        refinePlacement(description: description, text: text, delivery: &d, current: current)
        refineProperties(text: text, processing: &p, current: current)
        return Result(delivery: d, processing: p)
    }

    // MARK: Note

    /// A note named after a preposition ("to Inbox.md", "in Todo.md") or called
    /// an existing note, with nothing that says each capture is its own note.
    private static func refineNote(description: String, text: String, delivery d: inout RouteDraftDelivery) {
        guard let named = namedNote(in: description) else { return }
        if !containsAny(text, ["existing note", "existing file"]),
           containsAny(text, newNoteWords) || containsAny(text, periodWords) || containsAny(text, ["e.g.", "for example", "such as", "like "]) {
            return
        }
        d.noteKind = .existingNote
        d.notePath = named
    }

    private static let newNoteWords = ["new note", "own note", "separate note", "one note per", "a note per", "note for each", "notes under", "new file", "as a note", " as ", "each ", "every ", " per "]
    private static let periodWords = ["daily", "weekly", "monthly", "quarterly", "yearly"]

    /// A `Something.md` name in the words that follows "to", "into", "in",
    /// "inside" or "existing note", or is quoted. Names with spaces need quotes.
    static func namedNote(in description: String) -> String? {
        let patterns = [
            #"[\"“']([^\"”'\n]+\.md)[\"”']"#,
            #"(?:existing\s+(?:note|file)|\bto|\binto|\bin|\binside|\bwithin|\bat)\s+(?:my\s+|the\s+)?(?:note\s+|file\s+)?([\w\-./]+\.md)\b"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(description.startIndex..., in: description)
            if let match = regex.firstMatch(in: description, range: range),
               let r = Range(match.range(at: 1), in: description) {
                return String(description[r])
            }
        }
        return nil
    }

    /// "one note per day", "weekly notes" mean a rolling note.
    private static func refinePeriod(text: String, delivery d: inout RouteDraftDelivery) {
        guard d.noteKind != .existingNote else { return }
        let periods: [(CaptureRollingPeriod, [String])] = [
            (.daily, ["per day", "each day", "every day", "daily", "a day"]),
            (.weekly, ["per week", "each week", "every week", "weekly", "a week"]),
            (.monthly, ["per month", "each month", "every month", "monthly", "a month"]),
            (.quarterly, ["per quarter", "each quarter", "quarterly"]),
            (.yearly, ["per year", "each year", "every year", "yearly", "annual"]),
        ]
        guard let match = periods.first(where: { containsAny(text, $0.1) }) else { return }
        d.noteKind = .rollingNote
        d.rollingPeriod = match.0
    }

    // MARK: Placement

    private static func refinePlacement(description: String, text: String, delivery d: inout RouteDraftDelivery, current: Bool) {
        if let heading = headingTitle(in: description) {
            d.placementKind = .beneathHeading
            d.headingTitle = heading
            d.headingLevel = 0
            d.createMissingHeading = true
            d.headingPosition = containsAny(text, ["top of the section", "top of that section", "newest first", "newest at the top", "at the top"]) ? .top : .bottom
            return
        }
        let top = containsAny(text, ["newest at the top", "newest first", "at the top", "top of the note", "to the top", "latest first", "prepend", "most recent first", "reverse chronological", "start of the note", "beginning of the note"])
        let bottom = containsAny(text, ["at the bottom", "end of the note", "append", "oldest first"])
        if top, !bottom {
            d.placementKind = .prepend
        } else if bottom || !current {
            d.placementKind = .append
        }
        if !current, d.placementKind != .beneathHeading { d.headingTitle = "" }
    }

    /// "under the heading Tasks", "beneath the Ideas heading", `under "Notes"`.
    static func headingTitle(in description: String) -> String? {
        let patterns = [
            #"(?:under|beneath|below|in|within)\s+(?:the\s+)?(?:heading|section|header)\s+[\"“'‘]?([^\"”'’.,;\n]+?)[\"”'’]?(?=\s+(?:in|of|inside|at|with|and|on|from)\b|[.,;\n]|$)"#,
            #"(?:under|beneath|below)\s+(?:the\s+)?[\"“']([^\"”']+)[\"”']\s+(?:heading|section|header)"#,
            #"(?:under|beneath|below)\s+(?:the\s+)?([A-Za-z0-9][\w\- ]*?)\s+(?:heading|section|header)\b"#,
            #"(?:under|beneath|below)\s+(?:the\s+)?[\"“']([^\"”']+)[\"”']"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(description.startIndex..., in: description)
            guard let match = regex.firstMatch(in: description, range: range), match.numberOfRanges > 1,
                  let r = Range(match.range(at: 1), in: description) else { continue }
            let title = String(description[r]).trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespaces))
            if !title.isEmpty, title.count <= 60 { return title }
        }
        return nil
    }

    // MARK: Path

    /// New and rolling note paths keep the folder and a short name; the model
    /// tends to list every token it knows.
    private static func refinePath(text: String, delivery d: inout RouteDraftDelivery) {
        guard d.noteKind != .existingNote else { return }
        var path = d.notePath.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.hasPrefix("/") { path.removeFirst() }
        let ns = path as NSString
        var folder = ns.deletingLastPathComponent
        let file = ns.lastPathComponent
        if folder == "." { folder = "" }
        // A folder is only literal text; tokens in it are the model's noise.
        folder = folder.split(separator: "/").map { strip(String($0)) }.filter { !$0.isEmpty }.joined(separator: "/")
        let ext = (file as NSString).pathExtension.isEmpty ? "md" : (file as NSString).pathExtension
        let stem = (file as NSString).deletingPathExtension
        let mentionsTitle = containsAny(text, ["title"])
        let found = distinctTokens(in: stem)
        var literal = strip(stem)
        if d.noteKind == .rollingNote {
            // "daily" or "weekly" in the name repeats what {period} already does.
            let periodWords: Set<String> = ["daily", "weekly", "monthly", "quarterly", "yearly", "period", "day", "week", "month", "quarter", "year"]
            literal = literal.split(separator: " ").filter { !periodWords.contains($0.lowercased()) }.joined(separator: " ")
        }
        let prefix = folder.isEmpty ? "" : folder + "/"
        switch d.noteKind {
        case .rollingNote:
            d.notePath = prefix + (literal.isEmpty ? "{period}" : literal + " {period}") + "." + ext
        case .newNote:
            if found.count > 2 || found.isEmpty && literal.isEmpty || !found.allSatisfy({ allowedNew.contains($0) }) {
                let fileStem = mentionsTitle ? "{date} {title}" : "{date} {time}"
                d.notePath = prefix + (literal.isEmpty ? fileStem : literal + " " + fileStem) + "." + ext
            } else {
                d.notePath = prefix + (stem.trimmingCharacters(in: .whitespaces).isEmpty ? "{date}" : stem) + "." + ext
            }
        case .existingNote:
            break
        }
    }

    private static let allowedNew: Set<String> = ["{date}", "{time}", "{timestamp}", "{title}", "{id8}", "{year}", "{month}", "{day}", "{week}"]

    private static func strip(_ s: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\{[A-Za-z0-9_]+\}"#) else { return s }
        let out = regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: " ")
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func distinctTokens(in s: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\{[A-Za-z0-9_]+\}"#) else { return [] }
        var out: [String] = []
        for m in regex.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            if let r = Range(m.range, in: s), !out.contains(String(s[r])) { out.append(String(s[r])) }
        }
        return out
    }

    // MARK: Entry text and properties

    private static func hasEntryTextCue(_ text: String) -> Bool {
        containsAny(text, ["prefix", "suffix", "timestamp", "time stamp", "with the time", "with the date", "with a time", "with a date", "separator", "divider", "bullet", "blockquote", "before each", "after each", "each entry", "every entry", "{", "heading for each", "horizontal rule", "source", "location"])
    }

    private static let propertyWords: [(word: String, property: ExportYAMLProperty)] = [
        ("id", .id), ("text", .text), ("date", .date), ("duration", .duration),
        ("modelused", .modelUsed), ("model", .modelUsed), ("language", .language),
    ]

    private static func refineProperties(text: String, processing p: inout RouteDraftProcessing, current: Bool) {
        let words = Set(text.split { !($0.isLetter || $0.isNumber) }.map(String.init))
        let mentioned = propertyWords.filter { words.contains($0.word) }.map(\.property)
        let restrictive = words.contains("only") || words.contains("just")
        let aboutProperties = words.contains("property") || words.contains("properties") || words.contains("fields") || words.contains("frontmatter") || words.contains("metadata")
        if restrictive, aboutProperties, !mentioned.isEmpty {
            p.yamlProperties = Array(Set(mentioned))
        } else if !current, mentioned.isEmpty || !aboutProperties {
            // Nobody listed properties: an empty list means all six.
            p.yamlProperties = []
        }
    }

    private static func containsAny(_ text: String, _ needles: [String]) -> Bool {
        needles.contains { text.contains($0) }
    }
}
