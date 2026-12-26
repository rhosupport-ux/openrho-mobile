// OpenRho origin: new file for OpenRho's rhobear-omni voice engine.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.log.AppLog
import io.livekit.android.AudioOptions
import io.livekit.android.AudioType
import io.livekit.android.LiveKit
import io.livekit.android.LiveKitOverrides
import io.livekit.android.audio.NoAudioHandler
import io.livekit.android.events.DisconnectReason
import io.livekit.android.events.RoomEvent
import io.livekit.android.room.Room
import io.livekit.android.room.datastream.incoming.TextStreamReceiver
import io.livekit.android.room.participant.ConnectionQuality
import io.livekit.android.room.participant.Participant
import io.livekit.android.room.track.LocalAudioTrack
import io.livekit.android.room.track.RemoteAudioTrack
import io.livekit.android.room.track.Track
import io.livekit.android.rpc.RpcError
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonObject
import livekit.org.webrtc.AudioTrackSink
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentHashMap
import kotlin.time.Duration.Companion.seconds

/**
 * One call with Rho through LiveKit's own SDK (Apache 2.0): it does the microphone, the speaker,
 * echo and bad networks. Rho is the room's one agent; his words come as text streams and he asks
 * for the person's chats by RPC. Nobody else in the room is answered.
 */
internal class RhoOmniRoom private constructor(private val room: Room, private val audioContext: VoiceRTCAudioContext) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val events = Channel<RhoOmniServerEvent>(Channel.UNLIMITED)
    private val answers = ConcurrentHashMap<String, CompletableDeferred<String>>()
    private val hardware = RhoOmniHardware()
    @Volatile private var closed = false

    private val rho: Participant? get() = room.remoteParticipants.values.firstOrNull { it.kind == Participant.Kind.AGENT }

    private suspend fun open(session: RhoVoiceSession) {
        // All of it before connecting: Rho speaks and may ask at once.
        for (method in RhoOmniChats.methods) {
            room.registerRpcMethod("rhobear.$method") { call ->
                if (call.callerIdentity != rho?.identity) throw RpcError(NOT_RHO, "Only Rho may ask.")
                val arguments = runCatching { VoiceWireJson.parseToJsonElement(call.payload) as? JsonObject }.getOrNull() ?: JsonObject(emptyMap())
                val answer = CompletableDeferred<String>()
                answers[call.requestId] = answer
                events.trySend(RhoOmniServerEvent.FunctionCall(call.requestId, method, arguments))
                try {
                    val output = withTimeoutOrNull(RhoOmniChats.ANSWER_SECONDS.seconds) { answer.await() } ?: RhoOmniChats.failure("The computer has not answered yet. It may still get done.")
                    android.util.Log.i("FilmOmni", "rpc $method ${if (RhoOmniChats.problem(output) == null) "ok" else "failed"}")
                    RhoOmniChats.problem(output)?.let { throw RpcError(FAILED, it) }
                    output
                } finally {
                    answers.remove(call.requestId)
                }
            }
        }
        room.registerTextStreamHandler("lk.transcription") { reader, from -> scope.launch { hear(reader, from) } }
        scope.launch(start = CoroutineStart.UNDISPATCHED) { room.events.events.collect(::on) }
        room.connect(session.url, session.token)
        events.trySend(RhoOmniServerEvent.SessionStarted)
    }

    /** One stream is one stretch of words: the person's come whole each time, Rho's grow. */
    private suspend fun hear(reader: TextStreamReceiver, from: Participant.Identity) {
        val id = reader.info.attributes["lk.segment_id"] ?: reader.info.id
        if (from == room.localParticipant.identity) {
            val text = StringBuilder()
            reader.flow.collect { text.append(it) }
            events.trySend(RhoOmniServerEvent.InputTranscript(id, text.toString(), final = reader.info.attributes["lk.transcription_final"] == "true"))
        } else if (from == rho?.identity) {
            reader.flow.collect { events.trySend(RhoOmniServerEvent.OutputTranscriptDelta(id, it)) }
            events.trySend(RhoOmniServerEvent.ResponseDone(id))
        }
    }

    private fun on(event: RoomEvent) {
        when (event) {
            is RoomEvent.TrackSubscribed -> (event.track as? RemoteAudioTrack)?.takeIf { event.participant.kind == Participant.Kind.AGENT }?.let(hardware::hear)
            is RoomEvent.ConnectionQualityChanged -> if (event.participant == room.localParticipant) {
                events.trySend(RhoOmniServerEvent.LinkQuality(event.quality == ConnectionQuality.POOR || event.quality == ConnectionQuality.LOST))
            }
            is RoomEvent.Reconnecting -> events.trySend(RhoOmniServerEvent.LinkQuality(poor = true))
            is RoomEvent.Reconnected -> events.trySend(RhoOmniServerEvent.LinkQuality(poor = false))
            is RoomEvent.Disconnected -> {
                if (!closed) events.trySend(RhoOmniServerEvent.SessionClosed(event.reason.name, recoverable = event.reason !in over))
                events.close()
            }
            else -> Unit
        }
    }

    private suspend fun send(command: RhoOmniCommand) {
        when (command) {
            RhoOmniCommand.MuteInput -> room.localParticipant.setMicrophoneEnabled(false)
            RhoOmniCommand.UnmuteInput -> room.localParticipant.setMicrophoneEnabled(true)
            is RhoOmniCommand.FunctionOutput -> answers[command.callID]?.complete(command.output)
            is RhoOmniCommand.ChatAnswered -> {
                val to = rho?.identity ?: return
                // An older Rho doesn't know the method: the answer is on the screen all the same.
                try {
                    room.localParticipant.performRpc(to, "rhobear.chats.answered", RhoOmniChats.answered(command))
                } catch (error: RpcError) {
                    AppLog.voice.notice("Rho did not take a chat's answer: ${error.code}")
                }
            }
        }
    }

    private suspend fun startAudio(atEar: Boolean): VoiceAudioSession {
        val session = audioContext.start(atEar, hardware)
        room.localParticipant.setMicrophoneEnabled(true)
        (room.localParticipant.getTrackPublication(Track.Source.MICROPHONE)?.track as? LocalAudioTrack)?.let(hardware::speak)
        return session
    }

    private suspend fun close() = withContext(NonCancellable) {
        if (closed) return@withContext
        closed = true
        answers.values.forEach { it.complete(RhoOmniChats.failure("The call is over.")) }
        audioContext.detach(hardware)
        room.disconnect()
        room.release()
        events.close()
        scope.cancel()
    }

    companion object {
        private const val FAILED = 1500
        private const val NOT_RHO = 1403

        /** Rho or our side ended it: the call is over, not lost. */
        private val over = setOf(
            DisconnectReason.CLIENT_INITIATED, DisconnectReason.ROOM_DELETED, DisconnectReason.ROOM_CLOSED,
            DisconnectReason.PARTICIPANT_REMOVED, DisconnectReason.DUPLICATE_IDENTITY,
        )

        suspend fun join(session: RhoVoiceSession): RhoOmniConnection {
            val audioContext = dependency(VoiceRTCAudioContext) ?: throw RealtimeClientError.Closed("The voice connection is closed.")
            val room = LiveKit.create(
                dependency(AppContext),
                overrides = LiveKitOverrides(
                    audioOptions = AudioOptions(
                        audioOutputType = AudioType.CallAudioType(),
                        // The call's VoiceAudioEngine routes, focuses and sounds for every engine.
                        audioHandler = NoAudioHandler(),
                        disableCommunicationModeWorkaround = true,
                        disableAudioPrewarming = true,
                    ),
                ),
            )
            val call = RhoOmniRoom(room, audioContext)
            try {
                call.open(session)
            } catch (error: Throwable) {
                call.close()
                if (error is CancellationException) throw error
                throw RealtimeClientError.Closed(error.message ?: "The voice connection is closed.")
            }
            return RhoOmniConnection(call.events.receiveAsFlow(), call::send, call::close, call::startAudio)
        }
    }
}

