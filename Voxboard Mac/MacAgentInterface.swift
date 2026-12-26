import AppKit
import AVFoundation
import OSLog
import Darwin
import Foundation
import VoxboardShared

/// Agent request tracing. DEBUG builds also echo to stderr (NSLog).
nonisolated enum MacAgentLog {
    private static let logger = Logger(subsystem: "bontecou.Voxboard", category: "agent")
    static func debug(_ message: String) {
        logger.debug("\(message, privacy: .public)")
        #if DEBUG
        NSLog("[agent] %@", message)
        #endif
    }
}

// MARK: - Access

/// The single switch that lets AI agents and the `vox` command reach Vox.md.
/// Off by default: starting a recording is privacy sensitive, so the person
/// opts in from Settings → General → Agent access.
nonisolated enum MacAgentAccess {
    static let enabledKey = "agentAccessEnabledV1"

    static var isEnabled: Bool {
        AppConstants.sharedDefaults?.bool(forKey: enabledKey) ?? false
    }

    static let disabledMessage = "Agent access is off. Turn it on in Vox.md → Settings → General → Agent access."

    /// Path of the executable that serves the CLI and MCP server.
    static var executablePath: String {
        Bundle.main.executableURL?.path ?? "/Applications/Vox.md.app/Contents/MacOS/Vox.md"
    }

    /// The command that registers Vox.md as an MCP server in Claude Code.
    static var claudeCodeCommand: String {
        "claude mcp add vox --scope user -- \"\(executablePath)\" mcp"
    }
}

nonisolated enum MacAgentError: LocalizedError {
    case accessDisabled
    case appUnavailable(String)
    case invalidRequest(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .accessDisabled: MacAgentAccess.disabledMessage
        case .appUnavailable(let detail): "Vox.md is not reachable: \(detail)"
        case .invalidRequest(let detail): detail
        case .failed(let detail): detail
        }
    }
}

// MARK: - Socket transport

/// One newline-terminated JSON request per connection, answered by one
/// newline-terminated JSON response. The socket lives in the App Group
/// container, so only processes signed into that group (the app's own
/// binary run as `vox`) can open it.
nonisolated enum MacAgentSocket {
    static var path: String? {
        AppConstants.sharedContainerURL?.appendingPathComponent("agent.sock").path
    }

    static func address(for path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return address
    }

    static func readLine(from fd: Int32, limit: Int = 4 * 1024 * 1024) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while data.count < limit {
            let count = read(fd, &buffer, buffer.count)
            if count <= 0 { break }
            if let newline = buffer[0..<count].firstIndex(of: 0x0A) {
                data.append(contentsOf: buffer[0..<newline])
                return data
            }
            data.append(contentsOf: buffer[0..<count])
        }
        return data.isEmpty ? nil : data
    }

    static func writeAll(_ data: Data, to fd: Int32) -> Bool {
        var payload = data
        payload.append(0x0A)
        return payload.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let written = write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if written <= 0 { return false }
                offset += written
            }
            return true
        }
    }
}

nonisolated final class MacAgentSocketServer: @unchecked Sendable {
    typealias Handler = @Sendable (Data) async -> Data

    private let handler: Handler
    private var listenFD: Int32 = -1
    private let acceptQueue = DispatchQueue(label: "VoxAgent.accept", qos: .utility)

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func start() throws {
        guard listenFD < 0 else { return }
        guard let path = MacAgentSocket.path, var address = MacAgentSocket.address(for: path) else {
            throw MacAgentError.failed("The agent socket path is unavailable.")
        }
        // A previous instance leaves its socket file behind; remove it so
        // bind() can reuse the path. Only one Vox.md instance runs at a time.
        if unlink(path) != 0, errno != ENOENT {
            throw MacAgentError.failed("Could not replace the old agent socket (errno \(errno)). Is the App Group container writable?")
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MacAgentError.failed("socket() failed: \(errno)") }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            close(fd)
            throw MacAgentError.failed("bind() failed: \(errno)")
        }
        chmod(path, 0o600)
        guard listen(fd, 8) == 0 else {
            close(fd)
            throw MacAgentError.failed("listen() failed: \(errno)")
        }
        listenFD = fd
        acceptQueue.async { [self] in acceptLoop(fd) }
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return
            }
            var noSigPipe: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            let handler = handler
            DispatchQueue.global(qos: .userInitiated).async {
                guard let request = MacAgentSocket.readLine(from: client) else {
                    close(client)
                    return
                }
                Task {
                    let response = await handler(request)
                    _ = MacAgentSocket.writeAll(response, to: client)
                    close(client)
                }
            }
        }
    }
}

