package ai.opencode.app

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.log.AppLog
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.strings.localized
import ai.opencode.feature.drawer.HomeFeature
import ai.opencode.feature.media.OpenURLClient
import ai.opencode.feature.settings.HomeSettingsFeature
import ai.opencode.feature.settings.phoneconnectors.PhoneConnectorsClient
import ai.opencode.feature.system.SessionDirectory
import ai.opencode.feature.system.SystemAction
import ai.opencode.server.accountPicture
import ai.opencode.server.PairingPictureClient
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.rhobear.RhobearAccount
import ai.opencode.server.rhobear.RhobearAccountClient
import ai.opencode.server.rhobear.RhobearAccountError
import ai.opencode.server.rhobear.RhobearMachine
import ai.opencode.server.rhobear.RhobearPendingSignIn

/**
 * Signing in to RHOBEAR and "Your servers": the account's computers from `GET /v1/machines`, each reached through
 * the cloud relay with the session instead of a password. Address and password (and pairing) stay the other way in.
 */
data class AccountFlow(
    /** "Your servers" is open in a sheet, over Home or whatever a sign-out leaves there. */
    val isPresented: Boolean = false,
    /** The ways in the cloud offers (`GET /v1/auth/rhobear/options`); null until it answers, empty while switched off. */
    val methods: List<String>? = null,
    /** A start or finish call is out. */
    val isWorking: Boolean = false,
    /** The address an emailed sign-in link went to. */
    val emailSentTo: String? = null,
    /** Null until the first list arrives. */
    val machines: List<RhobearMachine>? = null,
    val isLoadingMachines: Boolean = false,
    /** What is left of the account's credit; null until the cloud has said, a failure when it couldn't be read. */
    val credit: Result<Double>? = null,
    val isDeleting: Boolean = false,
    /** Asked the cloud to end the session; until it says so the phone is signed in. */
    val isSigningOut: Boolean = false,
    /** How a deletion went, when that isn't an error. */
    val notice: String? = null,
    val error: String? = null,
)

sealed interface AccountAction {
    data object Opened : AccountAction
    data object Closed : AccountAction
    data object OptionsRequested : AccountAction
    data class OptionsLoaded(val result: Result<List<String>>) : AccountAction
    /** [method] is apple, google, github or email (then [email] gets the link). */
    data class SignInTapped(val method: String, val email: String? = null) : AccountAction
    data class SignInStarted(val method: String, val email: String?, val result: Result<RhobearAccountClient.Started>) : AccountAction
    data class BrowserOpened(val opened: Boolean) : AccountAction
    /** `openrho://auth/done?…` reached the app. */
    data class BrowserReturned(val url: String) : AccountAction
    data class SignInFinished(val result: Result<RhobearAccount>) : AccountAction
    data object MachinesRequested : AccountAction
    data class MachinesLoaded(val result: Result<List<RhobearMachine>>) : AccountAction
    /** You opened: what is left of the credit is asked anew, never remembered. */
    data object CreditRequested : AccountAction
    data class CreditLoaded(val account: RhobearAccount, val result: Result<Double>) : AccountAction
    data class MachineTapped(val machine: RhobearMachine) : AccountAction
    data object SignOutTapped : AccountAction
    data class SignOutAnswered(val account: RhobearAccount, val result: Result<Unit>) : AccountAction
    /** The person confirmed deleting the account and wants no copy of their data. */
    data object DeleteConfirmed : AccountAction
    /** [billedBy]: the store that still renews the plan, when that is why the cloud refused. */
    data class Deleted(val account: RhobearAccount, val result: Result<Boolean>, val billedBy: String? = null) : AccountAction
    data object ErrorDismissed : AccountAction
}

