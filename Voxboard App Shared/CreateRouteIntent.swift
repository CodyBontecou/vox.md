import AppIntents
import Foundation
import VoxboardShared
#if os(macOS)
import AppKit
#endif

/// "Create Route" for Siri and Shortcuts (#501). The on-device model sets the
/// Route up from the description; Vox.md then opens its import sheet so the
/// person reviews it and picks the folder. Nothing is saved without that
/// confirmation.
@available(iOS 17.0, macOS 14.0, *)
struct CreateRouteIntent: AppIntent {
    static let title: LocalizedStringResource = "Create Route"
    static let description = IntentDescription(
        "Describe a Route in words. Vox.md sets it up on device, then shows it for you to review before anything is saved."
    )
    static var openAppWhenRun = true

    @Parameter(
        title: "Description",
        description: "What the Route should do, for example: a meetings Route with high-quality audio and one note per meeting.",
        requestValueDialog: "Describe the Route you want."
    )
    var routeDescription: String

    static var parameterSummary: some ParameterSummary {
        Summary("Create a Route: \(\.$routeDescription)")
    }

    init() {}

    init(routeDescription: String) {
        self.routeDescription = routeDescription
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let draft = try await RouteGeneration.draft(description: routeDescription)
        let payload = try draft.payload()
        PortableRouteImportStore.setPendingNotes(draft.corrections + draft.notes, forPayload: payload)
        #if os(macOS)
        if let url = PortableRouteLink.importURL(payload: payload) {
            NSWorkspace.shared.open(url)
        }
        #else
        // The app picks this up when it comes to the front, after any first-run paywall.
        PortableRouteImportStore.setPendingPayload(payload)
        #endif
        return .result(dialog: "“\(draft.route.route.name)” is ready to review in Vox.md.")
    }
}