nonisolated enum MacAgentSocketClient {
    /// Sends one request to the running app, launching Vox.md in the
    /// background first when it is not running.
    static func send(_ request: [String: Any], timeout: TimeInterval = 60) throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: request)
        var launched = false
        let deadline = Date().addingTimeInterval(20)
        while true {
            do {
                return try exchange(body, timeout: timeout)
            } catch let error as ConnectFailure {
                if !launched {
                    launchApp()
                    launched = true
                }
                guard Date() < deadline else {
                    throw MacAgentError.appUnavailable("could not connect (\(error.code)). Open Vox.md and try again.")
                }
                usleep(250_000)
            }
        }
    }

    private struct ConnectFailure: Error { let code: Int32 }

    private static func exchange(_ body: Data, timeout: TimeInterval) throws -> [String: Any] {
        guard let path = MacAgentSocket.path, var address = MacAgentSocket.address(for: path) else {
            throw MacAgentError.appUnavailable("the App Group container is unavailable.")
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MacAgentError.appUnavailable("socket() failed: \(errno)") }
        defer { close(fd) }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { throw ConnectFailure(code: errno) }
        guard MacAgentSocket.writeAll(body, to: fd) else {
            throw MacAgentError.appUnavailable("the request could not be sent.")
        }
        guard let line = MacAgentSocket.readLine(from: fd),
              let object = try JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            throw MacAgentError.appUnavailable("Vox.md did not answer in time.")
        }
        return object
    }

    private static func launchApp() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
    }
}

// MARK: - In-app controller

/// Runs agent commands inside the app process. Shared by the socket server
/// (`vox` CLI / MCP) and the App Intents, so both behave the same.
@MainActor
final class MacAgentController {
    static let shared = MacAgentController()

    enum Source: String, CaseIterable {
        case microphone, meeting
    }

    private weak var recorder: MacRecorder?
    private var modelManager: ModelManager?
    private weak var usageTracker: UsageTracker?
    private weak var quickCaptureViewModel: QuickCaptureViewModel?
    private weak var windowCoordinator: MacWindowCoordinator?
    private weak var transcriptStore: TranscriptStore?
    private var server: MacAgentSocketServer?

    func configure(
        recorder: MacRecorder,
        modelManager: ModelManager,
        usageTracker: UsageTracker,
        quickCaptureViewModel: QuickCaptureViewModel,
        windowCoordinator: MacWindowCoordinator,
        transcriptStore: TranscriptStore
    ) {
        self.recorder = recorder
        self.modelManager = modelManager
        self.usageTracker = usageTracker
        self.quickCaptureViewModel = quickCaptureViewModel
        self.windowCoordinator = windowCoordinator
        self.transcriptStore = transcriptStore
        guard server == nil else { return }
        let server = MacAgentSocketServer { data in
            await MacAgentController.shared.respond(to: data)
        }
        do {
            try server.start()
            self.server = server
        } catch {
            NSLog("Vox.md agent socket unavailable: \(error.localizedDescription)")
        }
    }

    // MARK: Socket entry

