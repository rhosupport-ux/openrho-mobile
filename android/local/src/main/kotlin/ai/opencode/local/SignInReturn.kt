package ai.opencode.local

import ai.opencode.core.dependencies.dependency
import java.io.Closeable
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Where a connector's sign-in page comes back to: an address on the phone itself, open only while
 * the page is.
 *
 * Servers accept an app's own address only rarely, but this kind always (RFC 8252, section 7.3).
 * Another app could knock here too; the code it would need is proven with PKCE and `state`.
 */
class SignInReturn : Closeable {
    val address: String

    private val socket: ServerSocket
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val arrivals = CompletableDeferred<String>()
    private var accepting: Job? = null
    private val open = ConcurrentHashMap.newKeySet<Socket>()

    init {
        socket = ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"))
        address = "http://127.0.0.1:${socket.localPort}/return"
        accepting = scope.launch {
            while (isActive) {
                val connection = try {
                    socket.accept()
                } catch (_: IOException) {
                    break
                }
                // Each on its own: a browser may open a line ahead of time and say nothing on it.
                launch { serve(connection) }
            }
        }
    }

    private fun serve(connection: Socket) {
        open += connection
        try {
            connection.use(::answer)
        } catch (_: IOException) {
        } finally {
            open -= connection
        }
    }

    /** The first answer that comes back. Throws [CancellationException] when closed before. */
    suspend fun answer(): String = arrivals.await()

    /** Opens the page in the system's own tab, and waits for the answer. */
    suspend fun show(page: String): String {
        dependency(PhoneSignInPage).open(page)
        return answer()
    }

    override fun close() {
        arrivals.cancel(CancellationException("The sign-in was closed."))
        try {
            socket.close()
        } catch (_: IOException) {
        }
        for (connection in open) {
            try {
                connection.close()
            } catch (_: IOException) {
            }
        }
        accepting?.cancel()
        accepting = null
        scope.cancel()
    }

    /** One request, one short page. Anything but the sign-in's answer (a browser asks for icons too) gets nothing. */
    private fun answer(connection: Socket) {
        val bytes = ByteArray(16 * 1024)
        val read = connection.getInputStream().read(bytes)
        val request = if (read > 0) String(bytes, 0, read, Charsets.UTF_8) else ""
        val query = query(request)
        val page = if (query == null) "" else SIGNED_IN
        val head = "HTTP/1.1 ${if (query == null) "404 Not Found" else "200 OK"}\r\n" +
            "Content-Type: text/html; charset=utf-8\r\n" +
            "Content-Length: ${page.toByteArray(Charsets.UTF_8).size}\r\n" +
            "Cache-Control: no-store\r\n" +
            "Connection: close\r\n\r\n"
        connection.getOutputStream().write((head + page).toByteArray(Charsets.UTF_8))
        connection.getOutputStream().flush()
        if (query != null) arrivals.complete("$address?$query")
    }

    companion object {
        /** `code=…&state=…` out of `GET /return?code=…&state=… HTTP/1.1`. */
        fun query(request: String): String? {
            val line = request.substringBefore('\n').trimEnd('\r').split(' ').filter(String::isNotEmpty)
            if (line.size != 3 || line[0] != "GET" || !line[1].startsWith("/return?")) return null
            val query = line[1].removePrefix("/return?")
            val names = query.split('&').map { it.substringBefore('=') }
            return if ("code" in names || "error" in names) query else null
        }

        private const val SIGNED_IN =
            "<!doctype html><meta name=viewport content='width=device-width'>" +
                "<p style='font:17px system-ui;margin:40px'>Signed in. You can go back to OpenRho."
    }
}
