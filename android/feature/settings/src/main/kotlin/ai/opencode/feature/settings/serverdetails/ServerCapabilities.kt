package ai.opencode.feature.settings.serverdetails

import ai.opencode.core.dependencies.AppContext
import ai.opencode.core.dependencies.Clock
import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.haptics.Haptic
import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.lock.PhoneLock
import ai.opencode.core.log.AppLog
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.core.store.cancellable
import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.friendlyName
import ai.opencode.server.model.OpenCodeAccount
import ai.opencode.server.model.OpenCodeAutocompleteSkill
import ai.opencode.server.model.OpenCodeMCPServer
import ai.opencode.server.model.OpenCodeOAuthAttempt
import ai.opencode.server.model.OpenCodeOAuthStatus
import ai.opencode.server.model.OpenCodeServerCapabilities
import ai.opencode.server.retry.NetworkRetry
import ai.opencode.server.retry.RetryPolicy
import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.core.net.toUri
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.URI
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/**
 * What a server offers beyond sessions: its MCP servers, skills and sign-ins, read once for the
 * server's own folder. Settings › Developer › Server Details shows it as tiles; Settings › Skills
 * and Settings › Connectors show one list each. Reading, connecting, signing in and turning a
 * skill on all live here, so every page uses one piece. Effects are keyed by the server and
 * cancelled by [Action.Disappeared] and by SettingsFeature's `ifLet`, which keeps server-side
 * sign-in cleanup alive.
 */
class ServerCapabilitiesFeature : Reducer<ServerCapabilitiesFeature.State, ServerCapabilitiesFeature.Action> {
    /** Which page this state is for: the overview's tiles, or one list. */
    enum class Page { Overview, Skills, Connectors }

    /** What a tray shows: a tile's full list, or one MCP server. */
    sealed interface Tray {
        val id: String

        data object Mcp : Tray {
            override val id: String get() = "mcp"
        }

        data object Accounts : Tray {
            override val id: String get() = "accounts"
        }

        data object Skills : Tray {
            override val id: String get() = "skills"
        }

        data class Server(val name: String) : Tray {
            override val id: String get() = "server:$name"
        }
    }

    /** Why a list couldn't be read, each with its own next step. */
    sealed interface PageProblem {
        /** The computer didn't answer. */
        data class Unreachable(val name: String) : PageProblem

        /** OpenRho on the computer predates the route. */
        data object TooOld : PageProblem

        data class Other(val message: String) : PageProblem
    }

    /** What a Needs Sign-In row offers. */
    enum class SignInOption { Button, SignInOnComputer, ChangeAtComputer }

    /** An integration sign-in in flight for an MCP server that needs one. */
    data class SignIn(val mcp: String, val integrationID: String, val attempt: OpenCodeOAuthAttempt)

