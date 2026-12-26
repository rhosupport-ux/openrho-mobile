// OpenRho origin: new file.
package ai.opencode.feature.settings

import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.feature.voice.CallSetting
import ai.opencode.feature.voice.rememberWaitingCallSettings
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/**
 * Under a choice saved while a call runs that only the next call reads: it says so and calls again in the same chat.
 * Nothing with no call, once the call runs on the choice, or once it is set back.
 */
@Composable
internal fun CallWaitsNote(store: SettingsStore, vararg settings: CallSetting) {
    val waiting = rememberWaitingCallSettings()
    if (settings.none { it in waiting }) return
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 4.dp)) {
        Text(
            stringResource(R.string.settings_voice_waits_for_call),
            Modifier.semantics { liveRegion = LiveRegionMode.Polite },
            style = SettingsText.summary,
            color = OpenCodeTheme.colors.secondaryText,
        )
        TextButton(
            onClick = { store.send(SettingsFeature.Action.Delegate(SettingsFeature.SettingsDelegate.RestartCall)) },
            // Its words stand on the row's own edge.
            modifier = Modifier.testTag("voice-restart-call"),
            contentPadding = androidx.compose.foundation.layout.PaddingValues(0.dp),
        ) { Text(stringResource(R.string.settings_voice_restart_call), style = SettingsText.title) }
    }
}
