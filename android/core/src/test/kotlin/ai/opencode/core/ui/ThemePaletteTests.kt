package ai.opencode.core.ui

import androidx.compose.ui.graphics.Color
import ai.opencode.core.sharing.shared
import ai.opencode.core.testing.TestIsolationRule
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import kotlin.math.abs

/**
 * Android resolves the same rules in [OpenCodeColors.resolve] (theme, dark, high contrast), so the
 * trait-collection tests assert through that.
 */
class ThemePaletteTests {
    @get:Rule val isolation = TestIsolationRule()

    private val defaultBodyTone = 0.92

    @Test
    fun allCuratedThemesResolveLightAndDarkPalettes() {
        assertEquals(
            listOf(
                "system", "oc-2", "violet", "graphite", "pink", "clear", "alabaster", "amoled", "aura", "ayu", "carbonfox", "catppuccin",
                "catppuccin-frappe", "catppuccin-macchiato", "cobalt2", "cursor", "cyberdream", "dracula",
                "dune", "eink", "espresso", "everforest", "flexoki", "github", "gruvbox", "kanagawa",
                "lucent-orng", "material", "matrix", "mercury", "modus", "monokai", "nightowl", "nord",
                "one-dark", "onedarkpro", "orng", "osaka-jade", "oxocarbon", "palenight", "poimandres",
                "rosepine", "sakura", "shadesofpurple", "solarized", "synthwave84", "tokyonight", "vercel",
                "vesper", "vscode", "witchhazel", "zenburn",
            ),
            AppTheme.entries.map { it.rawValue },
        )

        for (theme in AppTheme.entries) {
            val definition = ThemePalette.definition(theme)
            assertEquals(theme, definition.id)
            assertTrue(definition.title.isNotEmpty())

            // Light canvas is lighter than dark canvas in every theme.
            assertTrue(
                "Expected ${theme.title} light canvas to have higher luminance than dark canvas",
                definition.light.canvas.relativeLuminance > definition.dark.canvas.relativeLuminance,
            )
        }
    }

    @Test
    fun bodyTextContrastAgainstCanvasExceedsWCAGAAInEveryThemeAndVariant() {
        for (theme in AppTheme.entries) {
            val definition = ThemePalette.definition(theme)
            for ((mode, variant) in listOf("light" to definition.light, "dark" to definition.dark)) {
                val fullContrast = variant.text.contrastRatio(variant.canvas)
                assertTrue("${theme.title} ($mode) full body text contrast $fullContrast is below 4.5:1", fullContrast >= 4.5)

                val tonedContrast = variant.text.contrastRatio(variant.canvas, opacity = defaultBodyTone)
                assertTrue("${theme.title} ($mode) toned body text ($defaultBodyTone) contrast $tonedContrast is below 4.5:1", tonedContrast >= 4.5)

                val oklabBodyContrast = variant.bodyText.contrastRatio(variant.canvas)
                assertTrue("${theme.title} ($mode) OKLab-mixed bodyText contrast $oklabBodyContrast is below 4.5:1", oklabBodyContrast >= 4.5)

                val strongContrast = variant.textStrong.contrastRatio(variant.canvas)
                assertTrue("${theme.title} ($mode) strong text contrast $strongContrast is below 4.5:1", strongContrast >= 4.5)

                val bubbleContrast = variant.text.contrastRatio(variant.userBubble)
                assertTrue("${theme.title} ($mode) user bubble text contrast $bubbleContrast is below 4.5:1", bubbleContrast >= 4.5)

                val bandContrast = variant.text.contrastRatio(variant.codeBand)
                assertTrue("${theme.title} ($mode) code band text contrast $bandContrast is below 4.5:1", bandContrast >= 4.5)
            }
        }
    }

