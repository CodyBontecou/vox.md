import Foundation
import VoxboardShared
import XCTest

/// Describe a Route (#501): what the on-device model returns is corrected or
/// rejected by `RouteDraftBuilder`, and the result is a valid `PortableRoute`.
final class RouteDraftTests: XCTestCase {
    private func build(
        _ delivery: RouteDraftDelivery,
        _ processing: RouteDraftProcessing = RouteDraftProcessing(),
        basedOn current: PortableRoute? = nil
    ) throws -> RouteDraft {
        try RouteDraftBuilder.build(delivery: delivery, processing: processing, basedOn: current)
    }

    func testMeetingsRouteBuildsAValidRoute() throws {
        let draft = try build(
            RouteDraftDelivery(name: "Meetings", emoji: "🗓️", noteKind: .newNote, notePath: "Meetings/{date} {title}.md"),
            RouteDraftProcessing(
                recordingQuality: .high,
                audioSaveMode: .attachmentsFolder,
                processingMode: .meetingNotes,
                speakerDiarizationEnabled: true
            )
        )
        let route = draft.route
        XCTAssertEqual(route.route.name, "Meetings")
        XCTAssertEqual(route.route.recordingQuality, .high)
        XCTAssertEqual(route.route.postProcessingMode, .meetingNotes)
        XCTAssertTrue(route.route.captureProcessingEnabled)
        XCTAssertEqual(route.destination?.noteTarget, .newNote(pathTemplate: "Meetings/{date} {title}.md"))
        XCTAssertEqual(route.folderHint, "", "The folder is never generated")
        XCTAssertTrue(draft.corrections.isEmpty)
        XCTAssertNoThrow(try PortableRouteCodec.validate(route))
        XCTAssertEqual(try PortableRouteCodec.decode(draft.payload()), route)
    }

    func testEmptyYAMLPropertiesBecomeAllSix() throws {
        let all = try build(RouteDraftDelivery(name: "A"), RouteDraftProcessing(yamlProperties: []))
        XCTAssertEqual(Set(all.route.route.yamlProperties), Set(ExportYAMLProperty.allCases))
        XCTAssertEqual(all.route.route.yamlProperties.count, 6)

        let subset = try build(RouteDraftDelivery(name: "A"), RouteDraftProcessing(yamlProperties: [.date, .date, .text]))
        XCTAssertEqual(Set(subset.route.route.yamlProperties), [.date, .text])
        XCTAssertEqual(subset.route.route.makePreset(id: "x").exportSettings.yamlProperties, [.date, .text])
    }

    func testAttachmentsFolderIsTheSameInRouteAndDestination() throws {
        let draft = try build(RouteDraftDelivery(name: "A", attachmentsFolderName: " Media/Audio "))
        XCTAssertEqual(draft.route.route.attachmentsFolderName, "Media/Audio")
        XCTAssertEqual(draft.route.destination?.attachmentsFolderName, "Media/Audio")

        let invalid = try build(RouteDraftDelivery(name: "A", attachmentsFolderName: "../outside"))
        XCTAssertEqual(invalid.route.route.attachmentsFolderName, "attachments")
        XCTAssertEqual(invalid.route.destination?.attachmentsFolderName, "attachments")
        XCTAssertFalse(invalid.corrections.isEmpty)

        let empty = try build(RouteDraftDelivery(name: "A", attachmentsFolderName: ""))
        XCTAssertEqual(empty.route.route.attachmentsFolderName, "attachments")
    }

