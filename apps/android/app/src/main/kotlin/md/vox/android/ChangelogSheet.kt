package md.vox.android

import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.SurfaceTexture
import android.graphics.drawable.AnimatedImageDrawable
import android.media.MediaPlayer
import android.provider.Settings
import android.view.Surface
import android.view.TextureView
import android.widget.ImageView
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import java.util.Locale
import kotlinx.coroutines.launch
import md.vox.android.ui.GeistFontFamily
import md.vox.android.ui.GeistMonoFontFamily
import md.vox.android.ui.Signal
import md.vox.android.ui.SignalColors

/**
 * Plain-text What's New sheet driven by `CHANGELOG.md` (Android port of iOS `ChangelogSheet`).
 * Launch mode lists the releases newer than the last seen version; "Full changelog" (or Settings)
 * lists every shipped release.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ChangelogSheet(
    appName: String,
    launchReleases: List<ChangelogRelease>,
    allReleases: List<ChangelogRelease>,
    startsWithAllVersions: Boolean,
    /** Continue, or the sheet dismissed any other way; runs once the sheet is gone. */
    onDismiss: () -> Unit,
    /** Continue tapped: runs right away, before the hide animation (iOS `onContinue`). */
    onContinue: () -> Unit = {},
) {
    val c = Signal.colors
    val context = LocalContext.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    var showsAllVersions by rememberSaveable { mutableStateOf(startsWithAllVersions) }
    val collapsedVersions = remember { mutableStateMapOf<String, Boolean>() }
    val mediaOverrides = remember { mutableStateMapOf<String, Boolean>() }
    var mediaPreference by remember { mutableIntStateOf(VoxReleaseNotes.mediaPreference(context)) }

    val isShowingAll = showsAllVersions || launchReleases.isEmpty()
    val releases = if (isShowingAll) allReleases else launchReleases
    val hasMedia = releases.any { it.hasMedia }
    val mediaSwitchOn = when (mediaPreference) {
        1 -> true
        2 -> false
        else -> releases.any { release ->
            release.sections.any { section -> section.entries.any { it.media?.collapsed == false } }
        }
    }
    fun isMediaOpen(media: ChangelogMedia, key: String): Boolean = mediaOverrides[key] ?: when (mediaPreference) {
        1 -> true
        2 -> false
        else -> !media.collapsed
    }
    val close: () -> Unit = {
        onContinue()
        scope.launch { sheetState.hide() }.invokeOnCompletion { onDismiss() }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = c.bg,
        shape = RoundedCornerShape(topStart = 14.dp, topEnd = 14.dp),
        modifier = Modifier.testTag("changelog.sheet"),
    ) {
        // Switching to All versions rebuilds the content: a structural change that accessibility
        // clients pick up even while an inline video is on screen (an in-place change was missed).
        SheetSystemBarIcons(dark = c.isDark)
        key(isShowingAll) {
        // The sheet is its own window: expose test tags as resource ids here too.
        Column(
            Modifier
                .fillMaxWidth()
                .fillMaxHeight()
                .semantics { testTagsAsResourceId = true },
        ) {
            ChangelogHeader(
                appName = appName,
                isShowingAll = isShowingAll,
                hasMedia = hasMedia,
                mediaOn = mediaSwitchOn,
                onMediaChange = { isOn ->
                    mediaPreference = if (isOn) 1 else 2
                    VoxReleaseNotes.setMediaPreference(context, mediaPreference)
                    mediaOverrides.clear()
                },
            )
            Box(Modifier.fillMaxWidth().height(1.dp).background(c.border))
            LazyColumn(
                modifier = Modifier.weight(1f).fillMaxWidth().testTag("changelog.list"),
                contentPadding = androidx.compose.foundation.layout.PaddingValues(start = 24.dp, end = 24.dp, top = 8.dp, bottom = 24.dp),
            ) {
                items(releases, key = { it.version }) { release ->
                    val isOpen = collapsedVersions[release.version] != true
                    ChangelogReleaseView(
                        release = release,
                        isOpen = isOpen,
                        toggle = { collapsedVersions[release.version] = isOpen },
                        isMediaOpen = ::isMediaOpen,
                        toggleMedia = { key, open -> mediaOverrides[key] = !open },
                    )
                }
            }
            Box(Modifier.fillMaxWidth().height(1.dp).background(c.border))
            ChangelogFooter(
                isShowingAll = isShowingAll,
                onContinue = close,
                onFullChangelog = { showsAllVersions = true },
            )
        }
        }
    }
}

