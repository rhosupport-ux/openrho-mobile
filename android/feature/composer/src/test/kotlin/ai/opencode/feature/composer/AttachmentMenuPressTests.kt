package ai.opencode.feature.composer

import ai.opencode.core.motion.HouseMotion
import androidx.compose.animation.core.tween
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AttachmentMenuPressTests {
    @Test fun theDismissAreaIsMountedOnlyForWhatIsDrawn() {
        assertNull(ComposerDismissTarget.current(attachmentMenuOpen = false, autocompleteOpen = true, autocompleteDrawn = false))
        assertEquals(ComposerDismissTarget.Autocomplete, ComposerDismissTarget.current(attachmentMenuOpen = false, autocompleteOpen = true, autocompleteDrawn = true))
        assertEquals(ComposerDismissTarget.AttachmentMenu, ComposerDismissTarget.current(attachmentMenuOpen = true, autocompleteOpen = true, autocompleteDrawn = false))
        assertNull(ComposerDismissTarget.current(attachmentMenuOpen = false, autocompleteOpen = false, autocompleteDrawn = true))
    }

    // The plus morph runs on the pinned house timings (motion/tokens.json): base ease-out open, quick ease-in close,
    // and the 100 ms ease-in-out fade under Reduce Motion.
    @Test fun thePlusTurnsOnTheHouseTimings() {
        assertEquals(tween<Float>(HouseMotion.durationBase, easing = HouseMotion.easeOut), AttachmentMenuMotion.open<Float>(reduceMotion = false))
        assertEquals(tween<Float>(HouseMotion.durationQuick, easing = HouseMotion.easeIn), AttachmentMenuMotion.close<Float>(reduceMotion = false))
        assertEquals(tween<Float>(HouseMotion.reducedDuration, easing = HouseMotion.easeInout), AttachmentMenuMotion.open<Float>(reduceMotion = true))
        assertEquals(tween<Float>(HouseMotion.reducedDuration, easing = HouseMotion.easeInout), AttachmentMenuMotion.close<Float>(reduceMotion = true))
    }
}
