// OpenRho origin: iOS `ComputerSpeech`.
package ai.opencode.feature.voice

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.log.AppLog
import ai.opencode.core.sharing.shared
import ai.opencode.core.strings.localized
import ai.opencode.core.strings.localizedPlural
import ai.opencode.core.ui.ThisDevice
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.OpenCodeTransport
import ai.opencode.server.ServerLinkClient
import ai.opencode.server.ServerSharedKeys
import java.math.BigDecimal
import java.math.RoundingMode
import java.util.Base64
import java.util.concurrent.TimeUnit
import kotlin.math.roundToLong
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** A maker's own error code, in the words a person reads (`COMPUTER-SPEECH-API.md`, part 5). */
sealed interface VoiceMakerProblem {
    data object KeyRefused : VoiceMakerProblem
    data object NoKey : VoiceMakerProblem
    data object NoCredit : VoiceMakerProblem
    data object Busy : VoiceMakerProblem
    data object TooLong : VoiceMakerProblem
    data object Unsupported : VoiceMakerProblem
    data object MakerDown : VoiceMakerProblem

    /** A code this build doesn't know. */
    data class Other(val code: String) : VoiceMakerProblem

    /** The code as the computer sent it, for logs and the wire. */
    val rawCode: String
        get() = when (this) {
            KeyRefused -> "key_refused"
            NoKey -> "no_key"
            NoCredit -> "no_credit"
            Busy -> "busy"
            TooLong -> "too_long"
            Unsupported -> "unsupported"
            MakerDown -> "maker_down"
            is Other -> code
        }

    /** The one way on, short enough for a row. A code this build doesn't know says nothing. */
    val sentence: String?
        get() = when (this) {
            KeyRefused -> localized(R.string.voice_maker_problem_check_key)
            NoKey -> localized(R.string.voice_maker_problem_add_key)
            NoCredit -> localized(R.string.voice_maker_problem_no_credit)
            Busy -> localized(R.string.voice_maker_problem_busy)
            TooLong -> localized(R.string.voice_maker_problem_too_long)
            Unsupported -> localized(R.string.voice_maker_problem_unsupported)
            MakerDown -> localized(R.string.voice_maker_problem_maker_down)
            is Other -> null
        }

    /** What the phone says in one sentence when a maker with this problem reads nothing. */
    fun fallback(maker: String): String = when (this) {
        KeyRefused -> localized(R.string.voice_maker_says_key_refused, maker)
        NoKey -> localized(R.string.voice_maker_says_no_key, maker)
        NoCredit -> localized(R.string.voice_maker_says_no_credit, maker)
        Busy -> localized(R.string.voice_maker_says_busy, maker)
        TooLong -> localized(R.string.voice_maker_says_too_long, maker)
        Unsupported -> localized(R.string.voice_maker_says_unsupported, maker)
        MakerDown -> localized(R.string.voice_maker_says_maker_down, maker)
        is Other -> localized(R.string.voice_maker_says_no_answer, maker)
    }

    companion object {
        fun of(code: String): VoiceMakerProblem = when (code) {
            "key_refused" -> KeyRefused
            "no_key" -> NoKey
            "no_credit" -> NoCredit
            "busy" -> Busy
            "too_long" -> TooLong
            "unsupported" -> Unsupported
            "maker_down" -> MakerDown
            else -> Other(code)
        }
    }
}

/** One maker the computer lists, live from its own answer. */
data class VoiceMaker(
    val id: String,
    val name: String,
    /** The computer holds a usable key for it. */
    val ready: Boolean,
    /** Its own list for this key offers speech, and transcription. */
    val speaks: Boolean,
    val hears: Boolean,
    /** A maker the person added by its address. */
    val ownAddress: Boolean = false,
    /** Where a key for it is made. Only some makers give one. */
    val keyUrl: String? = null,
    val problem: VoiceMakerProblem? = null,
) {
    /** Only what the computer says is ready stands as ready. */
    val isReady: Boolean get() = ready && problem != VoiceMakerProblem.KeyRefused
}

