import Foundation
import Testing
import TermRemoteGhostty

@Suite struct GhosttyTerminalEngineTests {
    @Test func replaysVTColorsStylesWideCharsAndCursor() throws {
        let engine = try GhosttyTerminalEngine(columns: 40, rows: 10)
        // Truecolor green foreground, bold, followed by CJK wide characters.
        let vt = Data("\u{1b}[1;38;2;16;185;129mHi\u{1b}[0m 你好".utf8)
        let frame = engine.loadSnapshot(columns: 40, rows: 10, vt: vt, fallbackText: "")

        #expect(frame.columns == 40)
        #expect(frame.rows == 10)
        #expect(frame.grid.count == 10)
        #expect(frame.grid[0][0].text == "H")
        #expect(frame.grid[0][0].isBold)
        #expect(frame.grid[0][0].foreground == GhosttyRGB(r: 16, g: 185, b: 129))
        #expect(frame.grid[0][1].text == "i")
        // Column 2 is space, column 3 is '你' (width 2), column 4 is wide spacer tail (width 0).
        #expect(frame.grid[0][3].text == "你")
        #expect(frame.grid[0][3].width == 2)
        #expect(frame.grid[0][4].width == 0)
        #expect(frame.grid[0][5].text == "好")
        #expect(frame.grid[0][5].width == 2)
        #expect(frame.cursorVisible)
        #expect(frame.cursorX == 7)
        #expect(frame.cursorY == 0)
        #expect(frame.plainText.hasPrefix("Hi 你好"))
    }

    @Test func normalizesLFOnlyVTAndPlainTextFallback() throws {
        let engine = try GhosttyTerminalEngine(columns: 30, rows: 5)
        let lfOnly = Data("\u{1b}[31mLine1\u{1b}[0m\nLine2".utf8)
        let vtFrame = engine.loadSnapshot(columns: 30, rows: 5, vt: lfOnly, fallbackText: "")
        #expect(vtFrame.grid[0][0].text == "L")
        #expect(vtFrame.grid[1][0].text == "L")

        let plainFrame = engine.loadSnapshot(columns: 30, rows: 5, vt: nil, fallbackText: "Alpha\nBeta")
        #expect(plainFrame.grid[0][0].text == "A")
        #expect(plainFrame.grid[1][0].text == "B")
    }

    @Test func encodesPCKeyboardSequencesIncludingModifiersAndTerminalModes() throws {
        let engine = try GhosttyTerminalEngine(columns: 80, rows: 24)

        let ctrlC = try #require(engine.encodeKey(.c, modifiers: .control))
        #expect(ctrlC == Data([0x03]))

        let altB = try #require(engine.encodeKey(.b, modifiers: .alt))
        #expect(altB == Data("\u{1b}b".utf8))

        let shiftTab = try #require(engine.encodeKey(.tab, modifiers: .shift))
        #expect(shiftTab == Data("\u{1b}[Z".utf8))

        let upNormal = try #require(engine.encodeKey(.arrowUp))
        #expect(upNormal == Data("\u{1b}[A".utf8))

        let ctrlRight = try #require(engine.encodeKey(.arrowRight, modifiers: .control))
        #expect(ctrlRight == Data("\u{1b}[1;5C".utf8))

        let f1 = try #require(engine.encodeKey(.f1))
        #expect(f1 == Data("\u{1b}OP".utf8))

        // Enable DECCKM (cursor key application mode) and verify arrow encoding tracks terminal mode.
        _ = engine.writeVT(Data("\u{1b}[?1h".utf8))
        let upApp = try #require(engine.encodeKey(.arrowUp))
        #expect(upApp == Data("\u{1b}OA".utf8))
    }

    @Test func encodesBracketedAndUnbracketedPasteFromTerminalMode() throws {
        let engine = try GhosttyTerminalEngine(columns: 80, rows: 24)
        let plain = try #require(engine.encodePaste("hello\nworld"))
        #expect(String(decoding: plain, as: UTF8.self) == "hello\rworld")

        _ = engine.writeVT(Data("\u{1b}[?2004h".utf8))
        let bracketed = try #require(engine.encodePaste("hello\nworld"))
        #expect(String(decoding: bracketed, as: UTF8.self) == "\u{1b}[200~hello\nworld\u{1b}[201~")
    }

