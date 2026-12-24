package ai.opencode.feature.session.state

import ai.opencode.core.strings.localized
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.StateSymbol
import ai.opencode.feature.session.R
import ai.opencode.server.model.PushedSign
import ai.opencode.server.model.ReportedState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/**
 * What an agent is doing, and why it is quiet, in the computer's own words (`openrho.why.*` there).
 * Never a guess: what nobody said is [Name.Unknown].
 */
data class AgentState(
    val name: Name,
    val reason: Reason? = null,
    /** When a wait ends. */
    val until: Instant? = null,
) {
    enum class Name(val wire: String) {
        Done("done"), PullRequestOpen("pr-open"), Merged("merged"), NeedsYou("needs-you"),
        Sleeps("sleeps"), Works("works"), BrokeOff("broke-off"), Unknown("unknown")
    }

    enum class Reason(val wire: String) {
        Question("question"), Permission("permission"), SignIn("sign-in"), Timer("timer"), Limit("limit"),
        Agent("agent"), Credit("credit"), Error("error"), Stopped("stopped")
    }

    /** The drawing's name in `shared/state-symbols/state-symbols.json`; what is not known has none. */
    val symbol: String? get() = name.wire.takeIf { name != Name.Unknown }

    fun words(zone: ZoneId = ZoneId.systemDefault()): String {
        val waits = when (reason) {
            Reason.Timer -> R.string.session_state_waiting_timer to R.string.session_state_waiting_timer_until
            Reason.Limit -> R.string.session_state_waiting_limit to R.string.session_state_waiting_limit_until
            Reason.Agent -> R.string.session_state_waiting_agent to R.string.session_state_waiting_agent_until
            else -> null
        }
        if (name == Name.Sleeps && waits != null && until != null) {
            return localized(waits.second, DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withZone(zone).format(until))
        }
        return localized(
            when (name) {
                Name.Done -> R.string.session_state_done
                Name.PullRequestOpen -> R.string.session_state_pull_request_open
                Name.Merged -> R.string.session_state_merged
                Name.NeedsYou -> if (reason == Reason.SignIn) R.string.session_state_needs_you_sign_in else R.string.session_state_needs_you
                Name.Works -> R.string.session_state_working
                Name.Unknown -> R.string.session_state_unknown
                Name.Sleeps -> waits?.first ?: R.string.session_state_waiting
                Name.BrokeOff -> when (reason) {
                    Reason.Error -> R.string.session_state_stopped_error
                    Reason.Credit -> R.string.session_state_stopped_credit
                    Reason.Limit -> R.string.session_state_stopped_limit
                    Reason.Stopped -> R.string.session_state_stopped_by_you
                    else -> R.string.session_state_stopped
                }
            },
        )
    }

    companion object {
        /**
         * An open question or a run this phone sees comes first; then the computer's own word,
         * which a pull request makes more exact. Null from a computer that says nothing about any
         * of its sessions ([speaks]).
         */
        fun of(
            waitsForYou: Boolean,
            isRunning: Boolean,
            reported: ReportedState?,
            pushed: PushedSign?,
            speaks: Boolean,
            now: Instant = Instant.now(),
        ): AgentState? {
            val said = reported?.let { state ->
                Name.entries.firstOrNull { it.wire == state.name }?.let { name ->
                    AgentState(name, Reason.entries.firstOrNull { it.wire == state.reason }, state.until?.let { Instant.ofEpochMilli(it.toLong()) })
                }
            }
            if (waitsForYou) return AgentState(Name.NeedsYou)
            // A run that waits for its limit still counts as running.
            if (said?.name == Name.Sleeps && said.reason == Reason.Limit && said.until?.isAfter(now) == true) return said
            if (isRunning) return AgentState(Name.Works)
            if (said != null && said.name != Name.Done && said.name != Name.Unknown) return said
            return when (pushed) {
                PushedSign.Live, PushedSign.Merged -> AgentState(Name.Merged)
                PushedSign.Conflict, PushedSign.Draft, PushedSign.ChecksFailed, PushedSign.NeedsWork,
                PushedSign.ChecksRunning, PushedSign.Reviewed, PushedSign.Open -> AgentState(Name.PullRequestOpen)
                PushedSign.Closed, PushedSign.Pushed, null -> said ?: AgentState(Name.Unknown).takeIf { speaks }
            }
        }
    }
}

/** The symbol and its one or two words, then [after] (a chat's model). */
@Composable
fun AgentStateLabel(state: AgentState, modifier: Modifier = Modifier, color: Color? = null, still: Boolean = false, presses: Int = 0, words: String = state.words()) {
    val ink = color ?: if (state.name == AgentState.Name.NeedsYou) OpenCodeTheme.colors.text else OpenCodeTheme.colors.secondaryText
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        state.symbol?.let { StateSymbol(it, size = (16 * LocalDensity.current.fontScale).dp, color = ink, still = still, presses = presses) }
        Text(words, style = OpenCodeTextStyles.footnote, color = ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
