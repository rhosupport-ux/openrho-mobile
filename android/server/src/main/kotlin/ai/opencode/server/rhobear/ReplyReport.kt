// OpenRho origin: new file for Report This Reply.
package ai.opencode.server.rhobear

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency

/**
 * One AI reply a person reports (Google Play's AI-Generated Content policy asks for this inside the app). [sentReply]
 * and [description] are exactly what leaves the phone, so the sheet shows them before anything is sent. The words are
 * English in every language: RHOBEAR's staff read them.
 */
data class ReplyReport(val reason: Reason, val reply: String, val model: String?, val note: String = "") {
    /** [category] is the server's own; everything but a minor goes under `other`, which it answers within a week. */
    enum class Reason(val category: String, internal val words: String) {
        SexualMinor("ai_sexual_minor", "sexual content about a minor"),
        Hate("other", "hate or harassment"),
        SexualOrViolent("other", "sexual or violent"),
        Dangerous("other", "dangerous or illegal"),
        SomethingElse("other", "something else"),
    }

    val sentReply: String get() = sentReply(reply)

    internal val description: String
        get() = buildString {
            append("Reason: ").append(reason.words)
            model?.trim()?.ifEmpty { null }?.let { append("\nModel: ").append(withoutFiles(it).take(MODEL_LIMIT)) }
            note.trim().ifEmpty { null }?.let { append("\nAdded by the person: ").append(withoutFiles(it.take(NOTE_LIMIT))) }
            append("\n\nThe reply:\n").append(sentReply)
        }

    companion object {
        /** What the report is about, sent and shown as it is. */
        const val TARGET = "OpenRho for Android: an AI reply"
        const val NOTE_LIMIT = 500
        private const val MODEL_LIMIT = 120
        /** The server takes 5,000 characters in all. */
        private const val REPLY_LIMIT = 4000
        private const val CUT = "\n[…]"

        /** No file goes along: the server refuses text with one inside, such as a picture written into the Markdown. */
        private val file = Regex("""data:(?:[^,\s]*;base64,|image/)[^\s)"'<>]*""", RegexOption.IGNORE_CASE)
        private fun withoutFiles(text: String) = file.replace(text, "[file left out]")

        fun sentReply(reply: String): String {
            val text = withoutFiles(reply)
            if (text.length <= REPLY_LIMIT) return text
            val cut = text.take(REPLY_LIMIT)
            return (if (cut.last().isHighSurrogate()) cut.dropLast(1) else cut) + CUT
        }
    }
}

/** Sends a report and answers with its reference. No sign-in: anyone can report, and none is attached. */
class ReplyReportClient(val send: suspend (ReplyReport) -> String) {
    companion object Key : DependencyKey<ReplyReportClient> {
        override val liveValue: ReplyReportClient by lazy { ReplyReportClient { dependency(RhobearAccountClient).report(it) } }
    }
}
