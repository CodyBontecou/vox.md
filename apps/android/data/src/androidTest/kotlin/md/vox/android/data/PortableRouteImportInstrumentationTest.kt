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
import md.vox.android.capturedomain.DEFAULT_CAPTURE_PRESET_ID
import md.vox.android.corebridge.unwiredCoreBridge
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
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
            name = "n".repeat(PortableRouteCodec.MAXIMUM_NAME_LENGTH),
            metadataFields = (1..PortableRouteCodec.MAXIMUM_FRONTMATTER_ENTRIES).map { CaptureMetadataField("due date $it", "v") },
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
}
