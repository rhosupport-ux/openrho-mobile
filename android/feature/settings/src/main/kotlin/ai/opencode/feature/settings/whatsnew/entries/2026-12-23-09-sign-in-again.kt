package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.smaller
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.signInAgain: WhatsNewEntry
    get() = smaller(
        id = "sign-in-again",
        day = "2026-12-23",
        title = localized(R.string.settings_whatsnew_entry_sign_in_again_title),
        symbol = "person.crop.circle",
        summary = localized(R.string.settings_whatsnew_entry_sign_in_again_summary),
    )
