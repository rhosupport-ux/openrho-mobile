package ai.opencode.feature.settings.phonemail

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.core.store.cancellable
import ai.opencode.feature.system.mail.PhoneMailSchedule
import ai.opencode.feature.system.notifications.NotificationPermission
import ai.opencode.feature.system.notifications.NotificationPermissionClient
import ai.opencode.local.ThisPhone
import ai.opencode.local.mail.MailMaker
import ai.opencode.local.mail.PhoneMail
import ai.opencode.local.mail.PhoneMailItem
import ai.opencode.local.mail.PhoneMailProblem
import ai.opencode.local.mail.PhoneMailbox
import java.io.IOException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow

/** What the page asks of the mail on this phone. */
data class PhoneMailClient(
    /** The mailboxes and mails now, and again after each change. */
    val states: () -> Flow<PhoneMail> = { emptyFlow() },
    val hasModel: suspend () -> Boolean = { true },
    /** Address, password, server, port. The reason when it didn't work. */
    val add: suspend (String, String, String, Int) -> String? = { _, _, _, _ -> null },
    val remove: suspend (String) -> Unit = {},
    val check: suspend () -> Unit = {},
    val sort: suspend () -> Unit = {},
    val checkByItself: suspend (Boolean) -> Unit = {},
    /** Whether the phone lets the app show notices; asks once when it was never asked. */
    val mayNotify: suspend (Boolean) -> Boolean = { true },
) {
    companion object Key : DependencyKey<PhoneMailClient> {
        override val liveValue: PhoneMailClient by lazy {
            val phone = dependency(ThisPhone)
            val book = phone.mail
            PhoneMailClient(
                states = { book.state },
                hasModel = { phone.canRun && phone.library.chatModels().isNotEmpty() },
                add = { address, password, host, port ->
                    try {
                        book.add(address, password, host, port)
                        null
                    } catch (problem: PhoneMailProblem) {
                        problem.words
                    }
                },
                remove = { id ->
                    book.remove(id)
                    dependency(PhoneMailSchedule).turn(book.state.value.byItself)
                },
                // A full phone can't keep what came in. The next look fetches it again.
                check = { try { book.check(seen = true) } catch (_: IOException) { } },
                sort = { try { book.sortOnly() } catch (_: IOException) { } },
                checkByItself = { on ->
                    book.checkByItself(on)
                    dependency(PhoneMailSchedule).turn(book.state.value.byItself)
                },
                mayNotify = { ask ->
                    val permission = dependency(NotificationPermissionClient)
                    val now = permission.status()
                    (if (ask && now == NotificationPermission.NotDetermined) permission.request() else now) != NotificationPermission.Disabled
                },
            )
        }

        override val testValue = PhoneMailClient()
    }
}

/** Settings › Mail on this phone (iOS PhoneMailFeature). */
class PhoneMailFeature : Reducer<PhoneMailFeature.State, PhoneMailFeature.Action> {
    enum class Work { Adding, Checking }

    data class State(
        val mail: PhoneMail = PhoneMail(),
        val hasModel: Boolean = true,
        val mayNotify: Boolean = true,
        val address: String = "",
        val password: String = "",
        val host: String = "",
        val port: String = "${MailMaker.PORT}",
        val working: Work? = null,
        val problem: String? = null,
        val showsRest: Boolean = false,
        val confirmingRemove: PhoneMailbox? = null,
    ) {
        /** The company behind the address, once it is a whole address. */
        val maker: MailMaker? get() = if (isAddress) MailMaker.of(address.trim()) else null
        val isAddress: Boolean get() = MailMaker.isAddress(address.trim())
        val asksServer: Boolean get() = isAddress && maker == null
        val takesPassword: Boolean get() = maker?.takesPassword != false
        private val portNumber: Int? get() = port.trim().toIntOrNull()?.takeIf { it in 1..65_535 }
        val canAdd: Boolean
            get() = working == null && isAddress && takesPassword && password.isNotBlank() &&
                (maker != null || (host.isNotBlank() && host.trim().none { it.isWhitespace() || it == '/' } && portNumber != null))
        internal val server: Pair<String, Int> get() = maker?.let { it.host to MailMaker.PORT } ?: (host.trim() to (portNumber ?: MailMaker.PORT))

        val matter: List<PhoneMailItem> get() = mail.items.filter { it.matters == true }
        val unsorted: List<PhoneMailItem> get() = mail.items.filter { it.matters == null }
        val rest: List<PhoneMailItem> get() = mail.items.filter { it.matters == false }
    }

