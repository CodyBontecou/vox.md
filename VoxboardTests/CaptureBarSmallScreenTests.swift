import SwiftUI
import UIKit
import Vision
import VoxboardShared
import XCTest
@testable import Voxboard

/// #206: with a saved note that has a recording open, the phone bar holds
/// four controls: Attach | Play | Speak (Add to note / Record new) | New note.
/// Renders the app's real `RootView` in a 375×667 window (iPhone SE 3rd gen)
/// at the default text size and at AX5, then reads the bar's text back from
/// the render with Vision: every caption must be there in full and nothing in
/// the bar may be cut short with an ellipsis. Each render is attached for
/// review. (SwiftUI's accessibility tree isn't reachable from an in-process
/// test, so the check reads pixels, as a person looking at the screen would.)
///
/// Opt-in: set `VOX_SMALL_SCREEN_BAR=1` in the test environment (as
/// `TEST_RUNNER_VOX_SMALL_SCREEN_BAR=1` with xcodebuild). Like the Duo
/// snapshot tests, it writes the DEBUG demo vault and its "Voice memo" note
/// into the host app's container.
@MainActor
final class CaptureBarSmallScreenTests: XCTestCase {
    private static let size = CGSize(width: 375, height: 667)
    /// The bar's captions, left to right.
    private static let captions = ["Attach", "Play", "Add to note", "Record new", "New note"]

    private var window: UIWindow?

    override func setUp() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["VOX_SMALL_SCREEN_BAR"] == "1",
            "Set VOX_SMALL_SCREEN_BAR=1 to render the 375pt capture bar."
        )
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }

    func testFourControlBarFitsAt375ptDefaultTextSize() async throws {
        let texts = try await renderBar(textSize: .large, name: "375pt bar, default text")
        XCTAssertTrue(texts.contains("Speak"), "Speak's label is missing at the default size: \(texts)")
    }

    func testFourControlBarFitsAt375ptAX5() async throws {
        // At AX5 Speak may show only its microphone, but never "…".
        _ = try await renderBar(textSize: .accessibilityExtraExtraExtraLarge, name: "375pt bar, AX5")
    }

    // MARK: Helpers

    /// Renders the app with the recording note open and returns the text
    /// Vision reads in the bar (the bottom 20% of the screen).
    private func renderBar(textSize: UIContentSizeCategory, name: String) async throws -> [String] {
        let viewModel = QuickCaptureViewModel(requestProcessor: CapturePresetRequestProcessor())
        viewModel.liveNotesEnabled = true
        let window = host(viewModel, textSize: textSize)
        try await settle(window, seconds: 2)
        await AdaptiveDebugSeed.apply(to: viewModel, settleDelay: .zero)
        await AdaptiveDebugSeed.seedNoteWithRecording(viewModel: viewModel)
        XCTAssertEqual(viewModel.liveNoteRelativePath, "Voice memo.md")

        var texts: [String] = []
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            try await settle(window, seconds: 0.5)
            texts = try Self.recognizedText(in: render(window), bottomFraction: 0.2)
            if texts.contains("Play") { break }
        }
        attach(window, name: name)
        for caption in Self.captions {
            XCTAssertTrue(texts.contains(caption), "\(caption) is missing or cut short (\(name)): \(texts)")
        }
        let cutShort = texts.filter { $0.contains("…") || $0.contains("...") }
        XCTAssertTrue(cutShort.isEmpty, "Bar text cut short (\(name)): \(cutShort)")
        return texts
    }

    /// Text Vision reads in the bottom part of `image`.
    private static func recognizedText(in image: UIImage, bottomFraction: CGFloat) throws -> [String] {
        guard let cgImage = image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        // Vision's region is normalized with the origin at the bottom left.
        request.regionOfInterest = CGRect(x: 0, y: 0, width: 1, height: bottomFraction)
        try VNImageRequestHandler(cgImage: cgImage).perform([request])
        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .flatMap(splitCaptions)
    }

    /// Vision may read neighbouring captions as one line ("Add to note Record
    /// new"); split the known ones back out so each is checked on its own.
    /// Anything left over (such as "Add to n…") is kept for the ellipsis check.
    private static func splitCaptions(_ line: String) -> [String] {
        var rest = line
        var found: [String] = []
        for caption in captions + ["Speak"] where rest.contains(caption) {
            found.append(caption)
            rest = rest.replacingOccurrences(of: caption, with: " ")
        }
        let leftover = rest.trimmingCharacters(in: .whitespaces)
        return leftover.isEmpty ? found : found + [leftover]
    }

    /// Mirrors `VoxboardApp.init` for the pieces RootView reads.
    private func host(_ viewModel: QuickCaptureViewModel, textSize: UIContentSizeCategory) -> UIWindow {
        let store = TranscriptStore()
        // Paid access for this test only (not persisted), so Speak is not
        // the locked read-only capsule and shows its Record new half.
        let usage = UsageTracker(defaults: nil)
        usage.unlock()
        let recorder = PersistentRecorder(
            transcriptStore: store,
            usageTracker: usage,
            transcriptionService: AppTranscriptionServices.shared,
            captureDraftEventHandler: { [weak viewModel] event in
                guard let viewModel else { return false }
                return await CaptureDraftRecordingEventDelivery.deliver(event, to: viewModel)
            }
        )
        let root = RootView(
            persistentRecorder: recorder,
            quickCaptureViewModel: viewModel,
            rootDestination: .constant(.capture),
            pendingKeyboardLaunch: .constant(false),
            pendingWidgetRecord: .constant(false)
        )
        .tint(Geist.tint)
        .environment(ModelManager())
        .environment(store)
        .environment(usage)
        .environment(StoreManager(usageTracker: usage))
        .environment(WatchRecordingPipeline(
            transcriptStore: store,
            usageTracker: usage,
            transcriptionService: AppTranscriptionServices.shared,
            transcriptEnricher: nil
        ))
        .environment(\.defersCaptureInputFocusForReleaseNotes, true)

        let controller = UIHostingController(rootView: root)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: Self.size)
        window.traitOverrides.horizontalSizeClass = .compact
        window.traitOverrides.verticalSizeClass = .regular
        window.traitOverrides.preferredContentSizeCategory = textSize
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = controller
        window.windowLevel = .alert + 1
        window.makeKeyAndVisible()
        controller.view.frame = window.bounds
        window.layoutIfNeeded()
        self.window = window
        return window
    }

    private func settle(_ window: UIWindow, seconds: Double) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            window.setNeedsLayout()
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    private func render(_ window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat(for: window.traitCollection)
        format.scale = 2
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    private func attach(_ window: UIWindow, name: String) {
        let attachment = XCTAttachment(image: render(window))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
