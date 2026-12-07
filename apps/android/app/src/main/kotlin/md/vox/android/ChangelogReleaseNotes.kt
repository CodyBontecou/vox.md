package md.vox.android

import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.core.os.ConfigurationCompat

/**
 * What's New (Android port of iOS `Voxboard/ReleaseNotes.swift`): shows the changelog once
 * after an update. Gradle packages Android's own `apps/android/CHANGELOG.android.md` (and the
 * media it references) as `assets/changelog/CHANGELOG.md`.
 */
internal object VoxReleaseNotes {
    private const val PREFERENCES = "vox-settings"

    /** Last version whose notes were shown. Android had no What's New before, so this is a new key. */
    const val LAST_SEEN_VERSION_KEY = "changelog.lastSeenVersion"

    /** The viewer's Media switch: 0 = never flipped (author defaults), 1 = on, 2 = off (iOS `changelog.mediaPreference`). */
    const val MEDIA_PREFERENCE_KEY = "changelog.mediaPreference"

    private const val ASSET_FOLDER = "changelog"

    /** Debug builds only: the QA media fixture (`src/debug/changelog-fixture`), packaged in debug assets. */
    private const val FIXTURE_ASSET_FOLDER = "changelog-fixture"

    private fun preferences(context: Context) = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)

    fun lastSeenVersion(context: Context): String? = preferences(context).getString(LAST_SEEN_VERSION_KEY, null)

    fun markSeen(context: Context, version: String) {
        preferences(context).edit().putString(LAST_SEEN_VERSION_KEY, version).apply()
    }

    fun mediaPreference(context: Context): Int = preferences(context).getInt(MEDIA_PREFERENCE_KEY, 0)

    fun setMediaPreference(context: Context, value: Int) {
        preferences(context).edit().putInt(MEDIA_PREFERENCE_KEY, value).apply()
    }

    /** The installed versionName without build suffixes (`3.0.4-qualification` → `3.0.4`). */
    fun installedVersion(context: Context): String =
        PlayReviews.appVersion(context).substringBefore('-').ifBlank { "0" }

    /** Debug QA only: the app version to pretend to be (set from [DebugOverrides]). */
    @Volatile var appVersionOverride: String? = null

    /** The version the changelog is shown for: the installed one, unless a debug override is set. */
    fun currentVersion(context: Context): String = appVersionOverride ?: installedVersion(context)

    /** Debug QA only: read the media fixture instead of the shipped changelog (process lifetime). */
    @Volatile var usesDebugFixture: Boolean = false

    private val assetFolder: String get() = if (usesDebugFixture) FIXTURE_ASSET_FOLDER else ASSET_FOLDER

    @Volatile private var cached: Pair<String, Changelog>? = null

    /** `CHANGELOG.<lang>.md` for the first preferred language that has one, else `CHANGELOG.md`. */
    fun load(context: Context): Changelog {
        val folder = assetFolder
        cached?.takeIf { it.first == folder }?.let { return it.second }
        val locales = ConfigurationCompat.getLocales(context.resources.configuration)
        val languages = (0 until locales.size()).mapNotNull { locales[it]?.toLanguageTag() }
        val loaded = ChangelogFiles.resourceNames(languages).firstNotNullOfOrNull { name ->
            runCatching {
                context.assets.open("$folder/$name.md").bufferedReader().use { it.readText() }
            }.getOrNull()?.let(ChangelogParser::parse)?.takeIf { it.releases.isNotEmpty() }
        } ?: Changelog(emptyList())
        cached = folder to loaded
        return loaded
    }

    /** Asset path of a media file, written relative to `CHANGELOG.md`. */
    fun mediaAssetPath(media: ChangelogMedia): String =
        "$assetFolder/" + media.path.trimStart('/').removePrefix("./")

    /**
     * Releases to show after an update: newer than the last seen version and no newer than the
     * running one (the same upper bound as the full history, [Changelog.releasesUpTo]).
     */
    fun releasesForLaunch(changelog: Changelog, currentVersion: String, lastSeenVersion: String?): List<ChangelogRelease> {
        if (lastSeenVersion == currentVersion) return emptyList()
        return changelog.releasesAfter(lastSeenVersion, currentVersion)
    }

    /** Settings and "Full changelog": every release up to the running version. */
    fun releasesForHistory(changelog: Changelog, currentVersion: String): List<ChangelogRelease> =
        changelog.releasesUpTo(currentVersion)

    /**
     * Debug builds only (the QA hooks of iOS `--changelog-*` / `--force-appearance`), read from
     * intent extras or a `<applicationId>://debug-changelog?…` link (debug manifest only):
     * - `changelog-app-version` / `version`: pretend to be this version (`current` clears it).
     * - `changelog-last-seen` / `lastSeen`: set the last seen version; `none` clears it (fresh
     *   install), `current` marks the installed version seen.
     * - `force-appearance` / `appearance`: `light`, `dark`, or `system`.
     * - `changelog-media` / `media`: `reset` forgets the viewer's Media switch (author defaults).
     * - `changelog-fixture` / `fixture`: `media` reads the debug-only media fixture, `none` the
     *   shipped changelog again (also the default after a process restart).
     */
    data class DebugOverrides(
        val appVersion: String?,
        val lastSeen: String?,
        val appearance: String?,
        val media: String? = null,
        val fixture: String? = null,
        /** `e2e`: first-run skipped, test vault and default composer settings (see DebugE2eSeed). */
        val seed: String? = null,
    ) {
        val isEmpty get() = appVersion == null && lastSeen == null && appearance == null && media == null && fixture == null && seed == null
    }

    fun debugOverrides(context: Context, intent: Intent?): DebugOverrides? {
        intent ?: return null
        if (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0) return null
        val link: Uri? = intent.data?.takeIf {
            it.scheme.equals(context.packageName, ignoreCase = true) && it.host.equals("debug-changelog", ignoreCase = true)
        }
        fun value(extra: String, query: String) =
            intent.getStringExtra(extra) ?: link?.getQueryParameter(query)
        return DebugOverrides(
            appVersion = value("changelog-app-version", "version"),
            lastSeen = value("changelog-last-seen", "lastSeen"),
            appearance = value("force-appearance", "appearance"),
            media = value("changelog-media", "media"),
            fixture = value("changelog-fixture", "fixture"),
            seed = value("seed", "seed"),
        ).takeUnless { it.isEmpty }
    }
}

