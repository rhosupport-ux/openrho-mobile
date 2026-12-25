package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Destination
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.SettingsDestination
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.voicesFromEveryMaker: WhatsNewEntry
    get() = feature(
        id = "voices-from-every-maker",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_voices_from_every_maker_title),
        symbol = "waveform.and.person.filled",
        tint = Tint.purple,
        summary = localized(R.string.settings_whatsnew_entry_voices_from_every_maker_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_voices_from_every_maker_detail_1),
            localized(R.string.settings_whatsnew_entry_voices_from_every_maker_detail_2),
            localized(R.string.settings_whatsnew_entry_voices_from_every_maker_detail_3),
        ),
        example = localized(R.string.settings_whatsnew_entry_voices_from_every_maker_example),
        tryIt = Destination.Open(SettingsDestination.Voice),
    )
