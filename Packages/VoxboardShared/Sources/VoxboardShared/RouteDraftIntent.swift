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

    /// `current` is the Route being edited. An edit starts from that Route and
    /// takes a setting from the model only when the words ask about it, so a
    /// wrong or sloppy answer can't change what nobody mentioned. A new Route
    /// takes the model's answer, corrected by the words.
    public static func refine(
        description: String,
        delivery: RouteDraftDelivery,
        processing: RouteDraftProcessing,
        current: PortableRoute?
    ) -> Result {
        let text = description.lowercased()
        var d = delivery
        var p = processing
        let editing = current != nil

        if let current {
            (d, p) = baseline(
                current: current, text: text, modelDelivery: delivery, modelProcessing: processing,
                description: description
            )
        } else {
            refineNote(description: description, text: text, delivery: &d)
            refinePeriod(text: text, delivery: &d)
            refinePath(text: text, delivery: &d)
            if !hasEntryTextCue(text) {
                d.entryPrefix = ""
                d.entrySuffix = ""
            }
        }
        refinePlacement(description: description, text: text, delivery: &d, current: editing)
        refineProperties(text: text, processing: &p, current: editing)
        refineAudio(text: text, processing: &p)
        return Result(delivery: d, processing: p)
    }

    // MARK: Editing

    /// The Route's own settings, with the model's value for each group of
    /// settings the words mention.
    private static func baseline(
        current: PortableRoute,
        text: String,
        modelDelivery m: RouteDraftDelivery,
        modelProcessing mp: RouteDraftProcessing,
        description: String
    ) -> (RouteDraftDelivery, RouteDraftProcessing) {
        var d = RouteDraftDelivery(route: current)
        var p = RouteDraftProcessing(route: current)

        if containsAny(text, ["rename", "call it", "call the route", "name it", "name the route", "route name", "new name"]) {
            d.name = m.name
        }
        if containsAny(text, ["emoji", "icon"]) { d.emoji = m.emoji }
        let text = text.replacingOccurrences(of: "attachments folder", with: "").replacingOccurrences(of: "attachment folder", with: "")
        if containsAny(text, ["new note", "existing note", "rolling", "folder", "path", "file name", "filename", ".md", "per day", "each day", "every day", "daily", "weekly", "monthly", "quarterly", "yearly", "per week", "per month", "one note"]) {
            d.noteKind = m.noteKind
            d.notePath = m.notePath
            d.rollingPeriod = m.rollingPeriod
            refineNote(description: description, text: text, delivery: &d)
            refinePeriod(text: text, delivery: &d)
            refinePath(text: text, delivery: &d)
        }
        if hasEntryTextCue(text) {
            d.entryPrefix = m.entryPrefix
            d.entrySuffix = m.entrySuffix
        }

        if containsAny(text, ["audio only", "no transcript", "without a transcript", "without transcript", "don't transcribe", "do not transcribe", "not transcribe"]) {
            p.transcriptionEnabled = false
        } else if containsAny(text, ["add a transcript", "with a transcript", "with transcript", "transcribe it", "transcribe the", "turn on transcri"]) {
            p.transcriptionEnabled = true
        }
        if containsAny(text, ["as spoken", "no processing", "without processing", "keep my words", "verbatim", "raw transcript", "no cleanup", "don't clean", "do not clean", "kept as captured"]) {
            p.processingMode = .none
        } else if containsAny(text, ["meeting notes", "meeting summary"]) {
            p.processingMode = .meetingNotes
        } else if containsAny(text, ["checklist", "to-do", "todo", "task list"]) {
            p.processingMode = .todoList
        } else if containsAny(text, ["clean up", "clean prose", "cleanup", "punctuation"]) {
            p.processingMode = .clean
        } else if containsAny(text, ["custom instruction", "custom processing", "instruction:", "rewrite it", "summarize", "summarise", "translate"]) {
            p.processingMode = mp.processingMode
            p.customInstruction = mp.customInstruction
        }
        if containsAny(text, ["speaker", "diariz", "who said"]) {
            p.speakerDiarizationEnabled = mp.speakerDiarizationEnabled
        }
        if containsAny(text, ["frontmatter", "property", "properties", "metadata", "inline field"]) {
            p.frontmatter = mp.frontmatter
            p.metadataScope = mp.metadataScope
        }
        if containsAny(text, ["embed", "player"]) {
            p.embedAudioInMarkdown = mp.embedAudioInMarkdown
            p.audioEmbedPlacement = mp.audioEmbedPlacement
        }
        return (d, p)
    }

    // MARK: Audio

    /// Quality and keeping audio come from the words. Asking for better audio
    /// implies keeping it, since the quality has no other use.
    private static func refineAudio(text: String, processing p: inout RouteDraftProcessing) {
        var askedForQuality = false
        if containsAny(text, ["lossless", "apple lossless", "alac"]) {
            p.recordingQuality = .lossless
            askedForQuality = true
        } else if containsAny(text, ["high quality", "high-quality", "highest quality", "better quality", "better audio", "high fidelity", "hi-fi"]) {
            p.recordingQuality = .high
            askedForQuality = true
        } else if containsAny(text, ["speech quality", "small files", "smaller files", "low quality"]) {
            p.recordingQuality = .speech
        }
        let discard = containsAny(text, ["don't keep the audio", "do not keep the audio", "don't keep audio", "do not keep audio", "discard the audio", "delete the audio", "no audio", "without the audio", "without audio", "don't save the audio", "do not save the audio"])
        let keep = containsAny(text, ["keep the audio", "keep audio", "save the audio", "save audio", "keep the recording", "keep recordings", "audio file", "audio saved", "keep the original audio"])
        if discard {
            p.audioSaveMode = .off
        } else if (keep || askedForQuality), p.audioSaveMode == .off {
            p.audioSaveMode = .alongsideTranscript
        }
    }

    // MARK: Note

    /// A note named after a preposition ("to Inbox.md", "in Todo.md") or called
    /// an existing note, with nothing that says each capture is its own note.
    private static func refineNote(description: String, text: String, delivery d: inout RouteDraftDelivery) {
        guard let named = namedNote(in: description) else { return }
        if !containsAny(text, ["existing note", "existing file"]),
           containsAny(text, newNoteWords) || containsAny(text, periodWords) || containsAny(text, ["e.g.", "for example", "such as", ", like "]) {
            return
        }
        d.noteKind = .existingNote
        d.notePath = named
    }

    private static let newNoteWords = ["new note", "own note", "separate note", "one note per", "a note per", "note for each", "notes under", "new file", "as a note"]
    private static let periodWords = ["daily", "weekly", "monthly", "quarterly", "yearly"]

    /// A `Something.md` name in the words that follows "to", "into", "in",
    /// "inside" or "existing note", or is quoted. Names with spaces need quotes.
    static func namedNote(in description: String) -> String? {
        let patterns = [
            #"(?:\bto|\binto|\bin|\binside|\bwithin|\bat)\s+(?:my\s+|the\s+)?(?:note\s+|file\s+)?[\"“']([^\"”'\n]+\.md)[\"”']"#,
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
        // "Put the audio player at the top" is about the player, not where entries go.
        let text = withoutAudioClauses(text)
        let top = containsAny(text, ["newest at the top", "newest first", "at the top", "top of the note", "to the top", "latest first", "prepend", "most recent first", "reverse chronological", "start of the note", "beginning of the note"])
        let bottom = containsAny(text, ["at the bottom", "end of the note", "append", "oldest first"])
        if top, !bottom {
            d.placementKind = .prepend
        } else if bottom || !current {
            d.placementKind = .append
        }
        if !current, d.placementKind != .beneathHeading { d.headingTitle = "" }
    }

    /// The words minus every clause that talks about audio, a player or an embed.
    private static func withoutAudioClauses(_ text: String) -> String {
        let clauses = text.replacingOccurrences(of: " and ", with: ",")
            .split(whereSeparator: { ",.;\n".contains($0) })
        return clauses.filter { !containsAny(String($0), ["audio", "player", "embed", "recording"]) }
            .joined(separator: ", ")
    }

    /// "under the heading Tasks", "beneath the Ideas heading", `under "Notes"`.
    public static func headingTitle(in description: String) -> String? {
        let patterns = [
            #"(?:under|beneath|below|in|within)\s+(?:the\s+|a\s+|an\s+|my\s+)?(?:heading|section|header)\s+(?:called\s+|named\s+|titled\s+)?[\"“'‘]?([^\"”'’.,;\n]+?)[\"”'’]?(?=\s+(?:in|of|inside|at|with|and|on|from)\b|[.,;\n]|$)"#,
            #"(?:under|beneath|below)\s+(?:the\s+|a\s+|an\s+|my\s+)?[\"“']([^\"”']+)[\"”']\s+(?:heading|section|header)"#,
            #"(?:under|beneath|below)\s+(?:the\s+|a\s+|an\s+|my\s+)?([A-Za-z0-9][\w\- ]*?)\s+(?:heading|section|header)\b"#,
            #"(?:under|beneath|below)\s+(?:the\s+)?[\"“']([^\"”']+)[\"”']"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(description.startIndex..., in: description)
            guard let match = regex.firstMatch(in: description, range: range), match.numberOfRanges > 1,
                  let r = Range(match.range(at: 1), in: description) else { continue }
            let title = String(description[r]).trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespaces))
            if !title.isEmpty, title.count <= 60, !["a", "an", "the", "my", "our", "called", "named"].contains(title.lowercased()) { return title }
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