    private func respond(to data: Data) async -> Data {
        var response: [String: Any]
        do {
            guard MacAgentAccess.isEnabled else { throw MacAgentError.accessDisabled }
            guard let request = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let op = request["op"] as? String else {
                throw MacAgentError.invalidRequest("Malformed request.")
            }
            MacAgentLog.debug("agent op \(op) begin")
            response = ["ok": true, "result": try await perform(op, request)]
            MacAgentLog.debug("agent op \(op) end")
        } catch {
            response = ["ok": false, "error": error.localizedDescription]
        }
        return (try? JSONSerialization.data(withJSONObject: response, options: [.sortedKeys]))
            ?? Data(#"{"ok":false,"error":"Encoding failed."}"#.utf8)
    }

    private func perform(_ op: String, _ request: [String: Any]) async throws -> Any {
        switch op {
        case "status":
            return status()
        case "start_recording":
            let rawSource = (request["source"] as? String)?.lowercased() ?? Source.microphone.rawValue
            guard let source = Source(rawValue: rawSource) else {
                throw MacAgentError.invalidRequest("source must be “microphone” or “meeting”.")
            }
            return try await startRecording(
                source: source,
                app: request["app"] as? String,
                route: request["route"] as? String
            )
        case "stop_recording":
            return try await stopRecording()
        case "list_routes":
            return routes()
        case "list_meeting_apps":
            return meetingApps()
        case "open_capture":
            guard let text = request["text"] as? String, !text.isEmpty else {
                throw MacAgentError.invalidRequest("text is required.")
            }
            return try await openCapture(text: text, route: request["route"] as? String)
        case "create_route":
            guard let description = request["description"] as? String,
                  !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw MacAgentError.invalidRequest("description is required.")
            }
            return try await createRoute(description: description)
        default:
            throw MacAgentError.invalidRequest("Unknown operation “\(op)”.")
        }
    }

    // MARK: Commands

    func status() -> [String: Any] {
        var result: [String: Any] = [
            "app_running": true,
            "agent_access": MacAgentAccess.isEnabled,
        ]
        guard let recorder else { return result }
        result["recording"] = recorder.isRecording
        result["paused"] = recorder.isRecordingPaused
        result["source"] = recorder.isRecording
            ? (recorder.isMeetingRecording ? Source.meeting.rawValue : Source.microphone.rawValue)
            : NSNull()
        result["duration_seconds"] = Int(recorder.recordingDuration.rounded())
        result["transcribing"] = !recorder.isRecording && recorder.isProcessingRecording
        result["exporting"] = recorder.isExporting
        result["meeting_app"] = recorder.isMeetingRecording
            ? (recorder.meetingCapture.selectedApplicationName ?? NSNull())
            : NSNull()
        result["last_error"] = recorder.lastError ?? NSNull()
        result["unlocked"] = usageTracker?.hasUnlocked ?? false
        let selectedID = CapturePresetStore.selectedFlowId()
        if let route = CapturePresetStore.loadFlows().first(where: { $0.id == selectedID }) {
            result["route"] = ["id": route.id, "name": route.name]
        }
        if let latest = transcriptStore?.transcripts.max(by: { $0.date < $1.date }) {
            result["latest_transcript"] = MacAgentTranscripts.summary(latest)
        }
        return result
    }

    func startRecording(source: Source, app: String?, route: String?) async throws -> [String: Any] {
        guard let recorder, let modelManager, let usageTracker, let quickCaptureViewModel else {
            throw MacAgentError.failed("Vox.md is still starting. Try again in a moment.")
        }
        guard !recorder.isRecording else {
            throw MacAgentError.failed("Vox.md is already recording. Stop it first.")
        }
        guard !usageTracker.isAtLimit else {
            throw MacAgentError.failed("Recording needs Vox.md Unlimited. Open Vox.md → Settings → Access.")
        }
        let flow = try resolveRoute(route)
        await quickCaptureViewModel.load()
        guard let operation = quickCaptureViewModel.beginCaptureRouteOperation() else {
            throw MacAgentError.failed("The Capture window is busy. Finish or clear the current capture first.")
        }
        defer { quickCaptureViewModel.endCaptureRouteOperation(operation) }
        // Never wait on a permission dialog the agent cannot see: macOS keeps
        // it open until a person answers, and the app takes no other agent
        // requests meanwhile. Ask, return, and let the agent retry.
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        switch micStatus {
        case .authorized:
            break
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            throw MacAgentError.failed("Vox.md is asking for microphone access on the Mac. Click Allow there, then start again.")
        default:
            throw MacAgentError.failed("Microphone access is off. Allow Vox.md in System Settings → Privacy & Security → Microphone.")
        }
        recorder.lastError = nil

        switch source {
        case .microphone:
            recorder.startRecording(modelManager: modelManager, flowId: flow.id, completionMode: nil)
        case .meeting:
            let query = app?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let query, !query.isEmpty {
                await recorder.startMeetingRecording(
                    modelManager: modelManager,
                    flowId: flow.id,
                    completionMode: .runPreset(flow: flow),
                    applicationQuery: query
                )
            } else {
                // No app named: show the system picker and return; the
                // person chooses the meeting app.
                let flowID = flow.id
                Task { @MainActor in
                    await recorder.startMeetingRecording(
                        modelManager: modelManager,
                        flowId: flowID,
                        completionMode: .runPreset(flow: flow)
                    )
                }
                var result = status()
                result["note"] = "The app picker is open on the Mac. The person must choose the meeting app. Pass app to skip the picker."
                return result
            }
        }

        guard recorder.isRecording else {
            throw MacAgentError.failed(recorder.lastError ?? "Recording did not start.")
        }
        return status()
    }

