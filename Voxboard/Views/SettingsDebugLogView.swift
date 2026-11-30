import SwiftUI
import VoxboardShared

// MARK: - Debug Log Entry

/// One line of `KeyboardDebugLog`, split into the parts the viewer shows
/// separately: `[HH:mm:ss.SSS] [used: N MB | avail: M MB] [function] message`.
/// Messages usually lead with a `[Component]` tag, which becomes a chip.
struct DebugLogEntry: Identifiable, Equatable {
    let id: Int
    var time: String?
    var usedMB: Int?
    var availableMB: Int?
    var function: String?
    var tag: String?
    var message: String

    /// `transcribe(audioURL:modelId:…)` → `transcribe(…)`; keeps `()` and bare names.
    var shortFunction: String? {
        guard let function, !function.isEmpty else { return nil }
        guard let open = function.firstIndex(of: "(") else { return function }
        let arguments = function[function.index(after: open)...].dropLast()
        return arguments.isEmpty ? function : String(function[..<open]) + "(…)"
    }

    private static let linePattern = try! NSRegularExpression(
        pattern: #"^\[(\d{2}:\d{2}:\d{2}\.\d{3})\] \[used: (-?\d+) MB \| avail: (-?\d+) MB\] \[([^\]]*)\] ?(.*)$"#
    )
    private static let tagPattern = try! NSRegularExpression(pattern: #"^\[([^\]\s]+)\] ?(.*)$"#, options: .dotMatchesLineSeparators)

    /// Parses the raw log text. Lines that do not start a new entry (multi-line
    /// messages) are appended to the previous entry; text before the first
    /// entry becomes a plain message.
    static func parse(_ text: String) -> [DebugLogEntry] {
        var entries: [DebugLogEntry] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(rawLine)
            let range = NSRange(line.startIndex..., in: line)
            if let match = linePattern.firstMatch(in: line, range: range) {
                func group(_ index: Int) -> String {
                    Range(match.range(at: index), in: line).map { String(line[$0]) } ?? ""
                }
                let (tag, message) = splitTag(group(5))
                entries.append(DebugLogEntry(
                    id: entries.count,
                    time: group(1),
                    usedMB: Int(group(2)),
                    availableMB: Int(group(3)),
                    function: group(4),
                    tag: tag,
                    message: message
                ))
            } else if !entries.isEmpty {
                entries[entries.count - 1].message += "\n" + line
            } else {
                entries.append(DebugLogEntry(id: 0, message: line))
            }
        }
        return entries
    }

    private static func splitTag(_ message: String) -> (String?, String) {
        let range = NSRange(message.startIndex..., in: message)
        guard let match = tagPattern.firstMatch(in: message, range: range),
              let tag = Range(match.range(at: 1), in: message),
              let rest = Range(match.range(at: 2), in: message) else {
            return (nil, message)
        }
        return (String(message[tag]), String(message[rest]))
    }
}

// MARK: - Debug Log Viewer

