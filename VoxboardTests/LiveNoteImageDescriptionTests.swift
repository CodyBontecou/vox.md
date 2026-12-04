import Foundation
import Testing
import VoxboardShared
@testable import Voxboard

/// Photos added to a note that is already open (Live Notes, e.g. the daily
/// note) are embedded as `![[photo.png]]` straight away and then described on
/// device, the way submitted captures are (#332).
@MainActor
struct LiveNoteImageDescriptionTests {
    private struct Fixture {
        let root: URL
        let vault: URL
        let defaults: UserDefaults
        let suite: String
        let model: QuickCaptureViewModel

        func tearDown() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        func noteOnDisk() throws -> String {
            try String(contentsOf: vault.appendingPathComponent("Vox/2026-12-01.md"), encoding: .utf8)
        }
    }

    private static let processing = CapturePresetProfile(
        id: "daily", name: "Daily", symbolName: "calendar",
        postProcessingMode: .clean, captureProcessingEnabled: true
    )

    private func makeFixture(
        profile: CapturePresetProfile = processing,
        describer: (any CaptureImageDescribing)?
    ) async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = root.appendingPathComponent("vault")
        try FileManager.default.createDirectory(
            at: vault.appendingPathComponent("Vox"), withIntermediateDirectories: true
        )
        try "---\ntype: \"capture\"\n---\n".write(
            to: vault.appendingPathComponent("Vox/2026-12-01.md"), atomically: true, encoding: .utf8
        )
        let destination = CaptureDestination(
            name: "Vault", rootBookmark: try vault.bookmarkData(), rootName: "Vault",
            noteTarget: .existingNote(relativePath: "Vox/2026-12-01.md")
        )
        try await CaptureLibraryStore(fileURL: root.appendingPathComponent(AppConstants.captureLibraryFilename))
            .save(CaptureLibraryEnvelope(destinations: [destination], defaultDestinationID: destination.id))
        let suite = "LiveNoteImageDescription-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let model = QuickCaptureViewModel(
            captureRootURL: root, defaults: defaults, pipeline: CapturePipeline(),
            requestProcessor: CapturePresetRequestProcessor(imageDescriber: describer)
        )
        model.liveNotesEnabled = true
        await model.load()
        var profile = profile
        profile.captureDestinationID = destination.id
        model.voxProfiles = [profile]
        model.draft.voxID = profile.id
        await model.openLiveNote(binding: LiveNoteBinding(
            destinationID: destination.id,
            relativePath: "Vox/2026-12-01.md",
            savedVersion: VaultNoteVersion(sha256: ""),
            entryRequestID: nil,
            presetID: profile.id
        ))
        #expect(model.liveNote != nil)
        return Fixture(root: root, vault: vault, defaults: defaults, suite: suite, model: model)
    }

    private func stagePhoto(_ model: QuickCaptureViewModel) async {
        await model.stageImage(data: Data([1, 2, 3]), filename: "photo.png", contentTypeIdentifier: "public.png")
    }

    @Test func descriptionReplacesTheEmbedAndAutosaves() async throws {
        let describer = LiveNoteImageDescriber(result: "A whiteboard with a sketch of a bridge.")
        let fixture = try await makeFixture(describer: describer)
        defer { fixture.tearDown() }
        let model = fixture.model

        await stagePhoto(model)
        #expect(model.draft.text.contains("![[photo.png]]"), "The photo embeds before it is described")
        #expect(model.draft.additionalPayloads.isEmpty)
        await model.liveNoteImageDescriptionTask?.value

        let described = "![A whiteboard with a sketch of a bridge.](attachments/photo.png)"
        #expect(model.draft.text.contains(described), "\(model.draft.text)")
        #expect(!model.draft.text.contains("![[photo.png]]"))
        #expect(model.draft.text.hasPrefix("---\ntype: \"capture\"\n---\n"), "Frontmatter is unchanged")
        let request = try #require(await describer.requests.first)
        #expect(request.path == "attachments/photo.png", "The vault copy is described")
        #expect(request.root.standardizedFileURL == fixture.vault.standardizedFileURL)
        #expect(await describer.requests.count == 1, "The staged copy isn't described too")
        await model.liveNote?.flush()
        #expect(try fixture.noteOnDisk().contains(described))
        #expect(model.liveNote?.binding.relativePath == "Vox/2026-12-01.md", "The note keeps its path")
    }

    @Test func anEmbedEditedMeanwhileIsLeftAlone() async throws {
        let describer = LiveNoteImageDescriber(result: "A cat on a windowsill.", waits: true)
        let fixture = try await makeFixture(describer: describer)
        defer { fixture.tearDown() }
        let model = fixture.model

        await stagePhoto(model)
        model.draft.text = model.draft.text.replacingOccurrences(
            of: "![[photo.png]]", with: "![[photo.png|my cat]]"
        )
        await describer.release()
        await model.liveNoteImageDescriptionTask?.value

        #expect(model.draft.text.contains("![[photo.png|my cat]]"))
        #expect(!model.draft.text.contains("A cat on a windowsill."))
    }

    @Test func aRemovedEmbedIsLeftAlone() async throws {
        let describer = LiveNoteImageDescriber(result: "A cat on a windowsill.", waits: true)
        let fixture = try await makeFixture(describer: describer)
        defer { fixture.tearDown() }
        let model = fixture.model

        await stagePhoto(model)
        model.draft.text = "---\ntype: \"capture\"\n---\nNo photo after all.\n"
        await describer.release()
        await model.liveNoteImageDescriptionTask?.value

        #expect(model.draft.text == "---\ntype: \"capture\"\n---\nNo photo after all.\n")
    }

    @Test func aRouteThatKeepsTheOriginalIsNotDescribed() async throws {
        let describer = LiveNoteImageDescriber(result: "A cat on a windowsill.")
        var keepOriginal = Self.processing
        keepOriginal.postProcessingMode = .none
        let fixture = try await makeFixture(profile: keepOriginal, describer: describer)
        defer { fixture.tearDown() }

        await stagePhoto(fixture.model)
        await fixture.model.liveNoteImageDescriptionTask?.value

        #expect(fixture.model.draft.text.contains("![[photo.png]]"))
        #expect(await describer.requests.isEmpty)
    }

    @Test func processingOffIsNotDescribed() async throws {
        let describer = LiveNoteImageDescriber(result: "A cat on a windowsill.")
        var off = Self.processing
        off.captureProcessingEnabled = false
        let fixture = try await makeFixture(profile: off, describer: describer)
        defer { fixture.tearDown() }

        await stagePhoto(fixture.model)
        await fixture.model.liveNoteImageDescriptionTask?.value

        #expect(fixture.model.draft.text.contains("![[photo.png]]"))
        #expect(await describer.requests.isEmpty)
    }

    @Test func aRouteThatProcessesOnlyVoiceIsNotDescribed() async throws {
        let describer = LiveNoteImageDescriber(result: "A cat on a windowsill.")
        var voiceOnly = Self.processing
        voiceOnly.captureProcessingScope = .voiceOnly
        let fixture = try await makeFixture(profile: voiceOnly, describer: describer)
        defer { fixture.tearDown() }

        await stagePhoto(fixture.model)
        await fixture.model.liveNoteImageDescriptionTask?.value

        #expect(fixture.model.draft.text.contains("![[photo.png]]"))
        #expect(await describer.requests.isEmpty)
    }

    @Test func imageAltTextOnDescribesWithoutTextProcessing() async throws {
        let describer = LiveNoteImageDescriber(result: "A cat on a windowsill.")
        var altText = Self.processing
        altText.postProcessingMode = .none
        altText.generateImageAltText = true
        let fixture = try await makeFixture(profile: altText, describer: describer)
        defer { fixture.tearDown() }

        await stagePhoto(fixture.model)
        await fixture.model.liveNoteImageDescriptionTask?.value

        #expect(fixture.model.draft.text.contains("![A cat on a windowsill.](attachments/photo.png)"))
    }

    @Test func noModelLeavesTheEmbed() async throws {
        let fixture = try await makeFixture(describer: nil)
        defer { fixture.tearDown() }

        await stagePhoto(fixture.model)
        await fixture.model.liveNoteImageDescriptionTask?.value

        #expect(fixture.model.draft.text.contains("![[photo.png]]"))
        #expect(!fixture.model.draft.text.contains("](attachments/photo.png)"))
    }

    @Test func aFailedDescriptionLeavesTheEmbed() async throws {
        let describer = LiveNoteImageDescriber(result: nil)
        let fixture = try await makeFixture(describer: describer)
        defer { fixture.tearDown() }

        await stagePhoto(fixture.model)
        await fixture.model.liveNoteImageDescriptionTask?.value

        #expect(fixture.model.draft.text.contains("![[photo.png]]"))
        #expect(await describer.requests.count == 1)
    }

    @Test func providedAltTextIsKeptAndNotDescribed() async throws {
        let describer = LiveNoteImageDescriber(result: "A cat on a windowsill.")
        let fixture = try await makeFixture(describer: describer)
        defer { fixture.tearDown() }
        let model = fixture.model

        await model.stageImage(
            data: Data([1, 2, 3]), filename: "photo.png", contentTypeIdentifier: "public.png",
            altText: "My cat | asleep"
        )
        await model.liveNoteImageDescriptionTask?.value

        #expect(model.draft.text.contains("![[photo.png|My cat \\| asleep]]"), "\(model.draft.text)")
        #expect(!model.draft.text.contains("![[photo.png]]"))
        #expect(!model.draft.text.contains("A cat on a windowsill."))
        #expect(await describer.requests.isEmpty)
        await model.liveNote?.flush()
        #expect(try fixture.noteOnDisk().contains("![[photo.png|My cat \\| asleep]]"))
    }

    @Test func embedLineReplacement() {
        let text = "intro\n\n![[a.png]]\n\n![[b.png]]\n"
        #expect(QuickCaptureViewModel.replacingLiveNoteEmbedLine("![[a.png]]", with: "![A](attachments/a.png)", in: text)
            == "intro\n\n![A](attachments/a.png)\n\n![[b.png]]\n")
        #expect(QuickCaptureViewModel.replacingLiveNoteEmbedLine("![[c.png]]", with: "x", in: text) == nil)
        #expect(QuickCaptureViewModel.replacingLiveNoteEmbedLine("![[a.png]]", with: "x", in: "see ![[a.png]] here") == nil,
                "Only a whole line is replaced")
        #expect(QuickCaptureViewModel.replacingLiveNoteEmbedLine("![[a.png]]", with: "x", in: "![[a.png]]\n![[a.png]]") == nil,
                "A copied embed is ambiguous")
    }
}

private actor LiveNoteImageDescriber: CaptureImageDescribing {
    struct Request { let path: String; let root: URL }
    private let result: String?
    private var waits: Bool
    private var waiting: CheckedContinuation<Void, Never>?
    private(set) var requests: [Request] = []

    init(result: String?, waits: Bool = false) {
        self.result = result
        self.waits = waits
    }

    func release() {
        waits = false
        waiting?.resume()
        waiting = nil
    }

    func describe(asset: CaptureAssetReference, assetRootURL: URL, localeIdentifier: String) async throws -> String? {
        requests.append(Request(path: asset.relativePath, root: assetRootURL))
        if waits { await withCheckedContinuation { waiting = $0 } }
        guard try CaptureImageAssetReader.read(asset: asset, rootURL: assetRootURL) == Data([1, 2, 3]) else { return nil }
        return result
    }
}
