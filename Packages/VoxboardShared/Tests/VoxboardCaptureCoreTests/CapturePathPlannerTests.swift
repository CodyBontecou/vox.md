import XCTest
@testable import VoxboardCaptureCore

final class CapturePathPlannerTests: XCTestCase {
    private let destinationID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private let requestID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
    private let date = Date(timeIntervalSince1970: 1_704_164_645) // 2024-01-02T03:04:05Z

    func test_newNote_generatesUniqueMarkdownPath() throws {
        let destination = makeDestination(target: .newNote(pathTemplate: "Inbox/{date}-{id8}.md"))
        let request = makeRequest()
        let existing = Set(["Inbox/2024-01-02-aaaaaaaa.md"])

        let path = try planner().relativePath(
            for: request,
            destination: destination,
            existingRelativePaths: existing
        )

        XCTAssertEqual(path, "Inbox/2024-01-02-aaaaaaaa-2.md")
    }

    func test_twoDigitYearTokenSupportsDayMonthYearFilenames() throws {
        let destination = makeDestination(
            target: .rollingNote(pathTemplate: "Daily/{day}-{month}-{YR}.md", period: .daily)
        )

        let path = try planner().relativePath(for: makeRequest(), destination: destination)

        XCTAssertEqual(path, "Daily/02-01-24.md")
    }

    func test_dottedDateTemplateStillRendersAndExecutableTargetsAreRefused() throws {
        let dotted = makeDestination(target: .newNote(pathTemplate: "Journal/{year}.{month}.{day}"))
        XCTAssertEqual(try planner().relativePath(for: makeRequest(), destination: dotted), "Journal/2024.01.02")

        for path in ["notes/data.json", "scripts/run.SH", ".obsidian/plugins/x/main.js"] {
            let destination = makeDestination(target: .existingNote(relativePath: path))
            XCTAssertThrowsError(try planner().relativePath(for: makeRequest(), destination: destination), path)
        }
        let org = makeDestination(target: .existingNote(relativePath: "notes/todo.org"))
        XCTAssertEqual(try planner().relativePath(for: makeRequest(), destination: org), "notes/todo.org")
    }

    func test_rollingDailyNote_isStableWithinDay() throws {
        let destination = makeDestination(target: .rollingNote(pathTemplate: "Daily/{date}.md", period: .daily))
        let morning = makeRequest(date: date)
        let evening = makeRequest(date: date.addingTimeInterval(60 * 60 * 18))

        XCTAssertEqual(
            try planner().relativePath(for: morning, destination: destination),
            try planner().relativePath(for: evening, destination: destination)
        )
        XCTAssertEqual(
            try planner().relativePath(for: morning, destination: destination),
            "Daily/2024-01-02.md"
        )
    }

    func test_rollingPeriodTokenUsesSelectedDailyWeeklyMonthlyQuarterlyAndYearlyBuckets() throws {
        let request = makeRequest()
        let expectations: [(CaptureRollingPeriod, String)] = [
            (.daily, "Rolling/2024-01-02.md"),
            (.weekly, "Rolling/2024-W01.md"),
            (.monthly, "Rolling/2024-01.md"),
            (.quarterly, "Rolling/2024-Q1.md"),
            (.yearly, "Rolling/2024.md"),
        ]

        for (period, expected) in expectations {
            let destination = makeDestination(
                target: .rollingNote(pathTemplate: "Rolling/{period}.md", period: period)
            )
            XCTAssertEqual(
                try planner().relativePath(for: request, destination: destination),
                expected
            )
        }
    }

