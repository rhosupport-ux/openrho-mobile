package ai.opencode.app

import ai.opencode.core.testing.asFirstPlayRelease
import ai.opencode.core.sharing.shared
import android.app.Application
import android.content.Intent
import android.net.Uri
import ai.opencode.core.strings.localized
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.media.OpenURLClient
import ai.opencode.feature.system.SessionDirectory
import ai.opencode.feature.system.SystemAction
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.rhobear.RhobearAccount
import ai.opencode.server.rhobear.RhobearAccountClient
import ai.opencode.server.rhobear.RhobearAccountError
import ai.opencode.server.rhobear.RhobearMachine
import ai.opencode.server.rhobear.RhobearPendingSignIn
import ai.opencode.server.testing.WireFixture
import ai.opencode.server.testing.WireFixture.Reply
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.jsonPrimitive
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** "Sign in with RHOBEAR" and "Your servers" (AppFeatureAccount.kt) against a fake cloud, on real time: the fake answers over a real socket. */
class AccountSignInTests {
    @get:Rule val isolation = TestIsolationRule()

    private val shared = AppTestShared()
    private val opened = Locked<List<String>>(emptyList())
    private val machinesJson = """{"machines":[{"id":"m1","name":"Studio","os":"linux","online":true},{"id":"m2","name":"Laptop","online":false}]}"""
    private val cloud = WireFixture { request ->
        when (request.route) {
            "POST /v1/auth/rhobear/start" -> Reply.Json(200, """{"handoff":"rho_app_hand_openrho.h1","secret":"rho_app_secret_s1","method":"apple","url":"https://auth.example/apple"}""")
            "POST /v1/auth/rhobear/finish" -> Reply.Json(200, """{"accessToken":"rho_session_1","accountId":"acc_1","signedInWith":"apple","email":"me@example.com"}""")
            "GET /v1/machines" -> Reply.Json(200, machinesJson)
            "GET /v1/inference/credit" -> Reply.Json(200, """{"balanceUsd":4.2}""")
            else -> Reply.Json(200, """{"ok":true}""")
        }
    }

    @After fun closeCloud() = cloud.close()

    private fun store(
        state: AppFeature.State,
        effects: kotlinx.coroutines.CoroutineScope,
        shared: AppTestShared = this.shared,
        hasBrowser: Boolean = true,
    ) = shared.appStore(state, effects) {
        this[RhobearAccountClient] = RhobearAccountClient(baseURL = cloud.url)
        this[OpenURLClient] = OpenURLClient(open = { error("only the in-app browser signs in") }, openInBrowser = { url -> opened.update { it + url }; hasBrowser })
    }.apply { exhaustive = false }

    private fun account(action: AccountAction) = AppFeature.Action.Account(action)
    private fun waitingOn(pending: RhobearPendingSignIn) = shared.appState().apply { pendingSignIn.set(pending) }
    private val savedAccount get() = shared.run { shared(ServerSharedKeys.rhobearAccount).value }

    @Test
    fun signingInOpensTheBrowserFinishesOnTheWayBackAndListsYourServers() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val store = store(shared.appState(), effects)
        store.send(account(AccountAction.SignInTapped("apple")))
        store.receiveCase<AppFeature.Action.Account>()
        store.receiveCase<AppFeature.Action.Account>()
        assertEquals(listOf("https://auth.example/apple"), opened.value)
        assertEquals("apple", store.state.pendingSignIn.value?.method)
        assertFalse("the secret never shows in a log line", store.state.pendingSignIn.value.toString().contains("rho_app_secret"))

