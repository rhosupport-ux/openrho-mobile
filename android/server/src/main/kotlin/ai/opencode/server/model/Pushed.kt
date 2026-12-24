package ai.opencode.server.model

import kotlinx.serialization.Serializable

/** The chat's `state` on the computer. An unknown name or reason is kept, and shown as not known. */
@Serializable
data class ReportedState(
    val name: String,
    val reason: String? = null,
    /** When a wait ends, in milliseconds since 1970. */
    val until: Double? = null,
)

/** What agents pushed, as the computer knows it (`GET /api/vcs/pushed`); newest first. */
data class PushedWork(val access: Access, val items: List<PushedBranch>) {
    enum class Access(val wire: String) {
        Ready("ready"), NoGitHub("no_gh"), SignedOut("signed_out"), NoRemote("no_remote"), NotAsked("not_asked")
    }

    /** The newest item's sign for each chat. */
    val signs: Map<String, PushedSign> get() = items.asReversed().associate { it.sessionID to it.sign }
}

data class PushedBranch(
    val sessionID: String,
    val repo: String,
    val branch: String,
    val base: String?,
    val files: Int,
    val additions: Int,
    val deletions: Int,
    /** GitHub's own page for opening a pull request. */
    val page: String?,
    val pull: Pull?,
    /** Merged and online by GitHub's own word. */
    val isLive: Boolean,
    val site: String?,
    val at: Double,
) {
    data class Pull(val number: Int, val title: String, val state: String, val url: String?, val failed: Int, val running: Int, val review: String?, val conflict: Boolean = false)

    /** The work went to the main branch itself, so there is nothing to ask for. */
    val isStraight: Boolean get() = base == null || base == branch

    val sign: PushedSign
        get() = when {
            isLive -> PushedSign.Live
            pull == null -> PushedSign.Pushed
            pull.state == "merged" -> PushedSign.Merged
            pull.state == "closed" -> PushedSign.Closed
            pull.conflict -> PushedSign.Conflict
            pull.state == "draft" -> PushedSign.Draft
            pull.failed > 0 -> PushedSign.ChecksFailed
            pull.review == "changes_requested" -> PushedSign.NeedsWork
            pull.running > 0 -> PushedSign.ChecksRunning
            pull.review == "approved" -> PushedSign.Reviewed
            pull.state == "open" -> PushedSign.Open
            else -> PushedSign.Pushed
        }
}

enum class PushedSign { Live, Merged, Closed, Conflict, Draft, ChecksFailed, NeedsWork, ChecksRunning, Reviewed, Open, Pushed }
