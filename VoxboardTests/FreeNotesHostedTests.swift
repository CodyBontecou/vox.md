import Observation
import SwiftUI
import UIKit
import VoxboardShared
import XCTest
@testable import Voxboard

/// The free-notes gate and the one-time offer through the real views: the real
/// `FreeNotesRootView` around the real `RootView` (Capture) in a `UIWindow`, with
/// the real composer view model on a temporary vault and an isolated usage store.
/// Free notes used are mirrored into that store at the moment the first save's
/// receipt is published, as the delivery ledger does in the app.
@MainActor
final class FreeNotesHostedTests: XCTestCase {
    @Observable
    final class HostState {
        var releaseNotesOpen = false
        var plansMounted = false
        var contentMounts = 0
        var contentUnmounts = 0
    }

    private struct Harness {
        let root: URL
        let vault: URL
        let suite: String
        let defaults: UserDefaults
        let destination: CaptureDestination
        var model: QuickCaptureViewModel
        let usage: UsageTracker
        let coordinator: FreeNotesCoordinator
        let state: HostState
        var window: UIWindow
        var shownMarks: [Bool]

        func tearDown() {
            window.isHidden = true
            window.rootViewController = nil
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private var harnesses: [Harness] = []
    private var marks = MarkBox()
    final class MarkBox { var values: [Bool] = [] }

    override func tearDown() async throws {
        harnesses.forEach { $0.tearDown() }
        harnesses = []
    }

    // MARK: Fixture

    private func vaultFixture() async throws -> (root: URL, vault: URL, suite: String, defaults: UserDefaults, destination: CaptureDestination) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = root.appendingPathComponent("vault")
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("Inbox"), withIntermediateDirectories: true)
        try "# Earlier note\n".write(to: vault.appendingPathComponent("Inbox/Earlier.md"), atomically: true, encoding: .utf8)
        let destination = CaptureDestination(
            name: "Inbox", rootBookmark: try vault.bookmarkData(), rootName: "Vault",
            noteTarget: .newNote(pathTemplate: "Inbox/{title}.md")
        )
        try await CaptureLibraryStore(fileURL: root.appendingPathComponent(AppConstants.captureLibraryFilename))
            .save(CaptureLibraryEnvelope(destinations: [destination], defaultDestinationID: destination.id))
        let suite = "FreeNotesHosted-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (root, vault, suite, defaults, destination)
    }

    /// The free-note accounting the pipeline uses: reserves and commits by request, refuses the
    /// fourth new note and mirrors the used count into the isolated usage store on commit (before the
    /// receipt is published), as the production ledger does.
    final class TestLedger: CaptureDeliveryAccounting, @unchecked Sendable {
        private let lock = NSLock()
        private var counted = Set<UUID>()
        var used = 0
        let limit = 3
        var defaults: UserDefaults?
        private(set) var commits = 0

        func reserve(for request: CaptureRequest) async throws -> CaptureDeliveryReservation {
            lock.lock(); defer { lock.unlock() }
            if counted.contains(request.id) { return .alreadyCounted(requestID: request.id) }
            if used >= limit { throw CaptureDeliveryQuotaError.limitReached(limit: limit) }
            return .reserved(requestID: request.id, token: UUID())
        }

        func commit(_ reservation: CaptureDeliveryReservation) async throws {
            guard case .reserved(let id, _) = reservation else { return }
            lock.lock()
            if counted.insert(id).inserted { used += 1; commits += 1 }
            let total = used
            lock.unlock()
            defaults?.set(total, forKey: AppConstants.captureUsageMirrorKey)
        }

        func release(_ reservation: CaptureDeliveryReservation) async {}
    }
    private let ledger = TestLedger()

    private func makeModel(root: URL, defaults: UserDefaults) -> QuickCaptureViewModel {
        ledger.defaults = defaults
        let model = QuickCaptureViewModel(
            captureRootURL: root, defaults: defaults,
            pipeline: CapturePipeline(deliveryAccounting: ledger),
            hasPaidCaptureAccess: { true }
        )
        model.liveNotesSupported = true
        model.liveNotesEnabled = true
        return model
    }