    func testPeriodTokenIsOnlyValidInRollingNotePaths() throws {
        let rolling = try build(RouteDraftDelivery(name: "A", noteKind: .rollingNote, notePath: "Journal/{period}.md", rollingPeriod: .weekly))
        XCTAssertEqual(rolling.route.destination?.noteTarget, .rollingNote(pathTemplate: "Journal/{period}.md", period: .weekly))
        XCTAssertTrue(rolling.corrections.isEmpty)

        let new = try build(RouteDraftDelivery(name: "A", noteKind: .newNote, notePath: "Inbox/{period}.md"))
        XCTAssertEqual(new.route.destination?.noteTarget, .newNote(pathTemplate: "Inbox/{date}.md"))
        XCTAssertEqual(new.corrections.count, 1)

        let missing = try build(RouteDraftDelivery(name: "A", noteKind: .rollingNote, notePath: "Journal/Log.md", rollingPeriod: .monthly))
        XCTAssertEqual(missing.route.destination?.noteTarget, .rollingNote(pathTemplate: "Journal/Log {period}.md", period: .monthly))

        let entry = try build(RouteDraftDelivery(name: "A", entryPrefix: "## {period} {time}\n"))
        XCTAssertEqual(entry.route.destination?.entryPrefix, "##  {time}\n")
        XCTAssertEqual(entry.corrections.count, 1)
    }

    func testSourceAndLocationAreOnlyValidInEntryText() throws {
        let path = try build(RouteDraftDelivery(name: "A", notePath: "{source}/{date}.md"))
        XCTAssertEqual(path.route.destination?.noteTarget, .newNote(pathTemplate: "{date}.md"))
        XCTAssertEqual(path.corrections.count, 1)

        let entry = try build(RouteDraftDelivery(name: "A", entryPrefix: "{source} at {location}\n", entrySuffix: "— {source}"))
        XCTAssertEqual(entry.route.destination?.entryPrefix, "{source} at {location}\n")
        XCTAssertEqual(entry.route.destination?.entrySuffix, "— {source}")
        XCTAssertTrue(entry.corrections.isEmpty)
    }

    func testUnknownTokensAreRejectedWithAMessage() {
        XCTAssertThrowsError(try build(RouteDraftDelivery(name: "A", notePath: "{project}/{date}.md"))) { error in
            guard case RouteDraftError.invalid(let reason) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(reason.contains("{project}"))
            XCTAssertNotNil(error.localizedDescription.range(of: "{project}"))
        }
        XCTAssertThrowsError(try build(RouteDraftDelivery(name: "A", entryPrefix: "{nope}")))
        XCTAssertThrowsError(try build(RouteDraftDelivery(name: "A", noteKind: .existingNote, notePath: "Notes/{date}.md")))
        XCTAssertThrowsError(try build(RouteDraftDelivery(name: "A", noteKind: .existingNote, notePath: "")))
    }

    func testUnsafePathsFailValidation() {
        XCTAssertThrowsError(try build(RouteDraftDelivery(name: "A", notePath: "../../etc/{date}.md")))
        XCTAssertThrowsError(try build(RouteDraftDelivery(name: "A", noteKind: .existingNote, notePath: "../Secret.md")))
    }

    func testExistingNoteAsksForTheFolderThatContainsIt() throws {
        let draft = try build(RouteDraftDelivery(name: "Inbox", noteKind: .existingNote, notePath: "Inbox.md"))
        XCTAssertEqual(draft.route.destination?.noteTarget, .existingNote(relativePath: "Inbox.md"))
        XCTAssertEqual(draft.notes.count, 1)
        XCTAssertTrue(draft.notes[0].contains("Inbox.md"))
    }

    func testProcessingIsMadeConsistent() throws {
        let noTranscript = try build(
            RouteDraftDelivery(name: "Audio"),
            RouteDraftProcessing(
                transcriptionEnabled: false,
                audioSaveMode: .off,
                processingMode: .meetingNotes,
                speakerDiarizationEnabled: true
            )
        )
        XCTAssertEqual(noTranscript.route.route.audioSaveMode, .alongsideTranscript)
        XCTAssertFalse(noTranscript.route.route.captureProcessingEnabled)
        XCTAssertFalse(noTranscript.route.route.speakerDiarizationEnabled)

        let custom = try build(RouteDraftDelivery(name: "A"), RouteDraftProcessing(processingMode: .custom, customInstruction: "  "))
        XCTAssertEqual(custom.route.route.postProcessingMode, .clean)
        let customOK = try build(RouteDraftDelivery(name: "A"), RouteDraftProcessing(processingMode: .custom, customInstruction: "List the decisions."))
        XCTAssertEqual(customOK.route.route.customPostProcessingInstruction, "List the decisions.")

        let none = try build(RouteDraftDelivery(name: "A"), RouteDraftProcessing(processingMode: .none, customInstruction: "ignored"))
        XCTAssertFalse(none.route.route.captureProcessingEnabled)
        XCTAssertEqual(none.route.route.customPostProcessingInstruction, "")

        let embed = try build(RouteDraftDelivery(name: "A"), RouteDraftProcessing(audioSaveMode: .off, embedAudioInMarkdown: true))
        XCTAssertFalse(embed.route.route.embedAudioInMarkdown)
    }

