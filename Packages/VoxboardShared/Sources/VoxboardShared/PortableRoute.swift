import Foundation
import VoxboardCaptureCore

/// A Route (Capture Preset) in a form that can travel in a share link (#300).
///
/// It carries the route's processing and note-shaping policy and its
/// destination's note target, placement and entry formatting. It never carries
/// device-local state: no folder or file bookmarks, no absolute paths, no URL
/// delivery endpoint or credentials, no location policy and no IDs that the
/// receiving device would reuse. The receiving person picks the folder once;
/// `folderHint` (the sender's folder name) tells them which one.
public struct PortableRoute: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// The sender's preset ID. Importing the same link twice replaces the
    /// earlier import instead of creating a copy; it is never used as a local ID.
    public var originID: String
    /// The name of the folder the sender writes to, shown as "Pick the X folder".
    public var folderHint: String
    public var route: PortableRoutePolicy
    public var destination: PortableRouteDestination?

    public init(
        schemaVersion: Int = PortableRoute.currentSchemaVersion,
        originID: String,
        folderHint: String,
        route: PortableRoutePolicy,
        destination: PortableRouteDestination?
    ) {
        self.schemaVersion = schemaVersion
        self.originID = originID
        self.folderHint = folderHint
        self.route = route
        self.destination = destination
    }

    /// Builds the portable form of `preset`. Entry templates are resolved into
    /// their prefix and suffix text, because template IDs are device-local.
    public init(
        preset: CapturePreset,
        destination: CaptureDestination?,
        entryTemplates: [CaptureEntryTemplate] = []
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.originID = preset.id
        self.folderHint = destination?.rootName ?? ""
        self.route = PortableRoutePolicy(preset: preset)
        self.destination = destination.map {
            PortableRouteDestination(
                destination: $0,
                entryTemplateID: preset.captureEntryTemplateID,
                entryTemplates: entryTemplates
            )
        }
    }

    /// A new local preset with a fresh ID and no destination yet. The
    /// destination is created once the person picks a folder.
    public func makePreset(id: String = "custom-\(UUID().uuidString.lowercased())") -> CapturePreset {
        route.makePreset(id: id)
    }
}

/// The route policy fields that are safe to share. Everything else on
/// `CapturePreset` keeps its default on the receiving device.
public struct PortableRoutePolicy: Codable, Equatable, Sendable {
    public var name: String
    public var symbolName: String
    public var emoji: String?
    public var staticFrontmatter: [String: String]
    public var transcriptPropertyName: String
    public var includeTranscriptInBody: Bool
    public var metadataScope: CapturePresetMetadataScope
    public var postProcessingMode: CapturePresetProcessingMode
    public var customPostProcessingInstruction: String
    public var speakerDiarizationEnabled: Bool
    public var captureProcessingEnabled: Bool
    public var generateImageAltText: Bool
    public var captureProcessingScope: CapturePresetProcessingScope
    public var capturePrompt: String
    /// Nil (absent) lets the receiving device pick from the route's destination.
    public var writesGeneratedMetadata: Bool?
    public var audioSaveMode: CapturePresetAudioSaveMode
    public var audioFilenameTemplate: String
    public var attachmentsFolderName: String
    public var transcriptionEnabled: Bool
    public var recordingQuality: RecordingQuality?
    public var yamlProperties: [ExportYAMLProperty]
    public var embedAudioInMarkdown: Bool
    public var audioEmbedPlacement: CapturePresetAudioEmbedPlacement

