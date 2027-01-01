package md.vox.android

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Typeface
import android.text.InputType
import android.util.AtomicFile
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.inputmethodservice.InputMethodService
import android.widget.Button
import android.widget.HorizontalScrollView
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.ColorRes
import androidx.annotation.DrawableRes
import androidx.core.content.ContextCompat
import androidx.core.content.res.ResourcesCompat
import java.util.Locale
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import md.vox.android.capturedomain.CaptureMetadataField
import md.vox.android.capturedomain.CapturePreset
import md.vox.android.platformservices.FreeNotesRegistry
import md.vox.android.platformservices.AudioCaptureClient
import md.vox.android.platformservices.LiveSpeechPhase
import md.vox.android.platformservices.LiveSpeechRegistry
import md.vox.android.platformservices.RecordingPhase
import md.vox.android.platformservices.RecordingStatus
import md.vox.android.platformservices.RecordingStatusRegistry
import md.vox.android.platformservices.VocabularyTranscriptionClient
import md.vox.android.platformservices.RecordingTranscriptionPhase
import md.vox.android.platformservices.SpeechModelInstallPhase
import md.vox.android.platformservices.SpeechModelManager

/** A local-first text keyboard with an on-device voice segment toolbar. */
class VoxInputMethodService : InputMethodService() {
    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var audioCapture: AudioCaptureClient
    private lateinit var transcription: VocabularyTranscriptionClient
    private var panel: VoxKeyboardPanel? = null
    private val voiceButton: View? get() = panel?.voiceView
    private var isListening = false
    private var shifted = false
    private var symbols = false
    private val root: View? get() = panel?.root
    private var editorGeneration = 0L
    private var activeVoiceGeneration: Long? = null
    private var activeSessionID: String? = null
    private var waitingForSession = false
    private var transcriptionRequested = false
    private var sensitiveInput = false
    private var pendingText: String? = null
    private lateinit var destinations: KeyboardDestinationController
    /** The Route this take was started with; null while a take types into the field. */
    private var activeRouteName: String? = null
    private var routeStartJob: Job? = null
    private var confirmationJob: Job? = null
    private var lastInsertedPhrase = ""

    override fun onCreate() {
        super.onCreate()
        audioCapture = AudioCaptureClient(this)
        transcription = VocabularyTranscriptionClient.get(this)
        destinations = KeyboardDestinationController(
            context = this,
            scope = serviceScope,
            repository = (application as VoxApplication).compositionRoot.captureRepository,
            panel = { panel },
        )
        serviceScope.launch { RecordingStatusRegistry.status.collectLatest(::handleRecordingStatus) }
        serviceScope.launch { LiveSpeechRegistry.state.collectLatest { state ->
            if (state.sessionID != activeSessionID || !isListening) return@collectLatest
            val preview = state.displayText.takeLast(48).takeIf(String::isNotBlank)
            when (state.phase) {
                LiveSpeechPhase.STARTING -> updateVoiceState("Starting on-device voice…", listening = true)
                LiveSpeechPhase.LISTENING, LiveSpeechPhase.PAUSED ->
                    updateVoiceState(preview ?: "Listening…", listening = true, localizeStatus = preview == null)
                LiveSpeechPhase.FAILED, LiveSpeechPhase.UNAVAILABLE -> Unit
                LiveSpeechPhase.COMPLETED -> Unit
            }
        } }
        serviceScope.launch { transcription.states.collectLatest { states ->
            val sessionID = activeSessionID ?: return@collectLatest
            when (val state = states[sessionID]) {
                null -> Unit
                else -> when (state.phase) {
                    RecordingTranscriptionPhase.QUEUED,
                    RecordingTranscriptionPhase.PROCESSING,
                    RecordingTranscriptionPhase.FINALIZING ->
                        updateVoiceState("Transcribing on device…", listening = true, mode = KeyboardVoiceMode.PROCESSING)
                    // KeyboardRouteDeliveryWorker finishes a take that goes to a Route.
                    RecordingTranscriptionPhase.COMPLETED -> if (activeRouteName == null) {
                        completeVoiceResult(sessionID, state.preferredTranscript.orEmpty())
                    }
                    RecordingTranscriptionPhase.FAILED ->
                        if (activeRouteName == null) retainFailedVoiceRecording()
                    RecordingTranscriptionPhase.DISCARDED -> if (activeRouteName == null) resetVoiceSession()
                }
            }
        } }
    }

