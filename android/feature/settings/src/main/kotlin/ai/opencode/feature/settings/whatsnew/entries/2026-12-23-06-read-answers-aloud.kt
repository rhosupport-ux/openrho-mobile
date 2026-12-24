package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.smaller
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.readAnswersAloud: WhatsNewEntry
    get() = smaller(
        id = "read-answers-aloud",
        day = "2026-12-23",
        title = localized(R.string.settings_whatsnew_entry_read_answers_aloud_title),
        symbol = "speaker.wave.2",
        summary = localized(R.string.settings_whatsnew_entry_read_answers_aloud_summary),
    )