    public init(preset: CapturePreset) {
        name = preset.name
        symbolName = preset.symbolName
        emoji = CapturePresetEmoji.normalized(preset.emoji)
        staticFrontmatter = preset.staticFrontmatter
        transcriptPropertyName = preset.transcriptPropertyName
        includeTranscriptInBody = preset.includeTranscriptInBody
        metadataScope = preset.metadataScope
        postProcessingMode = preset.postProcessingMode
        customPostProcessingInstruction = preset.customPostProcessingInstruction
        speakerDiarizationEnabled = preset.speakerDiarizationEnabled
        captureProcessingEnabled = preset.captureProcessingEnabled
        generateImageAltText = preset.generateImageAltText
        captureProcessingScope = preset.captureProcessingScope
        capturePrompt = preset.capturePrompt
        writesGeneratedMetadata = preset.writesGeneratedMetadataSetting
        audioSaveMode = preset.audioSaveMode
        audioFilenameTemplate = preset.audioFilenameTemplate
        attachmentsFolderName = preset.attachmentsFolderName
        transcriptionEnabled = preset.transcriptionEnabled
        recordingQuality = preset.recordingQuality
        yamlProperties = preset.exportSettings.yamlProperties.sorted { $0.rawValue < $1.rawValue }
        embedAudioInMarkdown = preset.exportSettings.embedAudioInMarkdown
        audioEmbedPlacement = preset.exportSettings.audioEmbedPlacement
    }

    public func makePreset(id: String) -> CapturePreset {
        var exportSettings = CapturePresetExportSettings()
        if !yamlProperties.isEmpty {
            exportSettings.yamlProperties = Set(yamlProperties)
        }
        exportSettings.embedAudioInMarkdown = embedAudioInMarkdown
        exportSettings.audioEmbedPlacement = audioEmbedPlacement
        return CapturePreset(
            id: id,
            name: name,
            symbolName: symbolName,
            emoji: emoji,
            isEnabled: true,
            isBuiltIn: false,
            kind: .custom,
            exportSettings: exportSettings,
            staticFrontmatter: staticFrontmatter,
            transcriptPropertyName: transcriptPropertyName,
            includeTranscriptInBody: includeTranscriptInBody,
            metadataScope: metadataScope,
            postProcessingMode: postProcessingMode,
            customPostProcessingInstruction: customPostProcessingInstruction,
            speakerDiarizationEnabled: speakerDiarizationEnabled,
            captureProcessingEnabled: captureProcessingEnabled,
            generateImageAltText: generateImageAltText,
            captureProcessingScope: captureProcessingScope,
            capturePrompt: capturePrompt,
            audioSaveMode: audioSaveMode,
            audioFilenameTemplate: audioFilenameTemplate,
            attachmentsFolderName: attachmentsFolderName,
            transcriptionEnabled: transcriptionEnabled,
            recordingQuality: recordingQuality,
            writesGeneratedMetadata: writesGeneratedMetadata
        )
    }

    /// Copies the shared policy onto an existing local preset, keeping its ID,
    /// destination, pins, location policy, URL delivery and other local state.
    public func apply(to preset: inout CapturePreset) {
        let imported = makePreset(id: preset.id)
        preset.name = imported.name
        preset.symbolName = imported.symbolName
        preset.emoji = imported.emoji
        preset.staticFrontmatter = imported.staticFrontmatter
        preset.transcriptPropertyName = imported.transcriptPropertyName
        preset.includeTranscriptInBody = imported.includeTranscriptInBody
        preset.metadataScope = imported.metadataScope
        preset.postProcessingMode = imported.postProcessingMode
        preset.customPostProcessingInstruction = imported.customPostProcessingInstruction
        preset.speakerDiarizationEnabled = imported.speakerDiarizationEnabled
        preset.captureProcessingEnabled = imported.captureProcessingEnabled
        preset.generateImageAltText = imported.generateImageAltText
        preset.captureProcessingScope = imported.captureProcessingScope
        preset.capturePrompt = imported.capturePrompt
        preset.writesGeneratedMetadataSetting = imported.writesGeneratedMetadataSetting
        preset.audioSaveMode = imported.audioSaveMode
        preset.audioFilenameTemplate = imported.audioFilenameTemplate
        preset.attachmentsFolderName = imported.attachmentsFolderName
        preset.transcriptionEnabled = imported.transcriptionEnabled
        preset.recordingQuality = imported.recordingQuality
        preset.exportSettings.yamlProperties = imported.exportSettings.yamlProperties
        preset.exportSettings.embedAudioInMarkdown = imported.exportSettings.embedAudioInMarkdown
        preset.exportSettings.audioEmbedPlacement = imported.exportSettings.audioEmbedPlacement
    }
}

