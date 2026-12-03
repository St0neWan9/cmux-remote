package dev.trenta.termremote.terminal

import android.content.res.Configuration
import android.view.HapticFeedbackConstants
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

private val LocalPcKeyHeight = compositionLocalOf<Dp> { 38.dp }

/** Three-state sticky modifier: off -> one-shot (clears after next key) -> locked. */
enum class StickyModifierState {
    OFF,
    ONE_SHOT,
    LOCKED;

    val isActive: Boolean get() = this != OFF

    fun advance(): StickyModifierState = when (this) {
        OFF -> ONE_SHOT
        ONE_SHOT -> LOCKED
        LOCKED -> OFF
    }
}

/** Tracks latched Shift / Ctrl / Alt / Meta state across PC keyboard and IME quick keys. */
data class TerminalModifierLatch(
    val shift: StickyModifierState = StickyModifierState.OFF,
    val control: StickyModifierState = StickyModifierState.OFF,
    val alt: StickyModifierState = StickyModifierState.OFF,
    val meta: StickyModifierState = StickyModifierState.OFF,
) {
    fun toModifiers(): TerminalModifiers = TerminalModifiers(
        shift = shift.isActive,
        control = control.isActive,
        alt = alt.isActive,
        meta = meta.isActive,
    )

    fun consumeOneShots(): TerminalModifierLatch = copy(
        shift = if (shift == StickyModifierState.ONE_SHOT) StickyModifierState.OFF else shift,
        control = if (control == StickyModifierState.ONE_SHOT) StickyModifierState.OFF else control,
        alt = if (alt == StickyModifierState.ONE_SHOT) StickyModifierState.OFF else alt,
        meta = if (meta == StickyModifierState.ONE_SHOT) StickyModifierState.OFF else meta,
    )
}

/**
 * UU-Remote-style full PC virtual keyboard with Escape, Tab, Navigation cluster, Fn -> F1-F12,
 * full QWERTY + shifted symbols, sticky Ctrl/Alt/Shift/Meta modifiers, and inverted-T arrows.
 */
