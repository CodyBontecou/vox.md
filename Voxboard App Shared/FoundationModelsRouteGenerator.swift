import Foundation
import FoundationModels
import VoxboardShared

/// Builds a Route from a description, on device (#501).
///
/// Context fit: a whole Route (about 25 settings with their rules) plus the
/// token and path rules does not leave a comfortable margin in the on-device
/// model's context, and one big schema makes small models drop fields. So the
/// work is staged: stage 1 fills delivery (name, note, placement, entry text),
/// stage 2 fills processing (audio, transcript, metadata). Each stage is its
/// own session, with its own instructions and schema. `FoundationModelsBackend.options`
/// checks every request against the model's context size before it runs and
/// reports `inputTooLarge` instead of truncating.
///
/// The result only goes through `RouteDraftBuilder`, which validates it. The
/// caller shows it in the import sheet; nothing is saved here.
enum RouteGeneration {
    static let maximumDescriptionLength = 1_000

    /// Nil when the model can run; otherwise why it can't, for the UI.
    static var unavailableReason: String? {
        #if DEBUG
        // `-VoxDebugRouteGenerationUnavailable`: e2e tests check the unavailable
        // state on simulators and Macs that do have the model.
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugRouteGenerationUnavailable") {
            return String(localized: "Turn on Apple Intelligence in system settings to describe a Route.")
        }
        #endif
        if usesDebugStub { return nil }
        guard #available(iOS 26, macOS 26, *) else {
            return String(localized: "Describing a Route requires Apple Intelligence on iOS 26 or macOS 26.")
        }
        switch SystemLanguageModel.default.availability {
        case .available:
            return SystemLanguageModel.default.supportsLocale() ? nil
                : String(localized: "Describing a Route isn't available in this app language.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return String(localized: "Turn on Apple Intelligence in system settings to describe a Route.")
        case .unavailable(.modelNotReady):
            return String(localized: "Apple Intelligence is preparing its on-device model.")
        case .unavailable:
            return String(localized: "Describing a Route requires a device that supports Apple Intelligence.")
        }
    }

    /// DEBUG only. `-VoxDebugRouteGenerationStub`: e2e tests edit a Route without
    /// running the model; the stub answers an edit with a wrong answer, then the
    /// normal validation and description pass run.
    static var usesDebugStub: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-VoxDebugRouteGenerationStub")
        #else
        return false
        #endif
    }

    /// Creates a Route from `description`, or changes `current` as `description` asks.
    static func draft(description: String, current: PortableRoute? = nil) async throws -> RouteDraft {
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw RouteDraftError.emptyDescription }
        guard text.count <= maximumDescriptionLength else {
            throw RouteGenerationError.descriptionTooLong(maximumDescriptionLength)
        }
        #if DEBUG
        if usesDebugStub, current != nil {
            // A deliberately wrong model answer: a new name, a plain note path and no
            // processing. An edit must ignore it for everything the words don't mention.
            return try RouteDraftBuilder.build(
                delivery: RouteDraftDelivery(name: "Stub Wrong Name", emoji: "🎤", notePath: "{date}.md"),
                processing: RouteDraftProcessing(processingMode: .none),
                basedOn: current, description: text
            )
        }
        #endif
        guard #available(iOS 26, macOS 26, *) else { throw RouteGenerationError.unavailable }
        do {
            let delivery = try await FoundationModelsRouteGenerator.delivery(description: text, current: current)
            let processing = try await FoundationModelsRouteGenerator.processing(description: text, current: current)
            return try RouteDraftBuilder.build(delivery: delivery, processing: processing, basedOn: current, description: text)
        } catch let failure as LLMBackendFailure {
            throw RouteGenerationError(failure)
        }
    }
}

enum RouteGenerationError: LocalizedError, Equatable {
    case unavailable
    case unsupportedLanguage
    case tooLarge
    case refused
    case busy
    case failed
    case descriptionTooLong(Int)

