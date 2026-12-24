package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.playBar: WhatsNewEntry
    get() = feature(
        id = "play-bar",
        day = "2026-12-23",
        title = localized(R.string.settings_whatsnew_entry_play_bar_title),
        symbol = "goforward.15",
        tint = Tint.blue,
        summary = localized(R.string.settings_whatsnew_entry_play_bar_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_play_bar_detail_1),
            localized(R.string.settings_whatsnew_entry_play_bar_detail_2),
        ),
        example = localized(R.string.settings_whatsnew_entry_play_bar_example),
    )
