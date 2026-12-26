// OpenRho origin: iOS `FreeCallCoordinator`.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DependencyValues
import ai.opencode.core.dependencies.asContextElement
import ai.opencode.core.dependencies.dependency
import ai.opencode.server.model.OpenCodeJSONValue
import ai.opencode.server.OpenCodeLiveContentEvent
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.consumeAsFlow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlin.math.sqrt
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

/** What the session writes and does while a free call is on it, in order. The reducer puts it in; the call says it. */
class FreeCallFeed {
    private var sink: Channel<List<OpenCodeLiveContentEvent>>? = null

    @Synchronized
    fun open(): Flow<List<OpenCodeLiveContentEvent>> {
        sink?.close()
        return Channel<List<OpenCodeLiveContentEvent>>(Channel.UNLIMITED).also { sink = it }.consumeAsFlow()
    }

    @Synchronized
    fun send(events: List<OpenCodeLiveContentEvent>) {
        sink?.trySend(events)
    }
}

/**
 * A call without a voice model: this phone hears ([FreeCallEars]) and speaks ([FreeCallMouth]), and the session's own
 * model answers. A pause ends the person's turn, the turn goes to the session as a delegation, and its reply is said
 * sentence by sentence as it is written. Talking over it, or a tap, stops it.
 */
