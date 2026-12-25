package ai.opencode.feature.settings.phonemodels

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.log.AppLog
import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.shared
import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.system.notifications.NotificationPermissionClient
import ai.opencode.local.ThisPhone
import ai.opencode.phone.ModelDownloads
import ai.opencode.phone.PhoneDownloadGuard
import ai.opencode.phone.PhoneGGUFFile
import ai.opencode.phone.PhoneLibrary
import ai.opencode.phone.PhoneLibraryLiveSession
import ai.opencode.phone.PhoneLibrarySession
import ai.opencode.phone.PhoneModelCard
import ai.opencode.phone.PhoneModelFailure
import ai.opencode.phone.PhoneModelFit
import ai.opencode.phone.PhoneModelHit
import ai.opencode.phone.PhoneModelSearch
import ai.opencode.phone.PhoneModelState
import ai.opencode.phone.PhoneModelVerdict
import ai.opencode.phone.picked
import ai.opencode.phone.verdict
import ai.opencode.phone.voices
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl.Companion.toHttpUrl

/** What fetches a model file while the app is left: [ModelDownloads], or a fake in tests. One at a time. */
interface PhoneModelDownloader {
    /** The `sha256` of the one being fetched. */
    val downloading: StateFlow<String?>

    fun start(card: PhoneModelCard, allowsCellular: Boolean, token: String?)

    suspend fun pause()
}

/** One model the person found, kept from the tap on: the library knows a card only once its download began. */
@Serializable
private data class PhoneFoundModel(val card: PhoneModelCard, val isGated: Boolean)

/**
 * The page's client joined to `:phone`: the app's one library, the found models we keep, the states as they
 * change, and the models waiting for their turn (iOS `PhoneModelsLiveLibrary`; there several download at once).
 */
