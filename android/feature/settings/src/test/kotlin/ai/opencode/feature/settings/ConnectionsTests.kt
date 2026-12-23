package ai.opencode.feature.settings

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.TestClock
import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.store.TestStore
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.settings.ConnectionsFeature.Action
import ai.opencode.feature.settings.ConnectionsFeature.Editing
import ai.opencode.feature.settings.ConnectionsFeature.Sheet
import ai.opencode.feature.settings.ConnectionsFeature.State
import ai.opencode.feature.settings.ConnectionsFeature.Step
import ai.opencode.feature.settings.keydoor.KeyDoorFeature
import ai.opencode.feature.settings.serverdetails.OpenURLClient
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.keydoor.KeyDoor
import ai.opencode.server.keydoor.KeyDoorClient
import ai.opencode.server.model.OpenCodeAccount
import ai.opencode.server.model.OpenCodeCommandStatus
import ai.opencode.server.model.OpenCodeFormAnswer
import ai.opencode.server.model.OpenCodeFormCondition
import ai.opencode.server.model.OpenCodeFormField
import ai.opencode.server.model.OpenCodeFormFieldType
import ai.opencode.server.model.OpenCodeFormOption
import ai.opencode.server.model.OpenCodeFormValue
import ai.opencode.server.model.OpenCodeIntegration
import ai.opencode.server.model.OpenCodeIntegration.Method
import ai.opencode.server.model.OpenCodeModel
import ai.opencode.server.model.OpenCodeModelCatalog
import ai.opencode.server.model.OpenCodeOAuthAttempt
import ai.opencode.server.model.OpenCodeOAuthStatus
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.net.URI
import kotlin.time.Duration.Companion.seconds

/** Settings › Connections, where the composer's `/connect` lands. */
class ConnectionsTests {
    @get:Rule val isolation = TestIsolationRule()

    private val server = OpenCodeServer(url = "http://127.0.0.1:4096", username = "opencode", password = "secret")

    private val chatGPT = Method.OAuth(id = "chatgpt-token-sharing", label = "Sign in with ChatGPT")
    private val key = Method.Key(label = null)
    private val noAnswer: OpenCodeFormAnswer = emptyMap()

    private val openAI = OpenCodeIntegration(id = "openai", name = "OpenAI", methods = listOf(chatGPT, key), accounts = emptyList())

    private val anthropic = OpenCodeIntegration(
        id = "anthropic",
        name = "Anthropic",
        methods = listOf(key),
        accounts = listOf(account("anthropic", "Anthropic", "default", "cred_default")),
    )

    private val gpt = OpenCodeModel(modelID = "gpt-5", providerID = "openai", name = "GPT-5")
    private val claude = OpenCodeModel(modelID = "claude", providerID = "anthropic", name = "Claude")

    private fun account(integrationID: String, provider: String, label: String, credentialID: String) = OpenCodeAccount(
        integrationID = integrationID,
        provider = provider,
        label = label,
        method = OpenCodeAccount.Method.Key,
        credentialID = credentialID,
    )

    /** The desktop app's order (`packages/app/src/providers/catalog/order.ts`): RHOBEAR leads, OpenCode's own shops don't. */
    @Test fun rhobearLeadsThePopularProviders() {
        val rhobear = OpenCodeIntegration(id = "rhobear", name = "RHOBEAR", methods = listOf(key), accounts = emptyList())
        val zen = OpenCodeIntegration(id = "opencode", name = "OpenCode Zen", methods = listOf(key), accounts = emptyList())
        val state = State(server = server, integrations = listOf(zen, openAI, rhobear))
        assertEquals(listOf(rhobear, openAI), state.popularIntegrations)
        assertEquals(listOf(zen), state.otherIntegrations)
    }

