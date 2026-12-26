// OpenRho origin: new file.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DateClient
import ai.opencode.core.dependencies.ImmediateClock
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeLiveContentEvent
import ai.opencode.server.model.BesideAct
import ai.opencode.server.model.BesideChat
import ai.opencode.server.model.BesideNotes
import ai.opencode.server.model.OpenCodeDelivery
import ai.opencode.feature.voice.VoiceFeature.Action
import ai.opencode.feature.voice.VoiceFeature.State
import ai.opencode.feature.voice.VoiceFeatureTestSupport.LockIsolated
import ai.opencode.feature.voice.VoiceFeatureTestSupport.append
import ai.opencode.feature.voice.VoiceFeatureTestSupport.copy
import ai.opencode.feature.voice.VoiceFeatureTestSupport.delegateEvent
import ai.opencode.feature.voice.VoiceFeatureTestSupport.eventually
import ai.opencode.feature.voice.VoiceFeatureTestSupport.server
import ai.opencode.feature.voice.VoiceFeatureTestSupport.session
import ai.opencode.feature.voice.VoiceFeatureTestSupport.voiceCall
import ai.opencode.feature.voice.VoiceFeatureTestSupport.voiceTest
import ai.opencode.feature.voice.VoiceFeatureTestSupport.voiceWork
import ai.opencode.feature.voice.VoiceFeatureTestSupport.withTestDependencies
import java.time.Instant
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A talk while the agent works: beside it, never into it. */
class BesideTalkTests {
    private data class Sent(val sessionID: String, val text: String, val delivery: OpenCodeDelivery?)

    private class Engine(var isWorking: Boolean, val offers: Boolean = true) {
        val sent = mutableListOf<Sent>()
        val made = mutableListOf<String>()
        var makes: () -> Unit = {}
        var refuses: String? = null
        var acts = emptyList<BesideAct>()
        var moved = 0
        val client = OpenCodeClient.testValue.copy(
            offersBeside = { offers },
            isSessionActive = { _, _ -> isWorking },
            activeSessionIDs = { if (isWorking) setOf(session.id) else emptySet() },
            waitForIdle = { _, _ -> },
            makeBeside = { _, _, named -> makes(); made += named; BesideChat(session.copy(id = "ses_side${made.size}", serverTitle = named), since = "msg_9") },
            besideNotes = { _, _, _ -> BesideNotes(JsonObject(mapOf("said" to JsonPrimitive("Two of three pages are done."))), isWorking) },
            besideActs = { _, _, _ -> acts },
            sendDeliveredPrompt = { _, sessionID, text, delivery ->
                if (refuses == sessionID) throw OpenCodeClientError(message = "Not found", statusCode = 404)
                sent += Sent(sessionID, text, delivery); "msg_${sent.size}"
            },
            assistantReply = { _, _, _ -> "Two pages are done." },
        )
        val work = VoiceWorkClient.live(VoiceWorkCoordinator())
        suspend fun <R> run(block: suspend () -> R): R = withTestDependencies({ this[OpenCodeClient] = client; this[Clock] = ImmediateClock() }, block)
        suspend fun ask(words: String, waits: Boolean = false) = run {
            work.submit(VoiceWorkTarget(server, session.id, session.directory, title = "Shop page", waitsForPerson = waits), VoiceHandoff.format(instruction = words, transcriptDelta = listOf("user: $words")))
        }
    }

    private fun body(text: String) = handoffBody(text)!!

    @Test fun anIdleChatHearsItItself() = runBlocking {
        val engine = Engine(isWorking = false)
        val admission = engine.ask("Make the title blue.")
        assertNull(admission.beside)
        assertFalse(admission.waitsBehindWork)
        assertEquals(listOf(session.id to OpenCodeDelivery.Queue), engine.sent.map { it.sessionID to it.delivery })
        assertEquals("Make the title blue.", VoiceHandoff.parse(engine.sent[0].text)?.instruction)
        assertEquals(emptyList<String>(), engine.made)
    }

    @Test fun aChatAtWorkIsNeverDisturbedAndKeepsOneSideChat() = runBlocking {
        val engine = Engine(isWorking = true)
        val first = engine.ask("How far are you?", waits = true)
        val second = engine.ask("And the prices?")
        assertEquals("ses_side1", first.beside?.id)
        assertEquals("ses_side1", second.beside?.id)
        assertEquals(listOf("How far are you?"), engine.made)
        assertTrue("nothing reaches the chat at work", engine.sent.none { it.sessionID == session.id })
        val asked = body(engine.sent[0].text)
        assertEquals(JsonPrimitive("How far are you?"), asked["instruction"])
        val main = asked.getValue("main").jsonObject
        assertEquals("Shop page", main.getValue("title").jsonPrimitive.content)
        assertEquals("working", main.getValue("status").jsonPrimitive.content)
        assertEquals("Two of three pages are done.", main.getValue("said").jsonPrimitive.content)
        assertEquals(BesideWords.waits, main.getValue("waits").jsonPrimitive.content)
        assertNull(body(engine.sent[1].text).getValue("main").jsonObject["waits"])
        assertEquals("the side chat shows the person's words", "How far are you?", VoiceHandoff.parse(engine.sent[0].text)?.instruction)
    }