    /** Colour alone never says a state, but in the house skins it can be read. */
    @Test
    fun theHouseSkinsStateColoursStandOffEveryGround() {
        for (theme in listOf(AppTheme.Graphite, AppTheme.Pink, AppTheme.Clear)) {
            for (isDark in listOf(false, true)) {
                val variant = ThemePalette.definition(theme).variant(isDark)
                val states = checkNotNull(variant.states)
                for (color in listOf(states.done, states.waiting, states.stopped, states.note)) {
                    for (ground in listOf(variant.canvas, variant.canvasWeak)) {
                        assertTrue("${theme.title} dark=$isDark $color", color.contrastRatio(ground) >= 4.5)
                    }
                }
                val colors = OpenCodeColors.resolve(theme, isDark)
                assertEquals(states.stopped.color, colors.danger)
                assertEquals(states.waiting.color, colors.warning)
                assertEquals(states.done.color, colors.done)
            }
        }
        assertEquals(SystemColors.red(false).color, OpenCodeColors.resolve(AppTheme.OpenCode, isDark = false).destructive)
    }

    /** The accent is ink by day, silver at night; violet only for who picks it. Buttons are black in both. The orb keeps its colour. */
    /** The first button a phone drew crashed it here (26 Dec): the key asked a class that was still loading. */
    @Test
    fun theButtonInkKeyIsMadeAndStartsBlack() {
        assertEquals(ButtonInk.Black, shared(ButtonInk.key).value)
    }

    @Test
    fun theHouseButtonsAreBlackByDayAndByNight() {
        for (isDark in listOf(false, true)) {
            val house = OpenCodeColors.resolve(AppTheme.OpenCode, isDark)
            val violet = OpenCodeColors.resolve(AppTheme.Violet, isDark)
            val button = ThemePalette.definition(AppTheme.OpenCode).variant(isDark).accent
            assertTrue("no hue in ${button.oklch}", button.oklch.second < 0.02)
            assertTrue(button.contrastRatio(ThemePalette.definition(AppTheme.OpenCode).variant(isDark).canvas) >= 4.5)
            assertTrue(button.highContrastForeground.contrastRatio(button) >= 4.5)
            assertEquals(Ink.black, house.sendButtonBackground)
            assertEquals(Color.White, house.sendButtonForeground)
            assertEquals(house.accent, house.selection)
            assertTrue(ThemePalette.definition(AppTheme.Violet).variant(isDark).accent.oklch.second > 0.1)
            assertEquals("the orb is the same in both", violet.orb, house.orb)
            assertNotEquals("a new thing is not marked in the buttons' ink", house.accent, house.signal)
        }
    }

    @Test
    fun oklchDerivedSwatchesAndDiffsHaveConsistentPerceptualLightnessAndHue() {
        for (theme in AppTheme.entries) {
            if (theme == AppTheme.System) continue
            val def = ThemePalette.definition(theme)

            if (theme == AppTheme.OpenCode || theme == AppTheme.Violet) {
                // The house looks' swatch dot is their button (BrandPalette): ink or violet by day, silver or a
                // paler violet at night.
                assertEquals(def.light.accent, def.light.swatchAccent)
                assertEquals(def.dark.accent, def.dark.swatchAccent)
                assertTrue("${theme.title} swatchAccent L dark=${def.dark.swatchAccent.oklch.first} light=${def.light.swatchAccent.oklch.first}",
                    def.dark.swatchAccent.oklch.first - def.light.swatchAccent.oklch.first > 0.2)
            } else {
                // Dark swatch accent dot sits at L ~= 0.78; light swatch accent dot sits at L ~= 0.52.
                assertTrue("${theme.title} dark swatchAccent L=${def.dark.swatchAccent.oklch.first}", abs(def.dark.swatchAccent.oklch.first - 0.78) < 0.015)
                assertTrue("${theme.title} light swatchAccent L=${def.light.swatchAccent.oklch.first}", abs(def.light.swatchAccent.oklch.first - 0.52) < 0.015)
            }

            // Swatch ring maintains a crisp perceptual lightness step from swatchCanvas, and the
            // three ThemeSwatchTile palette dots (swatchCanvas, swatchAccent, syntaxKeyword) are distinct.
            assertTrue(def.dark.swatchRing.oklch.first - def.dark.swatchCanvas.oklch.first >= 0.18)
            assertTrue(def.light.swatchCanvas.oklch.first - def.light.swatchRing.oklch.first >= 0.14)
            for (variant in listOf(def.light, def.dark)) {
                assertNotEquals(variant.swatchCanvas, variant.swatchAccent)
                assertNotEquals(variant.swatchCanvas, variant.syntaxKeyword)
                assertNotEquals(variant.swatchAccent, variant.syntaxKeyword)
            }

            // Diff added/removed text maintains >= 4.5:1 contrast over both codeBand and diff fills.
            for ((mode, variant) in listOf("light" to def.light, "dark" to def.dark)) {
                assertTrue("${theme.title} ($mode) diffAddedText vs codeBand < 4.5:1", variant.diffAddedText.contrastRatio(variant.codeBand) >= 4.5)
                assertTrue("${theme.title} ($mode) diffRemovedText vs codeBand < 4.5:1", variant.diffRemovedText.contrastRatio(variant.codeBand) >= 4.5)
            }

            // OKLab mixing interpolates lightness linearly between canvas and text.
            val mixed = def.dark.canvas.mixedInOklab(def.dark.text, weight = 0.5)
            val expectedL = 0.5 * (def.dark.canvas.oklab.first + def.dark.text.oklab.first)
            assertTrue(abs(mixed.oklab.first - expectedL) < 0.005)
        }
    }

