import Foundation
import VoxboardCaptureCore

// A Route described in words (#501). The on-device model fills the plain
// `RouteDraftDelivery` and `RouteDraftProcessing` values (the app mirrors them
// as `@Generable` types, because this package stays FoundationModels-free).
// `RouteDraftBuilder` turns them into a `PortableRoute`, correcting what it
// safely can, rejecting what it can't, and running the same validation as a
// Route link. Nothing here saves anything: the result goes to the import sheet.

/// How a described Route picks its note.
public enum RouteDraftNoteKind: String, Codable, CaseIterable, Sendable {
    case newNote
    case rollingNote
    case existingNote
}

public enum RouteDraftPlacementKind: String, Codable, CaseIterable, Sendable {
    case append
    case prepend
    case beneathHeading
}

public struct RouteDraftProperty: Codable, Equatable, Sendable {
    public var key: String
    public var value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

/// Stage 1: the Route's name and where its notes go.
public struct RouteDraftDelivery: Equatable, Sendable {
    public var name: String
    public var emoji: String
    public var noteKind: RouteDraftNoteKind
    /// A path template for new and rolling notes; the note's path for an existing note.
    public var notePath: String
    public var rollingPeriod: CaptureRollingPeriod
    public var placementKind: RouteDraftPlacementKind
    public var headingTitle: String
    /// 0 matches a heading of any level.
    public var headingLevel: Int
    public var headingPosition: CaptureHeadingPosition
    public var createMissingHeading: Bool
    public var entryPrefix: String
    public var entrySuffix: String
    public var attachmentsFolderName: String

    public init(
        name: String,
        emoji: String = "",
        noteKind: RouteDraftNoteKind = .newNote,
        notePath: String = "{date}.md",
        rollingPeriod: CaptureRollingPeriod = .daily,
        placementKind: RouteDraftPlacementKind = .append,
        headingTitle: String = "",
        headingLevel: Int = 0,
        headingPosition: CaptureHeadingPosition = .bottom,
        createMissingHeading: Bool = true,
        entryPrefix: String = "",
        entrySuffix: String = "",
        attachmentsFolderName: String = "attachments"
    ) {
        self.name = name
        self.emoji = emoji
        self.noteKind = noteKind
        self.notePath = notePath
        self.rollingPeriod = rollingPeriod
        self.placementKind = placementKind
        self.headingTitle = headingTitle
        self.headingLevel = headingLevel
        self.headingPosition = headingPosition
        self.createMissingHeading = createMissingHeading
        self.entryPrefix = entryPrefix
        self.entrySuffix = entrySuffix
        self.attachmentsFolderName = attachmentsFolderName
    }

    /// The delivery settings of an existing Route, for the edit prompt.
    public init(route: PortableRoute) {
        let destination = route.destination ?? PortableRouteDestination(noteTarget: .newNote(pathTemplate: "{date}.md"))
        var kind = RouteDraftNoteKind.newNote
        var path = ""
        var period = CaptureRollingPeriod.daily
        switch destination.noteTarget {
        case .newNote(let template):
            path = template
        case .rollingNote(let template, let rolling):
            kind = .rollingNote
            path = template
            period = rolling
        case .existingNote(let relativePath):
            kind = .existingNote
            path = relativePath
        }
        var placement = RouteDraftPlacementKind.append
        var title = ""
        var level = 0
        var position = CaptureHeadingPosition.bottom
        var create = true
        switch destination.placement {
        case .append:
            break
        case .prepend:
            placement = .prepend
        case .beneathHeading(let selector, let missing, let headingPosition):
            placement = .beneathHeading
            title = selector.title
            level = selector.level ?? 0
            position = headingPosition
            create = missing == .create
        }
        self.init(
            name: route.route.name,
            emoji: route.route.emoji ?? "",
            noteKind: kind,
            notePath: path,
            rollingPeriod: period,
            placementKind: placement,
            headingTitle: title,
            headingLevel: level,
            headingPosition: position,
            createMissingHeading: create,
            entryPrefix: destination.entryPrefix,
            entrySuffix: destination.entrySuffix,
            attachmentsFolderName: destination.attachmentsFolderName
        )
    }
}

/// Stage 2: how audio is recorded and kept, and how the transcript is processed.
public struct RouteDraftProcessing: Equatable, Sendable {
    public var recordingQuality: RecordingQuality
    public var transcriptionEnabled: Bool
    public var audioSaveMode: CapturePresetAudioSaveMode
    public var embedAudioInMarkdown: Bool
    public var audioEmbedPlacement: CapturePresetAudioEmbedPlacement
    public var processingMode: CapturePresetProcessingMode
    /// Used only with `.custom`.
    public var customInstruction: String
    public var speakerDiarizationEnabled: Bool
    public var metadataScope: CapturePresetMetadataScope
    public var frontmatter: [RouteDraftProperty]
    /// Empty means all six properties.
    public var yamlProperties: [ExportYAMLProperty]
    public var includeTranscriptInBody: Bool
    public var transcriptPropertyName: String

