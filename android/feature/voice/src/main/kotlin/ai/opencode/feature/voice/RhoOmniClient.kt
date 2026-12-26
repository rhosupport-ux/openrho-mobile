// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.DependencyKey
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow

/** One omni call's room: what happens in it, what the call asks of it. The room owns the microphone and the speaker. */
class RhoOmniConnection(
    override val events: Flow<RhoOmniServerEvent>,
    override val send: suspend (RhoOmniCommand) -> Unit,
    override val close: suspend () -> Unit,
    override val startAudio: (suspend (Boolean) -> VoiceAudioSession)? = null,
) : VoiceSocketConnection<RhoOmniServerEvent, RhoOmniCommand>

/** Joins the room `POST /v1/voice/session` named. */
class RhoOmniClient(val connect: suspend (session: RhoVoiceSession) -> RhoOmniConnection) {
    companion object Key : DependencyKey<RhoOmniClient> {
        override val liveValue: RhoOmniClient = RhoOmniClient { RhoOmniRoom.join(it) }
        override val testValue: RhoOmniClient = RhoOmniClient { RhoOmniConnection(emptyFlow(), {}, {}) }
    }
}
