import Foundation
import Testing
@testable import TermRemoteBridge

@Suite struct LiveTerminalPreviewTests {
    @Test func antigravityRunningToolIsNotDumpedIntoLivePreviewWhileStayingActive() {
        let lines = [
            "Old committed prose that must never leak.",
            "● Ran (git status)",
            "● Running (swift test --filter BridgeReadPathTests) (ctrl+o to expand)",
            "  ⎿ Test Suite 'BridgeReadPathTests' started",
            "    Passing 9 tests...",
            "⣷  Running command...",
            "────────────────────────────────────────────────────────",
            ">",
            "────────────────────────────────────────────────────────",
            "esc to cancel                               auto · Gemini 4 Neon · high",
        ]
        #expect(AntigravityProseScreenExtractor().extract(lines: lines) == nil)
        let result = LiveTerminalPreviewExtractor().extract(lines: lines, agent: "antigravity")
        #expect(result.isActiveTurn)
        #expect(result.text == nil)
    }

    @Test func antigravityCompletedToolNeverLeaksWhenOnlyThinkingSpinnerShows() {
        let lines = [
            "Old committed prose.",
            "● Ran (git status)",
            "⣷  Thinking...",
            "────────────────────────────────────────────────────────",
            ">",
            "────────────────────────────────────────────────────────",
            "esc to cancel                               auto · Gemini 4 Neon · high",
        ]
        let result = LiveTerminalPreviewExtractor().extract(lines: lines, agent: "antigravity")
        #expect(result.isActiveTurn)
        #expect(result.text == nil)
    }

    @Test func antigravityFindsProseAboveLongQueuedPromptList() {
        var lines = [
            "● Explored 2 files",
            "Live streaming paragraph above a tall queue.",
            "⣷  Thinking...",
        ]
        for idx in 1...15 {
            lines.append("> Queued prompt \(idx)")
        }
        lines.append(contentsOf: [
            "  Press ↑ to edit queued messages",
            "────────────────────────────────────────────────────────",
            ">",
            "────────────────────────────────────────────────────────",
            "esc to cancel                               auto · Gemini 4 Neon · high",
        ])
        let result = LiveTerminalPreviewExtractor().extract(lines: lines, agent: "antigravity")
        #expect(result.isActiveTurn)
        #expect(result.text == "Live streaming paragraph above a tall queue.")
    }

    @Test func antigravityTierTwoSkipsWrappedDraftInsideComposerBox() {
        let lines = [
            "● Edited BridgeRouter.swift",
            "Streaming answer with no spinner row.",
            "────────────────────────────────────────────────────────",
            "> First line of user draft",
            "  Second line of user draft",
            "────────────────────────────────────────────────────────",
            "esc to cancel                               auto · Gemini 4 Neon · high",
        ]
        let result = LiveTerminalPreviewExtractor().extract(lines: lines, agent: "antigravity")
        #expect(result.isActiveTurn)
        #expect(result.text == "Streaming answer with no spinner row.")
    }

    @Test func antigravityIdleScreenReturnsInactiveNil() {
        let lines = [
            "● Running (stale scrollback line)",
            "Final committed answer.",
            "────────────────────────────────────────────────────────",
            ">",
            "────────────────────────────────────────────────────────",
            "? for shortcuts                             auto · Gemini 4 Neon · high",
        ]
        let result = LiveTerminalPreviewExtractor().extract(lines: lines, agent: "antigravity")
        #expect(!result.isActiveTurn)
        #expect(result.text == nil)
    }

    @Test func claudeRawBashCommandsAndShellScriptsNeverLeakIntoLivePreview() {
        // Case 1: Multi-line `⏺ Bash(...)` before `⎿` appears.
        let multiLineBeforeResult = [
            "⏺ Bash(set -euo pipefail",
            "  for f in Sources/TermRemoteBridge/*.swift; do",
            "    echo \"checking $f\"",
            "  done)",
            "✻ Running… (3s · ↓ 18 tokens)",
        ]
        let before = LiveTerminalPreviewExtractor().extract(lines: multiLineBeforeResult, agent: "claude")
        #expect(before.isActiveTurn)
        #expect(before.text == nil)

        // Case 2: `● Bash(...)` with `⎿` output and `(ctrl+b to run in background)` hint.
        let withOutput = [
            "● Bash(cd ~/projects/trenta/trenta-models; sed -i '' 's/29/30/g' report.md)",
            "  ⎿  1",
            "     git log --oneline -1 (3s)",
            "     (ctrl+b to run in background)",
            "✻ Running… (3s · ↓ 24 tokens)",
            "────────────────────────────────────────────────────────",
            "❯\u{00a0}",
            "────────────────────────────────────────────────────────",
            "  ⏵⏵ bypass permissions on (shift+tab to cycle) · esc to interrupt",
        ]
        let result = LiveTerminalPreviewExtractor().extract(lines: withOutput, agent: "claude")
        #expect(result.isActiveTurn)
        #expect(result.text == nil)
    }

    @Test func claudeBackgroundAgentRosterNeverLeaksIntoLivePreview() {
        let lines = [
            "  各路完成后我会逐个汇报结果。",
            "",
            "✻ Waiting for 12 background agents to finish",
            "",
            "──────────────────────────────────────────────────────────────────",
            "❯ 第一行草稿",
            "  第二行草稿",
            "──────────────────────────────────────────────────────────────────",
            "  13 background tasks · ↓ to manage",
            "",
            "  ⏺ main",
            "  ◯ general-purpose       正在编写 br… 25m 53s · ↓ 356.4k tokens",
        ]
        let result = LiveTerminalPreviewExtractor().extract(lines: lines, agent: "claude")
        #expect(result.text == nil)
    }

