package ai.opencode.feature.settings

import ai.opencode.core.R as CoreR
import ai.opencode.core.dependencies.Dependency
import ai.opencode.core.haptics.Haptic
import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.Reducer
import ai.opencode.core.store.cancellable
import ai.opencode.core.store.observe
import ai.opencode.core.store.scope
import ai.opencode.core.strings.localized
import ai.opencode.core.ui.LoadingPage
import ai.opencode.core.ui.OpenCodeContentUnavailable
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.SFSymbol
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.model.GuardGrant
import ai.opencode.server.model.GuardMode
import ai.opencode.server.model.GuardScope
import ai.opencode.server.model.GuardState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics

/**
 * Settings › What may it do: how freely agents work on this computer, and every lasting yes a
 * person gave, each one taken back with a tap (iOS `WhatMayItDoFeature`).
 */
class WhatMayItDoFeature : Reducer<WhatMayItDoFeature.State, WhatMayItDoFeature.Action> {
    data class State(
        val server: OpenCodeServer,
        /** What holds for every chat without its own choice. */
        val everywhere: GuardState? = null,
        val grants: List<GuardGrant> = emptyList(),
        val isLoading: Boolean = false,
        val hasLoaded: Boolean = false,
        val error: String? = null,
    )

    data class Page(val everywhere: GuardState? = null, val grants: List<GuardGrant> = emptyList())

    sealed interface Action {
        data object Task : Action
        data class Loaded(val result: Result<Page>) : Action
        data class TakenBack(val grant: GuardGrant) : Action
        data class TakeBackFailed(val grant: GuardGrant, val index: Int, val error: OpenCodeClientError) : Action
    }

    private val openCodeClient by Dependency(OpenCodeClient)
    private val haptics by Dependency(HapticsClient)

    private object LoadID

    override fun reduce(state: State, action: Action): Reduced<State, Action> = when (action) {
        Action.Task -> {
            val server = state.server
            val client = openCodeClient
            Reduced(
                state.copy(isLoading = true, error = null),
                Effect.run<Action> { send ->
                    val result = try {
                        // Null: a computer from before this choice; it has no list either.
                        val everywhere = client.guardEverywhere(server)
                        Result.success(if (everywhere == null) Page() else Page(everywhere, client.guardGrants(server)))
                    } catch (error: OpenCodeClientError) {
                        Result.failure(error)
                    }
                    send(Action.Loaded(result))
                }.cancellable(LoadID, cancelInFlight = true),
            )
        }

        is Action.Loaded -> Reduced(
            action.result.fold(
                onSuccess = { state.copy(isLoading = false, hasLoaded = true, everywhere = it.everywhere, grants = it.grants) },
                onFailure = { state.copy(isLoading = false, error = it.message) },
            ),
        )

        is Action.TakenBack -> {
            val grant = action.grant
            val index = state.grants.indexOf(grant)
            if (index < 0) {
                Reduced(state)
            } else {
                haptics.play(Haptic.tap)
                val server = state.server
                val client = openCodeClient
                Reduced(
                    state.copy(grants = state.grants - grant, error = null),
                    Effect.run { send ->
                        try {
                            client.removeGuardGrant(server, grant.id)
                        } catch (error: OpenCodeClientError) {
                            // Gone already is what was asked for.
                            if (error.statusCode != 404) send(Action.TakeBackFailed(grant, index, error))
                        }
                    },
                )
            }
        }

        is Action.TakeBackFailed -> {
            haptics.play(Haptic.error)
            // It still holds on the computer, so it has to stand here again.
            val grants = if (state.grants.any { it.id == action.grant.id }) {
                state.grants
            } else {
                state.grants.toMutableList().apply { add(minOf(action.index, size), action.grant) }
            }
            Reduced(state.copy(grants = grants, error = action.error.message))
        }
    }
}

/** Where it holds, in a person's words. */
internal val GuardGrant.place: String
    get() = when (GuardScope.fromWire(scope)) {
        GuardScope.Chat -> localized(R.string.settings_may_do_place_chat)
        GuardScope.Folder -> folder?.let { localized(R.string.settings_may_do_place_folder, it.trimEnd('/', '\\').substringAfterLast('/').substringAfterLast('\\')) }
            ?: localized(R.string.settings_may_do_place_one_folder)
        GuardScope.Server -> target?.let { localized(R.string.settings_may_do_place_server, it) } ?: localized(R.string.settings_may_do_place_one_server)
        GuardScope.Connector -> target?.let { localized(R.string.settings_may_do_place_connector, it) } ?: localized(R.string.settings_may_do_place_one_connector)
        GuardScope.Everywhere -> localized(R.string.settings_may_do_place_everywhere)
        null -> localized(R.string.settings_may_do_place_computer)
    }

