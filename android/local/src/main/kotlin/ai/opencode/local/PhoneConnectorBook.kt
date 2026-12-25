package ai.opencode.local

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.sharing.SharedKey
import ai.opencode.core.sharing.shared
import ai.opencode.core.strings.localized
import ai.opencode.core.ui.ThisDevice
import ai.opencode.engine.PhoneTool
import java.io.File
import java.io.IOException
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** A connector the person added for the models on this phone. */
@Serializable
data class PhoneConnectorCard(
    val id: String,
    val name: String,
    val address: String,
    /** As the server described them last. A chat starts from these, without asking the server. */
    val tools: List<PhoneConnectorTool>,
    /** The tools a chat gets, by name. */
    val on: Set<String> = emptySet(),
    /** The person pasted a key; without one the server's own sign-in is used. */
    val hasKey: Boolean = false,
) {
    val isOurs: Boolean get() = address == OURS

    companion object {
        const val OURS = "https://api.rhobear.ai/mcp"
    }
}

/** Why something with a connector didn't work, in words that say what to do. */
class PhoneConnectorProblem(val words: String) : Exception(words) {
    constructor(error: Throwable) : this(
        when (error) {
            is PhoneConnectorProblem -> error.words
            is CancellationException, PhoneConnectorError.SignInClosed -> localized(R.string.local_connector_sign_in_closed)
            PhoneConnectorError.KeyNeeded, PhoneConnectorError.SignInNeeded -> localized(R.string.local_connector_sign_in_failed)
            PhoneConnectorError.NoAnswer -> localized(R.string.local_connector_no_answer, ThisDevice.name)
            else -> localized(R.string.local_connector_not_a_connector)
        },
    )
}

/** How the book reaches a server. Tests give their own. */
class PhoneConnectorReach(
    /** All tools of the server. Opens the server's sign-in page when it wants one. */
    val list: suspend (PhoneConnectorCard) -> List<PhoneConnectorTool>,
    /** A tool for a chat, under the name the model calls it. */
    val tool: (PhoneConnectorCard, PhoneConnectorTool, String) -> PhoneTool,
    /** Signs out on this phone. */
    val forget: suspend (PhoneConnectorCard) -> Unit,
)

/** The person's connectors and which tools are on, in one file. Keys and sign-ins are in the keychain. */
class PhoneConnectorBook(
    private val file: File,
    private val keys: PhoneConnectorKeys = PhoneConnectorKeys(),
    private val reach: PhoneConnectorReach,
    /** The chats' tools are other ones now. */
    private val changed: suspend () -> Unit = {},
) {
    private val mutex = Mutex()
    private var cached: List<PhoneConnectorCard>? = null

    suspend fun all(): List<PhoneConnectorCard> = mutex.withLock { loaded() }

    /** What a chat gets: at most [MOST_TOOLS], each under a name of its own. */
    suspend fun tools(): List<PhoneTool> = mutex.withLock {
        val names = mutableSetOf<String>()
        loaded()
            .flatMap { card -> card.tools.filter { card.on.contains(it.name) }.map { card to it } }
            .take(MOST_TOOLS)
            .map { (card, tool) ->
                var name = tool.name
                var count = 1
                while (!names.add(name)) {
                    count++
                    name = "${tool.name}_$count"
                }
                reach.tool(card, tool, name)
            }
    }

    suspend fun add(text: String, key: String): Unit = mutex.withLock {
        val address = address(text)
        val now = loaded()
        if (now.any { it.address == address }) throw PhoneConnectorProblem(localized(R.string.local_connector_already_here))
        var card = PhoneConnectorCard(
            id = UUID.randomUUID().toString().lowercase(),
            name = name(address),
            address = address,
            tools = emptyList(),
            hasKey = key.isNotEmpty(),
        )
        if (card.hasKey) keys.write(card.id, key)
        try {
            card = card.copy(tools = reach.list(card))
            if (card.tools.isEmpty()) throw PhoneConnectorProblem(localized(R.string.local_connector_no_tools))
            // A few tools are on at once. Of many, the person picks: the model can only keep a few apart.
            if (card.tools.size <= room(now)) card = card.copy(on = card.tools.map { it.name }.toSet())
            save(now + card)
        } catch (error: Throwable) {
            withContext(NonCancellable) { forget(card) }
            throw error
        }
    }

    /** Asks the server again, and signs in again if it wants that. New tools start switched off. */
    suspend fun renew(id: String): Unit = mutex.withLock {
        val card = loaded().firstOrNull { it.id == id } ?: return@withLock
        val tools = reach.list(card)
        val latest = loaded()
        val index = latest.indexOfFirst { it.id == id }
        if (index < 0) return@withLock
        val next = latest.toMutableList()
        next[index] = next[index].copy(tools = tools, on = next[index].on.intersect(tools.map { it.name }.toSet()))
        save(next)
    }

    suspend fun turn(tool: String, on: Boolean, connector: String): Unit = mutex.withLock {
        val now = loaded()
        val index = now.indexOfFirst { it.id == connector }
        if (index < 0 || now[index].on.contains(tool) == on) return@withLock
        if (on && room(now) == 0) throw PhoneConnectorProblem(localized(R.string.local_connector_full, MOST_TOOLS))
        val next = now.toMutableList()
        next[index] = if (on) next[index].copy(on = next[index].on + tool) else next[index].copy(on = next[index].on - tool)
        save(next)
    }

    suspend fun remove(id: String): Unit = mutex.withLock {
        val card = loaded().firstOrNull { it.id == id } ?: return@withLock
        save(loaded().filterNot { it.id == id })
        forget(card)
    }

    private suspend fun forget(card: PhoneConnectorCard) {
        keys.remove(card.id)
        reach.forget(card)
    }

    private fun room(now: List<PhoneConnectorCard>): Int = maxOf(0, MOST_TOOLS - now.sumOf { it.on.size })

    private fun loaded(): List<PhoneConnectorCard> = cached ?: read().also { cached = it }

    private suspend fun save(next: List<PhoneConnectorCard>) {
        try {
            file.parentFile?.mkdirs()
            val draft = File(file.parentFile, "${file.name}.new")
            draft.writeText(json.encodeToString(next))
            if (!draft.renameTo(file)) throw IOException("rename")
        } catch (_: IOException) {
            throw PhoneConnectorProblem(localized(R.string.local_connector_save_failed, ThisDevice.name))
        }
        cached = next
        changed()
    }

    private fun read(): List<PhoneConnectorCard> = try {
        if (file.isFile) json.decodeFromString(file.readText()) else emptyList()
    } catch (_: Exception) {
        emptyList()
    }

    companion object {
        /**
         * With more tools a small model picks the wrong one: Qwen3.5 0.8B went from 18 to 13 of 20
         * between 8 and 16.
         */
        const val MOST_TOOLS = 8

        fun address(text: String): String {
            val trimmed = text.trim()
            val url = (if (trimmed.contains("://")) trimmed else "https://$trimmed").toHttpUrlOrNull()
                ?: throw PhoneConnectorProblem(localized(R.string.local_connector_bad_address))
            // Plain http only on the phone itself: a key must not travel where others can read it.
            val open = url.scheme != "https" && !isLoopback(url.host)
            if (open || url.username.isNotEmpty() || url.password.isNotEmpty()) {
                throw PhoneConnectorProblem(localized(R.string.local_connector_bad_address))
            }
            return url.newBuilder().fragment(null).build().toString()
        }

        fun name(address: String): String {
            if (address == PhoneConnectorCard.OURS) return "RHOBEAR"
            var name = address.toHttpUrlOrNull()?.host ?: address
            for (start in listOf("www.", "mcp.", "api.")) {
                if (name.startsWith(start) && name.drop(start.length).contains('.')) name = name.drop(start.length)
            }
            return name
        }
    }
}

