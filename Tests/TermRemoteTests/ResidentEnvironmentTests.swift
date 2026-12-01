import Testing
@testable import TermRemoteMac

@Suite struct ResidentEnvironmentTests {
    /// The app was reopened from a Claude Code session in a Rex block, and the resident it
    /// launched inherited that session's config directory and terminal identity.
    @Test func openedFromClaudeCodeTheSessionsIdentityAndConfigDoNotReachTheResident() {
        let inherited = [
            "HOME": "/Users/fixture", "PATH": "/usr/bin:/bin",
            "CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli", "CLAUDE_CONFIG_DIR": "/Users/fixture/.claudegw",
            "REX_BLOCK": "block:1", "REX_SESSION": "session:1", "REX_SERVER": "unix:///rex.sock",
            "CMUX_WORKSPACE_ID": "w", "CMUX_SURFACE_ID": "s", "CODEX_HOME": "/Users/fixture/.codex-work",
        ]
        #expect(ResidentEnvironment.sanitized(inherited) == [
            "HOME": "/Users/fixture", "PATH": "/usr/bin:/bin", "CODEX_HOME": "/Users/fixture/.codex-work",
        ])
    }

    /// A config directory set for the whole login is the owner's choice and stays.
    @Test func aLoginWideClaudeConfigDirectoryIsKept() {
        let inherited = ["HOME": "/Users/fixture", "CLAUDE_CONFIG_DIR": "/Users/fixture/.claude-alt"]
        #expect(ResidentEnvironment.sanitized(inherited) == inherited)
    }
}
