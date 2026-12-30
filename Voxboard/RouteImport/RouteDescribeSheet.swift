import SwiftUI
import VoxboardShared

/// Describe a Route in words (#501): the on-device model fills in the
/// settings, and the result opens in the same import sheet a Route link does,
/// where the person reviews it and picks the folder. Nothing is saved here.
/// With an existing Route selected, the description is an instruction for
/// changing it, and the import sheet replaces that Route.
struct RouteDescribeSheet: View {
    @Environment(\.dismiss) private var dismiss

    /// Called with the generated Route once the sheet is dismissed.
    var onDraft: (RouteImportRequest) -> Void

    @State private var description = ""
    /// Nil describes a new Route; otherwise the ID of the Route to change.
    @State private var editingRouteID: String?
    @State private var routes: [CapturePreset] = []
    @State private var isGenerating = false
    @State private var errorMessage: String?
    @FocusState private var isFocused: Bool

    private let unavailableReason = RouteGeneration.unavailableReason

    private var editableRoutes: [CapturePreset] { routes.filter { !$0.isBuiltIn } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !editableRoutes.isEmpty {
                        Picker("Route", selection: $editingRouteID) {
                            Text("New Route").tag(String?.none)
                            ForEach(editableRoutes) { route in
                                Text(verbatim: route.displayName).tag(Optional(route.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("route_describe_picker")
                    }

                    Text(editingRouteID == nil
                         ? "Describe the Route you want. You review it before anything is saved."
                         : "Say what to change. The Route keeps every setting you don't mention.")
                        .font(Geist.body(.callout))
                        .foregroundStyle(Geist.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    TextEditor(text: $description)
                        .font(Geist.body())
                        .frame(minHeight: 140)
                        .padding(8)
                        .scrollContentBackground(.hidden)
                        .background(Geist.well, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .focused($isFocused)
                        .overlay(alignment: .topLeading) {
                            if description.isEmpty {
                                Text(editingRouteID == nil
                                     ? "A meetings Route: high-quality audio, one new note per meeting in Meetings/, and the transcript turned into meeting notes."
                                     : "Keep the audio lossless.")
                                    .font(Geist.body())
                                    .foregroundStyle(Geist.muted)
                                    .padding(16)
                                    .allowsHitTesting(false)
                            }
                        }
                        .accessibilityIdentifier("route_describe_text")

                    if let message = errorMessage ?? unavailableReason {
                        Text(verbatim: message)
                            .font(Geist.caption())
                            .foregroundStyle(errorMessage == nil ? Geist.muted : Geist.error)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("route_describe_error")
                    }

                    Button {
                        Task { await generate() }
                    } label: {
                        Text(isGenerating ? String(localized: "Creating…")
                             : editingRouteID == nil ? String(localized: "Create Route") : String(localized: "Change Route"))
                    }
                    .buttonStyle(GeistButtonStyle(variant: .accent))
                    .disabled(isGenerating || unavailableReason != nil
                              || description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("route_describe_generate")
                }
                .padding(20)
                .frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Geist.bg.ignoresSafeArea())
            .navigationTitle("Describe a Route")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("route_describe_cancel")
                }
            }
        }
        .tint(Geist.accent)
        .interactiveDismissDisabled(isGenerating)
        .task { routes = CapturePresetStore.loadFlows() }
    }

    private func generate() async {
        isGenerating = true
        errorMessage = nil
        defer { isGenerating = false }
        do {
            let current = try await currentRoute()
            let draft = try await RouteGeneration.draft(description: description, current: current)
            dismiss()
            onDraft(RouteImportRequest(route: draft.route, notes: draft.corrections + draft.notes))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The Route being changed, with its destination's note target and entry
    /// formatting, in the form a Route link carries.
    private func currentRoute() async throws -> PortableRoute? {
        guard let editingRouteID,
              let preset = CapturePresetStore.loadFlows().first(where: { $0.id == editingRouteID }) else {
            return nil
        }
        guard let destinationID = preset.captureDestinationID, let url = AppConstants.captureLibraryURL else {
            return PortableRoute(preset: preset, destination: nil)
        }
        let library = try await CapturePresetRouteLibrary.load(from: CaptureLibraryStore(fileURL: url))
        return PortableRoute(
            preset: preset,
            destination: library.destinations.first { $0.id == destinationID },
            entryTemplates: library.entryTemplates
        )
    }
}
