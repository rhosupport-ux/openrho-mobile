// OpenRho origin: new test file for OpenRho's universal Listen (spec §13).
package ai.opencode.feature.session

import ai.opencode.core.dependencies.DependencyValues
import ai.opencode.core.dependencies.UuidClient
import ai.opencode.feature.composer.DictationClient
import ai.opencode.feature.composer.DictationFeature
import ai.opencode.feature.session.SessionFeature.Action
import ai.opencode.feature.session.SessionTestSupport.LockIsolated
import ai.opencode.feature.session.SessionTestSupport.append
import ai.opencode.feature.session.SessionTestSupport.sessionTest
import ai.opencode.feature.session.SessionTestSupport.settle
import ai.opencode.feature.session.SessionTestSupport.testSession
import ai.opencode.feature.voice.ListenClient
import ai.opencode.feature.voice.ListenPlayback
import ai.opencode.feature.voice.SpeechAudio
import ai.opencode.feature.voice.SpeechClient
import ai.opencode.feature.voice.SpeechSupport
import ai.opencode.feature.voice.VoiceCallClient
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.model.OpenCodeDelivery
import ai.opencode.server.model.OpenCodePendingRequests
import ai.opencode.server.model.OpenCodeTranscriptItem
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emptyFlow
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Dictation's whole run — touch down to the sent or dropped words — stays on
 * the `DictationClient` seam: the speech (Listen), call, and other voice
 * clients hear nothing, and the press's token gates every call.
 */
class SessionDictationBoundaryTests {
    private val sentID = FailedSendsSupport.sentID

    /** Any touch of the voice-side clients a dictation run must never make. */
    private class VoiceBoundary {
        val calls = LockIsolated(listOf<String>())
        val speech = SpeechClient(
            support = { calls.append("speech.support"); SpeechSupport.supported },
            synthesize = { _, _ -> calls.append("speech.synthesize"); SpeechAudio(byteArrayOf(0), "audio/mpeg") },
        )
        val listen = ListenClient(
            state = MutableStateFlow(ListenPlayback.Idle),
            toggle = { _, _, _, _ -> calls.append("listen.toggle") },
            stop = { calls.append("listen.stop") },
        )
        val call = VoiceCallClient(
            start = { _, _ -> calls.append("call.start"); emptyFlow() },
            completeFunction = { _, _ -> calls.append("call.completeFunction") },
            noteProgressActivity = { _, _ -> calls.append("call.noteProgressActivity") },
            stopProgressLine = { calls.append("call.stopProgressLine") },
            announce = { _, _, _ -> calls.append("call.announce") },
            cancelPendingAnnouncements = { calls.append("call.cancelPendingAnnouncements") },
            closeDelegation = { _, _ -> calls.append("call.closeDelegation") },
            retarget = { calls.append("call.retarget") },
            setMuted = { calls.append("call.setMuted") },
            setAtEar = { calls.append("call.setAtEar") },
            updateInstructions = { _, _ -> calls.append("call.updateInstructions") },
            end = { calls.append("call.end") },
            delegatorRound = { calls.append("call.delegatorRound"); Result.failure(AssertionError("unreachable")) },
            submitDelegatorInput = { _, _ -> calls.append("call.submitDelegatorInput"); false },
            updateDelegatorInstructions = { calls.append("call.updateDelegatorInstructions") },
            nextUserWords = { calls.append("call.nextUserWords") },
        )
    }

    /** Logs its calls with their press tokens; the mic's words are the test's to drive. */
    private class DictationLog(finalWords: String? = null) {
        val calls = LockIsolated(listOf<String>())
        val feed = Channel<String>(Channel.UNLIMITED)
        val client = DictationClient(
            begin = { calls.append("begin"); 7 },
            start = { press -> calls.append("start:$press"); feed },
            ends = { press, end -> calls.append("ends:$press:$end") },
            stop = { press ->
                calls.append("stop:$press")
                finalWords?.let { feed.trySend(it) }
                feed.close()
            },
            cancel = { press -> calls.append("cancel:$press") },
        )
    }

