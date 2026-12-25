package ai.opencode.feature.settings.serverdetails

import ai.opencode.core.store.TestStore
import ai.opencode.core.lock.PhoneLock
import ai.opencode.core.strings.localized
import ai.opencode.core.testing.TestIsolationRule
import ai.opencode.feature.settings.Locked
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.serverdetails.ServerCapabilitiesFeature.Action
import ai.opencode.feature.settings.serverdetails.ServerCapabilitiesFeature.Page
import ai.opencode.feature.settings.serverdetails.ServerCapabilitiesFeature.SignInOption
import ai.opencode.feature.settings.serverdetails.ServerCapabilitiesFeature.State
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.friendlyName
import ai.opencode.server.model.OpenCodeAutocompleteSkill
import ai.opencode.server.model.OpenCodeMCPServer
import ai.opencode.server.model.OpenCodeMCPServer.Status
import ai.opencode.server.model.OpenCodeServerCapabilities
import ai.opencode.server.testing.WireFixture
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** Settings › Skills and Settings › Connectors: the list, a switch on each row, the state in words. */
class SkillsAndConnectorsTests {
    @get:Rule val isolation = TestIsolationRule()

    private val server = OpenCodeServer(url = "http://127.0.0.1:4096", username = "opencode", password = "secret")
    private val away = OpenCodeServer(url = "https://relay.example/v1/machines/m1/c", username = "opencode", password = "secret")

    private fun skill(id: String = "review", on: Boolean? = false) =
        OpenCodeAutocompleteSkill(id = id, name = id, description = "Reviews a change", on = on)

    private fun skillsState(vararg skills: OpenCodeAutocompleteSkill): State = State(
        server,
        page = Page.Skills,
        capabilities = OpenCodeServerCapabilities(null, emptyList(), skills.toList(), emptyList()),
    )

    private fun connectorsState(vararg servers: OpenCodeMCPServer): State = State(
        server,
        page = Page.Connectors,
        capabilities = OpenCodeServerCapabilities(null, servers.toList(), emptyList(), emptyList()),
    )

    private fun capabilities(vararg skills: OpenCodeAutocompleteSkill) =
        OpenCodeServerCapabilities(null, emptyList(), skills.toList(), emptyList())

    private fun connectorCapabilities(vararg servers: OpenCodeMCPServer) =
        OpenCodeServerCapabilities(null, servers.toList(), emptyList(), emptyList())