    func test_rollingPeriodChangesAcrossEverySelectedBoundary() throws {
        let planner = planner()
        let calendar = planner.calendar
        let date = { (year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) in
            calendar.date(from: DateComponents(
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute,
                second: second
            ))!
        }
        let weeklyStart = try XCTUnwrap(
            calendar.dateInterval(of: .weekOfYear, for: date(2024, 1, 10, 12, 0, 0))?.start
        )
        let boundaries: [(CaptureRollingPeriod, Date, Date)] = [
            (.daily, date(2024, 1, 1, 23, 59, 59), date(2024, 1, 2, 0, 0, 0)),
            (.weekly, weeklyStart.addingTimeInterval(-1), weeklyStart),
            (.monthly, date(2024, 1, 31, 23, 59, 59), date(2024, 2, 1, 0, 0, 0)),
            (.quarterly, date(2024, 3, 31, 23, 59, 59), date(2024, 4, 1, 0, 0, 0)),
            (.yearly, date(2024, 12, 31, 23, 59, 59), date(2025, 1, 1, 0, 0, 0)),
        ]

        for (period, before, after) in boundaries {
            let destination = makeDestination(
                target: .rollingNote(pathTemplate: "Rolling/{period}.md", period: period)
            )
            let beforePath = try planner.relativePath(for: makeRequest(date: before), destination: destination)
            let afterPath = try planner.relativePath(for: makeRequest(date: after), destination: destination)
            XCTAssertNotEqual(beforePath, afterPath, "Expected \(period) period to change at its boundary")
        }
    }

    func test_hourMinuteAndSecondTokensRenderAsPathSafeComponents() throws {
        let destination = makeDestination(
            target: .newNote(pathTemplate: "Inbox/{hour}-{minute}-{second}-{date}.md")
        )

        let path = try planner().relativePath(for: makeRequest(), destination: destination)

        XCTAssertEqual(path, "Inbox/03-04-05-2024-01-02.md")
    }

    func test_rollingNote_respectsInjectedCalendarAndTimeZone() throws {
        let destination = makeDestination(
            target: .rollingNote(pathTemplate: "Journal/{year}/{month}/{date}.md", period: .daily)
        )
        var losAngeles = Calendar(identifier: .gregorian)
        losAngeles.locale = Locale(identifier: "en_US_POSIX")
        losAngeles.timeZone = TimeZone(identifier: "America/Los_Angeles")!

        let path = try CapturePathPlanner(calendar: losAngeles).relativePath(
            for: makeRequest(date: Date(timeIntervalSince1970: 1_704_074_645)), // 2024-01-01T02:04:05Z
            destination: destination
        )

        XCTAssertEqual(path, "Journal/2023/12/2023-12-31.md")
    }

    func test_dateTokensUseGregorianYearsWhateverTheDeviceCalendar() throws {
        let destination = makeDestination(
            target: .rollingNote(pathTemplate: "Journal/{date}/{week}/{YR}.md", period: .daily)
        )
        // 2026-11-07T12:00:00Z — Hijri 1448, Buddhist 2569, Japanese Reiwa 8.
        let request = makeRequest(date: Date(timeIntervalSince1970: 1_794_052_800))

        for identifier in [Calendar.Identifier.islamicUmmAlQura, .buddhist, .japanese, .persian, .hebrew] {
            var calendar = Calendar(identifier: identifier)
            calendar.locale = Locale(identifier: "en_US_POSIX")
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            calendar.firstWeekday = 2
            calendar.minimumDaysInFirstWeek = 4

            let path = try CapturePathPlanner(calendar: calendar).relativePath(for: request, destination: destination)

            XCTAssertEqual(path, "Journal/2026-11-07/2026-W45/26.md", "\(identifier)")
        }
    }

    func test_entryTemplateDateTokensUseGregorianYearsUnderHijriCalendar() {
        var calendar = Calendar(identifier: .islamicUmmAlQura)
        calendar.locale = Locale(identifier: "ar_SA")
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let rendered = CaptureEntryTemplateRenderer(calendar: calendar).render(
            "{date} {year}-{month}-{day}",
            for: makeRequest(date: Date(timeIntervalSince1970: 1_794_052_800))
        )

        XCTAssertEqual(rendered, "2026-11-07 2026-11-07")
    }

    func test_existingNote_usesResolvedFileReference() throws {
        let destination = makeDestination(target: .existingNote(relativePath: "Projects/Vox.md"))

        XCTAssertEqual(
            try planner().relativePath(for: makeRequest(), destination: destination),
            "Projects/Vox.md"
        )
    }

    func test_plannerRejectsAbsoluteAndTraversalTemplates() {
        for template in ["/private/{date}.md", "Daily/../Secrets.md", "~/Notes.md"] {
            let destination = makeDestination(target: .newNote(pathTemplate: template))

            XCTAssertThrowsError(try planner().relativePath(for: makeRequest(), destination: destination))
        }
    }

