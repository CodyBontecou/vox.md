package md.vox.android

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import java.util.UUID
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.platformservices.RecordingPresetSnapshotCodec
import md.vox.android.platformservices.RecordingTranscriptionClient
import md.vox.android.platformservices.RecordingTranscriptionPhase
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AudioOnlyTranscriptionInstrumentationTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()

    private fun route(transcribes: Boolean) = CapturePreset(
        id = UUID.randomUUID().toString().lowercase(),
        name = "Audio",
        symbol = "mic",
        revision = 1,
        logicalFolder = "Inbox",
        noteNameTemplate = "{timestamp}",
        metadataFields = emptyList(),
        transcriptionEnabled = transcribes,
    )

    private fun recording(preset: CapturePreset): Pair<String, File> {
        val sessionID = UUID.randomUUID().toString().lowercase()
        val directory = File(context.noBackupFilesDir, "recordings/$sessionID")
        assertTrue(directory.mkdirs())
        File(directory, "preset-snapshot.json").writeText(RecordingPresetSnapshotCodec.encode(preset))
        return sessionID to directory
    }

    @Test
    fun audioOnlyRouteCompletesWithoutTranscriptQuotaOrModelAndSurvivesReload() {
        val client = RecordingTranscriptionClient.get(context)
        val (sessionID, directory) = recording(route(transcribes = false))
        try {
            val usedBefore = client.usage.value.usedMillis
            client.process(sessionID)

            val state = requireNotNull(client.states.value[sessionID])
            assertEquals(RecordingTranscriptionPhase.COMPLETED, state.phase)
            assertTrue(state.audioOnly)
            assertEquals("", state.preferredTranscript.orEmpty())
            assertNull(state.modelID)
            assertEquals(usedBefore, client.usage.value.usedMillis)

            client.reload()
            val reloaded = requireNotNull(client.states.value[sessionID])
            assertTrue(reloaded.audioOnly)
            assertEquals(RecordingTranscriptionPhase.COMPLETED, reloaded.phase)
        } finally {
            directory.deleteRecursively()
            client.reload()
        }
    }

    @Test
    fun keyboardDictationStillTranscribesOnAnAudioOnlyRoute() {
        val client = RecordingTranscriptionClient.get(context)
        val (sessionID, directory) = recording(route(transcribes = false))
        try {
            client.process(sessionID, forceTranscription = true)

            val state = client.states.value[sessionID]
            assertFalse(state?.audioOnly == true)
        } finally {
            directory.deleteRecursively()
            client.reload()
        }
    }
}
