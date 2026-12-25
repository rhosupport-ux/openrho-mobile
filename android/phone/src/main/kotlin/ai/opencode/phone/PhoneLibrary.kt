package ai.opencode.phone

import ai.opencode.core.log.AppLog
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.io.RandomAccessFile
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl

/** One change of one model's state, for a screen that watches [PhoneLibrary.states]. */
data class PhoneModelUpdate(val card: PhoneModelCard, val state: PhoneModelState)

/**
 * Fetches, checks, keeps and deletes model files in one folder that two of our apps may share.
 *
 * The folder holds `<sha256>/model.gguf` and `about.json` for a model of one file that is ready, and
 * `<sha256>/<path>` for every file of a model of several files. While it is fetched, `<sha256>.part/` holds
 * numbered pieces: in the part folder itself for a model of one file, and in one hidden sub-folder per file for a
 * model of several. A finished piece is kept, so a pause or a restart of the app continues from what is on disk.
 * No file locks are used: a small `loading.json` says who is fetching and since when, and is ignored after
 * fifteen minutes without change.
 *
 * Pass the app's package name as [who] so two instances of the same app do not refuse each other.
 */
class PhoneLibrary(
    val folder: File,
    private val session: PhoneLibrarySession,
    pieceBytes: Long = defaultPieceBytes,
    private val who: String = DEFAULT_WHO,
) : AutoCloseable {
    companion object {
        /** A piece of a model file. 64 MB. */
        const val defaultPieceBytes: Long = 64L * 1024 * 1024

        /** Room kept free beside a model while it is fetched and joined. 500 MB. */
        const val spareBytes: Long = 500L * 1024 * 1024

        /** How long another app's note counts before it is ignored. Fifteen minutes. */
        const val claimSeconds: Double = 15.0 * 60

        /**
         * How many pieces of a file behind a sign-in are asked for at the same time: their addresses run out,
         * so they are fetched just before use. A free file's pieces are all handed over at once.
         */
        const val atOnceSignedIn: Int = 3

        const val DEFAULT_WHO: String = "phone-library"

        /** The mark beside a joined file that says it was checked. It goes before the model folder is moved into place. */
        private const val checkedName: String = "checked"
    }

    private val pieceBytes: Long = maxOf(1L, pieceBytes)
    private val mutex = Mutex()
    private val current = mutableMapOf<String, PhoneModelState>()
    private val cards = mutableMapOf<String, PhoneModelCard>()
    private val loads = mutableMapOf<String, Deferred<Unit>>()
    private val paused = mutableSetOf<String>()
    private val stopping = mutableSetOf<String>()
    private var version = 0L
    private val changes = MutableSharedFlow<Pair<Long, List<PhoneModelUpdate>>>(
        replay = 1,
        extraBufferCapacity = 63,
        onBufferOverflow = BufferOverflow.DROP_OLDEST,
    )
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    // MARK: - What is on the phone

    suspend fun state(card: PhoneModelCard): PhoneModelState = mutex.withLock { stateLocked(card) }

    /** Every state change of the models we offer, newest last. The first answer is the state right now. */
    fun states(): Flow<List<PhoneModelUpdate>> = flow {
        val start = mutex.withLock { version to snapshotLocked() }
        emit(start.second)
        emitAll(changes.filter { it.first > start.first }.map { it.second })
    }

    /** The model file, only when it is ready. Null for a model of several files: use [folder] and its paths. */
    suspend fun path(card: PhoneModelCard): File? {
        remember(card)
        if (!card.files.isNullOrEmpty()) return null
        val model = modelFile(card.sha256)
        return if (model.isFile) model else null
    }

    /** The model's folder, only when every file of it is there with its size. */
    suspend fun folder(card: PhoneModelCard): File? {
        remember(card)
        val ready = readyFolder(card.sha256)
        val files = card.files
        if (!files.isNullOrEmpty()) {
            for (file in files) {
                val path = File(ready, file.path)
                if (!path.isFile || fileSize(path) != file.bytes) return null
            }
            return ready
        }
        val model = File(ready, "model.gguf")
        return if (model.isFile) ready else null
    }

    /** Every model whose files are all here and checked. */
    suspend fun ready(): List<PhoneModelCard> = snapshot().filter { it.state == PhoneModelState.Ready }.map { it.card }

    /** The models that can answer in a chat now. A model of several files is a voice or an ear: it is no chat model. */
    suspend fun chatModels(): List<PhoneModelCard> = ready().filter { it.files.isNullOrEmpty() }

    /** Everything the models take in the folder, in bytes. */
    suspend fun usedBytes(): Long = withContext(Dispatchers.IO) { sizeOfItem(folder) }

    // MARK: - Getting and removing

    /** Fetches what is missing and makes the model ready. Pieces already on disk are not fetched again. */
    suspend fun load(card: PhoneModelCard, allowsCellular: Boolean = false, token: String? = null) {
        val sha = card.sha256.lowercase()
        remember(card)
        val deferred = mutex.withLock {
            val existing = loads[sha]
            if (existing != null) {
                existing
            } else {
                paused.remove(sha)
                stopping.remove(sha)
                scope.async(start = CoroutineStart.LAZY) { run(card, allowsCellular, token) }.also { loads[sha] = it }
            }
        }
        deferred.start()
        try {
            deferred.await()
        } catch (error: CancellationException) {
            if (isPausedOrStopping(sha)) return
            throw error
        } catch (error: Throwable) {
            mutex.withLock { if (loads[sha] === deferred) loads.remove(sha) }
            if (isPausedOrStopping(sha)) return
            throw error
        }
        mutex.withLock { if (loads[sha] === deferred) loads.remove(sha) }
    }

    /** Stops the fetch and keeps the finished pieces. What was in flight is fetched again on resume. */
    suspend fun pause(card: PhoneModelCard) {
        val sha = card.sha256.lowercase()
        remember(card)
        val checking = mutex.withLock { current[sha] == PhoneModelState.Checking }
        if (checking) {
            // Everything is here and being checked: a few seconds, and nothing left to stop.
            val checkingJob = mutex.withLock { loads[sha] }
            runCatching { checkingJob?.join() }
            return
        }
        val jobAndWasLoading = mutex.withLock {
            paused.add(sha)
            val job = loads.remove(sha)
            job to (job != null)
        }
        val (job, wasLoading) = jobAndWasLoading
        if (job != null) {
            job.cancel()
            runCatching { session.cancelDownloads(partFolder(sha)) }
            runCatching { job.join() }
        }
        val done = doneBytes(card)
        broadcast {
            if (current[sha] != PhoneModelState.Ready && (wasLoading || done > 0)) {
                current[sha] = PhoneModelState.Paused(done, card.bytes)
            }
        }
        AppLog.network.notice { "Model download ${sha.take(8)} paused at $done of ${card.bytes}" }
    }

    /** Goes on with what is missing. */
    suspend fun resume(card: PhoneModelCard, allowsCellular: Boolean = false, token: String? = null) {
        paused.remove(card.sha256.lowercase())
        load(card, allowsCellular = allowsCellular, token = token)
    }

    /** Removes the model and its pieces, and frees the space. */
    suspend fun delete(card: PhoneModelCard) {
        val sha = card.sha256.lowercase()
        remember(card)
        val job = mutex.withLock {
            paused.remove(sha)
            stopping.add(sha)
            loads.remove(sha)
        }
        try {
            if (job != null) {
                job.cancel()
                runCatching { session.cancelDownloads(partFolder(sha)) }
                runCatching { job.join() }
            }
            readyFolder(sha).deleteRecursively()
            partFolder(sha).deleteRecursively()
            broadcast { current[sha] = PhoneModelState.None }
        } finally {
            withContext(NonCancellable) { mutex.withLock { stopping.remove(sha) } }
        }
    }

    override fun close() {
        scope.cancel()
    }

    // MARK: - The fetch

    private suspend fun run(card: PhoneModelCard, allowsCellular: Boolean, token: String?) {
        val sha = card.sha256.lowercase()
        // A card whose list does not add up is refused before anything is asked of the network.
        card.refusal()?.let { throw fail(card, it) }
        if (folderIsReady(card, readyFolder(sha))) {
            setState(PhoneModelState.Ready, card)
            return
        }
        AppLog.network.info { "Model download ${sha.take(8)} started, ${card.bytes} bytes" }
        if (!allowsCellular && session.isCellular()) throw fail(card, PhoneModelFailure.NeedsWiFi)
        if (session.isOffline()) throw fail(card, PhoneModelFailure.Offline)
        try {
            makeFolder()
        } catch (_: IOException) {
            throw fail(card, PhoneModelFailure.Other("The folder for models could not be made."))
        }
        val free = runCatching { session.freeBytes(folder) }.getOrDefault(0L)
        // What is already here takes no more room. Joining needs no second copy: each piece goes as soon as it is
        // written, so there is only ever one piece twice, and the spare room holds that.
        val needed = added(maxOf(0L, card.bytes - doneBytes(card)), spareBytes)
        if (free < needed) throw fail(card, PhoneModelFailure.NoSpace(needed = needed, free = free))
        val part = partFolder(sha)
        try {
            prepare(part)
            claim(part)
            // The whole card, so a restart or our other app knows what this is, half fetched or ready.
            writeAbout(part, card)
            performLoad(card, part, allowsCellular, token)
            releaseClaim(part)
        } catch (_: PhoneClaimRefused) {
            throw PhoneModelFailure.Other("Another app is getting this model.")
        } catch (error: Throwable) {
            releaseClaim(part)
            if (isPaused(sha)) {
                setState(PhoneModelState.Paused(doneBytes(card), card.bytes), card)
                throw CancellationException("paused")
            }
            if (isStopping(sha)) throw CancellationException("deleted")
            val failure = PhoneLibraryHTTP.mapped(error)
            AppLog.network.error { "Model download ${sha.take(8)} failed: ${failure::class.simpleName}" }
            setState(PhoneModelState.Failed(failure), card)
            throw failure
        }
    }

    private suspend fun fail(card: PhoneModelCard, failure: PhoneModelFailure): PhoneModelFailure {
        AppLog.network.error { "Model download ${card.sha256.take(8)} failed: ${failure::class.simpleName}" }
        setState(PhoneModelState.Failed(failure), card)
        return failure
    }

    private suspend fun performLoad(
        card: PhoneModelCard,
        part: File,
        allowsCellular: Boolean,
        token: String?,
    ) {
        val places = places(card, part)
        val missing = mutableListOf<PieceJob>()
        var done = 0L
        val toJoin = mutableListOf<FilePlace>()
        for (place in places) {
            val file = place.file
            if (place.mark) place.folder.mkdirs()
            val joined = File(place.folder, "model.gguf")
            var joinedSize = fileSize(joined)
            if (place.mark && joinedSize == 0L && !joined.exists()) {
                // An app that was ended while the files were being put at their paths left this one there already.
                val arranged = File(part, file.path)
                if (fileSize(arranged) == file.bytes && arranged.renameTo(joined)) {
                    joinedSize = file.bytes
                }
            }
            if (joinedSize == file.bytes) {
                // Joined already. It is read again only when it was not marked as checked.
                if (place.mark && File(place.folder, checkedName).isFile) {
                    done += file.bytes
                    continue
                }
                done += file.bytes
                toJoin.add(place)
                continue
            }
            val pieces = joinedPieces(place.folder, pieceBytes, file.bytes)
            done += minOf(file.bytes, pieces.toLong() * pieceBytes)
            val count = pieceCount(file.bytes)
            for (index in pieces until count) {
                val destination = File(place.folder, pieceName(index))
                val expected = pieceLength(index, file.bytes)
                val have = fileSize(destination)
                if (have == expected) {
                    done += expected
                    continue
                }
                if (have != 0L) destination.delete()
                missing.add(PieceJob(index, file, destination, range(index, file.bytes), expected))
            }
            toJoin.add(place)
        }
        // Every missing piece of every file goes to the session in one call, so a free download hands them all over
        // at once.
        setState(PhoneModelState.Loading(done, card.bytes), card)
        if (missing.isNotEmpty()) fetch(missing, card, part, allowsCellular, token)
        setState(PhoneModelState.Checking, card)
        for (place in toJoin) {
            val count = pieceCount(place.file.bytes)
            // Seconds of reading and writing: not on the lock, or a chat asking for its model would wait for it.
            val hash = withContext(Dispatchers.IO) { join(place.folder, count, pieceBytes, place.file.bytes) }
            if (!hash.equals(place.file.sha256, ignoreCase = true)) {
                // Only this file is thrown away. The files before it stay checked, and the next try fetches only it.
                place.folder.deleteRecursively()
                throw PhoneModelFailure.WrongFile
            }
            if (place.mark) File(place.folder, checkedName).writeBytes(ByteArray(0))
        }
        File(part, "loading.json").delete()
        moveIntoPlace(card, part, places)
        AppLog.network.info { "Model ${card.sha256.take(8)} ready" }
        setState(PhoneModelState.Ready, card)
    }

    private suspend fun fetch(
        jobs: List<PieceJob>,
        card: PhoneModelCard,
        part: File,
        allowsCellular: Boolean,
        token: String?,
    ) {
        val width = if (token == null) jobs.size else atOnceSignedIn
        val workers = minOf(width, jobs.size)
        coroutineScope {
            val next = AtomicInteger(0)
            repeat(workers) {
                launch {
                    while (true) {
                        val index = next.getAndIncrement()
                        if (index >= jobs.size) break
                        downloadPiece(jobs[index], card, token, session, allowsCellular)
                        runCatching { writeClaim(part) }
                        setState(PhoneModelState.Loading(doneBytes(card), card.bytes), card)
                    }
                }
            }
        }
    }

    /**
     * Asks the website where the file is, then fetches one piece from the file host. The sign-in secret goes to
     * huggingface.co only, never to the file host it points at.
     */
    private suspend fun downloadPiece(
        job: PieceJob,
        card: PhoneModelCard,
        token: String?,
        session: PhoneLibrarySession,
        allowsCellular: Boolean,
    ) {
        val repo = job.file.repo ?: card.repo
        val resolve = resolveURL(card, job.file)
        // Without a secret the website's redirect may be followed, so every piece gets a fresh address.
        val base = if (token == null) {
            resolve
        } else {
            signedAddress(resolve, repo, token, session, allowsCellular)
        }
        currentCoroutineContext().ensureActive()
        val result = session.perform(PhoneDownloadGuard.request(base, job.range, token), job.destination, allowsCellular)
        val failure = PhoneLibraryHTTP.failure(result, repo)
        if (failure != null) {
            job.destination.delete()
            throw failure
        }
        if (fileSize(job.destination) != job.expected) {
            job.destination.delete()
            throw PhoneModelFailure.Other("A piece of the file came back the wrong size.")
        }
    }

    /** Where the file host keeps a file behind a sign-in. Only this question carries the secret. */
    private suspend fun signedAddress(
        resolve: HttpUrl,
        repo: String,
        token: String?,
        session: PhoneLibrarySession,
        allowsCellular: Boolean,
    ): HttpUrl {
        val head = session.perform(PhoneDownloadGuard.request(resolve, "bytes=0-0", token), null, allowsCellular)
        PhoneLibraryHTTP.failure(head, repo)?.let { throw it }
        if (head.status == 200 || head.status == 206) return head.url
        val location = head.header("location")
            ?: throw PhoneModelFailure.Other("The website did not say where the file is.")
        return resolve.resolve(location)
            ?: throw PhoneModelFailure.Other("The website did not say where the file is.")
    }

    // MARK: - The folder

    private fun makeFolder() {
        if (!folder.isDirectory && !folder.mkdirs() && !folder.isDirectory) {
            throw IOException("The models folder could not be made.")
        }
    }

    private fun prepare(part: File) {
        makeFolder()
        if (!part.isDirectory && !part.mkdirs() && !part.isDirectory) {
            throw IOException("The part folder could not be made.")
        }
    }

    private fun claim(part: File) {
        val note = File(part, "loading.json")
        if (note.isFile) {
            val other = runCatching { json.decodeFromString(PhoneModelClaim.serializer(), note.readText()) }.getOrNull()
            if (other != null && other.who != who && nowSeconds() - other.since < claimSeconds) throw PhoneClaimRefused()
        }
        writeClaim(part)
    }

    private fun writeClaim(part: File) {
        val claim = PhoneModelClaim(who = who, since = nowSeconds())
        writeAtomically(File(part, "loading.json"), json.encodeToString(PhoneModelClaim.serializer(), claim))
    }

    private fun releaseClaim(part: File) {
        File(part, "loading.json").delete()
    }

    private fun writeAbout(part: File, card: PhoneModelCard) {
        writeAtomically(File(part, "about.json"), json.encodeToString(PhoneModelCard.serializer(), card))
    }

    private fun writeAtomically(target: File, text: String) {
        val temp = File(target.parentFile, target.name + ".tmp")
        temp.writeText(text)
        if (!temp.renameTo(target)) {
            target.writeText(text)
            temp.delete()
        }
    }

    private fun stateLocked(card: PhoneModelCard): PhoneModelState {
        val sha = card.sha256.lowercase()
        // The files on disk are the truth about being ready: our other app may have finished the model.
        if (folderIsReady(card, readyFolder(sha))) {
            current[sha] = PhoneModelState.Ready
            return PhoneModelState.Ready
        }
        val known = current[sha]
        if (known != null) {
            if (known == PhoneModelState.Ready) {
                // The other app removed a file of it. Say so at once instead of pointing at a model that is gone.
                current[sha] = PhoneModelState.None
                return PhoneModelState.None
            }
            return known
        }
        return diskStateLocked(card)
    }

    private fun diskStateLocked(card: PhoneModelCard): PhoneModelState {
        if (folderIsReady(card, readyFolder(card.sha256))) return PhoneModelState.Ready
        val done = doneBytes(card)
        if (done > 0) return PhoneModelState.Paused(done, card.bytes)
        return PhoneModelState.None
    }

    private suspend fun setState(state: PhoneModelState, card: PhoneModelCard) {
        broadcast { current[card.sha256.lowercase()] = state }
    }

    private suspend fun broadcast(mutate: () -> Unit) {
        val (next, updates) = mutex.withLock {
            mutate()
            version += 1
            version to snapshotLocked()
        }
        changes.tryEmit(next to updates)
    }

    private suspend fun snapshot(): List<PhoneModelUpdate> = mutex.withLock { snapshotLocked() }

    private fun snapshotLocked(): List<PhoneModelUpdate> {
        val list = pickedPhoneModelCards.toMutableList()
        val seen = list.mapTo(mutableSetOf()) { it.sha256.lowercase() }
        for (card in cardsOnDisk()) {
            if (cards[card.sha256.lowercase()] == null) cards[card.sha256.lowercase()] = card
        }
        for ((sha, card) in cards.entries.sortedBy { it.value.name }) {
            if (seen.add(sha)) list.add(card)
        }
        return list.map { PhoneModelUpdate(it, stateLocked(it)) }
    }

    /** Models in the folder, by the `about.json` beside them. A folder whose name is not its card's hash is not ours. */
    private fun cardsOnDisk(): List<PhoneModelCard> {
        val names = folder.list() ?: return emptyList()
        return names.mapNotNull { name ->
            val about = File(File(folder, name), "about.json")
            if (!about.isFile) return@mapNotNull null
            val card = runCatching { json.decodeFromString(PhoneModelCard.serializer(), about.readText()) }.getOrNull()
                ?: return@mapNotNull null
            val sha = card.sha256.lowercase()
            if (name != sha && name != "$sha.part") return@mapNotNull null
            card
        }
    }

    private suspend fun remember(card: PhoneModelCard) {
        mutex.withLock { cards[card.sha256.lowercase()] = card }
    }

    private suspend fun isPaused(sha: String): Boolean = mutex.withLock { sha in paused }

    private suspend fun isStopping(sha: String): Boolean = mutex.withLock { sha in stopping }

    private suspend fun isPausedOrStopping(sha: String): Boolean = mutex.withLock { sha in paused || sha in stopping }

    private fun readyFolder(sha: String): File = File(folder, sha.lowercase())

    private fun partFolder(sha: String): File = File(folder, sha.lowercase() + ".part")

    private fun modelFile(sha: String): File = File(readyFolder(sha), "model.gguf")

    private fun pieceCount(total: Long): Int = ((total + pieceBytes - 1) / pieceBytes).toInt()

    private fun pieceLength(index: Int, total: Long): Long {
        val start = index.toLong() * pieceBytes
        return minOf(pieceBytes, total - start)
    }

    private fun range(index: Int, total: Long): String {
        val start = index.toLong() * pieceBytes
        val end = start + pieceLength(index, total) - 1
        return "bytes=$start-$end"
    }

    /**
     * Bytes of the card that are on disk: whole pieces of every file, and the whole pieces of a file that was being
     * joined when the app ended. The progress of the whole card is one sum.
     */
    private fun doneBytes(card: PhoneModelCard): Long {
        val part = partFolder(card.sha256)
        val files = card.files
        if (files.isNullOrEmpty()) return partBytes(part, pieceBytes, card.bytes)
        var total = 0L
        for ((index, file) in files.withIndex()) {
            total = added(total, partBytes(File(part, fileFolder(index)), pieceBytes, file.bytes))
        }
        return total
    }

    /** Whole bytes on disk in one file's part folder: finished pieces, and the whole pieces of a file being joined. */
    private fun partBytes(part: File, pieceBytes: Long, total: Long): Long {
        val names = part.list() ?: return 0
        var done = 0L
        for (name in names) {
            if (name.isNotEmpty() && name.all { it.isDigit() }) done += fileSize(File(part, name))
        }
        val model = minOf(fileSize(File(part, "model.gguf")), total)
        return done + if (model >= total) total else model / pieceBytes * pieceBytes
    }

    /** A sum that stops at the largest number instead of wrapping. */
    private fun added(a: Long, b: Long): Long = try {
        Math.addExact(a, b)
    } catch (_: ArithmeticException) {
        Long.MAX_VALUE
    }

    /** Where one file of a model of several files keeps its pieces and its joined self. */
    private fun fileFolder(index: Int): String = String.format(Locale.ROOT, ".f%05d", index)

    private fun pieceName(index: Int): String = String.format(Locale.ROOT, "%05d", index)

    private fun fileSize(file: File): Long = if (file.isFile) file.length() else 0L

    private fun sizeOfItem(file: File): Long {
        if (!file.exists()) return 0
        if (file.isFile) return file.length()
        return file.listFiles()?.sumOf { sizeOfItem(it) } ?: 0L
    }

    /**
     * How many pieces already stand in the joined file. A piece is removed only after all of it was written, so
     * what is there in full can be trusted; the hash at the end is over every byte anyway.
     */
    private fun joinedPieces(part: File, pieceBytes: Long, total: Long): Int {
        val size = fileSize(File(part, "model.gguf"))
        return if (size >= total) ((total + pieceBytes - 1) / pieceBytes).toInt() else (size / pieceBytes).toInt()
    }

    /**
     * Appends the pieces into one file, hashing as it goes, and removes each piece after it is written, so a
     * model never needs its own size twice. Goes on where an app that was ended in the middle stopped.
     */
    private fun join(part: File, count: Int, pieceBytes: Long, total: Long): String {
        val model = File(part, "model.gguf")
        if (!model.exists() && !model.createNewFile()) {
            throw PhoneModelFailure.Other("The file could not be written.")
        }
        val joined = joinedPieces(part, pieceBytes, total)
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(1 shl 20)
        RandomAccessFile(model, "rw").use { out ->
            out.setLength(minOf(total, joined * pieceBytes))
            out.seek(0)
            var remaining = minOf(total, joined * pieceBytes)
            while (remaining > 0) {
                val read = out.read(buffer, 0, minOf(buffer.size.toLong(), remaining).toInt())
                if (read < 0) break
                digest.update(buffer, 0, read)
                remaining -= read
            }
            out.seek(out.length())
            for (index in joined until count) {
                val piece = File(part, pieceName(index))
                FileInputStream(piece).use { input ->
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        digest.update(buffer, 0, read)
                        out.write(buffer, 0, read)
                    }
                }
                piece.delete()
            }
        }
        return digest.digest().joinToString("") { (it.toInt() and 0xff).toString(16).padStart(2, '0') }
    }

    private fun resolveURL(card: PhoneModelCard, file: PhoneModelFile): HttpUrl {
        val builder = HttpUrl.Builder().scheme("https").host("huggingface.co")
        for (part in (file.repo ?: card.repo).split("/")) builder.addPathSegment(part)
        builder.addPathSegment("resolve")
        builder.addPathSegment(file.commit ?: card.commit)
        for (part in (file.from ?: file.path).split("/")) builder.addPathSegment(part)
        return builder.build()
    }

    /** Every file of the card is in this folder with its size. For a model of one file, the one file is model.gguf. */
    private fun folderIsReady(card: PhoneModelCard, folder: File): Boolean {
        val files = card.files
        if (!files.isNullOrEmpty()) {
            for (file in files) {
                val path = File(folder, file.path)
                if (!path.isFile || fileSize(path) != file.bytes) return false
            }
            return true
        }
        return File(folder, "model.gguf").isFile
    }

    /**
     * Where each file of the card is fetched and joined: the part folder itself for a model of one file, as before,
     * and one hidden sub-folder per file for a model of several files.
     */
    private fun places(card: PhoneModelCard, part: File): List<FilePlace> {
        val files = card.files
        if (!files.isNullOrEmpty()) {
            return files.mapIndexed { index, file ->
                FilePlace(file = file, folder = File(part, fileFolder(index)), mark = true)
            }
        }
        val file = PhoneModelFile(path = card.file, bytes = card.bytes, sha256 = card.sha256)
        return listOf(FilePlace(file = file, folder = part, mark = false))
    }

    /**
     * Puts every file at its path inside the part folder, then moves the whole folder into place in one step, so a
     * model folder never appears half written.
     */
    private fun moveIntoPlace(card: PhoneModelCard, part: File, places: List<FilePlace>) {
        val ready = readyFolder(card.sha256)
        if (folderIsReady(card, ready)) {
            // The other app finished first; its files were checked before they were moved into place.
            part.deleteRecursively()
            return
        }
        if (!card.files.isNullOrEmpty()) {
            for (place in places) {
                val joined = File(place.folder, "model.gguf")
                val destination = File(part, place.file.path)
                if (joined.isFile) {
                    if (destination.exists()) destination.deleteRecursively()
                    destination.parentFile?.mkdirs()
                    if (!joined.renameTo(destination)) {
                        throw PhoneModelFailure.Other("The file could not be moved into place.")
                    }
                }
                // The per-file folder holds our pieces and our mark only. A model folder holds its files only.
                place.folder.deleteRecursively()
            }
        }
        if (ready.exists()) {
            // A folder that is there but not complete is not a model: replace it.
            ready.deleteRecursively()
        }
        if (!part.renameTo(ready)) throw PhoneModelFailure.Other("The file could not be moved into place.")
    }

    private fun nowSeconds(): Double = System.currentTimeMillis() / 1000.0
}

/** One piece to fetch: which file it belongs to, where it goes, which bytes, and how many bytes it must be. */
private data class PieceJob(
    val index: Int,
    val file: PhoneModelFile,
    val destination: File,
    val range: String,
    val expected: Long,
)

/** Where one file of a card is fetched and joined, and whether its checked mark is kept beside it. */
private data class FilePlace(
    val file: PhoneModelFile,
    val folder: File,
    val mark: Boolean,
)

/** The note in the part folder: who is fetching, and since when. */
@Serializable
internal data class PhoneModelClaim(val who: String, val since: Double)

/** Another app of ours is fetching this file right now. Not a failure of the download. */
internal class PhoneClaimRefused : Exception()
