import SwiftUI
import VoxboardShared

/// Asks the window to show a fresh capture view (#201): RootView pops secondary
/// screens and selects Capture, QuickCaptureView closes its navigation and
/// read-only sheets. Raised only by the Quick Capture control and Lock Screen /
/// Control Center / widget record presses, never by Shortcuts or Siri.
///
/// Sheets holding unsaved work are never closed: the composer's sketch,
/// camera, scanner and link sheets stay up, and a Settings editor with
/// Save / Cancel (`keepsOpenOnFreshCapture()`) blocks the reset entirely, so a
/// press can't throw away what is being edited.
@MainActor
@Observable
final class FreshCaptureLaunchRouter {
    static let shared = FreshCaptureLaunchRouter()

    /// Bumped once per reset; views react to the change.
    private(set) var generation = 0
    private var openEditors: Set<UUID> = []

    /// An editor with unsaved changes is on screen.
    var hasOpenEditor: Bool { !openEditors.isEmpty }

    /// Asks for the reset. Returns false, and changes nothing, while an
    /// editor is open.
    @discardableResult
    func requestFreshCapture() -> Bool {
        guard !hasOpenEditor else { return false }
        generation &+= 1
        return true
    }

    func editorDidAppear(_ id: UUID) { openEditors.insert(id) }
    func editorDidDisappear(_ id: UUID) { openEditors.remove(id) }

    /// Quick Capture resets only for the control (and widgets), which launch
    /// with the widget source; Shortcuts and capture links keep what's open.
    nonisolated static func quickCaptureResets(source: CaptureSource?) -> Bool {
        source == .widget
    }
}

private struct KeepsOpenOnFreshCapture: ViewModifier {
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { FreshCaptureLaunchRouter.shared.editorDidAppear(id) }
            .onDisappear { FreshCaptureLaunchRouter.shared.editorDidDisappear(id) }
    }
}

extension View {
    /// Marks an editor with unsaved changes (Save / Cancel): while it is on
    /// screen, a Quick Capture or control launch leaves navigation alone.
    func keepsOpenOnFreshCapture() -> some View {
        modifier(KeepsOpenOnFreshCapture())
    }
}
