package ai.opencode.feature.settings.whatsnew.entries

import ai.opencode.core.R as CoreR
import ai.opencode.core.features.LaunchFeatures
import ai.opencode.core.strings.localized
import ai.opencode.feature.settings.whatsnew.WhatsNewEntry
import ai.opencode.feature.settings.whatsnew.WhatsNewShipped
import ai.opencode.feature.system.notifications.SessionNotifications

// Android keeps it by hand. Add its line here in file-name order, newest first.

/**
 * Every shipped entry, newest first: by day, then by `NN` (higher is newer). The list is built
 * once per language, because each entry reads its text from string resources.
 */
internal val whatsNewShippedEntries: List<WhatsNewEntry>
    get() = synchronized(WhatsNewShipped) {
        val language = localized(CoreR.string.core_language_tag)
        if (language != builtForLanguage) {
            builtEntries = buildEntries()
            builtForLanguage = language
        }
        builtEntries
    }

private var builtForLanguage: String? = null
private var builtEntries: List<WhatsNewEntry> = emptyList()

private fun buildEntries(): List<WhatsNewEntry> =
    listOfNotNull(
        WhatsNewShipped.talkWhileItWorks,
        WhatsNewShipped.thumbs,
        WhatsNewShipped.atWorkNow,
        WhatsNewShipped.voiceOnThisPhone,
        WhatsNewShipped.modelsOnThisPhone,
        WhatsNewShipped.forYou,
        WhatsNewShipped.chatAndCode,
        WhatsNewShipped.timers,
        WhatsNewShipped.pictureInACall,
        WhatsNewShipped.skillsAndConnectors,
        WhatsNewShipped.licenses,
        WhatsNewShipped.notifications.takeIf { SessionNotifications.RELAY_URL.isNotEmpty() },
        WhatsNewShipped.messageButton,
        WhatsNewShipped.yourPlan.takeIf { LaunchFeatures.storePlans },
        WhatsNewShipped.myServers,
        WhatsNewShipped.skins,
        WhatsNewShipped.credit,
        WhatsNewShipped.filesPage,
        WhatsNewShipped.keys,
        WhatsNewShipped.voicesFromEveryMaker,
        WhatsNewShipped.pushedWork,
        WhatsNewShipped.trueStates,
        WhatsNewShipped.wordsFromAPage,
        WhatsNewShipped.bigThings,
        WhatsNewShipped.signInAgain,
        WhatsNewShipped.playBar,
        WhatsNewShipped.agentsModelsSounds,
        WhatsNewShipped.thoughts,
        WhatsNewShipped.readAnswersAloud,
        WhatsNewShipped.modelFacts,
        WhatsNewShipped.googleCalls,
        WhatsNewShipped.workingLine,
        WhatsNewShipped.computerAway,
        WhatsNewShipped.talk,
        WhatsNewShipped.reportAReply,
        WhatsNewShipped.rhobearSignIn,
        WhatsNewShipped.openRho10,
    )