    func testSharedNotesKeepFrontmatterInline() throws {
        let draft = try build(
            RouteDraftDelivery(name: "A", noteKind: .rollingNote, notePath: "Log/{period}.md"),
            RouteDraftProcessing(metadataScope: .document, frontmatter: [RouteDraftProperty(key: "type", value: "log")])
        )
        XCTAssertEqual(draft.route.route.metadataScope, .entry)
        XCTAssertEqual(draft.route.route.staticFrontmatter, ["type": "log"])

        let single = try build(
            RouteDraftDelivery(name: "A"),
            RouteDraftProcessing(metadataScope: .document, frontmatter: [
                RouteDraftProperty(key: "type", value: "meeting"),
                RouteDraftProperty(key: "bad: key", value: "x"),
                RouteDraftProperty(key: "Type", value: "dup"),
            ])
        )
        XCTAssertEqual(single.route.route.metadataScope, .document)
        XCTAssertEqual(single.route.route.staticFrontmatter, ["type": "meeting"])
    }

    func testHeadingPlacement() throws {
        let draft = try build(RouteDraftDelivery(
            name: "A",
            placementKind: .beneathHeading,
            headingTitle: "## Notes",
            headingLevel: 2,
            headingPosition: .top,
            createMissingHeading: true
        ))
        XCTAssertEqual(
            draft.route.destination?.placement,
            .beneathHeading(CaptureHeadingSelector(title: "Notes", level: 2), missingHeadingBehavior: .create, headingPosition: .top)
        )
        let missing = try build(RouteDraftDelivery(name: "A", placementKind: .beneathHeading, headingTitle: " "))
        XCTAssertEqual(missing.route.destination?.placement, .append)
        XCTAssertEqual(missing.corrections.count, 1)
    }

    func testNameAndEmoji() throws {
        let unnamed = try build(RouteDraftDelivery(name: "   ", emoji: "not an emoji"))
        XCTAssertFalse(unnamed.route.route.name.isEmpty)
        XCTAssertNil(unnamed.route.route.emoji)
        XCTAssertEqual(unnamed.corrections.count, 2)

        let ok = try build(RouteDraftDelivery(name: "Daily  Log", emoji: "📓"))
        XCTAssertEqual(ok.route.route.name, "Daily Log")
        XCTAssertEqual(ok.route.route.emoji, "📓")
    }

    func testEditKeepsIdentityAndUncoveredSettings() throws {
        var preset = CapturePresetStore.makeCustomFlow()
        preset.name = "Standup"
        preset.recordingQuality = .high
        preset.capturePrompt = "What happened?"
        let destination = CaptureDestination(
            name: "Standup",
            rootBookmark: Data("secret".utf8),
            rootName: "Team Notes",
            noteTarget: .rollingNote(pathTemplate: "Standups/{period}.md", period: .daily),
            retryProtectionEnabled: true
        )
        let current = PortableRoute(preset: preset, destination: destination)

        // The edit prompt starts from the current delivery and processing.
        var delivery = RouteDraftDelivery(route: current)
        XCTAssertEqual(delivery.noteKind, .rollingNote)
        XCTAssertEqual(delivery.notePath, "Standups/{period}.md")
        var processing = RouteDraftProcessing(route: current)
        XCTAssertEqual(processing.recordingQuality, .high)

        processing.recordingQuality = .lossless
        delivery.name = "Standup"
        let edited = try build(delivery, processing, basedOn: current)
        XCTAssertEqual(edited.route.originID, preset.id, "Replace Route finds the Route by its origin")
        XCTAssertEqual(edited.route.folderHint, "Team Notes")
        XCTAssertEqual(edited.route.route.recordingQuality, .lossless)
        XCTAssertEqual(edited.route.route.capturePrompt, "What happened?")
        XCTAssertEqual(edited.route.destination?.retryProtectionEnabled, true)
        XCTAssertEqual(edited.route.destination?.noteTarget, .rollingNote(pathTemplate: "Standups/{period}.md", period: .daily))
    }

