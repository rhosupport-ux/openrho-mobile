package ai.opencode.feature.settings.start

import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.places.PlaceSign
import ai.opencode.feature.settings.start.StartFeature.Action
import ai.opencode.feature.settings.start.StartFeature.Page
import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/** The first start's steps: what you do, how you start, what it may use. */
internal const val START_STEPS = 3

/** Balls on a string; the blue one is where you are. */
@Composable
internal fun StartBeads(step: Int, modifier: Modifier = Modifier) {
    val colors = OpenCodeTheme.colors
    val words = stringResource(R.string.settings_start_step, step, START_STEPS)
    val blue = if (colors.isDark) Color(0xFF6FC4FF) else Color(0xFF1F6BFF)
    Box(modifier.semantics { contentDescription = words }, contentAlignment = Alignment.Center) {
        Box(Modifier.size(width = (START_STEPS * 20).dp, height = 1.dp).background(colors.tertiaryText.copy(alpha = 0.4f)))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            for (at in 1..START_STEPS) Box(Modifier.size(if (at == step) 12.dp else 7.dp).clip(CircleShape).background(if (at == step) blue else colors.tertiaryText))
        }
    }
}

/** The hand-drawn sign of a job in the catalog. */
internal fun jobSign(id: String): String = "f-" + if (id == "games") "gamer" else id

/** The first thing to ask for, in the words of their job; null until they said one. */
@Composable
fun firstJob(job: String?): String? = when (job) {
    "student" -> R.string.settings_start_first_student
    "developer" -> R.string.settings_start_first_developer
    "business" -> R.string.settings_start_first_business
    "creator" -> R.string.settings_start_first_creator
    "teacher" -> R.string.settings_start_first_teacher
    "maker" -> R.string.settings_start_first_maker
    "designer" -> R.string.settings_start_first_designer
    "games" -> R.string.settings_start_first_games
    else -> null
}?.let { stringResource(it) }

/** Sign in, connect a computer, or only look. */
@Composable
internal fun StartHow(send: (Action) -> Unit) {
    val rows = listOf(
        Triple("f-signin", R.string.settings_start_choose_sign_in to R.string.settings_start_how_sign_in, Page.SignIn),
        Triple("f-computer", R.string.settings_start_choose_computer to R.string.settings_start_how_computer, Page.Connect),
        Triple("f-question", R.string.settings_start_look to R.string.settings_start_how_look, null),
    )
    for ((sign, words, page) in rows) {
        StartRow(
            { PlaceSign(sign, 44.dp, OpenCodeTheme.colors.text) },
            stringResource(words.first), stringResource(words.second), { send(Action.Chosen(page)) },
        )
    }
}

/** What the phone may do for them; each switch is the system's own question, and off is fine. */
@Composable
internal fun StartMay() {
    val context = LocalContext.current
    var asked by remember { mutableIntStateOf(0) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { asked++ }
    val rows = listOfNotNull(
        // Before Android 13 telling needs no yes.
        if (Build.VERSION.SDK_INT >= 33) Triple("f-bell", R.string.settings_start_may_tell to R.string.settings_start_may_tell_note, Manifest.permission.POST_NOTIFICATIONS) else null,
        Triple("f-say", R.string.settings_start_may_hear to R.string.settings_start_may_hear_note, Manifest.permission.RECORD_AUDIO),
        Triple("f-photo", R.string.settings_start_may_see to R.string.settings_start_may_see_note, Manifest.permission.CAMERA),
    )
    for ((sign, words, permission) in rows) {
        val on = remember(asked) { context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED }
        Row(
            Modifier.fillMaxWidth().heightIn(min = 64.dp).clip(CARD).background(startFill)
                // Only the phone's settings take a yes back.
                .toggleable(on, enabled = !on, role = Role.Switch) { ask.launch(permission) }
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            PlaceSign(sign, 36.dp, OpenCodeTheme.colors.text)
            Column(Modifier.weight(1f)) {
                Text(stringResource(words.first), style = strong(16), color = OpenCodeTheme.colors.text)
                Text(stringResource(words.second), style = OpenCodeTextStyles.footnote, color = OpenCodeTheme.colors.secondaryText)
            }
            Switch(checked = on, onCheckedChange = null)
        }
    }
    StartNote(stringResource(R.string.settings_start_may_note))
}