    data class State(
        val server: OpenCodeServer,
        val page: Page = Page.Overview,
        val capabilities: OpenCodeServerCapabilities? = null,
        val isLoading: Boolean = false,
        val error: String? = null,
        /** The typed reason a list is empty or unreadable on Skills and Connectors. */
        val loadProblem: PageProblem? = null,
        /** From away the computer answers only a phone it knows, and it doesn't know this one yet. */
        val needsDoor: Boolean = false,
        /**
         * MCP servers waiting on Connect, Retry, Disconnect or a sign-in: shown as connecting
         * until the server answers.
         */
        val changingMCP: Set<String> = emptySet(),
        /** The switch's wish while a Connectors change runs. */
        val wishedMCP: Map<String, Boolean> = emptyMap(),
        /** The value the running Connectors call is sending, to settle the last wish. */
        val sentMCP: Map<String, Boolean> = emptyMap(),
        val mcpError: String? = null,
        val tray: Tray? = null,
        /** The MCP server a sign-in runs for, from the tap until it settles. */
        val signingIn: String? = null,
        val signIn: SignIn? = null,
        /** The sign-in page shows a code to paste back (`code` mode). */
        val awaitingCode: Boolean = false,
        /** Skills whose turn call runs now; a row is locked meanwhile. */
        val changingSkills: Set<String> = emptySet(),
        /** The switch's wish while a skill's call runs. */
        val wishedSkills: Map<String, Boolean> = emptyMap(),
        val skillError: String? = null,
    ) {
        /** Through the relay: the door is the only way in, and a sign-in is done at the computer. */
        val isAway: Boolean get() = server.relayPath.isNotEmpty()

        /**
         * The server as the person sees it, carrying the switch's wish while a change runs. The
         * overview keeps its old "Connecting…" for both ways.
         */
        fun displayed(mcp: OpenCodeMCPServer): OpenCodeMCPServer {
            if (mcp.name !in changingMCP) return mcp
            val status = when {
                page == Page.Connectors && wishedMCP[mcp.name] == false -> OpenCodeMCPServer.Status.Disabled
                else -> OpenCodeMCPServer.Status.Pending
            }
            return mcp.copy(status = status)
        }

        val mcpServers: List<OpenCodeMCPServer>
            get() = (capabilities?.mcpServers ?: emptyList()).map(::displayed)

        val skills: List<OpenCodeAutocompleteSkill>
            get() = capabilities?.skills ?: emptyList()

        /** The switch's state for a skill, from the wish while its call runs. */
        fun skillIsOn(skill: OpenCodeAutocompleteSkill): Boolean = wishedSkills[skill.id] ?: skill.isOn

        /** Servers that need the person, as banners: sign-in first, then failures. */
        val problems: List<OpenCodeMCPServer>
            get() {
                val all = mcpServers
                return all.filter { it.status is OpenCodeMCPServer.Status.NeedsAuth } +
                    all.filter { it.status is OpenCodeMCPServer.Status.Failed }
            }

        /**
         * What a Needs Sign-In row can do here: the button where today's code can sign in, the
         * line at the computer from away or without an integration.
         */
        fun signInOption(mcp: OpenCodeMCPServer): SignInOption? = when {
            mcp.status !is OpenCodeMCPServer.Status.NeedsAuth -> null
            isAway -> SignInOption.ChangeAtComputer
            mcp.integrationID == null -> SignInOption.SignInOnComputer
            else -> SignInOption.Button
        }
    }

    sealed interface Action {
        data object Task : Action
        /**
         * The page left the screen (or its server changed): stop loading and any sign-in so
         * nothing polls in the background.
         */
        data object Disappeared : Action
        data object RefreshPulled : Action
        data object CapabilitiesChanged : Action
        data class Loaded(val capabilities: OpenCodeServerCapabilities) : Action
        data class LoadFailed(
            val message: String,
            val needsDoor: Boolean = false,
            val problem: PageProblem? = null,
        ) : Action
        /** Let This Phone Add Keys: SettingsFeature opens it. */
        data object DoorTapped : Action
        data class TrayChanged(val tray: Tray?) : Action
        /** Connect an Off server, or Retry a failed one. */
        data class ConnectTapped(val name: String) : Action
        data class DisconnectTapped(val name: String) : Action
        /** The Connectors page's switch: on connects, off disconnects. */
        data class ConnectorToggled(val name: String, val on: Boolean) : Action
        /** What agents may do with a connector: shown at once, taken back if the computer refuses. */
        data class ConnectorChosen(val name: String, val may: OpenCodeMCPServer.May) : Action
        /** Allowed from away takes the phone's own lock. */
        data class LockAnswered(val name: String, val answer: PhoneLock.Answer) : Action
        data class SignInTapped(val name: String) : Action
        data class MCPChanged(val name: String) : Action
        data class MCPChangeFailed(val name: String, val message: String) : Action
        data class SignInStarted(val signIn: SignIn) : Action
        data class SignInFinished(val name: String, val status: OpenCodeOAuthStatus) : Action
        data class CodeSubmitted(val code: String) : Action
        data object CodeCancelled : Action
        /** A skill's switch: the last wish while its call runs wins. */
        data class SkillToggled(val id: String, val on: Boolean) : Action
        data class SkillChanged(val id: String, val on: Boolean) : Action
        data class SkillChangeFailed(
            val id: String,
            val on: Boolean,
            val message: String,
            val statusCode: Int?,
        ) : Action