/** A maker's price as its own list gives it: never guessed. */
data class VoicePrice(
    /** US dollars; null when the maker gives none. */
    val usd: Double? = null,
    /** `million characters`, `hour` or `million tokens`. */
    val per: String? = null,
    val usdOut: Double? = null,
    /** ElevenLabs bills credits by plan. */
    val credits: Double? = null,
    val creditPer: String? = null,
) {
    /** What a row says: a price, or who to ask. */
    fun text(maker: String): String {
        val creditCount = credits
        val creditUnit = creditPer
        if (creditCount != null && creditUnit != null) {
            val quantity = if (creditCount == 1.0) 1 else 2
            return localizedPlural(R.plurals.voice_maker_price_credits, quantity, count(creditCount), creditUnit)
        }
        val dollars = usd ?: return localized(R.string.voice_maker_price_see, maker)
        val unitPer = per ?: return localized(R.string.voice_maker_price_see, maker)
        if (dollars <= 0) return localized(R.string.voice_maker_price_free)
        val unit = if (unitPer == "hour") localized(R.string.voice_maker_price_hour) else localized(R.string.voice_maker_price_a_unit, unitPer)
        val out = usdOut
        if (out != null) return localized(R.string.voice_maker_price_in_out, money(dollars), money(out), unit)
        return localized(R.string.voice_maker_price_per, money(dollars), unit)
    }

    /** Every cent the maker names: "$80", "$2.50", "$0.0043". */
    private fun money(usd: Double): String {
        val whole = usd.roundToLong()
        val text = if (usd == whole.toDouble()) {
            whole.toString()
        } else {
            val exact = BigDecimal.valueOf(usd).stripTrailingZeros()
            val decimals = exact.scale().coerceIn(2, 6)
            exact.setScale(decimals, RoundingMode.HALF_UP).toPlainString()
        }
        return "$" + text
    }

    private fun count(value: Double): String =
        if (value < 10) BigDecimal.valueOf(value).setScale(1, RoundingMode.HALF_UP).toPlainString() else value.roundToLong().toString()
}

/** One model a maker lists for speech. */
data class VoiceSpeechModel(
    val id: String,
    val name: String,
    val price: VoicePrice? = null,
    /** How many voices it has; null when the maker lists none. */
    val voices: Int? = null,
    val maxCharacters: Int? = null,
    val instructions: Boolean = false,
) {
    /** "21 voices"; nothing when the maker doesn't say. */
    val voicesNote: String?
        get() = voices?.let { localizedPlural(R.plurals.voice_maker_voices_count, it, it) }
}

/** One model a maker lists for writing speech down. */
data class VoiceTranscriptModel(val id: String, val name: String, val price: VoicePrice? = null)

/** Everything a maker lists, as it last answered. */
data class VoiceMakerModels(
    val speech: List<VoiceSpeechModel> = emptyList(),
    val transcription: List<VoiceTranscriptModel> = emptyList(),
    /** Epoch milliseconds of the maker's own list. */
    val readAt: Long? = null,
)

/** One voice a maker offers, with a free recording when it gives one. */
data class VoiceMakerVoice(
    val id: String,
    val name: String,
    val about: String? = null,
    val language: String? = null,
    /** A free recording from the maker. Null: a play button costs the person money. */
    val sample: String? = null,
) {
    /** What the row says under the name. */
    val detail: String?
        get() = listOfNotNull(about, language).filter { it.isNotEmpty() }.joinToString(" · ").ifEmpty { null }
}

/** What a computer last said of its makers. */
sealed interface VoiceMakersAnswer {
    data class Listed(override val makers: List<VoiceMaker>) : VoiceMakersAnswer

    /** A computer older than 2.6.0: it has no voice makers at all. */
    data object NoRoute : VoiceMakersAnswer
    data object NoAnswer : VoiceMakersAnswer

