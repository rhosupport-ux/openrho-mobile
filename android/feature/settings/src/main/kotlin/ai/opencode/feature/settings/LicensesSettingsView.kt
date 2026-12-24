package ai.opencode.feature.settings

import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Settings › Open-Source Licenses: the notices of everything the app is built from, written by `tools/licenses.py`. */
@Composable
internal fun LicensesSettingsView(store: SettingsStore) {
    val context = LocalContext.current
    val parts by produceState(emptyList<String>()) {
        value = withContext(Dispatchers.IO) { licenseParts(context.assets.open("licenses/licenses.txt").bufferedReader().use { it.readText() }) }
    }
    SettingsPageScaffold(title = stringResource(R.string.settings_licenses_title), store = store) {
        items(parts) { part ->
            SelectionContainer {
                Text(
                    part, style = OpenCodeTextStyles.footnote, color = OpenCodeTheme.colors.text,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp),
                )
            }
        }
    }
}

/** One part per license, so a long text is laid out as it scrolls in. */
internal fun licenseParts(text: String): List<String> = text.split("─".repeat(24)).map(String::trim).filter(String::isNotEmpty)