        companion object {
            fun primaryAction(mcp: OpenCodeMCPServer): Action? = when (mcp.status) {
                is OpenCodeMCPServer.Status.NeedsAuth -> SignInTapped(mcp.name)
                OpenCodeMCPServer.Status.Connected -> DisconnectTapped(mcp.name)
                OpenCodeMCPServer.Status.Pending -> null
                else -> ConnectTapped(mcp.name)
            }
        }
    }

    private enum class CancelKind { load, signIn, skill }

    /** Keyed by the server, so a fresh page for another server never cancels or receives the old one's work. */
    private data class CancelID(val kind: CancelKind, val server: String, val id: String? = null)

    private fun loadID(state: State) = CancelID(CancelKind.load, state.server.persistenceID)
    private fun signInID(state: State) = CancelID(CancelKind.signIn, state.server.persistenceID)
    private fun skillID(state: State, id: String) = CancelID(CancelKind.skill, state.server.persistenceID, id)

    companion object {
        /** How long a sign-in waits for the page to finish (`auto` mode). */
        val signInPollInterval: Duration = 2.seconds
        const val signInPollLimit = 150
    }

    internal fun cancelSignIn(state: State): Effect<Action> {
        val signIn = state.signIn ?: return Effect.none()
        val server = state.server
        return Effect.run {
            try {
                dependency(OpenCodeClient).cancelIntegrationOAuth(server, signIn.integrationID, signIn.attempt.attemptID)
            } catch (_: OpenCodeClientError) {
            }
        }
    }

