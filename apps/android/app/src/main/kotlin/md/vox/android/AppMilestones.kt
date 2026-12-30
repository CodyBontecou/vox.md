package md.vox.android

import android.Manifest
import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Bundle
import android.util.Log
import androidx.core.content.ContextCompat
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

// Anonymous setup counts (docs/analytics/app-milestones.md), Android.
//
// The phone app records at most one count per milestone name/label pair per install and sends
// them, without any identifier, to vox.isolated.tech. Only the phone app's UI process records:
// the keyboard (VoxInputMethodService), widgets, the Quick Settings tile, the share sheet entry
// and the Wear OS app never call this. Debuggable builds (local, e2e, qualification) log the batch
// under logcat tag `AppMilestones` instead of posting it; instrumented-test processes record
// nothing.
//
// Never pass user content to `record`: no audio, transcripts, typed text, vault/folder/file
// names, Route names or model names. Labels are the fixed enums below.

// MARK: - Contract

/** A milestone name from the contract table. [wire] is the name on the wire. */
internal enum class AppMilestoneName(val wire: String) {
    ONBOARDING_STEP("onboarding_step"),
    SETUP_DONE("setup_done"),
    PAYWALL_VIEW("paywall_view"),
    PAYWALL_TAP("paywall_tap"),
    PURCHASE_DONE("purchase_done"),
    TRIAL_START("trial_start"),
    MICROPHONE_ACCESS("microphone_access"),
    FIRST_CAPTURE("first_capture"),
    ;

    /**
     * The labels the contract allows for this name on Android. The server drops anything else,
     * so the app never queues it. `paywall_view:onboarding` is the offer after the
     * first free note. Android has no first-run access gate (`onboarding_done`), no family plans and no Mac first-run sheet.
     */
    val allowedLabels: Set<String>
        get() = when (this) {
            ONBOARDING_STEP -> setOf("welcome", "setup")
            SETUP_DONE -> setOf("folder", "no_folder")
            PAYWALL_VIEW -> setOf("onboarding", "limit", "settings")
            PAYWALL_TAP -> AppMilestoneLabels.planLabels
            PURCHASE_DONE -> AppMilestoneLabels.planLabels + "restored"
            TRIAL_START, FIRST_CAPTURE -> setOf("")
            MICROPHONE_ACCESS -> setOf("granted", "denied")
        }
}

/** One milestone on the wire: exactly `name` and `label`. */
internal data class AppMilestoneEvent(val name: String, val label: String) {
    constructor(name: AppMilestoneName, label: String = "") : this(name.wire, label)

    /** The once-per-install key. */
    val key: String get() = "$name|$label"

    val isAllowed: Boolean
        get() = AppMilestoneName.entries.firstOrNull { it.wire == name }?.allowedLabels?.contains(label) == true
}

/** Label mappings shared by the call sites. */
internal object AppMilestoneLabels {
    /** The Android plans. Family plans exist only on Apple platforms (ADR-0008). */
    val planLabels: Set<String> = setOf("weekly", "yearly", "lifetime")

    fun plan(plan: VoxPlan): String = when (plan) {
        VoxPlan.WEEKLY -> "weekly"
        VoxPlan.YEARLY -> "yearly"
        VoxPlan.LIFETIME -> "lifetime"
    }

    /** The plan label for a Play product ID; null for an unknown product. */
    fun planForProduct(productID: String?): String? =
        VoxPlan.entries.firstOrNull { it.productID == productID }?.let(::plan)

    /** `granted` / `denied` for a RECORD_AUDIO request result. */
    fun microphone(granted: Boolean): String = if (granted) "granted" else "denied"

    /** The marketing version, or null when it has any suffix (`-qualification`, `-debug`, …). */
    fun sendableVersion(raw: String?): String? =
        raw?.takeIf { VERSION_PATTERN.matches(it) }

    private val VERSION_PATTERN = Regex("""^\d{1,3}\.\d{1,3}(\.\d{1,3})?$""")
}

