package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.skillsAndConnectors: WhatsNewEntry
    get() = feature(
        id = "skills-and-connectors",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_skills_and_connectors_title),
        symbol = "switch.2",
        tint = Tint.purple,
        summary = localized(R.string.settings_whatsnew_entry_skills_and_connectors_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_skills_and_connectors_detail_1),
            localized(R.string.settings_whatsnew_entry_skills_and_connectors_detail_2),
            localized(R.string.settings_whatsnew_entry_skills_and_connectors_detail_3),
        ),
        example = localized(R.string.settings_whatsnew_entry_skills_and_connectors_example),
    )