    sealed interface Action {
        data object Task : Action
        data class Read(val mail: PhoneMail) : Action
        data class Allowed(val hasModel: Boolean, val mayNotify: Boolean) : Action
        data class AddressChanged(val address: String) : Action
        data class PasswordChanged(val password: String) : Action
        data class HostChanged(val host: String) : Action
        data class PortChanged(val port: String) : Action
        data object AddTapped : Action
        data class Added(val problem: String?) : Action
        data object CheckTapped : Action
        data object Checked : Action
        data class ByItselfChanged(val on: Boolean) : Action
        data object RestTapped : Action
        data class RemoveTapped(val id: String) : Action
        data object RemoveConfirmed : Action
        data object RemoveCancelled : Action
        data object CancelTapped : Action
        data object Disappeared : Action
    }

    private enum class CancelID { States, Work }

    override fun reduce(state: State, action: Action): Reduced<State, Action> {
        val client = dependency(PhoneMailClient)
        return when (action) {
            Action.Task -> Reduced(
                state,
                Effect.merge(
                    Effect.run<Action> { send -> client.states().collect { send(Action.Read(it)) } }.cancellable(CancelID.States, cancelInFlight = true),
                    Effect.run<Action> { send -> send(Action.Allowed(client.hasModel(), client.mayNotify(false))) },
                ),
            )

            is Action.Read -> Reduced(state.copy(mail = action.mail))
            is Action.Allowed -> Reduced(state.copy(hasModel = action.hasModel, mayNotify = action.mayNotify))
            is Action.AddressChanged -> Reduced(state.copy(address = action.address))
            is Action.PasswordChanged -> Reduced(state.copy(password = action.password))
            is Action.HostChanged -> Reduced(state.copy(host = action.host))
            is Action.PortChanged -> Reduced(state.copy(port = action.port))

            Action.AddTapped -> {
                if (!state.canAdd) return Reduced(state)
                val (host, port) = state.server
                Reduced(
                    state.copy(working = Work.Adding, problem = null),
                    Effect.run<Action> { send -> send(Action.Added(client.add(state.address.trim(), state.password, host, port))) }
                        .cancellable(CancelID.Work, cancelInFlight = true),
                )
            }

            is Action.Added ->
                if (action.problem != null) {
                    Reduced(state.copy(working = null, problem = action.problem))
                } else {
                    // Its newest mails are here; the model reads them while the person looks.
                    Reduced(
                        state.copy(working = Work.Checking, address = "", password = "", host = "", port = "${MailMaker.PORT}"),
                        Effect.run<Action> { send ->
                            client.sort()
                            send(Action.Checked)
                        }.cancellable(CancelID.Work, cancelInFlight = true),
                    )
                }

            Action.CheckTapped -> {
                if (state.working != null || state.mail.boxes.isEmpty()) return Reduced(state)
                Reduced(
                    state.copy(working = Work.Checking, problem = null),
                    Effect.run<Action> { send ->
                        client.check()
                        send(Action.Checked)
                    }.cancellable(CancelID.Work, cancelInFlight = true),
                )
            }

            Action.Checked -> Reduced(state.copy(working = null))

            is Action.ByItselfChanged -> Reduced(
                state,
                Effect.run<Action> { send ->
                    client.checkByItself(action.on)
                    send(Action.Allowed(client.hasModel(), client.mayNotify(action.on)))
                },
            )

            Action.RestTapped -> Reduced(state.copy(showsRest = !state.showsRest))
            is Action.RemoveTapped -> Reduced(state.copy(confirmingRemove = state.mail.boxes.firstOrNull { it.id == action.id }))
            Action.RemoveCancelled -> Reduced(state.copy(confirmingRemove = null))
            Action.RemoveConfirmed -> {
                val box = state.confirmingRemove ?: return Reduced(state)
                Reduced(state.copy(confirmingRemove = null), Effect.run<Action> { client.remove(box.id) })
            }

            // What came in so far stays; the next look goes on from there.
            Action.CancelTapped -> Reduced(state.copy(working = null), Effect.cancel(CancelID.Work))
            Action.Disappeared -> Reduced(
                state.copy(working = null, password = ""),
                Effect.merge(Effect.cancel(CancelID.Work), Effect.cancel(CancelID.States)),
            )
        }
    }
}
