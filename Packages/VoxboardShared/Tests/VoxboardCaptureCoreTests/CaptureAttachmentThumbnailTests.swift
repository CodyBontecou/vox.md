import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import VoxboardCaptureCore

final class CaptureAttachmentThumbnailTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptureAttachmentThumbnailTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func writePNG(width: Int, height: Int, name: String = "photo.png") throws -> URL {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.3, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let url = directory.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    func test_largeImageIsDownsampledToTheMaximumEdgeKeepingAspectRatio() throws {
        let url = try writePNG(width: 2_400, height: 1_200)
        let thumbnail = try XCTUnwrap(CaptureAttachmentThumbnail.make(contentsOf: url, maximumPixelSize: 600))
        XCTAssertEqual(thumbnail.width, 600)
        XCTAssertEqual(thumbnail.height, 300)
    }

    func test_smallImageIsNotUpscaled() throws {
        let url = try writePNG(width: 120, height: 80)
        let thumbnail = try XCTUnwrap(CaptureAttachmentThumbnail.make(contentsOf: url))
        XCTAssertEqual(thumbnail.width, 120)
        XCTAssertEqual(thumbnail.height, 80)
    }

    func test_missingOrNonImageFileHasNoThumbnail() throws {
        XCTAssertNil(CaptureAttachmentThumbnail.make(contentsOf: directory.appendingPathComponent("missing.png")))
        let text = directory.appendingPathComponent("notes.txt")
        try Data("not an image".utf8).write(to: text)
        XCTAssertNil(CaptureAttachmentThumbnail.make(contentsOf: text))
        let url = try writePNG(width: 10, height: 10)
        XCTAssertNil(CaptureAttachmentThumbnail.make(contentsOf: url, maximumPixelSize: 0))
    }

    func test_firstImageAssetSkipsOtherPayloads() throws {
        let image = try CaptureAssetReference(relativePath: "a/photo.png", originalFilename: "photo.png", contentTypeIdentifier: "public.png")
        let file = try CaptureAssetReference(relativePath: "a/doc.pdf", originalFilename: "doc.pdf", contentTypeIdentifier: "com.adobe.pdf")
        XCTAssertNil(CaptureAttachmentThumbnail.firstImageAsset(in: [.text("hi"), .file(file)]))
        XCTAssertEqual(
            CaptureAttachmentThumbnail.firstImageAsset(in: [.text("hi"), .file(file), .image(image, altText: nil)]),
            image
        )
    }
}
