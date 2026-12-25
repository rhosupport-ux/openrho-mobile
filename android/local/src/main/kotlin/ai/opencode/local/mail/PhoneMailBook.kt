package ai.opencode.local.mail

import ai.opencode.core.sharing.SharedKey
import ai.opencode.core.sharing.shared
import ai.opencode.core.strings.localized
import ai.opencode.core.ui.ThisDevice
import ai.opencode.local.R
import java.io.File
import java.io.IOException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.UUID
import javax.net.ssl.SSLException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** A mailbox the person added. Its password is in the keychain, never here. */
@Serializable
data class PhoneMailbox(
    val id: String,
    val address: String,
    val host: String,
    val port: Int = MailMaker.PORT,
    val validity: Long = 0,
    /** The number of the newest mail read here. Null before the first look. */
    val last: Long? = null,
    /** Why the last look didn't work, in the person's words. */
    val problem: String? = null,
)

/** A mail that came in. A stranger wrote [sender] and [subject]; [line] is the model's, never the mail's. */
@Serializable
data class PhoneMailItem(
    val box: String,
    val id: String,
    val sender: String,
    val address: String,
    val subject: String,
    /** Seconds since 1970. */
    val at: Long,
    /** Kept only until the model has read it. */
    val words: String? = null,
    /** Null until a model has sorted it. */
    val matters: Boolean? = null,
    val line: String? = null,
    /** The person knows of it: from a notice, or because it was there when the mailbox was added. */
    val told: Boolean = false,
    /** Counted in a notice about mail nobody has sorted yet. */
    val counted: Boolean = false,
    /** How often the model was asked about it, kept in the file: the mail it fails on or runs out of time on sinks, it does not stay first. */
    val tries: Int = 0,
)

@Serializable
data class PhoneMail(
    val boxes: List<PhoneMailbox> = emptyList(),
    /** The newest first. */
    val items: List<PhoneMailItem> = emptyList(),
    val byItself: Boolean = false,
    /** Seconds since 1970. */
    val checkedAt: Long? = null,
)

/** What a notice says after a check. */
data class PhoneMailNews(val matter: List<PhoneMailItem>, val unsorted: Int) {
    val isEmpty: Boolean get() = matter.isEmpty() && unsorted == 0
}

class PhoneMailProblem(val words: String) : Exception(words)

/**
 * The mail check on the phone (iOS `PhoneMailBook`): fetches what came in and lets the model on the
 * phone sort it. Nothing goes to us or to a computer, and nothing changes in the mailbox.
 */
