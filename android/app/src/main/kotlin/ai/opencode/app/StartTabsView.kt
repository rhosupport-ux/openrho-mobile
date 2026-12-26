package ai.opencode.app

import ai.opencode.core.ui.OpenCodeTheme
import androidx.compose.foundation.background
import ai.opencode.app.places.ChatPage
import ai.opencode.app.places.ChatRow
import ai.opencode.app.places.CodePage
import ai.opencode.app.places.ConnectPage
import ai.opencode.app.places.HomePage
import ai.opencode.app.places.RhoPage
import ai.opencode.app.places.listing
import ai.opencode.feature.drawer.HomeFeature
import ai.opencode.feature.drawer.HomeViewState
import ai.opencode.feature.drawer.activeChatSide
import ai.opencode.feature.drawer.drawerShowsCallButton
import ai.opencode.feature.settings.start.firstJob
import ai.opencode.feature.settings.places.EverythingView
import ai.opencode.feature.settings.places.PlacesBar
import ai.opencode.feature.settings.places.TileTarget
import ai.opencode.server.chat.ChatSide
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.res.stringResource
import ai.opencode.core.features.LaunchFeatures
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.observe
import ai.opencode.feature.settings.phonemodels.PhoneModelsClient
import ai.opencode.feature.settings.phonemodels.FirstPhoneModelsView
import ai.opencode.feature.settings.start.SampleChatView
import ai.opencode.feature.settings.start.StartFeature
import ai.opencode.feature.settings.start.StartPerson
import ai.opencode.feature.settings.start.StartView
import ai.opencode.feature.settings.start.YouView
import ai.opencode.feature.settings.start.rememberStartCatalog
import ai.opencode.local.thisPhoneServer
import ai.opencode.server.isThisPhone
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect

