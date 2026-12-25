package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.terminals: WhatsNewEntry
    get() = feature(
        id = "terminals",
        day = "2026-12-25",
        title = localized(R.string.settings_whatsnew_entry_terminals_title),
        symbol = "terminal",
        tint = Tint.indigo,
        summary = localized(R.string.settings_whatsnew_entry_terminals_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_terminals_detail_1),
            localized(R.string.settings_whatsnew_entry_terminals_detail_2),
            localized(R.string.settings_whatsnew_entry_terminals_detail_3),
            localized(R.string.settings_whatsnew_entry_terminals_detail_4),
        ),
        example = localized(R.string.settings_whatsnew_entry_terminals_example),
    )