private val Mono = GeistMonoFontFamily

private fun mono(size: Int, weight: FontWeight = FontWeight.Normal, tracking: Double = 0.0) =
    TextStyle(fontFamily = Mono, fontSize = size.sp, fontWeight = weight, letterSpacing = tracking.em)

/**
 * "On" Media switch track: indigo in light; #5560FF in dark keeps 3:1+ against the dark sheet
 * (4.2:1) and under the white thumb (4.7:1), where the lavender tint was 2.3:1 with the thumb.
 */
private fun SignalColors.changelogSwitchTrack() = if (isDark) Color(0xFF5560FF) else Color(0xFF2F3BE8)

@Composable
private fun ChangelogSection.Kind.localizedLabel(): String = when (this) {
    ChangelogSection.Kind.Added -> voxString("Added")
    ChangelogSection.Kind.Changed -> voxString("Changed")
    ChangelogSection.Kind.Fixed -> voxString("Fixed")
    ChangelogSection.Kind.Removed -> voxString("Removed")
    ChangelogSection.Kind.Security -> voxString("Security")
    ChangelogSection.Kind.Deprecated -> voxString("Deprecated")
    else -> label
}

@Composable
private fun ChangelogMedia.Type.showLabel(): String = when (this) {
    ChangelogMedia.Type.IMAGE -> voxString("Show image")
    ChangelogMedia.Type.GIF -> voxString("Show GIF")
    ChangelogMedia.Type.VIDEO -> voxString("Show video")
}

@Composable
private fun ChangelogMedia.Type.hideLabel(): String = when (this) {
    ChangelogMedia.Type.IMAGE -> voxString("Hide image")
    ChangelogMedia.Type.GIF -> voxString("Hide GIF")
    ChangelogMedia.Type.VIDEO -> voxString("Hide video")
}

@Composable
private fun ChangelogMedia.Type.localizedBadge(): String = when (this) {
    ChangelogMedia.Type.IMAGE -> voxString("IMAGE")
    ChangelogMedia.Type.GIF -> "GIF"
    ChangelogMedia.Type.VIDEO -> voxString("VIDEO")
}

/**
 * The sheet is its own window, whose status bar icons follow the system theme. Match them to
 * the app theme instead, so a forced light/dark appearance (debug QA) keeps readable icons.
 */
@Composable
private fun SheetSystemBarIcons(dark: Boolean) {
    val view = androidx.compose.ui.platform.LocalView.current
    androidx.compose.runtime.SideEffect {
        var parent: android.view.ViewParent? = view.parent
        var window: android.view.Window? = null
        while (parent != null && window == null) {
            window = (parent as? androidx.compose.ui.window.DialogWindowProvider)?.window
            parent = parent.parent
        }
        window?.let {
            androidx.core.view.WindowCompat.getInsetsController(it, view).apply {
                isAppearanceLightStatusBars = !dark
                isAppearanceLightNavigationBars = !dark
            }
        }
    }
}

/** Fixed orange: #B4500A light, #F0A35E dark (both keep 4.5:1 on the sheet ground). */
private fun SignalColors.changelogFixed() = if (isDark) Color(0xFFF0A35E) else Color(0xFFB4500A)

private fun SignalColors.sectionColor(kind: ChangelogSection.Kind) = when (kind) {
    ChangelogSection.Kind.Added -> tint
    ChangelogSection.Kind.Fixed -> changelogFixed()
    else -> muted
}

