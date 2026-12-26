package ai.opencode.app

import java.util.UUID
import ai.opencode.server.PairingPictureClient
import ai.opencode.core.sharing.SharedKey
import ai.opencode.core.dependencies.UuidClient
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.haptics.Haptic
import ai.opencode.core.haptics.HapticsClient
import ai.opencode.core.log.AppLog
import ai.opencode.core.sharing.InstallHistory
import ai.opencode.core.sharing.SharedKeys
import ai.opencode.core.sharing.installHistory
import ai.opencode.core.sharing.shared
import ai.opencode.core.store.Effect
import ai.opencode.core.store.Reduced
import ai.opencode.core.store.cancellable
import ai.opencode.core.strings.localized
import ai.opencode.core.ui.ThisDevice
import ai.opencode.feature.drawer.HomeFeature
import ai.opencode.feature.drawer.notices.AccessibilityAnnouncer
import ai.opencode.server.LocalNetworkPermission
import ai.opencode.server.OpenCodeClient
import ai.opencode.server.OpenCodeClientError
import ai.opencode.server.OpenCodePairingLink
import ai.opencode.server.OpenCodeServer
import ai.opencode.server.friendlyName

/*
 * Everything pairing in one place. Validating a pasted or scanned code, an unsolicited link waiting
 * for confirmation, redeeming it, and where a pairing lands once its computer's sessions load.
 * The install's first computer opens a ready session, another new computer opens the drawer
 * on its sessions, and re-pairing a known one stays put. Every pairing that lands plays the
 * handshake: `success` and, for TalkBack, the computer's name.
 */

enum class PairingArrival {
    /** This install's first computer ever: a new session in its latest project. */
    firstComputer,

    /** A computer no saved server is or shares an address with. */
    newComputer,
    knownComputer,
    ;

    companion object {
        fun of(server: OpenCodeServer, saved: List<OpenCodeServer>, history: InstallHistory): PairingArrival = when {
            saved.isEmpty() && history != InstallHistory.paired -> firstComputer
            server.isNewComputer(saved) -> newComputer
            else -> knownComputer
        }

        /** A typed address or a computer of the account: null unless it is the install's first, which lands as a paired one does. */
        fun ofFirst(server: OpenCodeServer, saved: List<OpenCodeServer>): PairingArrival? =
            of(server, saved, shared(SharedKeys.installHistory).value).takeIf { it == firstComputer }
    }
}

/**
 * The pairing's Home just loaded. Anything the person asked for on the way in ([asked]: a share,
 * notification or system action) wins over where the pairing would take them; the handshake
 * plays either way, unless [handshake] is false because the onboarding plays its own.
 * The install's first computer opens a ready session in its latest project
 * (`HomeFeature.Action.FirstComputerPaired`); any other new computer opens the drawer.
 */
internal fun landPairing(arrival: PairingArrival?, server: OpenCodeServer, asked: Boolean, handshake: Boolean = true): Effect<AppFeature.Action> {
    if (arrival == null) return Effect.none()
    if (handshake) {
        dependency(HapticsClient).play(Haptic.success)
        dependency(AccessibilityAnnouncer).announce(localized(R.string.app_pairing_connected_announcement, server.friendlyName), false)
    }
    if (asked) return Effect.none()
    return when (arrival) {
        PairingArrival.firstComputer -> Effect.send(AppFeature.Action.Home(HomeFeature.Action.FirstComputerPaired))
        PairingArrival.newComputer -> Effect.send(AppFeature.Action.Home(HomeFeature.Action.PairedComputerOpened))
        PairingArrival.knownComputer -> Effect.none()
    }
}

/** A pasted or scanned code, as a target to redeem, or as the reason it isn't one. */
internal fun validatePairing(text: String): Result<OpenCodePairingLink> {
    val link = OpenCodePairingLink.decodeCopied(text)
    if (link == null) {
        // A code with one address the app can't use names it, rather than "isn't a pairing code".
        val unusable = OpenCodePairingLink.unusableAddress(text)
            ?: return Result.failure(OpenCodeClientError(invalidPairingCodeMessage))
        return Result.failure(OpenCodeClientError(unusableAddressMessage(unusable)))
    }
    // `opencode pair` reports whatever the service is bound to. If that's only loopback, no
    // amount of retrying will help — say so precisely.
    if (link.isLoopback) return Result.failure(OpenCodeClientError(loopbackPairingMessage))
    return Result.success(link.normalizedForRedemption)
}

/**
 * What a failed pairing says beside Paste: a code that isn't a pairing link at all reads as one,
 * not as the long "run opencode pair" hint.
 */
internal fun pairingProblem(message: String): String =
    if (message == invalidPairingCodeMessage) AppFeature.NOT_A_PAIRING_LINK_MESSAGE else message

/**
 * An unsolicited pairing link (an opened link, a transcript or browser tap) waits for
 * confirmation; one arriving while another waits is ignored.
 */
