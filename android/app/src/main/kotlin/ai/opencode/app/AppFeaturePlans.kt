// OpenRho origin: new file, plans bought in the app through Google Play.
package ai.opencode.app

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.features.LaunchFeatures
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.strings.localized
import ai.opencode.server.rhobear.CancelReason
import ai.opencode.server.rhobear.RhobearAccount
import ai.opencode.server.rhobear.RhobearAccountClient
import ai.opencode.server.rhobear.RhobearAccountError
import ai.opencode.server.rhobear.RhobearPlan

/**
 * The account's plan, whoever bills it, and the three plans to buy while it has none. One plan per account: with one,
 * nothing is offered, and the cloud is asked again before Google's sheet opens.
 */
data class PlansFlow(
    /** Null until the cloud answers. */
    val current: RhobearPlan? = null,
    /** What can be bought now. Empty with a plan, and while a paid purchase still waits to be handed in. */
    val offers: List<StoreOffer> = emptyList(),
    val isLoading: Boolean = false,
    /** The plan whose purchase is under way. */
    val buying: String? = null,
    val notice: String? = null,
    val error: String? = null,
)

sealed interface PlansAction {
    data object Requested : PlansAction
    /** [account] asked; an answer for another one is dropped. */
    data class Loaded(val account: RhobearAccount, val flow: PlansFlow) : PlansAction
    data class BuyTapped(val plan: String) : PlansAction
    /** On the way to Google's own page. Nobody waits for it, and a failure is nobody's concern but ours. */
    data class ReasonGiven(val why: List<CancelReason>) : PlansAction
}

internal fun AppFeature.reducePlans(state: AppFeature.State, action: PlansAction): Reduced<AppFeature.State, AppFeature.Action> {
    val account = state.rhobearAccount.value
    if (!LaunchFeatures.storePlans || account == null) return Reduced(state)
    val flow = state.plans
    val desk = PlanDesk(account, dependency(RhobearAccountClient), dependency(StorePlansClient))
    fun answer(work: suspend () -> PlansFlow) = Effect.run<AppFeature.Action> { send ->
        send(AppFeature.Action.Plans(PlansAction.Loaded(account, work())))
    }
    return when (action) {
        PlansAction.Requested ->
            if (flow.isLoading || flow.buying != null) Reduced(state)
            else Reduced(state.copy(plans = flow.copy(isLoading = true)), answer { desk.look() })
        is PlansAction.BuyTapped -> {
            val offer = flow.offers.firstOrNull { it.plan == action.plan }
            if (offer == null || flow.isLoading || flow.buying != null) Reduced(state)
            else Reduced(state.copy(plans = flow.copy(buying = action.plan, notice = null, error = null)), answer { desk.buy(offer) })
        }
        is PlansAction.ReasonGiven -> {
            val cloud = dependency(RhobearAccountClient)
            if (action.why.isEmpty()) Reduced(state)
            else Reduced(state, Effect.run { try { cloud.giveReason(account, action.why) } catch (_: RhobearAccountError) { } })
        }
        is PlansAction.Loaded -> if (action.account != account) Reduced(state) else Reduced(state.copy(plans = action.flow))
    }
}

/** What the phone does at the counter: ask the cloud, ask the store, hand in what is paid. */
private class PlanDesk(private val account: RhobearAccount, private val cloud: RhobearAccountClient, private val store: StorePlansClient) {
    /** The plan now; without one, a paid purchase the cloud hasn't heard of is handed in before anything is offered. */
    suspend fun look(): PlansFlow = answered {
        val plan = cloud.plan(account)
        if (plan.active) {
            // Without the counts the plan still shows.
            val usage = try { cloud.planUsage(account) } catch (_: RhobearAccountError) { null }
            return@answered PlansFlow(current = plan.copy(usage = usage?.takeIf { it.used.isNotEmpty() }))
        }
        val owned = store.owned() ?: return@answered PlansFlow(current = plan, error = localized(R.string.app_plans_failed))
        for (paid in owned.filter { !it.isPending }) handIn(paid)?.let { return@answered it }
        if (owned.any { it.isPending }) return@answered PlansFlow(current = plan, notice = localized(R.string.app_plans_pending))
        store.offers()?.let { PlansFlow(current = plan, offers = it) } ?: PlansFlow(current = plan, error = localized(R.string.app_plans_failed))
    }

    suspend fun buy(offer: StoreOffer): PlansFlow = answered {
        val token = try {
            cloud.preparePlanPurchase(account)
        } catch (error: RhobearAccountError) {
            return@answered look().copy(error = if (error.code == "pack_active") localized(R.string.app_plans_has_one) else planProblem(error))
        }
        when (val answer = store.buy(offer.productID, token)) {
            is StoreAnswer.Bought ->
                if (answer.purchase.isPending) PlansFlow(current = RhobearPlan(), notice = localized(R.string.app_plans_pending))
                else handIn(answer.purchase) ?: look()
            StoreAnswer.Cancelled -> look()
            StoreAnswer.Failed -> look().let { if (it.offers.isEmpty()) it else it.copy(error = localized(R.string.app_plans_failed)) }
        }
    }

    /** Gives a paid purchase to the cloud. Null when it is over (refunded or ended), so there is nothing to hand in. */
    private suspend fun handIn(purchase: StorePurchase): PlansFlow? {
        try {
            cloud.verifyPlanPurchase(account, purchase.token)
        } catch (error: RhobearAccountError) {
            return refused(error)
        }
        return PlansFlow(current = cloud.plan(account))
    }

    private suspend fun refused(error: RhobearAccountError): PlansFlow? =
        when (error.code) {
            // "purchase_not_found" is not one of these: a payment of a moment ago can look like that, and must not be sold again.
            "purchase_refunded", "purchase_not_active" -> null
            "purchase_pending" -> PlansFlow(current = RhobearPlan(), notice = localized(R.string.app_plans_pending))
            // Another plan was there first: Google gives this one's money back (store-plans.mjs), and the plan shows.
            "pack_active" -> PlansFlow(current = cloud.plan(account), notice = localized(R.string.app_plans_has_one))
            "purchase_other_account" -> PlansFlow(current = RhobearPlan(), error = localized(R.string.app_plans_other_account))
            else -> PlansFlow(current = RhobearPlan(), error = localized(R.string.app_plans_paid_not_open))
        }

    private suspend fun answered(work: suspend () -> PlansFlow): PlansFlow =
        try { work() } catch (error: RhobearAccountError) { PlansFlow(error = planProblem(error)) }
}

private fun planProblem(error: RhobearAccountError): String = when {
    error.isSignedOut -> localized(R.string.app_account_signed_out)
    error.code == "network" -> localized(R.string.app_account_offline)
    else -> localized(R.string.app_plans_failed)
}