@Composable
private fun ChangelogHeader(
    appName: String,
    isShowingAll: Boolean,
    hasMedia: Boolean,
    mediaOn: Boolean,
    onMediaChange: (Boolean) -> Unit,
) {
    val c = Signal.colors
    Row(
        modifier = Modifier.fillMaxWidth().padding(start = 24.dp, end = 24.dp, top = 12.dp, bottom = 16.dp),
        verticalAlignment = Alignment.Bottom,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                if (isShowingAll) voxFormat("%@ changelog", appName) else voxFormat("%@ updated", appName),
                style = mono(13),
                color = c.muted,
            )
            Text(
                if (isShowingAll) voxString("All versions") else voxString("What's new"),
                style = mono(26, FontWeight.Bold, -0.01),
                color = c.text,
                modifier = Modifier.semantics { heading() }.testTag("changelog.title"),
            )
        }
        if (hasMedia) {
            val label = voxString("Show media")
            val state = if (mediaOn) voxString("On") else voxString("Off")
            Row(
                modifier = Modifier
                    .heightIn(min = 44.dp)
                    .toggleable(value = mediaOn, role = Role.Switch, onValueChange = onMediaChange)
                    .testTag("changelog.mediaSwitch")
                    .clearAndSetSemantics {
                        contentDescription = label
                        stateDescription = state
                        role = Role.Switch
                    },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(voxString("Media"), style = mono(13), color = c.muted)
                Switch(
                    checked = mediaOn,
                    onCheckedChange = null,
                    colors = SwitchDefaults.colors(
                        checkedThumbColor = Color.White,
                        checkedTrackColor = c.changelogSwitchTrack(),
                        checkedBorderColor = c.changelogSwitchTrack(),
                        uncheckedThumbColor = Color.White,
                        uncheckedTrackColor = c.borderHi,
                        uncheckedBorderColor = c.borderHi,
                    ),
                )
            }
        }
    }
}

@Composable
private fun ChangelogReleaseView(
    release: ChangelogRelease,
    isOpen: Boolean,
    toggle: () -> Unit,
    isMediaOpen: (ChangelogMedia, String) -> Boolean,
    toggleMedia: (String, Boolean) -> Unit,
) {
    val c = Signal.colors
    val locale = LocalConfiguration.current.locales[0]
    val date = release.displayDate(locale)
    val description = if (date != null) voxFormat("Version %1\$@, %2\$@", release.version, date) else voxFormat("Version %@", release.version)
    val state = if (isOpen) voxString("Expanded") else voxString("Collapsed")
    Column(
        modifier = Modifier.fillMaxWidth().padding(top = 16.dp, bottom = 12.dp).animateContentSize(),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 32.dp)
                .clickable(role = Role.Button, onClick = toggle)
                .testTag("changelog.version.${release.version}")
                .clearAndSetSemantics {
                    contentDescription = description
                    stateDescription = state
                    role = Role.Button
                },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(release.version, style = mono(17, FontWeight.Bold), color = c.text)
            if (date != null) Text(date, style = mono(13), color = c.muted)
            Spacer(Modifier.weight(1f))
            val marker = if (isOpen) "[-]" else "[+]"
            Text(marker, style = mono(13), color = c.muted)
        }
        if (isOpen) {
            release.sections.forEachIndexed { sectionIndex, section ->
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        section.kind.localizedLabel().uppercase(locale),
                        style = mono(12, FontWeight.Bold, 0.08),
                        color = c.sectionColor(section.kind),
                        modifier = Modifier.semantics { heading() },
                    )
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        section.entries.forEachIndexed { entryIndex, entry ->
                            ChangelogEntryView(
                                entry = entry,
                                key = "${release.version}.$sectionIndex.$entryIndex",
                                isMediaOpen = isMediaOpen,
                                toggleMedia = toggleMedia,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ChangelogEntryView(
    entry: ChangelogEntry,
    key: String,
    isMediaOpen: (ChangelogMedia, String) -> Boolean,
    toggleMedia: (String, Boolean) -> Unit,
) {
    val c = Signal.colors
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        val bullet = "-"
        Text(
            bullet,
            style = mono(16).copy(lineHeight = 23.sp),
            color = c.muted,
            modifier = Modifier.clearAndSetSemantics { },
        )
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                entry.text,
                style = TextStyle(fontFamily = GeistFontFamily, fontSize = 16.sp, lineHeight = 23.sp),
                color = c.text,
            )
            entry.media?.let { media ->
                val open = isMediaOpen(media, key)
                val label = if (open) media.type.hideLabel() else media.type.showLabel()
                val shown = if (!open && media.duration != null) "$label · ${media.duration}" else label
                val state = if (open) voxString("Expanded") else voxString("Collapsed")
                Row(
                    modifier = Modifier
                        .heightIn(min = 32.dp)
                        .clickable(role = Role.Button) { toggleMedia(key, open) }
                        .testTag("changelog.mediaToggle.$key")
                        .clearAndSetSemantics {
                            contentDescription = label
                            stateDescription = state
                            role = Role.Button
                        },
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    val chevron = if (open) "v" else ">"
                    Text(chevron, style = mono(13, FontWeight.Medium), color = c.tint)
                    Text(shown, style = mono(13, FontWeight.Medium), color = c.tint)
                }
                if (open) {
                    ChangelogMediaView(
                        media = media,
                        modifier = Modifier.padding(top = 4.dp, bottom = 2.dp).testTag("changelog.media.$key"),
                    )
                }
            }
        }
    }
}

