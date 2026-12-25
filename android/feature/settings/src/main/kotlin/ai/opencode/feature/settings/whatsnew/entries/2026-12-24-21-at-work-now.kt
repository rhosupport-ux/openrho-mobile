package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.atWorkNow: WhatsNewEntry
    get() = feature(
        id = "at-work-now",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_at_work_now_title),
        symbol = "desktopcomputer",
        tint = Tint.indigo,
        summary = localized(R.string.settings_whatsnew_entry_at_work_now_summary),
        details = listOf(localized(R.string.settings_whatsnew_entry_at_work_now_detail_1)),
        example = localized(R.string.settings_whatsnew_entry_at_work_now_example),
    )