        store.send(account(AccountAction.BrowserReturned("openrho://auth/done?handoff=rho_app_hand_openrho.h1&code=rho_app_code_c1")))
        store.receiveCase<AppFeature.Action.Account>() // finished
        store.receiveCase<AppFeature.Action.Account>() // machines requested
        store.receiveCase<AppFeature.Action.Account>() // machines loaded
        assertEquals(RhobearAccount("rho_session_1", "me@example.com", "apple"), savedAccount)
        val finish = cloud.requests.single { it.route == "POST /v1/auth/rhobear/finish" }.json()
        assertEquals("the start's secret proves this phone started it", "rho_app_secret_s1", finish["secret"]?.jsonPrimitive?.content)
        assertEquals(listOf("Studio" to true, "Laptop" to false), store.state.account.machines?.map { it.name to it.online })
        assertNull(store.state.pendingSignIn.value)
        assertNull(store.state.account.error)
        effects.skipInFlightEffects()
    }

    @Test
    fun creditBelongsToTheAccountThatAsked() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val me = RhobearAccount("rho_session_1", "me@example.com", "apple")
        val store = store(shared.appState().apply { rhobearAccount.set(me) }, effects)
        store.send(account(AccountAction.CreditRequested))
        store.receiveCase<AppFeature.Action.Account>()
        assertEquals(4.2, store.state.account.credit?.getOrNull())

        store.send(account(AccountAction.CreditLoaded(me.copy(token = "someone_else"), Result.success(99.0))))
        assertEquals("another account's answer changes nothing", 4.2, store.state.account.credit?.getOrNull())

        store.send(account(AccountAction.CreditLoaded(me, Result.failure(RhobearAccountError("network", 0)))))
        assertTrue("the old number doesn't stay", store.state.account.credit?.isFailure == true)
        effects.skipInFlightEffects()
    }

    @Test
    fun theSheetShowsOnlyWhatTheCloudOffersAndNothingOffline() = runBlocking {
        val offering = WireFixture { Reply.Json(200, """{"enabled":true,"methods":["google","email"]}""") }
        try {
            val effects = detachedScope(coroutineContext)
            val store = shared.appStore(shared.appState(), effects) {
                this[RhobearAccountClient] = RhobearAccountClient(baseURL = offering.url)
            }.apply { exhaustive = false }
            store.send(account(AccountAction.OptionsRequested))
            store.receiveCase<AppFeature.Action.Account>()
            assertEquals(listOf("google", "email"), store.state.account.methods)
            store.send(account(AccountAction.OptionsLoaded(Result.failure(java.io.IOException("offline")))))
            assertEquals(emptyList<String>(), store.state.account.methods)
            effects.skipInFlightEffects()
        } finally {
            offering.close()
        }
    }

    /** Android may end the app while the person looks for the emailed link: the link still signs this phone in. */
    @Test
    fun anEmailedLinkSignsInAfterTheAppWasClosed() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val before = store(shared.appState(), effects)
        before.send(account(AccountAction.SignInTapped("email", "me@example.com")))
        before.receiveCase<AppFeature.Action.Account>()

        val restarted = shared.reopened()
        val after = store(restarted.appState(), effects, restarted)
        assertNull(after.state.account.emailSentTo)
        assertEquals(RhobearPendingSignIn("rho_app_hand_openrho.h1", "rho_app_secret_s1", "email"), after.state.pendingSignIn.value)
        after.send(account(AccountAction.BrowserReturned("openrho://auth/done?handoff=rho_app_hand_openrho.h1&code=c")))
        after.receiveCase<AppFeature.Action.Account>()
        assertEquals(RhobearAccount("rho_session_1", "me@example.com", "apple"), after.state.rhobearAccount.value)
        assertNull(after.state.pendingSignIn.value)
        assertNull(after.state.account.error)
        assertNull("nor after the next start", restarted.reopened().appState().pendingSignIn.value)
        effects.skipInFlightEffects()
    }

    @Test
    fun withoutABrowserNothingIsLeftWaiting() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val store = store(shared.appState(), effects, hasBrowser = false)
        store.send(account(AccountAction.SignInTapped("apple")))
        store.receiveCase<AppFeature.Action.Account>()
        store.receiveCase<AppFeature.Action.Account>()
        assertEquals(store.withDependencies { localized(R.string.app_account_no_browser) }, store.state.account.error)
        assertNull(shared.reopened().appState().pendingSignIn.value)
        effects.skipInFlightEffects()
    }

    @Test
    fun aLinkThisPhoneDidntStartCantFinish() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val store = store(shared.appState(), effects)
        store.send(account(AccountAction.BrowserReturned("openrho://auth/done?handoff=someone_else&code=c")))
        assertEquals(store.withDependencies { localized(R.string.app_account_other_sign_in) }, store.state.account.error)
        assertTrue("nothing reached the cloud", cloud.requests.isEmpty())
        assertNull(savedAccount)
        effects.skipInFlightEffects()
    }

    @Test
    fun aSignInThatExpiredInTheBrowserSaysSo() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val pending = RhobearPendingSignIn("h1", "s1", "google")
        val store = store(waitingOn(pending), effects)
        store.send(account(AccountAction.BrowserReturned("openrho://auth/done?handoff=h1&error=expired")))
        assertEquals(store.withDependencies { localized(R.string.app_account_expired) }, store.state.account.error)
        assertNull(store.state.pendingSignIn.value)
        effects.skipInFlightEffects()
    }

    @Test
    fun aStrayFailureLinkLeavesTheSignInThisPhoneIsWaitingOn() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val pending = RhobearPendingSignIn("h1", "s1", "apple")
        val store = store(waitingOn(pending), effects)
        for (link in listOf("openrho://auth/done?handoff=someone_else&error=expired", "openrho://auth/done?error=not_signed_in")) {
            store.send(account(AccountAction.BrowserReturned(link)))
            assertEquals(link, pending, store.state.pendingSignIn.value)
            assertNull(link, store.state.account.error)
        }
        effects.skipInFlightEffects()
    }

    @Test
    fun anEmailedLinkWaitsWithoutOpeningABrowser() = runBlocking {
        val emailCloud = WireFixture { Reply.Json(200, """{"handoff":"h2","secret":"s2","method":"email","sent":true}""") }
        try {
            val effects = detachedScope(coroutineContext)
            val store = shared.appStore(shared.appState(), effects) {
                this[RhobearAccountClient] = RhobearAccountClient(baseURL = emailCloud.url)
                this[OpenURLClient] = OpenURLClient(open = { error("no browser for an email link") })
            }.apply { exhaustive = false }
            store.send(account(AccountAction.SignInTapped("email", "me@example.com")))
            store.receiveCase<AppFeature.Action.Account>()
            assertEquals("me@example.com", store.state.account.emailSentTo)
            assertEquals("h2", store.state.pendingSignIn.value?.handoff)
            assertFalse(store.state.account.isWorking)
            effects.skipInFlightEffects()
        } finally {
            emailCloud.close()
        }
    }

    @Test
    fun aServerFromYourServersConnectsThroughTheRelayWithTheSession() = runBlocking {
        val effects = detachedScope(coroutineContext)
        shared.run { shared(ServerSharedKeys.rhobearAccount).set(RhobearAccount("rho_session_1")) }
        val store = store(shared.appState(), effects)
        store.send(account(AccountAction.MachineTapped(RhobearMachine(id = "m1", name = "Studio", online = true))))
        val server = store.state.connectionAttempt?.server
        assertEquals("${cloud.url.trimEnd('/')}/v1/machines/m1/c", server?.url)
        assertEquals("Studio", server?.name)
        assertTrue(server != null && RhobearAccountClient.isSignedInServer(server))
        effects.skipInFlightEffects()
    }

    private fun savedComputer(machine: String = "m1") =
        RhobearAccountClient(baseURL = cloud.url).server(RhobearMachine(id = machine, name = "Studio"), RhobearAccount("any"))

    /** The link as the computer writes it: its key is made with the user `opencode`. */
    private fun chatLink(machine: String = "m1") =
        SystemAction(SessionDirectory.serverKey("opencode|${savedComputer(machine).url}"), SystemAction.Destination.Session("ses_linked"))

    /** The same chat under the phone's own name for that computer. */
    private fun waitingChat() = chatLink().copy(serverKey = SessionDirectory.serverKey(savedComputer().persistenceID))

    @Test
    fun theComputersOwnKeyFindsIt() {
        val server = RhobearAccountClient(baseURL = "https://api.rhobear.ai").server(RhobearMachine(id = "m1", name = ""), RhobearAccount("any"))
        assertTrue("sha256 of opencode|https://api.rhobear.ai/v1/machines/m1/c", server.isNamed("cc4c42e01636"))
        assertTrue(server.isNamed(SessionDirectory.serverKey(server.persistenceID)))
        assertFalse("the same words for another computer", server.isNamed("1d098243ba77"))
        val paired = OpenCodeServer(url = "http://studio.local:4096", username = "", password = "")
        assertFalse("only a computer of the account", paired.isNamed(SessionDirectory.serverKey("opencode|http://studio.local:4096")))
    }

    @Test
    fun aLinkOpensItsChatOnASavedComputer() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val store = store(shared.appState().apply { savedServers.set(listOf(savedComputer())) }, effects)
        store.send(AppFeature.Action.SystemActionReceived(chatLink()))
        assertEquals(savedComputer().url, store.state.connectionAttempt?.server?.url)
        assertEquals(waitingChat(), store.state.pendingSystemAction)
        assertNull(store.state.systemActionError)
        effects.skipInFlightEffects()
    }

    @Test
    fun aLinkOpensItsChatOnAComputerOnlyTheAccountKnows() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val store = store(shared.appState().apply { rhobearAccount.set(RhobearAccount("rho_session_1")) }, effects)
        store.send(AppFeature.Action.PairingCodeScanned("openrho://session/ses_linked?server=${chatLink().serverKey}"))
        store.receive(AppFeature.Action.SystemActionReceived(chatLink()))
        store.receiveCase<AppFeature.Action.Account>() // machines requested
        store.receiveCase<AppFeature.Action.Account>() // machines loaded
        assertEquals("${cloud.url.trimEnd('/')}/v1/machines/m1/c", store.state.connectionAttempt?.server?.url)
        assertEquals("the chat opens once its list is there", waitingChat(), store.state.pendingSystemAction)
        assertNull(store.state.chatLink)
        assertNull(store.state.systemActionError)
        effects.skipInFlightEffects()
    }

    @Test
    fun aLinkWaitsForTheSignInAndIsForgottenWithTheSheet() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val store = store(waitingOn(RhobearPendingSignIn("rho_app_hand_openrho.h1", "rho_app_secret_s1", "apple")), effects)
        store.send(AppFeature.Action.SystemActionReceived(chatLink()))
        store.receiveCase<AppFeature.Action.Account>() // opened
        assertTrue(store.state.account.isPresented)
        assertNull("nobody was signed in, so no sign-in has ended", store.state.account.error)
        store.send(account(AccountAction.BrowserReturned("openrho://auth/done?handoff=rho_app_hand_openrho.h1&code=rho_app_code_c1")))
        repeat(3) { store.receiveCase<AppFeature.Action.Account>() } // finished, machines requested, machines loaded
        assertFalse(store.state.account.isPresented)
        assertEquals("Studio", store.state.connectionAttempt?.server?.name)
        assertEquals(waitingChat(), store.state.pendingSystemAction)

        val closed = store(shared.appState().copy(chatLink = chatLink()), effects)
        closed.send(account(AccountAction.Closed))
        assertNull(closed.state.chatLink)
        effects.skipInFlightEffects()
    }

    @Test
    fun aLinkToAnotherAccountsComputerSaysSo() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val store = store(shared.appState().apply { rhobearAccount.set(RhobearAccount("rho_session_1")) }, effects)
        store.send(AppFeature.Action.SystemActionReceived(chatLink("someone-elses")))
        store.receiveCase<AppFeature.Action.Account>()
        store.receiveCase<AppFeature.Action.Account>()
        assertEquals(localized(R.string.app_chat_computer_not_in_account), store.state.systemActionError)
        assertNull(store.state.chatLink)
        assertNull(store.state.connectionAttempt)
        effects.skipInFlightEffects()
    }

    @Test
    fun signingOutForgetsTheSessionAndOnlyItsServers() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val session = RhobearAccount("rho_session_1")
        val relayed = RhobearAccountClient(baseURL = cloud.url).server(RhobearMachine(id = "m1", name = "Studio"), session)
        val paired = OpenCodeServer(url = "http://192.168.1.20:4096", username = "opencode", password = "a")
        shared.run {
            shared(ServerSharedKeys.rhobearAccount).set(session)
            shared(ServerSharedKeys.savedServers).set(listOf(relayed, paired))
            shared(ServerSharedKeys.rhobearPendingSignIn).set(RhobearPendingSignIn("h1", "s1", "google"))
        }
        val store = store(shared.appState(), effects)
        store.send(account(AccountAction.SignOutTapped))
        assertTrue(store.state.account.isSigningOut)
        assertEquals("not before the cloud says so", session, savedAccount)
        store.receiveCase<AppFeature.Action.Account>()
        assertNull(savedAccount)
        assertNull(shared.reopened().appState().pendingSignIn.value)
        assertFalse(store.state.account.isSigningOut)
        assertEquals(listOf(paired), shared.run { shared(ServerSharedKeys.savedServers).value })
        assertEquals(1, cloud.requests.count { it.route == "POST /v1/auth/devices/sign-out" })
        effects.skipInFlightEffects()
    }

    @Test
    fun signInOnARefusedServerOpensYourServersAndStaysOpenWhenThePhoneWasSignedOutElsewhere() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val session = RhobearAccount("rho_session_1")
        val relayed = RhobearAccountClient(baseURL = cloud.url).server(RhobearMachine(id = "m1", name = "Studio"), session)
        shared.run {
            shared(ServerSharedKeys.rhobearAccount).set(session)
            shared(ServerSharedKeys.savedServers).set(listOf(relayed))
        }
        val store = store(shared.appState(), effects)
        store.send(account(AccountAction.Opened))
        assertTrue(store.state.account.isPresented)
        store.receiveCase<AppFeature.Action.Account>()
        store.send(account(AccountAction.MachinesLoaded(Result.failure(RhobearAccountError("unauthorized", 401)))))
        assertNull(savedAccount)
        assertTrue("the way back in stays on the screen", store.state.account.isPresented)
        assertTrue("it says why", store.state.account.error != null)
        store.send(account(AccountAction.Closed))
        assertFalse(store.state.account.isPresented)
        effects.skipInFlightEffects()
    }

    @Test
    fun aSignOutTheCloudDidNotConfirmSaysThePhoneIsStillSignedIn() = signingOut(503, """{"error":"unavailable"}""") { state, session, text ->
        assertEquals(session, savedAccount)
        assertEquals(text(R.string.app_account_still_signed_in), state.account.error)
        assertFalse(state.account.isSigningOut)
    }

    @Test
    fun anAnswerAboutAnEarlierAccountLeavesTheNewOneAloneAndItsButtonsWorking() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val earlier = RhobearAccount("rho_session_0")
        val now = RhobearAccount("rho_session_1")
        shared.run { shared(ServerSharedKeys.rhobearAccount).set(earlier) }
        val state = shared.appState().let { it.copy(account = it.account.copy(isSigningOut = true, isDeleting = true)) }
        val store = store(state, effects)
        store.send(account(AccountAction.SignInFinished(Result.success(now))))
        assertFalse(store.state.account.isSigningOut || store.state.account.isDeleting)
        store.send(account(AccountAction.SignOutAnswered(earlier, Result.success(Unit))))
        assertEquals(now, savedAccount)
        effects.skipInFlightEffects()
    }

    @Test
    fun aSessionThatHadAlreadyEndedIsSignedOut() = signingOut(401, """{"error":"unauthorized"}""") { state, _, _ ->
        assertNull(savedAccount)
        assertNull(state.account.error)
    }

    /** Signs out against a cloud that answers [status] with [body]; the store after its answer. */
    private fun signingOut(status: Int, body: String, check: (AppFeature.State, RhobearAccount, (Int) -> String) -> Unit) = runBlocking {
        val answering = WireFixture { Reply.Json(status, body) }
        try {
            val effects = detachedScope(coroutineContext)
            val session = RhobearAccount("rho_session_1", "me@example.com")
            shared.run { shared(ServerSharedKeys.rhobearAccount).set(session) }
            val store = shared.appStore(shared.appState(), effects) {
                this[RhobearAccountClient] = RhobearAccountClient(baseURL = answering.url)
            }.apply { exhaustive = false }
            store.send(account(AccountAction.SignOutTapped))
            store.receiveCase<AppFeature.Action.Account>()
            check(store.state, session) { id -> store.withDependencies { localized(id) } }
            effects.skipInFlightEffects()
        } finally {
            answering.close()
        }
    }

    /** Deletes the account against a cloud that answers [code] with [body], and [status] about the plan; the store after its answer. */
    private fun deleting(code: Int, body: String, status: String = "{}", check: (AppFeature.State, WireFixture, (Int) -> String) -> Unit) = runBlocking {
        val answering = WireFixture { if (it.route == "GET /v1/plans/status") Reply.Json(200, status) else Reply.Json(code, body) }
        try {
            val effects = detachedScope(coroutineContext)
            shared.run { shared(ServerSharedKeys.rhobearAccount).set(RhobearAccount("rho_session_1", "me@example.com")) }
            val store = shared.appStore(shared.appState(), effects) {
                this[RhobearAccountClient] = RhobearAccountClient(baseURL = answering.url)
            }.apply { exhaustive = false }
            store.send(account(AccountAction.DeleteConfirmed))
            assertTrue(store.state.account.isDeleting)
            store.receiveCase<AppFeature.Action.Account>()
            assertFalse(store.state.account.isDeleting)
            check(store.state, answering) { id -> store.withDependencies { localized(id) } }
            effects.skipInFlightEffects()
        } finally {
            answering.close()
        }
    }

    @Test
    fun deletingTheAccountErasesItAndForgetsItHere() = deleting(200, """{"ok":true,"erased":true}""") { state, cloud, text ->
        val request = cloud.requests.single()
        assertEquals("DELETE /v1/account", request.route)
        assertEquals("the person declined a copy in the dialog", "true", request.json()["exportOptedOut"]?.jsonPrimitive?.content)
        assertNull(savedAccount)
        assertEquals(text(R.string.app_account_deleted), state.account.notice)
        assertNull(state.account.error)
    }

    @Test
    fun aDeletionStillWaitingOnBillingIsNotCalledDone() = deleting(202, """{"ok":false,"pending":true,"reason":"billing_stop_pending"}""") { state, _, text ->
        assertEquals("rho_session_1", savedAccount?.token)
        assertEquals(text(R.string.app_account_delete_pending), state.account.notice)
    }

    @Test
    fun anOlderSignInMustSignInAgainBeforeDeleting() =
        deleting(403, """{"error":"account_deletion_needs_a_sign_in_within_5_minutes"}""") { state, _, text ->
            assertEquals("rho_session_1", savedAccount?.token)
            assertEquals(text(R.string.app_account_delete_sign_in_again), state.account.error)
        }

    @Test
    fun anAppStorePlanIsCancelledWithAppleFirst() = deleting(409, """{"error":"apple_subscription_still_active"}""") { state, _, text ->
        assertEquals("rho_session_1", savedAccount?.token)
        assertEquals(text(R.string.app_account_delete_apple_plan), state.account.error)
    }

    /** The cloud says which store still renews the plan, so the person is sent to the right one, plans on sale here or not. */
    @Test
    fun aStorePlanIsCancelledWhereItIsBilledFirst() {
        for ((channel, message) in listOf(
            "google" to R.string.app_plans_delete_first,
            "apple" to R.string.app_account_delete_apple_plan,
            // Not known: no store is named rather than the wrong one.
            null to R.string.app_account_delete_failed,
            "web" to R.string.app_account_delete_failed,
        )) {
            deleting(409, """{"error":"store_plan_still_renewing"}""", status = if (channel == null) """{"active":true}""" else """{"active":true,"channel":"$channel"}""") { state, _, text ->
                assertEquals("rho_session_1", savedAccount?.token)
                assertEquals(channel, text(message), state.account.error)
            }
        }
    }

    @Test
    fun aLateDeletionAnswerLeavesTheAccountSignedInSinceAlone() = runBlocking {
        val effects = detachedScope(coroutineContext)
        val since = RhobearAccount("rho_session_2", "other@example.com")
        shared.run { shared(ServerSharedKeys.rhobearAccount).set(since) }
        val store = shared.appStore(shared.appState(), effects) {}.apply { exhaustive = false }
        store.send(account(AccountAction.Deleted(RhobearAccount("rho_session_1", "me@example.com"), Result.success(true))))
        assertEquals("rho_session_2", savedAccount?.token)
        assertNull(store.state.account.notice)
        effects.skipInFlightEffects()
    }

    @Test
    fun aSessionEndedElsewhereSignsThisPhoneOutToo() = runBlocking {
        val ended = WireFixture { Reply.Json(401, """{"error":"unauthorized"}""") }
        try {
            val effects = detachedScope(coroutineContext)
            shared.run { shared(ServerSharedKeys.rhobearAccount).set(RhobearAccount("rho_session_old")) }
            val store = shared.appStore(shared.appState(), effects) {
                this[RhobearAccountClient] = RhobearAccountClient(baseURL = ended.url)
            }.apply { exhaustive = false }
            store.send(account(AccountAction.MachinesRequested))
            store.receiveCase<AppFeature.Action.Account>()
            assertNull(savedAccount)
            assertEquals(store.withDependencies { localized(R.string.app_account_signed_out) }, store.state.account.error)
            assertNull(store.state.account.machines)
            effects.skipInFlightEffects()
        } finally {
            ended.close()
        }
    }

}

