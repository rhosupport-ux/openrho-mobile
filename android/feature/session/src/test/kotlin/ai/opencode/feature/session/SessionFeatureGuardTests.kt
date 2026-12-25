package ai.opencode.feature.session

import ai.opencode.core.sharing.ExperimentalFeature
import ai.opencode.core.sharing.ExperimentalFeatures
import ai.opencode.feature.composer.RequestDockFeature
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionTestSupport.LockIsolated
import ai.opencode.feature.session.SessionTestSupport.receive
import ai.opencode.feature.session.SessionTestSupport.sessionTest
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.model.GuardAnswer
import ai.opencode.server.model.GuardMode
import ai.opencode.server.model.GuardScope
import ai.opencode.server.model.OpenCodePendingRequests
import ai.opencode.server.model.OpenCodePermissionRequest
import ai.opencode.server.model.GuardState
import ai.opencode.server.model.OpenCodePermissionReply
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SessionFeatureGuardTests {
    private val json = Json { ignoreUnknownKeys = true }

    private fun permission(): OpenCodePermissionRequest = json.decodeFromString(
        OpenCodePermissionRequest.serializer(),
        """{"id":"per_guard","sessionID":"ses_guard","action":"bash","resources":["rm -r summer"],"metadata":{"guard":{"folder":"/home/a/holiday","always":["folder","everywhere"],"findings":[{"kind":"delete","say":"delete.folder","title":"delete folder","target":"/home/a/holiday/summer","allows":"delete in holiday","undo":"no"}]}}}""",
    )

    private val finished: (Action) -> Boolean = {
        it is Action.RequestDock && it.action is RequestDockFeature.Action.ResponseFinished
    }

    @Test
    fun alwaysIsSentOnlyWhereTheCardOffersIt() = sessionTest { harness ->
        val session = SessionTestSupport.testSession(id = "ses_guard")
        val request = permission()
        val sent = LockIsolated(emptyList<GuardAnswer>())
        val state = harness.makeState(session = session).copy(
            requestDock = RequestDockFeature.State(permissionRequests = listOf(request)),
        )
        val store = harness.store(state) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                allowGuarded = { _, _, _, _, answer -> sent.update { it + answer } },
                familyPendingRequests = { _, _, _ -> OpenCodePendingRequests(permissions = emptyList(), forms = emptyList()) },
            )
        }
        store.exhaustive = false
        store.send(Action.RequestDock(RequestDockFeature.Action.GuardAllowTapped(request.id, OpenCodePermissionReply.Always, GuardAnswer(scope = GuardScope.Server))))
        assertTrue(sent.value.isEmpty())
        store.send(Action.RequestDock(RequestDockFeature.Action.GuardAllowTapped(request.id, OpenCodePermissionReply.Always, GuardAnswer(scope = GuardScope.Folder))))
        store.receive(finished, "requestResponseFinished")
        assertEquals(listOf(GuardAnswer(scope = GuardScope.Folder)), sent.value)
    }

    @Test
    fun menuChoiceSetsAskAndCannotSwitchOnJustGo() = sessionTest { harness ->
        val session = SessionTestSupport.testSession(id = "ses_guard")
        val sent = LockIsolated(emptyList<GuardMode>())
        val state = harness.makeState(session = session).copy(
            guardState = GuardState(GuardState.Choice(GuardMode.Big), from = "chat", chosen = true),
            guardStateSessionID = session.id,
        )
        val store = harness.store(state) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                setGuardMode = { _, _, mode -> sent.update { it + mode } },
                guardState = { _, _ -> GuardState(GuardState.Choice(GuardMode.Ask), from = "chat", chosen = true) },
            )
        }
        store.exhaustive = false
        store.send(Action.GuardModeTapped(GuardMode.Ask))
        store.receive({ it is Action.GuardStateLoaded }, "guardStateLoaded")
        assertEquals(listOf(GuardMode.Ask), sent.value)
        assertEquals(GuardMode.Ask, store.state.guardState?.now?.mode)
        store.send(Action.GuardModeTapped(GuardMode.Go))
        assertEquals(listOf(GuardMode.Ask), sent.value)
    }

    @Test
    fun menuOpensWithTheLiveChoiceAndHidesAnOlderComputer() = sessionTest { harness ->
        val session = SessionTestSupport.testSession(id = "ses_guard")
        val expected = GuardState(GuardState.Choice(GuardMode.Big), from = "chat", chosen = true)
        val store = harness.store(harness.makeState(session = session)) {
            this[OpenCodeClient] = this[OpenCodeClient].copy(guardState = { _, _ -> expected })
        }
        store.exhaustive = false
        store.send(Action.GuardStateRequested)
        store.receive({ it is Action.GuardStateLoaded }, "guardStateLoaded")
        assertEquals(expected, store.state.guardState)
        assertEquals(session.id, store.state.guardStateSessionID)
        store.send(Action.GuardStateLoaded(session.id, Result.success(null)))
        assertEquals(null, store.state.guardState)
        assertEquals(null, store.state.guardStateSessionID)
    }

    @Test
    fun autoAcceptDoesNotBypassGuardedRequests() = sessionTest { harness ->
        val session = SessionTestSupport.testSession(id = "ses_guard")
        val request = permission()
        val accepted = LockIsolated(emptyList<String>())
        val store = harness.store(harness.makeState(session = session)) {
            this[ExperimentalFeatures] = ExperimentalFeatures.enabling(setOf(ExperimentalFeature.autoAcceptPermissions))
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                replyPermission = { _, _, id, reply, _ -> accepted.update { it + "$id:$reply" } },
            )
        }
        store.exhaustive = false
        store.send(
            Action.PendingRequestsResponse(
                session.id,
                Result.success(OpenCodePendingRequests(permissions = listOf(request), forms = emptyList())),
            ),
        )
        store.finish()
        assertEquals(listOf(request), store.state.permissionRequests)
        assertTrue(accepted.value.isEmpty())
    }

    @Test
    fun aChatLetInAloneOnlyGoesBackToAsking() {
        assertEquals(GuardMode.entries, guardChoices(GuardMode.Ask, onlyChats = false))
        assertEquals(emptyList<GuardMode>(), guardChoices(GuardMode.Ask, onlyChats = true))
        assertEquals(listOf(GuardMode.Ask, GuardMode.Big), guardChoices(GuardMode.Big, onlyChats = true))
        assertEquals(listOf(GuardMode.Ask, GuardMode.Go), guardChoices(GuardMode.Go, onlyChats = true))
    }
}
