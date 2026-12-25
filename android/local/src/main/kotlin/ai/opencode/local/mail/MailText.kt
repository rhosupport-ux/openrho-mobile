package ai.opencode.local.mail

import java.io.ByteArrayOutputStream
import java.nio.charset.Charset
import java.time.Instant
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

/** What a person and the model read of a mail (iOS `MailText`). A stranger wrote every word of it. */
data class MailText(val name: String, val address: String, val subject: String, val at: Instant?, val words: String) {
    /** Who it is from, as the list and a notice show it. */
    val sender: String get() = name.ifEmpty { address }

    companion object {
        /** What the model gets of one mail. A longer one says what matters before that, and a phone reads slowly. */
        const val MOST_WORDS = 6_000

        fun read(raw: ByteArray): MailText {
            val part = Part.of(raw)
            val from = part.head("from").orEmpty()
            val open = from.lastIndexOf('<')
            val address = (if (open >= 0) from.substring(open + 1).substringBefore('>') else from.substringBefore('(')).trim()
            val name = if (open > 0) decoded(from.substring(0, open).trim().removeSurrounding("\"").replace("\\\"", "\"")) else ""
            return MailText(
                name = oneLine(name),
                address = oneLine(address),
                subject = oneLine(decoded(part.head("subject").orEmpty())),
                at = part.head("date")?.let(::date),
                words = words(part).take(MOST_WORDS).let { if (it.isNotEmpty() && it.last().isHighSurrogate()) it.dropLast(1) else it },
            )
        }

        /**
         * One line without the signs nobody sees. Those that turn the writing direction can make a
         * sender or a subject read as something else.
         */
        fun oneLine(text: String): String = text
            .filterNot { it.category == CharCategory.FORMAT && it != '\u200D' && it != '\u200C' }
            .replace(Regex("""[\s\p{Cntrl}]+"""), " ").trim().take(300)

        private fun date(text: String): Instant? = runCatching {
            val plain = text.replace(Regex("""\([^)]*\)"""), "").replace(Regex("""\s+"""), " ").trim()
                .replace(Regex("""^[A-Za-z]{3},? """), "").replace(Regex(""" (GMT|UTC?|Z)$"""), " +0000")
            ZonedDateTime.parse(plain, DATE).toInstant()
        }.getOrNull()

        private val DATE = DateTimeFormatter.ofPattern("d MMM yyyy H:mm[:ss] Z", Locale.ENGLISH)

        // MARK: The words of a mail

        private fun words(mail: Part): String {
            val parts = mutableListOf<Part>()
            collect(mail, parts, 0)
            val plain = parts.firstOrNull { it.kind == "text/plain" }?.text()?.trim().orEmpty()
            val text = plain.ifEmpty { parts.firstOrNull { it.kind == "text/html" }?.text()?.let(::withoutMarkup).orEmpty() }
            return text.replace("\r\n", "\n").replace(Regex("""[ \t\u00A0]+"""), " ").replace(Regex("""\n\s*\n\s*"""), "\n\n").trim()
        }

        private fun collect(part: Part, into: MutableList<Part>, depth: Int) {
            if (part.kind.startsWith("multipart/") && depth < 8) {
                part.parts().forEach { collect(it, into, depth + 1) }
            } else if (part.kind.startsWith("text/") && part.head("content-disposition")?.trim()?.startsWith("attachment", ignoreCase = true) != true) {
                into += part
            }
        }

        private fun withoutMarkup(html: String): String = html
            .replace(Regex("""(?is)<(script|style|head|title)\b.*?</\1\s*>|<!--.*?-->"""), " ")
            .replace(Regex("""\s+"""), " ")
            .replace(Regex("""(?i)<(br|/p|/div|/tr|/li|/h[1-6])\b[^>]*>"""), "\n")
            .replace(Regex("""<[^>]*>?"""), " ")
            .replace(Regex("""&(#x?[0-9A-Fa-f]{1,6}|[A-Za-z]{2,6});""")) { sign(it.groupValues[1]) ?: it.value }

        private fun sign(name: String): String? = when {
            name.startsWith("#x", ignoreCase = true) -> name.drop(2).toIntOrNull(16)?.let(::character)
            name.startsWith("#") -> name.drop(1).toIntOrNull()?.let(::character)
            else -> NAMED[name.lowercase()]
        }

        private fun character(code: Int): String? = if (Character.isValidCodePoint(code) && code !in 0xD800..0xDFFF) String(Character.toChars(code)) else null

        private val NAMED = mapOf(
            "amp" to "&", "lt" to "<", "gt" to ">", "quot" to "\"", "apos" to "'", "nbsp" to " ", "euro" to "€", "pound" to "£",
            "ndash" to "–", "mdash" to "–", "hellip" to "…", "rsquo" to "’", "lsquo" to "‘", "rdquo" to "”", "ldquo" to "“",
        )

        // MARK: Letters

        /** `=?UTF-8?B?…?=` in a subject or a name (RFC 2047). */
        fun decoded(text: String): String {
            // Between two such words a space only separates them; a letter may even be cut in two.
            val joined = text.replace(Regex("""(\?=)\s+(=\?)"""), "$1$2")
            val result = StringBuilder()
            val bytes = ByteArrayOutputStream()
            var set = ""
            fun flush() {
                result.append(String(bytes.toByteArray(), charset(set)))
                bytes.reset()
            }
            var at = 0
            for (word in ENCODED.findAll(joined)) {
                if (word.range.first > at || !word.groupValues[1].equals(set, ignoreCase = true)) flush()
                result.append(joined, at, word.range.first)
                set = word.groupValues[1]
                val body = word.groupValues[3]
                bytes.write(if (word.groupValues[2].uppercase() == "B") base64(body.toByteArray()) else quotedPrintable(body.replace('_', ' ').toByteArray()))
                at = word.range.last + 1
            }
            flush()
            return result.append(joined.substring(at)).toString()
        }

        private val ENCODED = Regex("""=\?([^?*\s]+)(?:\*[^?\s]*)?\?([BbQq])\?([^?\s]*)\?=""")

        internal fun charset(name: String?): Charset = runCatching { Charset.forName(name!!.trim('"', ' ', '\'')) }.getOrDefault(Charsets.UTF_8)

        /** Forgives line breaks and a cut end, as a mail read only in part has them. */
        internal fun base64(bytes: ByteArray): ByteArray {
            val out = ByteArrayOutputStream()
            var bits = 0
            var count = 0
            for (byte in bytes) {
                val value = ALPHABET.indexOf(byte.toInt().toChar())
                if (byte.toInt().toChar() == '=') break
                if (value < 0) continue
                bits = (bits shl 6) or value
                count += 6
                if (count >= 8) {
                    count -= 8
                    out.write(bits shr count and 0xFF)
                }
            }
            return out.toByteArray()
        }

        private const val ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

        internal fun quotedPrintable(bytes: ByteArray): ByteArray {
            val out = ByteArrayOutputStream()
            var at = 0
            while (at < bytes.size) {
                val byte = bytes[at].toInt()
                if (byte != '='.code) {
                    out.write(byte)
                    at++
                    continue
                }
                val end = bytes.drop2(at + 1)
                when {
                    end.startsWith("\r\n") -> at += 3
                    end.startsWith("\n") -> at += 2
                    end.length == 2 && end.all { it.isHex() } -> {
                        out.write(end.toInt(16))
                        at += 3
                    }
                    else -> {
                        out.write(byte)
                        at++
                    }
                }
            }
            return out.toByteArray()
        }

        private fun ByteArray.drop2(at: Int): String = String(this, minOf(at, size), minOf(2, maxOf(0, size - at)), Charsets.ISO_8859_1)
        private fun Char.isHex() = this in '0'..'9' || this in 'a'..'f' || this in 'A'..'F'
    }