    public init(
        recordingQuality: RecordingQuality = .speech,
        transcriptionEnabled: Bool = true,
        audioSaveMode: CapturePresetAudioSaveMode = .off,
        embedAudioInMarkdown: Bool = false,
        audioEmbedPlacement: CapturePresetAudioEmbedPlacement = .bottom,
        processingMode: CapturePresetProcessingMode = .clean,
        customInstruction: String = "",
        speakerDiarizationEnabled: Bool = false,
        metadataScope: CapturePresetMetadataScope = .document,
        frontmatter: [RouteDraftProperty] = [],
        yamlProperties: [ExportYAMLProperty] = [],
        includeTranscriptInBody: Bool = true,
        transcriptPropertyName: String = ""
    ) {
        self.recordingQuality = recordingQuality
        self.transcriptionEnabled = transcriptionEnabled
        self.audioSaveMode = audioSaveMode
        self.embedAudioInMarkdown = embedAudioInMarkdown
        self.audioEmbedPlacement = audioEmbedPlacement
        self.processingMode = processingMode
        self.customInstruction = customInstruction
        self.speakerDiarizationEnabled = speakerDiarizationEnabled
        self.metadataScope = metadataScope
        self.frontmatter = frontmatter
        self.yamlProperties = yamlProperties
        self.includeTranscriptInBody = includeTranscriptInBody
        self.transcriptPropertyName = transcriptPropertyName
    }

    /// The processing settings of an existing Route, for the edit prompt.
    public init(route: PortableRoute) {
        let policy = route.route
        self.init(
            recordingQuality: policy.recordingQuality ?? .speech,
            transcriptionEnabled: policy.transcriptionEnabled,
            audioSaveMode: policy.audioSaveMode,
            embedAudioInMarkdown: policy.embedAudioInMarkdown,
            audioEmbedPlacement: policy.audioEmbedPlacement,
            processingMode: policy.captureProcessingEnabled ? policy.postProcessingMode : .none,
            customInstruction: policy.customPostProcessingInstruction,
            speakerDiarizationEnabled: policy.speakerDiarizationEnabled,
            metadataScope: policy.metadataScope,
            frontmatter: policy.staticFrontmatter.sorted { $0.key < $1.key }
                .map { RouteDraftProperty(key: $0.key, value: $0.value) },
            yamlProperties: policy.yamlProperties,
            includeTranscriptInBody: policy.includeTranscriptInBody,
            transcriptPropertyName: policy.transcriptPropertyName
        )
    }
}

public enum RouteDraftError: Error, Equatable, LocalizedError, Sendable {
    case emptyDescription
    /// The generated Route broke a rule that can't be corrected safely.
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .emptyDescription:
            return String(localized: "Describe the Route you want first.")
        case .invalid(let reason):
            return String(localized: "The generated Route can't be used: \(reason) Try describing it again.")
        }
    }
}