    override fun reduce(state: State, action: Action): Reduced<State, Action> = when (action) {
        Action.Task ->
            if (state.capabilities != null) Reduced(state) else load(state)

        Action.Disappeared -> {
            var next = state.copy(
                isLoading = false,
                signIn = null,
                awaitingCode = false,
                changingSkills = emptySet(),
                wishedSkills = emptyMap(),
                wishedMCP = emptyMap(),
                sentMCP = emptyMap(),
            )
            state.signingIn?.let { name ->
                next = next.copy(changingMCP = next.changingMCP - name, signingIn = null)
            }
            val skills = state.changingSkills
            var effect: Effect<Action> = Effect.merge(
                Effect.cancel(loadID(state)),
                Effect.cancel(signInID(state)),
                cancelSignIn(state),
            )
            for (id in skills) effect = Effect.merge(effect, Effect.cancel(skillID(state, id)))
            Reduced(next, effect)
        }

        Action.RefreshPulled, Action.CapabilitiesChanged -> load(state)

        is Action.Loaded -> Reduced(
            state.copy(
                isLoading = false,
                error = null,
                loadProblem = null,
                needsDoor = false,
                capabilities = if (state.capabilities != action.capabilities) action.capabilities else state.capabilities,
            ),
        )

        is Action.LoadFailed -> Reduced(
            state.copy(
                isLoading = false,
                error = action.message,
                needsDoor = action.needsDoor,
                loadProblem = when {
                    action.needsDoor -> null
                    state.page == Page.Overview -> null
                    else -> action.problem
                },
                capabilities = if (action.needsDoor) null else state.capabilities,
            ),
        )

        Action.DoorTapped -> Reduced(state)

        is Action.TrayChanged ->
            Reduced(if (state.tray != action.tray) state.copy(tray = action.tray) else state)

        is Action.ConnectTapped -> setConnected(state, action.name, true)

        is Action.DisconnectTapped -> setConnected(state, action.name, false)

        is Action.ConnectorToggled -> connectorToggled(state, action.name, action.on)

        is Action.ConnectorChosen -> connectorChosen(state, action.name, action.may)

        is Action.LockAnswered -> when (action.answer) {
            PhoneLock.Answer.Opened -> choose(state, action.name, OpenCodeMCPServer.May.allow)
            PhoneLock.Answer.StayedShut -> Reduced(state)
            PhoneLock.Answer.NoLock -> Reduced(state.copy(mcpError = localized(R.string.settings_connectors_no_lock)))
        }

        is Action.SignInTapped -> signInTapped(state, action.name)

        is Action.SignInStarted -> {
            val signIn = action.signIn
            val next = state.copy(signIn = signIn)
            val open: Effect<Action> = Effect.run { _ -> dependency(OpenURLClient).open(signIn.attempt.url) }
            if (signIn.attempt.mode != OpenCodeOAuthAttempt.Mode.Auto) {
                Reduced(next.copy(awaitingCode = true), open)
            } else {
                val server = state.server
                Reduced(
                    next,
                    Effect.merge(
                        open,
                        Effect.run<Action> { send ->
                            val status = NetworkRetry.policy.withValue(RetryPolicy.once) { poll(server, signIn) }
                            send(Action.SignInFinished(signIn.mcp, status))
                        }.cancellable(signInID(state), cancelInFlight = true),
                    ),
                )
            }
        }

        is Action.CodeSubmitted -> {
            val signIn = state.signIn
            if (signIn == null || !state.awaitingCode) {
                Reduced(state)
            } else {
                val server = state.server
                val trimmed = action.code.trim()
                Reduced(
                    state.copy(awaitingCode = false),
                    Effect.run<Action> { send ->
                        try {
                            dependency(OpenCodeClient).completeIntegrationOAuth(server, signIn.integrationID, signIn.attempt.attemptID, trimmed)
                            send(Action.SignInFinished(signIn.mcp, OpenCodeOAuthStatus.Complete))
                        } catch (error: OpenCodeClientError) {
                            send(Action.SignInFinished(signIn.mcp, OpenCodeOAuthStatus.Failed(error.message)))
                        }
                    }.cancellable(signInID(state), cancelInFlight = true),
                )
            }
        }

        Action.CodeCancelled -> {
            val signIn = state.signIn
            if (signIn == null) {
                Reduced(state)
            } else {
                val server = state.server
                Reduced(
                    state.copy(
                        awaitingCode = false,
                        signIn = null,
                        signingIn = null,
                        changingMCP = state.changingMCP - signIn.mcp,
                    ),
                    Effect.merge(
                        Effect.cancel(signInID(state)),
                        Effect.run { _ ->
                            try {
                                dependency(OpenCodeClient).cancelIntegrationOAuth(server, signIn.integrationID, signIn.attempt.attemptID)
                            } catch (_: OpenCodeClientError) {
                            }
                        },
                    ),
                )
            }
        }

        is Action.SignInFinished -> {
            val next = state.copy(signIn = null, signingIn = null, awaitingCode = false)
            if (action.status != OpenCodeOAuthStatus.Complete) {
                AppLog.network.notice("MCP sign-in ended without completing")
                Reduced(
                    next.copy(
                        changingMCP = next.changingMCP - action.name,
                        mcpError = localized(R.string.settings_connectors_sign_in_failed, action.name),
                    ),
                )
            } else {
                Reduced(next, changeConnection(state.server, action.name, true))
            }
        }

        is Action.MCPChanged -> {
            val sent = state.sentMCP[action.name]
            val wish = state.wishedMCP[action.name]
            if (state.page == Page.Connectors && sent != null && wish != null && wish != sent) {
                Reduced(
                    state.copy(sentMCP = state.sentMCP + (action.name to wish)),
                    changeConnection(state.server, action.name, wish),
                )
            } else {
                load(
                    state.copy(
                        changingMCP = state.changingMCP - action.name,
                        wishedMCP = state.wishedMCP - action.name,
                        sentMCP = state.sentMCP - action.name,
                    ),
                )
            }
        }

        is Action.MCPChangeFailed -> {
            AppLog.network.notice("MCP connection change failed: ${action.message.length} chars")
            load(
                state.copy(
                    changingMCP = state.changingMCP - action.name,
                    wishedMCP = state.wishedMCP - action.name,
                    sentMCP = state.sentMCP - action.name,
                    mcpError = localized(R.string.settings_connectors_change_failed, action.name),
                ),
            )
        }

        is Action.SkillToggled -> skillToggled(state, action.id, action.on)

        is Action.SkillChanged -> skillChanged(state, action.id, action.on)

        is Action.SkillChangeFailed -> skillChangeFailed(state, action.id, action.on, action.message, action.statusCode)
    }