    val makers: List<VoiceMaker>
        get() = (this as? Listed)?.makers.orEmpty()

    /** The makers that can be picked for a part now, the ready ones only. */
    fun ready(part: VoiceMakerPart): List<VoiceMaker> = makers.filter { it.isReady && it.offers(part) }

    /** The makers that need a key before they can be picked, for Add Another. */
    fun needingAKey(part: VoiceMakerPart): List<VoiceMaker> = makers.filter { !it.isReady && it.offers(part) }

    /** Whether the computer knows this part at all: a 404 shows today's page. */
    val showsMakers: Boolean get() = this is Listed
}

sealed interface VoiceMakerModelsAnswer {
    data class Listed(override val models: VoiceMakerModels) : VoiceMakerModelsAnswer
    data object NoRoute : VoiceMakerModelsAnswer
    data object NoAnswer : VoiceMakerModelsAnswer

    val models: VoiceMakerModels get() = (this as? Listed)?.models ?: VoiceMakerModels()
}

sealed interface VoiceMakerVoicesAnswer {
    data class Listed(override val voices: List<VoiceMakerVoice>) : VoiceMakerVoicesAnswer
    data object NoAnswer : VoiceMakerVoicesAnswer

    val voices: List<VoiceMakerVoice> get() = (this as? Listed)?.voices.orEmpty()
}

/** Which of the four parts a maker is picked for: the two that leave this phone. */
enum class VoiceMakerPart(val rawValue: String) {
    Hears("hears"),
    Speaks("speaks"),
    ;

    companion object {
        fun of(rawValue: String): VoiceMakerPart? = entries.firstOrNull { it.rawValue == rawValue }
    }
}

fun VoiceMaker.offers(part: VoiceMakerPart): Boolean = when (part) {
    VoiceMakerPart.Hears -> hears
    VoiceMakerPart.Speaks -> speaks
}

/** What the person picked for one part on one computer, kept across restarts. */
@Serializable
data class VoiceMakerPick(
    val maker: String,
    val makerName: String,
    val model: String,
    val modelName: String,
    val voice: String? = null,
    val voiceName: String? = null,
) {
    /** The row's value: the voice, else the model. */
    val title: String get() = voiceName ?: modelName

    /** Under the title: who runs it. */
    val detail: String get() = makerName
}

/** Both picks for one computer. */
@Serializable
data class VoiceMakerPicks(val hears: VoiceMakerPick? = null, val speaks: VoiceMakerPick? = null) {
    operator fun get(part: VoiceMakerPart): VoiceMakerPick? = when (part) {
        VoiceMakerPart.Hears -> hears
        VoiceMakerPart.Speaks -> speaks
    }

    fun with(part: VoiceMakerPart, pick: VoiceMakerPick?): VoiceMakerPicks = when (part) {
        VoiceMakerPart.Hears -> copy(hears = pick)
        VoiceMakerPart.Speaks -> copy(speaks = pick)
    }

    val isEmpty: Boolean get() = hears == null && speaks == null
}

/** The picks as the phone reads them: the computer in front, and its part. */
object VoiceMakerChoices {
    /** The pick for [part] on [server], if the person made one. */
    fun pick(part: VoiceMakerPart, on: OpenCodeServer?): VoiceMakerPick? {
        if (on == null) return null
        return shared(VoiceSharedKeys.voiceMakersByServer).value[on.persistenceID]?.get(part)
    }

    /** The pick for [part] on the computer in front. */
    fun pick(part: VoiceMakerPart): Pair<OpenCodeServer, VoiceMakerPick>? {
        val server = shared(ServerSharedKeys.savedServer).value ?: return null
        val pick = pick(part, on = server) ?: return null
        return server to pick
    }
}

/** What went wrong before any sound: the maker's code, or a stream that stopped early. */
sealed class VoiceSpeechError : Exception() {
    data class Code(val problem: VoiceMakerProblem) : VoiceSpeechError()