/// A destination without its folder: note target, placement and entry
/// formatting. Paths are relative to the folder the receiver picks.
public struct PortableRouteDestination: Codable, Equatable, Sendable {
    public var noteTarget: CaptureNoteTarget
    public var placement: CapturePlacement
    public var entryPrefix: String
    public var entrySuffix: String
    public var markdownTemplatePath: String?
    public var attachmentsFolderName: String
    public var retryProtectionEnabled: Bool

    public init(
        noteTarget: CaptureNoteTarget,
        placement: CapturePlacement = .append,
        entryPrefix: String = "",
        entrySuffix: String = "",
        markdownTemplatePath: String? = nil,
        attachmentsFolderName: String = "attachments",
        retryProtectionEnabled: Bool = false
    ) {
        self.noteTarget = noteTarget
        self.placement = placement
        self.entryPrefix = entryPrefix
        self.entrySuffix = entrySuffix
        self.markdownTemplatePath = markdownTemplatePath
        self.attachmentsFolderName = attachmentsFolderName
        self.retryProtectionEnabled = retryProtectionEnabled
    }

    public init(
        destination: CaptureDestination,
        entryTemplateID: UUID? = nil,
        entryTemplates: [CaptureEntryTemplate] = []
    ) {
        let templateID = entryTemplateID ?? destination.entryTemplateID
        let template = templateID.flatMap { id in entryTemplates.first { $0.id == id } }
        self.init(
            noteTarget: destination.noteTarget,
            placement: destination.placement,
            entryPrefix: template?.entryPrefix ?? destination.entryPrefix,
            entrySuffix: template?.entrySuffix ?? destination.entrySuffix,
            markdownTemplatePath: destination.markdownTemplatePath,
            attachmentsFolderName: destination.attachmentsFolderName,
            retryProtectionEnabled: destination.retryProtectionEnabled
        )
    }

    /// A local destination in the folder the receiver picked.
    public func makeDestination(
        id: UUID = UUID(),
        name: String,
        rootBookmark: Data,
        rootName: String
    ) -> CaptureDestination {
        CaptureDestination(
            id: id,
            name: name,
            rootBookmark: rootBookmark,
            rootName: rootName,
            noteTarget: noteTarget,
            placement: placement,
            entryPrefix: entryPrefix,
            entrySuffix: entrySuffix,
            markdownTemplatePath: markdownTemplatePath,
            attachmentsFolderName: attachmentsFolderName,
            retryProtectionEnabled: retryProtectionEnabled
        )
    }

    /// Copies the shared settings onto an existing destination, keeping its
    /// ID and folder.
    public func apply(to destination: inout CaptureDestination) {
        destination.noteTarget = noteTarget
        destination.placement = placement
        destination.entryPrefix = entryPrefix
        destination.entrySuffix = entrySuffix
        destination.entryTemplateID = nil
        destination.markdownTemplatePath = markdownTemplatePath
        destination.attachmentsFolderName = attachmentsFolderName
        destination.retryProtectionEnabled = retryProtectionEnabled
    }
}

// MARK: - Codec

public enum PortableRouteError: Error, Equatable, LocalizedError, Sendable {
    case tooLarge
    case malformed
    case unsupportedVersion(Int)
    case unknownField(String)
    case invalidField(String)

