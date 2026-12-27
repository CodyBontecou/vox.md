package md.vox.android.data

import java.net.URI
import java.net.URLDecoder
import java.text.BreakIterator
import java.util.Base64
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.intOrNull
import md.vox.android.capturedomain.CaptureAudioEmbedPlacement
import md.vox.android.capturedomain.CaptureAudioSaveMode
import md.vox.android.capturedomain.CaptureEntryTemplate
import md.vox.android.capturedomain.CaptureExportYAMLProperty
import md.vox.android.capturedomain.CaptureHeadingPosition
import md.vox.android.capturedomain.CaptureMetadataField
import md.vox.android.capturedomain.CaptureMetadataScope
import md.vox.android.capturedomain.CaptureMissingHeadingBehavior
import md.vox.android.capturedomain.CaptureNoteTargetKind
import md.vox.android.capturedomain.CapturePlacementKind
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CapturePresetEmoji
import md.vox.android.capturedomain.CapturePresetPaths
import md.vox.android.capturedomain.CaptureProcessingMode
import md.vox.android.capturedomain.CaptureProcessingScope
import md.vox.android.capturedomain.CaptureRollingPeriod
import md.vox.android.capturedomain.isBuiltIn
import md.vox.android.capturedomain.resolvingEntryTemplate

/**
 * A Route (Capture Preset) in the form that travels in a share link. Port of iOS
 * `PortableRoute` (Packages/VoxboardShared/.../PortableRoute.swift): the JSON keys, the base64url
 * encoding and the validation limits are identical so links work in both directions.
 *
 * It carries the Route's processing and note-shaping policy and its destination's note target,
 * placement and entry formatting, and never device-local state: no folder grants, absolute paths,
 * URL delivery endpoints, location policy or IDs the receiving device would reuse.
 */
data class PortableRoute(
    val schemaVersion: Int = CURRENT_SCHEMA_VERSION,
    /** The sender's preset ID. Importing the same link again replaces the earlier import. */
    val originID: String,
    /** The name of the folder the sender writes to, shown as "Pick the X folder". */
    val folderHint: String,
    val route: PortableRoutePolicy,
    val destination: PortableRouteDestination?,
) {
    companion object {
        const val CURRENT_SCHEMA_VERSION = 1

        /** The portable form of [preset]; entry templates are resolved into their prefix and suffix. */
        fun from(
            preset: CapturePreset,
            entryTemplates: List<CaptureEntryTemplate> = emptyList(),
            defaultFolderName: String? = null,
        ): PortableRoute {
            val resolved = preset.resolvingEntryTemplate(entryTemplates)
            return PortableRoute(
                originID = resolved.id,
                folderHint = PortableRouteCodec.sanitizedFolderHint(resolved.destination?.displayName ?: defaultFolderName.orEmpty()),
                route = PortableRoutePolicy.from(resolved),
                destination = PortableRouteDestination.from(resolved),
            )
        }
    }

    /** A new local preset with the given [id] and no folder of its own. */
    fun makePreset(id: String): CapturePreset = applyTo(PortableRouteMapping.blankPreset(id))

    /**
     * Copies the shared settings onto [existing], keeping its ID, folder, pin, location policy,
     * URL delivery and the other state that never travels.
     */
    fun applyTo(existing: CapturePreset): CapturePreset = PortableRouteMapping.apply(this, existing)
}

data class PortableRoutePolicy(
    val name: String,
    val symbolName: String,
    val emoji: String?,
    val staticFrontmatter: Map<String, String>,
    val transcriptPropertyName: String,
    val includeTranscriptInBody: Boolean,
    val metadataScope: String,
    val postProcessingMode: String,
    val customPostProcessingInstruction: String,
    val speakerDiarizationEnabled: Boolean,
    val captureProcessingEnabled: Boolean,
    val generateImageAltText: Boolean,
    val captureProcessingScope: String,
    val capturePrompt: String,
    /** Absent lets the receiving device pick from the Route's destination. */
    val writesGeneratedMetadata: Boolean?,
    val audioSaveMode: String,
    val audioFilenameTemplate: String,
    val attachmentsFolderName: String,
    val transcriptionEnabled: Boolean,
    /** Carried through unchanged: Android does not have a recording quality setting yet. */
    val recordingQuality: String?,
    val yamlProperties: List<String>,
    val embedAudioInMarkdown: Boolean,
    val audioEmbedPlacement: String,
) {
    companion object {
        fun from(preset: CapturePreset) = PortableRoutePolicy(
            name = preset.name,
            symbolName = PortableRouteMapping.portableSymbol(preset.symbol),
            emoji = CapturePresetEmoji.normalized(preset.emoji),
            staticFrontmatter = preset.metadataFields.associate { it.name to it.value },
            transcriptPropertyName = preset.transcriptPropertyName,
            includeTranscriptInBody = preset.includeTranscriptInBody,
            metadataScope = if (preset.metadataScope == CaptureMetadataScope.ENTRY) "entry" else "document",
            postProcessingMode = when (preset.processingMode) {
                CaptureProcessingMode.NONE -> "none"
                CaptureProcessingMode.CLEAN -> "clean"
                CaptureProcessingMode.TODO_LIST -> "todoList"
                CaptureProcessingMode.MEETING_NOTES -> "meetingNotes"
                CaptureProcessingMode.CUSTOM -> "custom"
            },
            customPostProcessingInstruction = preset.customProcessingInstruction,
            speakerDiarizationEnabled = preset.speakerDiarizationEnabled,
            captureProcessingEnabled = preset.processingEnabled,
            generateImageAltText = preset.generateImageAltText,
            captureProcessingScope = when (preset.processingScope) {
                CaptureProcessingScope.BOTH -> "both"
                CaptureProcessingScope.VOICE_ONLY -> "voiceOnly"
                CaptureProcessingScope.TEXT_ONLY -> "textOnly"
            },
            capturePrompt = preset.capturePrompt,
            writesGeneratedMetadata = null,
            audioSaveMode = when (preset.audioSaveMode) {
                CaptureAudioSaveMode.OFF -> "off"
                CaptureAudioSaveMode.ALONGSIDE_NOTE -> "alongsideTranscript"
                CaptureAudioSaveMode.ATTACHMENTS_FOLDER -> "attachmentsFolder"
            },
            audioFilenameTemplate = preset.audioFilenameTemplate,
            attachmentsFolderName = preset.attachmentsFolder,
            transcriptionEnabled = preset.transcriptionEnabled,
            recordingQuality = null,
            yamlProperties = preset.exportSettings.yamlProperties.map(PortableRouteMapping::yamlWire).sorted(),
            embedAudioInMarkdown = preset.embedAudioInMarkdown,
            audioEmbedPlacement = if (preset.audioEmbedPlacement == CaptureAudioEmbedPlacement.BEFORE_TEXT) "top" else "bottom",
        )
    }
}

