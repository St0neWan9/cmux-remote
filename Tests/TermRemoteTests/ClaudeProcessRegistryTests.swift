import Foundation
import Testing
@testable import TermRemoteBridge

@Suite struct ClaudeProcessRegistryTests {
    /// A long conversation used to fall outside the registry's size bound, so its Rex block
    /// stayed a shell and the conversation disappeared from the phone.
    @Test func aLongTranscriptStillBinds() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let home = root
        defer { try? FileManager.default.removeItem(at: root) }
        let pid = 4242
        let session = UUID().uuidString
        let cwd = "/Users/fixture/project"
        let sessions = home.appendingPathComponent(".claude/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let record = try JSONSerialization.data(withJSONObject: ["pid": pid, "sessionId": session, "cwd": cwd, "status": "idle"])
        try record.write(to: sessions.appendingPathComponent("\(pid).json"))

        let registry = ClaudeProcessRegistry(home: home)
        let transcript = URL(fileURLWithPath: registry.transcriptPath(cwd: cwd, sessionID: session))
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: transcript.path, contents: nil)
        let handle = try FileHandle(forWritingTo: transcript)
        try handle.truncate(atOffset: 40 * 1024 * 1024)
        try handle.close()

        #expect(registry.binding(pid: pid, cwd: cwd, roots: [home.appendingPathComponent(".claude")]) != nil)
    }

    /// A finished turn with a background shell still running used to spin as working on the phone forever.
    @Test(arguments: [("idle", "idle"), ("shell", "idle"), ("busy", "working"), ("something-new", "working")])
    func registryStatusBecomesThePhoneState(status: String, expected: String) throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let pid = 4343, session = UUID().uuidString, cwd = "/Users/fixture/project"
        let sessions = home.appendingPathComponent(".claude/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["pid": pid, "sessionId": session, "cwd": cwd, "status": status])
            .write(to: sessions.appendingPathComponent("\(pid).json"))
        let registry = ClaudeProcessRegistry(home: home)
        let transcript = URL(fileURLWithPath: registry.transcriptPath(cwd: cwd, sessionID: session))
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: transcript.path, contents: Data())
        let binding = try #require(registry.binding(pid: pid, cwd: cwd, roots: [home.appendingPathComponent(".claude")]))
        #expect(binding.conversationState == expected)
    }

    /// A Claude process launched with `CLAUDE_CONFIG_DIR` (e.g. `~/.claudegw`) writes its pid
    /// registry into that directory, while `projects/` may either symlink back to `~/.claude/projects`
    /// or hold transcripts directly under that config dir. Escaping symlinks or paths outside home stay denied.
    @Test func customClaudeConfigDirBindsSymlinkedAndLocalProjectsAndDeniesEscapes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let home = root.appendingPathComponent("home")
        let outside = root.appendingPathComponent("outside")
        defer { try? FileManager.default.removeItem(at: root) }

        let defaultClaude = home.appendingPathComponent(".claude")
        let gwConfig = home.appendingPathComponent(".claudegw")
        let standaloneConfig = home.appendingPathComponent(".claudes")
        let escapeConfig = home.appendingPathComponent(".claude-escape")
        let cwd = "/Users/fixture/project"
        let encoded = "-Users-fixture-project"

        try FileManager.default.createDirectory(at: defaultClaude.appendingPathComponent("projects/\(encoded)"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: gwConfig.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: gwConfig.appendingPathComponent("projects"),
                                                   withDestinationURL: defaultClaude.appendingPathComponent("projects"))
        try FileManager.default.createDirectory(at: standaloneConfig.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: standaloneConfig.appendingPathComponent("projects/\(encoded)"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: escapeConfig.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside.appendingPathComponent("projects/\(encoded)"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: escapeConfig.appendingPathComponent("projects"),
                                                   withDestinationURL: outside.appendingPathComponent("projects"))
        try FileManager.default.createDirectory(at: outside.appendingPathComponent("sessions"), withIntermediateDirectories: true)

        func writeSession(dir: URL, pid: Int, sessionID: String) throws {
            let record = try JSONSerialization.data(withJSONObject: ["pid": pid, "sessionId": sessionID, "cwd": cwd, "status": "idle"])
            try record.write(to: dir.appendingPathComponent("sessions/\(pid).json"))
        }

        let gwSession = UUID().uuidString.lowercased()
        try writeSession(dir: gwConfig, pid: 5001, sessionID: gwSession)
        let gwTranscript = defaultClaude.appendingPathComponent("projects/\(encoded)/\(gwSession).jsonl")
        try Data("{}".utf8).write(to: gwTranscript)

        let standaloneSession = UUID().uuidString.lowercased()
        try writeSession(dir: standaloneConfig, pid: 5002, sessionID: standaloneSession)
        let standaloneTranscript = standaloneConfig.appendingPathComponent("projects/\(encoded)/\(standaloneSession).jsonl")
        try Data("{}".utf8).write(to: standaloneTranscript)

        let escapeSession = UUID().uuidString.lowercased()
        try writeSession(dir: escapeConfig, pid: 5003, sessionID: escapeSession)
        try Data("{}".utf8).write(to: outside.appendingPathComponent("projects/\(encoded)/\(escapeSession).jsonl"))

        let outsideSession = UUID().uuidString.lowercased()
        try writeSession(dir: outside, pid: 5004, sessionID: outsideSession)
        try Data("{}".utf8).write(to: outside.appendingPathComponent("projects/\(encoded)/\(outsideSession).jsonl"))

        let envByPID: [Int: String] = [
            5001: gwConfig.path,
            5002: standaloneConfig.path,
            5003: escapeConfig.path,
            5004: outside.path
        ]
        let registry = ClaudeProcessRegistry(home: home) { envByPID[$0] }
        let roots = [defaultClaude]

        let gwBinding = try #require(registry.binding(pid: 5001, cwd: cwd, roots: roots))
        #expect(gwBinding.sessionID == gwSession)
        #expect(gwBinding.transcript == gwTranscript.resolvingSymlinksInPath().standardizedFileURL.path)

        let standaloneBinding = try #require(registry.binding(pid: 5002, cwd: cwd, roots: roots))
        #expect(standaloneBinding.sessionID == standaloneSession)
        #expect(standaloneBinding.transcript == standaloneTranscript.resolvingSymlinksInPath().standardizedFileURL.path)

        // Symlinked `projects` escaping outside authorized roots and config dir must be denied.
        #expect(registry.binding(pid: 5003, cwd: cwd, roots: roots) == nil)
        // A CLAUDE_CONFIG_DIR outside home and roots must be denied.
        #expect(registry.binding(pid: 5004, cwd: cwd, roots: roots) == nil)
    }

    @Test func procArgs2ParserExtractsClaudeConfigDir() {
        var bytes: [UInt8] = []
        var argc: Int32 = 2
        withUnsafeBytes(of: &argc) { bytes.append(contentsOf: $0) }
        bytes.append(contentsOf: "/usr/local/bin/claude\0\0\0".utf8)
        bytes.append(contentsOf: "claude\0--chrome\0".utf8)
        bytes.append(contentsOf: "HOME=/Users/fixture\0CLAUDE_CONFIG_DIR=/Users/fixture/.claudegw\0TERM=xterm-256color\0".utf8)
        #expect(ClaudeProcessRegistry.parseClaudeConfigDirectory(fromProcArgs2: bytes) == "/Users/fixture/.claudegw")
    }
}
