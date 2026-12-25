package ai.opencode.core.sharing

import ai.opencode.core.R
import ai.opencode.core.strings.localized
import androidx.annotation.StringRes
import java.time.Instant
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.nullable
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

/** Keys whose values are server or voice types live with those types. */
object SharedKeys {
    /**
     * When the app last went to the background, cleared once it's back. A long enough gap opens a
     * new session (`HomeFeature.newSessionAfterAway`), even when the system ended the app meanwhile.
     */
    val appLeftAt = SharedKey<Instant?>(
        id = "app-left-at",
        default = null,
        serializer = InstantSerializer.nullable,
        storage = SharedStorageKind.AppStorage,
    )

    /** Whether an iPad-wide window shows the sessions sidebar (large-screen Android: list-detail pane). On by default. */
    val sidebarShown = SharedKey.appStorage("sidebar-shown", true)

    /**
     * Whether the Return key sends the message (`true`) or inserts a new line (`false`, default).
     * On a hardware keyboard, Ctrl/Cmd-Enter always sends and Shift-Enter always inserts a new line.
     */
    val returnKeySends = SharedKey.appStorage("return-key-sends", false)
    /** Settings › Notifications › Hide words: a notification says only that something waits, not what. */
    val hidesNotificationWords = SharedKey.appStorage("hides-notification-words", false)
    val sendVoiceAsAudio = SharedKey.appStorage("send-voice-as-audio", false)

    /** Settings › Chats › Thinking. [ThinkingView.Folded] by default; the account keeps it the same on every device. */
    val thinkingView = SharedKey.appStorage("thinking-view", ThinkingView.Folded)

    /** [thinkingView] was changed here and the account doesn't have it yet. */
    val thinkingViewUnsent = SharedKey.appStorage("thinking-view-unsent", false)

    /** Settings › Chats › Verbosity. [TranscriptVerbosity.Medium] by default. */
    val transcriptVerbosity = SharedKey.appStorage("transcript-verbosity", TranscriptVerbosity.Medium)

    /** Settings › Chats › Dictation: the composer shows the mic. On by default. */
    val dictation = SharedKey.appStorage("dictation", true)

    /** The file viewer's Wrap Lines choice, kept across files and launches. Off by default. */
    val fileViewerWrapsLines = SharedKey.appStorage("file-viewer-wraps-lines", false)

    /** Gates experimental Voice Mode inside Settings → Experimental. Off by default. */
    val voiceModeEnabled = SharedKey.appStorage("voice-mode-enabled", false)

    /** Developer Mode: upload voice calls and traces to the log server. Off by default. Keeps the voice-only switch's key. */
    val developerMode = SharedKey.appStorage("voice-call-uploads", false)

    /** Demo Mode: voice calls play as media so a recording captures them. Off by default. */
    val voiceDemoMode = SharedKey.appStorage("voice-demo-mode", false)

    /** Raise to Talk: raising the phone to your ear on a session starts an earpiece call. Off by default. */
    val raiseToTalk = SharedKey.appStorage("raise-to-talk", false)

    /** Settings › Chats › Agent Selection: the composer shows the agent and sends with the one picked. On by default. */
    val agentSelection = SharedKey.appStorage("agent-selection", true)

    /** Agent Selection: the agent new sessions start with (an agent ID); empty is the server's default. */
    val defaultAgentID = SharedKey.appStorage("default-agent", "")

    /** Whether the one-time migration moving saved voice engines to GPT-Live has run on this install. */
    val voiceEngineMigratedToGPTLive = SharedKey.appStorage("voice-engine-migrated-to-gpt-live", false)

    /** Whether the OpenCode Console sign-in earlier builds kept has been deleted (no-op on Android; kept for parity). */
    val consoleSignInRemoved = SharedKey.appStorage("console-sign-in-removed", false)

    /** Your own OpenAI project key for voice calls; never sent to the OpenCode server. Empty/null disables Voice. */
    val openAIAPIKey = SharedKey.keychain<String?>("openai-api-key", null)

    /** Your own Hugging Face key, for a model behind the maker's terms. Kept on this phone only; never sent to a computer. */
    val huggingFaceAPIKey = SharedKey.keychain<String?>("huggingface-api-key", null)

    /** Your own xAI key for Grok Voice calls; never sent to the OpenCode server. */
    val xaiAPIKey = SharedKey.keychain<String?>("xai-api-key", null)

    /** The random key that owns this phone's uploaded voice calls; whoever has it can view them. Made on first upload. */
    val developerModeOwner = SharedKey.keychain<String?>("voice-call-upload-owner", null)

    /**
     * SHA-256 fingerprint of the last voice key and model accepted by the preflight. Not a
     * credential; only avoids redundant checks. Keeps its OpenAI-only file name.
     */
    val verifiedVoiceKeyFingerprint = SharedKey.fileStorage<String?>(FileDirectory.Caches, "verified-openai-key.json", null)

