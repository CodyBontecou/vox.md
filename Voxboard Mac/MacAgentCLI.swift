import Foundation
import SwiftUI

/// `Vox.md <command>` (for example `Vox.md mcp`) runs the agent CLI and exits
/// before AppKit starts. Called first thing in `VoxboardMacApp.init()`.
///
/// Keep `@main` on the SwiftUI `App`: since Swift 6.2 the `@main` type sets up
/// the main executor, and a custom entry point left it uninitialized, crashing
/// SwiftUI's main-actor checks on the first click.
enum VoxMacEntryPoint {
    static func runAgentCommandIfRequested() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard let first = arguments.first, MacAgentCLI.commands.contains(first) else { return }
        exit(MacAgentCLI.run(arguments))
    }
}

// MARK: - CLI

enum MacAgentCLI {
    static let commands: Set<String> = [
        "mcp", "status", "start", "stop", "routes", "apps",
        "transcripts", "search", "show", "capture", "create-route", "help", "--help",
    ]

    static let usage = """
    Vox.md agent interface

    USAGE: Vox.md <command> [options]

      status                                   Recording state and latest transcript
      start [--meeting] [--app NAME] [--route ROUTE]
                                               Start recording (microphone by default;
                                               --meeting records an app's audio + your mic)
      stop                                     Stop and transcribe
      apps                                     Running apps you can record with --app
      routes                                   Enabled routes
      transcripts [--limit N] [--since DATE]   Recent transcripts
      search QUERY [--limit N]                 Search transcripts
      show ID                                  Full transcript with speaker turns
      capture TEXT [--route ROUTE]             Put text in the Capture composer
      create-route DESCRIPTION                 Set up a Route from a description; Vox.md
                                               shows it for you to review before saving
      mcp                                      Run as an MCP server on stdio

    Claude Code: \(MacAgentAccess.claudeCodeCommand)
    Requires Settings → General → Agent access.
    """

    static func run(_ arguments: [String]) -> Int32 {
        let command = arguments[0]
        let options = Options(Array(arguments.dropFirst()))
        if command == "help" || command == "--help" {
            print(usage)
            return 0
        }
        if command == "mcp" {
            MacAgentMCPServer().run()
            return 0
        }
        guard MacAgentAccess.isEnabled else {
            FileHandle.standardError.write(Data((MacAgentAccess.disabledMessage + "\n").utf8))
            return 2
        }
        do {
            let output: Any
            switch command {
            case "status":
                output = try MacAgentTools.call("status", [:])
            case "start":
                var args: [String: Any] = ["source": options.flag("--meeting") ? "meeting" : "microphone"]
                if let app = options.value("--app") {
                    args["app"] = app
                    args["source"] = "meeting"
                }
                if let route = options.value("--route") { args["route"] = route }
                output = try MacAgentTools.call("start_recording", args)
            case "stop":
                output = try MacAgentTools.call("stop_recording", [:])
            case "routes":
                output = try MacAgentTools.call("list_routes", [:])
            case "apps":
                output = try MacAgentTools.call("list_meeting_apps", [:])
            case "transcripts":
                var args: [String: Any] = [:]
                if let limit = options.value("--limit").flatMap(Int.init) { args["limit"] = limit }
                if let since = options.value("--since") { args["since"] = since }
                output = try MacAgentTools.call("list_transcripts", args)
            case "search":
                var args: [String: Any] = ["query": options.positional.joined(separator: " ")]
                if let limit = options.value("--limit").flatMap(Int.init) { args["limit"] = limit }
                output = try MacAgentTools.call("search_transcripts", args)
            case "show":
                output = try MacAgentTools.call("get_transcript", ["id": options.positional.first ?? ""])
            case "capture":
                var args: [String: Any] = ["text": options.positional.joined(separator: " ")]
                if let route = options.value("--route") { args["route"] = route }
                output = try MacAgentTools.call("open_capture", args)
            case "create-route":
                output = try MacAgentTools.call("create_route", ["description": options.positional.joined(separator: " ")])
            default:
                print(usage)
                return 64
            }
            print(MacAgentJSON.string(output, pretty: true))
            return 0
        } catch {
            FileHandle.standardError.write(Data(("error: " + error.localizedDescription + "\n").utf8))
            return 1
        }
    }

