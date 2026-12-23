// OpenRho origin: iOS `ListenText`.
package ai.opencode.feature.voice

import java.text.BreakIterator

/**
 * What a reply's Listen button does to the words: code fences collapse to a sentence and the Markdown
 * comes off ([VoiceSessionDelegator.spokenReply]), then addresses, paths and tables become what a
 * person would say.
 */
object ListenText {
    /** A voice takes at most 4,000 characters at once (`TextToSpeech.getMaxSpeechInputLength`). */
    private const val LONGEST = 3_900

    fun spoken(markdown: String): String = readable(VoiceSessionDelegator.spokenReply(markdown))

    /**
     * The sentences to read, in order. A line ends one whether or not it has a full stop, so headings
     * and list items get their pause, and the first sound waits for one sentence, not the whole reply.
     */
    fun pieces(text: String): List<String> = text.lines().flatMap { line ->
        val sentences = BreakIterator.getSentenceInstance().apply { setText(line) }
        generateSequence(sentences.first()) { sentences.next().takeIf { it != BreakIterator.DONE } }
            .zipWithNext { from, to -> line.substring(from, to).trim() }.toList()
    }.flatMap { it.chunked(LONGEST) }.filter { piece -> piece.any(Char::isLetterOrDigit) }

    private val address = Regex("""<?\b(?:https?|ftp)://(?:www\.)?([^\s/?#<>()"“”]+)(?:[/?#][^\s<>()"“”]*)?>?""")
    private val windowsPath = Regex("""\b[A-Za-z]:\\(?:[^\\\s"“”<>|]+(?: [^\\\s"“”<>|]+)*\\)*([^\\\s"“”<>|]+)""")
    private val path = Regex("""(^|[\s("“'])~?(?:/[\w.@+\-]+)+/([\w.@+\-]+)/?""")
    private val shortPath = Regex("""(^|[\s("“'])(?:[\w.@+\-]+/){2,}([\w.@+\-]+)""")

    /**
     * `https://www.example.com/a/b?c` is “example.com”, `C:\Users\me\notes.md` and `/home/me/notes.md`
     * are “notes.md”, a table row is its cells, a rule is nothing.
     */
    fun readable(text: String): String = text.lines().mapNotNull { written ->
        val trimmed = written.trim()
        if (trimmed.isNotEmpty() && trimmed.all { it in "|-:=*_ " }) return@mapNotNull null
        val isRow = trimmed.startsWith("|") && trimmed.endsWith("|")
        val line = if (isRow) trimmed.split("|").map(String::trim).filter(String::isNotEmpty).joinToString(", ") else written
        line
            .replace(address) { match ->
                // A full stop or comma after the address belongs to the sentence.
                val end = match.value.last().takeIf { it in ".,;:!" }?.toString().orEmpty()
                match.groupValues[1].trim('.', ',', ';', ':', '!') + end
            }
            .replace(windowsPath) { it.groupValues[1] }
            .replace(path) { it.groupValues[1] + it.groupValues[2] }
            // 12/22/2026 is a date.
            .replace(shortPath) { if (it.value.any(Char::isLetter)) it.groupValues[1] + it.groupValues[2] else it.value }
    }.joinToString("\n")
}
