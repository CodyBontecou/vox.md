import Foundation
import VoxboardShared

/// A Route link the app was asked to import (#300), ready for confirmation.
struct RouteImportRequest: Identifiable, Equatable {
    let id = UUID()
    let route: PortableRoute
    /// Things to read before adding: what describing a Route had to correct,
    /// and which folder to pick (#501). Empty for Route links.
    var notes: [String] = []
}

enum RouteImportError: LocalizedError, Equatable {
    case storageUnavailable
    case routeMissing
    case folderUnreadable
    case existingNoteMissing(String)

    var errorDescription: String? {
        switch self {
        case .storageUnavailable:
            return String(localized: "Shared capture storage is unavailable.")
        case .routeMissing:
            return String(localized: "The imported Route no longer exists.")
        case .folderUnreadable:
            return String(localized: "Vox.md can't open that folder. Pick it again.")
        case .existingNoteMissing(let path):
            return String(localized: "\(path) isn't in that folder. Pick the folder that contains it.")
        }
    }
}

/// Adds an imported Route and, once the person picks a folder, its
/// destination. The destination is never created without a folder: until
/// then the Route shows "Destination Not Configured" and its shared settings
/// wait in `PortableRouteImportStore`.
@MainActor
enum RouteImporter {
    struct AddResult: Equatable {
        let presetID: String
        /// False when the import replaced a Route that already has a folder.
        let needsFolder: Bool
    }