    /** The stream ended without `speech.audio.done`. */
    data object Broken : VoiceSpeechError()

    /** The computer doesn't know these calls: older than 2.6.0. */
    data object NeedsUpdate : VoiceSpeechError()

    val errorDescription: String?
        get() = when (this) {
            is Code -> problem.sentence
            Broken -> localized(R.string.voice_maker_error_broken)
            NeedsUpdate -> localized(R.string.voice_maker_error_needs_update)
        }

    override val message: String? get() = errorDescription
}

/** The speech call's answer: how the sound comes, and the sound. */
data class VoiceSpeechClip(
    val audio: ByteArray,
    /** The format the maker really used, from `speech.start`. */
    val format: String,
    /** From `speech.start`: one maker sends 44,100. */
    val sampleRate: Int,
    val channels: Int,
) {
    /** Sound a player can take: PCM comes wrapped in a WAV header of its own rate. */
    val playable: ByteArray get() = if (format == "pcm") VoiceWAV.wrap(audio, sampleRate, channels) else audio

    override fun equals(other: Any?): Boolean =
        other is VoiceSpeechClip && other.format == format && other.sampleRate == sampleRate &&
            other.channels == channels && other.audio.contentEquals(audio)

    override fun hashCode(): Int = ((format.hashCode() * 31 + sampleRate) * 31 + channels) * 31 + audio.contentHashCode()
}

/** A WAV container for 16-bit little-endian PCM. */
object VoiceWAV {
    fun wrap(pcm: ByteArray, sampleRate: Int, channels: Int): ByteArray {
        val rate = sampleRate.coerceAtLeast(1)
        val channelCount = channels.coerceAtLeast(1)
        val header = java.nio.ByteBuffer.allocate(44).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray(Charsets.US_ASCII))
        header.putInt(pcm.size + 36)
        header.put("WAVEfmt ".toByteArray(Charsets.US_ASCII))
        header.putInt(16)
        header.putShort(1.toShort())
        header.putShort(channelCount.toShort())
        header.putInt(rate)
        header.putInt(rate * channelCount * 2)
        header.putShort((channelCount * 2).toShort())
        header.putShort(16.toShort())
        header.put("data".toByteArray(Charsets.US_ASCII))
        header.putInt(pcm.size)
        return header.array() + pcm
    }
}

/** What one speech call asks for. */
data class VoiceSpeechRequest(
    val maker: String,
    val model: String,
    val voice: String? = null,
    val text: String,
    val format: String = "mp3",
    val speed: Double? = null,
    val instructions: String? = null,
)

/** One recording on its way to be written down. */
data class VoiceTranscriptRequest(
    val maker: String,
    val model: String,
    val language: String? = null,
    /** `audio/wav`, `audio/mp4` or `audio/mpeg`. */
    val contentType: String,
)

/** The computer's own calls, read: `COMPUTER-SPEECH-API.md`. */
object VoiceMakerWire {
    const val makersPath = "/api/experimental/voice/makers"
    const val speechPath = "/api/experimental/voice/speech"
    const val transcriptionPath = "/api/experimental/voice/transcription"

    /** A play button that costs money says so. */
    val sampleText: String get() = localized(R.string.voice_maker_sample_text)
    val sampleCharacters: Int get() = sampleText.length

    fun modelsPath(maker: String): String = "$makersPath/$maker/models"

    fun voicesPath(maker: String): String = "$makersPath/$maker/voices"

    /** The makers in `data.makers`, tolerant of fields and makers this build doesn't know; a maker with no id can't be picked, so it's left out. */
    fun makers(data: ByteArray): List<VoiceMaker>? {
        val root = parse(data) ?: return null
        val entries = root.objectOrNull("data")?.arrayOrNull("makers") ?: return null
        return entries.mapNotNull { entry -> (entry as? JsonObject)?.let { maker(it) } }
    }