    override fun onCreateInputView(): View {
        val panel = VoxKeyboardPanel(
            context = this,
            localize = ::localize,
            onKey = ::handleKey,
            onDeleteLongPress = { view ->
                currentInputConnection?.deleteSurroundingTextInCodePoints(1, 0)
                performKeyboardHaptic(view)
            },
            onModelStep = { step -> stepModel(step) },
            onTypeHere = {
                performKeyboardHaptic(root)
                destinations.selectTypeHere()
            },
            onRoute = {
                performKeyboardHaptic(root)
                destinations.tapRoute()
            },
            onPickRoute = { id ->
                performKeyboardHaptic(root)
                destinations.pickRoute(id)
            },
            onDeletePhrase = ::deleteLastPhrase,
            onVoice = {
                when {
                    isListening -> stopVoice()
                    pendingText != null && !sensitiveInput -> insertPendingText()
                    else -> startVoice()
                }
            },
        )
        panel.rebuildKeyRows(shifted, symbols)
        this.panel = panel
        return panel.root
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        editorGeneration += 1
        activeVoiceGeneration = null
        sensitiveInput = isSensitiveEditorInput(info?.inputType ?: InputType.TYPE_NULL)
        pendingText = PendingVoiceTextStore.read(this)
        shifted = shouldStartShifted(info)
        symbols = false
        lastInsertedPhrase = ""
        panel?.rebuildKeyRows(shifted, symbols)
        destinations.refresh()
        SpeechModelManager.get(this).refresh()
        updateIdleVoiceState()
    }

    private fun stepModel(step: Int) {
        if (isListening || waitingForSession) return
        if (stepKeyboardModel(this, step)) {
            performKeyboardHaptic(panel?.root)
            updateIdleVoiceState()
        }
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        editorGeneration += 1
        if (isListening) stopVoice()
        super.onFinishInputView(finishingInput)
    }

    override fun onDestroy() {
        if (isListening) audioCapture.stop()
        // The keyboard is closing, but a take meant for a Route still has to reach it.
        activeSessionID?.takeIf { activeRouteName != null }?.let { KeyboardRouteDeliveryWorker.enqueue(this, it) }
        if (activeRouteName == null) activeSessionID?.let { KeyboardRouteClaims.get(this).release(it) }
        serviceScope.cancel()
        super.onDestroy()
    }

    private fun handleKey(key: String) {
        performKeyboardHaptic(root)
        when (key) {
            SHIFT -> {
                shifted = !shifted
                panel?.rebuildKeyRows(shifted, symbols)
            }
            DELETE -> currentInputConnection?.deleteSurroundingTextInCodePoints(1, 0)
            SYMBOLS -> {
                symbols = !symbols
                shifted = false
                panel?.rebuildKeyRows(shifted, symbols)
            }
            NEXT_IME -> switchToNextInputMethod(false)
            SPACE -> currentInputConnection?.commitText(" ", 1)
            ENTER -> sendDownUpKeyEvents(KeyEvent.KEYCODE_ENTER)
            else -> {
                val text = if (shifted && !symbols) key.uppercase(Locale.getDefault()) else key
                currentInputConnection?.commitText(text, 1)
                if (shifted && !symbols) {
                    shifted = false
                    panel?.rebuildKeyRows(shifted, symbols)
                }
            }
        }
    }

    private fun startVoice() {
        // Keyboard dictation is part of the paid plans; the free notes are captured in the app.
        // Installs with the older allowance keep it.
        if (!FreeNotesRegistry.allowsKeyboardAndWatch()) {
            val message = if (PlayBillingManager.get(this).state.value.hasAccessEnded) "New captures and edits need Vox.md."
                else "Open Vox.md to choose a plan and begin recording"
            updateVoiceState(message, listening = false, mode = KeyboardVoiceMode.ERROR)
            return
        }
        if (sensitiveInput) {
            updateVoiceState("Voice typing is unavailable in sensitive fields", listening = false, mode = KeyboardVoiceMode.ERROR)
            return
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            updateVoiceState("Open Vox.md to allow microphone access", listening = false, mode = KeyboardVoiceMode.ERROR)
            return
        }
        if (SpeechModelManager.get(this).selectedModelDirectory() == null) {
            updateVoiceState("Install and select a local model in Vox.md", listening = false, mode = KeyboardVoiceMode.ERROR)
            return
        }
        if (RecordingStatusRegistry.status.value.isActive) {
            updateVoiceState("Another Vox.md recording is active", listening = false, mode = KeyboardVoiceMode.ERROR)
            return
        }
        activeVoiceGeneration = editorGeneration
        activeSessionID = null
        waitingForSession = true
        transcriptionRequested = false
        isListening = true
        activeRouteName = null
        lastInsertedPhrase = ""
        confirmationJob?.cancel()
        updateVoiceState("Starting on-device voice…", listening = true)
        performKeyboardHaptic(voiceButton)
        when (destinations.destination) {
            KeyboardDestination.TYPE_HERE -> audioCapture.start(keyboardPreset())
            KeyboardDestination.ROUTE -> routeStartJob = serviceScope.launch { startRouteVoice() }
        }
    }

