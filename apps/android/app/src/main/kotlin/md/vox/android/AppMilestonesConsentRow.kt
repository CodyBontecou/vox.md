package md.vox.android

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import md.vox.android.ui.Signal
import md.vox.android.ui.SignalType

/** The live recorder; follows a debug region override that swaps it. */
@Composable
internal fun rememberAppMilestoneRecorder(): AppMilestoneRecorder {
    val context = LocalContext.current
    val revision by AppMilestones.overrideRevision.collectAsState()
    return remember(context, revision) { AppMilestones.recorder(context) }
}

/**
 * Welcome's one-row note about anonymous setup counts (docs/analytics/app-milestones.md): a muted
 * notice in opt-out regions, or the question with inline No thanks / Allow in opt-in regions.
 * Nothing otherwise. Welcome is always dark.
 */
@Composable
internal fun AppMilestonesConsentRow(onAllow: () -> Unit = {}) {
    val recorder = rememberAppMilestoneRecorder()
    val ui by recorder.ui.collectAsState()
    val presentation = if (recorder.delivery == AppMilestoneRecorder.Delivery.DISABLED) {
        AppMilestoneWelcomePresentation.NONE
    } else {
        AppMilestoneConsent.welcome(ui.regionRule, ui.regionResolved, ui.choice)
    }
    val c = Signal.colors
    when (presentation) {
        AppMilestoneWelcomePresentation.NONE -> Unit
        AppMilestoneWelcomePresentation.NOTICE -> Text(
            voxString("Anonymous setup counts help improve Vox.md. Turn off in Settings."),
            style = SignalType.caption.copy(fontSize = 13.sp),
            color = c.muted,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().testTag("onboarding.analytics.notice"),
        )
        AppMilestoneWelcomePresentation.PROMPT -> Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            modifier = Modifier.fillMaxWidth(),
        ) {
            // One compact row so the page keeps its resting layout: the question (two lines at
            // most) with two small inline text buttons beside it.
            Text(
                voxString("Share anonymous setup counts to help improve Vox.md?"),
                style = SignalType.caption.copy(fontSize = 13.sp),
                color = c.muted,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f).testTag("onboarding.analytics.prompt"),
            )
            ConsentButton(voxString("No thanks"), "onboarding.analytics.decline", emphasized = false) {
                recorder.decline()
            }
            ConsentButton(voxString("Allow"), "onboarding.analytics.allow", emphasized = true) {
                recorder.allow()
                onAllow()
            }
        }
    }
}

/** A small inline text button; the row stays compact while the target keeps a 48 dp height. */
@Composable
private fun ConsentButton(title: String, tag: String, emphasized: Boolean, onClick: () -> Unit) {
    val c = Signal.colors
    Text(
        title,
        style = SignalType.caption.copy(
            fontSize = 13.sp,
            fontWeight = if (emphasized) FontWeight.SemiBold else FontWeight.Normal,
        ),
        color = if (emphasized) c.tint else c.muted,
        maxLines = 1,
        modifier = Modifier
            .testTag(tag)
            .heightIn(min = 48.dp)
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 15.dp),
    )
}