/** Applies debug overrides: `lastSeen` is written to preferences; the app version lives for the process. */
internal fun VoxReleaseNotes.applyDebugOverrides(context: Context, overrides: VoxReleaseNotes.DebugOverrides) {
    overrides.appVersion?.let { appVersionOverride = it.takeUnless { value -> value == "current" } }
    overrides.fixture?.let { usesDebugFixture = it == "media" }
    if (overrides.media == "reset") setMediaPreference(context, 0)
    when (val lastSeen = overrides.lastSeen) {
        null -> Unit
        "none" -> context.getSharedPreferences("vox-settings", Context.MODE_PRIVATE).edit()
            .remove(VoxReleaseNotes.LAST_SEEN_VERSION_KEY).apply()
        "current" -> markSeen(context, currentVersion(context))
        else -> markSeen(context, lastSeen)
    }
}

/**
 * True while the launch What's New sheet is up: the capture composer holds its initial focus
 * (and keyboard) until the sheet is dismissed, like iOS `defersCaptureInputFocusForReleaseNotes`.
 */
internal val LocalDefersCaptureFocusForReleaseNotes = androidx.compose.runtime.compositionLocalOf { false }

/** The launch sheet's releases for this version, hoisted so the app can defer composer focus. */
internal class ChangelogLaunchState(val currentVersion: String, releases: List<ChangelogRelease>) {
    var releases by mutableStateOf(releases)
    val isShowing: Boolean get() = releases.isNotEmpty()
}

/** Reads the launch state; [refreshToken] re-reads it after debug overrides. */
@androidx.compose.runtime.Composable
internal fun rememberChangelogLaunchState(refreshToken: Int): ChangelogLaunchState {
    val context = androidx.compose.ui.platform.LocalContext.current
    return remember(refreshToken) {
        val currentVersion = VoxReleaseNotes.currentVersion(context)
        ChangelogLaunchState(
            currentVersion,
            VoxReleaseNotes.releasesForLaunch(
                VoxReleaseNotes.load(context),
                currentVersion,
                VoxReleaseNotes.lastSeenVersion(context),
            ),
        )
    }
}

/**
 * Shows the changelog once after an update (releases newer than the last seen version), then
 * marks the current version as seen.
 */
@androidx.compose.runtime.Composable
internal fun ChangelogLaunchSheet(state: ChangelogLaunchState, refreshToken: Int) {
    val context = androidx.compose.ui.platform.LocalContext.current
    if (!state.isShowing) return
    // A debug override starts a fresh sheet (its remembered Media and collapse state included).
    androidx.compose.runtime.key(refreshToken) {
        ChangelogSheet(
            appName = "Vox.md",
            launchReleases = state.releases,
            allReleases = VoxReleaseNotes.releasesForHistory(VoxReleaseNotes.load(context), state.currentVersion),
            startsWithAllVersions = false,
            // Record it right away: `onDismiss` waits for the hide animation, and a relaunch
            // or debug link in between would otherwise show the same version again.
            onContinue = { VoxReleaseNotes.markSeen(context, state.currentVersion) },
            onDismiss = {
                VoxReleaseNotes.markSeen(context, state.currentVersion)
                state.releases = emptyList()
            },
        )
    }
}

/** Settings > What's New: every shipped release. */
@androidx.compose.runtime.Composable
internal fun ChangelogHistorySheet(onDismiss: () -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val releases = remember {
        VoxReleaseNotes.releasesForHistory(VoxReleaseNotes.load(context), VoxReleaseNotes.currentVersion(context))
    }
    ChangelogSheet(
        appName = "Vox.md",
        launchReleases = emptyList(),
        allReleases = releases,
        startsWithAllVersions = true,
        onDismiss = onDismiss,
    )
}