    // MARK: availableRelativePath (issue #116)

    func test_availablePath_isBaseNameWhenNoCaptureExistsToday() throws {
        let root = try vault(files: [])
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(try availablePath(in: root), "2024-01-02.md")
    }

    func test_availablePath_skipsExistingBaseAndSecondCapture() throws {
        let root = try vault(files: ["2024-01-02.md", "2024-01-02-2.md"])
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(try availablePath(in: root), "2024-01-02-3.md")
    }

    func test_availablePath_withNExistingCapturesNamesTheNextOne() throws {
        let files = ["2024-01-02.md"] + (2...6).map { "2024-01-02-\($0).md" }
        let root = try vault(files: files)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(try availablePath(in: root), "2024-01-02-7.md")
    }

    func test_availablePath_numberingGapReusesFreeBaseWithoutTouchingSuffixedFile() throws {
        let root = try vault(files: ["2024-01-02-2.md"])
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(try availablePath(in: root), "2024-01-02.md")
    }

    func test_availablePath_middleGapIsFilledBeforeHigherSuffix() throws {
        let root = try vault(files: ["2024-01-02.md", "2024-01-02-3.md"])
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(try availablePath(in: root), "2024-01-02-2.md")
    }

    func test_availablePath_resolvesToTheFileThisRequestAlreadySaved() throws {
        let root = try vault(files: ["2024-01-02.md"])
        defer { try? FileManager.default.removeItem(at: root) }
        try ("saved\n" + CaptureRequestMarker.text(for: requestID))
            .write(to: root.appendingPathComponent("2024-01-02-2.md"), atomically: true, encoding: .utf8)

        XCTAssertEqual(try availablePath(in: root), "2024-01-02-2.md")
    }

    func test_availablePath_captureCrossingMidnightKeepsItsStartDate() throws {
        // Started 23:59:30 on Jan 2; the 2nd's note exists. Resolving after
        // midnight still uses the capture's start date, so it neither
        // overwrites that note nor jumps to the 3rd's name.
        let root = try vault(files: ["2024-01-02.md"])
        defer { try? FileManager.default.removeItem(at: root) }
        let startedBeforeMidnight = Date(timeIntervalSince1970: 1_704_239_970) // 2024-01-02T23:59:30Z

        XCTAssertEqual(
            try availablePath(in: root, request: makeRequest(date: startedBeforeMidnight)),
            "2024-01-02-2.md"
        )
    }

    func test_availablePath_nonNewNoteTargetsIgnoreExistingFiles() throws {
        let root = try vault(files: ["Daily/2024-01-02.md"])
        defer { try? FileManager.default.removeItem(at: root) }
        let rolling = makeDestination(target: .rollingNote(pathTemplate: "Daily/{date}.md", period: .daily))

        XCTAssertEqual(
            try planner().availableRelativePath(for: makeRequest(), destination: rolling, rootURL: root),
            "Daily/2024-01-02.md"
        )
    }

    private func availablePath(in root: URL, request: CaptureRequest? = nil) throws -> String {
        try planner().availableRelativePath(
            for: request ?? makeRequest(),
            destination: makeDestination(target: .newNote(pathTemplate: "{date}.md")),
            rootURL: root
        )
    }

