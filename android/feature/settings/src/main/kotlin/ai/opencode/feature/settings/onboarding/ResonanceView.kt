package ai.opencode.feature.settings.onboarding

import ai.opencode.core.motion.rememberReduceMotion
import ai.opencode.core.tuning.TuningContext
import ai.opencode.core.tuning.TuningContextEffect
import ai.opencode.core.ui.ConfettiFall
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.rememberHighContrast
import ai.opencode.feature.settings.R
import ai.opencode.feature.settings.servers.CameraPermissionHost
import ai.opencode.server.OpenCodeServer
import ai.rhobear.design.orb.RhoOrbAtWork
import ai.rhobear.design.orb.RhoOrbWork
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ContentTransform
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.VisibilityThreshold
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlin.math.abs
import kotlin.math.max

/** The opening page's two ways on: the scenes, or straight to how to start. */
data class ResonanceOpening(val onShow: () -> Unit, val onSkip: () -> Unit)

/**
 * The Resonance onboarding's root: the field under every page, the page [screen] says shows, the
 * scanner's camera, the Add Server sheet and the deep link dialog. [onPasteLink] pairs from the
 * clipboard (the scanner's Paste Link). [opening] is what the first page's buttons do.
 */
@Composable
fun ResonanceView(
    screen: ResonanceScreen,
    entry: ResonanceManualEntry,
    onLinkChange: (String) -> Unit,
    onNameChange: (String) -> Unit,
    onPasswordChange: (String) -> Unit,
    onHeadersChange: (List<OpenCodeServer.Header>) -> Unit,
    send: (ResonanceFeature.Action) -> Unit,
    onDeepLinkCancel: (id: String) -> Unit,
    onDeepLinkPair: (id: String) -> Unit,
    onCopy: (text: String) -> Unit,
    onCopyErrorReport: () -> Unit,
    onPasteLink: () -> Unit,
    modifier: Modifier = Modifier,
    opening: ResonanceOpening = ResonanceOpening({}, {}),
    /** The first start's pages or the tabs lie over it: it rests. */
    isCovered: Boolean = false,
) {
    val reduceMotion = rememberReduceMotion()
    val highContrast = rememberHighContrast()
    val dark = OpenCodeTheme.colors.isDark
    val basePalette = remember(dark, highContrast) { ResonancePalette.make(dark, highContrast) }
    val cameraPalette = remember(basePalette, highContrast) { basePalette.overCamera(highContrast) }
    val palette = if (screen.isOverCamera) cameraPalette else basePalette
    val input = remember { ResonanceFieldInput() }
    val currentSend by rememberUpdatedState(send)
    val activity = LocalActivity.current

    TuningContextEffect(TuningContext.resonance)
    DisposableEffect(input) {
        ResonanceTunables.register()
        input.prepare()
        currentSend(ResonanceFeature.Action.Appeared)
        onDispose {
            input.touchEnded()
            if (activity?.isChangingConfigurations != true) currentSend(ResonanceFeature.Action.Disappeared)
        }
    }
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner, input) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_PAUSE) input.touchEnded()
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }
    CameraPermissionHost()

    val touchable = screen.deepLink == null && !screen.isManualOpen
    LaunchedEffect(touchable) {
        if (!touchable) input.touchEnded()
    }

    BackHandler(enabled = screen.page != ResonanceScreen.Page.Onboarding && !screen.isManualOpen && screen.deepLink == null) {
        when (screen.page) {
            ResonanceScreen.Page.Scan -> send(ResonanceFeature.Action.CancelScanTapped)
            is ResonanceScreen.Page.Pairing -> send(ResonanceFeature.Action.CancelPairingTapped)
            ResonanceScreen.Page.Failure -> send(ResonanceFeature.Action.FailureCancelTapped)
            ResonanceScreen.Page.Connected, ResonanceScreen.Page.Onboarding -> Unit
        }
    }

    val canvas = animateColorAsState(palette.canvas, ResonanceTunables.enter.animation(reduceMotion), label = "resonance.canvas")

    BoxWithConstraints(modifier.fillMaxSize().drawBehind { drawRect(canvas.value) }) {
        val density = LocalDensity.current
        val safeTop = WindowInsets.safeDrawing.getTop(density) / density.density
        val navigationBottom = WindowInsets.navigationBars.getBottom(density) / density.density
        val bottomPadding = max(BASE_BOTTOM, navigationBottom + 12f)
        // The same inset on both sides, so the pages stay centred under the mark beside a cutout.
        val layoutDirection = LocalLayoutDirection.current
        val sideInset = with(density) {
            max(
                WindowInsets.safeDrawing.getLeft(this, layoutDirection),
                WindowInsets.safeDrawing.getRight(this, layoutDirection),
            ).toDp()
        }
        val width = maxWidth.value
        val height = maxHeight.value
        val geometry = remember(width, height, safeTop, bottomPadding) {
            ResonanceGeometry(width, height - (bottomPadding - BASE_BOTTOM), safeTop)
        }
        val fontScale = density.fontScale
        val overflowed = remember(width, height, fontScale) { mutableStateOf(false) }
        val flowing = fontScale >= ResonanceLayout.FLOWING_FONT_SCALE || height < ResonanceLayout.FLOWING_HEIGHT || overflowed.value
        val textTop = remember { mutableFloatStateOf(Float.NaN) }
        val onOverflow = remember(overflowed) { { if (!overflowed.value) overflowed.value = true } }
        val onTextTop = remember(textTop, density) {
            { top: Float ->
                val old = textTop.floatValue
                if (old.isNaN() || abs(top - old) * density.density >= 1f) textTop.floatValue = top
            }
        }
        val layout = ResonancePageLayout(geometry, flowing, BASE_BOTTOM.dp + (bottomPadding - BASE_BOTTOM).dp, reduceMotion)

        val measured = textTop.floatValue.takeIf { !it.isNaN() && screen.page == ResonanceScreen.Page.Onboarding && !flowing }
        val scene = ResonanceFieldScene.make(screen, geometry, measured, isAccessibilitySize = flowing, highContrast = highContrast)

        ResonanceStatusBarEffect(lightIcons = !dark && !screen.isOverCamera)
        ResonanceCameraLayer(
            visible = screen.isOverCamera,
            isLocked = screen.isLocked,
            geometry = geometry,
            reduceMotion = reduceMotion,
            onCode = { currentSend(ResonanceFeature.Action.CodeFound(it)) },
        )
        ResonanceFieldView(scene, input, Modifier.fillMaxSize().clearAndSetSemantics {}, isCovered)
        if (!isCovered) ResonanceOrb(screen, scene, palette, reduceMotion)
        Box(Modifier.fillMaxSize().then(if (touchable) Modifier.resonanceFieldTouches(input) else Modifier))

        val enterOffset = with(density) { 10.dp.roundToPx() }
        val leaveOffset = with(density) { 8.dp.roundToPx() }
        AnimatedContent(
            targetState = screen,
            contentKey = { pageKind(it.page) },
            transitionSpec = { pageTransition(reduceMotion, enterOffset, leaveOffset) },
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = sideInset)
                .consumeWindowInsets(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)),
            label = "resonance.page",
        ) { shown ->
            val shownPalette = if (shown.isOverCamera) cameraPalette else basePalette
            ResonanceColumnWidth {
                when (shown.page) {
                    ResonanceScreen.Page.Onboarding -> {
                        // Straight from the pages over it to the scanner: its words don't flash by.
                        var isUnseen by remember { mutableStateOf(isCovered) }
                        if (isCovered) isUnseen = true else if (screen.page == ResonanceScreen.Page.Onboarding) isUnseen = false
                        Box(Modifier.alpha(if (isUnseen) 0f else 1f)) {
                            ResonanceOpeningPage(shownPalette, layout, opening, onOverflow, onTextTop)
                        }
                    }
                    ResonanceScreen.Page.Scan -> ResonanceScanPage(shown, shownPalette, layout, send, onPasteLink, onOverflow)
                    is ResonanceScreen.Page.Pairing -> ResonancePairingPage(shown, shownPalette, layout, send, onOverflow)
                    ResonanceScreen.Page.Connected -> Box {
                        ResonanceConnectedPage(shown, shownPalette, layout, onOverflow)
                        ConfettiFall()
                    }
                    ResonanceScreen.Page.Failure -> ResonanceFailurePage(shown, shownPalette, layout, send, onCopyErrorReport, onOverflow)
                }
            }
        }

        ResonanceStatusAnnouncement(screen)
        ResonanceManualSheet(
            isOpen = screen.isManualOpen,
            screen = screen,
            palette = basePalette,
            entry = entry,
            reduceMotion = reduceMotion,
            onLinkChange = onLinkChange,
            onNameChange = onNameChange,
            onPasswordChange = onPasswordChange,
            onHeadersChange = onHeadersChange,
            send = send,
        )
        val deepLink = screen.deepLink
        if (deepLink != null) {
            ResonanceDeepLinkDialog(deepLink, onCancel = { onDeepLinkCancel(deepLink.id) }, onPair = { onDeepLinkPair(deepLink.id) })
        }
    }
}

