package ai.opencode.feature.settings.start

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.haptics.Haptic
import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.sharing.Shared
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.core.ui.AppearanceColorScheme
import ai.opencode.core.ui.ThemeSharedKeys
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.model.StartAnswers

/**
 * The first start: who we are, five short scenes, then how to begin, before anything is paired; and
 * the places the app keeps afterwards (Home at rest; Chat, Rho, Code and Everything in the bar). Pairing itself stays the
 * onboarding's: [Request.Scan] hands over to its scanner.
 */
class StartFeature : Reducer<StartFeature.State, StartFeature.Action> {
    enum class Page { Open, Show, Choose, May, SignIn, Connect, Link }

    /** [Home] is the app at rest and stands in no place of the bar. */
    enum class Tab { Home, Chat, Rho, Code, Everything }

    /** The three parts of Everything, and what one of its tiles opens. */
    enum class Part { Make, Apps, Yours }

    enum class Open { Catalog, You, Board }

    data class State(
        val page: Page = Page.Open,
        /** How they chose to start, waiting behind what the phone may do; null to look around. */
        val after: Page? = null,
        /** Which sample of a tool shows; the one that fits their job until another is asked for. */
        val samples: Map<String, Int> = emptyMap(),
        val tab: Tab = Tab.Home,
        /** A chat fills the screen; the bar has stepped away. */
        val inThread: Boolean = false,
        /** Where Everything's arrow goes back to. */
        val before: Tab = Tab.Home,
        val part: Part = Part.Make,
        /** What stands open over Everything's tiles; null for the tiles. */
        val open: Open? = null,
        /** Code's list: the one project it shows, or null for all. */
        val project: String? = null,
        /** No computer yet, but looking around: the tabs show in place of the first start. */
        val isLookingAround: Boolean = shared(ServerSharedKeys.startAnswers).value.lookedAround,
        /** You › About you, open. */
        val isAboutOpen: Boolean = false,
        /** Look Around: one of our tools, or null for the whole catalog. */
        val shelf: String? = null,
        val kind: StartCatalog.Kind? = null,
        val query: String = "",
        val openCard: String? = null,
        val answers: Shared<StartAnswers> = shared(ServerSharedKeys.startAnswers),
    ) {
        val job: String? get() = answers.value.job
        val view: String? get() = answers.value.view
        val hands: List<String> get() = answers.value.hands
    }

    sealed interface Request {
        data object Scan : Request
        data object EnterAddress : Request
        data object SendLink : Request

        /** A new chat with [text] in the message box, for the person to send. */
        data class Ask(val text: String) : Request

        /** The computers: the list, or how to connect the first one. */
        data object Computers : Request
        data object Settings : Request
        data object SignOut : Request
        data object SignIn : Request
    }

    sealed interface Action {
        data class Go(val page: Page) : Action
        data object Next : Action
        data object Back : Action
        data class JobPicked(val id: String) : Action
        data class SamplePicked(val tool: String, val index: Int) : Action
        data class ViewPicked(val id: String) : Action
        data class ModePicked(val mode: AppearanceColorScheme) : Action
        data class AboutTapped(val isOpen: Boolean) : Action
        data class HandTapped(val name: String) : Action
        data object LookAroundTapped : Action
        /** How to start: [page] to sign in or connect, null to look around. */
        data class Chosen(val page: Page?) : Action
        data class TabPicked(val tab: Tab) : Action
        /** A chat was opened or started: it fills the screen. */
        data object ThreadOpened : Action
        /** Back from a chat to the list it belongs to: [code] says whether that is Code's. */
        data class ThreadClosed(val code: Boolean) : Action
        data class PartPicked(val part: Part) : Action
        data class Opened(val open: Open?) : Action
        data class ProjectPicked(val directory: String?) : Action
        data class ShelfPicked(val id: String?) : Action
        data class KindPicked(val kind: StartCatalog.Kind?) : Action
        data class QueryChanged(val text: String) : Action
        data class CardTapped(val id: String?) : Action
        data class Asked(val request: Request) : Action
    }

