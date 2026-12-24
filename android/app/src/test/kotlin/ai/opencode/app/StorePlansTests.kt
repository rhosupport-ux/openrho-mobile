// OpenRho origin: new file, plans bought in the app through Google Play.
package ai.opencode.app

import ai.opencode.core.features.LaunchFeatures
import ai.opencode.core.sharing.shared
import ai.opencode.core.strings.localized
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.rhobear.CancelReason
import ai.opencode.server.rhobear.RhobearAccount
import ai.opencode.server.rhobear.RhobearAccountClient
import ai.opencode.server.rhobear.RhobearPlan
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import android.app.Application
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.jsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.util.concurrent.CountDownLatch

/** The plan on the account and buying one (AppFeaturePlans.kt), against a fake cloud and a fake store. */
class StorePlansTests {
    @get:Rule val isolation = TestIsolationRule()

    private val shared = AppTestShared()
    private val account = RhobearAccount("rho_session_1", "me@example.com", "google")
    private val none = """{"active":false,"credits":null}"""
    private fun plan(channel: String, renews: Boolean = true) =
        """{"active":true,"plan":"tokens_pro","label":"Pro","channel":"$channel","credits":{"granted":9000,"spent":1500,"left":7500,"periodEnd":"2027-01-22T10:00:00.000Z","renews":$renews}}"""

    private val status = Locked(none)
    private val prepare = Locked<Reply>(Reply.Json(200, """{"accountToken":"tok-1","products":{"tokens_lite":"ai.rhobear.openrho.lite","tokens_pro":"ai.rhobear.openrho.pro","tokens_max":"ai.rhobear.openrho.max"}}"""))
    private val verify = Locked<Reply>(Reply.Json(200, """{"active":true}"""))
    /** One answer for one purchase token, when a test hands in more than one. */
    private val verifyFor = Locked<(String) -> Reply?>({ null })
    private val cloud = WireFixture { request ->
        when (request.route) {
            "GET /v1/plans/status" -> {
                onStatus.value()
                when (val now = status.value) {
                    "offline" -> Reply.Failure(-1009)
                    "down" -> Reply.Json(503, "{}")
                    "out" -> Reply.Json(401, """{"error":"unauthorized"}""")
                    else -> Reply.Json(200, now)
                }
            }
            "POST /v1/plans/store/prepare" -> prepare.value
            "POST /v1/plans/store/verify" -> {
                val token = request.json()["purchaseToken"]?.jsonPrimitive?.content.orEmpty()
                (verifyFor.value(token) ?: verify.value).also { onVerify.value() }.also { if (it == Reply.Json(200, """{"active":true}""")) status.update { plan("google") } }
            }
            else -> Reply.Json(200, """{"ok":true}""")
        }
    }

    private val sells = Locked(true)
    private val offers = listOf(
        StoreOffer("ai.rhobear.openrho.lite", "$12.99"),
        StoreOffer("ai.rhobear.openrho.pro", "$31.99"),
        StoreOffer("ai.rhobear.openrho.max", "$74.99"),
    )
    private val owned = Locked<List<StorePurchase>?>(emptyList())
    private val sheet = Locked<StoreAnswer>(StoreAnswer.Bought(StorePurchase("token-1", isPending = false)))
    private val onStatus = Locked<() -> Unit>({})
    private val onVerify = Locked<() -> Unit>({})
    /** What happens elsewhere while the store's sheet is open. */
    private val onSheet = Locked<suspend () -> Unit>({})
    private val bought = Locked<List<Pair<String, String>>>(emptyList())

    @Before fun open() {
        LaunchFeatures.storePlans = true
        shared.run { shared(ServerSharedKeys.rhobearAccount).set(account) }
    }

    @After fun close() {
        LaunchFeatures.storePlans = false
        cloud.close()
    }