    /** Freezes the Route now, so changing the switch mid-recording doesn't redirect this take. */
    private suspend fun startRouteVoice() {
        when (val route = destinations.snapshot()) {
            is KeyboardRouteSnapshot.Ready -> {
                activeRouteName = route.preset.name
                audioCapture.start(route.preset)
            }
            KeyboardRouteSnapshot.NeedsFolder -> endVoiceSession("Choose a Markdown folder before sending.")
            KeyboardRouteSnapshot.Unavailable -> endVoiceSession("Shared Capture storage is unavailable.")
        }
    }

    private fun stopVoice() {
        if (!isListening) return
        if (routeStartJob?.isActive == true) {
            // Stopped before the recorder was asked to start: there is nothing to save.
            routeStartJob?.cancel()
            return resetVoiceSession()
        }
        audioCapture.stop()
        updateVoiceState("Saving voice recording…", listening = true, mode = KeyboardVoiceMode.PROCESSING)
        panel?.setVoiceEnabled(false)
    }

    private fun updateVoiceState(
        status: String,
        listening: Boolean,
        localizeStatus: Boolean = true,
        mode: KeyboardVoiceMode = if (listening) KeyboardVoiceMode.LISTENING else KeyboardVoiceMode.IDLE,
    ) {
        panel?.showVoiceState(if (localizeStatus) localize(status) else status, listening, mode)
    }

    private fun handleRecordingStatus(status: RecordingStatus) {
        if (waitingForSession && status.phase == RecordingPhase.RECORDING && status.sessionID != null) {
            activeSessionID = status.sessionID
            waitingForSession = false
            // Before the take can finish, so an open Capture screen never uses it as its own.
            status.sessionID?.let {
                val claims = KeyboardRouteClaims.get(this)
                if (activeRouteName != null) claims.claim(it) else claims.claimTypeHere(it)
            }
        }
        val sessionID = activeSessionID ?: return
        if (status.sessionID != sessionID) return
        when (status.phase) {
            RecordingPhase.RECORDING -> updateVoiceState("Recording…", listening = true)
            RecordingPhase.PAUSED -> updateVoiceState("Voice recording paused", listening = true)
            RecordingPhase.COMPLETED -> if (!transcriptionRequested) {
                transcriptionRequested = true
                updateVoiceState("Transcribing on device…", listening = true, mode = KeyboardVoiceMode.PROCESSING)
                val routeName = activeRouteName
                if (routeName == null) transcription.process(sessionID, forceTranscription = true)
                else deliverToRoute(sessionID, routeName)
            }
            RecordingPhase.FAILED, RecordingPhase.INTERRUPTED -> {
                KeyboardRouteClaims.get(this).release(sessionID)
                retainFailedVoiceRecording()
            }
            RecordingPhase.DISCARDED -> {
                KeyboardRouteClaims.get(this).release(sessionID)
                resetVoiceSession()
            }
            RecordingPhase.IDLE -> Unit
        }
    }

    private fun completeVoiceResult(sessionID: String, text: String) {
        if (text.isBlank()) return retainFailedVoiceRecording()
        val generation = activeVoiceGeneration
        val inserted = KeyboardVoiceCommitPolicy.finishTypeHereTake(KeyboardRouteClaims.get(this), sessionID) {
            KeyboardVoiceCommitPolicy.commitOrPreserve(
                context = this,
                audioCapture = audioCapture,
                transcription = transcription,
                sessionID = sessionID,
                text = text,
            ) {
                generation == editorGeneration && currentInputConnection?.commitText(it, 1) == true
            }
        }
        pendingText = if (inserted) null else text
        if (inserted) lastInsertedPhrase = text
        // Text that could not be typed stays claimed: it is kept for the keyboard, and Capture
        // adding the same transcript from the recording would write the words twice.
        resetVoiceSession(keepClaim = !inserted)
    }

    private fun deliverToRoute(sessionID: String, routeName: String) {
        KeyboardRouteDeliveryWorker.enqueue(this, sessionID)
        serviceScope.launch {
            val outcome = KeyboardRouteDeliveryWorker.awaitOutcome(this@VoxInputMethodService, sessionID)
            if (activeSessionID != sessionID) return@launch
            if (outcome != KeyboardRouteOutcome.DELIVERED) {
                // Capture must not offer a take that is already queued for its Route.
                if (outcome.wasQueued) audioCapture.dismissResult()
                return@launch endVoiceSession(keyboardRouteProblem(outcome))
            }
            resetVoiceSession()
            confirmationJob = serviceScope.launch {
                val locale = resources.configuration.locales[0] ?: Locale.ENGLISH
                updateVoiceState(
                    RuntimeLocalization.format(this@VoxInputMethodService, locale, "Sent to %@", routeName),
                    listening = false,
                    localizeStatus = false,
                )
                delay(CONFIRMATION_MILLIS)
                if (!isListening) updateIdleVoiceState()
            }
        }
    }

    private fun retainFailedVoiceRecording() = endVoiceSession("Voice recording saved in Vox.md")

