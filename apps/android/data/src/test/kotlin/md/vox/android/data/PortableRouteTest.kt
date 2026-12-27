package md.vox.android.data

import java.util.Base64
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import md.vox.android.capturedomain.CaptureAudioSaveMode
import md.vox.android.capturedomain.CaptureDestination
import md.vox.android.capturedomain.CaptureEntryTemplate
import md.vox.android.capturedomain.CaptureHeadingPosition
import md.vox.android.capturedomain.CaptureMetadataField
import md.vox.android.capturedomain.CaptureMissingHeadingBehavior
import md.vox.android.capturedomain.CaptureNoteTargetKind
import md.vox.android.capturedomain.CapturePlacementKind
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CapturePresetLocationPolicy
import md.vox.android.capturedomain.CaptureProcessingMode
import md.vox.android.capturedomain.CaptureRollingPeriod
import md.vox.android.capturedomain.CaptureURLDeliverySettings
import md.vox.android.capturedomain.DEFAULT_CAPTURE_PRESET_ID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Shareable Route links: the same JSON and encoding as iOS (PortableRouteTests.swift). */
class PortableRouteTest {
    /** The payload from iOS PortableRouteTests.reporterPayload, built by the iOS app. */
    private val iosPayload =
        "eyJkZXN0aW5hdGlvbiI6eyJhdHRhY2htZW50c0ZvbGRlck5hbWUiOiJhdHRhY2htZW50cyIsImVudHJ5UHJlZml4IjoiIiwiZW50cnlTdWZmaXgiOiIiLCJub3RlVGFyZ2V0Ijp7ImtpbmQiOiJuZXdOb3RlIiwicGF0aFRlbXBsYXRlIjoiSW5ib3gve3RpdGxlfS5tZCJ9LCJwbGFjZW1lbnQiOnsia2luZCI6ImFwcGVuZCJ9LCJyZXRyeVByb3RlY3Rpb25FbmFibGVkIjpmYWxzZX0sImZvbGRlckhpbnQiOiJSb3V0ZSBJbXBvcnQgUUEiLCJvcmlnaW5JRCI6ImV4YW1wbGUtY2F0Y2gtYWxsIiwicm91dGUiOnsiYXR0YWNobWVudHNGb2xkZXJOYW1lIjoiYXR0YWNobWVudHMiLCJhdWRpb0VtYmVkUGxhY2VtZW50IjoiYm90dG9tIiwiYXVkaW9GaWxlbmFtZVRlbXBsYXRlIjoiIiwiYXVkaW9TYXZlTW9kZSI6Im9mZiIsImNhcHR1cmVQcm9jZXNzaW5nRW5hYmxlZCI6ZmFsc2UsImNhcHR1cmVQcm9jZXNzaW5nU2NvcGUiOiJib3RoIiwiY2FwdHVyZVByb21wdCI6IiIsImN1c3RvbVBvc3RQcm9jZXNzaW5nSW5zdHJ1Y3Rpb24iOiIiLCJlbWJlZEF1ZGlvSW5NYXJrZG93biI6ZmFsc2UsImVtb2ppIjoi8J-TpSIsImdlbmVyYXRlSW1hZ2VBbHRUZXh0IjpmYWxzZSwiaW5jbHVkZVRyYW5zY3JpcHRJbkJvZHkiOnRydWUsIm1ldGFkYXRhU2NvcGUiOiJkb2N1bWVudCIsIm5hbWUiOiJDYXRjaC1hbGwiLCJwb3N0UHJvY2Vzc2luZ01vZGUiOiJjbGVhbiIsInNwZWFrZXJEaWFyaXphdGlvbkVuYWJsZWQiOmZhbHNlLCJzdGF0aWNGcm9udG1hdHRlciI6eyJ0eXBlIjoiaW5ib3gifSwic3ltYm9sTmFtZSI6InRyYXkiLCJ0cmFuc2NyaXB0UHJvcGVydHlOYW1lIjoiIiwidHJhbnNjcmlwdGlvbkVuYWJsZWQiOnRydWUsInlhbWxQcm9wZXJ0aWVzIjpbXX0sInNjaGVtYVZlcnNpb24iOjF9"

