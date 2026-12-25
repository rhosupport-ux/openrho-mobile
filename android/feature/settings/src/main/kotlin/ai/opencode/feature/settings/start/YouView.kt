package ai.opencode.feature.settings.start

import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.feature.settings.AppearanceModeMenu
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
import java.math.BigDecimal
import java.math.RoundingMode
import java.text.NumberFormat
import java.util.Currency
import java.util.Locale

/** Who is signed in, as You shows it. [credit] is null until the cloud has said, a failure when it couldn't be read. */
data class StartPerson(val name: String, val signedInWith: String?, val isLeaving: Boolean = false, val credit: Result<Double>? = null)

/** The account's plan, as You shows it. [canCancel] only where this phone's store holds it. */
data class StartPlan(val name: String, val line: String?, val note: String?, val canCancel: Boolean)

/** US dollars, rounded down: never more than there is. */
internal fun creditText(dollars: Double, locale: Locale = Locale.getDefault()): String =
    NumberFormat.getCurrencyInstance(locale).apply {
        currency = Currency.getInstance("USD")
        roundingMode = RoundingMode.DOWN
        minimumFractionDigits = 2
        maximumFractionDigits = 2
    }.format(BigDecimal.valueOf(dollars))

/** You: the account, what the AI knows about the person, their computers and their plan. */
@Composable
fun YouView(
    state: StartFeature.State,
    catalog: StartCatalog?,
    person: StartPerson?,
    computers: Int,
    send: (Action) -> Unit,
    modifier: Modifier = Modifier,
    plan: StartPlan? = null,
    onCancelPlan: () -> Unit = {},
) {
    val colors = OpenCodeTheme.colors
    val said = state.said()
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
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.settings_start_tab_you), style = OpenCodeTextStyles.title1, color = colors.strongText, modifier = Modifier.weight(1f).semantics { heading() })
                AppearanceModeMenu { send(Action.ModePicked(it)) }
            }
            Row(
                Modifier.fillMaxWidth().clip(CARD).background(startFill).padding(14.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (person != null) StartLetter(person.name.take(1).uppercase(), 40)
                Column(Modifier.weight(1f)) {
                    Text(person?.name ?: stringResource(R.string.settings_start_you_signed_out), style = OpenCodeTextStyles.headline, color = colors.text)
                    val note = if (person == null) stringResource(R.string.settings_start_you_signed_out_note) else person.signedInWith?.let { stringResource(R.string.settings_start_you_signed_in, it) }
                    note?.let { Text(it, style = OpenCodeTextStyles.footnote, color = colors.secondaryText) }
                    person?.credit?.let { credit ->
                        val text = credit.fold({ stringResource(R.string.settings_start_you_credit, creditText(it)) }, { stringResource(R.string.settings_start_you_credit_unread) })
                        Text(text, style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
                    }
                }
                Pill(
                    stringResource(if (person == null) R.string.settings_start_you_sign_in else R.string.settings_start_you_sign_out),
                    enabled = person?.isLeaving != true,
                ) { send(Action.Asked(if (person == null) Request.SignIn else Request.SignOut)) }
            }
            StartRow(
                { StartPicture(catalog?.jobs?.firstOrNull { it.id == said.job }?.icon ?: catalog?.icons?.get("cub"), null, Modifier.size(40.dp)) },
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
            if (computers > 0) StartRow(
                { StartPicture(catalog?.icons?.get("settings"), null, Modifier.size(40.dp)) },
                stringResource(R.string.settings_start_you_settings), stringResource(R.string.settings_start_you_settings_note), { send(Action.Asked(Request.Settings)) },
            )
            if (person != null && plan != null) YourPlan(plan, catalog, onCancelPlan)
        }
    }
}

@Composable
private fun YourPlan(plan: StartPlan, catalog: StartCatalog?, onCancel: () -> Unit) {
    val colors = OpenCodeTheme.colors
    Text(
        stringResource(R.string.settings_start_you_plan), style = OpenCodeTextStyles.title3, color = colors.strongText,
        modifier = Modifier.padding(top = 12.dp).semantics { heading() },
    )
    Row(
        Modifier.fillMaxWidth().clip(CARD).background(startFill).padding(14.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        StartPicture(catalog?.icons?.get("core"), null, Modifier.size(40.dp))
        Column(Modifier.weight(1f)) {
            Text(plan.name, style = OpenCodeTextStyles.headline, color = colors.text)
            plan.line?.let { Text(it, style = OpenCodeTextStyles.footnote, color = colors.secondaryText) }
        }
        if (plan.canCancel) Pill(stringResource(R.string.settings_start_you_plan_cancel), enabled = true, onCancel)
    }
    plan.note?.let { Text(it, style = OpenCodeTextStyles.footnote, color = colors.secondaryText) }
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
    StartBack({ send(Action.AboutTapped(false)) })
    StartTitle(stringResource(R.string.settings_start_job_title), Modifier.semantics { heading() })
    StartJobs(state, catalog, send)
    val view = state.said().view
    StartTitle(stringResource(R.string.settings_start_view_title), Modifier.padding(top = 16.dp).semantics { heading() })
    for ((id, name, note) in listOf(
        Triple("builder", R.string.settings_start_view_builder, R.string.settings_start_view_builder_note),
        Triple("results", R.string.settings_start_view_results, R.string.settings_start_view_results_note),
    )) StartRow({}, stringResource(name), stringResource(note), { send(Action.ViewPicked(id)) }, chosen = view == id, trailing = if (view == id) SFSymbol.Checkmark else null)
    StartTitle(stringResource(R.string.settings_start_hands_title), Modifier.padding(top = 16.dp).semantics { heading() })
    StartHands(state, catalog, send)
}
