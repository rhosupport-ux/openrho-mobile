// OpenRho origin: new test file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.feature.voice.VoiceFeatureTestSupport.Harness
import ai.opencode.feature.voice.VoiceFeatureTestSupport.LockIsolated
import ai.opencode.feature.voice.VoiceFeatureTestSupport.append
import ai.opencode.feature.voice.VoiceFeatureTestSupport.copy
import ai.opencode.feature.voice.VoiceFeatureTestSupport.voiceCall
import ai.opencode.feature.voice.VoiceFeatureTestSupport.voiceTest
import ai.opencode.feature.voice.VoiceFeatureTestSupport.voiceWork
import ai.opencode.core.dependencies.DateClient
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.OpenCodeSession
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.Instant

/**
 * The omni brain learns every target change through the typed seam. A draft
 * becoming a session (including while the call is still connecting) and a call
 * moved onto a draft both reach the server as a typed retarget — local state
 * alone is never the server's identity.
 */
class VoiceFeatureOmniTargetTests {
    private val server = OpenCodeServer(url = "http://localhost:4096", username = "", password = "")
    private val adopted = OpenCodeSession(id = "ses_adopted", serverTitle = "Adopted", projectID = "p", directory = "/Users/kit/draft", updatedAt = VoiceFeatureTestSupport.distantPast)
    private val other = OpenCodeSession(id = "ses_b", serverTitle = "Other", projectID = "p", directory = "/Users/kit/other", updatedAt = VoiceFeatureTestSupport.distantPast)

    private class Retargets {
        val calls = LockIsolated(listOf<RhoOmniOptions>())
    }

    /** A live omni call the way a start on a draft left it. */
    private fun Harness.draftCall(phase: VoiceFeature.State.Phase): VoiceFeature.State = state {
        VoiceFeature.State(server, draftDirectory = "/Users/kit/draft", model = null)
            .copy(activeRoute = VoiceRoute.serverRhoOmni)
            .withPhase(phase)
            .copy(startedTarget = VoiceWorkTarget(server = server, sessionID = null, directory = "/Users/kit/draft"))
    }

    /** A live omni call the way a start on a session left it. */
    private fun sessionCall(sessionID: String = "ses_a"): VoiceFeature.State {
        val target = VoiceWorkTarget(server = server, sessionID = sessionID, directory = "/Users/kit/other")
        return VoiceFeature.State(
            target = target,
            sessionTitle = "Other",
            tail = VoiceTranscriptTail(),
            activeRoute = VoiceRoute.serverRhoOmni,
        ).withPhase(VoiceFeature.State.Phase.Live).copy(startedTarget = target)
    }

    private fun Harness.storeWith(retargets: Retargets, state: VoiceFeature.State) = store(state) {
        this[DateClient] = DateClient.constant(Instant.ofEpochSecond(0))
        voiceCall {
            copy(
                retarget = {},
                retargetOmni = { retargets.calls.append(it) },
                updateInstructions = { _, _ -> },
            )
        }
        voiceWork { copy(recentMessages = { _, _, _ -> emptyList() }) }
    }

    @Test fun adoptingTheDraftsSessionTellsTheOmniBrainTheAdoptedSession() = voiceTest { h ->
        val retargets = Retargets()
        val store = h.storeWith(retargets, h.draftCall(VoiceFeature.State.Phase.Live))
        store.exhaustive = false

        store.send(VoiceFeature.Action.DraftSessionCreated(adopted))
        store.finish()

        assertEquals(
            listOf(RhoOmniOptions(brain = RhoOmniBrain.openrhoSession, targetSessionID = "ses_adopted", voice = null)),
            retargets.calls.value,
        )
    }

    @Test fun aDraftsFirstRequestAdoptingItsSessionTellsTheOmniBrainToo() = voiceTest { h ->
        val retargets = Retargets()
        val base = h.draftCall(VoiceFeature.State.Phase.Live)
        val captured = base.tail.capture()
        val state = base.copy(
            tail = captured.tail,
            pendingWork = listOf(
                VoiceFeature.State.PendingWork(callID = "call_1", capture = captured.capture, target = null, move = 0),
            ),
        )
        val store = h.storeWith(retargets, state)
        store.exhaustive = false

        store.send(VoiceFeature.Action.SessionStarted(callID = "call_1", session = adopted))
        store.finish()

        assertEquals(
            listOf(RhoOmniOptions(brain = RhoOmniBrain.openrhoSession, targetSessionID = "ses_adopted", voice = null)),
            retargets.calls.value,
        )
    }

    @Test fun aDraftCreatedWhileConnectingSynchronizesTheTargetOnConnect() = voiceTest { h ->
        val retargets = Retargets()
        val store = h.storeWith(retargets, h.draftCall(VoiceFeature.State.Phase.Connecting))
        store.exhaustive = false

        store.send(VoiceFeature.Action.DraftSessionCreated(adopted))
        store.send(VoiceFeature.Action.CallEvent(VoiceCallEvent.Connected))
        store.finish()

        assertEquals(
            listOf(
                RhoOmniOptions(brain = RhoOmniBrain.openrhoSession, targetSessionID = "ses_adopted", voice = null),
                RhoOmniOptions(brain = RhoOmniBrain.openrhoSession, targetSessionID = "ses_adopted", voice = null),
            ),
            retargets.calls.value,
        )
        store.finish()
    }

    @Test fun movingToADraftTellsTheOmniBrainToDetachToConversation() = voiceTest { h ->
        val retargets = Retargets()
        val moved = h.state { sessionCall().retargetToDraft(directory = "/Users/kit/draft", model = null) }
        val store = h.storeWith(retargets, moved)
        store.exhaustive = false

        store.send(VoiceFeature.Action.TargetChanged)
        store.finish()

        assertEquals(
            listOf(RhoOmniOptions(brain = RhoOmniBrain.conversation, targetSessionID = null, voice = null)),
            retargets.calls.value,
        )
    }

    @Test fun aSessionMoveStillSendsTheTypedTarget() = voiceTest { h ->
        val retargets = Retargets()
        val moved = h.state { sessionCall().retarget(other) }
        val store = h.storeWith(retargets, moved)
        store.exhaustive = false

        store.send(VoiceFeature.Action.TargetChanged)
        store.finish()

        assertEquals(
            listOf(RhoOmniOptions(brain = RhoOmniBrain.openrhoSession, targetSessionID = "ses_b", voice = null)),
            retargets.calls.value,
        )
    }
}