/** The POST body. Only these four keys are ever sent. */
internal object AppMilestonePayload {
    fun json(consent: String, platform: String, version: String, events: List<AppMilestoneEvent>): String =
        buildJsonObject {
            put("consent", consent)
            put("platform", platform)
            put("version", version)
            put("events", buildJsonArray {
                events.forEach { event ->
                    add(buildJsonObject {
                        put("name", event.name)
                        put("label", event.label)
                    })
                }
            })
        }.toString()
}

// MARK: - Consent

/** The website's region rule from `GET https://vox.isolated.tech/_i/region`. */
internal enum class AppMilestoneRegionRule(val wire: String) {
    OPT_IN("opt-in"),
    OPT_OUT("opt-out"),
    ;

    companion object {
        fun fromWire(value: String?): AppMilestoneRegionRule? = entries.firstOrNull { it.wire == value }

        /** Parses `{ "rule": "opt-in" | "opt-out" }`; null for anything else. */
        fun parse(body: String): AppMilestoneRegionRule? = runCatching {
            fromWire(Json.parseToJsonElement(body).jsonObject["rule"]?.jsonPrimitive?.contentOrNull)
        }.getOrNull()
    }
}

/** The person's own choice. [UNDECIDED] follows the region rule. */
internal enum class AppMilestoneChoice { UNDECIDED, ALLOWED, DECLINED }

/** What the Welcome page shows about sharing. */
internal enum class AppMilestoneWelcomePresentation {
    /** Region unknown yet (lookup in flight or not asked) or the person already decided. */
    NONE,
    /** Opt-out region, on by default: one muted line. */
    NOTICE,
    /** Opt-in region, no decision yet: No thanks / Allow. */
    PROMPT,
}

internal object AppMilestoneConsent {
    /** The `consent` value to send, or null when sharing is off. An unknown region counts as opt-in. */
    fun basis(rule: AppMilestoneRegionRule?, choice: AppMilestoneChoice): String? = when (choice) {
        AppMilestoneChoice.ALLOWED -> "explicit"
        AppMilestoneChoice.DECLINED -> null
        AppMilestoneChoice.UNDECIDED -> if (rule == AppMilestoneRegionRule.OPT_OUT) "default" else null
    }

    fun welcome(
        rule: AppMilestoneRegionRule?,
        regionResolved: Boolean,
        choice: AppMilestoneChoice,
    ): AppMilestoneWelcomePresentation = when {
        !regionResolved || choice != AppMilestoneChoice.UNDECIDED -> AppMilestoneWelcomePresentation.NONE
        rule == AppMilestoneRegionRule.OPT_OUT -> AppMilestoneWelcomePresentation.NOTICE
        else -> AppMilestoneWelcomePresentation.PROMPT
    }
}

// MARK: - Persistence

