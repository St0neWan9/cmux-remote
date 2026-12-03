package dev.trenta.termremote.terminal

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.ui.graphics.Color
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

/** Immutable sRGB triple with WCAG luminance and contrast-adaptive helpers. */
data class TerminalRgb(val r: Int, val g: Int, val b: Int) {
    constructor(hex: Long) : this(
        r = ((hex shr 16) and 0xFF).toInt(),
        g = ((hex shr 8) and 0xFF).toInt(),
        b = (hex and 0xFF).toInt(),
    )

    val relativeLuminance: Double
        get() {
            fun linearize(channel: Int): Double {
                val c = channel.coerceIn(0, 255) / 255.0
                return if (c <= 0.03928) c / 12.92 else ((c + 0.055) / 1.055).pow(2.4)
            }
            return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
        }

    fun contrastRatio(against: TerminalRgb): Double {
        val l1 = max(relativeLuminance, against.relativeLuminance)
        val l2 = min(relativeLuminance, against.relativeLuminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }

    /**
     * Adjusts only HSL lightness while preserving hue and saturation so hardcoded TrueColor
     * TUI glyphs (e.g. dark-mode Antigravity text) remain crisp on light themes and vice versa.
     */
    fun adjustedForContrast(against: TerminalRgb, minimumRatio: Double = 4.2): TerminalRgb {
        if (contrastRatio(against) >= minimumRatio) return this

        val rf = r / 255.0
        val gf = g / 255.0
        val bf = b / 255.0
        val maxC = max(rf, max(gf, bf))
        val minC = min(rf, min(gf, bf))
        val delta = maxC - minC

        val l = (maxC + minC) / 2.0
        val s = if (delta == 0.0) 0.0 else delta / (1.0 - abs(2.0 * l - 1.0))
        val h = when {
            delta == 0.0 -> 0.0
            maxC == rf -> ((gf - bf) / delta).mod(6.0) / 6.0
            maxC == gf -> (((bf - rf) / delta) + 2.0) / 6.0
            else -> (((rf - gf) / delta) + 4.0) / 6.0
        }

        val bgLight = against.relativeLuminance > 0.35
        var lo = if (bgLight) 0.04 else l
        var hi = if (bgLight) l else 0.96
        var best = fromHsl(h, s, if (bgLight) 0.08 else 0.94)

        repeat(10) {
            val mid = (lo + hi) / 2.0
            val candidate = fromHsl(h, s, mid)
            if (candidate.contrastRatio(against) >= minimumRatio) {
                best = candidate
                if (bgLight) lo = mid else hi = mid
            } else {
                if (bgLight) hi = mid else lo = mid
            }
        }
        return best
    }

    /**
     * Adapts an explicit highlight background (e.g., Antigravity's dark-mode `48;5;236` `#303030`
     * inline-code chip or dark diff tint) so it renders with desktop-accurate subtlety on light
     * themes instead of heavy charcoal blocks.
     */
    fun adaptedBackground(forTerminalBackground: TerminalRgb): TerminalRgb {
        val rf = r / 255.0
        val gf = g / 255.0
        val bf = b / 255.0
        val maxC = max(rf, max(gf, bf))
        val minC = min(rf, min(gf, bf))
        val delta = maxC - minC
        val l = (maxC + minC) / 2.0
        val s = if (delta == 0.0) 0.0 else delta / (1.0 - abs(2.0 * l - 1.0))
        val h = when {
            delta == 0.0 -> 0.0
            maxC == rf -> ((gf - bf) / delta).mod(6.0) / 6.0
            maxC == gf -> (((bf - rf) / delta) + 2.0) / 6.0
            else -> (((rf - gf) / delta) + 4.0) / 6.0
        }

        val themeIsLight = forTerminalBackground.relativeLuminance >= 0.45
        if (themeIsLight && relativeLuminance < 0.25) {
            if (s < 0.22) {
                if (l < 0.08) return forTerminalBackground
                val amount = (0.055 + l * 0.11).coerceIn(0.055, 0.10)
                return forTerminalBackground.blended(TerminalRgb(0x000000), amount)
            }
            val liftedL = (0.93 - l * 0.22).coerceIn(0.85, 0.93)
            val softenedS = min(s, 0.52)
            return fromHsl(h, softenedS, liftedL)
        }
        if (!themeIsLight && relativeLuminance > 0.65 && s < 0.18) {
            return forTerminalBackground.blended(TerminalRgb(0xFFFFFF), 0.10)
        }
        return this
    }

    fun blended(toward: TerminalRgb, amount: Double): TerminalRgb {
        val t = amount.coerceIn(0.0, 1.0)
        return TerminalRgb(
            r = (r + (toward.r - r) * t).roundToInt().coerceIn(0, 255),
            g = (g + (toward.g - g) * t).roundToInt().coerceIn(0, 255),
            b = (b + (toward.b - b) * t).roundToInt().coerceIn(0, 255),
        )
    }

    fun toColor(alpha: Float = 1f): Color = Color(
        red = r.coerceIn(0, 255) / 255f,
        green = g.coerceIn(0, 255) / 255f,
        blue = b.coerceIn(0, 255) / 255f,
        alpha = alpha,
    )

    fun toArgb(alpha: Int = 0xFF): Int =
        ((alpha and 0xFF) shl 24) or ((r and 0xFF) shl 16) or ((g and 0xFF) shl 8) or (b and 0xFF)

    companion object {
        private fun fromHsl(h: Double, s: Double, l: Double): TerminalRgb {
            val c = (1.0 - abs(2.0 * l - 1.0)) * s
            val x = c * (1.0 - abs(((h * 6.0).mod(2.0)) - 1.0))
            val m = l - c / 2.0
            val (r1, g1, b1) = when ((h * 6.0).toInt().coerceIn(0, 5)) {
                0 -> Triple(c, x, 0.0)
                1 -> Triple(x, c, 0.0)
                2 -> Triple(0.0, c, x)
                3 -> Triple(0.0, x, c)
                4 -> Triple(x, 0.0, c)
                else -> Triple(c, 0.0, x)
            }
            return TerminalRgb(
                r = ((r1 + m) * 255.0).roundToInt().coerceIn(0, 255),
                g = ((g1 + m) * 255.0).roundToInt().coerceIn(0, 255),
                b = ((b1 + m) * 255.0).roundToInt().coerceIn(0, 255),
            )
        }
    }
}

/** Curated terminal color theme shared across Android and iOS mirror views. */
data class TerminalTheme(
    val id: String,
    val displayName: String,
    val isDark: Boolean,
    val foreground: TerminalRgb,
    val background: TerminalRgb,
    val cursor: TerminalRgb,
    val ansiPalette: List<TerminalRgb>,
) {
    companion object {
        val ghosttyDark = TerminalTheme(
            id = "ghostty-dark",
            displayName = "Ghostty Dark",
            isDark = true,
            foreground = TerminalRgb(0xE8EAED),
            background = TerminalRgb(0x14161B),
            cursor = TerminalRgb(0x8BB4FF),
            ansiPalette = listOf(
                TerminalRgb(0x1D1F27), TerminalRgb(0xF7768E), TerminalRgb(0x73DACA), TerminalRgb(0xE0AF68),
                TerminalRgb(0x7AA2F7), TerminalRgb(0xBB9AF7), TerminalRgb(0x7DCFFF), TerminalRgb(0xC0CAF5),
                TerminalRgb(0x565F89), TerminalRgb(0xFF7A93), TerminalRgb(0x9ECE6A), TerminalRgb(0xF0C674),
                TerminalRgb(0x8BB4FF), TerminalRgb(0xD2A6FF), TerminalRgb(0x89DDFF), TerminalRgb(0xF1F2ED),
            ),
        )

        val tokyoNight = TerminalTheme(
            id = "tokyo-night",
            displayName = "Tokyo Night",
            isDark = true,
            foreground = TerminalRgb(0xC0CAF5),
            background = TerminalRgb(0x1A1B26),
            cursor = TerminalRgb(0xC0CAF5),
            ansiPalette = listOf(
                TerminalRgb(0x15161E), TerminalRgb(0xF7768E), TerminalRgb(0x9ECE6A), TerminalRgb(0xE0AF68),
                TerminalRgb(0x7AA2F7), TerminalRgb(0xBB9AF7), TerminalRgb(0x7DCFFF), TerminalRgb(0xA9B1D6),
                TerminalRgb(0x414868), TerminalRgb(0xF7768E), TerminalRgb(0x9ECE6A), TerminalRgb(0xE0AF68),
                TerminalRgb(0x7AA2F7), TerminalRgb(0xBB9AF7), TerminalRgb(0x7DCFFF), TerminalRgb(0xC0CAF5),
            ),
        )

        val catppuccinMocha = TerminalTheme(
            id = "catppuccin-mocha",
            displayName = "Catppuccin Mocha",
            isDark = true,
            foreground = TerminalRgb(0xCDD6F4),
            background = TerminalRgb(0x1E1E2E),
            cursor = TerminalRgb(0xF5E0DC),
            ansiPalette = listOf(
                TerminalRgb(0x45475A), TerminalRgb(0xF38BA8), TerminalRgb(0xA6E3A1), TerminalRgb(0xF9E2AF),
                TerminalRgb(0x89B4FA), TerminalRgb(0xF5C2E7), TerminalRgb(0x94E2D5), TerminalRgb(0xBAC2DE),
                TerminalRgb(0x585B70), TerminalRgb(0xF38BA8), TerminalRgb(0xA6E3A1), TerminalRgb(0xF9E2AF),
                TerminalRgb(0x89B4FA), TerminalRgb(0xF5C2E7), TerminalRgb(0x94E2D5), TerminalRgb(0xA6ADC8),
            ),
        )

        val dracula = TerminalTheme(
            id = "dracula",
            displayName = "Dracula",
            isDark = true,
            foreground = TerminalRgb(0xF8F8F2),
            background = TerminalRgb(0x282A36),
            cursor = TerminalRgb(0xF8F8F2),
            ansiPalette = listOf(
                TerminalRgb(0x21222C), TerminalRgb(0xFF5555), TerminalRgb(0x50FA7B), TerminalRgb(0xF1FA8C),
                TerminalRgb(0xBD93F9), TerminalRgb(0xFF79C6), TerminalRgb(0x8BE9FD), TerminalRgb(0xF8F8F2),
                TerminalRgb(0x6272A4), TerminalRgb(0xFF6E6E), TerminalRgb(0x69FF94), TerminalRgb(0xFFFFA5),
                TerminalRgb(0xD6ACFF), TerminalRgb(0xFF92DF), TerminalRgb(0xA4FFFF), TerminalRgb(0xFFFFFF),
            ),
        )

        val paperLight = TerminalTheme(
            id = "paper-light",
            displayName = "Paper Light",
            isDark = false,
            foreground = TerminalRgb(0x222520),
            background = TerminalRgb(0xFAF9F6),
            cursor = TerminalRgb(0x2563EB),
            ansiPalette = listOf(
                TerminalRgb(0x222520), TerminalRgb(0xC62828), TerminalRgb(0x1E7E34), TerminalRgb(0x9A6700),
                TerminalRgb(0x2563EB), TerminalRgb(0x7C3AED), TerminalRgb(0x0E7490), TerminalRgb(0x686E63),
                TerminalRgb(0x575D53), TerminalRgb(0xDC2626), TerminalRgb(0x15803D), TerminalRgb(0xB45309),
                TerminalRgb(0x1D4ED8), TerminalRgb(0x6D28D9), TerminalRgb(0x0F766E), TerminalRgb(0x222520),
            ),
        )

        val catppuccinLatte = TerminalTheme(
            id = "catppuccin-latte",
            displayName = "Catppuccin Latte",
            isDark = false,
            foreground = TerminalRgb(0x4C4F69),
            background = TerminalRgb(0xEFF1F5),
            cursor = TerminalRgb(0xDC8A78),
            ansiPalette = listOf(
                TerminalRgb(0x5C5F77), TerminalRgb(0xD20F39), TerminalRgb(0x40A02B), TerminalRgb(0xDF8E1D),
                TerminalRgb(0x1E66F5), TerminalRgb(0xEA76CB), TerminalRgb(0x179299), TerminalRgb(0xACB0BE),
                TerminalRgb(0x6C6F85), TerminalRgb(0xD20F39), TerminalRgb(0x40A02B), TerminalRgb(0xDF8E1D),
                TerminalRgb(0x1E66F5), TerminalRgb(0xEA76CB), TerminalRgb(0x179299), TerminalRgb(0x4C4F69),
            ),
        )

        val githubLight = TerminalTheme(
            id = "github-light",
            displayName = "GitHub Light",
            isDark = false,
            foreground = TerminalRgb(0x24292F),
            background = TerminalRgb(0xFFFFFF),
            cursor = TerminalRgb(0x0969DA),
            ansiPalette = listOf(
                TerminalRgb(0x24292F), TerminalRgb(0xCF222E), TerminalRgb(0x116329), TerminalRgb(0x9A6700),
                TerminalRgb(0x0969DA), TerminalRgb(0x8250DF), TerminalRgb(0x1B7C83), TerminalRgb(0x6E7781),
                TerminalRgb(0x57606A), TerminalRgb(0xA40E26), TerminalRgb(0x1A7F37), TerminalRgb(0x633C01),
                TerminalRgb(0x218BFF), TerminalRgb(0xA475F9), TerminalRgb(0x3192AA), TerminalRgb(0x24292F),
            ),
        )

        val solarizedLight = TerminalTheme(
            id = "solarized-light",
            displayName = "Solarized Light",
            isDark = false,
            foreground = TerminalRgb(0x586E75),
            background = TerminalRgb(0xFDF6E3),
            cursor = TerminalRgb(0x268BD2),
            ansiPalette = listOf(
                TerminalRgb(0x073642), TerminalRgb(0xDC322F), TerminalRgb(0x859900), TerminalRgb(0xB58900),
                TerminalRgb(0x268BD2), TerminalRgb(0xD33682), TerminalRgb(0x2AA198), TerminalRgb(0x93A1A1),
                TerminalRgb(0x002B36), TerminalRgb(0xCB4B16), TerminalRgb(0x586E75), TerminalRgb(0x657B83),
                TerminalRgb(0x839496), TerminalRgb(0x6C71C4), TerminalRgb(0x93A1A1), TerminalRgb(0x073642),
            ),
        )

        val darkPresets: List<TerminalTheme> = listOf(ghosttyDark, tokyoNight, catppuccinMocha, dracula)
        val lightPresets: List<TerminalTheme> = listOf(paperLight, catppuccinLatte, githubLight, solarizedLight)
        val allPresets: List<TerminalTheme> = darkPresets + lightPresets

        fun preset(id: String?): TerminalTheme =
            allPresets.firstOrNull { it.id == id } ?: ghosttyDark
    }
}

/** Cohesive light/dark mirror chrome derived from a [TerminalTheme], retaining DESIGN.md brand blue. */
data class TerminalChromePalette(val theme: TerminalTheme) {
    val isDark: Boolean get() = theme.isDark
    val terminalSurface: Color get() = theme.background.toColor()