    /// Mounts the real root. `freeNotesUsed` is what the isolated usage store says is used.
    private func mount(
        _ fixture: (root: URL, vault: URL, suite: String, defaults: UserDefaults, destination: CaptureDestination),
        model: QuickCaptureViewModel? = nil,
        freeNotesUsed: Int,
        releaseNotesOpen: Bool = false,
        offerShown: Bool = false
    ) -> Harness {
        fixture.defaults.set(freeNotesUsed, forKey: AppConstants.captureUsageMirrorKey)
        ledger.used = freeNotesUsed
        ledger.defaults = fixture.defaults
        let usage = UsageTracker(defaults: fixture.defaults)
        let model = model ?? makeModel(root: fixture.root, defaults: fixture.defaults)
        let state = HostState()
        state.releaseNotesOpen = releaseNotesOpen
        let marks = MarkBox()
        self.marks = marks
        let coordinator = FreeNotesCoordinator(offerShown: offerShown, offerDelay: .milliseconds(150)) { marks.values.append($0) }
        // As `VoxboardApp.init` does: decided from the first frame.
        coordinator.update {
            $0.applyApp(FreeNotesInputs.app(usage: usage, introductionCompleted: true, model: model, releaseNotesOpen: releaseNotesOpen))
        }
        let store = TranscriptStore()
        let recorder = PersistentRecorder(
            transcriptStore: store, usageTracker: usage, transcriptionService: AppTranscriptionServices.shared,
            captureDraftEventHandler: { [weak model] event in
                guard let model else { return false }
                return await CaptureDraftRecordingEventDelivery.deliver(event, to: model)
            }
        )
        let watchPipeline = WatchRecordingPipeline(
            transcriptStore: store, usageTracker: usage, transcriptionService: AppTranscriptionServices.shared, transcriptEnricher: nil
        )
        let storeManager = StoreManager(usageTracker: usage)
        let modelManager = ModelManager()
        let host = HostView(
            state: state, coordinator: coordinator, usage: usage, model: model,
            recorder: recorder
        )
        .environment(modelManager)
        .environment(store)
        .environment(usage)
        .environment(storeManager)
        .environment(watchPipeline)
        let controller = UIHostingController(rootView: host)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 430, height: 900)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = controller
        window.windowLevel = .alert + 1
        window.isHidden = false
        window.makeKeyAndVisible()
        controller.view.frame = window.bounds
        window.layoutIfNeeded()
        let harness = Harness(
            root: fixture.root, vault: fixture.vault, suite: fixture.suite, defaults: fixture.defaults,
            destination: fixture.destination, model: model, usage: usage, coordinator: coordinator, state: state,
            window: window, shownMarks: []
        )
        harnesses.append(harness)
        return harness
    }

    private struct HostView: View {
        let state: HostState
        let coordinator: FreeNotesCoordinator
        let usage: UsageTracker
        let model: QuickCaptureViewModel
        let recorder: PersistentRecorder

        var body: some View {
            FreeNotesRootView(
                coordinator: coordinator, usage: usage, model: model, introductionCompleted: true,
                releaseNotesOpen: state.releaseNotesOpen,
                content: {
                    RootView(
                        persistentRecorder: recorder, quickCaptureViewModel: model,
                        rootDestination: .constant(.capture), pendingKeyboardLaunch: .constant(false),
                        pendingWidgetRecord: .constant(false)
                    )
                    .onAppear { state.contentMounts += 1 }
                    .onDisappear { state.contentUnmounts += 1 }
                },
                plans: {
                    Color.orange
                        .onAppear { state.plansMounted = true }
                        .onDisappear { state.plansMounted = false }
                }
            )
            .tint(Geist.tint)
            .environment(\.defersCaptureInputFocusForReleaseNotes, state.releaseNotesOpen)
        }
    }

    private func wait(_ seconds: Double = 10, _ message: String = "", file: StaticString = #filePath, line: UInt = #line,
                      until condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(condition(), "timed out: \(message)", file: file, line: line)
    }

    private func settle(_ h: Harness, _ seconds: Double) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            h.window.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func diagnostics(_ h: Harness) -> String {
        "enabled=\(h.model.liveNotesEnabled) canSubmit=\(h.model.canSubmit) hasContent=\(h.model.draft.hasCaptureContent) "
            + "durable=\(h.model.hasDurableCaptureContent) remoteOnly=\(h.model.selectedRouteIsRemoteOnly) "
            + "preview=\(h.model.hasLiveRecordedTranscriptPreview) "
            + "liveNote=\(h.model.liveNote != nil) text='\(h.model.draft.text)' blocked=\(h.model.liveNoteFirstSaveBlocked) "
            + "submitting=\(h.model.isSubmitting) error=\(h.model.errorMessage ?? "nil") inputs=\(h.coordinator.inputs)"
    }

    private func typeNewNote(_ h: Harness, _ text: String) {
        h.model.draft.text = text
        h.model.liveNoteTextDidChange()
        h.model.scheduleAutoFirstSave(after: .milliseconds(150))
    }

    /// Types through the focused text view, as the keyboard does.
    private func typeIntoFocusedEditor(_ h: Harness, _ text: String) -> Bool {
        func find(_ view: UIView) -> UITextView? {
            if let textView = view as? UITextView, textView.isEditable { return textView }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        guard let textView = find(h.window) else { return false }
        _ = textView.becomeFirstResponder()
        textView.insertText(text)
        return true
    }

    private func noteURL(_ h: Harness) throws -> URL {
        h.vault.appendingPathComponent(try XCTUnwrap(h.model.liveNoteRelativePath))
    }

    private func openEarlierNote(_ h: Harness) async {
        await h.model.openLiveNote(binding: LiveNoteBinding(
            destinationID: h.destination.id, relativePath: "Inbox/Earlier.md",
            savedVersion: VaultNoteVersion(sha256: ""), entryRequestID: nil, presetID: nil
        ))
    }

    // MARK: Finish the last note

    func testFinishLastNoteKeepsCaptureThroughAutosaveThenNewNoteShowsThePlans() async throws {
        let fixture = try await vaultFixture()
        let h = mount(fixture, freeNotesUsed: 2, releaseNotesOpen: true)
        await wait(10, "Capture loaded") { h.model.initialLoadFinished }
        XCTAssertEqual(h.usage.freeNotesRemaining, 1)

        typeNewNote(h, "Last free note starts here")
        await wait(15, "autosave bound the note") { h.model.liveNote != nil }
        await settle(h, 1.0)
        XCTAssertEqual(h.usage.freeNotesRemaining, 0, "the autosave used the last free note")
        XCTAssertFalse(h.coordinator.showsRequiredPlans, "the plans do not replace the note being written")
        XCTAssertFalse(h.state.plansMounted)
        XCTAssertEqual(h.state.contentUnmounts, 0, "Capture stays mounted")
        XCTAssertNotNil(h.model.liveNote)

        // More text after the autosave lands in the same file and uses no extra free note.
        h.model.draft.text += " and it keeps going"
        h.model.liveNoteTextDidChange()
        await h.model.liveNote?.flush()
        await settle(h, 0.5)
        let file = try noteURL(h)
        let saved = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(saved.contains("Last free note starts here"), saved)
        XCTAssertTrue(saved.contains("and it keeps going"), saved)
        XCTAssertEqual(h.defaults.integer(forKey: AppConstants.captureUsageMirrorKey), 3, "no extra free note")
        XCTAssertEqual(ledger.commits, 1, "only the autosave used a free note")
        XCTAssertEqual(h.state.contentUnmounts, 0)
        XCTAssertFalse(h.state.plansMounted)

        await h.model.startNewNote()
        await wait(10, "the plans appear after New note \(diagnostics(h)) neutral=\(h.coordinator.showsNeutral) plans=\(h.coordinator.showsRequiredPlans)") { h.state.plansMounted }
        XCTAssertNil(h.model.liveNote)
        XCTAssertTrue(h.coordinator.showsRequiredPlans)
    }

    // MARK: Route switch and Autosave off

    func testRouteSwitchFlushesThenShowsThePlans() async throws {
        let fixture = try await vaultFixture()
        let model = makeModel(root: fixture.root, defaults: fixture.defaults)
        await model.load()
        let h = mount(fixture, model: model, freeNotesUsed: 3)
        await openEarlierNote(h)
        h.model.draft.text += "Radiator Tuesday\n"
        h.model.liveNoteTextDidChange()
        await settle(h, 0.5)
        XCTAssertFalse(h.state.plansMounted, "an open note holds the app open with no free note left")

        h.model.closeLiveNoteForPresetSwitch()
        await wait(10, "plans after the route switch") { h.state.plansMounted }
        let earlier = h.vault.appendingPathComponent("Inbox/Earlier.md")
        await wait(5, "the last edits reach the file") {
            ((try? String(contentsOf: earlier, encoding: .utf8)) ?? "").contains("Radiator Tuesday")
        }
    }

    func testTurningAutosaveOffFlushesThenShowsThePlans() async throws {
        let fixture = try await vaultFixture()
        let model = makeModel(root: fixture.root, defaults: fixture.defaults)
        await model.load()
        let h = mount(fixture, model: model, freeNotesUsed: 3)
        await openEarlierNote(h)
        h.model.draft.text += "Last words\n"
        h.model.liveNoteTextDidChange()
        await settle(h, 0.5)
        XCTAssertFalse(h.state.plansMounted)

        let turnedOff = await h.model.setLiveNotesEnabled(false)
        XCTAssertTrue(turnedOff)
        await wait(10, "plans after Autosave off") { h.state.plansMounted }
        let saved = try String(contentsOf: h.vault.appendingPathComponent("Inbox/Earlier.md"), encoding: .utf8)
        XCTAssertTrue(saved.contains("Last words"))
    }

    // MARK: Relaunch

    func testRelaunchWithAnOpenNoteRestoresItAndWithoutOneShowsThePlans() async throws {
        let fixture = try await vaultFixture()
        // The last run left a note open.
        let previous = makeModel(root: fixture.root, defaults: fixture.defaults)
        await previous.load()
        await previous.openLiveNote(binding: LiveNoteBinding(
            destinationID: fixture.destination.id, relativePath: "Inbox/Earlier.md",
            savedVersion: VaultNoteVersion(sha256: ""), entryRequestID: nil, presetID: nil
        ))
        await previous.liveNote?.flush()

        let withNote = mount(fixture, freeNotesUsed: 3)
        XCTAssertTrue(withNote.coordinator.showsNeutral, "neutral content until the load ends")
        await wait(15, "Capture restored the open note") { withNote.model.liveNote != nil }
        await settle(withNote, 1.0)
        XCTAssertFalse(withNote.coordinator.showsNeutral)
        XCTAssertFalse(withNote.state.plansMounted, "the restored note keeps the app open")
        XCTAssertEqual(withNote.state.contentUnmounts, 0)

        // Relaunch again with nothing open (the note was closed): the gate.
        withNote.model.closeLiveNoteForPresetSwitch()
        await wait(10, "plans once the note is closed") { withNote.state.plansMounted }
        withNote.window.isHidden = true
        let fresh = makeModel(root: fixture.root, defaults: fixture.defaults)
        let withoutNote = mount(fixture, model: fresh, freeNotesUsed: 3)
        XCTAssertTrue(withoutNote.coordinator.showsNeutral)
        await wait(15, "the load ended") { withoutNote.model.initialLoadFinished }
        await wait(10, "plans with no open note") { withoutNote.state.plansMounted }
        XCTAssertNil(withoutNote.model.liveNote)
    }

    // MARK: The one-time offer

    private var presentedSheet: (Harness) -> Bool = { $0.window.rootViewController?.presentedViewController != nil }

    func testOfferAppearsOnceTheChangelogIsDismissed() async throws {
        let fixture = try await vaultFixture()
        let h = mount(fixture, freeNotesUsed: 0, releaseNotesOpen: true)
        await wait(10, "Capture loaded") { h.model.initialLoadFinished }

        typeNewNote(h, "My first note")
        await wait(15, "first note saved") { h.model.liveNote != nil }
        await settle(h, 1.0)
        XCTAssertEqual(h.usage.successfulCapturesUsed, 1)
        XCTAssertTrue(h.coordinator.offerPending, "the offer is pending behind the changelog \(diagnostics(h))")
        XCTAssertFalse(presentedSheet(h))
        XCTAssertFalse(h.coordinator.offerShown)
        XCTAssertTrue(marks.values.isEmpty, "not marked shown while held")

        h.state.releaseNotesOpen = false   // What's New dismissed
        await wait(10, "the offer is presented after the changelog closes \(diagnostics(h))") { self.presentedSheet(h) }
        XCTAssertTrue(h.coordinator.offerShown)
        XCTAssertEqual(marks.values, [true], "marked shown once, when presented")
    }

    func testOfferIsHeldWhileTypingAndShownOnceAfterTheKeyboardHides() async throws {
        let fixture = try await vaultFixture()
        let h = mount(fixture, freeNotesUsed: 0)   // no changelog: Capture focuses the composer
        await wait(15, "the keyboard is up (the view reports it)") { h.coordinator.inputs.keyboardVisible }

        // Typing through the editor's text view, as the keyboard does.
        XCTAssertTrue(typeIntoFocusedEditor(h, "Typing my first note"), "an editor to type into")
        await wait(5, "the words reach the composer state") { h.coordinator.inputs.hasText }
        await wait(5, "the view still reports the keyboard up") { h.coordinator.inputs.keyboardVisible }
        // A free note was saved while the person is still typing (the offer is pending).
        h.coordinator.noteSaved(usedCount: 1)
        XCTAssertTrue(h.coordinator.offerPending)
        await settle(h, 1.0)
        XCTAssertFalse(presentedSheet(h), "held while the keyboard is up on a note with text")
        XCTAssertFalse(h.coordinator.offerShown)
        XCTAssertTrue(marks.values.isEmpty, "not marked as shown while held")

        // The autosave lands while the person is still typing: still held.
        await h.model.saveNewLiveNoteNow()
        await wait(20, "first note saved \(diagnostics(h))") { h.model.liveNote != nil }
        await settle(h, 1.0)
        XCTAssertTrue(h.coordinator.offerPending)
        XCTAssertFalse(presentedSheet(h), "still held: the keyboard is up on a note with text")
        XCTAssertTrue(marks.values.isEmpty)

        // Hiding the keyboard releases it, after the short delay.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        await wait(20, "the offer is presented once the keyboard is down \(diagnostics(h))") { self.presentedSheet(h) }
        XCTAssertEqual(marks.values, [true], "marked shown only when presented")
        await settle(h, 0.8)
        XCTAssertEqual(marks.values, [true], "shown once")
    }

    // MARK: Recording with no free note left

    func testRecordingWithNoFreeNoteLeftOpensTheClosablePlansSheetOverTheOpenNote() async throws {
        let fixture = try await vaultFixture()
        let model = makeModel(root: fixture.root, defaults: fixture.defaults)
        await model.load()
        let h = mount(fixture, model: model, freeNotesUsed: 3)
        await openEarlierNote(h)
        await settle(h, 0.8)
        XCTAssertTrue(h.coordinator.recordingOpensPlansSheet, "the view asks the coordinator before it starts a recording")
        XCTAssertFalse(h.state.plansMounted, "not the required layer: the note is open")
        XCTAssertNotNil(h.model.liveNote)
    }
}
