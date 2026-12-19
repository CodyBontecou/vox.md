import Darwin
import Foundation
import VoxboardCaptureCore

/// The persisted Capture Preset model. Its policy applies to every input
/// modality, while export and audio-retention fields preserve recording-specific
/// behavior and compatibility with older installs.
public struct CapturePreset: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var symbolName: String
    /// Optional emoji identity, stored losslessly. Validate input and rendering
    /// with `CapturePresetEmoji.normalized(_:)`; `symbolName` remains the fallback.
    public var emoji: String?
    public var isEnabled: Bool
    public var isBuiltIn: Bool
    public var kind: CapturePresetKind
    public var exportSettings: CapturePresetExportSettings
    public var staticFrontmatter: [String: String]
    /// Empty disables mapping. Invalid keys preserve normal body export.
    public var transcriptPropertyName: String
    public var includeTranscriptInBody: Bool
    /// Opt-in location metadata policy shared by every Capture modality.
    public var locationPolicy: CapturePresetLocationPolicy
    public var metadataScope: CapturePresetMetadataScope
    public var postProcessingMode: CapturePresetProcessingMode
    public var customPostProcessingInstruction: String
    /// Opt-in for a second, fully on-device pass that labels anonymous
    /// speakers in voice recordings. Existing presets decode as disabled.
    public var speakerDiarizationEnabled: Bool
    /// Master on/off for on-device Apple Intelligence processing of this
    /// preset's captures.
    public var captureProcessingEnabled: Bool
    /// Optional descriptions of staged images. Missing legacy values remain off.
    public var generateImageAltText: Bool
    /// Which modalities (voice, typed text, or both) the processing mode
    /// applies to when the master gate is on. Existing records decode as
    /// `.both`; the preset-store migration refines legacy installs to their
    /// exact prior behavior.
    public var captureProcessingScope: CapturePresetProcessingScope
    /// Optional local prompt shown in an empty Capture composer.
    public var capturePrompt: String
    /// Controls whether Apple Watch recordings are transcribed or delivered as
    /// standalone audio files. Other Capture inputs continue using this preset's
    /// normal processing and destination policy.
    public var watchOutputMode: CapturePresetWatchOutputMode
    public var watchRecordingSettings: CapturePresetWatchRecordingSettings
    public var audioSaveMode: CapturePresetAudioSaveMode
    /// Optional template for audio generated and saved through normal Capture
    /// delivery. This is independent from Watch Recording Only settings.
    public var audioFilenameTemplate: String
    public var attachmentsFolderName: String
    /// The Markdown destination owned by this preset. Nil means the preset
    /// still needs destination setup; the old library default remains only as
    /// a migration fallback.
    public var captureDestinationID: UUID?
    public var captureEntryTemplateID: UUID?
    public var capturePlacementOverride: CapturePlacement?
    /// Optional per-route transcription model (`TranscriptionBackendID` or a
    /// `WhisperModelInfo.id`). Nil follows the app-wide model selection. A
    /// missing or uninstalled override also falls back to the app-wide choice;
    /// see `CapturePresetStore.resolvedTranscriptionModelID(flowID:defaults:)`.
    public var transcriptionModelID: String?
    /// Whether this route's recordings run speech-to-text. Off saves only the
    /// audio to the route's destination: iPhone recordings, imports and Apple
    /// Watch recordings skip transcription. Keyboard and note dictation still
    /// transcribe, because their output is text. Existing routes decode as on.
    public var transcriptionEnabled: Bool
    /// Optional per-route recording quality. Nil ("Use Default") follows
    /// Settings › Recording Quality. Applies to iPhone recordings made for this
    /// route when they start; see `CapturePresetStore.resolvedRecordingQuality`.
    /// Existing routes decode as nil, so they keep the app-wide quality.
    public var recordingQuality: RecordingQuality?
    /// Stored choice for `writesGeneratedMetadata`. Nil means "not decided
    /// yet": it reads as on, and the route-ownership pass resolves it from the
    /// route's destination (off when the route appends or prepends to an
    /// existing note).
    public var writesGeneratedMetadataSetting: Bool?
    /// Whether Apple Intelligence may add a generated title, tags and category
    /// to this route's captures. Off still cleans the text but writes only
    /// `staticFrontmatter`.
    public var writesGeneratedMetadata: Bool {
        get { writesGeneratedMetadataSetting ?? true }
        set { writesGeneratedMetadataSetting = newValue }
    }

    /// Resolves an undecided `writesGeneratedMetadata` from the route the
    /// preset writes to: on for a new note per capture, off when it appends or
    /// prepends to an existing note. A stored choice is left alone.
    public mutating func resolveGeneratedMetadataDefault(for route: CaptureDestination) {
        guard writesGeneratedMetadataSetting == nil else { return }
        writesGeneratedMetadata = !route.modifiesExistingNote
    }

    public init(
        id: String,
        name: String,
        symbolName: String,
        emoji: String? = nil,
        isEnabled: Bool = true,
        isBuiltIn: Bool = false,
        kind: CapturePresetKind = .custom,
        exportSettings: CapturePresetExportSettings = CapturePresetExportSettings(),
        staticFrontmatter: [String: String] = [:],
        transcriptPropertyName: String = "",
        includeTranscriptInBody: Bool = true,
        locationPolicy: CapturePresetLocationPolicy = CapturePresetLocationPolicy(),
        metadataScope: CapturePresetMetadataScope = .document,
        postProcessingMode: CapturePresetProcessingMode = .clean,
        customPostProcessingInstruction: String = "",
        speakerDiarizationEnabled: Bool = false,
        captureProcessingEnabled: Bool = false,
        generateImageAltText: Bool = false,
        captureProcessingScope: CapturePresetProcessingScope = .both,
        capturePrompt: String = "",
        watchOutputMode: CapturePresetWatchOutputMode = .transcript,
        watchRecordingSettings: CapturePresetWatchRecordingSettings = CapturePresetWatchRecordingSettings(),
        audioSaveMode: CapturePresetAudioSaveMode = .off,
        audioFilenameTemplate: String = "",
        attachmentsFolderName: String = "attachments",
        captureDestinationID: UUID? = nil,
        captureEntryTemplateID: UUID? = nil,
        capturePlacementOverride: CapturePlacement? = nil,
        transcriptionModelID: String? = nil,
        transcriptionEnabled: Bool = true,
        recordingQuality: RecordingQuality? = nil,
        writesGeneratedMetadata: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.emoji = emoji
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
        self.kind = kind
        self.exportSettings = exportSettings
        self.staticFrontmatter = staticFrontmatter
        self.transcriptPropertyName = transcriptPropertyName
        self.includeTranscriptInBody = includeTranscriptInBody
        self.locationPolicy = locationPolicy
        self.metadataScope = metadataScope
        self.postProcessingMode = postProcessingMode
        self.customPostProcessingInstruction = customPostProcessingInstruction
        self.speakerDiarizationEnabled = speakerDiarizationEnabled
        self.captureProcessingEnabled = captureProcessingEnabled
        self.generateImageAltText = generateImageAltText
        self.captureProcessingScope = captureProcessingScope
        self.capturePrompt = capturePrompt
        self.watchOutputMode = watchOutputMode
        self.watchRecordingSettings = watchRecordingSettings
        self.audioSaveMode = audioSaveMode
        self.audioFilenameTemplate = audioFilenameTemplate
        self.attachmentsFolderName = attachmentsFolderName
        self.captureDestinationID = captureDestinationID
        self.captureEntryTemplateID = captureEntryTemplateID
        self.capturePlacementOverride = capturePlacementOverride
        self.transcriptionModelID = transcriptionModelID
        self.transcriptionEnabled = transcriptionEnabled
        self.recordingQuality = recordingQuality
        self.writesGeneratedMetadataSetting = writesGeneratedMetadata
    }

    public var visibleName: String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if isBuiltIn, id == CapturePresetStore.generalId, trimmed == "Default" {
            return String(localized: "Default", bundle: .main)
        }
        return trimmed.isEmpty ? nil : trimmed
    }

    public var accessibilityName: String {
        visibleName ?? String(localized: "Icon-only Route", bundle: .main)
    }

    public var displayName: String {
        visibleName ?? String(localized: "Untitled Route", bundle: .main)
    }

    public var shortLabel: String {
        let initials = (visibleName ?? "")
            .split(separator: " ")
            .compactMap { $0.first }
            .prefix(3)
            .map { String($0) }
            .joined()
            .uppercased()
        if !initials.isEmpty { return initials }
        if let emoji = CapturePresetEmoji.normalized(emoji) { return emoji }
        return "•"
    }

    public var captureProfile: CapturePresetProfile {
        CapturePresetProfile(
            id: id,
            name: name,
            symbolName: symbolName,
            emoji: emoji,
            isEnabled: isEnabled,
            isBuiltIn: isBuiltIn,
            staticFrontmatter: staticFrontmatter,
            transcriptPropertyName: transcriptPropertyName,
            includeTranscriptInBody: includeTranscriptInBody,
            locationPolicy: locationPolicy,
            metadataScope: metadataScope,
            postProcessingMode: postProcessingMode,
            customPostProcessingInstruction: customPostProcessingInstruction,
            captureProcessingEnabled: captureProcessingEnabled,
            generateImageAltText: generateImageAltText,
            captureProcessingScope: captureProcessingScope,
            capturePrompt: capturePrompt,
            writesGeneratedMetadata: writesGeneratedMetadata,
            captureDestinationID: captureDestinationID,
            captureEntryTemplateID: captureEntryTemplateID,
            capturePlacementOverride: capturePlacementOverride
        )
    }

    public var resolvedPostProcessingInstruction: String? {
        captureProfile.resolvedPostProcessingInstruction
    }

    public var staticTags: [String] { captureProfile.staticTags }

    public var staticCategory: String? { captureProfile.staticCategory }

    /// Whether this preset should run on-device AI enrichment after transcription.
    /// Requires the "Use Apple Intelligence" master gate, a scope that includes
    /// voice, and a mode other than Keep Original (`.none`).
    public var usesAIEnrichment: Bool {
        captureProcessingEnabled
            && captureProcessingScope.appliesToVoice
            && postProcessingMode != .none
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case symbolName
        case emoji
        case isEnabled
        case isBuiltIn
        case kind
        case exportSettings
        case staticFrontmatter
        case transcriptPropertyName
        case includeTranscriptInBody
        case locationPolicy
        case metadataScope
        case postProcessingMode
        case customPostProcessingInstruction
        case speakerDiarizationEnabled
        case captureProcessingEnabled
        case generateImageAltText
        case captureProcessingScope
        case capturePrompt
        case watchOutputMode
        case watchRecordingSettings
        case audioSaveMode
        case audioFilenameTemplate
        case attachmentsFolderName
        case captureDestinationID
        case captureEntryTemplateID
        case capturePlacementOverride
        case transcriptionModelID
        case transcriptionEnabled
        case recordingQuality
        case writesGeneratedMetadata
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            name: try container.decode(String.self, forKey: .name),
            symbolName: try container.decodeIfPresent(String.self, forKey: .symbolName)
                ?? CapturePresetStore.defaultSymbolName,
            emoji: try container.decodeIfPresent(String.self, forKey: .emoji),
            isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true,
            isBuiltIn: try container.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false,
            kind: try container.decodeIfPresent(CapturePresetKind.self, forKey: .kind) ?? .custom,
            exportSettings: try container.decodeIfPresent(CapturePresetExportSettings.self, forKey: .exportSettings)
                ?? CapturePresetExportSettings(),
            staticFrontmatter: try container.decodeIfPresent([String: String].self, forKey: .staticFrontmatter) ?? [:],
            transcriptPropertyName: try container.decodeIfPresent(String.self, forKey: .transcriptPropertyName) ?? "",
            includeTranscriptInBody: try container.decodeIfPresent(Bool.self, forKey: .includeTranscriptInBody) ?? true,
            locationPolicy: try container.decodeIfPresent(CapturePresetLocationPolicy.self, forKey: .locationPolicy)
                ?? CapturePresetLocationPolicy(),
            metadataScope: try container.decodeIfPresent(CapturePresetMetadataScope.self, forKey: .metadataScope) ?? .document,
            postProcessingMode: try container.decodeIfPresent(CapturePresetProcessingMode.self, forKey: .postProcessingMode) ?? .clean,
            customPostProcessingInstruction: try container.decodeIfPresent(String.self, forKey: .customPostProcessingInstruction) ?? "",
            speakerDiarizationEnabled: try container.decodeIfPresent(Bool.self, forKey: .speakerDiarizationEnabled) ?? false,
            captureProcessingEnabled: try container.decodeIfPresent(Bool.self, forKey: .captureProcessingEnabled) ?? false,
            generateImageAltText: try container.decodeIfPresent(Bool.self, forKey: .generateImageAltText) ?? false,
            captureProcessingScope: try container.decodeIfPresent(CapturePresetProcessingScope.self, forKey: .captureProcessingScope) ?? .both,
            capturePrompt: try container.decodeIfPresent(String.self, forKey: .capturePrompt) ?? "",
            watchOutputMode: try container.decodeIfPresent(CapturePresetWatchOutputMode.self, forKey: .watchOutputMode) ?? .transcript,
            watchRecordingSettings: try container.decodeIfPresent(CapturePresetWatchRecordingSettings.self, forKey: .watchRecordingSettings)
                ?? CapturePresetWatchRecordingSettings(),
            audioSaveMode: try container.decodeIfPresent(CapturePresetAudioSaveMode.self, forKey: .audioSaveMode) ?? .off,
            audioFilenameTemplate: try container.decodeIfPresent(String.self, forKey: .audioFilenameTemplate) ?? "",
            attachmentsFolderName: try container.decodeIfPresent(String.self, forKey: .attachmentsFolderName) ?? "attachments",
            captureDestinationID: try container.decodeIfPresent(UUID.self, forKey: .captureDestinationID),
            captureEntryTemplateID: try container.decodeIfPresent(UUID.self, forKey: .captureEntryTemplateID),
            capturePlacementOverride: try container.decodeIfPresent(CapturePlacement.self, forKey: .capturePlacementOverride),
            transcriptionModelID: try container.decodeIfPresent(String.self, forKey: .transcriptionModelID),
            transcriptionEnabled: try container.decodeIfPresent(Bool.self, forKey: .transcriptionEnabled) ?? true,
            // An unknown value (a newer app's quality) falls back to the default.
            recordingQuality: (try? container.decodeIfPresent(String.self, forKey: .recordingQuality))
                .flatMap { $0 }
                .flatMap(RecordingQuality.init(rawValue:)),
            writesGeneratedMetadata: try container.decodeIfPresent(Bool.self, forKey: .writesGeneratedMetadata)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(symbolName, forKey: .symbolName)
        try container.encodeIfPresent(emoji, forKey: .emoji)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(isBuiltIn, forKey: .isBuiltIn)
        try container.encode(kind, forKey: .kind)
        try container.encode(exportSettings, forKey: .exportSettings)
        try container.encode(staticFrontmatter, forKey: .staticFrontmatter)
        try container.encode(transcriptPropertyName, forKey: .transcriptPropertyName)
        try container.encode(includeTranscriptInBody, forKey: .includeTranscriptInBody)
        try container.encode(locationPolicy, forKey: .locationPolicy)
        try container.encode(metadataScope, forKey: .metadataScope)
        try container.encode(postProcessingMode, forKey: .postProcessingMode)
        try container.encode(customPostProcessingInstruction, forKey: .customPostProcessingInstruction)
        try container.encode(speakerDiarizationEnabled, forKey: .speakerDiarizationEnabled)
        try container.encode(captureProcessingEnabled, forKey: .captureProcessingEnabled)
        try container.encode(generateImageAltText, forKey: .generateImageAltText)
        try container.encode(captureProcessingScope, forKey: .captureProcessingScope)
        try container.encode(capturePrompt, forKey: .capturePrompt)
        try container.encode(watchOutputMode, forKey: .watchOutputMode)
        try container.encode(watchRecordingSettings, forKey: .watchRecordingSettings)
        try container.encode(audioSaveMode, forKey: .audioSaveMode)
        if !audioFilenameTemplate.isEmpty {
            try container.encode(audioFilenameTemplate, forKey: .audioFilenameTemplate)
        }
        try container.encode(attachmentsFolderName, forKey: .attachmentsFolderName)
        try container.encodeIfPresent(captureDestinationID, forKey: .captureDestinationID)
        try container.encodeIfPresent(captureEntryTemplateID, forKey: .captureEntryTemplateID)
        try container.encodeIfPresent(capturePlacementOverride, forKey: .capturePlacementOverride)
        try container.encodeIfPresent(transcriptionModelID, forKey: .transcriptionModelID)
        // Only the non-default value is written, so existing routes keep
        // byte-identical payloads (fixtures, Watch sync, older app versions).
        if !transcriptionEnabled {
            try container.encode(transcriptionEnabled, forKey: .transcriptionEnabled)
        }
        // Nil ("Use Default") is omitted for the same reason.
        try container.encodeIfPresent(recordingQuality?.rawValue, forKey: .recordingQuality)
        try container.encodeIfPresent(writesGeneratedMetadataSetting, forKey: .writesGeneratedMetadata)
    }
}