    private fun DependencyValues.Builder.sendClient(session: ai.opencode.server.model.OpenCodeSession, expectedText: String) {
        this[UuidClient] = UuidClient.incrementing()
        this[OpenCodeClient] = this[OpenCodeClient].copy(
            sendPrompt = { _, _, text, _, _, _, _ -> assertEquals(expectedText, text) },
            waitForIdle = { _, _ -> },
            getSession = { _, _ -> session },
            transcript = { _, _, _ -> emptyList() },
            familyPendingRequests = { _, _, _ -> OpenCodePendingRequests(permissions = emptyList()) },
            pendingInputs = { _, _ -> emptyList() },
        )
    }

    private suspend fun until(condition: () -> Boolean) {
        repeat(500) {
            if (condition()) return
            delay(2)
        }
    }

    @Test fun aDictationRunToSendOnlyTouchesTheDictationSeam() = sessionTest { h ->
        val session = testSession(directory = "/tmp/demo")
        val dictation = DictationLog(finalWords = "Send these words")
        val boundary = VoiceBoundary()
        val store = h.store(h.makeState(session = session)) {
            this[DictationClient] = dictation.client
            this[SpeechClient] = boundary.speech
            this[ListenClient] = boundary.listen
            this[VoiceCallClient] = boundary.call
            sendClient(session, "Send these words")
        }
        store.exhaustive = false

        store.send(Action.micPressBegan) {
            it.withDictationPhase(DictationFeature.Phase.Preparing).withDictationHold(DictationFeature.Hold(text = ""))
        }
        store.receive(Action.dictationReady) { it.withDictationPhase(DictationFeature.Phase.Recording) }
        dictation.feed.trySend("Send these")
        store.receive(Action.dictationUpdated("Send these")) {
            it.withDictationHold(DictationFeature.Hold(text = "Send these"))
        }
        assertEquals("", store.state.draft)
        store.send(Action.micPressReleased) {
            it.withDictationPhase(DictationFeature.Phase.Finishing(send = OpenCodeDelivery.Steer))
        }
        store.receive(Action.dictationUpdated("Send these words")) {
            it.withDictationHold(DictationFeature.Hold(text = "Send these words"))
        }
        store.receive(Action.dictationStopped(errorMessage = null)) {
            it.withDictationPhase(DictationFeature.Phase.Idle).withDictationHold(null).withDraft("Send these words")
        }
        store.receive(Action.DeferredSendReady(OpenCodeDelivery.Steer)) {
            it.copy(
                optimisticPromptIDs = setOf(sentID),
                items = listOf(OpenCodeTranscriptItem.UserText(id = sentID, text = "Send these words")),
            ).withDraft("")
        }

        assertEquals(listOf("begin", "start:7", "ends:7:Send", "stop:7", "cancel:7"), dictation.calls.value)
        assertEquals(emptyList<String>(), boundary.calls.value)
    }

    @Test fun aCancelledDictationRunOnlyTouchesTheDictationSeam() = sessionTest { h ->
        val dictation = DictationLog()
        val boundary = VoiceBoundary()
        val store = h.store(h.makeState()) {
            this[DictationClient] = dictation.client
            this[SpeechClient] = boundary.speech
            this[ListenClient] = boundary.listen
            this[VoiceCallClient] = boundary.call
            this[OpenCodeClient] = this[OpenCodeClient].copy(
                sendPrompt = { _, _, _, _, _, _, _ -> throw AssertionError("A cancelled press must not send") },
            )
        }
        store.exhaustive = false

        store.send(Action.micPressBegan) {
            it.withDictationPhase(DictationFeature.Phase.Preparing).withDictationHold(DictationFeature.Hold(text = ""))
        }
        store.receive(Action.dictationReady) { it.withDictationPhase(DictationFeature.Phase.Recording) }
        dictation.feed.trySend("Drop these")
        store.receive(Action.dictationUpdated("Drop these")) {
            it.withDictationHold(DictationFeature.Hold(text = "Drop these"))
        }
        store.send(Action.micPressCancelled) {
            it.withDictationPhase(DictationFeature.Phase.Idle).withDictationHold(null)
        }
        until { dictation.calls.value.size == 3 }
        settle()

        assertEquals(listOf("begin", "start:7", "cancel:7"), dictation.calls.value)
        assertEquals(emptyList<String>(), boundary.calls.value)
        assertEquals("", store.state.draft)
    }
}
