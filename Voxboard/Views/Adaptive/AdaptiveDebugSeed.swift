import AVFoundation
import Foundation
import UIKit
import UniformTypeIdentifiers
import VoxboardShared

#if DEBUG
/// DEBUG only. `-VoxAdaptiveSeedDemo` installs the four starter routes into a
/// local "Vox Notes" folder in the app's Documents (once) and fills the draft
/// with sample text, so simulator screenshots show real route steps and a
/// "WILL WRITE" preview without the folder picker.
@MainActor
enum AdaptiveDebugSeed {
    private static let argument = "-VoxAdaptiveSeedDemo"
    private static let seededKey = "vox.debug.adaptiveSeedDemo.v1"

    static let suppressesAutofocus = ProcessInfo.processInfo.arguments.contains("-VoxAdaptiveNoAutofocus")

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains(argument)
    }

    static func applyIfRequested(to viewModel: QuickCaptureViewModel) async {
        if isRequested {
            await apply(to: viewModel)
        } else if ProcessInfo.processInfo.arguments.contains("-VoxDebugStagePhoto") {
            // Without the demo seed: stage the photo on the app's own routes
            // and vault (device QA where the routes must not be repointed).
            try? await Task.sleep(for: .seconds(2))
            await stagePhotoOnly(viewModel: viewModel)
        }
    }

    /// The seed itself, also used directly by hosted snapshot tests.
    static func apply(to viewModel: QuickCaptureViewModel, settleDelay: Duration = .seconds(2)) async {
        let defaults = UserDefaults.standard
        // An earlier -VoxDebugSeedNoteUnwritable run left the folder read-only.
        if let folder = try? demoVaultFolder() {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
        if !defaults.bool(forKey: seededKey) {
            do {
                let documents = try FileManager.default.url(
                    for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
                )
                let folder = documents.appendingPathComponent("Vox Notes", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let tasks = folder.appendingPathComponent("Tasks.md")
                if !FileManager.default.fileExists(atPath: tasks.path) {
                    try "## Today\n".write(to: tasks, atomically: true, encoding: .utf8)
                }
                let vault = try VoxVaultStore.make(from: folder)
                VoxVaultStore.save(vault)
                try await StarterRouteInstaller.install(StarterRoute.allCases, in: vault)
                defaults.set(true, forKey: seededKey)
            } catch {
                print("[AdaptiveDebugSeed] \(error)")
            }
        }
        await pointRoutesAtDemoVault()
        // Let the composer finish restoring its saved draft first.
        try? await Task.sleep(for: settleDelay)
        viewModel.refreshVoxProfiles()
        await viewModel.refreshLibrary()
        // Starter route names are localized, so look them up through StarterRoute.
        let preferred = ProcessInfo.processInfo.arguments.contains("-VoxAdaptiveSeedInbox")
            ? StarterRoute.inbox.name : StarterRoute.meetingNotes.name
        if let route = viewModel.voxProfiles.first(where: { $0.name == preferred }) {
            if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedRouteLocation") {
                seedRouteLocation(presetID: route.id)
                viewModel.refreshVoxProfiles()
            }
            _ = viewModel.selectVox(route.id)
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedAIRoutes") {
            await seedAIRoutes(viewModel: viewModel)
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedEndpointOnlyRoute") {
            seedEndpointOnlyRoute(viewModel: viewModel)
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedUnconfiguredRoute") {
            seedUnconfiguredRoute(viewModel: viewModel)
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedEmojiRoutes") {
            seedEmojiRoutes(viewModel: viewModel)
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedManyRoutes") {
            seedManyRoutes(viewModel: viewModel)
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxAdaptiveSeedLibrary") {
            await seedLibrary(viewModel: viewModel)
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedHeadingMissing") {
            await seedHeadingNotFound(viewModel: viewModel)
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedWatchAttention") {
            seedWatchRecordingNeedingAttention()
        } else {
            clearSeededWatchRecording()
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedNoteRecording") {
            await seedNoteWithRecording(viewModel: viewModel)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedNoteFileCard") {
            await seedNoteWithFileCard(viewModel: viewModel)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedNoteImage") {
            await seedNoteWithImage(viewModel: viewModel)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedNoteMaps") {
            await seedNoteWithMaps(viewModel: viewModel)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedSpokenNote") {
            await seedNoteWithRecording(viewModel: viewModel, spoken: true)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedNoteDeleted") {
            await seedNoteWithDeletedFile(viewModel: viewModel)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugSeedNoteUnwritable") {
            await seedNoteInUnwritableVault(viewModel: viewModel)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugStagePhoto") {
            await stagePhotoOnly(viewModel: viewModel)
            seedLongDraftIfRequested(viewModel: viewModel)
            return
        }
        if viewModel.draft.text.isEmpty {
            viewModel.draft.text = SeedSamples.current.draft
        }
        seedLongDraftIfRequested(viewModel: viewModel)
    }

    /// DEBUG only. `-VoxDebugLongDraft`: replaces the draft with sixty numbered
    /// lines, the last reading "END OF LONG NOTE", so the note scrolls under
    /// the capture controls and its end can be checked above them. With
    /// `-VoxDebugLongDraftProperties` the note opens with a YAML frontmatter
    /// block (the Properties card), far from the end of the note (#403).
    private static func seedLongDraftIfRequested(viewModel: QuickCaptureViewModel) {
        guard ProcessInfo.processInfo.arguments.contains("-VoxDebugLongDraft") else { return }
        let lines = (1...59).map { "Sample line \($0) of the long note" }
        // Drop attachments an earlier run left in the restored draft.
        if !ProcessInfo.processInfo.arguments.contains("-VoxDebugStagePhoto") {
            viewModel.draft.additionalPayloads = []
        }
        let body = (lines + ["END OF LONG NOTE"]).joined(separator: "\n\n")
        let frontmatter = ProcessInfo.processInfo.arguments.contains("-VoxDebugLongDraftProperties")
            ? "---\ntitle: Long note\ntags: [sample, long]\n---\n\n"
            : ""
        viewModel.draft.text = frontmatter + body
    }

    /// DEBUG only. `-VoxDebugStagePhoto`: closes any open note and leaves a
    /// blank composer holding only a synthetic photo (a sun over a hill),
    /// staged as the Attach sheet stages a picked photo (slim simulators have
    /// no Photos library to pick from). Used by the image-only capture e2e
    /// test: the next save writes a note from the photo alone.
    private static var didStagePhoto = false

    private static func stagePhotoOnly(viewModel: QuickCaptureViewModel) async {
        // Once per launch: the root view's task can run the seed again, and a
        // second photo would join the draft while it is being saved.
        guard !didStagePhoto else { return }
        didStagePhoto = true
        let size = CGSize(width: 1200, height: 900)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(red: 0.45, green: 0.72, blue: 0.95, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 1, green: 0.82, blue: 0.2, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 780, y: 120, width: 240, height: 240))
            UIColor(red: 0.25, green: 0.6, blue: 0.3, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: -300, y: 560, width: 1800, height: 900))
        }
        guard let data = image.jpegData(compressionQuality: 0.85) else { return }
        await viewModel.startNewNote()
        await viewModel.stageImage(
            data: data,
            filename: "photo-\(UUID().uuidString.lowercased()).jpg",
            contentTypeIdentifier: UTType.jpeg.identifier
        )
    }

    /// On a phone that already had a vault, the starter routes keep writing
    /// there and the seeded notes (written to the demo folder) don't open.
    /// The demo seed is for e2e tests, so it makes "Vox Notes" the vault and
    /// points every route at it: tests then write only inside the app.
    private static func pointRoutesAtDemoVault() async {
        do {
            let documents = try FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let folder = documents.appendingPathComponent("Vox Notes", isDirectory: true)
            guard FileManager.default.fileExists(atPath: folder.path),
                  let libraryURL = AppConstants.captureLibraryURL else { return }
            let vault = try VoxVaultStore.make(from: folder)
            VoxVaultStore.save(vault)
            _ = try await CaptureLibraryStore(fileURL: libraryURL).updateReturning { library -> Int in
                var moved = 0
                for index in library.destinations.indices
                where library.destinations[index].rootName != vault.name {
                    library.destinations[index].rootBookmark = vault.bookmark
                    library.destinations[index].rootName = vault.name
                    moved += 1
                }
                return moved
            }
        } catch {
            print("[AdaptiveDebugSeed] demo vault: \(error)")
        }
    }

    /// DEBUG only. `-VoxDebugSeedRouteLocation`: the seeded route acquires
    /// the current location and writes it as metadata ("Finding Location…"
    /// on the first save), with on-device AI off so the entry keeps the
    /// typed words. Used by the #204 scroll-position e2e test.
    private static func seedRouteLocation(presetID: String) {
        var flows = CapturePresetStore.loadFlows()
        guard let index = flows.firstIndex(where: { $0.id == presetID }) else { return }
        flows[index].locationPolicy.isEnabled = true
        flows[index].locationPolicy.metadataOutputEnabled = true
        flows[index].captureProcessingEnabled = false
        CapturePresetStore.saveFlows(flows)
    }

    private static let seededWatchRecordingKey = "vox.debug.seededWatchRecordingID"

    /// The seeded recording, while it still shows (not yet discarded).
    private static var openSeededWatchRecordingID: String? {
        guard let id = UserDefaults.standard.string(forKey: seededWatchRecordingKey),
              WatchRecordingInbox.shared.load().contains(where: { $0.id == id && !$0.phase.isTerminal })
        else { return nil }
        return id
    }

    /// DEBUG only. `-VoxDebugSeedWatchAttention`: one Watch recording whose
    /// Capture delivery failed, so the capture screen shows the "Watch
    /// recording needs attention" card with Retry (the layout in #239). The
    /// item is written failed, never queued, so nothing tries to deliver it;
    /// a later launch with the flag finds it and leaves it as it is, and a
    /// demo launch without the flag discards it.
    private static func seedWatchRecordingNeedingAttention() {
        guard openSeededWatchRecordingID == nil else { return }
        // A fresh id each time: a discarded recording stays in the inbox as a
        // tombstone, and the inbox never revives one.
        let id = UUID().uuidString
        let inbox = WatchRecordingInbox.shared
        let audio = FileManager.default.temporaryDirectory
            .appendingPathComponent("vox-debug-watch-attention.m4a")
        do {
            try Data().write(to: audio)
            UserDefaults.standard.set(id, forKey: seededWatchRecordingKey)
            try inbox.enqueue(
                fileURL: audio,
                metadata: [
                    WatchRecordingFileMetadataKey.recordingID: id,
                    WatchRecordingFileMetadataKey.duration: TimeInterval(12),
                ]
            )
            // Same turn as the enqueue: the pipeline only drains queued items
            // from a later resume, so it never sees this one queued.
            inbox.transition(
                id: id,
                to: .failed,
                failureStage: .delivery,
                message: String(localized: "Capture could not be delivered. The transcript and audio are saved for retry.")
            )
        } catch {
            print("[AdaptiveDebugSeed] watch attention: \(error)")
        }
    }

    /// A demo launch without the flag discards the seeded recording, so the
    /// card does not leak into other e2e tests that share the simulator.
    private static func clearSeededWatchRecording() {
        guard let id = openSeededWatchRecordingID else { return }
        let inbox = WatchRecordingInbox.shared
        if let item = inbox.load().first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(at: item.fileURL)
        }
        inbox.transition(id: id, to: .discarded)
    }

    /// DEBUG only. `-VoxDebugSeedAIRoutes`: turns Apple Intelligence on for the
    /// Inbox route (creates a new note per capture) and the Journal route
    /// (prepends to a rolling note, with Inline Entry Fields). It never writes
    /// `writesGeneratedMetadata`, so the route-library migration's default and
    /// any value the user set survive a relaunch (unless
    /// `-VoxDebugResetGeneratedMetadata` is also passed). Used by the generated
    /// metadata e2e tests.
    private static func seedAIRoutes(viewModel: QuickCaptureViewModel) async {
        let inbox = StarterRoute.inbox.name
        let journal = StarterRoute.journal.name
        var flows = CapturePresetStore.loadFlows()
        // The route-library migration already ran before this seed, so a value
        // reset to "undecided" is resolved here from the route's destination.
        var library: CaptureLibraryEnvelope?
        if let libraryURL = AppConstants.captureLibraryURL {
            library = try? await CaptureLibraryStore(fileURL: libraryURL).load()
        }
        for index in flows.indices where flows[index].name == inbox || flows[index].name == journal {
            flows[index].captureProcessingEnabled = true
            flows[index].captureProcessingScope = .both
            flows[index].postProcessingMode = .clean
            if flows[index].name == journal { flows[index].metadataScope = .entry }
            // `-VoxDebugResetGeneratedMetadata` returns the value to
            // "undecided" so the migration default applies again.
            if ProcessInfo.processInfo.arguments.contains("-VoxDebugResetGeneratedMetadata") {
                flows[index].writesGeneratedMetadataSetting = nil
                if let id = flows[index].captureDestinationID,
                   let route = library?.destinations.first(where: { $0.id == id }) {
                    flows[index].resolveGeneratedMetadataDefault(for: route)
                }
            }
        }
        CapturePresetStore.saveFlows(flows)
        viewModel.refreshVoxProfiles()
    }

    /// DEBUG only. `-VoxDebugSeedEndpointOnlyRoute`: adds (once) a Route that
    /// delivers to a synthetic URL endpoint and has no destination folder,
    /// with Delivery Mode left at Local + remote, and selects it. Used by the
    /// #257 e2e test: the capture screen shows the endpoint host and no
    /// "Destination Not Configured" banner.
    private static func seedEndpointOnlyRoute(viewModel: QuickCaptureViewModel) {
        let name = "Endpoint"
        var flows = CapturePresetStore.loadFlows()
        if !flows.contains(where: { $0.name == name }) {
            var route = CapturePresetStore.makeCustomFlow()
            route.name = name
            route.captureDestinationID = nil
            route.exportSettings.urlDelivery = .init(enabled: true, urlString: "https://example.invalid/ingest")
            flows.append(route)
            CapturePresetStore.saveFlows(flows)
            viewModel.refreshVoxProfiles()
        }
        if let route = viewModel.voxProfiles.first(where: { $0.name == name }) {
            _ = viewModel.selectVox(route.id)
        }
    }

    /// DEBUG only. `-VoxDebugSeedManyRoutes`: adds (once) six Routes after the
    /// starters, the last named "Catch-all", and selects it (or the Route named by
    /// `-VoxDebugSelectRoute <name>`), so the thumb rail
    /// holds more than fits and scrolls. Used by the #502 e2e tests (the
    /// selected Route rests clear of Speak).
    private static func seedManyRoutes(viewModel: QuickCaptureViewModel) {
        let names = ["Ideas", "Reading", "Errands", "Health", "Travel", "Catch-all"]
        var flows = CapturePresetStore.loadFlows()
        var added = false
        for name in names where !flows.contains(where: { $0.name == name }) {
            var route = CapturePresetStore.makeCustomFlow()
            route.name = name
            route.captureDestinationID = nil
            flows.append(route)
            added = true
        }
        if added {
            CapturePresetStore.saveFlows(flows)
            viewModel.refreshVoxProfiles()
        }
        // `-VoxDebugSelectRoute <name>` picks another Route to start on.
        let arguments = ProcessInfo.processInfo.arguments
        let selected = arguments.firstIndex(of: "-VoxDebugSelectRoute")
            .flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } ?? "Catch-all"
        if let route = viewModel.voxProfiles.first(where: { $0.name == selected }) {
            _ = viewModel.selectVox(route.id)
        }
    }

    /// DEBUG only. `-VoxDebugSeedEmojiRoutes`: replaces the Routes with four
    /// sample ones for the route-tile e2e tests (#521): "Meetings" 🎙 and
    /// "Memos" 🎤 (same first letter, different emoji), "Plain" (no emoji) and
    /// one with no name and no emoji. Selects Meetings. Combine with
    /// `-VoxDebugSeedManyRoutes` (applied after) for a long, scrolling rail.
    private static func seedEmojiRoutes(viewModel: QuickCaptureViewModel) {
        let samples: [(name: String, emoji: String?)] = [
            ("Meetings", "🎙"), ("Memos", "🎤"), ("Plain", nil), ("", nil),
        ]
        let routes = samples.map { sample -> CapturePreset in
            var route = CapturePresetStore.makeCustomFlow()
            route.name = sample.name
            route.emoji = sample.emoji
            route.captureDestinationID = nil
            return route
        }
        CapturePresetStore.saveFlows(routes)
        viewModel.refreshVoxProfiles()
        if let route = viewModel.voxProfiles.first(where: { $0.name == "Meetings" }) {
            _ = viewModel.selectVox(route.id)
        }
    }

    /// DEBUG only. `-VoxDebugSeedUnconfiguredRoute`: adds (once) a Route
    /// with no destination folder and no endpoint, and selects it, so the
    /// capture screen keeps its "Destination Not Configured" banner. Used by
    /// the #256 e2e test (the thumb rail beside the banner).
    private static func seedUnconfiguredRoute(viewModel: QuickCaptureViewModel) {
        let name = "Unconfigured"
        var flows = CapturePresetStore.loadFlows()
        if !flows.contains(where: { $0.name == name }) {
            var route = CapturePresetStore.makeCustomFlow()
            route.name = name
            route.captureDestinationID = nil
            flows.append(route)
            CapturePresetStore.saveFlows(flows)
            viewModel.refreshVoxProfiles()
        }
        if let route = viewModel.voxProfiles.first(where: { $0.name == name }) {
            _ = viewModel.selectVox(route.id)
        }
    }

    /// DEBUG only. `-VoxDebugSeedNoteRecording`: writes "Voice memo.md" to
    /// the demo vault with a 60-second tone recording embedded at its
    /// bottom (`![[Voice memo.wav]]`), as a Route's recording would, and
    /// opens it. Used by the #206 e2e test (bar Play, no player box) and the
    /// hosted 375pt bar test.
    ///
    /// `-VoxDebugSeedSpokenNote` (#347, `spoken`): "Spoken memo.md" with a
    /// 100-word transcript, `n0001` to `n0100` (two to a line, so it scrolls),
    /// above a 60 s recording that is tone for 0-8 s, silent 8-38 s, tone
    /// 38-60 s. All words weigh the same, so the word at 8 s is `n0027`.
    static func seedNoteWithRecording(viewModel: QuickCaptureViewModel, spoken: Bool = false) async {
        guard let destination = viewModel.selectedDestination else { return }
        // A note restored from the last launch (maybe this one, with edits)
        // is closed first, so rewriting the file below starts clean instead
        // of raising a "changed in another app" conflict.
        if viewModel.liveNote != nil {
            await viewModel.startNewNote()
            viewModel.lastClosedNote = nil
        }
        do {
            let documents = try FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let folder = documents.appendingPathComponent("Vox Notes", isDirectory: true)
            let attachments = folder.appendingPathComponent("attachments", isDirectory: true)
            try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
            let name = spoken ? "Spoken memo" : "Voice memo"
            try writeTone(
                to: attachments.appendingPathComponent("\(name).wav"),
                seconds: 60,
                isSilent: spoken ? { (8..<38).contains($0) } : { _ in false }
            )
            let body = spoken
                ? stride(from: 1, through: 100, by: 2)
                    .map { String(format: "n%04d n%04d", $0, $0 + 1) }.joined(separator: "\n\n")
                : "Call the venue about Friday and send Sam the deck."
            try "# \(name)\n\n\(body)\n\n![[\(name).wav]]\n"
                .write(to: folder.appendingPathComponent("\(name).md"), atomically: true, encoding: .utf8)
            await viewModel.openLiveNote(binding: LiveNoteBinding(
                destinationID: destination.id,
                relativePath: "\(name).md",
                savedVersion: VaultNoteVersion(sha256: ""),
                entryRequestID: nil,
                presetID: viewModel.draft.voxID
            ))
        } catch {
            print("[AdaptiveDebugSeed] note recording: \(error)")
        }
    }

    /// DEBUG only. `-VoxDebugSeedNoteFileCard` (#568): writes "File card.md"
    /// to the demo vault with a two-page "Quarterly report.pdf" embedded
    /// (`![[Quarterly report.pdf]]`), then an embed of a PDF that doesn't
    /// exist and a note transclusion, and opens it.
    static func seedNoteWithFileCard(viewModel: QuickCaptureViewModel) async {
        // On a relaunch the routes can still be loading when the seed runs:
        // wait for the Route and its destination instead of giving up.
        for _ in 0..<20 where viewModel.selectedDestination == nil {
            viewModel.refreshVoxProfiles()
            await viewModel.refreshLibrary()
            if let route = viewModel.voxProfiles.first(where: { $0.name == StarterRoute.meetingNotes.name }) {
                _ = viewModel.selectVox(route.id)
            }
            if viewModel.selectedDestination == nil { try? await Task.sleep(for: .milliseconds(500)) }
        }
        guard let destination = viewModel.selectedDestination else {
            print("[AdaptiveDebugSeed] file card note: no destination")
            return
        }
        if viewModel.liveNote != nil {
            await viewModel.startNewNote()
            viewModel.lastClosedNote = nil
        }
        do {
            let documents = try FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let folder = documents.appendingPathComponent("Vox Notes", isDirectory: true)
            let attachments = folder.appendingPathComponent("attachments", isDirectory: true)
            try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
            let page = CGRect(x: 0, y: 0, width: 612, height: 792)
            let data = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
                for number in 1...2 {
                    context.beginPage()
                    ("Quarterly report, page \(number)" as NSString).draw(
                        at: CGPoint(x: 72, y: 72),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 28)]
                    )
                }
            }
            try data.write(to: attachments.appendingPathComponent("Quarterly report.pdf"))
            try "# File card\n\nThe numbers are attached.\n\n![[Quarterly report.pdf]]\n\n![[Missing contract.pdf]]\n\n![[Meeting notes]]\n"
                .write(to: folder.appendingPathComponent("File card.md"), atomically: true, encoding: .utf8)
            await viewModel.openLiveNote(binding: LiveNoteBinding(
                destinationID: destination.id,
                relativePath: "File card.md",
                savedVersion: VaultNoteVersion(sha256: ""),
                entryRequestID: nil,
                presetID: viewModel.draft.voxID
            ))
        } catch {
            print("[AdaptiveDebugSeed] file card note: \(error)")
        }
    }

    /// DEBUG only. `-VoxDebugSeedNoteImage` (#569): writes "Image memo.md" to
    /// the demo vault with a picture embedded right under its title (so it sits
    /// above the capture bar), and opens it.
    static func seedNoteWithImage(viewModel: QuickCaptureViewModel) async {
        // On a relaunch the routes can still be loading when the seed runs:
        // wait for the Route and its destination instead of giving up.
        for _ in 0..<20 where viewModel.selectedDestination == nil {
            viewModel.refreshVoxProfiles()
            await viewModel.refreshLibrary()
            if let route = viewModel.voxProfiles.first(where: { $0.name == StarterRoute.meetingNotes.name }) {
                _ = viewModel.selectVox(route.id)
            }
            if viewModel.selectedDestination == nil { try? await Task.sleep(for: .milliseconds(500)) }
        }
        guard let destination = viewModel.selectedDestination else {
            print("[AdaptiveDebugSeed] note image: no destination")
            return
        }
        if viewModel.liveNote != nil {
            await viewModel.startNewNote()
            viewModel.lastClosedNote = nil
        }
        do {
            let documents = try FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let folder = documents.appendingPathComponent("Vox Notes", isDirectory: true)
            let attachments = folder.appendingPathComponent("attachments", isDirectory: true)
            try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
            let size = CGSize(width: 800, height: 500)
            let png = UIGraphicsImageRenderer(size: size).pngData { context in
                UIColor.systemTeal.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                UIColor.white.setFill()
                context.fill(CGRect(x: 100, y: 100, width: 600, height: 300))
            }
            try png.write(to: attachments.appendingPathComponent("Image memo.png"))
            try "# Image memo\n\n![[Image memo.png]]\n\nA picture to open full screen.\n"
                .write(to: folder.appendingPathComponent("Image memo.md"), atomically: true, encoding: .utf8)
            await viewModel.openLiveNote(binding: LiveNoteBinding(
                destinationID: destination.id,
                relativePath: "Image memo.md",
                savedVersion: VaultNoteVersion(sha256: ""),
                entryRequestID: nil,
                presetID: viewModel.draft.voxID
            ))
        } catch {
            print("[AdaptiveDebugSeed] note image: \(error)")
        }
    }

    /// DEBUG only. `-VoxDebugSeedNoteMaps` (#567): writes "Map memo.md" to the
    /// demo vault with two places in its frontmatter (a `coordinates` pair and
    /// a `latitude`/`longitude` pair) and a map link line (as Insert Location
    /// writes it) under it, and opens it. Add `-VoxDebugMapsOffline` to skip
    /// the map image, as with no network.
    static func seedNoteWithMaps(viewModel: QuickCaptureViewModel) async {
        // On a relaunch the routes can still be loading when the seed runs:
        // wait for the Route and its destination instead of giving up.
        for _ in 0..<20 where viewModel.selectedDestination == nil {
            viewModel.refreshVoxProfiles()
            await viewModel.refreshLibrary()
            if let route = viewModel.voxProfiles.first(where: { $0.name == StarterRoute.meetingNotes.name }) {
                _ = viewModel.selectVox(route.id)
            }
            if viewModel.selectedDestination == nil { try? await Task.sleep(for: .milliseconds(500)) }
        }
        guard let destination = viewModel.selectedDestination else {
            print("[AdaptiveDebugSeed] note maps: no destination")
            return
        }
        if viewModel.liveNote != nil {
            await viewModel.startNewNote()
            viewModel.lastClosedNote = nil
        }
        do {
            let documents = try FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let folder = documents.appendingPathComponent("Vox Notes", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let note = """
                ---
                title: Map memo
                locations:
                  - id: "e2e00000-0000-4000-8000-000000000001"
                    place: Civic Center
                    coordinates: "37.779300, -122.419200"
                  - id: "e2e00000-0000-4000-8000-000000000002"
                    latitude: 37.7955
                    longitude: -122.3937
                    city: Ferry Building
                ---

                [Ferry Building](https://www.google.com/maps?q=37.7955,-122.3937)
                """
            try note.write(to: folder.appendingPathComponent("Map memo.md"), atomically: true, encoding: .utf8)
            await viewModel.openLiveNote(binding: LiveNoteBinding(
                destinationID: destination.id,
                relativePath: "Map memo.md",
                savedVersion: VaultNoteVersion(sha256: ""),
                entryRequestID: nil,
                presetID: viewModel.draft.voxID
            ))
        } catch {
            print("[AdaptiveDebugSeed] note maps: \(error)")
        }
    }

    /// DEBUG only. `-VoxDebugSeedNoteDeleted`: writes "Release plan.md" to the
    /// demo vault, opens it as the live note, then deletes the file and checks
    /// the disk so the "This file was moved or deleted" banner is showing.
    static func seedNoteWithDeletedFile(viewModel: QuickCaptureViewModel) async {
        guard let destination = viewModel.selectedDestination else { return }
        if viewModel.liveNote != nil {
            await viewModel.startNewNote()
            viewModel.lastClosedNote = nil
        }
        do {
            let documents = try FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let folder = documents.appendingPathComponent("Vox Notes", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("Release plan.md")
            try "# Release plan\n\nPack the sample notes and send Sam the checklist.\n"
                .write(to: file, atomically: true, encoding: .utf8)
            await viewModel.openLiveNote(binding: LiveNoteBinding(
                destinationID: destination.id,
                relativePath: "Release plan.md",
                savedVersion: VaultNoteVersion(sha256: ""),
                entryRequestID: nil,
                presetID: viewModel.draft.voxID
            ))
            try FileManager.default.removeItem(at: file)
            await viewModel.liveNote?.checkDisk()
        } catch {
            print("[AdaptiveDebugSeed] deleted note: \(error)")
        }
    }

    /// DEBUG only. `-VoxDebugSeedNoteUnwritable`: writes "Release plan.md" to
    /// the demo vault, opens it as the live note, then makes the vault folder
    /// read-only, so the next edit can't be saved (as with an unreachable
    /// vault). `apply` makes the folder writable again on every launch.
    static func seedNoteInUnwritableVault(viewModel: QuickCaptureViewModel) async {
        guard let destination = viewModel.selectedDestination else { return }
        if viewModel.liveNote != nil {
            await viewModel.startNewNote()
            viewModel.lastClosedNote = nil
        }
        do {
            let folder = try demoVaultFolder()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "# Release plan\n\nPack the sample notes and send Sam the checklist.\n"
                .write(to: folder.appendingPathComponent("Release plan.md"), atomically: true, encoding: .utf8)
            await viewModel.openLiveNote(binding: LiveNoteBinding(
                destinationID: destination.id,
                relativePath: "Release plan.md",
                savedVersion: VaultNoteVersion(sha256: ""),
                entryRequestID: nil,
                presetID: viewModel.draft.voxID
            ))
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        } catch {
            print("[AdaptiveDebugSeed] unwritable note: \(error)")
        }
    }

    private static func demoVaultFolder() throws -> URL {
        try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("Vox Notes", isDirectory: true)
    }

    private static func writeTone(
        to url: URL, seconds: Double, isSilent: (Double) -> Bool = { _ in false }
    ) throws {
        let sampleRate = 44_100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sampleRate * seconds)),
              let samples = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        for frame in 0..<Int(buffer.frameLength) {
            samples[frame] = isSilent(Double(frame) / sampleRate)
                ? 0
                : Float(0.2 * sin(2 * Double.pi * 440 * Double(frame) / sampleRate))
        }
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ])
        try file.write(from: buffer)
    }

    private static let seededLibraryKey = "vox.debug.adaptiveSeedLibrary.v1"

    /// DEBUG only. `-VoxAdaptiveSeedLibrary` (or a hosted snapshot test):
    /// delivers the five DuoInnerLibrary captures through the real inbox and
    /// pipeline into the seeded routes, once per install.
    static func seedLibrary(viewModel: QuickCaptureViewModel) async {
        guard !UserDefaults.standard.bool(forKey: seededLibraryKey),
              let root = AppConstants.captureDirectoryURL,
              let libraryURL = AppConstants.captureLibraryURL else { return }
        do {
            let library = try await CaptureLibraryStore(fileURL: libraryURL).load()
            func route(_ name: String) -> UUID? {
                library.destinations.first(where: { $0.name == name })?.id
            }
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: Date())
            func at(_ hour: Int, _ minute: Int, daysAgo: Int = 0) -> Date {
                let day = calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today
                return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
            }
            let text = SeedSamples.current
            let samples: [(String, Date, String)] = [
                (StarterRoute.meetingNotes.name, at(16, 10, daysAgo: 1), text.designCrit),
                (StarterRoute.tasks.name, at(18, 30, daysAgo: 1), text.tasks),
                (StarterRoute.journal.name, at(7, 55), text.morningPages),
                (StarterRoute.inbox.name, at(9, 18), text.bookRecs),
                (StarterRoute.meetingNotes.name, at(10, 42), text.draft),
            ]
            let inbox = CaptureInbox(rootDirectoryURL: root)
            for (name, date, text) in samples {
                guard let destinationID = route(name) else { continue }
                try await inbox.enqueue(CaptureRequest(
                    createdAt: date,
                    source: .app,
                    destinationID: destinationID,
                    payloads: [.text(text)]
                ))
            }
            await viewModel.processPendingInbox()
            await viewModel.refreshLibrary()
            viewModel.errorMessage = nil
            UserDefaults.standard.set(true, forKey: seededLibraryKey)
        } catch {
            print("[AdaptiveDebugSeed] library: \(error)")
        }
    }

    /// DEBUG only. `-VoxDebugSeedHeadingMissing`: the Tasks route stops
    /// creating its "## Today" heading, Tasks.md loses that heading, and a
    /// shared three-task capture for Tasks is queued and drained — so
    /// Activity shows the "Heading not found" delivery failure (DeliveryFailed
    /// board). Runs once per launch; relaunch without the flag to stop.
    private static func seedHeadingNotFound(viewModel: QuickCaptureViewModel) async {
        guard let root = AppConstants.captureDirectoryURL,
              let libraryURL = AppConstants.captureLibraryURL else { return }
        do {
            let store = CaptureLibraryStore(fileURL: libraryURL)
            var tasksID: UUID?
            _ = try await store.update { library in
                guard let index = library.destinations.firstIndex(where: { $0.name == StarterRoute.tasks.name }) else { return }
                library.destinations[index].placement = .beneathHeading(
                    CaptureHeadingSelector(title: "Today", level: 2),
                    missingHeadingBehavior: .fail,
                    headingPosition: .top
                )
                tasksID = library.destinations[index].id
            }
            guard let tasksID else { return }
            let documents = try FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            try "# Tasks\n\n- [x] Old item\n".write(
                to: documents.appendingPathComponent("Vox Notes/Tasks.md"),
                atomically: true,
                encoding: .utf8
            )
            let request = CaptureRequest(
                source: .shareExtension,
                destinationID: tasksID,
                payloads: [.text("- [ ] Renew passport\n- [ ] Call the dentist\n- [ ] Order printer ink")]
            )
            try await CaptureInbox(rootDirectoryURL: root).enqueue(request)
            await viewModel.processPendingInbox()
            viewModel.errorMessage = nil
        } catch {
            print("[AdaptiveDebugSeed] heading-missing: \(error)")
        }
    }
}
/// DEBUG only. Sample note text for the seed. English by default; App Store
/// screenshot runs pass translated text as JSON through `-VoxSeedSamples`
/// (keys: draft, designCrit, tasks, morningPages, bookRecs,
/// liveFinalized, liveVolatile), so every
/// language shows the same notes as the localized store frames.
struct SeedSamples: Decodable {
    var draft = "# Project sync\n- [ ] Review final designs\n- [ ] Loop in design before Friday\n\nDecision: ship routing first and keep the composer calm."
    var designCrit = "# Design crit\nKeyboard picker needs bigger targets"
    var tasks = "- [ ] Renew passport\n- [ ] Call the dentist\n- [ ] Order printer ink"
    var morningPages = "Morning pages\nSlept well. Want to keep the walk before work."
    var bookRecs = "Book recs from Sam\nThe Overstory, then anything by Le Guin"
    var liveFinalized: String?
    var liveVolatile: String?

