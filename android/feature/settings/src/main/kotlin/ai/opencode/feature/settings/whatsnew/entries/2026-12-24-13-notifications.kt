package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.notifications: WhatsNewEntry
    get() = feature(
        id = "notifications",
        day = "2026-12-24",
        title = localized(R.string.settings_whatsnew_entry_notifications_title),
        symbol = "bell.badge.fill",
        tint = Tint.red,
        summary = localized(R.string.settings_whatsnew_entry_notifications_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_notifications_detail_1),
            localized(R.string.settings_whatsnew_entry_notifications_detail_2),
            localized(R.string.settings_whatsnew_entry_notifications_detail_3),
            localized(R.string.settings_whatsnew_entry_notifications_detail_4),
        ),
        example = localized(R.string.settings_whatsnew_entry_notifications_example),
    )