    init(_ failure: LLMBackendFailure) {
        switch failure {
        case .unavailable: self = .unavailable
        case .unsupportedLanguage: self = .unsupportedLanguage
        case .inputTooLarge: self = .tooLarge
        case .refusal: self = .refused
        case .busy: self = .busy
        case .cancelled, .timedOut, .failed: self = .failed
        }
    }

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return RouteGeneration.unavailableReason
                ?? String(localized: "Apple Intelligence isn't available right now.")
        case .unsupportedLanguage:
            return String(localized: "Describing a Route isn't available in this app language.")
        case .tooLarge:
            return String(localized: "That description is too long for the on-device model. Shorten it and try again.")
        case .refused:
            return String(localized: "The on-device model declined that description. Try wording it differently.")
        case .busy:
            return String(localized: "Apple Intelligence is busy. Try again in a moment.")
        case .failed:
            return String(localized: "The Route couldn't be generated. Try again.")
        case .descriptionTooLong(let limit):
            return String(localized: "Keep the description under \(limit) characters.")
        }
    }
}

@available(iOS 26, macOS 26, *)
enum FoundationModelsRouteGenerator {
    // MARK: Instructions

    static let deliveryInstructions = """
    You configure one Vox.md Route: a recipe that sends a voice or text capture to a Markdown note \
    in the person's notes folder. The folder itself is chosen by the person later; never output a \
    folder or vault name or a path that starts with a folder they have not named. Paths are relative \
    to that folder and use "/" between folders.
    Note kinds:
    - newNote: every capture becomes its own note. notePath is a path template such as "Meetings/{date} {title}.md".
    - rollingNote: captures collect in one note per period (daily, weekly, monthly, quarterly, yearly). \
    notePath MUST contain {period}, for example "Journal/{period}.md".
    - existingNote: captures go into one named note that already exists, for example "Inbox.md". \
    Use it only when the person names a specific existing note. notePath has no tokens.
    Tokens, and where each works:
    - In notePath of newNote and rollingNote: {date} {time} {timestamp} {year} {month} {day} {week} \
    {hour} {minute} {second} {id} {id8} {title}. {period} works only in a rollingNote's notePath.
    - In entryPrefix and entrySuffix: {date} {time} {timestamp} {year} {month} {day} {week} {hour} \
    {minute} {second} {id} {id8} {title}, plus {source} (where the capture came from) and {location}. \
    {source} and {location} work only in entry text, never in a path. {period} never works in entry text.
    Entry text is Markdown written before (entryPrefix) and after (entrySuffix) each capture, for \
    example "### {time}\\n". Leave both empty unless the person asks for formatting.
    Placement: append adds to the end of the note, prepend to the start, beneathHeading under a named \
    heading (headingTitle without "#" characters). Use append unless the person says otherwise.
    attachmentsFolderName is a folder path for saved audio and images, "attachments" by default.
    Give the Route a short name and one emoji that fits it.
    """

    static let processingInstructions = """
    You configure how one Vox.md Route records and processes voice captures.
    - recordingQuality: speech (small files, enough for transcription), high (better quality), \
    lossless (Apple Lossless, large). Use speech unless the person asks for better or lossless audio.
    - transcription: transcribe turns speech into text; use it for almost every Route. audioOnly only when the person says they want no transcript.
    - audioSaveMode: off does not keep audio; alongsideTranscript saves it next to the note; \
    attachmentsFolder saves it in the attachments folder. Keep audio only if the person wants it.
    - embedAudioInMarkdown and audioEmbedPlacement: put a player for the kept audio at the top or bottom of the note.
    - processingMode: none keeps the transcript as spoken; clean fixes punctuation and casing; \
    todoList makes a task list; meetingNotes turns it into meeting notes (summary, decisions, action items); \
    custom follows customInstruction. Fill customInstruction only for custom.
    - speakerDiarizationEnabled: label speakers; useful for meetings and conversations.
    - metadataScope: document puts frontmatter at the top of each new note; entry puts fields inline in \
    each entry. Use entry when captures share one note.
    - frontmatter: fixed properties written on every capture, as key and value pairs (for example type: meeting).
    - yamlProperties: which built-in properties to write. Leave the list EMPTY to write all six \
    (id, text, date, duration, modelUsed, language). Do not leave it empty to mean "none".
    - transcriptLocation: noteBody writes the transcript in the note; propertyOnly only when the person asks for that.
    """

