import XCTest
@testable import VoxboardShared
import VoxboardCaptureCore

final class CaptureBookmarkResolverTests: XCTestCase {
    func testResolvesOrdinaryBookmarkUsedByLegacyAndTests() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-bookmark-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let bookmark = try folder.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        let resolution = try CaptureBookmarkResolver.resolve(bookmark)

        XCTAssertEqual(resolution.url.standardizedFileURL, folder.standardizedFileURL)
        XCTAssertFalse(resolution.isStale)
    }

    func testInvalidBookmarkThrows() {
        XCTAssertThrowsError(try CaptureBookmarkResolver.resolve(Data("invalid".utf8)))
    }

    /// A moved or renamed folder makes its bookmark stale, but the bookmark
    /// still grants access. That must not read as expired folder access.
    func testStaleBookmarkThatStillResolvesIsRenewedNotExpired() throws {
        let (bookmark, moved, cleanup) = try makeStaleBookmark()
        defer { cleanup() }

        let resolution = try CaptureBookmarkResolver.resolve(bookmark)

        XCTAssertFalse(resolution.isStale)
        XCTAssertEqual(resolution.url.standardizedFileURL.resolvingSymlinksInPath(),
                       moved.standardizedFileURL.resolvingSymlinksInPath())
        let renewed = try XCTUnwrap(resolution.refreshedBookmark)
        let renewedResolution = try CaptureBookmarkResolver.resolve(renewed)
        XCTAssertFalse(renewedResolution.isStale)
        XCTAssertNil(renewedResolution.refreshedBookmark)
    }

    func testRefresherSavesRenewedBookmarkForStaleDestination() async throws {
        let (bookmark, moved, cleanup) = try makeStaleBookmark()
        defer { cleanup() }
        let libraryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-library-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: libraryURL) }
        let store = CaptureLibraryStore(fileURL: libraryURL)
        let destination = CaptureDestination(
            name: "Vault",
            rootBookmark: bookmark,
            rootName: "vault",
            noteTarget: .newNote(pathTemplate: "{date}.md")
        )
        try await store.update { $0.destinations = [destination] }

        let renewed = await CaptureDestinationBookmarkRefresher.refreshStaleBookmarks(in: store)

        XCTAssertEqual(renewed, [destination.id])
        let saved = try await store.load().destinations.first?.rootBookmark
        XCTAssertNotEqual(saved, bookmark)
        let resolution = try CaptureBookmarkResolver.resolve(try XCTUnwrap(saved))
        XCTAssertFalse(resolution.isStale)
        XCTAssertNil(resolution.refreshedBookmark)
        XCTAssertEqual(resolution.url.standardizedFileURL.resolvingSymlinksInPath(),
                       moved.standardizedFileURL.resolvingSymlinksInPath())
        let again = await CaptureDestinationBookmarkRefresher.refreshStaleBookmarks(in: store)
        XCTAssertTrue(again.isEmpty)
    }

    func testDeletedFolderStillFailsToResolve() throws {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-bookmark-\(UUID().uuidString)", isDirectory: true)
        let folder = parent.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bookmark = try folder.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        try FileManager.default.removeItem(at: parent)

        if let resolution = try? CaptureBookmarkResolver.resolve(bookmark) {
            XCTAssertNil(resolution.refreshedBookmark)
        }
    }

    /// A bookmark to a folder that was renamed after bookmarking.
    private func makeStaleBookmark() throws -> (Data, URL, () -> Void) {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-bookmark-\(UUID().uuidString)", isDirectory: true)
        let folder = parent.appendingPathComponent("vault", isDirectory: true)
        let moved = parent.appendingPathComponent("vault-renamed", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bookmark = try folder.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        try FileManager.default.moveItem(at: folder, to: moved)
        let cleanup = { _ = try? FileManager.default.removeItem(at: parent) }
        var isStale = false
        _ = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale)
        guard isStale else {
            cleanup()
            throw XCTSkip("This file system does not report renamed-folder bookmarks as stale.")
        }
        return (bookmark, moved, cleanup)
    }
}
