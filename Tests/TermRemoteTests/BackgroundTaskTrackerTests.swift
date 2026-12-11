import Foundation
import Testing
import TermRemoteCore
@testable import TermRemoteBridge

/// A background launch returns a task id at once; completion arrives later as a `<task-notification>`
/// that names the originating tool call. Pairing them is what makes "still running" knowable.
@Suite struct BackgroundTaskTrackerTests {
    private func launch(id: String, tool: String = "Bash", description: String? = nil, command: String? = nil) -> String {
        var input: [String: Any] = ["run_in_background": true]
        if let description { input["description"] = description }
        if let command { input["command"] = command }
        let row: [String: Any] = ["type": "assistant", "message": ["content": [["type": "tool_use", "id": id, "name": tool, "input": input]]]]
        return String(decoding: try! JSONSerialization.data(withJSONObject: row), as: UTF8.self)
    }
    private func completion(toolUseID: String, status: String = "completed") -> String {
        let block = "<task-notification>\n<task-id>t1</task-id>\n<tool-use-id>\(toolUseID)</tool-use-id>\n<status>\(status)</status>\n<summary>done</summary>\n</task-notification>"
        let row: [String: Any] = ["type": "queue-operation", "content": block]
        return String(decoding: try! JSONSerialization.data(withJSONObject: row), as: UTF8.self)
    }
    @Test func aLaunchWithNoCompletionIsRunning() {
        let tasks = BackgroundTaskTracker().running(in: [launch(id: "toolu_a", description: "Wait for the build")], at: Date())
        #expect(tasks.count == 1)
        #expect(tasks.first?.id == "toolu_a")
        #expect(tasks.first?.tool == "Bash")
        #expect(tasks.first?.summary == "Wait for the build")
    }
    @Test func aCompletedTaskIsNoLongerRunning() {
        let rows = [launch(id: "toolu_a", description: "Wait for the build"), completion(toolUseID: "toolu_a")]
        #expect(BackgroundTaskTracker().running(in: rows, at: Date()).isEmpty)
    }
    @Test func onlyTheCompletedTaskLeaves() {
        let rows = [launch(id: "toolu_a", description: "First"), launch(id: "toolu_b", description: "Second"), completion(toolUseID: "toolu_a")]
        let tasks = BackgroundTaskTracker().running(in: rows, at: Date())
        #expect(tasks.map(\.id) == ["toolu_b"])
    }
    @Test func everyDetachingToolIsTracked() {
        let rows = [launch(id: "1", tool: "Bash", description: "b"), launch(id: "2", tool: "Monitor", description: "m"),
                    launch(id: "3", tool: "Agent", description: "a"), launch(id: "4", tool: "Workflow", description: "w")]
        #expect(BackgroundTaskTracker().running(in: rows, at: Date()).map(\.tool) == ["Bash", "Monitor", "Agent", "Workflow"])
    }
    /// Claude Code starts every subagent asynchronously and its input carries no flag; only the launch
    /// result says so. A subagent that ran inline returns its answer instead and is never listed.
    @Test func anAsyncSubagentIsTrackedFromItsLaunchResult() {
        func agentCall(_ id: String) -> String {
            let row: [String: Any] = ["type": "assistant", "message": ["content": [["type": "tool_use", "id": id, "name": "Agent",
                "input": ["description": "Add a log page", "prompt": "…", "subagent_type": "general-purpose"]]]]]
            return String(decoding: try! JSONSerialization.data(withJSONObject: row), as: UTF8.self)
        }
        func result(_ id: String, _ text: String) -> String {
            let row: [String: Any] = ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": id, "content": [["type": "text", "text": text]]]]]]
            return String(decoding: try! JSONSerialization.data(withJSONObject: row), as: UTF8.self)
        }
        let rows = [agentCall("toolu_async"), result("toolu_async", "Async agent launched successfully. agentId: a2868 (internal ID)"),
                    agentCall("toolu_inline"), result("toolu_inline", "The answer is 42.")]
        let tasks = BackgroundTaskTracker().running(in: rows, at: Date())
        #expect(tasks.map(\.id) == ["toolu_async"])
        #expect(tasks.first?.summary == "Add a log page")
        // Its completion notice names the call, as for any other background task.
        #expect(BackgroundTaskTracker().running(in: rows + [completion(toolUseID: "toolu_async")], at: Date()).isEmpty)
    }

