// OpenRho origin: new file, plans bought in the app through Google Play.
package ai.opencode.app

import ai.opencode.core.R as CoreR
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.observe
import ai.opencode.core.ui.LoadingRows
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.feature.media.OpenURLClient
import ai.opencode.server.rhobear.RhobearPlan
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import kotlinx.coroutines.launch
import java.text.NumberFormat
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/** "Plan" under the account: the plan it has, or the three to buy. Asked again each time the app comes back to the front. */
@Composable
internal fun PlanSection(store: StoreOf<AppFeature.State, AppFeature.Action>) {
    val flow by store.observe { it.plans }
    fun send(action: PlansAction) = store.send(AppFeature.Action.Plans(action))
    LaunchedEffect(Unit) { send(PlansAction.Requested) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { send(PlansAction.Requested) }
    PlanSectionContent(flow, onBuy = { send(PlansAction.BuyTapped(it)) }, onRetry = { send(PlansAction.Requested) })
}

@Composable
internal fun PlanSectionContent(flow: PlansFlow, onBuy: (String) -> Unit, onRetry: () -> Unit) {
    val nothingYet = flow == PlansFlow() || flow == PlansFlow(isLoading = true)
    // The store sells none here and the account has none: there is nothing to say.
    if (!nothingYet && flow.current?.active != true && flow.offers.isEmpty() && flow.notice == null && flow.error == null) return
    Column(Modifier.fillMaxWidth().padding(top = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(stringResource(R.string.app_plans_title), style = OpenCodeTextStyles.headline, modifier = Modifier.semantics { heading() })
        if (nothingYet) LoadingRows(stringResource(CoreR.string.common_loading), count = 3)
        flow.current?.takeIf { it.active }?.let { CurrentPlan(it) }
        flow.offers.forEach { offer -> OfferCard(offer, flow, onBuy) }
        if (flow.offers.isNotEmpty()) Line(stringResource(R.string.app_plans_terms))
        flow.notice?.let { Line(it, announced = true) }
        flow.error?.let { Line(it, OpenCodeTheme.colors.destructive, announced = true) }
        if (flow.error != null && flow.offers.isEmpty()) {
            TextButton(onClick = onRetry, enabled = !flow.isLoading) { Text(stringResource(CoreR.string.common_try_again)) }
        }
    }
}

@Composable
private fun Card(content: @Composable () -> Unit) = Surface(
    shape = RoundedCornerShape(20.dp),
    color = MaterialTheme.colorScheme.surfaceContainerHigh,
    contentColor = OpenCodeTheme.colors.text,
    modifier = Modifier.fillMaxWidth(),
    content = content,
)

@Composable
private fun Line(text: String, color: Color = OpenCodeTheme.colors.secondaryText, announced: Boolean = false) = Text(
    text,
    style = OpenCodeTextStyles.footnote,
    color = color,
    modifier = if (announced) Modifier.semantics { liveRegion = LiveRegionMode.Polite } else Modifier,
)

@Composable
private fun CurrentPlan(plan: RhobearPlan) {
    val scope = rememberCoroutineScope()
    val opener = dependency(OpenURLClient)
    Card {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(plan.label.orEmpty(), style = OpenCodeTextStyles.headline)
            plan.credits?.let { credits ->
                val number = NumberFormat.getIntegerInstance()
                Line(stringResource(R.string.app_plans_credits_left, number.format(credits.left.toLong()), number.format(credits.granted.toLong())))
                day(credits.periodEnd)?.let { Line(stringResource(if (credits.renews) R.string.app_plans_renews else R.string.app_plans_ends, it)) }
            }
        }
    }
    // Only the store that bills a plan can change or cancel it. A plan bought elsewhere is shown and left alone.
    val product = StoreOffer.PRODUCTS[plan.plan]
    if (plan.channel == "google" && product != null) {
        TextButton(onClick = { scope.launch { opener.open(MANAGE + product) } }) {
            Text(stringResource(R.string.app_plans_manage))
        }
    }
}

@Composable
private fun OfferCard(offer: StoreOffer, flow: PlansFlow, onBuy: (String) -> Unit) {
    val plan = offer.plan ?: return
    Card {
        Row(
            Modifier.heightIn(min = 72.dp).padding(16.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(NAMES.getValue(plan), style = OpenCodeTextStyles.headline)
                Text(stringResource(R.string.app_plans_per_month, offer.price), style = OpenCodeTextStyles.body)
                if (offer.description.isNotBlank()) Line(offer.description)
            }
            Button(onClick = { onBuy(plan) }, enabled = flow.buying == null && !flow.isLoading, modifier = Modifier.heightIn(min = 48.dp)) {
                if (flow.buying == plan) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                else Text(stringResource(R.string.app_plans_get, NAMES.getValue(plan)))
            }
        }
    }
}

private fun day(iso: String?): String? = runCatching {
    DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).format(Instant.parse(iso).atZone(ZoneId.systemDefault()))
}.getOrNull()

/** The plans' names, the same in every language. */
private val NAMES = mapOf("tokens_lite" to "Lite", "tokens_pro" to "Pro", "tokens_max" to "Max")

/** Google Play's own page for one subscription. */
internal const val MANAGE = "https://play.google.com/store/account/subscriptions?package=ai.rhobear.openrho&sku="