sealed interface PortableNoteTarget {
    data class NewNote(val pathTemplate: String) : PortableNoteTarget
    data class RollingNote(val pathTemplate: String, val period: String) : PortableNoteTarget
    data class ExistingNote(val relativePath: String) : PortableNoteTarget
}

sealed interface PortablePlacement {
    data object Append : PortablePlacement
    data object Prepend : PortablePlacement
    data class BeneathHeading(
        val title: String,
        val level: Int?,
        val missingHeadingBehavior: String,
        val headingPosition: String,
    ) : PortablePlacement
}

/** A destination without its folder: note target, placement and entry formatting. */
data class PortableRouteDestination(
    val noteTarget: PortableNoteTarget,
    val placement: PortablePlacement = PortablePlacement.Append,
    val entryPrefix: String = "",
    val entrySuffix: String = "",
    val markdownTemplatePath: String? = null,
    val attachmentsFolderName: String = "attachments",
    val retryProtectionEnabled: Boolean = false,
) {
    companion object {
        fun from(preset: CapturePreset) = PortableRouteDestination(
            noteTarget = when (preset.noteTargetKind) {
                CaptureNoteTargetKind.NEW_NOTE ->
                    PortableNoteTarget.NewNote(PortableRouteMapping.joinPath(preset.logicalFolder, preset.noteNameTemplate))
                CaptureNoteTargetKind.ROLLING_NOTE -> PortableNoteTarget.RollingNote(
                    PortableRouteMapping.joinPath(preset.logicalFolder, preset.noteNameTemplate),
                    preset.rollingPeriod.name.lowercase(),
                )
                CaptureNoteTargetKind.EXISTING_NOTE -> PortableNoteTarget.ExistingNote(preset.existingNotePath.trim('/'))
            },
            placement = when (preset.placement) {
                CapturePlacementKind.APPEND -> PortablePlacement.Append
                CapturePlacementKind.PREPEND -> PortablePlacement.Prepend
                CapturePlacementKind.BENEATH_HEADING -> PortablePlacement.BeneathHeading(
                    title = preset.headingTitle.trim(),
                    level = preset.headingLevel,
                    missingHeadingBehavior = if (preset.missingHeadingBehavior == CaptureMissingHeadingBehavior.CREATE) "create" else "fail",
                    headingPosition = if (preset.headingPosition == CaptureHeadingPosition.BOTTOM) "bottom" else "top",
                )
            },
            entryPrefix = preset.entryPrefix,
            entrySuffix = preset.entrySuffix,
            markdownTemplatePath = null,
            attachmentsFolderName = preset.attachmentsFolder,
            retryProtectionEnabled = preset.retryProtectionEnabled,
        )
    }
}

sealed class PortableRouteError : Exception() {
    data object TooLarge : PortableRouteError()
    data object Malformed : PortableRouteError()
    data class UnsupportedVersion(val version: Int) : PortableRouteError()
    data class UnknownField(val field: String) : PortableRouteError()
    data class InvalidField(val field: String) : PortableRouteError()
}

/**
 * Encodes a [PortableRoute] as base64url compact JSON (sorted keys, `/` escaped, like iOS) and
 * decodes it with strict validation: size cap, schema version, known fields only and length
 * limits on every text field. Nothing in a payload is ever executed.
 */
object PortableRouteCodec {
    const val MAXIMUM_PAYLOAD_LENGTH = 12_000
    const val MAXIMUM_NAME_LENGTH = 120
    const val MAXIMUM_INSTRUCTION_LENGTH = 2_000
    const val MAXIMUM_PROMPT_LENGTH = 500
    const val MAXIMUM_FRONTMATTER_ENTRIES = 40
    const val MAXIMUM_FRONTMATTER_KEY_LENGTH = 64
    const val MAXIMUM_FRONTMATTER_VALUE_LENGTH = 1_000
    const val MAXIMUM_ENTRY_FORMATTING_LENGTH = 4_000
    const val MAXIMUM_PATH_LENGTH = 512
    const val MAXIMUM_FOLDER_HINT_LENGTH = 255
    private const val BESIDE_NOTE_ATTACHMENTS_FOLDER = "{{note-folder}}"