    public var errorDescription: String? {
        switch self {
        case .tooLarge:
            return String(localized: "This Route link is too long to import.", bundle: .main)
        case .malformed:
            return String(localized: "This Route link is damaged or incomplete.", bundle: .main)
        case .unsupportedVersion:
            return String(localized: "This Route link was made by a newer version of Vox.md. Update Vox.md and open it again.", bundle: .main)
        case .unknownField, .invalidField:
            return String(localized: "This Route link contains settings Vox.md can't import.", bundle: .main)
        }
    }
}

/// Encodes a `PortableRoute` as base64url compact JSON and decodes it with
/// strict validation: size cap, schema version, known fields only and length
/// limits on every text field. Nothing in a payload is ever executed.
public enum PortableRouteCodec {
    /// Base64url payload cap, well under URL length limits of share targets.
    public static let maximumPayloadLength = 12_000
    public static let maximumNameLength = 120
    public static let maximumInstructionLength = 2_000
    public static let maximumPromptLength = 500
    public static let maximumFrontmatterEntries = 40
    public static let maximumFrontmatterKeyLength = 64
    public static let maximumFrontmatterValueLength = 1_000
    public static let maximumEntryFormattingLength = 4_000
    public static let maximumPathLength = 512
    public static let maximumFolderHintLength = 255

    private static let topLevelKeys: Set<String> = [
        "schemaVersion", "originID", "folderHint", "route", "destination",
    ]
    private static let routeKeys: Set<String> = [
        "name", "symbolName", "emoji", "staticFrontmatter", "transcriptPropertyName",
        "includeTranscriptInBody", "metadataScope", "postProcessingMode",
        "customPostProcessingInstruction", "speakerDiarizationEnabled",
        "captureProcessingEnabled", "generateImageAltText", "captureProcessingScope",
        "capturePrompt", "writesGeneratedMetadata", "audioSaveMode", "audioFilenameTemplate", "attachmentsFolderName",
        "transcriptionEnabled", "recordingQuality", "yamlProperties", "embedAudioInMarkdown",
        "audioEmbedPlacement",
    ]
    private static let destinationKeys: Set<String> = [
        "noteTarget", "placement", "entryPrefix", "entrySuffix", "markdownTemplatePath",
        "attachmentsFolderName", "retryProtectionEnabled",
    ]
    private static let noteTargetKeys: Set<String> = ["kind", "pathTemplate", "period", "relativePath"]
    private static let placementKeys: Set<String> = [
        "kind", "selector", "missingHeadingBehavior", "headingPosition",
    ]

    public static func encode(_ route: PortableRoute) throws -> String {
        try validate(route)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(route)
        let payload = base64URLEncoded(data)
        guard payload.count <= maximumPayloadLength else { throw PortableRouteError.tooLarge }
        return payload
    }

