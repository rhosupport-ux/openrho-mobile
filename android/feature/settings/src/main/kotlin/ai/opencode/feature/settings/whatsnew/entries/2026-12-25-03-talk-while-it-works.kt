package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.talkWhileItWorks: WhatsNewEntry
    get() = feature(
        id = "talk-while-it-works",
        day = "2026-12-25",
        title = localized(R.string.settings_whatsnew_entry_talk_while_title),
        symbol = "waveform",
        tint = Tint.purple,
        summary = localized(R.string.settings_whatsnew_entry_talk_while_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_talk_while_detail_1),
            localized(R.string.settings_whatsnew_entry_talk_while_detail_2),
            localized(R.string.settings_whatsnew_entry_talk_while_detail_3),
        ),
        example = localized(R.string.settings_whatsnew_entry_talk_while_example),
    )
