package ai.opencode.feature.settings.start

import ai.opencode.core.ui.OpenCodeIconButton
import ai.opencode.core.ui.OpenCodeIconButtonStyle
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.start.StartFeature.Action
import ai.opencode.feature.settings.start.StartFeature.Request
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/** Who is signed in, as You shows it. */
data class StartPerson(val name: String, val signedInWith: String?, val isLeaving: Boolean = false)

/** You: the account, what the AI knows about the person, and their computers. */
@Composable
fun YouView(state: StartFeature.State, catalog: StartCatalog?, person: StartPerson?, computers: Int, send: (Action) -> Unit, modifier: Modifier = Modifier) {
    val colors = OpenCodeTheme.colors
    BackHandler(enabled = state.isAboutOpen) { send(Action.AboutTapped(false)) }
    Box(modifier.fillMaxSize().background(colors.canvas).statusBarsPadding(), contentAlignment = Alignment.TopCenter) {
        Column(
            Modifier.widthIn(max = 560.dp).fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (state.isAboutOpen) {
                if (catalog != null) About(state, catalog, send)
                return@Column
            }
            Text(stringResource(R.string.settings_start_tab_you), style = OpenCodeTextStyles.title1, color = colors.strongText, modifier = Modifier.semantics { heading() })
            Row(
                Modifier.fillMaxWidth().clip(CARD).background(startFill).padding(14.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (person != null) StartLetter(person.name.take(1).uppercase(), 40)
                Column(Modifier.weight(1f)) {
                    Text(person?.name ?: stringResource(R.string.settings_start_you_signed_out), style = OpenCodeTextStyles.headline, color = colors.text)
                    val note = if (person == null) stringResource(R.string.settings_start_you_signed_out_note) else person.signedInWith?.let { stringResource(R.string.settings_start_you_signed_in, it) }
                    note?.let { Text(it, style = OpenCodeTextStyles.footnote, color = colors.secondaryText) }
                }
                Pill(
                    stringResource(if (person == null) R.string.settings_start_you_sign_in else R.string.settings_start_you_sign_out),
                    enabled = person?.isLeaving != true,
                ) { send(Action.Asked(if (person == null) Request.SignIn else Request.SignOut)) }
            }
            StartRow(
                { StartPicture(catalog?.jobs?.firstOrNull { it.id == state.job }?.icon ?: catalog?.icons?.get("settings"), null, Modifier.size(40.dp)) },
                stringResource(R.string.settings_start_you_about), stringResource(R.string.settings_start_you_about_note), { send(Action.AboutTapped(true)) },
            )
            StartRow(
                { StartPicture(catalog?.icons?.get("machines"), null, Modifier.size(40.dp)) },
                stringResource(R.string.settings_start_you_computers),
                when (computers) {
                    0 -> stringResource(R.string.settings_start_you_computers_none)
                    1 -> stringResource(R.string.settings_start_you_computers_one)
                    else -> stringResource(R.string.settings_start_you_computers_some, computers)
                },
                { send(Action.Asked(Request.Computers)) },
            )
        }
    }
}

@Composable
private fun Pill(text: String, enabled: Boolean, onClick: () -> Unit) {
    Box(
        Modifier.heightIn(min = 48.dp).clip(CircleShape).background(OpenCodeTheme.colors.canvas).clickable(enabled, role = Role.Button, onClick = onClick).padding(horizontal = 16.dp),
        contentAlignment = Alignment.Center,
    ) { Text(text, style = OpenCodeTextStyles.subheadline, color = if (enabled) OpenCodeTheme.colors.text else OpenCodeTheme.colors.tertiaryText) }
}

/** The first start's three answers, to change any time. */
@Composable
private fun About(state: StartFeature.State, catalog: StartCatalog, send: (Action) -> Unit) {
    OpenCodeIconButton(
        symbol = SFSymbol.ChevronBackward, contentDescription = stringResource(ai.opencode.core.R.string.common_back),
        onClick = { send(Action.AboutTapped(false)) }, style = OpenCodeIconButtonStyle.Standard,
    )
    StartTitle(stringResource(R.string.settings_start_job_title), Modifier.semantics { heading() })
    StartJobs(state, catalog, send)
    StartTitle(stringResource(R.string.settings_start_view_title), Modifier.padding(top = 16.dp).semantics { heading() })
    for ((id, name, note) in listOf(
        Triple("builder", R.string.settings_start_view_builder, R.string.settings_start_view_builder_note),
        Triple("results", R.string.settings_start_view_results, R.string.settings_start_view_results_note),
    )) StartRow({}, stringResource(name), stringResource(note), { send(Action.ViewPicked(id)) }, chosen = state.view == id, trailing = if (state.view == id) SFSymbol.Checkmark else null)
    StartTitle(stringResource(R.string.settings_start_hands_title), Modifier.padding(top = 16.dp).semantics { heading() })
    StartHands(state, catalog, send)
}
