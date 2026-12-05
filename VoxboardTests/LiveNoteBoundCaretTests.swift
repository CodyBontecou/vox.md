import Foundation
import Testing
import VoxboardShared
@testable import Voxboard

/// Issue #204: when the first save binds the composer to the whole file (after
/// "Finding Location…" on a Preset with location), the caret and the scroll
/// position stay on the words just added instead of jumping to the top.
@MainActor
struct LiveNoteBoundCaretTests {
    @Test func caretGoesJustPastTheEntryInTheFile() {
        let file = "---\nlocations:\n  - place: \"Van Ness\"\n---\n\n## Notes\n\n### 15:44\nline one\nline two\n"
        let placed = QuickCaptureViewModel.placingTypedRemainder(
            "", in: file, renderedEntry: "\n### 15:44\nline one\nline two\n", entryIsAtTop: false
        )
        #expect(placed.text == file)
        #expect(placed.caretOffset == (file as NSString).range(of: "line two").upperBound)
    }

    @Test func caretUsesTheLastMatchAndFallsBackToTheEnd() {
        let file = "## Notes\n\nSame words\n\nSame words\n\nLater"
        let length = (file as NSString).length
        #expect(
            QuickCaptureViewModel.placingTypedRemainder(
                "", in: file, renderedEntry: "Same words", entryIsAtTop: false
            ).caretOffset == (file as NSString).range(of: "Same words", options: .backwards).upperBound
        )
        #expect(QuickCaptureViewModel.placingTypedRemainder(
            "", in: file, renderedEntry: "Rewritten by the Preset", entryIsAtTop: false
        ).caretOffset == length)
        #expect(QuickCaptureViewModel.placingTypedRemainder(
            "", in: file, renderedEntry: nil, entryIsAtTop: false
        ).caretOffset == length)
    }

    /// Append presets: the entry is last, so typed words still follow it at
    /// the end of the file, as one new paragraph.
    @Test func wordsTypedDuringTheSaveFollowAnAppendedEntry() {
        let file = "## Notes\n\nOlder\n\nFirst entry\n"
        let placed = QuickCaptureViewModel.placingTypedRemainder(
            "Typed while saving", in: file, renderedEntry: "First entry", entryIsAtTop: false
        )
        #expect(placed.text == "## Notes\n\nOlder\n\nFirst entry\n\nTyped while saving\n")
        #expect(placed.caretOffset == (placed.text as NSString).range(of: "Typed while saving").upperBound)
    }

    /// Discord report (2026-12-01): with a Top (prepend) preset, words typed
    /// while the first save ran went to the bottom of the file, splitting one
    /// thought between the top and the end.
    @Test func wordsTypedDuringTheSaveFollowAPrependedEntryAtTheTop() {
        let file = "---\ntags: [log]\n---\n\nNew thought\n\nOld entry\n\nOldest entry\n"
        let placed = QuickCaptureViewModel.placingTypedRemainder(
            "continued", in: file, renderedEntry: "New thought", entryIsAtTop: true
        )
        #expect(placed.text == "---\ntags: [log]\n---\n\nNew thought\n\ncontinued\n\nOld entry\n\nOldest entry\n")
        #expect(placed.caretOffset == (placed.text as NSString).range(of: "continued").upperBound)
    }

    /// A Top preset whose entry text also appears lower in the file: the
    /// new entry is the first match, not the last.
    @Test func aPrependedEntryIsTheFirstMatch() {
        let file = "Same\n\nSame\n"
        let placed = QuickCaptureViewModel.placingTypedRemainder(
            "", in: file, renderedEntry: "Same", entryIsAtTop: true
        )
        #expect(placed.caretOffset == 4)
    }

    /// The real first save into a daily note that already holds earlier
    /// entries: the caret request points at the new words, not at the old
    /// draft offset (which lands in the earlier entries).
    @Test func firstSaveIntoAnExistingNotePlacesTheCaretAfterTheNewWords() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = root.appendingPathComponent("vault")
        try FileManager.default.createDirectory(
            at: vault.appendingPathComponent("Daily"), withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let earlier = (1...30).map { "- earlier entry \($0)" }.joined(separator: "\n")
        let destination = CaptureDestination(
            name: "Daily", rootBookmark: try vault.bookmarkData(), rootName: "Vault",
            noteTarget: .existingNote(relativePath: "Daily/Log.md")
        )
        try "---\ntags: [log]\n---\n\n## Log\n\n\(earlier)\n".write(
            to: vault.appendingPathComponent("Daily/Log.md"), atomically: true, encoding: .utf8
        )
        try await CaptureLibraryStore(fileURL: root.appendingPathComponent(AppConstants.captureLibraryFilename))
            .save(CaptureLibraryEnvelope(destinations: [destination], defaultDestinationID: destination.id))
        let suite = "LiveNoteBoundCaret-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = QuickCaptureViewModel(
            captureRootURL: root, defaults: defaults, pipeline: CapturePipeline(),
            hasPaidCaptureAccess: { true }
        )
        model.liveNotesEnabled = true
        await model.load()

        let words = "Radiator visit Tuesday"
        model.draft.text = words
        await model.submit()

        #expect(model.liveNote != nil, "the first save binds the composer to the file")
        let caret = try #require(model.liveNoteBoundCaret)
        let text = model.draft.text as NSString
        #expect(text.length > (words as NSString).length, "the composer now holds the whole file")
        #expect(caret.utf16Offset == text.range(of: words, options: .backwards).upperBound)
    }

    /// End to end through `submit()`: a Top preset on a note with older
    /// entries, with words typed while the first save is writing. They stay
    /// with the new entry at the top, and the caret follows them.
    @Test func wordsTypedDuringAFirstSaveToATopPresetStayAtTheTop() async throws {
        let (model, vault, cleanup) = try await makeModel(
            placement: .prepend,
            file: "## Log\n\n- older entry\n"
        )
        defer { cleanup() }
        model.draft.text = "Call the plumber"
        model.duringFirstSaveDraftSwapForTesting = { @MainActor in
            model.draft.text += " about the radiator"
        }
        await model.submit()

        let text = model.draft.text
        let entry = (text as NSString).range(of: "Call the plumber")
        let typed = (text as NSString).range(of: "about the radiator")
        let older = (text as NSString).range(of: "- older entry")
        #expect(entry.location != NSNotFound && typed.location != NSNotFound, "\(text)")
        #expect(entry.location < typed.location && typed.location < older.location,
                "typed words follow the new entry, above the older one: \(text)")
        #expect(model.liveNoteBoundCaret?.utf16Offset == typed.upperBound)

        await model.liveNote?.flush()
        let disk = try String(contentsOf: vault.appendingPathComponent("Daily/Log.md"), encoding: .utf8)
        #expect(disk.range(of: "about the radiator")!.lowerBound < disk.range(of: "- older entry")!.lowerBound, "\(disk)")
    }

    /// Discord report (2026-12-01, iPhone + iPad): another device added to
    /// the open note. The reload hands the editor a mapping so the caret
    /// stays after the writer's own words instead of at the stale offset.
    @Test func aReloadFromAnotherDeviceKeepsTheCaretBesideTheSameWords() async throws {
        let (model, vault, cleanup) = try await makeModel(placement: .append, file: "## Log\n")
        defer { cleanup() }
        model.draft.text = "Mine"
        await model.submit()
        let session = try #require(model.liveNote)
        await session.flush()
        let before = model.draft.text
        let caret = NSRange(location: (before as NSString).range(of: "Mine").upperBound, length: 0)

        // The iPad prepends a line above everything (synced in by iCloud).
        let url = vault.appendingPathComponent("Daily/Log.md")
        let disk = try String(contentsOf: url, encoding: .utf8)
        try ("From the iPad\n\n" + disk).write(to: url, atomically: true, encoding: .utf8)
        await session.checkDisk()

        let reload = try #require(model.liveNoteExternalReload)
        #expect(reload.oldLength == (before as NSString).length)
        #expect(reload.newLength == (model.draft.text as NSString).length)
        let mapped = reload.mapping(caret)
        #expect(mapped.location == (model.draft.text as NSString).range(of: "Mine").upperBound)
    }

    /// #297 review: a preset (not the route) set to Top. Typed words follow
    /// the new entry at the top, not an older entry with the same words.
    /// (The loaded route already carries the preset's placement, so this
    /// passed before too; it guards the delivery order the bind now uses.)
    @Test func aPresetsTopPlacementKeepsTypedWordsWithTheNewEntry() async throws {
        let (model, vault, cleanup) = try await makeModel(
            placement: .append,
            presetPlacement: .prepend,
            file: "## Log\n\nCall mom\n"
        )
        defer { cleanup() }
        model.draft.text = "Call mom"
        model.duringFirstSaveDraftSwapForTesting = { @MainActor in
            model.draft.text += "\nabout Sunday"
        }
        await model.submit()

        let text = model.draft.text as NSString
        let typed = text.range(of: "about Sunday")
        let heading = text.range(of: "## Log")
        #expect(typed.location != NSNotFound && typed.location < heading.location,
                "typed words stay with the new entry at the top: \(text)")
        #expect(model.liveNoteBoundCaret?.utf16Offset == typed.upperBound)
        await model.liveNote?.flush()
        let disk = try String(contentsOf: vault.appendingPathComponent("Daily/Log.md"), encoding: .utf8)
        #expect(disk.range(of: "about Sunday")!.lowerBound < disk.range(of: "## Log")!.lowerBound, "\(disk)")
    }

    /// #297 review: the same words in the frontmatter must not be taken for
    /// the entry; the typed words go below the frontmatter, after the entry.
    @Test func topPlacementSkipsTheFrontmatter() {
        let file = "---\ntitle: Standup\n---\n\nStandup\n\nOlder\n"
        let placed = QuickCaptureViewModel.placingTypedRemainder(
            "went fine", in: file, renderedEntry: "Standup", entryIsAtTop: true
        )
        #expect(placed.text == "---\ntitle: Standup\n---\n\nStandup\n\nwent fine\n\nOlder\n")
        #expect(QuickCaptureViewModel.leadingFrontmatterLength(in: "no frontmatter") == 0)
        #expect(QuickCaptureViewModel.leadingFrontmatterLength(in: "---\na: 1\n---\nbody") == 13)
    }

    /// #297 review: continuing the saved line during the save joins it as
    /// typed (no duplicate of the saved words, no new paragraph), and the
    /// trailing space is kept so the next word doesn't stick to it.
    @Test func continuingTheSavedLineJoinsItOnceAndKeepsTheTrailingSpace() async throws {
        let (model, vault, cleanup) = try await makeModel(placement: .prepend, file: "## Log\n\n- older entry\n")
        defer { cleanup() }
        model.draft.text = "Call the plumber"
        model.duringFirstSaveDraftSwapForTesting = { @MainActor in
            model.draft.text += " about the "
        }
        await model.submit()

        let text = model.draft.text
        #expect(text.components(separatedBy: "Call the plumber").count == 2, "saved words appear once: \(text)")
        let typed = (text as NSString).range(of: "Call the plumber about the ")
        #expect(typed.location != NSNotFound, "\(text)")
        #expect(model.liveNoteBoundCaret?.utf16Offset == typed.upperBound, "caret after the trailing space")
        await model.liveNote?.flush()
        let disk = try String(contentsOf: vault.appendingPathComponent("Daily/Log.md"), encoding: .utf8)
        #expect(disk.components(separatedBy: "Call the plumber").count == 2, "\(disk)")
    }

    @Test func typedDuringFirstSaveSplitsLineContinuationsFromNewParagraphs() {
        var saved = CaptureDraft(voxID: nil, destinationSelectionMode: .inherited)
        saved.text = "Call the plumber"
        var edited = saved
        edited.text = "Call the plumber about the "
        #expect(QuickCaptureViewModel.typedDuringFirstSave(editedDraft: edited, submittedDraft: saved)
            == (" about the ", true))
        edited.text = "Call the plumber\n\nRadiator "
        #expect(QuickCaptureViewModel.typedDuringFirstSave(editedDraft: edited, submittedDraft: saved)
            == ("Radiator ", false))
        edited.text = "Call the plumber  "
        #expect(QuickCaptureViewModel.typedDuringFirstSave(editedDraft: edited, submittedDraft: saved)
            == ("", false))
    }

    /// #297 review (pre-existing): keystrokes typed while the file is being
    /// read are not replaced by the disk text; both changed, so it's a
    /// conflict the writer resolves.
    @Test func typingDuringADiskReadIsNotOverwrittenByTheReload() async throws {
        let (model, vault, cleanup) = try await makeModel(placement: .append, file: "## Log\n")
        defer { cleanup() }
        model.draft.text = "Mine"
        await model.submit()
        let session = try #require(model.liveNote)
        await session.flush()
        let url = vault.appendingPathComponent("Daily/Log.md")
        try ("From the iPad\n\n" + String(contentsOf: url, encoding: .utf8)).write(to: url, atomically: true, encoding: .utf8)

        let check = Task { await session.checkDisk() }
        // Let the check take its copy of the editor text and start reading
        // (off the main actor), then type before its result is applied.
        await Task.yield()
        session.textDidChange(model.draft.text + " typed during the read")
        await check.value

        if case .conflict = session.status {} else {
            Issue.record("expected a conflict, got \(session.status)")
        }
        #expect(!model.draft.text.contains("From the iPad"), "the disk text did not replace the typing")
    }

    /// #297 review: a recording running during a first save to a Top preset
    /// reattaches its words where the typed words end, at the top, and keeps
    /// adding there, instead of at the bottom of the file.
    @Test func recordingPreviewsReattachAtAnOffset() {
        var preview = LiveTranscriptDraftPreview()
        let draft = preview.render(finalizedText: "and the boiler", volatileText: nil, in: "Call the plumber")
        #expect(draft == "Call the plumber and the boiler")
        let base = preview.detach(from: draft)
        let file = "Call the plumber\n\nOlder entry\n"
        let offset = ("Call the plumber" as NSString).length
        let reattached = preview.reattach(to: file, atUTF16Offset: offset)
        #expect(reattached == "Call the plumber and the boiler\n\nOlder entry\n")
        #expect(base == "Call the plumber")
        let later = preview.render(finalizedText: "and the boiler today", volatileText: nil, in: reattached)
        #expect(later == "Call the plumber and the boiler today\n\nOlder entry\n")
    }

    @Test func reloadMappingKeepsTextBeforeAndShiftsTextAfterTheChange() {
        let reload = LiveNoteTextReplacement(oldText: "aaa XXX bbb", newText: "aaa YYYYY bbb")
        #expect(reload.mapping(NSRange(location: 2, length: 0)).location == 2)
        // Inside the changed span: the end of the new span.
        #expect(reload.mapping(NSRange(location: 5, length: 0)).location == 9)
        // After it: shifted by +2.
        #expect(reload.mapping(NSRange(location: 10, length: 0)).location == 12)
        #expect(reload.mapping(NSRange(location: 8, length: 3)) == NSRange(location: 10, length: 3))
        // Appended elsewhere at the end: a caret before it doesn't move.
        let appended = LiveNoteTextReplacement(oldText: "note", newText: "note\nmore")
        #expect(appended.mapping(NSRange(location: 4, length: 0)).location == 4)
        // Emoji are two UTF-16 units; the mapping never splits one.
        let emoji = LiveNoteTextReplacement(oldText: "x😀y", newText: "x😃y")
        let mapped = emoji.mapping(NSRange(location: 4, length: 0))
        #expect(mapped.location == 4)
        #expect(emoji.mapping(NSRange(location: 2, length: 0)).location == 3)
    }

    private func makeModel(
        placement: CapturePlacement,
        presetPlacement: CapturePlacement? = nil,
        file: String
    ) async throws -> (QuickCaptureViewModel, URL, () -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let vault = root.appendingPathComponent("vault")
        try FileManager.default.createDirectory(
            at: vault.appendingPathComponent("Daily"), withIntermediateDirectories: true
        )
        try file.write(to: vault.appendingPathComponent("Daily/Log.md"), atomically: true, encoding: .utf8)
        let destination = CaptureDestination(
            name: "Daily", rootBookmark: try vault.bookmarkData(), rootName: "Vault",
            noteTarget: .existingNote(relativePath: "Daily/Log.md"), placement: placement
        )
        try await CaptureLibraryStore(fileURL: root.appendingPathComponent(AppConstants.captureLibraryFilename))
            .save(CaptureLibraryEnvelope(destinations: [destination], defaultDestinationID: destination.id))
        let suite = "LiveNoteBoundCaret-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        var preset: CapturePreset?
        if let presetPlacement {
            var flow = CapturePresetStore.makeCustomFlow()
            flow.name = "Log"
            flow.captureDestinationID = destination.id
            flow.postProcessingMode = .none
            flow.capturePlacementOverride = presetPlacement
            CapturePresetStore.saveFlows([flow], defaults: defaults, widgetRefresh: .disabled)
            preset = flow
        }
        let model = QuickCaptureViewModel(
            captureRootURL: root, defaults: defaults, pipeline: CapturePipeline(),
            hasPaidCaptureAccess: { true }
        )
        model.liveNotesEnabled = true
        await model.load()
        if let preset { model.draft.voxID = preset.id }
        return (model, vault, {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        })
    }

    /// A caret moved from outside (the binding above) is scrolled into view
    /// even while the writer is typing and the caret is not at the end; before
    /// #204 the editor kept whatever offset UIKit left after the new text.
    @Test func editorFollowsACaretMovedFromOutside() {
        #expect(MarkdownComposerTextView.followsSelection(
            textChanged: true, selectionChanged: true, selectionEnd: 40, textEnd: 900, isFirstResponder: true
        ))
        #expect(MarkdownComposerTextView.followsSelection(
            textChanged: false, selectionChanged: true, selectionEnd: 40, textEnd: 900, isFirstResponder: true
        ))
    }

    /// Unchanged: speech landing elsewhere never steals the typing writer's
    /// view, and text that ends at the caret is followed.
    @Test func editorKeepsTheWritersViewForTextAlone() {
        #expect(!MarkdownComposerTextView.followsSelection(
            textChanged: true, selectionChanged: false, selectionEnd: 40, textEnd: 900, isFirstResponder: true
        ))
        #expect(MarkdownComposerTextView.followsSelection(
            textChanged: true, selectionChanged: false, selectionEnd: 900, textEnd: 900, isFirstResponder: true
        ))
        #expect(MarkdownComposerTextView.followsSelection(
            textChanged: true, selectionChanged: false, selectionEnd: 40, textEnd: 900, isFirstResponder: false
        ))
        #expect(!MarkdownComposerTextView.followsSelection(
            textChanged: false, selectionChanged: false, selectionEnd: 40, textEnd: 900, isFirstResponder: false
        ))
    }
}
