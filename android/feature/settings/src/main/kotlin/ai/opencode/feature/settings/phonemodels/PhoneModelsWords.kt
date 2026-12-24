package ai.opencode.feature.settings.phonemodels

import ai.opencode.core.R as CoreR
import ai.opencode.core.strings.localized
import ai.opencode.core.ui.ThisDevice
import ai.opencode.feature.settings.R
import ai.opencode.phone.PhoneModelFailure
import ai.opencode.phone.PhoneModelVerdict
import java.text.NumberFormat

/** Sizes as a person reads them. */
object PhoneBytes {
    /** "2.7 GB", or "800 MB" for something small. */
    fun text(bytes: Long): String =
        if (bytes >= 1_000_000_000) gigabytes(bytes) else localized(R.string.settings_phone_models_megabytes, number(bytes, 1_000_000.0, 0))

    /** "2.7 GB": always in gigabytes, as a model's row reads. */
    fun gigabytes(bytes: Long): String = localized(R.string.settings_phone_models_gigabytes, number(bytes, 1_000_000_000.0, 1))

    /** "1.2 of 2.7 GB": one unit for both numbers. */
    fun progress(done: Long, of: Long): String =
        localized(R.string.settings_phone_models_progress, number(done, 1_000_000_000.0, 1), gigabytes(of))

    private fun number(bytes: Long, unit: Double, digits: Int): String = NumberFormat.getNumberInstance().run {
        minimumFractionDigits = digits
        maximumFractionDigits = digits
        format(maxOf(0L, bytes) / unit)
    }
}

/** What a failed download's button does, so the sentence and the button never drift apart. */
sealed interface PhoneFailureAction {
    data object TryAgain : PhoneFailureAction
    data object UseMobileData : PhoneFailureAction

    /** Hugging Face's page for the model, where the person accepts the maker's terms. */
    data class OpenPage(val repo: String) : PhoneFailureAction

    /** Takes the row away, and whatever part of the file came with it. */
    data object Remove : PhoneFailureAction
}

/** What happened and what to do. Apart from `:phone`'s own `words`, which the page does not show. */
val PhoneModelFailure.pageWords: String
    get() = when (this) {
        is PhoneModelFailure.NoSpace ->
            localized(R.string.settings_phone_models_no_space, PhoneBytes.text(needed), PhoneBytes.text(free), ThisDevice.name)
        PhoneModelFailure.NeedsWiFi -> localized(R.string.settings_phone_models_needs_wifi)
        PhoneModelFailure.Offline -> localized(R.string.settings_phone_models_offline)
        is PhoneModelFailure.Gated -> localized(R.string.settings_phone_models_gated)
        PhoneModelFailure.Gone -> localized(R.string.settings_phone_models_gone)
        PhoneModelFailure.WrongFile -> localized(R.string.settings_phone_models_wrong_file)
        is PhoneModelFailure.Other -> text
    }

val PhoneModelFailure.action: PhoneFailureAction
    get() = when (this) {
        is PhoneModelFailure.NoSpace, PhoneModelFailure.Offline, PhoneModelFailure.WrongFile, is PhoneModelFailure.Other ->
            PhoneFailureAction.TryAgain
        PhoneModelFailure.NeedsWiFi -> PhoneFailureAction.UseMobileData
        is PhoneModelFailure.Gated -> PhoneFailureAction.OpenPage(repo)
        PhoneModelFailure.Gone -> PhoneFailureAction.Remove
    }

val PhoneModelFailure.actionTitle: String
    get() = when (action) {
        PhoneFailureAction.TryAgain -> localized(CoreR.string.common_try_again)
        PhoneFailureAction.UseMobileData -> localized(R.string.settings_phone_models_use_mobile)
        is PhoneFailureAction.OpenPage -> localized(R.string.settings_phone_models_open_page)
        PhoneFailureAction.Remove -> localized(R.string.settings_phone_models_remove)
    }

/** The group a model stands under on the page. */
val PhoneModelVerdict.title: String
    get() = when (this) {
        PhoneModelVerdict.Well -> localized(R.string.settings_phone_models_runs_well_here)
        PhoneModelVerdict.Slowly -> localized(R.string.settings_phone_models_runs_slowly)
        PhoneModelVerdict.No -> localized(R.string.settings_phone_models_too_big, ThisDevice.name)
    }

val PhoneSearchFailure.words: String
    get() = when (this) {
        PhoneSearchFailure.Offline -> localized(R.string.settings_phone_models_search_offline)
        PhoneSearchFailure.WrongKey -> localized(R.string.settings_phone_models_search_wrong_key, ThisDevice.name)
        is PhoneSearchFailure.Other -> message
    }

val PhoneKeyCheck.words: String
    get() = when (this) {
        PhoneKeyCheck.Works -> localized(R.string.settings_phone_models_key_works)
        PhoneKeyCheck.WrongKey -> localized(R.string.settings_phone_models_key_wrong)
        PhoneKeyCheck.NoKey -> localized(R.string.settings_phone_models_key_none)
        PhoneKeyCheck.Offline -> localized(R.string.settings_phone_models_key_offline)
        is PhoneKeyCheck.Other -> message
    }