    /**
     * What a makers answer means: a 404 is a computer older than 2.6.0, and anything else that
     * isn't its list says nothing about makers.
     */
    fun makersAnswer(statusCode: Int, data: ByteArray): VoiceMakersAnswer {
        if (hasNoRoute(statusCode, data)) return VoiceMakersAnswer.NoRoute
        if (statusCode !in 200..299) return VoiceMakersAnswer.NoAnswer
        return makers(data)?.let { VoiceMakersAnswer.Listed(it) } ?: VoiceMakersAnswer.NoAnswer
    }

    private fun maker(json: JsonObject): VoiceMaker? {
        val id = json.stringOrNull("id")?.trim().orEmpty()
        if (id.isEmpty()) return null
        return VoiceMaker(
            id = id,
            name = json.stringOrNull("name") ?: id,
            ready = json.booleanOrNull("ready") ?: false,
            speaks = json.booleanOrNull("speaks") ?: false,
            hears = json.booleanOrNull("hears") ?: false,
            ownAddress = json.booleanOrNull("ownAddress") ?: false,
            keyUrl = json.stringOrNull("keyUrl")?.takeIf { it.isNotEmpty() },
            problem = json.stringOrNull("problem")?.let { VoiceMakerProblem.of(it) },
        )
    }

    fun models(data: ByteArray): VoiceMakerModels? {
        val payload = parse(data)?.objectOrNull("data") ?: return null
        val speech = payload.arrayOrNull("speech").orEmpty().mapNotNull { entry ->
            val json = entry as? JsonObject ?: return@mapNotNull null
            val id = json.stringOrNull("id") ?: return@mapNotNull null
            VoiceSpeechModel(
                id = id,
                name = json.stringOrNull("name") ?: id,
                price = price(json["price"]),
                voices = json.doubleOrNull("voices")?.toInt(),
                maxCharacters = json.doubleOrNull("maxCharacters")?.toInt(),
                instructions = json.booleanOrNull("instructions") ?: false,
            )
        }
        val transcription = payload.arrayOrNull("transcription").orEmpty().mapNotNull { entry ->
            val json = entry as? JsonObject ?: return@mapNotNull null
            val id = json.stringOrNull("id") ?: return@mapNotNull null
            VoiceTranscriptModel(id = id, name = json.stringOrNull("name") ?: id, price = price(json["price"]))
        }
        return VoiceMakerModels(speech = speech, transcription = transcription, readAt = payload.doubleOrNull("readAt")?.toLong())
    }

    private fun price(json: JsonElement?): VoicePrice? {
        val entry = json as? JsonObject ?: return null
        return VoicePrice(
            usd = entry.doubleOrNull("usd"),
            per = entry.stringOrNull("per"),
            usdOut = entry.doubleOrNull("usdOut"),
            credits = entry.doubleOrNull("credits"),
            creditPer = entry.stringOrNull("per"),
        )
    }

    fun voices(data: ByteArray): List<VoiceMakerVoice>? {
        val entries = parse(data)?.objectOrNull("data")?.arrayOrNull("voices") ?: return null
        return entries.mapNotNull { entry ->
            val json = entry as? JsonObject ?: return@mapNotNull null
            val id = json.stringOrNull("id") ?: return@mapNotNull null
            VoiceMakerVoice(
                id = id,
                name = json.stringOrNull("name") ?: id,
                about = json.stringOrNull("about"),
                language = json.stringOrNull("language"),
                sample = json.stringOrNull("sample")?.takeIf { it.isNotEmpty() },
            )
        }
    }