private const val BASE_BOTTOM = 28f

/** Where pages sit and whether they flow. */
@Immutable
internal data class ResonancePageLayout(
    val geometry: ResonanceGeometry,
    val flowing: Boolean,
    val bottomPadding: Dp,
    val reduceMotion: Boolean,
)

private fun pageKind(page: ResonanceScreen.Page): Int = when (page) {
    ResonanceScreen.Page.Onboarding -> 0
    ResonanceScreen.Page.Scan -> 1
    is ResonanceScreen.Page.Pairing -> 2
    ResonanceScreen.Page.Connected -> 3
    ResonanceScreen.Page.Failure -> 4
}

private fun AnimatedContentTransitionScope<ResonanceScreen>.pageTransition(
    reduceMotion: Boolean,
    enterOffset: Int,
    leaveOffset: Int,
): ContentTransform {
    val fadeInSpec = ResonanceTunables.enter.animation<Float>(reduceMotion, delaySeconds = 0.12)
    val fadeOutSpec = ResonanceTunables.exit.animation<Float>(reduceMotion)
    if (reduceMotion) {
        return (fadeIn(fadeInSpec) togetherWith fadeOut(fadeOutSpec)).using(null)
    }
    val leaving = if (initialState.page == ResonanceScreen.Page.Onboarding) -leaveOffset else enterOffset
    val enter = fadeIn(fadeInSpec) +
        slideInVertically(ResonanceTunables.enter.animation(false, delaySeconds = 0.08, visibilityThreshold = IntOffset.VisibilityThreshold)) { enterOffset }
    val exit = fadeOut(fadeOutSpec) +
        slideOutVertically(ResonanceTunables.exit.animation(false, visibilityThreshold = IntOffset.VisibilityThreshold)) { leaving }
    return (enter togetherWith exit).using(null)
}