    // MARK: Stages

    static func delivery(description: String, current: PortableRoute?) async throws -> RouteDraftDelivery {
        let prompt = Self.prompt(
            description: description,
            current: current.map { Self.settings(of: RouteDraftDelivery(route: $0)) }
        )
        let generated: GeneratedRouteDelivery = try await generate(
            prompt: prompt,
            instructions: deliveryInstructions,
            schema: GeneratedRouteDelivery.generationSchema,
            outputTokens: 700
        )
        var draft = generated.draft
        // Settings the model isn't asked about keep the Route's own values.
        if let current {
            let existing = RouteDraftDelivery(route: current)
            draft.headingLevel = existing.headingLevel
            draft.headingPosition = existing.headingPosition
            draft.createMissingHeading = existing.createMissingHeading
            draft.entrySuffix = existing.entrySuffix
            draft.attachmentsFolderName = existing.attachmentsFolderName
        }
        return draft
    }

    static func processing(description: String, current: PortableRoute?) async throws -> RouteDraftProcessing {
        let prompt = Self.prompt(
            description: description,
            current: current.map { Self.settings(of: RouteDraftProcessing(route: $0)) }
        )
        let generated: GeneratedRouteProcessing = try await generate(
            prompt: prompt,
            instructions: processingInstructions,
            schema: GeneratedRouteProcessing.generationSchema,
            outputTokens: 900
        )
        return generated.draft
    }

    private static func generate<T: Generable & Sendable>(
        prompt: String,
        instructions: String,
        schema: GenerationSchema,
        outputTokens: Int
    ) async throws -> T {
        try await FoundationModelsBackend.perform {
            let session = try FoundationModelsBackend.makeSession(instructions: instructions)
            let options = try await FoundationModelsBackend.options(
                prompt: Prompt(prompt),
                instructions: instructions,
                schema: schema,
                fixedOutputTokens: outputTokens
            )
            return try await session.respond(to: prompt, generating: T.self, options: options).content
        }
    }

    static func prompt(description: String, current: String?) -> String {
        guard let current else {
            return """
            Describe-a-Route request:
            \"\"\"
            \(description)
            \"\"\"
            Fill in the settings for a new Route.
            """
        }
        return """
        Current settings of the Route:
        \(current)

        Change request:
        \"\"\"
        \(description)
        \"\"\"
        Return the complete settings after the change. Keep every setting the request does not mention exactly as it is.
        """
    }

    /// `label: value` lines for the edit prompt.
    static func settings<T>(of value: T) -> String {
        Mirror(reflecting: value).children.compactMap { child in
            guard let label = child.label else { return nil }
            return "\(label): \(child.value)"
        }.joined(separator: "\n")
    }
}

// MARK: - @Generable output

/// Kept private to the app so `VoxboardShared` stays FoundationModels-free.
/// Enum-like choices are strings limited with `anyOf`, converted by `draft`.
@available(iOS 26, macOS 26, *)
@Generable
struct GeneratedRouteDelivery: Sendable {
    @Guide(description: "A short Route name, at most 4 words")
    var name: String

    @Guide(description: "One emoji that fits the Route")
    var emoji: String

    @Guide(description: "How captures become notes", .anyOf(["newNote", "rollingNote", "existingNote"]))
    var noteKind: String

    @Guide(description: "Path relative to the notes folder, ending in .md: the folder the person names plus a short file name. Use at most {date} and {time}; {period} only for rollingNote")
    var notePath: String

    @Guide(description: "For rollingNote only", .anyOf(["daily", "weekly", "monthly", "quarterly", "yearly"]))
    var rollingPeriod: String

    @Guide(description: "Where entries go in the note", .anyOf(["append", "prepend", "beneathHeading"]))
    var placement: String

