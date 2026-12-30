import UIKit
import XCTest
@testable import Voxboard

final class JournalImageOCRProcessorTests: XCTestCase {
    @MainActor
    func test_processRecognizesMultiplePagesInOrder() async throws {
        let firstPage = try XCTUnwrap(makePageImage(text: "ALPHA JOURNAL PAGE"))
        let secondPage = try XCTUnwrap(makePageImage(text: "OMEGA JOURNAL PAGE"))

        let markdown = try await JournalImageOCRProcessor.process(
            pageImages: [firstPage, secondPage]
        ).lowercased()
        let alpha = try XCTUnwrap(markdown.range(of: "alpha"))
        let omega = try XCTUnwrap(markdown.range(of: "omega"))

        XCTAssertLessThan(alpha.lowerBound, omega.lowerBound)
        XCTAssertTrue(markdown.contains("\n\n"))
    }

    func test_processRejectsAnEmptySelection() async {
        do {
            _ = try await JournalImageOCRProcessor.process(pageImages: [])
            XCTFail("Expected an empty image selection to fail")
        } catch {
            XCTAssertEqual(error as? JournalImageOCRProcessorError, .noImages)
        }
    }

    @MainActor
    func test_processReportsTheUnreadablePageIndex() async throws {
        let validPage = try XCTUnwrap(makePageImage(text: "VALID JOURNAL PAGE"))

        do {
            _ = try await JournalImageOCRProcessor.process(
                pageImages: [validPage, Data("not an image".utf8)]
            )
            XCTFail("Expected an unreadable selected page to fail")
        } catch {
            XCTAssertEqual(
                error as? JournalImageOCRProcessorError,
                .unreadableImage(page: 2)
            )
        }
    }

    /// With language detection off, Vision returned nothing for these pages.
    @MainActor
    func test_documentScanReadsChinesePages() async throws {
        let page = try XCTUnwrap(makePageImage(text: "会议纪要"))

        let scan = try await DocumentScanProcessor.process(pageImages: [page])

        XCTAssertTrue(scan.extractedText?.contains("会议纪要") == true, scan.extractedText ?? "no text")
    }

    @MainActor
    func test_documentScanStillSkipsUnreadablePages() async throws {
        let validPage = try XCTUnwrap(makePageImage(text: "SCANNED JOURNAL PAGE"))

        let scan = try await DocumentScanProcessor.process(
            pageImages: [Data("not an image".utf8), validPage]
        )

        XCTAssertTrue(scan.extractedText?.lowercased().contains("scanned") == true)
        XCTAssertFalse(scan.pdfData.isEmpty)
        XCTAssertEqual(scan.pageImages.count, 2)
    }

    @MainActor
    func test_documentScanCanSkipTextRecognition() async throws {
        let page = try XCTUnwrap(makePageImage(text: "SCANNED JOURNAL PAGE"))
        var options = DocumentScanOptions()
        options.recognizesText = false

        let scan = try await DocumentScanProcessor.process(pageImages: [page], options: options)

        XCTAssertNil(scan.extractedText)
        XCTAssertFalse(scan.pdfData.isEmpty)
    }

    @MainActor
    func test_exactSizePDFPageMatchesDocumentAndFixedSizesStayFixed() throws {
        let page = try XCTUnwrap(makePageImage(text: "X")) // 1200x800 @ screen scale
        let image = try XCTUnwrap(UIImage(data: page))

        let exact = try DocumentScanProcessor.makePDF(from: [page], pageSize: .exact)
        let exactBox = try XCTUnwrap(CGPDFDocument(CGDataProvider(data: exact as CFData)!)?
            .page(at: 1)?.getBoxRect(.mediaBox))
        XCTAssertEqual(exactBox.width / exactBox.height, image.size.width / image.size.height, accuracy: 0.001)

        let a4 = try DocumentScanProcessor.makePDF(from: [page], pageSize: .a4)
        let a4Box = try XCTUnwrap(CGPDFDocument(CGDataProvider(data: a4 as CFData)!)?
            .page(at: 1)?.getBoxRect(.mediaBox))
        XCTAssertEqual(a4Box.size, CGSize(width: 595, height: 842))
    }

    func test_scanOptionsDefaultsAndPersistence() throws {
        let suite = try XCTUnwrap(UserDefaults(suiteName: "scan-options-\(UUID().uuidString)"))
        XCTAssertEqual(DocumentScanOptions.load(defaults: suite), DocumentScanOptions())
        XCTAssertEqual(DocumentScanOptions().pageSize, .letter)
        XCTAssertEqual(DocumentScanOptions().jpegQuality, 0.9)
        XCTAssertTrue(DocumentScanOptions().recognizesText)

        suite.set("exact", forKey: CapturePreferenceKeys.scanPageSize)
        suite.set(0.75, forKey: CapturePreferenceKeys.scanJPEGQuality)
        suite.set(false, forKey: CapturePreferenceKeys.scanRecognizesText)
        let loaded = DocumentScanOptions.load(defaults: suite)
        XCTAssertEqual(loaded.pageSize, .exact)
        XCTAssertEqual(loaded.jpegQuality, 0.75)
        XCTAssertFalse(loaded.recognizesText)
    }

    @MainActor
    private func makePageImage(text: String) -> Data? {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1_200, height: 800))
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1_200, height: 800))
            (text as NSString).draw(
                at: CGPoint(x: 80, y: 260),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 82, weight: .semibold),
                    .foregroundColor: UIColor.black,
                ]
            )
        }
        return image.jpegData(compressionQuality: 0.95)
    }
}
