import Foundation
import Testing
import TermRemoteCore
import TermRemoteBridge

/// Proves a Claude process inside an isolated Rex terminal from the agent's own
/// registry, without touching the owner's Claude files or Rex server.
@Suite struct RexConversationTests {
    @Test func aClaudeForegroundProcessBecomesAConversation() async throws {
        guard let executable = Self.rexExecutable() else { return }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rex-conversation-\(UUID().uuidString)")
        let home = root.appendingPathComponent("home")
        let project = root.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude/sessions"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let fakeClaude = root.appendingPathComponent("claude")
        // An idle Claude puts the terminal in no-echo mode and shows its suggested next prompt as faint text.
        try Data("#!/bin/sh\nstty -echo 2>/dev/null || true\nprintf '❯\\302\\240\\033[2mtry this next\\033[0m\\n'\nexec -a claude /bin/sleep 300\n".utf8).write(to: fakeClaude)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeClaude.path)
        let fakeCodex = root.appendingPathComponent("codex")
        try Data("#!/bin/sh\nprintf '› \\n'\nexec -a codex /bin/sleep 300\n".utf8).write(to: fakeCodex)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeCodex.path)
        defer { try? FileManager.default.removeItem(at: root) }

        let port = Int.random(in: 20_000...60_000)
        let state = root.appendingPathComponent("rex-state")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["server", "run", "--listen", "127.0.0.1:\(port)", "--allow-anonymous",
                             "--state-dir", state.path, "--restore=false", "--log-format", "text"]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            if process.isRunning { process.terminate() }
            for _ in 0..<30 where process.isRunning { Darwin.usleep(100_000) }
            if process.isRunning { Darwin.kill(process.processIdentifier, SIGKILL) }
            // Bounded: Foundation can miss the exit of a killed server and wait forever.
            for _ in 0..<50 where process.isRunning { Darwin.usleep(100_000) }
        }
        let endpoint = RexEndpoint.tcp(host: "127.0.0.1", port: port, tls: false)
        let client = RexControlClient(endpoint: endpoint)
        var welcome: RexControlClient.Welcome?
        for _ in 0..<40 {
            if let value = try? await client.connect() { welcome = value; break }
            try await Task.sleep(for: .milliseconds(150))
        }
        _ = try #require(welcome)

        let created = try await client.request("session.create", [
            "label": .string("binding-fixture"),
            "initial_windows": .array([.object([
                "layout": .object(["block": .object(["flavor": .string("com.superlogical.terminal.shell")])])
            ])])
        ])
        let sessionID = try #require(created["session_id"].string)
        let baseBlock = try #require(created["initial_windows"].array?.first?["block_ids"].array?.first?.string)
        let split = try await client.request("session.new_split", [
            "session_id": .string(sessionID),
            "anchor_id": .string(baseBlock),
            "direction": .string("horizontal"),
            "side": .string("after"),
            "focus": .bool(false),
            "layout": .object(["block": .object([
                "flavor": .string("com.superlogical.terminal.shell"),
                "options": .object([
                    "command": .array([.string(fakeClaude.path), .string("300")]),
                    "cwd": .string(project.path),
                    "interactive": .bool(false)
                ])
            ])])
        ])
        let claudeBlock = try #require(split["block_ids"].array?.first?.string)

        var pid: Int?
        for _ in 0..<40 {
            if let info = try? await client.request("com.superlogical.terminal.process", [
                "session_id": .string(sessionID), "block_id": .string(claudeBlock), "args": .object([:])
            ]), (info["foreground"]["argv0"].string ?? info["foreground"]["name"].string) == "claude" {
                pid = info["foreground"]["pid"].int
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let processID = try #require(pid)

        let agentSession = UUID().uuidString.lowercased()
        let registry: [String: JSONValue] = [
            "pid": .number(Double(processID)), "sessionId": .string(agentSession),
            "cwd": .string(project.path), "status": .string("idle"),
            "procStart": .string("fixture"), "kind": .string("interactive")
        ]
        try JSONEncoder().encode(registry).write(to: home.appendingPathComponent(".claude/sessions/\(processID).json"))
        let encoded = String(project.path.map { character in
            character.isASCII && (character.isLetter || character.isNumber) ? character : "-"
        })
        let transcriptDirectory = home.appendingPathComponent(".claude/projects/\(encoded)")
        try FileManager.default.createDirectory(at: transcriptDirectory, withIntermediateDirectories: true)
        let line = #"{"type":"assistant","uuid":"fixture","timestamp":"2026-11-19T10:00:00.000Z","message":{"content":[{"type":"text","text":"Hello from Rex"}]}}"# + "\n"
        // A command the Agent left running in the background, launched just now.
        let launchedAt = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let launch = #"{"type":"assistant","uuid":"launch","timestamp":"\#(launchedAt)","message":{"content":[{"type":"tool_use","id":"bg-serve","name":"Bash","input":{"command":"serve","description":"Serve the fixture","run_in_background":true}}]}}"# + "\n"
            + #"{"type":"user","uuid":"launched","timestamp":"\#(launchedAt)","message":{"content":[{"type":"tool_result","tool_use_id":"bg-serve","content":"Command running in background with ID: bfixture1."}]}}"# + "\n"
        try Data((line + launch).utf8).write(to: transcriptDirectory.appendingPathComponent("\(agentSession).jsonl"))

        // A Codex hook record proves the second Agent without a pid registry.
        let codexSplit = try await client.request("session.new_split", [
            "session_id": .string(sessionID),
            "anchor_id": .string(claudeBlock),
            "direction": .string("vertical"),
            "side": .string("after"),
            "focus": .bool(false),
            "layout": .object(["block": .object([
                "flavor": .string("com.superlogical.terminal.shell"),
                "options": .object([
                    "command": .array([.string(fakeCodex.path), .string("300")]),
                    "cwd": .string(project.path),
                    "interactive": .bool(false)
                ])
            ])])
        ])
        let codexBlock = try #require(codexSplit["block_ids"].array?.first?.string)
        for _ in 0..<40 {
            if let info = try? await client.request("com.superlogical.terminal.process", [
                "session_id": .string(sessionID), "block_id": .string(codexBlock), "args": .object([:])
            ]), (info["foreground"]["argv0"].string ?? info["foreground"]["name"].string) == "codex" { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let codexSession = UUID().uuidString.lowercased()
        let codexTranscriptDirectory = home.appendingPathComponent(".codex/sessions/2026/11/19")
        try FileManager.default.createDirectory(at: codexTranscriptDirectory, withIntermediateDirectories: true)
        let codexTranscript = codexTranscriptDirectory.appendingPathComponent("rollout-\(codexSession).jsonl")
        let codexLine = #"{"type":"response_item","timestamp":"2026-11-19T10:00:00.000Z","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"Hello from Codex"}]}}"# + "\n"
        try Data(codexLine.utf8).write(to: codexTranscript)
        let hookDirectory = root.appendingPathComponent("hooks")
        try RexHookWriter.write(RexHookRecord(agent: "codex", event: "Stop", sessionID: codexSession,
                                              transcript: codexTranscript.path, cwd: project.path,
                                              rexSession: sessionID, rexBlock: codexBlock, rexServer: nil),
                                directory: hookDirectory)

        let provider = RexProvider(endpoint: endpoint, label: "Rex fixture", mutations: MutationLedger())
        let source = RexConversationSource(provider: provider, home: home,
                                           transcriptRoots: [home.appendingPathComponent(".claude"), home.appendingPathComponent(".codex")],
                                           reader: TranscriptReader(), hookSpool: RexHookSpool(directory: hookDirectory),
                                           attachments: TuiAttachmentStore(directory: root),
                                           submitDelay: .zero)
        let rows = try await source.rows()
        let conversation = try #require(rows.first(where: { $0.descriptor.id == agentSession }))
        #expect(conversation.descriptor.agent == "claude")
        #expect(conversation.descriptor.cwd == project.path)
        #expect(conversation.descriptor.state == "idle")
        #expect(conversation.descriptor.workspaceID != nil)
        #expect(conversation.descriptor.surfaceID != nil)

        let history = try await source.history(agentSession, beforeSeq: nil, limit: 20)
        #expect(history.messages.contains { message in
            if case .prose(let prose) = message.kind { return prose.text.contains("Hello from Rex") }
            return false
        })
        // A live Rex conversation reports its running background tasks like a cmux one.
        #expect(history.backgroundTasks?.map(\.id) == ["bg-serve"])
        let preview = try await source.preview(agentSession)
        #expect(preview.available)

        let codex = try #require(rows.first(where: { $0.descriptor.id == codexSession }))
        #expect(codex.descriptor.agent == "codex")
        #expect(codex.descriptor.state == "idle")
        #expect(codex.descriptor.workspaceID != nil)
        // Session age comes from the last message timestamp in the transcript, not file mtime or hook write time.
        let expectedCodexTime = try Date("2026-11-19T10:00:00.000Z", strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        #expect(codex.descriptor.updatedAt == expectedCodexTime)
        try await source.sendText(codexSession, text: "hello codex", authorize: {})

        // The same rows reach the existing phone routes through SessionService.
        let demoTranscript = home.appendingPathComponent(".claude/demo.jsonl")
        try Data().write(to: demoTranscript)
        let service = SessionService(cmux: DemoCmux(transcript: demoTranscript.path, project: project.path),
                                     home: home, transcriptRoots: [home.appendingPathComponent(".claude")],
                                     reader: TranscriptReader())
        await service.attachRex(source)
        let listed = try await service.sessions()
        #expect(listed.contains { $0.id == agentSession && $0.source == "rex" && $0.kind == "agent" })
        // Shell-only Rex blocks stay out of the phone's list until terminals stand on their own.
        #expect(!listed.contains { $0.kind == "terminal" })
        let withTerminals = RexConversationSource(provider: provider, home: home,
                                                  transcriptRoots: [home.appendingPathComponent(".claude"), home.appendingPathComponent(".codex")],
                                                  reader: TranscriptReader(), hookSpool: RexHookSpool(directory: hookDirectory),
                                                  showsUnboundTerminals: true)
        #expect(try await withTerminals.rows().contains { $0.descriptor.kind == "terminal" && $0.descriptor.source == "rex" })
        let serviceHistory = try await service.history(id: agentSession, beforeSeq: nil, limit: 20)
        #expect(serviceHistory.messages.contains { message in
            if case .prose(let prose) = message.kind { return prose.text.contains("Hello from Rex") }
            return false
        })
        #expect(serviceHistory.backgroundTasks?.map(\.id) == ["bg-serve"])
        // A task is opened through the same route as a cmux one: its record, not "unsupported".
        await #expect { try await service.backgroundTask(id: agentSession, taskID: "bfixture1", offset: 0, limit: 1024) } throws: { error in
            (error as? BridgeError)?.code != "unsupported"
        }
        let sent = try await service.send(id: agentSession, request: SendRequest(text: "hello", operationID: UUID()))
        #expect(sent.accepted)
        // Claude sends submit directly and never populate the Antigravity queued-prompt bar.
        let afterClaudeSend = try await service.history(id: agentSession, beforeSeq: nil, limit: 20)
        #expect(afterClaudeSend.queuedPrompts?.isEmpty ?? true)
        // Sending an image attachment to a Rex conversation stores it privately (0600) and serves it back scoped to the session.
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAIAAAD8GO2jAAAAKklEQVR4nGPQyrtDU8QwasGoBaMWjFowasGoBaMWjFowasGoBaMWDBULAFSk0ExUjkswAAAAAElFTkSuQmCC")!
        let imageOp = UUID()
        let imageSent = try await service.send(id: agentSession, request: SendRequest(text: "", operationID: imageOp, attachments: [.init(fileName: "shot.png", format: "png", data: png)]))
        #expect(imageSent.accepted)
        let imageFiles = FileManager.default.enumerator(at: root.appendingPathComponent("tui-images"), includingPropertiesForKeys: nil)!
        let storedFile = try #require(imageFiles.compactMap { $0 as? URL }.first { $0.pathExtension == "png" })
        #expect((try FileManager.default.attributesOfItem(atPath: storedFile.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(try await source.attachmentImage(agentSession, path: storedFile.path) == png)
        #expect(try await source.attachmentImage("other-session", path: storedFile.path) == nil)
        let interrupted = try await service.interrupt(id: agentSession, request: InterruptRequest(hard: false, operationID: UUID()))
        #expect(interrupted.accepted)

        // SessionLauncher can list directories and start a new agent window inside a Rex space.
        let rexSpaceID = try #require(conversation.descriptor.workspaceID)
        let launcher = SessionLauncher(
            cmux: DemoCmux(transcript: demoTranscript.path, project: project.path),
            home: home,
            mutations: MutationLedger(),
            sessions: { try await service.sessions() },
            rex: provider
        )
        let startAccess = SessionAccess(clientID: "phone-rex") { capability, workspace in
            guard capability == .conversationStart, workspace.lowercased() == rexSpaceID.lowercased() else {
                throw BridgeError("scope_denied", "Denied", status: 403)
            }
        }
        let launchRoots = try await launcher.directories(workspaceID: rexSpaceID, access: startAccess)
        #expect(launchRoots.contains { $0.path.hasSuffix("/project") })
        let targetRoot = try #require(launchRoots.first { $0.path.hasSuffix("/project") })
        let beforeTerminals = try await provider.terminals(spaceID: rexSpaceID).count
        let startRequest = StartSessionRequest(rootID: targetRoot.id, agent: .claude)
        let startReceipt = try await launcher.start(workspaceID: rexSpaceID, request: startRequest, access: startAccess)
        #expect(startReceipt.accepted)
        #expect(startReceipt.surfaceID != nil)
        let afterTerminals = try await provider.terminals(spaceID: rexSpaceID).count
        #expect(afterTerminals == beforeTerminals + 1)
        // Replaying the same operation idempotently returns accepted without opening another window.
        let replayReceipt = try await launcher.start(workspaceID: rexSpaceID, request: startRequest, access: startAccess)
        #expect(replayReceipt.accepted && replayReceipt.surfaceID == nil)
        #expect(try await provider.terminals(spaceID: rexSpaceID).count == afterTerminals)

        _ = try? await client.request("session.destroy", ["session_id": .string(sessionID)])
        await provider.close()
        await client.close()
    }

    private static func rexExecutable() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-lc", "command -v rex"]
        let pipe = Pipe(); process.standardOutput = pipe; process.standardError = Pipe()
        do { try process.run(); process.waitUntilExit() } catch { return nil }
        guard process.terminationStatus == 0 else { return nil }
        let path = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return path.isEmpty ? nil : path
    }
}
