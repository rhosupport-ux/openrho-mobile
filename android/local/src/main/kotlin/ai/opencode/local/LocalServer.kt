package ai.opencode.local

import ai.opencode.core.strings.localized
import ai.opencode.core.ui.ThisDevice
import ai.opencode.engine.NoAnswer
import ai.opencode.engine.PhoneChatEvent
import ai.opencode.engine.PhoneMessage
import ai.opencode.engine.ToolAnswer
import ai.opencode.engine.ToolQuestion
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.OpenCodeServerEvent
import ai.opencode.server.model.OpenCodeHomeSnapshot
import ai.opencode.server.model.OpenCodeJSONValue
import ai.opencode.server.OpenCodeLiveContentEvent
import ai.opencode.server.model.OpenCodeModelRef
import ai.opencode.server.model.OpenCodePermissionReply
import ai.opencode.server.model.OpenCodePermissionRequest
import ai.opencode.server.model.OpenCodeProject
import ai.opencode.server.model.OpenCodeSession
import ai.opencode.server.model.OpenCodeToolCall
import ai.opencode.server.model.OpenCodeTranscriptItem
import ai.opencode.server.model.SessionTitle
import java.io.File
import java.io.IOException
import java.time.Instant
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

/** The phone itself, as one more server in the list. Nothing sent to it leaves the phone. */
val OpenCodeServer.isThisPhone: Boolean get() = url == THIS_PHONE_URL

fun thisPhoneServer(): OpenCodeServer = OpenCodeServer(url = THIS_PHONE_URL, username = "", password = "", name = thisPhoneName())

internal const val THIS_PHONE_URL = "phone://local"

internal fun thisPhoneName(): String = localized(if (ThisDevice.isTablet) R.string.local_this_tablet else R.string.local_this_phone)

/** A running chat: takes the next message, answers in events. `PhoneChat.send` in the app. */
typealias Talk = (text: String) -> Flow<PhoneChatEvent>

/** Makes the running chat for a session. The app decides the model, the tools and the opening words. */
typealias MakeTalk = suspend (model: OpenCodeModelRef?, history: List<PhoneMessage>, always: Set<String>, ask: suspend (ToolQuestion) -> ToolAnswer) -> Talk

/**
 * Answers for the phone what a computer's server answers over the network (iOS `LocalServer`): chats,
 * history, runs, tool questions. Chats are kept as one JSON file each in the app's own folder.
 *
 * Everything it holds is touched only in [lane], one step at a time.
 */
