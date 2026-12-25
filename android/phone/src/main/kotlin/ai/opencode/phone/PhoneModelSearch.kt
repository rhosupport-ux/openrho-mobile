package ai.opencode.phone

import kotlin.coroutines.cancellation.CancellationException
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import okhttp3.HttpUrl

/** One model file found on the website, at one fixed commit. */
data class PhoneGGUFFile(
    val file: String,
    val bytes: Long,
    val sha256: String,
) {
    val id: String get() = sha256
}

/** Search, then the files of one repo at one commit, so a found model can become a card. */
class PhoneModelSearch(private val session: PhoneLibrarySession) {
    companion object {
        /** Files bigger than this are left out. 8 GB. */
        const val maxFileBytes: Long = 8L * 1024 * 1024 * 1024
    }

    private val json = Json { ignoreUnknownKeys = true }

    suspend fun search(words: String): List<PhoneModelHit> {
        val url = HttpUrl.Builder()
            .scheme("https")
            .host("huggingface.co")
            .addPathSegment("api")
            .addPathSegment("models")
            .addQueryParameter("search", words)
            .addQueryParameter("filter", "gguf")
            .addQueryParameter("sort", "downloads")
            .addQueryParameter("direction", "-1")
            .addQueryParameter("limit", "20")
            .addQueryParameter("expand[]", "gated")
            .addQueryParameter("expand[]", "downloads")
            .build()
        val result = get(url)
        val rows = json.decodeFromString<List<SearchRow>>(result.body.decodeToString())
        return rows.mapNotNull { row ->
            if (PhoneModelBan.hides(row.id)) return@mapNotNull null
            PhoneModelHit(repo = row.id, downloads = row.downloads ?: 0, isGated = row.gatedFlag)
        }
    }

    /** The commit the website is showing right now. Pass it to [files] so the card does not follow a moving name. */
    suspend fun headCommit(repo: String): String {
        if (PhoneModelBan.hides(repo)) throw PhoneModelFailure.Other("That maker is not offered.")
        val url = HttpUrl.Builder()
            .scheme("https")
            .host("huggingface.co")
            .addPathSegment("api")
            .addPathSegment("models")
            .addRepo(repo)
            .build()
        val result = get(url)
        val info = json.decodeFromString<ModelInfo>(result.body.decodeToString())
        val sha = info.sha
        if (sha.isNullOrEmpty() || sha == "main") {
            throw PhoneModelFailure.Other("The website did not name a fixed version.")
        }
        return sha
    }

    /** GGUF files at one commit, with size and the check value. Split files, files over 8 GB, and picture helpers are left out. */
    suspend fun files(repo: String, commit: String): List<PhoneGGUFFile> {
        if (PhoneModelBan.hides(repo)) return emptyList()
        val url = HttpUrl.Builder()
            .scheme("https")
            .host("huggingface.co")
            .addPathSegment("api")
            .addPathSegment("models")
            .addRepo(repo)
            .addPathSegment("tree")
            .addPathSegment(commit)
            .build()
        val result = get(url)
        val items = json.decodeFromString<List<TreeItem>>(result.body.decodeToString())
        return items.mapNotNull(PhoneModelBan::keep)
    }

    /** A found file becomes a card. It has not been asked the tool questions, so connectors stay off. */
    fun card(
        repo: String,
        commit: String,
        file: PhoneGGUFFile,
        name: String,
        maker: String,
        country: String,
        licence: String,
    ): PhoneModelCard = PhoneModelCard(
        name = name,
        maker = maker,
        country = country,
        licence = licence,
        repo = repo,
        commit = commit,
        file = file.file,
        bytes = file.bytes,
        sha256 = file.sha256.lowercase(),
        usesTools = false,
    )

    private suspend fun get(url: HttpUrl): PhoneHTTPResult {
        if (session.isOffline()) throw PhoneModelFailure.Offline
        val result = try {
            session.perform(okhttp3.Request.Builder().url(url).get().build(), null, allowsCellular = true)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Throwable) {
            throw PhoneLibraryHTTP.mapped(error)
        }
        if (result.status == 401 && result.header("x-error-code") == "GatedRepo") {
            throw PhoneModelFailure.Gated(repoName(url))
        }
        if (result.status == 404) throw PhoneModelFailure.Gone
        if (result.status != 200) throw PhoneModelFailure.Other("The list could not be read.")
        return result
    }

    private fun HttpUrl.Builder.addRepo(repo: String): HttpUrl.Builder {
        for (part in repo.split("/")) addPathSegment(part)
        return this
    }

    private fun repoName(url: HttpUrl): String {
        val parts = url.pathSegments
        val models = parts.indexOf("models")
        if (models >= 0 && parts.size > models + 2) return parts[models + 1] + "/" + parts[models + 2]
        return url.encodedPath
    }
}

internal object PhoneModelBan {
    fun hides(repo: String): Boolean {
        val lower = repo.lowercase()
        val org = lower.split("/").first()
        if (org.startsWith("sber") || org == "ai-forever" || org == "gigachat" || org == "kandinsky") return true
        if (lower.contains("ai-forever") || lower.contains("gigachat") || lower.contains("kandinsky")) return true
        return false
    }

    fun keep(item: TreeItem): PhoneGGUFFile? {
        if (item.type != null && item.type != "file") return null
        val name = item.path
        if (!name.lowercase().endsWith(".gguf")) return null
        if (name.lowercase().contains("mmproj")) return null
        if (name.lowercase().contains(".part")) return null
        if (Regex("\\d+-of-\\d+").containsMatchIn(name)) return null
        val bytes = item.lfs?.size ?: item.size ?: 0L
        if (bytes > PhoneModelSearch.maxFileBytes) return null
        val oid = item.lfs?.oid?.lowercase()
        if (oid.isNullOrEmpty()) return null
        return PhoneGGUFFile(file = name, bytes = bytes, sha256 = oid)
    }
}

@Serializable
internal data class SearchRow(
    val id: String,
    val downloads: Int? = null,
    val gated: JsonElement? = null,
) {
    val gatedFlag: Boolean
        get() {
            val flag = gated ?: return false
            if (flag is JsonPrimitive) {
                if (flag.isString) return flag.content.isNotEmpty() && flag.content != "false"
                return flag.booleanOrNull ?: false
            }
            return false
        }
}

@Serializable
internal data class ModelInfo(val sha: String? = null)

@Serializable
internal data class TreeItem(
    val type: String? = null,
    val path: String,
    val size: Long? = null,
    val lfs: Lfs? = null,
) {
    @Serializable
    data class Lfs(val oid: String? = null, val size: Long? = null)
}