    public static func decode(_ payload: String) throws -> PortableRoute {
        guard payload.count <= maximumPayloadLength else { throw PortableRouteError.tooLarge }
        guard let data = base64URLDecoded(payload),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PortableRouteError.malformed
        }
        guard let version = object["schemaVersion"] as? Int else { throw PortableRouteError.malformed }
        guard version == PortableRoute.currentSchemaVersion else {
            throw PortableRouteError.unsupportedVersion(version)
        }
        try requireKnownKeys(object, allowed: topLevelKeys, path: "")
        guard let route = object["route"] as? [String: Any] else { throw PortableRouteError.malformed }
        try requireKnownKeys(route, allowed: routeKeys, path: "route.")
        if let destination = object["destination"] {
            guard let destination = destination as? [String: Any] else { throw PortableRouteError.malformed }
            try requireKnownKeys(destination, allowed: destinationKeys, path: "destination.")
            if let target = destination["noteTarget"] as? [String: Any] {
                try requireKnownKeys(target, allowed: noteTargetKeys, path: "destination.noteTarget.")
            }
            if let placement = destination["placement"] as? [String: Any] {
                try requireKnownKeys(placement, allowed: placementKeys, path: "destination.placement.")
            }
        }
        let decoded: PortableRoute
        do {
            decoded = try JSONDecoder().decode(PortableRoute.self, from: data)
        } catch {
            throw PortableRouteError.malformed
        }
        try validate(decoded)
        return decoded
    }

    private static func requireKnownKeys(_ object: [String: Any], allowed: Set<String>, path: String) throws {
        if let unknown = object.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw PortableRouteError.unknownField(path + unknown)
        }
    }

    public static func validate(_ route: PortableRoute) throws {
        guard route.schemaVersion == PortableRoute.currentSchemaVersion else {
            throw PortableRouteError.unsupportedVersion(route.schemaVersion)
        }
        try check(route.originID, "originID", max: 200, allowsEmpty: false)
        try check(route.folderHint, "folderHint", max: maximumFolderHintLength)
        guard !route.folderHint.contains("/"), !route.folderHint.contains("\\"),
              !route.folderHint.hasPrefix("~") else {
            throw PortableRouteError.invalidField("folderHint")
        }

        let policy = route.route
        try check(policy.name, "route.name", max: maximumNameLength)
        try check(policy.symbolName, "route.symbolName", max: 64)
        guard policy.symbolName.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == ".") }) else {
            throw PortableRouteError.invalidField("route.symbolName")
        }
        if let emoji = policy.emoji, CapturePresetEmoji.normalized(emoji) != emoji {
            throw PortableRouteError.invalidField("route.emoji")
        }
        guard policy.staticFrontmatter.count <= maximumFrontmatterEntries else {
            throw PortableRouteError.invalidField("route.staticFrontmatter")
        }
        for (key, value) in policy.staticFrontmatter {
            try check(key, "route.staticFrontmatter", max: maximumFrontmatterKeyLength, allowsEmpty: false)
            try check(value, "route.staticFrontmatter", max: maximumFrontmatterValueLength, allowsNewlines: true)
        }
        try check(policy.transcriptPropertyName, "route.transcriptPropertyName", max: maximumFrontmatterKeyLength)
        try check(
            policy.customPostProcessingInstruction,
            "route.customPostProcessingInstruction",
            max: maximumInstructionLength,
            allowsNewlines: true
        )
        try check(policy.capturePrompt, "route.capturePrompt", max: maximumPromptLength, allowsNewlines: true)
        try check(policy.audioFilenameTemplate, "route.audioFilenameTemplate", max: maximumPathLength)
        try checkFolderName(policy.attachmentsFolderName, "route.attachmentsFolderName")

        guard let destination = route.destination else { return }
        switch destination.noteTarget {
        case .newNote(let template), .rollingNote(let template, _):
            try checkRelativePath(template, "destination.noteTarget", isNote: true)
        case .existingNote(let path):
            try checkRelativePath(path, "destination.noteTarget", isNote: true)
        }
        if case .beneathHeading(let selector, _, _) = destination.placement {
            try check(selector.title, "destination.placement", max: maximumNameLength, allowsEmpty: false)
            if let level = selector.level, !(1...6).contains(level) {
                throw PortableRouteError.invalidField("destination.placement")
            }
        }
        try check(destination.entryPrefix, "destination.entryPrefix", max: maximumEntryFormattingLength, allowsNewlines: true)
        try check(destination.entrySuffix, "destination.entrySuffix", max: maximumEntryFormattingLength, allowsNewlines: true)
        if let path = destination.markdownTemplatePath {
            try checkRelativePath(path, "destination.markdownTemplatePath")
        }
        try checkFolderName(destination.attachmentsFolderName, "destination.attachmentsFolderName")
    }

    private static func check(
        _ value: String,
        _ field: String,
        max: Int,
        allowsEmpty: Bool = true,
        allowsNewlines: Bool = false
    ) throws {
        guard value.count <= max, allowsEmpty || !value.isEmpty else {
            throw PortableRouteError.invalidField(field)
        }
        let forbidden = value.unicodeScalars.contains { scalar in
            guard CharacterSet.controlCharacters.contains(scalar) else { return false }
            return !(allowsNewlines && (scalar == "\n" || scalar == "\t" || scalar == "\r"))
        }
        guard !forbidden else { throw PortableRouteError.invalidField(field) }
    }

    private static func checkRelativePath(_ path: String, _ field: String, isNote: Bool = false) throws {
        try check(path, field, max: maximumPathLength, allowsEmpty: false)
        do {
            if isNote {
                try CapturePathValidation.validateImportedNotePath(path)
            } else {
                try CapturePathValidation.validateRelativePath(path)
                // Imported links never point at hidden folders or files.
                guard !CapturePathValidation.containsHiddenComponent(path) else {
                    throw CaptureModelError.invalidRelativePath(path)
                }
            }
        } catch {
            throw PortableRouteError.invalidField(field)
        }
    }

    /// Empty and the beside-note sentinel are valid; anything else must be a
    /// relative path inside the picked folder.
    private static func checkFolderName(_ name: String, _ field: String) throws {
        guard !name.isEmpty, name != CaptureDestination.besideNoteAttachmentsFolder else { return }
        try checkRelativePath(name, field)
    }

    static func base64URLEncoded(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64URLDecoded(_ string: String) -> Data? {
        guard string.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
            return nil
        }
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: base64)
    }
}

