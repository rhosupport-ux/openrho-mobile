package ai.opencode.local

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.sharing.SharedKey
import ai.opencode.core.sharing.shared
import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.browser.customtabs.CustomTabsIntent
import androidx.core.net.toUri
import java.io.IOException
import java.net.URI
import java.net.URLDecoder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.FormBody
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** Opens a connector's sign-in page in the system's own tab. Tests give their own. */
fun interface PhoneSignInPage {
    suspend fun open(url: String)

    companion object Key : DependencyKey<PhoneSignInPage> {
        override val liveValue: PhoneSignInPage by lazy {
            PhoneSignInPage { url ->
                withContext(Dispatchers.Main) {
                    val tab = CustomTabsIntent.Builder().setShowTitle(true).build()
                    tab.intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    try {
                        tab.launchUrl(dependency(AppContext), url.toUri())
                    } catch (_: ActivityNotFoundException) {
                        throw PhoneConnectorError.SignInClosed
                    }
                }
            }
        }

        override val testValue: PhoneSignInPage = PhoneSignInPage { throw AssertionError("Unimplemented: PhoneSignInPage.open") }
    }
}

/** A kept sign-in, in the phone's keychain. Its text never leaves the keychain, a log or an error. */
@Serializable
internal data class PhoneSignInTokens(
    val access: String,
    val refresh: String? = null,
    /** 0 when the server said nothing about how long it lasts. */
    val expiresAt: Long = 0,
    val clientId: String,
    val tokenEndpoint: String,
    val resource: String,
    val scope: String? = null,
) {
    override fun toString(): String = "PhoneSignInTokens(expiresAt=$expiresAt)"
}

/** Forgets the sign-in kept for [keptAs] when the connector is removed. */
internal fun forgetSignIn(keptAs: String) {
    shared(SharedKey.keychain<String?>(keptAs, null)).set(null)
}

/**
 * The MCP authorization spec, the smallest way that works: the protected resource's metadata, the
 * authorization server's metadata, registration of this app, PKCE S256, `state`, `resource`, and
 * renewal with the kept refresh token.
 *
 * The sign-in page is the app's only part; this class never shows one itself.
 */
