// OpenRho origin: new file, plans bought in the app through Google Play.
package ai.opencode.app

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.log.AppLog
import android.app.Activity
import android.app.Application
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClient.ProductType
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.lang.ref.WeakReference
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds

/** One plan as the store sells it to this person: their price in their currency, and the store's own line about it. */
data class StoreOffer(val productID: String, val price: String, val description: String = "") {
    /** The plan's name on the RHOBEAR account (`tokens_pro`), or null for a product this app doesn't know. */
    val plan: String? get() = PRODUCTS.entries.firstOrNull { it.value == productID }?.key

    companion object {
        /** The cloud's plans and their products (rhobear-builds cloud/src/billing/store-plans.mjs). */
        val PRODUCTS = linkedMapOf(
            "tokens_lite" to "ai.rhobear.openrho.lite",
            "tokens_pro" to "ai.rhobear.openrho.pro",
            "tokens_max" to "ai.rhobear.openrho.max",
        )
    }
}

/** A purchase on this phone's store account. [token] is the proof the cloud asks Google with: never log it. */
data class StorePurchase(val token: String, val isPending: Boolean) {
    override fun toString() = "StorePurchase(isPending=$isPending)"
}

sealed interface StoreAnswer {
    data class Bought(val purchase: StorePurchase) : StoreAnswer
    data object Cancelled : StoreAnswer
    data object Failed : StoreAnswer
}

/** The phone's own store. Nothing here opens a plan: only the cloud does, after asking Google itself. */
class StorePlansClient(
    /** The plans on sale, in our order; empty when the store sells none here, null when it didn't answer. */
    val offers: suspend () -> List<StoreOffer>?,
    /** Our plans this store account has now, paid or still waiting; null when the store didn't answer, which is not "none". */
    val owned: suspend () -> List<StorePurchase>?,
    /** Opens the store's sheet for a product, tied to the account's token, and waits for its answer. */
    val buy: suspend (productID: String, accountToken: String) -> StoreAnswer,
) {
    companion object Key : DependencyKey<StorePlansClient> {
        /** No store, until AppDependencies puts Google Play here. */
        override val liveValue = StorePlansClient(offers = { emptyList() }, owned = { emptyList() }, buy = { _, _ -> StoreAnswer.Failed })
        override val testValue = liveValue
    }
}

/** Long enough to add a card in Google's sheet. */
private const val SHEET_MINUTES = 15

/** For the questions without a sheet: longer than a slow connection, short enough that "Try again" comes. */
private const val ANSWER_SECONDS = 30

/** [StorePlansClient] on Google Play. Google's client is made on first use, so a build that sells nothing never connects. */
internal class PlayPlans(private val application: Application) {
    /** The screen Google's sheet opens over. */
    @Volatile var front: WeakReference<Activity>? = null

    private val connecting = Mutex()
    private val buying = Mutex()
    @Volatile private var answer: CompletableDeferred<StoreAnswer>? = null

    private val play: BillingClient by lazy {
        BillingClient.newBuilder(application)
            .setListener { result, purchases -> answer?.complete(answerTo(result, purchases)) }
            .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
            .enableAutoServiceReconnection()
            .build()
    }

    val client = StorePlansClient(
        offers = { details()?.mapNotNull(::offer) },
        owned = { owned() },
        buy = { product, token -> buying.withLock { buy(product, token) } },
    )

