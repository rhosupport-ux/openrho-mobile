package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.agentsModelsSounds: WhatsNewEntry
    get() = feature(
        id = "agents-models-sounds",
        day = "2026-12-23",
        title = localized(R.string.settings_whatsnew_entry_agents_models_sounds_title),
        symbol = "person.crop.circle",
        tint = Tint.blue,
        summary = localized(R.string.settings_whatsnew_entry_agents_models_sounds_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_agents_models_sounds_detail_1),
            localized(R.string.settings_whatsnew_entry_agents_models_sounds_detail_2),
        ),
        example = localized(R.string.settings_whatsnew_entry_agents_models_sounds_example),
    )