    private fun standup() = CapturePreset(
        id = "custom-1234",
        name = "Standup",
        symbol = "work",
        emoji = "\uD83D\uDCCB",
        revision = 3,
        logicalFolder = "Standups",
        noteNameTemplate = "{date}.md",
        metadataFields = listOf(CaptureMetadataField("type", "standup"), CaptureMetadataField("team", "core")),
        noteTargetKind = CaptureNoteTargetKind.ROLLING_NOTE,
        rollingPeriod = CaptureRollingPeriod.DAILY,
        placement = CapturePlacementKind.BENEATH_HEADING,
        headingTitle = "Notes",
        headingLevel = 2,
        missingHeadingBehavior = CaptureMissingHeadingBehavior.CREATE,
        headingPosition = CaptureHeadingPosition.BOTTOM,
        entryTemplateID = "template-1",
        entryPrefix = "stale",
        attachmentsFolder = "Standups/attachments",
        retryProtectionEnabled = true,
        processingEnabled = true,
        processingMode = CaptureProcessingMode.MEETING_NOTES,
        customProcessingInstruction = "Summarize blockers first.",
        speakerDiarizationEnabled = true,
        audioSaveMode = CaptureAudioSaveMode.ATTACHMENTS_FOLDER,
        locationPolicy = CapturePresetLocationPolicy(isEnabled = true),
        destination = CaptureDestination("dest-1", "Team Notes", "content://com.android.externalstorage.documents/tree/primary%3ASecret"),
        urlDelivery = CaptureURLDeliverySettings(enabled = true, origin = "https://hooks.example.invalid/secret-path"),
    )

    private val template = CaptureEntryTemplate("template-1", "Standup", "### {time}\n", "\n---")

    private fun payloadObject(route: PortableRoute): JsonObject {
        val bytes = Base64.getUrlDecoder().decode(PortableRouteCodec.encode(route))
        return Json.parseToJsonElement(bytes.decodeToString()).jsonObject
    }

    private fun payload(obj: JsonObject) =
        Base64.getUrlEncoder().withoutPadding().encodeToString(obj.toString().toByteArray())

    private fun mutated(edit: (MutableMap<String, kotlinx.serialization.json.JsonElement>) -> Unit): String {
        val map = payloadObject(PortableRoute.from(standup(), listOf(template))).toMutableMap()
        edit(map)
        return payload(JsonObject(map))
    }

    @Test
    fun sharedPayloadHasNoGrantsPathsEndpointOrLocalIds() {
        val url = PortableRouteLink.shareUrl(PortableRoute.from(standup(), listOf(template)))
        assertTrue(url.startsWith("https://vox.isolated.tech/r#"))
        val json = Base64.getUrlDecoder().decode(url.substringAfter('#')).decodeToString()
        for (forbidden in listOf("content://", "Secret", "treeUri", "hooks.example.invalid", "urlDelivery", "locationPolicy", "dest-1", "template-1")) {
            assertFalse("Share payload leaks $forbidden", json.contains(forbidden))
        }
        assertTrue(json.contains("\"folderHint\":\"Team Notes\""))
        // Same escaping as iOS JSONEncoder.
        assertTrue(json.contains("Standups\\/{date}.md"))
        assertTrue(json.contains("\"originID\":\"custom-1234\""))
    }

    @Test
    fun keysAreSortedLikeIOS() {
        val json = Base64.getUrlDecoder().decode(PortableRouteCodec.encode(PortableRoute.from(standup(), listOf(template)))).decodeToString()
        assertTrue(json.startsWith("{\"destination\":{\"attachmentsFolderName\":"))
        assertTrue(json.endsWith("\"schemaVersion\":1}"))
    }

