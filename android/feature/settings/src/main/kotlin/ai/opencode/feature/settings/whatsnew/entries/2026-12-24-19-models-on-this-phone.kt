package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.modelsOnThisPhone: WhatsNewEntry
    get() = feature(
        id = "models-on-this-phone",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_phone_models_title),
        symbol = "cpu",
        tint = Tint.mint,
        summary = localized(R.string.settings_whatsnew_entry_phone_models_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_phone_models_detail_1),
            localized(R.string.settings_whatsnew_entry_phone_models_detail_2),
        ),
        example = localized(R.string.settings_whatsnew_entry_phone_models_example),
    )
