package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.keys: WhatsNewEntry
    get() = feature(
        id = "keys",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_keys_title),
        symbol = "key.fill",
        tint = Tint.brown,
        summary = localized(R.string.settings_whatsnew_entry_keys_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_keys_detail_1),
            localized(R.string.settings_whatsnew_entry_keys_detail_2),
            localized(R.string.settings_whatsnew_entry_keys_detail_3),
            localized(R.string.settings_whatsnew_entry_keys_detail_4),
        ),
        example = localized(R.string.settings_whatsnew_entry_keys_example),
    )