public enum CapturePresetKind: String, Codable, CaseIterable, Sendable {
    case general
    case dream
    case todo
    case meeting
    case custom
}

public enum CapturePresetWatchOutputMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case transcript
    case recordingOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .transcript: return "Transcript"
        case .recordingOnly: return "Recording Only"
        }
    }
}

public struct CapturePresetWatchRecordingSettings: Codable, Equatable, Sendable {
    public static let defaultFilenameTemplate = "recording-{timestamp}-{id8}"

    public var folderBookmark: Data?
    public var folderName: String
    public var filenameTemplate: String

    public init(
        folderBookmark: Data? = nil,
        folderName: String = "",
        filenameTemplate: String = defaultFilenameTemplate
    ) {
        self.folderBookmark = folderBookmark
        self.folderName = folderName
        self.filenameTemplate = filenameTemplate
    }

    private enum CodingKeys: String, CodingKey {
        case folderBookmark
        case folderName
        case filenameTemplate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        folderBookmark = try container.decodeIfPresent(Data.self, forKey: .folderBookmark)
        folderName = try container.decodeIfPresent(String.self, forKey: .folderName) ?? ""
        filenameTemplate = try container.decodeIfPresent(String.self, forKey: .filenameTemplate)
            ?? Self.defaultFilenameTemplate
    }
}

public enum CapturePresetAudioSaveMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case off
    case alongsideTranscript
    case attachmentsFolder

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .alongsideTranscript: return "Alongside Note"
        case .attachmentsFolder: return "Attachments Folder"
        }
    }

    /// Whether an "Add to Draft" recording keeps its audio: this "Save audio"
    /// setting unless the person flipped the draft's Audio switch for this preset.
    /// A route with "Transcribe Recordings" off keeps the audio, since an
    /// audio-only take is the only thing it can produce.
    public func draftRecordingAttachesAudio(presetTranscribes: Bool = true, override: Bool?) -> Bool {
        override ?? (self != .off || !presetTranscribes)
    }
}

public enum CapturePresetAudioEmbedPlacement: String, Codable, CaseIterable, Sendable, Identifiable {
    case top
    case bottom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .top: return "Top"
        case .bottom: return "Bottom"
        }
    }
}

/// Per-preset legacy file export settings. `usesCustomExportSettings` is kept
/// for migration from the old global Files tab.
public struct CapturePresetExportSettings: Codable, Equatable, Sendable {
    public var usesCustomExportSettings: Bool
    public var exportEnabled: Bool
    public var format: ExportFileFormat
    public var mode: ExportFileMode
    public var folderBookmark: Data?
    public var folderName: String
    public var audioFolderBookmark: Data?
    public var audioFolderName: String
    public var newFileNameTemplate: String
    public var appendFileName: String
    public var markdownTemplateEnabled: Bool
    public var markdownTemplateBookmark: Data?
    public var markdownTemplateName: String
    public var mdObsidianEnabled: Bool
    public var yamlUsesMarkdownExtension: Bool
    public var yamlProperties: Set<ExportYAMLProperty>
    public var embedAudioInMarkdown: Bool
    public var audioEmbedPlacement: CapturePresetAudioEmbedPlacement
    /// Opt-in per-preset HTTP delivery. Existing archives decode as disabled.
    public var urlDelivery: CapturePresetURLDeliverySettings

    public init(
        usesCustomExportSettings: Bool = true,
        exportEnabled: Bool = true,
        format: ExportFileFormat = .md,
        mode: ExportFileMode = .newFile,
        folderBookmark: Data? = nil,
        folderName: String = "",
        audioFolderBookmark: Data? = nil,
        audioFolderName: String = "",
        newFileNameTemplate: String = TranscriptFileExporter.defaultNewFileNameTemplate,
        appendFileName: String = TranscriptFileExporter.defaultAppendFileName,
        markdownTemplateEnabled: Bool = false,
        markdownTemplateBookmark: Data? = nil,
        markdownTemplateName: String = "",
        mdObsidianEnabled: Bool = false,
        yamlUsesMarkdownExtension: Bool = false,
        yamlProperties: Set<ExportYAMLProperty> = ExportYAMLProperty.defaultSelection,
        embedAudioInMarkdown: Bool = false,
        audioEmbedPlacement: CapturePresetAudioEmbedPlacement = .bottom,
        urlDelivery: CapturePresetURLDeliverySettings = CapturePresetURLDeliverySettings()
    ) {
        self.usesCustomExportSettings = usesCustomExportSettings
        self.exportEnabled = exportEnabled
        self.format = format
        self.mode = mode
        self.folderBookmark = folderBookmark
        self.folderName = folderName
        self.audioFolderBookmark = audioFolderBookmark
        self.audioFolderName = audioFolderName
        self.newFileNameTemplate = newFileNameTemplate
        self.appendFileName = appendFileName
        self.markdownTemplateEnabled = markdownTemplateEnabled
        self.markdownTemplateBookmark = markdownTemplateBookmark
        self.markdownTemplateName = markdownTemplateName
        self.mdObsidianEnabled = mdObsidianEnabled
        self.yamlUsesMarkdownExtension = yamlUsesMarkdownExtension
        self.yamlProperties = yamlProperties
        self.embedAudioInMarkdown = embedAudioInMarkdown
        self.audioEmbedPlacement = audioEmbedPlacement
        self.urlDelivery = urlDelivery
    }

