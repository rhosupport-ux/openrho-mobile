package ai.opencode.phone

import kotlinx.serialization.Serializable

/** One model file, exactly: where it comes from and what it must hash to. */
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
) {
    val id: String get() = sha256

    companion object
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
