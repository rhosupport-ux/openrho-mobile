package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.skins: WhatsNewEntry
    get() = feature(
        id = "skins",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_skins_title),
        symbol = "paintpalette",
        tint = Tint.purple,
        summary = localized(R.string.settings_whatsnew_entry_skins_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_skins_detail_1),
            localized(R.string.settings_whatsnew_entry_skins_detail_2),
        ),
        example = localized(R.string.settings_whatsnew_entry_skins_example),
    )
