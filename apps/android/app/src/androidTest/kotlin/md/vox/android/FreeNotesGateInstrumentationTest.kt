package md.vox.android

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.LocalActivityResultRegistryOwner
import androidx.activity.result.ActivityResultRegistry
import androidx.activity.result.ActivityResultRegistryOwner
import androidx.activity.result.contract.ActivityResultContract
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.core.app.ActivityOptionsCompat
import md.vox.android.capturedomain.CaptureAttachment
import md.vox.android.capturedomain.CaptureDraft
import md.vox.android.capturedomain.LiveNoteSession
import md.vox.android.platformservices.RecordingPhase
import md.vox.android.platformservices.RecordingStatus
import md.vox.android.ui.CaptureUiState
import md.vox.android.ui.VoxTheme
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

/**
 * The real Capture screen behind the free notes gate, wired as in `VoxApp`: what the camera, a
 * picker or the scanner brings back always lands in the open note, recreated activity or not.
 */
class FreeNotesGateInstrumentationTest {
    @get:Rule val compose = createComposeRule()

    private val registry = TestRegistry()
    private val attached = mutableListOf<String>()
    private var used by mutableStateOf<Int?>(2)
    private var state by mutableStateOf(CaptureUiState(isLoading = false, isLiveNoteRestored = true))
    private lateinit var restoration: StateRestorationTester

    @Test fun aPickedFileReachesTheLastFreeNoteAfterRecreation() {
        show()
        launch("capture-attach-file")
        finishLastNoteAndRecreate()
        assertCaptureIsOpen()
        val uri = Uri.parse("content://qa/report.pdf")
        registry.answer(Intent().apply { clipData = ClipData.newRawUri(null, uri) })
        compose.runOnIdle { assertEquals(listOf(uri.toString()), attached) }
        assertGateAppearsOnlyOnceTheResultIsSaved()
    }

    @Test fun aCameraPhotoReachesTheLastFreeNoteAfterRecreation() {
        show()
        launch("capture-attach-camera")
        finishLastNoteAndRecreate()
        assertCaptureIsOpen()
        registry.answer(Intent())
        compose.runOnIdle { assertEquals(1, attached.size) }
        assertGateAppearsOnlyOnceTheResultIsSaved()
    }

    /** Google's scanner is not on the emulator, so its contract is launched directly. */
    @Test fun aScanReachesTheLastFreeNoteAfterRecreation() {
        val scans = mutableListOf<Int>()
        lateinit var scan: () -> Unit
        show { onAwaitsInput ->
            val scanner = rememberCaptureInputLauncher(ActivityResultContracts.StartActivityForResult(), onAwaitsInput) { scans += it.resultCode }
            SideEffect { scan = { scanner.launch(Intent("scan")) } }
        }
        compose.runOnIdle { scan() }
        finishLastNoteAndRecreate()
        assertCaptureIsOpen()
        registry.answer(Intent())
        // The pages are processed after the scanner closed.
        compose.runOnIdle { assertEquals(listOf(Activity.RESULT_OK), scans); state = state.copy(isProcessingScan = true) }
        assertCaptureIsOpen()
        compose.runOnIdle { state = state.copy(isProcessingScan = false) }
        compose.onNodeWithText(PLANS).assertExists()
    }

    @Test fun aCanceledPickerDoesNotKeepThePlansAway() {
        show()
        launch("capture-attach-file")
        compose.runOnIdle { used = 3 }
        assertCaptureIsOpen()
        registry.answer(null, Activity.RESULT_CANCELED)
        compose.onNodeWithText(PLANS).assertExists()
        assertTrue(attached.isEmpty())
    }

    @Test fun thePlansAppearOnTheNextNewNoteAfterTheThird() {
        state = state.copy(liveNote = LiveNoteSession(localText = "The third note", isWriting = true))
        show()
        compose.runOnIdle { used = 3 }
        assertCaptureIsOpen()
        restoration.emulateSavedInstanceStateRestore()
        assertCaptureIsOpen()
        // New, or closing the note, empties Capture.
        compose.runOnIdle { state = state.copy(liveNote = LiveNoteSession()) }
        compose.onNodeWithText(PLANS).assertExists()
        compose.onNodeWithTag("capture-editor").assertDoesNotExist()
    }