    @Test
    fun routeSurvivesAnEncodeDecodeRoundTripWithTemplateTextAndFreshID() {
        val route = PortableRoute.from(standup(), listOf(template))
        val decoded = PortableRouteCodec.decode(PortableRouteCodec.encode(route))
        assertEquals(route, decoded)
        assertEquals("Team Notes", decoded.folderHint)

        val imported = decoded.makePreset("custom-new")
        assertEquals("custom-new", imported.id)
        assertNull(imported.destination)
        assertNull(imported.entryTemplateID)
        assertEquals("### {time}\n", imported.entryPrefix)
        assertEquals("\n---", imported.entrySuffix)
        assertEquals("Standup", imported.name)
        assertEquals("work", imported.symbol)
        assertEquals("\uD83D\uDCCB", imported.emoji)
        assertEquals(CaptureNoteTargetKind.ROLLING_NOTE, imported.noteTargetKind)
        assertEquals("Standups", imported.logicalFolder)
        assertEquals("{date}.md", imported.noteNameTemplate)
        assertEquals(CaptureRollingPeriod.DAILY, imported.rollingPeriod)
        assertEquals(CapturePlacementKind.BENEATH_HEADING, imported.placement)
        assertEquals("Notes", imported.headingTitle)
        assertEquals(2, imported.headingLevel)
        assertEquals(CaptureHeadingPosition.BOTTOM, imported.headingPosition)
        assertEquals(CaptureMissingHeadingBehavior.CREATE, imported.missingHeadingBehavior)
        assertEquals("Standups/attachments", imported.attachmentsFolder)
        assertTrue(imported.retryProtectionEnabled)
        assertEquals(CaptureProcessingMode.MEETING_NOTES, imported.processingMode)
        assertTrue(imported.processingEnabled)
        assertEquals("Summarize blockers first.", imported.customProcessingInstruction)
        assertTrue(imported.speakerDiarizationEnabled)
        assertEquals(CaptureAudioSaveMode.ATTACHMENTS_FOLDER, imported.audioSaveMode)
        assertEquals(setOf("team", "type"), imported.metadataFields.map { it.name }.toSet())
        assertFalse("Location stays opt-in on the receiving device", imported.locationPolicy.isEnabled)
        assertFalse(imported.urlDelivery.enabled)
        // A shared Route written back out is the same link.
        assertEquals(PortableRouteCodec.encode(route), PortableRouteCodec.encode(PortableRoute.from(imported.copy(id = route.originID, destination = standup().destination), emptyList())))
    }

    @Test
    fun replacingKeepsLocalStateOfTheExistingRoute() {
        val existing = standup().copy(id = "mine", isPinned = true, revision = 7)
        val incoming = PortableRoute.from(standup().copy(name = "Standup v2"), listOf(template))
        val replaced = incoming.applyTo(existing)
        assertEquals("mine", replaced.id)
        assertEquals("Standup v2", replaced.name)
        assertTrue(replaced.isPinned)
        assertEquals(7, replaced.revision)
        assertEquals(existing.destination, replaced.destination)
        assertTrue(replaced.locationPolicy.isEnabled)
        assertEquals(existing.urlDelivery, replaced.urlDelivery)
    }

    @Test
    fun decodesTheLinkTheIOSAppProduced() {
        val route = PortableRouteCodec.decode(iosPayload)
        assertEquals("example-catch-all", route.originID)
        assertEquals("Route Import QA", route.folderHint)
        assertEquals("\uD83D\uDCE5", route.route.emoji)
        assertEquals("tray", route.route.symbolName)
        assertEquals(mapOf("type" to "inbox"), route.route.staticFrontmatter)
        assertEquals(PortableNoteTarget.NewNote("Inbox/{title}.md"), route.destination?.noteTarget)

        val preset = route.makePreset("custom-x")
        assertEquals("description", preset.symbol)
        assertEquals("Inbox", preset.logicalFolder)
        assertEquals("{title}.md", preset.noteNameTemplate)
        assertEquals(CaptureProcessingMode.CLEAN, preset.processingMode)
        assertFalse(preset.processingEnabled)

        // Re-encoding gives a payload iOS reads: the same JSON with iOS's slash escaping.
        val again = PortableRouteCodec.decode(PortableRouteCodec.encode(route))
        assertEquals(route, again)
    }

    @Test
    fun decodesIOSSlashEscapesAndOptionalFields() {
        val json = Base64.getUrlDecoder().decode(iosPayload).decodeToString()
            .replace("Inbox/{title}.md", "Inbox\\/{title}.md")
            .replace("\"metadataScope\"", "\"recordingQuality\":\"high\",\"writesGeneratedMetadata\":false,\"metadataScope\"")
        val route = PortableRouteCodec.decode(Base64.getUrlEncoder().withoutPadding().encodeToString(json.toByteArray()))
        assertEquals(PortableNoteTarget.NewNote("Inbox/{title}.md"), route.destination?.noteTarget)
        assertEquals("high", route.route.recordingQuality)
        assertEquals(false, route.route.writesGeneratedMetadata)
    }