/** Install-local state. */
internal data class AppMilestoneState(
    val regionRule: AppMilestoneRegionRule? = null,
    val choice: AppMilestoneChoice = AppMilestoneChoice.UNDECIDED,
    val recorded: Set<String> = emptySet(),
    val queue: List<AppMilestoneEvent> = emptyList(),
) {
    fun encode(): String = buildJsonObject {
        regionRule?.let { put("regionRule", it.wire) }
        put("choice", choice.name)
        put("recorded", JsonArray(recorded.sorted().map(::JsonPrimitive)))
        put("queue", JsonArray(queue.map { buildJsonObject { put("name", it.name); put("label", it.label) } }))
    }.toString()

    companion object {
        /** A missing or unreadable file starts a fresh state. */
        fun decode(text: String?): AppMilestoneState {
            if (text.isNullOrBlank()) return AppMilestoneState()
            return runCatching {
                val root = Json.parseToJsonElement(text).jsonObject
                AppMilestoneState(
                    regionRule = AppMilestoneRegionRule.fromWire(root["regionRule"]?.jsonPrimitive?.contentOrNull),
                    choice = AppMilestoneChoice.entries.firstOrNull { it.name == root["choice"]?.jsonPrimitive?.contentOrNull }
                        ?: AppMilestoneChoice.UNDECIDED,
                    recorded = root["recorded"]?.jsonArray?.mapNotNull { it.jsonPrimitive.contentOrNull }?.toSet().orEmpty(),
                    queue = root["queue"]?.jsonArray?.mapNotNull { element ->
                        val event = element as? JsonObject ?: return@mapNotNull null
                        val name = event["name"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
                        val label = event["label"]?.jsonPrimitive?.contentOrNull ?: return@mapNotNull null
                        AppMilestoneEvent(name, label)
                    }.orEmpty(),
                )
            }.getOrDefault(AppMilestoneState())
        }
    }
}

internal interface AppMilestoneStateStore {
    fun load(): AppMilestoneState
    fun save(state: AppMilestoneState)
}

/**
 * `no_backup/app-milestones/state.json` in the app's own storage: never in cloud backup or
 * device transfer (and Android backup is off for the app anyway), so a reinstall or a new phone
 * starts a new once-per-install set.
 */
internal class FileAppMilestoneStateStore(private val file: File) : AppMilestoneStateStore {
    override fun load(): AppMilestoneState =
        AppMilestoneState.decode(runCatching { file.takeIf(File::exists)?.readText() }.getOrNull())

    override fun save(state: AppMilestoneState) {
        runCatching {
            file.parentFile?.mkdirs()
            val temporary = File(file.parentFile, file.name + ".tmp")
            temporary.writeText(state.encode())
            if (!temporary.renameTo(file)) {
                file.writeText(state.encode())
                temporary.delete()
            }
        }
    }

    companion object {
        fun live(context: Context) =
            FileAppMilestoneStateStore(File(File(context.noBackupFilesDir, "app-milestones"), "state.json"))
    }
}

internal class InMemoryAppMilestoneStateStore(var state: AppMilestoneState = AppMilestoneState()) : AppMilestoneStateStore {
    override fun load(): AppMilestoneState = state
    override fun save(state: AppMilestoneState) {
        this.state = state
    }
}

// MARK: - Network

internal object AppMilestoneNetwork {
    const val EVENTS_URL = "https://vox.isolated.tech/_i/v1/app-events"
    const val REGION_URL = "https://vox.isolated.tech/_i/region"
    private const val TIMEOUT_MILLIS = 15_000

    /** Sends one batch; the HTTP status, or null when no response arrived. No cookies, no extra headers. */
    fun send(body: String): Int? = runCatching {
        val connection = URL(EVENTS_URL).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"
            connection.connectTimeout = TIMEOUT_MILLIS
            connection.readTimeout = TIMEOUT_MILLIS
            connection.useCaches = false
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            connection.responseCode
        } finally {
            connection.disconnect()
        }
    }.getOrNull()

    /** The region rule, or null when the lookup failed. */
    fun region(): AppMilestoneRegionRule? = runCatching {
        val connection = URL(REGION_URL).openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = TIMEOUT_MILLIS
            connection.readTimeout = TIMEOUT_MILLIS
            connection.useCaches = false
            if (connection.responseCode != 200) return@runCatching null
            AppMilestoneRegionRule.parse(connection.inputStream.bufferedReader().use { it.readText() })
        } finally {
            connection.disconnect()
        }
    }.getOrNull()
}

// MARK: - Recorder

/**
 * The consent and delivery state machine. Pure Kotlin (no Android types) so the JVM unit tests
 * drive it directly; [AppMilestones] wires the live instance.
 */
