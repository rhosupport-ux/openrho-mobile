package ai.opencode.phone

import java.security.MessageDigest
import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable

/**
 * One file of a model that is more than one file: where it lies inside the model's folder, how many bytes it
 * has, and what it must hash to. [repo] and [commit] are set only for a file that lies in another repo than the
 * card's, as a voice sample does.
 */
@OptIn(ExperimentalSerializationApi::class)
@Serializable
data class PhoneModelFile(
    val path: String,
    val bytes: Long,
    val sha256: String,
    @EncodeDefault(EncodeDefault.Mode.NEVER)
    val repo: String? = null,
    @EncodeDefault(EncodeDefault.Mode.NEVER)
    val commit: String? = null,
    /** The file's name in its repo, only when the engine wants it under another one, as [path] says. */
    @EncodeDefault(EncodeDefault.Mode.NEVER)
    val from: String? = null,
)

/**
 * One model: where it comes from and what it must hash to. A model of one file has [files] null, as every card
 * written before this was added does. A model of several files lists them in [files], and then [bytes] is their
 * sum and [sha256] is the hash of the list itself, made by [PhoneModelCard.sha256].
 */
@OptIn(ExperimentalSerializationApi::class)
@Serializable
data class PhoneModelCard(
    val name: String,
    val maker: String,
    val country: String,
    val licence: String,
    val repo: String,
    val commit: String,
    val file: String,
    val bytes: Long,
    val sha256: String,
    /** Asked 20 real tool questions and passed. Only such a model is ever offered connectors. */
    val usesTools: Boolean,
    /** The files of a model that is more than one file. Null for a model of one file. */
    @EncodeDefault(EncodeDefault.Mode.NEVER)
    val files: List<PhoneModelFile>? = null,
) {
    val id: String get() = sha256

    /**
     * Why this card cannot be fetched as it stands, or null when it can. A card of several files must add up:
     * every path must be a name the library can use, the sizes must make [bytes], and the list must hash to
     * [sha256]. The fetch asks this before it asks the network for anything.
     */
    fun refusal(): PhoneModelFailure? {
        val list = files ?: return null
        val mismatch = PhoneModelFailure.Other("The model's card does not match its files.")
        if (list.isEmpty()) return mismatch
        val badPath = PhoneModelFailure.Other("A file of the model has a name the library cannot use.")
        var sum = 0L
        val seen = mutableSetOf<String>()
        for (file in list) {
            if (pathProblem(file.path) != null) return badPath
            if (file.bytes < 0) return mismatch
            val next = sum + file.bytes
            if (next < sum) return mismatch
            sum = next
            if (!seen.add(file.path.lowercase())) return badPath
        }
        if (sum != bytes) return mismatch
        if (PhoneModelCard.sha256(list) != sha256.lowercase()) return mismatch
        return null
    }

    companion object {
        /**
         * The hash of a list of files: one line for each, sorted by path, joined with a line break, as UTF-8. A
         * line is `path sha256 bytes`, then `repo` and `commit` when the file gives them, then `from` when it is
         * there. The sha256 in a line is lower case, so the same list always gives the same value. This is the
         * ONE place the list is turned into a hash.
         */
        fun sha256(files: List<PhoneModelFile>): String {
            val sorted = files.sortedWith(Comparator { one, other -> compareCodePoints(one.path, other.path) })
            val text = sorted.joinToString("\n") { file ->
                buildString {
                    append(file.path)
                    append(' ')
                    append(file.sha256.lowercase())
                    append(' ')
                    append(file.bytes)
                    file.repo?.let {
                        append(' ')
                        append(it)
                    }
                    file.commit?.let {
                        append(' ')
                        append(it)
                    }
                    file.from?.let {
                        append(' ')
                        append(it)
                    }
                }
            }
            return MessageDigest.getInstance("SHA-256")
                .digest(text.toByteArray(Charsets.UTF_8))
                .joinToString("") { (it.toInt() and 0xff).toString(16).padStart(2, '0') }
        }

        /**
         * Why a file's path cannot be used, or null. A path is a stranger's text: it must stay inside the model's
         * folder and must not take a name the library uses itself.
         */
        private fun pathProblem(path: String): PhoneModelFailure? {
            val problem = PhoneModelFailure.Other("A file of the model has a name the library cannot use.")
            if (path.isEmpty() || path.startsWith("/") || path.contains("\\")) return problem
            for (part in path.split("/")) {
                if (part.isEmpty() || part == ".." || part.startsWith(".")) return problem
            }
            val lower = path.lowercase()
            if (lower == "about.json" || lower == "loading.json") return problem
            return null
        }

        /** Kotlin's String order is by UTF-16 unit; the list is ordered by code point. */
        private fun compareCodePoints(one: String, other: String): Int {
            var i = 0
            var j = 0
            while (i < one.length && j < other.length) {
                val a = one.codePointAt(i)
                val b = other.codePointAt(j)
                if (a != b) return a.compareTo(b)
                i += Character.charCount(a)
                j += Character.charCount(b)
            }
            return (one.length - i).compareTo(other.length - j)
        }
    }
}

enum class PhoneModelVerdict { Well, Slowly, No }

sealed interface PhoneModelState {
    data object None : PhoneModelState
    data class Loading(val done: Long, val of: Long) : PhoneModelState
    data class Paused(val done: Long, val of: Long) : PhoneModelState
    data object Checking : PhoneModelState
    data object Ready : PhoneModelState
    data class Failed(val failure: PhoneModelFailure) : PhoneModelState
}

sealed class PhoneModelFailure(message: String) : Exception(message) {
    data class NoSpace(val needed: Long, val free: Long) : PhoneModelFailure("There is not enough free space on this phone.")
    data object NeedsWiFi : PhoneModelFailure("This download needs Wi-Fi.")
    data object Offline : PhoneModelFailure("This phone is not on the internet.")
    /** Hugging Face wants an account that accepted the terms. */
    data class Gated(val repo: String) : PhoneModelFailure("The maker wants you to accept their terms on the website first.")
    /** 404 or the commit no longer has the file. */
    data object Gone : PhoneModelFailure("That model file is no longer there.")
    /** The hash does not match: the pieces are thrown away. */
    data object WrongFile : PhoneModelFailure("The file did not match. It was thrown away.")
    data class Other(val text: String) : PhoneModelFailure(text)

    /** Words for a person. No codes. */
    val words: String
        get() = when (this) {
            is NoSpace -> "There is not enough free space on this phone."
            NeedsWiFi -> "This download needs Wi-Fi."
            Offline -> "This phone is not on the internet."
            is Gated -> "The maker wants you to accept their terms on the website first."
            Gone -> "That model file is no longer there."
            WrongFile -> "The file did not match. It was thrown away."
            is Other -> text
        }
}

data class PhoneModelHit(
    val repo: String,
    val downloads: Int,
    val isGated: Boolean,
) {
    val id: String get() = repo
}