    private enum CodingKeys: String, CodingKey {
        case usesCustomExportSettings
        case exportEnabled
        case format
        case mode
        case folderBookmark
        case folderName
        case audioFolderBookmark
        case audioFolderName
        case newFileNameTemplate
        case appendFileName
        case markdownTemplateEnabled
        case markdownTemplateBookmark
        case markdownTemplateName
        case mdObsidianEnabled
        case yamlUsesMarkdownExtension
        case yamlProperties
        case embedAudioInMarkdown
        case audioEmbedPlacement
        case urlDelivery
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        usesCustomExportSettings = try container.decodeIfPresent(Bool.self, forKey: .usesCustomExportSettings) ?? false
        exportEnabled = try container.decodeIfPresent(Bool.self, forKey: .exportEnabled) ?? true
        format = try container.decodeIfPresent(ExportFileFormat.self, forKey: .format) ?? .md
        mode = try container.decodeIfPresent(ExportFileMode.self, forKey: .mode) ?? .newFile
        folderBookmark = try container.decodeIfPresent(Data.self, forKey: .folderBookmark)
        folderName = try container.decodeIfPresent(String.self, forKey: .folderName) ?? ""
        audioFolderBookmark = try container.decodeIfPresent(Data.self, forKey: .audioFolderBookmark)
        audioFolderName = try container.decodeIfPresent(String.self, forKey: .audioFolderName) ?? ""
        newFileNameTemplate = try container.decodeIfPresent(String.self, forKey: .newFileNameTemplate)
            ?? TranscriptFileExporter.defaultNewFileNameTemplate
        appendFileName = try container.decodeIfPresent(String.self, forKey: .appendFileName)
            ?? TranscriptFileExporter.defaultAppendFileName
        markdownTemplateEnabled = try container.decodeIfPresent(Bool.self, forKey: .markdownTemplateEnabled) ?? false
        markdownTemplateBookmark = try container.decodeIfPresent(Data.self, forKey: .markdownTemplateBookmark)
        markdownTemplateName = try container.decodeIfPresent(String.self, forKey: .markdownTemplateName) ?? ""
        mdObsidianEnabled = try container.decodeIfPresent(Bool.self, forKey: .mdObsidianEnabled) ?? false
        yamlUsesMarkdownExtension = try container.decodeIfPresent(Bool.self, forKey: .yamlUsesMarkdownExtension) ?? false
        let decodedYAMLProperties = try container.decodeIfPresent(Set<ExportYAMLProperty>.self, forKey: .yamlProperties)
        if let decodedYAMLProperties, !decodedYAMLProperties.isEmpty {
            yamlProperties = decodedYAMLProperties
        } else {
            yamlProperties = ExportYAMLProperty.defaultSelection
        }
        embedAudioInMarkdown = try container.decodeIfPresent(Bool.self, forKey: .embedAudioInMarkdown) ?? false
        audioEmbedPlacement = try container.decodeIfPresent(CapturePresetAudioEmbedPlacement.self, forKey: .audioEmbedPlacement) ?? .bottom
        urlDelivery = try container.decodeIfPresent(CapturePresetURLDeliverySettings.self, forKey: .urlDelivery)
            ?? CapturePresetURLDeliverySettings()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(usesCustomExportSettings, forKey: .usesCustomExportSettings)
        try container.encode(exportEnabled, forKey: .exportEnabled)
        try container.encode(format, forKey: .format)
        try container.encode(mode, forKey: .mode)
        try container.encodeIfPresent(folderBookmark, forKey: .folderBookmark)
        try container.encode(folderName, forKey: .folderName)
        try container.encodeIfPresent(audioFolderBookmark, forKey: .audioFolderBookmark)
        try container.encode(audioFolderName, forKey: .audioFolderName)
        try container.encode(newFileNameTemplate, forKey: .newFileNameTemplate)
        try container.encode(appendFileName, forKey: .appendFileName)
        try container.encode(markdownTemplateEnabled, forKey: .markdownTemplateEnabled)
        try container.encodeIfPresent(markdownTemplateBookmark, forKey: .markdownTemplateBookmark)
        try container.encode(markdownTemplateName, forKey: .markdownTemplateName)
        try container.encode(mdObsidianEnabled, forKey: .mdObsidianEnabled)
        try container.encode(yamlUsesMarkdownExtension, forKey: .yamlUsesMarkdownExtension)
        try container.encode(yamlProperties.sorted { $0.rawValue < $1.rawValue }, forKey: .yamlProperties)
        try container.encode(embedAudioInMarkdown, forKey: .embedAudioInMarkdown)
        try container.encode(audioEmbedPlacement, forKey: .audioEmbedPlacement)
        try container.encode(urlDelivery, forKey: .urlDelivery)
    }
}

private enum CapturePresetWriteLockError: Error {
    case unavailable
}

public enum CapturePresetStore {
    /// Stable legacy storage keys. The user-facing concept is now a Capture
    /// Preset, but existing installs, widgets, shortcuts, and extensions must
    /// continue reading the same App Group records.
    public static let flowsKey = "recordingFlows"
    public static let selectedFlowIdKey = "selectedRecordingFlowId"
    private static let retiredRouteIDsKey = "retiredCapturePresetRouteIDs"
    private static let retiredPresetIDsKey = "retiredCapturePresetIDs"

    public static let generalId = "general"
    public static let defaultSymbolName = "waveform"
    private static let deprecatedBuiltInFlowIds: Set<String> = ["dream", "todo", "meeting"]
    private static let legacyDefaultSymbolName = "text.alignleft"

    /// One-time migration marker for the unified Apple Intelligence gate.
    /// See `migrateProcessingGate(_:defaults:)`.
    public static let processingGateMigrationVersionKey = "capturePresetProcessingGateMigrationVersion"
    public static let currentProcessingGateMigrationVersion = 1

    public static var defaultFlow: CapturePreset {
        CapturePreset(
            id: generalId,
            name: "Default",
            symbolName: defaultSymbolName,
            isBuiltIn: true,
            kind: .general,
            staticFrontmatter: ["type": "capture"],
            postProcessingMode: .clean,
            captureProcessingEnabled: false
        )
    }

    /// The route to select after `deletedID` is deleted. Prefers an enabled route
    /// that can actually deliver (it has a destination), so deleting the active
    /// route never strands the composer on the destination-less built-in Default.
    public static func fallbackPresetID(afterDeleting deletedID: String, from presets: [CapturePreset]) -> String {
        let remaining = presets.filter { $0.id != deletedID }
        return remaining.first { $0.isEnabled && !$0.isBuiltIn && $0.captureDestinationID != nil }?.id
            ?? remaining.first { $0.isEnabled && $0.id != generalId }?.id
            ?? generalId
    }

    public static var defaultFlows: [CapturePreset] {
        [defaultFlow]
    }

    public static func makeCustomFlow() -> CapturePreset {
        CapturePreset(
            id: "custom-\(UUID().uuidString.lowercased())",
            name: "Custom Route",
            symbolName: "slider.horizontal.3",
            isBuiltIn: false,
            kind: .custom,
            staticFrontmatter: [:],
            postProcessingMode: .custom,
            captureProcessingEnabled: false
        )
    }

    public static func loadFlows(
        defaults: UserDefaults? = AppConstants.sharedDefaults,
        persistMigrations: Bool = true
    ) -> [CapturePreset] {
        guard let defaults else { return defaultFlows }
        let decoder = JSONDecoder()
        let storedData = defaults.data(forKey: flowsKey)
        let stored = storedData.flatMap { try? decoder.decode([CapturePreset].self, from: $0) } ?? []
        // Decoding discards PR #35's plaintext header values. Compare the raw
        // archive too: decoded equality alone would leave those secrets in
        // UserDefaults when no unrelated migration needs to save the presets.
        let rawPresets = storedData.flatMap {
            (try? JSONSerialization.jsonObject(with: $0)) as? [[String: Any]]
        } ?? []
        let requiresURLDeliveryRedaction = rawPresets.contains { preset in
            guard let export = preset["exportSettings"] as? [String: Any],
                  let url = export["urlDelivery"] as? [String: Any],
                  let headers = url["customHeaders"] as? [String: String] else { return false }
            return !headers.isEmpty
        }

        if stored.isEmpty {
            var flows = defaultFlows
            if let legacySettings = legacyFileExportSettings(from: defaults) {
                for index in flows.indices {
                    flows[index].exportSettings = legacySettings
                }
            }
            if persistMigrations {
                saveFlows(flows, defaults: defaults)
                // Fresh installs ship with the unified gate semantics already
                // in effect — stamp the marker so the legacy opt-in migration
                // can never run against values the user sets from here on.
                defaults.set(
                    currentProcessingGateMigrationVersion,
                    forKey: processingGateMigrationVersionKey
                )
            }
            return flows
        }

        // Keep the single default flow and user-created custom flows. Earlier
        // builds shipped Dream/Todo/Meeting built-ins; migrate those away while
        // preserving any custom flows the user created.
        var migrated = stored.filter { flow in
            !deprecatedBuiltInFlowIds.contains(flow.id) && !(flow.isBuiltIn && flow.id != generalId)
        }
        if let defaultIndex = migrated.firstIndex(where: { $0.id == generalId }),
           migrated[defaultIndex].isBuiltIn {
            if migrated[defaultIndex].name == "General Note" {
                migrated[defaultIndex].name = defaultFlow.name
            }
            if migrated[defaultIndex].symbolName == legacyDefaultSymbolName {
                migrated[defaultIndex].symbolName = defaultFlow.symbolName
            }
        }
        if !migrated.contains(where: { $0.id == generalId }) {
            migrated.insert(defaultFlow, at: 0)
        }

        // Capture Presets now apply to every capture modality. The old generated default
        // would otherwise label typed, photo, file, and scan captures as voice.
        for index in migrated.indices {
            let legacyType = migrated[index].staticFrontmatter["type"]?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if legacyType == "voice-note" {
                migrated[index].staticFrontmatter["type"] = "capture"
            }
        }

        migrateFileExportSettingsToFlows(&migrated, defaults: defaults)

        // Preserve existing workflows exactly: the legacy toggle controlled
        // typed text while voice enrichment was implicit. Existing toggle-off
        // presets with an active mode therefore become enabled for Voice Only;
        // fresh installs are handled above and remain fully off by default.
        let processingGateMigrationPending =
            defaults.integer(forKey: processingGateMigrationVersionKey)
                < currentProcessingGateMigrationVersion
        if processingGateMigrationPending {
            migrateProcessingGate(&migrated)
        }

        if persistMigrations, migrated != stored || requiresURLDeliveryRedaction {
            saveFlows(migrated, defaults: defaults)
        }
        if persistMigrations, processingGateMigrationPending {
            // Stamped only alongside persisting loads so a user's later
            // opt-out is never re-migrated, while non-persisting reads simply
            // re-derive the same result until a persisting load lands.
            defaults.set(
                currentProcessingGateMigrationVersion,
                forKey: processingGateMigrationVersionKey
            )
        }
        return migrated
    }