    /** Starred models pinned to the top of the model picker. */
    val favoriteModelIDs = SharedKey.fileStorage<Set<String>>(FileDirectory.Documents, "favorite-models.json", emptySet())

    val manuallyUnreadSessionKeys =
        SharedKey.fileStorage<Set<String>>(FileDirectory.Documents, "manually-unread-sessions.json", emptySet())

    /** Phone-local, server-scoped (`serverID|sessionID`) like pins: muted sessions never reach Catch Up or an unread badge. */
    val mutedSessionKeys = SharedKey.fileStorage<Set<String>>(FileDirectory.Documents, "muted-sessions.json", emptySet())

    /** Phone-local, server-scoped (`serverID|sessionID`) like pins: hidden sessions leave the drawer's list but still turn up in search. */
    val hiddenSessionKeys = SharedKey.fileStorage<Set<String>>(FileDirectory.Documents, "hidden-sessions.json", emptySet())

    val initializedInboxServerIDs =
        SharedKey.fileStorage<Set<String>>(FileDirectory.Documents, "initialized-inbox-servers.json", emptySet())

    /** Servers (by persistence ID) whose upload route is missing this launch. In memory only. */
    val uploadUnsupportedServerIDs = SharedKey.inMemory<Set<String>>("upload-unsupported-servers", emptySet())

    val sessionReadDates = SharedKey(
        id = "session-read-dates.json",
        default = emptyMap(),
        serializer = MapSerializer(String.serializer(), InstantSerializer),
        storage = SharedStorageKind.File(FileDirectory.Documents),
    )

    /** Last root chat opened on each server. The transcript cache provides its first frame while the server revalidates. */
    val lastViewedSessionIDs =
        SharedKey.fileStorage<Map<String, String>>(FileDirectory.Documents, "last-viewed-sessions.json", emptyMap())

    /** Remembered reasoning variant per model (`model.id` → variant), restored when picking that model again. */
    val modelVariants = SharedKey.fileStorage<Map<String, String>>(FileDirectory.Documents, "model-variants.json", emptyMap())

    /** Pinned sessions. */
    val pinnedSessionKeys = SharedKey.fileStorage<List<String>>(FileDirectory.Documents, "followed-sessions.json", emptyList())

    /** Recently picked models (`model.id`), most recent first. */
    val recentModelIDs = SharedKey.fileStorage<List<String>>(FileDirectory.Documents, "recent-models.json", emptyList())

    /** Sessions opened and not closed since, the last opened first, keyed as the pins are. */
    val openSessionKeys = SharedKey.fileStorage<List<String>>(FileDirectory.Documents, "open-sessions.json", emptyList())

    /** The drawer keeps opened sessions in an Open section. */
    val sessionListShowsOpen = SharedKey.appStorage("session-list-shows-open", true)

    /** By computer until the person picks another; with one computer that is the plain list. */
    val sessionListGrouping = SharedKey.appStorage("session-list-grouping", SessionListGrouping.Computer)

    /** The saved servers (by `persistenceID`) whose sessions the drawer leaves out while another is in use. */
    val sessionListHiddenServerIDs = SharedKey.appStorage<Set<String>>("session-list-hidden-servers", emptySet())

    /** The side the drawer last showed: `chat` or `code`. Null until the first look or a press chooses one. */
    val chatSide = SharedKey.appStorage<String?>("chat-side", null)
}

/**
 * Whether the drawer's Session List Options show: the experiment is on, or a second computer is saved.
 * One answer for the list, its other computers' read and Settings.
 */
fun sessionListOptionsOn(experimentOn: Boolean, savedServers: Int): Boolean = experimentOn || savedServers > 1

/** How the drawer groups the sessions under Pinned and Open. */
@Serializable
enum class SessionListGrouping(@StringRes private val titleRes: Int) {
    @SerialName("none") None(R.string.core_session_list_grouping_none_title),
    @SerialName("date") Date(R.string.core_session_list_grouping_date_title),
    @SerialName("project") Project(R.string.core_session_list_grouping_project_title),
    @SerialName("server") Computer(R.string.core_session_list_grouping_server_title),
    ;

    val title: String get() = localized(titleRes)
}

/** What Settings shows as picked: with one computer, Computer is the plain list. */
fun SessionListGrouping.shown(savedServers: Int): SessionListGrouping =
    if (this == SessionListGrouping.Computer && savedServers < 2) SessionListGrouping.None else this

/** The groupings Settings offers: Computer needs a second saved computer to say anything. */
fun sessionListGroupingOptions(savedServers: Int): List<SessionListGrouping> =
    SessionListGrouping.entries.filter { it != SessionListGrouping.Computer || savedServers > 1 }

/** ISO-8601 instants, for keys that store dates. */
object InstantSerializer : KSerializer<Instant> {
    override val descriptor = PrimitiveSerialDescriptor("Instant", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: Instant) = encoder.encodeString(value.toString())
    override fun deserialize(decoder: Decoder): Instant = Instant.parse(decoder.decodeString())
}