    @Test func claudeStreamingProseRemainsIntactAndStripsTerminalHints() {
        let lines = [
            "● Bash(git status)",
            "  ⎿  clean",
            "⏺ All checks passed and the cache is warm.",
            "(ctrl+b to run in background)",
            "✻ Finishing… (4s · ↓ 55 tokens)",
        ]
        let result = LiveTerminalPreviewExtractor().extract(lines: lines, agent: "claude")
        #expect(result.isActiveTurn)
        #expect(result.text == "All checks passed and the cache is warm.")
    }

    @Test func claudeAdvisingStaysStableAcrossBlinkingBulletAndDotSpinnerFrames() {
        let bulletOn = [
            "⏺ Advising using Fable 5.2",
            "  ⎿  Advisor unavailable (execution_time_exceeded)",
            "",
            "⏺ Advising using Fable 5.2",
            "",
            "✻ Razzmatazzing… (8m 31s · ↓ 443 tokens)",
            "────────────────────────────────────────────────────────",
            "❯\u{00a0}",
            "────────────────────────────────────────────────────────",
            "  ⏵⏵ bypass permissions on (shift+tab to cycle) · esc to interrupt",
        ]
        let bulletOff = [
            "⏺ Advising using Fable 5.2",
            "  ⎿  Advisor unavailable (execution_time_exceeded)",
            "",
            "  Advising using Fable 5.2",
            "",
            "✻ Razzmatazzing… (8m 31s · ↓ 443 tokens)",
            "────────────────────────────────────────────────────────",
            "❯\u{00a0}",
            "────────────────────────────────────────────────────────",
            "  ⏵⏵ bypass permissions on (shift+tab to cycle) · esc to interrupt",
        ]
        let dotSpinnerFrame = [
            "❯ 你问 advisor 让他定吧",
            "",
            "  Advising using Fable 5.2",
            "",
            "· Razzmatazzing…",
            "────────────────────────────────────────────────────────",
            "❯\u{00a0}",
            "────────────────────────────────────────────────────────",
            "  ⏵⏵ bypass permissions on (shift+tab to cycle) · esc to interrupt",
        ]

        let onResult = LiveTerminalPreviewExtractor().extract(lines: bulletOn, agent: "claude")
        let offResult = LiveTerminalPreviewExtractor().extract(lines: bulletOff, agent: "claude")
        let dotResult = LiveTerminalPreviewExtractor().extract(lines: dotSpinnerFrame, agent: "claude")

        #expect(onResult == LiveTerminalPreviewExtractor.Result(text: "Advising using Fable 5.2", isActiveTurn: true))
        #expect(offResult == LiveTerminalPreviewExtractor.Result(text: "Advising using Fable 5.2", isActiveTurn: true))
        #expect(dotResult == LiveTerminalPreviewExtractor.Result(text: "Advising using Fable 5.2", isActiveTurn: true))
    }

    @Test func claudeCollapsedRunningSummaryStaysStableAcrossBlinkFramesWithoutMergingEarlierProse() {
        let bulletOn = [
            "⏺ 我接下来修 orm_pack：无金属粗糙度贴图时写 255。 · summary",
            "",
            "⏺ Running 1 shell command…",
            "",
            "✢ Julienning… (56m 46s · ↓ 26.3k tokens)",
            "────────────────────────────────────────────────────────",
            "❯\u{00a0}",
            "────────────────────────────────────────────────────────",
            "  ⏵⏵ bypass permissions on (shift+tab to cycle) · esc to interrupt",
        ]
        let bulletOff = [
            "⏺ 我接下来修 orm_pack：无金属粗糙度贴图时写 255。 · summary",
            "",
            "  Running 1 shell command…",
            "",
            "✢ Julienning… (56m 46s · ↓ 26.3k tokens)",
            "────────────────────────────────────────────────────────",
            "❯\u{00a0}",
            "────────────────────────────────────────────────────────",
            "  ⏵⏵ bypass permissions on (shift+tab to cycle) · esc to interrupt",
        ]
        let onResult = LiveTerminalPreviewExtractor().extract(lines: bulletOn, agent: "claude")
        let offResult = LiveTerminalPreviewExtractor().extract(lines: bulletOff, agent: "claude")
        #expect(onResult == LiveTerminalPreviewExtractor.Result(text: "Running 1 shell command…", isActiveTurn: true))
        #expect(offResult == LiveTerminalPreviewExtractor.Result(text: "Running 1 shell command…", isActiveTurn: true))
    }

    @Test func claudeWrappedProseEndingInGerundEllipsisIsNotMistakenForBlinkOffStatus() {
        let lines = [
            "⏺ Here is the plan for the rollout:",
            "  Running tests after each step…",
            "✻ Writing… (4s · ↓ 30 tokens)",
        ]
        let result = LiveTerminalPreviewExtractor().extract(lines: lines, agent: "claude")
        #expect(result == LiveTerminalPreviewExtractor.Result(
            text: "Here is the plan for the rollout:\nRunning tests after each step…",
            isActiveTurn: true
        ))
    }
}
