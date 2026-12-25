package ai.opencode.feature.settings.phonemodels

import ai.opencode.core.dependencies.DependencyKey
import ai.opencode.phone.PhoneModelCard
import ai.opencode.phone.PhoneModelFailure
import ai.opencode.phone.PhoneModelHit
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow

/**
 * The phone's own models as Settings › Models on this phone sees them: what can run here, how far each download
 * is, and what Hugging Face has to offer. The one seam the page talks to, so it never touches a file or the web.
 */
data class PhoneModelsClient(
    /** False on a device the engine isn't made for. */
    val canRun: () -> Boolean = { true },
    /** Every model we offer or the person found, with how it runs here. */
    val catalog: suspend () -> List<PhoneModelOffer> = { emptyList() },
    /** The first value is the state now, so a page opened again catches up. */
    val states: () -> Flow<PhoneModelStates> = { emptyFlow() },
    /** Starts a download that outlives the page; the states say how it goes. True: mobile data is fine. */
    val load: suspend (PhoneModelCard, Boolean) -> Unit = { _, _ -> },
    val pause: suspend (String) -> Unit = {},
    val resume: suspend (String) -> Unit = {},
    val delete: suspend (String) -> Unit = {},
    val usedBytes: suspend () -> Long = { 0 },
    val freeBytes: suspend () -> Long = { 0 },
    val search: suspend (String) -> PhoneAnswer<List<PhoneModelHit>, PhoneSearchFailure> = { PhoneAnswer.Success(emptyList()) },
    val details: suspend (PhoneModelHit) -> PhoneAnswer<PhoneModelDetails, PhoneModelFailure> = {
        PhoneAnswer.Success(PhoneModelDetails(it.repo, "", it.isGated, emptyList()))
    },
    /** Makes a found file into a model and keeps its card beside the models, at the version its files were listed at. */
    val addFound: suspend (PhoneModelHit, PhoneModelFile, String) -> PhoneAnswer<PhoneModelOffer, PhoneModelFailure> = { _, _, _ ->
        PhoneAnswer.Failure(PhoneModelFailure.Other("Unstubbed"))
    },
    val link: suspend () -> PhoneLink = { PhoneLink.WiFi },
    /** Asks Hugging Face about the saved key. */
    val keyCheck: suspend () -> PhoneKeyCheck = { PhoneKeyCheck.NoKey },
    val inUse: () -> String? = { null },
    val use: suspend (String?) -> Unit = {},
) {
    companion object Key : DependencyKey<PhoneModelsClient> {
        override val liveValue: PhoneModelsClient by lazy { PhoneModelsLiveLibrary.shared.client() }
        override val testValue = PhoneModelsClient()
    }
}