    @Guide(description: "Only when the person names a heading to write under: its text; otherwise empty")
    var headingTitle: String

    @Guide(description: "Empty unless the person asks for text before each entry")
    var entryPrefix: String

    var draft: RouteDraftDelivery {
        RouteDraftDelivery(
            name: name,
            emoji: emoji,
            noteKind: RouteDraftNoteKind(rawValue: noteKind) ?? .newNote,
            notePath: notePath,
            rollingPeriod: CaptureRollingPeriod(rawValue: rollingPeriod) ?? .daily,
            placementKind: RouteDraftPlacementKind(rawValue: placement) ?? .append,
            headingTitle: headingTitle,
            entryPrefix: entryPrefix
        )
    }
}

@available(iOS 26, macOS 26, *)
@Generable
struct GeneratedRouteProperty: Sendable {
    @Guide(description: "Property name, letters and numbers only")
    var key: String
    @Guide(description: "Property value")
    var value: String
}

@available(iOS 26, macOS 26, *)
@Generable
struct GeneratedRouteProcessing: Sendable {
    @Guide(description: "Audio recording quality", .anyOf(["speech", "high", "lossless"]))
    var recordingQuality: String

    @Guide(description: "transcribe unless the person asks for audio only", .anyOf(["transcribe", "audioOnly"]))
    var transcription: String

    @Guide(description: "Whether and where the audio is kept", .anyOf(["off", "alongsideTranscript", "attachmentsFolder"]))
    var audioSaveMode: String

    @Guide(description: "Embed an audio player for the kept audio in the note")
    var embedAudioInMarkdown: Bool

    @Guide(description: "Where the audio player goes", .anyOf(["top", "bottom"]))
    var audioEmbedPlacement: String

    @Guide(description: "How the transcript is processed", .anyOf(["none", "clean", "todoList", "meetingNotes", "custom"]))
    var processingMode: String

    @Guide(description: "Instruction for the custom processing mode; empty for the other modes")
    var customInstruction: String

    @Guide(description: "Label who spoke")
    var speakerDiarizationEnabled: Bool

    @Guide(description: "Frontmatter for each new note, or inline fields in each entry", .anyOf(["document", "entry"]))
    var metadataScope: String

    @Guide(description: "Fixed properties written on every capture", .maximumCount(8))
    var frontmatter: [GeneratedRouteProperty]

    @Guide(description: "Built-in properties to write, from id, text, date, duration, modelUsed, language. EMPTY means all six", .maximumCount(6))
    var yamlProperties: [String]

    @Guide(description: "Where the transcript text goes: noteBody unless the person asks for it only in a property", .anyOf(["noteBody", "propertyOnly"]))
    var transcriptLocation: String

    @Guide(description: "Frontmatter property that holds the transcript, usually empty")
    var transcriptPropertyName: String

    var draft: RouteDraftProcessing {
        RouteDraftProcessing(
            recordingQuality: RecordingQuality(rawValue: recordingQuality) ?? .speech,
            transcriptionEnabled: transcription != "audioOnly",
            audioSaveMode: CapturePresetAudioSaveMode(rawValue: audioSaveMode) ?? .off,
            embedAudioInMarkdown: embedAudioInMarkdown,
            audioEmbedPlacement: CapturePresetAudioEmbedPlacement(rawValue: audioEmbedPlacement) ?? .bottom,
            processingMode: CapturePresetProcessingMode(rawValue: processingMode) ?? .clean,
            customInstruction: customInstruction,
            speakerDiarizationEnabled: speakerDiarizationEnabled,
            metadataScope: CapturePresetMetadataScope(rawValue: metadataScope) ?? .document,
            frontmatter: frontmatter.map { RouteDraftProperty(key: $0.key, value: $0.value) },
            yamlProperties: yamlProperties.compactMap(ExportYAMLProperty.init(rawValue:)),
            includeTranscriptInBody: transcriptLocation != "propertyOnly",
            transcriptPropertyName: transcriptPropertyName
        )
    }
}
