package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.smaller
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.credit: WhatsNewEntry
    get() = smaller(
        id = "credit",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_credit_title),
        symbol = "creditcard",
        summary = localized(R.string.settings_whatsnew_entry_credit_summary),
    )
