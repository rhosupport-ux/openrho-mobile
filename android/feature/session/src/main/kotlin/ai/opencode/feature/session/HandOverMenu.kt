package ai.opencode.feature.session

import ai.opencode.core.dependencies.dependency
import ai.opencode.core.sharing.shared
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeIconSize
import ai.opencode.core.ui.SFSymbol
import ai.opencode.feature.system.SessionDirectory
import ai.opencode.feature.system.SystemAction
import ai.opencode.feature.system.SystemActionInbox
import ai.opencode.local.ThisPhone
import ai.opencode.server.ServerSharedKeys
import ai.opencode.server.friendlyName
import ai.opencode.server.isThisPhone
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource

/** "Continue on My Mac" in the menu of a chat with the phone's own model (iOS `HandOverMenu`): a row for each paired computer. */
@Composable
internal fun HandOverItems(sessionID: String, enabled: Boolean, onDone: () -> Unit) {
    val servers by remember { shared(ServerSharedKeys.savedServers).flow }.collectAsState()
    servers.filterNot { it.isThisPhone }.forEach { computer ->
        DropdownMenuItem(
            text = { Text(stringResource(R.string.session_hand_over, computer.friendlyName(among = servers))) },
            leadingIcon = { OpenCodeIcon(SFSymbol.Desktopcomputer, contentDescription = null, size = OpenCodeIconSize.small) },
            enabled = enabled,
            onClick = {
                onDone()
                dependency(ThisPhone).handOver(sessionID, computer) { copy ->
                    SystemActionInbox.shared.post(
                        SystemAction(SessionDirectory.serverKey(computer.persistenceID), SystemAction.Destination.Session(copy)),
                    )
                }
            },
            modifier = Modifier.testTag("session-menu-hand-over"),
        )
    }
}