class LocalServer(
    private val folder: File,
    dispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val makeTalk: MakeTalk,
) {
    @Serializable
    data class Message(val id: String, val body: Body, val failure: String? = null) {
        @Serializable
        sealed interface Body {
            @Serializable @SerialName("person")
            data class Person(val text: String) : Body

            @Serializable @SerialName("answer")
            data class Answer(val parts: List<Part>) : Body
        }

        @Serializable
        sealed interface Part {
            @Serializable @SerialName("text")
            data class Text(val text: String) : Part

            @Serializable @SerialName("tool")
            data class Tool(val call: OpenCodeToolCall) : Part
        }
    }

    @Serializable
    data class Chat(
        val session: OpenCodeSession,
        val messages: List<Message> = emptyList(),
        /** Tools the person said "always" to, in this chat only. */
        val always: Set<String> = emptySet(),
    )

    private class Open(val request: OpenCodePermissionRequest, val answer: CompletableDeferred<ToolAnswer>)

    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    private val lane = dispatcher.limitedParallelism(1)
    private val scope = CoroutineScope(SupervisorJob() + lane)

    /** Read at the first question, not when the app starts. */
    private val chats: MutableMap<String, Chat> by lazy(LazyThreadSafetyMode.NONE) { read() }
    private val live = HashMap<String, Talk>()
    private val runs = HashMap<String, Job>()

    /** Why the phone itself ended a run, for the chat to say. */
    private val reasons = HashMap<String, String>()
    private val questions = LinkedHashMap<String, Open>()
    private val listeners = LinkedHashSet<Channel<OpenCodeServerEvent>>()

    // MARK: Chats

    suspend fun snapshot(): OpenCodeHomeSnapshot = on {
        OpenCodeHomeSnapshot(projects = listOf(project()), sessions = sorted("", false), activeSessionIDs = runs.keys.toSet())
    }

    suspend fun sessions(matching: String = "", archived: Boolean = false): List<OpenCodeSession> = on { sorted(matching, archived) }

    private fun sorted(query: String, archived: Boolean): List<OpenCodeSession> =
        chats.values.map { it.session }
            .filter { it.isArchived == archived && (query.isEmpty() || it.title.contains(query, ignoreCase = true)) }
            .sortedByDescending { it.updatedAt }

    suspend fun isRunning(id: String): Boolean = on { id in runs }

    /** Returns when the chat's answer has ended, at once when none runs. */
    suspend fun waitUntilQuiet(id: String) {
        on { runs[id] }?.join()
    }

    suspend fun session(id: String): OpenCodeSession = on { chat(id).session }

    suspend fun create(wanted: String?): OpenCodeSession = on {
        val id = wanted ?: "ses_${UUID.randomUUID()}"
        chats[id]?.let { return@on it.session }
        val session = OpenCodeSession(id = id, serverTitle = SessionTitle.placeholder, projectID = PROJECT_ID, directory = DIRECTORY, updatedAt = Instant.now())
        chats[id] = Chat(session)
        save(id)
        tell(OpenCodeServerEvent.SessionCreated(id, null))
        session
    }

    suspend fun change(id: String, edit: (OpenCodeSession) -> OpenCodeSession) = on { edited(id, edit) }

    private fun edited(id: String, edit: (OpenCodeSession) -> OpenCodeSession) {
        val chat = chat(id)
        chats[id] = chat.copy(session = edit(chat.session))
        save(id)
    }

    suspend fun rename(id: String, title: String) = on {
        edited(id) { it.copy(serverTitle = title) }
        tell(OpenCodeServerEvent.SessionRenamed(id, title))
    }

    /** A changed model starts from the written history at the next message. */
    suspend fun use(model: OpenCodeModelRef, id: String) = on {
        edited(id) { it.copy(model = model) }
        live.remove(id)
        Unit
    }

    suspend fun archive(id: String, archived: Boolean) = on {
        edited(id) { it.copy(archivedMilliseconds = if (archived) System.currentTimeMillis() else null) }
        tell(OpenCodeServerEvent.SessionArchiveChanged(id, archived))
    }

    suspend fun delete(id: String) = on {
        halt(id)
        if (id !in chats) return@on
        val file = file(id)
        if (file.exists() && !file.delete()) throw OpenCodeClientError(localized(R.string.local_chat_delete_failed))
        chats.remove(id)
        live.remove(id)
        tell(OpenCodeServerEvent.SessionDeleted(id))
    }

    /** Everything of one chat, for another computer. */
    suspend fun whole(id: String): Chat = on { chat(id) }

    /** The app tells the person something in the chat. The model never reads it. */
    suspend fun note(id: String, text: String) = on {
        val chat = chat(id)
        chats[id] = chat.copy(messages = chat.messages + Message("msg_${UUID.randomUUID()}", Message.Body.Answer(emptyList()), failure = text))
        save(id)
        tell(OpenCodeServerEvent.MessageInvalidated(id))
    }

    suspend fun transcript(id: String, limit: Int): List<OpenCodeTranscriptItem> = on { chat(id).messages.takeLast(limit).flatMap { it.items } }

    suspend fun message(messageID: String, id: String): List<OpenCodeTranscriptItem> =
        on { chat(id).messages.firstOrNull { it.id == messageID }?.items.orEmpty() }

    /** The answer to [messageID], or null while it runs. */
    suspend fun reply(messageID: String, id: String): String? = on {
        val messages = chat(id).messages
        val index = messages.indexOfFirst { it.id == messageID }
        if (id in runs || index < 0) null else messages.drop(index + 1).lastOrNull()?.words
    }

    // MARK: A run

    /** Takes the message and returns; the answer comes as events. Sending the same message twice changes nothing. */
    suspend fun send(text: String, messageID: String, id: String) = on {
        val chat = chat(id)
        if (chat.messages.any { it.id == messageID }) return@on
        if (id in runs) throw OpenCodeClientError(localized(R.string.local_still_answering))
        // One model fits in a phone's memory, and one answer at a time.
        if (runs.isNotEmpty()) throw OpenCodeClientError(localized(R.string.local_answering_elsewhere))
        val history = chat.messages.flatMap { it.history }
        val title = if (chat.messages.isEmpty() && SessionTitle.isPlaceholder(chat.session.serverTitle)) SessionTitle.preview(text) else null
        val session = chat.session.copy(serverTitle = title ?: chat.session.serverTitle, updatedAt = Instant.now())
        chats[id] = chat.copy(session = session, messages = chat.messages + Message(messageID, Message.Body.Person(text)))
        save(id)
        if (title != null) tell(OpenCodeServerEvent.SessionRenamed(id, title))
        tell(OpenCodeServerEvent.InputQueueChanged(id, messageID))
        // It must be in the list of runs before its first step.
        val run = scope.launch(start = CoroutineStart.LAZY) { Run(id).answer(text, session.model, history) }
        runs[id] = run
        run.start()
        Unit
    }

    /** One answer as it is made. */
    private inner class Run(private val id: String) {
        private val answerID = "msg_${UUID.randomUUID()}"
        private val parts = ArrayList<Message.Part>()

        /** The engine reports the whole answer each time; after a tool, the text of a new part starts where the last one ended. */
        private var written = ""
        private var closed = 0

        suspend fun answer(text: String, model: OpenCodeModelRef?, history: List<PhoneMessage>) {
            var failure: String? = null
            tell(OpenCodeServerEvent.ExecutionStarted(id))
            show(OpenCodeLiveContentEvent.StepStarted(answerID))
            try {
                val talk = live[id] ?: run {
                    // The model before this one leaves the memory first.
                    live.clear()
                    makeTalk(model, history, chats[id]?.always.orEmpty()) { ask(it) }.also { live[id] = it }
                }
                talk(text).collect(::take)
                currentCoroutineContext().ensureActive()
            } catch (_: CancellationException) {
                // The model holds half an answer: start it from the written history next time.
                live.remove(id)
            } catch (_: NoAnswer) {
                failure = localized(R.string.local_no_words)
            } catch (error: OpenCodeClientError) {
                failure = error.message
            } catch (_: Exception) {
                live.remove(id)
                failure = localized(R.string.local_model_stopped, ThisDevice.name)
            }
            reasons.remove(id)?.let { failure = it }
            closeText()
            running?.let { call ->
                val stopped = localized(R.string.local_tool_stopped)
                parts[parts.lastIndex] = Message.Part.Tool(call.copy(status = OpenCodeToolCall.Status.Error, error = stopped, completedAt = Instant.now()))
                show(OpenCodeLiveContentEvent.ToolFailed(answerID, call.callID, stopped, null, emptyList(), emptyMap()))
            }
            finish(id, Message(answerID, Message.Body.Answer(parts.toList()), failure))
        }

        private val running: OpenCodeToolCall?
            get() = (parts.lastOrNull() as? Message.Part.Tool)?.call?.takeIf { it.status == OpenCodeToolCall.Status.Running }

        private fun take(event: PhoneChatEvent) {
            when (event) {
                is PhoneChatEvent.Text -> {
                    val part = event.all.drop(closed)
                    val ordinal = texts()
                    if (written.isEmpty() && part.isNotEmpty()) show(OpenCodeLiveContentEvent.TextStarted(answerID, ordinal))
                    if (part.length > written.length) {
                        show(OpenCodeLiveContentEvent.TextDelta(answerID, ordinal, part.drop(written.length), accumulatedText = part))
                    }
                    written = part
                }
                is PhoneChatEvent.ToolStarted -> {
                    closed += written.length
                    closeText()
                    val call = OpenCodeToolCall(
                        callID = "call_${parts.size}", messageID = answerID, name = event.name, status = OpenCodeToolCall.Status.Running,
                        input = value(event.argumentsJSON), output = emptyList(), metadata = emptyMap(), startedAt = Instant.now(),
                    )
                    parts += Message.Part.Tool(call)
                    show(OpenCodeLiveContentEvent.ToolInputStarted(answerID, call.callID, call.name), OpenCodeLiveContentEvent.ToolCalled(answerID, call.callID, call.input))
                }
                is PhoneChatEvent.ToolFinished -> {
                    val call = running ?: return
                    parts[parts.lastIndex] = Message.Part.Tool(
                        call.copy(status = OpenCodeToolCall.Status.Completed, output = listOf(event.output), completedAt = Instant.now()),
                    )
                    show(OpenCodeLiveContentEvent.ToolSucceeded(answerID, call.callID, listOf(event.output), emptyMap()))
                }
                is PhoneChatEvent.ToolRefused, is PhoneChatEvent.Finished -> Unit
            }
        }

        private fun texts() = parts.count { it is Message.Part.Text }

        private fun closeText() {
            if (written.isEmpty()) return
            val ordinal = texts()
            parts += Message.Part.Text(written)
            show(OpenCodeLiveContentEvent.TextEnded(answerID, ordinal, written))
            written = ""
        }

        private fun show(vararg events: OpenCodeLiveContentEvent) = tell(OpenCodeServerEvent.ContentBatch(id, events.toList()))

        /** Asked from the model's own thread; everything here is touched only in the lane. */
        private suspend fun ask(question: ToolQuestion): ToolAnswer {
            val open = Open(
                OpenCodePermissionRequest(
                    id = "per_${UUID.randomUUID()}", sessionID = id, action = question.tool,
                    resources = listOf(question.argumentsJSON), save = listOf(question.tool),
                ),
                CompletableDeferred(),
            )
            on {
                questions[open.request.id] = open
                tell(OpenCodeServerEvent.AttentionChanged(id))
            }
            return open.answer.await()
        }
    }

    private fun finish(id: String, answer: Message) {
        runs.remove(id)
        val chat = chats[id] ?: return
        val session = chat.session.copy(updatedAt = Instant.now(), idleMilliseconds = System.currentTimeMillis())
        chats[id] = chat.copy(session = session, messages = chat.messages + answer)
        saveIfPossible(id)
        tell(OpenCodeServerEvent.ContentBatch(id, listOf(OpenCodeLiveContentEvent.StepEnded(answer.id))))
        tell(OpenCodeServerEvent.MessageInvalidated(id))
        tell(OpenCodeServerEvent.ExecutionEnded(id))
    }

    suspend fun stop(id: String): Boolean = on { halt(id) }

    private fun halt(id: String): Boolean {
        for (open in questions.values.filter { it.request.sessionID == id }) {
            questions.remove(open.request.id)
            open.answer.complete(ToolAnswer.No)
        }
        val run = runs[id] ?: return false
        run.cancel()
        return true
    }

    /** Android stops a busy program of an app that isn't on screen, so a running answer can't go on there. */
    suspend fun leftTheScreen() = on {
        for (id in runs.keys.toList()) {
            reasons[id] = localized(R.string.local_left_the_app, ThisDevice.name)
            halt(id)
        }
    }

    /** Lets go of the model in memory, before its file is deleted or another one is chosen. */
    suspend fun letGo() = on { live.clear() }

    /** Other tools are on. An “always” was said to a tool by its name, and that name may be another tool’s now. */
    suspend fun toolsChanged() = on {
        live.clear()
        for ((id, chat) in chats.filterValues { it.always.isNotEmpty() }) {
            chats[id] = chat.copy(always = emptySet())
            saveIfPossible(id)
        }
    }

    // MARK: May this tool run?

    suspend fun openQuestions(ids: Collection<String>): List<OpenCodePermissionRequest> =
        on { questions.values.map { it.request }.filter { it.sessionID in ids } }

    suspend fun answer(requestID: String, reply: OpenCodePermissionReply) = on {
        val open = questions.remove(requestID) ?: throw OpenCodeClientError(localized(R.string.local_question_answered), requestSettled = true)
        val id = open.request.sessionID
        val chat = chats[id]
        if (reply == OpenCodePermissionReply.Always && chat != null) {
            chats[id] = chat.copy(always = chat.always + open.request.action)
            saveIfPossible(id) // The yes counts now even if the disk is full.
        }
        open.answer.complete(
            when (reply) {
                OpenCodePermissionReply.Once -> ToolAnswer.Yes
                OpenCodePermissionReply.Always -> ToolAnswer.Always
                OpenCodePermissionReply.Reject -> ToolAnswer.No
            },
        )
        tell(OpenCodeServerEvent.AttentionChanged(null))
    }

    // MARK: Events

    fun events(): Flow<OpenCodeServerEvent> = flow {
        val listener = Channel<OpenCodeServerEvent>(Channel.UNLIMITED)
        on {
            listeners += listener
            listener.trySend(OpenCodeServerEvent.Connected)
        }
        try {
            for (event in listener) emit(event)
        } finally {
            withContext(NonCancellable) { on { listeners -= listener } }
        }
    }

    private fun tell(event: OpenCodeServerEvent) {
        for (listener in listeners) listener.trySend(event)
    }

    // MARK: Files

    private suspend fun <T> on(step: suspend () -> T): T = withContext(lane) { step() }

    private fun chat(id: String): Chat = chats[id] ?: throw OpenCodeClientError(localized(R.string.local_chat_gone), statusCode = 404)

    /** The identifier can come from outside (a link), so it never becomes a path as it is. */
    private fun file(id: String): File = File(folder, id.encodeToByteArray().joinToString("") { "%02x".format(it) } + ".json")

    private fun save(id: String) {
        try {
            folder.mkdirs()
            // Written beside the old one first: a phone that dies here still has the chat as it was.
            val next = File(folder, "next.tmp")
            next.writeText(json.encodeToString(Chat.serializer(), chats.getValue(id)))
            if (!next.renameTo(file(id))) throw IOException("rename")
        } catch (_: IOException) {
            throw OpenCodeClientError(localized(R.string.local_chat_save_failed, ThisDevice.name))
        }
    }

    private fun saveIfPossible(id: String) {
        try {
            save(id)
        } catch (_: OpenCodeClientError) {
        }
    }

    private fun read(): MutableMap<String, Chat> {
        val chats = HashMap<String, Chat>()
        for (file in folder.listFiles().orEmpty().filter { it.extension == "json" }) {
            val chat = try {
                json.decodeFromString(Chat.serializer(), file.readText())
            } catch (_: IOException) {
                continue
            } catch (_: SerializationException) {
                continue
            }
            chats[chat.session.id] = chat
        }
        return chats
    }

    companion object {
        const val PROJECT_ID = "this-phone"
        const val DIRECTORY = "/this-phone"

        fun project() = OpenCodeProject(id = PROJECT_ID, name = thisPhoneName(), directory = DIRECTORY)

        private val json = Json { ignoreUnknownKeys = true }

        private fun value(text: String): OpenCodeJSONValue =
            try {
                json.decodeFromString(OpenCodeJSONValue.serializer(), text)
            } catch (_: SerializationException) {
                OpenCodeJSONValue.Str(text)
            }
    }
}