    private val topLevelKeys = setOf("schemaVersion", "originID", "folderHint", "route", "destination")
    private val routeKeys = setOf(
        "name", "symbolName", "emoji", "staticFrontmatter", "transcriptPropertyName",
        "includeTranscriptInBody", "metadataScope", "postProcessingMode",
        "customPostProcessingInstruction", "speakerDiarizationEnabled",
        "captureProcessingEnabled", "generateImageAltText", "captureProcessingScope",
        "capturePrompt", "writesGeneratedMetadata", "audioSaveMode", "audioFilenameTemplate", "attachmentsFolderName",
        "transcriptionEnabled", "recordingQuality", "yamlProperties", "embedAudioInMarkdown",
        "audioEmbedPlacement",
    )
    private val destinationKeys = setOf(
        "noteTarget", "placement", "entryPrefix", "entrySuffix", "markdownTemplatePath",
        "attachmentsFolderName", "retryProtectionEnabled",
    )
    private val noteTargetKeys = setOf("kind", "pathTemplate", "period", "relativePath")
    private val placementKeys = setOf("kind", "selector", "missingHeadingBehavior", "headingPosition")

    private val metadataScopes = setOf("document", "entry")
    private val processingModes = setOf("none", "clean", "todoList", "meetingNotes", "custom")
    private val processingScopes = setOf("both", "voiceOnly", "textOnly")
    private val audioSaveModes = setOf("off", "alongsideTranscript", "attachmentsFolder")
    private val audioEmbedPlacements = setOf("top", "bottom")
    private val recordingQualities = setOf("speech", "high", "lossless")
    private val yamlProperties = setOf("id", "text", "date", "duration", "modelUsed", "language")
    private val rollingPeriods = setOf("daily", "weekly", "monthly", "quarterly", "yearly")

    fun encode(route: PortableRoute): String {
        validate(route)
        val json = jsonObject(route).toString().replace("/", "\\/")
        val payload = Base64.getUrlEncoder().withoutPadding().encodeToString(json.toByteArray(Charsets.UTF_8))
        if (payload.length > MAXIMUM_PAYLOAD_LENGTH) throw PortableRouteError.TooLarge
        return payload
    }

