package ai.opencode.app

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.feature.drawer.HomeFeature
import ai.opencode.feature.settings.onboarding.ResonanceFeature
import ai.opencode.feature.settings.onboarding.ResonanceScreen
import ai.opencode.feature.settings.start.StartFeature
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.StartAnswers

/** What the first start and the tabs ask of the app: the scanner, the account, the computers, a chat. */
internal val startRequests = Reducer<AppFeature.State, AppFeature.Action> { state, action ->
    fun resonance(action: ResonanceFeature.Action) = Reduced(state, Effect.send<AppFeature.Action>(AppFeature.Action.Resonance(action)))
    fun go(page: StartFeature.Page) = Reduced(state, Effect.send<AppFeature.Action>(AppFeature.Action.Start(StartFeature.Action.Go(page))))
    // Signed in on the first start's page: the account's computers come next.
    if (action is AppFeature.Action.Account) {
        val signedIn = (action.action as? AccountAction.SignInFinished)?.result?.isSuccess == true
        return@Reducer if (signedIn && state.home == null && state.start.page == StartFeature.Page.SignIn) go(StartFeature.Page.Connect) else Reduced(state)
    }
    // A chat opened or started, by a tap, a link or a notification, fills the screen.
    val opens = when ((action as? AppFeature.Action.Home)?.action) {
        is HomeFeature.Action.SessionTapped, HomeFeature.Action.NewSessionTapped,
        is HomeFeature.Action.NewSessionAsked, is HomeFeature.Action.NewSessionInProjectTapped -> true
        else -> false
    }
    if (opens) return@Reducer Reduced(if (state.start.inThread) state else state.copy(start = state.start.copy(inThread = true)))
    val request = ((action as? AppFeature.Action.Start)?.action as? StartFeature.Action.Asked)?.request ?: return@Reducer Reduced(state)
    when (request) {
        StartFeature.Request.Scan -> resonance(ResonanceFeature.Action.ScanTapped)
        StartFeature.Request.EnterAddress -> resonance(ResonanceFeature.Action.AddManuallyTapped)
        StartFeature.Request.SendLink -> resonance(ResonanceFeature.Action.SendLinkTapped)
        is StartFeature.Request.Ask ->
            if (state.home == null) Reduced(state)
            else Reduced(state, Effect.send(AppFeature.Action.Home(HomeFeature.Action.NewSessionAsked(request.text))))
        StartFeature.Request.Computers ->
            if (state.home == null) go(StartFeature.Page.Connect)
            else Reduced(state, Effect.send(AppFeature.Action.Home(HomeFeature.Action.ManageServersTapped)))
        StartFeature.Request.Settings ->
            if (state.home == null) Reduced(state)
            else Reduced(state, Effect.send(AppFeature.Action.Home(HomeFeature.Action.SettingsTapped)))
        StartFeature.Request.SignOut -> Reduced(state, Effect.send(AppFeature.Action.Account(AccountAction.SignOutTapped)))
        StartFeature.Request.SignIn ->
            if (state.home == null) go(StartFeature.Page.SignIn)
            else Reduced(state.copy(account = state.account.copy(isPresented = true, notice = null, error = null)))
    }
}

/** Answers a computer hasn't heard yet. */
internal data class StartNews(val server: OpenCodeServer, val answers: StartAnswers)

internal val AppFeature.State.startNews: StartNews?
    get() {
        val server = home?.server ?: return null
        val answers = start.answers.value
        if (answers.job == null && answers.view == null || server.persistenceID in answers.told) return null
        return StartNews(server, answers)
    }

/** A computer that can't be told now (older, or gone) is told when the app next opens it. */
internal fun tellAboutYou(news: StartNews?, state: AppFeature.State): Reduced<AppFeature.State, AppFeature.Action> {
    if (news == null) return Reduced(state)
    val client = dependency(OpenCodeClient)
    val answers = state.start.answers
    return Reduced(state, Effect.run {
        if (runCatching { client.tellAboutYou(news.server, news.answers, news.answers.replaces) }.isFailure) return@run
        answers.update { if (it.job == news.answers.job && it.view == news.answers.view) it.copy(told = it.told + news.server.persistenceID) else it }
    })
}

/** The computer and session the chat shows: whatever opens another one brings the chat to the front. */
internal val AppFeature.State.shownChat: Pair<String, String?>?
    get() = home?.let { it.server.persistenceID to it.sessionDetail?.session?.id }

/** The first start's own pages, over the opening; the scanner and what follows stay the onboarding's. */
internal val AppFeature.State.showsStart: Boolean
    get() = showsResonance && resonanceScreen.page == ResonanceScreen.Page.Onboarding && resonanceScreen.deepLink == null &&
        !start.isLookingAround && start.page != StartFeature.Page.Open

/** The tabs without a computer. */
internal val AppFeature.State.looksAround: Boolean
    get() = showsResonance && resonanceScreen.page == ResonanceScreen.Page.Onboarding && resonanceScreen.deepLink == null && start.isLookingAround
