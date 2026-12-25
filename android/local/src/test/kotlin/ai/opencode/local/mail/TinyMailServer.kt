package ai.opencode.local.mail

import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.concurrent.thread

/** A small, real IMAP server on 127.0.0.1. Any command that isn't one of the reading ones is kept in [forbidden]. */
internal class TinyMailServer(private val user: String = "me@example.com", private val password: String = "abcd efgh") : Closeable {
    val mails = CopyOnWriteArrayList<Pair<Long, ByteArray>>()
    val commands = CopyOnWriteArrayList<String>()
    val forbidden = CopyOnWriteArrayList<String>()
    @Volatile var validity = 7L
    @Volatile var noPasswords = false
    @Volatile var hangsUpAtFetch = false
    @Volatile var announces: Long? = null
    @Volatile var greeting = "* OK ready"

    private val server = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
    private val accepting = thread(isDaemon = true) {
        while (true) {
            val socket = try { server.accept() } catch (_: IOException) { return@thread }
            thread(isDaemon = true) { runCatching { socket.use(::serve) } }
        }
    }

    fun open(): MailReader = MailReader(Socket("127.0.0.1", server.localPort).apply { soTimeout = 10_000 })

    fun put(uid: Long, from: String, subject: String, body: String, more: String = "") {
        mails += uid to "From: $from\r\nSubject: $subject\r\nDate: Thu, 24 Dec 2026 10:${"%02d".format(uid % 60)}:00 +0000\r\n$more\r\n$body\r\n".toByteArray()
    }

    private fun InputStream.line(): String? {
        val text = StringBuilder()
        while (true) {
            val next = read()
            if (next < 0) return null
            if (next == '\n'.code) return text.toString().trimEnd('\r')
            text.append(next.toChar())
        }
    }

    private fun serve(socket: Socket) {
        val input = socket.getInputStream()
        val output = socket.getOutputStream()
        fun say(text: String) = output.write((text + "\r\n").toByteArray(Charsets.ISO_8859_1))
        say(greeting)
        while (true) {
            var line = input.line() ?: return
            val words = mutableListOf<String>()
            while (true) {
                val size = Regex("""\{(\d+)}$""").find(line)?.groupValues?.get(1)?.toInt() ?: break
                say("+ go on")
                words += String(input.readNBytes(size))
                line = line.substringBeforeLast('{') + "#" + (input.line() ?: return)
            }
            val tag = line.substringBefore(' ')
            val command = line.substringAfter(' ')
            commands += command.replace(Regex("^LOGIN .*"), "LOGIN")
            when {
                command == "CAPABILITY" -> say("* CAPABILITY IMAP4rev1${if (noPasswords) " LOGINDISABLED" else ""}")
                command.startsWith("LOGIN ") -> {
                    val given = Regex(""""([^"]*)"|#""").findAll(command.drop(6)).map { if (it.value == "#") words.removeAt(0) else it.groupValues[1] }.toList()
                    if (given != listOf(user, password)) {
                        say("$tag NO [AUTHENTICATIONFAILED] $user is wrong")
                        continue
                    }
                }
                command == "EXAMINE INBOX" -> {
                    say("* FLAGS (\\Seen)")
                    say("* ${mails.size} EXISTS")
                    say("* OK [UIDVALIDITY $validity] numbers")
                }
                command.startsWith("UID SEARCH UID ") -> {
                    val from = command.removePrefix("UID SEARCH UID ").removeSuffix(":*").toLong()
                    // As the standard has it, the last mail always belongs to "n:*".
                    val found = mails.filter { it.first >= from }.ifEmpty { listOfNotNull(mails.lastOrNull()) }
                    say("* SEARCH ${found.joinToString(" ") { "${it.first}" }}")
                }
                command.startsWith("UID FETCH ") || command.startsWith("FETCH ") -> {
                    if (hangsUpAtFetch) return
                    if (!command.endsWith("(UID BODY.PEEK[]<0.65536>)")) forbidden += command
                    val which = command.removePrefix("UID ").removePrefix("FETCH ").substringBefore(' ')
                    mails.forEachIndexed { index, (uid, bytes) ->
                        val wanted = if (command.startsWith("UID")) "$uid" in which.split(',') else index + 1L in which.split(':').map(String::toLong).let { it[0]..it[1] }
                        if (!wanted) return@forEachIndexed
                        val part = bytes.copyOf(minOf(bytes.size, 65_536))
                        // Two orders are allowed; real servers use both.
                        val before = if (uid % 2 == 0L) "UID $uid " else ""
                        output.write("* ${index + 1} FETCH (${before}BODY[]<0> {${announces ?: part.size}}\r\n".toByteArray())
                        output.write(part)
                        say(if (before.isEmpty()) " UID $uid)" else ")")
                    }
                }
                command == "LOGOUT" -> {
                    say("* BYE")
                    say("$tag OK")
                    return
                }
                else -> {
                    forbidden += command
                    say("$tag BAD")
                    continue
                }
            }
            say("$tag OK done")
        }
    }

    override fun close() {
        server.close()
        accepting.interrupt()
    }
}