    fun decode(payload: String): PortableRoute {
        if (payload.length > MAXIMUM_PAYLOAD_LENGTH) throw PortableRouteError.TooLarge
        val bytes = base64UrlDecoded(payload) ?: throw PortableRouteError.Malformed
        val text = try {
            Charsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)).toString()
        } catch (_: java.nio.charset.CharacterCodingException) {
            throw PortableRouteError.Malformed
        }
        val root = try {
            Json.parseToJsonElement(text) as? JsonObject
        } catch (_: Exception) {
            null
        } ?: throw PortableRouteError.Malformed
        val version = (root["schemaVersion"] as? JsonPrimitive)?.takeIf { !it.isString }?.intOrNull
            ?: throw PortableRouteError.Malformed
        if (version != PortableRoute.CURRENT_SCHEMA_VERSION) throw PortableRouteError.UnsupportedVersion(version)
        requireKnownKeys(root, topLevelKeys, "")
        val route = root["route"] as? JsonObject ?: throw PortableRouteError.Malformed
        requireKnownKeys(route, routeKeys, "route.")
        val destination = root["destination"]?.let { it as? JsonObject ?: throw PortableRouteError.Malformed }
        if (destination != null) {
            requireKnownKeys(destination, destinationKeys, "destination.")
            (destination["noteTarget"] as? JsonObject)?.let { requireKnownKeys(it, noteTargetKeys, "destination.noteTarget.") }
            (destination["placement"] as? JsonObject)?.let { requireKnownKeys(it, placementKeys, "destination.placement.") }
        }
        val decoded = try {
            PortableRoute(
                schemaVersion = version,
                originID = root.string("originID"),
                folderHint = root.string("folderHint"),
                route = decodePolicy(route),
                destination = destination?.let(::decodeDestination),
            )
        } catch (error: PortableRouteError) {
            throw error
        } catch (_: Exception) {
            throw PortableRouteError.Malformed
        }
        validate(decoded)
        return decoded
    }

    fun validate(route: PortableRoute) {
        if (route.schemaVersion != PortableRoute.CURRENT_SCHEMA_VERSION) {
            throw PortableRouteError.UnsupportedVersion(route.schemaVersion)
        }
        check(route.originID, "originID", max = 200, allowsEmpty = false)
        check(route.folderHint, "folderHint", max = MAXIMUM_FOLDER_HINT_LENGTH)
        if ('/' in route.folderHint || '\\' in route.folderHint || route.folderHint.startsWith("~")) {
            throw PortableRouteError.InvalidField("folderHint")
        }

        val policy = route.route
        check(policy.name, "route.name", max = MAXIMUM_NAME_LENGTH)
        check(policy.symbolName, "route.symbolName", max = 64)
        if (!policy.symbolName.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '.' }) {
            throw PortableRouteError.InvalidField("route.symbolName")
        }
        policy.emoji?.let { if (CapturePresetEmoji.normalized(it) != it) throw PortableRouteError.InvalidField("route.emoji") }
        if (policy.staticFrontmatter.size > MAXIMUM_FRONTMATTER_ENTRIES) throw PortableRouteError.InvalidField("route.staticFrontmatter")
        for ((key, value) in policy.staticFrontmatter) {
            check(key, "route.staticFrontmatter", max = MAXIMUM_FRONTMATTER_KEY_LENGTH, allowsEmpty = false)
            check(value, "route.staticFrontmatter", max = MAXIMUM_FRONTMATTER_VALUE_LENGTH, allowsNewlines = true)
        }
        check(policy.transcriptPropertyName, "route.transcriptPropertyName", max = MAXIMUM_FRONTMATTER_KEY_LENGTH)
        check(
            policy.customPostProcessingInstruction,
            "route.customPostProcessingInstruction",
            max = MAXIMUM_INSTRUCTION_LENGTH,
            allowsNewlines = true,
        )
        check(policy.capturePrompt, "route.capturePrompt", max = MAXIMUM_PROMPT_LENGTH, allowsNewlines = true)
        check(policy.audioFilenameTemplate, "route.audioFilenameTemplate", max = MAXIMUM_PATH_LENGTH)
        checkFolderName(policy.attachmentsFolderName, "route.attachmentsFolderName")

        val destination = route.destination ?: return
        when (val target = destination.noteTarget) {
            is PortableNoteTarget.NewNote -> checkRelativePath(target.pathTemplate, "destination.noteTarget")
            is PortableNoteTarget.RollingNote -> checkRelativePath(target.pathTemplate, "destination.noteTarget")
            is PortableNoteTarget.ExistingNote -> checkRelativePath(target.relativePath, "destination.noteTarget")
        }
        (destination.placement as? PortablePlacement.BeneathHeading)?.let { heading ->
            check(heading.title, "destination.placement", max = MAXIMUM_NAME_LENGTH, allowsEmpty = false)
            if (heading.level != null && heading.level !in 1..6) throw PortableRouteError.InvalidField("destination.placement")
        }
        check(destination.entryPrefix, "destination.entryPrefix", max = MAXIMUM_ENTRY_FORMATTING_LENGTH, allowsNewlines = true)
        check(destination.entrySuffix, "destination.entrySuffix", max = MAXIMUM_ENTRY_FORMATTING_LENGTH, allowsNewlines = true)
        destination.markdownTemplatePath?.let { checkRelativePath(it, "destination.markdownTemplatePath") }
        checkFolderName(destination.attachmentsFolderName, "destination.attachmentsFolderName")
    }

    /** A folder name that passes [validate]: no separators, no leading `~`, capped, no control characters. */
    fun sanitizedFolderHint(name: String): String =
        name.map { if (it == '/' || it == '\\' || Character.getType(it) == Character.CONTROL.toInt()) ' ' else it }
            .joinToString("")
            .trim()
            .trimStart('~')
            .trim()
            .let { hint -> if (graphemeCount(hint) > MAXIMUM_FOLDER_HINT_LENGTH) hint.take(MAXIMUM_FOLDER_HINT_LENGTH) else hint }

    // region JSON

    private fun jsonObject(route: PortableRoute): JsonObject = sorted(
        "schemaVersion" to JsonPrimitive(route.schemaVersion),
        "originID" to JsonPrimitive(route.originID),
        "folderHint" to JsonPrimitive(route.folderHint),
        "route" to policyJson(route.route),
        "destination" to route.destination?.let(::destinationJson),
    )

    private fun policyJson(policy: PortableRoutePolicy) = sorted(
        "name" to JsonPrimitive(policy.name),
        "symbolName" to JsonPrimitive(policy.symbolName),
        "emoji" to policy.emoji?.let(::JsonPrimitive),
        "staticFrontmatter" to sorted(*policy.staticFrontmatter.map { (key, value) -> key to JsonPrimitive(value) }.toTypedArray()),
        "transcriptPropertyName" to JsonPrimitive(policy.transcriptPropertyName),
        "includeTranscriptInBody" to JsonPrimitive(policy.includeTranscriptInBody),
        "metadataScope" to JsonPrimitive(policy.metadataScope),
        "postProcessingMode" to JsonPrimitive(policy.postProcessingMode),
        "customPostProcessingInstruction" to JsonPrimitive(policy.customPostProcessingInstruction),
        "speakerDiarizationEnabled" to JsonPrimitive(policy.speakerDiarizationEnabled),
        "captureProcessingEnabled" to JsonPrimitive(policy.captureProcessingEnabled),
        "generateImageAltText" to JsonPrimitive(policy.generateImageAltText),
        "captureProcessingScope" to JsonPrimitive(policy.captureProcessingScope),
        "capturePrompt" to JsonPrimitive(policy.capturePrompt),
        "writesGeneratedMetadata" to policy.writesGeneratedMetadata?.let(::JsonPrimitive),
        "audioSaveMode" to JsonPrimitive(policy.audioSaveMode),
        "audioFilenameTemplate" to JsonPrimitive(policy.audioFilenameTemplate),
        "attachmentsFolderName" to JsonPrimitive(policy.attachmentsFolderName),
        "transcriptionEnabled" to JsonPrimitive(policy.transcriptionEnabled),
        "recordingQuality" to policy.recordingQuality?.let(::JsonPrimitive),
        "yamlProperties" to JsonArray(policy.yamlProperties.map(::JsonPrimitive)),
        "embedAudioInMarkdown" to JsonPrimitive(policy.embedAudioInMarkdown),
        "audioEmbedPlacement" to JsonPrimitive(policy.audioEmbedPlacement),
    )

    private fun destinationJson(destination: PortableRouteDestination) = sorted(
        "noteTarget" to when (val target = destination.noteTarget) {
            is PortableNoteTarget.NewNote -> sorted("kind" to JsonPrimitive("newNote"), "pathTemplate" to JsonPrimitive(target.pathTemplate))
            is PortableNoteTarget.RollingNote -> sorted(
                "kind" to JsonPrimitive("rollingNote"),
                "pathTemplate" to JsonPrimitive(target.pathTemplate),
                "period" to JsonPrimitive(target.period),
            )
            is PortableNoteTarget.ExistingNote -> sorted("kind" to JsonPrimitive("existingNote"), "relativePath" to JsonPrimitive(target.relativePath))
        },
        "placement" to when (val placement = destination.placement) {
            PortablePlacement.Append -> sorted("kind" to JsonPrimitive("append"))
            PortablePlacement.Prepend -> sorted("kind" to JsonPrimitive("prepend"))
            is PortablePlacement.BeneathHeading -> sorted(
                "kind" to JsonPrimitive("beneathHeading"),
                "selector" to sorted("title" to JsonPrimitive(placement.title), "level" to placement.level?.let(::JsonPrimitive)),
                "missingHeadingBehavior" to JsonPrimitive(placement.missingHeadingBehavior),
                "headingPosition" to JsonPrimitive(placement.headingPosition),
            )
        },
        "entryPrefix" to JsonPrimitive(destination.entryPrefix),
        "entrySuffix" to JsonPrimitive(destination.entrySuffix),
        "markdownTemplatePath" to destination.markdownTemplatePath?.let(::JsonPrimitive),
        "attachmentsFolderName" to JsonPrimitive(destination.attachmentsFolderName),
        "retryProtectionEnabled" to JsonPrimitive(destination.retryProtectionEnabled),
    )

    /** Sorted keys like Swift's `.sortedKeys`; absent values (nil optionals) are omitted. */
    private fun sorted(vararg entries: Pair<String, JsonElement?>): JsonObject =
        JsonObject(entries.filter { it.second != null }.sortedBy { it.first }.associate { it.first to it.second!! })

    private fun decodePolicy(route: JsonObject) = PortableRoutePolicy(
        name = route.string("name"),
        symbolName = route.string("symbolName"),
        emoji = route.optionalString("emoji"),
        staticFrontmatter = (route["staticFrontmatter"] as? JsonObject ?: throw PortableRouteError.Malformed)
            .mapValues { (_, value) -> value.stringValue() },
        transcriptPropertyName = route.string("transcriptPropertyName"),
        includeTranscriptInBody = route.boolean("includeTranscriptInBody"),
        metadataScope = route.choice("metadataScope", metadataScopes),
        postProcessingMode = route.choice("postProcessingMode", processingModes),
        customPostProcessingInstruction = route.string("customPostProcessingInstruction"),
        speakerDiarizationEnabled = route.boolean("speakerDiarizationEnabled"),
        captureProcessingEnabled = route.boolean("captureProcessingEnabled"),
        generateImageAltText = route.boolean("generateImageAltText"),
        captureProcessingScope = route.choice("captureProcessingScope", processingScopes),
        capturePrompt = route.string("capturePrompt"),
        writesGeneratedMetadata = route.optionalBoolean("writesGeneratedMetadata"),
        audioSaveMode = route.choice("audioSaveMode", audioSaveModes),
        audioFilenameTemplate = route.string("audioFilenameTemplate"),
        attachmentsFolderName = route.string("attachmentsFolderName"),
        transcriptionEnabled = route.boolean("transcriptionEnabled"),
        recordingQuality = route.optionalString("recordingQuality")?.also { if (it !in recordingQualities) throw PortableRouteError.Malformed },
        yamlProperties = (route["yamlProperties"] as? JsonArray ?: throw PortableRouteError.Malformed)
            .map { it.stringValue().also { name -> if (name !in yamlProperties) throw PortableRouteError.Malformed } },
        embedAudioInMarkdown = route.boolean("embedAudioInMarkdown"),
        audioEmbedPlacement = route.choice("audioEmbedPlacement", audioEmbedPlacements),
    )

    private fun decodeDestination(destination: JsonObject): PortableRouteDestination {
        val target = destination["noteTarget"] as? JsonObject ?: throw PortableRouteError.Malformed
        val placement = destination["placement"] as? JsonObject ?: throw PortableRouteError.Malformed
        return PortableRouteDestination(
            noteTarget = when (target.string("kind")) {
                "newNote" -> PortableNoteTarget.NewNote(target.string("pathTemplate"))
                "rollingNote" -> PortableNoteTarget.RollingNote(target.string("pathTemplate"), target.choice("period", rollingPeriods))
                "existingNote" -> PortableNoteTarget.ExistingNote(target.string("relativePath"))
                else -> throw PortableRouteError.Malformed
            },
            placement = when (placement.string("kind")) {
                "append" -> PortablePlacement.Append
                "prepend" -> PortablePlacement.Prepend
                "beneathHeading" -> {
                    val selector = placement["selector"] as? JsonObject ?: throw PortableRouteError.Malformed
                    PortablePlacement.BeneathHeading(
                        title = selector.string("title"),
                        level = selector["level"]?.takeUnless { it is JsonNull }?.let {
                            (it as? JsonPrimitive)?.takeIf { primitive -> !primitive.isString }?.intOrNull ?: throw PortableRouteError.Malformed
                        },
                        missingHeadingBehavior = placement.optionalString("missingHeadingBehavior")
                            ?.also { if (it != "fail" && it != "create") throw PortableRouteError.Malformed } ?: "fail",
                        headingPosition = placement.optionalString("headingPosition")
                            ?.also { if (it != "top" && it != "bottom") throw PortableRouteError.Malformed } ?: "top",
                    )
                }
                else -> throw PortableRouteError.Malformed
            },
            entryPrefix = destination.string("entryPrefix"),
            entrySuffix = destination.string("entrySuffix"),
            markdownTemplatePath = destination.optionalString("markdownTemplatePath"),
            attachmentsFolderName = destination.string("attachmentsFolderName"),
            retryProtectionEnabled = destination.boolean("retryProtectionEnabled"),
        )
    }

    private fun JsonElement.stringValue(): String =
        (this as? JsonPrimitive)?.takeIf { it.isString }?.content ?: throw PortableRouteError.Malformed

    private fun JsonObject.string(key: String): String = (this[key] ?: throw PortableRouteError.Malformed).stringValue()

    private fun JsonObject.optionalString(key: String): String? =
        this[key]?.takeUnless { it is JsonNull }?.stringValue()

    private fun JsonObject.choice(key: String, allowed: Set<String>): String =
        string(key).also { if (it !in allowed) throw PortableRouteError.Malformed }

    private fun JsonObject.boolean(key: String): Boolean =
        ((this[key] as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull) ?: throw PortableRouteError.Malformed

    private fun JsonObject.optionalBoolean(key: String): Boolean? =
        this[key]?.takeUnless { it is JsonNull }?.let {
            (it as? JsonPrimitive)?.takeIf { primitive -> !primitive.isString }?.booleanOrNull ?: throw PortableRouteError.Malformed
        }

    private fun requireKnownKeys(objectValue: JsonObject, allowed: Set<String>, path: String) {
        objectValue.keys.sorted().firstOrNull { it !in allowed }?.let { throw PortableRouteError.UnknownField(path + it) }
    }

    // endregion

    // region Validation helpers

    private fun graphemeCount(value: String): Int {
        val iterator = BreakIterator.getCharacterInstance()
        iterator.setText(value)
        var count = 0
        while (iterator.next() != BreakIterator.DONE) count++
        return count
    }

    private fun check(
        value: String,
        field: String,
        max: Int,
        allowsEmpty: Boolean = true,
        allowsNewlines: Boolean = false,
    ) {
        if (graphemeCount(value) > max || (!allowsEmpty && value.isEmpty())) throw PortableRouteError.InvalidField(field)
        val forbidden = value.codePoints().toArray().any { scalar ->
            Character.getType(scalar) == Character.CONTROL.toInt() &&
                !(allowsNewlines && (scalar == '\n'.code || scalar == '\t'.code || scalar == '\r'.code))
        }
        if (forbidden) throw PortableRouteError.InvalidField(field)
    }

    private fun checkRelativePath(path: String, field: String) {
        check(path, field, max = MAXIMUM_PATH_LENGTH, allowsEmpty = false)
        if (!isValidRelativePath(path)) throw PortableRouteError.InvalidField(field)
    }

    /** Mirrors iOS `CapturePathValidation.validateRelativePath`. */
    internal fun isValidRelativePath(path: String): Boolean {
        if (path.isEmpty() || path.startsWith("/") || path.startsWith("~") || '\\' in path || '\u0000' in path) return false
        return path.split('/').all { it.isNotEmpty() && it != "." && it != ".." }
    }

    /** Empty and the beside-note sentinel are valid; anything else must be a relative path. */
    private fun checkFolderName(name: String, field: String) {
        if (name.isEmpty() || name == BESIDE_NOTE_ATTACHMENTS_FOLDER) return
        checkRelativePath(name, field)
    }

    internal fun isBesideNoteFolder(name: String) = name == BESIDE_NOTE_ATTACHMENTS_FOLDER

    private fun base64UrlDecoded(string: String): ByteArray? {
        if (!string.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '-' || it == '_' }) return null
        if (string.length % 4 == 1) return null
        return runCatching { Base64.getUrlDecoder().decode(string) }.getOrNull()
    }

    // endregion
}

