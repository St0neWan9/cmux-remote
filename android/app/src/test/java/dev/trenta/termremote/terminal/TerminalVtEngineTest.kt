package dev.trenta.termremote.terminal

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.charset.StandardCharsets

class TerminalVtEngineTest {
    @Test
    fun parsesAnsiTrueColorCjkAndThemes() {
        val engine = TerminalVtEngine(columns = 60, rows = 8, theme = TerminalTheme.ghosttyDark)
        val vt = "\u001b[2J\u001b[H" +
            "\u001b[1;31mRed\u001b[0m " +
            "\u001b[38;2;232;234;237m中文测试\u001b[0m"
        engine.feed(vt.toByteArray(StandardCharsets.UTF_8))

        val darkFrame = engine.snapshot()
        assertEquals("R", darkFrame.cells[0].text)
        assertTrue(darkFrame.cells[0].isBold)
        assertEquals(TerminalTheme.ghosttyDark.ansiPalette[1], darkFrame.cells[0].fg)

        // CJK wide char at col 4 occupies width 2 + trailing spacer 0
        assertEquals("中", darkFrame.cells[4].text)
        assertEquals(2, darkFrame.cells[4].width)
        assertEquals(0, darkFrame.cells[5].width)
        assertEquals(TerminalRgb(232, 234, 237), darkFrame.cells[4].fg)

        // Live theme switch updates default bg and ANSI 16 palette immediately
        engine.setTheme(TerminalTheme.paperLight)
        val lightFrame = engine.snapshot()
        assertEquals(TerminalTheme.paperLight.background, lightFrame.defaultBg)
        assertEquals(TerminalTheme.paperLight.ansiPalette[1], lightFrame.cells[0].fg)
        assertNotEquals(darkFrame.cells[0].fg, lightFrame.cells[0].fg)
    }

    @Test
    fun adaptsDarkModeTrueColorForLightThemes() {
        val lightBg = TerminalTheme.paperLight.background
        val paleWhiteText = TerminalRgb(0xE8EAED)
        assertTrue(paleWhiteText.contrastRatio(lightBg) < 1.5)

        val adapted = paleWhiteText.adjustedForContrast(lightBg, minimumRatio = 4.2)
        assertTrue(
            "Adapted contrast should be >= 4.2, got ${adapted.contrastRatio(lightBg)}",
            adapted.contrastRatio(lightBg) >= 4.2,
        )

        // Antigravity's 48;5;236 (#303030) dark inline-code highlight lifts to a soft light chip on Paper Light
        val darkChipBg = TerminalRgb(0x303030)
        val adaptedChipBg = darkChipBg.adaptedBackground(lightBg)
        assertTrue("Expected soft light chip bg, got lum=${adaptedChipBg.relativeLuminance}", adaptedChipBg.relativeLuminance > 0.70)
        assertNotEquals(lightBg, adaptedChipBg)
        assertEquals(darkChipBg, darkChipBg.adaptedBackground(TerminalTheme.ghosttyDark.background))
    }

    @Test
    fun reflowsAntigravityAndClaudeCodeLayoutsForMobile() {
        val engine = TerminalVtEngine(columns = 120, rows = 14, theme = TerminalTheme.ghosttyDark)
        val rule = "─".repeat(120)
        val boxTop = "╭" + "─".repeat(118) + "╮"
        val boxBody = "│ ❯ Claude Code 圆角输入框测试" + " ".repeat(87) + "│"
        val boxBottom = "╰" + "─".repeat(118) + "╯"
        val statusBar = "? for shortcuts" + " ".repeat(75) + "auto · Gemini 4 Neon · high"

        val vt = "\u001b[2J\u001b[H" + listOf(
            rule,
            boxTop,
            boxBody,
            boxBottom,
            "> Auto mode: edits & safe commands auto-approved",
            rule,
            statusBar,
        ).joinToString("\r\n") + "\u001b[5;3H"

        engine.feed(vt.toByteArray(StandardCharsets.UTF_8))
        val raw = engine.snapshot()
        val reflowed = TerminalMobileReflow().reflow(raw, targetColumns = 44)

        assertEquals(44, reflowed.columns)
        assertTrue(reflowed.rows <= 12)

        fun rowText(rowIndex: Int): String =
            (0 until reflowed.columns).joinToString("") { c ->
                val cell = reflowed.cells[rowIndex * reflowed.columns + c]
                if (cell.width == 0) "" else cell.text.ifEmpty { " " }
            }.trimEnd()

        // Row 0: divider resized cleanly to 44 chars
        assertEquals("─".repeat(44), rowText(0))
        // Row 1: Claude Code box top border resized cleanly to 44 chars
        assertEquals("╭" + "─".repeat(42) + "╮", rowText(1))
        // Row 2: box interior without far-right padded vertical bar
        assertTrue(rowText(2).contains("Claude Code"))
        assertFalse(rowText(2).endsWith("│"))
        // Row 3: Claude Code box bottom border resized cleanly to 44 chars
        assertEquals("╰" + "─".repeat(42) + "╯", rowText(3))

        // Split status bar compacted into tidy lines containing both halves
        val allText = (0 until reflowed.rows).joinToString("\n") { rowText(it) }
        assertTrue(allText.contains("? for shortcuts"))
        assertTrue(allText.contains("auto · Gemini 4 Neon · high"))

        // Cursor preserved on the composer row
        assertEquals(2, reflowed.cursorX)
        assertEquals(4, reflowed.cursorY)
    }