    @Test fun switchOnAndOff() = runTest {
        val calls = Locked(listOf<String>())
        val store = TestStore(skillsState(skill(on = false)), ServerCapabilitiesFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                setSkillEnabled = { _, id, on -> calls.update { it + "$id:$on" } },
            )
        }
        store.send(Action.SkillToggled("review", true)) {
            it.copy(changingSkills = setOf("review"), wishedSkills = mapOf("review" to true))
        }
        store.receive(Action.SkillChanged("review", true)) {
            it.copy(
                capabilities = capabilities(skill(on = true)),
                changingSkills = emptySet(),
                wishedSkills = emptyMap(),
            )
        }
        store.send(Action.SkillToggled("review", false)) {
            it.copy(changingSkills = setOf("review"), wishedSkills = mapOf("review" to false))
        }
        store.receive(Action.SkillChanged("review", false)) {
            it.copy(
                capabilities = capabilities(skill(on = false)),
                changingSkills = emptySet(),
                wishedSkills = emptyMap(),
            )
        }
        store.finish()
        assertEquals(listOf("review:true", "review:false"), calls.value)
    }

    @Test fun connectorSwitchOnAndOff() = runTest {
        val calls = Locked(listOf<String>())
        val connected = Locked(false)
        val store = TestStore(connectorsState(OpenCodeMCPServer("github", Status.Disabled, null)), ServerCapabilitiesFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                setMCPConnected = { _, name, on ->
                    calls.update { it + "$name:$on" }
                    connected.set(on)
                },
                mcpServers = { listOf(OpenCodeMCPServer("github", if (connected.value) Status.Connected else Status.Disabled, null)) },
            )
        }
        store.send(Action.ConnectorToggled("github", true)) {
            it.copy(changingMCP = setOf("github"), wishedMCP = mapOf("github" to true), sentMCP = mapOf("github" to true))
        }
        assertEquals(Status.Pending, store.state.mcpServers.single().status)
        store.receive(Action.MCPChanged("github")) {
            it.copy(changingMCP = emptySet(), wishedMCP = emptyMap(), sentMCP = emptyMap(), isLoading = true)
        }
        store.receive(Action.Loaded(connectorCapabilities(OpenCodeMCPServer("github", Status.Connected, null)))) {
            it.copy(isLoading = false, capabilities = connectorCapabilities(OpenCodeMCPServer("github", Status.Connected, null)))
        }
        store.send(Action.ConnectorToggled("github", false)) {
            it.copy(changingMCP = setOf("github"), wishedMCP = mapOf("github" to false), sentMCP = mapOf("github" to false))
        }
        assertEquals(Status.Disabled, store.state.mcpServers.single().status)
        store.receive(Action.MCPChanged("github")) {
            it.copy(changingMCP = emptySet(), wishedMCP = emptyMap(), sentMCP = emptyMap(), isLoading = true)
        }
        store.receive(Action.Loaded(connectorCapabilities(OpenCodeMCPServer("github", Status.Disabled, null)))) {
            it.copy(isLoading = false, capabilities = connectorCapabilities(OpenCodeMCPServer("github", Status.Disabled, null)))
        }
        store.finish()
        assertEquals(listOf("github:true", "github:false"), calls.value)
    }

    @Test fun failurePutsItBack() = runTest {
        val store = TestStore(skillsState(skill(on = false)), ServerCapabilitiesFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                setSkillEnabled = { _, _, _ -> throw OpenCodeClientError("Nope") },
            )
        }
        store.send(Action.SkillToggled("review", true)) {
            it.copy(changingSkills = setOf("review"), wishedSkills = mapOf("review" to true))
        }
        store.receive(Action.SkillChangeFailed("review", true, "Nope", null)) {
            it.copy(
                changingSkills = emptySet(),
                wishedSkills = emptyMap(),
                skillError = "Couldn’t turn review on",
            )
        }
        store.finish()
        assertEquals(false, store.state.capabilities?.skills?.single()?.on)
        assertFalse(store.state.skillIsOn(store.state.skills.single()))
    }

    @Test fun twoPresses() = runTest {
        val calls = Locked(listOf<String>())
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        val store = TestStore(skillsState(skill(on = false)), ServerCapabilitiesFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                setSkillEnabled = { _, id, on ->
                    calls.update { it + "$id:$on" }
                    if (calls.value.size == 1) {
                        started.complete(Unit)
                        release.await()
                    }
                },
            )
        }
        store.send(Action.SkillToggled("review", true)) {
            it.copy(changingSkills = setOf("review"), wishedSkills = mapOf("review" to true))
        }
        started.await()
        store.send(Action.SkillToggled("review", false)) {
            it.copy(wishedSkills = mapOf("review" to false))
        }
        assertEquals(listOf("review:true"), calls.value)
        release.complete(Unit)
        store.receive(Action.SkillChanged("review", true)) {
            it.copy(
                capabilities = capabilities(skill(on = true)),
                wishedSkills = mapOf("review" to false),
            )
        }
        store.receive(Action.SkillChanged("review", false)) {
            it.copy(
                capabilities = capabilities(skill(on = false)),
                changingSkills = emptySet(),
                wishedSkills = emptyMap(),
            )
        }
        store.finish()
        assertEquals(listOf("review:true", "review:false"), calls.value)
    }

    @Test fun goneSkill() = runTest {
        val store = TestStore(skillsState(skill(on = false)), ServerCapabilitiesFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                setSkillEnabled = { _, _, _ -> throw OpenCodeClientError("Gone", statusCode = 404) },
                skills = { _, _ -> emptyList() },
            )
        }
        store.send(Action.SkillToggled("review", true)) {
            it.copy(changingSkills = setOf("review"), wishedSkills = mapOf("review" to true))
        }
        store.receive(Action.SkillChangeFailed("review", true, "Gone", 404)) {
            it.copy(
                changingSkills = emptySet(),
                wishedSkills = emptyMap(),
                skillError = "This skill is gone",
                isLoading = true,
            )
        }
        store.receive(Action.Loaded(capabilities())) {
            it.copy(isLoading = false, capabilities = capabilities())
        }
        store.finish()
        assertTrue(store.state.skills.isEmpty())
    }

    @Test fun notLetInThenLetInLoads() = runTest {
        val letIn = Locked(false)
        val store = TestStore(State(server, page = Page.Skills), ServerCapabilitiesFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                skills = { _, _ ->
                    if (!letIn.value) throw OpenCodeClientError("Not yet", refusal = "phone_not_let_in")
                    listOf(skill(on = true))
                },
            )
        }
        store.send(Action.Task) { it.copy(isLoading = true) }
        store.receive(
            matches = { it is Action.LoadFailed && it.needsDoor },
            description = "LoadFailed with the door",
        ) {
            it.copy(isLoading = false, error = "Not yet", needsDoor = true)
        }
        assertTrue(store.state.needsDoor)
        letIn.set(true)
        store.send(Action.CapabilitiesChanged) { it.copy(isLoading = true, needsDoor = false, error = null) }
        store.receive(Action.Loaded(capabilities(skill(on = true)))) {
            it.copy(isLoading = false, capabilities = capabilities(skill(on = true)))
        }
        store.finish()
        assertEquals(listOf("review"), store.state.skills.map { it.id })
    }

    @Test fun stateWordsForEveryState() {
        assertEquals("Ready", Status.Connected.connectorWords)
        assertEquals("Connecting", Status.Pending.connectorWords)
        assertEquals("Needs Sign-In", Status.NeedsAuth("").connectorWords)
        assertEquals("Off", Status.Disabled.connectorWords)
        assertEquals("Couldn’t Connect", Status.Failed("exited").connectorWords)
        assertEquals("Couldn’t Connect", Status.Unknown("later").connectorWords)

        assertTrue(Status.Connected.connectorSwitchOn)
        assertTrue(Status.Pending.connectorSwitchOn)
        assertFalse(Status.NeedsAuth("").connectorSwitchOn)
        assertFalse(Status.Disabled.connectorSwitchOn)
        assertFalse(Status.Failed("exited").connectorSwitchOn)
        assertFalse(Status.Unknown("later").connectorSwitchOn)
    }

    @Test fun onMissing() {
        val missing = Json.decodeFromString<OpenCodeAutocompleteSkill>("""{"id":"review","name":"review"}""")
        assertNull(missing.on)
        assertTrue(missing.isOn)

        val off = Json.decodeFromString<OpenCodeAutocompleteSkill>("""{"id":"review","name":"review","on":false}""")
        assertEquals(false, off.on)
        assertFalse(off.isOn)
    }

    @Test fun anIDWithASlashAndSpaceIsEscapedOnce() = runTest {
        val fixture = WireFixture { WireFixture.Reply.status(204) }
        try {
            OpenCodeClient.liveValue.setSkillEnabled(fixture.server, "a/b c", true)
            val request = fixture.requests.single()
            assertEquals("POST /api/experimental/skill/a%2Fb%20c/turn", request.route)
            assertEquals("""{"on":true}""", request.bodyText)
        } finally {
            fixture.close()
        }
    }

    @Test fun aChoiceShowsAtOnceAndARefusedOneIsTakenBack() = runTest {
        val refuses = Locked(false)
        val chosen = Locked(listOf<String>())
        fun linear(may: OpenCodeMCPServer.May) = OpenCodeMCPServer("linear", Status.Connected, null, may)
        val asks = connectorCapabilities(linear(OpenCodeMCPServer.May.ask))
        val store = TestStore(connectorsState(linear(OpenCodeMCPServer.May.reads)), ServerCapabilitiesFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                setConnectorMay = { _, name, may ->
                    if (refuses.value) throw OpenCodeClientError("Nope")
                    chosen.update { it + "$name $may" }
                },
                mcpServers = { listOf(linear(OpenCodeMCPServer.May.ask)) },
            )
        }
        store.send(Action.ConnectorChosen("linear", OpenCodeMCPServer.May.reads))
        store.send(Action.ConnectorChosen("linear", OpenCodeMCPServer.May.ask)) { it.copy(capabilities = asks) }
        store.finish()
        assertEquals(listOf("linear ask"), chosen.value)
        refuses.set(true)
        store.send(Action.ConnectorChosen("linear", OpenCodeMCPServer.May.never)) {
            it.copy(capabilities = connectorCapabilities(linear(OpenCodeMCPServer.May.never)))
        }
        store.receive(Action.MCPChangeFailed("linear", "Nope")) {
            it.copy(mcpError = localized(R.string.settings_connectors_change_failed, "linear"), isLoading = true)
        }
        store.receive(Action.Loaded(asks)) { it.copy(isLoading = false, capabilities = asks) }
        store.finish()
    }

    @Test fun allowedFromAwayTakesThePhonesOwnLock() = runTest {
        var answer = PhoneLock.Answer.StayedShut
        val asked = Locked(listOf<String>())
        val chosen = Locked(listOf<String>())
        fun linear(may: OpenCodeMCPServer.May) = connectorCapabilities(OpenCodeMCPServer("linear", Status.Connected, null, may))
        val state = State(away, page = Page.Connectors, capabilities = linear(OpenCodeMCPServer.May.ask))
        val store = TestStore(state, ServerCapabilitiesFeature(), this) {
            this[PhoneLock] = PhoneLock { title, sentence -> asked.update { it + title + sentence }; answer }
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(setConnectorMay = { _, name, may -> chosen.update { it + "$name $may" } })
        }
        val allowed = Action.ConnectorChosen("linear", OpenCodeMCPServer.May.allow)
        store.send(allowed)
        store.receive(Action.LockAnswered("linear", answer))
        assertEquals(listOf("Allow Linear?", "It will use Linear without asking you, on your computer too."), asked.value)

        answer = PhoneLock.Answer.NoLock
        store.send(allowed)
        store.receive(Action.LockAnswered("linear", answer)) { it.copy(mcpError = localized(R.string.settings_connectors_no_lock)) }
        assertEquals(emptyList<String>(), chosen.value)

        answer = PhoneLock.Answer.Opened
        store.send(allowed) { it.copy(mcpError = null) }
        store.receive(Action.LockAnswered("linear", answer)) { it.copy(capabilities = linear(OpenCodeMCPServer.May.allow)) }
        // Never needs no lock, from away too.
        store.send(Action.ConnectorChosen("linear", OpenCodeMCPServer.May.never)) { it.copy(capabilities = linear(OpenCodeMCPServer.May.never)) }
        store.finish()
        assertEquals(listOf("linear allow", "linear never"), chosen.value)
        assertEquals(6, asked.value.size)
    }

    @Test fun theChoiceIsReadFromTheComputerAndSentToOneDoor() = runTest {
        val rows = """{"data":[{"name":"a","status":{"status":"connected"},"may":"never"},{"name":"b","status":{"status":"connected"}},{"name":"c","status":{"status":"connected"},"may":"later"}]}"""
        val fixture = WireFixture { if (it.route.startsWith("GET")) WireFixture.Reply.Json(200, rows) else WireFixture.Reply.status(204) }
        try {
            val servers = OpenCodeClient.liveValue.mcpServers(fixture.server)
            assertEquals("An older or a newer computer shows no choice", listOf(OpenCodeMCPServer.May.never, null, null), servers.map { it.may })
            OpenCodeClient.liveValue.setConnectorMay(fixture.server, "a b", OpenCodeMCPServer.May.allow)
            val request = fixture.requests.last()
            assertEquals("PUT /api/experimental/mcp/a%20b/may", request.route)
            assertEquals("""{"may":"allow"}""", request.bodyText)
        } finally {
            fixture.close()
        }
    }

    @Test fun signInRefusedFromAway() = runTest {
        val linear = OpenCodeMCPServer("linear", Status.NeedsAuth("Sign in"), "linear")
        val state = State(away, page = Page.Connectors, capabilities = connectorCapabilities(linear))
        val store = TestStore(state, ServerCapabilitiesFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(
                startIntegrationOAuth = { _, _ -> throw AssertionError("A sign-in is never started from away") },
            )
        }
        assertEquals(SignInOption.ChangeAtComputer, store.state.signInOption(linear))
        assertNull(store.state.signInOption(OpenCodeMCPServer("github", Status.Connected, null)))
        store.send(Action.SignInTapped("linear")) {
            it.copy(mcpError = localized(R.string.settings_connectors_sign_in_on_computer, it.server.friendlyName))
        }
        store.finish()

        val atHome = connectorsState(linear)
        assertEquals(SignInOption.Button, atHome.signInOption(linear))
        val noIntegration = connectorsState(OpenCodeMCPServer("linear", Status.NeedsAuth("Sign in"), null))
        assertEquals(SignInOption.SignInOnComputer, noIntegration.signInOption(noIntegration.capabilities!!.mcpServers.single()))
    }

    @Test fun oldPageStillWorks() = runTest {
        val loaded = OpenCodeServerCapabilities(
            location = "/Users/kit",
            mcpServers = listOf(
                OpenCodeMCPServer("github", Status.Connected, null),
                OpenCodeMCPServer("playwright", Status.Disabled, null),
            ),
            skills = listOf(skill()),
            accounts = emptyList(),
        )
        val store = TestStore(State(server), ServerCapabilitiesFeature(), this) {
            this[OpenCodeClient] = OpenCodeClient.testValue.copy(serverCapabilities = { loaded })
        }
        store.send(Action.Task) { it.copy(isLoading = true) }
        store.receive(Action.Loaded(loaded)) { it.copy(isLoading = false, capabilities = loaded) }
        store.finish()
        assertEquals(Page.Overview, store.state.page)
        assertEquals(listOf("github", "playwright"), store.state.mcpServers.map { it.name })
        assertTrue(store.state.problems.isEmpty())
        assertEquals(listOf("review"), store.state.skills.map { it.id })
    }
}