@Composable
fun WhatMayItDoView(store: SettingsStore) {
    val page = remember(store) {
        store.scope<SettingsFeature.State, SettingsFeature.Action, WhatMayItDoFeature.State, WhatMayItDoFeature.Action>(
            state = { it.whatMayItDo ?: WhatMayItDoFeature.State(it.server ?: OpenCodeServer(url = "", username = "", password = "")) },
            action = { SettingsFeature.Action.WhatMayItDo(it) },
        )
    }
    val state by page.observe { it }
    LaunchedEffect(page) { page.send(WhatMayItDoFeature.Action.Task) }
    val everyChatFooter = stringResource(R.string.settings_may_do_every_chat_footer)
    val allowedHeader = stringResource(R.string.settings_may_do_allowed_header)
    val takeBackFooter = stringResource(R.string.settings_may_do_take_back_footer)
    val everywhere = state.everywhere
    val error = state.error

    Box(Modifier.fillMaxSize()) {
        SettingsPageScaffold(title = stringResource(R.string.settings_may_do_title), store = store) {
            if (everywhere == null && error == null && !state.hasLoaded) item(key = "loading") { LoadingPage(stringResource(CoreR.string.common_loading)) }
            if (everywhere != null) {
                settingsSection(key = "everywhere", footer = footerText(everyChatFooter)) {
                    SettingsValueRow(
                        stringResource(R.string.settings_may_do_every_chat),
                        stringResource(
                            when (everywhere.now.mode) {
                                GuardMode.Ask -> R.string.settings_may_do_mode_ask
                                GuardMode.Big -> R.string.settings_may_do_mode_big
                                GuardMode.Go -> R.string.settings_may_do_mode_go
                            },
                        ),
                        Modifier.testTag("may-do-everywhere"),
                    )
                }
                settingsSection(
                    key = "allowed",
                    header = allowedHeader,
                    footer = when {
                        error != null -> { { Text(error, style = SettingsText.summary, color = OpenCodeTheme.colors.danger) } }
                        state.grants.isNotEmpty() -> footerText(takeBackFooter)
                        else -> null
                    },
                ) {
                    if (state.grants.isEmpty()) {
                        SettingsRowFrame {
                            Text(stringResource(R.string.settings_may_do_empty), style = SettingsText.title, color = OpenCodeTheme.colors.secondaryText)
                        }
                    }
                    state.grants.forEachIndexed { index, grant ->
                        if (index > 0) SettingsDivider()
                        SettingsRowFrame {
                            Column(Modifier.weight(1f)) {
                                Text(grant.allows, style = SettingsText.title, color = OpenCodeTheme.colors.text)
                                Text(grant.place, style = SettingsText.summary, color = OpenCodeTheme.colors.secondaryText)
                            }
                            val label = stringResource(R.string.settings_may_do_take_back_label, grant.allows)
                            TextButton(
                                onClick = { page.send(WhatMayItDoFeature.Action.TakenBack(grant)) },
                                modifier = Modifier.testTag("may-do-take-back-${grant.id}").semantics { contentDescription = label },
                            ) { Text(stringResource(R.string.settings_may_do_take_back)) }
                        }
                    }
                }
            }
        }
        when {
            everywhere != null -> Unit
            error != null -> OpenCodeContentUnavailable(
                symbol = SFSymbol.ExclamationmarkTriangle,
                title = stringResource(R.string.settings_may_do_load_failed_title),
                modifier = Modifier.align(Alignment.Center),
                description = error,
                action = stringResource(CoreR.string.common_try_again),
                onAction = { page.send(WhatMayItDoFeature.Action.Task) },
            )
            state.hasLoaded -> OpenCodeContentUnavailable(
                symbol = SFSymbol.Desktopcomputer,
                title = stringResource(R.string.settings_may_do_update_title),
                modifier = Modifier.align(Alignment.Center),
                description = stringResource(R.string.settings_may_do_update_description),
            )
        }
    }
}