    @Test
    fun rejectsUnknownFields() {
        val top = mutated { it["rootBookmark"] = JsonPrimitive("AAAA") }
        try { PortableRouteCodec.decode(top); fail() } catch (error: PortableRouteError) {
            assertEquals(PortableRouteError.UnknownField("rootBookmark"), error)
        }
        val route = mutated {
            it["route"] = JsonObject(it.getValue("route").jsonObject + ("urlDelivery" to JsonPrimitive("https://example.invalid")))
        }
        try { PortableRouteCodec.decode(route); fail() } catch (error: PortableRouteError) {
            assertEquals(PortableRouteError.UnknownField("route.urlDelivery"), error)
        }
        val destination = mutated {
            it["destination"] = JsonObject(it.getValue("destination").jsonObject + ("rootBookmark" to JsonPrimitive("AAAA")))
        }
        try { PortableRouteCodec.decode(destination); fail() } catch (error: PortableRouteError) {
            assertEquals(PortableRouteError.UnknownField("destination.rootBookmark"), error)
        }
        val placement = mutated {
            val dest = it.getValue("destination").jsonObject
            it["destination"] = JsonObject(dest + ("placement" to JsonObject(dest.getValue("placement").jsonObject + ("extra" to JsonPrimitive(1)))))
        }
        try { PortableRouteCodec.decode(placement); fail() } catch (error: PortableRouteError) {
            assertEquals(PortableRouteError.UnknownField("destination.placement.extra"), error)
        }
    }

    @Test
    fun rejectsOtherSchemaVersionsOversizedAndGarbage() {
        try { PortableRouteCodec.decode(mutated { it["schemaVersion"] = JsonPrimitive(2) }); fail() } catch (error: PortableRouteError) {
            assertEquals(PortableRouteError.UnsupportedVersion(2), error)
        }
        try { PortableRouteCodec.decode("A".repeat(PortableRouteCodec.MAXIMUM_PAYLOAD_LENGTH + 1)); fail() } catch (error: PortableRouteError) {
            assertEquals(PortableRouteError.TooLarge, error)
        }
        for (garbage in listOf("", "not*base64", "e30", "W10", "A")) {
            try { PortableRouteCodec.decode(garbage); fail(garbage) } catch (error: PortableRouteError) {
                assertEquals(PortableRouteError.Malformed, error)
            }
        }
    }

    @Test
    fun rejectsOverlongTextAbsolutePathsAndBadValues() {
        fun routeEdit(key: String, value: JsonPrimitive) = mutated {
            it["route"] = JsonObject(it.getValue("route").jsonObject + (key to value))
        }
        try {
            PortableRouteCodec.decode(routeEdit("customPostProcessingInstruction", JsonPrimitive("x".repeat(PortableRouteCodec.MAXIMUM_INSTRUCTION_LENGTH + 1))))
            fail()
        } catch (error: PortableRouteError) {
            assertEquals(PortableRouteError.InvalidField("route.customPostProcessingInstruction"), error)
        }
        try { PortableRouteCodec.decode(routeEdit("postProcessingMode", JsonPrimitive("rm -rf"))); fail() } catch (error: PortableRouteError) {
            assertEquals(PortableRouteError.Malformed, error)
        }
        try { PortableRouteCodec.decode(routeEdit("symbolName", JsonPrimitive("a/b"))); fail() } catch (error: PortableRouteError) {
            assertEquals(PortableRouteError.InvalidField("route.symbolName"), error)
        }
        for (path in listOf("/Users/someone/Notes/{date}.md", "../outside.md", "~/Notes.md", "a//b.md")) {
            val edited = mutated {
                val dest = it.getValue("destination").jsonObject
                it["destination"] = JsonObject(dest + ("noteTarget" to buildJsonObject { put("kind", "newNote"); put("pathTemplate", path) }))
            }
            try { PortableRouteCodec.decode(edited); fail(path) } catch (error: PortableRouteError) {
                assertEquals(PortableRouteError.InvalidField("destination.noteTarget"), error)
            }
        }
        try { PortableRouteCodec.decode(mutated { it["folderHint"] = JsonPrimitive("/Users/someone/Notes") }); fail() } catch (error: PortableRouteError) {
            assertEquals(PortableRouteError.InvalidField("folderHint"), error)
        }
    }