    /** Ends the take with a problem on the status line; the voice control works again. */
    private fun endVoiceSession(problem: String) {
        clearVoiceSession()
        if (!sensitiveInput) panel?.setVoiceEnabled(true)
        updateVoiceState(problem, listening = false, mode = KeyboardVoiceMode.ERROR)
    }

    private fun clearVoiceSession(keepClaim: Boolean = false) {
        // A "Type here" take is the keyboard's only until its text is committed or it is retained.
        if (!keepClaim && activeRouteName == null) {
            activeSessionID?.let { KeyboardRouteClaims.get(this).release(it) }
        }
        isListening = false
        waitingForSession = false
        transcriptionRequested = false
        activeVoiceGeneration = null
        activeSessionID = null
        activeRouteName = null
    }

    private fun resetVoiceSession(keepClaim: Boolean = false) {
        clearVoiceSession(keepClaim)
        audioCapture.dismissResult()
        updateIdleVoiceState()
    }

    private fun insertPendingText() {
        val text = pendingText ?: return
        if (sensitiveInput) return
        if (currentInputConnection?.commitText(text, 1) == true) {
            PendingVoiceTextStore.clear(this)
            pendingText = null
            lastInsertedPhrase = text
            updateIdleVoiceState()
        }
    }

    /** Removes the last dictated phrase while it is still before the cursor, else back to the previous sentence. */
    private fun deleteLastPhrase() {
        performKeyboardHaptic(root)
        val connection = currentInputConnection ?: return
        val before = connection.getTextBeforeCursor(maxOf(PHRASE_CONTEXT, lastInsertedPhrase.length), 0)?.toString().orEmpty()
        val length = KeyboardPhrase.deletionLength(before, lastInsertedPhrase)
        lastInsertedPhrase = ""
        if (length > 0) connection.deleteSurroundingText(length, 0)
        else connection.deleteSurroundingTextInCodePoints(1, 0)
    }

    private fun updateIdleVoiceState() {
        when {
            sensitiveInput -> panel?.showSensitiveField()
            pendingText != null -> panel?.showRecoveredText()
            else -> {
                panel?.setVoiceEnabled(true)
                val (status, localizeStatus) = showKeyboardModelState(this, panel)
                updateVoiceState(status, listening = false, localizeStatus = localizeStatus)
            }
        }
    }

    private fun shouldStartShifted(info: EditorInfo?): Boolean {
        val inputType = info?.inputType ?: return false
        return inputType and android.text.InputType.TYPE_TEXT_FLAG_CAP_SENTENCES != 0
    }

    private fun localize(source: String): String {
        val locale = resources.configuration.locales[0] ?: Locale.ENGLISH
        return RuntimeLocalization.translate(this, locale, source)
    }

    private fun performKeyboardHaptic(view: View?) {
        val enabled = getSharedPreferences(SETTINGS_FILE, MODE_PRIVATE).getBoolean(HAPTICS_KEY, true)
        if (enabled) view?.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
    }

    private fun keyboardPreset() = CapturePreset(
        id = KEYBOARD_PRESET_ID,
        name = "Keyboard Voice",
        symbol = "keyboard",
        revision = 1,
        logicalFolder = "Inbox",
        noteNameTemplate = "keyboard-{id}",
        metadataFields = listOf(CaptureMetadataField("source", "keyboard")),
    )

    internal companion object {
        const val SETTINGS_FILE = "vox-settings"
        const val HAPTICS_KEY = "keyboard-haptics"
        const val KEYBOARD_PRESET_ID = "6b65ab02-e77a-4a0c-bef7-b48813e95fbb"
        private const val CONFIRMATION_MILLIS = 2_500L
        private const val PHRASE_CONTEXT = 4_096
        const val KEYBOARD_ROOT_TAG = "vox-keyboard"
        const val SHIFT = "{shift}"
        const val DELETE = "{delete}"
        const val SYMBOLS = "{symbols}"
        const val NEXT_IME = "{next-ime}"
        const val SPACE = "{space}"
        const val ENTER = "{enter}"

        val LETTER_ROWS = listOf(
            listOf("q", "w", "e", "r", "t", "y", "u", "i", "o", "p"),
            listOf("a", "s", "d", "f", "g", "h", "j", "k", "l"),
            listOf(SHIFT, "z", "x", "c", "v", "b", "n", "m", DELETE),
            listOf(SYMBOLS, NEXT_IME, ",", SPACE, ".", ENTER),
        )
        val SYMBOL_ROWS = listOf(
            listOf("1", "2", "3", "4", "5", "6", "7", "8", "9", "0"),
            listOf("@", "#", "$", "%", "&", "-", "+", "(", ")"),
            listOf("*", "\"", "'", ":", ";", "!", "?", "/", DELETE),
            listOf(SYMBOLS, NEXT_IME, ",", SPACE, ".", ENTER),
        )
    }
}