@Composable
private fun ChangelogFooter(isShowingAll: Boolean, onContinue: () -> Unit, onFullChangelog: () -> Unit) {
    val c = Signal.colors
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(start = 24.dp, end = 24.dp, top = 12.dp, bottom = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(50.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(c.accent)
                .clickable(role = Role.Button, onClick = onContinue)
                .testTag("changelog.continue"),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                voxString("Continue"),
                style = TextStyle(fontFamily = GeistFontFamily, fontSize = 17.sp, fontWeight = FontWeight.SemiBold),
                color = Color.White,
            )
        }
        if (!isShowingAll) {
            Box(
                modifier = Modifier
                    .heightIn(min = 44.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(role = Role.Button, onClick = onFullChangelog)
                    .padding(horizontal = 12.dp)
                    .testTag("changelog.fullChangelog"),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    voxString("Full changelog"),
                    style = TextStyle(fontFamily = GeistFontFamily, fontSize = 15.sp),
                    color = c.tint,
                )
            }
        }
    }
}

// region Media

@Composable
private fun ChangelogMediaView(media: ChangelogMedia, modifier: Modifier = Modifier) {
    val c = Signal.colors
    val context = LocalContext.current
    val assetPath = remember(media) { VoxReleaseNotes.mediaAssetPath(media) }
    val stillImage: ImageBitmap? = remember(assetPath) {
        if (media.type != ChangelogMedia.Type.IMAGE) null
        else runCatching { context.assets.open(assetPath).use(BitmapFactory::decodeStream)?.asImageBitmap() }.getOrNull()
    }
    val exists = remember(assetPath) { runCatching { context.assets.open(assetPath).close(); true }.getOrDefault(false) }
    val aspect = (media.aspect ?: stillImage?.let { it.width.toDouble() / it.height } ?: (16.0 / 9.0)).toFloat()
    val reduceMotion = remember {
        Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
    }
    val typeBadge = media.type.localizedBadge()
    val badge = if (media.type == ChangelogMedia.Type.VIDEO && media.duration != null) "$typeBadge ${media.duration}" else typeBadge
    val shape = RoundedCornerShape(10.dp)
    Box(
        modifier = modifier
            // Spans the text column like the design; portrait media is capped at 300dp tall
            // and letterboxed (iOS `ChangelogMediaFrame`).
            .fillMaxWidth()
            .then(if (aspect >= 1f) Modifier.aspectRatio(aspect) else Modifier.height(300.dp))
            .clip(shape)
            .background(c.well)
            .border(1.dp, c.border, shape)
            .semantics { contentDescription = media.alt },
    ) {
        val isRealGif = media.path.lowercase(Locale.ROOT).endsWith(".gif")
        when {
            !exists -> Text(
                media.alt,
                style = TextStyle(fontSize = 12.sp),
                color = c.muted,
                modifier = Modifier.align(Alignment.BottomStart).padding(10.dp),
            )
            media.type == ChangelogMedia.Type.IMAGE -> stillImage?.let {
                Image(it, contentDescription = null, contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize())
            }
            media.type == ChangelogMedia.Type.GIF && isRealGif -> AndroidView(
                factory = { ctx ->
                    ImageView(ctx).apply {
                        scaleType = ImageView.ScaleType.FIT_CENTER
                        val drawable = runCatching {
                            ImageDecoder.decodeDrawable(ImageDecoder.createSource(ctx.assets, assetPath))
                        }.getOrNull()
                        setImageDrawable(drawable)
                        if (!reduceMotion) (drawable as? AnimatedImageDrawable)?.start()
                    }
                },
                modifier = Modifier.fillMaxSize(),
            )
            else -> ChangelogVideo(
                assetPath = assetPath,
                isGif = media.type == ChangelogMedia.Type.GIF,
                autoplay = !reduceMotion,
            )
        }
        Text(
            badge,
            style = mono(11, FontWeight.Bold, 0.04),
            color = c.bg,
            modifier = Modifier
                .padding(8.dp)
                .clip(RoundedCornerShape(4.dp))
                .background(c.text)
                .padding(horizontal = 6.dp, vertical = 2.dp)
                .clearAndSetSemantics { },
        )
    }
}