    func stopRecording() async throws -> [String: Any] {
        guard let recorder, let modelManager else {
            throw MacAgentError.failed("Vox.md is still starting. Try again in a moment.")
        }
        guard recorder.isRecording else {
            throw MacAgentError.failed("Vox.md is not recording.")
        }
        recorder.lastError = nil
        recorder.stopAndTranscribe(modelManager: modelManager, flowId: CapturePresetStore.selectedFlowId())
        // The handoff to the recording queue is asynchronous. Wait until the
        // job is visibly processing (or failed), so an agent polling
        // `transcribing` right after stop doesn't read a stale "false".
        for _ in 0..<30 where !recorder.isProcessingRecording && recorder.lastError == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        var result = status()
        result["note"] = "Stopped. Transcription runs in the background; poll status until transcribing is false, then read latest_transcript (or last_error)."
        return result
    }

    func routes() -> [[String: Any]] {
        let selectedID = CapturePresetStore.selectedFlowId()
        return CapturePresetStore.loadFlows()
            .filter(\.isEnabled)
            .map { ["id": $0.id, "name": $0.name, "selected": $0.id == selectedID] }
    }

    func meetingApps() -> [[String: Any]] {
        let ownID = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != ownID }
            .compactMap { app in
                guard let name = app.localizedName else { return nil }
                return ["name": name, "bundle_id": app.bundleIdentifier ?? NSNull()]
            }
            .sorted { ($0["name"] as? String ?? "") < ($1["name"] as? String ?? "") }
    }

    func openCapture(text: String, route: String?) async throws -> [String: Any] {
        guard let quickCaptureViewModel, let windowCoordinator else {
            throw MacAgentError.failed("Vox.md is still starting. Try again in a moment.")
        }
        var components = URLComponents()
        components.scheme = AppConstants.urlScheme
        components.host = "capture"
        var items = [URLQueryItem(name: "text", value: text)]
        if route != nil { items.append(URLQueryItem(name: "vox", value: try resolveRoute(route).id)) }
        components.queryItems = items
        guard let url = components.url else { throw MacAgentError.invalidRequest("The text could not be encoded.") }
        let action = try CaptureDeepLinkParser().parse(url)
        await quickCaptureViewModel.handleDeepLink(action)
        windowCoordinator.showMain(.navigate(.capture))
        return ["opened": true, "note": "The text is in the Capture composer on the Mac for the person to review and send."]
    }

    /// Sets a Route up from a description and opens the import window. The
    /// person confirms and picks the folder there; nothing is saved before.
    func createRoute(description: String) async throws -> [String: Any] {
        guard let quickCaptureViewModel else {
            throw MacAgentError.failed("Vox.md is still starting. Try again in a moment.")
        }
        let draft: RouteDraft
        do {
            draft = try await RouteGeneration.draft(description: description)
        } catch {
            throw MacAgentError.failed(error.localizedDescription)
        }
        let notes = draft.corrections + draft.notes
        MacRouteImportWindowController.shared.present(draft.route, notes: notes) { presetID in
            await quickCaptureViewModel.refreshLibrary()
            _ = quickCaptureViewModel.selectVox(presetID)
        }
        let policy = draft.route.route
        var summary: [String: Any] = [
            "name": policy.name,
            "audio_quality": (policy.recordingQuality ?? .speech).rawValue,
            "transcription": policy.transcriptionEnabled,
            "audio_kept": policy.audioSaveMode.rawValue,
            "processing": policy.captureProcessingEnabled ? policy.postProcessingMode.rawValue : "none",
        ]
        if let destination = draft.route.destination {
            switch destination.noteTarget {
            case .newNote(let template): summary["note"] = ["kind": "new_note", "path": template]
            case .rollingNote(let template, let period): summary["note"] = ["kind": "rolling_note", "path": template, "period": period.rawValue]
            case .existingNote(let path): summary["note"] = ["kind": "existing_note", "path": path]
            }
        }
        return [
            "status": "awaiting_review",
            "route": summary,
            "corrections": draft.corrections,
            "notes": draft.notes,
            "note": "The Route is open in Vox.md for the person to review and to pick its folder. Nothing is saved until they confirm.",
        ]
    }

    // MARK: Helpers

    private func resolveRoute(_ query: String?) throws -> CapturePreset {
        let flows = CapturePresetStore.loadFlows().filter(\.isEnabled)
        let wanted = query?.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = (wanted?.isEmpty == false) ? wanted! : CapturePresetStore.selectedFlowId()
        if let flow = flows.first(where: { $0.id == id })
            ?? flows.first(where: { $0.name.caseInsensitiveCompare(id) == .orderedSame }) {
            return flow
        }
        let names = flows.map(\.name).joined(separator: ", ")
        throw MacAgentError.invalidRequest("No enabled route matches “\(id)”. Routes: \(names).")
    }
}

