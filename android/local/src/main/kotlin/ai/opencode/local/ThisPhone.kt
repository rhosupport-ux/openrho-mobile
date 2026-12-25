package ai.opencode.local

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.sharing.SharedKey
import ai.opencode.core.sharing.shared
import ai.opencode.core.strings.localized
import ai.opencode.core.ui.ThisDevice
import ai.opencode.engine.PhoneChat
import ai.opencode.engine.PhoneChatEvent
import ai.opencode.engine.PhoneEngine
import ai.opencode.engine.PhoneMessage
import ai.opencode.engine.ToolAnswer
import ai.opencode.engine.ToolQuestion
import ai.opencode.local.mail.MailJudge
import ai.opencode.local.mail.PhoneMailBook
import ai.opencode.phone.PhoneLibrary
import ai.opencode.phone.PhoneLibraryFiles
import ai.opencode.phone.PhoneLibraryLiveSession
import ai.opencode.phone.PhoneModelCard
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.isThisPhone
import ai.opencode.server.model.OpenCodeModel
import ai.opencode.server.model.OpenCodeModelCatalog
import ai.opencode.server.model.OpenCodeModelRef
import android.content.Context
import java.io.File
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * The phone as one more computer (iOS `ThisPhone`): its model files, its chats and the model that answers.
 *
 * It stands in the server list only while it can answer: from the first model that is ready until the last
 * one is deleted.
 */