class PhoneModelsLiveLibrary(
    private val library: PhoneLibrary,
    private val session: PhoneLibrarySession,
    private val downloader: PhoneModelDownloader,
    /** The phone's whole memory, in bytes. */
    private val memory: () -> Long,
    private val inUse: () -> String? = { null },
    private val use: suspend (String?) -> Unit = {},
    private val canRun: () -> Boolean = { true },
    /** The voices the page offers beside the models. */
    private val voices: List<PhoneModelCard> = emptyList(),
    /** Suspends until the app is on screen: Android starts a download only then. */
    private val appIsShown: suspend () -> Unit = {},
    scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
) {
    private data class Load(val card: PhoneModelCard, val allowsCellular: Boolean)

    private val finder = PhoneModelSearch(session)
    private val foundFile = File(library.folder, FOUND_FILE)
    private val found = MutableStateFlow(readFound())
    private val gated = MutableStateFlow(found.value.filter { it.isGated }.map { it.card.repo }.toSet())
    private val waiting = MutableStateFlow<List<Load>>(emptyList())

    /** The library's last word, by card id. Null until every card was asked once. */
    private val known = MutableStateFlow<Map<String, PhoneModelState>?>(null)

    init {
        scope.launch { follow() }
        scope.launch { takeTurns() }
    }

    fun client(): PhoneModelsClient = PhoneModelsClient(
        canRun = canRun,
        catalog = { catalog() },
        states = ::states,
        load = ::load,
        pause = ::pause,
        resume = ::resume,
        delete = ::delete,
        usedBytes = library::usedBytes,
        freeBytes = { session.freeBytes(library.folder) },
        search = ::search,
        details = ::details,
        addFound = ::addFound,
        link = ::link,
        keyCheck = ::keyCheck,
        inUse = inUse,
        use = use,
    )

    // MARK: What the page shows

    fun catalog(): List<PhoneModelOffer> {
        val picked = PhoneModelCard.picked.map { PhoneModelOffer(it, it.verdict(memory()), purpose(it)) }
        val ids = picked.map { it.id }.toSet()
        val models = picked + found.value.filterNot { it.card.id in ids }.map { foundOffer(it.card) }
        val spoken = voices.map { PhoneModelOffer(it, PhoneModelVerdict.Well, localized(R.string.settings_phone_models_line_voice)) }
        // A voice speaks on every phone; the models need the engine that answers.
        return if (canRun()) models + spoken else spoken
    }

    private fun foundOffer(card: PhoneModelCard) =
        PhoneModelOffer(card, card.verdict(memory()), localized(R.string.settings_phone_models_line_found), isFound = true)

    private fun cards(): List<PhoneModelCard> = (PhoneModelCard.picked + voices + found.value.map { it.card }).distinctBy { it.id }

    private fun card(id: String): PhoneModelCard? = cards().firstOrNull { it.id == id }

    // MARK: The states

    fun states(): Flow<PhoneModelStates> =
        combine(known.filterNotNull(), waiting, downloader.downloading) { states, waiting, current ->
            val shown = states.toMutableMap()
            // Asked for: it reads as a download from the tap on, also before Android or its turn lets it begin.
            for (id in waiting.map { it.card.id } + listOfNotNull(current)) {
                val state = states[id] ?: PhoneModelState.None
                if (state is PhoneModelState.Loading || state == PhoneModelState.Checking || state == PhoneModelState.Ready) continue
                val card = waiting.firstOrNull { it.card.id == id }?.card ?: card(id) ?: continue
                shown[id] = PhoneModelState.Loading((state as? PhoneModelState.Paused)?.done ?: 0, card.bytes)
            }
            val first = current?.let(::card)?.name
            PhoneModelStates(shown, if (first == null) emptyMap() else waiting.associate { it.card.id to first })
        }.distinctUntilChanged()

    private suspend fun follow() {
        // After a restart the library knows no found card, and its states speak only of cards it was told about.
        known.value = cards().associate { card ->
            library.path(card)
            card.id to library.state(card)
        }
        library.states().collect { updates -> known.update { it.orEmpty() + updates.associate { one -> one.card.id to one.state } } }
    }

    // MARK: Getting and removing

    /** The next one begins when the one before it is ready, failed or paused. */
    private suspend fun takeTurns() {
        combine(downloader.downloading, waiting) { current, waiting -> waiting.firstOrNull().takeIf { current == null } }
            .distinctUntilChanged()
            .collect { next ->
                if (next == null) return@collect
                appIsShown()
                // Paused or deleted meanwhile.
                if (next !in waiting.value || downloader.downloading.value != null) return@collect
                downloader.start(next.card, next.allowsCellular, token(next.card))
                waiting.update { it - next }
            }
    }

    suspend fun load(card: PhoneModelCard, allowsCellular: Boolean) {
        if (session.isOffline() || (!allowsCellular && session.isCellular())) {
            // Android would hold the job back without a word. The library says what is missing, and the row shows it.
            try {
                library.load(card, allowsCellular, token(card))
            } catch (error: PhoneModelFailure) {
                AppLog.app.notice { "Phone models: download did not start: ${error::class.simpleName}" }
            }
            return
        }
        if (downloader.downloading.value == card.id) return
        waiting.update { list -> list.filterNot { it.card.id == card.id } + Load(card, allowsCellular) }
    }

    suspend fun resume(id: String) {
        load(card(id) ?: return, allowsCellular = false)
    }

    suspend fun pause(id: String) {
        waiting.update { list -> list.filterNot { it.card.id == id } }
        if (downloader.downloading.value == id) downloader.pause()
    }

    suspend fun delete(id: String) {
        val card = card(id) ?: return
        pause(id)
        // The model leaves the memory before its file goes.
        if (inUse() == id) use(null)
        library.delete(card)
        known.update { it?.plus(id to PhoneModelState.None) }
        if (PhoneModelCard.picked.none { it.id == id }) keep(found.value.filterNot { it.card.id == id })
    }

    private fun token(card: PhoneModelCard): String? =
        if (card.repo in gated.value) shared(SharedKeys.huggingFaceAPIKey).value?.ifEmpty { null } else null

    // MARK: Hugging Face

    suspend fun search(words: String): PhoneAnswer<List<PhoneModelHit>, PhoneSearchFailure> = try {
        val hits = finder.search(words)
        gated.update { all -> all + hits.filter { it.isGated }.map { it.repo } }
        PhoneAnswer.Success(hits)
    } catch (error: CancellationException) {
        throw error
    } catch (error: PhoneModelFailure) {
        PhoneAnswer.Failure(
            when (error) {
                PhoneModelFailure.Offline -> PhoneSearchFailure.Offline
                is PhoneModelFailure.Gated -> PhoneSearchFailure.Other(localized(R.string.settings_phone_models_search_gated))
                else -> PhoneSearchFailure.Other(localized(R.string.settings_phone_models_search_failed))
            },
        )
    } catch (_: IllegalArgumentException) { // An answer that isn't the list.
        PhoneAnswer.Failure(PhoneSearchFailure.Other(localized(R.string.settings_phone_models_search_failed)))
    }

    suspend fun details(hit: PhoneModelHit): PhoneAnswer<PhoneModelDetails, PhoneModelFailure> = try {
        val commit = finder.headCommit(hit.repo)
        val files = finder.files(hit.repo, commit).map {
            PhoneModelFile(it.file, it.bytes, it.sha256.lowercase(), PhoneModelFit.verdict(it.bytes, memory()))
        }
        PhoneAnswer.Success(PhoneModelDetails(hit.repo, commit, hit.isGated, files))
    } catch (error: CancellationException) {
        throw error
    } catch (error: PhoneModelFailure) {
        if (error is PhoneModelFailure.Gated) gated.update { it + hit.repo }
        // The library's own sentences are for a log: the page says its own.
        PhoneAnswer.Failure(if (error is PhoneModelFailure.Other) filesFailed() else error)
    } catch (_: IllegalArgumentException) {
        PhoneAnswer.Failure(filesFailed())
    }

    private fun filesFailed() = PhoneModelFailure.Other(localized(R.string.settings_phone_models_files_failed))

    suspend fun addFound(hit: PhoneModelHit, file: PhoneModelFile, commit: String): PhoneAnswer<PhoneModelOffer, PhoneModelFailure> {
        if (file.sha256.isEmpty()) {
            return PhoneAnswer.Failure(PhoneModelFailure.Other(localized(R.string.settings_phone_models_no_check_value)))
        }
        if (commit.isEmpty() || commit == "main") {
            return PhoneAnswer.Failure(PhoneModelFailure.Other(localized(R.string.settings_phone_models_no_version)))
        }
        catalog().firstOrNull { it.id == file.sha256 }?.let { return PhoneAnswer.Success(it) }
        val card = finder.card(
            repo = hit.repo,
            commit = commit,
            file = PhoneGGUFFile(file.name, file.bytes, file.sha256),
            name = phoneModelName(hit.repo),
            // The repo's owner is the only maker the website tells us. The rest is left empty, never guessed.
            maker = hit.repo.substringBefore('/'),
            country = "",
            licence = "",
        )
        if (hit.isGated) gated.update { it + hit.repo }
        return try {
            keep(found.value + PhoneFoundModel(card, hit.isGated))
            PhoneAnswer.Success(foundOffer(card))
        } catch (error: IOException) {
            AppLog.app.error { "Phone models: found card not saved: ${error::class.simpleName}" }
            PhoneAnswer.Failure(PhoneModelFailure.Other(localized(R.string.settings_phone_models_add_failed)))
        }
    }

    suspend fun keyCheck(): PhoneKeyCheck {
        val key = shared(SharedKeys.huggingFaceAPIKey).value?.ifEmpty { null } ?: return PhoneKeyCheck.NoKey
        if (session.isOffline()) return PhoneKeyCheck.Offline
        return try {
            val request = PhoneDownloadGuard.request("https://huggingface.co/api/whoami-v2".toHttpUrl(), null, key)
            when (val status = session.perform(request, null, allowsCellular = true).status) {
                200 -> PhoneKeyCheck.Works
                401 -> PhoneKeyCheck.WrongKey
                else -> PhoneKeyCheck.Other(localized(R.string.settings_phone_models_key_status, status))
            }
        } catch (error: CancellationException) {
            throw error
        } catch (_: IOException) {
            PhoneKeyCheck.Offline
        } catch (_: PhoneModelFailure) {
            PhoneKeyCheck.Other(localized(R.string.settings_phone_models_key_failed))
        }
    }

    suspend fun link(): PhoneLink = when {
        session.isOffline() -> PhoneLink.Offline
        session.isCellular() -> PhoneLink.Mobile
        else -> PhoneLink.WiFi
    }

    // MARK: The found cards we keep

    private fun readFound(): List<PhoneFoundModel> = try {
        if (foundFile.isFile) Json.decodeFromString(foundFile.readText()) else emptyList()
    } catch (error: Exception) {
        AppLog.app.error { "Phone models: found cards not read: ${error::class.simpleName}" }
        emptyList()
    }

    private suspend fun keep(models: List<PhoneFoundModel>) = withContext(Dispatchers.IO) {
        if (models.isEmpty()) {
            foundFile.delete()
        } else {
            library.folder.mkdirs()
            val draft = File(library.folder, "$FOUND_FILE.new")
            draft.writeText(Json.encodeToString(models))
            if (!draft.renameTo(foundFile)) throw IOException("rename")
        }
        found.value = models
    }

    companion object {
        /** The small file beside the models that keeps the found cards. */
        const val FOUND_FILE = "found.json"

        /** One plain line for each model we offer, true and modest. */
        private val lines = mapOf(
            "Qwen3.5 4B" to R.string.settings_phone_models_line_code,
            "Ministral 3 3B" to R.string.settings_phone_models_line_questions_code,
            "Gemma 4 E2B" to R.string.settings_phone_models_line_short_writing,
            "Granite 4.2 3B" to R.string.settings_phone_models_line_questions_notes,
            "SmolLM3 3B" to R.string.settings_phone_models_line_questions_writing,
            "Phi-4 mini" to R.string.settings_phone_models_line_questions_notes,
            "Qwen3.5 2B" to R.string.settings_phone_models_line_short,
            "Qwen3.5 0.8B" to R.string.settings_phone_models_line_quick,
        )

        fun purpose(card: PhoneModelCard): String =
            localized(lines[card.name] ?: R.string.settings_phone_models_line_found)

        val shared: PhoneModelsLiveLibrary by lazy {
            val context = dependency(AppContext)
            val phone = dependency(ThisPhone)
            val session = PhoneLibraryLiveSession(context, phone.library.folder)
            PhoneModelsLiveLibrary(
                library = phone.library,
                session = session,
                downloader = LiveDownloader(phone),
                memory = session::totalMemoryBytes,
                inUse = { phone.inUse },
                use = phone::use,
                canRun = { phone.canRun },
                voices = PhoneModelCard.voices,
                appIsShown = { ProcessLifecycleOwner.get().lifecycle.currentStateFlow.first { it.isAtLeast(Lifecycle.State.STARTED) } },
            )
        }
    }

    private class LiveDownloader(private val phone: ThisPhone) : PhoneModelDownloader {
        private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

        override val downloading = ModelDownloads.downloading

        override fun start(card: PhoneModelCard, allowsCellular: Boolean, token: String?) {
            // The phone joins the server list when this model is ready.
            phone.start()
            ModelDownloads.start(dependency(AppContext), card, allowsCellular, token, phone.library)
            // Asked once, for the progress outside the app. A no doesn't stop the download.
            scope.launch { dependency(NotificationPermissionClient).request() }
        }

        override suspend fun pause() {
            val done = CompletableDeferred<Unit>()
            ModelDownloads.pause(dependency(AppContext)) { done.complete(Unit) }
            done.await()
        }
    }
}