    /** The stream's `data:` lines. Whole only when `speech.audio.done` came. */
    fun clip(data: ByteArray): Result<VoiceSpeechClip> {
        val text = data.decodeToString()
        var format = "mp3"
        var sampleRate = 24_000
        var channels = 1
        val audio = java.io.ByteArrayOutputStream()
        var done = false
        for (line in text.lineSequence()) {
            if (!line.startsWith("data:")) continue
            val payload = line.removePrefix("data:").trim()
            val json = try { VoiceWireJson.parseToJsonElement(payload) as? JsonObject } catch (_: Exception) { null } ?: continue
            when (json.stringOrNull("type")) {
                "speech.start" -> {
                    format = json.stringOrNull("format") ?: format
                    sampleRate = json.doubleOrNull("sampleRate")?.toInt() ?: sampleRate
                    channels = json.doubleOrNull("channels")?.toInt() ?: channels
                }
                "speech.audio.delta" -> {
                    val chunk = json.stringOrNull("audio")?.let { try { Base64.getDecoder().decode(it) } catch (_: Exception) { null } }
                    if (chunk != null) audio.write(chunk)
                }
                "speech.audio.done" -> done = true
                "error" -> return Result.failure<VoiceSpeechClip>(VoiceSpeechError.Code(VoiceMakerProblem.of(json.stringOrNull("code").orEmpty())))
                else -> Unit
            }
        }
        val bytes = audio.toByteArray()
        if (!done || bytes.isEmpty()) return Result.failure<VoiceSpeechClip>(VoiceSpeechError.Broken)
        return Result.success(VoiceSpeechClip(bytes, format, sampleRate, channels))
    }

    /** An older computer answers 404; from away it refuses what it doesn't know. */
    fun hasNoRoute(statusCode: Int, data: ByteArray): Boolean =
        statusCode == 404 || OpenCodeClientError.refusal(data) == "machine_scope"

    /** A failure answer's code, before any sound. */
    fun error(statusCode: Int, data: ByteArray): VoiceSpeechError {
        if (hasNoRoute(statusCode, data)) return VoiceSpeechError.NeedsUpdate
        val root = parse(data)
        val code = root?.stringOrNull("code") ?: root?.objectOrNull("data")?.stringOrNull("code")
        return VoiceSpeechError.Code(VoiceMakerProblem.of(code.orEmpty()))
    }

    /** The text a recording was written down as. Nothing heard is an empty text. */
    fun transcript(data: ByteArray): String? = parse(data)?.objectOrNull("data")?.stringOrNull("text")

    private fun parse(data: ByteArray): JsonObject? =
        try { VoiceWireJson.parseToJsonElement(data.decodeToString()) as? JsonObject } catch (_: Exception) { null }
}