/**
 * The places of the app over the chat ([chat]), with their bar: Home at rest, Chat, Rho, Code and Everything. A chat
 * fills the screen and the bar steps away. The chat stays composed under the places, so nothing in it restarts.
 * [home] is null before there is a computer.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun StartTabs(
    store: StoreOf<AppFeature.State, AppFeature.Action>,
    home: StoreOf<HomeFeature.State, HomeFeature.Action>?,
    modifier: Modifier = Modifier,
    chat: @Composable (page: (@Composable (HomeViewState) -> Unit)?, onBack: (() -> Unit)?, onOpened: () -> Unit) -> Unit,
) {
    val state by store.observe { it.start }
    val send = { action: StartFeature.Action -> store.send(AppFeature.Action.Start(action)); Unit }
    val opened = { send(StartFeature.Action.ThreadOpened) }
    if (home == null) {
        // Without a computer the sample chat is the Chat place, and Home too.
        val showsSample = state.tab == StartFeature.Tab.Chat || state.tab == StartFeature.Tab.Home
        Column(modifier) {
            Box(Modifier.weight(1f).aboveBar(true)) {
                Box(if (showsSample) Modifier else Modifier.clearAndSetSemantics {}) { chat(null, null, opened) }
                if (!showsSample) Place(store, home = null, view = null, state, send)
            }
            Bar(state, send, shown = true)
        }
        return
    }
    val showsThread = state.inThread
    val place: @Composable (HomeViewState) -> Unit = { view ->
        // Its own ground: the chat behind must not show round the bar.
        Column(Modifier.fillMaxSize().background(OpenCodeTheme.colors.canvas)) {
            Box(Modifier.weight(1f).aboveBar(!WindowInsets.isImeVisible)) { Place(store, home, view, state, send) }
            Bar(state, send, shown = !WindowInsets.isImeVisible)
        }
    }
    val back = { send(StartFeature.Action.ThreadClosed(code = home.state.activeChatSide == ChatSide.Code)) }
    Box(modifier) { chat(place.takeUnless { showsThread }, back, opened) }
}

/** The bar stands on the system's; a place's ask box keeps its small gap above the bar. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Modifier.aboveBar(barShown: Boolean): Modifier =
    if (barShown) consumeWindowInsets(WindowInsets.navigationBars) else this

@Composable
private fun Bar(state: StartFeature.State, send: (StartFeature.Action) -> Unit, shown: Boolean) {
    if (!shown) return
    PlacesBar(
        state.tab,
        onPick = { send(StartFeature.Action.TabPicked(it)) },
        onPinned = { tile ->
            send(StartFeature.Action.TabPicked(StartFeature.Tab.Everything))
            when (val target = tile.target) {
                is TileTarget.Shelf -> { send(StartFeature.Action.Opened(StartFeature.Open.Catalog)); send(StartFeature.Action.ShelfPicked(target.page)) }
                is TileTarget.Card -> { send(StartFeature.Action.Opened(StartFeature.Open.Catalog)); send(StartFeature.Action.CardTapped(target.id)) }
                TileTarget.Catalog -> send(StartFeature.Action.Opened(StartFeature.Open.Catalog))
                TileTarget.Board -> send(StartFeature.Action.Opened(StartFeature.Open.Board))
                TileTarget.You -> send(StartFeature.Action.Opened(StartFeature.Open.You))
                else -> send(StartFeature.Action.PartPicked(tile.part))
            }
        },
    )
}

@Composable
private fun Place(
    store: StoreOf<AppFeature.State, AppFeature.Action>,
    home: StoreOf<HomeFeature.State, HomeFeature.Action>?,
    view: HomeViewState?,
    state: StartFeature.State,
    send: (StartFeature.Action) -> Unit,
) {
    val tab = state.tab
    BackHandler(enabled = tab != StartFeature.Tab.Home && tab != StartFeature.Tab.Everything && view?.isSessionDrawerPresented != true) {
        send(StartFeature.Action.TabPicked(StartFeature.Tab.Home))
    }
    val connect = { send(StartFeature.Action.Go(StartFeature.Page.Connect)) }
    val computers = { send(StartFeature.Action.Asked(StartFeature.Request.Computers)) }
    val everything: @Composable () -> Unit = {
        EverythingView(
            state, hasComputer = home != null, send,
            onApp = { target ->
                when (target) {
                    TileTarget.Code -> send(StartFeature.Action.TabPicked(StartFeature.Tab.Code))
                    TileTarget.Terminals -> if (view != null) view.showsTerminals = true else connect()
                    TileTarget.Settings -> if (home != null) send(StartFeature.Action.Asked(StartFeature.Request.Settings)) else connect()
                    else -> computers()
                }
            },
            you = { You(store, state, send) },
        )
    }
    if (home == null || view == null) {
        when (tab) {
            StartFeature.Tab.Code -> ConnectPage(stringResource(R.string.app_places_code), connect)
            StartFeature.Tab.Rho -> ConnectPage("Rho", connect)
            else -> everything()
        }
        return
    }
    val listing by home.observe { it.listing() }
    val savedComputers by store.observe { it.savedServers.value.count { server -> !server.isThisPhone } }
    val side = if (tab == StartFeature.Tab.Code) ChatSide.Code else ChatSide.Chat
    // The menu beside a place lists that place's side, and a new chat starts on it.
    LaunchedEffect(tab, listing.connected) {
        if (tab == StartFeature.Tab.Chat || tab == StartFeature.Tab.Code) home.send(HomeFeature.Action.ChatSideTapped(side))
    }
    val menu = { view.isSessionDrawerPresented = true }
    val open = { row: ChatRow -> view.selectSession(row.id) }
    val ask = { on: ChatSide ->
        home.send(HomeFeature.Action.ChatSideTapped(on))
        home.send(HomeFeature.Action.NewSessionTapped)
    }
    when (tab) {
        StartFeature.Tab.Home -> HomePage(
            listing, firstJob(state.job), { home.send(HomeFeature.Action.NewSessionAsked(it)) }, menu, open, { ask(ChatSide.Chat) },
        )
        StartFeature.Tab.Chat -> ChatPage(listing, menu, open, { ask(ChatSide.Chat) })
        StartFeature.Tab.Rho -> {
            val canCall by home.observe { it.drawerShowsCallButton }
            val call = { home.send(HomeFeature.Action.DrawerCallTapped); Unit }
            RhoPage(listing, call.takeIf { canCall && listing.connected }, menu, open, { ask(ChatSide.Chat) })
        }
        StartFeature.Tab.Code -> CodePage(
            listing, state.project, savedComputers, menu,
            onProject = { send(StartFeature.Action.ProjectPicked(it)) },
            onTerminals = { view.showsTerminals = true },
            onProjects = menu,
            onComputers = computers,
            onOpen = open,
            onAsk = {
                val project = listing.projects.firstOrNull { it.first == state.project }?.first
                if (project == null) ask(ChatSide.Code) else home.send(HomeFeature.Action.NewSessionInProjectTapped(project))
            },
        )
        StartFeature.Tab.Everything -> everything()
    }
}

@Composable
private fun You(store: StoreOf<AppFeature.State, AppFeature.Action>, state: StartFeature.State, send: (StartFeature.Action) -> Unit) {
    val account by store.observe { it.rhobearAccount.value }
    val isLeaving by store.observe { it.account.isSigningOut || it.account.isDeleting }
    val computers by store.observe { it.savedServers.value.count { server -> !server.isThisPhone } }
    val credit by store.observe { it.account.credit }
    LaunchedEffect(account) { if (account != null) store.send(AppFeature.Action.Account(AccountAction.CreditRequested)) }
    val person = account?.let { StartPerson(it.email ?: "RHOBEAR", providerName(it.signedInWith), isLeaving, credit) }
    val plan by store.observe { state -> state.plans.current?.takeIf { it.active } }
    var asksToKeep by rememberSaveable { mutableStateOf(false) }
    if (account != null && LaunchFeatures.storePlans) {
        LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { store.send(AppFeature.Action.Plans(PlansAction.Requested)) }
    }
    YouView(state, rememberStartCatalog(), person, computers, send, plan = plan?.onYou(), onCancelPlan = { asksToKeep = true })
    plan?.takeIf { asksToKeep }?.let { KeepOrCancel(it, { why -> store.send(AppFeature.Action.Plans(PlansAction.ReasonGiven(why))) }) { asksToKeep = false } }
}

private fun providerName(id: String?): String? = when (id) {
    "apple" -> "Apple"
    "google" -> "Google"
    "github" -> "GitHub"
    else -> null
}

/** Over the onboarding's opening page: the first start's pages, or the tabs of somebody who only looks around. */
@Composable
internal fun StartOverlay(store: StoreOf<AppFeature.State, AppFeature.Action>) {
    val showsStart by store.observe { it.showsStart }
    val looksAround by store.observe { it.looksAround }
    val state by store.observe { it.start }
    val signedIn by store.observe { it.rhobearAccount.value != null }
    val send = { action: StartFeature.Action -> store.send(AppFeature.Action.Start(action)); Unit }
    if (looksAround) {
        val catalog = rememberStartCatalog()
        val canRunModels = remember { dependency(PhoneModelsClient).canRun() }
        var showsModels by rememberSaveable { mutableStateOf(false) }
        if (showsModels) {
            FirstPhoneModelsView(
                onClose = { showsModels = false },
                onChat = {
                    showsModels = false
                    store.send(AppFeature.Action.ServerTapped(thisPhoneServer()))
                },
            )
        } else StartTabs(store, home = null) { _, _, _ ->
            SampleChatView(
                catalog,
                onConnect = { send(StartFeature.Action.Go(StartFeature.Page.Connect)) },
                onPhoneModels = if (canRunModels) ({ showsModels = true }) else null,
            )
        }
    } else if (showsStart) {
        StartView(state, rememberStartCatalog(), send, signIn = { StartSignIn(store) }, computers = if (signedIn) ({ StartComputers(store) }) else null)
    }
}
