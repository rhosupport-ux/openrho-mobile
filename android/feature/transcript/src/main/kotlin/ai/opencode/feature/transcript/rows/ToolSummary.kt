package ai.opencode.feature.transcript.rows

import ai.opencode.core.strings.localized
import ai.opencode.core.strings.localizedPlural
import ai.opencode.feature.transcript.R
import ai.opencode.server.model.OpenCodeToolCall

/**
 * What a group of tool calls did, in a person's words: “Searched the web, read 6 pages”. In the
 * order it happened; past two kinds, “and more”.
 */
internal object ToolSummary {
    private sealed interface Deed {
        data object SearchedWeb : Deed
        data object SearchedFiles : Deed
        data object ReadPages : Deed
        data object ReadFiles : Deed
        data object ChangedFiles : Deed
        data object RanCommands : Deed
        data object RanScripts : Deed
        data object AskedAgents : Deed
        data class Used(val name: String) : Deed
    }

    fun of(calls: List<OpenCodeToolCall>): String {
        val count = LinkedHashMap<Deed, Int>()
        val names = HashMap<Deed, LinkedHashSet<String>>()
        for (call in calls) {
            val deed = deed(call.name)
            count[deed] = (count[deed] ?: 0) + 1
            about(call, deed)?.let { names.getOrPut(deed) { LinkedHashSet() } += it }
        }
        val parts = count.map { (deed, calls) -> words(deed, calls, names[deed]?.toList().orEmpty()) }
        val first = parts.firstOrNull() ?: return ""
        val second = parts.getOrNull(1)?.replaceFirstChar { it.lowercase() } ?: return first
        return localized(if (parts.size > 2) R.string.transcript_tools_two_and_more else R.string.transcript_tools_two, first, second)
    }

    private fun deed(name: String): Deed {
        val plain = name.lowercase().replace("_", "").replace("-", "")
        return when {
            plain.endsWith("websearch") || plain.endsWith("imagesearch") -> Deed.SearchedWeb
            plain.endsWith("webfetch") || plain.endsWith("webscrape") -> Deed.ReadPages
            plain == "read" || plain == "list" -> Deed.ReadFiles
            plain == "grep" || plain == "glob" || plain == "codesearch" -> Deed.SearchedFiles
            plain in setOf("write", "edit", "patch", "applypatch", "multiedit") -> Deed.ChangedFiles
            plain == "shell" || plain == "bash" -> Deed.RanCommands
            plain == "execute" -> Deed.RanScripts
            plain == "subagent" || plain == "task" -> Deed.AskedAgents
            else -> Deed.Used(OpenCodeToolCall.displayName(name))
        }
    }

    /** The file or the site a call was about, so the same one counts once. */
    private fun about(call: OpenCodeToolCall, deed: Deed): String? {
        if (deed != Deed.ReadFiles && deed != Deed.ChangedFiles && deed != Deed.ReadPages) return null
        val input = call.input.obj ?: return null
        return listOf("path", "filePath", "file_path", "url").firstNotNullOfOrNull { input[it]?.string?.ifEmpty { null } }
    }

    private fun words(deed: Deed, calls: Int, names: List<String>): String {
        // Calls that name nothing still count.
        val count = if (names.isEmpty()) calls else names.size
        val only = names.singleOrNull()
        val file = only?.replace('\\', '/')?.trimEnd('/')?.substringAfterLast('/')
        return when (deed) {
            Deed.SearchedWeb -> localized(R.string.transcript_tools_searched_web)
            Deed.SearchedFiles -> localized(R.string.transcript_tools_searched_files)
            Deed.ReadPages -> site(only)?.let { localized(R.string.transcript_tools_read_one, it) } ?: localizedPlural(R.plurals.transcript_tools_read_pages, count, count)
            Deed.ReadFiles -> file?.let { localized(R.string.transcript_tools_read_one, it) } ?: localizedPlural(R.plurals.transcript_tools_read_files, count, count)
            Deed.ChangedFiles -> file?.let { localized(R.string.transcript_tools_changed_one, it) } ?: localizedPlural(R.plurals.transcript_tools_changed_files, count, count)
            Deed.RanCommands -> localizedPlural(R.plurals.transcript_tools_ran_commands, calls, calls)
            Deed.RanScripts -> localizedPlural(R.plurals.transcript_tools_ran_scripts, calls, calls)
            Deed.AskedAgents -> localizedPlural(R.plurals.transcript_tools_asked_agents, calls, calls)
            is Deed.Used -> localizedPlural(R.plurals.transcript_tools_used, calls, deed.name, calls)
        }
    }

    private fun site(address: String?): String? =
        address?.let { runCatching { java.net.URI(it).host }.getOrNull() }?.removePrefix("www.")?.ifEmpty { null }
}