internal fun AppFeature.reduceAccount(state: AppFeature.State, action: AccountAction): Reduced<AppFeature.State, AppFeature.Action> {
    val flow = state.account
    fun with(next: AccountFlow) = state.copy(account = next)
    return when (action) {
        AccountAction.Opened ->
            // Opened for a link, nobody was signed in before: nothing has ended.
            if (state.rhobearAccount.value == null) Reduced(with(flow.copy(isPresented = true, notice = null, error = if (state.chatLink == null) localized(R.string.app_account_signed_out) else null)))
            else Reduced(with(flow.copy(isPresented = true, notice = null, error = null)), Effect.send(AppFeature.Action.Account(AccountAction.MachinesRequested)))
        AccountAction.Closed -> Reduced(with(flow.copy(isPresented = false)).copy(chatLink = null))
        AccountAction.OptionsRequested -> {
            val client = dependency(RhobearAccountClient)
            Reduced(state, Effect.run { send -> send(AppFeature.Action.Account(AccountAction.OptionsLoaded(runCatching { client.options() }))) })
        }
        // Offline or refused, nothing is offered: a sign-in that can't start is worse than none.
        is AccountAction.OptionsLoaded -> Reduced(with(flow.copy(methods = action.result.getOrDefault(emptyList()))))
        is AccountAction.SignInTapped -> {
            if (flow.isWorking) return Reduced(state)
            val client = dependency(RhobearAccountClient)
            Reduced(
                with(flow.copy(isWorking = true, error = null, notice = null, emailSentTo = null)),
                Effect.run { send ->
                    val result = runCatching { client.start(action.method, action.email) }
                    send(AppFeature.Action.Account(AccountAction.SignInStarted(action.method, action.email, result)))
                },
            )
        }
        is AccountAction.SignInStarted -> {
            val started = action.result.getOrElse { return Reduced(with(flow.copy(isWorking = false, error = accountProblem(it)))) }
            state.pendingSignIn.set(RhobearPendingSignIn(started.handoff, started.secret, action.method))
            val url = started.url
                ?: return Reduced(with(flow.copy(isWorking = false, emailSentTo = action.email)))
            val browser = dependency(OpenURLClient)
            Reduced(
                with(flow.copy(isWorking = false)),
                Effect.run { send -> send(AppFeature.Action.Account(AccountAction.BrowserOpened(browser.openInBrowser(url)))) },
            )
        }
        is AccountAction.BrowserOpened -> {
            if (action.opened) return Reduced(state)
            state.pendingSignIn.set(null)
            Reduced(with(flow.copy(error = localized(R.string.app_account_no_browser))))
        }
        is AccountAction.BrowserReturned -> {
            val callback = RhobearAccountClient.callback(action.url) ?: return Reduced(state)
            val pending = state.pendingSignIn.value
            when {
                // Only the sign-in this phone is waiting on can fail: a stray link (any app can open one) changes nothing.
                callback is RhobearAccountClient.Callback.Failed -> {
                    if (pending == null || pending.handoff != callback.handoff) return Reduced(state)
                    state.pendingSignIn.set(null)
                    Reduced(with(flow.copy(isWorking = false, error = returnProblem(callback.reason))))
                }
                callback !is RhobearAccountClient.Callback.Done -> Reduced(state)
                // A link from another phone or an older try: its secret isn't here, so it can't finish.
                pending == null || pending.handoff != callback.handoff ->
                    Reduced(with(flow.copy(error = localized(R.string.app_account_other_sign_in))))
                else -> {
                    val client = dependency(RhobearAccountClient)
                    Reduced(
                        with(flow.copy(isWorking = true, error = null)),
                        Effect.run { send ->
                            val result = runCatching { client.finish(callback.handoff, callback.code, pending.secret) }
                            send(AppFeature.Action.Account(AccountAction.SignInFinished(result)))
                        },
                    )
                }
            }
        }
        is AccountAction.SignInFinished -> {
            state.pendingSignIn.set(null)
            val account = action.result.getOrElse {
                return Reduced(with(flow.copy(isWorking = false, error = accountProblem(it))))
            }
            AppLog.app.info { "Signed in to RHOBEAR with=${account.signedInWith}" }
            state.rhobearAccount.set(account)
            Reduced(
                // A sign-out or deletion still out is the earlier account's: its answer changes nothing here.
                with(flow.copy(isWorking = false, emailSentTo = null, credit = null, isSigningOut = false, isDeleting = false, error = null)),
                Effect.merge(Effect.send(AppFeature.Action.Account(AccountAction.MachinesRequested)), syncThinking(state)),
            )
        }
        AccountAction.MachinesRequested -> {
            val account = state.rhobearAccount.value ?: return Reduced(state)
            if (flow.isLoadingMachines) return Reduced(state)
            val client = dependency(RhobearAccountClient)
            Reduced(
                with(flow.copy(isLoadingMachines = true)),
                Effect.run { send ->
                    send(AppFeature.Action.Account(AccountAction.MachinesLoaded(runCatching { client.machines(account) })))
                },
            )
        }
        is AccountAction.MachinesLoaded -> {
            val machines = action.result.getOrElse { error ->
                val loaded = state.copy(account = flow.copy(isLoadingMachines = false, error = accountProblem(error)))
                // Signed out from another device or expired: the saved signed-in servers can't connect either.
                if ((error as? RhobearAccountError)?.isSignedOut != true) return Reduced(loaded.chatLinkFailed(accountProblem(error)))
                val signedOut = signedOutHere(loaded)
                if (state.chatLink == null || flow.isPresented) return signedOut
                // The sign-in shows and says why, and the chat opens after it.
                return Reduced(signedOut.state.copy(account = signedOut.state.account.copy(isPresented = true)), signedOut.effect)
            }
            openChatLink(machines, with(flow.copy(isLoadingMachines = false, machines = machines, error = null)))
        }
        AccountAction.CreditRequested -> {
            val account = state.rhobearAccount.value ?: return Reduced(state)
            val client = dependency(RhobearAccountClient)
            Reduced(state, Effect.run { send -> send(AppFeature.Action.Account(AccountAction.CreditLoaded(account, runCatching { client.credit(account) }))) })
        }
        is AccountAction.CreditLoaded -> {
            // Signed out, or in as someone else, since: not this account's credit.
            if (state.rhobearAccount.value != action.account) return Reduced(state)
            val loaded = with(flow.copy(credit = action.result))
            if ((action.result.exceptionOrNull() as? RhobearAccountError)?.isSignedOut == true) signedOutHere(loaded) else Reduced(loaded)
        }
        is AccountAction.MachineTapped -> {
            val account = state.rhobearAccount.value ?: return Reduced(state)
            val server = dependency(RhobearAccountClient).server(action.machine, account)
            val next = with(flow.copy(isPresented = false))
            val first = state.knownServers.none { server.supersedes(it) }
            val opened = if (state.home == null) selectServer(server, next, pairing = PairingArrival.ofFirst(server, state.knownServers)) else switchServer(server, next)
            if (!first) {
                opened
            } else {
                // The first time with this computer: both screens play the same picture, nothing to answer.
                val picture = accountPicture(action.machine.id, phoneDeviceID())
                val computer = dependency(PairingPictureClient)
                Reduced(
                    opened.state.copy(pairingPicture = PairingPictureState(picture, text = null)),
                    Effect.merge(opened.effect, Effect.run { computer.show(server, picture) }),
                )
            }
        }
        AccountAction.SignOutTapped -> {
            val account = state.rhobearAccount.value ?: return Reduced(state)
            if (flow.isSigningOut) return Reduced(state)
            val client = dependency(RhobearAccountClient)
            Reduced(
                with(flow.copy(isSigningOut = true, notice = null, error = null)),
                Effect.run { send -> send(AppFeature.Action.Account(AccountAction.SignOutAnswered(account, runCatching { client.signOut(account) }))) },
            )
        }
        is AccountAction.SignOutAnswered -> {
            // Signed out, or in as someone else, since: the answer isn't about the account on this phone now.
            if (state.rhobearAccount.value != action.account) return Reduced(state)
            val error = action.result.exceptionOrNull()
            // Forgotten only once the session has ended, now or earlier: a session that lives on is never shown as signed out.
            if (error == null || (error as? RhobearAccountError)?.isSignedOut == true) signedOutHere(state)
            else Reduced(with(flow.copy(isSigningOut = false, error = localized(R.string.app_account_still_signed_in))))
        }
        AccountAction.DeleteConfirmed -> {
            val account = state.rhobearAccount.value ?: return Reduced(state)
            if (flow.isDeleting) return Reduced(state)
            val client = dependency(RhobearAccountClient)
            Reduced(
                with(flow.copy(isDeleting = true, notice = null, error = null)),
                Effect.run { send ->
                    val result = runCatching { client.delete(account) }
                    val renews = (result.exceptionOrNull() as? RhobearAccountError)?.code == "store_plan_still_renewing"
                    val billedBy = if (renews) runCatching { client.plan(account).channel }.getOrNull() else null
                    send(AppFeature.Action.Account(AccountAction.Deleted(account, result, billedBy)))
                },
            )
        }
        is AccountAction.Deleted -> {
            // Signed out, or in as someone else, since: the answer isn't about the account on this phone now.
            if (state.rhobearAccount.value != action.account) return Reduced(state)
            val erased = action.result.getOrElse { error ->
                val failed = with(flow.copy(isDeleting = false, error = deletionProblem(error, action.billedBy)))
                return if ((error as? RhobearAccountError)?.isSignedOut == true) signedOutHere(failed) else Reduced(failed)
            }
            if (!erased) return Reduced(with(flow.copy(isDeleting = false, notice = localized(R.string.app_account_delete_pending))))
            AppLog.app.info { "RHOBEAR account deleted" }
            signedOutHere(with(flow.copy(isDeleting = false, notice = localized(R.string.app_account_deleted))))
        }
        AccountAction.ErrorDismissed -> Reduced(with(flow.copy(error = null)))
    }
}

