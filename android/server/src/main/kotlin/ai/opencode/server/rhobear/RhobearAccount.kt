package ai.opencode.server.rhobear

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.sharing.ThinkingView
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.OpenCodeTransport
import android.os.Build
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.add
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.put
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException

/**
 * The RHOBEAR account this phone is signed in with, for "Your servers". [token] is a RHOBEAR session: never log it.
 * Kept in the keychain like a server's password (`ServerSharedKeys.rhobearAccount`).
 */
@Serializable
data class RhobearAccount(val token: String, val email: String? = null, val signedInWith: String? = null)

/** A sign-in on its way back. [secret] proves this phone started it: never in a log or a crash report. */
@Serializable
data class RhobearPendingSignIn(val handoff: String, val secret: String, val method: String) {
    override fun toString() = "RhobearPendingSignIn(method=$method)"
}

/** One of the account's computers, as `GET /v1/machines` lists it. */
@Serializable
data class RhobearMachine(
    val id: String,
    val name: String,
    val os: String? = null,
    val version: String? = null,
    val lastSeenAt: String? = null,
    val online: Boolean = false,
    /** Why it isn't connected (`closed`, `switched_off`, `lost`), when the cloud knows. */
    val away: String? = null,
)

/** A server the account bought, with where it is reached by ssh; no [host] while it has no address yet. */
@Serializable
data class RhobearServer(
    val id: String,
    val name: String? = null,
    val host: String? = null,
    val port: Int = 22,
    val user: String? = null,
    /** The server's own keys as it told the cloud (`SHA256:…`), any of which is it; none when the cloud doesn't know. */
    val hostKeys: List<String> = emptyList(),
)

/** The account's plan (`GET /v1/plans/status`). [channel] says who bills it: web, apple or google. */
@Serializable
data class RhobearPlan(
    val active: Boolean = false,
    val plan: String? = null,
    val label: String? = null,
    val channel: String? = null,
    val credits: Credits? = null,
    /** What was done with it, from [RhobearAccountClient.planUsage]; the status doesn't carry it. */
    val usage: Usage? = null,
) {
    @Serializable
    data class Usage(val since: String? = null, val used: List<Item> = emptyList()) {
        /** One of the cloud's own counts, in its words: only finished things, only above zero. */
        @Serializable
        data class Item(val n: Int, val what: String)
    }

    @Serializable
    data class Credits(val granted: Double = 0.0, val left: Double = 0.0, val periodEnd: String? = null, val renews: Boolean = true)
}

/** A refused or failed account call: [code] is the cloud's `error` (or `network`), [status] its HTTP status (0 offline). */
class RhobearAccountError(val code: String, val status: Int, cause: Throwable? = null) : Exception(code, cause) {
    /** The session no longer signs anything in (signed out from another device, or expired). */
    val isSignedOut: Boolean get() = status == 401
}

/**
 * Sign-in and "Your servers" against RHOBEAR's cloud (cloud/src/auth/rhobear-app.mjs, machines/routes.mjs):
 * [start] a sign-in and open its address in the browser, catch `openrho://auth/done` ([callback]), [finish] it with the
 * start's secret (only the phone that started it holds that), then list [machines]. A signed-in [server] is the
 * relay's address for that machine with the session as its `Authorization`, so the rest of the app talks to it
 * exactly as to a paired server.
 */