@Composable
fun TerminalPcKeyboard(
    modifiers: TerminalModifierLatch,
    onModifiersChange: (TerminalModifierLatch) -> Unit,
    palette: TerminalChromePalette,
    enabled: Boolean,
    onKey: (TerminalVirtualKey) -> Unit,
    modifier: Modifier = Modifier,
) {
    var fnMode by remember { mutableStateOf(false) }
    val shifted = modifiers.shift.isActive
    val view = LocalView.current
    val config = LocalConfiguration.current
    val compactLandscape = config.orientation == Configuration.ORIENTATION_LANDSCAPE || config.screenHeightDp < 500
    val keyHeight = if (compactLandscape) 28.dp else 38.dp
    val rowSpacing = if (compactLandscape) 3.dp else 5.dp

    fun pressKey(key: TerminalVirtualKey) {
        if (!enabled) return
        view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
        onKey(key)
    }

    fun toggleMod(next: TerminalModifierLatch) {
        if (!enabled) return
        view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
        onModifiersChange(next)
    }

    CompositionLocalProvider(LocalPcKeyHeight provides keyHeight) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .background(palette.keyboardPanel)
            .padding(horizontal = 4.dp, vertical = if (compactLandscape) 3.dp else 6.dp)
            .testTag("mirror.pc_keyboard"),
        verticalArrangement = Arrangement.spacedBy(rowSpacing),
    ) {
        // Row 0: Esc, Tab, Home, End, PgUp, PgDn, Ins, Del, Fn
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            PcKeyButton("Esc", palette, isSpecial = true, tag = "mirror.pc.esc", modifier = Modifier.weight(1f)) { pressKey(TerminalVirtualKey.ESCAPE) }
            PcKeyButton("Tab", palette, isSpecial = true, tag = "mirror.pc.tab", modifier = Modifier.weight(1f)) { pressKey(TerminalVirtualKey.TAB) }
            PcKeyButton("Home", palette, isSpecial = true, compact = true, modifier = Modifier.weight(1f)) { pressKey(TerminalVirtualKey.HOME) }
            PcKeyButton("End", palette, isSpecial = true, compact = true, modifier = Modifier.weight(1f)) { pressKey(TerminalVirtualKey.END) }
            PcKeyButton("PgUp", palette, isSpecial = true, compact = true, modifier = Modifier.weight(1f)) { pressKey(TerminalVirtualKey.PAGE_UP) }
            PcKeyButton("PgDn", palette, isSpecial = true, compact = true, modifier = Modifier.weight(1f)) { pressKey(TerminalVirtualKey.PAGE_DOWN) }
            PcKeyButton("Ins", palette, isSpecial = true, compact = true, modifier = Modifier.weight(0.9f)) { pressKey(TerminalVirtualKey.INSERT) }
            PcKeyButton("Del", palette, isSpecial = true, compact = true, modifier = Modifier.weight(0.9f)) { pressKey(TerminalVirtualKey.DELETE) }
            PcModifierButton(
                label = "Fn",
                state = if (fnMode) StickyModifierState.LOCKED else StickyModifierState.OFF,
                palette = palette,
                tag = "mirror.pc.fn",
                modifier = Modifier.weight(1f),
            ) {
                view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                fnMode = !fnMode
            }
        }

        // Row 1: F1–F12 when Fn active, otherwise number/symbol row + Backspace
        if (fnMode) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                val fKeys = listOf(
                    "F1" to TerminalVirtualKey.F1, "F2" to TerminalVirtualKey.F2,
                    "F3" to TerminalVirtualKey.F3, "F4" to TerminalVirtualKey.F4,
                    "F5" to TerminalVirtualKey.F5, "F6" to TerminalVirtualKey.F6,
                    "F7" to TerminalVirtualKey.F7, "F8" to TerminalVirtualKey.F8,
                    "F9" to TerminalVirtualKey.F9, "F10" to TerminalVirtualKey.F10,
                    "F11" to TerminalVirtualKey.F11, "F12" to TerminalVirtualKey.F12,
                )
                for ((label, key) in fKeys) {
                    PcKeyButton(
                        label = label,
                        palette = palette,
                        isSpecial = true,
                        compact = true,
                        tag = "mirror.pc.${label.lowercase()}",
                        modifier = Modifier.weight(1f),
                    ) { pressKey(key) }
                }
            }
        } else {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                val row1 = listOf(
                    Triple("`", "~", TerminalVirtualKey.GRAVE),
                    Triple("1", "!", TerminalVirtualKey.DIGIT_1),
                    Triple("2", "@", TerminalVirtualKey.DIGIT_2),
                    Triple("3", "#", TerminalVirtualKey.DIGIT_3),
                    Triple("4", "$", TerminalVirtualKey.DIGIT_4),
                    Triple("5", "%", TerminalVirtualKey.DIGIT_5),
                    Triple("6", "^", TerminalVirtualKey.DIGIT_6),
                    Triple("7", "&", TerminalVirtualKey.DIGIT_7),
                    Triple("8", "*", TerminalVirtualKey.DIGIT_8),
                    Triple("9", "(", TerminalVirtualKey.DIGIT_9),
                    Triple("0", ")", TerminalVirtualKey.DIGIT_0),
                    Triple("-", "_", TerminalVirtualKey.MINUS),
                    Triple("=", "+", TerminalVirtualKey.EQUAL),
                )
                for ((base, alt, key) in row1) {
                    PcDualLegendKey(
                        primary = if (shifted) alt else base,
                        secondary = if (shifted) base else alt,
                        palette = palette,
                        modifier = Modifier.weight(1f),
                    ) { pressKey(key) }
                }
                PcKeyButton("⌫", palette, isSpecial = true, tag = "mirror.pc.backspace", modifier = Modifier.weight(1.45f)) {
                    pressKey(TerminalVirtualKey.BACKSPACE)
                }
            }
        }

        // Row 2: Q..P + [ ] \
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            val letters = listOf(
                "q" to TerminalVirtualKey.Q, "w" to TerminalVirtualKey.W, "e" to TerminalVirtualKey.E,
                "r" to TerminalVirtualKey.R, "t" to TerminalVirtualKey.T, "y" to TerminalVirtualKey.Y,
                "u" to TerminalVirtualKey.U, "i" to TerminalVirtualKey.I, "o" to TerminalVirtualKey.O,
                "p" to TerminalVirtualKey.P,
            )
            for ((ch, key) in letters) {
                PcKeyButton(if (shifted) ch.uppercase() else ch, palette, modifier = Modifier.weight(1f)) { pressKey(key) }
            }
            PcDualLegendKey(if (shifted) "{" else "[", if (shifted) "[" else "{", palette, Modifier.weight(1f)) { pressKey(TerminalVirtualKey.LEFT_BRACKET) }
            PcDualLegendKey(if (shifted) "}" else "]", if (shifted) "]" else "}", palette, Modifier.weight(1f)) { pressKey(TerminalVirtualKey.RIGHT_BRACKET) }
            PcDualLegendKey(if (shifted) "|" else "\\", if (shifted) "\\" else "|", palette, Modifier.weight(1f)) { pressKey(TerminalVirtualKey.BACKSLASH) }
        }

        // Row 3: A..L + ; ' + Enter
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            val letters = listOf(
                "a" to TerminalVirtualKey.A, "s" to TerminalVirtualKey.S, "d" to TerminalVirtualKey.D,
                "f" to TerminalVirtualKey.F, "g" to TerminalVirtualKey.G, "h" to TerminalVirtualKey.H,
                "j" to TerminalVirtualKey.J, "k" to TerminalVirtualKey.K, "l" to TerminalVirtualKey.L,
            )
            for ((ch, key) in letters) {
                PcKeyButton(
                    label = if (shifted) ch.uppercase() else ch,
                    palette = palette,
                    tag = "mirror.pc.$ch",
                    modifier = Modifier.weight(1f),
                ) { pressKey(key) }
            }
            PcDualLegendKey(if (shifted) ":" else ";", if (shifted) ";" else ":", palette, Modifier.weight(1f)) { pressKey(TerminalVirtualKey.SEMICOLON) }
            PcDualLegendKey(if (shifted) "\"" else "'", if (shifted) "'" else "\"", palette, Modifier.weight(1f)) { pressKey(TerminalVirtualKey.APOSTROPHE) }
            PcKeyButton("↵", palette, isPrimary = true, tag = "mirror.pc.enter", modifier = Modifier.weight(1.7f)) {
                pressKey(TerminalVirtualKey.ENTER)
            }
        }

        // Row 4: Shift + Z..M + , . / + Up arrow
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            PcModifierButton(
                label = "⇧",
                state = modifiers.shift,
                palette = palette,
                tag = "mirror.pc.shift",
                modifier = Modifier.weight(1.35f),
            ) { toggleMod(modifiers.copy(shift = modifiers.shift.advance())) }

            val letters = listOf(
                "z" to TerminalVirtualKey.Z, "x" to TerminalVirtualKey.X, "c" to TerminalVirtualKey.C,
                "v" to TerminalVirtualKey.V, "b" to TerminalVirtualKey.B, "n" to TerminalVirtualKey.N,
                "m" to TerminalVirtualKey.M,
            )
            for ((ch, key) in letters) {
                PcKeyButton(
                    label = if (shifted) ch.uppercase() else ch,
                    palette = palette,
                    tag = "mirror.pc.$ch",
                    modifier = Modifier.weight(1f),
                ) { pressKey(key) }
            }
            PcDualLegendKey(if (shifted) "<" else ",", if (shifted) "," else "<", palette, Modifier.weight(1f)) { pressKey(TerminalVirtualKey.COMMA) }
            PcDualLegendKey(if (shifted) ">" else ".", if (shifted) "." else ">", palette, Modifier.weight(1f)) { pressKey(TerminalVirtualKey.PERIOD) }
            PcDualLegendKey(if (shifted) "?" else "/", if (shifted) "/" else "?", palette, Modifier.weight(1f)) { pressKey(TerminalVirtualKey.SLASH) }
            PcKeyButton("↑", palette, isSpecial = true, tag = "mirror.pc.up", modifier = Modifier.weight(1.1f)) {
                pressKey(TerminalVirtualKey.ARROW_UP)
            }
        }

        // Row 5: Ctrl, Alt, Meta, Space, Left, Down, Right
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            PcModifierButton(
                label = "Ctrl",
                state = modifiers.control,
                palette = palette,
                tag = "mirror.pc.ctrl",
                modifier = Modifier.weight(1.35f),
            ) { toggleMod(modifiers.copy(control = modifiers.control.advance())) }

            PcModifierButton(
                label = "Alt",
                state = modifiers.alt,
                palette = palette,
                tag = "mirror.pc.alt",
                modifier = Modifier.weight(1.2f),
            ) { toggleMod(modifiers.copy(alt = modifiers.alt.advance())) }

            PcModifierButton(
                label = "⌘",
                state = modifiers.meta,
                palette = palette,
                tag = "mirror.pc.meta",
                modifier = Modifier.weight(1.05f),
            ) { toggleMod(modifiers.copy(meta = modifiers.meta.advance())) }

            PcKeyButton("Space", palette, tag = "mirror.pc.space", modifier = Modifier.weight(2.6f)) {
                pressKey(TerminalVirtualKey.SPACE)
            }

            PcKeyButton("←", palette, isSpecial = true, tag = "mirror.pc.left", modifier = Modifier.weight(1.05f)) {
                pressKey(TerminalVirtualKey.ARROW_LEFT)
            }
            PcKeyButton("↓", palette, isSpecial = true, tag = "mirror.pc.down", modifier = Modifier.weight(1.05f)) {
                pressKey(TerminalVirtualKey.ARROW_DOWN)
            }
            PcKeyButton("→", palette, isSpecial = true, tag = "mirror.pc.right", modifier = Modifier.weight(1.05f)) {
                pressKey(TerminalVirtualKey.ARROW_RIGHT)
            }
        }
    }
    }
}