    private fun connectorChosen(state: State, name: String, may: OpenCodeMCPServer.May): Reduced<State, Action> {
        val now = state.capabilities?.mcpServers?.firstOrNull { it.name == name }?.may
        if (now == null || now == may || may == OpenCodeMCPServer.May.reads || name in state.changingMCP) return Reduced(state)
        if (!state.isAway || may != OpenCodeMCPServer.May.allow) return choose(state, name, may)
        val brand = ServerBrand.mcp(name).name
        return Reduced(
            state.copy(mcpError = null),
            Effect.run { send ->
                val title = localized(R.string.settings_connectors_allow_title, brand)
                val sentence = localized(R.string.settings_connectors_allow_away, brand)
                send(Action.LockAnswered(name, dependency(PhoneLock).open(title, sentence)))
            },
        )
    }

    /** Shown at once, and taken back if the computer refuses. */
    private fun choose(state: State, name: String, may: OpenCodeMCPServer.May): Reduced<State, Action> {
        val capabilities = state.capabilities ?: return Reduced(state)
        val servers = capabilities.mcpServers.map { if (it.name == name) it.copy(may = may) else it }
        val server = state.server
        return Reduced(
            state.copy(capabilities = capabilities.copy(mcpServers = servers), mcpError = null),
            Effect.merge(
                Effect.run { _ -> dependency(HapticsClient).play(Haptic.tap) },
                Effect.run { send ->
                    try {
                        dependency(OpenCodeClient).setConnectorMay(server, name, may)
                    } catch (error: OpenCodeClientError) {
                        send(Action.MCPChangeFailed(name, error.message))
                    }
                },
            ),
        )
    }

    private fun connectorToggled(state: State, name: String, on: Boolean): Reduced<State, Action> {
        if (name in state.changingMCP) {
            return Reduced(state.copy(wishedMCP = state.wishedMCP + (name to on)))
        }
        val mcp = state.capabilities?.mcpServers?.firstOrNull { it.name == name } ?: return Reduced(state)
        return when {
            mcp.status == OpenCodeMCPServer.Status.Connected && !on -> setConnected(state, name, false)
            (mcp.status == OpenCodeMCPServer.Status.Disabled || mcp.status is OpenCodeMCPServer.Status.Unknown) && on ->
                setConnected(state, name, true)
            else -> Reduced(state)
        }
    }

    private fun signInTapped(state: State, name: String): Reduced<State, Action> {
        if (state.isAway) {
            return Reduced(
                state.copy(mcpError = localized(R.string.settings_connectors_sign_in_on_computer, state.server.friendlyName)),
                Effect.run { _ -> dependency(HapticsClient).play(Haptic.error) },
            )
        }
        if (name in state.changingMCP || state.signingIn != null) return Reduced(state)
        // No integration to sign in with: connecting runs the server's own auth.
        val integrationID = state.capabilities?.mcpServers?.firstOrNull { it.name == name }?.integrationID
            ?: return setConnected(state, name, true)
        val server = state.server
        return Reduced(
            state.copy(changingMCP = state.changingMCP + name, signingIn = name, mcpError = null),
            Effect.merge(
                Effect.run { _ -> dependency(HapticsClient).play(Haptic.tap) },
                Effect.run<Action> { send ->
                    try {
                        val attempt = dependency(OpenCodeClient).startIntegrationOAuth(server, integrationID)
                        send(Action.SignInStarted(SignIn(name, integrationID, attempt)))
                    } catch (error: OpenCodeClientError) {
                        send(Action.SignInFinished(name, OpenCodeOAuthStatus.Failed(error.message)))
                    }
                }.cancellable(signInID(state), cancelInFlight = true),
            ),
        )
    }

    private fun setConnected(state: State, name: String, connected: Boolean): Reduced<State, Action> {
        if (name in state.changingMCP) {
            return if (state.page == Page.Connectors) {
                Reduced(state.copy(wishedMCP = state.wishedMCP + (name to connected)))
            } else {
                Reduced(state)
            }
        }
        val wish = if (state.page == Page.Connectors) state.wishedMCP + (name to connected) else state.wishedMCP
        val sent = if (state.page == Page.Connectors) state.sentMCP + (name to connected) else state.sentMCP
        return Reduced(
            state.copy(changingMCP = state.changingMCP + name, wishedMCP = wish, sentMCP = sent, mcpError = null),
            Effect.merge(
                Effect.run { _ -> dependency(HapticsClient).play(Haptic.tap) },
                changeConnection(state.server, name, connected),
            ),
        )
    }