    @Test
    fun dynamicUIColorsResolveFromTraitCollectionAndRespectIncreaseContrast() {
        val systemDark = OpenCodeColors.resolve(AppTheme.System, isDark = true)
        assertEquals(ThemePalette.system.dark.canvas.color, systemDark.canvas)
        assertEquals(ThemePalette.system.dark.userBubble.color, systemDark.userBubble)

        val tokyoDark = OpenCodeColors.resolve(AppTheme.TokyoNight, isDark = true, highContrast = false)
        val tokyoDarkHighContrast = OpenCodeColors.resolve(AppTheme.TokyoNight, isDark = true, highContrast = true)

        val variant = ThemePalette.tokyonight.dark
        assertEquals(variant.canvas.color, tokyoDark.canvas)
        assertEquals(variant.userBubble.color, tokyoDark.userBubble)
        assertEquals(variant.surfaceStrong.color, tokyoDarkHighContrast.userBubble)
        assertEquals(variant.text.color, tokyoDark.text)
        assertEquals(variant.textStrong.color, tokyoDarkHighContrast.text)
    }

    @Test
    fun settingsThemeSurfaceUpdatesAcrossThemesModesAndContrast() {
        fun surface(theme: AppTheme, isDark: Boolean, highContrast: Boolean = false) =
            OpenCodeColors.resolve(theme, isDark, highContrast).let { it.groupedCanvas to it.groupedCard }
        val systemDark = surface(AppTheme.System, isDark = true)
        val tokyoDark = surface(AppTheme.TokyoNight, isDark = true)
        val tokyoLight = surface(AppTheme.TokyoNight, isDark = false)
        val tokyoHighContrast = surface(AppTheme.TokyoNight, isDark = true, highContrast = true)

        assertNotEquals(systemDark, tokyoDark)
        assertNotEquals(tokyoDark, tokyoLight)
        assertNotEquals(tokyoDark, tokyoHighContrast)
        assertEquals(ThemePalette.tokyonight.dark.canvas.color, tokyoDark.first)
        assertEquals(ThemePalette.tokyonight.dark.userBubble.color, tokyoDark.second)
        assertEquals(ThemePalette.tokyonight.dark.surfaceStrong.color, tokyoHighContrast.second)
        assertEquals(ThemePalette.tokyonight.light.canvasWeak.color, tokyoLight.first)
        assertEquals(ThemePalette.tokyonight.light.canvas.color, tokyoLight.second)
    }
}
