package md.vox.android.data

/**
 * iOS-valid Routes on both sides of each Android store limit. The unit test checks what the import
 * sheet offers for them; the instrumentation test checks that the real store agrees.
 */
internal object PortableRouteBoundaries {
    private const val EMOJI = "\uD83D\uDE00"

    private val base = PortableRoute.from(PortableRouteMapping.blankPreset("sender-route").copy(name = "Standup"))

    private fun policy(edit: PortableRoutePolicy.() -> PortableRoutePolicy) = base.copy(route = base.route.edit())
    private fun destination(edit: PortableRouteDestination.() -> PortableRouteDestination) = base.copy(destination = base.destination!!.edit())
    private fun note(target: PortableNoteTarget) = destination { copy(noteTarget = target) }
    private fun fields(count: Int) = (1..count).associate { "key-$it" to "v" }
    private fun heading(title: String) = destination { copy(placement = PortablePlacement.BeneathHeading(title, 6, "create", "top")) }

    val accepted: Map<String, PortableRoute> = mapOf(
        "name of 64" to policy { copy(name = "n".repeat(64)) },
        "16 properties" to policy { copy(staticFrontmatter = fields(16)) },
        "property key of 64 and value of 512" to policy { copy(staticFrontmatter = mapOf("k".repeat(64) to "v".repeat(512))) },
        "prompt of 512 units" to policy { copy(capturePrompt = EMOJI.repeat(256)) },
        "longest instruction" to policy { copy(customPostProcessingInstruction = "i".repeat(PortableRouteCodec.MAXIMUM_INSTRUCTION_LENGTH)) },
        "longest audio file name" to policy { copy(audioFilenameTemplate = "a".repeat(PortableRouteCodec.MAXIMUM_PATH_LENGTH)) },
        "longest entry prefix" to destination { copy(entryPrefix = "p".repeat(PortableRouteCodec.MAXIMUM_ENTRY_FORMATTING_LENGTH)) },
        "longest heading" to heading("h".repeat(PortableRouteCodec.MAXIMUM_NAME_LENGTH)),
        "file name of 128" to note(PortableNoteTarget.NewNote("n".repeat(125) + ".md")),
        "31 folders" to note(PortableNoteTarget.NewNote("a/".repeat(31) + "n.md")),
    )

    val refused: Map<String, PortableRoute> = mapOf(
        "name of 65" to policy { copy(name = "n".repeat(65)) },
        "17 properties" to policy { copy(staticFrontmatter = fields(17)) },
        "property value of 513" to policy { copy(staticFrontmatter = mapOf("k" to "v".repeat(513))) },
        "property key with a space" to policy { copy(staticFrontmatter = mapOf("due date" to "x")) },
        "property keys that differ only in case" to policy { copy(staticFrontmatter = mapOf("Type" to "a", "type" to "b")) },
        "transcript property with a space" to policy { copy(transcriptPropertyName = "my transcript") },
        "prompt of 514 units" to policy { copy(capturePrompt = EMOJI.repeat(257)) },
        "blank heading" to heading(" "),
        "file name of 129" to note(PortableNoteTarget.NewNote("n".repeat(126) + ".md")),
        "32 folders" to note(PortableNoteTarget.NewNote("a/".repeat(32) + "n.md")),
        "existing note that is not Markdown" to note(PortableNoteTarget.ExistingNote("Journal/Inbox.txt")),
    )
}
