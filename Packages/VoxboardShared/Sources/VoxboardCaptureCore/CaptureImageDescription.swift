import Foundation

public protocol CaptureImageDescribing: Sendable {
    func describe(
        asset: CaptureAssetReference,
        assetRootURL: URL,
        localeIdentifier: String
    ) async throws -> String?
}

public enum CaptureImageDescription {
    public static let maximumLength = 300

    public static func validated(_ value: String?) -> String? {
        guard let value else { return nil }
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= maximumLength,
              !text.contains("\n"), !text.contains("\r"),
              !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return text
    }

    /// `![description](path)`: the embed written for a generated description.
    /// Nil when the description is not valid alt text.
    public static func markdownEmbed(path: String, description: String?) -> String? {
        guard let text = validated(description) else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/")
        let encodedPath = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
        // Alt text is literal prose, including any Markdown punctuation or entity names.
        let label = text.reduce(into: "") { result, character in
            if character == "&" { result.append("&amp;"); return }
            if "\\`*_[]<>!".contains(character) { result.append("\\") }
            result.append(character)
        }
        return "![\(label)](\(encodedPath))"
    }

    /// `![[path]]`, or `![[path|alias]]` with the alias escaped: the embed
    /// written for an image whose text was not generated.
    public static func obsidianEmbed(path: String, alias: String? = nil) -> String {
        let path = path.replacingOccurrences(of: "]", with: "\\]")
        guard let alias = alias?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty else {
            return "![[\(path)]]"
        }
        let escaped = alias
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "]", with: "\\]")
            .replacingOccurrences(of: "\n", with: " ")
        // Obsidian reads an all-number alias (`300`, `300x200`) as an image size, so
        // a word joiner keeps number-only alt text a caption.
        let isSize = escaped.range(of: #"^\d+(x\d+)?$"#, options: .regularExpression) != nil
        return "![[\(path)|\(isSize ? "\u{2060}" : "")\(escaped)]]"
    }
}

/// A capture with images and no words: a photo, sketch or scan with no typed
/// text, link, transcript or recognized text. An empty transcript (silence, a
/// failed recording) counts as no words.
public enum CaptureImageOnlyContent {
    public static func isImageOnly(_ payloads: [CapturePayload]) -> Bool {
        var hasImage = false
        for payload in payloads {
            switch payload {
            case .image, .sketch:
                hasImage = true
            case .text(let text):
                if hasWords(text) { return false }
            case .audio(_, let transcript):
                if hasWords(transcript) { return false }
            case .scannedDocument(_, _, let extractedText):
                if hasWords(extractedText) { return false }
            case .url:
                return false
            case .retainedAudio, .file:
                continue
            }
        }
        return hasImage
    }

    /// The first image text that says what the capture shows: a generated or
    /// supplied description, never a placeholder label such as "Screenshot".
    public static func firstDescription(in payloads: [CapturePayload]) -> String? {
        for payload in payloads {
            switch payload {
            case .image(_, let text, let origin), .sketch(_, _, let text, let origin):
                guard origin != .placeholder,
                      let text = CaptureImageDescription.validated(text) else { continue }
                return text
            case .text, .url, .audio, .retainedAudio, .file, .scannedDocument:
                continue
            }
        }
        return nil
    }

    private static func hasWords(_ text: String?) -> Bool {
        text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }
}

public extension CapturePresetProfile {
    var processesText: Bool {
        captureProcessingEnabled && postProcessingMode != .none
            && resolvedPostProcessingInstruction != nil
    }

    var processesImages: Bool { captureProcessingEnabled && generateImageAltText }

    /// Whether the images in `payloads` are described. With Image Alt Text off,
    /// a capture that has only images still gets one when the Route processes
    /// text: its description is the only text the note can be titled and found
    /// by.
    func describesImages(in payloads: [CapturePayload]) -> Bool {
        processesImages || (describesImageOnlyCaptures && CaptureImageOnlyContent.isImageOnly(payloads))
    }

    /// Whether an image-only capture is described and titled from its
    /// description with Image Alt Text off. The description stands in for
    /// typed text, so a Route that processes voice only leaves it alone.
    var describesImageOnlyCaptures: Bool {
        processesText && captureProcessingScope.appliesToTypedText
    }

    func processingState(for payloads: [CapturePayload]) -> CapturePresetProcessingState {
        let describesImages = describesImages(in: payloads)
        let pending = payloads.contains { payload in
            switch payload {
            case .text, .scannedDocument:
                return processesText && captureProcessingScope.appliesToTypedText
            case .audio:
                return processesText && captureProcessingScope.appliesToVoice
            case .image(_, let text, let origin), .sketch(_, _, let text, let origin):
                return describesImages && CaptureAltTextOrigin.needsDescription(text: text, origin: origin)
            case .url, .retainedAudio, .file:
                return false
            }
        }
        return pending ? .pending : .applied
    }
}

/// Reads the immutable staged asset without following file or directory symlinks.
/// The image decoder operates on these bounded bytes, never on an external URL.
public enum CaptureImageAssetReader {
    public static let maximumByteCount = 25 * 1_024 * 1_024

    public static func read(asset: CaptureAssetReference, rootURL: URL) throws -> Data? {
        try SecureCaptureFileIO.read(
            relativePath: asset.relativePath,
            rootURL: rootURL,
            maximumByteCount: maximumByteCount
        )
    }
}