    /// The local Route an earlier import of `route` became, if it still exists.
    static func existingPreset(
        for route: PortableRoute,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> CapturePreset? {
        PortableRouteImportStore.existingPreset(
            for: route,
            in: CapturePresetStore.loadFlows(defaults: defaults),
            defaults: defaults
        )
    }

    /// Saves `route` as a new Route with fresh IDs, or replaces the earlier
    /// import of the same Route. A replaced Route keeps its ID, pins and
    /// folder; only the shared settings change.
    static func add(
        _ route: PortableRoute,
        defaults: UserDefaults? = AppConstants.sharedDefaults,
        libraryURL: URL? = AppConstants.captureLibraryURL
    ) async throws -> AddResult {
        guard let defaults else { throw RouteImportError.storageUnavailable }
        var presets = CapturePresetStore.loadFlows(defaults: defaults)
        let pending = route.destination.map {
            PortableRouteImportStore.PendingDestination(folderHint: route.folderHint, destination: $0)
        }

        if let existing = PortableRouteImportStore.existingPreset(for: route, in: presets, defaults: defaults),
           let index = presets.firstIndex(where: { $0.id == existing.id }) {
            route.route.apply(to: &presets[index])
            var needsFolder = true
            if let destinationID = presets[index].captureDestinationID,
               let libraryURL,
               let portableDestination = route.destination {
                let store = CaptureLibraryStore(fileURL: libraryURL)
                let updated = try await store.updateReturning { library -> Bool in
                    guard let destinationIndex = library.destinations.firstIndex(where: { $0.id == destinationID }),
                          !library.destinations[destinationIndex].rootBookmark.isEmpty else { return false }
                    portableDestination.apply(to: &library.destinations[destinationIndex])
                    return true
                }
                needsFolder = !updated.result
            } else if presets[index].captureDestinationID != nil, route.destination == nil {
                needsFolder = false
            }
            if needsFolder {
                PortableRouteImportStore.setPendingDestination(pending, presetID: existing.id, defaults: defaults)
            }
            presets[index].isEnabled = true
            CapturePresetStore.saveFlows(presets, defaults: defaults)
            PortableRouteImportStore.recordImport(originID: route.originID, presetID: existing.id, defaults: defaults)
            return AddResult(presetID: existing.id, needsFolder: needsFolder)
        }

        let preset = route.makePreset()
        presets.append(preset)
        CapturePresetStore.saveFlows(presets, defaults: defaults)
        PortableRouteImportStore.setPendingDestination(pending, presetID: preset.id, defaults: defaults)
        PortableRouteImportStore.recordImport(originID: route.originID, presetID: preset.id, defaults: defaults)
        return AddResult(presetID: preset.id, needsFolder: true)
    }

    /// Creates the Route's destination in the folder the person picked, from
    /// the shared settings waiting for it, and clears the pending record.
    static func attachFolder(
        _ folderURL: URL,
        presetID: String,
        defaults: UserDefaults? = AppConstants.sharedDefaults,
        libraryURL: URL? = AppConstants.captureLibraryURL
    ) async throws -> CaptureDestination {
        guard let defaults, let libraryURL else { throw RouteImportError.storageUnavailable }
        var presets = CapturePresetStore.loadFlows(defaults: defaults)
        guard let index = presets.firstIndex(where: { $0.id == presetID }) else {
            throw RouteImportError.routeMissing
        }
        let pending = PortableRouteImportStore.pendingDestination(presetID: presetID, defaults: defaults)
        let portable = pending?.destination ?? PortableRouteDestination(
            noteTarget: .newNote(pathTemplate: "{date}.md")
        )

        let didAccess = folderURL.startAccessingSecurityScopedResource()
        defer { if didAccess { folderURL.stopAccessingSecurityScopedResource() } }
        let bookmark: Data
        do {
            bookmark = try folderURL.bookmarkData(
                options: bookmarkOptions,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            throw RouteImportError.folderUnreadable
        }

        var destination = portable.makeDestination(
            name: presets[index].visibleName ?? String(localized: "Icon-only route"),
            rootBookmark: bookmark,
            rootName: folderURL.lastPathComponent
        )
        // The shared note and template must exist in the picked folder: an
        // existing-note Route can't write anywhere else, while a missing vault
        // template falls back to the shared entry formatting.
        if case .existingNote(let relativePath) = destination.noteTarget,
           !fileExists(relativePath, in: folderURL) {
            throw RouteImportError.existingNoteMissing(relativePath)
        }
        if let templatePath = destination.markdownTemplatePath, !fileExists(templatePath, in: folderURL) {
            destination.markdownTemplatePath = nil
        }

        let store = CaptureLibraryStore(fileURL: libraryURL)
        let saved = destination
        _ = try await store.update { library in
            library.destinations.append(saved)
            if library.defaultDestinationID == nil {
                library.defaultDestinationID = saved.id
            }
        }
        let previousDestinationID = presets[index].captureDestinationID
        if let previousDestinationID, previousDestinationID != saved.id {
            CapturePresetStore.retireOwnedRoute(previousDestinationID, defaults: defaults)
        }
        presets[index].captureDestinationID = saved.id
        presets[index].captureEntryTemplateID = nil
        presets[index].capturePlacementOverride = nil
        CapturePresetStore.saveFlows(presets, defaults: defaults)
        PortableRouteImportStore.setPendingDestination(nil, presetID: presetID, defaults: defaults)
        return saved
    }

    /// The Mac app is sandboxed: its folders are kept as security-scoped
    /// bookmarks, like every other Mac Route folder.
    private static var bookmarkOptions: URL.BookmarkCreationOptions {
        #if os(macOS)
        [.withSecurityScope]
        #else
        .minimalBookmark
        #endif
    }

    private static func fileExists(_ relativePath: String, in rootURL: URL) -> Bool {
        guard let url = try? CapturePathValidation.containedFileURL(relativePath: relativePath, rootURL: rootURL) else {
            return false
        }
        return FileManager.default.fileExists(atPath: url.path)
    }
}

/// Seeds the destination editor of a Route that was imported but has no
/// folder yet, so "Set Up Destination" keeps the shared note target,
/// placement and formatting.
enum RouteImportDestinationSeed {
    static func editorSeed(
        presetID: String?,
        defaults: UserDefaults? = AppConstants.sharedDefaults
    ) -> (destination: CaptureDestination, folderHint: String)? {
        guard let presetID,
              let pending = PortableRouteImportStore.pendingDestination(presetID: presetID, defaults: defaults) else {
            return nil
        }
        let destination = pending.destination.makeDestination(name: "", rootBookmark: Data(), rootName: "")
        return (destination, pending.folderHint)
    }

    static func clear(presetID: String?, defaults: UserDefaults? = AppConstants.sharedDefaults) {
        guard let presetID else { return }
        PortableRouteImportStore.setPendingDestination(nil, presetID: presetID, defaults: defaults)
    }
}
