// OpenRho origin: iOS `TalkWay`.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency

/**
 * What a call runs on: this phone alone (Android's hearing and voices, with the session's own model answering), or
 * a live voice model on the person's own key.
 */
enum class TalkWay {
    /** Nothing picked yet: free, unless a key or a voice provider was already set up. */
    automatic,
    free,
    ownKey;

    companion object {
        fun isFree(way: TalkWay, hasPhoneKey: Boolean, voiceServer: VoiceServerChoice): Boolean {
            if (!dependency(FreeTalkClient).isOffered()) return false
            return when (way) {
                free -> true
                ownKey -> false
                automatic -> !hasPhoneKey && voiceServer == VoiceServerChoice.Automatic
            }
        }
    }
}

/** Whether this build offers the free way. The tests of the other ways start without it. */
class FreeTalkClient(val isOffered: () -> Boolean) {
    companion object Key : DependencyKey<FreeTalkClient> {
        /**
         * On once three spoken turns and a cut-in have worked on a real phone. Until then a wave without a voice
         * behind it stays away.
         */
        const val ships = false

        override val liveValue by lazy {
            FreeTalkClient(isOffered = {
                when {
                    VoiceLabDemo.isEnabled || VoiceLabDemo.hasStandInServer || VoiceLabDemo.labAPIKey != null -> false
                    VoiceLabEnvironment.flag("OPENCODE_LAB_FREE_TALK") -> true
                    else -> ships
                }
            })
        }
        override val testValue get() = FreeTalkClient(isOffered = { false })
    }
}
