package ai.opencode.server

import java.io.File

/**
 * A folder path on the connected server's disk (iOS `ServerPath`). A Windows server answers with drive
 * (`C:\Users\kit`) or UNC (`\\host\share`) paths, which this phone's file APIs read as one relative name.
 * Those keep their own root and backslashes here.
 */
object ServerPath {
    private val drive = Regex("^[A-Za-z]:([\\\\/]|$)")

    fun isWindows(path: String): Boolean = drive.containsMatchIn(path) || path.startsWith("\\\\")

    /** A whole path, not a name inside some folder. */
    fun isAbsolute(path: String): Boolean = path.startsWith("/") || isWindows(path)

    /** [relative] resolved against the folder [base], standardized. */
    fun resolve(relative: String, base: String): String {
        if (!isWindows(base) && !isWindows(relative)) {
            val file = if (relative.startsWith("/")) File(relative) else File(base, relative)
            return file.toPath().normalize().toString().ifEmpty { "/" }
        }
        if (isWindows(relative)) return windows(relative).path
        val parsed = windows(base)
        // `\Temp` is the root of the base's drive.
        if (relative.startsWith("\\") || relative.startsWith("/")) return windows(parsed.root + relative).path
        return windows(parsed.path + "\\" + relative).path
    }

    /** The folder holding [path]; null at a root. */
    fun parent(path: String): String? {
        if (isWindows(path)) {
            val parsed = windows(path)
            return if (parsed.parts.isEmpty()) null else parsed.copy(parts = parsed.parts.dropLast(1)).path
        }
        val trimmed = path.trimEnd('/')
        val slash = trimmed.lastIndexOf('/')
        return if (slash < 0) null else trimmed.substring(0, slash).trimEnd('/').ifEmpty { "/" }
    }

    /** The last part, or the whole path at a root. */
    fun name(path: String): String =
        (if (isWindows(path)) windows(path).parts.lastOrNull() else path.trimEnd('/').substringAfterLast('/')).orEmpty().ifEmpty { path }

    /** [root] is `C:\`, or `\\host\share`. */
    private data class Windows(val root: String, val parts: List<String>) {
        val path: String get() = if (parts.isEmpty()) root else (if (root.endsWith("\\")) root else root + "\\") + parts.joinToString("\\")
    }

    private fun windows(path: String): Windows {
        val all = path.split('\\', '/').filter { it.isNotEmpty() }
        val unc = path.startsWith("\\\\")
        val taken = if (unc) minOf(2, all.size) else 1
        val root = if (unc) "\\\\" + all.take(taken).joinToString("\\") else all.first() + "\\"
        val parts = mutableListOf<String>()
        for (part in all.drop(taken)) {
            when (part) {
                "." -> Unit
                ".." -> parts.removeLastOrNull()
                else -> parts += part
            }
        }
        return Windows(root, parts)
    }
}