    override fun reduce(state: State, action: Action): Reduced<State, Action> = when (action) {
        is Action.Go -> Reduced(state.copy(page = action.page, isLookingAround = false))

        Action.Next -> when {
            state.page != Page.May -> Reduced(state.copy(page = Page.Choose))
            state.after != null -> Reduced(state.copy(page = state.after, isLookingAround = false))
            else -> lookAround(state)
        }

        is Action.Chosen -> Reduced(state.copy(page = Page.May, after = action.page))

        Action.Back -> Reduced(
            when (state.page) {
                Page.Open -> state
                Page.Show -> state.copy(page = Page.Open)
                Page.Choose -> state.copy(page = Page.Show)
                Page.May -> state.copy(page = Page.Choose)
                // From the tabs, back to them.
                Page.SignIn, Page.Connect ->
                    if (state.answers.value.lookedAround) state.copy(isLookingAround = true) else state.copy(page = Page.Choose)
                Page.Link -> state.copy(page = Page.Connect)
            },
        )

        // Its samples start over at the ones that fit.
        is Action.JobPicked -> {
            answer(state) { it.copy(job = action.id) }
            selected(state.copy(samples = emptyMap()))
        }
        is Action.ViewPicked -> {
            answer(state) { it.copy(view = action.id) }
            selected(state)
        }
        is Action.ModePicked -> {
            shared(ThemeSharedKeys.appearanceColorScheme).set(action.mode)
            selected(state)
        }
        is Action.AboutTapped -> Reduced(state.copy(isAboutOpen = action.isOpen))
        is Action.SamplePicked -> Reduced(state.copy(samples = state.samples + (action.tool to action.index)))
        is Action.HandTapped -> {
            state.answers.update { it.copy(hands = if (action.name in it.hands) it.hands - action.name else it.hands + action.name) }
            selected(state)
        }

        Action.LookAroundTapped -> lookAround(state)
        // A place picked shows that place from its start; Everything's arrow, pressed again, goes back.
        is Action.TabPicked -> {
            val tab = if (action.tab == Tab.Everything && state.tab == Tab.Everything) state.before else action.tab
            selected(
                state.copy(
                    tab = tab, inThread = false, before = if (state.tab == Tab.Everything) state.before else state.tab,
                    open = null, shelf = null, openCard = null, query = "", isAboutOpen = false,
                ),
            )
        }
        Action.ThreadOpened -> Reduced(state.copy(inThread = true))
        is Action.ThreadClosed -> Reduced(
            state.copy(inThread = false, tab = if (state.tab == Tab.Rho) Tab.Rho else if (action.code) Tab.Code else Tab.Chat),
        )
        is Action.PartPicked -> selected(state.copy(part = action.part))
        is Action.Opened -> Reduced(state.copy(open = action.open, shelf = null, openCard = null, isAboutOpen = false))
        is Action.ProjectPicked -> selected(state.copy(project = action.directory))
        is Action.ShelfPicked -> selected(state.copy(shelf = action.id, openCard = null))
        is Action.KindPicked -> selected(state.copy(kind = action.kind))
        is Action.QueryChanged -> Reduced(state.copy(query = action.text))
        is Action.CardTapped -> Reduced(state.copy(openCard = action.id))
        is Action.Asked -> Reduced(if (action.request is Request.Ask) state.copy(tab = Tab.Chat, inThread = true, open = null, shelf = null, openCard = null) else state)
    }

    private fun lookAround(state: State): Reduced<State, Action> {
        state.answers.update { it.copy(lookedAround = true) }
        return Reduced(state.copy(isLookingAround = true, tab = Tab.Everything, before = Tab.Chat, open = null, openCard = null, shelf = null))
    }

    /** Said again under You, it replaces what the computers have heard. */
    private fun answer(state: State, change: (StartAnswers) -> StartAnswers) =
        state.answers.update { change(it).copy(replaces = it.replaces || state.isAboutOpen, told = emptySet()) }

    private fun selected(state: State): Reduced<State, Action> {
        dependency(HapticsClient).play(Haptic.selection)
        return Reduced(state, Effect.none())
    }
}

/** Which sample of [tool] shows. */
fun StartFeature.State.sampleIndex(tool: String, catalog: StartCatalog): Int {
    val count = catalog.samples(tool).size
    return (samples[tool] ?: catalog.fitting(tool, job)).coerceIn(0, (count - 1).coerceAtLeast(0))
}
