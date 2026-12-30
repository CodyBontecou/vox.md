#if os(macOS)
import AppIntents

@available(macOS 14.0, *)
struct VoxboardMacShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenQuickCaptureIntent(),
            phrases: [
                "Quick capture with \(.applicationName)",
                "Open capture in \(.applicationName)"
            ],
            shortTitle: "Quick Capture",
            systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: OpenCaptureVoiceIntent(),
            phrases: [
                "Record a capture with \(.applicationName)",
                "Record \(\.$vox) with \(.applicationName)"
            ],
            shortTitle: "Capture Voice",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: OpenCaptureScreenshotIntent(),
            phrases: [
                "Capture a screenshot with \(.applicationName)",
                "Add a screenshot in \(.applicationName)"
            ],
            shortTitle: "Capture Screenshot",
            systemImageName: "rectangle.inset.filled.and.person.filled"
        )
        AppShortcut(
            intent: CaptureTextIntent(),
            phrases: [
                "Capture text with \(.applicationName)",
                "Send text to \(.applicationName)"
            ],
            shortTitle: "Capture Text",
            systemImageName: "text.badge.plus"
        )
        AppShortcut(
            intent: CaptureURLIntent(),
            phrases: [
                "Capture a link with \(.applicationName)",
                "Save a link to \(.applicationName)"
            ],
            shortTitle: "Capture Link",
            systemImageName: "link.badge.plus"
        )
        AppShortcut(
            intent: CaptureFileIntent(),
            phrases: [
                "Capture a file with \(.applicationName)",
                "Save a file to \(.applicationName)"
            ],
            shortTitle: "Capture File",
            systemImageName: "doc.badge.plus"
        )
        AppShortcut(
            intent: StartVoxRecordingIntent(),
            phrases: ["Start recording in \(.applicationName)"],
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
        AppShortcut(
            intent: CreateRouteIntent(),
            phrases: [
                "Create a Route in \(.applicationName)",
                "Describe a Route in \(.applicationName)"
            ],
            shortTitle: "Create Route",
            systemImageName: "sparkles"
        )
    }
}
#endif
