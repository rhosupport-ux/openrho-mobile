// OpenRho origin: iOS `TalkSetupView`.
package ai.opencode.feature.session

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodePrimaryButton
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.feature.composer.OpenCodeBottomSheet
import ai.opencode.feature.voice.FreeCallEars
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/** What a call from here still needs. The sheet says what to do now. */
enum class TalkNeed {
    /** Nothing: the first tap on the wave, which says what a call is. */
    First,

    /** The voice that was picked has no key yet. */
    Key,

    /** The computer's OpenRho is older than voice calls. */
    Update,
}

/** What a call is, and Start Talking: when the picked voice can't call yet it says why, and the free way starts all the same. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TalkSetupView(need: TalkNeed, onTalk: () -> Unit, onClose: () -> Unit) {
    val staysHere by produceState(true) { value = dependency(FreeCallEars).staysHere() }
    OpenCodeBottomSheet(
        onDismissRequest = onClose,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        modifier = Modifier.testTag("talk-setup"),
    ) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(horizontal = 24.dp).padding(bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            val colors = OpenCodeTheme.colors
            OpenCodeIcon(SFSymbol.Waveform, contentDescription = null, size = 32.dp, tint = colors.accent)
            Text(stringResource(R.string.session_talk_title), Modifier.semantics { heading() }, style = OpenCodeTextStyles.title2, color = colors.text)
            when (need) {
                TalkNeed.First -> Unit
                TalkNeed.Key -> Text(stringResource(R.string.session_talk_needs_key), style = OpenCodeTextStyles.body, color = colors.text)
                TalkNeed.Update -> Text(stringResource(R.string.session_talk_needs_update), style = OpenCodeTextStyles.body, color = colors.text)
            }
            Text(stringResource(R.string.session_talk_how), style = OpenCodeTextStyles.body, color = colors.text)
            Text(
                stringResource(if (staysHere) R.string.session_talk_stays_here else R.string.session_talk_leaves),
                style = OpenCodeTextStyles.body, color = colors.secondaryText,
            )
            OpenCodePrimaryButton(
                text = stringResource(R.string.session_talk_start), onClick = onTalk, modifier = Modifier.fillMaxWidth().testTag("talk-start"),
            )
        }
    }
}