/// Settings ▸ Debug ▸ View Debug Log. A readable, phone-sized view of the
/// keyboard/recorder log: one card per entry (time, memory, component chip,
/// message, calling function) and a labelled icon bar for the actions. Copy and
/// Share hand over the raw log text unchanged.
struct SettingsDebugLogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var rawText = ""
    @State private var entries: [DebugLogEntry] = []
    @State private var didCopy = false
    @State private var confirmClear = false

    /// `KeyboardDebugLog.read()` returns these instead of an empty string.
    private static let placeholders: Set<String> = ["(empty)", "(no log file)"]

    private var hasLog: Bool { !entries.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            header
            actionBar
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            Rectangle()
                .fill(Geist.border)
                .frame(height: 1)
            if hasLog {
                logList
            } else {
                emptyState
            }
        }
        .background(Geist.Palette.background100.ignoresSafeArea())
        .confirmationDialog("Clear Log", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear Log", role: .destructive) {
                KeyboardDebugLog.shared.clear()
                rawText = ""
                entries = []
            }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear(perform: reload)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("Debug Log")
                .font(Geist.heading(.title2))
                .foregroundStyle(Geist.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(SignalCircleButtonStyle(diameter: 36))
                .accessibilityLabel(Text("Done"))
                .accessibilityIdentifier("debugLog.done")
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            Button(action: reload) {
                DebugLogActionLabel(title: "Refresh", systemImage: "arrow.clockwise")
            }
            .accessibilityIdentifier("debugLog.refresh")

            Button(action: copy) {
                DebugLogActionLabel(
                    title: "Copy",
                    systemImage: didCopy ? "checkmark" : "doc.on.doc",
                    tint: didCopy ? Geist.success : Geist.text
                )
            }
            .disabled(!hasLog)
            .accessibilityIdentifier("debugLog.copy")

            ShareLink(item: rawText) {
                DebugLogActionLabel(title: "Share", systemImage: "square.and.arrow.up")
            }
            .disabled(!hasLog)
            .accessibilityIdentifier("debugLog.share")

            Button { confirmClear = true } label: {
                DebugLogActionLabel(title: "Clear", systemImage: "trash", tint: Geist.error)
            }
            .disabled(!hasLog)
            .accessibilityIdentifier("debugLog.clear")
        }
        .buttonStyle(DebugLogActionButtonStyle())
    }

    // MARK: Content

    private var logList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(entries) { entry in
                    DebugLogEntryRow(entry: entry)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
        // Newest entries are at the end of the file; open on them.
        .defaultScrollAnchor(.bottom)
        .accessibilityIdentifier("debugLog.list")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 32, weight: .regular))
                .foregroundStyle(Geist.faint)
            Text(rawText.isEmpty ? String(localized: "(empty)") : rawText)
                .font(Geist.mono(.footnote))
                .foregroundStyle(Geist.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("debugLog.empty")
    }

    // MARK: Actions

    private func reload() {
        let text = KeyboardDebugLog.shared.read()
        let isPlaceholder = Self.placeholders.contains(text.trimmingCharacters(in: .whitespacesAndNewlines))
        rawText = isPlaceholder ? "" : text
        entries = isPlaceholder ? [] : DebugLogEntry.parse(text)
    }

    private func copy() {
        UIPasteboard.general.string = rawText
        didCopy = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            didCopy = false
        }
    }
}

// MARK: - Entry row

private struct DebugLogEntryRow: View {
    let entry: DebugLogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if entry.time != nil || entry.tag != nil {
                metadata
            }
            Text(verbatim: entry.message)
                .font(Geist.body(.callout))
                .foregroundStyle(Geist.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            if entry.shortFunction != nil || entry.usedMB != nil {
                footer
            }
        }
        .padding(12)
        .background(Geist.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Geist.border, lineWidth: 1)
        )
    }

    private var metadata: some View {
        HStack(spacing: 8) {
            if let time = entry.time {
                Text(verbatim: time)
                    .font(Geist.mono(.caption, medium: true))
                    .foregroundStyle(Geist.muted)
                    .fixedSize()
            }
            if let tag = entry.tag {
                Text(verbatim: tag)
                    .font(Geist.mono(.caption2, medium: true))
                    .foregroundStyle(Geist.accentText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Geist.accentSoft, in: Capsule())
            }
            Spacer(minLength: 0)
        }
    }

    /// Calling function (shortened; full name for VoiceOver) and process memory.
    private var footer: some View {
        HStack(spacing: 8) {
            if let function = entry.shortFunction {
                Label {
                    Text(verbatim: function)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .accessibilityHidden(true)
                }
                .labelStyle(DebugLogCompactLabelStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: entry.function ?? function))
            }
            Spacer(minLength: 0)
            if let used = entry.usedMB {
                Label {
                    Text(verbatim: memoryText(used: used, available: entry.availableMB))
                } icon: {
                    Image(systemName: "memorychip")
                        .accessibilityHidden(true)
                }
                .labelStyle(DebugLogCompactLabelStyle())
                .lineLimit(1)
                .fixedSize()
            }
        }
        .font(Geist.mono(.caption2))
        .foregroundStyle(Geist.faint)
    }

    private func memoryText(used: Int, available: Int?) -> String {
        guard let available else { return "\(used) MB" }
        return "\(used) / \(available) MB"
    }
}

// MARK: - Styles

private struct DebugLogActionLabel: View {
    let title: LocalizedStringKey
    let systemImage: String
    var tint: Color = Geist.text

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .frame(height: 22)
                .contentTransition(.symbolEffect(.replace))
            Text(title)
                .font(Geist.label(.caption))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity)
    }
}

private struct DebugLogActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: Geist.ControlHeight.medium)
            .background(Geist.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Geist.border, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

private struct DebugLogCompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}