/// A validated Route ready for the import sheet.
public struct RouteDraft: Equatable, Sendable {
    public var route: PortableRoute
    /// What the builder changed to make the model's output valid.
    public var corrections: [String]
    /// What the person should know before importing it.
    public var notes: [String]

    public init(route: PortableRoute, corrections: [String] = [], notes: [String] = []) {
        self.route = route
        self.corrections = corrections
        self.notes = notes
    }

    /// The Route link payload, which also enforces the link size limit.
    public func payload() throws -> String {
        try PortableRouteCodec.encode(route)
    }
}

public enum RouteDraftBuilder {
    public static let defaultAttachmentsFolder = "attachments"

    /// Tokens that render the same way in note paths and entry text.
    private static let sharedTokens: Set<String> = [
        "{timestamp}", "{date}", "{time}", "{year}", "{YR}", "{month}", "{day}",
        "{week}", "{hour}", "{minute}", "{second}", "{id}", "{id8}", "{title}",
    ]
    private static let tokenPattern = try? NSRegularExpression(pattern: #"\{[A-Za-z0-9_]+\}"#)

    /// Builds a validated Route. `current` is the Route being edited: its
    /// identity, folder name and every setting the description doesn't cover
    /// carry over.
    public static func build(
        delivery: RouteDraftDelivery,
        processing: RouteDraftProcessing,
        basedOn current: PortableRoute? = nil,
        description: String? = nil
    ) throws -> RouteDraft {
        var delivery = delivery
        var processing = processing
        if let description {
            let refined = RouteDraftIntent.refine(
                description: description, delivery: delivery, processing: processing, current: current
            )
            delivery = refined.delivery
            processing = refined.processing
        }
        var corrections: [String] = []
        var notes: [String] = []

        var policy = current?.route
            ?? PortableRoutePolicy(preset: CapturePresetStore.makeCustomFlow())

        // Name and icon.
        var name = delivery.name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if name.isEmpty {
            name = String(localized: "New Route")
            corrections.append(String(localized: "The Route had no name, so it is called “New Route”."))
        }
        if name.count > PortableRouteCodec.maximumNameLength {
            name = String(name.prefix(PortableRouteCodec.maximumNameLength))
            corrections.append(String(localized: "The Route name was shortened."))
        }
        policy.name = name
        let emoji = delivery.emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        if emoji.isEmpty {
            if current == nil { policy.emoji = nil }
        } else if let normalized = CapturePresetEmoji.normalized(emoji) {
            policy.emoji = normalized
        } else {
            corrections.append(String(localized: "“\(emoji)” isn't a single emoji, so it was left out."))
        }

        // A Route with no note destination keeps none when the request leaves
        // the delivery as it was.
        let keepsNoDestination: Bool = {
            guard let current, current.destination == nil else { return false }
            var untouched = RouteDraftDelivery(route: current)
            untouched.name = delivery.name
            untouched.emoji = delivery.emoji
            untouched.attachmentsFolderName = delivery.attachmentsFolderName
            return untouched == delivery
        }()

        // Note target and placement.
        var target = CaptureNoteTarget.newNote(pathTemplate: "{date}.md")
        var placement = CapturePlacement.append
        var prefix = "", suffix = ""
        if !keepsNoDestination {
            target = try noteTarget(delivery, corrections: &corrections, notes: &notes)
            placement = try headingPlacement(delivery, corrections: &corrections)
            prefix = try entryText(delivery.entryPrefix, field: "entry prefix", corrections: &corrections)
            suffix = try entryText(delivery.entrySuffix, field: "entry suffix", corrections: &corrections)
        }

        // The attachments folder is stored twice (route and destination); one
        // value feeds both so they can't disagree.
        let attachments = attachmentsFolder(delivery.attachmentsFolderName, corrections: &corrections)
        policy.attachmentsFolderName = attachments

        // Processing.
        policy.recordingQuality = processing.recordingQuality
        policy.transcriptionEnabled = processing.transcriptionEnabled
        policy.audioSaveMode = processing.audioSaveMode
        policy.embedAudioInMarkdown = processing.embedAudioInMarkdown
        policy.audioEmbedPlacement = processing.audioEmbedPlacement
        policy.includeTranscriptInBody = processing.includeTranscriptInBody
        policy.transcriptPropertyName = processing.transcriptPropertyName
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if !policy.transcriptionEnabled {
            if policy.audioSaveMode == .off {
                policy.audioSaveMode = .alongsideTranscript
                corrections.append(String(localized: "Without a transcript the Route must keep the audio, so it saves the audio next to the note."))
            }
            policy.speakerDiarizationEnabled = false
            policy.postProcessingMode = .none
            policy.captureProcessingEnabled = false
            policy.customPostProcessingInstruction = ""
        } else if let current, processing.processingMode == RouteDraftProcessing(route: current).processingMode,
                  processing.customInstruction == current.route.customPostProcessingInstruction {
            // The request doesn't touch processing: carry it over exactly,
            // including a custom instruction on a Route whose processing is off.
            policy.speakerDiarizationEnabled = processing.speakerDiarizationEnabled
            policy.postProcessingMode = current.route.postProcessingMode
            policy.captureProcessingEnabled = current.route.captureProcessingEnabled
            policy.customPostProcessingInstruction = current.route.customPostProcessingInstruction
        } else {
            policy.speakerDiarizationEnabled = processing.speakerDiarizationEnabled
            var mode = processing.processingMode
            let instruction = processing.customInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
            if mode == .custom && instruction.isEmpty {
                mode = .clean
                corrections.append(String(localized: "A custom processing step needs an instruction, so the Route cleans up the text instead."))
            }
            policy.postProcessingMode = mode
            policy.captureProcessingEnabled = mode != .none
            policy.customPostProcessingInstruction = mode == .custom
                ? String(instruction.prefix(PortableRouteCodec.maximumInstructionLength))
                : ""
        }
        if policy.embedAudioInMarkdown && policy.audioSaveMode == .off {
            policy.embedAudioInMarkdown = false
            corrections.append(String(localized: "The audio can't be embedded when it isn't kept, so the embed was turned off."))
        }

        // Metadata. An empty property list already means all six; spell the six out
        // so the import sheet and the saved Route agree.
        var seenKeys = Set<String>()
        var frontmatter: [String: String] = [:]
        for property in processing.frontmatter {
            let key = property.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !seenKeys.contains(key.lowercased()),
                  key.count <= PortableRouteCodec.maximumFrontmatterKeyLength,
                  key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == " " }) else {
                if !key.isEmpty {
                    corrections.append(String(localized: "The property “\(key)” isn't a valid note property name, so it was left out."))
                }
                continue
            }
            guard frontmatter.count < PortableRouteCodec.maximumFrontmatterEntries else { break }
            seenKeys.insert(key.lowercased())
            frontmatter[key] = String(property.value.prefix(PortableRouteCodec.maximumFrontmatterValueLength))
        }
        policy.staticFrontmatter = frontmatter
        policy.yamlProperties = processing.yamlProperties.isEmpty
            ? ExportYAMLProperty.allCases.sorted { $0.rawValue < $1.rawValue }
            : Array(Set(processing.yamlProperties)).sorted { $0.rawValue < $1.rawValue }
        policy.metadataScope = processing.metadataScope
        if delivery.noteKind != .newNote, policy.metadataScope == .document, !frontmatter.isEmpty {
            // Frontmatter belongs to one note; a rolling or existing note is shared.
            policy.metadataScope = .entry
            corrections.append(String(localized: "A note that many captures share can't hold per-capture frontmatter, so the fields go inline with each entry."))
        }

