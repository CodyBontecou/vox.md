package md.vox.android

import android.content.Context
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.launch
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.capturedomain.CapturePresetCollection
import md.vox.android.capturedomain.CaptureRepository

/** Where a keyboard dictation goes. Stored values match iOS `VoiceKeyboardState.Destination`. */
internal enum class KeyboardDestination(val storedValue: String) {
    TYPE_HERE("typeHere"),
    ROUTE("route"),
}

internal object KeyboardDestinationStore {
    const val KEY = "keyboard.voice.destination.v1"

    fun read(context: Context): KeyboardDestination {
        val stored = preferences(context).getString(KEY, null)
        return KeyboardDestination.entries.firstOrNull { it.storedValue == stored } ?: KeyboardDestination.TYPE_HERE
    }

    fun write(context: Context, destination: KeyboardDestination) {
        preferences(context).edit().putString(KEY, destination.storedValue).apply()
    }

    private fun preferences(context: Context) =
        context.getSharedPreferences(VoxInputMethodService.SETTINGS_FILE, Context.MODE_PRIVATE)
}

/**
 * Routes picked in the keyboard. An already open Capture screen follows them; otherwise it would
 * keep showing the Route it loaded while saving to the new one.
 */
internal object KeyboardRouteSelections {
    val changes = MutableSharedFlow<String>(extraBufferCapacity = 1, onBufferOverflow = BufferOverflow.DROP_OLDEST)
}

/** One Route in the keyboard's picker row. */
internal data class KeyboardRouteChoice(val id: String, val title: String, val isSelected: Boolean)

/**
 * Routes the keyboard offers: the enabled pinned ones, or every enabled Route when nothing is
 * pinned. The current Route stays listed so the picker always shows where a take would go.
 */
internal fun keyboardRoutes(collection: CapturePresetCollection): List<CapturePreset> {
    val enabled = collection.presets.filter(CapturePreset::isEnabled)
    val offered = enabled.filter(CapturePreset::isPinned).ifEmpty { enabled }
    val current = collection.activePreset
    return if (offered.any { it.id == current.id }) offered else listOf(current) + offered
}

/** What a take started now would be recorded with. */
internal sealed interface KeyboardRouteSnapshot {
    data class Ready(val preset: CapturePreset) : KeyboardRouteSnapshot
    data object NeedsFolder : KeyboardRouteSnapshot
    data object Unavailable : KeyboardRouteSnapshot
}

/**
 * Drives the panel's "Type here" / "Send to <Route>" switch and its Route picker. Shared by
 * [VoxInputMethodService] and the debug keyboard stories. Picking a Route selects it for the
 * whole app, as the iOS keyboard does.
 */
internal class KeyboardDestinationController(
    private val context: Context,
    private val scope: CoroutineScope,
    private val repository: CaptureRepository,
    private val panel: () -> VoxKeyboardPanel?,
) {
    var destination = KeyboardDestinationStore.read(context)
        private set
    private var collection: CapturePresetCollection? = null
    private var isPickingRoute = false
    private var refreshJob: Job? = null
    private var selectionJob: Job? = null

    /** Rereads the choice and the Routes, which the app may have changed since the last field. */
    fun refresh() {
        destination = KeyboardDestinationStore.read(context)
        isPickingRoute = false
        render()
        reload()
    }

    fun selectTypeHere() {
        choose(KeyboardDestination.TYPE_HERE)
        isPickingRoute = false
        render()
    }

    /** The first tap selects the Route; a tap while it is selected opens or closes the picker. */
    fun tapRoute() {
        if (destination == KeyboardDestination.ROUTE) isPickingRoute = !isPickingRoute
        else choose(KeyboardDestination.ROUTE)
        render()
        reload()
    }

    fun pickRoute(id: String) {
        isPickingRoute = false
        collection = collection?.let { if (it.presets.any { preset -> preset.id == id }) it.copy(activePresetID = id) else it }
        render()
        // Fails only when the Route was deleted or disabled meanwhile; the reread shows that.
        selectionJob = scope.launch {
            if (guarded { repository.selectCapturePreset(id) } != null) KeyboardRouteSelections.changes.emit(id)
        }
        reload()
    }

    /** The Route shown on the switch, reread so the take gets its settings as they are now. */
    suspend fun snapshot(): KeyboardRouteSnapshot {
        val shownID = collection?.activePreset?.id
        val current = guarded { repository.capturePresets() } ?: return KeyboardRouteSnapshot.Unavailable
        val preset = current.presets.firstOrNull { it.id == shownID && it.isEnabled } ?: current.activePreset
        if (!preset.isEnabled) return KeyboardRouteSnapshot.Unavailable
        if (preset.destination == null && guarded { repository.currentDestination() } == null) {
            return KeyboardRouteSnapshot.NeedsFolder
        }
        return KeyboardRouteSnapshot.Ready(preset)
    }

    private fun choose(next: KeyboardDestination) {
        if (destination == next) return
        destination = next
        KeyboardDestinationStore.write(context, next)
    }

    private fun reload() {
        refreshJob?.cancel()
        refreshJob = scope.launch {
            selectionJob?.join()
            collection = guarded { repository.capturePresets() } ?: return@launch
            render()
        }
    }

    private suspend fun <T> guarded(block: suspend () -> T): T? = try {
        block()
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Exception) {
        null
    }

    private fun render() {
        val current = collection?.activePreset
        val locale = context.resources.configuration.locales[0] ?: Locale.ENGLISH
        val name = current?.name ?: RuntimeLocalization.translate(context, locale, "Route")
        panel()?.showDestination(
            destination = destination,
            routeTitle = RuntimeLocalization.format(context, locale, "Send to %@", name),
            routes = if (isPickingRoute) {
                collection?.let(::keyboardRoutes).orEmpty().map { route ->
                    KeyboardRouteChoice(
                        id = route.id,
                        title = listOfNotNull(route.emoji, route.name).joinToString(" "),
                        isSelected = route.id == current?.id,
                    )
                }
            } else emptyList(),
        )
    }
}

/** "Delete last phrase", with the same boundaries as iOS `VoiceKeyboardState.deleteLastPhrase`. */
internal object KeyboardPhrase {
    private const val TERMINATORS = ".!?…"

    /** UTF-16 units to delete before the cursor; 0 means there is no phrase there. */
    fun deletionLength(before: String, lastInserted: String): Int =
        if (lastInserted.isNotEmpty() && before.endsWith(lastInserted)) lastInserted.length
        else trailingPhraseLength(before)

    fun trailingPhraseLength(text: String): Int {
        var index = text.length
        // Trailing whitespace and the phrase's own terminal punctuation belong to the phrase.
        while (index > 0 && text[index - 1].isWhitespace()) index -= 1
        while (index > 0 && text[index - 1] in TERMINATORS) index -= 1
        while (index > 0 && text[index - 1] !in TERMINATORS && text[index - 1] != '\n') index -= 1
        return text.length - index
    }
}
