import Foundation

public struct CapturePresetTextProcessingResult: Equatable, Sendable {
    public var text: String
    public var title: String?
    public var tags: [String]
    public var category: String?
    /// Set by a processor that degraded to the raw text (e.g. `.timedOut`);
    /// nil means the pass applied normally.
    public var enrichmentOutcome: EnrichmentOutcome?

    public init(
        text: String,
        title: String? = nil,
        tags: [String] = [],
        category: String? = nil,
        enrichmentOutcome: EnrichmentOutcome? = nil
    ) {
        self.enrichmentOutcome = enrichmentOutcome
        self.text = text
        self.title = title
        self.tags = tags
        self.category = category
    }
}

public protocol CapturePresetTextProcessing: Sendable {
    func process(
        text: String,
        profile: CapturePresetProfile
    ) async throws -> CapturePresetTextProcessingResult
}

/// Applies a snapshotted Capture Preset to every text-bearing payload while
/// preserving payload associations (for example, an audio transcript remains attached to
/// its audio asset). Backend failures use deterministic/raw fallbacks so local
/// capture delivery never depends on AI availability.
public struct CapturePresetRequestProcessor: Sendable {
    private let textProcessor: (any CapturePresetTextProcessing)?
    private let imageDescriber: (any CaptureImageDescribing)?
    private let imageTimeout: TimeInterval
    private let imageStageTimeout: TimeInterval
    private let requestTimeout: TimeInterval

    public init(
        textProcessor: (any CapturePresetTextProcessing)? = nil,
        imageDescriber: (any CaptureImageDescribing)? = nil,
        imageTimeout: TimeInterval = 10,
        imageStageTimeout: TimeInterval = 30,
        requestTimeout: TimeInterval = 120
    ) {
        self.textProcessor = textProcessor
        self.imageDescriber = imageDescriber
        self.imageTimeout = imageTimeout
        self.imageStageTimeout = imageStageTimeout
        self.requestTimeout = requestTimeout
    }

