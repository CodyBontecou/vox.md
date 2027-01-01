import AppKit
import SwiftUI
import VoxboardShared

/// Confirms a shared Route link on the Mac (#355). Same steps as iOS
/// (`RouteImportSheet`): confirm → pick the folder → done. The import logic is
/// the shared `RouteImporter`; only the UI and the NSOpenPanel live here.
struct MacRouteImportSheet: View {
    let route: PortableRoute
    /// What describing a Route corrected, and which folder to pick (#501).
    var notes: [String] = []
    var onRouteChanged: (String) async -> Void = { _ in }
    var onClose: () -> Void

    private enum Step: Equatable {
        case confirm
        case pickFolder(presetID: String)
        case done(folderName: String?)
    }

    @State private var step: Step = .confirm
    @State private var existing: CapturePreset?
    @State private var isWorking = false
    @State private var errorMessage: String?

    private var routeName: String {
        let trimmed = route.route.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "Untitled Route") : trimmed
    }

    private var folderHint: String? {
        let hint = route.folderHint.trimmingCharacters(in: .whitespacesAndNewlines)
        return hint.isEmpty ? nil : hint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            switch step {
            case .confirm: confirmContent
            case .pickFolder: folderContent
            case .done(let folderName): doneContent(folderName: folderName)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(Geist.caption())
                    .foregroundStyle(Geist.error)
                    .accessibilityIdentifier("route_import_error")
            }
        }
        .padding(24)
        .frame(width: 460, alignment: .leading)
        .background(Geist.bg)
        .tint(Geist.accent)
        .onAppear { existing = RouteImporter.existingPreset(for: route) }
    }

    private var header: some View {
        HStack(spacing: 14) {
            CapturePresetIconView(symbolName: route.route.symbolName, emoji: route.route.emoji)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Geist.text)
                .frame(width: 52, height: 52)
                .background(Geist.well, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: routeName)
                    .font(.custom("Geist-SemiBold", size: 22, relativeTo: .title2))
                    .foregroundStyle(Geist.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("route_import_name")
                Text(step == .confirm
                     ? (existing == nil ? "Add Route" : "Replace Route")
                     : "Shared Route")
                    .font(Geist.body(.callout))
                    .foregroundStyle(Geist.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Confirm

    private var confirmContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                summaryRow(kind: String(localized: "Process"), value: processSummary)
                summaryRow(kind: String(localized: "Deliver"), value: deliverSummary)
                if let prefix = route.destination?.entryPrefix, !prefix.isEmpty {
                    summaryRow(kind: String(localized: "Adds before each entry"), value: prefix)
                }
                if let suffix = route.destination?.entrySuffix, !suffix.isEmpty {
                    summaryRow(kind: String(localized: "Adds after each entry"), value: suffix)
                }
                if let audio = route.route.audioSummary {
                    summaryRow(kind: String(localized: "Audio"), value: audio)
                }
                if let folderHint {
                    summaryRow(kind: String(localized: "Folder"), value: folderHint)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Geist.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityIdentifier("route_import_summary")

            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(notes, id: \.self) { note in
                        Label {
                            Text(verbatim: note).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "info.circle")
                        }
                        .font(Geist.body(.callout))
                        .foregroundStyle(Geist.text)
                    }
                }
                .accessibilityIdentifier("route_import_notes")
            }

            if existing != nil {
                Text("You already have this Route. Replacing it updates its settings and keeps its folder.")
                    .font(Geist.body(.callout))
                    .foregroundStyle(Geist.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("route_import_replace_note")
            }
            folderHintLabel

            HStack(spacing: 10) {
                Button("Cancel") { onClose() }
                    .buttonStyle(GeistButtonStyle(variant: .secondary, size: .medium))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                    .accessibilityIdentifier("route_import_cancel")
                Button {
                    Task { await addRoute() }
                } label: {
                    Text(isWorking ? String(localized: "Adding…")
                         : existing == nil ? String(localized: "Add Route") : String(localized: "Replace Route"))
                }
                .buttonStyle(GeistButtonStyle(variant: .accent, size: .medium))
                .keyboardShortcut(.defaultAction)
                .disabled(isWorking)
                .accessibilityIdentifier("route_import_add")
            }
        }
    }

    private func summaryRow(kind: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: kind)
                .textCase(.uppercase)
                .font(Geist.mono(size: 11, relativeTo: .caption))
                .tracking(0.66)
                .foregroundStyle(Geist.muted)
            Text(verbatim: value)
                .font(Geist.body())
                .foregroundStyle(Geist.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var processSummary: String {
        let policy = route.route
        guard policy.captureProcessingEnabled else {
            return String(localized: "Kept as captured")
        }
        return String(localized: "\(policy.postProcessingMode.displayName), on-device Apple Intelligence")
    }

    private var deliverSummary: String {
        guard let destination = route.destination?.makeDestination(name: "", rootBookmark: Data(), rootName: "") else {
            return String(localized: "Choose where it writes after adding it")
        }
        switch destination.noteTarget {
        case .newNote(let template): return String(localized: "New note · \(template)")
        case .rollingNote(let template, _): return String(localized: "Rolling note · \(template)")
        case .existingNote(let path): return String(localized: "Existing note · \(path)")
        }
    }

    private var folderHintLabel: some View {
        Label {
            if let folderHint {
                Text("Pick the **\(folderHint)** folder (it may be under Shared).")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Pick the folder this Route should write to.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: "folder")
        }
        .font(Geist.body(.callout))
        .foregroundStyle(Geist.text)
        .accessibilityIdentifier("route_import_folder_hint")
    }

    // MARK: Folder

    private var folderContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Destination Not Configured")
                .font(.custom("Geist-SemiBold", size: 17, relativeTo: .headline))
                .foregroundStyle(Geist.text)
                .accessibilityIdentifier("route_import_destination_prompt")
            folderHintLabel
            Text("Until you pick a folder, the Route shows “Destination Not Configured”. You can set it up later from the Route.")
                .font(Geist.caption())
                .foregroundStyle(Geist.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Later") { onClose() }
                    .buttonStyle(GeistButtonStyle(variant: .secondary, size: .medium))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                    .accessibilityIdentifier("route_import_later")
                Button {
                    chooseFolder()
                } label: {
                    Text(isWorking ? String(localized: "Saving…") : String(localized: "Choose Folder"))
                }
                .buttonStyle(GeistButtonStyle(variant: .accent, size: .medium))
                .keyboardShortcut(.defaultAction)
                .disabled(isWorking)
                .accessibilityIdentifier("route_import_choose_folder")
            }
        }
    }

    // MARK: Done

    private func doneContent(folderName: String?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label {
                if let folderName {
                    Text("Captures on this Route go to **\(folderName)**.")
                } else {
                    Text("Route updated.")
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Geist.success)
            }
            .font(Geist.body())
            .foregroundStyle(Geist.text)
            .accessibilityIdentifier("route_import_done_message")
            Button("Done") { onClose() }
                .buttonStyle(GeistButtonStyle(variant: .accent, size: .medium))
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("route_import_done")
        }
    }

    // MARK: Actions

    private func addRoute() async {
        isWorking = true
        defer { isWorking = false }
        do {
            let result = try await RouteImporter.add(route)
            errorMessage = nil
            await onRouteChanged(result.presetID)
            if result.needsFolder {
                step = .pickFolder(presetID: result.presetID)
                chooseFolder()
            } else {
                step = .done(folderName: nil)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await attachFolder(url) }
    }

    private func attachFolder(_ url: URL) async {
        guard case .pickFolder(let presetID) = step else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let destination = try await RouteImporter.attachFolder(url, presetID: presetID)
            errorMessage = nil
            await onRouteChanged(presetID)
            step = .done(folderName: destination.rootName)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Hosts the import sheet in its own window: the Mac app has no single window
/// to attach a sheet to when a link arrives from another app.
@MainActor
final class MacRouteImportWindowController {
    static let shared = MacRouteImportWindowController()
    private var window: NSWindow?
    private var presentedRoute: PortableRoute?

    func present(
        _ route: PortableRoute,
        notes: [String] = [],
        onRouteChanged: @escaping (String) async -> Void
    ) {
        if let window, presentedRoute == route {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        window?.close()
        let view = MacRouteImportSheet(route: route, notes: notes, onRouteChanged: onRouteChanged) { [weak self] in
            self?.close()
        }
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = String(localized: "Import Route")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        presentedRoute = route
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func close() {
        window?.close()
        window = nil
        presentedRoute = nil
    }
}
