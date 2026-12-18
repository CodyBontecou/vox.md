"""Source registration guard; runtime delivery is covered by app-hosted tests."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]


class DraftRecordingActionRegistrationTests(unittest.TestCase):
    def test_running_app_observes_published_recording_requests(self):
        app = (ROOT / "Voxboard/VoxboardApp.swift").read_text()
        self.assertIn("for: PendingQuickRecordingRequest.didPersistNotification", app)
        observer = app.split("for: PendingQuickRecordingRequest.didPersistNotification", 1)[1]
        self.assertIn("consumePendingWidgetRecordIfNeeded()", observer.split(".onOpenURL", 1)[0])

    def test_record_audio_is_the_only_recording_shortcut(self):
        provider = (ROOT / "Voxboard/VoxboardShortcutsProvider.swift").read_text()
        self.assertIn("intent: OpenVoxboardRecordIntent()", provider)
        self.assertNotIn("RecordToDraftIntent", provider)
        self.assertNotIn('shortTitle: "Record to Draft"', provider)
        self.assertFalse((ROOT / "Voxboard/RecordToDraftIntent.swift").exists())

    def test_existing_record_control_owns_draft_configuration(self):
        bundle = (ROOT / "Voxboard Widget/VoxboardWidgetBundle.swift").read_text()
        control = (ROOT / "Voxboard Widget/VoxboardRecordControl.swift").read_text()
        provider = (ROOT / "Voxboard/VoxboardRecordingControlProvider.swift").read_text()
        project = (ROOT / "Voxboard.xcodeproj/project.pbxproj").read_text()
        self.assertIn("VoxboardRecordControl()", bundle)
        self.assertNotIn("VoxboardDraftRecordingControl", bundle)
        self.assertFalse((ROOT / "Voxboard Widget/VoxboardDraftRecordingControl.swift").exists())
        self.assertIn("ControlWidgetButton(action: state.action)", control)
        self.assertIn("delivery: delivery, attachAudio: attachAudio", provider)
        self.assertIn("promptsForUserConfiguration()", control)
        self.assertIn("AppConstants.lockScreenQuickRecordEnabled", provider)
        self.assertNotIn("RecordToDraftIntent.swift", project)
        self.assertIn("PendingQuickRecordingRequest.swift,", project)

    def test_foreground_draft_intent_preserves_quick_record_safety_gate(self):
        intent = (ROOT / "Voxboard/OpenVoxboardRecordingActionIntent.swift").read_text()
        self.assertIn("static var openAppWhenRun: Bool = true", intent)
        self.assertIn(".foreground(.immediate)", intent)
        self.assertIn("guard AppConstants.lockScreenQuickRecordEnabled", intent)
        self.assertIn("draftAttachAudio: delivery == .draft ? attachAudio : nil", intent)
        self.assertNotIn("ToggleVoxboardRecordingIntent", intent)

    def test_pending_launch_starts_recorder_without_switching_or_sending_draft(self):
        view = (ROOT / "Voxboard/Views/QuickCaptureView.swift").read_text()
        start = view.index("    private func consumePendingWidgetRecordIfNeeded()")
        end = view.index("    private func handleRecorderNeedsUnlock", start)
        handler = view[start:end]
        self.assertIn("PendingQuickRecordingRequest.consume()", handler)
        self.assertIn("await viewModel.load()", handler)
        # Draft launches still never record into a busy composer, but wait for
        # it instead of prompting "Finish the current recording…" (#115).
        self.assertIn("isComposerAvailable: { viewModel.canChangeCaptureRoute }", handler)
        self.assertNotIn("requireCaptureRouteAvailable", handler)
        self.assertIn("persistentRecorder.startOneShotInAppSegment(", handler)
        self.assertIn("completionMode: request.completionMode(flowID: selection.flowID)", handler)
        self.assertIn("draftRequestID: request.draftRequestID(in: viewModel.draft)", handler)
        self.assertIn("origin: .quickRecord", handler)
        self.assertNotIn("selectFlow(", handler)
        self.assertNotIn("submit(", handler)
        self.assertNotIn("externallyRequestedVoiceRecordingMode", handler)

    def test_draft_launch_waits_for_composer_before_recording(self):
        launch = (ROOT / "Voxboard/WidgetRecordingLaunch.swift").read_text()
        perform = launch.split("static func perform(", 1)[1].split("private static func waitForComposer", 1)[0]
        draft = perform.split("if isDraft {", 1)[1]
        self.assertIn("guard await waitForComposer(effects) else { return .cancelled }", draft)
        self.assertLess(draft.index("waitForComposer(effects)"), draft.index("effects.start()"))
        # "Add to Draft" keeps its review step: no path records outside the draft.
        self.assertNotIn("runVox", launch)
        self.assertNotIn("WithoutComposer", launch)
        self.assertNotIn("requireCaptureRouteAvailable", launch)

    def test_draft_launch_waiting_text_is_an_existing_translated_string(self):
        import json
        view = (ROOT / "Voxboard/Views/QuickCaptureView.swift").read_text()
        banner = (ROOT / "Voxboard/Capture/WidgetRecordLaunchWaitingBanner.swift").read_text()
        text = "Saving the recording to your durable draft…"
        self.assertIn("WidgetRecordLaunchWaitingBanner { widgetRecordLaunches.cancel() }", view)
        self.assertIn(f'Text("{text}")', banner)
        self.assertIn('Button("Cancel", action: cancel)', banner)
        catalog = json.loads((ROOT / "Voxboard/Localizable.xcstrings").read_text())
        # Every language the app ships (the project's knownRegions, minus
        # Base) must have it. Languages the i18n train adds to the catalog
        # before they ship are allowed: a fixed count of 23 failed i18n
        # PRs #387 and #399 with 24 != 23.
        project = (ROOT / "Voxboard.xcodeproj/project.pbxproj").read_text()
        regions = project.split("knownRegions = (", 1)[1].split(");", 1)[0]
        shipped = {r.strip().strip('"') for r in regions.split(",") if r.strip()} - {"Base"}
        self.assertGreaterEqual(len(shipped), 23)
        localizations = catalog["strings"][text]["localizations"]
        self.assertLessEqual(shipped, set(localizations))
        for locale, entry in localizations.items():
            self.assertEqual(entry["stringUnit"]["state"], "translated", locale)
        self.assertLessEqual(shipped, set(catalog["strings"]["Cancel"]["localizations"]))

    def test_draft_event_sink_has_no_delivery_api(self):
        sink = (ROOT / "Voxboard/QuickRecordingDraftRouting.swift").read_text()
        self.assertIn("stageRecordedAudio", sink)
        self.assertIn("appendRecordedTranscript", sink)
        self.assertNotIn(".submit(", sink)
        self.assertNotIn("TranscriptFileExporter", sink)
        self.assertNotIn("TranscriptURLDeliverer", sink)


if __name__ == "__main__":
    unittest.main()
