// OpenRho origin: new file for the thumbs under an answer.
package ai.opencode.server.rhobear

/** What goes with Send under a thumb down. The desktop app writes the same words (`note.ts`). */
object AnswerNote {
    /** Only RHOBEAR's own models have a place to hear it. */
    const val PROVIDER = "rhobear"
    const val REASON_LIMIT = 500

    /** What `/v1/models/feedback` takes in one note. */
    const val LIMIT = 2000

    /** [answer] only when the person switched it on. */
    fun text(reason: String, answer: String? = null): String =
        listOfNotNull(reason.trim().ifEmpty { null }, answer?.let { "The answer:\n$it" }).joinToString("\n\n")
}
