package ai.opencode.core.ui

/*
 * OpenRho Mobile — derived from anomalyco/opencode-mobile @ 350bbfe (MIT).
 * Modified: the brand palette is the RHOBEAR house look (rhobear-design
 * tokens.css) instead of the upstream desktop palette. See provenance/android.json.
 */

/**
 * The RHOBEAR house palette (`rhobear75/rhobear-design` `tokens.css`, pinned
 * 2026-12-25) for [AppTheme.OpenCode]: plain grounds, ink buttons by day and
 * silver ones at night, state colours that are never decoration. Colour comes from the orb, links and
 * what is new; violet buttons are the choice [AppTheme.Violet]. Light is the house light; dark is the
 * house night ground. Values are copied into native tokens here because the
 * design source is a web stylesheet; the mapping is recorded in
 * `docs/android/DIFFERENTIATION.md`.
 */
internal object BrandPalette {
    private fun hex(value: String, alpha: Double = 1.0): ThemeRGBA {
        val v = value.removePrefix("#").toLong(16)
        return ThemeRGBA(((v shr 16) and 0xFF) / 255.0, ((v shr 8) and 0xFF) / 255.0, (v and 0xFF) / 255.0, alpha)
    }

    val opencode = ThemeDefinition(
        id = AppTheme.OpenCode,
        title = "OpenRho",
        light = ThemeVariant(
            canvas = hex("#FFFFFF"),          // --rb-ground
            canvasWeak = hex("#F5F5F7"),      // --rb-ground-2
            codeBand = hex("#F5F5F7"),
            userBubble = hex("#F5F5F7"),      // --rb-card
            surfaceStrong = hex("#E8E8ED"),   // --rb-press
            text = hex("#1D1D1F"),            // --rb-ink
            bodyText = hex("#1D1D1F"),
            textStrong = hex("#0B0B0D"),
            textWeak = hex("#6E6E73"),        // --rb-muted
            textTertiary = hex("#86868B"),    // --rb-soft
            border = hex("#000000", 0.08),    // --rb-line
            borderStrong = hex("#000000", 0.28),
            accent = hex("#1D1D1F"),          // --rb-fill: ink
            link = hex("#1F6FAE"),            // --rb-blue: a link in a text, something new
            syntaxKeyword = hex("#8A38C8"),
            syntaxString = hex("#13703B"),    // --rb-green
            syntaxNumber = hex("#8B6213"),    // --rb-amber
            syntaxComment = hex("#86868B"),
            syntaxType = hex("#1F6FAE"),      // --rb-blue
            diffAddedFill = hex("#2FBF86", 0.14),   // --rb-green-soft
            diffRemovedFill = hex("#D9606A", 0.12), // --rb-red-soft
            glassDiffAddedFill = hex("#2FBF86", 0.14),
            glassDiffRemovedFill = hex("#D9606A", 0.12),
            diffAddedText = hex("#13703B"),   // --rb-green
            diffRemovedText = hex("#BD3D3D"), // --rb-red
            swatchCanvas = hex("#FFFFFF"),
            swatchRing = hex("#86868B"),      // --rb-soft: a ring the tile can be seen by
            swatchAccent = hex("#1D1D1F"),
            orb = hex("#5A46C8"),
        ),
        dark = ThemeVariant(
            canvas = hex("#121212"),          // night --rb-ground
            canvasWeak = hex("#1D1D1D"),      // night --rb-ground-2
            codeBand = hex("#0B0B0B"),        // night --rb-field
            userBubble = hex("#2B2B2B"),      // night --rb-press
            surfaceStrong = hex("#2B2B2B"),
            text = hex("#F5F5F7"),            // night --rb-ink
            bodyText = hex("#F5F5F7"),
            textStrong = hex("#FFFFFF"),
            textWeak = hex("#B7B7B7"),        // night --rb-muted
            textTertiary = hex("#8C8C8C"),    // night --rb-soft
            border = hex("#FFFFFF", 0.10),    // night --rb-line
            borderStrong = hex("#FFFFFF", 0.28),
            accent = hex("#C6C8CD"),          // night --rb-fill: silver, never a white slab
            link = hex("#9AD8FF"),            // night --rb-blue
            syntaxKeyword = hex("#D3A6F2"),
            syntaxString = hex("#8DE4AB"),    // night --rb-green
            syntaxNumber = hex("#FFD187"),    // night --rb-amber
            syntaxComment = hex("#8C8C8C"),
            syntaxType = hex("#9AD8FF"),      // night --rb-blue
            diffAddedFill = hex("#2FBF86", 0.18),
            diffRemovedFill = hex("#D9606A", 0.20),
            glassDiffAddedFill = hex("#2FBF86", 0.18),
            glassDiffRemovedFill = hex("#D9606A", 0.20),
            diffAddedText = hex("#8DE4AB"),
            diffRemovedText = hex("#FF9E9E"),
            swatchCanvas = hex("#121212"),
            swatchRing = hex("#8C8C8C"),      // night --rb-soft
            swatchAccent = hex("#C6C8CD"),
            orb = hex("#A9A3FF"),
        ),
    )