    /// Legacy semantics: "Apply to Capture Text" gated typed text only while
    /// voice enrichment was implicit. Preserve every existing workflow:
    /// - legacy toggle on + mode ≠ Keep Original → gate on + `.both`
    /// - legacy toggle off + mode ≠ Keep Original → gate on + `.voiceOnly`
    /// - mode == Keep Original → untouched
    /// Fresh installs stamp the migration marker before returning and default
    /// fully off. Runs at most once per install (version-keyed).
    private static func migrateProcessingGate(_ flows: inout [CapturePreset]) {
        for index in flows.indices where flows[index].postProcessingMode != .none {
            if flows[index].captureProcessingEnabled {
                flows[index].captureProcessingScope = .both
            } else {
                flows[index].captureProcessingEnabled = true
                flows[index].captureProcessingScope = .voiceOnly
            }
        }
    }

    private static func migrateFileExportSettingsToFlows(_ flows: inout [CapturePreset], defaults: UserDefaults) {
        let legacySettings = legacyFileExportSettings(from: defaults)
        for index in flows.indices where !flows[index].exportSettings.usesCustomExportSettings {
            if let legacySettings {
                flows[index].exportSettings = legacySettings
            } else {
                flows[index].exportSettings.usesCustomExportSettings = true
            }
        }
    }

    private static func legacyFileExportSettings(from defaults: UserDefaults) -> CapturePresetExportSettings? {
        let legacyKeys = [
            AppConstants.fileExportEnabledKey,
            AppConstants.fileExportFormatKey,
            AppConstants.fileExportModeKey,
            AppConstants.fileExportBookmarkKey,
            AppConstants.fileExportYAMLPropertiesKey,
            AppConstants.fileExportYAMLObsidianBasesKey,
            AppConstants.fileExportMDObsidianKey,
            AppConstants.fileExportNewFileNameTemplateKey,
            AppConstants.fileExportAppendFileNameKey,
            AppConstants.fileExportTemplateEnabledKey,
            AppConstants.fileExportTemplateBookmarkKey,
            AppConstants.fileExportTemplateNameKey,
        ]
        guard legacyKeys.contains(where: { defaults.object(forKey: $0) != nil }) else { return nil }

        let formatRaw = defaults.string(forKey: AppConstants.fileExportFormatKey) ?? ExportFileFormat.txt.rawValue
        let modeRaw = defaults.string(forKey: AppConstants.fileExportModeKey) ?? ExportFileMode.newFile.rawValue
        let bookmark = defaults.data(forKey: AppConstants.fileExportBookmarkKey)
        let templateBookmark = defaults.data(forKey: AppConstants.fileExportTemplateBookmarkKey)
        let yamlRaw = defaults.array(forKey: AppConstants.fileExportYAMLPropertiesKey) as? [String]
        let yamlProperties = Set((yamlRaw ?? []).compactMap(ExportYAMLProperty.init(rawValue:)))

        return CapturePresetExportSettings(
            usesCustomExportSettings: true,
            exportEnabled: defaults.bool(forKey: AppConstants.fileExportEnabledKey),
            format: ExportFileFormat(rawValue: formatRaw) ?? .txt,
            mode: ExportFileMode(rawValue: modeRaw) ?? .newFile,
            folderBookmark: bookmark,
            folderName: bookmark.flatMap(resolvedBookmarkName(_:)) ?? "",
            newFileNameTemplate: defaults.string(forKey: AppConstants.fileExportNewFileNameTemplateKey)
                ?? TranscriptFileExporter.defaultNewFileNameTemplate,
            appendFileName: defaults.string(forKey: AppConstants.fileExportAppendFileNameKey)
                ?? TranscriptFileExporter.defaultAppendFileName,
            markdownTemplateEnabled: defaults.bool(forKey: AppConstants.fileExportTemplateEnabledKey),
            markdownTemplateBookmark: templateBookmark,
            markdownTemplateName: defaults.string(forKey: AppConstants.fileExportTemplateNameKey)
                ?? templateBookmark.flatMap(resolvedBookmarkName(_:))
                ?? "",
            mdObsidianEnabled: defaults.bool(forKey: AppConstants.fileExportMDObsidianKey),
            yamlUsesMarkdownExtension: defaults.bool(forKey: AppConstants.fileExportYAMLObsidianBasesKey),
            yamlProperties: yamlProperties.isEmpty ? ExportYAMLProperty.defaultSelection : yamlProperties
        )
    }

    private static func resolvedBookmarkName(_ bookmarkData: Data) -> String? {
        var isStale = false
        return try? URL(resolvingBookmarkData: bookmarkData, bookmarkDataIsStale: &isStale).lastPathComponent
    }

    /// Persists the foreground “always send without location” decision in the
    /// preset itself so extensions and automation observe the same policy.
    public static func setLocationUnavailableBehavior(
        _ behavior: CaptureLocationUnavailableBehavior,
        presetID: String,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) {
        guard let defaults else { return }
        withPresetWriteLock(at: presetWriteLockURL) {
            var flows = loadFlows(defaults: defaults, persistMigrations: false)
            guard let index = flows.firstIndex(where: { $0.id == presetID }) else { return }
            flows[index].locationPolicy.unavailableBehavior = behavior
            saveFlowsWithoutLock(
                preservingMigratedRouteOwnership(in: flows, defaults: defaults),
                defaults: defaults
            )
        }
    }

    /// Enables or disables origin-time location capture on one preset, with an
    /// optional explicit metadata-output choice. Token-driven capture surfaces
    /// pass `false` so their one-tap fix cannot silently change note metadata.
    public static func setLocationEnabled(
        _ enabled: Bool,
        metadataOutputEnabled: Bool? = nil,
        presetID: String,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) {
        guard let defaults else { return }
        withPresetWriteLock(at: presetWriteLockURL) {
            var flows = loadFlows(defaults: defaults, persistMigrations: false)
            guard let index = flows.firstIndex(where: { $0.id == presetID }) else { return }
            var changed = flows[index].locationPolicy.isEnabled != enabled
            flows[index].locationPolicy.isEnabled = enabled
            if let metadataOutputEnabled,
               flows[index].locationPolicy.metadataOutputEnabled != metadataOutputEnabled {
                flows[index].locationPolicy.metadataOutputEnabled = metadataOutputEnabled
                changed = true
            }
            guard changed else { return }
            saveFlowsWithoutLock(
                preservingMigratedRouteOwnership(in: flows, defaults: defaults),
                defaults: defaults
            )
        }
    }