internal class PhoneConnectorAuth(
    private val resource: HttpUrl,
    private val signIn: PhoneSignIn,
    private val http: OkHttpClient,
) {
    private val key = SharedKey.keychain<String?>(signIn.keptAs, null)
    private val mutex = Mutex()
    /** No automatic redirect: every address that is used is checked by [allowed] first. */
    private val client = http.newBuilder().followRedirects(false).followSslRedirects(false).build()

    /** The kept access token, renewed first when it is near its end. Null when there is none. */
    suspend fun currentToken(): String? = mutex.withLock {
        val kept = read() ?: return null
        if (kept.expiresAt == 0L || kept.expiresAt > System.currentTimeMillis() + EXPIRY_MARGIN) return kept.access
        refreshLocked(kept)?.access
    }

    /** A kept sign-in renewed, else a page. Throws [PhoneConnectorError]. */
    suspend fun signIn(challenge: String?): String = mutex.withLock {
        val kept = read()
        if (kept?.refresh != null) refreshLocked(kept)?.let { return it.access }
        val tokens = authorize(challenge)
        write(tokens)
        tokens.access
    }

    private suspend fun refreshLocked(kept: PhoneSignInTokens): PhoneSignInTokens? {
        val refresh = kept.refresh ?: return null
        val endpoint = kept.tokenEndpoint.toHttpUrlOrNull() ?: return null
        val form = FormBody.Builder()
            .add("grant_type", "refresh_token")
            .add("refresh_token", refresh)
            .add("client_id", kept.clientId)
            .add("resource", kept.resource)
            .build()
        val answer = postForm(endpoint, form) ?: run {
            clear()
            return null
        }
        val access = answer.string("access_token") ?: run {
            clear()
            return null
        }
        val next = kept.copy(access = access, refresh = answer.string("refresh_token") ?: refresh, expiresAt = expiry(answer))
        write(next)
        return next
    }

    private suspend fun authorize(challenge: String?): PhoneSignInTokens {
        val page = signIn.page ?: throw PhoneConnectorError.SignInNeeded
        val protected = challenge?.let(::resourceMetadata)?.let { fetch(it) } ?: discoverProtected()
        val issuer = (protected["authorization_servers"] as? JsonArray)?.firstOrNull()?.jsonPrimitive?.contentOrNull
            ?: throw PhoneConnectorError.KeyNeeded
        val issuerUrl = issuer.toHttpUrlOrNull()?.takeIf(::allowed) ?: throw PhoneConnectorError.KeyNeeded
        val server = discoverAuthorizationServer(issuerUrl) ?: throw PhoneConnectorError.KeyNeeded
        val authorization = server.url("authorization_endpoint") ?: throw PhoneConnectorError.KeyNeeded
        val token = server.url("token_endpoint") ?: throw PhoneConnectorError.KeyNeeded
        val registration = server.url("registration_endpoint") ?: throw PhoneConnectorError.KeyNeeded
        val redirect = signIn.returnsTo
        val clientId = register(registration, redirect)
        val verifier = random(32)
        val challengeValue = base64(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray()))
        val state = random(16)
        val scope = (protected["scopes_supported"] as? JsonArray)?.mapNotNull { it.jsonPrimitive.contentOrNull }?.joinToString(" ")
        val pageUrl = authorization.newBuilder()
            .addQueryParameter("response_type", "code")
            .addQueryParameter("client_id", clientId)
            .addQueryParameter("redirect_uri", redirect)
            .addQueryParameter("code_challenge", challengeValue)
            .addQueryParameter("code_challenge_method", "S256")
            .addQueryParameter("state", state)
            .addQueryParameter("resource", resource.toString())
            .apply { if (!scope.isNullOrEmpty()) addQueryParameter("scope", scope) }
            .build()
        val returned = try {
            page.show(pageUrl.toString(), redirect)
        } catch (error: CancellationException) {
            currentCoroutineContext().ensureActive()
            throw PhoneConnectorError.SignInClosed
        }
        val code = returnedCode(returned, state)
        val form = FormBody.Builder()
            .add("grant_type", "authorization_code")
            .add("code", code)
            .add("redirect_uri", redirect)
            .add("client_id", clientId)
            .add("code_verifier", verifier)
            .add("resource", resource.toString())
            .build()
        val answer = postForm(token, form) ?: throw PhoneConnectorError.KeyNeeded
        val access = answer.string("access_token") ?: throw PhoneConnectorError.KeyNeeded
        return PhoneSignInTokens(
            access = access,
            refresh = answer.string("refresh_token"),
            expiresAt = expiry(answer),
            clientId = clientId,
            tokenEndpoint = token.toString(),
            resource = resource.toString(),
            scope = answer.string("scope") ?: scope,
        )
    }

    private suspend fun register(endpoint: HttpUrl, redirect: String): String {
        val body = buildJsonObject {
            put("client_name", APP_NAME)
            put("redirect_uris", buildJsonArray { add(JsonPrimitive(redirect)) })
            put("grant_types", buildJsonArray {
                add(JsonPrimitive("authorization_code"))
                add(JsonPrimitive("refresh_token"))
            })
            put("response_types", buildJsonArray { add(JsonPrimitive("code")) })
            put("token_endpoint_auth_method", "none")
        }.toString()
        val answer = postJson(endpoint, body) ?: throw PhoneConnectorError.KeyNeeded
        return answer.string("client_id") ?: throw PhoneConnectorError.KeyNeeded
    }

    private suspend fun discoverProtected(): JsonObject {
        for (url in wellKnown(resource, "oauth-protected-resource")) fetch(url)?.let { return it }
        throw PhoneConnectorError.KeyNeeded
    }

    private suspend fun discoverAuthorizationServer(issuer: HttpUrl): JsonObject? {
        val path = issuer.encodedPath.trim('/')
        val candidates = buildList {
            for (name in listOf("oauth-authorization-server", "openid-configuration")) {
                add(issuer.newBuilder().encodedPath("/.well-known/$name${if (path.isEmpty()) "" else "/$path"}").query(null).fragment(null).build())
                add(issuer.newBuilder().encodedPath("/.well-known/$name").query(null).fragment(null).build())
            }
            add(issuer.newBuilder().encodedPath("${issuer.encodedPath.trimEnd('/')}/.well-known/openid-configuration").query(null).fragment(null).build())
        }
        for (url in candidates.distinct()) {
            val json = fetch(url) ?: continue
            if (json.string("authorization_endpoint") != null && json.string("token_endpoint") != null) return json
        }
        return null
    }

    /** RFC 9728 and RFC 8414 put the path after the well-known name, and at the root for a server at the root. */
    private fun wellKnown(base: HttpUrl, name: String): List<HttpUrl> {
        val path = base.encodedPath.trim('/')
        val root = base.newBuilder().encodedPath("/.well-known/$name").query(null).fragment(null).build()
        if (path.isEmpty()) return listOf(root)
        val withPath = base.newBuilder().encodedPath("/.well-known/$name/$path").query(null).fragment(null).build()
        return listOf(withPath, root)
    }

    private fun resourceMetadata(challenge: String): HttpUrl? =
        Regex("resource_metadata\\s*=\\s*\"([^\"]+)\"").find(challenge)?.groupValues?.get(1)?.toHttpUrlOrNull()?.takeIf(::allowed)

    /**
     * Metadata stays on https, or on the phone itself. A private address is used only when it is
     * the one the person typed.
     */
    private fun allowed(url: HttpUrl): Boolean = reachable(url, resource)

    private suspend fun fetch(url: HttpUrl): JsonObject? {
        if (!allowed(url)) throw PhoneConnectorError.KeyNeeded
        return withContext(Dispatchers.IO) {
            try {
                client.newCall(Request.Builder().url(url).header("Accept", "application/json").build()).execute().use { response ->
                    if (!response.isSuccessful) null else json(response.body.string())
                }
            } catch (_: IOException) {
                throw PhoneConnectorError.NoAnswer
            }
        }
    }

    /** Null is a refusal. A server that is in trouble or busy has refused nothing. */
    private suspend fun postForm(url: HttpUrl, form: FormBody): JsonObject? = post(Request.Builder().url(url).post(form))

    private suspend fun postJson(url: HttpUrl, body: String): JsonObject? =
        post(Request.Builder().url(url).post(body.toRequestBody("application/json".toMediaType())))

    private suspend fun post(builder: Request.Builder): JsonObject? {
        if (!allowed(builder.build().url)) throw PhoneConnectorError.KeyNeeded
        return withContext(Dispatchers.IO) {
            try {
                client.newCall(builder.header("Accept", "application/json").build()).execute().use { response ->
                    if (response.code >= 500 || response.code == 429) throw PhoneConnectorError.NoAnswer
                    if (!response.isSuccessful) null else json(response.body.string())
                }
            } catch (_: IOException) {
                throw PhoneConnectorError.NoAnswer
            }
        }
    }

    private fun read(): PhoneSignInTokens? =
        shared(key).value?.let { runCatching { Json.decodeFromString(PhoneSignInTokens.serializer(), it) }.getOrNull() }

    private fun write(tokens: PhoneSignInTokens) {
        shared(key).set(Json.encodeToString(PhoneSignInTokens.serializer(), tokens))
    }

    private fun clear() {
        shared(key).set(null)
    }

    private fun expiry(json: JsonObject): Long {
        val seconds = json.string("expires_in")?.toLongOrNull() ?: return 0
        return System.currentTimeMillis() + seconds * 1000 - EXPIRY_MARGIN
    }

    private fun JsonObject.string(name: String): String? = (this[name] as? JsonPrimitive)?.contentOrNull

    private fun JsonObject.url(name: String): HttpUrl? = string(name)?.toHttpUrlOrNull()?.takeIf(::allowed)

    private companion object {
        const val APP_NAME = "OpenRho"
        const val EXPIRY_MARGIN = 30_000L

        val parser = Json { ignoreUnknownKeys = true }

        fun json(text: String): JsonObject? = runCatching { parser.parseToJsonElement(text).jsonObject }.getOrNull()

        fun random(size: Int): String {
            val bytes = ByteArray(size)
            SecureRandom().nextBytes(bytes)
            return base64(bytes)
        }

        fun base64(bytes: ByteArray): String = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
    }
}