    /// A request payload copy replays rows already folded in; re-reading a launch whose completion came later
    /// would revive a finished task, which is what kept a finished command on the phone.
    @Test func aReplayedRequestBlobDoesNotReviveAFinishedTask() {
        let rows = [launch(id: "toolu_b"), completion(toolUseID: "toolu_b")]
        #expect(BackgroundTaskTracker().running(in: rows, at: Date()).isEmpty)
        let replay = try! String(decoding: JSONSerialization.data(withJSONObject: ["type": "api-request-blob", "message": ["content": [["type": "tool_use", "id": "toolu_b", "name": "Bash", "input": ["run_in_background": true]]]]]), as: UTF8.self)
        #expect(BackgroundTaskTracker().running(in: rows + [replay], at: Date()).isEmpty)
    }

    /// `Monitor` and `Workflow` always detach: their input carries no `run_in_background`, so waiting
    /// for that flag would miss every one of them. Read from a real session's own Monitor calls.
    @Test func aMonitorCallIsDetachedWithoutAnyFlag() {
        let row: [String: Any] = ["type": "assistant", "message": ["content": [["type": "tool_use", "id": "toolu_m", "name": "Monitor",
            "input": ["command": "until grep -q ready build.log; do sleep 2; done", "description": "wait for the build", "timeout_ms": 1_800_000]]]]]
        let line = String(decoding: try! JSONSerialization.data(withJSONObject: row), as: UTF8.self)
        let tasks = BackgroundTaskTracker().running(in: [line], at: Date())
        #expect(tasks.count == 1)
        #expect(tasks.first?.tool == "Monitor")
        #expect(tasks.first?.summary == "wait for the build")
    }
    @Test func aWorkflowCallIsDetachedWithoutAnyFlag() {
        let row: [String: Any] = ["type": "assistant", "message": ["content": [["type": "tool_use", "id": "toolu_w", "name": "Workflow",
            "input": ["name": "review-changes", "description": "Review the diff"]]]]]
        let line = String(decoding: try! JSONSerialization.data(withJSONObject: row), as: UTF8.self)
        #expect(BackgroundTaskTracker().running(in: [line], at: Date()).map(\.tool) == ["Workflow"])
    }
    /// A foreground call of the same tool ends with its own turn, so it is not a detached task.
    @Test func aForegroundCallIsNotTracked() {
        let row: [String: Any] = ["type": "assistant", "message": ["content": [["type": "tool_use", "id": "toolu_f", "name": "Bash", "input": ["command": "ls"]]]]]
        let line = String(decoding: try! JSONSerialization.data(withJSONObject: row), as: UTF8.self)
        #expect(BackgroundTaskTracker().running(in: [line], at: Date()).isEmpty)
    }
    /// A command with no description names the task by its first line, bounded.
    @Test func aLongCommandBecomesABoundedFirstLine() {
        let long = String(repeating: "x", count: 400) + "\nsecond line"
        let tasks = BackgroundTaskTracker().running(in: [launch(id: "toolu_c", command: long)], at: Date())
        #expect(tasks.first?.summary.count == 118)
        #expect(tasks.first?.summary.hasSuffix("…") == true)
    }
    /// A completion notice reaches the record in more than one shape; every one must pair.
    @Test func everyNoticeShapeCompletesTheTask() {
        let attachment: [String: Any] = ["type": "attachment", "attachment": ["type": "queued_command", "prompt": "<task-notification><tool-use-id>toolu_a</tool-use-id><status>completed</status></task-notification>"]]
        let attachmentLine = String(decoding: try! JSONSerialization.data(withJSONObject: attachment), as: UTF8.self)
        #expect(BackgroundTaskTracker().running(in: [launch(id: "toolu_a", description: "Task"), attachmentLine], at: Date()).isEmpty)
        let result: [String: Any] = ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "toolu_x", "content": "<task-notification><tool-use-id>toolu_b</tool-use-id><status>completed</status></task-notification>"]]]]
        let resultLine = String(decoding: try! JSONSerialization.data(withJSONObject: result), as: UTF8.self)
        #expect(BackgroundTaskTracker().running(in: [launch(id: "toolu_b", description: "Task"), resultLine], at: Date()).isEmpty)
    }
    /// `TaskStop` ends a task; it never starts one.
    @Test func taskStopIsNotALaunch() {
        let row: [String: Any] = ["type": "assistant", "message": ["content": [["type": "tool_use", "id": "toolu_s", "name": "TaskStop", "input": ["task_id": "x", "run_in_background": true]]]]]
        let line = String(decoding: try! JSONSerialization.data(withJSONObject: row), as: UTF8.self)
        #expect(BackgroundTaskTracker().running(in: [line], at: Date()).isEmpty)
    }
    @Test func malformedAndUnrelatedRowsAreIgnored() {
        #expect(BackgroundTaskTracker().running(in: ["not json", "{\"type\":\"user\"}", ""], at: Date()).isEmpty)
    }

    @Test func claudeGoalAttachmentTracksActiveGoalAndClearsWhenMetOrCleared() throws {
        let goalStatus: [String: Any] = [
            "type": "attachment",
            "uuid": "goal-1",
            "timestamp": "2026-12-09T23:26:30.677Z",
            "attachment": [
                "type": "goal_status",
                "met": false,
                "sentinel": true,
                "condition": "把三层 recipe 全部推上线测试直到全部可用为止",
            ],
        ]
        let goalMet: [String: Any] = [
            "type": "attachment",
            "uuid": "goal-2",
            "timestamp": "2026-12-09T23:45:00.000Z",
            "attachment": [
                "type": "goal_status",
                "met": true,
                "sentinel": true,
                "condition": "把三层 recipe 全部推上线测试直到全部可用为止",
            ],
        ]
        let goalCleared: [String: Any] = [
            "type": "attachment",
            "uuid": "goal-3",
            "timestamp": "2026-12-09T23:46:00.000Z",
            "attachment": [
                "type": "queued_command",
                "prompt": "Goal cleared",
                "origin": ["kind": "auto-continuation"],
            ],
        ]
        let setLine = String(decoding: try JSONSerialization.data(withJSONObject: goalStatus), as: UTF8.self)
        let metLine = String(decoding: try JSONSerialization.data(withJSONObject: goalMet), as: UTF8.self)
        let clearedLine = String(decoding: try JSONSerialization.data(withJSONObject: goalCleared), as: UTF8.self)

        let running = BackgroundTaskTracker().running(in: [setLine], at: Date())
        #expect(running.count == 1)
        #expect(running.first?.id == BackgroundTaskTracker.claudeGoalTaskID)
        #expect(running.first?.tool == "Goal")
        #expect(running.first?.summary == "把三层 recipe 全部推上线测试直到全部可用为止")

        #expect(BackgroundTaskTracker().running(in: [setLine, metLine], at: Date()).isEmpty)
        #expect(BackgroundTaskTracker().running(in: [setLine, clearedLine], at: Date()).isEmpty)
    }

    @Test func claudeMidTurnGoalQueuedCommandNormalizesToChronologicalUserPrompt() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("claude-goal.jsonl")

        let goalSet = #"{"type":"attachment","uuid":"u-goal-status","timestamp":"2026-12-09T23:26:30.677Z","attachment":{"type":"goal_status","met":false,"sentinel":true,"condition":"把三层 recipe 推上线测试"}}"#
        let goalPrompt = #"{"type":"attachment","uuid":"u-goal-prompt","timestamp":"2026-12-09T23:26:30.677Z","attachment":{"type":"queued_command","prompt":"Goal set: 把三层 recipe 推上线测试","origin":{"kind":"auto-continuation"}}}"#
        let replyAfter = #"{"type":"assistant","uuid":"a-after","timestamp":"2026-12-09T23:27:00.000Z","message":{"role":"assistant","content":[{"type":"text","text":"正在推进三层 recipe 上线。"}]}}"#
        try Data(([goalSet, goalPrompt, replyAfter].joined(separator: "\n") + "\n").utf8).write(to: file)

        let reader = TranscriptReader()
        let page = try await reader.archive(path: file.path, agent: "claude", tail: 20, cursor: nil, limit: 20, reportsBackgroundTasks: true)

        // The `/goal ...` user message appears chronologically BEFORE the assistant's subsequent reply.
        let userIdx = try #require(page.snapshot.messages.firstIndex(where: { $0.role == .user }))
        let assistantIdx = try #require(page.snapshot.messages.firstIndex(where: { $0.role == .agent }))
        #expect(userIdx < assistantIdx)
        if case .prose(let prose) = page.snapshot.messages[userIdx].kind {
            #expect(prose.text == "/goal 把三层 recipe 推上线测试")
        } else {
            Issue.record("Expected normalized /goal user prose message")
        }

        // OutgoingPromptMatcher drops the phone's `/goal ...` prompt immediately once normalized.
        let outgoing = [OutgoingPrompt(request: SendRequest(text: "/goal 把三层 recipe 推上线测试"), after: [], generation: page.snapshot.generation)]
        #expect(OutgoingPromptMatcher().pending(outgoing, messages: page.snapshot.messages, generation: page.snapshot.generation).isEmpty)

        // Active goal surfaces in backgroundTasks and is readable by latestClaudeGoalText.
        #expect(page.snapshot.backgroundTasks?.contains(where: { $0.id == BackgroundTaskTracker.claudeGoalTaskID && $0.tool == "Goal" }) == true)
        let detail = try #require(BackgroundTaskTracker.latestClaudeGoalText(inTranscript: file.path))
        #expect(detail.active)
        #expect(detail.condition == "把三层 recipe 推上线测试")
    }
}
