package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.smaller
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.wordsFromAPage: WhatsNewEntry
    get() = smaller(
        id = "words-from-a-page",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_words_from_a_page_title),
        symbol = "arrow.up.forward.app",
        summary = localized(R.string.settings_whatsnew_entry_words_from_a_page_summary),
    )