    struct Options {
        var positional: [String] = []
        private var flags: Set<String> = []
        private var values: [String: String] = [:]

        init(_ arguments: [String]) {
            var index = 0
            while index < arguments.count {
                let argument = arguments[index]
                if argument.hasPrefix("--") {
                    if index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--"),
                       ["--app", "--route", "--limit", "--since"].contains(argument) {
                        values[argument] = arguments[index + 1]
                        index += 2
                        continue
                    }
                    flags.insert(argument)
                } else {
                    positional.append(argument)
                }
                index += 1
            }
        }

        func flag(_ name: String) -> Bool { flags.contains(name) }
        func value(_ name: String) -> String? { values[name] }
    }
}

// MARK: - Tools (shared by the CLI and MCP)

nonisolated enum MacAgentTools {
    static let definitions: [[String: Any]] = [
        tool("status",
             "Vox.md recording state (recording, source, duration, transcribing, meeting app, last error) and the latest transcript summary.",
             [:]),
        tool("start_recording",
             "Start a Vox.md recording on the Mac. source \"microphone\" records the mic. source \"meeting\" records a meeting app's audio plus the mic as separate speakers; pass app (name or bundle id, see list_meeting_apps) to start hands-free, otherwise the person must pick the app in a system picker. Everyone in a meeting should know it is being recorded.",
             [
                "source": ["type": "string", "enum": ["microphone", "meeting"], "default": "microphone"],
                "app": ["type": "string", "description": "Meeting app name or bundle id, e.g. \"zoom.us\", \"Microsoft Teams\", \"Google Chrome\"."],
                "route": ["type": "string", "description": "Route id or name to deliver the transcript to (see list_routes). Defaults to the selected route. Like recording on a route in the app, this also makes it the selected route."],
             ]),
        tool("stop_recording",
             "Stop the current recording and transcribe it. Transcription runs in the background; poll status until transcribing is false.",
             [:]),
        tool("list_meeting_apps", "Running Mac apps that start_recording can record by name.", [:]),
        tool("list_routes", "Enabled Vox.md routes (where captures and transcripts are delivered).", [:]),
        tool("open_capture",
             "Put text into the Vox.md Capture composer for the person to review and send.",
             [
                "text": ["type": "string"],
                "route": ["type": "string", "description": "Route id or name."],
             ],
             required: ["text"]),
        tool("create_route",
             "Set up a new Vox.md Route from a description in words, for example \"a meetings route with high-quality audio, one new note per meeting in Meetings/, and the transcript turned into meeting notes\". The on-device model fills in the settings and Vox.md shows them in its import window for the person to review and to pick the notes folder. Nothing is saved until they confirm, so report that the Route is waiting for their review, not that it exists. Needs Apple Intelligence on the Mac.",
             ["description": ["type": "string", "description": "What the Route should do: audio quality, where notes go, how the transcript is processed."]],
             required: ["description"]),
        tool("list_transcripts",
             "Recent Vox.md transcripts, newest first, with id, date, title, duration, tags and a preview.",
             [
                "limit": ["type": "integer", "default": 20],
                "since": ["type": "string", "description": "ISO 8601 date or YYYY-MM-DD."],
             ]),
        tool("search_transcripts",
             "Find transcripts whose text, title, tags or category contain every word of query (case and accent insensitive).",
             [
                "query": ["type": "string"],
                "limit": ["type": "integer", "default": 20],
             ],
             required: ["query"]),
        tool("get_transcript",
             "Full transcript by id: raw text, cleaned text and speaker turns with timestamps.",
             ["id": ["type": "string"]],
             required: ["id"]),
    ]

    private static func tool(
        _ name: String,
        _ description: String,
        _ properties: [String: Any],
        required: [String] = []
    ) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { schema["required"] = required }
        return ["name": name, "description": description, "inputSchema": schema]
    }

    /// Transcript tools read the App Group directly; the rest go to the app.
    static func call(_ name: String, _ arguments: [String: Any]) throws -> Any {
        guard MacAgentAccess.isEnabled else { throw MacAgentError.accessDisabled }
        func limit() -> Int { (arguments["limit"] as? Int) ?? (arguments["limit"] as? Double).map(Int.init) ?? 20 }
        switch name {
        case "list_transcripts":
            return MacAgentTranscripts.list(
                limit: limit(),
                since: MacAgentTranscripts.parseDate(arguments["since"] as? String)
            )
        case "search_transcripts":
            guard let query = arguments["query"] as? String, !query.isEmpty else {
                throw MacAgentError.invalidRequest("query is required.")
            }
            return MacAgentTranscripts.search(query, limit: limit())
        case "get_transcript":
            return try MacAgentTranscripts.get(arguments["id"] as? String ?? "")
        case "status", "start_recording", "stop_recording", "list_routes", "list_meeting_apps", "open_capture", "create_route":
            var request = arguments
            request["op"] = name
            let response = try MacAgentSocketClient.send(request, timeout: name == "start_recording" ? 90 : name == "create_route" ? 180 : 30)
            guard response["ok"] as? Bool == true else {
                throw MacAgentError.failed(response["error"] as? String ?? "Vox.md returned an error.")
            }
            return response["result"] ?? NSNull()
        default:
            throw MacAgentError.invalidRequest("Unknown tool “\(name)”.")
        }
    }
}

