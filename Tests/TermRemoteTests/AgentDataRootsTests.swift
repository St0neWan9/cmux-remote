import Foundation
import Testing
@testable import TermRemoteBridge

@Suite struct AgentDataRootsTests {
    /// The Bridge inherited `CLAUDE_CONFIG_DIR=~/.claudegw` from the Claude Code session that
    /// relaunched it. It then read only that directory, and every Rex conversation recorded under
    /// `~/.claude` vanished from the phone except one.
    @Test func aConfiguredClaudeDirectoryDoesNotHideConversationsUnderTheDefault() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: home) }
        let pid = 5151, session = UUID().uuidString, cwd = "/Users/fixture/project"
        let sessions = home.appendingPathComponent(".claude/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["pid": pid, "sessionId": session, "cwd": cwd, "status": "idle"])
            .write(to: sessions.appendingPathComponent("\(pid).json"))
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claudegw"), withIntermediateDirectories: true)
        // The agent process itself names no config directory: it uses ~/.claude.
        let registry = ClaudeProcessRegistry(home: home) { _ in nil }
        let transcript = URL(fileURLWithPath: registry.transcriptPath(cwd: cwd, sessionID: session))
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: transcript.path, contents: Data())

        let roots = AgentDataRoots(environment: ["CLAUDE_CONFIG_DIR": home.appendingPathComponent(".claudegw").path], home: home)
        #expect(roots.claude.path == home.appendingPathComponent(".claudegw").path)
        #expect(roots.claudeRoots.map(\.path) == [home.appendingPathComponent(".claude").path, home.appendingPathComponent(".claudegw").path])
        let binding = try #require(registry.binding(pid: pid, cwd: cwd, roots: roots.transcriptRoots))
        #expect(binding.sessionID == session)
        // The old roots, with the configured directory in place of the default, rejected it.
        #expect(registry.binding(pid: pid, cwd: cwd, roots: [home.appendingPathComponent(".claudegw")]) == nil)
    }

    @Test func withoutConfigurationTheDefaultsAreUsedOnce() {
        let home = URL(fileURLWithPath: "/Users/fixture")
        let roots = AgentDataRoots(environment: [:], home: home)
        #expect(roots.claude.path == "/Users/fixture/.claude")
        #expect(roots.transcriptRoots.map(\.path) == ["/Users/fixture/.claude", "/Users/fixture/.codex", "/Users/fixture/.gemini/antigravity-cli"])
        // Naming the default explicitly does not list it twice.
        #expect(AgentDataRoots(environment: ["CLAUDE_CONFIG_DIR": "/Users/fixture/.claude/"], home: home).claudeRoots.count == 1)
        // A relative or empty value is not a directory.
        #expect(AgentDataRoots(environment: ["CLAUDE_CONFIG_DIR": "relative", "CODEX_HOME": ""], home: home) == roots)
    }
}
