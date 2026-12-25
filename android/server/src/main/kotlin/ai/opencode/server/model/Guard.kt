package ai.opencode.server.model

import ai.opencode.server.model.OpenCodeJSONValue.Array
import ai.opencode.server.model.OpenCodeJSONValue.Number
import ai.opencode.server.model.OpenCodeJSONValue.Str
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.Instant

@Serializable
enum class GuardMode {
    @SerialName("ask") Ask,
    @SerialName("big") Big,
    @SerialName("go") Go,
}

@Serializable
enum class GuardScope {
    @SerialName("chat") Chat,
    @SerialName("folder") Folder,
    @SerialName("server") Server,
    @SerialName("connector") Connector,
    @SerialName("everywhere") Everywhere,
    ;

    companion object {
        fun fromWire(value: String): GuardScope? = entries.firstOrNull { it.wireValue == value }
    }

    val wireValue: String
        get() = when (this) {
            Chat -> "chat"
            Folder -> "folder"
            Server -> "server"
            Connector -> "connector"
            Everywhere -> "everywhere"
        }
}

@Serializable
enum class GuardLevel {
    @SerialName("look") Look,
    @SerialName("change") Change,
}

@Serializable
data class GuardAnswer(
    val scope: GuardScope? = null,
    val level: GuardLevel? = null,
)

data class GuardFinding(
    val kind: String,
    val say: String,
    val title: String,
    val target: String? = null,
    val count: Double? = null,
    val undo: String? = null,
    val allows: String,
    val level: String? = null,
    val user: String? = null,
    val live: Boolean? = null,
)

data class GuardQuestion private constructor(
    val findings: List<GuardFinding>,
    val always: List<GuardScope>,
    val command: String?,
    val why: String?,
    val folder: String,
    val asked: Instant?,
) {
    val first: GuardFinding get() = findings.first()
    val server: GuardFinding? get() = findings.firstOrNull { it.kind == "server" }
    val isAdding: Boolean get() = first.say == "install.connector"
    /** Money is asked each time: the computer keeps no yes for it, so the card offers none that lasts. */
    val spends: Boolean get() = findings.any { it.kind == "money" }
    val askedLevel: GuardLevel get() = if (server?.level == "change") GuardLevel.Change else GuardLevel.Look

    fun scopes(level: GuardLevel): List<GuardScope> {
        val server = server
        if (server != null && findings.size == 1) {
            return if (level == GuardLevel.Look || server.live != true) listOf(GuardScope.Server) else emptyList()
        }
        return always.filter { it != GuardScope.Chat }
    }

    companion object {
        operator fun invoke(value: OpenCodeJSONValue?): GuardQuestion? {
            val fields = value?.obj ?: return null
            val rawFindings = (fields["findings"] as? Array)?.values ?: return null
            val findings = rawFindings.mapNotNull { raw ->
                val finding = raw.obj ?: return@mapNotNull null
                val kind = (finding["kind"] as? Str)?.value ?: return@mapNotNull null
                val say = (finding["say"] as? Str)?.value ?: return@mapNotNull null
                val title = (finding["title"] as? Str)?.value ?: return@mapNotNull null
                val allows = (finding["allows"] as? Str)?.value ?: return@mapNotNull null
                GuardFinding(
                    kind = kind,
                    say = say,
                    title = title,
                    target = (finding["target"] as? Str)?.value,
                    count = (finding["count"] as? Number)?.value,
                    undo = (finding["undo"] as? Str)?.value,
                    allows = allows,
                    level = (finding["level"] as? Str)?.value,
                    user = (finding["user"] as? Str)?.value,
                    live = (finding["live"] as? OpenCodeJSONValue.Bool)?.value,
                )
            }
            if (findings.isEmpty()) return null
            val always = ((fields["always"] as? Array)?.values.orEmpty())
                .mapNotNull { (it as? Str)?.value?.let(GuardScope::fromWire) }
            val asked = (fields["asked"] as? Number)?.value
                ?.takeIf { it.isFinite() && it >= Long.MIN_VALUE.toDouble() && it <= Long.MAX_VALUE.toDouble() }
                ?.let { runCatching { Instant.ofEpochMilli(it.toLong()) }.getOrNull() }
            return GuardQuestion(
                findings = findings,
                always = always,
                command = (fields["command"] as? Str)?.value?.takeIf(String::isNotEmpty),
                why = (fields["why"] as? Str)?.value?.takeIf(String::isNotEmpty),
                folder = (fields["folder"] as? Str)?.value.orEmpty(),
                asked = asked,
            )
        }
    }
}

@Serializable
data class GuardState(
    val now: Choice,
    val from: String,
    val chosen: Boolean = false,
) {
    @Serializable
    data class Choice(
        val mode: GuardMode,
        val until: Double? = null,
    )
}

@Serializable
data class GuardGrant(
    val id: String,
    val allows: String,
    val scope: String,
    val target: String? = null,
    val folder: String? = null,
    val sessionID: String? = null,
)

/**
 * One of the person's own private things this request would bring into the chat, and whose model would
 * then read it. Sent the first time in a chat, with or without anything else to allow, and a yes counts
 * as told: whatever panel asks has to say it.
 */
data class GuardPrivate(val what: String, val model: String, val provider: String)

val OpenCodePermissionRequest.privateRead: GuardPrivate?
    get() {
        val fields = metadata?.get("guard")?.obj?.get("private")?.obj ?: return null
        val what = (fields["what"] as? OpenCodeJSONValue.Str)?.value ?: return null
        fun name(key: String) = (fields[key] as? OpenCodeJSONValue.Str)?.value.orEmpty()
        return GuardPrivate(what, name("model"), name("provider"))
    }

val OpenCodePermissionRequest.question: GuardQuestion?
    get() = GuardQuestion(metadata?.get("guard"))