/** A link to a chat on a computer not saved here: found among the account's computers, after signing in if needed. */
internal fun findComputer(link: SystemAction, state: AppFeature.State): Reduced<AppFeature.State, AppFeature.Action> = Reduced(
    state.copy(systemActionError = null, chatLink = link),
    Effect.send(AppFeature.Action.Account(if (state.rhobearAccount.value == null) AccountAction.Opened else AccountAction.MachinesRequested)),
)

/**
 * Whether a link's key means this server. A computer makes the key of its own place in the account with the user
 * `opencode`, as iPhone saves it; Android saves that server without a user.
 */
internal fun OpenCodeServer.isNamed(key: String): Boolean =
    key == SessionDirectory.serverKey(persistenceID) || (relayPath.isNotEmpty() && key == SessionDirectory.serverKey("opencode|$url"))

/** Connects to a waiting link's computer as a tap in the account's list does; the chat opens once its list is there. */
private fun AppFeature.openChatLink(machines: List<RhobearMachine>, state: AppFeature.State): Reduced<AppFeature.State, AppFeature.Action> {
    val link = state.chatLink ?: return Reduced(state)
    val account = state.rhobearAccount.value ?: return Reduced(state)
    val client = dependency(RhobearAccountClient)
    val server = machines.map { client.server(it, account) }.firstOrNull { computer -> link.serverKey?.let(computer::isNamed) == true }
        ?: return Reduced(state.chatLinkFailed(localized(R.string.app_chat_computer_not_in_account)))
    val pending = link.copy(serverKey = SessionDirectory.serverKey(server.persistenceID))
    val next = state.copy(chatLink = null, pendingNotification = null, pendingSystemAction = pending, account = state.account.copy(isPresented = false))
    return if (state.home == null) selectServer(server, next, preservingPending = true, pairing = PairingArrival.ofFirst(server, state.knownServers))
    else switchServer(server, next, preservingPending = true)
}