    func testEditedRouteReplacesTheExistingPreset() throws {
        var preset = CapturePresetStore.makeCustomFlow()
        preset.name = "Standup"
        let current = PortableRoute(preset: preset, destination: nil)
        let edited = try build(RouteDraftDelivery(name: "Standup"), RouteDraftProcessing(recordingQuality: .lossless), basedOn: current)
        let defaults = UserDefaults(suiteName: "RouteDraftTests-\(UUID().uuidString)")!
        XCTAssertEqual(
            PortableRouteImportStore.existingPreset(for: edited.route, in: [preset], defaults: defaults)?.id,
            preset.id
        )
        var changed = preset
        edited.route.route.apply(to: &changed)
        XCTAssertEqual(changed.recordingQuality, .lossless)
        XCTAssertEqual(changed.id, preset.id)
    }

    func testNewRoutesGetFreshOrigins() throws {
        let first = try build(RouteDraftDelivery(name: "A"))
        let second = try build(RouteDraftDelivery(name: "A"))
        XCTAssertNotEqual(first.route.originID, second.route.originID)
    }

    func testPendingNotesBelongToTheirPayload() {
        let defaults = UserDefaults(suiteName: "RouteDraftTests-\(UUID().uuidString)")!
        PortableRouteImportStore.setPendingNotes(["Pick the Notes folder."], forPayload: "abc", defaults: defaults)
        XCTAssertEqual(PortableRouteImportStore.takePendingNotes(forPayload: "other", defaults: defaults), [])
        XCTAssertEqual(PortableRouteImportStore.takePendingNotes(forPayload: "abc", defaults: defaults), [])

        PortableRouteImportStore.setPendingNotes(["Pick the Notes folder."], forPayload: "abc", defaults: defaults)
        XCTAssertEqual(PortableRouteImportStore.takePendingNotes(forPayload: "abc", defaults: defaults), ["Pick the Notes folder."])
        XCTAssertEqual(PortableRouteImportStore.takePendingNotes(forPayload: "abc", defaults: defaults), [])
    }

    func testAudioSummary() throws {
        let plain = try build(RouteDraftDelivery(name: "A"))
        XCTAssertNil(plain.route.route.audioSummary)
        let lossless = try build(RouteDraftDelivery(name: "A"), RouteDraftProcessing(recordingQuality: .lossless, audioSaveMode: .alongsideTranscript))
        XCTAssertNotNil(lossless.route.route.audioSummary)
    }

    // MARK: Words decide the small things

    private func refine(
        _ words: String,
        _ delivery: RouteDraftDelivery,
        _ processing: RouteDraftProcessing = RouteDraftProcessing()
    ) -> RouteDraftIntent.Result {
        RouteDraftIntent.refine(description: words, delivery: delivery, processing: processing, current: nil)
    }

    func testNewestAtTheTopOfAnExistingNoteIsPrepend() {
        let r = refine(
            "Add quick ideas to my existing note Inbox.md, newest at the top",
            RouteDraftDelivery(name: "Ideas", noteKind: .newNote, notePath: "Inbox.md", placementKind: .append)
        )
        XCTAssertEqual(r.delivery.noteKind, .existingNote)
        XCTAssertEqual(r.delivery.notePath, "Inbox.md")
        XCTAssertEqual(r.delivery.placementKind, .prepend)
    }

    func testHeadingInANamedNote() {
        let r = refine(
            "a checklist under the heading Tasks in Todo.md",
            RouteDraftDelivery(name: "Tasks", noteKind: .newNote, notePath: "Todo.md", placementKind: .append, entryPrefix: "### {time}\n")
        )
        XCTAssertEqual(r.delivery.noteKind, .existingNote)
        XCTAssertEqual(r.delivery.placementKind, .beneathHeading)
        XCTAssertEqual(r.delivery.headingTitle, "Tasks")
        XCTAssertEqual(r.delivery.entryPrefix, "")
    }

