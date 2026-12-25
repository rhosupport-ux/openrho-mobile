package ai.opencode.local.mail

import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.EOFException
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory

/** What a mail server said no to, so the page can say it in the person's words. */
sealed class MailError(message: String) : IOException(message) {
    /** The server didn't take the address or its password. Its own words are left out: some repeat the address. */
    class Refused : MailError("refused")

    /** Only a sign-in page of the company gets in. */
    class NoPasswords : MailError("no passwords")

    /** What answers there isn't a mail server, or it broke the rules. */
    class NotMail : MailError("not a mail server")
}

/** One mail as the server sent it: the first [MailReader.PART] bytes, which hold its head and its words. */
class RawMail(val uid: Long, val bytes: ByteArray)

/**
 * The few words of IMAP that read (RFC 3501; iOS `MailReader`). There is no command here that
 * changes a mailbox: EXAMINE opens it read-only, and BODY.PEEK leaves a mail unread.
 *
 * Blocking. Closing it from another thread ends a wait.
 */
class MailReader(private val socket: Socket) : Closeable {
    class Inbox(
        val count: Long,
        /** Changes when the server numbers its mails anew. */
        val validity: Long,
    )

    private val input = BufferedInputStream(socket.getInputStream())
    private val output = socket.getOutputStream()
    private var tags = 0

    /** A piece of an answer: its text, with each byte block taken out and kept in [blocks]. */
    private class Answer(val text: String, val blocks: List<ByteArray>)

    fun greet() {
        val hello = answer().text.uppercase()
        if (!hello.startsWith("* OK") && !hello.startsWith("* PREAUTH")) throw MailError.NotMail()
    }

    fun logIn(user: String, password: String) {
        val can = ask("CAPABILITY").joinToString(" ") { it.text.uppercase() }
        if ("LOGINDISABLED" in can) throw MailError.NoPasswords()
        ask("LOGIN", listOf(user, password)) { throw MailError.Refused() }
    }

    fun openInbox(): Inbox {
        val said = ask("EXAMINE INBOX")
        val count = said.firstNotNullOfOrNull { EXISTS.find(it.text)?.groupValues?.get(1)?.toLongOrNull() } ?: throw MailError.NotMail()
        val validity = said.firstNotNullOfOrNull { VALIDITY.find(it.text)?.groupValues?.get(1)?.toLongOrNull() } ?: 0
        return Inbox(count, validity)
    }

    /** The newest [count] mails, the oldest of them first. */
    fun newest(count: Int, inbox: Inbox): List<RawMail> {
        if (inbox.count == 0L) return emptyList()
        return parsed(ask("FETCH ${maxOf(1, inbox.count - count + 1)}:${inbox.count} $WHAT"))
    }

    /** The numbers of the mails after [uid], in order. */
    fun after(uid: Long): List<Long> = ask("UID SEARCH UID ${uid + 1}:*")
        .filter { it.text.startsWith("* SEARCH", ignoreCase = true) }
        .flatMap { line -> line.text.drop(8).trim().split(' ').mapNotNull(String::toLongOrNull) }
        // "5:*" also means the last mail when that is number 3.
        .filter { it > uid }.distinct().sorted()

    fun mails(uids: List<Long>): List<RawMail> = if (uids.isEmpty()) emptyList() else parsed(ask("UID FETCH ${uids.joinToString(",")} $WHAT"))

    fun bye() {
        runCatching { ask("LOGOUT") }
        close()
    }

    override fun close() {
        runCatching { socket.close() }
    }

    private fun parsed(said: List<Answer>): List<RawMail> = said.mapNotNull { line ->
        if (!FETCH.containsMatchIn(line.text)) return@mapNotNull null
        val uid = UID.find(line.text)?.groupValues?.get(1)?.toLongOrNull() ?: return@mapNotNull null
        val bytes = line.blocks.firstOrNull()
            ?: QUOTED.find(line.text)?.groupValues?.get(1)?.replace(Regex("""\\(.)"""), "$1")?.toByteArray(Charsets.ISO_8859_1)
            ?: return@mapNotNull null
        RawMail(uid, bytes)
    }.sortedBy { it.uid }