class PhoneMailBook(
    private val file: File,
    private val passwords: PhoneMailPasswords = PhoneMailPasswords(),
    private val open: (String, Int) -> MailReader = MailReader::secure,
    /** The model's answer to one mail; null when the phone has no model. */
    private val judge: suspend (String) -> String?,
    /** After a check, so a model read into memory for it can go. */
    private val rest: suspend () -> Unit = {},
    private val now: () -> Long = { System.currentTimeMillis() / 1000 },
) {
    private val looking = Mutex()
    private val writing = Mutex()
    private val kept by lazy { MutableStateFlow(read()) }

    val state: StateFlow<PhoneMail> get() = kept

    /** Signs in once, so a wrong password is said here and not later. Reads the newest mails without a notice. */
    suspend fun add(address: String, password: String, host: String, port: Int) {
        val clean = address.trim()
        if (kept.value.boxes.any { it.address.equals(clean, ignoreCase = true) }) throw PhoneMailProblem(localized(R.string.local_mail_already_here))
        val box = PhoneMailbox(id = UUID.randomUUID().toString().lowercase(), address = clean, host = host.trim().lowercase(), port = port)
        // Makers show an app password in groups with spaces between them; those aren't part of it.
        val secret = password.trim().let { if (MailMaker.at(box.host) != null) it.filterNot(Char::isWhitespace) else it }
        val fetched = try {
            fetch(box, secret)
        } catch (error: Exception) {
            throw PhoneMailProblem(said(error, box))
        }
        passwords.write(box.id, secret)
        try {
            change { it.copy(boxes = it.boxes + box).with(box.id, fetched) }
        } catch (_: IOException) {
            passwords.remove(box.id)
            throw PhoneMailProblem(localized(R.string.local_mail_save_failed, ThisDevice.name))
        }
    }

    suspend fun remove(id: String) {
        passwords.remove(id)
        change { mail ->
            val boxes = mail.boxes.filterNot { it.id == id }
            mail.copy(boxes = boxes, items = mail.items.filterNot { it.box == id }, byItself = mail.byItself && boxes.isNotEmpty())
        }
    }

    suspend fun checkByItself(on: Boolean) = change { it.copy(byItself = on && it.boxes.isNotEmpty()) }

    /**
     * Looks into every mailbox, then sorts what is new. Each step is kept at once, so a check that is
     * stopped goes on at the next one. A second check waits for the first.
     *
     * [seen]: the person looks at the page, so there is nothing to tell them.
     */
    suspend fun check(seen: Boolean): PhoneMailNews = looking.withLock {
        try {
            for (box in kept.value.boxes) look(box)
            change { it.copy(checkedAt = now()) }
            sort()
        } finally {
            rest()
        }
        news(seen)
    }

    /** Sorts what is still unsorted, such as the mails that were there before the phone had a model. */
    suspend fun sortOnly() = looking.withLock {
        try {
            sort()
        } finally {
            rest()
        }
    }

    private suspend fun look(box: PhoneMailbox) {
        val secret = passwords.read(box.id)
        val fetched = try {
            if (secret == null) throw MailError.Refused()
            fetch(box, secret)
        } catch (error: Exception) {
            val problem = said(error, box)
            change { mail -> mail.copy(boxes = mail.boxes.map { if (it.id == box.id) it.copy(problem = problem) else it }) }
            return
        }
        change { it.with(box.id, fetched) }
    }

    private suspend fun sort() {
        var failures = 0
        val asked = mutableSetOf<String>()
        while (true) {
            // Fewest tries first, then newest: a mail the model fails on, or runs out of time on, goes to the back at every look.
            val item = kept.value.items
                .filter { it.matters == null && it.words != null && it.id !in asked }
                .minWithOrNull(compareBy<PhoneMailItem> { it.tries }.thenByDescending { it.at }) ?: return
            asked += item.id
            change { mail -> mail.copy(items = mail.items.map { if (it.id == item.id) it.copy(tries = it.tries + 1) else it }) }
            val answer = try {
                judge(MailJudge.mail("${item.sender} <${item.address}>", item.subject, item.words!!))
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                // This one mail failed (too long for the model, or the model went away): the next ones still get their turn.
                // Three failures in a row mean the model is gone: the rest waits for the next look.
                if (++failures >= 3) return
                continue
            } ?: return
            failures = 0
            val verdict = MailJudge.verdict(answer) ?: continue
            change { mail ->
                mail.copy(items = mail.items.map { if (it.id == item.id) it.copy(words = null, matters = verdict.matters, line = verdict.line.ifEmpty { null }) else it })
            }
        }
    }

    private suspend fun news(seen: Boolean): PhoneMailNews {
        val new = kept.value.items.filterNot { it.told }
        val matter = new.filter { it.matters == true }
        val unsorted = new.filter { it.matters == null && !it.counted }
        change { mail ->
            mail.copy(items = mail.items.map { it.copy(told = it.told || seen || it.matters != null, counted = it.counted || it.matters == null) })
        }
        return if (seen) PhoneMailNews(emptyList(), 0) else PhoneMailNews(matter, unsorted.size)
    }

    // MARK: The mailbox

    private class Fetched(val validity: Long, val last: Long, val mails: List<PhoneMailItem>, val first: Boolean)

    private suspend fun fetch(box: PhoneMailbox, secret: String): Fetched = connected(box) { reader ->
        reader.greet()
        reader.logIn(box.address, secret)
        val inbox = reader.openInbox()
        // The first look, or a server that numbers its mails anew: only the newest, and no notice for them.
        val first = box.last == null || box.validity != inbox.validity
        val raw = if (first) {
            reader.newest(FIRST, inbox)
        } else {
            // After weeks without a look the oldest come first; the next look goes on from there.
            reader.mails(reader.after(box.last ?: 0).take(MOST_AT_ONCE))
        }
        reader.bye()
        val mails = raw.map { mail ->
            val text = MailText.read(mail.bytes)
            PhoneMailItem(
                box = box.id, id = "${box.id}/${inbox.validity}/${mail.uid}", sender = text.sender, address = text.address,
                subject = text.subject, at = text.at?.epochSecond ?: now(), words = text.words, told = first,
            )
        }
        Fetched(inbox.validity, raw.maxOfOrNull { it.uid } ?: (if (first) 0L else box.last ?: 0L), mails, first)
    }

    /** A blocking read ends only when its socket does, so cancelling closes it. */
    private suspend fun <T> connected(box: PhoneMailbox, work: (MailReader) -> T): T = withContext(Dispatchers.IO) {
        val reader = open(box.host, box.port)
        coroutineScope {
            val watch = launch(start = CoroutineStart.UNDISPATCHED) { try { awaitCancellation() } finally { reader.close() } }
            try {
                work(reader)
            } catch (error: IOException) {
                ensureActive()
                throw error
            } finally {
                watch.cancel()
            }
        }
    }

    private fun PhoneMail.with(id: String, fetched: Fetched): PhoneMail {
        // Removed while the server was still answering: nothing of it stays.
        if (boxes.none { it.id == id }) return this
        val known = items.map { it.id }.toSet()
        // The numbers are new, so the ones from before would stand here twice.
        val old = if (fetched.first) items.filterNot { it.box == id } else items
        return copy(
            boxes = boxes.map { if (it.id == id) it.copy(validity = fetched.validity, last = fetched.last, problem = null) else it },
            items = (old + fetched.mails.filter { fetched.first || it.id !in known }).sortedByDescending { it.at }.take(KEPT),
        )
    }

    private fun said(error: Exception, box: PhoneMailbox): String {
        if (error is CancellationException) throw error
        val maker = MailMaker.at(box.host)
        return when (error) {
            is MailError.Refused ->
                when {
                    maker == null -> localized(R.string.local_mail_refused)
                    maker.appPassword -> localized(R.string.local_mail_refused_app_password, maker.name)
                    else -> localized(R.string.local_mail_refused_usual_password, maker.name)
                }
            is MailError.NoPasswords -> localized(R.string.local_mail_no_passwords, maker?.name ?: box.host)
            is MailError.NotMail -> localized(R.string.local_mail_not_mail, box.host)
            is SSLException -> localized(R.string.local_mail_not_safe, box.host)
            // A company's server is always there, so a name nobody knows means there is no internet.
            is UnknownHostException -> if (maker != null) localized(R.string.local_mail_offline, ThisDevice.name) else localized(R.string.local_mail_no_server, box.host)
            is ConnectException, is NoRouteToHostException, is SocketTimeoutException -> localized(R.string.local_mail_silent, box.host)
            else -> localized(R.string.local_mail_broke_off, box.host)
        }
    }

    // MARK: The file

    private suspend fun change(edit: (PhoneMail) -> PhoneMail) = writing.withLock {
        val next = edit(kept.value)
        if (next == kept.value) return@withLock
        withContext(Dispatchers.IO) {
            file.parentFile?.mkdirs()
            val draft = File(file.parentFile, "${file.name}.new")
            draft.writeText(json.encodeToString(PhoneMail.serializer(), next))
            if (!draft.renameTo(file)) throw IOException("rename")
        }
        kept.value = next
    }

    private fun read(): PhoneMail = try {
        if (file.isFile) json.decodeFromString(PhoneMail.serializer(), file.readText()) else PhoneMail()
    } catch (_: Exception) {
        PhoneMail()
    }

    companion object {
        const val FIRST = 20
        const val MOST_AT_ONCE = 100
        const val KEPT = 200
        private val json = Json { ignoreUnknownKeys = true }
    }
}

/** A mailbox's app password, and only there. Never in the book's file, a log, an error text or a test's report. */
class PhoneMailPasswords {
    fun read(id: String): String? = shared(SharedKey.keychain<String?>(name(id), null)).value

    fun write(id: String, password: String) {
        shared(SharedKey.keychain<String?>(name(id), null)).set(password)
    }

    fun remove(id: String) {
        shared(SharedKey.keychain<String?>(name(id), null)).set(null)
    }

    private fun name(id: String) = "phone-mail-password.$id"
}
