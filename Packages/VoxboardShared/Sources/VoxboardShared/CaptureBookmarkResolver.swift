import Foundation
import VoxboardCaptureCore

/// Resolves Capture destination bookmarks consistently across the iOS and Mac
/// apps. iOS stores minimal document-picker bookmarks, while sandboxed macOS
/// destinations use security-scoped bookmarks. Tests and legacy local records
/// may still contain ordinary bookmarks, so macOS falls back safely when the
/// scoped resolution form is not applicable.
///
/// Folder access never expires on a timer. The system marks a bookmark stale
/// when the folder moved, was renamed, or its file provider re-indexed it
/// (an iOS update can do this), yet the stale bookmark still resolves and
/// grants access. A stale bookmark is therefore refreshed here from the
/// resolved folder, and only reported as stale when that fails, so a folder
/// the user chose once keeps working until they remove or revoke it.
public enum CaptureBookmarkResolver: Sendable {
    public struct Resolution: Sendable {
        public let url: URL
        /// True only when the bookmark is stale and could not be refreshed:
        /// the folder needs to be chosen again.
        public let isStale: Bool
        /// A fresh bookmark for `url` when the stored one was stale but still
        /// granted access. Callers that own the stored bookmark should save it.
        public let refreshedBookmark: Data?

        public init(url: URL, isStale: Bool, refreshedBookmark: Data? = nil) {
            self.url = url
            self.isStale = isStale
            self.refreshedBookmark = refreshedBookmark
        }
    }

    public static func resolve(_ bookmarkData: Data) throws -> Resolution {
        #if os(macOS)
        var scopedIsStale = false
        if let scopedURL = try? URL(
            resolvingBookmarkData: bookmarkData,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &scopedIsStale
        ) {
            return resolution(url: scopedURL, isStale: scopedIsStale, refreshOptions: [.withSecurityScope])
        }
        #endif

        var isStale = false
        let url = try URL(
            resolvingBookmarkData: bookmarkData,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        #if os(macOS)
        let refreshOptions: URL.BookmarkCreationOptions = []
        #else
        let refreshOptions: URL.BookmarkCreationOptions = .minimalBookmark
        #endif
        return resolution(url: url, isStale: isStale, refreshOptions: refreshOptions)
    }

    private static func resolution(
        url: URL,
        isStale: Bool,
        refreshOptions: URL.BookmarkCreationOptions
    ) -> Resolution {
        resolution(url: url, isStale: isStale) { refreshedBookmark(for: $0, options: refreshOptions) }
    }

    /// Core renewal decision, with the renewal step injectable for tests.
    static func resolution(
        url: URL,
        isStale: Bool,
        renew: (URL) -> Data?
    ) -> Resolution {
        guard isStale else { return Resolution(url: url, isStale: false) }
        guard let refreshed = renew(url) else {
            return Resolution(url: url, isStale: true)
        }
        return Resolution(url: url, isStale: false, refreshedBookmark: refreshed)
    }

    /// Mints a new bookmark while the stale one's access is still in effect.
    /// Fails when the folder is gone or access was revoked.
    private static func refreshedBookmark(
        for url: URL,
        options: URL.BookmarkCreationOptions
    ) -> Data? {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        return try? url.bookmarkData(
            options: options,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }
}

/// Saves refreshed bookmarks for Capture destinations whose stored folder
/// bookmark went stale, so access keeps resolving without a re-pick.
public enum CaptureDestinationBookmarkRefresher: Sendable {
    /// Returns the IDs of destinations whose bookmark was replaced.
    @discardableResult
    public static func refreshStaleBookmarks(in store: CaptureLibraryStore) async -> [UUID] {
        await refreshStaleBookmarks(in: store, resolve: CaptureBookmarkResolver.resolve)
    }

    static func refreshStaleBookmarks(
        in store: CaptureLibraryStore,
        resolve: (Data) throws -> CaptureBookmarkResolver.Resolution
    ) async -> [UUID] {
        guard let library = try? await store.load() else { return [] }
        var refreshed: [UUID: (old: Data, new: Data)] = [:]
        for destination in library.destinations {
            guard let resolution = try? resolve(destination.rootBookmark),
                  let bookmark = resolution.refreshedBookmark else { continue }
            refreshed[destination.id] = (destination.rootBookmark, bookmark)
        }
        guard !refreshed.isEmpty else { return [] }
        let updated = try? await store.updateReturning { library -> [UUID] in
            var ids: [UUID] = []
            for index in library.destinations.indices {
                let destination = library.destinations[index]
                // Leave a bookmark that changed meanwhile (a re-pick) alone.
                guard let pair = refreshed[destination.id],
                      destination.rootBookmark == pair.old else { continue }
                library.destinations[index].rootBookmark = pair.new
                ids.append(destination.id)
            }
            return ids
        }
        return updated?.result ?? []
    }
}