    func testNewNotesInAFolderKeepFewTokens() throws {
        for words in ["save it to the Recordings folder", "in new notes under Voice"] {
            let folder = words.contains("Recordings") ? "Recordings" : "Voice"
            let r = refine(words, RouteDraftDelivery(
                name: "A",
                notePath: "\(folder)/{date} {time} {timestamp} {year} {month} {day} {title}.md"
            ))
            XCTAssertEqual(r.delivery.noteKind, .newNote, words)
            XCTAssertEqual(r.delivery.placementKind, .append, words)
            XCTAssertTrue(r.delivery.notePath.hasPrefix(folder + "/"), words)
            XCTAssertLessThanOrEqual(r.delivery.notePath.filter { $0 == "{" }.count, 2, words)
            _ = try build(r.delivery, r.processing)
        }
    }

    func testRollingPathKeepsOnlyThePeriod() throws {
        let r = refine(
            "one note per day in Journal",
            RouteDraftDelivery(name: "J", noteKind: .rollingNote, notePath: "Journal/{date} {period}.md")
        )
        XCTAssertEqual(r.delivery.notePath, "Journal/{period}.md")
        let named = refine(
            "one note per day in Journal",
            RouteDraftDelivery(name: "J", noteKind: .rollingNote, notePath: "Journal/daily {period}.md")
        )
        XCTAssertEqual(named.delivery.notePath, "Journal/{period}.md")
        let weekly = refine(
            "weekly notes in Journal",
            RouteDraftDelivery(name: "J", noteKind: .rollingNote, notePath: "Journal/{weekly}.md", rollingPeriod: .weekly)
        )
        XCTAssertEqual(weekly.delivery.notePath, "Journal/{period}.md")
        _ = try build(r.delivery, r.processing)
    }

    func testEntryTextOnlyWhenAskedFor() {
        let none = refine("capture ideas", RouteDraftDelivery(name: "A", entryPrefix: "### {time}\n"))
        XCTAssertEqual(none.delivery.entryPrefix, "")
        let asked = refine("capture ideas with a timestamp prefix", RouteDraftDelivery(name: "A", entryPrefix: "### {time}\n"))
        XCTAssertEqual(asked.delivery.entryPrefix, "### {time}\n")
    }

    func testOnlyTheNamedPropertiesAreKept() {
        let r = refine(
            "Only save the date and duration properties",
            RouteDraftDelivery(name: "A"),
            RouteDraftProcessing(yamlProperties: [])
        )
        XCTAssertEqual(Set(r.processing.yamlProperties), [.date, .duration])
        let all = refine("a quick log", RouteDraftDelivery(name: "A"), RouteDraftProcessing(yamlProperties: [.id]))
        XCTAssertEqual(all.processing.yamlProperties, [])
    }

    func testNamedMarkdownFilesAreNotAlwaysExistingNotes() {
        for words in [
            "save each meeting as Meeting Notes.md",
            "one new note per call, like Call.md",
            "make a note per idea, for example Idea.md",
            "write it as Summary.md every time",
        ] {
            let r = refine(words, RouteDraftDelivery(name: "A", noteKind: .newNote, notePath: "Calls/{date}.md"))
            XCTAssertEqual(r.delivery.noteKind, .newNote, words)
            XCTAssertEqual(r.delivery.notePath, "Calls/{date}.md", words)
        }
        let quoted = refine("add it to \"Meeting Notes.md\"", RouteDraftDelivery(name: "A"))
        XCTAssertEqual(quoted.delivery.noteKind, .existingNote)
        XCTAssertEqual(quoted.delivery.notePath, "Meeting Notes.md")
    }

    // MARK: Editing keeps what the instruction doesn't mention

    private func existingRoute() throws -> PortableRoute {
        try build(
            RouteDraftDelivery(
                name: "Log", noteKind: .newNote, notePath: "Meetings/{year}/{month}/{date} {time} {title}.md",
                placementKind: .beneathHeading, headingTitle: "Notes", headingPosition: .top,
                entryPrefix: "### {time}\n"
            ),
            RouteDraftProcessing(yamlProperties: [.date, .duration])
        ).route
    }