    val headerBackground: Color
        get() {
            val base = if (isDark) {
                theme.background.blended(TerminalRgb(0xFFFFFF), 0.04)
            } else {
                theme.background
            }
            return base.toColor(0.985f)
        }

    val headerButtonFill: Color
        get() {
            val base = if (isDark) {
                theme.background.blended(TerminalRgb(0xFFFFFF), 0.12)
            } else {
                theme.background.blended(TerminalRgb(0xFFFFFF), 0.75)
            }
            return base.toColor()
        }

    val dockSurface: Color
        get() = (if (isDark) {
            theme.background.blended(TerminalRgb(0xFFFFFF), 0.05)
        } else {
            theme.background.blended(TerminalRgb(0x000000), 0.045)
        }).toColor()

    val imeBarSurface: Color
        get() = (if (isDark) {
            theme.background.blended(TerminalRgb(0xFFFFFF), 0.03)
        } else {
            theme.background.blended(TerminalRgb(0x000000), 0.025)
        }).toColor()

    val pillSurface: Color
        get() = (if (isDark) {
            theme.background.blended(TerminalRgb(0xFFFFFF), 0.11)
        } else {
            theme.background.blended(TerminalRgb(0x000000), 0.09)
        }).toColor()

    val keyboardPanel: Color
        get() = (if (isDark) {
            theme.background.blended(TerminalRgb(0xFFFFFF), 0.025)
        } else {
            theme.background.blended(TerminalRgb(0x000000), 0.075)
        }).toColor()

