package ai.opencode.feature.settings.servers

import ai.opencode.core.R as CoreR
import ai.opencode.core.dependencies.PasteboardClient
import ai.opencode.core.dependencies.dependency
import ai.opencode.core.ui.AppearanceColorScheme
import ai.opencode.core.ui.OpenCodeAlertDialog
import ai.opencode.core.ui.OpenCodeButtonDefaults
import ai.opencode.core.ui.OpenCodeFonts
import ai.opencode.core.ui.OpenCodeIcon
import ai.opencode.core.ui.OpenCodeRadius
import ai.opencode.core.ui.OpenCodeSecondaryButton
import ai.opencode.core.ui.OpenCodeShape
import ai.opencode.core.ui.OpenCodeSurfaces
import ai.opencode.core.ui.OpenCodeTextStyles
import ai.opencode.core.ui.OpenCodeTheme
import ai.opencode.core.ui.OpenCodeTopBar
import ai.opencode.core.ui.accessibilityFocusRequest
import ai.opencode.core.ui.openCodeHairline
import ai.opencode.core.ui.rememberAccessibilityFocusRequest
import ai.opencode.core.ui.rememberAppAppearance
import ai.opencode.feature.settings.R
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LifecycleResumeEffect

/**
 * The camera scanner for the QR code `opencode pair` prints, presented full screen by `:app` (“Scan
 * Pairing Code”).
 *
 * Honest about the camera, with a paste path every time: without a camera it asks for the pairing
 * link to be pasted; with access off it offers Open Settings (when Android would no longer ask) and
 * Paste Pairing Link. Otherwise it asks for access once, then shows the camera under a viewfinder,
 * with Paste in the bar. One code per presentation.
 *
 * The scanner doesn't validate: [onScanned] gets the raw text (a scanned code or the clipboard's
 * non-blank text: `{"code","urls"}` JSON, an `opencode.ai/pair` page, a deep link or a single
 * `…/auth/connect/…` https URL), which `:app` decodes with `OpenCodePairingLink.decode`, plays
 * its success or error haptic for, and redeems. Never log it.
 *
 * Place it where a [CameraPermissionHost] can register (this view adds its own).
 *
 * @param onScanned the code's or clipboard's text.
 * @param onCancel Cancel in the bar.
 */
@Composable
fun PairingScannerView(
    onScanned: (String) -> Unit,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val pasteboard = remember { dependency(PasteboardClient) }
    var pasteFailed by rememberSaveable { mutableStateOf(false) }
    CodeScannerView(
        words = ScannerWords(
            title = stringResource(R.string.settings_servers_scan_pairing_code),
            hint = stringResource(R.string.settings_pairing_computer_hint),
            noCamera = stringResource(R.string.settings_pairing_no_camera_message),
            cameraOff = stringResource(R.string.settings_pairing_camera_off_message),
        ),
        otherWay = ScannerOtherWay(
            label = stringResource(R.string.settings_pairing_paste_link),
            barLabel = stringResource(R.string.settings_pairing_paste),
            symbol = "doc.on.clipboard",
        ) {
            val text = pasteboard.string()
            if (text.isNullOrBlank()) pasteFailed = true else onScanned(text)
        },
        onScanned = onScanned,
        onCancel = onCancel,
        modifier = modifier,
    ) {
        if (pasteFailed) {
            OpenCodeAlertDialog(
                onDismissRequest = { pasteFailed = false },
                confirmButton = { TextButton(onClick = { pasteFailed = false }) { Text(stringResource(CoreR.string.common_ok)) } },
                title = { Text(stringResource(R.string.settings_pairing_nothing_to_paste_title)) },
                text = { Text(stringResource(R.string.settings_pairing_nothing_to_paste_message)) },
            )
        }
    }
}

/** What a scanner says: its title, where the code is, and what to do without a camera or without access to it. */
internal class ScannerWords(val title: String, val hint: String, val noCamera: String, val cameraOff: String)

/**
 * The way in without the camera. [label] is its button when the camera can't be used; over a running camera it is
 * [barLabel] in the bar, or [hintLabel] under the hint.
 */
internal class ScannerOtherWay(
    val label: String,
    val barLabel: String? = null,
    val hintLabel: String? = null,
    val symbol: String? = null,
    val onTap: () -> Unit,
)