    private suspend fun connected(): Boolean = connecting.withLock {
        if (play.isReady) return true
        val done = CompletableDeferred<Boolean>()
        play.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(result: BillingResult) {
                if (result.responseCode != BillingResponseCode.OK) AppLog.app.info { "Google Play billing unavailable code=${result.responseCode}" }
                done.complete(result.responseCode == BillingResponseCode.OK)
            }
            // The client reconnects by itself for the next call; a first connection that drops is no answer.
            // Google Play gone while its sheet is open won't answer either: what is owned then decides (`buy`).
            override fun onBillingServiceDisconnected() {
                done.complete(false)
                answer?.complete(StoreAnswer.Failed)
            }
        })
        withTimeoutOrNull(ANSWER_SECONDS.seconds) { done.await() } ?: false
    }

    private suspend fun details(): List<ProductDetails>? {
        if (!connected()) return null
        val ids = StoreOffer.PRODUCTS.values.toList()
        val asked = ids.map { QueryProductDetailsParams.Product.newBuilder().setProductId(it).setProductType(ProductType.SUBS).build() }
        val done = CompletableDeferred<List<ProductDetails>?>()
        play.queryProductDetailsAsync(QueryProductDetailsParams.newBuilder().setProductList(asked).build()) { result, found ->
            done.complete(if (result.responseCode == BillingResponseCode.OK) found.productDetailsList else null)
        }
        return withTimeoutOrNull(ANSWER_SECONDS.seconds) { done.await() }?.sortedBy { ids.indexOf(it.productId) }
    }

    /** The plain monthly plan: no trial or discount is ours, and a base plan that doesn't renew monthly isn't sold with the app's copy. */
    private fun monthly(product: ProductDetails): ProductDetails.SubscriptionOfferDetails? =
        product.subscriptionOfferDetails?.firstOrNull { offer ->
            val phase = offer.pricingPhases.pricingPhaseList.singleOrNull() ?: return@firstOrNull false
            offer.offerId == null && phase.billingPeriod == "P1M" && phase.recurrenceMode == ProductDetails.RecurrenceMode.INFINITE_RECURRING
        }

    private fun offer(product: ProductDetails): StoreOffer? = monthly(product)?.let {
        StoreOffer(product.productId, it.pricingPhases.pricingPhaseList.single().formattedPrice, product.description)
    }

    private suspend fun owned(): List<StorePurchase>? {
        if (!connected()) return null
        val done = CompletableDeferred<List<StorePurchase>?>()
        play.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(ProductType.SUBS).build()) { result, purchases ->
            done.complete(if (result.responseCode == BillingResponseCode.OK) purchases.mapNotNull(::ours) else null)
        }
        return withTimeoutOrNull(ANSWER_SECONDS.seconds) { done.await() }
    }

    private suspend fun buy(productID: String, accountToken: String): StoreAnswer {
        val product = details()?.firstOrNull { it.productId == productID } ?: return StoreAnswer.Failed
        val plan = monthly(product) ?: return StoreAnswer.Failed
        val waiting = CompletableDeferred<StoreAnswer>()
        val order = BillingFlowParams.newBuilder()
            .setProductDetailsParamsList(
                listOf(BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(product).setOfferToken(plan.offerToken).build()),
            )
            .setObfuscatedAccountId(accountToken)
            .build()
        answer = waiting
        return try {
            val opened = withContext(Dispatchers.Main) { front?.get()?.takeIf { !it.isFinishing }?.let { play.launchBillingFlow(it, order) } }
            if (opened == null || opened.responseCode != BillingResponseCode.OK) return owns(opened) ?: StoreAnswer.Failed
            // Google always answers when its sheet closes. Should it ever not, the section must not stay stuck: what is owned decides.
            settled(waiting, SHEET_MINUTES.minutes) { owned() }
        } finally {
            answer = null
        }
    }

    /** "You already have this": bought before, and the cloud may not have heard. */
    private suspend fun owns(result: BillingResult?): StoreAnswer? =
        if (result?.responseCode != BillingResponseCode.ITEM_ALREADY_OWNED) null else owned()?.paidFirst()?.let(StoreAnswer::Bought)
}

/** A purchase of one of our plans, or null for anything else. */
internal fun ours(purchase: Purchase): StorePurchase? =
    if (purchase.products.none { it in StoreOffer.PRODUCTS.values }) null
    else StorePurchase(purchase.purchaseToken, isPending = purchase.purchaseState != Purchase.PurchaseState.PURCHASED)

/** The sheet's answer; when it failed or never came, what is [owned] decides, so a paid plan is handed in and not sold again. */
internal suspend fun settled(sheet: Deferred<StoreAnswer>, limit: Duration, owned: suspend () -> List<StorePurchase>?): StoreAnswer {
    val said = withTimeoutOrNull(limit) { sheet.await() } ?: StoreAnswer.Failed
    return if (said == StoreAnswer.Failed) owned()?.paidFirst()?.let(StoreAnswer::Bought) ?: said else said
}

/** The paid purchase before one still waiting: a paid plan is what opens now. */
internal fun List<StorePurchase>.paidFirst(): StorePurchase? = firstOrNull { !it.isPending } ?: firstOrNull()

/** What Google's sheet said when it closed. */
internal fun answerTo(result: BillingResult, purchases: List<Purchase>?): StoreAnswer = when (result.responseCode) {
    BillingResponseCode.OK -> purchases?.mapNotNull(::ours)?.paidFirst()?.let(StoreAnswer::Bought) ?: StoreAnswer.Failed
    BillingResponseCode.USER_CANCELED -> StoreAnswer.Cancelled
    else -> {
        AppLog.app.info { "Google Play purchase didn't finish code=${result.responseCode}" }
        StoreAnswer.Failed
    }
}