// MARK: - Links

/// The share link format: `https://vox.isolated.tech/r#<payload>`, where the
/// payload sits in the fragment so it never reaches the web server. The page
/// at `/r` opens `voxboard://route-import?d=<payload>`; with the app installed
/// the https link opens the app directly (universal link).
public enum PortableRouteLink {
    public static let webHost = "vox.isolated.tech"
    public static let webPath = "/r"
    public static let importHost = "route-import"

    public static func shareURL(for route: PortableRoute) throws -> URL {
        let payload = try PortableRouteCodec.encode(route)
        guard let url = URL(string: "https://\(webHost)\(webPath)#\(payload)") else {
            throw PortableRouteError.malformed
        }
        return url
    }

    public static func importURL(payload: String) -> URL? {
        var components = URLComponents()
        components.scheme = AppConstants.urlScheme
        components.host = importHost
        components.queryItems = [URLQueryItem(name: "d", value: payload)]
        return components.url
    }

    /// Whether `url` is a Route link: the https share link or the app's
    /// `voxboard://route-import` link.
    public static func isRouteLink(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "https":
            return url.host?.lowercased() == webHost
                && (url.path == webPath || url.path == webPath + "/")
        case AppConstants.urlScheme:
            return url.host?.lowercased() == importHost
        default:
            return false
        }
    }

    /// The payload of a Route link, or nil when `url` is not one or has none.
    /// The https fragment is either `<payload>` or `&`-separated parts that may
    /// include `d=<payload>` and the web page's `code=<offer code>`, which the
    /// app ignores.
    public static func payload(from url: URL) -> String? {
        guard isRouteLink(url) else { return nil }
        if url.scheme?.lowercased() == AppConstants.urlScheme {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            return items?.first(where: { $0.name == "d" })?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let fragment = url.fragment, !fragment.isEmpty else { return nil }
        for part in fragment.split(separator: "&") {
            if part.hasPrefix("d=") { return String(part.dropFirst(2)) }
            if !part.contains("=") { return String(part) }
        }
        return nil
    }
}

// MARK: - Pending imports

/// App Group records for Route imports:
/// - a link opened while the first-run paywall is up, applied after unlock;
/// - the shared destination settings of an imported Route that is still
///   waiting for its folder ("Destination Not Configured");
/// - which local preset each imported Route became, so the same link
///   replaces instead of copying.
public enum PortableRouteImportStore {
    public static let pendingPayloadKey = "pendingRouteImportPayload"
    public static let pendingNotesKey = "pendingRouteImportNotes"
    public static let pendingDestinationsKey = "pendingRouteImportDestinations"
    public static let importedOriginsKey = "importedRouteOrigins"

