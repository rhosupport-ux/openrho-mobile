package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.chatAndCode: WhatsNewEntry
    get() = feature(
        id = "chat-and-code",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_chat_and_code_title),
        symbol = "rectangle.split.2x1",
        tint = Tint.teal,
        summary = localized(R.string.settings_whatsnew_entry_chat_and_code_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_chat_and_code_detail_1),
            localized(R.string.settings_whatsnew_entry_chat_and_code_detail_2),
            localized(R.string.settings_whatsnew_entry_chat_and_code_detail_3),
        ),
        example = localized(R.string.settings_whatsnew_entry_chat_and_code_example),
    )
