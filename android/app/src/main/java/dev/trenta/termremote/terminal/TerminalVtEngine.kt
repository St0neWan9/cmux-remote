package dev.trenta.termremote.terminal

import java.nio.charset.StandardCharsets
import kotlin.math.max
import kotlin.math.min

/** Style flag bitmask for rendered terminal cells. */
object TerminalStyleFlags {
    const val BOLD = 1 shl 0
    const val ITALIC = 1 shl 1
    const val UNDERLINE = 1 shl 2
    const val STRIKETHROUGH = 1 shl 3
    const val FAINT = 1 shl 4
    const val INVERSE = 1 shl 5
    const val INVISIBLE = 1 shl 6
}

/** One rendered terminal cell with resolved RGB colors and style flags. */
data class TerminalCell(
    val text: String,
    /** 1 for narrow cells, 2 for wide leading glyphs (CJK/emoji), 0 for wide trailing spacers. */
    val width: Int = 1,
    val fg: TerminalRgb,
    val bg: TerminalRgb,
    val flags: Int = 0,
    val isDefaultFg: Boolean = true,
    val isDefaultBg: Boolean = true,
) {
    val isBold: Boolean get() = (flags and TerminalStyleFlags.BOLD) != 0
    val isItalic: Boolean get() = (flags and TerminalStyleFlags.ITALIC) != 0
    val isUnderline: Boolean get() = (flags and TerminalStyleFlags.UNDERLINE) != 0
    val isStrikethrough: Boolean get() = (flags and TerminalStyleFlags.STRIKETHROUGH) != 0
    val isFaint: Boolean get() = (flags and TerminalStyleFlags.FAINT) != 0
    val isInverse: Boolean get() = (flags and TerminalStyleFlags.INVERSE) != 0
    val isInvisible: Boolean get() = (flags and TerminalStyleFlags.INVISIBLE) != 0

    companion object {
        fun blank(fg: TerminalRgb, bg: TerminalRgb): TerminalCell =
            TerminalCell(text = "", width = 1, fg = fg, bg = bg, flags = 0, isDefaultFg = true, isDefaultBg = true)
    }
}

/** Immutable snapshot of a parsed terminal grid ready for Compose Canvas rendering. */
data class TerminalFrame(
    val columns: Int,
    val rows: Int,
    val cells: List<TerminalCell>,
    val cursorX: Int,
    val cursorY: Int,
    val cursorVisible: Boolean,
    val defaultFg: TerminalRgb,
    val defaultBg: TerminalRgb,
    val cursorColor: TerminalRgb,
)

/** Modifier bitmask shared with the PC virtual keyboard and IME quick strip. */
data class TerminalModifiers(
    val shift: Boolean = false,
    val control: Boolean = false,
    val alt: Boolean = false,
    val meta: Boolean = false,
) {
    val isEmpty: Boolean get() = !shift && !control && !alt && !meta
}

/** Virtual PC keyboard keys supported by the UU-Remote-style terminal keyboard. */
enum class TerminalVirtualKey {
    ESCAPE, TAB, ENTER, BACKSPACE, DELETE, INSERT,
    HOME, END, PAGE_UP, PAGE_DOWN,
    ARROW_UP, ARROW_DOWN, ARROW_LEFT, ARROW_RIGHT,
    SPACE,
    F1, F2, F3, F4, F5, F6, F7, F8, F9, F10, F11, F12,
    GRAVE, MINUS, EQUAL, LEFT_BRACKET, RIGHT_BRACKET, BACKSLASH,
    SEMICOLON, APOSTROPHE, COMMA, PERIOD, SLASH,
    DIGIT_0, DIGIT_1, DIGIT_2, DIGIT_3, DIGIT_4, DIGIT_5, DIGIT_6, DIGIT_7, DIGIT_8, DIGIT_9,
    A, B, C, D, E, F, G, H, I, J, K, L, M, N, O, P, Q, R, S, T, U, V, W, X, Y, Z,
}

/**
 * Lightweight, bounded VT100/ANSI/CSI/SGR/TrueColor/CJK terminal emulator for Android.
 *
 * Parses `TerminalSnapshot.vt` (or plain-text fallback) into a [TerminalFrame] with dynamic
 * 16/256/TrueColor theme mapping, DECCKM cursor mode, and bracketed paste awareness.
 */