    public func process(
        _ request: CaptureRequest,
        assetRootURL: URL? = nil,
        onDescribingImages: (@Sendable () async -> Void)? = nil
    ) async -> CaptureRequest {
        guard request.voxProcessingState == .pending,
              let profile = request.voxProfile else {
            return request
        }

        var resolved = request
        var generatedTitle: String?
        var generatedCategory: String?
        var generatedTags: [String] = []
        var enrichmentOutcome: EnrichmentOutcome?
        let deadline = ProcessInfo.processInfo.systemUptime + requestTimeout

        for index in resolved.payloads.indices {
            if Task.isCancelled { return request }
            guard profile.processesText else { break }
            switch resolved.payloads[index] {
            case .text(let text):
                guard profile.captureProcessingScope.appliesToTypedText else { continue }
                let result = await processText(text, profile: profile, deadline: deadline, outcome: &enrichmentOutcome)
                resolved.payloads[index] = .text(result.text)
                mergeMetadata(
                    result,
                    title: &generatedTitle,
                    category: &generatedCategory,
                    tags: &generatedTags
                )

            case .audio(let asset, let transcript):
                guard profile.captureProcessingScope.appliesToVoice,
                      let transcript,
                      !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continue
                }
                let result = await processText(transcript, profile: profile, deadline: deadline, outcome: &enrichmentOutcome)
                resolved.payloads[index] = .audio(asset, transcript: result.text)
                mergeMetadata(
                    result,
                    title: &generatedTitle,
                    category: &generatedCategory,
                    tags: &generatedTags
                )

            case .scannedDocument(let pages, let pdf, let extractedText):
                guard profile.captureProcessingScope.appliesToTypedText,
                      let extractedText,
                      !extractedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continue
                }
                let result = await processText(extractedText, profile: profile, deadline: deadline, outcome: &enrichmentOutcome)
                resolved.payloads[index] = .scannedDocument(
                    pages: pages,
                    pdf: pdf,
                    extractedText: result.text
                )
                mergeMetadata(
                    result,
                    title: &generatedTitle,
                    category: &generatedCategory,
                    tags: &generatedTags
                )

            case .url, .retainedAudio, .image, .file, .sketch:
                continue
            }
        }

        let isImageOnly = CaptureImageOnlyContent.isImageOnly(resolved.payloads)
        // Requests journaled before image-only captures were described carry
        // no locale; describe them in the current one.
        let imageLocale = request.imageDescriptionLocaleIdentifier
            ?? (isImageOnly && profile.describesImageOnlyCaptures ? Locale.current.identifier : nil)
        if let assetRootURL, let locale = imageLocale {
            guard let processedPayloads = await processImagePayloads(
                resolved.payloads,
                profile: profile,
                assetRootURL: assetRootURL,
                localeIdentifier: locale,
                deadline: deadline,
                onDescribingImages: onDescribingImages
            ) else { return request }
            resolved.payloads = processedPayloads
        }
        guard !Task.isCancelled else { return request }
        // An image-only capture has no words to title it by. Title it, as a
        // text capture would be, from what its image shows. Only the title,
        // tags and category are used: the description stays the image's alt
        // text and no text is added to the note.
        if isImageOnly, profile.describesImageOnlyCaptures, generatedTitle == nil,
           let description = CaptureImageOnlyContent.firstDescription(in: resolved.payloads) {
            let result = await processText(description, profile: profile, deadline: deadline, outcome: &enrichmentOutcome)
            guard !Task.isCancelled else { return request }
            mergeMetadata(
                result,
                title: &generatedTitle,
                category: &generatedCategory,
                tags: &generatedTags
            )
        }
        if profile.writesGeneratedMetadata {
            if resolved.frontmatter["title"] == nil, let generatedTitle = nonEmpty(generatedTitle) {
                resolved.frontmatter["title"] = generatedTitle
            }
            if resolved.frontmatter["category"] == nil,
               resolved.frontmatter["type"] == nil,
               let generatedCategory = nonEmpty(generatedCategory) {
                resolved.frontmatter["category"] = generatedCategory
            }
            let combinedTags = unique(profile.staticTags + generatedTags)
            if !combinedTags.isEmpty {
                resolved.frontmatter["tags"] = "[" + combinedTags.joined(separator: ", ") + "]"
            }
        }
        resolved.voxProcessingState = .applied
        resolved.voxEnrichmentOutcome = enrichmentOutcome
        return resolved
    }

    public func processImagePayloads(
        _ payloads: [CapturePayload],
        profile: CapturePresetProfile,
        assetRootURL: URL,
        localeIdentifier: String,
        onDescribingImages: (@Sendable () async -> Void)? = nil
    ) async -> [CapturePayload] {
        await processImagePayloads(
            payloads,
            profile: profile,
            assetRootURL: assetRootURL,
            localeIdentifier: localeIdentifier,
            deadline: ProcessInfo.processInfo.systemUptime + requestTimeout,
            onDescribingImages: onDescribingImages
        ) ?? payloads
    }

    private func processImagePayloads(
        _ payloads: [CapturePayload],
        profile: CapturePresetProfile,
        assetRootURL: URL,
        localeIdentifier: String,
        deadline: TimeInterval,
        onDescribingImages: (@Sendable () async -> Void)? = nil
    ) async -> [CapturePayload]? {
        guard profile.describesImages(in: payloads), let imageDescriber else { return payloads }
        var resolved = payloads
        let imageDeadline = min(deadline, ProcessInfo.processInfo.systemUptime + imageStageTimeout)
        var announced = false
        for index in resolved.indices {
            if Task.isCancelled { return nil }
            let payload = resolved[index]
            let asset: CaptureAssetReference
            switch payload {
            case .image(let image, let text, let origin), .sketch(_, let image, let text, let origin):
                guard CaptureAltTextOrigin.needsDescription(text: text, origin: origin) else { continue }
                asset = image
            default: continue
            }
            let timeout = min(imageTimeout, imageDeadline - ProcessInfo.processInfo.systemUptime)
            guard timeout > 0 else { break }
            if !announced {
                announced = true
                await onDescribingImages?()
            }
            do {
                let output = try await withCaptureProcessingDeadline(timeout: timeout) {
                    try await imageDescriber.describe(
                        asset: asset,
                        assetRootURL: assetRootURL,
                        localeIdentifier: localeIdentifier
                    )
                }
                guard !Task.isCancelled else { return nil }
                guard let text = CaptureImageDescription.validated(output) else { continue }
                switch payload {
                case .image(let image, _, _):
                    resolved[index] = .image(image, altText: text, altTextOrigin: .generated)
                case .sketch(let drawing, let preview, _, _):
                    resolved[index] = .sketch(drawing: drawing, preview: preview, altText: text, altTextOrigin: .generated)
                default: break
                }
            } catch {
                if Task.isCancelled { return nil }
                // Descriptions are optional; never replace the existing label on failure.
            }
        }
        return resolved
    }

    private func processText(
        _ text: String,
        profile: CapturePresetProfile,
        deadline: TimeInterval,
        outcome: inout EnrichmentOutcome?
    ) async -> CapturePresetTextProcessingResult {
        if let textProcessor {
            do {
                let result = try await withCaptureProcessingDeadline(
                    timeout: deadline - ProcessInfo.processInfo.systemUptime,
                    operation: { try await textProcessor.process(text: text, profile: profile) }
                )
                if !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Self.record(result.enrichmentOutcome ?? .applied, into: &outcome)
                    return result
                }
                Self.record(.skipped(.emptyInput), into: &outcome)
            } catch {
                Self.record(EnrichmentOutcome(error: error), into: &outcome)
            }
        }
        return CapturePresetTextProcessingResult(
            text: Self.deterministicText(text, mode: profile.postProcessingMode),
            tags: profile.staticTags,
            category: profile.staticCategory
        )
    }

    /// Keeps the most informative outcome across payloads: any failure wins
    /// over a success, and a timeout wins over a skip.
    private static func record(_ new: EnrichmentOutcome, into current: inout EnrichmentOutcome?) {
        func rank(_ o: EnrichmentOutcome) -> Int {
            switch o {
            case .applied: 0
            case .skipped: 1
            case .timedOut: 2
            }
        }
        if let existing = current, rank(existing) >= rank(new) { return }
        current = new
    }

    public static func deterministicText(
        _ text: String,
        mode: CapturePresetProcessingMode
    ) -> String {
        switch mode {
        case .todoList:
            return formatTodoList(text)
        case .none, .clean, .meetingNotes, .custom:
            return text
        }
    }

    private static func formatTodoList(_ text: String) -> String {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .flatMap { line -> [String] in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return [] }
                if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") {
                    return [trimmed]
                }
                let withoutBullet: String
                if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                    withoutBullet = String(trimmed.dropFirst(2))
                } else {
                    withoutBullet = trimmed
                }
                return withoutBullet
                    .split(separator: ".", omittingEmptySubsequences: true)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .map { "- [ ] " + uppercaseFirst($0) }
            }
        return lines.isEmpty ? text : lines.joined(separator: "\n")
    }

    private static func uppercaseFirst(_ value: String) -> String {
        guard let first = value.first else { return value }
        return String(first).uppercased() + value.dropFirst()
    }

    private func mergeMetadata(
        _ result: CapturePresetTextProcessingResult,
        title: inout String?,
        category: inout String?,
        tags: inout [String]
    ) {
        if title == nil { title = nonEmpty(result.title) }
        if category == nil { category = nonEmpty(result.category) }
        tags = unique(tags + result.tags)
    }

    private func nonEmpty(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    private func unique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { value in
            let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !normalized.isEmpty && seen.insert(normalized).inserted
        }
    }
}

// Legacy source compatibility.
public typealias CaptureVoxTextProcessingResult = CapturePresetTextProcessingResult
public typealias CaptureVoxTextProcessing = CapturePresetTextProcessing
public typealias CaptureVoxRequestProcessor = CapturePresetRequestProcessor
