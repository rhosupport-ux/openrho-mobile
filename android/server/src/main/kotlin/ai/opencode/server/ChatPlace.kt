package ai.opencode.server

import ai.opencode.core.strings.localized
import ai.opencode.server.model.OpenCodeProject

/**
 * Where a chat runs, in words: its folder, and the computer while more than one is saved. One reading for
 * the message box, the chat's header and the chat list. Two folders of one name are told apart by [directory],
 * shown beside it.
 */
data class ChatPlace(
    /** The real path; null while a new chat has no folder yet. */
    val directory: String?,
    /** The project's name, when this is the project's own folder. */
    val project: String? = null,
    /** Null with a single computer. */
    val computer: String? = null,
    /** The computer says the folder isn't there. */
    val isGone: Boolean = false,
) {
    /** The folder alone: a home folder says so instead of the person's login name. */
    val folder: String?
        get() {
            val directory = directory ?: return null
            if (OpenCodeProject("", "", directory).isHomeFolder && ServerPath.parent(directory) != null) return localized(R.string.server_place_home)
            return project?.ifBlank { null } ?: ServerPath.name(directory)
        }

    val title: String
        get() = when {
            directory == null -> localized(R.string.server_place_none)
            isGone -> localized(R.string.server_place_gone)
            computer == null -> folder.orEmpty()
            else -> localized(R.string.server_place_on, folder.orEmpty(), computer)
        }

    companion object {
        /** [project] only names its own folder: a chat in a copy of it elsewhere (a worktree) says that folder. */
        fun of(directory: String?, project: OpenCodeProject?, server: OpenCodeServer, computers: List<OpenCodeServer>, isGone: Boolean = false) = ChatPlace(
            directory = directory?.ifEmpty { null },
            project = project?.takeIf { it.directory == directory }?.name,
            computer = if (computers.size > 1) server.friendlyName(among = computers) else null,
            isGone = isGone,
        )
    }
}
