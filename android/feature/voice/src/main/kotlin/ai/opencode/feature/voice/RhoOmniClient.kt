// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
// Transport reuse: the same VoiceWebSocket the Realtime transport uses.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.DependencyKey
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow

/** One omni engine socket: events in, commands out. */
class RhoOmniConnection(
    override val events: Flow<RhoOmniServerEvent>,
    override val send: suspend (RhoOmniCommand) -> Unit,
    override val close: suspend () -> Unit,
    override val startAudio: (suspend (Boolean) -> VoiceAudioSession)? = null,
) : VoiceSocketConnection<RhoOmniServerEvent, RhoOmniCommand>

/**
 * Connects to the omni engine's WebSocket at the target the paired server
 * negotiated (`POST /v1/voice/session`). The `session.start` handshake is
 * part of connecting.
 */
class RhoOmniClient(
    val connect: suspend (target: RhoOmniTarget, config: RhoOmniSessionConfig) -> RhoOmniConnection,
) {
    companion object Key : DependencyKey<RhoOmniClient> {
        override val liveValue: RhoOmniClient = RhoOmniClient { target, config ->
            val socket = VoiceWebSocket(target.url, target.token)
            socket.sendVoiceHandshake("rhobear_omni.session_start") {
                socket.sendUTF8(RhoOmniCommand.SessionStart(config).encoded())
            }
            RhoOmniConnection(
                events = socket.voiceEventStream { listOf(RhoOmniServerEvent.decode(it)) },
                send = { command -> socket.sendUTF8(command.encoded(), audio = command is RhoOmniCommand.AppendAudio) },
                close = {
                    socket.beginGracefulClose()
                    try { socket.sendUTF8(RhoOmniCommand.CloseSession.encoded()) } catch (_: Exception) { }
                    socket.close()
                },
            )
        }

        override val testValue: RhoOmniClient = RhoOmniClient { _, _ -> RhoOmniConnection(emptyFlow(), {}, {}) }
    }
}