/** Inline looping player: muted (autoplay unless animations are off); videos unmute on tap. */
@Composable
private fun ChangelogVideo(assetPath: String, isGif: Boolean, autoplay: Boolean) {
    val c = Signal.colors
    val context = LocalContext.current
    var isPlaying by remember { mutableStateOf(false) }
    var isMuted by remember { mutableStateOf(true) }
    val player = remember(assetPath) { MediaPlayer() }
    var prepared by remember { mutableStateOf(false) }
    DisposableEffect(player) {
        onDispose { runCatching { player.release() } }
    }
    fun play() { if (prepared) { player.start(); isPlaying = true } }
    fun pause() { if (prepared && player.isPlaying) player.pause(); isPlaying = false }
    fun setMuted(muted: Boolean) {
        isMuted = muted
        val volume = if (muted) 0f else 1f
        if (prepared) player.setVolume(volume, volume)
        if (!muted && !isPlaying) play()
    }
    val playLabel = if (isPlaying) voxString("Pause video") else voxString("Play video")
    val playState = if (isPlaying) voxString("Playing") else voxString("Paused")
    val muteLabel = if (isMuted) voxString("Unmute") else voxString("Mute")
    Box(Modifier.fillMaxSize()) {
        AndroidView(
            factory = { ctx ->
                TextureView(ctx).apply {
                    surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                        override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) {
                            runCatching {
                                ctx.assets.openFd(assetPath).use { fd ->
                                    player.setDataSource(fd.fileDescriptor, fd.startOffset, fd.length)
                                }
                                player.setSurface(Surface(texture))
                                player.isLooping = true
                                player.setVolume(0f, 0f)
                                player.setOnPreparedListener {
                                    prepared = true
                                    if (autoplay) play() else player.seekTo(1)
                                }
                                player.prepareAsync()
                            }
                        }
                        override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) = Unit
                        override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean {
                            pause()
                            return true
                        }
                        override fun onSurfaceTextureUpdated(texture: SurfaceTexture) = Unit
                    }
                }
            },
            modifier = Modifier.fillMaxSize(),
        )
        Box(
            Modifier
                .fillMaxSize()
                .clickable(role = Role.Button) { if (isPlaying) pause() else play() }
                .semantics {
                    contentDescription = playLabel
                    stateDescription = playState
                }
                .testTag("changelog.video"),
            contentAlignment = Alignment.Center,
        ) {
            if (!isPlaying) {
                Box(
                    Modifier.size(52.dp).clip(CircleShape).background(c.text),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Filled.PlayArrow, contentDescription = null, tint = c.bg, modifier = Modifier.size(28.dp))
                }
            }
        }
        if (!isGif) {
            Box(
                Modifier
                    .align(Alignment.BottomEnd)
                    .padding(8.dp)
                    .size(32.dp)
                    .clip(CircleShape)
                    .background(Color.Black.copy(alpha = 0.55f))
                    .clickable(role = Role.Button) { setMuted(!isMuted) }
                    .semantics { contentDescription = muteLabel }
                    .testTag("changelog.mute"),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    if (isMuted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp,
                    contentDescription = null,
                    tint = Color.White,
                    modifier = Modifier.size(16.dp),
                )
            }
        }
    }
}

// endregion