class FreeCallCoordinator(
    private val ears: FreeCallEars,
    private val mouth: FreeCallMouth,
    private val voice: () -> String?,
    private val timing: Timing = Timing(),
    /** The actor's single lane; tests pass their virtual-time dispatcher. */
    private val dispatcher: CoroutineDispatcher = Dispatchers.Default.limitedParallelism(1),
) : VoiceCallTestingCoordinator {
    data class Timing(
        /** Without a new word for this long, the turn is over. */
        val pause: Duration = 1_200.milliseconds,
        /** Sound still coming in holds the turn open for a word the ears haven't caught up with, up to this long. */
        val longestPause: Duration = 4.seconds,
        val stillLoud: Duration = 600.milliseconds,
        val settle: Duration = 1_200.milliseconds,
        /** While the session works and nobody speaks: a first short line, a second, then one now and then. */
        val progress: List<Duration> = listOf(6.seconds, 25.seconds, 60.seconds),
        val quiet: Duration = 4.seconds,
    )

    /** [isSilenced]: cut off by the person, so the rest of it isn't said. */
    private class Part(var text: String = "", var said: Int = 0, var isOver: Boolean = false, var isSilenced: Boolean = false)

    private class Line(val text: String, val itemID: String)
    private class SaidLine(val text: String, val milliseconds: Double)
    /** [firstPart]: parts written before the request aren't part of its reply. */
    private class Delegation(val callID: String, val firstPart: Int, var lastLine: Duration, var lines: Int = 0)

    private val values = DependencyValues.current.asContextElement()
    private val scope = CoroutineScope(SupervisorJob() + dispatcher + values)
    private val clock = dependency(Clock)
    private val events = Channel<VoiceCallEvent>(Channel.UNLIMITED)

    private var audio: VoiceAudioSession? = null
    private var hearing: FreeCallEars.Hearing? = null
    private var turnTask: Job? = null
    private var progressTask: Job? = null
    private var speakTask: Job? = null
    private var isFinished = false

    // Hearing.
    private val finals = mutableListOf<String>()
    private var partial = ""
    private var lastWordAt: Duration? = null
    private var lastLoudAt: Duration? = null
    private var noiseFloor: Double? = null
    private var turns = 0
    private var isSettling = false

    /** What was already taken as a turn before its final words came. */
    private var takenEarly: String? = null

    /** These words began while the call was speaking: they may be the call hearing itself. */
    private var beganOverSpeech = false
    private var cutOffSpeech = false

    // Speaking.
    private val queue = ArrayDeque<Line>()
    private var isRendering = false
    private var isPlaying = false
    private var saidLines = mutableListOf<SaidLine>()
    private var lastSpokeAt: Duration? = null
    private var items = 0

    // The session's work.
    private val delegations = mutableListOf<Delegation>()
    private val parts = LinkedHashMap<String, Part>()
    private val toolNames = mutableMapOf<String, String>()
    private val running = mutableListOf<Pair<String, String?>>()

    /** The person said stop: nothing more of this answer is said. */
    private var isHushed = false

    private suspend fun <T> serialized(block: suspend () -> T): T = withContext(dispatcher + values) { block() }

    override suspend fun checkIsFinished(): Boolean = serialized { isFinished }

    suspend fun start(
        atEar: Boolean,
        audioClient: VoiceAudioClient,
        content: Flow<List<OpenCodeLiveContentEvent>>,
    ): Flow<VoiceCallEvent> = serialized {
        try {
            val started = audioClient.start(atEar)
            if (isFinished) {
                withContext(NonCancellable) { started.stop() }
                throw CancellationException()
            }
            audio = started
            val hearing = ears.open()
            this.hearing = hearing
            currentCoroutineContext().ensureActive()
            if (isFinished) {
                withContext(NonCancellable) { hearing.stop() }
                throw CancellationException()
            }
            started.noteConnected()
            emit(VoiceCallEvent.Connected)
            scope.launch {
                started.capture.collect { chunk ->
                    note(chunk)
                    hearing.hear(chunk)
                }
            }
            scope.launch {
                try {
                    hearing.heard.collect { take(it) }
                } catch (error: CancellationException) {
                    throw error
                } catch (error: Exception) {
                    withContext(NonCancellable) { finish(error) }
                }
            }
            scope.launch { started.events.collect { take(it) } }
            scope.launch { content.collect { take(it) } }
        } catch (error: Throwable) {
            withContext(NonCancellable) { finish(null) }
            throw error
        }
        flow {
            try { for (event in events) emit(event) }
            finally { withContext(NonCancellable) { end() } }
        }
    }

    override suspend fun end() = serialized { finish(null) }

    suspend fun setMuted(muted: Boolean) = serialized { audio?.setMuted?.invoke(muted); Unit }

    override suspend fun setAtEar(atEar: Boolean) = serialized { audio?.setAtEar?.invoke(atEar); Unit }

    /** A tap: whatever is being said stops, and the call listens. */
    suspend fun hush() = serialized { if (isSpeaking) cutOff() }

    private fun emit(event: VoiceCallEvent) {
        if (!isFinished) events.trySend(event)
    }

    // region Hearing

    private fun note(chunk: ByteArray) {
        val level = level(chunk)
        val floor = minOf(maxOf((noiseFloor ?: level) * 1.01, 1.0), level)
        noiseFloor = floor
        if (level > maxOf(260.0, floor * 3)) lastLoudAt = clock.now()
    }

    private fun level(chunk: ByteArray): Double {
        val count = chunk.size / 2
        if (count == 0) return 0.0
        var sum = 0.0
        for (index in 0 until count) PCM.sample(chunk, index).toDouble().let { sum += it * it }
        return sqrt(sum / count)
    }

    private suspend fun take(heard: FreeCallEars.Heard) {
        if (isFinished) return
        val text = heard.text.trim()
        val letters = FreeCallText.letters(text)
        if (letters.isEmpty()) {
            if (heard.isFinal) partial = ""
            return
        }
        // The final form of words that were already taken as a turn.
        val early = takenEarly
        if (early != null && (early.startsWith(letters) || letters.startsWith(early))) {
            if (heard.isFinal) takenEarly = null
            return
        }
        if (finals.isEmpty() && partial.isEmpty()) beganOverSpeech = isSpeaking
        if (beganOverSpeech && !cutOffSpeech && isEcho(text)) {
            if (heard.isFinal) {
                partial = ""
                beganOverSpeech = false
            }
            return
        }
        val isNew = FreeCallText.letters(partial) != letters
        if (heard.isFinal) {
            finals += text
            partial = ""
        } else {
            partial = text
        }
        if (isSpeaking && isMeant(text)) {
            cutOffSpeech = true
            cutOff()
        }
        if (!isNew || (isSettling && heard.isFinal)) return
        lastWordAt = clock.now()
        waitForPause()
    }

    /** The call's own voice, back through the microphone. */
    private fun isEcho(text: String): Boolean {
        val words = FreeCallText.words(text)
        val own = saidLines.takeLast(4).flatMap { FreeCallText.words(it.text) }.toSet()
        if (words.isEmpty() || own.isEmpty()) return false
        return words.count { it in own }.toDouble() / words.size >= 0.7
    }

    /** "Mhm" while listening isn't an interruption. */
    private fun isMeant(text: String): Boolean = FreeCallText.words(text).any { it !in listeningSounds }

    private fun waitForPause() {
        turnTask?.cancel()
        turnTask = scope.launch { endTurnAfterPause() }
    }

    private suspend fun endTurnAfterPause() {
        while (true) {
            val word = lastWordAt ?: return
            val now = clock.now()
            val due = maxOf(word + timing.pause, minOf((lastLoudAt ?: word) + timing.stillLoud, word + timing.longestPause))
            if (now >= due) break
            clock.sleep(due - now)
        }
        if (isFinished || isSettling) return
        val hearing = hearing
        if (partial.isNotEmpty() && hearing != null) {
            isSettling = true
            val settled = scope.launch { hearing.settle() }
            try {
                val deadline = clock.now() + timing.settle
                while (partial.isNotEmpty() && clock.now() < deadline) clock.sleep(60.milliseconds)
            } finally {
                // New words began a new pause; that one ends the turn.
                isSettling = false
            }
            if (isFinished) return
            if (partial.isNotEmpty()) {
                settled.cancel()
                takenEarly = FreeCallText.letters(partial)
            }
        }
        takeTurn()
    }

    private fun takeTurn() {
        val text = (finals + partial).filter(String::isNotEmpty).joinToString(" ")
        val wasCutOff = cutOffSpeech
        val wasOver = beganOverSpeech
        finals.clear()
        partial = ""
        lastWordAt = null
        cutOffSpeech = false
        beganOverSpeech = false
        val words = FreeCallText.words(text)
        if (words.isEmpty()) return
        if (wasOver && !wasCutOff && !isMeant(text)) return
        turns += 1
        val id = "free-$turns"
        if (wasCutOff && words.any { it in stopWords } && words.all { it in stopWords || it in stopFillers }) {
            isHushed = true
            return
        }
        isHushed = false
        emit(VoiceCallEvent.UserTranscript(id, text, final = true))
        if (words.joinToString(" ") in goodbyes) {
            say("Bye.")
            emit(VoiceCallEvent.FunctionCall(id, "end_voice_session", JsonObject(emptyMap())))
            return
        }
        delegations += Delegation(id, firstPart = parts.size, lastLine = clock.now())
        emit(VoiceCallEvent.FunctionCall(id, "delegate", JsonObject(mapOf("text" to JsonPrimitive(text)))))
        keepCompany()
    }

    // endregion

    // region The session's reply

    private fun take(batch: List<OpenCodeLiveContentEvent>) {
        if (isFinished) return
        for (event in batch) when (event) {
            is OpenCodeLiveContentEvent.TextDelta ->
                write("${event.messageID}-${event.ordinal}") { it.text = event.accumulatedText ?: (it.text + event.delta) }
            is OpenCodeLiveContentEvent.TextEnded ->
                write("${event.messageID}-${event.ordinal}") {
                    if (event.text.isNotEmpty()) it.text = event.text
                    it.isOver = true
                }
            is OpenCodeLiveContentEvent.ToolInputStarted -> {
                toolNames[event.toolID] = event.name
                run(event.toolID, event.name, null)
            }
            is OpenCodeLiveContentEvent.ToolCalled -> run(event.toolID, toolNames[event.toolID] ?: "tool", event.input)
            is OpenCodeLiveContentEvent.ToolSucceeded -> ran(event.toolID)
            is OpenCodeLiveContentEvent.ToolFailed -> ran(event.toolID)
            else -> Unit
        }
    }

    private fun run(id: String, name: String, input: OpenCodeJSONValue?) {
        val activity = VoiceSessionDelegator.toolCaption(name, input)?.let(VoiceProgressLine::activity)
        running.removeAll { it.first == id }
        running += id to activity
    }

    private fun ran(id: String) {
        toolNames -= id
        running.removeAll { it.first == id }
    }

    /** Only text written while a request is out is this call's to say. */
    private fun write(key: String, change: (Part) -> Unit) {
        val part = parts[key] ?: run {
            if (delegations.isEmpty()) return
            Part().also { parts[key] = it }
        }
        change(part)
        speak(part)
    }

    private fun speak(part: Part) {
        if (part.isSilenced || isHushed) return
        val next = FreeCallText.next(part.text, from = part.said, ended = part.isOver)
        part.said = next.offset
        next.pieces.forEach(::say)
    }

    suspend fun completeFunction(callID: String, output: String) = serialized { complete(callID, output) }

    private fun complete(callID: String, output: String) {
        val index = delegations.indexOfFirst { it.callID == callID }
        if (index < 0) return
        val firstPart = delegations.first().firstPart
        delegations.removeAt(index)
        if (!isHushed) sayMissing(output.removePrefix("[COMPLETE]").trim(), firstPart)
        if (delegations.isNotEmpty()) return
        progressTask?.cancel()
        progressTask = null
        running.clear()
        toolNames.clear()
        parts.keys.toList().dropLast(8).forEach(parts::remove)
    }

    /** Only what no part has said is left: a stream with a gap in it never makes the call tell the whole story again. */
    private fun sayMissing(reply: String, firstPart: Int) {
        if (FreeCallText.letters(reply).isEmpty()) return
        val heard = mutableMapOf<String, Int>()
        for (part in parts.values.drop(firstPart)) {
            FreeCallText.pieces(part.text.take(part.said)).forEach { heard.merge(FreeCallText.letters(it), 1, Int::plus) }
        }
        for (piece in FreeCallText.pieces(reply)) {
            val said = FreeCallText.letters(piece)
            val count = heard[said] ?: 0
            if (count > 0) heard[said] = count - 1 else say(piece)
        }
        // What the reply holds is now said: a late end of a part says only what is new.
        for (part in parts.values) {
            part.said = part.text.length
            if (delegations.isEmpty()) part.isSilenced = true
        }
    }

    suspend fun closeDelegation(callID: String) = completeFunction(callID, "")

    suspend fun announce(text: String) = serialized { FreeCallText.pieces(text).forEach(::say) }

    /** One short line now and then while the session works, never over anyone. */
    private fun keepCompany() {
        progressTask?.cancel()
        progressTask = scope.launch {
            while (isActive) {
                val due = nextLineDue() ?: return@launch
                clock.sleep(due - clock.now())
                sayProgress()
            }
        }
    }

    private fun wait(delegation: Delegation) = timing.progress[minOf(delegation.lines, timing.progress.size - 1)]

    private fun nextLineDue(): Duration? {
        val latest = delegations.lastOrNull() ?: return null
        if (isFinished) return null
        val now = clock.now()
        var due = latest.lastLine + wait(latest)
        for (spoke in listOfNotNull(lastSpokeAt, lastWordAt)) due = maxOf(due, spoke + timing.quiet)
        if (isSpeaking || lastWordAt != null) due = maxOf(due, now + timing.quiet)
        return maxOf(due, now + 50.milliseconds)
    }

    private fun sayProgress() {
        val latest = delegations.lastOrNull() ?: return
        if (isSpeaking || lastWordAt != null || isHushed) return
        val now = clock.now()
        lastSpokeAt?.let { if (now < it + timing.quiet) return }
        if (now < latest.lastLine + wait(latest)) return
        val activity = running.lastOrNull { it.second != null }?.second
        val line = when {
            activity != null -> "Still on it: $activity."
            latest.lines == 0 -> "One moment, I’m on it."
            else -> "Still working on it."
        }
        latest.lines += 1
        latest.lastLine = now
        say(line)
    }

    // endregion

    // region Speaking

    private val isSpeaking: Boolean get() = isPlaying || isRendering || queue.isNotEmpty()

    private fun say(text: String) {
        if (isFinished) return
        if (!isSpeaking) {
            items += 1
            saidLines = mutableListOf()
        }
        queue += Line(text, "free-reply-$items")
        if (speakTask == null) speakTask = scope.launch { speakQueue() }
    }

    private suspend fun speakQueue() {
        while (!isFinished) {
            val line = queue.removeFirstOrNull() ?: break
            isRendering = true
            val sound = mouth.render(line.text, voice())
            currentCoroutineContext().ensureActive()
            isRendering = false
            emit(VoiceCallEvent.AssistantDelta(line.itemID, if (saidLines.isEmpty()) line.text else " ${line.text}"))
            saidLines += SaidLine(line.text, sound.size / 2 / PCM.sampleRate * 1_000)
            if (sound.isEmpty()) continue
            isPlaying = true
            // Small pieces, as a voice service sends them, keep the orb moving with the voice.
            for (offset in sound.indices step PCM.chunkFrames * 2) {
                audio?.enqueue?.invoke(sound.copyOfRange(offset, minOf(sound.size, offset + PCM.chunkFrames * 2)), line.itemID)
                currentCoroutineContext().ensureActive()
            }
        }
        speakTask = null
        if (!isPlaying) finishSpeaking()
    }

    private fun finishSpeaking() {
        if (saidLines.isEmpty()) return
        lastSpokeAt = clock.now()
        emit(VoiceCallEvent.AssistantDone("free-reply-$items", saidLines.joinToString(" ") { it.text }))
        emit(VoiceCallEvent.AssistantPlaybackFinished)
        saidLines = mutableListOf()
    }

    private suspend fun cutOff() {
        speakTask?.cancel()
        speakTask = null
        queue.clear()
        isRendering = false
        isPlaying = false
        parts.values.forEach { it.isSilenced = true }
        val lines = saidLines
        saidLines = mutableListOf()
        lastSpokeAt = clock.now()
        val item = items
        emit(VoiceCallEvent.UserSpeechStarted)
        val heard = (audio?.flush?.invoke() ?: 0).toDouble()
        // What the person heard of it is what the call said.
        var before = 0.0
        val text = mutableListOf<String>()
        for (line in lines) {
            if (before < heard || (heard == 0.0 && text.isEmpty())) text += line.text
            before += line.milliseconds
        }
        emit(VoiceCallEvent.AssistantDone("free-reply-$item", text.joinToString(" ")))
        emit(VoiceCallEvent.AssistantPlaybackFinished)
    }

    private suspend fun take(event: VoiceAudioEvent) {
        when (event) {
            VoiceAudioEvent.playbackDrained -> {
                isPlaying = false
                if (!isRendering && queue.isEmpty()) finishSpeaking()
            }
            VoiceAudioEvent.interrupted -> {
                if (isSpeaking) cutOff()
                emit(VoiceCallEvent.AudioInterrupted)
            }
            VoiceAudioEvent.resumed -> emit(VoiceCallEvent.AudioResumed)
            VoiceAudioEvent.routeChanged -> emit(VoiceCallEvent.RouteChanged)
            VoiceAudioEvent.mediaServicesReset -> withContext(NonCancellable) { finish(RealtimeClientError.Dropped) }
        }
    }

    // endregion

    private suspend fun finish(error: Throwable?) {
        if (isFinished) return
        isFinished = true
        queue.clear()
        val hearing = hearing.also { hearing = null }
        val audio = audio.also { audio = null }
        withContext(NonCancellable) {
            hearing?.stop?.invoke()
            audio?.stop?.invoke()
            mouth.close()
        }
        events.close(error)
        scope.cancel()
    }

    private companion object {
        val listeningSounds = setOf("uh", "um", "mm", "hm", "hmm", "mhm", "yeah", "yes", "ok", "okay", "right", "ah", "oh")
        val stopWords = setOf("stop", "wait", "quiet", "enough", "pause")
        val stopFillers = setOf("ok", "okay", "please", "be", "thanks", "thank", "you", "that's", "now", "hey", "no")
        val goodbyes = setOf("goodbye", "bye bye", "hang up", "end call", "end the call")
    }
}
