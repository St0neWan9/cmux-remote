import Foundation
import SQLite3
import Testing
import TermRemoteCore
@testable import TermRemoteBridge
import CmuxAgentChat

@Suite struct AntigravityTests {
    private func temporary() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("antigravity-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test func parsesUserInputThinkingProseToolsAndIncrementalResults() async throws {
        let directory = try temporary(); defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("transcript_full.jsonl")
        let chunk1 = [
            #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-11-20T18:41:37Z","content":"<USER_REQUEST>\nAdd Antigravity support\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe current local time is: 2026-11-21T01:41:37+07:00.\n</ADDITIONAL_METADATA>"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-20T18:41:40Z","model":"gemini-4-neon-high","thinking":"Inspecting the repository layout.","tool_calls":[{"name":"run_command","args":{"CommandLine":"git status -s","toolSummary":"Check git status"}},{"name":"read_file","args":{"Path":"/tmp/project/README.md"}},{"name":"edit_file","args":{"Path":"/tmp/project/File.swift","Target":"let a = 1","Replacement":"let a = 2"}},{"name":"write_file","args":{"Path":"/tmp/project/New.swift","Content":"struct New {}"}}]}"#,
            #"{"step_index":2,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-11-20T18:41:41Z","content":"Created At: 2026-11-21T01:41:40+07:00\nCompleted At: 2026-11-21T01:41:41+07:00\nCommand exited with code 0.\n\nCommand output:\n M Sources/File.swift"}"#
        ].joined(separator: "\n") + "\n"
        try Data(chunk1.utf8).write(to: file)

        let reader = TranscriptReader()
        let first = try await reader.history(path: file.path, agent: "antigravity", beforeSeq: nil, limit: 100)
        #expect(first.agentModel?.model == "gemini-4-neon-high")

        // User prompt has <USER_REQUEST> wrapper and metadata stripped cleanly.
        let userMessage = try #require(first.messages.first { $0.role == .user })
        if case .prose(let prose) = userMessage.kind {
            #expect(prose.text == "Add Antigravity support")
        } else {
            Issue.record("Expected user prose message")
        }

        // First tool (run_command) already paired with step_index 2.
        let commandMessage = try #require(first.messages.first {
            if case .terminal = $0.kind { return true } else { return false }
        })
        if case .terminal(let terminal) = commandMessage.kind {
            #expect(terminal.command == "git status -s")
            #expect(terminal.summary == "Check git status")
            #expect(terminal.exitCode == 0)
            #expect(terminal.output == " M Sources/File.swift")
            #expect(!terminal.isRunning)
        }

        // Second tool (read_file) is still running until its GENERIC result arrives in chunk 2.
        let pendingRead = try #require(first.messages.first {
            if case .toolUse(let tool) = $0.kind { return tool.toolName == "Read" } else { return false }
        })
        if case .toolUse(let tool) = pendingRead.kind {
            #expect(tool.status == .running)
            #expect(tool.referencedPaths == ["/tmp/project/README.md"])
        }

        // Append step 3 (read_file result), step 6 (internal SYSTEM_MESSAGE skipped), and step 7 (final prose).
        let chunk2 = [
            #"{"step_index":3,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-11-20T18:41:42Z","content":"Created At: 2026-11-21T01:41:41+07:00\nCompleted At: 2026-11-21T01:41:42+07:00\n# Project"}"#,
            #"{"step_index":6,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","created_at":"2026-11-20T18:41:43Z","content":"The following is a <SYSTEM_MESSAGE> not actually sent by the user."}"#,
            #"{"step_index":7,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-20T18:41:45Z","model":"gemini-4-neon-high","thinking":"Internal summary that must not leak after or beside a final reply.","content":"All done."}"#
        ].joined(separator: "\n") + "\n"
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(chunk2.utf8))
        try handle.close()

        let second = try await reader.history(path: file.path, agent: "antigravity", beforeSeq: nil, limit: 100)
        #expect(second.generation == first.generation)
        #expect(second.currentTurnCompleted == true)

        // Incremental append paired step 3 back onto the original Read message by ID.
        let completedRead = try #require(second.messages.first { $0.id == pendingRead.id })
        if case .toolUse(let tool) = completedRead.kind {
            #expect(tool.status == .succeeded)
            #expect(tool.output == "# Project")
        } else {
            Issue.record("Expected completed Read toolUse")
        }

        // SYSTEM_MESSAGE and final-reply thinking summaries were not emitted; tool-step thinking and final prose were.
        #expect(!second.messages.contains {
            if case .prose(let prose) = $0.kind { return prose.text.contains("<SYSTEM_MESSAGE>") } else { return false }
        })
        #expect(!second.messages.contains {
            if case .thought(let thought) = $0.kind { return thought.text.contains("Internal summary") } else { return false }
        })
        #expect(second.messages.contains {
            if case .thought(let thought) = $0.kind { return thought.text == "Inspecting the repository layout." } else { return false }
        })
        let finalProse = try #require(second.messages.last)
        if case .prose(let prose) = finalProse.kind {
            #expect(prose.text == "All done.")
        } else {
            Issue.record("Expected final agent prose")
        }

        // Tool detail pagination works on Antigravity tool records.
        let detail = try await reader.toolText(path: file.path, agent: "antigravity", messageID: completedRead.id,
                                               generation: second.generation, field: "output", offset: 0, contentID: nil, limit: 100)
        #expect(detail.text == "# Project")
    }

    @Test func partialLineAndTruncationReanchorForAntigravity() async throws {
        let directory = try temporary(); defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("transcript_full.jsonl")
        let line1 = #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-11-20T18:41:37Z","content":"<USER_REQUEST>\nFirst\n</USER_REQUEST>"}"#
        let partial = #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","content":"Second"}"#
        try Data((line1 + "\n" + partial).utf8).write(to: file)

        let reader = TranscriptReader()
        let before = try await reader.history(path: file.path, agent: "antigravity", beforeSeq: nil, limit: 100)
        #expect(before.messages.count == 1)

        // Replace with shorter file -> generation must change.
        let replacement = #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","content":"New"}"# + "\n"
        try Data(replacement.utf8).write(to: file)
        let after = try await reader.history(path: file.path, agent: "antigravity", beforeSeq: nil, limit: 100)
        #expect(after.generation != before.generation)
        #expect(after.messages.count == 1)
    }

    @Test func proseScreenExtractorReadsStreamingAnswerAboveBrailleSpinner() {
        let lines = [
            "● Explored 2 files (README.md, Package.swift)",
            "Streaming answer line one.",
            "Streaming answer line two.",
            "⣷  Thinking...",
            "└ Tip: In /diff, press c to add inline comments.",
            "────────────────────────────────────────────────────────",
            ">",
            "────────────────────────────────────────────────────────",
            "esc to cancel                               auto · Gemini 4 Neon · high"
        ]
        let extracted = AntigravityProseScreenExtractor().extract(lines: lines)
        #expect(extracted == "Streaming answer line one.\nStreaming answer line two.")

        let noProse = [
            "Old committed prose that must never leak.",
            "● Ran (git status)",
            "● Running (xcodebuild test ...) (ctrl+o to expand)",
            "⣷  Running command...",
            "────────────────────────────────────────────────────────",
            ">",
            "────────────────────────────────────────────────────────",
            "esc to cancel                               auto · Gemini 4 Neon · high"
        ]
        #expect(AntigravityProseScreenExtractor().extract(lines: noProse) == nil)

        // An idle screen whose scrollback prose mentions "esc to cancel" must never anchor on scrollback.
        let idleWithScrollbackMention = [
            "Old committed answer discussing the extractor.",
            "  esc to cancel anchors live previews.",
            "● Ran (git status)",
            "Some later committed answer.",
            "",
            "────────────────────────────────────────────────────────",
            ">",
            "────────────────────────────────────────────────────────",
            "? for shortcuts                             auto · Gemini 4 Neon · high"
        ]
        #expect(AntigravityProseScreenExtractor().extract(lines: idleWithScrollbackMention) == nil)
    }

    @Test func promptSafetyValidatesAntigravityComposerAndBlocksDraftsOrDialogs() {
        let safety = TuiPromptSafety()
        let emptyRunning = [
            "⣷  Running command...",
            "────────────────────────────────────────",
            ">",
            "────────────────────────────────────────",
            "esc to cancel          auto · Gemini 4 Neon · high"
        ].joined(separator: "\n")
        #expect(safety.isEmpty(emptyRunning, provider: "antigravity"))

        let withDraft = [
            "────────────────────────────────────────",
            "> half typed draft",
            "────────────────────────────────────────",
            "auto · Gemini 4 Neon · high"
        ].joined(separator: "\n")
        #expect(!safety.isEmpty(withDraft, provider: "antigravity"))

        let withDialog = [
            "────────────────────────────────────────",
            ">",
            "────────────────────────────────────────",
            "Enter to select · Esc to go back"
        ].joined(separator: "\n")
        #expect(!safety.isEmpty(withDialog, provider: "antigravity"))

        // Bare shell continuation prompt without Antigravity dividers must never be accepted.
        #expect(!safety.isEmpty("> ", provider: "antigravity"))
    }

    @Test func processRegistryProvesSessionFromPresenceLockAndMetadata() throws {
        let root = try temporary(); defer { try? FileManager.default.removeItem(at: root) }
        let appData = root.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
        let presence = appData.appendingPathComponent("presence", isDirectory: true)
        let project = root.appendingPathComponent("project", isDirectory: true)
        let sessionID = UUID().uuidString.lowercased()
        let logs = appData.appendingPathComponent("brain/\(sessionID)/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: presence, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)

        let lockFile = presence.appendingPathComponent("\(sessionID).lock")
        try Data().write(to: lockFile)

        // Create SQLite conversation_summaries.db with title, status and workspace_uris.
        let dbURL = appData.appendingPathComponent("conversation_summaries.db")
        var db: OpaquePointer?
        #expect(sqlite3_open(dbURL.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let createSQL = "CREATE TABLE conversation_summaries (conversation_id text PRIMARY KEY, title text, status text, workspace_uris text);"
        #expect(sqlite3_exec(db, createSQL, nil, nil, nil) == SQLITE_OK)
        let uriJSON = "[\"\(project.absoluteString)\"]"
        var insert: OpaquePointer?
        #expect(sqlite3_prepare_v2(db, "INSERT INTO conversation_summaries VALUES (?, ?, ?, ?);", -1, &insert, nil) == SQLITE_OK)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(insert, 1, sessionID, -1, transient)
        sqlite3_bind_text(insert, 2, "Support Antigravity", -1, transient)
        sqlite3_bind_text(insert, 3, "CASCADE_RUN_STATUS_RUNNING", -1, transient)
        sqlite3_bind_text(insert, 4, uriJSON, -1, transient)
        #expect(sqlite3_step(insert) == SQLITE_DONE)
        sqlite3_finalize(insert)

        let registry = AntigravityProcessRegistry(root: appData, openFiles: { _ in [lockFile.path] })

        // Works even before transcript_full.jsonl is created (brand-new session).
        let pending = try #require(registry.binding(pid: 1234, cwd: project.path, roots: [appData]))
        #expect(pending.sessionID == sessionID)
        #expect(pending.title == "Support Antigravity")
        #expect(pending.conversationState == "working")
        #expect(!pending.transcriptExists)
        #expect(pending.transcript.hasSuffix("/brain/\(sessionID)/.system_generated/logs/transcript_full.jsonl"))

        // Rejects mismatched cwd and disallowed roots.
        #expect(registry.binding(pid: 1234, cwd: "/tmp/other", roots: [appData]) == nil)
        #expect(registry.binding(pid: 1234, cwd: project.path, roots: [root.appendingPathComponent("other-root")]) == nil)

        // Rejects symlinked lock files.
        let symlinkID = UUID().uuidString.lowercased()
        let outside = root.appendingPathComponent("outside.lock")
        try Data().write(to: outside)
        let symlinkLock = presence.appendingPathComponent("\(symlinkID).lock")
        try FileManager.default.createSymbolicLink(at: symlinkLock, withDestinationURL: outside)
        let symlinkRegistry = AntigravityProcessRegistry(root: appData, openFiles: { _ in [symlinkLock.path] })
        #expect(symlinkRegistry.binding(pid: 1234, cwd: project.path, roots: [appData]) == nil)
    }

    @Test func launchAndResumeCommandsForAntigravity() {
        #expect(LaunchAgent.antigravity.command == "agy --dangerously-skip-permissions")
        #expect(!LaunchAgent.antigravity.requiresPrompt)
        #expect(LaunchAgent.antigravity.resumeCommand(sessionID: "49F96599-CB55-4395-9B1E-24C790123008")
                == "agy --dangerously-skip-permissions --conversation=49f96599-cb55-4395-9b1e-24c790123008")

        let cmd = AgentCommandLine()
        #expect(cmd.line(.antigravity, prompt: nil) == "agy --dangerously-skip-permissions")
        #expect(cmd.line(.antigravity, prompt: "-start with dash") == "agy --dangerously-skip-permissions --prompt-interactive='-start with dash'")
    }

    @Test func queuedScreenExtractorReadsQueuedPromptsAndSkipsScrollback() {
        let lines = [
            "● Ran (git status)",
            "Working on the fix now.",
            "⣯  Running command...",
            "> First queued message",
            "> Second queued message",
            "  Press ↑ to edit queued messages",
            "────────────────────────────────────────",
            "> ",
            "────────────────────────────────────────",
            "esc to cancel    auto · Gemini 4 Neon · high"
        ]
        let extracted = AntigravityQueuedScreenExtractor().extract(lines: lines)
        #expect(extracted.hasQueueHint)
        #expect(extracted.prompts == ["First queued message", "Second queued message"])

        // Prose extractor stops at the Braille spinner and never leaks queued prompts.
        #expect(AntigravityProseScreenExtractor().extract(lines: lines) == "Working on the fix now.")

        // No hint near the composer -> empty queue even if scrollback mentions queued messages.
        let idleLines = [
            "  Press ↑ to edit queued messages",
        ] + Array(repeating: "scrollback line", count: 30) + [
            "────────────────────────────────────────",
            "> ",
            "────────────────────────────────────────",
        ]
        let idle = AntigravityQueuedScreenExtractor().extract(lines: idleLines)
        #expect(!idle.hasQueueHint)
        #expect(idle.prompts.isEmpty)
    }

    @Test func queuedPromptRegistrySyncsAcrossDevicesAndClearsWhenCommitted() async {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let registry = QueuedPromptRegistry(now: { baseDate })
        let sessionID = "49f96599-cb55-4395-9b1e-24c790123008"
        let firstUser = ChatMessage(id: "agy-step-1", seq: 1, role: .user, timestamp: baseDate, kind: .prose(ChatProse(text: "First")))

        #expect(await registry.stamp(sessionID: sessionID) == "0")

        // Device A sends while working -> Bridge tracks it and bumps the subscription stamp.
        await registry.recordSend(
            sessionID: sessionID,
            id: "op-1",
            text: "Also check Android build",
            afterSeq: 1,
            generation: "gen-1",
            knownUserIDs: ["agy-step-1"]
        )
        let stampAfterSend = await registry.stamp(sessionID: sessionID)
        #expect(stampAfterSend != "0")

        // Screen also reports a Mac-typed queued message plus a truncated copy of op-1.
        await registry.observeScreen(
            sessionID: sessionID,
            extraction: .init(hasQueueHint: true, prompts: ["Also check Android…", "Typed on Mac"])
        )
        let synced = await registry.reconcile(
            sessionID: sessionID,
            messages: [firstUser],
            generation: "gen-1",
            writable: true,
            working: true
        )
        // Bridge preserves full text for op-1 (deduping the truncated screen copy) and appends the Mac-typed item.
        #expect(synced.map(\.text) == ["Also check Android build", "Typed on Mac"])

        // OutgoingPromptMatcher clears Device A's local outgoing bubble once op-1 is in queuedPrompts.
        let outgoing = [OutgoingPrompt(request: SendRequest(text: "Also check Android build"), after: [firstUser], generation: "gen-1")]
        #expect(OutgoingPromptMatcher().pending(outgoing, messages: [firstUser], generation: "gen-1", queuedPrompts: synced).isEmpty)

        // Once Antigravity dequeues op-1 into transcript_full.jsonl, reconcile removes op-1 from the queue.
        let dequeuedUser = ChatMessage(id: "agy-step-5", seq: 5, role: .user, timestamp: baseDate, kind: .prose(ChatProse(text: "Also check Android build")))
        await registry.observeScreen(sessionID: sessionID, extraction: .init(hasQueueHint: true, prompts: ["Typed on Mac"]))
        let afterDequeue = await registry.reconcile(
            sessionID: sessionID,
            messages: [firstUser, dequeuedUser],
            generation: "gen-1",
            writable: true,
            working: true
        )
        #expect(afterDequeue.map(\.text) == ["Typed on Mac"])

        // Ending the session clears the queue cleanly.
        let ended = await registry.reconcile(
            sessionID: sessionID,
            messages: [firstUser, dequeuedUser],
            generation: "gen-1",
            writable: false,
            working: false
        )
        #expect(ended.isEmpty)
        #expect(await registry.stamp(sessionID: sessionID) == "0")
    }

    @Test func backgroundTasksTrackAntigravityLaunchLogAndCompletion() async throws {
        let root = try temporary(); defer { try? FileManager.default.removeItem(at: root) }
        let sysGen = root.appendingPathComponent(".system_generated", isDirectory: true)
        let logs = sysGen.appendingPathComponent("logs", isDirectory: true)
        let tasks = sysGen.appendingPathComponent("tasks", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tasks, withIntermediateDirectories: true)

        let sessionID = "49f96599-cb55-4395-9b1e-24c790123008"
        let transcript = logs.appendingPathComponent("transcript_full.jsonl")
        let logFile = tasks.appendingPathComponent("task-809.log")
        try Data("Running verification suite...\n".utf8).write(to: logFile)

        let launchChunk = [
            #"{"step_index":808,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-11-21T04:42:46Z","tool_calls":[{"name":"run_command","args":{"CommandLine":"scripts/verify.sh","toolSummary":"Verify repo"}}]}"#,
            #"{"step_index":809,"source":"MODEL","type":"GENERIC","status":"RUNNING","created_at":"2026-11-21T04:42:47Z","content":"Created At: 2026-11-21T11:42:47+07:00\nTool is running as a background task with task id: \#(sessionID)/task-809\nTask Description: scripts/verify.sh && scripts/build-ios.sh\nTask logs are available at: file://\#(logFile.path)\n"}"#
        ].joined(separator: "\n") + "\n"
        try Data(launchChunk.utf8).write(to: transcript)

        let reader = TranscriptReader()
        let whileRunning = try await reader.history(path: transcript.path, agent: "antigravity", beforeSeq: nil, limit: 100, reportsBackgroundTasks: true)
        let task = try #require(whileRunning.backgroundTasks?.first)
        #expect(task.id == "task-809")
        #expect(task.tool == "Bash")
        #expect(task.summary == "scripts/verify.sh && scripts/build-ios.sh")

        // BackgroundTaskLocator resolves the sibling tasks/task-809.log and launch command.
        let locator = BackgroundTaskLocator()
        let located = try #require(locator.locate(transcript: transcript.path, taskID: "task-809"))
        #expect(located.kind == .output)
        #expect(located.path == logFile.resolvingSymlinksInPath().standardizedFileURL.path)
        #expect(locator.launchCommand(transcript: transcript.path, toolUseID: "task-809") == "scripts/verify.sh && scripts/build-ios.sh")

        // Symlinked log files outside tasks/ are rejected.
        let outside = root.appendingPathComponent("secret.log")
        try Data("nope".utf8).write(to: outside)
        let symlinkLog = tasks.appendingPathComponent("task-999.log")
        try FileManager.default.createSymbolicLink(at: symlinkLog, withDestinationURL: outside)
        #expect(locator.locate(transcript: transcript.path, taskID: "task-999") == nil)

        // Append completion SYSTEM_MESSAGE -> task disappears from running backgroundTasks.
        let finishLine = #"{"step_index":811,"source":"SYSTEM","type":"SYSTEM_MESSAGE","status":"DONE","created_at":"2026-11-21T04:44:00Z","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=2026-11-21T04:44:00Z sender=\#(sessionID)/task-809 priority=MESSAGE_PRIORITY_HIGH content=Task id \"\#(sessionID)/task-809\" finished with result:\nCommand exited with code 0.\n</SYSTEM_MESSAGE>"}"# + "\n"
        let handle = try FileHandle(forWritingTo: transcript)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(finishLine.utf8))
        try handle.close()

        let afterFinish = try await reader.history(path: transcript.path, agent: "antigravity", beforeSeq: nil, limit: 100, reportsBackgroundTasks: true)
        #expect(afterFinish.backgroundTasks?.isEmpty == true)
    }

    @Test func antigravityImagesOpenFromToolMediaProseLinksAndDenySymlinksOrOutsidePaths() async throws {
        let root = try temporary(); defer { try? FileManager.default.removeItem(at: root) }
        let brain = root.appendingPathComponent("brain-conv", isDirectory: true)
        let logs = brain.appendingPathComponent(".system_generated/logs", isDirectory: true)
        let media = logs.appendingPathComponent("media", isDirectory: true)
        let shots = brain.appendingPathComponent("shots", isDirectory: true)
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)

        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAIAAAD8GO2jAAAAKklEQVR4nGPQyrtDU8QwasGoBaMWjFowasGoBaMWjFowasGoBaMWDBULAFSk0ExUjkswAAAAAElFTkSuQmCC")!
        let mediaCopy = media.appendingPathComponent("step_1051_media_0.jpg")
        let jpegPreview = try HistoricalImageProjection().preview(png)
        try jpegPreview.write(to: mediaCopy)

        let shot = shots.appendingPathComponent("conversation_resting.png")
        try png.write(to: shot)

        let userUpload = brain.appendingPathComponent("upload.png")
        try png.write(to: userUpload)

        // Outside file and symlink inside shots/ must never be exposed or read.
        let outside = root.appendingPathComponent("secret.png")
        try png.write(to: outside)
        let symlinkShot = shots.appendingPathComponent("escape.png")
        try FileManager.default.createSymbolicLink(at: symlinkShot, withDestinationURL: outside)

        let transcript = logs.appendingPathComponent("transcript_full.jsonl")
        let rows: [[String: Any]] = [
            [
                "step_index": 1048,
                "source": "USER_EXPLICIT",
                "type": "USER_INPUT",
                "status": "DONE",
                "created_at": "2026-11-21T08:05:30Z",
                "content": "<USER_REQUEST>\n看下这张图\n</USER_REQUEST>",
                "media": [["mime_type": "image/png", "uri": "file://" + userUpload.path]]
            ],
            [
                "step_index": 1049,
                "source": "MODEL",
                "type": "PLANNER_RESPONSE",
                "status": "DONE",
                "created_at": "2026-11-21T08:05:36Z",
                "tool_calls": [
                    ["name": "read_file", "args": ["Path": shot.path]]
                ]
            ],
            [
                "step_index": 1050,
                "source": "MODEL",
                "type": "GENERIC",
                "status": "DONE",
                "created_at": "2026-11-21T08:05:45Z",
                "content": "Showing binary file of type image/png",
                "media": [["mime_type": "image/jpeg", "uri": "file://" + mediaCopy.path]]
            ],
            [
                "step_index": 1051,
                "source": "MODEL",
                "type": "PLANNER_RESPONSE",
                "status": "DONE",
                "created_at": "2026-11-21T08:06:00Z",
                "content": "截图已完成：\n- [收起态](file://\(shot.path))\n- [外部](file://\(outside.path))\n- [符号链接](file://\(symlinkShot.path))"
            ]
        ]
        var payload = Data()
        for row in rows {
            payload.append(try JSONSerialization.data(withJSONObject: row))
            payload.append(10)
        }
        try payload.write(to: transcript)

        let reader = TranscriptReader()
        let historyPage = try await reader.history(path: transcript.path, agent: "antigravity", beforeSeq: nil, limit: 100)
        let archivePage = try await reader.archive(path: transcript.path, agent: "antigravity", tail: 100, cursor: nil, limit: 100).snapshot

        for page in [historyPage, archivePage] {
            let refs = try #require(page.images)
            // Expect: user upload attachment, read_file tool media, and prose shot link (outside & symlink excluded).
            #expect(refs.count == 3)
            #expect(refs.allSatisfy { !$0.requiresProjectRead })
            #expect(refs.contains { $0.messageID == "agy-step-1048#media-0" })
            #expect(refs.contains { $0.messageID == "agy-step-1049#tool-0" && $0.name == "conversation_resting.png" })
            #expect(refs.contains { $0.messageID == "agy-step-1051#prose" && $0.name == "conversation_resting.png" })

            for ref in refs {
                let record = try await reader.image(path: transcript.path, agent: "antigravity", referenceID: ref.id, generation: page.generation)
                guard case .transcriptMedia(let mediaPath) = record.source else {
                    Issue.record("Expected transcriptMedia source for \(ref.messageID)")
                    continue
                }
                let raw = try TranscriptMediaReader().read(transcript: transcript.path, mediaPath: mediaPath)
                let preview = try HistoricalImageProjection().preview(raw)
                #expect(preview.prefix(3) == Data([0xff, 0xd8, 0xff]))
            }
        }

        // Previously cached legacy `.projectPath` reference IDs (from mobile SQLite caches created
        // before Bridge learned Antigravity `media[]`) still resolve to the same recorded media.
        let legacyCachedID = TranscriptImageRecord(
            messageID: "agy-step-1049#tool-0",
            name: "conversation_resting.png",
            source: .projectPath(shot.path)
        ).reference(generation: archivePage.generation).id
        let resolvedLegacy = try await reader.image(
            path: transcript.path,
            agent: "antigravity",
            referenceID: legacyCachedID,
            generation: archivePage.generation
        )
        if case .transcriptMedia(let legacyMediaPath) = resolvedLegacy.source {
            let raw = try TranscriptMediaReader().read(transcript: transcript.path, mediaPath: legacyMediaPath)
            let preview = try HistoricalImageProjection().preview(raw)
            #expect(preview.prefix(3) == Data([0xff, 0xd8, 0xff]))
        } else {
            Issue.record("Expected legacy cached reference ID to resolve to transcriptMedia")
        }

        // TranscriptMediaReader directly rejects symlinks, traversal, and outside paths.
        for bad in [outside.path, symlinkShot.path, brain.path + "/../secret.png"] {
            do {
                _ = try TranscriptMediaReader().read(transcript: transcript.path, mediaPath: bad)
                Issue.record("Expected denial for \(bad)")
            } catch {
                #expect((error as? BridgeError)?.code == "image_unavailable")
            }
        }
    }

    @Test func parsesPastedTuiImageAttachmentsAndHidesPastedPathsInLivePreview() async throws {
        let directory = try temporary(); defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("transcript_full.jsonl")
        let convHash = String(repeating: "a", count: 64)
        let opHash = String(repeating: "b", count: 64)
        let imagePath = "/Users/fixture/.local/state/term-remote/tui-images/\(convHash)/\(opHash)/0.jpeg"
        let rows: [[String: Any]] = [
            [
                "step_index": 0,
                "source": "USER_EXPLICIT",
                "type": "USER_INPUT",
                "status": "DONE",
                "created_at": "2026-11-29T14:00:00Z",
                "content": "<USER_REQUEST>\n'\(imagePath)' 看看这张图\n</USER_REQUEST>"
            ],
            [
                "step_index": 1,
                "source": "USER_EXPLICIT",
                "type": "USER_INPUT",
                "status": "DONE",
                "created_at": "2026-11-29T14:01:00Z",
                "content": "<USER_REQUEST>\n'\(imagePath)'\n</USER_REQUEST>"
            ]
        ]
        var payload = Data()
        for row in rows {
            payload.append(try JSONSerialization.data(withJSONObject: row))
            payload.append(10)
        }
        try payload.write(to: file)

        let snapshot = try await TranscriptReader().history(path: file.path, agent: "antigravity", beforeSeq: nil, limit: 100)
        let attachments = snapshot.messages.compactMap { message -> ChatAttachment? in
            if case .attachment(let attachment) = message.kind { return attachment }
            return nil
        }
        #expect(attachments.count == 2)
        #expect(attachments.allSatisfy { $0.media == .image && $0.hostPath == imagePath && $0.displayName == "0.jpeg" })
        let userProse = snapshot.messages.compactMap { message -> String? in
            if message.role == .user, case .prose(let prose) = message.kind { return prose.text }
            return nil
        }
        #expect(userProse == ["看看这张图"])
        #expect(snapshot.images?.count == 2)

        // AntigravityProseScreenExtractor must skip a pasted image path line rather than leaking it into preview.
        let screen = [
            "● Explored 1 file",
            "Reading the screenshot.",
            "'\(imagePath)'",
            "⣷  Thinking...",
            "────────────────────────────────────────────────────────",
            ">",
            "────────────────────────────────────────────────────────",
            "esc to cancel                               auto · Gemini 4 Neon · high"
        ]
        #expect(AntigravityProseScreenExtractor().extract(lines: screen) == "Reading the screenshot.")
    }

    @Test func tracksAntigravitySubagentsAndNotFullyIdleWorkingState() async throws {
        let root = try temporary(); defer { try? FileManager.default.removeItem(at: root) }
        let parentID = UUID().uuidString.lowercased()
        let sub1 = UUID().uuidString.lowercased()
        let sub2 = UUID().uuidString.lowercased()
        let project = root.appendingPathComponent("workspace")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)

        let agyRoot = root.appendingPathComponent(".gemini/antigravity-cli")
        let presence = agyRoot.appendingPathComponent("presence")
        let parentLogs = agyRoot.appendingPathComponent("brain/\(parentID)/.system_generated/logs")
        let sub1Logs = agyRoot.appendingPathComponent("brain/\(sub1)/.system_generated/logs")
        try FileManager.default.createDirectory(at: presence, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: parentLogs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sub1Logs, withIntermediateDirectories: true)

        let lockFile = presence.appendingPathComponent("\(parentID).lock")
        try Data().write(to: lockFile)
        let sub1Transcript = sub1Logs.appendingPathComponent("transcript_full.jsonl")
        try Data((#"{"step_index":0,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","content":"Working on Wave 1A."}"# + "\n").utf8).write(to: sub1Transcript)

        // SQLite summary with status=IDLE + not_fully_idle=1 (waiting on active subagents) must report working.
        let dbPath = agyRoot.appendingPathComponent("conversation_summaries.db").path
        var db: OpaquePointer?
        #expect(sqlite3_open(dbPath, &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        let createSQL = "CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, title TEXT, status TEXT, workspace_uris TEXT, not_fully_idle NUMERIC DEFAULT 0);"
        #expect(sqlite3_exec(db, createSQL, nil, nil, nil) == SQLITE_OK)
        let uriJSON = #"["file://\#(project.path)"]"#
        let insertSQL = "INSERT INTO conversation_summaries VALUES ('\(parentID)', 'Trenta DSH', 'CASCADE_RUN_STATUS_IDLE', '\(uriJSON)', 1);"
        #expect(sqlite3_exec(db, insertSQL, nil, nil, nil) == SQLITE_OK)

        let parentTranscript = parentLogs.appendingPathComponent("transcript_full.jsonl")
        let launchRows: [[String: Any]] = [
            [
                "step_index": 10,
                "source": "MODEL",
                "type": "PLANNER_RESPONSE",
                "status": "DONE",
                "tool_calls": [
                    ["name": "update_steps", "args": ["steps": []]],
                    ["name": "invoke_subagent", "args": ["Role": "Wave 1A Ops Engineer", "TypeName": "self", "Prompt": "Do 1A"]],
                    ["name": "invoke_subagent", "args": ["Role": "Wave 1B Automation Engineer", "TypeName": "self", "Prompt": "Do 1B"]],
                ]
            ],
            [
                "step_index": 11,
                "source": "MODEL",
                "type": "GENERIC",
                "status": "DONE",
                "content": "OK"
            ],
            [
                "step_index": 12,
                "source": "MODEL",
                "type": "GENERIC",
                "status": "DONE",
                "content": "Created the following subagent:\n{\n  \"conversationId\": \"\(sub1)\",\n  \"logAbsoluteUri\": \"file://\(sub1Transcript.path)\"\n}"
            ],
            [
                "step_index": 13,
                "source": "MODEL",
                "type": "GENERIC",
                "status": "DONE",
                "content": "Created the following subagent:\n{\n  \"conversationId\": \"\(sub2)\"\n}"
            ]
        ]
        var payload = Data()
        for row in launchRows {
            payload.append(try JSONSerialization.data(withJSONObject: row))
            payload.append(10)
        }
        try payload.write(to: parentTranscript)

        let registry = AntigravityProcessRegistry(root: agyRoot) { _ in [lockFile.path] }
        let binding = try #require(registry.binding(pid: 9999, cwd: project.path, roots: [agyRoot]))
        #expect(binding.notFullyIdle == true)
        #expect(binding.conversationState == "working")

        let reader = TranscriptReader()
        let first = try await reader.history(path: parentTranscript.path, agent: "antigravity", beforeSeq: nil, limit: 100, reportsBackgroundTasks: true)
        let running = try #require(first.backgroundTasks)
        #expect(running.count == 2)
        #expect(running.contains { $0.id == sub1 && $0.tool == "Agent" && $0.summary == "Wave 1A Ops Engineer" })
        #expect(running.contains { $0.id == sub2 && $0.tool == "Agent" && $0.summary == "Wave 1B Automation Engineer" })

        // BackgroundTaskLocator resolves Antigravity subagent transcript as `.agent`.
        let located = try #require(BackgroundTaskLocator().locate(transcript: parentTranscript.path, taskID: sub1))
        #expect(located.kind == .agent)
        #expect(located.path == sub1Transcript.resolvingSymlinksInPath().standardizedFileURL.path)

        // Subagent 1 sends a completion message -> only subagent 2 remains running.
        let finishRow: [String: Any] = [
            "step_index": 14,
            "source": "SYSTEM",
            "type": "SYSTEM_MESSAGE",
            "status": "DONE",
            "content": "<SYSTEM_MESSAGE>\n[Message] timestamp=2026-11-29T15:30:00Z sender=\(sub1) priority=MESSAGE_PRIORITY_HIGH content=Completed Wave 1A.\n</SYSTEM_MESSAGE>"
        ]
        var more = try JSONSerialization.data(withJSONObject: finishRow)
        more.append(10)
        let handle = try FileHandle(forWritingTo: parentTranscript)
        try handle.seekToEnd()
        try handle.write(contentsOf: more)
        try handle.close()

        let second = try await reader.history(path: parentTranscript.path, agent: "antigravity", beforeSeq: nil, limit: 100, reportsBackgroundTasks: true)
        #expect(second.backgroundTasks?.map(\.id) == [sub2])

        // Killing all remaining subagents clears the background tasks list.
        let killRow: [String: Any] = [
            "step_index": 15,
            "source": "MODEL",
            "type": "PLANNER_RESPONSE",
            "status": "DONE",
            "tool_calls": [["name": "manage_subagents", "args": ["Action": "kill_all"]]]
        ]
        var killData = try JSONSerialization.data(withJSONObject: killRow)
        killData.append(10)
        let handle2 = try FileHandle(forWritingTo: parentTranscript)
        try handle2.seekToEnd()
        try handle2.write(contentsOf: killData)
        try handle2.close()

        let third = try await reader.history(path: parentTranscript.path, agent: "antigravity", beforeSeq: nil, limit: 100, reportsBackgroundTasks: true)
        #expect(third.backgroundTasks?.isEmpty ?? true)

        // Once Antigravity clears not_fully_idle=0, the session returns to idle.
        #expect(sqlite3_exec(db, "UPDATE conversation_summaries SET not_fully_idle = 0 WHERE conversation_id = '\(parentID)';", nil, nil, nil) == SQLITE_OK)
        let idleBinding = try #require(registry.binding(pid: 9999, cwd: project.path, roots: [agyRoot]))
        #expect(idleBinding.notFullyIdle == false)
        #expect(idleBinding.conversationState == "idle")
    }

    @Test func antigravityOneShotTimersKilledTasksAndQuotedArgsClearCleanly() throws {
        let session = "333f5ea1-50b9-4c1c-995e-69b96ff14a4e"
        let lines: [String] = [
            // 1. One-shot timer fires via SYSTEM_MESSAGE sender= without saying "finished".
            #"{"step_index":10,"type":"GENERIC","status":"RUNNING","created_at":"2026-12-06T13:30:00Z","content":"Created At: 2026-12-06T20:30:00+07:00\nTool is running as a background task with task id: \#(session)/task-10\nTask Description: Timer: 45s, Prompt: Poll jobs\n"}"#,
            #"{"step_index":11,"type":"SYSTEM_MESSAGE","status":"DONE","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-06T13:30:45Z sender=\#(session)/task-10 priority=MESSAGE_PRIORITY_HIGH content=Poll jobs\n</SYSTEM_MESSAGE>"}"#,
            // 2. Background command killed with JSON-quoted args (`"\"kill\""`), GENERIC cancelled, and `was canceled`.
            #"{"step_index":20,"type":"GENERIC","status":"RUNNING","created_at":"2026-12-06T13:31:00Z","content":"Created At: 2026-12-06T20:31:00+07:00\nTool is running as a background task with task id: \#(session)/task-20\nTask Description: vite --port 5173\n"}"#,
            #"{"step_index":21,"type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"manage_task","args":{"Action":"\"kill\"","TaskId":"\"\#(session)/task-20\""}}]}"#,
            // 3. Task canceled via `was canceled with result:` in SYSTEM_MESSAGE (no manage_task row).
            #"{"step_index":30,"type":"GENERIC","status":"RUNNING","created_at":"2026-12-06T13:32:00Z","content":"Created At: 2026-12-06T20:32:00+07:00\nTool is running as a background task with task id: \#(session)/task-30\nTask Description: gh run watch 123\n"}"#,
            #"{"step_index":31,"type":"SYSTEM_MESSAGE","status":"DONE","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-06T13:32:10Z sender=\#(session)/task-30 priority=MESSAGE_PRIORITY_LOW content=Task id \"\#(session)/task-30\" was canceled with result:\nTool execution was canceled\n</SYSTEM_MESSAGE>"}"#,
            // 4. One-shot timer cancelled silently via TimerCondition (no SYSTEM_MESSAGE) expires after its deadline.
            #"{"step_index":40,"type":"GENERIC","status":"RUNNING","created_at":"2026-12-06T13:30:00Z","content":"Created At: 2026-12-06T20:30:00+07:00\nTool is running as a background task with task id: \#(session)/task-40\nTask Description: Timer: 1m 15s, Prompt: Conditional wakeup\n"}"#,
            // 5. Still-running notice must NOT clear a running command.
            #"{"step_index":50,"type":"GENERIC","status":"RUNNING","created_at":"2026-12-06T13:35:00Z","content":"Created At: 2026-12-06T20:35:00+07:00\nTool is running as a background task with task id: \#(session)/task-50\nTask Description: long build\n"}"#,
            #"{"step_index":51,"type":"SYSTEM_MESSAGE","status":"DONE","content":"<SYSTEM_MESSAGE>\n[Message] timestamp=2026-12-06T13:45:00Z sender=\#(session)/task-50 priority=MESSAGE_PRIORITY_HIGH content=Background command is still running after 600s: long build\n</SYSTEM_MESSAGE>"}"#
        ]

        // Immediately after launch, task-40 (timer before deadline) and task-50 (still running) are active;
        // task-10 (fired timer), task-20 (killed via quoted args), and task-30 (`was canceled`) are gone.
        let beforeTimerExpires = try Date("2026-12-06T13:30:30Z", strategy: .iso8601)
        let activeEarly = BackgroundTaskTracker().running(in: lines, at: beforeTimerExpires).map(\.id)
        #expect(activeEarly == ["task-40", "task-50"])

        // After task-40's 1m 15s + 30s grace deadline passes, only task-50 remains.
        let afterTimerExpires = try Date("2026-12-06T13:33:00Z", strategy: .iso8601)
        let activeLater = BackgroundTaskTracker().running(in: lines, at: afterTimerExpires).map(\.id)
        #expect(activeLater == ["task-50"])

        // `No background tasks are currently running.` clears remaining non-subagent tasks.
        let emptyListLine = #"{"step_index":52,"type":"GENERIC","status":"DONE","content":"Created At: 2026-12-06T20:46:00+07:00\nNo background tasks are currently running."}"#
        let afterEmptyList = BackgroundTaskTracker().running(in: lines + [emptyListLine], at: afterTimerExpires)
        #expect(afterEmptyList.isEmpty)
    }
}
