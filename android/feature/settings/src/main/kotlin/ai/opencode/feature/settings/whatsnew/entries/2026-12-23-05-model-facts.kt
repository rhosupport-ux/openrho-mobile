package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.smaller
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.modelFacts: WhatsNewEntry
    get() = smaller(
        id = "model-facts",
        day = "2026-12-23",
        title = localized(R.string.settings_whatsnew_entry_model_facts_title),
        symbol = "eye",
        summary = localized(R.string.settings_whatsnew_entry_model_facts_summary),
    )