/**
 * The share link format: `https://vox.isolated.tech/r#<payload>`, where the payload sits in the
 * fragment so it never reaches the web server. The page at `/r` opens
 * `voxboard://route-import?d=<payload>`.
 */
object PortableRouteLink {
    const val WEB_HOST = "vox.isolated.tech"
    const val WEB_PATH = "/r"
    const val IMPORT_HOST = "route-import"
    private const val URL_SCHEME = "voxboard"

    fun shareUrl(route: PortableRoute): String = "https://$WEB_HOST$WEB_PATH#${PortableRouteCodec.encode(route)}"

    fun importUrl(payload: String): String = "$URL_SCHEME://$IMPORT_HOST?d=$payload"

    /** Whether [url] is a Route link: the https share link or the app's `voxboard://route-import` link. */
    fun isRouteLink(url: String): Boolean {
        val uri = parse(url) ?: return false
        return when (uri.scheme?.lowercase()) {
            "https" -> uri.host?.lowercase() == WEB_HOST && (uri.path == WEB_PATH || uri.path == "$WEB_PATH/")
            URL_SCHEME -> uri.host?.lowercase() == IMPORT_HOST
            else -> false
        }
    }

    /**
     * The payload of a Route link, or null when [url] is not one or has none. The https fragment
     * is either `<payload>` or `&`-separated parts that may include `d=<payload>` and the web
     * page's `code=<offer code>`, which the app ignores.
     */
    fun payload(url: String): String? {
        if (!isRouteLink(url)) return null
        val uri = parse(url) ?: return null
        if (uri.scheme?.lowercase() == URL_SCHEME) {
            return uri.rawQuery?.split('&')
                ?.firstOrNull { it.startsWith("d=") }
                ?.let { URLDecoder.decode(it.removePrefix("d="), "UTF-8") }
                ?.takeIf(String::isNotEmpty)
        }
        val fragment = uri.rawFragment?.takeIf(String::isNotEmpty) ?: return null
        for (part in fragment.split('&').filter(String::isNotEmpty)) {
            if (part.startsWith("d=")) return part.removePrefix("d=")
            if ('=' !in part) return part
        }
        return null
    }

