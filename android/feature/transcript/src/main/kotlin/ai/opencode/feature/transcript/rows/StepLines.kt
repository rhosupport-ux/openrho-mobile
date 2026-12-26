package ai.opencode.feature.transcript.rows

import ai.opencode.core.strings.localized
import ai.opencode.core.strings.localizedPlural
import ai.opencode.feature.media.DiffPreviewLines
import ai.opencode.feature.transcript.R
import ai.opencode.server.model.OpenCodeToolCall
import ai.opencode.server.model.OpenCodeTranscriptItem
import androidx.compose.runtime.Immutable

/**
 * The calm stream: one line for each step (a sign, a plain verb, the file or thing), and the same
 * kind in a row folds into one. Nothing green or red until the reader taps.
 */
@Immutable
data class StepLine(
    /** The first member's transcript item ID, so the line keeps its place as others fold into it. */
    val id: String,
    val memberIDs: List<String>,
    val step: Step,
    val calls: List<OpenCodeToolCall>,
) {
    /** [sign] is a name in `shared/step-signs`. */
    enum class Step(val sign: String, val done: Int, val doing: Int, val many: Int) {
        Read("read", R.string.transcript_step_read, R.string.transcript_step_reading, R.plurals.transcript_step_files),
        Edit("edit", R.string.transcript_step_edit, R.string.transcript_step_editing, R.plurals.transcript_step_files),
        Write("write", R.string.transcript_step_write, R.string.transcript_step_writing, R.plurals.transcript_step_files),
        Search("grep", R.string.transcript_step_search, R.string.transcript_step_searching, R.plurals.transcript_step_searches),
        Find("find", R.string.transcript_step_find, R.string.transcript_step_finding, R.plurals.transcript_step_searches),
        Web("web", R.string.transcript_step_web, R.string.transcript_step_looking_up, R.plurals.transcript_step_pages),
        Run("run", R.string.transcript_step_run, R.string.transcript_step_running, R.plurals.transcript_step_commands),
        Plan("todo", R.string.transcript_step_plan, R.string.transcript_step_planning, R.plurals.transcript_step_times),
        Use("plug", R.string.transcript_step_use, R.string.transcript_step_using, R.plurals.transcript_step_times),
    }

    val isRunning: Boolean get() = calls.any { it.status == OpenCodeToolCall.Status.Running || it.status == OpenCodeToolCall.Status.Streaming }
    val isFailed: Boolean get() = calls.any { it.status == OpenCodeToolCall.Status.Error && it.decline == null }
    val isDenied: Boolean get() = calls.any { it.decline != null }

    val verb: String get() = localized(if (isRunning) step.doing else step.done)

    /** The file or thing; several different ones are counted. */
    val thing: String
        get() {
            if (step == Step.Use) {
                val name = calls.first().displayName
                return if (calls.size == 1) name else "$name ×${calls.size}"
            }
            val names = calls.mapNotNull { it.subtitle }.distinct()
            return when {
                calls.size == 1 -> names.firstOrNull().orEmpty()
                names.size == 1 -> "${names.first()} ×${calls.size}"
                else -> {
                    val count = names.size.takeIf { it > 0 } ?: calls.size
                    localizedPlural(step.many, count, count)
                }
            }
        }

    /** Lines added and removed, for the quiet numbers. */
    val changed: Pair<Int, Int> by lazy {
        calls.fold(0 to 0) { total, call -> changedLines(call).let { total.first + it.first to total.second + it.second } }
    }

    /** What TalkBack says: “Edit index.html, done”. */
    val spoken: String
        get() {
            val state = when {
                isRunning -> R.string.transcript_step_spoken_running
                isFailed -> R.string.transcript_step_spoken_failed
                isDenied -> R.string.transcript_step_spoken_denied
                else -> R.string.transcript_step_spoken_done
            }
            return localized(state, listOf(verb, thing).filter { it.isNotEmpty() }.joinToString(" "))
        }

    private val settledWell: Boolean get() = !isRunning && !isFailed && !isDenied

    private fun foldsWith(next: StepLine): Boolean =
        step == next.step && settledWell && next.settledWell && (step != Step.Use || calls.first().name == next.calls.first().name)

    companion object {
        fun changedLines(call: OpenCodeToolCall): Pair<Int, Int> {
            if (!call.isEdit) return 0 to 0
            val patches = call.fileChanges.mapNotNull { it.patch }
            val input = call.input.obj
            val old = input?.get("oldString")?.string
            val new = input?.get("newString")?.string
            val lines = when {
                patches.isNotEmpty() -> patches.flatMap { DiffPreviewLines.lines(it, limit = Int.MAX_VALUE) }
                old != null && new != null -> DiffPreviewLines.replacement(old, new)
                else -> {
                    val written = input?.get("content")?.string?.takeIf { call.name == "write" && it.isNotEmpty() }
                    return (written?.trimEnd('\n')?.split("\n")?.size ?: 0) to 0
                }
            }
            return lines.count { it.kind == DiffPreviewLines.Kind.Added } to lines.count { it.kind == DiffPreviewLines.Kind.Removed }
        }

        private fun step(name: String): Step {
            val plain = name.lowercase().replace("_", "").replace("-", "")
            return when {
                plain.endsWith("websearch") || plain.endsWith("imagesearch") || plain.endsWith("webfetch") || plain.endsWith("webscrape") -> Step.Web
                plain == "read" || plain == "list" -> Step.Read
                plain == "grep" || plain == "codesearch" -> Step.Search
                plain == "glob" -> Step.Find
                plain == "write" -> Step.Write
                plain in setOf("edit", "patch", "applypatch", "multiedit") -> Step.Edit
                plain == "shell" || plain == "bash" || plain == "execute" -> Step.Run
                plain == "todowrite" || plain == "todoread" -> Step.Plan
                else -> Step.Use
            }
        }

        /** The calls of [row], when it is a step. Subagents and questions keep their own views. */
        private fun calls(row: InlineToolRow): List<OpenCodeToolCall>? = when (val kind = row.kind) {
            is InlineToolRow.Kind.Reads -> kind.calls
            is InlineToolRow.Kind.Tool -> listOf(kind.call).takeIf { kind.call.name != "subagent" && kind.call.name != "task" && kind.call.questions == null }
            is InlineToolRow.Kind.Notice, is InlineToolRow.Kind.Thought -> null
        }

        fun of(tools: List<OpenCodeTranscriptItem>): List<CalmItem> {
            val items = mutableListOf<CalmItem>()
            for (row in InlineToolRow.rows(tools)) {
                val calls = calls(row)
                if (calls == null) {
                    items += CalmItem.Row(row)
                    continue
                }
                val line = StepLine(row.id, row.memberIDs, step(calls.first().name), calls)
                val last = (items.lastOrNull() as? CalmItem.Step)?.line
                if (last != null && last.foldsWith(line)) {
                    items[items.lastIndex] = CalmItem.Step(last.copy(memberIDs = last.memberIDs + line.memberIDs, calls = last.calls + line.calls))
                } else {
                    items += CalmItem.Step(line)
                }
            }
            return items
        }
    }
}

/** A run of tool work, in order: steps, and the rows that keep their own look. */
sealed interface CalmItem {
    data class Step(val line: StepLine) : CalmItem
    data class Row(val row: InlineToolRow) : CalmItem
}