/** The camera under a viewfinder, always with another way in. One code per presentation. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun CodeScannerView(
    words: ScannerWords,
    otherWay: ScannerOtherWay,
    onScanned: (String) -> Unit,
    onCancel: () -> Unit,
    modifier: Modifier = Modifier,
    dialogs: @Composable () -> Unit = {},
) {
    CameraPermissionHost()
    val camera = remember { dependency(ServerCameraClient) }
    val isCameraAvailable = remember { camera.isAvailable() }
    var cameraAccess by remember { mutableStateOf(camera.authorization()) }
    val isAccessDenied = cameraAccess == CameraAuthorization.denied
    // Coming back from system Settings with access turned on shows the camera.
    LifecycleResumeEffect(Unit) {
        if (cameraAccess == CameraAuthorization.denied && camera.authorization() == CameraAuthorization.authorized) {
            cameraAccess = CameraAuthorization.authorized
        }
        onPauseOrDispose {}
    }

    // The capture session starts only once access is granted: asked while the prompt is up, it
    // wouldn't start after Allow, so the camera waits for the answer.
    LaunchedEffect(Unit) {
        if (cameraAccess != CameraAuthorization.notDetermined || !isCameraAvailable) return@LaunchedEffect
        camera.authorize()
        cameraAccess = camera.authorization()
    }

    // VoiceOver starts on the navigation title, a header, and comes back to it once the camera
    // prompt is answered; TalkBack would start on Cancel.
    val titleFocus = rememberAccessibilityFocusRequest(cameraAccess)

    val appearance = rememberAppAppearance()
    OpenCodeTheme(theme = appearance.theme, appearance = AppearanceColorScheme.Dark) {
        Scaffold(
            modifier = modifier,
            containerColor = OpenCodeTheme.colors.canvas,
            topBar = {
                OpenCodeTopBar(
                    centerTitle = true,
                    hairline = false,
                    containerColor = OpenCodeTheme.colors.canvas,
                    contentColor = OpenCodeTheme.colors.text,
                    title = {
                        Text(
                            words.title,
                            style = OpenCodeTextStyles.headline,
                            modifier = Modifier.accessibilityFocusRequest(titleFocus).semantics { heading() },
                        )
                    },
                    navigation = { ScannerBarButton(stringResource(CoreR.string.common_cancel), onClick = onCancel) },
                    actions = {
                        if (isCameraAvailable && !isAccessDenied && otherWay.barLabel != null) {
                            ScannerBarButton(otherWay.barLabel, onClick = otherWay.onTap)
                        }
                    },
                )
            },
        ) { padding ->
            Box(Modifier.fillMaxSize().background(OpenCodeTheme.colors.canvas)) {
                when {
                    !isCameraAvailable -> ScannerFallback(
                        symbol = "camera.metering.unknown",
                        title = stringResource(R.string.settings_pairing_no_camera_title),
                        message = words.noCamera,
                        settings = false,
                        onOpenSettings = camera.openSettings,
                        otherWay = otherWay,
                        modifier = Modifier.padding(padding),
                    )
                    isAccessDenied -> ScannerFallback(
                        symbol = "camera.fill",
                        title = stringResource(R.string.settings_pairing_camera_off_title),
                        message = words.cameraOff,
                        settings = true,
                        onOpenSettings = camera.openSettings,
                        otherWay = otherWay,
                        modifier = Modifier.padding(padding),
                    )
                    else -> {
                        if (cameraAccess == CameraAuthorization.authorized) {
                            QRCameraPreview(isRunning = true, once = true, onScanned = onScanned, modifier = Modifier.fillMaxSize())
                        }
                        CodeViewfinder(words.hint, otherWay, Modifier.padding(padding))
                    }
                }
            }
        }
        dialogs()
    }
}

/** The bar's text controls: plain labels with the desktop's control corners for the press state. */
@Composable
private fun ScannerBarButton(label: String, onClick: () -> Unit) {
    TextButton(
        onClick = onClick,
        shape = OpenCodeShape.control,
        colors = ButtonDefaults.textButtonColors(contentColor = OpenCodeTheme.colors.text),
    ) {
        Text(label, style = OpenCodeTextStyles.subheadline.copy(fontWeight = FontWeight.Medium))
    }
}

@Composable
private fun CodeViewfinder(hint: String, otherWay: ScannerOtherWay, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        Spacer(Modifier.weight(1f))
        Box(
            Modifier
                .size(250.dp)
                .drawBehind { drawViewfinder(Color.White) }
                .clearAndSetSemantics {},
        )
        Spacer(Modifier.weight(1f))
        Column(
            Modifier
                .padding(start = 24.dp, end = 24.dp, bottom = 32.dp)
                .background(OpenCodeSurfaces.color.copy(alpha = 0.92f), OpenCodeShape.panel)
                .openCodeHairline(OpenCodeShape.panel)
                .padding(horizontal = 20.dp, vertical = 14.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(stringResource(R.string.settings_pairing_point_camera), style = OpenCodeTextStyles.headline, color = OpenCodeTheme.colors.text, textAlign = TextAlign.Center)
            Text(
                hint,
                style = OpenCodeTextStyles.subheadline,
                color = OpenCodeTheme.colors.secondaryText,
                textAlign = TextAlign.Center,
            )
            otherWay.hintLabel?.let { ScannerBarButton(it, onClick = otherWay.onTap) }
        }
    }
}

