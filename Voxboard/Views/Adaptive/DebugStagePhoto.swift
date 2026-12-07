import Foundation
import UIKit
import UniformTypeIdentifiers
import VoxboardShared

#if DEBUG
/// DEBUG only. `-VoxDebugStagePhotoInNote <marker>`: once a note is open in
/// the composer (Live Notes) and contains `<marker>` but no embed yet, adds a
/// synthetic photo to it the way the photo picker does. E2e tests use it to
/// check photos added to an open note (#332) without the system picker or the
/// owner's photos; the marker keeps the photo out of a note restored from an
/// earlier run. (`-VoxDebugStagePhoto`, #330, instead stages a photo-only
/// draft in a blank composer; see `AdaptiveDebugSeed`.)
@MainActor
enum DebugStagePhoto {
    private static let markerKey = "VoxDebugStagePhotoInNote"

    static func applyIfRequested(to viewModel: QuickCaptureViewModel) async {
        guard let marker = UserDefaults.standard.string(forKey: markerKey), !marker.isEmpty else { return }
        func isReady() -> Bool {
            guard viewModel.liveNote != nil else { return false }
            let text = viewModel.draft.text
            return text.localizedCaseInsensitiveContains(marker) && !text.contains("![")
        }
        // Wait (up to two minutes) for the first save to open the note.
        for _ in 0..<240 {
            if isReady() { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        guard isReady(), let data = samplePhoto() else {
            print("[DebugStagePhoto] no open note holding the marker; nothing staged")
            return
        }
        await viewModel.stageImage(
            data: data,
            filename: "photo-\(UUID().uuidString.lowercased()).jpg",
            contentTypeIdentifier: UTType.jpeg.identifier,
            describeImmediately: false
        )
    }

    /// A drawn landscape: blue sky, yellow sun, green hills.
    private static func samplePhoto() -> Data? {
        let size = CGSize(width: 800, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.45, green: 0.72, blue: 0.95, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 560, y: 70, width: 140, height: 140))
            UIColor(red: 0.25, green: 0.6, blue: 0.3, alpha: 1).setFill()
            let hills = UIBezierPath()
            hills.move(to: CGPoint(x: 0, y: 420))
            hills.addQuadCurve(to: CGPoint(x: 400, y: 400), controlPoint: CGPoint(x: 200, y: 300))
            hills.addQuadCurve(to: CGPoint(x: 800, y: 380), controlPoint: CGPoint(x: 600, y: 300))
            hills.addLine(to: CGPoint(x: 800, y: 600))
            hills.addLine(to: CGPoint(x: 0, y: 600))
            hills.close()
            hills.fill()
        }
        return image.jpegData(compressionQuality: 0.85)
    }
}
#endif