    public static func saveFlows(
        _ flows: [CapturePreset],
        defaults: UserDefaults? = AppConstants.sharedDefaults,
        widgetRefresh: CapturePresetWidgetRefresh = .live
    ) {
        guard let defaults else { return }
        withPresetWriteLock(at: presetWriteLockURL) {
            saveFlowsWithoutLock(
                preservingMigratedRouteOwnership(in: flows, defaults: defaults),
                defaults: defaults,
                widgetRefresh: widgetRefresh
            )
        }
    }

    fileprivate static func saveFlowsWithoutLock(
        _ flows: [CapturePreset],
        defaults: UserDefaults,
        widgetRefresh: CapturePresetWidgetRefresh = .live
    ) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(flows) else { return }
        let previous = defaults.data(forKey: flowsKey)
        defaults.set(data, forKey: flowsKey)
        // Enqueue only after local readback and a changed widget fingerprint.
        // The adapter never reenters this store or changes its route/write lock.
        widgetRefresh.profilesDidWrite(before: previous, written: data, defaults: defaults)
    }

    private static func preservingMigratedRouteOwnership(
        in incoming: [CapturePreset],
        defaults: UserDefaults
    ) -> [CapturePreset] {
        let retiredPresetIDs = Set(defaults.stringArray(forKey: retiredPresetIDsKey) ?? [])
        let activeIncoming = incoming.filter { !retiredPresetIDs.contains($0.id) }
        guard CapturePresetProfileStore.hasOwnedRouteMigration(defaults: defaults),
              let data = defaults.data(forKey: flowsKey),
              let current = try? JSONDecoder().decode([CapturePreset].self, from: data) else {
            return activeIncoming
        }
        let currentByID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        let retiredRouteIDs = retiredRouteIDs(defaults: defaults)
        var currentRouteOwners: [UUID: String] = [:]
        for preset in current {
            if let routeID = preset.captureDestinationID,
               currentRouteOwners[routeID] == nil {
                currentRouteOwners[routeID] = preset.id
            }
        }
        return activeIncoming.map { proposed in
            guard let saved = currentByID[proposed.id] else { return proposed }
            let routeBelongsToAnotherPreset = proposed.captureDestinationID.flatMap {
                currentRouteOwners[$0]
            }.map { $0 != proposed.id } == true
            let savedRouteWasExplicitlyRetired = saved.captureDestinationID.map {
                retiredRouteIDs.contains($0)
            } == true
            let wouldEraseMigratedOwnership = saved.captureDestinationID != nil
                && proposed.captureDestinationID != saved.captureDestinationID
                && !savedRouteWasExplicitlyRetired
            let containsLegacyOverrides = proposed.capturePlacementOverride != nil
                || proposed.captureEntryTemplateID != nil
            guard routeBelongsToAnotherPreset
                    || wouldEraseMigratedOwnership
                    || containsLegacyOverrides else {
                return proposed
            }
            var merged = proposed
            merged.captureDestinationID = saved.captureDestinationID
            merged.capturePlacementOverride = nil
            merged.captureEntryTemplateID = nil
            return merged
        } + current.filter { saved in
            !activeIncoming.contains(where: { $0.id == saved.id })
                && !retiredPresetIDs.contains(saved.id)
        }
    }

    /// Directory for the cross-process preset write lock. Nil uses the App
    /// Group capture directory. Tests inject a temporary directory so preset
    /// saves never touch (or depend on) the real App Group container.
    public static var writeLockDirectoryOverride: URL?

    private static var presetWriteLockURL: URL {
        let lockName = "capture-preset-writes.lock"
        if let writeLockDirectoryOverride {
            return writeLockDirectoryOverride.appendingPathComponent(lockName, isDirectory: false)
        }
        if let captureDirectory = AppConstants.captureDirectoryURL,
           (try? FileManager.default.createDirectory(at: captureDirectory, withIntermediateDirectories: true)) != nil {
            return captureDirectory.appendingPathComponent(lockName, isDirectory: false)
        }
        // No writable App Group (unsigned builds, sandboxed test runners):
        // a process-local lock is still better than silently dropping saves.
        return FileManager.default.temporaryDirectory.appendingPathComponent(lockName, isDirectory: false)
    }

    fileprivate static func withPresetWriteLock(
        at lockURL: URL,
        operation: () -> Void
    ) {
        guard let descriptor = presetWriteLockDescriptor(at: lockURL),
              acquirePresetWriteLock(descriptor) else {
            return
        }
        defer {
            flock(descriptor, LOCK_UN)
            close(descriptor)
        }
        operation()
    }

    fileprivate static func withPresetWriteLock<T>(
        at lockURL: URL,
        operation: () async throws -> T
    ) async throws -> T {
        guard let descriptor = presetWriteLockDescriptor(at: lockURL),
              acquirePresetWriteLock(descriptor) else {
            throw CapturePresetWriteLockError.unavailable
        }
        defer {
            flock(descriptor, LOCK_UN)
            close(descriptor)
        }
        return try await operation()
    }

    private static func presetWriteLockDescriptor(at lockURL: URL) -> Int32? {
        do {
            try FileManager.default.createDirectory(
                at: lockURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } catch {
            return nil
        }
        while true {
            let descriptor = open(
                lockURL.path,
                O_CREAT | O_RDWR,
                S_IRUSR | S_IWUSR
            )
            if descriptor >= 0 { return descriptor }
            if errno != EINTR { return nil }
        }
    }

    private static func acquirePresetWriteLock(_ descriptor: Int32) -> Bool {
        while flock(descriptor, LOCK_EX) != 0 {
            if errno != EINTR {
                close(descriptor)
                return false
            }
        }
        return true
    }

    fileprivate struct OwnedRouteMigrationPlan: Sendable {
        var library: CaptureLibraryEnvelope
        var presets: [CapturePreset]
        var marksInitialMigrationComplete: Bool
    }

    /// Converts the old many-to-many workflow + Destination library into one
    /// owned Markdown route per Capture Preset. Planning is pure: callers must
    /// save the route library first, then publish the matching preset records.
    /// Clone IDs are deterministic so an interrupted migration can be replayed
    /// without producing dangling references or losing legacy overrides.
    fileprivate static func ownedRouteMigrationPlan(
        library originalLibrary: CaptureLibraryEnvelope,
        defaults: UserDefaults
    ) -> OwnedRouteMigrationPlan? {
        let originalPresets = loadFlows(
            defaults: defaults,
            persistMigrations: false
        )
        var presets = originalPresets
        var library = originalLibrary
        guard !presets.isEmpty else { return nil }

        let isInitialMigration = !CapturePresetProfileStore.hasOwnedRouteMigration(defaults: defaults)
        let retiredIDs = retiredRouteIDs(defaults: defaults)
        let validRouteIDs = Set(library.destinations.map(\.id))
        let fallbackID: UUID? = isInitialMigration
            ? library.defaultDestinationID.flatMap {
                validRouteIDs.contains($0) && !retiredIDs.contains($0) ? $0 : nil
            } ?? library.destinations.first(where: { !retiredIDs.contains($0.id) })?.id
            : nil
        let selectedID = CapturePresetProfileStore.selectedProfileID(defaults: defaults)

        var orderedIndices: [Int] = []
        if let selectedID,
           let selectedIndex = presets.firstIndex(where: { $0.id == selectedID }) {
            orderedIndices.append(selectedIndex)
        }
        if let defaultIndex = presets.firstIndex(where: { $0.id == generalId }),
           !orderedIndices.contains(defaultIndex) {
            orderedIndices.append(defaultIndex)
        }
        orderedIndices.append(contentsOf: presets.indices.filter { !orderedIndices.contains($0) })

        var claimedRouteIDs = Set<UUID>()
        for index in orderedIndices {
            let currentID = presets[index].captureDestinationID
                .flatMap { validRouteIDs.contains($0) && !retiredIDs.contains($0) ? $0 : nil }
            let legacyID = isInitialMigration
                ? library.legacyFlowBindings[presets[index].id]
                    .flatMap { validRouteIDs.contains($0) && !retiredIDs.contains($0) ? $0 : nil }
                : nil
            let requestedID = currentID ?? legacyID ?? fallbackID
            guard let requestedID,
                  let source = library.destinations.first(where: { $0.id == requestedID }) else {
                presets[index].captureDestinationID = nil
                continue
            }

            var owned = source
            if claimedRouteIDs.contains(requestedID) {
                owned.id = deterministicOwnedRouteID(
                    presetID: presets[index].id,
                    sourceRouteID: requestedID
                )
            }
            owned.name = presets[index].visibleName ?? String(localized: "Icon-only route", bundle: .main)
            if let placement = presets[index].capturePlacementOverride {
                owned.placement = placement
            }
            // Keep generated title/tags/category on routes that create a note;
            // turn them off on routes that append or prepend to an existing one.
            presets[index].resolveGeneratedMetadataDefault(for: owned)
            if let templateID = presets[index].captureEntryTemplateID {
                owned.entryTemplateID = templateID
            }
            if owned.markdownTemplatePath == nil,
               owned.entryTemplateID == nil,
               owned.entryPrefix.isEmpty,
               owned.entrySuffix.isEmpty,
               let templatePath = migratedVaultTemplatePath(
                   from: presets[index].exportSettings,
                   destination: owned
               ) {
                owned.markdownTemplatePath = templatePath
                // The destination now owns the live template. Clearing the
                // retired voice-only setting prevents a later user removal
                // from being re-imported on every library load.
                presets[index].exportSettings.markdownTemplateEnabled = false
                presets[index].exportSettings.markdownTemplateBookmark = nil
                presets[index].exportSettings.markdownTemplateName = ""
            }

            if let existingIndex = library.destinations.firstIndex(where: { $0.id == owned.id }) {
                library.destinations[existingIndex] = owned
            } else {
                library.destinations.append(owned)
            }
            presets[index].captureDestinationID = owned.id
            presets[index].capturePlacementOverride = nil
            presets[index].captureEntryTemplateID = nil
            claimedRouteIDs.insert(owned.id)
        }

        // Only the one-time legacy migration promotes unbound destinations.
        // New presets deliberately remain unconfigured until the user chooses
        // their destination; retired routes remain hidden for queued delivery.
        if isInitialMigration {
            let orphanedRoutes = library.destinations.filter {
                !claimedRouteIDs.contains($0.id) && !retiredIDs.contains($0.id)
            }
            for route in orphanedRoutes {
                let presetID = "route-\(route.id.uuidString.lowercased())"
                if let existingIndex = presets.firstIndex(where: { $0.id == presetID }) {
                    presets[existingIndex].captureDestinationID = route.id
                } else {
                    presets.append(CapturePreset(
                        id: presetID,
                        name: route.name,
                        symbolName: "folder",
                        isBuiltIn: false,
                        kind: .custom,
                        staticFrontmatter: [:],
                        postProcessingMode: .none,
                        captureProcessingEnabled: false,
                        audioSaveMode: .off,
                        captureDestinationID: route.id
                    ))
                }
                claimedRouteIDs.insert(route.id)
            }
        }

        if let selectedID,
           let selectedRouteID = presets.first(where: { $0.id == selectedID })?.captureDestinationID {
            library.defaultDestinationID = selectedRouteID
        } else {
            library.defaultDestinationID = presets.compactMap(\.captureDestinationID).first
        }

        let changed = library != originalLibrary
            || presets != originalPresets
            || isInitialMigration
        guard changed else { return nil }
        return OwnedRouteMigrationPlan(
            library: library,
            presets: presets,
            marksInitialMigrationComplete: isInitialMigration
        )
    }

    /// Direct compatibility entry point used by tests and migrations that
    /// already own their persistence transaction.
    @discardableResult
    static func migrateToOwnedPresetRoutes(
        library: inout CaptureLibraryEnvelope,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> Bool {
        guard let defaults,
              let plan = ownedRouteMigrationPlan(library: library, defaults: defaults) else {
            return false
        }
        library = plan.library
        saveFlows(plan.presets, defaults: defaults)
        if plan.marksInitialMigrationComplete {
            defaults.set(
                CapturePresetProfileStore.currentOwnedRouteMigrationVersion,
                forKey: CapturePresetProfileStore.ownedRouteMigrationVersionKey
            )
        }
        return true
    }

    /// Carries a preset's retired voice-export template into a newly created
    /// unified destination when the file is inside that destination's vault.
    /// Existing destination formatting always wins.
    public static func migratingLegacyMarkdownTemplate(
        into destination: CaptureDestination,
        from settings: CapturePresetExportSettings
    ) -> CaptureDestination {
        guard destination.markdownTemplatePath == nil,
              destination.entryTemplateID == nil,
              destination.entryPrefix.isEmpty,
              destination.entrySuffix.isEmpty,
              let templatePath = migratedVaultTemplatePath(
                  from: settings,
                  destination: destination
              ) else { return destination }
        var migrated = destination
        migrated.markdownTemplatePath = templatePath
        return migrated
    }

    private static func migratedVaultTemplatePath(
        from settings: CapturePresetExportSettings,
        destination: CaptureDestination
    ) -> String? {
        guard settings.markdownTemplateEnabled,
              let templateBookmark = settings.markdownTemplateBookmark,
              !destination.rootBookmark.isEmpty,
              let rootResolution = try? CaptureBookmarkResolver.resolve(destination.rootBookmark),
              let templateResolution = try? CaptureBookmarkResolver.resolve(templateBookmark),
              !rootResolution.isStale,
              !templateResolution.isStale else { return nil }

        let rootURL = rootResolution.url.standardizedFileURL
        let templateURL = templateResolution.url.standardizedFileURL
        let rootAccess = rootURL.startAccessingSecurityScopedResource()
        let templateAccess = templateURL.startAccessingSecurityScopedResource()
        defer {
            if templateAccess { templateURL.stopAccessingSecurityScopedResource() }
            if rootAccess { rootURL.stopAccessingSecurityScopedResource() }
        }

        guard templateURL.pathExtension.lowercased() == "md" else { return nil }
        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        guard templateURL.path.hasPrefix(rootPrefix) else { return nil }
        let relativePath = String(templateURL.path.dropFirst(rootPrefix.count))
        guard (try? CapturePathValidation.validateRelativePath(relativePath)) != nil,
              FileManager.default.fileExists(atPath: templateURL.path),
              let containedURL = try? CapturePathValidation.containedFileURL(
                  relativePath: relativePath,
                  rootURL: rootURL
              ),
              containedURL.resolvingSymlinksInPath().standardizedFileURL
                == templateURL.resolvingSymlinksInPath().standardizedFileURL else {
            return nil
        }
        return relativePath
    }

    private static func deterministicOwnedRouteID(
        presetID: String,
        sourceRouteID: UUID
    ) -> UUID {
        let bytes = Array("\(sourceRouteID.uuidString.lowercased())|\(presetID)".utf8)
        func fnv1a(seed: UInt64) -> UInt64 {
            bytes.reduce(seed) { hash, byte in
                (hash ^ UInt64(byte)) &* 1_099_511_628_211
            }
        }
        let first = fnv1a(seed: 14_695_981_039_346_656_037)
        let second = fnv1a(seed: 7_809_847_782_469_553_709)
        let hex = String(format: "%016llx%016llx", first, second)
        let uuidString = "\(hex.prefix(8))-\(hex.dropFirst(8).prefix(4))-5\(hex.dropFirst(13).prefix(3))-a\(hex.dropFirst(17).prefix(3))-\(hex.dropFirst(20).prefix(12))"
        return UUID(uuidString: uuidString)!
    }

    public static func retireOwnedRoute(
        _ routeID: UUID?,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) {
        guard let routeID, let defaults else { return }
        withPresetWriteLock(at: presetWriteLockURL) {
            retireOwnedRouteWithoutLock(routeID, defaults: defaults)
        }
    }

    private static func retireOwnedRouteWithoutLock(
        _ routeID: UUID,
        defaults: UserDefaults
    ) {
        var ids = retiredRouteIDs(defaults: defaults)
        ids.insert(routeID)
        defaults.set(ids.map(\.uuidString), forKey: retiredRouteIDsKey)
    }

    fileprivate static func retiredRouteIDs(defaults: UserDefaults) -> Set<UUID> {
        Set((defaults.stringArray(forKey: retiredRouteIDsKey) ?? []).compactMap(UUID.init(uuidString:)))
    }

    /// Whether `id` names a route the user deleted. A deleted route never comes
    /// back, unlike a disabled one, so a draft pinned to it can move on.
    public static func isRetiredPreset(id: String, defaults: UserDefaults? = AppConstants.sharedDefaults) -> Bool {
        Set(defaults?.stringArray(forKey: retiredPresetIDsKey) ?? []).contains(id)
    }

    public static func retirePreset(
        id: String,
        ownedRouteID: UUID?,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) {
        guard let defaults else { return }
        withPresetWriteLock(at: presetWriteLockURL) {
            var ids = Set(defaults.stringArray(forKey: retiredPresetIDsKey) ?? [])
            ids.insert(id)
            defaults.set(Array(ids), forKey: retiredPresetIDsKey)
            if let ownedRouteID {
                retireOwnedRouteWithoutLock(ownedRouteID, defaults: defaults)
            }
            guard let data = defaults.data(forKey: flowsKey),
                  var presets = try? JSONDecoder().decode([CapturePreset].self, from: data) else {
                return
            }
            presets.removeAll { $0.id == id }
            saveFlowsWithoutLock(presets, defaults: defaults)
        }
    }

    /// Imports the retired Capture-library route map exactly once without
    /// overriding newer per-preset choices. New library saves omit the old map.
    @discardableResult
    public static func migrateLegacyCaptureBindings(
        _ bindings: [String: UUID],
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> Int {
        guard !bindings.isEmpty else { return 0 }
        var flows = loadFlows(defaults: defaults)
        var migrated = 0
        for index in flows.indices where flows[index].captureDestinationID == nil {
            if let destinationID = bindings[flows[index].id] {
                flows[index].captureDestinationID = destinationID
                migrated += 1
            }
        }
        if migrated > 0 { saveFlows(flows, defaults: defaults) }
        return migrated
    }

    /// Removes stale precise routes when a capture destination is deleted.
    /// Legacy per-flow export settings remain untouched as a safe fallback.
    @discardableResult
    public static func clearCaptureDestination(
        _ destinationID: UUID,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> Int {
        retireOwnedRoute(destinationID, defaults: defaults)
        var flows = loadFlows(defaults: defaults)
        var cleared = 0
        for index in flows.indices where flows[index].captureDestinationID == destinationID {
            flows[index].captureDestinationID = nil
            cleared += 1
        }
        if cleared > 0 { saveFlows(flows, defaults: defaults) }
        return cleared
    }

    /// Removes stale reusable entry-template defaults when a template is deleted.
    @discardableResult
    public static func clearCaptureEntryTemplate(
        _ templateID: UUID,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> Int {
        var flows = loadFlows(defaults: defaults)
        var cleared = 0
        for index in flows.indices where flows[index].captureEntryTemplateID == templateID {
            flows[index].captureEntryTemplateID = nil
            cleared += 1
        }
        if cleared > 0 { saveFlows(flows, defaults: defaults) }
        return cleared
    }

    public static func selectedFlowId(defaults: UserDefaults? = AppConstants.sharedDefaults) -> String {
        let flows = loadFlows(defaults: defaults)
        let enabled = flows.filter(\.isEnabled)
        let fallback = enabled.first?.id ?? generalId
        guard let stored = defaults?.string(forKey: selectedFlowIdKey),
              flows.contains(where: { $0.id == stored && $0.isEnabled }) else {
            defaults?.set(fallback, forKey: selectedFlowIdKey)
            return fallback
        }
        return stored
    }

    public static func selectedFlow(defaults: UserDefaults? = AppConstants.sharedDefaults) -> CapturePreset {
        let flows = loadFlows(defaults: defaults)
        let selected = selectedFlowId(defaults: defaults)
        return flows.first(where: { $0.id == selected }) ?? flows.first ?? defaultFlows[0]
    }

    public static func flow(id: String?, defaults: UserDefaults? = AppConstants.sharedDefaults) -> CapturePreset? {
        guard let id else { return nil }
        return loadFlows(defaults: defaults).first(where: { $0.id == id })
    }

    /// The model a capture made with `flowID` should transcribe with: the
    /// route's override when it names Automatic or an installed local model,
    /// otherwise the app-wide selection.
    public static func resolvedTranscriptionModelID(
        flowID: String?,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> String {
        let global = defaults?.string(forKey: AppConstants.selectedModelKey)
            ?? AppConstants.defaultTranscriptionBackendID
        guard let raw = flow(id: flowID, defaults: defaults)?.transcriptionModelID?
            .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return global }
        if raw == TranscriptionBackendID.automatic { return raw }
        guard let model = WhisperModelInfo.availableModels.first(where: { $0.id == raw }),
              model.installedModelAccess(defaults: defaults) != nil else { return global }
        return raw
    }

    /// Quality of the audio kept for a recording on `flowID`: the route's
    /// override, or Settings › Recording Quality when the route uses the
    /// default or no longer exists.
    public static func resolvedRecordingQuality(
        flowID: String?,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> RecordingQuality {
        flow(id: flowID, defaults: defaults)?.recordingQuality ?? RecordingQuality.load(from: defaults)
    }

    public static func selectFlow(id: String, defaults: UserDefaults? = AppConstants.sharedDefaults) {
        defaults?.set(id, forKey: selectedFlowIdKey)
    }

    @discardableResult
    public static func selectNextFlow(defaults: UserDefaults? = AppConstants.sharedDefaults) -> CapturePreset {
        let enabled = loadFlows(defaults: defaults).filter(\.isEnabled)
        guard !enabled.isEmpty else { return defaultFlows[0] }
        let current = selectedFlowId(defaults: defaults)
        let currentIndex = enabled.firstIndex(where: { $0.id == current }) ?? -1
        let next = enabled[(currentIndex + 1 + enabled.count) % enabled.count]
        selectFlow(id: next.id, defaults: defaults)
        return next
    }
}

public enum CapturePresetRouteLibrary {
    /// Loads the route library and commits the one-time ownership migration as
    /// a coordinated file transaction. Matching App Group preset records are
    /// published only after the file succeeds. Deterministic IDs make the
    /// operation safely replayable after interruption or concurrent attempts.
    public static func load(
        from store: CaptureLibraryStore,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) async throws -> CaptureLibraryEnvelope {
        guard let defaults else { return try await store.load() }
        let libraryURL = await store.fileURL
        let lockURL = libraryURL.deletingLastPathComponent()
            .appendingPathComponent("capture-preset-writes.lock", isDirectory: false)
        return try await CapturePresetStore.withPresetWriteLock(at: lockURL) {
            let preview = try await store.load()
            guard CapturePresetStore.ownedRouteMigrationPlan(
                library: preview,
                defaults: defaults
            ) != nil else {
                return preview
            }

            let (library, plan) = try await store.updateReturning { latest in
                let plan = CapturePresetStore.ownedRouteMigrationPlan(
                    library: latest,
                    defaults: defaults
                )
                if let plan {
                    latest = plan.library
                }
                return plan
            }
            if let plan {
                CapturePresetStore.saveFlowsWithoutLock(
                    plan.presets,
                    defaults: defaults
                )
                if plan.marksInitialMigrationComplete {
                    defaults.set(
                        CapturePresetProfileStore.currentOwnedRouteMigrationVersion,
                        forKey: CapturePresetProfileStore.ownedRouteMigrationVersionKey
                    )
                }
            }
            return library
        }
    }
}

// MARK: - Legacy source compatibility

public typealias RecordingFlow = CapturePreset
public typealias RecordingFlowStore = CapturePresetStore
public typealias RecordingFlowKind = CapturePresetKind
public typealias RecordingFlowPostProcessingMode = CapturePresetProcessingMode
public typealias RecordingFlowAudioSaveMode = CapturePresetAudioSaveMode
public typealias RecordingFlowAudioEmbedPlacement = CapturePresetAudioEmbedPlacement
public typealias RecordingFlowExportSettings = CapturePresetExportSettings