    private fun parse(url: String): URI? = runCatching { URI(url) }.getOrNull()
}

/**
 * The local preset an earlier import of [route] became, or the sender's own preset when they open
 * their own link. Never a built-in one: every install has the same Default Route ID, so matching it
 * would replace the receiver's own Default with a stranger's settings (iOS `!isBuiltIn`).
 */
fun existingPresetFor(route: PortableRoute, presets: List<CapturePreset>, mappedPresetID: String?): CapturePreset? {
    val replaceable = presets.filterNot(CapturePreset::isBuiltIn)
    return mappedPresetID?.let { id -> replaceable.firstOrNull { it.id == id } }
        ?: replaceable.firstOrNull { it.id == route.originID }
}

/** What confirming a Route link saves: [preset], in place of [existing] or as a new Route. */
class PortableRouteImportPlan internal constructor(val preset: CapturePreset, val existing: CapturePreset?)

sealed class PortableRouteImportError : Exception() {
    /** The Route is valid on iOS but has settings the Android preset store can't keep. */
    data object Unsupported : PortableRouteImportError()
    /** The store already holds as many Routes as it can. */
    data object TooManyRoutes : PortableRouteImportError()
}

/**
 * Plans the import of [route] before anything is offered: the planned preset has passed the preset
 * store's own validation, so Add Route or Replace Route can't be refused afterwards. A Route
 * without a name (icon-only on iOS) becomes [untitledName].
 */
