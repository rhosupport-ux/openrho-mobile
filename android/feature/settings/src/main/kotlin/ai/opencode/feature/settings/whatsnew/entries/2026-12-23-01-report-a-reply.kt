package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Companion.feature
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry.Tint
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped

internal val WhatsNewShipped.reportAReply: WhatsNewEntry
    get() = feature(
        id = "report-a-reply",
        day = "2026-12-23",
        title = localized(R.string.settings_whatsnew_entry_report_a_reply_title),
        symbol = "exclamationmark.bubble",
        tint = Tint.orange,
        summary = localized(R.string.settings_whatsnew_entry_report_a_reply_summary),
        details = listOf(
            localized(R.string.settings_whatsnew_entry_report_a_reply_detail_1),
            localized(R.string.settings_whatsnew_entry_report_a_reply_detail_2),
        ),
        example = localized(R.string.settings_whatsnew_entry_report_a_reply_example),
    )