    @Test
    fun encoderRefusesRoutesOverTheLimits() {
        try {
            PortableRouteCodec.encode(PortableRoute.from(standup().copy(customProcessingInstruction = "y".repeat(PortableRouteCodec.MAXIMUM_INSTRUCTION_LENGTH + 1))))
            fail()
        } catch (error: PortableRouteError) {
            assertEquals(PortableRouteError.InvalidField("route.customPostProcessingInstruction"), error)
        }
    }

    @Test
    fun folderHintIsSanitizedForTheLink() {
        val route = PortableRoute.from(standup().copy(destination = CaptureDestination("d", "~Team/Notes", "uri")))
        assertEquals("Team Notes", route.folderHint)
        PortableRouteCodec.validate(route)
        assertEquals("Vault", PortableRoute.from(standup().copy(destination = null), defaultFolderName = "Vault").folderHint)
    }

    @Test
    fun linkParsing() {
        assertEquals("abc_DEF-123", PortableRouteLink.payload("https://vox.isolated.tech/r#abc_DEF-123&code=FREE1"))
        assertEquals("xyz", PortableRouteLink.payload("https://vox.isolated.tech/r/#code=FREE1&d=xyz"))
        assertEquals("voxboard://route-import?d=abc", PortableRouteLink.importUrl("abc"))
        assertEquals("abc", PortableRouteLink.payload("voxboard://route-import?d=abc"))
        assertTrue(PortableRouteLink.isRouteLink("VOXBOARD://Route-Import?d=a"))
        for (other in listOf("https://vox.isolated.tech/docs/#abc", "https://example.com/r#abc", "voxboard://capture?preset=a", "not a url")) {
            assertNull(other, PortableRouteLink.payload(other))
        }
        assertNull(PortableRouteLink.payload("https://vox.isolated.tech/r"))
    }

    @Test
    fun anImportIsFoundByItsMappingOrBySenderID() {
        val route = PortableRoute.from(standup())
        val mine = standup().copy(id = "mine")
        val other = standup().copy(id = "other")
        assertNull(existingPresetFor(route, listOf(other), null))
        assertEquals("mine", existingPresetFor(route, listOf(other, mine), "mine")?.id)
        assertEquals("custom-1234", existingPresetFor(route, listOf(standup()), null)?.id)
        assertNotEquals(route.originID, mine.id)
    }

    @Test
    fun importMapsPortablePathsToAndroidFolderAndName() {
        fun portable(target: PortableNoteTarget) = PortableRoute.from(standup()).copy(
            destination = PortableRoute.from(standup()).destination!!.copy(noteTarget = target),
        )
        val root = portable(PortableNoteTarget.NewNote("{title}")).makePreset("a")
        assertEquals("Inbox", root.logicalFolder)
        assertEquals("{title}.md", root.noteNameTemplate)
        val nested = portable(PortableNoteTarget.NewNote("A/B/{title}.md")).makePreset("b")
        assertEquals("A/B", nested.logicalFolder)
        val existing = portable(PortableNoteTarget.ExistingNote("Journal/Inbox.md")).makePreset("c")
        assertEquals(CaptureNoteTargetKind.EXISTING_NOTE, existing.noteTargetKind)
        assertEquals("Journal/Inbox.md", existing.existingNotePath)
        try {
            portable(PortableNoteTarget.ExistingNote("Journal/Inbox.txt")).makePreset("d")
            fail()
        } catch (error: PortableRouteError) {
            assertEquals(PortableRouteError.InvalidField("destination.noteTarget"), error)
        }
    }

    // Import: what Add Route and Replace Route save.

    private val newID = "44444444-4444-4444-8444-444444444444"
    private val mineID = "55555555-5555-4555-8555-555555555555"

    private fun plan(route: PortableRoute, presets: List<CapturePreset>, mapped: String? = null, id: String = newID) =
        planPortableRouteImport(route, presets, mapped, id, "Untitled Route")

    /** Through the link, like a received Route: encoding and decoding both validate. */
    private fun received(route: PortableRoute) = PortableRouteCodec.decode(PortableRouteCodec.encode(route))

