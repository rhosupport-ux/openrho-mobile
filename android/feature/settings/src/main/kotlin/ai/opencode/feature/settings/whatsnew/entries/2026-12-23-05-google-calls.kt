package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.smaller
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.googleCalls: WhatsNewEntry
    get() = smaller(
        id = "google-calls",
        day = "2026-12-23",
        title = localized(R.string.settings_whatsnew_entry_google_calls_title),
        symbol = "waveform",
        summary = localized(R.string.settings_whatsnew_entry_google_calls_summary),
    )