fun planPortableRouteImport(
    route: PortableRoute,
    presets: List<CapturePreset>,
    mappedPresetID: String?,
    newPresetID: String,
    untitledName: String,
): PortableRouteImportPlan {
    val existing = existingPresetFor(route, presets, mappedPresetID)
    if (existing == null && presets.size >= MAX_CAPTURE_PRESETS) throw PortableRouteImportError.TooManyRoutes
    val preset = try {
        val imported = if (existing != null) route.applyTo(existing) else route.makePreset(newPresetID)
        normalizeCapturePreset(if (imported.name.isBlank()) imported.copy(name = untitledName) else imported)
    } catch (_: PortableRouteError) {
        throw PortableRouteImportError.Unsupported
    } catch (_: IllegalArgumentException) {
        throw PortableRouteImportError.Unsupported
    }
    return PortableRouteImportPlan(preset, existing)
}

/** Conversion between the portable form and Android's Capture Preset. */
internal object PortableRouteMapping {
    private val symbolsToPortable = mapOf(
        "description" to "doc.text",
        "mic" to "mic",
        "checklist" to "checklist",
        "lightbulb" to "lightbulb",
        "work" to "briefcase",
        "favorite" to "heart",
    )
    private val symbolsFromPortable = symbolsToPortable.entries.associate { (android, portable) -> portable to android }

    fun portableSymbol(symbol: String): String =
        symbolsToPortable[symbol] ?: symbol.takeIf { s -> s.isNotEmpty() && s.all { it.isLetterOrDigit() && it.code < 128 || it == '.' } } ?: "doc.text"

    fun androidSymbol(symbol: String): String = symbolsFromPortable[symbol] ?: "description"

    fun yamlWire(property: CaptureExportYAMLProperty): String = when (property) {
        CaptureExportYAMLProperty.ID -> "id"
        CaptureExportYAMLProperty.TEXT -> "text"
        CaptureExportYAMLProperty.DATE -> "date"
        CaptureExportYAMLProperty.DURATION -> "duration"
        CaptureExportYAMLProperty.MODEL_USED -> "modelUsed"
        CaptureExportYAMLProperty.LANGUAGE -> "language"
    }

    fun joinPath(folder: String, name: String): String =
        listOf(folder.trim('/'), name).filter(String::isNotEmpty).joinToString("/")

    fun blankPreset(id: String) = CapturePreset(
        id = id,
        name = "",
        symbol = "description",
        revision = 1,
        logicalFolder = "Inbox",
        noteNameTemplate = "capture-{id}.md",
        metadataFields = emptyList(),
    )

