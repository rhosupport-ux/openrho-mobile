// OpenRho origin: new file, the account's plan on You and the way out of it.
package ai.opencode.app

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.strings.localized
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.feature.composer.OpenCodeBottomSheet
import ai.opencode.feature.composer.RequestOptionRow
import ai.opencode.feature.media.OpenURLClient
import ai.opencode.feature.settings.start.StartPlan
import ai.opencode.server.rhobear.CancelReason
import ai.opencode.server.rhobear.RhobearPlan
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import java.text.NumberFormat
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** The plan as You shows it. The end is said only once the store has said it. */
internal fun RhobearPlan.onYou(): StartPlan {
    val renews = credits?.renews ?: true
    val day = planDay(credits?.periodEnd)
    val isHere = channel == "google" && StoreOffer.PRODUCTS[plan] != null
    return StartPlan(
        name = label.orEmpty(),
        line = day?.let { localized(if (renews) R.string.app_plans_you_renews else R.string.app_plans_you_ends, it) },
        note = when {
            !renews -> day?.let { localized(R.string.app_plans_you_ended, it) }
            isHere -> localized(R.string.app_plans_you_google)
            else -> null
        },
        canCancel = isHere && renews,
    )
}

/** One line for each thing that was done; nothing done is not said. */
internal val RhobearPlan.Usage.lines: List<String>
    get() = used.filter { it.n > 0 }.map { "${NumberFormat.getIntegerInstance().format(it.n)} ${it.what}" }

/** "Cancel Pro?": what the plan did, what stays, and two buttons that weigh the same. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun KeepOrCancel(plan: RhobearPlan, onReason: (List<CancelReason>) -> Unit, onClose: () -> Unit) {
    val scope = rememberCoroutineScope()
    val opener = dependency(OpenURLClient)
    val product = StoreOffer.PRODUCTS[plan.plan] ?: return
    OpenCodeBottomSheet(onClose, rememberModalBottomSheetState(skipPartiallyExpanded = true), Modifier.testTag("keep-or-cancel")) {
        KeepOrCancelContent(plan, onKeep = onClose) { why ->
            onReason(why)
            scope.launch {
                opener.open(MANAGE + product)
                onClose()
            }
        }
    }
}

@Composable
internal fun KeepOrCancelContent(plan: RhobearPlan, onKeep: () -> Unit, onCancelAtGoogle: (List<CancelReason>) -> Unit) {
    val colors = OpenCodeTheme.colors
    val until = planDay(plan.credits?.periodEnd)
    var why by rememberSaveable { mutableStateOf(emptyList<CancelReason>()) }
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(horizontal = 24.dp).padding(bottom = 16.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        Text(
            stringResource(R.string.app_plans_cancel_title, plan.label.orEmpty()), style = OpenCodeTextStyles.title2, color = colors.strongText,
            modifier = Modifier.semantics { heading() },
        )
        plan.usage?.let { usage ->
            val lines = usage.lines
            if (lines.isNotEmpty()) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val since = planDay(usage.since)
                Text(
                    if (since != null) stringResource(R.string.app_plans_cancel_did_since, since) else stringResource(R.string.app_plans_cancel_did),
                    style = OpenCodeTextStyles.headline, color = colors.text,
                )
                for (line in lines) Text(line, style = OpenCodeTextStyles.body, color = colors.text)
            }
        }
        Text(
            listOfNotNull(until?.let { stringResource(R.string.app_plans_cancel_until, it) }, stringResource(R.string.app_plans_cancel_credit)).joinToString(" "),
            style = OpenCodeTextStyles.body, color = colors.text,
        )
        Column {
            Text(stringResource(R.string.app_plans_cancel_why), style = OpenCodeTextStyles.headline, color = colors.text)
            for (reason in CancelReason.entries) {
                RequestOptionRow(stringResource(reason.title), null, selected = reason in why, multiple = true, modifier = Modifier.testTag("plan-why-${reason.code}")) {
                    why = CancelReason.entries.filter { (it in why) != (it == reason) }
                }
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            for ((words, onClick) in listOf(R.string.app_plans_cancel_keep to onKeep, R.string.app_plans_cancel_at_google to { onCancelAtGoogle(why) })) {
                FilledTonalButton(onClick, Modifier.fillMaxWidth().heightIn(min = 52.dp)) { Text(stringResource(words)) }
            }
        }
    }
}

private val CancelReason.title: Int
    get() = when (this) {
        CancelReason.Costs -> R.string.app_plans_cancel_why_costs
        CancelReason.Unused -> R.string.app_plans_cancel_why_unused
        CancelReason.Missing -> R.string.app_plans_cancel_why_missing
        CancelReason.Broken -> R.string.app_plans_cancel_why_broken
        CancelReason.Once -> R.string.app_plans_cancel_why_once
    }

/** "January 14", from the account. */
private fun planDay(iso: String?): String? = runCatching {
    val locale = Locale.getDefault()
    DateTimeFormatter.ofPattern(android.text.format.DateFormat.getBestDateTimePattern(locale, "MMMMd"), locale).format(Instant.parse(iso).atZone(ZoneId.systemDefault()))
}.getOrNull()
