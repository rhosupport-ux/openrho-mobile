package ai.opencode.feature.settings.start

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.InputStream

/** The first start's samples and the catalog's cards: `shared/first-start/start.json`, the same file on both phones. */
@Serializable
data class StartCatalog(
    val jobs: List<Job>,
    val icons: Map<String, String>,
    val cards: List<Card>,
    val samples: Map<String, List<Sample>>,
    val sizes: List<Size>,
) {
    @Serializable
    data class Job(val id: String, val name: String, val icon: String)

    @Serializable
    data class Card(
        val id: String,
        val kind: Kind,
        val name: String,
        val line: String,
        val note: String,
        val front: Boolean = false,
        val photo: String? = null,
        val icon: String? = null,
        val letter: String? = null,
        val badge: String? = null,
        /** One of our own tools' pages. */
        val page: String? = null,
    )

    @Serializable
    enum class Kind { ours, models, works, skills }

    @Serializable
    data class Sample(
        val id: String,
        val who: String,
        val name: String,
        val title: String,
        val ask: String,
        val short: String? = null,
        val text: String? = null,
        val voice: String? = null,
        val kind: String? = null,
        val seconds: Double = 0.0,
        val loud: List<Int> = emptyList(),
        val files: List<String> = emptyList(),
        val cover: Int = 0,
        val results: List<Found> = emptyList(),
    )

    @Serializable
    data class Found(val says: String, val site: String, val url: String)

    @Serializable
    data class Size(val memory: Int, val cores: Int, val disk: Int, val cities: Int)

    fun samples(tool: String): List<Sample> = samples[tool].orEmpty()

    /** The example that fits what the person does; the first one otherwise. */
    fun fitting(tool: String, job: String?): Int =
        samples(tool).indexOfFirst { it.who == who(tool, job) }.coerceAtLeast(0)

    /** Every card, one kind, or a search over names and lines. */
    fun cards(kind: Kind?, query: String): List<Card> {
        val words = query.trim().lowercase()
        return when {
            words.isNotEmpty() -> cards.filter { words in "${it.name} ${it.line}".lowercase() }
            kind != null -> cards.filter { it.kind == kind }
            else -> cards.filter { it.front }
        }
    }

    companion object {
        private val json = Json { ignoreUnknownKeys = true }

        fun read(stream: InputStream): StartCatalog = json.decodeFromString(serializer(), stream.use { it.readBytes().decodeToString() })

        private fun who(tool: String, job: String?): String? = when (job) {
            "student", "teacher" -> "student"
            "developer", "maker" -> "maker"
            "business" -> "bakery"
            "creator" -> if (tool == "imagine") "storyteller" else "bakery"
            "games" -> if (tool == "imagine") "storyteller" else "maker"
            "designer" -> "painter"
            else -> null
        }
    }
}
