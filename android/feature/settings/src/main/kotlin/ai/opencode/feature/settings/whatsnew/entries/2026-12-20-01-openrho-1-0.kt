package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.openRho10: WhatsNewEntry
    get() = feature(
        id = "openrho-1-0",
        day = "2026-12-20",
        title = localized(R.string.settings_whatsnew_entry_openrho_1_0_title),
        symbol = "sparkles",
        tint = Tint.blue,
        summary = localized(R.string.settings_whatsnew_entry_openrho_1_0_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_openrho_1_0_detail_1),
            localized(R.string.settings_whatsnew_entry_openrho_1_0_detail_2),
            localized(R.string.settings_whatsnew_entry_openrho_1_0_detail_3),
        ),
        example = localized(R.string.settings_whatsnew_entry_openrho_1_0_example),
    )
