import SwiftUI
import VoxboardShared

/// Holds the free-notes gate around the app: feeds `FreeNotesCoordinator` its
/// app-level inputs and renders its outputs. Unfinished onboarding replaces the
/// app as before; with no free notes left the required plans are a layer over
/// Capture, which stays mounted and keeps its own load, once no note is being
/// written. Extracted from `VoxboardApp` so app-hosted tests mount the real thing.
struct FreeNotesRootView<Content: View, Plans: View>: View {
    let coordinator: FreeNotesCoordinator
    let usage: UsageTracker
    let model: QuickCaptureViewModel
    let introductionCompleted: Bool
    let releaseNotesOpen: Bool
    @ViewBuilder let content: () -> Content
    @ViewBuilder let plans: () -> Plans

    /// A draft that was started while a free note was left keeps the note open past the last one.
    @State private var draftStartedWithFreeNote = false
    @Environment(\.scenePhase) private var scenePhase

    private var appInputs: FreeNotesInputs {
        .app(
            usage: usage, introductionCompleted: introductionCompleted, model: model,
            draftStartedWithFreeNote: draftStartedWithFreeNote, releaseNotesOpen: releaseNotesOpen
        )
    }

    var body: some View {
        Group {
            if coordinator.replacesApp {
                plans()
            } else {
                ZStack {
                    content()
                        .allowsHitTesting(!coordinator.coversCapture)
                        .accessibilityHidden(coordinator.coversCapture)
                    if coordinator.showsNeutral {
                        // Relaunch with no free notes left: wait for Capture's load to restore an open note.
                        Color(uiColor: .systemBackground)
                            .ignoresSafeArea()
                            .accessibilityIdentifier("free_notes_restoring")
                            .task {
                                // A load that never reports must not leave this up for good.
                                try? await Task.sleep(for: .seconds(8))
                                coordinator.update { $0.initialLoadFinished = true }
                            }
                    } else if coordinator.showsRequiredPlans {
                        plans().background(Color(uiColor: .systemBackground).ignoresSafeArea())
                    }
                }
                .onChange(of: coordinator.coversCapture) { _, covered in
                    if covered {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
        }
        .onAppear { coordinator.update { $0.applyApp(appInputs) } }
        .onChange(of: appInputs) { _, inputs in coordinator.update { $0.applyApp(inputs) } }
        .onChange(of: model.hasDurableCaptureContent) { _, hasContent in
            draftStartedWithFreeNote = hasContent && usage.hasFreeNotesRemaining
        }
        .onChange(of: scenePhase) { _, phase in
            // Foregrounding re-checks a held offer.
            if phase == .active { coordinator.reevaluateOffer() }
        }
        .environment(\.freeNotesCoordinator, coordinator)
    }
}
