package ai.opencode.app

import ai.opencode.core.features.LaunchFeatures
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.observe
import ai.opencode.feature.settings.phonemodels.PhoneModelsClient
import ai.opencode.feature.settings.phonemodels.FirstPhoneModelsView
import ai.opencode.feature.settings.start.LookAroundView
import ai.opencode.feature.settings.start.SampleChatView
import ai.opencode.feature.settings.start.StartFeature
import ai.opencode.feature.settings.start.StartPerson
import ai.opencode.feature.settings.start.StartTabBar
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
import androidx.compose.foundation.layout.exclude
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
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect

/** Chat ([chat]), Look around and You, with their bar. The chat stays composed under the other two, so nothing in it restarts. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun StartTabs(store: StoreOf<AppFeature.State, AppFeature.Action>, hasComputer: Boolean, modifier: Modifier = Modifier, chat: @Composable () -> Unit) {
    val state by store.observe { it.start }
    val showsSettings by store.observe { it.home?.settings != null }
    val isTyping = WindowInsets.isImeVisible
    val tab = if (showsSettings) StartFeature.Tab.Chat else state.tab
    val showsBar = !showsSettings && !isTyping
    val send = { action: StartFeature.Action -> store.send(AppFeature.Action.Start(action)); Unit }
    Column(modifier) {
        // The bar stands on the system's; the message box keeps its small gap above the bar.
        Box(Modifier.weight(1f).then(if (showsBar) Modifier.consumeWindowInsets(WindowInsets.navigationBars.exclude(WindowInsets(bottom = 8.dp))) else Modifier)) {
            Box(if (tab == StartFeature.Tab.Chat) Modifier else Modifier.clearAndSetSemantics {}) { chat() }
            when (tab) {
                StartFeature.Tab.Chat -> Unit
                StartFeature.Tab.Look -> LookAroundView(state, rememberStartCatalog(), hasComputer, send)
                StartFeature.Tab.You -> You(store, state, send)
            }
        }
        if (showsBar) StartTabBar(tab, { send(StartFeature.Action.TabPicked(it)) })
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
        } else StartTabs(store, hasComputer = false) {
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