// MARK: - Transcripts (read directly from the App Group; no app needed)

nonisolated enum MacAgentTranscripts {
    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func load() -> [Transcript] {
        TranscriptStore().transcripts.sorted { $0.date > $1.date }
    }

    static func summary(_ transcript: Transcript) -> [String: Any] {
        let body = transcript.cleanedText ?? transcript.text
        let preview = body.count > 240 ? String(body.prefix(240)) + "…" : body
        return [
            "id": transcript.id.uuidString,
            "date": iso.string(from: transcript.date),
            "title": transcript.title ?? NSNull(),
            "duration_seconds": Int(transcript.duration.rounded()),
            "language": transcript.language,
            "category": transcript.category ?? NSNull(),
            "tags": transcript.tags ?? [],
            "has_speakers": !(transcript.speakerTurns ?? []).isEmpty,
            "preview": preview,
        ]
    }

    static func detail(_ transcript: Transcript) -> [String: Any] {
        var result = summary(transcript)
        result.removeValue(forKey: "preview")
        result["text"] = transcript.text
        result["cleaned_text"] = transcript.cleanedText ?? NSNull()
        result["model"] = transcript.modelUsed
        result["speaker_turns"] = (transcript.speakerTurns ?? []).map { turn in
            [
                "speaker": turn.displayLabel ?? "Speaker \(turn.speaker + 1)",
                "start_seconds": (turn.startTime * 10).rounded() / 10,
                "end_seconds": (turn.endTime * 10).rounded() / 10,
                "text": turn.text,
            ] as [String: Any]
        }
        return result
    }

    static func list(limit: Int, since: Date?) -> [[String: Any]] {
        load()
            .filter { since == nil || $0.date >= since! }
            .prefix(max(1, limit))
            .map(summary)
    }

    static func search(_ query: String, limit: Int) -> [[String: Any]] {
        load()
            .filter { TranscriptSearch.matches($0, query: query) }
            .prefix(max(1, limit))
            .map(summary)
    }

    static func get(_ id: String) throws -> [String: Any] {
        guard let uuid = UUID(uuidString: id.trimmingCharacters(in: .whitespaces)) else {
            throw MacAgentError.invalidRequest("id must be a transcript UUID.")
        }
        guard let transcript = load().first(where: { $0.id == uuid }) else {
            throw MacAgentError.invalidRequest("No transcript with id \(id).")
        }
        return detail(transcript)
    }

    static func parseDate(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        if let date = iso.date(from: value) { return date }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        return day.date(from: value)
    }
}