    private fun defaultRoute(name: String) = PortableRouteMapping.blankPreset(DEFAULT_CAPTURE_PRESET_ID).copy(name = name)

    @Test
    fun aSharedDefaultRouteIsAddedAndNeverReplacesTheLocalDefault() {
        val mine = defaultRoute("Default")
        val link = received(PortableRoute.from(defaultRoute("Someone else's Default").copy(logicalFolder = "Elsewhere")))
        assertEquals(DEFAULT_CAPTURE_PRESET_ID, link.originID)

        // By origin ID, and through a mapping an earlier build may have stored.
        for (mapped in listOf(null, DEFAULT_CAPTURE_PRESET_ID)) {
            val planned = plan(link, listOf(mine), mapped)
            assertNull(planned.existing)
            assertEquals(newID, planned.preset.id)
            assertEquals("Someone else's Default", planned.preset.name)
        }

        // Another Route's link can't reach the Default through its mapping either.
        val custom = received(PortableRoute.from(standup()))
        assertNull(plan(custom, listOf(mine), DEFAULT_CAPTURE_PRESET_ID).existing)

        // Once added, the same link replaces that import, not the Default.
        val added = plan(link, listOf(mine)).preset
        assertEquals(newID, plan(link, listOf(mine, added), added.id).existing?.id)
    }

    @Test
    fun reimportingACustomRouteReplacesTheEarlierImport() {
        val first = plan(received(PortableRoute.from(standup())), listOf(defaultRoute("Default")))
        assertNull(first.existing)
        val stored = listOf(defaultRoute("Default"), first.preset.copy(isPinned = true, isEnabled = false))

        val again = plan(received(PortableRoute.from(standup().copy(name = "Standup v2"))), stored, first.preset.id, mineID)
        assertEquals(first.preset.id, again.existing?.id)
        assertEquals(first.preset.id, again.preset.id)
        assertEquals("Standup v2", again.preset.name)
        assertTrue(again.preset.isPinned)
        assertTrue("Replacing turns the Route back on, like iOS", again.preset.isEnabled)

        // Deleted since: the stale mapping adds a new Route.
        assertNull(plan(received(PortableRoute.from(standup())), listOf(defaultRoute("Default")), first.preset.id).existing)
    }

    @Test
    fun routesAtTheIOSLimitsCanBeStored() {
        val base = PortableRoute.from(standup(), listOf(template))
        val cases = mapOf(
            "name" to base.copy(route = base.route.copy(name = "n".repeat(PortableRouteCodec.MAXIMUM_NAME_LENGTH))),
            "frontmatter count" to base.copy(
                route = base.route.copy(staticFrontmatter = (1..PortableRouteCodec.MAXIMUM_FRONTMATTER_ENTRIES).associate { "key-$it" to "v" }),
            ),
            "frontmatter text" to base.copy(
                route = base.route.copy(
                    staticFrontmatter = mapOf(
                        "k".repeat(PortableRouteCodec.MAXIMUM_FRONTMATTER_KEY_LENGTH) to "v".repeat(PortableRouteCodec.MAXIMUM_FRONTMATTER_VALUE_LENGTH),
                    ),
                ),
            ),
            "frontmatter keys iOS allows" to base.copy(route = base.route.copy(staticFrontmatter = mapOf("due date" to "x", "título" to "y", "@who" to "z"))),
            "emoji frontmatter value" to base.copy(
                route = base.route.copy(staticFrontmatter = mapOf("mood" to "\uD83D\uDE00".repeat(PortableRouteCodec.MAXIMUM_FRONTMATTER_VALUE_LENGTH))),
            ),
            "instruction" to base.copy(route = base.route.copy(customPostProcessingInstruction = "i".repeat(PortableRouteCodec.MAXIMUM_INSTRUCTION_LENGTH))),
            "emoji prompt" to base.copy(route = base.route.copy(capturePrompt = "\uD83D\uDE00".repeat(PortableRouteCodec.MAXIMUM_PROMPT_LENGTH))),
            "audio file name" to base.copy(route = base.route.copy(audioFilenameTemplate = "a".repeat(PortableRouteCodec.MAXIMUM_PATH_LENGTH))),
            "entry formatting" to base.copy(destination = base.destination!!.copy(entryPrefix = "p".repeat(PortableRouteCodec.MAXIMUM_ENTRY_FORMATTING_LENGTH))),
            "heading" to base.copy(
                destination = base.destination!!.copy(
                    placement = PortablePlacement.BeneathHeading("h".repeat(PortableRouteCodec.MAXIMUM_NAME_LENGTH), 6, "create", "top"),
                ),
            ),
        )
        for ((label, route) in cases) {
            val link = received(route)
            val preset = runCatching { plan(link, emptyList()).preset }.getOrElse { throw AssertionError(label, it) }
            // Nothing is shortened on the way in.
            assertEquals(label, link.route.name, preset.name)
            assertEquals(label, link.route.staticFrontmatter, preset.metadataFields.associate { it.name to it.value })
            assertEquals(label, link.route.capturePrompt, preset.capturePrompt)
            assertEquals(label, link.route.customPostProcessingInstruction, preset.customProcessingInstruction)
            assertEquals(label, link.route.audioFilenameTemplate, preset.audioFilenameTemplate)
            assertEquals(label, link.destination!!.entryPrefix, preset.entryPrefix)
            // What the store would do with it is what the plan already did.
            assertEquals(label, preset, normalizeCapturePreset(preset))
        }
    }

