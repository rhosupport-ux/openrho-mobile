package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.thoughts: WhatsNewEntry
    get() = feature(
        id = "thoughts",
        day = "2026-12-23",
        title = localized(R.string.settings_whatsnew_entry_thoughts_title),
        symbol = "brain",
        tint = Tint.purple,
        summary = localized(R.string.settings_whatsnew_entry_thoughts_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_thoughts_detail_1),
            localized(R.string.settings_whatsnew_entry_thoughts_detail_2),
            localized(R.string.settings_whatsnew_entry_thoughts_detail_3),
            localized(R.string.settings_whatsnew_entry_thoughts_detail_4),
        ),
        example = localized(R.string.settings_whatsnew_entry_thoughts_example),
    )