    val keyFill: Color
        get() = (if (isDark) {
            theme.background.blended(TerminalRgb(0xFFFFFF), 0.13)
        } else {
            TerminalRgb(0xFFFFFF)
        }).toColor()

    val specialKeyFill: Color
        get() = (if (isDark) {
            theme.background.blended(TerminalRgb(0xFFFFFF), 0.08)
        } else {
            theme.background.blended(TerminalRgb(0x000000), 0.13)
        }).toColor()

    val keyBorder: Color get() = if (isDark) Color.White.copy(alpha = 0.10f) else Color.Black.copy(alpha = 0.12f)
    val dividerHairline: Color get() = if (isDark) Color.White.copy(alpha = 0.10f) else Color.Black.copy(alpha = 0.10f)

    val primaryInk: Color get() = if (isDark) Color(0xFFF1F2ED) else Color(0xFF222520)
    val secondaryInk: Color get() = if (isDark) Color(0xFFB8BCB0) else Color(0xFF686E63)
    val brandBlue: Color get() = Color(0xFF2563EB)
    val softBlue: Color get() = if (isDark) Color(0xFF203C67) else Color(0xFFDBEAFE)
    val accentInk: Color get() = if (isDark) Color(0xFF8BB4FF) else Color(0xFF1D4ED8)