/** Steps the selected model, persisting through the setting the Models screen uses. True when it changed. */
internal fun stepKeyboardModel(context: Context, step: Int): Boolean {
    val manager = SpeechModelManager.get(context)
    val ready = manager.state.value.models.filter { it.phase == SpeechModelInstallPhase.READY }.map { it.descriptor.id }
    val next = KeyboardModelCycle.next(ready, manager.selectedModelID(), step) ?: return false
    return manager.select(next)
}

/** Updates the chevrons for the installed models; returns the idle status text and whether to localize it. */
internal fun showKeyboardModelState(context: Context, panel: VoxKeyboardPanel?): Pair<String, Boolean> {
    val manager = SpeechModelManager.get(context)
    val ready = manager.state.value.models.filter { it.phase == SpeechModelInstallPhase.READY }
    panel?.setModelNavigation(ready.size > 1)
    val name = ready.firstOrNull { it.descriptor.id == manager.selectedModelID() }?.descriptor?.displayName
    return if (name != null) name to false else "On-device voice" to true
}

internal object KeyboardModelCycle {
    /** Circular previous/next over [ids]; null when nothing to switch to. */
    fun next(ids: List<String>, current: String?, step: Int): String? {
        if (ids.isEmpty()) return null
        val index = ids.indexOf(current)
        if (index < 0) return if (step >= 0) ids.first() else ids.last()
        return ids[Math.floorMod(index + step, ids.size)]
    }
}

/** Visual state of the keyboard voice control. Presentation only; behaviour lives in [VoxInputMethodService]. */
internal enum class KeyboardVoiceMode { IDLE, LISTENING, PROCESSING, ERROR, UNAVAILABLE, RECOVERED }

/**
 * The Material 3 keyboard view: a `surfaceContainer` ground, a toolbar with mono status
 * text and the voice control (primary when idle, a recording-red squircle while
 * listening), and raised `surfaceContainerLowest` keys with `secondaryContainer`
 * modifiers in Geist. It holds no editor or capture state: [VoxInputMethodService]
 * owns all behaviour and drives this view, which also lets debug stories host it directly.
 */