class ThisPhone(
    private val models: File,
    chats: File,
    val library: PhoneLibrary,
    private val engine: PhoneEngine,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
) {
    constructor(context: Context) : this(
        models = PhoneLibraryFiles.folder(context),
        chats = File(context.filesDir, "this-phone/chats"),
        library = PhoneLibraryFiles.folder(context).let { PhoneLibrary(it, PhoneLibraryLiveSession(context, it), who = context.packageName) },
        engine = PhoneEngine(context),
    )

    val server = LocalServer(chats, makeTalk = ::talk)

    /** The connectors the models on this phone may use, and which of their tools are on. */
    val connectors: PhoneConnectorBook by lazy {
        PhoneConnectorBook(
            file = File(chats.parentFile ?: File("."), "connectors.json"),
            reach = phoneConnectorReach(),
            changed = { scope.launch { server.toolsChanged() } },
        )
    }

    /** The person's mailboxes, read by this phone alone, and what the model says of each mail. */
    val mail: PhoneMailBook by lazy {
        PhoneMailBook(file = File(chats.parentFile ?: File("."), "mail.json"), judge = ::judge, rest = { if (!onScreen) letGo() })
    }

    /** False on a device the engine isn't made for: the models page says so and offers nothing. */
    val canRun: Boolean get() = engine.isHere

    // MARK: Which model answers

    /** The model picked in Settings, by its file's hash. */
    var inUse: String?
        get() = shared(modelInUse).value
        private set(value) = shared(modelInUse).set(value)

    suspend fun use(id: String?) {
        inUse = id
        letGo()
        start()
        list(canAnswer())
    }

    suspend fun catalog(): OpenCodeModelCatalog {
        val offered = library.chatModels().map { OpenCodeModel(modelID = it.sha256, providerID = PROVIDER_ID, name = it.name, providerName = thisPhoneName()) }
        val picked = inUse
        return OpenCodeModelCatalog(models = offered, defaultModel = offered.firstOrNull { it.modelID == picked } ?: offered.firstOrNull())
    }

    // MARK: The model in memory

    private class Loaded(val id: String, val engine: PhoneEngine.Running)

    private val memory = Mutex()
    private var loaded: Loaded? = null

    /** One model fits in a phone's memory: the one before it leaves first. */
    private suspend fun running(card: PhoneModelCard, file: File): PhoneEngine.Running = memory.withLock {
        loaded?.let { if (it.id == card.id && it.engine.isAlive) return it.engine }
        loaded?.engine?.close()
        loaded = null
        engine.start(file).also { loaded = Loaded(card.id, it) }
    }

    /** Gives the model's memory back: before its file is deleted, another is chosen, or the app is left for long. */
    suspend fun letGo() {
        server.letGo()
        memory.withLock {
            loaded?.engine?.close()
            loaded = null
        }
    }

    private suspend fun talk(
        model: OpenCodeModelRef?,
        history: List<PhoneMessage>,
        always: Set<String>,
        ask: suspend (ToolQuestion) -> ToolAnswer,
    ): Talk {
        val files = library.chatModels()
        val wanted = model?.id ?: inUse
        val card = files.firstOrNull { it.sha256 == wanted } ?: files.firstOrNull().takeIf { wanted == null }
        val file = card?.let { library.path(it) }
        if (card == null || file == null) {
            throw OpenCodeClientError(localized(if (files.isEmpty()) R.string.local_no_model else R.string.local_model_gone, ThisDevice.name))
        }
        val chat = PhoneChat(
            running(card, file), instructions(), history,
            tools = if (card.usesTools) connectors.tools() else emptyList(),
            always = always, ask = ask,
        )
        return { chat.send(it) }
    }

    /** The model's answer about one mail: a talk of its own, without tools. Null when no model is here. */
    private suspend fun judge(mail: String): String? {
        if (!canRun) return null
        val files = library.chatModels()
        // The one in memory first: another would throw out the one a chat is talking with.
        val wanted = memory.withLock { loaded?.takeIf { it.engine.isAlive }?.id } ?: inUse
        val card = files.firstOrNull { it.id == wanted || it.sha256 == wanted } ?: files.firstOrNull() ?: return null
        val file = library.path(card) ?: return null
        var said = ""
        PhoneChat(running(card, file), MailJudge.INSTRUCTIONS, ask = { ToolAnswer.No })
            .send(MailJudge.question(mail), temperature = 0.0, shape = MailJudge.shape)
            .collect { if (it is PhoneChatEvent.Text) said = it.all }
        return said
    }

    /** For the model, not the person: English, as on the iPhone. */
    private fun instructions(): String =
        "You are a helpful assistant. You run on the person’s ${if (ThisDevice.isTablet) "tablet" else "phone"}, without internet. " +
            "Answer in the language they write in, in short plain sentences. If you don’t know something, say so. " +
            "Today is ${LocalDate.now().format(DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL))}."

    // MARK: Going on at a computer

    /** [opened] gets the chat's identifier there. Goes on when its menu is gone; what went wrong is said in the chat. */
    fun handOver(id: String, computer: OpenCodeServer, opened: (String) -> Unit) {
        scope.launch { HandOver.run(id, computer, server, OpenCodeClient.liveValue)?.let(opened) }
    }

    // MARK: The row in the server list

    private suspend fun canAnswer(): Boolean = canRun && library.chatModels().isNotEmpty()

    /** At launch: nothing is read or started for a person who never opened the page. */
    fun startIfUsed() {
        if (models.exists()) start()
    }

    private var following: Job? = null

    /** Follows the model files, so the list is right whoever changes them. More than one call does nothing. */
    @Synchronized
    fun start() {
        if (following != null) return
        following = scope.launch { library.states().collect { list(canAnswer()) } }
    }

    private fun list(canAnswer: Boolean) {
        val servers = shared(ServerSharedKeys.savedServers)
        val current = shared(ServerSharedKeys.savedServer).value
        val listed = servers.value.any { it.isThisPhone }
        if (canAnswer && !listed) servers.update { it + thisPhoneServer() }
        // The one in use stays until the person switches: its chats are still there to read.
        if (!canAnswer && listed && current?.isThisPhone != true) servers.update { all -> all.filterNot(OpenCodeServer::isThisPhone) }
    }

    // MARK: Leaving the app

    private var leaving: Job? = null

    /** False in a program Android started only for a check of the mail. */
    @Volatile private var onScreen = false

    /** Android stops a busy program of an app that isn't on screen, and takes the app too when it holds much memory. */
    fun leftTheScreen() {
        onScreen = false
        if (following == null) return
        leaving?.cancel()
        leaving = scope.launch {
            server.leftTheScreen()
            delay(KEEP_MILLISECONDS)
            letGo()
        }
    }

    /** Back in time, the model is still there. A model Android took away meanwhile is read again with the next message. */
    fun cameBack() {
        onScreen = true
        leaving?.cancel()
        leaving = null
        if (following == null) return
        scope.launch { if (memory.withLock { loaded?.engine?.isAlive == false }) letGo() }
    }

    companion object : DependencyKey<ThisPhone> {
        const val PROVIDER_ID = "this-phone"
        private const val KEEP_MILLISECONDS = 60_000L
        val modelInUse = SharedKey.appStorage<String?>("phone-model-in-use", null)

        override val liveValue: ThisPhone by lazy { ThisPhone(dependency(AppContext)) }
        override val testValue: ThisPhone get() = error("ThisPhone has no test value: make one over a temporary folder")
    }
}
