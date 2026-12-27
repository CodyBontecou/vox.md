package md.vox.android.data

import android.content.Context
import android.content.ContextWrapper
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import java.util.UUID
import kotlinx.coroutines.runBlocking
import md.vox.android.capturedomain.CaptureDestination
import md.vox.android.capturedomain.CaptureMetadataField
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.corebridge.unwiredCoreBridge
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Route links saved through the real preset store, and read back from disk. */
@RunWith(AndroidJUnit4::class)
class PortableRouteImportInstrumentationTest {
    /** Its own files directory: a process may open each DataStore file only once. */
    private val context: Context = object : ContextWrapper(ApplicationProvider.getApplicationContext()) {
        private val files = File(super.getCacheDir(), "route-import-${UUID.randomUUID()}").apply { mkdirs() }
        override fun getApplicationContext(): Context = this
        override fun getFilesDir(): File = files
    }

    private fun plan(route: PortableRoute, presets: List<CapturePreset>, mapped: String?) = planPortableRouteImport(
        PortableRouteCodec.decode(PortableRouteCodec.encode(route)),
        presets,
        mapped,
        UUID.randomUUID().toString(),
        "Untitled Route",
    )

    @Test
    fun importsAreStoredWholeReplacedOnceAndNeverTouchTheDefault() = runBlocking {
        val repository = AndroidCaptureRepository(context, unwiredCoreBridge(), clock = { 123L })
        val before = repository.capturePresets().presets
        val localDefault = before.single { it.id == DEFAULT_CAPTURE_PRESET_ID }

        val shared = PortableRoute.from(localDefault.copy(name = "Their Default", logicalFolder = "Elsewhere"))
        val added = plan(shared, before, mapped = null)
        assertNull(added.existing)
        val afterDefault = repository.saveCapturePreset(added.preset).presets
        assertEquals(localDefault, afterDefault.single { it.id == DEFAULT_CAPTURE_PRESET_ID })
        assertEquals(before.size + 1, afterDefault.size)

        val large = localDefault.copy(
            id = "a-custom-route",
            name = "n".repeat(StoredPresetLimits.NAME),
            metadataFields = (1..StoredPresetLimits.METADATA_FIELDS).map { CaptureMetadataField("due-date-$it", "v") },
            capturePrompt = "p".repeat(PortableRouteCodec.MAXIMUM_PROMPT_LENGTH),
        )
        val first = plan(PortableRoute.from(large), afterDefault, mapped = null).preset
        val destination = CaptureDestination(UUID.randomUUID().toString(), "Notes", "content://provider/tree/notes")
        repository.saveCapturePreset(first.copy(destination = destination))

        // Read back: the stored form decodes, and nothing was cut.
        val stored = repository.capturePresets().presets
        val storedFirst = stored.single { it.id == first.id }
        assertEquals(large.name, storedFirst.name)
        assertEquals(large.capturePrompt, storedFirst.capturePrompt)
        assertEquals(large.metadataFields.toSet(), storedFirst.metadataFields.toSet())

        val replaced = plan(PortableRoute.from(large.copy(name = "Renamed")), stored, mapped = first.id)
        repository.saveCapturePreset(replaced.preset)
        val final = repository.capturePresets().presets
        assertEquals(stored.size, final.size)
        assertEquals("Renamed", final.single { it.id == first.id }.name)
        assertEquals(destination, final.single { it.id == first.id }.destination)
    }

    /** Every Route the sheet offers is one the store takes, and the limits are not stricter than it. */
    @Test
    fun theSheetAndTheStoreAgreeOnWhatCanBeStored() = runBlocking {
        val repository = AndroidCaptureRepository(context, unwiredCoreBridge(), clock = { 123L })
        for ((label, route) in PortableRouteBoundaries.accepted) {
            val preset = plan(route, repository.capturePresets().presets, mapped = null).preset
            repository.saveCapturePreset(preset)
            assertEquals(label, preset.name, repository.capturePresets().presets.single { it.id == preset.id }.name)
            repository.deleteCapturePreset(preset.id)
        }
        for ((label, route) in PortableRouteBoundaries.refused) {
            // The mapping itself refuses some of these; the rest must be refused by the store.
            val preset = runCatching { route.makePreset(UUID.randomUUID().toString()) }.getOrNull() ?: continue
            assertTrue(label, runCatching { repository.saveCapturePreset(preset) }.isFailure)
        }

        // The Route count limit.
        while (true) {
            val presets = repository.capturePresets().presets
            val added = runCatching { plan(PortableRouteBoundaries.accepted.getValue("name of 64"), presets, mapped = null).preset }
            if (presets.size < StoredPresetLimits.PRESETS) {
                repository.saveCapturePreset(added.getOrThrow())
            } else {
                assertEquals(PortableRouteImportError.TooManyRoutes, added.exceptionOrNull())
                val extra = presets.last().copy(id = UUID.randomUUID().toString())
                assertTrue(runCatching { repository.saveCapturePreset(extra) }.isFailure)
                break
            }
        }
    }
}