class RhobearAccountClient(
    private val baseURL: String = DEFAULT_BASE_URL,
    private val http: () -> OkHttpClient = { dependency(OpenCodeTransport).request },
    private val io: CoroutineDispatcher = Dispatchers.IO,
    /** What the account's device list calls this phone, so two of them can be told apart. */
    private val phoneName: String? = Build.MODEL,
) {
    data class Started(val handoff: String, val secret: String, val url: String?)

    sealed interface Callback {
        data class Done(val handoff: String, val code: String) : Callback
        /** [handoff] says which sign-in failed; only the phone that started that one acts on it. */
        data class Failed(val reason: String, val handoff: String? = null) : Callback
    }

    /** `GET /v1/auth/rhobear/options`: the ways in the cloud offers right now, none until RHOBEAR sign-in is switched on. */
    suspend fun options(): List<String> {
        val answer = call(Request.Builder().url(url("v1/auth/rhobear/options")).get().build())
        val options = decode { json.decodeFromJsonElement(Options.serializer(), answer) }
        return if (options.enabled) options.methods else emptyList()
    }

    /** `POST /v1/auth/rhobear/start`: [method] is apple, google, github or email (then [email] gets the link). */
    suspend fun start(method: String, email: String? = null): Started {
        val body = buildJsonObject {
            put("method", method)
            put("returnTo", RETURN_TO)
            phoneName?.ifBlank { null }?.let { put("label", it) }
            if (email != null) put("email", email)
        }
        val answer = call(post("v1/auth/rhobear/start", body))
        return Started(answer.string("handoff") ?: throw malformed(), answer.string("secret") ?: throw malformed(), answer.string("url"))
    }

    /** `POST /v1/auth/rhobear/finish`: the code the link brought back, proven with the start's secret. */
    suspend fun finish(handoff: String, code: String, secret: String): RhobearAccount {
        val body = buildJsonObject {
            put("handoff", handoff)
            put("code", code)
            put("secret", secret)
        }
        val answer = call(post("v1/auth/rhobear/finish", body))
        return RhobearAccount(answer.string("accessToken") ?: throw malformed(), answer.string("email"), answer.string("signedInWith"))
    }

    /** `GET /v1/machines`: the account's computers, with whether each is dialled in right now. */
    suspend fun machines(account: RhobearAccount): List<RhobearMachine> {
        val answer = call(signed(account, url("v1/machines")).get().build())
        return decode { json.decodeFromJsonElement(MachineList.serializer(), answer).machines }
    }

    /** `GET /v1/account/ssh-keys`: the servers the account bought, none from a cloud that doesn't list them yet. */
    suspend fun servers(account: RhobearAccount): List<RhobearServer> {
        val answer = call(signed(account, url("v1/account/ssh-keys")).get().build())
        return decode { json.decodeFromJsonElement(ServerList.serializer(), answer).servers }
    }

    /**
     * `POST /v1/account/ssh-keys`: the account's servers let this phone's [publicKey] in. How each took it, by its ID:
     * `on_server`, `offline` (it goes there when the server is back), `not_supported` or `failed`. Empty when it was there already.
     */
    suspend fun letIn(account: RhobearAccount, publicKey: String): Map<String, String> {
        val body = buildJsonObject {
            put("publicKey", publicKey)
            put("label", phoneName?.ifBlank { null } ?: "OpenRho")
        }
        val answer = try {
            call(signedPost(account, "v1/account/ssh-keys", body))
        } catch (error: RhobearAccountError) {
            if (error.code == "ssh_key_exists") return emptyMap()
            throw error
        }
        return decode { json.decodeFromJsonElement(KeyPlaces.serializer(), answer).servers.associate { it.id to it.keys } }
    }

    /** `GET /v1/inference/credit`: what is left of the account's credit, in US dollars. Never a guess: no number is malformed. */
    suspend fun credit(account: RhobearAccount): Double {
        val answer = call(signed(account, url("v1/inference/credit")).get().build())
        val left = decode { json.decodeFromJsonElement(Credit.serializer(), answer).balanceUsd }
        if (!left.isFinite() || left < 0) throw malformed()
        return left
    }

    /**
     * `GET /v1/machines/:id` for a signed-in computer ([server]'s relay address), asked with the session that address
     * already carries.
     */
    suspend fun machine(server: OpenCodeServer): RhobearMachine {
        val relay = server.relayPath
        if (relay.isEmpty()) throw malformed()
        val address = server.url.trim().toHttpUrl().newBuilder().encodedPath(relay.removeSuffix("/c")).query(null).fragment(null).build()
        val request = Request.Builder().url(address)
        server.headers.forEach { request.header(it.name, it.value) }
        val answer = call(request.get().build())
        return decode { json.decodeFromJsonElement(OneMachine.serializer(), answer).machine }
    }

    /**
     * The account's Thinking choice (`/v1/account/settings`, key `thinking`), after sending it [unsent] when given. Null
     * when none was ever chosen. The settings are versioned: a change from another device meanwhile is read again once.
     */
    suspend fun syncThinking(account: RhobearAccount, unsent: ThinkingView?): ThinkingView? {
        val address = url("v1/account/settings")
        fun JsonObject.version() = runCatching { getValue("version").jsonPrimitive.long }.getOrElse { throw malformed() }
        fun JsonObject.thinking() = ThinkingView.of((this["settings"] as? JsonObject)?.string("thinking"))
        repeat(2) { attempt ->
            val current = call(signed(account, address).get().build())
            if (unsent == null || current.thinking() == unsent) return current.thinking()
            val body = buildJsonObject {
                put("version", current.version())
                put("settings", buildJsonObject { put("thinking", unsent.id) })
            }
            try {
                return call(signed(account, address).patch(body.toString().toRequestBody(JSON_TYPE)).build()).thinking()
            } catch (error: RhobearAccountError) {
                if (error.status != 409 || attempt == 1) throw error
            }
        }
        throw malformed()
    }

    /**
     * Ends this phone's session only (`POST /v1/auth/devices/sign-out`), whether or not the phone is on the account's
     * device list; the other sign-ins stay. Returns only when the cloud said so.
     */
    suspend fun signOut(account: RhobearAccount) {
        val answer = call(signed(account, url("v1/auth/devices/sign-out")).post("".toRequestBody()).build())
        if (answer.string("ok") != "true") throw malformed()
    }

    /**
     * Deletes the whole account (`DELETE /v1/account`), its person having said they want no copy of their data. False
     * when the cloud took the request but is still stopping billing or a server first, so nothing is erased yet.
     */
    suspend fun delete(account: RhobearAccount): Boolean {
        val body = buildJsonObject { put("exportOptedOut", true) }
        val answer = call(signed(account, url("v1/account")).delete(body.toString().toRequestBody(JSON_TYPE)).build())
        return answer.string("erased") == "true"
    }

    /** `POST /v1/safety/reports`, the public report channel: its reference. No account goes with it. */
    suspend fun report(report: ReplyReport): String {
        val body = buildJsonObject {
            put("category", report.reason.category)
            put("target", ReplyReport.TARGET)
            put("description", report.description)
            put("good_faith", true)
            put("accurate", true)
        }
        return call(post("v1/safety/reports", body)).string("reference") ?: throw malformed()
    }

    /** `GET /v1/plans/status`: the account's plan and what is left of it, whoever bills it (web, App Store, Google Play). */
    suspend fun plan(account: RhobearAccount): RhobearPlan {
        val answer = call(signed(account, url("v1/plans/status")).get().build())
        return decode { json.decodeFromJsonElement(RhobearPlan.serializer(), answer) }
    }

    /** `GET /v1/billing/plan/tokens`: what the account did with its plan since it began or last renewed. */
    suspend fun planUsage(account: RhobearAccount): RhobearPlan.Usage {
        val answer = call(signed(account, url("v1/billing/plan/tokens")).get().build())
        return decode { json.decodeFromJsonElement(RhobearPlan.Usage.serializer(), answer) }
    }

    /** `POST /v1/billing/plan/tokens/why`: why a plan that a store bills is being cancelled. It changes nothing about the plan. */
    suspend fun giveReason(account: RhobearAccount, why: List<CancelReason>) {
        val body = buildJsonObject { putJsonArray("why") { why.forEach { add(it.code) } } }
        call(signedPost(account, "v1/billing/plan/tokens/why", body))
    }

    /**
     * `POST /v1/plans/store/prepare`, before Google Play's sheet opens: refused (`pack_active`) while the account has a
     * plan anywhere. Returns the token that ties the purchase to this account.
     */
    suspend fun preparePlanPurchase(account: RhobearAccount): String {
        val body = buildJsonObject { put("store", "google") }
        return call(signedPost(account, "v1/plans/store/prepare", body)).string("accountToken") ?: throw malformed()
    }

    /** `POST /v1/plans/store/verify`: hands in a paid purchase. The cloud asks Google itself; the plan is open when this returns. */
    suspend fun verifyPlanPurchase(account: RhobearAccount, purchaseToken: String) {
        val body = buildJsonObject {
            put("store", "google")
            put("purchaseToken", purchaseToken)
        }
        call(signedPost(account, "v1/plans/store/verify", body))
    }

    private fun signedPost(account: RhobearAccount, path: String, body: JsonObject): Request =
        signed(account, url(path)).post(body.toString().toRequestBody(JSON_TYPE)).build()

    /** The paired-server form of [machine]: the relay's address for it, authorized by the session. */
    fun server(machine: RhobearMachine, account: RhobearAccount): OpenCodeServer = OpenCodeServer(
        url = url("v1/machines", machine.id, "c").toString(),
        username = "",
        password = "",
        name = machine.name,
        headers = listOf(OpenCodeServer.Header("Authorization", "Bearer ${account.token}")),
    )

    /** [path] is ours (several segments); each of [ids] is one encoded segment, so an id can never add or climb a level. */
    private fun url(path: String, vararg ids: String): HttpUrl =
        baseURL.toHttpUrl().newBuilder().addPathSegments(path).apply { ids.forEach { addPathSegment(it) } }.build()

    private fun post(path: String, body: JsonObject): Request =
        Request.Builder().url(url(path)).post(body.toString().toRequestBody(JSON_TYPE)).build()

    private fun signed(account: RhobearAccount, url: HttpUrl): Request.Builder =
        Request.Builder().url(url).header("Authorization", "Bearer ${account.token}")

    private suspend fun call(request: Request): JsonObject = withContext(io) {
        val (status, text) = try {
            http().newCall(request).execute().use { it.code to it.body.string() }
        } catch (error: IOException) {
            throw RhobearAccountError("network", 0, error)
        }
        val body = runCatching { json.parseToJsonElement(text).jsonObject }.getOrNull()
        if (status !in 200..299) throw RhobearAccountError(body?.string("error") ?: "http_$status", status)
        body ?: JsonObject(emptyMap())
    }

    private fun malformed() = RhobearAccountError("malformed_answer", 200)

    /** A 2xx answer in a shape we don't know is malformed, never the parser's own exception. */
    private inline fun <T> decode(block: () -> T): T =
        try { block() } catch (error: IllegalArgumentException) { throw RhobearAccountError("malformed_answer", 200, error) }

    @Serializable private data class Options(val enabled: Boolean = false, val methods: List<String> = emptyList())

    @Serializable private data class MachineList(val machines: List<RhobearMachine>)

    @Serializable private data class ServerList(val servers: List<RhobearServer> = emptyList())

    @Serializable private data class KeyPlaces(val servers: List<Place> = emptyList()) {
        @Serializable data class Place(val id: String, val keys: String = "")
    }

    @Serializable private data class Credit(val balanceUsd: Double)

    @Serializable private data class OneMachine(val machine: RhobearMachine)

    companion object Key : DependencyKey<RhobearAccountClient> {
        override val liveValue: RhobearAccountClient by lazy { RhobearAccountClient() }

        /** RHOBEAR's cloud; a debug build or a test may point elsewhere. */
        const val DEFAULT_BASE_URL = "https://api.rhobear.ai"

        /** The return the cloud sends OpenRho's sign-ins back to (`openrho://auth/done`). */
        const val RETURN_TO = "openrho"

        private val JSON_TYPE = "application/json".toMediaType()
        private val json = Json { ignoreUnknownKeys = true }

        /** The browser's way back: `openrho://auth/done?handoff=…&code=…`, or `…&error=<reason>`. Null for any other link. */
        fun callback(link: String): Callback? {
            // HttpUrl parses only http(s); the path and query parse the same once the scheme is swapped.
            if (!link.startsWith("openrho://auth/done")) return null
            val url = ("https://" + link.removePrefix("openrho://")).toHttpUrlOrNull() ?: return null
            if (url.host != "auth" || url.encodedPath != "/done") return null
            val handoff = url.queryParameter("handoff")?.ifEmpty { null }
            url.queryParameter("error")?.let { return Callback.Failed(it, handoff) }
            val code = url.queryParameter("code")
            return if (handoff == null || code.isNullOrEmpty()) Callback.Failed("not_finished", handoff) else Callback.Done(handoff, code)
        }

        /** Whether [server] came from "Your servers" (a session, not a password), so signing out removes it. */
        fun isSignedInServer(server: OpenCodeServer): Boolean =
            server.password.isEmpty() && server.headers.any { it.name.equals("Authorization", ignoreCase = true) && it.value.startsWith("Bearer ") } &&
                server.relayPath.isNotEmpty()
    }
}

private fun JsonObject.string(name: String): String? = runCatching { this[name]?.jsonPrimitive?.content }.getOrNull()
