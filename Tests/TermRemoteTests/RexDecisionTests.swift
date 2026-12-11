import Foundation
import Testing
import TermRemoteCore
@testable import TermRemoteBridge

@Suite struct RexDecisionTests {
    @Test func detectsClaudeAskUserQuestionOnRexScreenAndMatchesConversationQuestions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let transcript = dir.appendingPathComponent("session.jsonl")

        let prompt = "线上验证用的测试租户（usr_uwbv…）余额已用完：已充 $10，已花 $11.20，新任务被拒。怎么处理？"
        let toolUse: [String: Any] = [
            "type": "assistant",
            "uuid": "msg-ask",
            "message": [
                "role": "assistant",
                "content": [[
                    "type": "tool_use",
                    "id": "toolu_01KQLFACdRC88k1q8duVmq58",
                    "name": "AskUserQuestion",
                    "input": [
                        "questions": [[
                            "question": prompt,
                            "header": "测试额度",
                            "multiSelect": false,
                            "options": [
                                ["label": "给测试租户充 $30（推荐）", "description": "加 $30 内部额度"],
                                ["label": "充 $15，省着用", "description": "只加 $15"],
                                ["label": "先别充，我来处理", "description": "先停在这里"],
                            ],
                        ]],
                    ],
                ]],
            ],
        ]
        try (try JSONSerialization.data(withJSONObject: toolUse) + Data([10])).write(to: transcript)

        let descriptor = SessionDescriptor(
            id: "0f703806-7326-447f-8bd1-e90fe0313a2d",
            agent: "claude",
            title: "Trenta Models Recipes",
            cwd: dir.path,
            workspaceID: "11111111-1111-4111-8111-111111111111",
            surfaceID: "22222222-2222-4222-8222-222222222222",
            state: "working",
            kind: "agent",
            source: "rex"
        )
        let entry = RexConversationSource.Entry(descriptor: descriptor, transcript: transcript.path)
        let screen = """
        ⏺ Control plane at 27 recipes.
        ──────────────────────────────────────────────────────────
          Ask · 测试额度

          │ 线上验证用的测试租户（usr_uwbv…）余额已用完：已充 $10，已花 $11.20，新任务被拒。
          │ 怎么处理？
          ❯ 1. 给测试租户充 $30（推荐）
               加 $30 内部额度
            2. 充 $15，省着用
               只加 $15
            3. 先别充，我来处理
               先停在这里
            4. Type something else

          ↑/↓ to navigate · Enter to select · Esc to cancel
        """

        let decision = try #require(RexPendingDecision.detect(entry: entry, screenText: screen))
        #expect(decision.id.hasPrefix("rex-decision:"))
        #expect(decision.kind == .question)
        #expect(decision.ask?.keys(for: ["充 $15，省着用"]) == ["2"])

        // Deterministic ID across identical polls so Feed subscription digests stay stable.
        let second = try #require(RexPendingDecision.detect(entry: entry, screenText: screen))
        #expect(second.id == decision.id)

        // Payload binds cleanly via FeedWorkspaceBinding and ConversationQuestions.
        let payload = decision.payload
        #expect(FeedWorkspaceBinding().workspace(for: payload, sessions: [descriptor]) == descriptor.workspaceID?.lowercased())
        let matched = ConversationQuestions().pending([payload], agent: "claude", sessionID: descriptor.id)
        let cardMatch = try #require(matched[prompt])
        #expect(cardMatch.requestID == decision.id)
        #expect(cardMatch.isFirst)

        // Moving the cursor off option 1 on desktop disables detection so stale keys are never typed.
        let movedScreen = screen.replacingOccurrences(of: "❯ 1. 给测试租户充 $30（推荐）", with: "  1. 给测试租户充 $30（推荐）")
            .replacingOccurrences(of: "  2. 充 $15，省着用", with: "❯ 2. 充 $15，省着用")
        #expect(RexPendingDecision.detect(entry: entry, screenText: movedScreen) == nil)

        // Recording a tool_result clears the pending AskUserQuestion immediately.
        let resultRow: [String: Any] = [
            "type": "user",
            "uuid": "msg-ans",
            "message": [
                "role": "user",
                "content": [["type": "tool_result", "tool_use_id": "toolu_01KQLFACdRC88k1q8duVmq58", "content": "充 $15，省着用"]],
            ],
        ]
        let handle = try FileHandle(forWritingTo: transcript)
        try handle.seekToEnd()
        try handle.write(contentsOf: try JSONSerialization.data(withJSONObject: resultRow) + Data([10]))
        try handle.close()
        #expect(RexPendingDecision.detect(entry: entry, screenText: screen) == nil)
    }

    @Test func detectsClaudePermissionDialogAndMapsOnlyFixedTerminalKeys() throws {
        let descriptor = SessionDescriptor(
            id: "sess-perm",
            agent: "claude",
            title: "Build",
            cwd: nil,
            workspaceID: "11111111-1111-4111-8111-111111111111",
            surfaceID: "22222222-2222-4222-8222-222222222222",
            state: "working",
            kind: "agent",
            source: "rex"
        )
        let entry = RexConversationSource.Entry(descriptor: descriptor, transcript: "")
        let screen = """
        Bash command
          rm -rf /tmp/build
        Do you want to proceed?
        ❯ 1. Yes
          2. Yes, and don't ask again
          3. No, and tell Claude what to do differently
        Esc to cancel
        """
        let decision = try #require(RexPendingDecision.detect(entry: entry, screenText: screen))
        #expect(decision.kind == .permissionRequest)
        #expect(decision.allowKeys == ["enter"])
        #expect(RexPendingDecision.terminalBytes(for: "enter") == "\r")
        #expect(RexPendingDecision.terminalBytes(for: "escape") == "\u{1b}")
        #expect(RexPendingDecision.terminalBytes(for: "right") == "\u{1b}[C")
        #expect(RexPendingDecision.terminalBytes(for: "3") == "3")
        #expect(RexPendingDecision.terminalBytes(for: "rm -rf /") == nil)
    }
}