    private fun changeConnection(server: OpenCodeServer, name: String, connected: Boolean): Effect<Action> =
        Effect.run { send ->
            try {
                dependency(OpenCodeClient).setMCPConnected(server, name, connected)
                send(Action.MCPChanged(name))
            } catch (error: OpenCodeClientError) {
                send(Action.MCPChangeFailed(name, error.message))
            }
        }

    private fun skillToggled(state: State, id: String, on: Boolean): Reduced<State, Action> {
        val skill = state.capabilities?.skills?.firstOrNull { it.id == id }
        if (skill == null || skill.on == null) return Reduced(state)
        val next = state.copy(skillError = null, wishedSkills = state.wishedSkills + (id to on))
        if (id in state.changingSkills) return Reduced(next)
        return Reduced(
            next.copy(changingSkills = next.changingSkills + id),
            Effect.merge(
                Effect.run { _ -> dependency(HapticsClient).play(Haptic.tap) },
                setSkill(state.server, id, on),
            ),
        )
    }

    private fun skillChanged(state: State, id: String, on: Boolean): Reduced<State, Action> {
        var next = state
        val capabilities = state.capabilities
        if (capabilities != null) {
            val index = capabilities.skills.indexOfFirst { it.id == id }
            if (index >= 0) {
                val skills = capabilities.skills.toMutableList()
                skills[index] = skills[index].copy(on = on)
                next = next.copy(capabilities = capabilities.copy(skills = skills))
            }
        }
        val wish = next.wishedSkills[id]
        if (wish != null && wish != on) {
            return Reduced(next, setSkill(next.server, id, wish))
        }
        return Reduced(
            next.copy(wishedSkills = next.wishedSkills - id, changingSkills = next.changingSkills - id),
            Effect.run { _ -> dependency(HapticsClient).play(Haptic.success) },
        )
    }

    private fun skillChangeFailed(
        state: State,
        id: String,
        on: Boolean,
        message: String,
        statusCode: Int?,
    ): Reduced<State, Action> {
        val name = state.capabilities?.skills?.firstOrNull { it.id == id }?.name ?: id
        val next = state.copy(wishedSkills = state.wishedSkills - id, changingSkills = state.changingSkills - id)
        if (statusCode == 404) {
            val loading = load(next.copy(skillError = localized(R.string.settings_skills_gone)))
            return Reduced(
                loading.state,
                Effect.merge(Effect.run { _ -> dependency(HapticsClient).play(Haptic.error) }, loading.effect),
            )
        }
        return Reduced(
            next.copy(
                skillError = localized(
                    if (on) R.string.settings_skills_turn_failed_on else R.string.settings_skills_turn_failed_off,
                    name,
                ),
            ),
            Effect.run { _ -> dependency(HapticsClient).play(Haptic.error) },
        )
    }

    private fun setSkill(server: OpenCodeServer, id: String, on: Boolean): Effect<Action> =
        Effect.run { send ->
            try {
                dependency(OpenCodeClient).setSkillEnabled(server, id, on)
                send(Action.SkillChanged(id, on))
            } catch (error: OpenCodeClientError) {
                send(Action.SkillChangeFailed(id, on, error.message, error.statusCode))
            }
        }.cancellable(CancelID(CancelKind.skill, server.persistenceID, id))

    private suspend fun poll(server: OpenCodeServer, signIn: SignIn): OpenCodeOAuthStatus {
        val client = dependency(OpenCodeClient)
        val clock = dependency(Clock)
        repeat(signInPollLimit) {
            try {
                clock.sleep(signInPollInterval)
                val status = client.integrationOAuthStatus(server, signIn.integrationID, signIn.attempt.attemptID)
                if (status != OpenCodeOAuthStatus.Pending) return status
            } catch (cancellation: CancellationException) {
                throw cancellation
            } catch (_: Exception) {
                // Keep polling: one failed check doesn't end the sign-in.
            }
        }
        return OpenCodeOAuthStatus.Expired
    }