    func testEditKeepsANilDestination() throws {
        var current = PortableRoute(preset: CapturePresetStore.makeCustomFlow(), destination: nil)
        current.route.name = "Bare"
        var processing = RouteDraftProcessing(route: current)
        processing.recordingQuality = .lossless
        let edited = try RouteDraftBuilder.build(
            delivery: RouteDraftDelivery(route: current), processing: processing,
            basedOn: current, description: "Keep the audio lossless"
        )
        XCTAssertNil(edited.route.destination)
        XCTAssertEqual(edited.route.route.recordingQuality, .lossless)
        XCTAssertFalse(edited.notes.contains { $0.contains("Pick the folder") })
    }

    func testEditKeepsCustomInstructionWhenProcessingIsOff() throws {
        var preset = CapturePresetStore.makeCustomFlow()
        preset.name = "Haiku"
        preset.postProcessingMode = .custom
        preset.customPostProcessingInstruction = "Rewrite as a haiku"
        preset.captureProcessingEnabled = false
        let current = PortableRoute(preset: preset, destination: nil)
        var processing = RouteDraftProcessing(route: current)
        processing.recordingQuality = .lossless
        let edited = try RouteDraftBuilder.build(
            delivery: RouteDraftDelivery(route: current), processing: processing,
            basedOn: current, description: "Keep the audio lossless"
        )
        XCTAssertEqual(edited.route.route.postProcessingMode, .custom)
        XCTAssertEqual(edited.route.route.customPostProcessingInstruction, "Rewrite as a haiku")
        XCTAssertFalse(edited.route.route.captureProcessingEnabled)
    }

    func testChangeLinesAreReadable() throws {
        var preset = CapturePresetStore.makeCustomFlow()
        preset.name = "Bare"
        let old = PortableRoute(preset: preset, destination: nil)
        let draft = try build(
            RouteDraftDelivery(name: "Bare", notePath: "Meetings/{date}.md", placementKind: .prepend),
            RouteDraftProcessing(processingMode: .meetingNotes),
            basedOn: old
        )
        let text = draft.notes.joined(separator: "\n")
        XCTAssertFalse(text.contains("Optional("))
        XCTAssertFalse(text.contains("VoxboardCaptureCore"))
        XCTAssertFalse(text.contains("meetingNotes"))
        XCTAssertTrue(text.contains("Meetings/{date}.md"))
    }

    func testPathComponentsAreTrimmed() throws {
        let draft = try build(RouteDraftDelivery(name: "M", notePath: "Meetings/ {date}.md"))
        XCTAssertEqual(draft.route.destination?.noteTarget, .newNote(pathTemplate: "Meetings/{date}.md"))
    }