    public struct PendingDestination: Codable, Equatable, Sendable {
        public var folderHint: String
        public var destination: PortableRouteDestination

        public init(folderHint: String, destination: PortableRouteDestination) {
            self.folderHint = folderHint
            self.destination = destination
        }
    }

    /// Posted when a payload is stored, so an app that is already in front
    /// picks it up at once instead of waiting for the next activation (#501).
    public static let pendingPayloadDidChange = Notification.Name("PortableRouteImportStore.pendingPayloadDidChange")

    public static func setPendingPayload(_ payload: String?, defaults: UserDefaults? = AppConstants.sharedDefaults) {
        if let payload {
            defaults?.set(payload, forKey: pendingPayloadKey)
            NotificationCenter.default.post(name: pendingPayloadDidChange, object: nil)
        } else {
            defaults?.removeObject(forKey: pendingPayloadKey)
        }
    }

    public static func pendingPayload(defaults: UserDefaults? = AppConstants.sharedDefaults) -> String? {
        defaults?.string(forKey: pendingPayloadKey)
    }

    /// Notes for a described Route (#501) waiting with its payload: what
    /// generation corrected and which folder to pick. Tied to the payload so
    /// they never show on a different Route.
    public static func setPendingNotes(
        _ notes: [String],
        forPayload payload: String,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) {
        guard let defaults else { return }
        if notes.isEmpty {
            defaults.removeObject(forKey: pendingNotesKey)
        } else {
            defaults.set(["payload": payload, "notes": notes] as [String: Any], forKey: pendingNotesKey)
        }
    }

    /// The notes saved for `payload`, which are cleared by reading them.
    public static func takePendingNotes(
        forPayload payload: String,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> [String] {
        guard let defaults, let stored = defaults.dictionary(forKey: pendingNotesKey) else { return [] }
        defaults.removeObject(forKey: pendingNotesKey)
        guard stored["payload"] as? String == payload else { return [] }
        return stored["notes"] as? [String] ?? []
    }

    public static func pendingDestination(
        presetID: String,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> PendingDestination? {
        guard let data = defaults?.dictionary(forKey: pendingDestinationsKey)?[presetID] as? Data else { return nil }
        return try? JSONDecoder().decode(PendingDestination.self, from: data)
    }

    public static func setPendingDestination(
        _ pending: PendingDestination?,
        presetID: String,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) {
        guard let defaults else { return }
        var all = defaults.dictionary(forKey: pendingDestinationsKey) ?? [:]
        if let pending, let data = try? JSONEncoder().encode(pending) {
            all[presetID] = data
        } else {
            all.removeValue(forKey: presetID)
        }
        if all.isEmpty {
            defaults.removeObject(forKey: pendingDestinationsKey)
        } else {
            defaults.set(all, forKey: pendingDestinationsKey)
        }
    }

    public static func localPresetID(
        forOrigin originID: String,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> String? {
        (defaults?.dictionary(forKey: importedOriginsKey) as? [String: String])?[originID]
    }

    public static func recordImport(
        originID: String,
        presetID: String,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) {
        guard let defaults else { return }
        var all = (defaults.dictionary(forKey: importedOriginsKey) as? [String: String]) ?? [:]
        all[originID] = presetID
        defaults.set(all, forKey: importedOriginsKey)
    }

    /// The local preset an earlier import of `route` became, or the sender's
    /// own preset when they open their own link.
    public static func existingPreset(
        for route: PortableRoute,
        in presets: [CapturePreset],
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> CapturePreset? {
        if let mapped = localPresetID(forOrigin: route.originID, defaults: defaults),
           let preset = presets.first(where: { $0.id == mapped }) {
            return preset
        }
        return presets.first { $0.id == route.originID && !$0.isBuiltIn }
    }
}