/** The room's microphone and speaker under the call's own engine: levels for the orb, mute, volume, interruptions. */
private class RhoOmniHardware : VoiceRTCHardware {
    @Volatile override var engine: VoiceAudioEngine? = null
    @Volatile private var microphone: LocalAudioTrack? = null
    @Volatile private var voice: RemoteAudioTrack? = null
    @Volatile private var muted = false
    @Volatile private var interrupted = false
    @Volatile private var volume = 1f
    private val chunks = VoicePlayoutChunks(LiveRTCAudioDevice.sampleRate, LiveRTCAudioDevice.chunkFrames)
    /** Milliseconds a pause may last before Rho counts as quiet. */
    private var hangover = 0
    private var playing = false

    private val captured = AudioTrackSink { buffer: ByteBuffer, bits, rate, channels, frames, _ ->
        if (bits == 16) {
            val samples = ShortArray(frames * channels)
            val shorts = buffer.duplicate().order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
            shorts.get(samples, 0, minOf(samples.size, shorts.remaining()))
            engine?.feedCapture(samples, samples.size, rate, channels)
        }
    }
    private val played = AudioTrackSink { buffer: ByteBuffer, bits, rate, channels, frames, _ ->
        chunks.add(buffer, bits, rate, channels, frames) { chunk ->
            hangover = if (PCM.hasSpeechEnergy(VoicePlayoutChunks.bytes(chunk))) 300 else maxOf(0, hangover - 40)
            if (hangover > 0) {
                playing = true
                if (VoiceLabInput.isEnabled) FilmTap.write("heard", chunk, chunk.size, LiveRTCAudioDevice.sampleRate)
                engine?.recordExternalPlayback(FloatArray(chunk.size) { chunk[it] / 32768f }, null)
            } else if (playing) {
                playing = false
                engine?.externalPlaybackDrained()
            }
        }
    }

    fun hear(track: RemoteAudioTrack) {
        voice?.removeSink(played)
        voice = track
        track.setVolume(if (interrupted) 0.0 else volume.toDouble())
        track.addSink(played)
    }

    fun speak(track: LocalAudioTrack) {
        microphone = track
        if (VoiceLabInput.isEnabled) track.setAudioBufferCallback(FilmMicrophone())
        track.addSink(captured)
        apply()
    }

    private fun apply() {
        // At once, beside the room's own mute: nothing said after the press leaves the phone.
        microphone?.enabled = !muted && !interrupted
        voice?.setVolume(if (interrupted) 0.0 else volume.toDouble())
    }

    override fun activate() = apply()
    override fun setMuted(muted: Boolean) { this.muted = muted; apply() }
    override fun setPlaybackVolume(volume: Float) { this.volume = volume; apply() }
    /** Rho goes quiet by himself when the person speaks. */
    override fun flush() = Unit
    override fun interrupted(interrupted: Boolean) { this.interrupted = interrupted; apply() }
    override fun stop() { microphone?.enabled = false; voice?.setVolume(0.0) }
}
