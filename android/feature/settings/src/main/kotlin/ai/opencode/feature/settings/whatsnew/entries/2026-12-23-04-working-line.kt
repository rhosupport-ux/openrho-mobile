package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.workingLine: WhatsNewEntry
    get() = feature(
        id = "working-line",
        day = "2026-12-23",
        title = localized(R.string.settings_whatsnew_entry_working_line_title),
        symbol = "ellipsis.bubble",
        tint = Tint.orange,
        summary = localized(R.string.settings_whatsnew_entry_working_line_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_working_line_detail_1),
            localized(R.string.settings_whatsnew_entry_working_line_detail_2),
            localized(R.string.settings_whatsnew_entry_working_line_detail_3),
        ),
        example = localized(R.string.settings_whatsnew_entry_working_line_example),
    )
