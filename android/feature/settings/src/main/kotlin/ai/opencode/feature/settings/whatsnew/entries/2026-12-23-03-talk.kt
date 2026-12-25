package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.talk: WhatsNewEntry
    get() = feature(
        id = "talk",
        day = "2026-12-23",
        title = localized(R.string.settings_whatsnew_entry_talk_title),
        symbol = "waveform",
        tint = Tint.indigo,
        summary = localized(R.string.settings_whatsnew_entry_talk_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_talk_detail_1),
            localized(R.string.settings_whatsnew_entry_talk_detail_2),
            localized(R.string.settings_whatsnew_entry_talk_detail_3),
            localized(R.string.settings_whatsnew_entry_talk_detail_4),
            localized(R.string.settings_whatsnew_entry_talk_detail_5),
        ),
        example = localized(R.string.settings_whatsnew_entry_talk_example),
    )