internal class AppMilestoneRecorder(
    val delivery: Delivery,
    version: String?,
    val platform: String = "android",
    private val store: AppMilestoneStateStore,
    private val sender: suspend (String) -> Int? = { null },
    private val regionLookup: (suspend () -> AppMilestoneRegionRule?)? = null,
    regionOverride: AppMilestoneRegionRule? = null,
    private val log: (String) -> Unit = {},
) {
    enum class Delivery {
        /** POST to vox.isolated.tech. */
        PRODUCTION,
        /** Log the batch (logcat tag AppMilestones) and clear it; never touches the network. */
        LOG_ONLY,
        /** Instrumented-test process: record and send nothing. */
        DISABLED,
    }

    data class UiState(
        val regionRule: AppMilestoneRegionRule? = null,
        val regionResolved: Boolean = false,
        val choice: AppMilestoneChoice = AppMilestoneChoice.UNDECIDED,
    ) {
        val consentBasis: String? get() = AppMilestoneConsent.basis(regionRule, choice)
        val isSharing: Boolean get() = consentBasis != null
    }

    private val version: String? = AppMilestoneLabels.sendableVersion(version)
    private val lock = Any()
    private val flushMutex = Mutex()
    private var state: AppMilestoneState = if (delivery == Delivery.DISABLED) AppMilestoneState() else store.load()

    /** Milestones reached while the region lookup is in flight; queued only if the answer is opt-out. */
    private val awaitingRegion = mutableListOf<AppMilestoneEvent>()
    private var started = false

    private val mutableUi = MutableStateFlow(
        when {
            regionOverride != null -> UiState(regionOverride, true, state.choice)
            state.regionRule != null -> UiState(state.regionRule, true, state.choice)
            else -> UiState(choice = state.choice)
        },
    )
    val ui: StateFlow<UiState> = mutableUi.asStateFlow()

    /** Last batch handed to the log in [Delivery.LOG_ONLY] (tests and QA). */
    @Volatile var lastLoggedPayload: String? = null
        private set

    val welcomePresentation: AppMilestoneWelcomePresentation
        get() {
            if (delivery == Delivery.DISABLED) return AppMilestoneWelcomePresentation.NONE
            val ui = mutableUi.value
            return AppMilestoneConsent.welcome(ui.regionRule, ui.regionResolved, ui.choice)
        }

    val consentBasis: String? get() = mutableUi.value.consentBasis
    val isSharing: Boolean get() = consentBasis != null
    val pendingEvents: List<AppMilestoneEvent> get() = synchronized(lock) { state.queue }
    val recordedKeys: Set<String> get() = synchronized(lock) { state.recorded }

    // Lifecycle

    /** Once per process: resolves the region, then sends what an earlier session left queued. */
    suspend fun start() {
        synchronized(lock) {
            if (delivery == Delivery.DISABLED || started) return
            started = true
        }
        resolveRegionIfNeeded()
        flush()
    }

    suspend fun resolveRegionIfNeeded() {
        val lookup = regionLookup ?: return // Debuggable builds: the region stays unknown without an override.
        if (mutableUi.value.regionResolved) return
        val rule = lookup()
        synchronized(lock) {
            if (mutableUi.value.regionResolved) return // An override arrived meanwhile.
            // A failed lookup is not stored (asked again next launch) and counts as opt-in.
            if (rule != null) {
                state = state.copy(regionRule = rule)
                persist()
            }
            mutableUi.value = mutableUi.value.copy(regionRule = rule, regionResolved = true)
            val held = awaitingRegion.toList()
            awaitingRegion.clear()
            if (mutableUi.value.isSharing) held.forEach(::enqueue)
        }
    }

    // Consent

    /** Welcome's Allow, or the Settings switch turned on. */
    fun allow() = setChoice(AppMilestoneChoice.ALLOWED)

    /** Welcome's No thanks, or the Settings switch turned off. Deletes the queue. */
    fun decline() = setChoice(AppMilestoneChoice.DECLINED)

    fun setSharing(on: Boolean) = if (on) allow() else decline()

    private fun setChoice(choice: AppMilestoneChoice) = synchronized(lock) {
        if (delivery == Delivery.DISABLED) return
        state = state.copy(
            choice = choice,
            queue = if (choice == AppMilestoneChoice.DECLINED) emptyList() else state.queue,
        )
        if (choice == AppMilestoneChoice.DECLINED) awaitingRegion.clear()
        mutableUi.value = mutableUi.value.copy(choice = choice)
        persist()
    }

    // Recording

    fun record(name: AppMilestoneName, label: String = "") {
        val event = AppMilestoneEvent(name, label)
        if (delivery == Delivery.DISABLED) return
        if (!event.isAllowed) {
            log("Unknown milestone ${event.key}")
            return
        }
        synchronized(lock) {
            val ui = mutableUi.value
            if (!ui.regionResolved && ui.choice == AppMilestoneChoice.UNDECIDED) {
                // Decide once the region is known (opt-out queues it, opt-in drops it).
                if (regionLookup != null && event !in awaitingRegion && event.key !in state.recorded) awaitingRegion += event
                return
            }
            if (!ui.isSharing) return
            enqueue(event)
        }
    }

    private fun enqueue(event: AppMilestoneEvent) {
        if (event.key in state.recorded || state.queue.size >= QUEUE_LIMIT) return
        state = state.copy(recorded = state.recorded + event.key, queue = state.queue + event)
        persist()
    }

    // Delivery

    /**
     * Sends the queue in batches of at most 20. 204 clears a batch, 400 drops it, anything else
     * keeps the rest for the next trigger. No retry loop.
     */
    suspend fun flush() {
        if (delivery == Delivery.DISABLED) return
        if (!flushMutex.tryLock()) return
        try {
            while (true) {
                val consent = consentBasis ?: return
                val batch = synchronized(lock) { state.queue.take(BATCH_LIMIT) }
                if (batch.isEmpty()) return
                val version = version
                if (version == null) {
                    // A suffixed version is never sent; drop the batch.
                    log("Milestones not sent: version is not MAJOR.MINOR[.PATCH]")
                    if (delivery == Delivery.LOG_ONLY) logBatch(AppMilestonePayload.json(consent, platform, "unsendable", batch))
                    remove(batch)
                    continue
                }
                val body = AppMilestonePayload.json(consent, platform, version, batch)
                if (delivery == Delivery.LOG_ONLY) {
                    logBatch(body)
                    remove(batch)
                    continue
                }
                when (sender(body)) {
                    204, 400 -> remove(batch)
                    else -> return
                }
            }
        } finally {
            flushMutex.unlock()
        }
    }

    private fun remove(batch: List<AppMilestoneEvent>) = synchronized(lock) {
        // The queue only grows at the end while a flush runs, and decline() may have emptied it.
        val sent = batch.size.coerceAtMost(state.queue.size)
        if (state.queue.take(sent) == batch.take(sent)) {
            state = state.copy(queue = state.queue.drop(sent))
            persist()
        }
    }

    private fun logBatch(body: String) {
        lastLoggedPayload = body
        log("App milestones (not sent, log-only): $body")
    }

    private fun persist() {
        if (delivery == Delivery.DISABLED) return
        store.save(state)
    }

    companion object {
        const val QUEUE_LIMIT = 50
        const val BATCH_LIMIT = 20
        const val LOG_TAG = "AppMilestones"
    }
}