    @Test fun savingAPIKeyRefreshesListAndNotifiesModelRefresh() = runTest {
        val submitted = Locked(listOf<Pair<String, String>>())
        val haptics = HapticsRecorder()
        val updatedOpenAI = openAI.copy(accounts = listOf(account("openai", "OpenAI", "OpenAI", "cred_openai")))
        val settings = SettingsFeature.State(
            server = server,
            path = listOf(SettingsPage.Connections),
            connections = State(server, integrations = listOf(openAI, anthropic), sheet = Sheet("openai", Step.Key(key, noAnswer))),
        )
        val store = TestStore(settings, SettingsFeature(), this) {
            this[HapticsClient] = haptics.client
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                connectIntegrationKey = { _, id, key, _ -> submitted.update { it + (id to key) } },
                integrations = { listOf(updatedOpenAI, anthropic) },
                modelCatalog = { _, _ -> OpenCodeModelCatalog(listOf(gpt, claude), null) },
            )
        }
        fun page(action: Action) = SettingsFeature.Action.Connections(action)
        fun SettingsFeature.State.page(update: (State) -> State) = copy(connections = connections?.let(update))

        store.send(page(Action.KeySubmitted("  sk-test-123  "))) {
            it.page { c -> c.withStep(Step.Key(key, noAnswer, isSubmitting = true)) }
        }
        store.receive(page(Action.ConnectFinished("openai", OpenCodeOAuthStatus.Complete))) {
            it.page { c -> c.withStep(Step.Connected()).copy(isLoading = true) }
        }
        store.receive(SettingsFeature.Action.Delegate(SettingsFeature.SettingsDelegate.ConnectionsChanged))
        store.receive(page(Action.Loaded(listOf(updatedOpenAI, anthropic)))) {
            it.page { c -> c.copy(isLoading = false, integrations = listOf(updatedOpenAI, anthropic)) }
        }
        store.receive(page(Action.ModelsLoaded("openai", listOf(gpt)))) {
            it.page { c -> c.withStep(Step.Connected(listOf(gpt))) }
        }