    func testPendingPayloadPostsANotificationForALateArrival() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "RouteDraftTests-\(UUID().uuidString)"))
        let posted = expectation(forNotification: PortableRouteImportStore.pendingPayloadDidChange, object: nil)
        PortableRouteImportStore.setPendingPayload("payload", defaults: defaults)
        wait(for: [posted], timeout: 1)
        XCTAssertEqual(PortableRouteImportStore.pendingPayload(defaults: defaults), "payload")
        PortableRouteImportStore.setPendingPayload(nil, defaults: defaults)
    }

    func testEditWithAnUnrelatedInstructionKeepsPlacementPathAndProperties() throws {
        let current = try existingRoute()
        let delivery = RouteDraftDelivery(route: current)
        let processing = RouteDraftProcessing(route: current)
        var changed = processing
        changed.recordingQuality = .lossless
        let edited = try RouteDraftBuilder.build(
            delivery: delivery, processing: changed, basedOn: current, description: "Keep the audio lossless"
        )
        let destination = try XCTUnwrap(edited.route.destination)
        XCTAssertEqual(destination.noteTarget, current.destination?.noteTarget)
        XCTAssertEqual(destination.placement, current.destination?.placement)
        XCTAssertEqual(destination.entryPrefix, "### {time}\n")
        XCTAssertEqual(Set(edited.route.route.yamlProperties), [.date, .duration])
        XCTAssertEqual(edited.route.route.recordingQuality, .lossless)
    }

    func testEditCanStillAskForAPlacementChange() throws {
        let current = try existingRoute()
        let r = RouteDraftIntent.refine(
            description: "put entries at the bottom of the note",
            delivery: RouteDraftDelivery(route: current),
            processing: RouteDraftProcessing(route: current),
            current: current
        )
        XCTAssertEqual(r.delivery.placementKind, .append)
        let props = RouteDraftIntent.refine(
            description: "only keep the id property",
            delivery: RouteDraftDelivery(route: current),
            processing: RouteDraftProcessing(route: current),
            current: current
        )
        XCTAssertEqual(props.processing.yamlProperties, [.id])
    }

    // MARK: A wrong model answer can't change what the edit doesn't mention

    func testEditSurvivesAWrongModelAnswer() throws {
        let current = try build(
            RouteDraftDelivery(name: "Standup", emoji: "🎙️", noteKind: .rollingNote, notePath: "Team/{period}.md", rollingPeriod: .weekly,
                               placementKind: .prepend, entryPrefix: "- "),
            RouteDraftProcessing(
                processingMode: .custom, customInstruction: "List blockers first.",
                speakerDiarizationEnabled: true, frontmatter: [RouteDraftProperty(key: "type", value: "standup")],
                yamlProperties: [.date]
            )
        ).route
        // What a confused model might return for "Keep the audio lossless".
        let wrongDelivery = RouteDraftDelivery(name: "Quick Voice Log", emoji: "🎤", noteKind: .newNote, notePath: "{date}.md", placementKind: .append)
        let wrongProcessing = RouteDraftProcessing(processingMode: .none, speakerDiarizationEnabled: false, yamlProperties: [])
        let draft = try RouteDraftBuilder.build(
            delivery: wrongDelivery, processing: wrongProcessing, basedOn: current, description: "Keep the audio lossless"
        )
        let route = draft.route
        XCTAssertEqual(route.route.name, "Standup")
        XCTAssertEqual(route.route.emoji, current.route.emoji)
        XCTAssertEqual(route.route.postProcessingMode, .custom)
        XCTAssertEqual(route.route.customPostProcessingInstruction, "List blockers first.")
        XCTAssertTrue(route.route.captureProcessingEnabled)
        XCTAssertTrue(route.route.speakerDiarizationEnabled)
        XCTAssertEqual(route.route.staticFrontmatter, current.route.staticFrontmatter)
        XCTAssertEqual(route.route.yamlProperties, current.route.yamlProperties)
        XCTAssertEqual(route.destination?.noteTarget, current.destination?.noteTarget)
        XCTAssertEqual(route.destination?.placement, .prepend)
        XCTAssertEqual(route.destination?.entryPrefix, "- ")
        // What was asked for is applied, and the audio is kept.
        XCTAssertEqual(route.route.recordingQuality, .lossless)
        XCTAssertNotEqual(route.route.audioSaveMode, .off)
        XCTAssertNotNil(route.route.audioSummary)
        // And listed for the review sheet.
        XCTAssertTrue(draft.notes.contains { $0.contains("recording quality") })
        XCTAssertFalse(draft.notes.contains { $0.contains("name") || $0.contains("custom instruction") })
    }

    func testEditCanRenameAndChangeProcessingWhenAsked() throws {
        let current = try existingRoute()
        let draft = try RouteDraftBuilder.build(
            delivery: RouteDraftDelivery(name: "Team Notes"), processing: RouteDraftProcessing(processingMode: .meetingNotes),
            basedOn: current, description: "Rename it Team Notes and turn the transcript into meeting notes"
        )
        XCTAssertEqual(draft.route.route.name, "Team Notes")
        XCTAssertEqual(draft.route.route.postProcessingMode, .meetingNotes)
    }

    func testHeadingNamesSkipArticlesAndCalledWords() {
        XCTAssertEqual(RouteDraftIntent.headingTitle(in: "Add ideas under a heading called Log"), "Log")
        XCTAssertEqual(RouteDraftIntent.headingTitle(in: "put it under an heading named Inbox."), "Inbox")
        XCTAssertEqual(RouteDraftIntent.headingTitle(in: "under my heading Ideas in Notes.md"), "Ideas")
        XCTAssertEqual(RouteDraftIntent.headingTitle(in: "beneath the heading titled Daily Log, newest first"), "Daily Log")
        XCTAssertEqual(RouteDraftIntent.headingTitle(in: "under the Tasks heading"), "Tasks")
        XCTAssertNotEqual(RouteDraftIntent.headingTitle(in: "under a heading"), "a")
    }

    func testBetterAudioImpliesKeepingIt() {
        let r = refine(
            "A meetings Route: high-quality audio, one new note per meeting",
            RouteDraftDelivery(name: "M"),
            RouteDraftProcessing(recordingQuality: .speech, audioSaveMode: .off)
        )
        XCTAssertEqual(r.processing.recordingQuality, .high)
        XCTAssertEqual(r.processing.audioSaveMode, .alongsideTranscript)
        let discard = refine("lossless but don't keep the audio", RouteDraftDelivery(name: "M"), RouteDraftProcessing())
        XCTAssertEqual(discard.processing.audioSaveMode, .off)
        let plain = refine("a quick log", RouteDraftDelivery(name: "M"), RouteDraftProcessing())
        XCTAssertEqual(plain.processing.audioSaveMode, .off)
    }

    func testNamedNoteAfterAPrepositionStaysExistingEvenWithEachOrLike() {
        for words in [
            "append each idea to Inbox.md",
            "I'd like to add every thought into Inbox.md",
            "put them in the note Inbox.md",
        ] {
            let r = refine(words, RouteDraftDelivery(name: "A", noteKind: .newNote, notePath: "{date}.md"))
            XCTAssertEqual(r.delivery.noteKind, .existingNote, words)
            XCTAssertEqual(r.delivery.notePath, "Inbox.md", words)
        }
        let asName = refine("save each meeting as \"Meeting Notes.md\"", RouteDraftDelivery(name: "A", noteKind: .newNote, notePath: "{date}.md"))
        XCTAssertEqual(asName.delivery.noteKind, .newNote)
    }

    func testAttachmentsFolderWordsDontMoveTheNote() throws {
        let current = try existingRoute()
        let r = RouteDraftIntent.refine(
            description: "Save the audio in the attachments folder",
            delivery: RouteDraftDelivery(name: "X", notePath: "attachments/{date}.md"),
            processing: RouteDraftProcessing(),
            current: current
        )
        XCTAssertEqual(r.delivery.notePath, RouteDraftDelivery(route: current).notePath)
    }

    func testAudioPlayerPlacementWordsDontMoveEntries() throws {
        let current = try existingRoute()
        for words in ["Embed the audio player at the top", "keep the audio at the bottom of the note", "put the player at the top and keep the audio"] {
            let r = RouteDraftIntent.refine(
                description: words,
                delivery: RouteDraftDelivery(name: "X", placementKind: .prepend),
                processing: RouteDraftProcessing(),
                current: current
            )
            XCTAssertEqual(r.delivery.placementKind, RouteDraftDelivery(route: current).placementKind, words)
            XCTAssertEqual(r.delivery.headingTitle, RouteDraftDelivery(route: current).headingTitle, words)
        }
        let plain = try build(RouteDraftDelivery(name: "P"), RouteDraftProcessing()).route
        let kept = RouteDraftIntent.refine(
            description: "Embed the audio player at the top",
            delivery: RouteDraftDelivery(name: "P"), processing: RouteDraftProcessing(), current: plain
        )
        XCTAssertEqual(kept.delivery.placementKind, .append)
        // New Route: the same words leave entries appended.
        let fresh = refine("a log with the audio player at the top", RouteDraftDelivery(name: "A", placementKind: .prepend))
        XCTAssertEqual(fresh.delivery.placementKind, .append)
        // Mixed words still set placement.
        let both = refine("newest at the top, and embed the audio at the bottom", RouteDraftDelivery(name: "A"))
        XCTAssertEqual(both.delivery.placementKind, .prepend)
    }
}
