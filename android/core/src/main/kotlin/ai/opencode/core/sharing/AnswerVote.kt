package ai.opencode.core.sharing

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** The thumb a person gave an answer. The names are the cloud's own (`/v1/models/feedback`). */
@Serializable
enum class AnswerVote(val id: String) {
    @SerialName("up") Up("up"),
    @SerialName("down") Down("down"),
}
