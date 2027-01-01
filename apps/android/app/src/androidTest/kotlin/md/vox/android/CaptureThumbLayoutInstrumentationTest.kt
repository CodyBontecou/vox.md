package md.vox.android

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.material3.Surface
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import md.vox.android.capturedomain.CaptureDestination
import md.vox.android.capturedomain.CaptureDraft
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CapturePresetCollection
import md.vox.android.capturedomain.VoiceRecordingResult
import md.vox.android.platformservices.LiveSpeechPhase
import md.vox.android.platformservices.LiveSpeechState
import md.vox.android.platformservices.RecordingPhase
import md.vox.android.platformservices.RecordingStatus
import md.vox.android.ui.CaptureUiState
import md.vox.android.ui.VoxTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The phone thumb layout (iOS #239…#403): one rail of routes and actions on the Route Rail
 * edge, Speak round in that bottom corner, left- and right-hand modes, and rail buttons
 * that move or leave the rail on a long press.
 */
@RunWith(AndroidJUnit4::class)
class CaptureThumbLayoutInstrumentationTest {
    @get:Rule
    val compose = createComposeRule()

    private fun preset(id: String, name: String, isEnabled: Boolean = true) = CapturePreset(
        id = id,
        name = name,
        symbol = "square.and.pencil",
        revision = 1,
        logicalFolder = "Inbox",
        noteNameTemplate = "{timestamp}",
        metadataFields = emptyList(),
        isEnabled = isEnabled,
    )

    private val active = preset("11111111-1111-4111-8111-111111111111", "Default")
    private val inbox = preset("22222222-2222-4222-8222-222222222222", "Inbox")
    private val disabled = preset("44444444-4444-4444-8444-444444444444", "Travel", isEnabled = false)
    private val collection = CapturePresetCollection(active.id, listOf(active, inbox, disabled))
    private val sessionID = "99999999-9999-4999-8999-999999999999"
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext

    // Device preferences: every test starts and ends with the defaults (thumb on, right hand).
    @Before
    @After
    fun defaults() {
        compose.runOnUiThread {
            CaptureThumbLayout.set(context, CaptureThumbLayout.DEFAULT_VALUE)
            CaptureRouteRail.set(context, CaptureRouteRailPlacement.OFF)
            CaptureThumbRailButtons.set(context, CaptureThumbRailLayout.DEFAULT)
            CaptureButtonLabels.set(context, CaptureButtonLabelSettings())
        }
    }

    private fun render(
        draftText: String = "Draft text",
        recording: androidx.compose.runtime.MutableState<RecordingStatus> =
            mutableStateOf(RecordingStatus(phase = RecordingPhase.IDLE)),
        speech: androidx.compose.runtime.MutableState<LiveSpeechState?> = mutableStateOf(null),
        onSelectPreset: (String) -> Unit = {},
        openPresets: () -> Unit = {},
        cancelRecording: () -> Unit = {},
        discardRecording: (() -> Unit)? = null,
        startRecording: () -> Unit = {},
        onNewNote: () -> Unit = {},
        openSettings: () -> Unit = {},
        activityBadge: Int = 0,
    ) {
        compose.setContent {
            VoxTheme {
                Box(Modifier.requiredSize(400.dp, 800.dp)) {
                    Surface {
                        CaptureScreen(
                            state = CaptureUiState(
                                isLoading = false,
                                destination = CaptureDestination("local", "Test Vault", "content://vault/root"),
                                draft = CaptureDraft(draftText, null, 0L),
                                presetCollection = collection,
                            ),
                            recordingStatus = recording.value,
                            recordingTranscription = null,
                            liveSpeech = speech.value,
                            onSubmit = { _, _, _ -> },
                            onSubmitRecording = { _, _, _, _, _, _, _ -> },
                            onDraftChanged = { _, _ -> },
                            onEntryTemplateSelected = {},
                            routePresets = collection.presets.filter { it.isEnabled },
                            onSelectPreset = onSelectPreset,
                            addDraftAttachment = { _, _, _, _ -> },
                            removeDraftAttachment = {},
                            presentNotice = {},
                            persistLocationUnavailableBehavior = { _, _ -> },
                            consumeAcceptedCapture = {},
                            consumeExternalDraft = {},
                            openHistory = {},
                            openSettings = openSettings,
                            openActivity = {},
                            activityBadge = activityBadge,
                            openFiles = {},
                            openPresets = openPresets,
                            startRecording = startRecording,
                            onNewNote = onNewNote,
                            pauseRecording = {},
                            resumeRecording = {},
                            stopRecording = {},
                            cancelRecording = cancelRecording,
                            discardRecording = discardRecording ?: cancelRecording,
                            dismissRecording = {},
                            processRecording = {},
                            cancelRecordingProcessing = {},
                            markRecordingAdded = {},
                            exportRecordingAudio = { null },
                            frozenRecordingPreset = { null },
                            requestEditorFocus = false,
                        )
                    }
                }
            }
        }
    }

    private fun centreX(tag: String): Float {
        val bounds = compose.onNodeWithTag(tag).getBoundsInRoot()
        return ((bounds.left + bounds.right) / 2).value
    }

    private val screenMiddle: Float
        get() = compose.onRoot().getBoundsInRoot().let { ((it.left + it.right) / 2).value }

    @Test
    fun restingRailHoldsRoutesAndActionsAndTheHeaderIsGone() {
        render()
        compose.onNodeWithTag("capture-thumb-rail").assertExists()
        compose.onNodeWithTag("capture-route-rail").assertExists()
        compose.onNodeWithTag("capture-route-rail-selected").assertIsSelected()
        for (tag in listOf("markdown-mode-toggle", "capture-settings", "capture-activity", "capture-files", "capture-add-media", "live-note-new")) {
            compose.onNodeWithTag(tag).assertExists()
        }
        // No route pills in the header and no quick-actions row at rest (#403).
        compose.onNodeWithTag("capture-route-pills").assertDoesNotExist()
        compose.onNodeWithTag("capture-preset-selector").assertDoesNotExist()
        compose.onNodeWithTag("capture-quick-actions-more").assertDoesNotExist()
        // Speak and Record new sit together in the corner.
        compose.onNodeWithTag("capture-speak").assertExists()
        compose.onNodeWithTag("capture-speak-record-new-note").assertExists()
    }

    @Test
    fun railTileSwitchesRoutes() {
        var selected: String? = null
        render(onSelectPreset = { selected = it })
        compose.onNodeWithTag("capture-route-rail-selected").performClick()
        compose.runOnIdle { assertEquals(null, selected) }
        compose.onNodeWithTag("capture-route-rail-${inbox.id}").performClick()
        compose.runOnIdle { assertEquals(inbox.id, selected) }
    }

    @Test
    fun rightHandPutsTheRailAndSpeakOnTheRight() {
        render()
        assertTrue(centreX("capture-thumb-rail") > screenMiddle)
        assertTrue(centreX("capture-speak") > screenMiddle)
        // Record new is beside Speak, on the inside.
        assertTrue(centreX("capture-speak-record-new-note") < centreX("capture-speak"))
    }

    @Test
    fun leftHandMirrorsTheRailAndSpeak() {
        compose.runOnUiThread { CaptureRouteRail.set(context, CaptureRouteRailPlacement.LEFT) }
        render()
        assertTrue(centreX("capture-thumb-rail-left") < screenMiddle)
        assertTrue(centreX("capture-speak") < screenMiddle)
        assertTrue(centreX("capture-speak-record-new-note") > centreX("capture-speak"))
    }

    @Test
    fun speakRecordsAndRecordNewLeavesTheNoteFirst() {
        var started = 0
        var newNotes = 0
        render(startRecording = { started += 1 }, onNewNote = { newNotes += 1 })
        compose.onNodeWithTag("capture-speak-record-new-note").performClick()
        compose.runOnIdle {
            assertEquals(1, newNotes)
            assertEquals(0, started)
        }
        compose.onNodeWithTag("capture-speak").performClick()
        compose.runOnIdle { assertEquals(1, started) }
    }

    @Test
    fun longPressRemovesARailButtonAndSettingsStays() {
        render()
        compose.onNodeWithTag("capture-files").performTouchInput { longClick() }
        compose.onNodeWithTag("capture-rail-button-move-up").assertExists()
        compose.onNodeWithTag("capture-rail-button-remove").performClick()
        compose.onNodeWithTag("capture-files").assertDoesNotExist()
        compose.runOnIdle {
            assertEquals(listOf(CaptureThumbRailButton.FILES), CaptureThumbRailButtons.read(context).removed)
        }

        compose.onNodeWithTag("capture-settings").performTouchInput { longClick() }
        compose.onNodeWithTag("capture-rail-button-move-down").assertExists()
        compose.onNodeWithTag("capture-rail-button-remove").assertDoesNotExist()
    }

    @Test
    fun longPressMoveDownReordersTheRail() {
        render()
        val formatAbove = compose.onNodeWithTag("markdown-mode-toggle").getBoundsInRoot().top <
            compose.onNodeWithTag("capture-settings").getBoundsInRoot().top
        assertTrue(formatAbove)
        compose.onNodeWithTag("markdown-mode-toggle").performTouchInput { longClick() }
        compose.onNodeWithTag("capture-rail-button-move-down").performClick()
        compose.waitForIdle()
        assertTrue(
            compose.onNodeWithTag("markdown-mode-toggle").getBoundsInRoot().top >
                compose.onNodeWithTag("capture-settings").getBoundsInRoot().top,
        )
    }

    @Test
    fun captionsShowByDefaultAndFollowTheSettings() {
        render()
        compose.onNodeWithText("Speak").assertExists()
        compose.onNodeWithText("Record new").assertExists()
        compose.onNodeWithText("Files").assertExists()
        compose.runOnUiThread { CaptureButtonLabels.set(context, CaptureButtonLabelSettings(hidden = setOf(CaptureButtonLabel.FILES))) }
        compose.onNodeWithText("Files").assertDoesNotExist()
        compose.onNodeWithText("Speak").assertExists()
        compose.runOnUiThread { CaptureButtonLabels.set(context, CaptureButtonLabelSettings(showsLabels = false)) }
        compose.onNodeWithText("Speak").assertDoesNotExist()
    }

    @Test
    fun leftHandRecordingDockPutsStopInSpeaksCorner() {
        compose.runOnUiThread { CaptureRouteRail.set(context, CaptureRouteRailPlacement.LEFT) }
        val recording = mutableStateOf(RecordingStatus(sessionID = sessionID, phase = RecordingPhase.RECORDING))
        render(recording = recording)
        compose.onNodeWithTag("capture-recording-controls-stop-left").assertExists()
        assertTrue(centreX("capture-recording-stop") < centreX("capture-recording-discard"))
        // While recording the rail keeps Attach, and New note waits.
        compose.onNodeWithTag("capture-settings").assertDoesNotExist()
        compose.onNodeWithTag("capture-add-media").assertExists()
        compose.onNodeWithTag("live-note-new").assertIsNotEnabled()
    }

    @Test
    fun rightHandRecordingDockKeepsStopOnTheRight() {
        val recording = mutableStateOf(RecordingStatus(sessionID = sessionID, phase = RecordingPhase.RECORDING))
        render(recording = recording)
        assertTrue(centreX("capture-recording-stop") > centreX("capture-recording-discard"))
    }

    @Test
    fun thumbOffRestoresTheClassicHeader() {
        compose.runOnUiThread { CaptureThumbLayout.set(context, false) }
        render()
        compose.onNodeWithTag("capture-thumb-rail").assertDoesNotExist()
        compose.onNodeWithTag("capture-thumb-rail-left").assertDoesNotExist()
        compose.onNodeWithTag("capture-preset-selector").assertExists()
        compose.onNodeWithTag("capture-quick-actions-more").assertExists()
    }
    private fun renderDock(stopOnLeft: Boolean?, hideKeyboard: (() -> Unit)?) {
        compose.setContent {
            VoxTheme {
                Box(Modifier.requiredSize(400.dp, 300.dp)) {
                    CaptureLiveRecordingDock(
                        status = RecordingStatus(sessionID = sessionID, phase = RecordingPhase.RECORDING),
                        liveSpeech = null,
                        recordingResult = VoiceRecordingResult.ADD_TO_DRAFT,
                        setRecordingResult = {},
                        discard = {},
                        stop = {},
                        pause = {},
                        resume = {},
                        markMoment = {},
                        addTask = {},
                        stopOnLeft = stopOnLeft,
                        hideKeyboard = hideKeyboard,
                    )
                }
            }
        }
    }

    @Test
    fun recordingDockHidesTheKeyboardFromStopsSide() {
        var hidden = 0
        renderDock(stopOnLeft = true, hideKeyboard = { hidden++ })
        assertTrue(centreX("capture-recording-hide-keyboard") < screenMiddle)
        compose.onNodeWithTag("capture-recording-hide-keyboard").performClick()
        assertEquals(1, hidden)
    }

    @Test
    fun recordingDockHideKeyboardSitsRightForTheRightHandAndGoesWithTheKeyboard() {
        val keyboardUp = mutableStateOf(true)
        compose.setContent {
            VoxTheme {
                Box(Modifier.requiredSize(400.dp, 300.dp)) {
                    CaptureLiveRecordingDock(
                        status = RecordingStatus(sessionID = sessionID, phase = RecordingPhase.RECORDING),
                        liveSpeech = null,
                        recordingResult = VoiceRecordingResult.ADD_TO_DRAFT,
                        setRecordingResult = {},
                        discard = {},
                        stop = {},
                        pause = {},
                        resume = {},
                        markMoment = {},
                        addTask = {},
                        stopOnLeft = false,
                        hideKeyboard = if (keyboardUp.value) ({}) else null,
                    )
                }
            }
        }
        assertTrue(centreX("capture-recording-hide-keyboard") > screenMiddle)
        keyboardUp.value = false
        compose.onNodeWithTag("capture-recording-hide-keyboard").assertDoesNotExist()
    }
}