    private func vault(files: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CapturePathPlannerTests-\(UUID().uuidString)", isDirectory: true)
        for file in files {
            let url = root.appendingPathComponent(file)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try "existing \(file)".write(to: url, atomically: true, encoding: .utf8)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func planner() -> CapturePathPlanner {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return CapturePathPlanner(calendar: calendar)
    }

    private func makeRequest(date: Date? = nil) -> CaptureRequest {
        CaptureRequest(
            id: requestID,
            createdAt: date ?? self.date,
            source: .app,
            destinationID: destinationID,
            payloads: [.text("hello")]
        )
    }

    private func makeDestination(target: CaptureNoteTarget) -> CaptureDestination {
        CaptureDestination(
            id: destinationID,
            name: "Test",
            rootBookmark: Data([1, 2, 3]),
            rootName: "Vault",
            noteTarget: target
        )
    }
}

final class CapturePathPlannerTitleTokenTests: XCTestCase {
    private let destinationID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private let requestID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
    private let date = Date(timeIntervalSince1970: 1_704_164_645) // 2024-01-02T03:04:05Z

    func test_titleToken_usesFirstLineOfTypedText() throws {
        let path = try plan("Inbox/{title}", payloads: [.text("Book recs from Sam\nThe Overstory")])
        XCTAssertEqual(path, "Inbox/Book recs from Sam.md")
    }

    func test_titleToken_stripsMarkdownMarkersAndUnsafeCharacters() throws {
        XCTAssertEqual(try plan("Inbox/{title}", payloads: [.text("## Q3: plan/review?")]), "Inbox/Q3 plan review.md")
        XCTAssertEqual(try plan("Inbox/{title}", payloads: [.text("- [ ] Call <Ana> | \"today\"")]), "Inbox/Call Ana today.md")
        XCTAssertEqual(try plan("Inbox/{title}", payloads: [.text("../../etc")]), "Inbox/etc.md")
    }

    func test_titleToken_skipsBlankLinesAndUsesLinkTitle() throws {
        XCTAssertEqual(try plan("Inbox/{title}", payloads: [.text("\n   \n#\nSecond line")]), "Inbox/Second line.md")
        XCTAssertEqual(
            try plan("Inbox/{title}", payloads: [.url(URL(string: "https://example.com/a")!, title: "Example Article")]),
            "Inbox/Example Article.md"
        )
    }

    func test_titleToken_skipsCodeFenceDelimiters() throws {
        XCTAssertEqual(try plan("Inbox/{title}", payloads: [.text("```swift\nlet answer = 42\n```")]), "Inbox/let answer = 42.md")
        XCTAssertEqual(try plan("Inbox/{title}", payloads: [.text("~~~\n~~~\nAfter the block")]), "Inbox/After the block.md")
    }

    func test_titleToken_fallsBackToTimestampWithoutText() throws {
        XCTAssertEqual(try plan("Inbox/{title}", payloads: []), "Inbox/2024-01-02-030405.md")
        XCTAssertEqual(try plan("Inbox/{title}", payloads: [.text("  /// ")]), "Inbox/2024-01-02-030405.md")
    }

    func test_titleToken_capsLengthAndKeepsMarkdownExtension() throws {
        let long = String(repeating: "word ", count: 40)
        let path = try plan("Inbox/{title}", payloads: [.text(long)])
        let title = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        XCTAssertLessThanOrEqual(title.count, CapturePathPlanner.maximumTitleLength)
        XCTAssertTrue(path.hasSuffix(".md"))
        XCTAssertEqual(try plan("Inbox/{title}", payloads: [.text("Release 2.5")]), "Inbox/Release 2.5.md")
    }

    func test_titleToken_doesNotRenderTokensInsideCaptureText() throws {
        XCTAssertEqual(try plan("Inbox/{title}", payloads: [.text("Notes {date}")]), "Inbox/Notes {date}.md")
    }

    func test_titleToken_newNoteStaysUnique() throws {
        let destination = makeDestination(target: .newNote(pathTemplate: "Inbox/{title}"))
        let request = makeRequest(payloads: [.text("Idea")])
        let path = try planner().relativePath(
            for: request,
            destination: destination,
            existingRelativePaths: ["Inbox/Idea.md"]
        )
        XCTAssertEqual(path, "Inbox/Idea-2.md")
    }

    private func plan(_ template: String, payloads: [CapturePayload]) throws -> String {
        try planner().relativePath(
            for: makeRequest(payloads: payloads),
            destination: makeDestination(target: .newNote(pathTemplate: template))
        )
    }

    private func planner() -> CapturePathPlanner {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return CapturePathPlanner(calendar: calendar)
    }

    private func makeRequest(payloads: [CapturePayload]) -> CaptureRequest {
        CaptureRequest(id: requestID, createdAt: date, source: .app, destinationID: destinationID, payloads: payloads)
    }

    private func makeDestination(target: CaptureNoteTarget) -> CaptureDestination {
        CaptureDestination(id: destinationID, name: "Test", rootBookmark: Data([1, 2, 3]), rootName: "Vault", noteTarget: target)
    }
}