    private fun load(state: State): Reduced<State, Action> {
        val server = state.server
        val page = state.page
        return Reduced(
            state.copy(isLoading = true, error = null, loadProblem = null, needsDoor = false),
            Effect.run<Action> { send ->
                try {
                    val capabilities = when (page) {
                        Page.Overview -> dependency(OpenCodeClient).serverCapabilities(server)
                        Page.Skills -> OpenCodeServerCapabilities(
                            location = null,
                            mcpServers = emptyList(),
                            skills = dependency(OpenCodeClient).skills(server, null),
                            accounts = emptyList(),
                        )
                        Page.Connectors -> OpenCodeServerCapabilities(
                            location = null,
                            mcpServers = dependency(OpenCodeClient).mcpServers(server),
                            skills = emptyList(),
                            accounts = emptyList(),
                        )
                    }
                    send(Action.Loaded(capabilities))
                } catch (error: OpenCodeClientError) {
                    send(
                        Action.LoadFailed(
                            error.message,
                            needsDoor = error.isPhoneNotLetIn,
                            problem = if (page == Page.Overview) null else problem(error, server),
                        ),
                    )
                }
            }.cancellable(loadID(state), cancelInFlight = true),
        )
    }

    private fun problem(error: OpenCodeClientError, server: OpenCodeServer): PageProblem = when {
        error.statusCode == 404 || error.isUnsupported || error.refusal == "machine_scope" -> PageProblem.TooOld
        error.statusCode == null || error.transport != null -> PageProblem.Unreachable(server.friendlyName)
        else -> PageProblem.Other(error.message)
    }
}

/** The words agreed with the other phone: Ready, Connecting, Needs Sign-In, Off, Couldn’t Connect. */
val OpenCodeMCPServer.Status.connectorWords: String
    get() = localized(
        when (this) {
            OpenCodeMCPServer.Status.Connected -> R.string.settings_connectors_state_ready
            OpenCodeMCPServer.Status.Pending -> R.string.settings_connectors_state_connecting
            is OpenCodeMCPServer.Status.NeedsAuth -> R.string.settings_connectors_state_needs_sign_in
            OpenCodeMCPServer.Status.Disabled -> R.string.settings_connectors_state_off
            is OpenCodeMCPServer.Status.Failed, is OpenCodeMCPServer.Status.Unknown -> R.string.settings_connectors_state_failed
        },
    )

/** The switch is on for Ready and Connecting. */
val OpenCodeMCPServer.Status.connectorSwitchOn: Boolean
    get() = this == OpenCodeMCPServer.Status.Connected || this == OpenCodeMCPServer.Status.Pending

/** Why a row couldn't connect, for the tap that shows it. */
val OpenCodeMCPServer.connectorReason: String?
    get() = when (val status = status) {
        is OpenCodeMCPServer.Status.Failed -> status.error.ifEmpty { null }
        is OpenCodeMCPServer.Status.NeedsAuth -> status.error.ifEmpty { null }
        is OpenCodeMCPServer.Status.Unknown -> localized(R.string.settings_connectors_unknown_reason)
        else -> null
    }

/**
 * Port of TCA's `@Dependency(\.openURL)` as Server Details uses it: opens a sign-in page in the
 * system browser. No other module offers a URL opener yet.
 */
class OpenURLClient(val open: suspend (URI) -> Unit) {
    companion object Key : DependencyKey<OpenURLClient> {
        override val liveValue: OpenURLClient by lazy {
            val context = dependency(AppContext)
            OpenURLClient { url ->
                withContext(Dispatchers.Main) {
                    try {
                        context.startActivity(Intent(Intent.ACTION_VIEW, url.toString().toUri()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (_: ActivityNotFoundException) {
                        AppLog.app.notice("No app opens the sign-in page")
                    }
                }
            }
        }
        override val testValue = OpenURLClient { throw AssertionError("Unimplemented: OpenURLClient.open") }
    }
}