    private fun store(effects: kotlinx.coroutines.CoroutineScope) = shared.appStore(shared.appState(), effects) {
        this[RhobearAccountClient] = RhobearAccountClient(baseURL = cloud.url)
        this[StorePlansClient] = StorePlansClient(
            offers = { offers.takeIf { sells.value } },
            owned = { owned.value },
            buy = { product, token -> bought.update { it + (product to token) }; onSheet.value(); sheet.value },
        )
    }.apply { exhaustive = false }

    private fun plans(action: PlansAction) = AppFeature.Action.Plans(action)
    private fun calls(route: String) = cloud.requests.filter { it.route == route }
    private fun verified() = calls("POST /v1/plans/store/verify").map { it.json()["purchaseToken"]?.jsonPrimitive?.content }

    private fun check(answers: Int = 1, act: PlansAction = PlansAction.Requested, then: suspend (PlansFlow) -> Unit) = runBlocking {
        val effects = detachedScope(coroutineContext)
        val store = store(effects)
        store.send(plans(PlansAction.Requested))
        store.receiveCase<AppFeature.Action.Plans>()
        if (act != PlansAction.Requested) {
            store.send(plans(act))
            repeat(answers) { store.receiveCase<AppFeature.Action.Plans>() }
        }
        then(store.state.plans)
        effects.skipInFlightEffects()
    }

