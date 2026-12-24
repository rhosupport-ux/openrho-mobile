// OpenRho origin: iOS `FreeCallText`.
package ai.opencode.feature.voice

/** A streaming reply as sentences to say. Each part of the raw text is said once, as soon as it is whole. */
object FreeCallText {
    const val code = "The code is on the screen."
    const val table = "The table is on the screen."
    const val needsInput = "I need an answer from you. It is on the screen."

    data class Next(val pieces: List<String>, val offset: Int)

    /** The whole sentences in [text] after [from], and where the next ones start. With [ended], everything left. */
    fun next(text: String, from: Int, ended: Boolean): Next {
        if (from >= text.length) return Next(emptyList(), from)
        val rest = text.substring(from)
        val end = if (ended) rest.length else boundary(rest)
        if (end <= 0) return Next(emptyList(), from)
        return Next(pieces(rest.substring(0, end)), from + end)
    }

    /** Code and tables are named, not read; links and paths are read as [ListenText] reads them. */
    fun pieces(markdown: String): List<String> = ListenText.pieces(ListenText.spoken(named(markdown)))
        .map { it.replace(marks, "").trim() }
        .filter { piece -> piece.any(Char::isLetterOrDigit) }

    private val marks = Regex("[*`#|]+")

    /** Only the letters and digits, to tell whether two texts say the same. */
    fun letters(text: String): String = text.lowercase().filter(Char::isLetterOrDigit)

    fun words(text: String): List<String> = text.lowercase().replace("’", "'")
        .splitToSequence(notInWords).filter(String::isNotEmpty).toList()

    private val notInWords = Regex("[^\\p{L}\\p{N}\\p{M}']+")

    private fun named(markdown: String): String {
        val lines = mutableListOf<String>()
        var inCode = false
        var inTable = false
        for (line in markdown.lines()) {
            val trimmed = line.trim()
            if (trimmed.startsWith("```")) {
                if (!inCode) lines += code
                inCode = !inCode
                continue
            }
            if (inCode) continue
            val isRow = trimmed.startsWith("|") && trimmed.drop(1).contains("|")
            if (isRow && !inTable) lines += table
            inTable = isRow
            if (!isRow) lines += line
        }
        return lines.joinToString("\n")
    }

    /** The end of the last whole sentence or line, never inside open code or a table still coming. */
    private fun boundary(rest: String): Int {
        val fences = Regex("```").findAll(rest).map { it.range.first }.toList()
        val limit = if (fences.size % 2 != 0) fences.last() else rest.length
        var end = 0
        val word = StringBuilder()
        var inRow = false
        var atLineStart = true
        for (index in 0 until limit) {
            val character = rest[index]
            if (atLineStart) inRow = character == '|'
            atLineStart = character == '\n'
            val next = index + 1
            when {
                // A table is whole only once another line follows it.
                character == '\n' -> if (!inRow || (next < limit && rest[next] != '|')) end = next
                inRow -> Unit
                character in "。！？" -> end = next
                character in ".!?" && next < limit && rest[next].isWhitespace() && (character != '.' || endsSentence(word.toString())) -> end = next
            }
            if (character.isWhitespace()) word.clear() else word.append(character)
        }
        // Code just closed is whole too.
        if (fences.isNotEmpty() && fences.size % 2 == 0) {
            val afterFence = fences.last() + 3
            if (afterFence == rest.length || rest[afterFence] == '\n') end = maxOf(end, afterFence)
        }
        return end
    }

    /** Not "1." of a list, "e.g." or an initial. */
    private fun endsSentence(word: String): Boolean {
        val bare = word.trim { !it.isLetterOrDigit() }
        return bare.length > 1 && !bare.contains('.') && !bare.all(Char::isDigit) && bare.lowercase() !in abbreviations
    }

    private val abbreviations = setOf("mr", "mrs", "dr", "st", "vs", "etc", "no")
}