    fun apply(portable: PortableRoute, existing: CapturePreset): CapturePreset {
        val policy = portable.route
        var preset = existing.copy(
            // Replacing a Route that was turned off turns it back on, like iOS.
            isEnabled = true,
            name = policy.name,
            symbol = androidSymbol(policy.symbolName),
            emoji = policy.emoji,
            metadataFields = policy.staticFrontmatter.toSortedMap().map { (name, value) -> CaptureMetadataField(name, value) },
            transcriptPropertyName = policy.transcriptPropertyName,
            includeTranscriptInBody = policy.includeTranscriptInBody,
            metadataScope = if (policy.metadataScope == "entry") CaptureMetadataScope.ENTRY else CaptureMetadataScope.DOCUMENT,
            processingMode = when (policy.postProcessingMode) {
                "none" -> CaptureProcessingMode.NONE
                "todoList" -> CaptureProcessingMode.TODO_LIST
                "meetingNotes" -> CaptureProcessingMode.MEETING_NOTES
                "custom" -> CaptureProcessingMode.CUSTOM
                else -> CaptureProcessingMode.CLEAN
            },
            customProcessingInstruction = policy.customPostProcessingInstruction,
            speakerDiarizationEnabled = policy.speakerDiarizationEnabled,
            transcriptionEnabled = policy.transcriptionEnabled,
            processingEnabled = policy.captureProcessingEnabled,
            generateImageAltText = policy.generateImageAltText,
            processingScope = when (policy.captureProcessingScope) {
                "voiceOnly" -> CaptureProcessingScope.VOICE_ONLY
                "textOnly" -> CaptureProcessingScope.TEXT_ONLY
                else -> CaptureProcessingScope.BOTH
            },
            capturePrompt = policy.capturePrompt,
            audioSaveMode = when (policy.audioSaveMode) {
                "alongsideTranscript" -> CaptureAudioSaveMode.ALONGSIDE_NOTE
                "attachmentsFolder" -> CaptureAudioSaveMode.ATTACHMENTS_FOLDER
                else -> CaptureAudioSaveMode.OFF
            },
            audioFilenameTemplate = policy.audioFilenameTemplate,
            embedAudioInMarkdown = policy.embedAudioInMarkdown,
            audioEmbedPlacement = if (policy.audioEmbedPlacement == "top") CaptureAudioEmbedPlacement.BEFORE_TEXT else CaptureAudioEmbedPlacement.AFTER_TEXT,
            attachmentsFolder = attachmentsFolder(portable.destination?.attachmentsFolderName ?: policy.attachmentsFolderName, existing.attachmentsFolder),
        )
        if (policy.yamlProperties.isNotEmpty()) {
            preset = preset.copy(
                exportSettings = preset.exportSettings.copy(
                    yamlProperties = policy.yamlProperties.mapNotNull { wire ->
                        CaptureExportYAMLProperty.entries.firstOrNull { yamlWire(it) == wire }
                    }.toSet(),
                ),
            )
        }
        portable.destination?.let { preset = applyDestination(it, preset) }
        return preset
    }

    private fun attachmentsFolder(name: String, fallback: String): String {
        if (PortableRouteCodec.isBesideNoteFolder(name)) return fallback
        return CapturePresetPaths.folder(name, allowEmpty = true) ?: throw PortableRouteError.InvalidField("destination.attachmentsFolderName")
    }

    private fun applyDestination(destination: PortableRouteDestination, preset: CapturePreset): CapturePreset {
        var next = preset.copy(
            entryPrefix = destination.entryPrefix,
            entrySuffix = destination.entrySuffix,
            entryTemplateID = null,
            retryProtectionEnabled = destination.retryProtectionEnabled,
        )
        next = when (val target = destination.noteTarget) {
            is PortableNoteTarget.ExistingNote -> {
                val path = CapturePresetPaths.existingNote(target.relativePath)
                    ?: throw PortableRouteError.InvalidField("destination.noteTarget")
                next.copy(noteTargetKind = CaptureNoteTargetKind.EXISTING_NOTE, existingNotePath = path)
            }
            is PortableNoteTarget.NewNote -> withTemplate(next, CaptureNoteTargetKind.NEW_NOTE, target.pathTemplate)
            is PortableNoteTarget.RollingNote -> withTemplate(next, CaptureNoteTargetKind.ROLLING_NOTE, target.pathTemplate)
                .copy(rollingPeriod = CaptureRollingPeriod.valueOf(target.period.uppercase()))
        }
        return when (val placement = destination.placement) {
            PortablePlacement.Append -> next.copy(placement = CapturePlacementKind.APPEND)
            PortablePlacement.Prepend -> next.copy(placement = CapturePlacementKind.PREPEND)
            is PortablePlacement.BeneathHeading -> next.copy(
                placement = CapturePlacementKind.BENEATH_HEADING,
                headingTitle = placement.title,
                headingLevel = placement.level ?: 1,
                missingHeadingBehavior = if (placement.missingHeadingBehavior == "create") CaptureMissingHeadingBehavior.CREATE else CaptureMissingHeadingBehavior.FAIL,
                headingPosition = if (placement.headingPosition == "bottom") CaptureHeadingPosition.BOTTOM else CaptureHeadingPosition.TOP,
            )
        }
    }

    /** Android keeps the folder and the file name apart; a note at the vault root goes to Inbox. */
    private fun withTemplate(preset: CapturePreset, kind: CaptureNoteTargetKind, template: String): CapturePreset {
        val slash = template.lastIndexOf('/')
        val folder = if (slash >= 0) template.substring(0, slash) else ""
        val file = (if (slash >= 0) template.substring(slash + 1) else template).let {
            if (it.endsWith(".md", ignoreCase = true)) it else "$it.md"
        }
        val logicalFolder = if (folder.isEmpty()) "Inbox" else CapturePresetPaths.folder(folder)
        val noteName = CapturePresetPaths.filename(file)
        if (logicalFolder == null || noteName == null) throw PortableRouteError.InvalidField("destination.noteTarget")
        return preset.copy(noteTargetKind = kind, logicalFolder = logicalFolder, noteNameTemplate = noteName)
    }
}