/**
 * `code` out of the address a sign-in page came back to. An `error`, a missing `code` and a
 * `state` that is not ours are all refused.
 */
internal fun returnedCode(returned: String, state: String): String {
    val uri = runCatching { URI(returned) }.getOrNull() ?: throw PhoneConnectorError.SignInClosed
    val params = try {
        queryParameters(uri.rawQuery)
    } catch (_: IllegalArgumentException) {
        throw PhoneConnectorError.SignInClosed
    }
    if (params["error"] != null) throw PhoneConnectorError.SignInClosed
    if (params["state"] != state) throw PhoneConnectorError.SignInClosed
    return params["code"] ?: throw PhoneConnectorError.SignInClosed
}

private fun queryParameters(raw: String?): Map<String, String> = raw.orEmpty().split('&').mapNotNull { part ->
    if (part.isEmpty()) return@mapNotNull null
    URLDecoder.decode(part.substringBefore('='), "UTF-8") to URLDecoder.decode(part.substringAfter('=', ""), "UTF-8")
}.toMap()

/** Whether a host is the phone itself. */
internal fun isLoopback(host: String): Boolean = host == "127.0.0.1" || host == "localhost" || host == "::1"

private fun isPrivate(host: String): Boolean {
    if (isLoopback(host)) return true
    val quad = host.split('.').mapNotNull(String::toIntOrNull)
    if (quad.size == 4) {
        val (a, b) = quad
        return a == 0 || a == 10 || a == 127 || (a == 172 && b in 16..31) || (a == 192 && b == 168) ||
            (a == 169 && b == 254) || (a == 100 && b in 64..127)
    }
    if (host.contains(':')) return host.startsWith("fc") || host.startsWith("fd") || host.startsWith("fe80:")
    return !host.contains('.') || host.endsWith(".local") || host.endsWith(".home.arpa") || host.endsWith(".internal")
}

/**
 * Whether an address a server names may be asked: https, or plain http on the phone itself. The phone
 * itself and private addresses only when the person's own address is there.
 */
internal fun reachable(url: HttpUrl, typed: HttpUrl): Boolean {
    if (isLoopback(typed.host) && isLoopback(url.host)) return true
    if (url.scheme != "https") return false
    return !isPrivate(url.host) || url.host.equals(typed.host, ignoreCase = true)
}
