package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.voiceOnThisPhone: WhatsNewEntry
    get() = feature(
        id = "voice-on-this-phone",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_phone_voice_title),
        symbol = "speaker.wave.2.fill",
        tint = Tint.indigo,
        summary = localized(R.string.settings_whatsnew_entry_phone_voice_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_phone_voice_detail_1),
            localized(R.string.settings_whatsnew_entry_phone_voice_detail_2),
        ),
        example = localized(R.string.settings_whatsnew_entry_phone_voice_example),
    )