/** The open sheet says it, and signing in to the right account there still opens the chat. */
private fun AppFeature.State.chatLinkFailed(problem: String): AppFeature.State = when {
    chatLink == null -> this
    account.isPresented -> copy(account = account.copy(error = problem))
    else -> copy(chatLink = null, systemActionError = problem)
}

/** Asks Home, once there is one, to bring the Thinking choice and the signed-in account together. */
internal fun syncThinking(state: AppFeature.State): Effect<AppFeature.Action> =
    if (state.home == null || state.rhobearAccount.value == null) Effect.none()
    else Effect.send(AppFeature.Action.Home(HomeFeature.Action.Settings(HomeSettingsFeature.Action.ThinkingSyncRequested)))

/** Forgets the session and every server it signed in, the same way a deleted server is forgotten. */
private fun signedOutHere(state: AppFeature.State): Reduced<AppFeature.State, AppFeature.Action> {
    state.rhobearAccount.set(null)
    state.pendingSignIn.set(null)
    var next = state.copy(
        account = state.account.copy(machines = null, isLoadingMachines = false, credit = null, isDeleting = false, isSigningOut = false),
        plans = PlansFlow(),
    )
    val connectors = dependency(PhoneConnectorsClient)
    val effects = mutableListOf<Effect<AppFeature.Action>>(Effect.run<AppFeature.Action> { connectors.forgetOurs() })
    for (server in next.knownServers.filter(RhobearAccountClient::isSignedInServer)) {
        val removed = serverDeleted(next, server)
        next = removed.state
        effects += removed.effect
    }
    return Reduced(next, Effect.merge(*effects.toTypedArray()))
}

private fun accountProblem(error: Throwable): String {
    val account = error as? RhobearAccountError
    return when {
        account == null || account.code == "network" -> localized(R.string.app_account_offline)
        account.isSignedOut -> localized(R.string.app_account_signed_out)
        account.code == "sign_in_expired" -> localized(R.string.app_account_expired)
        else -> localized(R.string.app_account_failed, account.code)
    }
}

/** The refusals of `DELETE /v1/account` a person can act on (rhobear-builds cloud/src/account/delete.mjs). */
private fun deletionProblem(error: Throwable, billedBy: String?): String = when ((error as? RhobearAccountError)?.code) {
    "account_deletion_needs_a_sign_in_within_5_minutes" -> localized(R.string.app_account_delete_sign_in_again)
    "apple_subscription_still_active" -> localized(R.string.app_account_delete_apple_plan)
    "store_plan_still_renewing" ->
        localized(
            when (billedBy) {
                "apple" -> R.string.app_account_delete_apple_plan
                "google" -> R.string.app_plans_delete_first
                else -> R.string.app_account_delete_failed
            },
        )
    null, "network", "unauthorized" -> accountProblem(error)
    else -> localized(R.string.app_account_delete_failed)
}

/** The reasons the cloud's return link can carry (`land(handoff, {error})` in rhobear-app.mjs). */
private fun returnProblem(reason: String): String = when (reason) {
    "expired" -> localized(R.string.app_account_expired)
    "in_use" -> localized(R.string.app_account_other_sign_in)
    else -> localized(R.string.app_account_failed, reason)
}