internal fun requestPairing(text: String, state: AppFeature.State): Reduced<AppFeature.State, AppFeature.Action> {
    LaunchBloomController.completeColdLaunch()
    val pending = state.pendingPairing
    if (pending != null) {
        val count = state.ignoredPendingPairingCount + 1
        AppLog.app.info { "pairing link ignored while pending id=${pending.id} ignoredCount=$count" }
        return Reduced(state.copy(ignoredPendingPairingCount = count))
    }
    val result = validatePairing(text)
    val link = result.getOrNull()
    if (link == null) {
        dependency(HapticsClient).play(Haptic.error)
        return Reduced(state.copy(pairingError = result.exceptionOrNull()?.message))
    }
    return Reduced(
        state.copy(
            pairingError = null,
            ignoredPendingPairingCount = 0,
            pendingPairing = AppFeature.PendingPairing(
                id = dependency(UuidClient).next().toString(),
                link = link,
                replacedServerNames = link.replacedServers(state.knownServers).map { it.displayName },
            ),
        ),
    )
}

/** The person confirmed the waiting link: leave Home and redeem it. */
internal fun beginPairing(link: OpenCodePairingLink, state: AppFeature.State): Reduced<AppFeature.State, AppFeature.Action> {
    val next = leaveHome(
        state.copy(
            pendingPairing = null,
            ignoredPendingPairingCount = 0,
            pairingError = null,
            isScanningPairingCode = false,
            isEditingServer = false,
            editingSavedServer = null,
            manualEntryDraft = null,
        ),
    )
    dependency(HapticsClient).play(Haptic.tap)
    return redeem(link, next)
}

/** Exchange a one-time pairing link for a token, then connect normally. */
internal fun redeem(link: OpenCodePairingLink, state: AppFeature.State): Reduced<AppFeature.State, AppFeature.Action> {
    val normalized = link.normalizedForRedemption
    val generation = state.connectionGeneration + 1
    val attempt = AppFeature.ConnectionAttempt(id = generation, server = normalized.server)
    var recorded = state
    if (state.resonance.isShowing) {
        recorded = state.copy(
            resonance = state.resonance.copy(retryLink = normalized, manualAttempt = false),
            resonanceRetryArrival = null,
        )
    }
    val next = recorded.copy(
        pendingNotification = null,
        connection = AppFeature.State.Connection.Pairing,
        connectionGeneration = generation,
        connectionAttempt = attempt,
    )
    val client = dependency(OpenCodeClient)
    val localNetwork = dependency(LocalNetworkPermission)
    return Reduced(
        next,
        Effect.run<AppFeature.Action> { send ->
            if (localNetwork.blocks(normalized.server)) localNetwork.request()
            val result = try {
                Result.success(client.redeemPairing(normalized))
            } catch (error: OpenCodeClientError) {
                Result.failure(error)
            }
            send(AppFeature.Action.PairingRedeemed(attempt.id, result))
        }.cancellable(AppFeature.CancelID.Health, cancelInFlight = true),
    )
}

internal val invalidPairingCodeMessage: String
    get() = localized(R.string.app_pairing_invalid_code)

internal fun unusableAddressMessage(unusable: OpenCodePairingLink.UnusableAddress): String =
    localized(R.string.app_pairing_unusable_address, unusable.address, unusable.reason)

internal val loopbackPairingMessage: String
    get() = localized(R.string.app_pairing_loopback, ThisDevice.casualName)

/** The picture over the app. [text] is the code as read, never logged; null for a computer of the account, which only plays. */
data class PairingPictureState(val picture: Int, val text: String?, val naming: String? = null, val confirmed: Boolean = false) {
    override fun toString() = "PairingPictureState(picture=$picture, confirmed=$confirmed)"
}

/** A code whose computer draws a picture: tell it the code was read, and ask. Nothing is redeemed. */
internal fun pairingAsks(
    state: AppFeature.State,
    link: OpenCodePairingLink,
    asking: PairingPictureState,
    tap: Boolean,
): Reduced<AppFeature.State, AppFeature.Action> {
    // The camera may still see the code it just read.
    if (state.pairingPicture != null) return Reduced(state)
    if (tap) dependency(HapticsClient).play(Haptic.tap)
    val computer = dependency(PairingPictureClient)
    val localNetwork = dependency(LocalNetworkPermission)
    return Reduced(
        state.copy(
            pasteError = null,
            pendingPairing = null,
            ignoredPendingPairingCount = 0,
            pairingError = null,
            isScanningPairingCode = false,
            // A pasted link came from the Add Server sheet, a window of its own that would cover the question.
            isEditingServer = false,
            editingSavedServer = null,
            manualEntryDraft = null,
            pairingPicture = asking,
        ),
        Effect.run<AppFeature.Action> {
            if (localNetwork.blocks(link.server)) localNetwork.request()
            computer.seen(link)
        },
    )
}

internal fun AppFeature.pairingPictureConfirmed(state: AppFeature.State): Reduced<AppFeature.State, AppFeature.Action> {
    val asking = state.pairingPicture?.takeUnless { it.confirmed } ?: return Reduced(state)
    val text = asking.text ?: return Reduced(state)
    return pair(state.copy(pairingPicture = asking.copy(confirmed = true)), text, tap = true, naming = asking.naming, seen = true)
}

private val phoneDeviceKey = SharedKey.appStorage("pairing-phone-id", "")

/** This install's id for the shared picture table, made the first time. */
internal fun phoneDeviceID(): String {
    val kept = shared(phoneDeviceKey)
    if (kept.value.isEmpty()) kept.set(UUID.randomUUID().toString())
    return kept.value
}