internal class VoxKeyboardPanel(
    private val context: Context,
    private val localize: (String) -> String,
    private val onKey: (String) -> Unit,
    private val onDeleteLongPress: (View) -> Unit,
    onVoice: () -> Unit,
    private val onModelStep: (Int) -> Unit = {},
    onTypeHere: () -> Unit = {},
    onRoute: () -> Unit = {},
    private val onPickRoute: (String) -> Unit = {},
    onDeletePhrase: () -> Unit = {},
) {
    private val density = context.resources.displayMetrics.density
    private val sans: Typeface? = font(R.font.geist_regular)
    private val sansMedium: Typeface? = font(R.font.geist_medium)
    private val mono: Typeface? = font(R.font.geist_mono_regular)
    private var symbols = false

    val root: LinearLayout = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        setBackgroundColor(color(R.color.signal_bg))
        setPadding(dp(6), dp(6), dp(6), dp(8))
        tag = VoxInputMethodService.KEYBOARD_ROOT_TAG
    }

    private val statusView: TextView = TextView(context).apply {
        text = localize("On-device voice")
        setTextColor(color(R.color.signal_muted))
        typeface = mono
        textSize = 12.5f
        maxLines = 1
        ellipsize = android.text.TextUtils.TruncateAt.END
        gravity = Gravity.CENTER_VERTICAL
        compoundDrawablePadding = dp(7)
        contentDescription = localize("Voice status")
    }

    /** The voice capsule. Exposed for haptics; click handling is wired to `onVoice`. */
    val voiceView: ImageButton = ImageButton(context).apply {
        contentDescription = localize("Start voice typing")
        scaleType = android.widget.ImageView.ScaleType.CENTER
        setPadding(0, 0, 0, 0)
        stateListAnimator = null
        setOnClickListener { onVoice() }
    }

    private fun chevron(glyph: String, description: String, step: Int) = Button(context).apply {
        text = glyph
        contentDescription = localize(description)
        setTextColor(color(R.color.signal_muted))
        background = null
        minWidth = 0
        minimumWidth = 0
        setPadding(dp(8), 0, dp(8), 0)
        stateListAnimator = null
        isEnabled = false
        alpha = 0.4f
        setOnClickListener { onModelStep(step) }
    }
    private val previousModelView = chevron("‹", "Previous model", -1)
    private val nextModelView = chevron("›", "Next model", 1)
    private var modelNavigationAvailable = false
    private var voiceBusy = false

    /** Chevrons need at least two installed models and are disabled while recording. */
    fun setModelNavigation(available: Boolean) {
        modelNavigationAvailable = available
        refreshChevrons()
    }

    private fun refreshChevrons() {
        val enabled = modelNavigationAvailable && !voiceBusy
        for (view in listOf(previousModelView, nextModelView)) {
            view.isEnabled = enabled
            view.alpha = if (enabled) 1f else 0.4f
            view.visibility = if (modelNavigationAvailable) View.VISIBLE else View.GONE
        }
    }

    private fun destinationSegment(onTap: () -> Unit) = plainButton().apply { setOnClickListener { onTap() } }
    private val typeHereView = destinationSegment(onTypeHere).apply {
        text = localize("Type here")
    }
    private val routeView = destinationSegment(onRoute).apply {
        // Replaced by "Send to <Route>" once the Routes are read.
        text = localize("Route")
    }
    private val routePicker = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL }
    private val routePickerRow = HorizontalScrollView(context).apply {
        isHorizontalScrollBarEnabled = false
        contentDescription = localize("Route")
        visibility = View.GONE
        addView(routePicker)
    }
    private val keyRows = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }

    /** The "Type here" / "Send to <Route>" switch; [routes] is non-empty while the picker is open. */
    fun showDestination(destination: KeyboardDestination, routeTitle: String, routes: List<KeyboardRouteChoice>) {
        val sendsToRoute = destination == KeyboardDestination.ROUTE
        styleSelection(typeHereView, !sendsToRoute, idleBackground = null)
        styleSelection(routeView, sendsToRoute, idleBackground = null)
        routeView.text = when {
            !sendsToRoute -> routeTitle
            routes.isEmpty() -> "$routeTitle ▾"
            else -> "$routeTitle ▴"
        }
        routeView.contentDescription = routeTitle
        routePicker.removeAllViews()
        routes.forEach { route ->
            val chip = plainButton().apply {
                text = route.title
                maxWidth = dp(220)
                setPadding(dp(14), 0, dp(14), 0)
                setOnClickListener { onPickRoute(route.id) }
            }
            styleSelection(chip, route.isSelected, idleBackground = R.drawable.keyboard_key_background)
            routePicker.addView(
                chip,
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(40)).apply { marginEnd = dp(6) },
            )
        }
        routePickerRow.visibility = if (routes.isEmpty()) View.GONE else View.VISIBLE
    }

    private fun styleSelection(view: Button, selected: Boolean, @DrawableRes idleBackground: Int?) {
        view.isSelected = selected
        view.typeface = if (selected) sansMedium else sans
        view.setTextColor(color(if (selected) R.color.signal_on_ink else R.color.signal_muted))
        view.background = (if (selected) R.drawable.keyboard_destination_selected else idleBackground)?.let(::drawable)
        // Setting a background can replace the padding with the drawable's own.
        val inset = dp(if (idleBackground == null) 8 else 14)
        view.setPadding(inset, 0, inset, 0)
    }

    private fun plainButton() = Button(context).apply {
        textSize = 13f
        isAllCaps = false
        maxLines = 1
        ellipsize = android.text.TextUtils.TruncateAt.END
        stateListAnimator = null
        minWidth = 0
        minHeight = 0
        minimumWidth = 0
        minimumHeight = 0
    }

    init {
        val track = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            background = drawable(R.drawable.keyboard_destination_track)
            setPadding(dp(3), dp(3), dp(3), dp(3))
        }
        for (segment in listOf(typeHereView, routeView)) {
            track.addView(segment, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f))
        }
        val deletePhrase = ImageButton(context).apply {
            contentDescription = localize("Delete last phrase")
            scaleType = android.widget.ImageView.ScaleType.CENTER
            background = drawable(R.drawable.keyboard_key_modifier_background)
            setImageDrawable(drawable(R.drawable.keyboard_ic_delete_phrase)?.mutate()?.apply { setTint(color(R.color.signal_text)) })
            stateListAnimator = null
            setOnClickListener { onDeletePhrase() }
        }
        val destinationRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(3), dp(2), dp(3), dp(4))
        }
        destinationRow.addView(track, LinearLayout.LayoutParams(0, dp(44), 1f))
        destinationRow.addView(deletePhrase, LinearLayout.LayoutParams(dp(52), dp(44)).apply { marginStart = dp(8) })
        root.addView(destinationRow, matchWidth())
        root.addView(routePickerRow, matchWidth().apply { setMargins(dp(3), 0, dp(3), dp(4)) })
        showDestination(KeyboardDestination.TYPE_HERE, localize("Route"), emptyList())

        val toolbar = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(8), 0, dp(2), dp(6))
        }
        toolbar.addView(previousModelView, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.MATCH_PARENT))
        toolbar.addView(statusView, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f))
        toolbar.addView(nextModelView, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.MATCH_PARENT))
        refreshChevrons()
        toolbar.addView(voiceView, LinearLayout.LayoutParams(dp(88), dp(48)).apply { marginStart = dp(10) })
        root.addView(toolbar, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(56)))
        root.addView(keyRows, matchWidth())
        applyVoiceMode(KeyboardVoiceMode.IDLE)
    }

    private fun matchWidth() =
        LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)

    /** Status line plus the start/stop voice control. */
    fun showVoiceState(status: String, listening: Boolean, mode: KeyboardVoiceMode) {
        statusView.text = status
        voiceView.contentDescription = localize(if (listening) "Stop voice typing" else "Start voice typing")
        voiceBusy = mode == KeyboardVoiceMode.LISTENING || mode == KeyboardVoiceMode.PROCESSING
        refreshChevrons()
        applyVoiceMode(mode)
    }

    /** Password-style fields: voice is disabled and the status explains why. */
    fun showSensitiveField() {
        statusView.text = localize("Voice typing is unavailable in sensitive fields")
        setVoiceEnabled(false)
        voiceView.contentDescription = localize("Voice typing unavailable in sensitive field")
        applyVoiceMode(KeyboardVoiceMode.UNAVAILABLE)
    }

    /** Recovered text from an earlier session can be inserted with the voice control. */
    fun showRecoveredText() {
        statusView.text = localize("Recovered voice text")
        setVoiceEnabled(true)
        voiceView.contentDescription = localize("Insert recovered voice text")
        applyVoiceMode(KeyboardVoiceMode.RECOVERED)
    }

    fun setVoiceEnabled(enabled: Boolean) {
        voiceView.isEnabled = enabled
        voiceView.alpha = if (enabled) 1f else 0.55f
    }

    private fun applyVoiceMode(mode: KeyboardVoiceMode) {
        val (background, icon, iconColor) = when (mode) {
            KeyboardVoiceMode.IDLE, KeyboardVoiceMode.ERROR ->
                Triple(R.drawable.keyboard_voice_idle, R.drawable.keyboard_ic_mic, R.color.signal_on_ink)
            KeyboardVoiceMode.LISTENING ->
                Triple(R.drawable.keyboard_voice_recording, R.drawable.keyboard_ic_stop, R.color.signal_on_accent)
            KeyboardVoiceMode.PROCESSING ->
                Triple(R.drawable.keyboard_voice_muted, R.drawable.keyboard_ic_stop, R.color.signal_text)
            KeyboardVoiceMode.UNAVAILABLE ->
                Triple(R.drawable.keyboard_voice_muted, R.drawable.keyboard_ic_mic, R.color.signal_faint)
            KeyboardVoiceMode.RECOVERED ->
                Triple(R.drawable.keyboard_voice_recovered, R.drawable.keyboard_ic_plus, R.color.signal_on_accent)
        }
        voiceView.background = drawable(background)
        voiceView.setImageDrawable(drawable(icon)?.mutate()?.apply { setTint(color(iconColor)) })
        statusView.setTextColor(color(when (mode) {
            KeyboardVoiceMode.LISTENING -> R.color.signal_recording
            KeyboardVoiceMode.PROCESSING -> R.color.signal_text
            KeyboardVoiceMode.ERROR -> R.color.signal_error
            KeyboardVoiceMode.RECOVERED -> R.color.signal_tint
            KeyboardVoiceMode.IDLE, KeyboardVoiceMode.UNAVAILABLE -> R.color.signal_muted
        }))
        val dot = if (mode == KeyboardVoiceMode.LISTENING) drawable(R.drawable.keyboard_status_dot) else null
        statusView.setCompoundDrawablesRelativeWithIntrinsicBounds(dot, null, null, null)
    }

    fun rebuildKeyRows(shifted: Boolean, symbols: Boolean) {
        this.symbols = symbols
        keyRows.removeAllViews()
        val rows = if (symbols) VoxInputMethodService.SYMBOL_ROWS else VoxInputMethodService.LETTER_ROWS
        rows.forEach { row ->
            val rowView = LinearLayout(context).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER
            }
            row.forEach { key ->
                val label = when (key) {
                    VoxInputMethodService.SHIFT -> if (shifted) "⇧" else "↑"
                    VoxInputMethodService.DELETE -> "⌫"
                    VoxInputMethodService.SYMBOLS -> if (symbols) "ABC" else "123"
                    VoxInputMethodService.NEXT_IME -> "◎"
                    VoxInputMethodService.SPACE -> "space"
                    VoxInputMethodService.ENTER -> "↵"
                    else -> if (shifted && !symbols) key.uppercase(Locale.getDefault()) else key
                }
                val weight = when (key) {
                    VoxInputMethodService.SPACE -> 4.5f
                    VoxInputMethodService.SHIFT, VoxInputMethodService.DELETE, VoxInputMethodService.SYMBOLS,
                    VoxInputMethodService.NEXT_IME, VoxInputMethodService.ENTER -> 1.45f
                    else -> 1f
                }
                val modifier = weight > 1f && key != VoxInputMethodService.SPACE
                val button = keyButton(label, wide = weight > 1f, modifier = modifier).apply {
                    contentDescription = keyDescription(key, label)
                    setOnClickListener { onKey(key) }
                    if (key == VoxInputMethodService.SPACE) setTextColor(color(R.color.signal_muted))
                    if (key == VoxInputMethodService.DELETE) {
                        setOnLongClickListener {
                            onDeleteLongPress(it)
                            true
                        }
                    }
                }
                rowView.addView(
                    button,
                    LinearLayout.LayoutParams(0, dp(46), weight).apply {
                        setMargins(dp(3), dp(3), dp(3), dp(3))
                    },
                )
            }
            keyRows.addView(rowView, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(52)))
        }
    }

    private fun keyButton(label: String, wide: Boolean, modifier: Boolean): Button = Button(context).apply {
        text = label
        textSize = if (wide) 14f else 20f
        isAllCaps = false
        typeface = if (modifier) sansMedium else sans
        setTextColor(color(R.color.signal_text))
        background = drawable(if (modifier) R.drawable.keyboard_key_modifier_background else R.drawable.keyboard_key_background)
        stateListAnimator = null
        elevation = 0f
        minWidth = 0
        minHeight = 0
        minimumWidth = 0
        minimumHeight = 0
        setPadding(0, 0, 0, 0)
    }

    private fun keyDescription(key: String, label: String): String = when (key) {
        VoxInputMethodService.SHIFT -> "Shift"
        VoxInputMethodService.DELETE -> "Delete"
        VoxInputMethodService.SYMBOLS -> if (symbols) "Letters" else "Numbers and symbols"
        VoxInputMethodService.NEXT_IME -> "Next keyboard"
        VoxInputMethodService.SPACE -> "Space"
        VoxInputMethodService.ENTER -> "Enter"
        else -> label
    }

    private fun color(@ColorRes id: Int): Int = ContextCompat.getColor(context, id)
    private fun drawable(@DrawableRes id: Int) = ContextCompat.getDrawable(context, id)
    private fun font(id: Int): Typeface? = runCatching { ResourcesCompat.getFont(context, id) }.getOrNull()
        ?: Typeface.create("sans", Typeface.NORMAL)
    private fun dp(value: Int): Int = (value * density).toInt()
}

