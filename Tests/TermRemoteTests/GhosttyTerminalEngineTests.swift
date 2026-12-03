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
}
