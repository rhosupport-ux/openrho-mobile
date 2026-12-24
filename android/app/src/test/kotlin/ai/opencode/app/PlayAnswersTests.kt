// OpenRho origin: new file, plans bought in the app through Google Play.
package ai.opencode.app

import android.app.Application
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.minutes

/** Google's own answers as this app reads them (StorePlansClient.kt). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class PlayAnswersTests {
    /** As Google Play writes it: in its JSON 4 is a payment still waiting and anything else is paid; the package turns that into its own PENDING and PURCHASED. */
    private fun purchase(product: String, state: Int = 0, token: String = "token-1") =
        Purchase("""{"productIds":["$product"],"purchaseToken":"$token","purchaseState":$state,"purchaseTime":1}""", "")

    private fun result(code: Int) = BillingResult.newBuilder().setResponseCode(code).build()

    /** A subscription as Google Play describes it: one base plan, one pricing phase. */
    private fun details(period: String, recurrence: Int): ProductDetails {
        val json = """{"productId":"ai.rhobear.openrho.pro","type":"subs","title":"Pro","name":"Pro","description":"Pro plan","subscriptionOfferDetails":[{"basePlanId":"base","offerIdToken":"tok","pricingPhases":[{"billingPeriod":"$period","priceAmountMicros":12990000,"priceCurrencyCode":"USD","formattedPrice":"12.99","billingCycleCount":0,"recurrenceMode":$recurrence}]}]}"""
        val constructor = ProductDetails::class.java.getDeclaredConstructor(String::class.java)
        constructor.isAccessible = true
        return constructor.newInstance(json) as ProductDetails
    }

    /** `monthly()` is private: the rest of PlayPlans needs a live Play client. */
    private fun monthly(product: ProductDetails): ProductDetails.SubscriptionOfferDetails? {
        val plans = PlayPlans(RuntimeEnvironment.getApplication())
        val method = PlayPlans::class.java.getDeclaredMethod("monthly", ProductDetails::class.java)
        method.isAccessible = true
        return method.invoke(plans, product) as ProductDetails.SubscriptionOfferDetails?
    }

    @Test
    fun aPaidPlanIsBoughtAndAWaitingOneIsPending() {
        assertEquals(StorePurchase("token-1", isPending = false), ours(purchase("ai.rhobear.openrho.pro")))
        assertEquals(StorePurchase("token-1", isPending = true), ours(purchase("ai.rhobear.openrho.pro", state = 4)))
        assertNull("another product is not a plan", ours(purchase("ai.rhobear.openrho.other")))
    }

    @Test
    fun closingTheSheetIsNotAFailureAndAnythingElseWithoutAPurchaseIs() {
        val paid = listOf(purchase("ai.rhobear.openrho.lite"))
        assertEquals(StoreAnswer.Bought(StorePurchase("token-1", isPending = false)), answerTo(result(BillingResponseCode.OK), paid))
        assertEquals(StoreAnswer.Failed, answerTo(result(BillingResponseCode.OK), null))
        assertEquals(StoreAnswer.Cancelled, answerTo(result(BillingResponseCode.USER_CANCELED), null))
        for (code in listOf(BillingResponseCode.ERROR, BillingResponseCode.NETWORK_ERROR, BillingResponseCode.ITEM_ALREADY_OWNED)) {
            assertEquals(StoreAnswer.Failed, answerTo(result(code), null))
        }
    }

    @Test
    fun aSheetThatNeverAnswersLeavesItToWhatIsOwned() = runBlocking {
        val paid = StorePurchase("token-1", isPending = false)
        val waiting = StorePurchase("token-2", isPending = true)
        val silent = CompletableDeferred<StoreAnswer>()
        assertEquals(StoreAnswer.Bought(paid), settled(silent, 1.milliseconds) { listOf(paid) })
        assertEquals(StoreAnswer.Bought(waiting), settled(silent, 1.milliseconds) { listOf(waiting) })
        assertEquals(StoreAnswer.Failed, settled(silent, 1.milliseconds) { emptyList() })
        assertEquals(StoreAnswer.Failed, settled(silent, 1.milliseconds) { null })
        assertEquals(StoreAnswer.Bought(paid), settled(CompletableDeferred(StoreAnswer.Failed), 1.minutes) { listOf(paid) })
        assertEquals("closed by the person: nothing else is asked", StoreAnswer.Cancelled, settled(CompletableDeferred(StoreAnswer.Cancelled), 1.minutes) { error("asked") })
    }

    @Test
    fun aPaidPurchaseIsChosenBeforeOneStillWaiting() = runBlocking {
        val paid = StorePurchase("token-1", isPending = false)
        val waiting = StorePurchase("token-2", isPending = true)
        val silent = CompletableDeferred<StoreAnswer>()
        assertEquals(StoreAnswer.Bought(paid), settled(silent, 1.milliseconds) { listOf(waiting, paid) })
    }

    @Test
    fun theSheetsAnswerTakesThePaidPurchaseBeforeAWaitingOne() {
        val waiting = purchase("ai.rhobear.openrho.pro", state = 4, token = "token-2")
        val paid = purchase("ai.rhobear.openrho.lite")
        assertEquals(StoreAnswer.Bought(StorePurchase("token-1", isPending = false)), answerTo(result(BillingResponseCode.OK), listOf(waiting, paid)))
    }

    @Test
    fun onlyAMonthlyRenewingBasePlanIsSold() {
        assertNotNull(monthly(details("P1M", ProductDetails.RecurrenceMode.INFINITE_RECURRING)))
        assertNull("a yearly base plan is not a monthly plan", monthly(details("P1Y", ProductDetails.RecurrenceMode.INFINITE_RECURRING)))
        assertNull("a prepaid base plan does not renew", monthly(details("P1M", ProductDetails.RecurrenceMode.FINITE_RECURRING)))
    }

    @Test
    fun thePurchaseTokenIsNeverInALogLine() = assertFalse("token-1" in StoreAnswer.Bought(StorePurchase("token-1", false)).toString())
}
