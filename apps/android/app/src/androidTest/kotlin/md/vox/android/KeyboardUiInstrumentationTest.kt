package md.vox.android

import android.Manifest
import android.accessibilityservice.AccessibilityServiceInfo
import android.content.Context
import android.os.SystemClock
import android.provider.DocumentsContract
import android.view.accessibility.AccessibilityNodeInfo
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.util.UUID
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import md.vox.android.capturedomain.CaptureLocationOutcome
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CaptureRepository
import md.vox.android.capturedomain.CaptureState
import md.vox.android.capturedomain.CaptureSubmitResult
import md.vox.android.capturedomain.VoiceRecordingResult
import md.vox.android.platformservices.AudioCaptureClient
import md.vox.android.platformservices.RecordingPhase
import md.vox.android.platformservices.RecordingStatusRegistry
import md.vox.android.platformservices.RecordingTranscriptionClient
import md.vox.android.platformservices.RecordingTranscriptionPhase
import md.vox.android.platformservices.SpeechModelInstallPhase
import md.vox.android.platformservices.SpeechModelManager
import md.vox.android.platformservices.SpeechModelSelectionMode
import md.vox.android.platformservices.UnlimitedAccessRegistry
import md.vox.android.platformservices.VocabularyTranscriptionClient
import md.vox.android.ui.CaptureViewModel
import md.vox.android.ui.VoxTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class KeyboardUiInstrumentationTest {
    @get:Rule val paidAccess = PaidAccessRule()

    @get:Rule
    val compose = createComposeRule()

    @Test
    fun voxImeTypesAndExposesLocalVoiceCaptureState() {
        withVoxKeyboard { field ->
            clickNode(description = "v")
            clickNode(description = "o")
            clickNode(description = "x")
            compose.runOnIdle { assertEquals("vox", field.value.text) }

            val voice = awaitNode(description = "Start voice typing")
            assertTrue(voice.performAction(AccessibilityNodeInfo.ACTION_CLICK))
            val status = awaitNode(description = "Voice status") { node ->
                node.text?.toString()?.let { it.isNotBlank() && it != "On-device voice" } == true
            }
            assertNotEquals("On-device voice", status.text?.toString())
        }
    }

    /** Dictation is part of the paid plans; typing with the keyboard is not. */
    @Test
    fun withoutAPlanVoiceTypingPointsToTheAppAndTypingStillWorks() {
        UnlimitedAccessRegistry.update(hasUnlimitedAccess = false)
        withVoxKeyboard { field ->
            clickNode(description = "v")
            compose.runOnIdle { assertEquals("v", field.value.text) }
            clickNode("Start voice typing")
            awaitNode("Voice status") { it.text?.toString() == "Open Vox.md to choose a plan and begin recording" }
            assertFalse(RecordingStatusRegistry.status.value.isActive)
        }
    }

    /**
     * Everything is real (keyboard, recorder, delivery worker, vault write) except the words: the
     * emulator's microphone is silent, so the transcript is put in place while the take records.
     */
    @Test
    fun dictationSentToInboxWritesANoteThereAndNothingIntoTheField() {
        withRoutes { repository, inbox, _ ->
            withStubSpeechModel {
                withVoxKeyboard { field ->
                    clickNode("Send to Inbox")
                    awaitNode("Send to Inbox") { it.isSelected }
                    clickNode("Start voice typing")
                    val sessionID = awaitRecordingID()
                    val transcription = RecordingTranscriptionClient.get(targetContext)
                    try {
                        writeTranscript(sessionID, "Buy oat milk on the way home.")
                        transcription.reload()
                        // The take keeps the destination it started with.
                        clickNode("Type here")
                        awaitNode("Type here") { it.isSelected }
                        clickNode("Stop voice typing")
                        awaitNode("Voice status", timeoutMillis = 30_000) { it.text?.toString() == "Sent to Inbox" }

                        assertEquals(inbox, AudioCaptureClient(targetContext).frozenPreset(sessionID))
                        assertEquals(listOf("Inbox/keyboard-$sessionID.md"), vaultFiles())
                        // Pins the bytes the vault gets for a plain Route.
                        assertEquals("Buy oat milk on the way home.\n", File(vault, vaultFiles().single()).readText())
                        compose.runOnIdle { assertEquals("", field.value.text) }
                        assertNull(PendingVoiceTextStore.read(targetContext))
                        assertEquals(CaptureState.COMPLETED, runBlocking { repository.history() }.single { it.requestID == sessionID }.state)
                        assertTrue(transcription.states.value.getValue(sessionID).addedToDraft)
                        assertEquals(KeyboardDestination.TYPE_HERE, KeyboardDestinationStore.read(targetContext))
                    } finally {
                        transcription.clear(sessionID)
                        AudioCaptureClient(targetContext).deleteRecording(sessionID)
                    }
                }
            }
        }
    }

    @Test
    fun openCaptureScreenThatAddsToTheDraftLeavesARouteTakeAlone() =
        routeTakeIsWrittenOnceWhileCaptureIsOpen(VoiceRecordingResult.ADD_TO_DRAFT)

    @Test
    fun openCaptureScreenThatSendsImmediatelyLeavesARouteTakeAlone() =
        routeTakeIsWrittenOnceWhileCaptureIsOpen(VoiceRecordingResult.SEND_IMMEDIATELY)

    /** The whole app is composed below the field, wired to the same recorder and transcripts as the keyboard. */
    private fun routeTakeIsWrittenOnceWhileCaptureIsOpen(result: VoiceRecordingResult) {
        withRoutes { repository, _, _ ->
            val previousBar = runBlocking { repository.captureBarConfiguration() }
            runBlocking {
                repository.saveCaptureBarConfiguration(
                    previousBar.copy(voiceRecordingResult = result, confirmsVoiceNotesBeforeAdding = false),
                )
            }
            // First run and What's New would cover the keyboard.
            OnboardingPreferences.markCompleted(targetContext)
            VoxReleaseNotes.markSeen(targetContext, VoxReleaseNotes.currentVersion(targetContext))
            val root = (targetContext.applicationContext as VoxApplication).compositionRoot
            val capture = compose.runOnUiThread {
                CaptureViewModel.factory(repository, root.liveNoteStore, root.liveNoteStore, root.liveNoteStore)
                    .create(CaptureViewModel::class.java)
            }
            try {
                compose.waitUntil(10_000) { !capture.state.value.isLoading }
                assertEquals(result, capture.state.value.captureBar.voiceRecordingResult)
                val draftBefore = capture.state.value.draft.text
                withStubSpeechModel {
                    withVoxKeyboard(below = { VoxApp(capture, root.billingManager, null, {}) }) { field ->
                        compose.onNodeWithTag("capture-editor").assertExists()
                        compose.onNodeWithTag("keyboard-test-field").performClick()
                        clickNode("Send to Inbox")
                        awaitNode("Send to Inbox") { it.isSelected }
                        clickNode("Start voice typing")
                        val sessionID = awaitRecordingID()
                        val transcription = RecordingTranscriptionClient.get(targetContext)
                        try {
                            // Plain waiting: Capture's frames only run while the Compose clock does, and it
                            // closes the keyboard, which ends the take, as soon as it sees the recording.
                            val claims = KeyboardRouteClaims.get(targetContext).sessionIDs
                            val deadline = SystemClock.uptimeMillis() + 5_000
                            while (sessionID !in claims.value) {
                                assertTrue("the take was not claimed", SystemClock.uptimeMillis() < deadline)
                                SystemClock.sleep(20)
                            }
                            writeTranscript(sessionID, "Buy oat milk on the way home.")
                            transcription.reload()
                            // Capture now runs with the finished transcript before the worker has had it.
                            runCaptureFor(1_000)
                            AudioCaptureClient(targetContext).stop()
                            compose.waitUntil(30_000) {
                                runBlocking { repository.history() }.any { it.requestID == sessionID && it.state == CaptureState.COMPLETED }
                            }
                            // Longer than Capture's own insert, send and Live Note autosave take.
                            runCaptureFor(3_000)

                            compose.onNodeWithTag("capture-editor").assertExists()
                            assertEquals(listOf("Inbox/keyboard-$sessionID.md"), vaultFiles())
                            assertEquals(draftBefore, capture.state.value.draft.text)
                            assertEquals(draftBefore, runBlocking { repository.currentDraft() }.text)
                            assertFalse(capture.state.value.liveNote.isStarted)
                            compose.runOnIdle { assertEquals("", field.value.text) }
                        } finally {
                            transcription.clear(sessionID)
                            AudioCaptureClient(targetContext).deleteRecording(sessionID)
                            KeyboardRouteClaims.get(targetContext).release(sessionID)
                        }
                    }
                }
            } finally {
                runBlocking { repository.saveCaptureBarConfiguration(previousBar) }
            }
        }
    }

    private fun runCaptureFor(millis: Long) {
        val end = SystemClock.uptimeMillis() + millis
        compose.waitUntil(millis + 5_000) { SystemClock.uptimeMillis() >= end }
    }

    /** A take whose keyboard died is still finished, and Capture gets it back only when nothing was queued. */
    @Test
    fun claimIsResumedAfterTheKeyboardDiesAndReleasedWhenNothingWasQueued() {
        val claims = KeyboardRouteClaims.get(targetContext)
        val transcription = RecordingTranscriptionClient.get(targetContext)
        val audio = AudioCaptureClient(targetContext)
        val directory = File(targetContext.noBackupFilesDir, "recordings/$RECOVERY_SESSION_ID")
        fun awaitUnclaimed() = compose.waitUntil(15_000) { RECOVERY_SESSION_ID !in claims.sessionIDs.value }
        withRoutes { _, inbox, _ ->
            try {
                writeCompletedRecording(directory)
                assertTrue(audio.reassignPreset(RECOVERY_SESSION_ID, inbox))
                writeTranscript(RECOVERY_SESSION_ID, "", phase = "FAILED")
                transcription.reload()
                claims.claim(RECOVERY_SESSION_ID)
                claims.resume()
                awaitUnclaimed()
                assertEquals(emptyList<String>(), vaultFiles())

                writeTranscript(RECOVERY_SESSION_ID, "Still arrives")
                transcription.reload()
                claims.claim(RECOVERY_SESSION_ID)
                claims.resume()
                compose.waitUntil(15_000) { transcription.states.value.getValue(RECOVERY_SESSION_ID).addedToDraft }
                // The worker saves that state to disk after publishing it; deleting the take first would bring it back.
                assertEquals(
                    KeyboardRouteOutcome.DELIVERED,
                    runBlocking { KeyboardRouteDeliveryWorker.awaitOutcome(targetContext, RECOVERY_SESSION_ID) },
                )
                assertEquals(listOf("Inbox/keyboard-$RECOVERY_SESSION_ID.md"), vaultFiles())
                assertTrue(RECOVERY_SESSION_ID in claims.sessionIDs.value)
                // Settled: the next launch forgets it.
                claims.resume()
                awaitUnclaimed()
            } finally {
                claims.release(RECOVERY_SESSION_ID)
                transcription.clear(RECOVERY_SESSION_ID)
                audio.deleteRecording(RECOVERY_SESSION_ID)
            }
        }
    }

    @Test
    fun routePickerChangesTheRouteAndDeleteLastPhraseStopsAtTheSentence() {
        withRoutes { repository, _, work ->
            // Capture already open with the old Route, as when the keyboard is used in another app.
            val capture = compose.runOnUiThread {
                CaptureViewModel.factory(repository).create(CaptureViewModel::class.java)
            }
            compose.waitUntil(10_000) { capture.state.value.presetCollection != null }
            withVoxKeyboard(initialText = "First one. Second one") { field ->
                clickNode("Send to Inbox")
                awaitNode("Send to Inbox") { it.isSelected }
                assertEquals(KeyboardDestination.ROUTE, KeyboardDestinationStore.read(targetContext))
                // The second tap opens the picker.
                clickNode("Send to Inbox")
                clickNode("Work")
                awaitNode("Send to Work") { it.isSelected }
                val deadline = SystemClock.uptimeMillis() + 5_000
                while (runBlocking { repository.capturePresets() }.activePresetID != work.id) {
                    assertTrue("the picked Route was not selected", SystemClock.uptimeMillis() < deadline)
                    SystemClock.sleep(50)
                }
                compose.waitUntil(5_000) { capture.state.value.presetCollection?.activePresetID == work.id }

                clickNode("Delete last phrase")
                awaitField(field, "First one.")
                clickNode("Delete last phrase")
                awaitField(field, "")
            }
        }
    }

    @Test
    fun routeTakeThatCannotBeDeliveredKeepsItsRecordingAndReportsWhy() = runBlocking {
        val context = targetContext
        val audio = AudioCaptureClient(context)
        val transcription = RecordingTranscriptionClient.get(context)
        val production = (context.applicationContext as VoxApplication).compositionRoot.captureRepository
        val directory = File(context.noBackupFilesDir, "recordings/$RECOVERY_SESSION_ID")
        var result: CaptureSubmitResult = CaptureSubmitResult.DestinationRequired
        val submittedNames = mutableListOf<String>()
        val repository = object : CaptureRepository by production {
            override suspend fun submitRecording(
                text: String,
                url: String?,
                originRecordingID: String,
                audioContentUri: String?,
                audioDisplayName: String?,
                frozenPreset: CapturePreset,
                captureSource: String,
                locationOutcome: CaptureLocationOutcome,
            ): CaptureSubmitResult = result.also { submittedNames += frozenPreset.noteNameTemplate }
        }
        try {
            writeCompletedRecording(directory)
            assertTrue(audio.reassignPreset(RECOVERY_SESSION_ID, route("Inbox")))
            val vocabulary = VocabularyTranscriptionClient.get(context)
            writeTranscript(RECOVERY_SESSION_ID, "Keep me")
            transcription.reload()
            val delivery = KeyboardRouteDelivery(context, repository, audio, vocabulary)
            fun added() = transcription.states.value.getValue(RECOVERY_SESSION_ID).addedToDraft

            assertEquals(KeyboardRouteOutcome.DESTINATION_REQUIRED, delivery.deliver(RECOVERY_SESSION_ID))
            result = CaptureSubmitResult.InvalidInput("New captures and edits need Vox.md.")
            assertEquals(KeyboardRouteOutcome.ACCESS_ENDED, delivery.deliver(RECOVERY_SESSION_ID))
            result = CaptureSubmitResult.SavedForRetry(RECOVERY_SESSION_ID, "durability", durablySaved = false)
            assertNull(delivery.deliver(RECOVERY_SESSION_ID))
            // Not queued: Capture still offers the take, with its audio.
            assertFalse(added())
            assertTrue(File(directory, "chunk-000000.pcm").isFile)

            result = CaptureSubmitResult.LimitReached(RECOVERY_SESSION_ID)
            assertEquals(KeyboardRouteOutcome.LIMIT_REACHED, delivery.deliver(RECOVERY_SESSION_ID))
            assertTrue(added())
            assertEquals(List(4) { "keyboard-{id}.md" }, submittedNames)

            // A failed transcription never reaches the repository.
            writeTranscript(RECOVERY_SESSION_ID, "", phase = "FAILED")
            transcription.reload()
            vocabulary.states.first { it[RECOVERY_SESSION_ID]?.phase == RecordingTranscriptionPhase.FAILED }
            assertEquals(KeyboardRouteOutcome.NOT_SENT, delivery.deliver(RECOVERY_SESSION_ID))
            assertEquals(4, submittedNames.size)
        } finally {
            transcription.clear(RECOVERY_SESSION_ID)
            audio.deleteRecording(RECOVERY_SESSION_ID)
        }
    }

    @Test
    fun keyboardIpcFailurePreservesDurableAudioAndRecoverableText() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val directory = File(context.noBackupFilesDir, "recordings/$RECOVERY_SESSION_ID")
        val audioCapture = AudioCaptureClient(context)
        val transcription = VocabularyTranscriptionClient.get(context)
        try {
            writeCompletedRecording(directory)
            val before = ByteArrayOutputStream()
            assertTrue(audioCapture.exportWav(RECOVERY_SESSION_ID, before))

            assertTrue(
                !KeyboardVoiceCommitPolicy.commitOrPreserve(
                    context = context,
                    audioCapture = audioCapture,
                    transcription = transcription,
                    sessionID = RECOVERY_SESSION_ID,
                    text = "Recovered keyboard phrase",
                    commit = { false },
                ),
            )

            assertEquals("Recovered keyboard phrase", PendingVoiceTextStore.read(context))
            val after = ByteArrayOutputStream()
            assertTrue(audioCapture.exportWav(RECOVERY_SESSION_ID, after))
            assertTrue(before.toByteArray().contentEquals(after.toByteArray()))
            assertTrue(File(directory, "chunk-000000.pcm").isFile)
        } finally {
            PendingVoiceTextStore.clear(context)
            transcription.clear(RECOVERY_SESSION_ID)
            audioCapture.deleteRecording(RECOVERY_SESSION_ID)
        }
    }

    @Test
    fun modelCycleWrapsAndPersistsSelectionThroughSpeechModelManager() {
        assertEquals("b", KeyboardModelCycle.next(listOf("a", "b"), "a", 1))
        assertEquals("a", KeyboardModelCycle.next(listOf("a", "b"), "b", 1))
        assertEquals("b", KeyboardModelCycle.next(listOf("a", "b"), "a", -1))
        assertEquals(null, KeyboardModelCycle.next(emptyList(), null, 1))

        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val manager = SpeechModelManager.get(context)
        val root = File(context.noBackupFilesDir, "speech-models-v1").apply { mkdirs() }
        // Two stub Vosk models, the files the installer checks for, so two models are always
        // installed. Only the ones missing before the test are created and removed afterwards.
        val stubs = listOf("vosk-small-en-us-0.15", "vosk-small-de-0.15")
        val created = stubs.filter { !File(root, it).exists() }
        created.forEach { id ->
            writeStubModel(File(root, id))
        }
        manager.refresh()
        val original = manager.state.value
        try {
            fun ready() = manager.state.value.models
                .filter { it.phase == SpeechModelInstallPhase.READY }.map { it.descriptor.id }
            assertTrue(ready().containsAll(stubs))
            assertTrue(manager.select(stubs[0]))

            fun expected(step: Int): String {
                val ids = ready()
                return ids[Math.floorMod(ids.indexOf(manager.selectedModelID()) + step, ids.size)]
            }
            // Forward through every installed model returns to the start (circular), each step
            // changes the selection, and it is the persisted one the Models screen reads.
            repeat(ready().size) {
                val next = expected(1)
                assertTrue(stepKeyboardModel(context, 1))
                manager.refresh()
                assertEquals(next, manager.selectedModelID())
                assertEquals(SpeechModelSelectionMode.MANUAL, manager.state.value.selectionMode)
            }
            assertEquals(stubs[0], manager.selectedModelID())
            // Previous wraps backwards from the first model.
            val previous = expected(-1)
            assertTrue(stepKeyboardModel(context, -1))
            assertEquals(previous, manager.selectedModelID())
            assertNotEquals(stubs[0], previous)
        } finally {
            created.forEach { File(root, it).deleteRecursively() }
            manager.refresh()
            val restorable = original.selectedModelID?.takeIf { it !in created }
            if (original.selectionMode == SpeechModelSelectionMode.MANUAL && restorable != null) {
                manager.select(restorable)
            } else {
                manager.selectAutomatic()
            }
        }
    }

    private val targetContext: Context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private val vault: File get() = File(targetContext.filesDir, "vox-test-documents/$VAULT")

    private fun awaitField(field: MutableState<TextFieldValue>, expected: String) {
        val deadline = SystemClock.uptimeMillis() + 5_000
        while (compose.runOnIdle { field.value.text } != expected && SystemClock.uptimeMillis() < deadline) SystemClock.sleep(50)
        compose.runOnIdle { assertEquals("field: ${field.value}", expected, field.value.text) }
    }

    private fun vaultFiles(): List<String> =
        vault.walkTopDown().filter(File::isFile).map { it.relativeTo(vault).path }.toList()

    /** Shows the installed Vox.md keyboard for one focused field and restores the previous keyboard. */
    private fun withVoxKeyboard(initialText: String = "", below: (@Composable () -> Unit)? = null, block: (field: MutableState<TextFieldValue>) -> Unit) {
        val context = targetContext
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        val previousIme = shell("settings get secure default_input_method").trim()
        shell("pm grant ${context.packageName} ${Manifest.permission.RECORD_AUDIO}")
        shell("ime enable ${context.packageName}/.VoxInputMethodService")
        assertTrue(shell("ime set ${context.packageName}/.VoxInputMethodService").contains("selected", ignoreCase = true))
        automation.serviceInfo = automation.serviceInfo.apply {
            flags = flags or AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS
        }
        val field = mutableStateOf(TextFieldValue(initialText, TextRange(initialText.length)))
        try {
            compose.setContent {
                VoxTheme {
                    Column {
                        Surface(Modifier.padding(24.dp)) {
                            BasicTextField(
                                value = field.value,
                                onValueChange = { field.value = it },
                                modifier = Modifier.fillMaxWidth().height(80.dp).testTag("keyboard-test-field"),
                            )
                        }
                        below?.invoke()
                    }
                }
            }
            compose.onNodeWithTag("keyboard-test-field").performClick()
            block(field)
        } finally {
            if (previousIme.isNotBlank() && previousIme != "null") shell("ime set $previousIme")
        }
    }

    /** Two pinned Routes, Inbox current, writing to an empty vault; the app's own Routes return afterwards. */
    private fun withRoutes(block: (CaptureRepository, inbox: CapturePreset, work: CapturePreset) -> Unit) {
        val repository = (targetContext.applicationContext as VoxApplication).compositionRoot.captureRepository
        val previousActive = runBlocking { repository.capturePresets() }.activePresetID
        val added = mutableListOf<CapturePreset>()
        vault.deleteRecursively()
        assertTrue(vault.mkdirs())
        try {
            val tree = DocumentsContract.buildTreeDocumentUri(TestDocumentsProvider.AUTHORITY, VAULT)
            runBlocking {
                repository.saveDestination(tree.toString(), "Keyboard test")
                for (name in listOf("Inbox", "Work")) {
                    val route = route(name)
                    added += repository.saveCapturePreset(route).presets.single { it.id == route.id }
                }
                repository.selectCapturePreset(added[0].id)
            }
            KeyboardDestinationStore.write(targetContext, KeyboardDestination.TYPE_HERE)
            block(repository, added[0], added[1])
        } finally {
            KeyboardDestinationStore.write(targetContext, KeyboardDestination.TYPE_HERE)
            runBlocking {
                repository.selectCapturePreset(previousActive)
                added.forEach { repository.deleteCapturePreset(it.id) }
            }
            vault.deleteRecursively()
        }
    }

    private fun route(name: String) = CapturePreset(
        id = UUID.randomUUID().toString().lowercase(),
        name = name,
        symbol = "description",
        revision = 1,
        logicalFolder = name,
        noteNameTemplate = "{source}-{id}.md",
        metadataFields = emptyList(),
        isPinned = true,
    )

    /** One selected model that counts as installed, so the keyboard agrees to record. */
    private fun withStubSpeechModel(block: () -> Unit) {
        val manager = SpeechModelManager.get(targetContext)
        val directory = File(targetContext.noBackupFilesDir, "speech-models-v1/$STUB_MODEL")
        val isNew = !directory.exists()
        if (isNew) writeStubModel(directory)
        manager.refresh()
        val original = manager.state.value
        try {
            assertTrue(manager.select(STUB_MODEL))
            block()
        } finally {
            if (isNew) directory.deleteRecursively()
            manager.refresh()
            val restorable = original.selectedModelID?.takeIf { it != STUB_MODEL || !isNew }
            if (original.selectionMode == SpeechModelSelectionMode.MANUAL && restorable != null) manager.select(restorable)
            else manager.selectAutomatic()
        }
    }

    private fun writeStubModel(directory: File) {
        File(directory, "conf").mkdirs()
        File(directory, "am").mkdirs()
        File(directory, "conf/model.conf").writeText("--sample\n")
        File(directory, "am/final.mdl").writeText("sample")
        File(directory, "vox-model.properties").writeText("id=${directory.name}\n")
    }

    private fun awaitRecordingID(): String {
        val deadline = SystemClock.uptimeMillis() + 10_000
        while (SystemClock.uptimeMillis() < deadline) {
            val status = RecordingStatusRegistry.status.value
            if (status.phase == RecordingPhase.RECORDING) status.sessionID?.let { return it }
            SystemClock.sleep(50)
        }
        error("the keyboard did not start recording; last=${RecordingStatusRegistry.status.value}")
    }

    private fun writeCompletedRecording(directory: File) {
        assertTrue(directory.mkdirs())
        File(directory, "session.properties").writeText(
            """version=1
sessionID=${directory.name}
phase=COMPLETED
createdAtEpochMillis=1700000000000
elapsedMillis=1000
chunkCount=1
failureCode=
sampleRate=16000
channelCount=1
encoding=pcm16le
""",
        )
        File(directory, "chunk-000000.pcm").writeBytes(byteArrayOf(1, 0, 2, 0, 3, 0, 4, 0))
    }

    private fun writeTranscript(sessionID: String, text: String, phase: String = "COMPLETED") {
        val directory = File(targetContext.noBackupFilesDir, "recordings/$sessionID")
        assertTrue(directory.isDirectory)
        File(directory, "transcript.txt").writeText(text)
        File(directory, "transcription.properties").writeText(
            """version=5
phase=$phase
progress=1.0
modelID=$STUB_MODEL
modelName=Sample
languageTag=en-US
durationMillis=1000
recordedAtEpochMillis=1700000000000
completedAtEpochMillis=1700000012000
failureCode=
addedToDraft=false
speakerCount=0
""",
        )
    }

    private fun clickNode(description: String) {
        val node = awaitNode(description)
        assertTrue("$description key was not clickable", node.performAction(AccessibilityNodeInfo.ACTION_CLICK))
    }

    private fun awaitNode(
        description: String,
        timeoutMillis: Long = 10_000,
        extra: (AccessibilityNodeInfo) -> Boolean = { true },
    ): AccessibilityNodeInfo {
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        val deadline = SystemClock.uptimeMillis() + timeoutMillis
        while (SystemClock.uptimeMillis() < deadline) {
            automation.windows.asSequence()
                .mapNotNull { it.root }
                .mapNotNull { root -> findNode(root, description, extra) }
                .firstOrNull()
                ?.let { return it }
            SystemClock.sleep(50)
        }
        error("timed out waiting for accessibility node: $description")
    }

    private fun findNode(
        node: AccessibilityNodeInfo,
        description: String,
        extra: (AccessibilityNodeInfo) -> Boolean,
    ): AccessibilityNodeInfo? {
        // Buttons without a description of their own are announced by their text.
        val label = node.contentDescription ?: node.text
        if (label?.toString() == description && extra(node)) return node
        for (index in 0 until node.childCount) {
            findNode(node.getChild(index) ?: continue, description, extra)?.let { return it }
        }
        return null
    }

    private fun shell(command: String): String {
        return InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command).use { descriptor ->
            FileInputStream(descriptor.fileDescriptor).use { it.readBytes().toString(Charsets.UTF_8) }
        }
    }

    private companion object {
        const val STUB_MODEL = "vosk-small-en-us-0.15"
        const val VAULT = "keyboard-vault"
        const val RECOVERY_SESSION_ID = "88888888-8888-4888-8888-888888888888"
    }
}
