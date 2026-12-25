package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.forYou: WhatsNewEntry
    get() = feature(
        id = "for-you",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_for_you_title),
        symbol = "rectangle.stack",
        tint = Tint.blue,
        summary = localized(R.string.settings_whatsnew_entry_for_you_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_for_you_detail_1),
            localized(R.string.settings_whatsnew_entry_for_you_detail_2),
        ),
        example = localized(R.string.settings_whatsnew_entry_for_you_example),
    )