    static let current: SeedSamples = {
        var samples = SeedSamples()
        // Read the raw launch argument: UserDefaults parses a value starting with "{"
        // as a property list, so JSON never arrives through it.
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-VoxSeedSamples"),
              arguments.indices.contains(index + 1),
              let data = arguments[index + 1].data(using: .utf8),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else { return samples }
        samples.draft = decoded["draft"] ?? samples.draft
        samples.designCrit = decoded["designCrit"] ?? samples.designCrit
        samples.tasks = decoded["tasks"] ?? samples.tasks
        samples.morningPages = decoded["morningPages"] ?? samples.morningPages
        samples.bookRecs = decoded["bookRecs"] ?? samples.bookRecs
        samples.liveFinalized = decoded["liveFinalized"]
        samples.liveVolatile = decoded["liveVolatile"]
        return samples
    }()
}
/// DEBUG only. `-VoxScreenshotReset` wipes the app-group data (drafts, library,
/// routes, shared defaults), the local "Vox Notes" folder and the seed markers before
/// anything loads. Reinstalling does not clear the app group, so without this a
/// screenshot run in one language restores the previous language's notes.
enum ScreenshotReset {
    static func applyIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-VoxScreenshotReset") else { return }
        let fileManager = FileManager.default
        if let group = fileManager.containerURL(forSecurityApplicationGroupIdentifier: AppConstants.appGroupIdentifier),
           let items = try? fileManager.contentsOfDirectory(at: group, includingPropertiesForKeys: nil) {
            // Library/Preferences holds the shared defaults, cleared below. Hidden files
            // include the container manager's metadata: removing it drops the container.
            for item in items where item.lastPathComponent != "Library" && !item.lastPathComponent.hasPrefix(".") {
                try? fileManager.removeItem(at: item)
            }
        }
        UserDefaults(suiteName: AppConstants.appGroupIdentifier)?
            .removePersistentDomain(forName: AppConstants.appGroupIdentifier)
        if let documents = try? fileManager.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false) {
            let vault = documents.appendingPathComponent("Vox Notes", isDirectory: true)
            // -VoxDebugSeedNoteUnwritable leaves it read-only.
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: vault.path)
            try? fileManager.removeItem(at: vault)
        }
        // The raw/formatted Markdown toggle lives in standard defaults (#679).
        for key in ["vox.debug.adaptiveSeedDemo.v1", "vox.debug.adaptiveSeedLibrary.v1",
                    "capture.editor.showsRawMarkdown"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
#endif