    @Test fun aReasonIsHandedOnAndARefusalOfItIsNotTheirs() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val store = store(effects)
        store.send(plans(PlansAction.ReasonGiven(emptyList())))
        store.send(plans(PlansAction.ReasonGiven(listOf(CancelReason.Costs, CancelReason.Once))))
        store.finish()
        assertEquals(listOf("""{"why":["costs","once"]}"""), calls("POST /v1/billing/plan/tokens/why").map { it.bodyText })
        assertNull(store.state.plans.error)
        effects.skipInFlightEffects()
    }

    @Test
    fun switchedOffNothingIsAskedAndNothingIsShown() {
        LaunchFeatures.storePlans = false
        runBlocking {
            val effects = detachedScope(coroutineContext)
            val store = store(effects)
            store.send(plans(PlansAction.Requested))
            assertEquals(PlansFlow(), store.state.plans)
            assertTrue(cloud.requests.isEmpty())
            effects.skipInFlightEffects()
        }
    }

    @Test
    fun withoutAPlanTheThreePlansShowTheStoresOwnPrices() = check { flow ->
        assertEquals(listOf("tokens_lite" to "$12.99", "tokens_pro" to "$31.99", "tokens_max" to "$74.99"), flow.offers.map { it.plan to it.price })
        assertFalse(flow.current!!.active)
    }

    @Test
    fun aWebPlanIsShownAndNothingIsForSale() {
        status.update { plan("web") }
        check { flow ->
            assertEquals("Pro", flow.current?.label)
            assertEquals("web", flow.current?.channel)
            assertEquals(7500.0, flow.current?.credits?.left)
            assertTrue("no second plan is ever offered", flow.offers.isEmpty())
        }
    }

    @Test
    fun buyingAsksTheCloudFirstThenTheStoreThenOpensThePlan() = check(act = PlansAction.BuyTapped("tokens_pro")) { flow ->
        assertEquals("the purchase carries the account it is for", listOf("ai.rhobear.openrho.pro" to "tok-1"), bought.value)
        val sent = calls("POST /v1/plans/store/verify").single().json()
        assertEquals("google", sent["store"]?.jsonPrimitive?.content)
        assertEquals("token-1", sent["purchaseToken"]?.jsonPrimitive?.content)
        assertEquals("google", flow.current?.channel)
        assertTrue(flow.offers.isEmpty())
        assertNull(flow.buying)
        assertNull(flow.error)
    }

    @Test
    fun aPlanBoughtOnTheWebMeanwhileStopsThePurchaseBeforeTheStoresSheet() {
        prepare.update { Reply.Json(409, """{"error":"pack_active"}""") }
        check(act = PlansAction.BuyTapped("tokens_lite")) { flow ->
            assertTrue("the store's sheet never opened", bought.value.isEmpty())
            assertEquals(localized(R.string.app_plans_has_one), flow.error)
            assertTrue("nothing is offered while the account has a plan", flow.offers.isEmpty())
            assertNull(flow.buying)
        }
    }

    @Test
    fun closingTheStoresSheetIsNotAnError() {
        sheet.update { StoreAnswer.Cancelled }
        check(act = PlansAction.BuyTapped("tokens_lite")) { flow ->
            assertNull(flow.error)
            assertNull(flow.buying)
            assertTrue(calls("POST /v1/plans/store/verify").isEmpty())
        }
    }

    @Test
    fun aPaymentStillWaitingSaysSoAndOpensNothing() {
        sheet.update { StoreAnswer.Bought(StorePurchase("token-1", isPending = true)) }
        check(act = PlansAction.BuyTapped("tokens_lite")) { flow ->
            assertEquals(localized(R.string.app_plans_pending), flow.notice)
            assertTrue(calls("POST /v1/plans/store/verify").isEmpty())
        }
    }

    @Test
    fun aPaidPlanTheCloudHasNotHeardOfIsHandedInWhenTheScreenOpens() {
        owned.update { listOf(StorePurchase("token-9", isPending = false)) }
        check { flow ->
            assertEquals("token-9", calls("POST /v1/plans/store/verify").single().json()["purchaseToken"]?.jsonPrimitive?.content)
            assertEquals("google", flow.current?.channel)
        }
    }

    @Test
    fun aPaidPlanOfAnotherAccountIsNamedAndSellsNothing() {
        owned.update { listOf(StorePurchase("token-9", isPending = false)) }
        verify.update { Reply.Json(409, """{"error":"purchase_other_account"}""") }
        check { flow ->
            assertEquals(localized(R.string.app_plans_other_account), flow.error)
            assertTrue("a second plan on the same Google account would replace the first", flow.offers.isEmpty())
        }
    }

    @Test
    fun paidButTheCloudCannotBeReachedSaysThePlanIsSafe() {
        verify.update { Reply.Json(503, """{"error":"store_unavailable"}""") }
        check(act = PlansAction.BuyTapped("tokens_lite")) { flow ->
            assertEquals(localized(R.string.app_plans_paid_not_open), flow.error)
            assertTrue("never offered again while a paid one waits", flow.offers.isEmpty())
        }
    }

    @Test
    fun aPaidPlanTheStoreCannotFindYetIsNeverSoldAgain() {
        verify.update { Reply.Json(404, """{"error":"purchase_not_found"}""") }
        check { flow -> assertEquals(3, flow.offers.size) }
        owned.update { listOf(StorePurchase("token-9", isPending = false)) }
        check { flow ->
            assertTrue(flow.offers.isEmpty())
            assertEquals(localized(R.string.app_plans_paid_not_open), flow.error)
        }
        owned.update { emptyList() }
        check(act = PlansAction.BuyTapped("tokens_pro")) { flow ->
            assertTrue(flow.offers.isEmpty())
            assertEquals(localized(R.string.app_plans_paid_not_open), flow.error)
        }
    }

    @Test
    fun aRefundedPlanDoesNotHideAPaidOne() {
        verify.update { Reply.Json(409, """{"error":"purchase_refunded"}""") }
        owned.update { listOf(StorePurchase("token-old", isPending = false), StorePurchase("token-new", isPending = false)) }
        check { flow ->
            assertEquals(listOf("token-old", "token-new"), verified())
            assertEquals(3, flow.offers.size)
        }
    }

    @Test
    fun everyPaidPurchaseIsHandedIn() {
        owned.update { listOf(StorePurchase("token-1", isPending = false), StorePurchase("token-2", isPending = false)) }
        // The second plan is refused once the first is open, as the cloud does.
        verifyFor.update { { token -> if (token == "token-2") Reply.Json(409, """{"error":"pack_active"}""") else null } }
        check { flow ->
            assertEquals(listOf("token-1", "token-2"), verified())
            assertEquals("google", flow.current?.channel)
            assertTrue(flow.offers.isEmpty())
        }
    }

    @Test
    fun aPurchaseTheCloudCannotFindDoesNotHideAPaidOne() {
        owned.update { listOf(StorePurchase("token-old", isPending = false), StorePurchase("token-new", isPending = false)) }
        verifyFor.update { { token -> if (token == "token-old") Reply.Json(404, """{"error":"purchase_not_found"}""") else null } }
        check { flow ->
            assertEquals(listOf("token-old", "token-new"), verified())
            assertEquals("google", flow.current?.channel)
            assertNull(flow.error)
        }
    }

    @Test
    fun anOpenPlanStillHandsInASecondPaidPurchase() {
        status.update { plan("google") }
        owned.update { listOf(StorePurchase("token-9", isPending = false)) }
        check { flow ->
            assertEquals(listOf("token-9"), verified())
            assertEquals("google", flow.current?.channel)
            assertTrue(flow.offers.isEmpty())
        }
    }

    @Test
    fun aPaidPlanWhoseStatusIsNotThereYetSaysItIsOpening() {
        // Verify takes the payment, then the plan status still says none.
        verify.update { Reply.Json(200, """{"active":true} """) }
        check(act = PlansAction.BuyTapped("tokens_pro")) { flow ->
            assertEquals(localized(R.string.app_plans_paid_not_open), flow.error)
            assertTrue("never sold twice while the cloud catches up", flow.offers.isEmpty())
        }
    }

    @Test
    fun aStoreThatDoesNotSayWhatIsOwnedSellsNothing() {
        owned.update { null }
        check { flow ->
            assertTrue(flow.offers.isEmpty())
            assertEquals(localized(R.string.app_plans_failed), flow.error)
        }
    }

    @Test
    fun aStoreThatDoesNotAnswerSaysSoInsteadOfVanishing() {
        sells.update { false }
        check { flow -> assertEquals(localized(R.string.app_plans_failed), flow.error) }
    }

    @Test
    fun aPurchaseTheStoreCouldNotFinishKeepsThePlansAndSaysSo() {
        sheet.update { StoreAnswer.Failed }
        check(act = PlansAction.BuyTapped("tokens_pro")) { flow ->
            assertEquals(3, flow.offers.size)
            assertEquals(localized(R.string.app_plans_failed), flow.error)
            assertNull(flow.buying)
        }
    }

    @Test
    fun aPlanThatWasThereFirstIsShownWhenThePurchaseIsHandedIn() {
        verify.update { Reply.Json(409, """{"error":"pack_active"}""") }
        val first = runBlocking {
            val effects = detachedScope(coroutineContext)
            val store = store(effects)
            store.send(plans(PlansAction.Requested))
            store.receiveCase<AppFeature.Action.Plans>()
            onSheet.update { { status.update { plan("web") } } }
            store.send(plans(PlansAction.BuyTapped("tokens_pro")))
            store.receiveCase<AppFeature.Action.Plans>()
            effects.skipInFlightEffects()
            store.state.plans
        }
        assertEquals("web", first.current?.channel)
        assertEquals(localized(R.string.app_plans_has_one), first.notice)
        assertTrue(first.offers.isEmpty())
    }

    @Test
    fun anOpenedPlanTheCloudCannotShowYetIsNotCalledUnopened() {
        owned.update { listOf(StorePurchase("token-9", isPending = false)) }
        // The cloud takes the purchase, then doesn't answer the question about the plan.
        val first = Locked(true)
        verify.update { Reply.Json(200, """{"active":true} """) }
        onVerify.update { { if (first.value) status.update { "down" }; first.update { false } } }
        check { flow ->
            assertEquals(localized(R.string.app_plans_failed), flow.error)
            assertTrue(flow.offers.isEmpty())
        }
    }

    @Test
    fun anAnswerForAnotherAccountIsDroppedAndASecondQuestionWaits() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val store = store(effects)
        store.send(plans(PlansAction.Loaded(RhobearAccount("rho_session_2", "other@example.com"), PlansFlow(offers = offers))))
        assertEquals(PlansFlow(), store.state.plans)
        val answered = CountDownLatch(1)
        onStatus.update { { answered.await() } }
        store.send(plans(PlansAction.Requested))
        store.send(plans(PlansAction.Requested))
        answered.countDown()
        store.receiveCase<AppFeature.Action.Plans>()
        assertEquals("asked once", 1, calls("GET /v1/plans/status").size)
        // The sheet stays open until every tap below has been sent.
        val closed = CompletableDeferred<Unit>()
        onSheet.update { { closed.await() } }
        store.send(plans(PlansAction.BuyTapped("tokens_pro")))
        store.send(plans(PlansAction.BuyTapped("tokens_max")))
        store.send(plans(PlansAction.Requested))
        assertEquals("tokens_pro", store.state.plans.buying)
        closed.complete(Unit)
        store.receiveCase<AppFeature.Action.Plans>()
        assertEquals("one sheet", 1, bought.value.size)
        effects.skipInFlightEffects()
    }

    @Test
    fun aPaymentStillWaitingSellsNothingWhenTheScreenOpensAgain() {
        owned.update { listOf(StorePurchase("token-9", isPending = true)) }
        check { flow ->
            assertEquals(localized(R.string.app_plans_pending), flow.notice)
            assertTrue(flow.offers.isEmpty())
            assertTrue(calls("POST /v1/plans/store/verify").isEmpty())
        }
    }

    @Test
    fun anEndedSignInAndNoConnectionSayWhichItIs() {
        status.update { "out" }
        check { flow -> assertEquals(localized(R.string.app_account_signed_out), flow.error) }
        status.update { "offline" }
        check { flow -> assertEquals(localized(R.string.app_account_offline), flow.error) }
    }

    @Test
    fun signingOutForgetsThePlan() = runBlocking {
        status.update { plan("google") }
        val effects = detachedScope(coroutineContext)
        val store = store(effects)
        store.send(plans(PlansAction.Requested))
        store.receiveCase<AppFeature.Action.Plans>()
        assertEquals("Pro", store.state.plans.current?.label)
        store.send(AppFeature.Action.Account(AccountAction.SignOutTapped))
        store.receiveCase<AppFeature.Action.Account>()
        assertEquals(PlansFlow(), store.state.plans)
        effects.skipInFlightEffects()
    }

    @Test
    fun whatWasDoneIsSaidInTheCloudsOwnCounts() {
        val usage = RhobearPlan.Usage(used = listOf(RhobearPlan.Usage.Item(12, "pictures"), RhobearPlan.Usage.Item(1, "answer from a model"), RhobearPlan.Usage.Item(0, "searches")))
        assertEquals(listOf("12 pictures", "1 answer from a model"), usage.lines)
    }
}

/** The plan on You. Its day is written the way the phone writes days. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class YourPlanTests {
    @Test
    fun youSaysWhenAPlanRenewsAndOnlyAfterTheStoreThatItEnds() {
        fun plan(channel: String, renews: Boolean = true) =
            RhobearPlan(active = true, plan = "tokens_pro", label = "Pro", channel = channel, credits = RhobearPlan.Credits(1.0, 1.0, "2027-01-14T12:00:00.000Z", renews))
        assertTrue(plan("google").onYou().canCancel)
        assertEquals(localized(R.string.app_plans_you_google), plan("google").onYou().note)
        assertFalse(plan("web").onYou().canCancel)
        assertNull(plan("web").onYou().note)
        val ends = plan("google", renews = false).onYou()
        assertFalse(ends.canCancel)
        assertEquals("Ends January 14", ends.line)
        assertEquals("Your plan ends on January 14. You keep everything until then.", ends.note)
    }
}