    @Test func appliesLightAndDarkThemePalettesAndAdaptsTrueColorContrast() throws {
        let engine = try GhosttyTerminalEngine(columns: 40, rows: 6, theme: .tokyoNight)
        let vt = Data("\u{1b}[31mR\u{1b}[0mD".utf8)
        let darkFrame = engine.loadSnapshot(columns: 40, rows: 6, vt: vt, fallbackText: "")
        #expect(darkFrame.defaultBackground == GhosttyTerminalTheme.tokyoNight.background)
        #expect(darkFrame.defaultForeground == GhosttyTerminalTheme.tokyoNight.foreground)
        #expect(darkFrame.grid[0][0].foreground == GhosttyTerminalTheme.tokyoNight.ansiPalette[1])
        #expect(darkFrame.grid[0][1].foreground == GhosttyTerminalTheme.tokyoNight.foreground)

        let lightFrame = engine.setTheme(.githubLight)
        #expect(lightFrame.defaultBackground == GhosttyTerminalTheme.githubLight.background)
        #expect(lightFrame.defaultForeground == GhosttyTerminalTheme.githubLight.foreground)
        #expect(lightFrame.grid[0][0].foreground == GhosttyTerminalTheme.githubLight.ansiPalette[1])
        #expect(lightFrame.grid[0][1].foreground == GhosttyTerminalTheme.githubLight.foreground)

        // Hardcoded light-on-dark TrueColor text (#E8EAED) must adapt to legible dark ink on white.
        let lightGrayOnDark = GhosttyRGB(hex: 0xE8EAED)
        let adapted = lightGrayOnDark.adjustedForContrast(against: GhosttyTerminalTheme.githubLight.background, minimumRatio: 4.2)
        #expect(adapted.contrastRatio(against: GhosttyTerminalTheme.githubLight.background) >= 4.2)
        // Already high-contrast colors stay untouched.
        let untouched = GhosttyRGB(hex: 0x0969DA).adjustedForContrast(against: GhosttyTerminalTheme.githubLight.background, minimumRatio: 4.2)
        #expect(untouched == GhosttyRGB(hex: 0x0969DA))
    }