class TerminalVtEngine(
    columns: Int = 80,
    rows: Int = 24,
    theme: TerminalTheme = TerminalTheme.ghosttyDark,
) {
    private sealed interface ColorSpec {
        data object Default : ColorSpec
        data class Indexed(val index: Int) : ColorSpec
        data class Direct(val rgb: TerminalRgb) : ColorSpec
    }

    private data class RawCell(
        var text: String = "",
        var width: Int = 1,
        var fg: ColorSpec = ColorSpec.Default,
        var bg: ColorSpec = ColorSpec.Default,
        var flags: Int = 0,
    )

    private var cols: Int = columns.coerceIn(1, MAX_COLS)
    private var rowCount: Int = rows.coerceIn(1, MAX_ROWS)
    private var currentTheme: TerminalTheme = theme
    private var palette256: Array<TerminalRgb> = buildPalette256(theme)

    private var grid: Array<Array<RawCell>> = allocateGrid(cols, rowCount)
    private var altGrid: Array<Array<RawCell>>? = null
    private var cursorX: Int = 0
    private var cursorY: Int = 0
    private var savedCursorX: Int = 0
    private var savedCursorY: Int = 0
    private var pendingWrap: Boolean = false
    private var cursorVisible: Boolean = true
    private var scrollTop: Int = 0
    private var scrollBottom: Int = rowCount - 1

    private var curFg: ColorSpec = ColorSpec.Default
    private var curBg: ColorSpec = ColorSpec.Default
    private var curFlags: Int = 0

    var applicationCursorKeys: Boolean = false
        private set
    var bracketedPasteEnabled: Boolean = false
        private set

    fun setTheme(theme: TerminalTheme) {
        currentTheme = theme
        palette256 = buildPalette256(theme)
    }

    fun reset(columns: Int = this.cols, rows: Int = this.rowCount) {
        cols = columns.coerceIn(1, MAX_COLS)
        rowCount = rows.coerceIn(1, MAX_ROWS)
        grid = allocateGrid(cols, rowCount)
        altGrid = null
        cursorX = 0
        cursorY = 0
        savedCursorX = 0
        savedCursorY = 0
        pendingWrap = false
        cursorVisible = true
        scrollTop = 0
        scrollBottom = rowCount - 1
        curFg = ColorSpec.Default
        curBg = ColorSpec.Default
        curFlags = 0
        applicationCursorKeys = false
        bracketedPasteEnabled = false
    }

    fun feed(vtBytes: ByteArray) {
        if (vtBytes.isEmpty()) return
        val capped = if (vtBytes.size > MAX_FEED_BYTES) {
            vtBytes.copyOfRange(vtBytes.size - MAX_FEED_BYTES, vtBytes.size)
        } else {
            vtBytes
        }
        val text = String(capped, StandardCharsets.UTF_8)
        parseText(text)
    }

    fun feedPlainText(text: String) {
        if (text.isEmpty()) return
        val lines = text.split('\n')
        for ((idx, rawLine) in lines.withIndex()) {
            val line = rawLine.trimEnd('\r')
            var i = 0
            while (i < line.length) {
                val cp = line.codePointAt(i)
                val step = Character.charCount(cp)
                if (cp == '\t'.code) {
                    val nextTab = ((cursorX / 8) + 1) * 8
                    cursorX = min(cols - 1, nextTab)
                    pendingWrap = false
                } else if (cp >= 0x20) {
                    putCodePoint(cp)
                }
                i += step
            }
            if (idx < lines.lastIndex) {
                cursorX = 0
                pendingWrap = false
                lineFeed()
            }
        }
    }

    fun snapshot(): TerminalFrame {
        val cells = ArrayList<TerminalCell>(cols * rowCount)
        val defaultFg = currentTheme.foreground
        val defaultBg = currentTheme.background
        for (r in 0 until rowCount) {
            val row = grid[r]
            for (c in 0 until cols) {
                val cell = row[c]
                val resolvedFg = resolveColor(cell.fg, defaultFg)
                val resolvedBg = resolveColor(cell.bg, defaultBg)
                val inverse = (cell.flags and TerminalStyleFlags.INVERSE) != 0
                val finalFg = if (inverse) resolvedBg else resolvedFg
                val finalBg = if (inverse) resolvedFg else resolvedBg
                cells.add(
                    TerminalCell(
                        text = cell.text,
                        width = cell.width,
                        fg = finalFg,
                        bg = finalBg,
                        flags = cell.flags,
                        isDefaultFg = !inverse && cell.fg is ColorSpec.Default,
                        isDefaultBg = !inverse && cell.bg is ColorSpec.Default,
                    ),
                )
            }
        }
        return TerminalFrame(
            columns = cols,
            rows = rowCount,
            cells = cells,
            cursorX = cursorX.coerceIn(0, cols - 1),
            cursorY = cursorY.coerceIn(0, rowCount - 1),
            cursorVisible = cursorVisible,
            defaultFg = defaultFg,
            defaultBg = defaultBg,
            cursorColor = currentTheme.cursor,
        )
    }

    /** Encodes a PC virtual key + modifiers into standard xterm/VT sequences. */
    fun encodeKey(key: TerminalVirtualKey, modifiers: TerminalModifiers = TerminalModifiers()): String {
        val modCode = xtermModCode(modifiers)
        fun csiFinal(letter: Char): String =
            if (modCode > 1) "\u001b[1;${modCode}$letter"
            else if (applicationCursorKeys) "\u001bO$letter" else "\u001b[$letter"

        fun csiTilde(num: Int): String =
            if (modCode > 1) "\u001b[$num;${modCode}~" else "\u001b[$num~"

        fun ss3OrCsi(letter: Char): String =
            if (modCode > 1) "\u001b[1;${modCode}$letter" else "\u001bO$letter"

        return when (key) {
            TerminalVirtualKey.ESCAPE -> "\u001b"
            TerminalVirtualKey.TAB -> if (modifiers.shift) "\u001b[Z" else "\t"
            TerminalVirtualKey.ENTER -> if (modifiers.alt) "\u001b\r" else "\r"
            TerminalVirtualKey.BACKSPACE -> if (modifiers.alt) "\u001b\u007f" else "\u007f"
            TerminalVirtualKey.DELETE -> csiTilde(3)
            TerminalVirtualKey.INSERT -> csiTilde(2)
            TerminalVirtualKey.HOME -> csiFinal('H')
            TerminalVirtualKey.END -> csiFinal('F')
            TerminalVirtualKey.PAGE_UP -> csiTilde(5)
            TerminalVirtualKey.PAGE_DOWN -> csiTilde(6)
            TerminalVirtualKey.ARROW_UP -> csiFinal('A')
            TerminalVirtualKey.ARROW_DOWN -> csiFinal('B')
            TerminalVirtualKey.ARROW_RIGHT -> csiFinal('C')
            TerminalVirtualKey.ARROW_LEFT -> csiFinal('D')
            TerminalVirtualKey.SPACE -> {
                if (modifiers.control) "\u0000"
                else if (modifiers.alt) "\u001b " else " "
            }
            TerminalVirtualKey.F1 -> ss3OrCsi('P')
            TerminalVirtualKey.F2 -> ss3OrCsi('Q')
            TerminalVirtualKey.F3 -> ss3OrCsi('R')
            TerminalVirtualKey.F4 -> ss3OrCsi('S')
            TerminalVirtualKey.F5 -> csiTilde(15)
            TerminalVirtualKey.F6 -> csiTilde(17)
            TerminalVirtualKey.F7 -> csiTilde(18)
            TerminalVirtualKey.F8 -> csiTilde(19)
            TerminalVirtualKey.F9 -> csiTilde(20)
            TerminalVirtualKey.F10 -> csiTilde(21)
            TerminalVirtualKey.F11 -> csiTilde(23)
            TerminalVirtualKey.F12 -> csiTilde(24)
            else -> encodePrintableKey(key, modifiers)
        }
    }

    /** Encodes IME-committed text, honoring latched Ctrl/Alt modifiers for single ASCII keys. */
    fun encodeCommittedText(text: String, modifiers: TerminalModifiers = TerminalModifiers()): String {
        if (text.isEmpty()) return ""
        if (modifiers.isEmpty) return text
        if (text.length == 1) {
            val ch = text[0]
            if (modifiers.control) {
                val ctrl = controlCharFor(ch)
                if (ctrl != null) return if (modifiers.alt) "\u001b$ctrl" else ctrl
            }
            if (modifiers.alt) return "\u001b$text"
        }
        return text
    }

    /** Wraps clipboard text in bracketed paste markers when enabled by the terminal. */
    fun encodePaste(text: String): String {
        val sanitized = text.replace("\u001b[201~", "").replace("\u001b[200~", "")
        return if (bracketedPasteEnabled) "\u001b[200~$sanitized\u001b[201~" else sanitized
    }

    // ---- VT Parser ----

    private fun parseText(input: String) {
        val len = input.length
        var i = 0
        while (i < len) {
            val ch = input[i]
            when (ch) {
                '\u001b' -> {
                    i = parseEscape(input, i + 1)
                }
                '\r' -> {
                    cursorX = 0
                    pendingWrap = false
                    i++
                }
                '\n', '\u000b', '\u000c' -> {
                    lineFeed()
                    i++
                }
                '\b' -> {
                    if (pendingWrap) {
                        pendingWrap = false
                    } else if (cursorX > 0) {
                        cursorX--
                    }
                    i++
                }
                '\t' -> {
                    pendingWrap = false
                    val nextTab = ((cursorX / 8) + 1) * 8
                    cursorX = min(cols - 1, nextTab)
                    i++
                }
                '\u0007', '\u0000' -> {
                    i++
                }
                else -> {
                    val cp = input.codePointAt(i)
                    val step = Character.charCount(cp)
                    if (cp >= 0x20 && cp != 0x7F) {
                        putCodePoint(cp)
                    }
                    i += step
                }
            }
        }
    }

    private fun parseEscape(input: String, start: Int): Int {
        if (start >= input.length) return input.length
        return when (val next = input[start]) {
            '[' -> parseCsi(input, start + 1)
            ']' -> skipStringSequence(input, start + 1) // OSC
            'P', '^', '_' -> skipStringSequence(input, start + 1) // DCS / PM / APC
            '(', ')', '*', '+' -> min(input.length, start + 2) // Charset designation
            '7' -> {
                savedCursorX = cursorX
                savedCursorY = cursorY
                start + 1
            }
            '8' -> {
                cursorX = savedCursorX.coerceIn(0, cols - 1)
                cursorY = savedCursorY.coerceIn(0, rowCount - 1)
                pendingWrap = false
                start + 1
            }
            'D' -> {
                lineFeed()
                start + 1
            }
            'E' -> {
                cursorX = 0
                pendingWrap = false
                lineFeed()
                start + 1
            }
            'M' -> {
                reverseIndex()
                start + 1
            }
            'c' -> {
                reset(cols, rowCount)
                start + 1
            }
            else -> {
                // Skip any intermediate bytes 0x20..0x2F then final byte
                var idx = start
                while (idx < input.length && input[idx].code in 0x20..0x2F) idx++
                min(input.length, idx + 1)
            }
        }
    }

    private fun skipStringSequence(input: String, start: Int): Int {
        var i = start
        while (i < input.length) {
            val ch = input[i]
            if (ch == '\u0007') return i + 1
            if (ch == '\u001b' && i + 1 < input.length && input[i + 1] == '\\') return i + 2
            i++
        }
        return input.length
    }

    private fun parseCsi(input: String, start: Int): Int {
        var i = start
        val paramsStart = i
        while (i < input.length) {
            val code = input[i].code
            if (code in 0x40..0x7E) {
                val finalChar = input[i]
                val rawParams = input.substring(paramsStart, i)
                dispatchCsi(rawParams, finalChar)
                return i + 1
            }
            i++
        }
        return input.length
    }

    private fun dispatchCsi(rawParams: String, finalChar: Char) {
        val isPrivate = rawParams.startsWith('?')
        val cleaned = if (isPrivate || rawParams.startsWith('>') || rawParams.startsWith('=')) {
            rawParams.drop(1)
        } else {
            rawParams
        }
        // Strip intermediate bytes (0x20..0x2F) at tail if any
        val paramPart = cleaned.takeWhile { it in '0'..'9' || it == ';' || it == ':' }

        if (isPrivate) {
            val nums = parseIntList(paramPart)
            when (finalChar) {
                'h' -> applyPrivateMode(nums, enabled = true)
                'l' -> applyPrivateMode(nums, enabled = false)
            }
            return
        }

        when (finalChar) {
            'm' -> applySgr(paramPart)
            'A' -> { // CUU
                val n = max(1, firstParam(paramPart, 1))
                cursorY = max(scrollTop, cursorY - n)
                pendingWrap = false
            }
            'B', 'e' -> { // CUD
                val n = max(1, firstParam(paramPart, 1))
                cursorY = min(scrollBottom, cursorY + n)
                pendingWrap = false
            }
            'C', 'a' -> { // CUF
                val n = max(1, firstParam(paramPart, 1))
                cursorX = min(cols - 1, cursorX + n)
                pendingWrap = false
            }
            'D' -> { // CUB
                val n = max(1, firstParam(paramPart, 1))
                cursorX = max(0, cursorX - n)
                pendingWrap = false
            }
            'E' -> { // CNL
                val n = max(1, firstParam(paramPart, 1))
                cursorY = min(scrollBottom, cursorY + n)
                cursorX = 0
                pendingWrap = false
            }
            'F' -> { // CPL
                val n = max(1, firstParam(paramPart, 1))
                cursorY = max(scrollTop, cursorY - n)
                cursorX = 0
                pendingWrap = false
            }
            'G', '`' -> { // CHA
                val col = max(1, firstParam(paramPart, 1)) - 1
                cursorX = col.coerceIn(0, cols - 1)
                pendingWrap = false
            }
            'd' -> { // VPA
                val row = max(1, firstParam(paramPart, 1)) - 1
                cursorY = row.coerceIn(0, rowCount - 1)
                pendingWrap = false
            }
            'H', 'f' -> { // CUP
                val parts = paramPart.split(';')
                val row = (parts.getOrNull(0)?.toIntOrNull()?.coerceAtLeast(1) ?: 1) - 1
                val col = (parts.getOrNull(1)?.toIntOrNull()?.coerceAtLeast(1) ?: 1) - 1
                cursorY = row.coerceIn(0, rowCount - 1)
                cursorX = col.coerceIn(0, cols - 1)
                pendingWrap = false
            }
            'J' -> eraseInDisplay(firstParam(paramPart, 0))
            'K' -> eraseInLine(firstParam(paramPart, 0))
            'X' -> { // ECH
                val n = max(1, firstParam(paramPart, 1))
                for (c in cursorX until min(cols, cursorX + n)) {
                    clearCell(cursorY, c)
                }
            }
            'P' -> { // DCH
                val n = max(1, firstParam(paramPart, 1))
                val row = grid[cursorY]
                for (c in cursorX until cols) {
                    val src = c + n
                    row[c] = if (src < cols) row[src] else blankRawCell()
                }
            }
            '@' -> { // ICH
                val n = max(1, firstParam(paramPart, 1))
                val row = grid[cursorY]
                for (c in (cols - 1) downTo cursorX) {
                    val src = c - n
                    row[c] = if (src >= cursorX) row[src] else blankRawCell()
                }
            }
            'L' -> { // IL
                if (cursorY in scrollTop..scrollBottom) {
                    val n = max(1, firstParam(paramPart, 1)).coerceAtMost(scrollBottom - cursorY + 1)
                    scrollRegionDown(cursorY, scrollBottom, n)
                }
            }
            'M' -> { // DL
                if (cursorY in scrollTop..scrollBottom) {
                    val n = max(1, firstParam(paramPart, 1)).coerceAtMost(scrollBottom - cursorY + 1)
                    scrollRegionUp(cursorY, scrollBottom, n)
                }
            }
            'S' -> { // SU
                val n = max(1, firstParam(paramPart, 1)).coerceAtMost(scrollBottom - scrollTop + 1)
                scrollRegionUp(scrollTop, scrollBottom, n)
            }
            'T' -> { // SD
                val n = max(1, firstParam(paramPart, 1)).coerceAtMost(scrollBottom - scrollTop + 1)
                scrollRegionDown(scrollTop, scrollBottom, n)
            }
            'r' -> { // DECSTBM
                val parts = paramPart.split(';')
                val top = (parts.getOrNull(0)?.toIntOrNull()?.coerceAtLeast(1) ?: 1) - 1
                val bottom = (parts.getOrNull(1)?.toIntOrNull()?.coerceAtLeast(1) ?: rowCount) - 1
                if (top < bottom && bottom < rowCount) {
                    scrollTop = top
                    scrollBottom = bottom
                } else {
                    scrollTop = 0
                    scrollBottom = rowCount - 1
                }
                cursorX = 0
                cursorY = 0
                pendingWrap = false
            }
            's' -> {
                savedCursorX = cursorX
                savedCursorY = cursorY
            }
            'u' -> {
                cursorX = savedCursorX.coerceIn(0, cols - 1)
                cursorY = savedCursorY.coerceIn(0, rowCount - 1)
                pendingWrap = false
            }
        }
    }

    private fun applyPrivateMode(modes: List<Int>, enabled: Boolean) {
        for (mode in modes) {
            when (mode) {
                1 -> applicationCursorKeys = enabled
                25 -> cursorVisible = enabled
                2004 -> bracketedPasteEnabled = enabled
                1049 -> {
                    if (enabled) {
                        savedCursorX = cursorX
                        savedCursorY = cursorY
                        altGrid = grid
                        grid = allocateGrid(cols, rowCount)
                        cursorX = 0
                        cursorY = 0
                        pendingWrap = false
                    } else {
                        altGrid?.let { grid = it }
                        altGrid = null
                        cursorX = savedCursorX.coerceIn(0, cols - 1)
                        cursorY = savedCursorY.coerceIn(0, rowCount - 1)
                        pendingWrap = false
                    }
                }
                47, 1047 -> {
                    if (enabled) {
                        altGrid = grid
                        grid = allocateGrid(cols, rowCount)
                    } else {
                        altGrid?.let { grid = it }
                        altGrid = null
                    }
                }
            }
        }
    }

    private fun applySgr(paramPart: String) {
        if (paramPart.isEmpty()) {
            resetAttributes()
            return
        }
        val tokens = paramPart.split(';')
        var idx = 0
        while (idx < tokens.size) {
            val token = tokens[idx]
            if (token.contains(':')) {
                applyColonSgr(token)
                idx++
                continue
            }
            val code = token.toIntOrNull() ?: 0
            when (code) {
                0 -> resetAttributes()
                1 -> curFlags = curFlags or TerminalStyleFlags.BOLD
                2 -> curFlags = curFlags or TerminalStyleFlags.FAINT
                3 -> curFlags = curFlags or TerminalStyleFlags.ITALIC
                4 -> curFlags = curFlags or TerminalStyleFlags.UNDERLINE
                7 -> curFlags = curFlags or TerminalStyleFlags.INVERSE
                8 -> curFlags = curFlags or TerminalStyleFlags.INVISIBLE
                9 -> curFlags = curFlags or TerminalStyleFlags.STRIKETHROUGH
                22 -> curFlags = curFlags and (TerminalStyleFlags.BOLD or TerminalStyleFlags.FAINT).inv()
                23 -> curFlags = curFlags and TerminalStyleFlags.ITALIC.inv()
                24 -> curFlags = curFlags and TerminalStyleFlags.UNDERLINE.inv()
                27 -> curFlags = curFlags and TerminalStyleFlags.INVERSE.inv()
                28 -> curFlags = curFlags and TerminalStyleFlags.INVISIBLE.inv()
                29 -> curFlags = curFlags and TerminalStyleFlags.STRIKETHROUGH.inv()
                in 30..37 -> curFg = ColorSpec.Indexed(code - 30)
                39 -> curFg = ColorSpec.Default
                in 40..47 -> curBg = ColorSpec.Indexed(code - 40)
                49 -> curBg = ColorSpec.Default
                in 90..97 -> curFg = ColorSpec.Indexed(code - 90 + 8)
                in 100..107 -> curBg = ColorSpec.Indexed(code - 100 + 8)
                38, 48 -> {
                    val isFg = code == 38
                    val mode = tokens.getOrNull(idx + 1)?.toIntOrNull()
                    if (mode == 5 && idx + 2 < tokens.size) {
                        val colorIndex = (tokens[idx + 2].toIntOrNull() ?: 0).coerceIn(0, 255)
                        if (isFg) curFg = ColorSpec.Indexed(colorIndex) else curBg = ColorSpec.Indexed(colorIndex)
                        idx += 2
                    } else if (mode == 2 && idx + 4 < tokens.size) {
                        val r = (tokens[idx + 2].toIntOrNull() ?: 0).coerceIn(0, 255)
                        val g = (tokens[idx + 3].toIntOrNull() ?: 0).coerceIn(0, 255)
                        val b = (tokens[idx + 4].toIntOrNull() ?: 0).coerceIn(0, 255)
                        val spec = ColorSpec.Direct(TerminalRgb(r, g, b))
                        if (isFg) curFg = spec else curBg = spec
                        idx += 4
                    }
                }
            }
            idx++
        }
    }

    private fun applyColonSgr(token: String) {
        val parts = token.split(':')
        val base = parts.getOrNull(0)?.toIntOrNull() ?: return
        when (base) {
            4 -> {
                val style = parts.getOrNull(1)?.toIntOrNull() ?: 1
                if (style == 0) curFlags = curFlags and TerminalStyleFlags.UNDERLINE.inv()
                else curFlags = curFlags or TerminalStyleFlags.UNDERLINE
            }
            38, 48 -> {
                val isFg = base == 38
                val mode = parts.getOrNull(1)?.toIntOrNull()
                if (mode == 5 && parts.size >= 3) {
                    val index = (parts[2].toIntOrNull() ?: 0).coerceIn(0, 255)
                    if (isFg) curFg = ColorSpec.Indexed(index) else curBg = ColorSpec.Indexed(index)
                } else if (mode == 2) {
                    // Supports both 38:2:r:g:b and ITU 38:2:cs:r:g:b
                    val offset = if (parts.size >= 6) 3 else 2
                    if (parts.size >= offset + 3) {
                        val r = (parts[offset].toIntOrNull() ?: 0).coerceIn(0, 255)
                        val g = (parts[offset + 1].toIntOrNull() ?: 0).coerceIn(0, 255)
                        val b = (parts[offset + 2].toIntOrNull() ?: 0).coerceIn(0, 255)
                        val spec = ColorSpec.Direct(TerminalRgb(r, g, b))
                        if (isFg) curFg = spec else curBg = spec
                    }
                }
            }
        }
    }

    private fun resetAttributes() {
        curFg = ColorSpec.Default
        curBg = ColorSpec.Default
        curFlags = 0
    }

    private fun putCodePoint(cp: Int) {
        val width = charDisplayWidth(cp)
        val glyph = String(Character.toChars(cp))
        if (width == 0) {
            // Combining mark: attach to previous cell if possible.
            val targetX = if (pendingWrap) cursorX else (cursorX - 1).coerceAtLeast(0)
            val prev = grid[cursorY][targetX]
            if (prev.text.isNotEmpty() && prev.width > 0) {
                prev.text += glyph
            }
            return
        }

        if (pendingWrap) {
            cursorX = 0
            lineFeed()
            pendingWrap = false
        }

        if (width == 2 && cursorX == cols - 1) {
            clearCell(cursorY, cursorX)
            cursorX = 0
            lineFeed()
        }

        // If overwriting half of an existing wide char, clean up its partner.
        clearWideOverlap(cursorY, cursorX)
        if (width == 2 && cursorX + 1 < cols) {
            clearWideOverlap(cursorY, cursorX + 1)
        }

        grid[cursorY][cursorX] = RawCell(
            text = glyph,
            width = width,
            fg = curFg,
            bg = curBg,
            flags = curFlags,
        )
        if (width == 2 && cursorX + 1 < cols) {
            grid[cursorY][cursorX + 1] = RawCell(
                text = "",
                width = 0,
                fg = curFg,
                bg = curBg,
                flags = curFlags,
            )
        }

        if (cursorX + width >= cols) {
            cursorX = cols - 1
            pendingWrap = true
        } else {
            cursorX += width
        }
    }

    private fun clearWideOverlap(row: Int, col: Int) {
        val cell = grid[row][col]
        if (cell.width == 0 && col > 0) {
            grid[row][col - 1] = blankRawCell()
        } else if (cell.width == 2 && col + 1 < cols) {
            grid[row][col + 1] = blankRawCell()
        }
    }

    private fun lineFeed() {
        if (cursorY == scrollBottom) {
            scrollRegionUp(scrollTop, scrollBottom, 1)
        } else if (cursorY < rowCount - 1) {
            cursorY++
        }
    }

    private fun reverseIndex() {
        if (cursorY == scrollTop) {
            scrollRegionDown(scrollTop, scrollBottom, 1)
        } else if (cursorY > 0) {
            cursorY--
        }
    }

    private fun scrollRegionUp(top: Int, bottom: Int, lines: Int) {
        for (r in top..bottom - lines) {
            grid[r] = grid[r + lines]
        }
        for (r in (bottom - lines + 1)..bottom) {
            grid[r] = Array(cols) { blankRawCell() }
        }
    }

    private fun scrollRegionDown(top: Int, bottom: Int, lines: Int) {
        for (r in bottom downTo top + lines) {
            grid[r] = grid[r - lines]
        }
        for (r in top until top + lines) {
            grid[r] = Array(cols) { blankRawCell() }
        }
    }

    private fun eraseInDisplay(mode: Int) {
        when (mode) {
            0 -> {
                eraseInLine(0)
                for (r in (cursorY + 1) until rowCount) {
                    grid[r] = Array(cols) { blankRawCell() }
                }
            }
            1 -> {
                for (r in 0 until cursorY) {
                    grid[r] = Array(cols) { blankRawCell() }
                }
                eraseInLine(1)
            }
            2, 3 -> {
                for (r in 0 until rowCount) {
                    grid[r] = Array(cols) { blankRawCell() }
                }
            }
        }
    }

    private fun eraseInLine(mode: Int) {
        when (mode) {
            0 -> for (c in cursorX until cols) clearCell(cursorY, c)
            1 -> for (c in 0..cursorX) clearCell(cursorY, c)
            2 -> for (c in 0 until cols) clearCell(cursorY, c)
        }
    }

    private fun clearCell(row: Int, col: Int) {
        grid[row][col] = blankRawCell()
    }

    private fun blankRawCell(): RawCell = RawCell(text = "", width = 1, fg = curFg, bg = curBg, flags = 0)

    private fun resolveColor(spec: ColorSpec, fallback: TerminalRgb): TerminalRgb = when (spec) {
        ColorSpec.Default -> fallback
        is ColorSpec.Indexed -> palette256[spec.index.coerceIn(0, 255)]
        is ColorSpec.Direct -> spec.rgb
    }

    private fun firstParam(paramPart: String, defaultValue: Int): Int {
        if (paramPart.isEmpty()) return defaultValue
        val first = paramPart.substringBefore(';')
        return first.toIntOrNull() ?: defaultValue
    }

    private fun parseIntList(paramPart: String): List<Int> =
        paramPart.split(';').mapNotNull { it.toIntOrNull() }

    private fun allocateGrid(columns: Int, rows: Int): Array<Array<RawCell>> =
        Array(rows) { Array(columns) { RawCell() } }

    companion object {
        private const val MAX_COLS = 400
        private const val MAX_ROWS = 200
        private const val MAX_FEED_BYTES = 512 * 1024

        private fun buildPalette256(theme: TerminalTheme): Array<TerminalRgb> {
            val out = Array(256) { TerminalRgb(0, 0, 0) }
            for (i in 0 until 16) {
                out[i] = theme.ansiPalette.getOrElse(i) { theme.foreground }
            }
            val steps = intArrayOf(0x00, 0x5F, 0x87, 0xAF, 0xD7, 0xFF)
            var idx = 16
            for (r in 0 until 6) {
                for (g in 0 until 6) {
                    for (b in 0 until 6) {
                        out[idx++] = TerminalRgb(steps[r], steps[g], steps[b])
                    }
                }
            }
            for (gray in 0 until 24) {
                val v = 8 + gray * 10
                out[idx++] = TerminalRgb(v, v, v)
            }
            return out
        }

        private fun xtermModCode(m: TerminalModifiers): Int {
            var bits = 0
            if (m.shift) bits = bits or 1
            if (m.alt) bits = bits or 2
            if (m.control) bits = bits or 4
            if (m.meta) bits = bits or 8
            return if (bits == 0) 1 else bits + 1
        }

        private fun controlCharFor(ch: Char): String? = when (val upper = ch.uppercaseChar()) {
            in 'A'..'Z' -> (upper.code - 'A'.code + 1).toChar().toString()
            '@', ' ' -> "\u0000"
            '[' -> "\u001b"
            '\\' -> "\u001c"
            ']' -> "\u001d"
            '^' -> "\u001e"
            '_' -> "\u001f"
            '?' -> "\u007f"
            else -> null
        }

        private fun encodePrintableKey(key: TerminalVirtualKey, modifiers: TerminalModifiers): String {
            val pair: Pair<Char, Char> = when (key) {
                TerminalVirtualKey.GRAVE -> '`' to '~'
                TerminalVirtualKey.MINUS -> '-' to '_'
                TerminalVirtualKey.EQUAL -> '=' to '+'
                TerminalVirtualKey.LEFT_BRACKET -> '[' to '{'
                TerminalVirtualKey.RIGHT_BRACKET -> ']' to '}'
                TerminalVirtualKey.BACKSLASH -> '\\' to '|'
                TerminalVirtualKey.SEMICOLON -> ';' to ':'
                TerminalVirtualKey.APOSTROPHE -> '\'' to '"'
                TerminalVirtualKey.COMMA -> ',' to '<'
                TerminalVirtualKey.PERIOD -> '.' to '>'
                TerminalVirtualKey.SLASH -> '/' to '?'
                TerminalVirtualKey.DIGIT_0 -> '0' to ')'
                TerminalVirtualKey.DIGIT_1 -> '1' to '!'
                TerminalVirtualKey.DIGIT_2 -> '2' to '@'
                TerminalVirtualKey.DIGIT_3 -> '3' to '#'
                TerminalVirtualKey.DIGIT_4 -> '4' to '$'
                TerminalVirtualKey.DIGIT_5 -> '5' to '%'
                TerminalVirtualKey.DIGIT_6 -> '6' to '^'
                TerminalVirtualKey.DIGIT_7 -> '7' to '&'
                TerminalVirtualKey.DIGIT_8 -> '8' to '*'
                TerminalVirtualKey.DIGIT_9 -> '9' to '('
                else -> {
                    val letter = key.name.firstOrNull()?.lowercaseChar() ?: return ""
                    letter to letter.uppercaseChar()
                }
            }
            val ch = if (modifiers.shift) pair.second else pair.first
            if (modifiers.control) {
                val ctrl = controlCharFor(pair.first)
                if (ctrl != null) return if (modifiers.alt) "\u001b$ctrl" else ctrl
            }
            return if (modifiers.alt) "\u001b$ch" else ch.toString()
        }

        /** East Asian Wide / Fullwidth / Emoji wcwidth approximation for accurate CJK layout. */
        internal fun charDisplayWidth(cp: Int): Int {
            if (cp == 0) return 0
            val type = Character.getType(cp)
            if (type == Character.NON_SPACING_MARK.toInt() ||
                type == Character.ENCLOSING_MARK.toInt() ||
                type == Character.FORMAT.toInt()
            ) {
                return 0
            }
            return when {
                cp in 0x1100..0x115F -> 2
                cp in 0x2329..0x232A -> 2
                cp in 0x2E80..0x303E -> 2
                cp in 0x3040..0xA4CF -> 2
                cp in 0xAC00..0xD7A3 -> 2
                cp in 0xF900..0xFAFF -> 2
                cp in 0xFE10..0xFE19 -> 2
                cp in 0xFE30..0xFE6F -> 2
                cp in 0xFF00..0xFF60 -> 2
                cp in 0xFFE0..0xFFE6 -> 2
                cp in 0x1F300..0x1FAFF -> 2
                cp in 0x20000..0x3FFFD -> 2
                else -> 1
            }
        }
    }
}