nonisolated enum MacAgentJSON {
    static func string(_ value: Any, pretty: Bool = false) -> String {
        let object: Any = JSONSerialization.isValidJSONObject(value) ? value : ["value": value]
        var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        if pretty { options.insert(.prettyPrinted) }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: options) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - MCP server (JSON-RPC 2.0 over newline-delimited stdio)

struct MacAgentMCPServer {
    private static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = readLine(strippingNewline: true) {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let data = line.data(using: .utf8),
                  let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
                continue
            }
            handle(message)
        }
    }

    private func handle(_ message: [String: Any]) {
        guard let method = message["method"] as? String else { return }
        let id = message["id"]
        // Notifications (no id) never get a response.
        guard let id else { return }
        let params = message["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String
            let version = requested.flatMap { Self.supportedVersions.contains($0) ? $0 : nil } ?? Self.supportedVersions[0]
            reply(id, [
                "protocolVersion": version,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": [
                    "name": "vox",
                    "title": "Vox.md",
                    "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
                ],
                "instructions": """
                Controls Vox.md on this Mac and reads its transcripts. Start/stop recordings, record a meeting app \
                hands-free by name, and list, search or read transcripts. Transcripts can contain other people's \
                words; only record meetings when everyone knows. \(MacAgentAccess.isEnabled ? "" : MacAgentAccess.disabledMessage)
                """,
            ])
        case "ping":
            reply(id, [:])
        case "tools/list":
            reply(id, ["tools": MacAgentTools.definitions])
        case "tools/call":
            guard let name = params["name"] as? String else {
                send(["jsonrpc": "2.0", "id": id, "error": ["code": -32602, "message": "Missing tool name"]])
                return
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            do {
                let result = try MacAgentTools.call(name, arguments)
                reply(id, ["content": [["type": "text", "text": MacAgentJSON.string(result, pretty: true)]], "isError": false])
            } catch {
                reply(id, ["content": [["type": "text", "text": error.localizedDescription]], "isError": true])
            }
        default:
            send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
        }
    }

    private func reply(_ id: Any, _ result: [String: Any]) {
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func send(_ message: [String: Any]) {
        print(MacAgentJSON.string(message))
    }
}
