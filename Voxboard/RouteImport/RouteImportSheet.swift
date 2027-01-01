import SwiftUI
import VoxboardShared

/// Confirms a shared Route (#300), adds it, then asks for its folder once.
/// Steps: confirm (Add / Cancel) → pick the shared folder → done.
struct RouteImportSheet: View {
    @Environment(\.dismiss) private var dismiss

    let request: RouteImportRequest
    /// Called after the Route is saved, and again once its folder is set, so
    /// the composer can select it and reload destinations.
    var onRouteChanged: (String) async -> Void = { _ in }

    private enum Step: Equatable {
        case confirm
        case pickFolder(presetID: String)
        case done(folderName: String?)
    }

    @State private var step: Step = .confirm
    @State private var existing: CapturePreset?
    @State private var isWorking = false
    @State private var isChoosingFolder = false
    @State private var errorMessage: String?

    private var route: PortableRoute { request.route }
    private var routeName: String {
        let trimmed = route.route.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: "Untitled Route") : trimmed
    }

    var body: some View {
        NavigationStack {
            ScrollView {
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
                .padding(20)
                .frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Geist.bg.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step == .confirm {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .accessibilityIdentifier("route_import_cancel_toolbar")
                    }
                }
            }
        }
        .tint(Geist.accent)
        .interactiveDismissDisabled(isWorking)
        .onAppear { existing = RouteImporter.existingPreset(for: route) }
        .sheet(isPresented: $isChoosingFolder) {
            CaptureFolderPicker(
                initialDirectoryURL: nil,
                onPick: { url in
                    isChoosingFolder = false
                    Task { await attachFolder(url) }
                },
                onCancel: { isChoosingFolder = false }
            )
            .ignoresSafeArea()
        }
    }

    private var title: String {
        switch step {
        case .confirm: existing == nil ? String(localized: "Add Route") : String(localized: "Replace Route")
        case .pickFolder: String(localized: "Pick Folder")
        case .done: String(localized: "Route Added")
        }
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
                    .font(.custom("Geist-SemiBold", size: 24, relativeTo: .title2))
                    .foregroundStyle(Geist.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("route_import_name")
                Text("Shared Route")
                    .font(Geist.body(.callout))
                    .foregroundStyle(Geist.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Confirm

    private var confirmContent: some View {
        VStack(alignment: .leading, spacing: 20) {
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
                if let folderHint = folderHintText {
                    summaryRow(kind: String(localized: "Folder"), value: folderHint)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Geist.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityIdentifier("route_import_summary")

            if !request.notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(request.notes, id: \.self) { note in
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

            VStack(spacing: 10) {
                Button {
                    Task { await addRoute() }
                } label: {
                    Text(isWorking ? String(localized: "Adding…")
                         : existing == nil ? String(localized: "Add Route") : String(localized: "Replace Route"))
                }
                .buttonStyle(GeistButtonStyle(variant: .accent))
                .disabled(isWorking)
                .accessibilityIdentifier("route_import_add")

                Button("Cancel") { dismiss() }
                    .buttonStyle(GeistButtonStyle(variant: .secondary))
                    .disabled(isWorking)
                    .accessibilityIdentifier("route_import_cancel")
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
        return "\(RouteDestinationFormatter.deliverTitle(destination)) · \(RouteDestinationFormatter.deliverDetail(destination))"
    }

    private var folderHintText: String? {
        let hint = route.folderHint.trimmingCharacters(in: .whitespacesAndNewlines)
        return hint.isEmpty ? nil : hint
    }

    @ViewBuilder
    private var folderHintLabel: some View {
        if let folderHintText {
            Label {
                Text("Pick the **\(folderHintText)** folder (it may be under Shared).")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "folder")
            }
            .font(Geist.body(.callout))
            .foregroundStyle(Geist.text)
            .accessibilityIdentifier("route_import_folder_hint")
        } else {
            Label {
                Text("Pick the folder this Route should write to.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "folder")
            }
            .font(Geist.body(.callout))
            .foregroundStyle(Geist.text)
            .accessibilityIdentifier("route_import_folder_hint")
        }
    }

    // MARK: Folder

    private var folderContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Destination Not Configured")
                .font(.custom("Geist-SemiBold", size: 17, relativeTo: .headline))
                .foregroundStyle(Geist.text)
                .accessibilityIdentifier("route_import_destination_prompt")
            folderHintLabel
            VStack(spacing: 10) {
                Button {
                    chooseFolder()
                } label: {
                    Text(isWorking ? String(localized: "Saving…") : String(localized: "Choose Folder"))
                }
                .buttonStyle(GeistButtonStyle(variant: .accent))
                .disabled(isWorking)
                .accessibilityIdentifier("route_import_choose_folder")

                Button("Later") { dismiss() }
                    .buttonStyle(GeistButtonStyle(variant: .secondary))
                    .disabled(isWorking)
                    .accessibilityIdentifier("route_import_later")
            }
            Text("Until you pick a folder, the Route shows “Destination Not Configured”. You can set it up later from the Route.")
                .font(Geist.caption())
                .foregroundStyle(Geist.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Done

    private func doneContent(folderName: String?) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Label {
                if let folderName {
                    Text("Captures on this Route go to **\(folderName)**.")
                } else {
                    Text("Route updated.")
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Geist.success)
            }
            .font(Geist.body())
            .foregroundStyle(Geist.text)
            .accessibilityIdentifier("route_import_done_message")
            Button("Done") { dismiss() }
                .buttonStyle(GeistButtonStyle(variant: .accent))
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
                // The folder picker opens right away; the hint stays on the
                // sheet behind it and in the confirmation the person just read.
                chooseFolder()
            } else {
                step = .done(folderName: nil)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Opens the Files folder picker. DEBUG builds launched with
    /// `-VoxDebugRouteImportFolder` attach a folder inside the app's own
    /// Documents instead, so e2e tests need no system picker.
    private func chooseFolder() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-VoxDebugRouteImportFolder"),
           let documents = try? FileManager.default.url(
               for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
           ) {
            let folder = documents.appendingPathComponent("Route Import QA", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            Task { await attachFolder(folder) }
            return
        }
        #endif
        isChoosingFolder = true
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