/** Says the pairing status out loud as it changes; the pages' own words say it to the eye. */
@Composable
private fun ResonanceStatusAnnouncement(screen: ResonanceScreen) {
    val status = when (screen.page) {
        is ResonanceScreen.Page.Pairing -> stringResource(R.string.settings_resonance_pairing)
        ResonanceScreen.Page.Failure -> screen.failureTitle ?: stringResource(R.string.settings_resonance_failure_title)
        else -> null
    }
    Box(
        Modifier.size(1.dp).semantics {
            liveRegion = LiveRegionMode.Polite
            if (status != null) contentDescription = status
        },
    )
}

/** Our orb at the field's source: at rest it thinks, pairing it searches, and it ends in a check or a no. */
@Composable
private fun ResonanceOrb(screen: ResonanceScreen, scene: ResonanceFieldScene, palette: ResonancePalette, reduceMotion: Boolean) {
    val y = animateFloatAsState(scene.mark.y, ResonanceTunables.glide.animation(reduceMotion), label = "resonance.orb.y")
    val radius = animateFloatAsState(scene.orb, ResonanceTunables.glide.animation(reduceMotion), label = "resonance.orb.radius")
    AnimatedVisibility(!scene.isLive, enter = fadeIn(), exit = fadeOut()) {
        val side = (ResonanceGeometry.ORB_RADIUS / ORB_SHARE).dp
        RhoOrbAtWork(
            state = when (screen.page) {
                is ResonanceScreen.Page.Pairing -> RhoOrbWork.Searching
                ResonanceScreen.Page.Connected -> RhoOrbWork.Done
                ResonanceScreen.Page.Failure -> RhoOrbWork.Failed
                else -> RhoOrbWork.Thinking
            },
            ink = palette.fg,
            ball = OpenCodeTheme.colors.orb,
            still = reduceMotion,
            size = side,
            modifier = Modifier.graphicsLayer {
                val scale = radius.value / ResonanceGeometry.ORB_RADIUS
                scaleX = scale
                scaleY = scale
                translationX = (scene.mark.x.dp - side / 2).toPx()
                translationY = (y.value.dp - side / 2).toPx()
            }.clearAndSetSemantics {},
        )
    }
}

/** How much of its square the orb's radius takes; the rest is room for its balls. */
private const val ORB_SHARE = 0.315f

/** What OpenRho is, over the field: nobody lands in pairing. */
@Composable
private fun ResonanceOpeningPage(
    palette: ResonancePalette,
    layout: ResonancePageLayout,
    opening: ResonanceOpening,
    onOverflow: () -> Unit,
    onTextTop: (Float) -> Unit,
) {
    val buttons: @Composable () -> Unit = {
        ResonancePrimaryButton(stringResource(R.string.settings_start_show), palette, onClick = opening.onShow)
        ResonanceQuietButton(stringResource(R.string.settings_start_skip), palette, onClick = opening.onSkip)
    }
    val words: @Composable () -> Unit = {
        ResonanceMessage(stringResource(R.string.settings_start_title), palette, subtitle = stringResource(R.string.settings_start_intro))
    }
    if (!layout.flowing) {
        ResonancePinnedPage(
            geometry = layout.geometry,
            bottomPadding = layout.bottomPadding,
            bodyTop = null,
            onOverflow = onOverflow,
            onBodyTop = onTextTop,
            bodyGap = 23.dp,
            actions = { ResonanceActions { buttons() } },
        ) { words() }
    } else {
        ResonanceFlowPage(geometry = layout.geometry, bottomPadding = layout.bottomPadding, reservesMark = true, actions = { buttons() }) { words() }
    }
}
