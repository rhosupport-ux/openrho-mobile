package ai.opencode.feature.session

import ai.opencode.core.store.StoreOf
import ai.opencode.core.store.observe
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.feature.composer.OpenCodeBottomSheet
import ai.opencode.server.model.ChatConnector
import ai.opencode.server.model.about
import ai.opencode.server.model.costOf
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import java.text.NumberFormat

/**
 * The Chat side's + menu, Connectors: one row per connector with its switch, what it does and what it adds. A connector
 * that is not connected says so and has no switch: it is connected on the computer.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SessionChatConnectorsSheet(
    store: StoreOf<SessionFeature.State, SessionFeature.Action>,
    onDismiss: () -> Unit,
) {
    val chat by store.observe { it.chatConnectorsShown }
    val failed by store.observe { it.chatConnectors.failed }
    val colors = OpenCodeTheme.colors
    OpenCodeBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        modifier = Modifier.testTag("chat-connectors"),
    ) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding()
                .padding(horizontal = 24.dp).padding(bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                stringResource(R.string.session_chat_connectors_title),
                Modifier.semantics { heading() },
                style = OpenCodeTextStyles.title2,
                color = colors.text,
            )
            if (failed != null) {
                Text(
                    stringResource(R.string.session_chat_connector_failed, failed.orEmpty()),
                    style = OpenCodeTextStyles.body,
                    color = colors.destructive,
                )
            }
            val shown = chat
            if (shown == null) {
                Text(stringResource(R.string.session_chat_connectors_loading), style = OpenCodeTextStyles.body, color = colors.secondaryText)
            } else if (shown.connectors.isEmpty()) {
                Text(stringResource(R.string.session_chat_connectors_empty), style = OpenCodeTextStyles.body, color = colors.secondaryText)
            } else {
                for (connector in shown.connectors) {
                    ConnectorRow(connector) { on -> store.send(SessionFeature.Action.ChatConnectorToggled(connector.server, on)) }
                }
                Text(
                    if (costOf(shown) > 0) {
                        stringResource(R.string.session_chat_connectors_cost, number(about(costOf(shown))))
                    } else {
                        stringResource(R.string.session_chat_connectors_free)
                    },
                    style = OpenCodeTextStyles.footnote,
                    color = colors.secondaryText,
                )
            }
        }
    }
}

@Composable
private fun ConnectorRow(connector: ChatConnector, onTurn: (Boolean) -> Unit) {
    if (connector.connected) {
        Row(
            Modifier.fillMaxWidth().toggleable(value = connector.on, role = Role.Switch, onValueChange = onTurn)
                .padding(vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            ConnectorText(connector)
            Switch(checked = connector.on, onCheckedChange = null)
        }
    } else {
        Row(
            Modifier.fillMaxWidth().padding(vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            ConnectorText(connector)
        }
    }
}

@Composable
private fun RowScope.ConnectorText(connector: ChatConnector) {
    val colors = OpenCodeTheme.colors
    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(connector.name, style = OpenCodeTextStyles.body, color = colors.text)
        connector.does?.takeIf { it.isNotEmpty() }?.let {
            Text(it, style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
        }
        if (connector.connected) {
            Text(
                stringResource(R.string.session_chat_connectors_each, number(about(connector.tokens))),
                style = OpenCodeTextStyles.footnote,
                color = colors.secondaryText,
            )
        } else {
            Text(stringResource(R.string.session_chat_connectors_not_ready), style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
            Text(stringResource(R.string.session_chat_connectors_connect_hint), style = OpenCodeTextStyles.footnote, color = colors.secondaryText)
        }
    }
}

private fun number(tokens: Int): String = NumberFormat.getIntegerInstance().format(tokens)
