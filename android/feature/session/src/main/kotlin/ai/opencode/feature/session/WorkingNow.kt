package ai.opencode.feature.session

import ai.opencode.core.strings.localized
import ai.opencode.feature.transcript.rows.InlineToolRow
import ai.opencode.server.model.OpenCodeJSONValue
import ai.opencode.server.model.OpenCodeToolCall
import ai.opencode.server.model.OpenCodeTranscriptItem
import java.net.URI
import java.text.NumberFormat
import java.time.Duration
import java.time.Instant

/** [sawStart] is false for what was already going on when the screen opened: its seconds would be too few. */
data class WorkingArrival(val what: WorkingNow, val at: Double, val sawStart: Boolean) {
    val instant: Instant get() = Instant.ofEpochMilli((at * 1000).toLong())
}

/**
 * What a running turn is doing right now, read from its last rows, for the Working line. A new value means
 * something arrived, so a value that stays is silence.
 */
sealed interface WorkingNow {
    /** The latest tool still running. Its [id] starts a new clock for the same command run twice; [looks] when it only reads or searches. */
    data class Using(override val title: String, val id: String = "", val looks: Boolean = false) : WorkingNow

    /** [words] counts what the model's maker has sent of it. */
    data class Thinking(val thought: OpenCodeTranscriptItem.Reasoning, val words: Int = words(thought.text)) : WorkingNow
    data class Answering(val length: Int) : WorkingNow

    /** A step is under way and nothing of it has come. */
    data object Waiting : WorkingNow

    /** Without the time, for a screen reader and as the line's identity. */
    val title: String
        get() = when (this) {
            is Using -> title
            is Thinking -> localized(ai.opencode.feature.transcript.R.string.transcript_thinking)
            is Answering -> localized(R.string.session_now_answering)
            Waiting -> localized(R.string.session_now_waiting)
        }

    /** [since] is when this value came. Past [SILENCE] without a new one, words that were flowing have stopped. */
    fun line(now: Instant, since: Instant, sawStart: Boolean = true, isChecking: Boolean = false): String {
        val quiet = seconds(since, now)
        val stopped = this is Answering || this is Thinking && words > 0
        if (stopped && quiet >= SILENCE) {
            val time = InlineToolRow.thoughtTime(quiet)
            return localized(if (isChecking) R.string.session_now_checking else R.string.session_now_silent, time)
        }
        return when (this) {
            is Thinking -> listOfNotNull(
                title,
                thought.startedAt?.let { InlineToolRow.thoughtTime(seconds(it, now)) },
                words.takeIf { it > 1 }?.let { localized(R.string.session_now_words, NumberFormat.getIntegerInstance().format(it)) },
            ).joinToString(", ")
            is Answering -> title
            is Using, Waiting -> if (quiet < 1 || !sawStart) title else "$title, ${InlineToolRow.thoughtTime(quiet)}"
        }
    }

    companion object {
        /** The session reads itself again after 20 quiet seconds (`State.watchdogSeconds`), so by now it has checked. */
        const val SILENCE = 30L

        private val LOOKING = setOf("read", "list", "glob", "grep", "webfetch", "websearch")

        private fun seconds(since: Instant, now: Instant): Long = Duration.between(since, now).seconds.coerceAtLeast(0)

        fun of(items: List<OpenCodeTranscriptItem>): WorkingNow {
            var last: WorkingNow? = null
            for (item in items.asReversed()) {
                when (item) {
                    is OpenCodeTranscriptItem.UserText, is OpenCodeTranscriptItem.UserImages, is OpenCodeTranscriptItem.UserFiles -> break
                    is OpenCodeTranscriptItem.Tool ->
                        if (item.call.status == OpenCodeToolCall.Status.Running || item.call.status == OpenCodeToolCall.Status.Streaming) {
                            return Using(title(item.call), item.id, looks = item.call.name in LOOKING)
                        }
                    is OpenCodeTranscriptItem.Reasoning ->
                        if (item.inProgress && last == null) last = Thinking(item)
                    is OpenCodeTranscriptItem.AssistantMarkdown ->
                        if (item.inProgress && last == null) last = Answering(item.text.length)
                    else -> Unit
                }
            }
            return last ?: Waiting
        }

        fun title(call: OpenCodeToolCall): String {
            val input = call.input.obj
            fun string(key: String) = input?.get(key)?.string?.trim()?.lineSequence()?.first()?.takeIf { it.isNotEmpty() }
            val file = call.inputPath?.let { it.trimEnd('/').substringAfterLast('/').ifEmpty { it } } ?: writtenPath(call.input)
            val (verb, target) = when (call.name) {
                "read", "list" -> R.string.session_now_reading to file
                "webfetch" -> R.string.session_now_reading to string("url")?.let(::host)
                "write" -> R.string.session_now_writing to file
                "edit", "patch", "apply_patch" -> R.string.session_now_editing to file
                "grep", "glob" -> R.string.session_now_searching to string("pattern")
                "websearch" -> R.string.session_now_searching to string("query")
                "shell", "bash" -> R.string.session_now_running to string("command")?.let { cut(it, 20) }
                "subagent", "task" -> R.string.session_now_asking to (string("agent") ?: string("subagent_type"))
                else -> null to null
            }
            if (verb != null && target != null) return localized(verb, cut(target))
            return listOfNotNull(call.displayName, InlineToolRow.detail(call)?.let(::cut)).joinToString(" ")
        }

        /** Short enough that the seconds after it stay on the line; a command shares it with Move to Background. */
        private fun cut(text: String, most: Int = 28): String = if (text.length > most) text.take(most - 1).trimEnd() + "…" else text

        /** The file a call still being written names: its input is a piece of JSON until it ends. */
        private fun writtenPath(input: OpenCodeJSONValue): String? {
            val json = (input as? OpenCodeJSONValue.Str)?.value ?: return null
            val path = PATH.find(json.take(2_000))?.groupValues?.get(1) ?: return null
            return path.replace("\\\\", "/").trimEnd('/').substringAfterLast('/').ifEmpty { null }
        }

        private val PATH = Regex("\"(?:path|filePath|file_path)\"\\s*:\\s*\"([^\"]+)\"")

        private fun host(url: String): String = runCatching { URI(url).host?.removePrefix("www.") }.getOrNull() ?: url

        private fun words(text: String): Int {
            var count = 0
            var inWord = false
            for (character in text) {
                val isWord = !character.isWhitespace()
                if (isWord && !inWord) count += 1
                inWord = isWord
            }
            return count
        }
    }
}
