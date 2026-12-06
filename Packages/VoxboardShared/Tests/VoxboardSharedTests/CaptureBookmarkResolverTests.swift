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

    private let folderURL = URL(fileURLWithPath: "/tmp/vault", isDirectory: true)

    /// A stale bookmark that still grants access must be renewed, not reported expired.
    func testStaleBookmarkIsRenewedNotExpired() {
        let fresh = Data("fresh".utf8)
        let resolution = CaptureBookmarkResolver.resolution(url: folderURL, isStale: true) { _ in fresh }

        XCTAssertFalse(resolution.isStale)
        XCTAssertEqual(resolution.refreshedBookmark, fresh)
        XCTAssertEqual(resolution.url, folderURL)
    }

    /// Only when renewal fails is the folder reported stale.
    func testStaleBookmarkIsReportedStaleOnlyWhenRenewalFails() {
        let resolution = CaptureBookmarkResolver.resolution(url: folderURL, isStale: true) { _ in nil }

        XCTAssertTrue(resolution.isStale)
        XCTAssertNil(resolution.refreshedBookmark)
    }

    func testFreshBookmarkIsNotRenewed() {
        var renewCalls = 0
        let resolution = CaptureBookmarkResolver.resolution(url: folderURL, isStale: false) { _ in
            renewCalls += 1
            return Data()
        }

        XCTAssertFalse(resolution.isStale)
        XCTAssertNil(resolution.refreshedBookmark)
        XCTAssertEqual(renewCalls, 0)
    }

    func testRefresherSavesRenewedBookmarkForStaleDestination() async throws {
        let (store, destination, cleanup) = try await makeStore()
        defer { cleanup() }
        let fresh = Data("fresh".utf8)
        let url = folderURL

        let renewed = await CaptureDestinationBookmarkRefresher.refreshStaleBookmarks(in: store) { _ in
            .init(url: url, isStale: false, refreshedBookmark: fresh)
        }

        XCTAssertEqual(renewed, [destination.id])
        let saved = try await store.load().destinations.first?.rootBookmark
        XCTAssertEqual(saved, fresh)
    }

    func testRefresherLeavesBookmarkWhenRenewalFails() async throws {
        let (store, destination, cleanup) = try await makeStore()
        defer { cleanup() }
        let url = folderURL

        let renewed = await CaptureDestinationBookmarkRefresher.refreshStaleBookmarks(in: store) { _ in
            .init(url: url, isStale: true)
        }

        XCTAssertTrue(renewed.isEmpty)
        let saved = try await store.load().destinations.first?.rootBookmark
        XCTAssertEqual(saved, destination.rootBookmark)
    }

    private func makeStore() async throws -> (CaptureLibraryStore, CaptureDestination, () -> Void) {
        let libraryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("capture-library-\(UUID().uuidString).json")
        let store = CaptureLibraryStore(fileURL: libraryURL)
        let destination = CaptureDestination(
            name: "Vault",
            rootBookmark: Data("old".utf8),
            rootName: "vault",
            noteTarget: .newNote(pathTemplate: "{date}.md")
        )
        try await store.update { $0.destinations = [destination] }
        return (store, destination, { try? FileManager.default.removeItem(at: libraryURL) })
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
}