    @Test func reflowsWideAntigravityAndClaudeCodeTUIsToMobileWidth() throws {
        let engine = try GhosttyTerminalEngine(columns: 160, rows: 16, theme: .ghosttyDark)
        let rule = String(repeating: "─", count: 160)
        let agyVT = "\u{1b}[2J\u{1b}[H" + [
            "\u{1b}[38;2;60;64;67m\(rule)\u{1b}[0m",
            "\u{1b}[38;2;138;180;248m>\u{1b}[0m 你好世界这是一段用来测试移动端自适应重排的长中文句子",
            "\u{1b}[38;2;60;64;67m\(rule)\u{1b}[0m",
            "\u{1b}[38;2;154;160;166mesc to cancel" + String(repeating: " ", count: 118) + "\u{1b}[38;2;249;171;0mauto\u{1b}[38;2;154;160;166m · Gemini 4 Neon · high\u{1b}[0m",
            "\u{1b}[2;5H\u{1b}[?25h"
        ].joined(separator: "\r\n")
        let wideFrame = engine.loadSnapshot(columns: 160, rows: 16, vt: Data(agyVT.utf8), fallbackText: "")
        let mobile = GhosttyMobileReflow().reflow(wideFrame, targetColumns: 44)

        #expect(mobile.columns == 44)
        // Divider fits cleanly on 1 row of 44 dashes instead of wrapping 4 times.
        #expect(mobile.grid[0].count == 44)
        #expect(mobile.grid[0].allSatisfy { $0.text == "─" })
        // Prompt wraps cleanly without splitting wide CJK characters, and cursor remaps accurately.
        #expect(mobile.cursorVisible)
        #expect(mobile.cursorY == 1)
        #expect(mobile.cursorX == 4)
        // Split status bar compacts huge whitespace gap instead of producing blank wrapped lines.
        let statusLines = mobile.plainText.split(separator: "\n").map(String.init)
        #expect(statusLines.contains { $0.contains("esc to cancel") })
        #expect(statusLines.contains { $0.contains("Gemini 4 Neon") })

        // Claude Code rounded box borders refit to mobile width.
        let claudeRule = String(repeating: "─", count: 118)
        let claudeVT = "\u{1b}[2J\u{1b}[H" + [
            "╭\(claudeRule)╮",
            "│ ❯ Refactor terminal layout for mobile screens" + String(repeating: " ", count: 72) + "│",
            "╰\(claudeRule)╯"
        ].joined(separator: "\r\n")
        let claudeWide = engine.loadSnapshot(columns: 120, rows: 8, vt: Data(claudeVT.utf8), fallbackText: "")
        let claudeMobile = GhosttyMobileReflow().reflow(claudeWide, targetColumns: 42)
        #expect(claudeMobile.grid[0].first?.text == "╭")
        #expect(claudeMobile.grid[0].last?.text == "╮")
        #expect(claudeMobile.grid[0].count == 42)
        #expect(claudeMobile.grid.last?.first?.text == "╰")
        #expect(claudeMobile.grid.last?.last?.text == "╯")

        // Ultra-wide 327-col Antigravity status bar with cursor parked at the end compacts onto 1 single line.
        let wideStatus = "\u{1b}[2J\u{1b}[H? for shortcuts" + String(repeating: " ", count: 280) + "auto · Gemini 4 Neon · high"
        let wideStatusFrame = engine.loadSnapshot(columns: 327, rows: 8, vt: Data(wideStatus.utf8), fallbackText: "")
        let mobileStatus = GhosttyMobileReflow().reflow(wideStatusFrame, targetColumns: 42)
        #expect(mobileStatus.rows == 1)
        #expect(mobileStatus.plainText.contains("? for short"))
        #expect(mobileStatus.plainText.contains("auto · Gemini 4 Neon · high"))
    }

    @Test func adaptsDarkInlineCodeBackgroundsForLightThemes() {
        let paperBg = GhosttyTerminalTheme.paperLight.background
        // Antigravity's 48;5;236 (#303030) inline code chip on Paper Light becomes a soft light highlight, not charcoal.
        let codeChipBg = GhosttyRGB(hex: 0x303030)
        let adaptedChip = codeChipBg.adaptedBackground(forTerminalBackground: paperBg)
        #expect(adaptedChip.relativeLuminance > 0.70)
        #expect(adaptedChip != paperBg)

        // Foreground inside the adapted chip automatically achieves readable dark ink contrast.
        let adaptedFg = GhosttyRGB(hex: 0xE8EAED).adjustedForContrast(against: adaptedChip, minimumRatio: 4.2)
        #expect(adaptedFg.contrastRatio(against: adaptedChip) >= 4.2)

        // Dark green diff tint lifts into a soft light pastel on Paper Light.
        let darkDiffGreen = GhosttyRGB(hex: 0x1B3B2B)
        let lightDiffGreen = darkDiffGreen.adaptedBackground(forTerminalBackground: paperBg)
        #expect(lightDiffGreen.relativeLuminance > 0.65)
        #expect(lightDiffGreen.g > lightDiffGreen.r)

        // On dark themes, 48;5;236 stays its native subtle dark surface.
        let darkBg = GhosttyTerminalTheme.ghosttyDark.background
        #expect(codeChipBg.adaptedBackground(forTerminalBackground: darkBg) == codeChipBg)

        // Near-black explicit dark backgrounds (#000000) disappear into light canvas instead of turning gray.
        #expect(GhosttyRGB(hex: 0x000000).adaptedBackground(forTerminalBackground: paperBg) == paperBg)
    }