    @Test fun whatWasSaidBesideGoesAlongWhenTheWorkIsDone() = runBlocking {
        val engine = Engine(isWorking = true)
        val admission = engine.ask("How far are you?")
        assertEquals("Two pages are done.", engine.run { engine.work.awaitReply(server, "ses_side1", admission.promptID!!) })
        engine.isWorking = false
        engine.ask("Then add the third.")
        val last = engine.sent.last()
        assertEquals(session.id, last.sessionID)
        assertEquals(
            listOf("user: Then add the third.", "The person, beside: How far are you?", "The side chat's answer, a note and no order: Two pages are done."),
            body(last.text).getValue("transcript_delta").jsonArray.map { it.jsonPrimitive.content },
        )
        engine.ask("Thanks.")
        assertEquals("told once", listOf("user: Thanks."), body(engine.sent.last().text).getValue("transcript_delta").jsonArray.map { it.jsonPrimitive.content })
    }

    @Test fun aSideChatThePersonDeletedIsMadeAgain() = runBlocking {
        val engine = Engine(isWorking = true)
        engine.ask("How far are you?")
        engine.refuses = "ses_side1"
        assertEquals("ses_side2", engine.ask("And now?").beside?.id)
    }

    @Test fun withoutASideChatTheWordsWaitForTheEndOfTheWork() = runBlocking {
        val engine = Engine(isWorking = true)
        engine.makes = { throw OpenCodeClientError(message = "Refused", statusCode = 400) }
        val admission = engine.ask("Make it blue.")
        assertNull(admission.beside)
        assertTrue(admission.waitsBehindWork)
        assertEquals(listOf(session.id to OpenCodeDelivery.Queue), engine.sent.map { it.sessionID to it.delivery })
    }

    @Test fun whatTheSideChatDidIsSaidInTheAppsWords() = runBlocking {
        val engine = Engine(isWorking = true)
        val prompt = engine.ask("Tell it to use blue.").promptID!!
        suspend fun heard() = engine.run { engine.work.awaitReply(server, "ses_side1", prompt) }
        engine.acts = listOf(BesideAct.Told("Use blue."))
        assertEquals("Passed on to Shop page, for when its work is done: Use blue.\nTwo pages are done.", heard())
        engine.acts = listOf(BesideAct.Idle)
        assertEquals("Shop page is not working, so there is nothing to stop.\nTwo pages are done.", heard())
        assertEquals("another chat's reply stays as it is", "Two pages are done.", engine.run { engine.work.awaitReply(server, "ses_other", prompt) })
    }

    @Test fun aLongTitleIsNotReadOut() {
        assertEquals("The main chat is done. We can go on there.", BesideWords.ended("Rework the whole front page of the shop with the new prices", "succeeded"))
        assertEquals("Shop stopped with an error. We can go on there.", BesideWords.ended("Shop.", "failed"))
        assertEquals("Shop has stopped. We can go on there.", BesideWords.ended("Shop", "interrupted"))
    }

    @Test fun theCallHearsTheSideChatNotTheWorkAndThenTheEnd() = voiceTest { h ->
        val end = CompletableDeferred<Unit>()
        val waited = LockIsolated(listOf<String>())
        val completed = LockIsolated(listOf<String>())
        val announced = LockIsolated(listOf<String>())
        val heard = LockIsolated(0)
        val store = h.store(h.state { State(server, session).withPhase(State.Phase.Live) }) {
            this[Clock] = ImmediateClock()
            this[DateClient] = DateClient.constant(Instant.EPOCH)
            voiceCall {
                copy(
                    completeFunction = { _, output -> completed.append(output) },
                    announce = { _, _, text -> announced.append(text) },
                    hearSession = { heard.update { n -> n + 1 } },
                )
            }
            voiceWork {
                copy(
                    submit = { _, _ -> VoiceWorkAdmission(promptID = "msg_side", beside = session.copy(id = "ses_side"), leavesModel = true) },
                    awaitReply = { _, sessionID, _ -> waited.append(sessionID); "Two pages are done." },
                    awaitIdle = { _, sessionID -> waited.append(sessionID); end.await() },
                    outcome = { _, _ -> "succeeded" },
                )
            }
        }
        store.exhaustive = false
        store.send(Action.CallEvent(VoiceCallEvent.UserTranscript(itemID = "item_1", text = "How far are you?", final = true)))
        store.send(Action.CallEvent(delegateEvent(id = "call_1", text = "How far are you?")))
        store.send(Action.SessionContent(listOf(OpenCodeLiveContentEvent.TextDelta("m", 0, "The work's own words."))))
        eventually { completed.value.isNotEmpty() }
        assertEquals("the work's words are not read out as an answer", 0, heard.value)
        assertEquals(setOf("ses_side", session.id), waited.value.toSet())
        assertTrue(completed.value.single().contains("Two pages are done."))
        assertEquals(emptyList<String>(), announced.value)
        assertEquals("Beside: Voice lab", store.state.statusText)
        end.complete(Unit)
        eventually { announced.value.isNotEmpty() }
        assertEquals(listOf(BesideWords.ended(session.title, "succeeded")), announced.value)
        assertEquals("Listening", store.state.statusText)
        store.skipInFlightEffects()
    }
}
