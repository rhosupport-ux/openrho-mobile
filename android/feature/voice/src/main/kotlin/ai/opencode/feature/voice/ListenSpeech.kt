// OpenRho origin: iOS `ListenSpeech`.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.log.AppLog
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import java.util.Locale
import kotlin.coroutines.resume
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.consumeAsFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.onCompletion
import kotlinx.coroutines.suspendCancellableCoroutine

/** Why there is no sound, or not yet: said beside the reply's button. */
enum class ListenNote { GettingReady, VolumeDown, AudioBusy, NoSound, NoVoice }

/** Why a reading made no sound: [ListenNote.AudioBusy], [ListenNote.NoSound] or [ListenNote.NoVoice]. */
class ListenError(val note: ListenNote) : Exception(note.name)

/**
 * Turns a reply's sentences into sound. The live one is this phone's own voices; another engine takes
 * its place by making [Reading]s. Called on the main thread.
 */
class SpeechClient(
    /** Reads the pieces in order at that speed, with that voice of the phone (null: the one the person picked in Android). */
    val read: (pieces: List<String>, voice: String?, speed: Float) -> Reading,
    /** A voice to try when that one made no sound; null for the phone's own. */
    val another: suspend (voice: String?) -> String? = { null },
    /** What this phone has for the person's language besides its own pick, the best first. */
    val voices: suspend () -> List<ListenVoice> = { emptyList() },
    /** The volume is all the way down. */
    val isSilenced: () -> Boolean = { false },
) {
    sealed interface Event {
        /** Sound started, or went on after a pause. */
        data object Sounding : Event

        /** Between two sentences. */
        data object Waiting : Event

        /** Held by Android: another app or a phone call has the sound. */
        data object Paused : Event

        /** How much of the reply has been read, 0 to 1. */
        data class Reached(val progress: Float) : Event

        /** A maker on the computer read nothing: one sentence to say, and this phone's own voice reads the rest. */
        data class Note(val text: String) : Event
    }

    /** One reply being read. */
    class Reading(
        /** Ends after the last sentence, or throws [ListenError]. Ending the collection stops the voice. */
        val events: Flow<Event>,
        val pause: () -> Unit,
        val resume: () -> Unit,
        /** About so many seconds on, or back. */
        val move: (seconds: Int) -> Unit = {},
        val setSpeed: (Float) -> Unit = {},
    )

    companion object Key : DependencyKey<SpeechClient> {
        override val liveValue: SpeechClient by lazy {
            val context = dependency(AppContext)
            SpeechClient(
                read = { pieces, voice, speed ->
                    val picked = VoiceMakerChoices.pick(VoiceMakerPart.Speaks)
                    if (picked == null) {
                        onPhone(context, pieces, voice, speed)
                    } else {
                        MakerReading(
                            pieces = pieces,
                            pick = picked.second,
                            server = picked.first,
                            speed = speed.toDouble(),
                            client = dependency(ComputerSpeechClient),
                            scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
                            audio = MakerAudio.live(context),
                            fallback = { rest, fallbackSpeed -> onPhone(context, rest, voice, fallbackSpeed.toFloat()) },
                        ).start()
                    }
                },
                another = { if (it == null) installed(context).firstOrNull()?.id else null },
                voices = {
                    val downloaded = if (PhoneVoice.folder() == null) emptyList() else listOf(ListenVoice(PhoneVoice.ID, "", PhoneVoice.NAME))
                    downloaded + installed(context)
                },
                isSilenced = { context.getSystemService(AudioManager::class.java).getStreamVolume(AudioManager.STREAM_MUSIC) == 0 },
            )
        }

        override val testValue: SpeechClient = SpeechClient(read = { _, _, _ -> Reading(emptyFlow(), {}, {}) })

        /** This phone reads: with the voice the person downloaded, or one of Android's. */
        private fun onPhone(context: Context, pieces: List<String>, voice: String?, speed: Float): Reading {
            if (voice != PhoneVoice.ID) return SystemReading(context, pieces, voice, speed).start()
            return MakerReading(
                pieces = pieces,
                pick = PhoneVoice.pick,
                server = PhoneVoice.phone,
                speed = speed.toDouble(),
                client = PhoneVoice.live,
                scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
                audio = MakerAudio.live(context),
                ahead = PhoneVoice.AHEAD,
                fallback = { rest, fallbackSpeed -> SystemReading(context, rest, null, fallbackSpeed.toFloat()).start() },
            ).start()
        }

        /** On the phone only: a voice that needs the network would send the reply away. */
        private suspend fun installed(context: Context): List<ListenVoice> = suspendCancellableCoroutine { done ->
            var speech: TextToSpeech? = null
            speech = TextToSpeech(context) { status ->
                Handler(Looper.getMainLooper()).post {
                    val voices = if (status == TextToSpeech.SUCCESS) runCatching { speech?.voices }.getOrNull().orEmpty() else emptySet()
                    val own = runCatching { speech?.defaultVoice }.getOrNull()
                    speech?.shutdown()
                    val here = Locale.getDefault().country
                    val order = compareByDescending<Voice> { it.locale.country == here }.thenByDescending(Voice::getQuality).thenBy(Voice::getName)
                    if (done.isActive) {
                        done.resume(voices.filter { it != own && it.speaksHere }.sortedWith(order).map { ListenVoice(it.name, it.locale.displayCountry) })
                    }
                }
            }
        }

        private val Voice.speaksHere: Boolean
            get() = !isNetworkConnectionRequired && TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in features.orEmpty() &&
                locale.language == Locale.getDefault().language
    }
}