private fun JsonObject.stringOrNull(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content

private fun JsonObject.booleanOrNull(key: String): Boolean? =
    (this[key] as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull

private fun JsonObject.doubleOrNull(key: String): Double? =
    (this[key] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull

private fun JsonObject.objectOrNull(key: String): JsonObject? = this[key] as? JsonObject

private fun JsonObject.arrayOrNull(key: String): List<JsonElement>? = (this[key] as? JsonArray)?.toList()

/** One short sentence for a maker that did nothing, and who did it instead. */
object VoiceMakerSay {
    fun why(error: Throwable, maker: String): String = when (val speech = error as? VoiceSpeechError) {
        is VoiceSpeechError.Code -> speech.problem.fallback(maker)
        VoiceSpeechError.NeedsUpdate -> localized(R.string.voice_maker_needs_newer_openrho)
        VoiceSpeechError.Broken, null -> localized(R.string.voice_maker_says_no_answer, maker)
    }

    fun reading(error: Throwable, maker: String): String =
        localized(R.string.voice_maker_reads_instead, why(error, maker), ThisDevice.name)

    fun dictation(error: Throwable, maker: String): String =
        localized(R.string.voice_maker_writes_instead, why(error, maker), ThisDevice.name)
}

/** The key a sample plays under: one per maker, model and voice. */
object VoiceMakerSample {
    fun key(maker: String, model: String, voice: String): String = "$maker|$model|$voice"
}

/**
 * The computer's speech calls, made on the person's own keys there. A key never travels to this
 * phone.
 */
data class ComputerSpeechClient(
    val makers: suspend (server: OpenCodeServer) -> VoiceMakersAnswer = { VoiceMakersAnswer.NoAnswer },
    val models: suspend (server: OpenCodeServer, maker: String) -> VoiceMakerModelsAnswer = { _, _ -> VoiceMakerModelsAnswer.NoAnswer },
    val voices: suspend (server: OpenCodeServer, maker: String, model: String?) -> VoiceMakerVoicesAnswer = { _, _, _ -> VoiceMakerVoicesAnswer.NoAnswer },
    val speak: suspend (server: OpenCodeServer, request: VoiceSpeechRequest) -> VoiceSpeechClip = { _, _ -> throw VoiceSpeechError.Broken },
    /** The recording's words; empty when nothing was heard. */
    val transcribe: suspend (server: OpenCodeServer, request: VoiceTranscriptRequest, recording: ByteArray) -> String = { _, _, _ -> "" },
    /** A maker's own free recording of a voice. */
    val sample: suspend (address: String) -> VoiceSpeechClip = { throw VoiceSpeechError.Broken },
    /** One short clip, through the app's own player: a second tap stops it. */
    val play: suspend (clip: VoiceSpeechClip) -> Unit = {},
    val stop: suspend () -> Unit = {},
) {
    companion object Key : DependencyKey<ComputerSpeechClient> {
        override val liveValue: ComputerSpeechClient by lazy { makeLive() }

        /** Answers "no answer", never `unimplemented`. */
        override val testValue: ComputerSpeechClient = ComputerSpeechClient()

        fun makeLive(
            sampleClient: OkHttpClient = OkHttpClient.Builder()
                .connectTimeout(20, TimeUnit.SECONDS)
                .readTimeout(20, TimeUnit.SECONDS)
                .build(),
        ): ComputerSpeechClient {
            fun makeRequest(
                server: OpenCodeServer,
                path: String,
                method: String = "GET",
                query: List<Pair<String, String>> = emptyList(),
                contentType: String? = null,
                accept: String = "application/json",
                body: ByteArray? = null,
            ): Request? {
                val url = dependency(ServerLinkClient).resolve(server).endpoint(path, query) ?: return null
                val builder = Request.Builder().url(url).header("Accept", accept)
                if (body != null) {
                    val media = (contentType ?: "application/json").toMediaType()
                    builder.header("Content-Type", media.toString())
                    builder.method(method, body.toRequestBody(media))
                } else {
                    builder.method(method, null)
                }
                server.authorize(builder)
                return builder.build()
            }

            suspend fun send(request: Request, timeoutSeconds: Long): VoiceHttpResponse =
                dependency(OpenCodeTransport).request.withVoiceTimeout(timeoutSeconds).voiceSend(request)

            suspend fun get(server: OpenCodeServer, path: String, query: List<Pair<String, String>> = emptyList()): Pair<Int, ByteArray>? {
                val request = makeRequest(server, path, query = query) ?: return null
                return try {
                    val response = send(request, 20)
                    response.statusCode to response.body
                } catch (cancellation: CancellationException) {
                    throw cancellation
                } catch (_: Exception) {
                    null
                }
            }

            suspend fun speak(server: OpenCodeServer, speech: VoiceSpeechRequest): VoiceSpeechClip {
                val fields = linkedMapOf<String, JsonElement>(
                    "maker" to JsonPrimitive(speech.maker),
                    "model" to JsonPrimitive(speech.model),
                    "text" to JsonPrimitive(speech.text),
                    "format" to JsonPrimitive(speech.format),
                )
                val voice = speech.voice
                if (!voice.isNullOrEmpty()) fields["voice"] = JsonPrimitive(voice)
                val speed = speech.speed
                if (speed != null) fields["speed"] = JsonPrimitive(speed)
                val instructions = speech.instructions
                if (!instructions.isNullOrEmpty()) fields["instructions"] = JsonPrimitive(instructions)
                val request = makeRequest(
                    server, VoiceMakerWire.speechPath, method = "POST", accept = "text/event-stream",
                    body = JsonObject(fields).encodedBytes(),
                ) ?: throw VoiceSpeechError.NeedsUpdate
                val response = try {
                    send(request, 60)
                } catch (cancellation: CancellationException) {
                    throw cancellation
                } catch (error: Exception) {
                    AppLog.voice.error("Voice maker speech failed: ${error::class.java.simpleName}")
                    throw VoiceSpeechError.Broken
                }
                if (response.statusCode !in 200..299) {
                    AppLog.voice.notice { "Voice maker speech HTTP ${response.statusCode}" }
                    throw VoiceMakerWire.error(response.statusCode, response.body)
                }
                return VoiceMakerWire.clip(response.body).getOrThrow()
            }

            return ComputerSpeechClient(
                makers = makers@{ server ->
                    val answer = get(server, VoiceMakerWire.makersPath) ?: return@makers VoiceMakersAnswer.NoAnswer
                    VoiceMakerWire.makersAnswer(answer.first, answer.second)
                },
                models = models@{ server, maker ->
                    val answer = get(server, VoiceMakerWire.modelsPath(maker)) ?: return@models VoiceMakerModelsAnswer.NoAnswer
                    if (VoiceMakerWire.hasNoRoute(answer.first, answer.second)) return@models VoiceMakerModelsAnswer.NoRoute
                    if (answer.first !in 200..299) return@models VoiceMakerModelsAnswer.NoAnswer
                    VoiceMakerWire.models(answer.second)?.let { VoiceMakerModelsAnswer.Listed(it) } ?: VoiceMakerModelsAnswer.NoAnswer
                },
                voices = { server, maker, model ->
                    val query = if (model.isNullOrEmpty()) emptyList() else listOf("model" to model)
                    val answer = get(server, VoiceMakerWire.voicesPath(maker), query)
                    if (answer == null || answer.first !in 200..299) {
                        VoiceMakerVoicesAnswer.NoAnswer
                    } else {
                        VoiceMakerWire.voices(answer.second)?.let { VoiceMakerVoicesAnswer.Listed(it) } ?: VoiceMakerVoicesAnswer.NoAnswer
                    }
                },
                speak = { server, speech -> speak(server, speech) },
                transcribe = { server, transcript, recording ->
                    val query = mutableListOf("maker" to transcript.maker, "model" to transcript.model)
                    val language = transcript.language
                    if (!language.isNullOrEmpty()) query += "language" to language
                    val request = makeRequest(
                        server, VoiceMakerWire.transcriptionPath, method = "POST", query = query,
                        contentType = transcript.contentType, body = recording,
                    ) ?: throw VoiceSpeechError.NeedsUpdate
                    val response = try {
                        send(request, 30)
                    } catch (cancellation: CancellationException) {
                        throw cancellation
                    } catch (_: Exception) {
                        throw VoiceSpeechError.Broken
                    }
                    if (response.statusCode !in 200..299) throw VoiceMakerWire.error(response.statusCode, response.body)
                    VoiceMakerWire.transcript(response.body) ?: throw VoiceSpeechError.Broken
                },
                sample = { address ->
                    val url = address.toHttpUrlOrNull()
                    if (url == null || url.scheme != "https") throw VoiceSpeechError.Broken
                    val response = try {
                        sampleClient.voiceSend(Request.Builder().url(url).get().build())
                    } catch (cancellation: CancellationException) {
                        throw cancellation
                    } catch (_: Exception) {
                        throw VoiceSpeechError.Broken
                    }
                    if (response.statusCode != 200 || response.body.isEmpty()) throw VoiceSpeechError.Broken
                    VoiceSpeechClip(response.body, "", 0, 1)
                },
                play = { clip -> dependency(VoicePreviewClient).playClip(clip.playable) },
                stop = { dependency(VoicePreviewClient).stopClip() },
            )
        }
    }
}