/** A connector's key, and only there. Never in the book's file, a log, an error text or a test's report. */
class PhoneConnectorKeys {
    fun read(id: String): String? = shared(SharedKey.keychain<String?>(name(id), null)).value

    fun write(id: String, key: String) {
        shared(SharedKey.keychain<String?>(name(id), null)).set(key)
    }

    fun remove(id: String) {
        shared(SharedKey.keychain<String?>(name(id), null)).set(null)
    }

    private fun name(id: String) = "phone-connector-key.$id"
}

/** The open connections of the chats, one for each connector. */
private class PhoneConnectorLines {
    private val lock = Any()
    private val open = HashMap<String, PhoneConnector>()

    fun line(id: String, make: () -> PhoneConnector): PhoneConnector = synchronized(lock) { open.getOrPut(id, make) }

    suspend fun drop(id: String) {
        val line = synchronized(lock) { open.remove(id) }
        line?.close()
    }
}

/** The live way to a server: the app's OkHttp client, a Custom Tab for a sign-in, and the keychain. */
fun phoneConnectorReach(
    keys: PhoneConnectorKeys = PhoneConnectorKeys(),
    appName: String = "OpenRho",
    appVersion: String = appVersionName(),
): PhoneConnectorReach {
    val lines = PhoneConnectorLines()
    fun connector(card: PhoneConnectorCard, returnsTo: String? = null, page: PhoneSignIn.Page? = null): PhoneConnector {
        val signIn = if (returnsTo == null) PhoneSignIn(keptAs = keptAs(card), page = page) else PhoneSignIn(keptAs = keptAs(card), returnsTo = returnsTo, page = page)
        return PhoneConnector(
            address = card.address,
            appName = appName,
            appVersion = appVersion,
            trusted = card.isOurs,
            signIn = if (card.hasKey) null else signIn,
            headers = {
                if (!card.hasKey) {
                    emptyMap()
                } else {
                    keys.read(card.id)?.let { mapOf("Authorization" to "Bearer $it") } ?: emptyMap()
                }
            },
        )
    }
    return PhoneConnectorReach(
        list = { card ->
            val door = try {
                SignInReturn()
            } catch (_: IOException) {
                throw PhoneConnectorError.NoAnswer
            }
            try {
                val line = connector(card, returnsTo = door.address) { page, _ -> door.show(page) }
                try {
                    line.list()
                } finally {
                    withContext(NonCancellable) { line.close() }
                }
            } finally {
                door.close()
            }
        },
        tool = { card, tool, name -> lines.line(card.id) { connector(card) }.tool(tool, named = name) },
        forget = { card ->
            lines.drop(card.id)
            keys.remove(card.id)
            forgetSignIn(keptAs(card))
        },
    )
}

private fun keptAs(card: PhoneConnectorCard): String = "phone-connector-signin.${card.id}"

private fun appVersionName(): String = runCatching {
    val context = dependency(AppContext)
    context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "?"
}.getOrDefault("?")

private val json = Json { ignoreUnknownKeys = true }