@Composable
private fun PcKeyButton(
    label: String,
    palette: TerminalChromePalette,
    modifier: Modifier = Modifier,
    isSpecial: Boolean = false,
    isPrimary: Boolean = false,
    compact: Boolean = false,
    tag: String? = null,
    onClick: () -> Unit,
) {
    val bg = when {
        isPrimary -> palette.brandBlue
        isSpecial -> palette.specialKeyFill
        else -> palette.keyFill
    }
    val fg = if (isPrimary) Color.White else palette.primaryInk
    val shape = RoundedCornerShape(6.dp)
    Box(
        modifier = modifier
            .height(LocalPcKeyHeight.current)
            .clip(shape)
            .background(bg)
            .border(0.5.dp, palette.keyBorder, shape)
            .clickable(onClick = onClick)
            .let { if (tag != null) it.testTag(tag) else it },
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = fg,
            fontSize = if (compact) 10.sp else 13.sp,
            fontWeight = if (isSpecial || isPrimary) FontWeight.SemiBold else FontWeight.Medium,
            fontFamily = if (isSpecial) FontFamily.SansSerif else FontFamily.Monospace,
            maxLines = 1,
            softWrap = false,
            overflow = TextOverflow.Clip,
        )
    }
}

@Composable
private fun PcDualLegendKey(
    primary: String,
    secondary: String,
    palette: TerminalChromePalette,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val shape = RoundedCornerShape(6.dp)
    Box(
        modifier = modifier
            .height(LocalPcKeyHeight.current)
            .clip(shape)
            .background(palette.keyFill)
            .border(0.5.dp, palette.keyBorder, shape)
            .clickable(onClick = onClick),
    ) {
        Text(
            text = secondary,
            color = palette.secondaryInk.copy(alpha = 0.72f),
            fontSize = 8.sp,
            fontFamily = FontFamily.Monospace,
            maxLines = 1,
            modifier = Modifier
                .align(Alignment.TopEnd)
                .padding(top = 2.dp, end = 3.dp),
        )
        Text(
            text = primary,
            color = palette.primaryInk,
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            fontFamily = FontFamily.Monospace,
            maxLines = 1,
            modifier = Modifier
                .align(Alignment.Center)
                .padding(top = 4.dp),
        )
    }
}

@Composable
private fun PcModifierButton(
    label: String,
    state: StickyModifierState,
    palette: TerminalChromePalette,
    modifier: Modifier = Modifier,
    tag: String? = null,
    onClick: () -> Unit,
) {
    val bg = when (state) {
        StickyModifierState.LOCKED -> palette.brandBlue
        StickyModifierState.ONE_SHOT -> palette.softBlue
        StickyModifierState.OFF -> palette.specialKeyFill
    }
    val fg = when (state) {
        StickyModifierState.LOCKED -> Color.White
        StickyModifierState.ONE_SHOT -> palette.accentInk
        StickyModifierState.OFF -> palette.primaryInk
    }
    val borderColor = if (state.isActive) palette.accentInk.copy(alpha = 0.7f) else palette.keyBorder
    val shape = RoundedCornerShape(6.dp)
    Box(
        modifier = modifier
            .height(LocalPcKeyHeight.current)
            .clip(shape)
            .background(bg)
            .border(if (state.isActive) 1.dp else 0.5.dp, borderColor, shape)
            .clickable(onClick = onClick)
            .let { if (tag != null) it.testTag(tag) else it },
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = fg,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            softWrap = false,
        )
    }
}
