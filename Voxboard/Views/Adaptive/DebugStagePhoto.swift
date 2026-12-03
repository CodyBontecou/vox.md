import Foundation
import UIKit
import UniformTypeIdentifiers
import VoxboardShared

#if DEBUG
/// DEBUG only. `-VoxDebugStagePhoto`: once a note is open in the composer
/// (Live Notes), adds a synthetic photo to it the way the photo picker does,
/// so e2e tests can check what happens to photos added to an open note
/// without the system picker or the owner's photos.
/// `-VoxDebugStagePhotoAfter <marker>` waits until the open note contains
/// `<marker>` and no embed yet, so a test adds the photo to the note it just
/// started, not to one restored from an earlier run.
@MainActor
enum DebugStagePhoto {
    private static let argument = "-VoxDebugStagePhoto"

    static func applyIfRequested(to viewModel: QuickCaptureViewModel) async {
        guard ProcessInfo.processInfo.arguments.contains(argument) else { return }
        let marker = UserDefaults.standard.string(forKey: "VoxDebugStagePhotoAfter")
        func isReady() -> Bool {
            guard viewModel.liveNote != nil else { return false }
            guard let marker, !marker.isEmpty else { return true }
            let text = viewModel.draft.text
            return text.localizedCaseInsensitiveContains(marker) && !text.contains("![")
        }
        // Wait (up to two minutes) for the first save to open the note.
        for _ in 0..<240 {
            if isReady() { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
        guard isReady(), let data = samplePhoto() else {
            print("[DebugStagePhoto] no open note; nothing staged")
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