/**
 * The viewfinder: four bold corner marks around a window with the desktop's sheet radius, and the
 * scene outside the window dimmed. The marks sit just outside the window, on the dimmed scene, so
 * they stay legible over bright scenes.
 */
private fun DrawScope.drawViewfinder(color: Color) {
    val radius = OpenCodeRadius.sheet.toPx()
    val dim = Path().apply {
        fillType = PathFillType.EvenOdd
        addRect(Rect(-size.width * 8, -size.height * 8, size.width * 9, size.height * 9))
        addRoundRect(RoundRect(Rect(Offset.Zero, size), CornerRadius(radius)))
    }
    drawPath(dim, Color.Black.copy(alpha = 0.4f))

    val stroke = 5.dp.toPx()
    val arm = 44.dp.toPx()
    // The stroke's centre line runs half a stroke outside the window edge.
    val left = -stroke / 2
    val top = -stroke / 2
    val right = size.width + stroke / 2
    val bottom = size.height + stroke / 2
    val r = radius + stroke / 2
    val corners = Path()
    // Top left
    corners.moveTo(left, top + arm)
    corners.arcTo(Rect(left, top, left + 2 * r, top + 2 * r), 180f, 90f, false)
    corners.lineTo(left + arm, top)
    // Top right
    corners.moveTo(right - arm, top)
    corners.arcTo(Rect(right - 2 * r, top, right, top + 2 * r), 270f, 90f, false)
    corners.lineTo(right, top + arm)
    // Bottom right
    corners.moveTo(right, bottom - arm)
    corners.arcTo(Rect(right - 2 * r, bottom - 2 * r, right, bottom), 0f, 90f, false)
    corners.lineTo(right - arm, bottom)
    // Bottom left
    corners.moveTo(left + arm, bottom)
    corners.arcTo(Rect(left, bottom - 2 * r, left + 2 * r, bottom), 90f, 90f, false)
    corners.lineTo(left, bottom - arm)
    drawPath(corners, color, style = Stroke(width = stroke, cap = StrokeCap.Round))
}

@Composable
private fun ScannerFallback(
    symbol: String,
    title: String,
    message: String,
    settings: Boolean,
    onOpenSettings: () -> Unit,
    otherWay: ScannerOtherWay,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier.fillMaxSize().padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
    ) {
        OpenCodeIcon(symbol, contentDescription = null, size = 28.dp, tint = OpenCodeTheme.colors.secondaryText)
        Text(title, style = OpenCodeTextStyles.headline, color = OpenCodeTheme.colors.text, textAlign = TextAlign.Center)
        Text(
            inlineCode(message),
            style = OpenCodeTextStyles.subheadline,
            color = OpenCodeTheme.colors.secondaryText,
            textAlign = TextAlign.Center,
        )
        Column(Modifier.padding(top = 8.dp).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (settings) {
                ScannerFallbackButton(prominent = true, onClick = onOpenSettings) { Text(stringResource(CoreR.string.common_open_settings)) }
            }
            ScannerFallbackButton(prominent = !settings, onClick = otherWay.onTap) {
                if (otherWay.symbol != null) {
                    OpenCodeIcon(otherWay.symbol, contentDescription = null, size = 20.dp)
                    Spacer(Modifier.width(8.dp))
                }
                Text(otherWay.label)
            }
        }
    }
}

/** Prominent is a white primary button with black text; otherwise secondary. */
@Composable
private fun ScannerFallbackButton(prominent: Boolean, onClick: () -> Unit, content: @Composable androidx.compose.foundation.layout.RowScope.() -> Unit) {
    if (prominent) {
        Button(
            onClick = onClick,
            modifier = Modifier.fillMaxWidth().heightIn(min = OpenCodeButtonDefaults.height),
            colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Color.Black),
            contentPadding = OpenCodeButtonDefaults.contentPadding,
            content = content,
            shape = OpenCodeShape.control,
        )
    } else {
        OpenCodeSecondaryButton(onClick = onClick, modifier = Modifier.fillMaxWidth(), content = content)
    }
}

/** Markdown's `code` spans in monospace. */
internal fun inlineCode(text: String): AnnotatedString = buildAnnotatedString {
    text.split('`').forEachIndexed { index, part ->
        if (index % 2 == 1) withStyle(SpanStyle(fontFamily = OpenCodeFonts.monospace, fontWeight = FontWeight.Normal)) { append(part) }
        else append(part)
    }
}