    /** A mail or a part of it: its head lines, and the bytes after the first empty line. */
    private class Part(private val heads: List<Pair<String, String>>, private val body: ByteArray) {
        val kind: String get() = head("content-type")?.substringBefore(';')?.trim()?.lowercase()?.ifEmpty { null } ?: "text/plain"

        fun head(name: String): String? = heads.firstOrNull { it.first == name }?.second

        private fun setting(name: String): String? =
            Regex("""(?i)(?:^|;)\s*$name\s*=\s*(?:"([^"]*)"|([^;\s]+))""").find(head("content-type").orEmpty())?.let { it.groupValues[1].ifEmpty { it.groupValues[2] } }

        fun text(): String {
            val plain = when (head("content-transfer-encoding")?.trim()?.lowercase()) {
                "base64" -> base64(body)
                "quoted-printable" -> quotedPrintable(body)
                else -> body
            }
            return String(plain, charset(setting("charset")))
        }

        fun parts(): List<Part> {
            val mark = setting("boundary") ?: return emptyList()
            val pieces = mutableListOf<Part>()
            var start = -1
            var at = 0
            while (at <= body.size) {
                val end = body.indexOfLine(at)
                val line = String(body, at, minOf(end, body.size) - at, Charsets.ISO_8859_1).trimEnd()
                if (line == "--$mark" || line == "--$mark--") {
                    if (start >= 0) pieces += of(body.copyOfRange(start, maxOf(start, at)))
                    start = if (line.endsWith("--") && line != "--$mark") -1 else minOf(end + 1, body.size)
                    if (start < 0) return pieces
                }
                at = end + 1
            }
            // The end is missing when only the beginning of a long mail was read.
            if (start in 0 until body.size) pieces += of(body.copyOfRange(start, body.size))
            return pieces
        }

        companion object {
            fun of(bytes: ByteArray): Part {
                val lines = mutableListOf<String>()
                var at = 0
                while (at < bytes.size) {
                    val end = bytes.indexOfLine(at)
                    val line = String(bytes, at, minOf(end, bytes.size) - at, Charsets.UTF_8).trimEnd('\r')
                    at = end + 1
                    if (line.isEmpty()) break
                    if ((line[0] == ' ' || line[0] == '\t') && lines.isNotEmpty()) lines[lines.size - 1] += " " + line.trim() else lines += line
                }
                val heads = lines.filter { ':' in it }.map { it.substringBefore(':').trim().lowercase() to it.substringAfter(':').trim() }
                return Part(heads, if (at < bytes.size) bytes.copyOfRange(at, bytes.size) else ByteArray(0))
            }

            fun ByteArray.indexOfLine(from: Int): Int {
                var at = from
                while (at < size && this[at] != '\n'.code.toByte()) at++
                return at
            }
        }
    }
}
