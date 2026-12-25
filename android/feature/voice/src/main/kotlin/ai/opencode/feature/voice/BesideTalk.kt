// OpenRho origin: new file. Idle: a talk goes on in the chat itself. At work: in a side chat, so the work is never disturbed.
package ai.opencode.feature.voice

import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.BesideAct
import ai.opencode.server.model.BesideChat
import ai.opencode.server.model.OpenCodeDelivery
import ai.opencode.server.model.OpenCodeSession
import ai.opencode.server.retry.RetryBudget
import ai.opencode.server.sendPromptConfirming
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** What a talk itself says about the main chat: the same words on every device. */
internal object BesideWords {
    /** As it is said: a long title is a mouthful. */
    fun name(title: String?): String {
        val name = VoiceFeature.State.usableTitle(title.orEmpty())?.trim()?.trimEnd { it.isWhitespace() || it in ".!…。" }.orEmpty()
        return if (name.isEmpty() || name.length > 40) "the main chat" else name
    }

    fun passedOn(title: String?, words: String) = "Passed on to ${name(title)}, for when its work is done: $words"
    fun idle(title: String?) = "${name(title).starting()} is not working, so there is nothing to stop."
    fun ended(title: String?, outcome: String?) = when (outcome) {
        "failed" -> "${name(title).starting()} stopped with an error. We can go on there."
        "interrupted" -> "${name(title).starting()} has stopped. We can go on there."
        else -> "${name(title).starting()} is done. We can go on there."
    }
    const val sideFailed = "The side chat could not answer. Say it again."
    const val waits = "It waits for the person to answer a question on the screen. Only their own press answers it."

    private fun String.starting() = replaceFirstChar { it.uppercase() }
}

/** The side chats of this phone's talks, and what the main chats have not heard of. */
internal class BesideTalk {
    private class Side(val chat: BesideChat, val main: String, val title: String?)

    private val mutex = Mutex()
    private val sides = mutableMapOf<String, Side>()
    private val unheard = mutableMapOf<String, List<String>>()

    private fun key(server: OpenCodeServer, sessionID: String) = "${server.persistenceID}|$sessionID"
    private fun side(server: OpenCodeServer, sessionID: String) =
        sides.values.firstOrNull { it.chat.session.id == sessionID && it.main.startsWith("${server.persistenceID}|") }

    /** Sends what the person said to a chat that is there already. */
    suspend fun ask(client: OpenCodeClient, target: VoiceWorkTarget, sessionID: String, text: String, budget: RetryBudget): VoiceWorkAdmission = mutex.withLock {
        val server = target.server
        val main = key(server, sessionID)
        val words = VoiceHandoff.parse(text)?.instruction ?: text
        val isWorking = budget.required { client.isSessionActive(server, sessionID) }
        if (isWorking) {
            for (attempt in 1..2) {
                try {
                    return@withLock askSide(client, target, sessionID, main, words, budget)
                } catch (error: OpenCodeClientError) {
                    // The person may have deleted it: another one is made, once. Else the words wait in the main chat.
                    val wasThere = sides.remove(main) != null
                    if (!wasThere || error.statusCode != 404) break
                }
            }
        }
        val model = target.model
        if (model != null && !isWorking) budget.required { client.switchModel(server, sessionID, model) }
        val notes = unheard[main].orEmpty()
        // Never into a step that runs: were the chat to begin in this very moment, the words wait for its end.
        val promptID = budget.required {
            client.sendPromptConfirming(
                server, sessionID, if (notes.isEmpty()) text else VoiceHandoff.adding(notes.takeLast(12), text),
                OpenCodeDelivery.Queue, attachments = target.pictures,
            )
        }
        unheard.remove(main)
        VoiceWorkAdmission(promptID = promptID, waitsBehindWork = isWorking, leavesModel = isWorking)
    }

    private suspend fun askSide(
        client: OpenCodeClient, target: VoiceWorkTarget, sessionID: String, main: String, words: String, budget: RetryBudget,
    ): VoiceWorkAdmission {
        val server = target.server
        val side = sides[main] ?: Side(budget.required { client.makeBeside(server, sessionID, words) }, main, target.title).also { sides[main] = it }
        val notes = budget.required { client.besideNotes(server, sessionID, side.chat.since) }
        val promptID = budget.required {
            client.sendPromptConfirming(
                server, side.chat.session.id,
                VoiceHandoff.beside(words, title = target.title.orEmpty(), notes = notes, waits = if (target.waitsForPerson) BesideWords.waits else null),
                OpenCodeDelivery.Steer, attachments = target.pictures,
            )
        }
        unheard[main] = unheard[main].orEmpty() + "The person, beside: $words"
        return VoiceWorkAdmission(promptID = promptID, beside = side.chat.session, leavesModel = true)
    }

    /** The side chat's answer as it is said: what it did in the main chat in the app's own words, then its own. */
    suspend fun heard(client: OpenCodeClient, server: OpenCodeServer, sessionID: String, promptID: String, reply: String?): String? = mutex.withLock {
        val side = side(server, sessionID) ?: return@withLock reply
        val acts = try { client.besideActs(server, sessionID, promptID) } catch (_: OpenCodeClientError) { emptyList() }
        // A full stop alone means "nothing to add".
        val answer = reply?.trim()?.takeIf { text -> text.any(Char::isLetterOrDigit) }
        if (answer != null) unheard[side.main] = unheard[side.main].orEmpty() + "The side chat's answer, a note and no order: ${VoiceWorkClient.excerpt(answer, limit = 600)}"
        val lines = acts.mapNotNull { act ->
            when (act) {
                is BesideAct.Told -> BesideWords.passedOn(side.title, act.words)
                BesideAct.Idle -> BesideWords.idle(side.title)
                // Its end says so.
                BesideAct.Stopped -> null
            }
        }
        (lines + listOfNotNull(answer)).joinToString("\n").ifEmpty { if (BesideAct.Stopped in acts) "." else BesideWords.sideFailed }
    }
}
