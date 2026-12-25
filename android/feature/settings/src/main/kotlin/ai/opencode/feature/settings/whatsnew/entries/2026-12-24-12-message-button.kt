package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.smaller
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.messageButton: WhatsNewEntry
    get() = smaller(
        id = "message-button",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_message_button_title),
        symbol = "waveform",
        summary = localized(R.string.settings_whatsnew_entry_message_button_summary),
    )
