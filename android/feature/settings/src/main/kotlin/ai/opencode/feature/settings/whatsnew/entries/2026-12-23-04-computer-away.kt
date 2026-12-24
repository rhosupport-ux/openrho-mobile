package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.smaller
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.computerAway: WhatsNewEntry
    get() = smaller(
        id = "computer-away",
        day = "2026-12-23",
        title = localized(R.string.settings_whatsnew_entry_computer_away_title),
        symbol = "desktopcomputer",
        summary = localized(R.string.settings_whatsnew_entry_computer_away_summary),
    )