    @Test
    fun routesAndroidCannotStoreAreRefusedBeforeTheSheet() {
        val base = PortableRoute.from(standup(), listOf(template))
        fun target(target: PortableNoteTarget) = base.copy(destination = base.destination!!.copy(noteTarget = target))
        val cases = mapOf(
            "file name over 128" to target(PortableNoteTarget.NewNote("n".repeat(126) + ".md")),
            "existing note that is not Markdown" to target(PortableNoteTarget.ExistingNote("Journal/Inbox.txt")),
            "folder deeper than 31" to target(PortableNoteTarget.NewNote("a/".repeat(32) + "n.md")),
            "blank heading" to base.copy(destination = base.destination!!.copy(placement = PortablePlacement.BeneathHeading(" ", 2, "fail", "top"))),
            "keys that differ only in case" to base.copy(route = base.route.copy(staticFrontmatter = mapOf("Type" to "a", "type" to "b"))),
            "key with a separator" to base.copy(route = base.route.copy(staticFrontmatter = mapOf("a=b" to "c"))),
            "transcript property with a space" to base.copy(route = base.route.copy(transcriptPropertyName = "my transcript")),
        )
        for ((label, route) in cases) {
            val link = received(route)
            try {
                plan(link, emptyList())
                fail(label)
            } catch (error: PortableRouteImportError) {
                assertEquals(label, PortableRouteImportError.Unsupported, error)
            }
        }
        assertEquals("n".repeat(125) + ".md", plan(received(target(PortableNoteTarget.NewNote("n".repeat(125) + ".md"))), emptyList()).preset.noteNameTemplate)
    }

    @Test
    fun aFullRouteListRefusesNewRoutesButStillReplaces() {
        val full = List(MAX_CAPTURE_PRESETS) { standup().copy(id = "00000000-0000-4000-8000-%012d".format(it), destination = null, urlDelivery = CaptureURLDeliverySettings(), entryTemplateID = null) }
        val link = received(PortableRoute.from(standup()))
        try {
            plan(link, full)
            fail()
        } catch (error: PortableRouteImportError) {
            assertEquals(PortableRouteImportError.TooManyRoutes, error)
        }
        assertEquals(full[3].id, plan(link, full, full[3].id).preset.id)
        assertEquals(newID, plan(link, full.drop(1)).preset.id)
    }

    @Test
    fun aRouteWithoutANameIsStoredAsUntitled() {
        assertEquals("Untitled Route", plan(received(PortableRoute.from(standup().copy(name = ""))), emptyList()).preset.name)
    }

    @Test
    fun anAudioOnlyRouteStaysAudioOnly() {
        val link = received(PortableRoute.from(standup().copy(transcriptionEnabled = false)))
        assertFalse(link.route.transcriptionEnabled)
        assertFalse(plan(link, emptyList()).preset.transcriptionEnabled)
        assertTrue(plan(received(PortableRoute.from(standup())), emptyList()).preset.transcriptionEnabled)
    }
}
