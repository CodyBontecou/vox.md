import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VoxboardShared

struct CaptureRoutePickerView: View {
    @Bindable var viewModel: QuickCaptureViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showsNotePicker = false
    @State private var isEditingPresetDestination = false

    var body: some View {
        NavigationStack {
            List {
                if let preset = viewModel.selectedVoxProfile {
                    Section("Route") {
                        LabeledContent("Route") {
                            HStack(spacing: 6) {
                                CapturePresetIconView(symbolName: preset.symbolName, emoji: preset.emoji)
                                Text(preset.visibleName ?? String(localized: "Icon-only route"))
                                    .foregroundStyle(preset.visibleName == nil ? .secondary : .primary)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(preset.accessibilityName)
                        }
                        if let destination = viewModel.selectedPresetDestination {
                            LabeledContent("Vault / Folder", value: destination.rootName)
                            Button {
                                isEditingPresetDestination = true
                            } label: {
                                Label("Edit Route Destination", systemImage: "square.and.pencil")
                            }
                            .accessibilityIdentifier("capture_preset_destination_edit")
                        } else if viewModel.selectedDestination != nil {
                            Button {
                                isEditingPresetDestination = true
                            } label: {
                                Label("Set Up Route Destination", systemImage: "folder.badge.plus")
                            }
                            .accessibilityIdentifier("capture_preset_destination_edit")
                        }
                    }
                }

                if viewModel.selectedDestination != nil {
                    Section("Only for this capture") {
                        Picker("Placement", selection: placementBinding) {
                            Text("Route Default").tag(PlacementChoice.default)
                            Text("Top").tag(PlacementChoice.top)
                            Text("Bottom").tag(PlacementChoice.bottom)
                        }

                        Picker("Entry template", selection: Binding(
                            get: { viewModel.draft.entryTemplateID },
                            set: { viewModel.setEntryTemplateOverride($0) }
                        )) {
                            Text("Route Default").tag(UUID?.none)
                            ForEach(viewModel.entryTemplates) { template in
                                Text(template.name).tag(Optional(template.id))
                            }
                        }

                        Button {
                            showsNotePicker = true
                        } label: {
                            Label(
                                viewModel.draft.relativeNotePathOverride ?? String(localized: "Choose another note in this vault"),
                                systemImage: "doc.text.magnifyingglass"
                            )
                        }

                        if viewModel.hasAnyRouteOverride {
                            Button {
                                viewModel.useVoxRouteDefaults()
                            } label: {
                                Label("Use Route defaults", systemImage: "arrow.uturn.backward")
                            }
                        }
                    }

                    if let preview = viewModel.resolvedDestinationPreview {
                        Section("Resolved note") {
                            Text(preview)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }

                    if let locationHint = viewModel.entryLocationTokenHint {
                        Section {
                            Label(
                                String(localized: "This entry formatting uses {location}, but \(locationHint.presetDisplayName) doesn’t use Current Location. The token will render empty."),
                                systemImage: "location.slash"
                            )
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            Button {
                                Task { await viewModel.enableEntryLocationTokenForPreset() }
                            } label: {
                                Label(
                                    String(localized: "Use Current Location for \(locationHint.presetDisplayName)"),
                                    systemImage: "mappin.and.ellipse"
                                )
                            }
                            .accessibilityIdentifier("capture_entry_location_token_enable")
                        } footer: {
                            Text("This enables {location} without writing location metadata. The first use may ask for location permission.")
                        }
                    }
                } else {
                    Section {
                        VStack(spacing: 14) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 34))
                                .foregroundStyle(.secondary)
                            Text("Destination Not Configured")
                                .font(.headline)
                                .multilineTextAlignment(.center)
                            Text("Choose a vault or folder and define where this Route writes Markdown.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button("Set Up Destination") {
                                isEditingPresetDestination = true
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("capture_destination_setup")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    }
                }
            }
            .disabled(!viewModel.canChangeCaptureRoute)
            .navigationTitle("Capture destination")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showsNotePicker) {
                CaptureMarkdownNotePicker(
                    initialDirectoryURL: viewModel.selectedRootURL(),
                    onPick: { url in
                        showsNotePicker = false
                        Task { await viewModel.setOneOffNote(url: url) }
                    },
                    onCancel: { showsNotePicker = false }
                )
                .ignoresSafeArea()
            }
            .sheet(isPresented: $isEditingPresetDestination) {
                NavigationStack {
                    // An imported Route without a folder yet keeps its shared
                    // note target and formatting (#300).
                    let presetID = viewModel.selectedVoxProfile?.id
                    let importSeed = viewModel.selectedPresetDestination == nil
                        ? RouteImportDestinationSeed.editorSeed(presetID: presetID)
                        : nil
                    CaptureDestinationEditorView(
                        existing: viewModel.selectedPresetDestination ?? importSeed?.destination,
                        templates: viewModel.entryTemplates,
                        fixedName: viewModel.selectedVoxProfile.map { $0.visibleName ?? String(localized: "Icon-only route") },
                        folderHint: importSeed?.folderHint
                    ) { destination in
                        try await viewModel.saveSelectedPresetDestination(destination)
                        RouteImportDestinationSeed.clear(presetID: presetID)
                    }
                }
            }
        }
    }

    private var placementBinding: Binding<PlacementChoice> {
        Binding(
            get: {
                switch viewModel.draft.placementOverride {
                case nil: return .default
                case .prepend: return .top
                case .append: return .bottom
                case .beneathHeading: return .default
                }
            },
            set: { choice in
                switch choice {
                case .default: viewModel.setPlacementOverride(nil)
                case .top: viewModel.setPlacementOverride(.prepend)
                case .bottom: viewModel.setPlacementOverride(.append)
                }
            }
        )
    }

    private enum PlacementChoice: String, Hashable {
        case `default`
        case top
        case bottom
    }
}

struct CaptureFolderPicker: UIViewControllerRepresentable {
    var initialDirectoryURL: URL?
    var onPick: (URL) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.directoryURL = initialDirectoryURL
        picker.delegate = context.coordinator
        picker.accessibilityLabel = String(localized: "Choose vault or folder")
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: CaptureFolderPicker

        init(parent: CaptureFolderPicker) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else {
                parent.onCancel()
                return
            }
            parent.onPick(url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}

struct CaptureMarkdownNotePicker: UIViewControllerRepresentable {
    var initialDirectoryURL: URL?
    var onPick: (URL) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let markdown = UTType(filenameExtension: "md") ?? .plainText
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [markdown], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.directoryURL = initialDirectoryURL
        picker.delegate = context.coordinator
        picker.accessibilityLabel = String(localized: "Choose Markdown note")
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: CaptureMarkdownNotePicker

        init(parent: CaptureMarkdownNotePicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else {
                parent.onCancel()
                return
            }
            parent.onPick(url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}