internal fun isSensitiveEditorInput(inputType: Int): Boolean {
    val variation = inputType and InputType.TYPE_MASK_VARIATION
    return when (inputType and InputType.TYPE_MASK_CLASS) {
        InputType.TYPE_CLASS_TEXT -> variation in setOf(
            InputType.TYPE_TEXT_VARIATION_PASSWORD,
            InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD,
            InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD,
        )
        InputType.TYPE_CLASS_NUMBER -> variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD
        else -> false
    }
}

internal object KeyboardVoiceCommitPolicy {
    /**
     * Runs [commitOrPreserve] for a "Type here" take and lets Capture have the recording only once
     * its words are in the field. Text that could not be typed is kept by the keyboard, so the take
     * stays claimed: Capture would add the same words from the recording a second time.
     */
    fun finishTypeHereTake(claims: KeyboardRouteClaims, sessionID: String, commitOrPreserve: () -> Boolean): Boolean {
        val inserted = commitOrPreserve()
        if (inserted) claims.release(sessionID)
        return inserted
    }

    fun commitOrPreserve(
        context: Context,
        audioCapture: AudioCaptureClient,
        transcription: VocabularyTranscriptionClient,
        sessionID: String,
        text: String,
        commit: (String) -> Boolean,
    ): Boolean {
        if (!commit(text)) {
            PendingVoiceTextStore.write(context, text)
            return false
        }
        PendingVoiceTextStore.clear(context)
        transcription.clear(sessionID)
        audioCapture.deleteRecording(sessionID)
        return true
    }
}

internal object PendingVoiceTextStore {
    private const val MAX_BYTES = 65_536

    fun write(context: Context, text: String) {
        val bytes = text.toByteArray(Charsets.UTF_8)
        if (bytes.isEmpty() || bytes.size > MAX_BYTES) return
        val file = AtomicFile(File(context.noBackupFilesDir, "keyboard/pending-voice.txt"))
        file.baseFile.parentFile?.mkdirs()
        val output = file.startWrite()
        try {
            output.write(bytes)
            output.flush()
            output.fd.sync()
            file.finishWrite(output)
        } catch (error: Exception) {
            file.failWrite(output)
        }
    }

    fun read(context: Context): String? = runCatching {
        val bytes = AtomicFile(File(context.noBackupFilesDir, "keyboard/pending-voice.txt")).readFully()
        require(bytes.size <= MAX_BYTES)
        bytes.toString(Charsets.UTF_8).takeIf(String::isNotBlank)
    }.getOrNull()

    fun clear(context: Context) {
        AtomicFile(File(context.noBackupFilesDir, "keyboard/pending-voice.txt")).delete()
    }
}
