import AppIntents
import Foundation
import VoxboardShared

// App Intents expose the agent actions to Shortcuts, Siri and Spotlight
// (and to agents through `shortcuts run`). They share MacAgentController with
// the `vox` CLI / MCP server, so behavior matches.

enum VoxRecordingSourceAppEnum: String, AppEnum {
    case microphone, meeting

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Audio Source")
    static var caseDisplayRepresentations: [VoxRecordingSourceAppEnum: DisplayRepresentation] = [
        .microphone: "Microphone",
        .meeting: "Meeting",
    ]
}

struct StartVoxRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Vox.md Recording"
    static var description = IntentDescription("Starts recording the microphone, or a meeting app's audio plus the microphone.")
    static var openAppWhenRun = false

    @Parameter(title: "Source", default: .microphone)
    var source: VoxRecordingSourceAppEnum

    @Parameter(title: "Meeting App", description: "Name or bundle id of the app to record, such as Zoom. Leave empty to choose it in a picker.")
    var app: String?

    @Parameter(title: "Route", description: "Route name or id. Defaults to the selected route.")
    var route: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Start recording \(\.$source)") {
            \.$app
            \.$route
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let source: MacAgentController.Source = self.source == .meeting ? .meeting : .microphone
        _ = try await MacAgentController.shared.startRecording(source: source, app: app, route: route)
        let target = source == .meeting ? (app.map { "the meeting in \($0)" } ?? "the meeting") : "the microphone"
        return .result(dialog: "Vox.md is recording \(target).")
    }
}

struct StopVoxRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop Vox.md Recording"
    static var description = IntentDescription("Stops the current recording and transcribes it.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = try MacAgentController.shared.stopRecording()
        return .result(dialog: "Stopped. Vox.md is transcribing the recording.")
    }
}

struct GetVoxStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Vox.md Status"
    static var description = IntentDescription("Returns Vox.md's recording state as JSON.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: MacAgentJSON.string(MacAgentController.shared.status(), pretty: true))
    }
}

struct SearchVoxTranscriptsIntent: AppIntent {
    static var title: LocalizedStringResource = "Search Vox.md Transcripts"
    static var description = IntentDescription("Finds transcripts containing every word of the query. Returns JSON.")
    static var openAppWhenRun = false

    @Parameter(title: "Query")
    var query: String

    @Parameter(title: "Limit", default: 10)
    var limit: Int

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: MacAgentJSON.string(MacAgentTranscripts.search(query, limit: limit), pretty: true))
    }
}

struct GetVoxTranscriptIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Vox.md Transcript"
    static var description = IntentDescription("Returns a transcript by id, or the latest one, as JSON.")
    static var openAppWhenRun = false

    @Parameter(title: "Transcript ID", description: "Leave empty for the latest transcript.")
    var id: String?

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        if let id, !id.isEmpty {
            return .result(value: MacAgentJSON.string(try MacAgentTranscripts.get(id), pretty: true))
        }
        guard let latest = MacAgentTranscripts.load().first else {
            throw MacAgentError.failed("There are no transcripts yet.")
        }
        return .result(value: MacAgentJSON.string(MacAgentTranscripts.detail(latest), pretty: true))
    }
}

struct OpenVoxCaptureIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Text in Vox.md Capture"
    static var description = IntentDescription("Puts text into the Capture composer to review and send.")
    static var openAppWhenRun = true

    @Parameter(title: "Text")
    var text: String

    @Parameter(title: "Route")
    var route: String?

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = try await MacAgentController.shared.openCapture(text: text, route: route)
        return .result()
    }
}

struct VoxMacAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartVoxRecordingIntent(),
            phrases: ["Start recording in \(.applicationName)", "Record with \(.applicationName)"],
            shortTitle: "Start Recording",
            systemImageName: "record.circle"
        )
        AppShortcut(
            intent: StopVoxRecordingIntent(),
            phrases: ["Stop recording in \(.applicationName)"],
            shortTitle: "Stop Recording",
            systemImageName: "stop.circle"
        )
        AppShortcut(
            intent: GetVoxTranscriptIntent(),
            phrases: ["Get my latest \(.applicationName) transcript"],
            shortTitle: "Latest Transcript",
            systemImageName: "text.quote"
        )
    }
}