        var destination: PortableRouteDestination?
        if !keepsNoDestination {
            var made = current?.destination ?? PortableRouteDestination(noteTarget: target)
            made.noteTarget = target
            made.placement = placement
            made.entryPrefix = prefix
            made.entrySuffix = suffix
            made.attachmentsFolderName = attachments
            destination = made
        }

        let route = PortableRoute(
            originID: current?.originID ?? "generated-\(UUID().uuidString.lowercased())",
            folderHint: current?.folderHint ?? "",
            route: policy,
            destination: destination
        )
        do {
            try PortableRouteCodec.validate(route)
            _ = try PortableRouteCodec.encode(route)
        } catch let error as PortableRouteError {
            throw RouteDraftError.invalid(describe(error))
        }
        if let current {
            notes.insert(contentsOf: changes(from: current, to: route), at: 0)
        }
        return RouteDraft(route: route, corrections: corrections, notes: notes)
    }

    /// One line per setting an edit changes, for the review sheet.
    public static func changes(from old: PortableRoute, to new: PortableRoute) -> [String] {
        var lines: [String] = []
        func add(_ label: String, _ before: String, _ after: String) {
            if before != after {
                lines.append(String(localized: "Changed \(label): \(before) → \(after)"))
            }
        }
        func onOff(_ value: Bool) -> String { value ? String(localized: "on") : String(localized: "off") }
        let none = String(localized: "none")
        let a = old.route, b = new.route
        add(String(localized: "name"), a.name, b.name)
        add(String(localized: "emoji"), a.emoji ?? "–", b.emoji ?? "–")
        add(String(localized: "recording quality"), qualityText(a.recordingQuality ?? .speech), qualityText(b.recordingQuality ?? .speech))
        add(String(localized: "transcript"), onOff(a.transcriptionEnabled), onOff(b.transcriptionEnabled))
        func audio(_ mode: CapturePresetAudioSaveMode) -> String {
            switch mode {
            case .off: return String(localized: "not kept")
            case .alongsideTranscript: return String(localized: "next to the note")
            case .attachmentsFolder: return String(localized: "attachments folder")
            }
        }
        add(String(localized: "audio kept"), audio(a.audioSaveMode), audio(b.audioSaveMode))
        add(String(localized: "audio player"), onOff(a.embedAudioInMarkdown), onOff(b.embedAudioInMarkdown))
        add(String(localized: "processing"), processingText(a.captureProcessingEnabled ? a.postProcessingMode : .none), processingText(b.captureProcessingEnabled ? b.postProcessingMode : .none))
        add(String(localized: "custom instruction"), a.customPostProcessingInstruction.isEmpty ? none : a.customPostProcessingInstruction, b.customPostProcessingInstruction.isEmpty ? none : b.customPostProcessingInstruction)
        add(String(localized: "speaker labels"), onOff(a.speakerDiarizationEnabled), onOff(b.speakerDiarizationEnabled))
        add(String(localized: "properties"), a.yamlProperties.map(\.rawValue).sorted().joined(separator: ", "), b.yamlProperties.map(\.rawValue).sorted().joined(separator: ", "))
        func fixed(_ route: PortableRoutePolicy) -> String {
            let text = route.staticFrontmatter.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
            return text.isEmpty ? none : text
        }
        add(String(localized: "fixed properties"), fixed(a), fixed(b))
        add(String(localized: "property scope"), scopeText(a.metadataScope), scopeText(b.metadataScope))
        add(String(localized: "note"), noteText(old.destination?.noteTarget), noteText(new.destination?.noteTarget))
        add(String(localized: "placement"), placementText(old.destination?.placement), placementText(new.destination?.placement))
        func entry(_ d: PortableRouteDestination?) -> String {
            guard let d, !d.entryPrefix.isEmpty || !d.entrySuffix.isEmpty else { return none }
            return [d.entryPrefix, d.entrySuffix].filter { !$0.isEmpty }.joined(separator: " … ")
        }
        add(String(localized: "entry text"), entry(old.destination), entry(new.destination))
        return lines
    }

    private static func qualityText(_ quality: RecordingQuality) -> String {
        switch quality {
        case .speech: return String(localized: "Speech")
        case .high: return String(localized: "High quality")
        case .lossless: return String(localized: "Lossless")
        }
    }

    private static func processingText(_ mode: CapturePresetProcessingMode) -> String {
        switch mode {
        case .none: return String(localized: "kept as captured")
        case .clean: return String(localized: "clean up")
        case .meetingNotes: return String(localized: "meeting notes")
        case .todoList: return String(localized: "checklist")
        case .custom: return String(localized: "custom instruction")
        }
    }

    private static func scopeText(_ scope: CapturePresetMetadataScope) -> String {
        switch scope {
        case .document: return String(localized: "note frontmatter")
        case .entry: return String(localized: "inline with each entry")
        }
    }

    private static func noteText(_ target: CaptureNoteTarget?) -> String {
        switch target {
        case nil: return String(localized: "none")
        case .newNote(let template): return String(localized: "new note \(template)")
        case .rollingNote(let template, let period): return String(localized: "\(period.rawValue) note \(template)")
        case .existingNote(let path): return String(localized: "existing note \(path)")
        }
    }

    private static func placementText(_ placement: CapturePlacement?) -> String {
        switch placement {
        case nil: return String(localized: "none")
        case .append: return String(localized: "append")
        case .prepend: return String(localized: "prepend")
        case .beneathHeading(let selector, _, let position):
            return position == .top
                ? String(localized: "top of the “\(selector.title)” section")
                : String(localized: "bottom of the “\(selector.title)” section")
        }
    }

    // MARK: Pieces

    private static func noteTarget(
        _ delivery: RouteDraftDelivery,
        corrections: inout [String],
        notes: inout [String]
    ) throws -> CaptureNoteTarget {
        var path = delivery.notePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.hasPrefix("/") { path.removeFirst() }
        let tokens = tokens(in: path)
        switch delivery.noteKind {
        case .existingNote:
            guard !path.isEmpty else {
                throw RouteDraftError.invalid(String(localized: "An existing note needs its path."))
            }
            if let token = tokens.first {
                throw RouteDraftError.invalid(String(localized: "An existing note's path can't contain \(token)."))
            }
            // The folder isn't generated, and this note must be in the folder
            // the person picks (the importer checks).
            notes.append(String(localized: "Pick the folder that contains \(path): this Route writes to that note."))
            return .existingNote(relativePath: path)
        case .newNote, .rollingNote:
            let rolling = delivery.noteKind == .rollingNote
            var allowed = sharedTokens
            if rolling { allowed.insert("{period}") }
            for token in tokens where !allowed.contains(token) {
                switch token {
                case "{period}":
                    path = path.replacingOccurrences(of: token, with: "{date}")
                    corrections.append(String(localized: "{period} only works in a rolling note's path, so it became {date}."))
                case "{source}", "{location}":
                    path = path.replacingOccurrences(of: token, with: "")
                    corrections.append(String(localized: "\(token) only works in entry text, so it was removed from the note path."))
                default:
                    throw RouteDraftError.invalid(String(localized: "The note path uses \(token), which isn't a Vox.md token."))
                }
            }
            let hadFolderEnd = path.hasSuffix("/")
            path = path.split(separator: "/")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "/")
            if hadFolderEnd, !path.isEmpty { path += "/" }
            if path.isEmpty || path.hasSuffix("/") {
                path += "{date}.md"
                corrections.append(String(localized: "The note path had no file name, so it uses {date}.md."))
            }
            if rolling, !path.contains("{period}") {
                let ns = path as NSString
                let ext = ns.pathExtension
                let stem = ext.isEmpty ? path : ns.deletingPathExtension
                path = stem + " {period}" + (ext.isEmpty ? "" : "." + ext)
                corrections.append(String(localized: "A rolling note needs {period} in its path to start a new note each period, so it was added."))
            }
            return rolling
                ? .rollingNote(pathTemplate: path, period: delivery.rollingPeriod)
                : .newNote(pathTemplate: path)
        }
    }

    private static func headingPlacement(
        _ delivery: RouteDraftDelivery,
        corrections: inout [String]
    ) throws -> CapturePlacement {
        switch delivery.placementKind {
        case .append: return .append
        case .prepend: return .prepend
        case .beneathHeading:
            let title = delivery.headingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#").union(.whitespaces))
            guard !title.isEmpty else {
                corrections.append(String(localized: "A heading placement needs a heading, so entries are appended instead."))
                return .append
            }
            let level = (1...6).contains(delivery.headingLevel) ? delivery.headingLevel : nil
            return .beneathHeading(
                CaptureHeadingSelector(title: title, level: level),
                missingHeadingBehavior: delivery.createMissingHeading ? .create : .fail,
                headingPosition: delivery.headingPosition
            )
        }
    }

    /// `{period}` isn't an entry token; `{source}` and `{location}` are.
    private static func entryText(
        _ text: String,
        field: String,
        corrections: inout [String]
    ) throws -> String {
        var allowed = sharedTokens
        allowed.formUnion(["{source}", "{location}"])
        var result = text
        for token in tokens(in: text) where !allowed.contains(token) {
            if token == "{period}" {
                result = result.replacingOccurrences(of: token, with: "")
                corrections.append(String(localized: "{period} only works in a rolling note's path, so it was removed from the \(field)."))
            } else {
                throw RouteDraftError.invalid(String(localized: "The \(field) uses \(token), which isn't a Vox.md token."))
            }
        }
        return result
    }

    private static func attachmentsFolder(_ raw: String, corrections: inout [String]) -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return defaultAttachmentsFolder }
        if name == CaptureDestination.besideNoteAttachmentsFolder { return name }
        if (try? CapturePathValidation.validateRelativePath(name)) != nil,
           name.count <= PortableRouteCodec.maximumPathLength {
            return name
        }
        corrections.append(String(localized: "“\(name)” isn't a folder path inside the vault, so attachments use “\(defaultAttachmentsFolder)”."))
        return defaultAttachmentsFolder
    }

    private static func tokens(in text: String) -> [String] {
        guard let tokenPattern else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var seen: [String] = []
        for match in tokenPattern.matches(in: text, range: range) {
            guard let tokenRange = Range(match.range, in: text) else { continue }
            let token = String(text[tokenRange])
            if !seen.contains(token) { seen.append(token) }
        }
        return seen
    }

    private static func describe(_ error: PortableRouteError) -> String {
        switch error {
        case .tooLarge:
            return String(localized: "It is too large to share as a link.")
        case .invalidField(let field), .unknownField(let field):
            return String(localized: "The setting “\(field)” is not valid.")
        case .malformed, .unsupportedVersion:
            return String(localized: "It could not be read.")
        }
    }
}

// MARK: - Import summary

public extension PortableRoutePolicy {
    /// One line on how audio is recorded and kept, for the import sheet. Nil
    /// when the Route uses the defaults (speech quality, audio not kept, transcribed).
    var audioSummary: String? {
        var parts: [String] = []
        if !transcriptionEnabled { parts.append(String(localized: "No transcript")) }
        switch recordingQuality ?? .speech {
        case .speech: break
        case .high: parts.append(String(localized: "High quality"))
        case .lossless: parts.append(String(localized: "Lossless"))
        }
        switch audioSaveMode {
        case .off: break
        case .alongsideTranscript: parts.append(String(localized: "audio saved next to the note"))
        case .attachmentsFolder: parts.append(String(localized: "audio saved in \(attachmentsFolderName)"))
        }
        guard !parts.isEmpty else { return nil }
        let line = parts.joined(separator: ", ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }
}
