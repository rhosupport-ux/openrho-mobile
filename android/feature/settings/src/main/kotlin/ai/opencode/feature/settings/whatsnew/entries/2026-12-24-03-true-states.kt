package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.smaller
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.trueStates: WhatsNewEntry
    get() = smaller(
        id = "true-states",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_true_states_title),
        symbol = "pencil.line",
        summary = localized(R.string.settings_whatsnew_entry_true_states_summary),
    )