        store.send(page(Action.ModelPicked(gpt))) { it.page { c -> c.copy(sheet = null) } }
        store.receive(SettingsFeature.Action.Delegate(SettingsFeature.SettingsDelegate.ModelChosen(gpt)))
        store.finish()
        assertEquals(listOf("openai" to "sk-test-123"), submitted.value)
        assertEquals(listOf("tap", "success"), haptics.value)
    }

    @Test fun oauthFlowOpensBrowserPollsUntilCompleteAndCanBeCancelled() = runTest {
        val clock = TestClock()
        val opened = Locked(listOf<URI>())
        val polls = Locked(0)
        val cancelled = Locked(listOf<String>())
        val haptics = HapticsRecorder()
        val attempt = OpenCodeOAuthAttempt(
            attemptID = "att_1",
            url = URI("https://auth.openai.com/authorize"),
            instructions = "Complete sign-in in your browser.",
            mode = OpenCodeOAuthAttempt.Mode.Auto,
            paste = true,
        )
        val store = TestStore(State(server, integrations = listOf(openAI), sheet = Sheet("openai", Step.Methods)), ConnectionsFeature(), this) {
            this[Clock] = clock
            this[HapticsClient] = haptics.client
            this[OpenURLClient] = OpenURLClient { url -> opened.update { it + url } }
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                startIntegrationOAuthMethod = { _, id, methodID, _ ->
                    assertEquals("openai", id)
                    assertEquals("chatgpt-token-sharing", methodID)
                    attempt
                },
                integrationOAuthStatus = { _, _, _ ->
                    polls.update { it + 1 }
                    if (polls.value >= 2) OpenCodeOAuthStatus.Complete else OpenCodeOAuthStatus.Pending
                },
                cancelIntegrationOAuth = { _, _, attemptID -> cancelled.update { it + attemptID } },
                integrations = { listOf(openAI) },
                modelCatalog = { _, _ -> OpenCodeModelCatalog(emptyList(), null) },
            )
        }

        store.send(Action.MethodPicked(chatGPT)) { it.withStep(Step.Starting(chatGPT, noAnswer)) }
        store.receive(Action.SignInStarted("openai", chatGPT, attempt)) { it.withStep(Step.Browser(chatGPT, noAnswer, attempt)) }

        clock.advance(4.seconds)
        store.receive(Action.ConnectFinished("openai", OpenCodeOAuthStatus.Complete)) {
            it.withStep(Step.Connected()).copy(isLoading = true)
        }
        store.receive(Action.Loaded(listOf(openAI))) { it.copy(isLoading = false) }
        store.receive(Action.ModelsLoaded("openai", emptyList())) { it.withStep(Step.Connected(emptyList())) }
        store.finish()
        assertEquals(listOf(attempt.url), opened.value)
        assertTrue(cancelled.value.isEmpty())
        assertEquals(listOf("tap", "success"), haptics.value)
    }

    @Test fun cancellingSignInStopsPollingAndDeletesAttempt() = runTest {
        val clock = TestClock()
        val polls = Locked(0)
        val cancelled = Locked(listOf<String>())
        val attempt = OpenCodeOAuthAttempt(
            attemptID = "att_cancel",
            url = URI("https://opencode.ai/console/device"),
            instructions = "Enter code: ABCD-1234",
            mode = OpenCodeOAuthAttempt.Mode.Auto,
        )
        val store = TestStore(State(server, integrations = listOf(openAI), sheet = Sheet("openai", Step.Methods)), ConnectionsFeature(), this) {
            this[Clock] = clock
            this[HapticsClient] = HapticsRecorder().client
            this[OpenURLClient] = OpenURLClient { }
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                startIntegrationOAuthMethod = { _, _, _, _ -> attempt },
                integrationOAuthStatus = { _, _, _ ->
                    polls.update { it + 1 }
                    OpenCodeOAuthStatus.Pending
                },
                cancelIntegrationOAuth = { _, _, id -> cancelled.update { it + id } },
            )
        }

        store.send(Action.MethodPicked(chatGPT)) { it.withStep(Step.Starting(chatGPT, noAnswer)) }
        store.receive(Action.SignInStarted("openai", chatGPT, attempt)) { it.withStep(Step.Browser(chatGPT, noAnswer, attempt)) }
        assertEquals("ABCD-1234", attempt.deviceCode)
        clock.advance(2.seconds)
        store.send(Action.BackTapped) { it.withStep(Step.Methods) }
        val pollsAtCancel = polls.value
        clock.advance(30.seconds)
        store.finish()
        assertEquals(pollsAtCancel, polls.value)
        assertEquals(listOf("att_cancel"), cancelled.value)
    }

    @Test fun dismissingSheetWhileOAuthStartsDeletesOrphanedAttemptWithoutOpeningBrowser() = runTest {
        val opened = Locked(listOf<URI>())
        val cancelled = Locked(listOf<String>())
        val startGate = CompletableDeferred<Unit>()
        val attempt = OpenCodeOAuthAttempt(
            attemptID = "att_orphan",
            url = URI("https://auth.openai.com/authorize"),
            instructions = "",
            mode = OpenCodeOAuthAttempt.Mode.Auto,
        )
        val store = TestStore(State(server, integrations = listOf(openAI), sheet = Sheet("openai", Step.Methods)), ConnectionsFeature(), this) {
            this[HapticsClient] = HapticsRecorder().client
            this[OpenURLClient] = OpenURLClient { url -> opened.update { it + url } }
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                startIntegrationOAuthMethod = { _, _, _, _ ->
                    startGate.await()
                    attempt
                },
                cancelIntegrationOAuth = { _, _, id -> cancelled.update { it + id } },
            )
        }

        store.send(Action.MethodPicked(chatGPT)) { it.withStep(Step.Starting(chatGPT, noAnswer)) }
        store.send(Action.SheetDismissed) { it.copy(sheet = null) }
        startGate.complete(Unit)
        store.finish()
        assertTrue(opened.value.isEmpty())

        // A sign-in that started just as the sheet closed is dropped on the server, and no page opens.
        store.send(Action.SignInStarted("openai", chatGPT, attempt))
        store.finish()
        assertTrue(opened.value.isEmpty())
        assertEquals(listOf("att_orphan"), cancelled.value)
    }

    @Test fun failedCodeSubmitKeepsSignInAliveForRetry() = runTest {
        val attempt = OpenCodeOAuthAttempt(
            attemptID = "att_code",
            url = URI("https://example.com/oauth"),
            instructions = "Paste the code.",
            mode = OpenCodeOAuthAttempt.Mode.Code,
        )
        val code = Step.Code(chatGPT, noAnswer, attempt)
        var rejects = true
        val store = TestStore(State(server, integrations = listOf(openAI), sheet = Sheet("openai", code)), ConnectionsFeature(), this) {
            this[HapticsClient] = HapticsRecorder().client
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                completeIntegrationOAuth = { _, _, _, _ -> if (rejects) throw OpenCodeClientError("Invalid code") },
                integrationOAuthStatus = { _, _, _ -> OpenCodeOAuthStatus.Failed("Invalid code") },
            )
        }

        store.send(Action.CodeSubmitted("bad-code")) { it.withStep(code.copy(isSubmitting = true)) }
        store.receive(Action.CodeRejected("att_code", "Invalid code")) { it.withStep(code.copy(error = "Invalid code")) }

        rejects = false
        store.send(Action.CodeSubmitted("good-code")) { it.withStep(code.copy(isSubmitting = true)) }
        store.receive(Action.ConnectFinished("openai", OpenCodeOAuthStatus.Failed("Invalid code"))) {
            it.withStep(Step.Failed(chatGPT, noAnswer, "Invalid code"))
        }
        store.finish()
    }

    @Test fun methodQuestionsAreAskedOneAtATimeAndSentWithTheSignIn() = runTest {
        val fields = listOf(
            OpenCodeFormField(key = "client", type = OpenCodeFormFieldType.String, hidden = true, defaultValue = OpenCodeFormValue.Str("phone")),
            OpenCodeFormField(
                key = "deploymentType",
                type = OpenCodeFormFieldType.String,
                title = "Select GitHub deployment type",
                required = true,
                options = listOf(OpenCodeFormOption("github.com", "GitHub.com"), OpenCodeFormOption("enterprise", "GitHub Enterprise")),
            ),
            OpenCodeFormField(
                key = "enterpriseUrl",
                type = OpenCodeFormFieldType.String,
                required = true,
                `when` = listOf(OpenCodeFormCondition(key = "deploymentType", op = OpenCodeFormCondition.Operation.Eq, value = OpenCodeFormValue.Str("enterprise"))),
            ),
        )
        val device = Method.OAuth(id = "device", label = "Login with GitHub Copilot", form = fields)
        val copilot = OpenCodeIntegration(id = "github-copilot", name = "GitHub Copilot", methods = listOf(device), accounts = emptyList())
        val attempt = OpenCodeOAuthAttempt(
            attemptID = "att_copilot",
            url = URI("https://github.com/login/device"),
            instructions = "Enter code: 1A2B-3C4D",
            mode = OpenCodeOAuthAttempt.Mode.Code,
        )
        val answers = Locked(listOf<OpenCodeFormAnswer>())
        val cancelled = Locked(listOf<String>())
        val opened = Locked(listOf<URI>())
        val store = TestStore(State(server, integrations = listOf(copilot)), ConnectionsFeature(), this) {
            this[HapticsClient] = HapticsRecorder().client
            this[OpenURLClient] = OpenURLClient { url -> opened.update { it + url } }
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                startIntegrationOAuthMethod = { _, _, _, answer ->
                    answers.update { it + answer }
                    attempt
                },
                cancelIntegrationOAuth = { _, _, id -> cancelled.update { it + id } },
            )
        }

        // The only method is chosen for you, and the hidden field is answered with its default.
        val first = ConnectForm.start(fields)
        assertEquals("deploymentType", first.current?.key)
        assertEquals(mapOf("client" to OpenCodeFormValue.Str("phone")), first.answer)
        store.send(Action.ProviderTapped("github-copilot")) { it.copy(sheet = Sheet("github-copilot", Step.Form(device, first))) }
        store.send(Action.FormAnswered(null)) { it.withStep(Step.Form(device, first, error = fields[1].validationError(null))) }

        val enterprise = first.answering(OpenCodeFormValue.Str("enterprise"))
        assertEquals("enterpriseUrl", enterprise.current?.key)
        store.send(Action.FormAnswered(OpenCodeFormValue.Str("enterprise"))) { it.withStep(Step.Form(device, enterprise)) }
        // Back shows the question again with the answer that was given.
        val again = first.copy(answer = enterprise.answer)
        store.send(Action.BackTapped) { it.withStep(Step.Form(device, again)) }

        // GitHub.com has no address to ask for, so the sign-in starts.
        val answer = mapOf("client" to OpenCodeFormValue.Str("phone"), "deploymentType" to OpenCodeFormValue.Str("github.com"))
        store.send(Action.FormAnswered(OpenCodeFormValue.Str("github.com"))) { it.withStep(Step.Starting(device, answer)) }
        store.receive(Action.SignInStarted("github-copilot", device, attempt)) { it.withStep(Step.Code(device, answer, attempt)) }
        assertEquals(listOf(answer), answers.value)
        assertEquals(listOf(attempt.url), opened.value)

        // Back from the sign-in gives it up and returns to the last question.
        store.send(Action.BackTapped) { it.withStep(Step.Form(device, first.copy(answer = answer))) }
        store.send(Action.SheetDismissed) { it.copy(sheet = null) }
        store.finish()
        assertEquals(listOf("att_copilot"), cancelled.value)
    }

    @Test fun loginOnTheServerIsConfirmedFirstAndCanBeTriedAgain() = runTest {
        val profile = Method.External(id = "acme-login", label = "Acme login")
        val acme = OpenCodeIntegration(id = "acme", name = "Acme", methods = listOf(profile), accounts = emptyList())
        var signedIn = false
        val saved = OpenCodeAccount("acme", "Acme", "", OpenCodeAccount.Method.External, credentialID = "cred_1")
        val removed = Locked(emptyList<String>())
        val store = TestStore(State(server, integrations = listOf(acme)), ConnectionsFeature(), this) {
            this[HapticsClient] = HapticsRecorder().client
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                connectIntegrationExternal = { _, _, _, _ -> },
                integrations = {
                    val account = if (signedIn) saved else saved.copy(problem = "Acme is not signed in")
                    listOf(acme.copy(accounts = listOf(account)))
                },
                removeCredential = { _, id -> removed.update { it + id } },
                modelCatalog = { _, _ -> OpenCodeModelCatalog(emptyList(), null) },
            )
        }

        store.send(Action.ProviderTapped("acme")) { it.copy(sheet = Sheet("acme", Step.Confirm(profile, noAnswer))) }
        store.send(Action.ConfirmTapped) { it.withStep(Step.Starting(profile, noAnswer)) }
        store.receive(Action.ConnectFinished("acme", OpenCodeOAuthStatus.Failed("Acme is not signed in"))) {
            it.withStep(Step.Failed(profile, noAnswer, "Acme is not signed in"))
        }

        assertEquals(listOf("cred_1"), removed.value)

        signedIn = true
        store.send(Action.RetryTapped) { it.withStep(Step.Starting(profile, noAnswer)) }
        store.receive(Action.ConnectFinished("acme", OpenCodeOAuthStatus.Complete)) {
            it.withStep(Step.Connected()).copy(isLoading = true)
        }
        val connected = listOf(acme.copy(accounts = listOf(saved)))
        store.receive(Action.Loaded(connected)) { it.copy(isLoading = false, integrations = connected) }
        assertEquals(listOf("cred_1"), removed.value)
        store.receive(Action.ModelsLoaded("acme", emptyList())) { it.withStep(Step.Connected(emptyList())) }
        store.finish()
    }

    /** The plan belongs to Claude's own app: no phone offers it, whatever an older computer lists. A connected one can still be seen. */
    @Test fun aClaudePlanIsNeverOffered() = runTest {
        val plan = OpenCodeIntegration(id = "claude-agent", name = "Claude Agent", methods = listOf(Method.External(id = "claude-code", label = "Claude Code login")), accounts = emptyList())
        val state = State(server, integrations = listOf(plan, openAI))
        assertEquals(listOf(openAI), state.popularIntegrations + state.otherIntegrations)
        assertTrue(state.searchResults("claude").isEmpty())
        val store = TestStore(state, ConnectionsFeature(), this) {}
        store.send(Action.ProviderTapped("claude-agent"))
        store.finish()

        val connected = plan.copy(accounts = listOf(OpenCodeAccount("claude-agent", "Claude Agent", "", OpenCodeAccount.Method.External, credentialID = "cred_1")))
        assertEquals(listOf(connected), state.copy(integrations = listOf(connected)).connectedIntegrations)
    }

    @Test fun loginCommandShowsWhatItPrintsUntilItFinishes() = runTest {
        val clock = TestClock()
        val login = Method.Command(id = "login", label = "Log in", command = listOf("acme", "login"))
        val acme = OpenCodeIntegration(id = "acme", name = "acme.dev", methods = listOf(login), accounts = emptyList())
        val polls = Locked(0)
        val store = TestStore(State(server, integrations = listOf(acme)), ConnectionsFeature(), this) {
            this[Clock] = clock
            this[HapticsClient] = HapticsRecorder().client
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                startIntegrationCommand = { _, _, _ -> "cmd_1" },
                integrationCommandStatus = { _, _, _ ->
                    polls.update { it + 1 }
                    if (polls.value >= 2) OpenCodeCommandStatus(OpenCodeOAuthStatus.Complete, "") else OpenCodeCommandStatus(OpenCodeOAuthStatus.Pending, "Open acme.dev/device")
                },
                integrations = { listOf(acme) },
                modelCatalog = { _, _ -> OpenCodeModelCatalog(emptyList(), null) },
            )
        }

        store.send(Action.ProviderTapped("acme")) { it.copy(sheet = Sheet("acme", Step.Confirm(login, noAnswer))) }
        store.send(Action.ConfirmTapped) { it.withStep(Step.Starting(login, noAnswer)) }
        store.receive(Action.CommandStarted("acme", login, "cmd_1")) { it.withStep(Step.Command(login, "cmd_1")) }
        store.receive(Action.CommandPrinted("cmd_1", "Open acme.dev/device")) { it.withStep(Step.Command(login, "cmd_1", "Open acme.dev/device")) }

        clock.advance(2.seconds)
        store.receive(Action.ConnectFinished("acme", OpenCodeOAuthStatus.Complete)) { it.withStep(Step.Connected()).copy(isLoading = true) }
        store.receive(Action.Loaded(listOf(acme))) { it.copy(isLoading = false) }
        store.receive(Action.ModelsLoaded("acme", emptyList())) { it.withStep(Step.Connected(emptyList())) }
        store.finish()
    }

    @Test fun accountsAreSwitchedRenamedAndRemoved() = runTest {
        val work = account("anthropic", "Anthropic", "Work", "cred_work")
        val home = account("anthropic", "Anthropic", "Home", "cred_home")
        val accounts = Locked(listOf(work, home))
        val calls = Locked(listOf<String>())
        fun listed() = listOf(anthropic.copy(accounts = accounts.value))
        val store = TestStore(State(server, integrations = listed()), ConnectionsFeature(), this) {
            this[HapticsClient] = HapticsRecorder().client
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                activateCredential = { _, id ->
                    calls.update { it + "activate $id" }
                    accounts.update { all -> all.sortedBy { it.credentialID != id } }
                },
                renameCredential = { _, id, label ->
                    calls.update { it + "rename $id $label" }
                    accounts.update { all -> all.map { if (it.credentialID == id) it.copy(label = label) else it } }
                },
                removeCredential = { _, id ->
                    calls.update { it + "remove $id" }
                    accounts.update { all -> all.filter { it.credentialID != id } }
                },
                integrations = { listed() },
            )
        }
        suspend fun changed() {
            store.receive(Action.AccountChanged(null)) { it.withStep(Step.Accounts()).copy(isLoading = true) }
            store.receive(Action.Loaded(listed())) { it.copy(isLoading = false, integrations = listed()) }
        }

        store.send(Action.ProviderTapped("anthropic")) { it.copy(sheet = Sheet("anthropic", Step.Accounts())) }
        // The account in use is already active.
        store.send(Action.AccountTapped("cred_work"))
        store.send(Action.AccountTapped("cred_home")) { it.withStep(Step.Accounts(busyCredentialID = "cred_home")) }
        changed()
        assertEquals("cred_home", store.state.integration("anthropic")?.activeCredentialID)

        store.send(Action.RenameTapped("cred_work")) { it.withStep(Step.Accounts(editing = Editing.Renaming("cred_work"))) }
        store.send(Action.RenameSubmitted("  Office  ")) {
            it.withStep(Step.Accounts(editing = Editing.Renaming("cred_work"), busyCredentialID = "cred_work"))
        }
        changed()

        for (id in listOf("cred_work", "cred_home")) {
            store.send(Action.RemoveTapped(id)) { it.withStep(Step.Accounts(editing = Editing.Removing(id))) }
            store.send(Action.RemoveConfirmed) { it.withStep(Step.Accounts(editing = Editing.Removing(id), busyCredentialID = id)) }
            store.receive(Action.AccountChanged(null)) { it.withStep(Step.Accounts()).copy(isLoading = true) }
            // With its last account gone the provider has nothing left to manage, so the sheet closes.
            store.receive(Action.Loaded(listed())) {
                it.copy(isLoading = false, integrations = listed(), sheet = if (accounts.value.isEmpty()) null else it.sheet)
            }
        }
        store.finish()
        assertEquals(listOf("activate cred_home", "rename cred_work Office", "remove cred_work", "remove cred_home"), calls.value)
    }

    // From away

    private val away = OpenCodeServer(url = "https://relay.test/v1/machines/m1/c", username = "", password = "", name = "Studio")
    private fun fromAway(vararg names: String) = names.map { OpenCodeIntegration(id = it, name = it, methods = emptyList(), accounts = emptyList()) }
    private fun door(send: suspend (KeyDoor.Request) -> Unit) = KeyDoorClient(
        meet = { _, _ -> throw AssertionError() }, scan = { _, _, _ -> throw AssertionError() }, send = { _, request -> send(request) }, arrive = { throw AssertionError() },
    )

    @Test fun fromAwayOnlyTheProvidersThatTakeASealedKeyCanBeAdded() = runTest {
        val store = TestStore(State(away), ConnectionsFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(integrations = { fromAway("openai", "google", "groq") + anthropic })
        }
        store.send(Action.Task) { it.copy(isLoading = true) }
        val listed = fromAway("openai", "google").map { it.copy(methods = listOf(key)) } + fromAway("groq") + anthropic.copy(methods = emptyList())
        store.receive(Action.Loaded(listed)) { it.copy(isLoading = false, integrations = listed) }
        assertEquals(listOf("openai", "google"), store.state.popularIntegrations.map { it.id })
        assertTrue(store.state.otherIntegrations.isEmpty())
        assertTrue(store.state.searchResults("groq").isEmpty())
        // What is there can be looked at, and neither renamed nor removed.
        store.send(Action.ProviderTapped("anthropic")) { it.copy(sheet = Sheet("anthropic", Step.Accounts())) }
        store.send(Action.RenameTapped("cred_default"))
        store.send(Action.RemoveTapped("cred_default"))
        store.finish()
    }

    @Test fun fromAwayAKeyGoesSealedAndNeverInTheClear() = runTest {
        val sent = Locked(listOf<Pair<String, String>>())
        val listed = fromAway("openai").map { it.copy(methods = listOf(key)) }
        val store = TestStore(State(away, integrations = listed, sheet = Sheet("openai", Step.Key(key, noAnswer))), ConnectionsFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                connectIntegrationKey = { _, _, _, _ -> throw AssertionError("in the clear") },
                integrations = { fromAway("openai") },
                modelCatalog = { _, _ -> OpenCodeModelCatalog(listOf(gpt), null) },
            )
            this[KeyDoorClient] = door { request -> (request as KeyDoor.Request.Add).let { add -> sent.update { it + (add.provider.id to add.key) } } }
        }
        store.exhaustive = false
        store.send(Action.KeySubmitted("sk-test-SYNTHETIC"))
        store.receive(Action.ConnectFinished("openai", OpenCodeOAuthStatus.Complete))
        store.finish()
        assertEquals(listOf("openai" to "sk-test-SYNTHETIC"), sent.value)
    }

    @Test fun fromAwayAProviderWithoutTheDoorSendsNoKeyAtAll() = runTest {
        val listed = fromAway("groq").map { it.copy(methods = listOf(key)) }
        val store = TestStore(State(away, integrations = listed, sheet = Sheet("groq", Step.Key(key, noAnswer))), ConnectionsFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(connectIntegrationKey = { _, _, _, _ -> throw AssertionError("in the clear") })
            this[KeyDoorClient] = door { throw AssertionError("sent") }
        }
        store.exhaustive = false
        store.send(Action.KeySubmitted("sk-test-SYNTHETIC"))
        store.finish()
        assertTrue((store.state.sheet?.step as Step.Key).error != null)
    }

    @Test fun fromAwayAnotherAccountIsPickedThroughTheDoor() = runTest {
        val picked = Locked(listOf<Pair<String, String>>())
        val two = openAI.copy(methods = listOf(key), accounts = listOf(account("openai", "OpenAI", "Work", "cred_1"), account("openai", "OpenAI", "Home", "cred_2")))
        val store = TestStore(State(away, integrations = listOf(two), sheet = Sheet("openai", Step.Accounts())), ConnectionsFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                activateCredential = { _, _ -> throw AssertionError("in the clear") }, integrations = { listOf(two) },
            )
            this[KeyDoorClient] = door { request -> (request as KeyDoor.Request.Pick).let { pick -> picked.update { it + (pick.provider.id to pick.credentialID) } } }
        }
        store.exhaustive = false
        store.send(Action.AccountTapped("cred_2"))
        store.receive(Action.AccountChanged(null))
        store.finish()
        assertEquals(listOf("openai" to "cred_2"), picked.value)
    }

    @Test fun aPhoneTheComputerDoesNotKnowIsShownTheWayInAndReadsAgainAfterwards() = runTest {
        var known = false
        val settings = SettingsFeature.State(server = away, path = listOf(SettingsPage.Connections), connections = State(away))
        val store = TestStore(settings, SettingsFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                integrations = { if (known) fromAway("groq") else throw OpenCodeClientError("no", statusCode = 403, refusal = "phone_not_let_in") },
            )
        }
        store.exhaustive = false
        store.send(SettingsFeature.Action.Connections(Action.Task))
        store.receive(SettingsFeature.Action.Connections(Action.LoadFailed("no", needsDoor = true)))
        store.send(SettingsFeature.Action.Connections(Action.DoorTapped))
        assertEquals(KeyDoorFeature.State(away), store.state.keyDoor)
        // Closed without having come in: nothing to read again.
        store.send(SettingsFeature.Action.KeyDoor(KeyDoorFeature.Action.Closed))
        assertEquals(null, store.state.keyDoor)
        assertEquals(true, store.state.connections?.needsDoor)

        known = true
        val came = TestStore(settings.copy(connections = State(away, needsDoor = true), keyDoor = KeyDoorFeature.State(away, KeyDoorFeature.Step.Connected, isIn = true)), SettingsFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(integrations = { fromAway("groq") })
        }
        came.exhaustive = false
        came.send(SettingsFeature.Action.KeyDoor(KeyDoorFeature.Action.Finished))
        came.receive(SettingsFeature.Action.Connections(Action.Loaded(fromAway("groq"))))
        came.finish()
        assertEquals(null, came.state.keyDoor)
        assertEquals(false, came.state.connections?.needsDoor)
    }
}