    val revealPillBackground: Color
        get() = (if (isDark) {
            theme.background.blended(TerminalRgb(0xFFFFFF), 0.14)
        } else {
            theme.background.blended(TerminalRgb(0x000000), 0.10)
        }).toColor(0.88f)
}

/** User preferences for the conversation terminal mirror. */
data class TerminalMirrorSettings(
    val theme: TerminalTheme = TerminalTheme.ghosttyDark,
    val fontSizeSp: Int = DEFAULT_FONT_SIZE_SP,
    val reflowEnabled: Boolean = true,
) {
    companion object {
        const val DEFAULT_FONT_SIZE_SP = 14
        val fontSizePresets: List<Int> = listOf(12, 14, 16, 18)
    }
}

/** Persists theme, readable font size, and mobile reflow preference on device. */
class TerminalMirrorPreferences(context: Context) {
    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun load(): TerminalMirrorSettings {
        val theme = TerminalTheme.preset(prefs.getString(KEY_THEME, null))
        val font = prefs.getInt(KEY_FONT_SIZE, TerminalMirrorSettings.DEFAULT_FONT_SIZE_SP)
            .coerceIn(10, 22)
        val reflow = prefs.getBoolean(KEY_REFLOW, true)
        return TerminalMirrorSettings(theme = theme, fontSizeSp = font, reflowEnabled = reflow)
    }

    fun save(settings: TerminalMirrorSettings) {
        prefs.edit()
            .putString(KEY_THEME, settings.theme.id)
            .putInt(KEY_FONT_SIZE, settings.fontSizeSp)
            .putBoolean(KEY_REFLOW, settings.reflowEnabled)
            .apply()
    }

    companion object {
        private const val PREFS_NAME = "term_remote_terminal_mirror"
        private const val KEY_THEME = "theme_id"
        private const val KEY_FONT_SIZE = "font_size_sp"
        private const val KEY_REFLOW = "reflow_enabled"
    }
}
