package md.vox.android.data

import md.vox.android.capturedomain.CaptureNoteTargetKind
import md.vox.android.capturedomain.CapturePlacementKind
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CapturePresetPaths
import md.vox.android.capturedomain.normalizedTranscriptProperty

/** The built-in Default Route's ID in [AndroidCaptureRepository]; the same on every install. */
internal const val DEFAULT_CAPTURE_PRESET_ID = "33333333-3333-4333-8333-333333333333"

/**
 * The local preset an earlier import of [route] became, or the sender's own preset when they open
 * their own link. Never the built-in one: every install has the same Default Route ID, so matching
 * it would replace the receiver's own Default with a stranger's settings (iOS `!isBuiltIn`).
 */
fun existingPresetFor(route: PortableRoute, presets: List<CapturePreset>, mappedPresetID: String?): CapturePreset? {
    val replaceable = presets.filterNot { it.id == DEFAULT_CAPTURE_PRESET_ID }
    return mappedPresetID?.let { id -> replaceable.firstOrNull { it.id == id } }
        ?: replaceable.firstOrNull { it.id == route.originID }
}

/**
 * What confirming a Route link saves: [preset], in place of [existing] or as a new Route.
 * [unusedSettings] and [literalTokens] are what the sheet has to say Android does differently.
 */
class PortableRouteImportPlan internal constructor(
    val preset: CapturePreset,
    val existing: CapturePreset?,
    val unusedSettings: List<PortableRouteUnusedSetting>,
    /** Tokens in the note path or attachments folder that Android writes as they are. */
    val literalTokens: List<String>,
)

/** Shared settings that have no Android counterpart. */
enum class PortableRouteUnusedSetting { MARKDOWN_TEMPLATE, RECORDING_QUALITY, GENERATED_METADATA }

private fun unusedSettings(route: PortableRoute) = listOfNotNull(
    PortableRouteUnusedSetting.MARKDOWN_TEMPLATE.takeIf { !route.destination?.markdownTemplatePath.isNullOrBlank() },
    PortableRouteUnusedSetting.RECORDING_QUALITY.takeIf { route.route.recordingQuality != null },
    PortableRouteUnusedSetting.GENERATED_METADATA.takeIf { route.route.writesGeneratedMetadata == true },
)

/** Delivery fills in tokens only in the note's file name, and `{title}` not even there. */
private fun literalTokens(preset: CapturePreset): List<String> {
    val note = if (preset.noteTargetKind == CaptureNoteTargetKind.EXISTING_NOTE) "" else preset.logicalFolder
    val name = if (preset.noteTargetKind == CaptureNoteTargetKind.EXISTING_NOTE) "" else preset.noteNameTemplate
    val token = Regex("\\{[A-Za-z0-9]+\\}")
    return (token.findAll("$note/${preset.attachmentsFolder}") + token.findAll(name).filter { it.value == "{title}" })
        .map { it.value }.distinct().toList()
}

sealed class PortableRouteImportError : Exception() {
    /** The Route is valid on iOS but has settings the Android preset store can't keep. */
    data object Unsupported : PortableRouteImportError()
    /** The store already holds as many Routes as it can. */
    data object TooManyRoutes : PortableRouteImportError()
}

/**
 * Plans the import of [route] before anything is offered, so Add Route or Replace Route can't be
 * refused by the preset store afterwards. A Route without a name (icon-only on iOS) becomes
 * [untitledName]. Nothing is shortened: a Route that doesn't fit is refused whole.
 */
fun planPortableRouteImport(
    route: PortableRoute,
    presets: List<CapturePreset>,
    mappedPresetID: String?,
    newPresetID: String,
    untitledName: String,
): PortableRouteImportPlan {
    val existing = existingPresetFor(route, presets, mappedPresetID)
    if (existing == null && presets.size >= StoredPresetLimits.PRESETS) throw PortableRouteImportError.TooManyRoutes
    val imported = try {
        if (existing != null) route.applyTo(existing) else route.makePreset(newPresetID)
    } catch (_: PortableRouteError) {
        throw PortableRouteImportError.Unsupported
    }
    val preset = if (imported.name.isBlank()) imported.copy(name = untitledName) else imported
    if (!StoredPresetLimits.accepts(preset)) throw PortableRouteImportError.Unsupported
    return PortableRouteImportPlan(preset, existing, unusedSettings(route), literalTokens(preset))
}

/**
 * The limits [AndroidCaptureRepository.saveCapturePreset] and the recording snapshot put on the
 * settings a Route link carries, which are tighter than the link's own.
 * PortableRouteImportInstrumentationTest holds this against the real store.
 */
internal object StoredPresetLimits {
    const val PRESETS = 24
    const val NAME = 64
    const val METADATA_FIELDS = 16
    const val METADATA_VALUE = 512
    const val PROMPT = 512
    const val INSTRUCTION = 4_096
    private const val EMOJI = 64
    private const val HEADING = 256
    private const val AUDIO_FILENAME = 1_024
    private const val ENTRY_FORMATTING = 16_384
    private val METADATA_NAME = Regex("^[A-Za-z0-9_-]{1,64}$")

    fun accepts(preset: CapturePreset): Boolean =
        preset.name.trim().length in 1..NAME &&
            (preset.emoji?.length ?: 0) <= EMOJI &&
            (preset.transcriptPropertyName.isBlank() || normalizedTranscriptProperty(preset.transcriptPropertyName) != null) &&
            preset.metadataFields.size <= METADATA_FIELDS &&
            preset.metadataFields.all { METADATA_NAME.matches(it.name.trim()) && it.value.length <= METADATA_VALUE } &&
            preset.metadataFields.distinctBy { it.name.trim().lowercase() }.size == preset.metadataFields.size &&
            CapturePresetPaths.folder(preset.logicalFolder) != null &&
            CapturePresetPaths.filename(preset.noteNameTemplate) != null &&
            (preset.noteTargetKind != CaptureNoteTargetKind.EXISTING_NOTE || CapturePresetPaths.existingNote(preset.existingNotePath) != null) &&
            (preset.placement != CapturePlacementKind.BENEATH_HEADING ||
                (preset.headingTitle.isNotBlank() && preset.headingTitle.length <= HEADING)) &&
            CapturePresetPaths.folder(preset.attachmentsFolder, allowEmpty = true) != null &&
            preset.audioFilenameTemplate.length <= AUDIO_FILENAME &&
            preset.entryPrefix.length <= ENTRY_FORMATTING && preset.entrySuffix.length <= ENTRY_FORMATTING &&
            preset.customProcessingInstruction.length <= INSTRUCTION &&
            preset.capturePrompt.length <= PROMPT
}