/**
 * A voice on this phone that Listen can read with. Android gives its own no name to show, only where the accent is
 * from; the one downloaded with the models has a [name].
 */
data class ListenVoice(val id: String, val region: String, val name: String? = null)

/**
 * One reply on Android's speech engine. Its own connection, so one that stopped answering takes nothing
 * with it. The engine can't hold a voice, only stop it: a resume reads on from the word it stopped at.
 */
private class SystemReading(context: Context, private val pieces: List<String>, private val voice: String?, private var speed: Float) {
    private val main = Handler(Looper.getMainLooper())
    private val audio = context.getSystemService(AudioManager::class.java)
    private val events = Channel<SpeechClient.Event>(Channel.UNLIMITED)
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        .setAudioAttributes(attributes).setWillPauseWhenDucked(true).setOnAudioFocusChangeListener(::focusChanged, main).build()
    private val speech = TextToSpeech(context) { status -> main.post { if (!isOver) begin(status) } }
    private var isReady = false
    private var isPaused = false
    private var isOver = false
    /** When another app took the sound; null while we have it. */
    private var lostAt: Long? = null
    private val place = ListenPlace(pieces)
    /** When the sentence being read began. */
    private var began = 0L
    /** Fences the calls of a stopped round from the one after it. */
    private var round = 0

    fun start() = SpeechClient.Reading(
        events = events.consumeAsFlow().onCompletion { end() },
        pause = {
            isPaused = true
            hush()
        },
        resume = {
            isPaused = false
            lostAt = null
            if (isReady) speak()
        },
        move = { seconds -> anew { place.move(seconds, speed) } },
        setSpeed = { faster -> anew { speed = faster } },
    )

    /** The engine reads what it was given: a change stops it and reads on from the new place. */
    private fun anew(change: () -> Unit) {
        val isSounding = isReady && !isPaused && lostAt == null
        if (isSounding) hush()
        change()
        events.trySend(SpeechClient.Event.Reached(place.progress))
        if (place.isOver) events.close() else if (isSounding) speak()
    }

    private fun begin(status: Int) {
        if (status != TextToSpeech.SUCCESS || speech.engines.isEmpty()) return fail(ListenNote.NoVoice)
        speech.setAudioAttributes(attributes)
        voice?.let { name -> runCatching { speech.voices }.getOrNull()?.firstOrNull { it.name == name }?.let(speech::setVoice) }
        speech.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(id: String) = said(id) { at, from ->
                began = SystemClock.elapsedRealtime()
                reached(at, from)
                events.trySend(SpeechClient.Event.Sounding)
            }

            override fun onRangeStart(id: String, start: Int, end: Int, frame: Int) = said(id) { at, from -> reached(at, from + start) }

            override fun onDone(id: String) = said(id) { at, from ->
                place.measure(at, from, SystemClock.elapsedRealtime() - began, speed)
                reached(at + 1, 0)
                if (place.isOver) events.close() else events.trySend(SpeechClient.Event.Waiting)
            }

            @Deprecated("Android calls the one with the reason")
            override fun onError(id: String) = onError(id, TextToSpeech.ERROR)

            override fun onError(id: String, reason: Int) = said(id) { _, _ ->
                AppLog.voice.error("Listen: the phone's voice failed ($reason)")
                fail(ListenNote.NoSound)
            }
        })
        isReady = true
        if (!isPaused) speak()
    }

    /** The engine calls on its own threads; [id] is the round, the piece and the letter it began at. */
    private fun said(id: String, then: (at: Int, from: Int) -> Unit) {
        val (of, at, from) = id.split(":").map(String::toInt)
        main.post { if (!isOver && of == round) then(at, from) }
    }

    private fun reached(piece: Int, letter: Int) {
        place.reach(piece, letter)
        events.trySend(SpeechClient.Event.Reached(place.progress))
    }

    private fun speak() {
        val inCall = audio.mode == AudioManager.MODE_IN_CALL || audio.mode == AudioManager.MODE_IN_COMMUNICATION
        if (inCall || audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return fail(ListenNote.AudioBusy)
        round += 1
        speech.setSpeechRate(speed)
        for (at in place.piece until pieces.size) {
            val from = if (at == place.piece) place.letter else 0
            val queue = if (at == place.piece) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD
            if (speech.speak(pieces[at].substring(from), queue, null, "$round:$at:$from") != TextToSpeech.SUCCESS) return fail(ListenNote.NoSound)
        }
    }

    private fun hush() {
        round += 1
        speech.stop()
    }

    /** A phone call, a call here or another app's sound: held, and read on by itself when that was short, else with the next tap. */
    private fun focusChanged(change: Int) {
        if (isOver || isPaused) return
        if (change == AudioManager.AUDIOFOCUS_GAIN) {
            val lost = lostAt ?: return
            lostAt = null
            if (SystemClock.elapsedRealtime() - lost < SHORT_MS && isReady) speak()
        } else if (change < 0 && lostAt == null) {
            lostAt = SystemClock.elapsedRealtime()
            hush()
            events.trySend(SpeechClient.Event.Paused)
        }
    }

    private fun fail(note: ListenNote) {
        events.close(ListenError(note))
    }

    private fun end() {
        if (isOver) return
        isOver = true
        speech.stop()
        speech.shutdown()
        audio.abandonAudioFocusRequest(focus)
    }

    private companion object {
        const val SHORT_MS = 60_000L
    }
}
