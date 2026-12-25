package ai.opencode.feature.settings.phonemodels

import ai.opencode.phone.PhoneModelCard
import ai.opencode.phone.PhoneModelHit
import ai.opencode.phone.PhoneModelState
import ai.opencode.phone.PhoneModelVerdict

// The page's own types. The library's types (the card, the verdict, the state, the failure, the hit) come from
// `:phone` and are not repeated here.

/** One card as the page shows it: the card itself, how it runs here, and one plain line on what it is good for. */
data class PhoneModelOffer(
    val card: PhoneModelCard,
    val verdict: PhoneModelVerdict,
    /** "Writes and checks code on the phone." */
    val purpose: String,
    /** The person found it on Hugging Face and its card is kept beside the models: deleting it takes the card too. */
    val isFound: Boolean = false,
) {
    val id: String get() = card.id

    /** A voice reads aloud; it answers no chat. Only a voice is a model of several files. */
    val isVoice: Boolean get() = !card.files.isNullOrEmpty()
}

/** One file of a model on Hugging Face. */
data class PhoneModelFile(
    val name: String,
    val bytes: Long,
    /** The check value the website gives, lower case hex. Empty when it gives none. */
    val sha256: String = "",
    val verdict: PhoneModelVerdict,
) {
    val id: String get() = name
}

/** What a search hit opens into. */
data class PhoneModelDetails(
    val repo: String,
    /** The fixed version the files were listed at. Never "main". */
    val commit: String,
    val isGated: Boolean,
    val files: List<PhoneModelFile>,
) {
    /** One that runs well first, then slowly, then the ones too big; smaller first within each group. */
    val filesInOrder: List<PhoneModelFile>
        get() = files.sortedWith(compareBy({ it.verdict.ordinal }, { it.bytes }, { it.name }))
}

/** How the phone reaches the internet right now. */
enum class PhoneLink { WiFi, Mobile, Offline }

/** Every model's state, by card id, and who waits for whom: one download runs at a time. */
data class PhoneModelStates(
    val states: Map<String, PhoneModelState> = emptyMap(),
    /** A model that was asked for while another one downloads, with that one's name. */
    val waitsFor: Map<String, String> = emptyMap(),
)

/** Why a search came back with nothing it could show. */
sealed interface PhoneSearchFailure {
    data object Offline : PhoneSearchFailure

    /** Hugging Face refused the key saved on this phone. */
    data object WrongKey : PhoneSearchFailure
    data class Other(val message: String) : PhoneSearchFailure
}

/** What Hugging Face says about the key saved on this phone. */
sealed interface PhoneKeyCheck {
    data object Works : PhoneKeyCheck
    data object WrongKey : PhoneKeyCheck
    data object NoKey : PhoneKeyCheck
    data object Offline : PhoneKeyCheck
    data class Other(val message: String) : PhoneKeyCheck
}

/** An answer or the reason there is none. Kotlin's `Result` holds a Throwable, which a page can't show. */
sealed interface PhoneAnswer<out T, out F> {
    data class Success<T>(val value: T) : PhoneAnswer<T, Nothing>
    data class Failure<F>(val failure: F) : PhoneAnswer<Nothing, F>
}

/** The model's page on Hugging Face: one place, so the row and the files sheet agree. */
fun phoneModelPage(repo: String): String = "https://huggingface.co/$repo"

/** "unsloth/Qwen3.5-4B-GGUF" reads as "Qwen3.5-4B". */
val PhoneModelHit.title: String get() = phoneModelName(repo)

fun phoneModelName(repo: String): String =
    repo.substringAfterLast('/').removeSuffix("-GGUF").removeSuffix("-gguf").ifEmpty { repo }