    @Test
    fun trimsClaudeShadedBlankPaddingAndResolvesComposerCursor() {
        val engine = TerminalVtEngine(columns = 161, rows = 12, theme = TerminalTheme.paperLight)
        val rule = "─".repeat(161)
        val shadedRow = "\u001b[48;5;237m 1. finance 客户端测试" + " ".repeat(137) + "│\u001b[0m"
        val emptyShaded = "\u001b[48;5;237m" + " ".repeat(161) + "\u001b[0m"
        val vt = "\u001b[2J\u001b[H" + listOf(
            shadedRow,
            emptyShaded,
            rule,
            "❯ hello",
            rule,
            "▸▸ bypass permissions on (shift+tab to cycle)",
        ).joinToString("\r\n")

        engine.feed(vt.toByteArray(StandardCharsets.UTF_8))
        val wide = engine.snapshot()
        assertEquals(5, wide.cursorY)

        val mobile = TerminalMobileReflow().reflow(wide, targetColumns = 42)
        // 7 rows (the status bar wraps once to 2 lines because 46 > 42), NO 3-line gray blank blocks!
        assertTrue("Expected compact rows <= 7, got ${mobile.rows}", mobile.rows <= 7)
        // Row 1 (empty shaded spacer) has default background cells (not shaded gray blocks)
        val row1HasShaded = (0 until mobile.columns).any { c -> !mobile.cells[1 * mobile.columns + c].isDefaultBg }
        assertFalse(row1HasShaded)
        // Cursor moved out of status bar into `❯ hello` composer at row 3, col 7
        assertTrue(mobile.cursorVisible)
        assertEquals(3, mobile.cursorY)
        assertEquals(7, mobile.cursorX)
    }

    @Test
    fun encodesPcKeysAppCursorAndBracketedPaste() {
        val engine = TerminalVtEngine(columns = 80, rows = 24)
        assertEquals("\u001b[A", engine.encodeKey(TerminalVirtualKey.ARROW_UP))
        assertEquals("\u001bOQ", engine.encodeKey(TerminalVirtualKey.F2))
        assertEquals("\u0003", engine.encodeKey(TerminalVirtualKey.C, TerminalModifiers(control = true)))
        assertEquals("\u001b[Z", engine.encodeKey(TerminalVirtualKey.TAB, TerminalModifiers(shift = true)))

        // Enable DECCKM (?1h) and bracketed paste (?2004h)
        engine.feed("\u001b[?1h\u001b[?2004h".toByteArray(StandardCharsets.UTF_8))
        assertTrue(engine.applicationCursorKeys)
        assertTrue(engine.bracketedPasteEnabled)
        assertEquals("\u001bOA", engine.encodeKey(TerminalVirtualKey.ARROW_UP))
        assertEquals("\u001b[200~hello\u001b[201~", engine.encodePaste("hello"))
    }

    @Test
    fun localEchoPredictsTrimsConfirmedPrefixAndClearsAfterPostSendFrame() {
        val engine = TerminalVtEngine(columns = 40, rows = 6)
        engine.feed("\u001b[2J\u001b[H> ".toByteArray(StandardCharsets.UTF_8))
        val base = engine.snapshot()
        val echo = TerminalLocalEchoState()

        echo.predictInsert("你好", base, nowMs = 100L)
        echo.predictInsert("世界!", base, nowMs = 120L)
        echo.predictBackspace(base, nowMs = 140L)
        assertEquals("你好世界", echo.predictedText)
        assertEquals(0, echo.pendingBackspaces)

        engine.reset(40, 6)
        engine.feed("\u001b[2J\u001b[H> 你好".toByteArray(StandardCharsets.UTF_8))
        val mid = engine.snapshot()
        echo.reconcile(mid, frameChanged = true, hasPendingInput = true, fetchedAfterLastSend = false, nowMs = 200L)
        assertEquals("世界", echo.predictedText)

        echo.markInputDispatched(nowMs = 250L)
        echo.reconcile(mid, frameChanged = false, hasPendingInput = false, fetchedAfterLastSend = false, nowMs = 260L)
        assertEquals("世界", echo.predictedText)

        engine.reset(40, 6)
        engine.feed("\u001b[2J\u001b[H> 你好世界".toByteArray(StandardCharsets.UTF_8))
        val finalFrame = engine.snapshot()
        echo.reconcile(finalFrame, frameChanged = true, hasPendingInput = false, fetchedAfterLastSend = true, nowMs = 300L)
        assertTrue(echo.isEmpty)
    }
}