    // MARK: A question and its answer

    private fun ask(command: String, words: List<String> = emptyList(), refused: () -> Nothing = { throw MailError.NotMail() }): List<Answer> {
        val tag = "a${++tags}"
        send("$tag $command")
        for (word in words) {
            val bytes = word.toByteArray()
            // A name or password with a quote, a line break or an umlaut goes as a counted block, so it can't be read as a command.
            if (word.all { it in ' '..'~' && it != '"' && it != '\\' }) {
                send(" \"$word\"")
            } else {
                send(" {${bytes.size}}\r\n")
                output.flush()
                while (true) {
                    val go = answer().text
                    if (go.startsWith("+")) break
                    if (go.startsWith("$tag ")) refused()
                }
                output.write(bytes)
            }
        }
        send("\r\n")
        output.flush()
        val said = mutableListOf<Answer>()
        while (true) {
            val line = answer()
            if (!line.text.startsWith("$tag ")) {
                said += line
                continue
            }
            if (!line.text.startsWith("$tag OK", ignoreCase = true)) refused()
            return said
        }
    }

    private fun send(text: String) = output.write(text.toByteArray(Charsets.ISO_8859_1))

    /** One line, with the counted blocks inside it. */
    private fun answer(): Answer {
        val text = StringBuilder()
        val blocks = mutableListOf<ByteArray>()
        while (true) {
            val line = line()
            text.append(line)
            val size = BLOCK.find(line)?.groupValues?.get(1)?.toLongOrNull() ?: return Answer(text.toString(), blocks)
            // We ask for 64 KB of a mail. A server that announces more is broken or means harm.
            if (size > MOST) throw MailError.NotMail()
            val block = ByteArray(size.toInt())
            var at = 0
            while (at < block.size) {
                val read = input.read(block, at, block.size - at)
                if (read < 0) throw EOFException()
                at += read
            }
            blocks += block
        }
    }

    private fun line(): String {
        val bytes = ByteArrayOutputStream()
        while (true) {
            val next = input.read()
            if (next < 0) throw EOFException()
            if (next == '\n'.code) break
            bytes.write(next)
            if (bytes.size() > MOST) throw MailError.NotMail()
        }
        return bytes.toString("ISO-8859-1").trimEnd('\r')
    }

    companion object {
        const val PART = 65_536
        private const val MOST = 1_000_000
        private const val WHAT = "(UID BODY.PEEK[]<0.$PART>)"
        private val EXISTS = Regex("""^\* (\d+) EXISTS""", RegexOption.IGNORE_CASE)
        private val VALIDITY = Regex("""\[UIDVALIDITY (\d+)\]""", RegexOption.IGNORE_CASE)
        private val FETCH = Regex("""^\* \d+ FETCH """, RegexOption.IGNORE_CASE)
        private val UID = Regex("""[( ]UID (\d+)""", RegexOption.IGNORE_CASE)
        private val QUOTED = Regex("""BODY\[\](?:<0>)? "((?:[^"\\]|\\.)*)"""", RegexOption.IGNORE_CASE)
        private val BLOCK = Regex("""\{(\d+)\}$""")

        /** The live way: TLS, a certificate the phone trusts, made out to this very server. */
        fun secure(host: String, port: Int): MailReader {
            val plain = Socket()
            try {
                plain.connect(InetSocketAddress(host, port), 15_000)
                plain.soTimeout = 60_000
                val socket = (SSLSocketFactory.getDefault() as SSLSocketFactory).createSocket(plain, host, port, true) as SSLSocket
                // Without this line a socket takes a good certificate of any other server.
                socket.sslParameters = socket.sslParameters.apply { endpointIdentificationAlgorithm = "HTTPS" }
                socket.startHandshake()
                return MailReader(socket)
            } catch (error: Throwable) {
                runCatching { plain.close() }
                throw error
            }
        }
    }
}