    /** The house look with violet buttons and chips: a choice in Settings › Appearance. */
    val violet = ThemeDefinition(
        id = AppTheme.Violet,
        title = "Violet",
        light = ThemeVariant(
            canvas = hex("#FFFFFF"),          // --rb-ground
            canvasWeak = hex("#F5F5F7"),      // --rb-ground-2
            codeBand = hex("#F5F5F7"),
            userBubble = hex("#F5F5F7"),      // --rb-card
            surfaceStrong = hex("#E8E8ED"),   // --rb-press
            text = hex("#1D1D1F"),            // --rb-ink
            bodyText = hex("#1D1D1F"),
            textStrong = hex("#0B0B0D"),
            textWeak = hex("#6E6E73"),        // --rb-muted
            textTertiary = hex("#86868B"),    // --rb-soft
            border = hex("#000000", 0.08),    // --rb-line
            borderStrong = hex("#000000", 0.28),
            accent = hex("#5A46C8"),          // --rb-accent
            link = hex("#5A46C8"),
            syntaxKeyword = hex("#8A38C8"),
            syntaxString = hex("#13703B"),    // --rb-green
            syntaxNumber = hex("#1F6FAE"),    // --rb-blue
            syntaxComment = hex("#86868B"),
            syntaxType = hex("#5A46C8"),
            diffAddedFill = hex("#2FBF86", 0.14),   // --rb-green-soft
            diffRemovedFill = hex("#D9606A", 0.12), // --rb-red-soft
            glassDiffAddedFill = hex("#2FBF86", 0.14),
            glassDiffRemovedFill = hex("#D9606A", 0.12),
            diffAddedText = hex("#13703B"),   // --rb-green
            diffRemovedText = hex("#BD3D3D"), // --rb-red
            swatchCanvas = hex("#FFFFFF"),
            swatchRing = hex("#86868B"),      // --rb-soft: a ring the tile can be seen by
            swatchAccent = hex("#5A46C8"),
        ),
        dark = ThemeVariant(
            canvas = hex("#121212"),          // night --rb-ground
            canvasWeak = hex("#1D1D1D"),      // night --rb-ground-2
            codeBand = hex("#0B0B0B"),        // night --rb-field
            userBubble = hex("#2B2B2B"),      // night --rb-press
            surfaceStrong = hex("#2B2B2B"),
            text = hex("#F5F5F7"),            // night --rb-ink
            bodyText = hex("#F5F5F7"),
            textStrong = hex("#FFFFFF"),
            textWeak = hex("#B7B7B7"),        // night --rb-muted
            textTertiary = hex("#8C8C8C"),    // night --rb-soft
            border = hex("#FFFFFF", 0.10),    // night --rb-line
            borderStrong = hex("#FFFFFF", 0.28),
            accent = hex("#A9A3FF"),          // night --rb-accent
            link = hex("#A9A3FF"),
            syntaxKeyword = hex("#D3A6F2"),
            syntaxString = hex("#8DE4AB"),    // night --rb-green
            syntaxNumber = hex("#9AD8FF"),    // night --rb-blue
            syntaxComment = hex("#8C8C8C"),
            syntaxType = hex("#A9A3FF"),
            diffAddedFill = hex("#2FBF86", 0.18),
            diffRemovedFill = hex("#D9606A", 0.20),
            glassDiffAddedFill = hex("#2FBF86", 0.18),
            glassDiffRemovedFill = hex("#D9606A", 0.20),
            diffAddedText = hex("#8DE4AB"),
            diffRemovedText = hex("#FF9E9E"),
            swatchCanvas = hex("#121212"),
            swatchRing = hex("#8C8C8C"),      // night --rb-soft
            swatchAccent = hex("#A9A3FF"),
        ),
    )
}
