// OpenRho origin: new file, plans bought in the app through Google Play.
package ai.opencode.app

import android.app.Application
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.Purchase
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Google's own answers as this app reads them (StorePlansClient.kt). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class PlayAnswersTests {
    /** As Google Play writes it: in its JSON 4 is a payment still waiting and anything else is paid; the package turns that into its own PENDING and PURCHASED. */
    private fun purchase(product: String, state: Int = 0) =
        Purchase("""{"productIds":["$product"],"purchaseToken":"token-1","purchaseState":$state,"purchaseTime":1}""", "")

    private fun result(code: Int) = BillingResult.newBuilder().setResponseCode(code).build()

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
    fun thePurchaseTokenIsNeverInALogLine() = assertFalse("token-1" in StoreAnswer.Bought(StorePurchase("token-1", false)).toString())
}