/**
 * The phone app's live recorder. [record] and [flush] never block the caller. Started from
 * [VoxApplication.onCreate]; it flushes when the last activity stops.
 */
internal object AppMilestones {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    @Volatile private var instance: AppMilestoneRecorder? = null
    @Volatile private var installed = false

    fun recorder(context: Context): AppMilestoneRecorder = instance ?: synchronized(this) {
        instance ?: create(context.applicationContext).also { instance = it }
    }

    /** Null until [install] ran (keyboard/widget processes without the app UI never create one). */
    private val current: AppMilestoneRecorder? get() = instance

    fun install(application: Application) {
        if (installed) return
        installed = true
        val recorder = recorder(application)
        application.registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
            private var startedActivities = 0
            override fun onActivityStarted(activity: Activity) {
                startedActivities++
            }
            override fun onActivityResumed(activity: Activity) {
                noteMicrophoneGranted(activity)
            }
            override fun onActivityStopped(activity: Activity) {
                startedActivities = (startedActivities - 1).coerceAtLeast(0)
                // Going to the background sends what is queued.
                if (startedActivities == 0 && !activity.isChangingConfigurations) flush()
            }
            override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit
            override fun onActivityPaused(activity: Activity) = Unit
            override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit
            override fun onActivityDestroyed(activity: Activity) = Unit
        })
        scope.launch { recorder.start() }
    }

    fun record(name: AppMilestoneName, label: String = "") {
        current?.record(name, label)
    }

    /** Records a milestone and sends the queue (step changes). */
    fun recordAndFlush(name: AppMilestoneName, label: String = "") {
        record(name, label)
        flush()
    }

    fun flush() {
        val recorder = current ?: return
        scope.launch { recorder.flush() }
    }

    /** The microphone answer, once it is granted (a denial is only visible in the request result). */
    private fun noteMicrophoneGranted(context: Context) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            record(AppMilestoneName.MICROPHONE_ACCESS, AppMilestoneLabels.microphone(true))
        }
    }

    /**
     * Debuggable builds only: `<applicationId>://debug-analytics?region=opt-in|opt-out`
     * (or `--es analytics-region …`) forces the region rule and keeps the state in memory from
     * then on, so every forced run starts undecided and never touches the stored state.
     */
    fun applyDebugRegionOverride(context: Context, rule: AppMilestoneRegionRule) {
        if (!isDebuggable(context)) return
        val replacement = AppMilestoneRecorder(
            delivery = AppMilestoneRecorder.Delivery.LOG_ONLY,
            version = versionName(context),
            store = InMemoryAppMilestoneStateStore(),
            regionOverride = rule,
            log = ::logLine,
        )
        synchronized(this) { instance = replacement }
        overrideRevision.value++
    }

    /**
     * Debuggable builds: reads the region override from `md.vox.android://debug-analytics?region=…`
     * or the `analytics-region` string extra. Release builds ignore both.
     */
    fun applyDebugIntent(context: Context, intent: android.content.Intent?) {
        intent ?: return
        if (!isDebuggable(context)) return
        val link = intent.data?.takeIf {
            it.scheme.equals(context.packageName, ignoreCase = true) && it.host.equals("debug-analytics", ignoreCase = true)
        }
        val value = intent.getStringExtra("analytics-region") ?: link?.getQueryParameter("region") ?: return
        AppMilestoneRegionRule.fromWire(value)?.let { applyDebugRegionOverride(context, it) }
    }

    /** Bumped when [applyDebugRegionOverride] swaps the recorder, so the UI observes the new one. */
    val overrideRevision = MutableStateFlow(0)

    private fun create(context: Context): AppMilestoneRecorder {
        val version = versionName(context)
        if (isInstrumentedTestProcess()) {
            return AppMilestoneRecorder(AppMilestoneRecorder.Delivery.DISABLED, version, store = InMemoryAppMilestoneStateStore())
        }
        if (isDebuggable(context)) {
            // Debuggable builds (local, e2e, screenshots, qualification) never POST. They don't
            // look up the region either: without the debug override sharing stays undecided and
            // Welcome shows nothing, so other journeys and screenshots are unchanged. The
            // Settings switch still works and logs what would be sent.
            return AppMilestoneRecorder(
                delivery = AppMilestoneRecorder.Delivery.LOG_ONLY,
                version = version,
                store = FileAppMilestoneStateStore.live(context),
                log = ::logLine,
            )
        }
        return AppMilestoneRecorder(
            delivery = AppMilestoneRecorder.Delivery.PRODUCTION,
            version = version,
            store = FileAppMilestoneStateStore.live(context),
            sender = { AppMilestoneNetwork.send(it) },
            regionLookup = { AppMilestoneNetwork.region() },
            log = ::logLine,
        )
    }

    private fun logLine(message: String) {
        Log.i(AppMilestoneRecorder.LOG_TAG, message)
    }

    private fun versionName(context: Context): String? =
        runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName }.getOrNull()

    private fun isDebuggable(context: Context): Boolean =
        context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0

    private fun isInstrumentedTestProcess(): Boolean =
        runCatching { Class.forName("androidx.test.runner.AndroidJUnitRunner") }.isSuccess
}