    @Test fun aColdStartWaitsForTheSavedNoteBeforeShowingThePlans() {
        used = 3
        state = state.copy(isLiveNoteRestored = false)
        show()
        assertCaptureIsOpen()
        compose.runOnIdle { state = state.copy(isLiveNoteRestored = true) }
        compose.onNodeWithText(PLANS).assertExists()
    }

    private fun assertGateAppearsOnlyOnceTheResultIsSaved() {
        // The copy into the note is still running, then waits in the composer.
        compose.runOnIdle { assertTrue(state.isAttaching) }
        assertCaptureIsOpen()
        compose.runOnIdle {
            val file = CaptureAttachment("a", "report.pdf", "report.pdf", "application/pdf", 1, "0".repeat(64))
            state = state.copy(isAttaching = false, draft = CaptureDraft("", null, 0, attachments = listOf(file)))
        }
        assertCaptureIsOpen()
        compose.runOnIdle { state = state.copy(draft = CaptureDraft("", null, 0)) }
        compose.onNodeWithText(PLANS).assertExists()
    }

    private fun assertCaptureIsOpen() {
        compose.onNodeWithTag("capture-editor").assertExists()
        compose.onNodeWithText(PLANS).assertDoesNotExist()
    }

    /** While the other screen is open, the third note is saved and Android recreates the activity. */
    private fun finishLastNoteAndRecreate() {
        compose.runOnIdle { used = 3 }
        restoration.emulateSavedInstanceStateRestore()
    }

    private fun launch(tool: String) {
        compose.onNodeWithTag("capture-add-media").performClick()
        compose.onNodeWithTag(tool).performScrollTo().performClick()
        compose.waitUntil(5_000) { registry.requestCode != 0 }
    }

    private fun show(extra: @Composable (onAwaitsInput: (Boolean) -> Unit) -> Unit = {}) {
        val owner = object : ActivityResultRegistryOwner { override val activityResultRegistry = registry }
        restoration = StateRestorationTester(compose)
        restoration.setContent {
            CompositionLocalProvider(LocalActivityResultRegistryOwner provides owner) {
                VoxTheme {
                    var startedWithFreeNote by rememberSaveable { mutableStateOf(false) }
                    val gate = rememberFreeNotesCaptureGate(
                        FreeNotes(used, isEligible = true), state, isRecordingOrSending = false,
                        startedWithFreeNote, { startedWithFreeNote = it },
                    )
                    if (gate.isShown) Text(PLANS) else {
                        extra(gate.onAwaitsInput)
                        Capture(gate)
                    }
                }
            }
        }
    }

    @Composable private fun Capture(gate: FreeNotesCaptureGate) = CaptureScreen(
        state = state,
        recordingStatus = RecordingStatus(phase = RecordingPhase.IDLE),
        recordingTranscription = null,
        liveSpeech = null,
        onSubmit = { _, _, _ -> },
        onSubmitRecording = { _, _, _, _, _, _, _ -> },
        onDraftChanged = { _, _ -> },
        onEntryTemplateSelected = {},
        // As CaptureViewModel.addDraftAttachment: busy until the copy is in the note.
        addDraftAttachment = { uri, _, _, _ -> attached += uri; state = state.copy(isAttaching = true) },
        removeDraftAttachment = {},
        presentNotice = {},
        persistLocationUnavailableBehavior = { _, _ -> },
        consumeAcceptedCapture = {},
        consumeExternalDraft = {},
        openHistory = {},
        openSettings = {},
        openPresets = {},
        startRecording = {},
        pauseRecording = {},
        resumeRecording = {},
        stopRecording = {},
        cancelRecording = {},
        dismissRecording = {},
        processRecording = {},
        cancelRecordingProcessing = {},
        markRecordingAdded = {},
        exportRecordingAudio = { null },
        frozenRecordingPreset = { null },
        requestEditorFocus = false,
        onAwaitsInput = gate.onAwaitsInput,
        onReadsImageText = gate.onReadsImageText,
    )

    /** Keeps the request open across recreation, as the system does. */
    private inner class TestRegistry : ActivityResultRegistry() {
        var requestCode = 0
        override fun <I, O> onLaunch(requestCode: Int, contract: ActivityResultContract<I, O>, input: I, options: ActivityOptionsCompat?) {
            this.requestCode = requestCode
        }
        fun answer(data: Intent?, resultCode: Int = Activity.RESULT_OK) {
            compose.runOnIdle { dispatchResult(requestCode, resultCode, data) }
        }
    }

    private companion object { const val PLANS = "The plans" }
}