/** The intent filter's link reaches the account flow, not pairing. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class AccountSignInRouteTests {
    @Test
    fun theSignInLinkRoutesToTheAccountFlow() {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("openrho://auth/done?handoff=h&code=c"))
        assertEquals(
            AppFeature.Action.Account(AccountAction.BrowserReturned("openrho://auth/done?handoff=h&code=c")),
            MainActivity.route(intent),
        )
    }

    @Test
    fun aReleaseWithoutCallsKeepsTheSignInLink() {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("openrho://auth/done?handoff=h&code=c"))
        val back = AppFeature.Action.Account(AccountAction.BrowserReturned("openrho://auth/done?handoff=h&code=c"))
        asFirstPlayRelease { assertEquals(back, MainActivity.route(intent)) }
    }

    @Test
    fun aLinkAfterASignInThatEndedSaysSoAndKeepsWaiting() = runBlocking {
        val ended = WireFixture { Reply.Json(401, """{"error":"unauthorized"}""") }
        try {
            val effects = detachedScope(coroutineContext)
            shared.run { shared(ServerSharedKeys.rhobearAccount).set(RhobearAccount("rho_session_old")) }
            val store = shared.appStore(shared.appState(), effects) {
                this[RhobearAccountClient] = RhobearAccountClient(baseURL = ended.url)
            }.apply { exhaustive = false }
            store.send(AppFeature.Action.SystemActionReceived(chatLink()))
            store.receive(account(AccountAction.MachinesRequested))
            store.receiveCase<AppFeature.Action.Account>()
            assertTrue(store.state.account.isPresented)
            assertEquals(store.withDependencies { localized(R.string.app_account_signed_out) }, store.state.account.error)
            assertEquals(chatLink(), store.state.chatLink)
            effects.skipInFlightEffects()
        } finally {
            ended.close()
        }
    }
}
