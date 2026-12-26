package ai.opencode.core.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.RowScope
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.dp

/** The app's button: Material's, in ink. Screens import this one, never Material's filled ones. */
@Composable
fun Button(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    shape: Shape = ButtonDefaults.shape,
    contentPadding: PaddingValues = ButtonDefaults.ContentPadding,
    interactionSource: MutableInteractionSource? = null,
    /** A label that is not white on the black: the red of what destroys. */
    letters: Color? = null,
    content: @Composable RowScope.() -> Unit,
) {
    val interactions = interactionSource ?: remember { MutableInteractionSource() }
    val underPointer = interactions.underPointer()
    val paint = buttonPaint(underPointer)
    val ink = letters?.takeUnless { underPointer } ?: paint.letters
    androidx.compose.material3.Button(
        onClick = onClick,
        modifier = modifier,
        enabled = enabled,
        shape = shape,
        colors = ButtonDefaults.buttonColors(
            containerColor = paint.fill,
            contentColor = ink,
            disabledContainerColor = paint.fill,
            disabledContentColor = ink.copy(alpha = 0.45f),
        ),
        border = BorderStroke(1.dp, if (enabled) paint.edge else paint.edge.copy(alpha = 0.3f)),
        contentPadding = contentPadding,
        interactionSource = interactions,
        content = content,
    )
}

/** The quieter button of a pair was grey; it is the same black now, told apart by its place and words. */
@Composable
fun FilledTonalButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    shape: Shape = ButtonDefaults.filledTonalShape,
    contentPadding: PaddingValues = ButtonDefaults.ContentPadding,
    interactionSource: MutableInteractionSource? = null,
    letters: Color? = null,
    content: @Composable RowScope.() -> Unit,
) = Button(onClick, modifier, enabled, shape, contentPadding, interactionSource, letters, content)

/** A chip in ink; the chosen one has the whole silver edge and its check. */
@Composable
fun inkChipColors() = buttonPaint().let { paint ->
    FilterChipDefaults.filterChipColors(
        containerColor = paint.fill, labelColor = paint.letters, iconColor = paint.letters,
        selectedContainerColor = paint.fill, selectedLabelColor = paint.letters,
        selectedLeadingIconColor = paint.letters, selectedTrailingIconColor = paint.letters,
    )
}

@Composable
fun inkChipBorder(selected: Boolean) = BorderStroke(if (selected) 2.dp else 1.dp, ButtonInk.silver.copy(alpha = if (selected) 1f else 0.55f))

@Composable
fun inkSegmentColors() = buttonPaint().let { paint ->
    SegmentedButtonDefaults.colors(
        activeContainerColor = paint.fill, activeContentColor = paint.letters, activeBorderColor = ButtonInk.silver,
        inactiveContainerColor = paint.fill, inactiveContentColor = paint.letters.copy(alpha = 0.6f), inactiveBorderColor = ButtonInk.silver,
    )
}