    @Test func trimsClaudeShadedBlankPaddingAndResolvesComposerCursor() throws {
        let engine = try GhosttyTerminalEngine(columns: 161, rows: 12, theme: .paperLight)
        let rule = String(repeating: "─", count: 161)
        // Claude Code shaded user-prompt row padded to 161 cols + far-right `│`, followed by an empty shaded row,
        // and a bottom composer framed between two dividers while EOF cursor sits on the status bar below.
        let shadedRow = "\u{1b}[48;5;237m 1. finance 客户端测试" + String(repeating: " ", count: 137) + "│\u{1b}[0m"
        let emptyShadedRow = "\u{1b}[48;5;237m" + String(repeating: " ", count: 161) + "\u{1b}[0m"
        let vt = "\u{1b}[2J\u{1b}[H" + [
            shadedRow,
            emptyShadedRow,
            rule,
            "❯ hello",
            rule,
            "▸▸ bypass permissions on (shift+tab to cycle)"
        ].joined(separator: "\r\n")

        let wide = engine.loadSnapshot(columns: 161, rows: 12, vt: Data(vt.utf8), fallbackText: "")
        // Hardware cursor landed at EOF on row 5 (status bar).
        #expect(wide.cursorY == 5)

        let mobile = GhosttyMobileReflow().reflow(wide, targetColumns: 42)
        // Row 0: shaded prompt does NOT wrap into 3 gray blank blocks, and far-right `│` is stripped
        // (total 7 rows because the 46-col bottom notice wraps once at 42 cols).
        #expect(mobile.rows == 7)
        #expect(mobile.grid[0].count <= 26)
        #expect(!mobile.grid[0].contains { $0.text == "│" })
        // Row 1: empty shaded spacer collapses to empty (no gray blank rows).
        #expect(mobile.grid[1].isEmpty)
        // Cursor moved out of status bar (row 5) into the `❯ hello` composer (row 3, right after `hello`).
        #expect(mobile.cursorVisible)
        #expect(mobile.cursorY == 3)
        #expect(mobile.cursorX == 7)
    }

    @Test func localEchoPredictsTrimsConfirmedPrefixAndClearsAfterPostSendFrame() throws {
        let engine = try GhosttyTerminalEngine(columns: 40, rows: 6)
        let base = engine.loadSnapshot(columns: 40, rows: 6, vt: Data("\u{1b}[2J\u{1b}[H> ".utf8), fallbackText: "")
        var echo = GhosttyLocalEchoState()

        // Typing appears immediately at 0ms local latency; Backspace edits local text first.
        echo.predictInsert("你好", currentFrame: base, nowNs: 1_000)
        echo.predictInsert("世界!", currentFrame: base, nowNs: 2_000)
        echo.predictBackspace(currentFrame: base, nowNs: 3_000)
        #expect(echo.predictedText == "你好世界")
        #expect(echo.pendingBackspaces == 0)

        // Mid-burst remote frame echoing only "你好" trims confirmed prefix without duplicating text.
        let mid = engine.loadSnapshot(columns: 40, rows: 6, vt: Data("\u{1b}[2J\u{1b}[H> 你好".utf8), fallbackText: "")
        echo.reconcile(with: mid, frameChanged: true, hasPendingInput: true, fetchedAfterLastSend: false, nowNs: 4_000)
        #expect(echo.predictedText == "世界")

        // Stale pre-send frame does NOT clear remaining prediction.
        echo.markInputDispatched(nowNs: 5_000)
        echo.reconcile(with: mid, frameChanged: false, hasPendingInput: false, fetchedAfterLastSend: false, nowNs: 5_100)
        #expect(echo.predictedText == "世界")

        // Post-send authoritative frame clears local prediction cleanly.
        let final = engine.loadSnapshot(columns: 40, rows: 6, vt: Data("\u{1b}[2J\u{1b}[H> 你好世界".utf8), fallbackText: "")
        echo.reconcile(with: final, frameChanged: true, hasPendingInput: false, fetchedAfterLastSend: true, nowNs: 6_000)
        #expect(echo.isEmpty)
    }
}