/** The same rows and identifiers a computer's messages decode into, so live rows settle into these. */
internal val LocalServer.Message.items: List<OpenCodeTranscriptItem>
    get() = when (val body = body) {
        is LocalServer.Message.Body.Person -> listOf(OpenCodeTranscriptItem.UserText(id, body.text))
        is LocalServer.Message.Body.Answer -> buildList {
            var ordinal = 0
            for (part in body.parts) {
                when (part) {
                    is LocalServer.Message.Part.Text -> add(OpenCodeTranscriptItem.AssistantMarkdown("$id-text-${ordinal++}", part.text))
                    is LocalServer.Message.Part.Tool -> add(OpenCodeTranscriptItem.Tool("$id-tool-${part.call.callID}", part.call))
                }
            }
            failure?.let { add(OpenCodeTranscriptItem.Notice("$id-error", it, isError = true)) }
        }
    }

internal val LocalServer.Message.words: String
    get() = when (val body = body) {
        is LocalServer.Message.Body.Person -> body.text
        is LocalServer.Message.Body.Answer -> body.parts.filterIsInstance<LocalServer.Message.Part.Text>().joinToString("\n\n") { it.text }
    }

/** What the model is told again when the chat is reopened. A tool call that didn't finish is left out. */
internal val LocalServer.Message.history: List<PhoneMessage>
    get() = when (val body = body) {
        is LocalServer.Message.Body.Person -> listOf(PhoneMessage.Person(body.text))
        is LocalServer.Message.Body.Answer -> body.parts.mapNotNull { part ->
            when (part) {
                is LocalServer.Message.Part.Text -> PhoneMessage.Model(part.text)
                is LocalServer.Message.Part.Tool ->
                    if (part.call.status != OpenCodeToolCall.Status.Completed) null
                    else PhoneMessage.Tool(part.call.name, part.call.input.compactText, part.call.output.joinToString("\n"))
            }
        }
    }
