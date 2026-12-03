import Foundation
import Testing
@testable import TermRemoteBridge

/// Claude shows a suggested next prompt as faint text in its empty input box. Only a styled
/// screen tells it apart from a draft the person typed and has not sent.
@Suite struct StyledPromptSafetyTests {
    private func state(_ screen: String) throws -> TuiTerminalState {
        try TuiTerminalState(columns: 40, rows: 6, vt: Data(screen.utf8))
    }
    private let rule = "\u{1b}[38;2;136;136;136m────────────────────\u{1b}[0m\r\n"

    @Test func aFaintSuggestionIsAnEmptyPrompt() throws {
        let screen = rule + "\u{1b}[38;2;153;153;153m❯\u{a0}\u{1b}[0m\u{1b}[2m拉个 ubuntu 镜像试试\u{1b}[0m\r\n" + rule
        #expect(TuiPromptSafety().isEmpty(try state(screen), provider: "claude"))
        // The same row as plain text reads as a draft, which is the failure this replaces.
        let plain = try state(screen).rows.joined(separator: "\n")
        #expect(!TuiPromptSafety().isEmpty(plain, provider: "claude"))
    }

    @Test func typedTextIsStillADraft() throws {
        let screen = rule + "❯\u{a0}half a sentence\r\n" + rule
        #expect(!TuiPromptSafety().isEmpty(try state(screen), provider: "claude"))
    }

    @Test func typedTextAfterAFaintSuggestionIsStillADraft() throws {
        let screen = rule + "❯\u{a0}draft \u{1b}[2msuggested rest\u{1b}[0m\r\n" + rule
        #expect(!TuiPromptSafety().isEmpty(try state(screen), provider: "claude"))
    }

    @Test func anOpenQuestionStillBlocksTyping() throws {
        let screen = "❯\u{a0}\u{1b}[2mnext step\u{1b}[0m\r\n" + rule + "Enter to confirm · Esc to cancel\r\n"
        #expect(!TuiPromptSafety().isEmpty(try state(screen), provider: "claude"))
    }

    @Test func scrollbackAboveTheScreenIsDropped() throws {
        // Rex's vt format writes scrollback first; only the final screen decides.
        let history = (0..<20).map { "❯\u{a0}old typed line \($0)\r\n" }.joined()
        let screen = history + rule + "❯\u{a0}\u{1b}[2mnext\u{1b}[0m\r\n" + rule
        #expect(TuiPromptSafety().isEmpty(try state(screen), provider: "claude"))
    }

    @Test func antigravityMutedGrayModePlaceholderIsAnEmptyPrompt() throws {
        let agyRule = "\u{1b}[38;2;60;64;67m────────────────────────────────────────────────────────────────────────\u{1b}[0m\r\n"
        let screen = agyRule
            + "\u{1b}[38;2;138;180;248m>\u{1b}[0m \u{1b}[38;2;154;160;166mAuto mode: edits & safe commands auto-approved (shift+tab to cycle)\u{1b}[0m\r\n"
            + agyRule
            + "\u{1b}[38;2;154;160;166m? for shortcuts\u{1b}[0m          \u{1b}[38;2;249;171;0mauto\u{1b}[38;2;154;160;166m · Gemini 4 Neon · high\u{1b}[0m"
        let decoded = try TuiTerminalState(columns: 80, rows: 6, vt: Data(screen.utf8), pasteEnabledOverride: true)
        #expect(decoded.pasteEnabled)
        #expect(TuiPromptSafety().isEmpty(decoded, provider: "antigravity"))
        #expect(TuiPromptSafety().typedText(decoded, provider: "antigravity") == "")
        // Plain text cannot distinguish muted placeholder from a draft and stays conservative.
        #expect(!TuiPromptSafety().isEmpty(decoded.rows.joined(separator: "\n"), provider: "antigravity"))
    }

    @Test func antigravityWrappedMutedPlaceholderAndTypedDrafts() throws {
        let agyRule = "\u{1b}[38;2;60;64;67m────────────────────────────────────────\u{1b}[0m\r\n"
        // Narrow terminal wraps the muted placeholder onto a second row inside the composer.
        let wrappedPlaceholder = agyRule
            + "\u{1b}[38;2;138;180;248m>\u{1b}[0m \u{1b}[38;2;154;160;166mAuto mode: edits & safe commands auto-approved (shift+tab to cycle)\u{1b}[0m\r\n"
            + agyRule
        #expect(TuiPromptSafety().isEmpty(try state(wrappedPlaceholder), provider: "antigravity"))

        // Real user input (default foreground) blocks typing even alongside a muted completion.
        let draftWithHint = agyRule
            + "\u{1b}[38;2;138;180;248m>\u{1b}[0m hello \u{1b}[38;2;154;160;166mworld\u{1b}[0m\r\n"
            + agyRule
        let draftState = try state(draftWithHint)
        #expect(!TuiPromptSafety().isEmpty(draftState, provider: "antigravity"))
        #expect(TuiPromptSafety().typedText(draftState, provider: "antigravity") == "hello")

        // A dimmed (disabled) composer behind a modal still blocks typing.
        let dimmedComposer = agyRule + "\u{1b}[2m>\u{1b}[0m\r\n" + agyRule
        #expect(!TuiPromptSafety().isEmpty(try state(dimmedComposer), provider: "antigravity"))

        // Even if a theme colors `>` in muted gray, a real typed `>` after it is still caught as a draft.
        let grayPromptWithTypedCaret = agyRule + "\u{1b}[38;2;154;160;166m>\u{1b}[0m >\r\n" + agyRule
        #expect(!TuiPromptSafety().isEmpty(try state(grayPromptWithTypedCaret), provider: "antigravity"))
    }
}
