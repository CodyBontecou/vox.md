import CoreGraphics
import Foundation
import ImageIO

/// Small previews of staged image attachments for memory-limited surfaces
/// such as the Share extension. ImageIO decodes straight to the requested
/// size, so a 48 MP photo never lands in memory at full resolution.
public enum CaptureAttachmentThumbnail {
    /// Longest edge, in pixels, of share sheet previews.
    public static let defaultMaximumPixelSize = 600

    /// The first image payload among `payloads`, if any.
    public static func firstImageAsset(in payloads: [CapturePayload]) -> CaptureAssetReference? {
        for payload in payloads {
            if case .image(let asset, _, _) = payload { return asset }
        }
        return nil
    }

    /// A downsampled, orientation-corrected thumbnail of the image at `url`,
    /// or nil when the file is missing or not a decodable image.
    public static func make(
        contentsOf url: URL,
        maximumPixelSize: Int = defaultMaximumPixelSize
    ) -> CGImage? {
        guard maximumPixelSize > 0,
              let source = CGImageSourceCreateWithURL(
                  url as CFURL,
                  [kCGImageSourceShouldCache: false] as CFDictionary
              ),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
