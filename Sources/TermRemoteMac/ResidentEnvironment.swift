import Foundation

/// The environment the app hands to the resident Bridge it launches.
///
/// The app inherits the environment of whatever opened it. Opened from a
/// terminal, that includes the terminal's own identity (its Rex block, cmux
/// surface) and, inside a Claude Code session, that session's agent settings.
/// None of it describes the Bridge: a resident that inherited
/// `CLAUDE_CONFIG_DIR=~/.claudegw` read only that directory and hid every
/// conversation recorded under `~/.claude`.
public enum ResidentEnvironment {
    /// Variables that name the terminal or agent session the app was opened from.
    static let terminalIdentity: Set<String> = [
        "CLAUDECODE", "REX_BLOCK", "REX_SESSION", "REX_SERVER",
        "CMUX_WORKSPACE_ID", "CMUX_SURFACE_ID", "CMUX_PANEL_ID", "CMUX_TAB_ID",
    ]

    public static func sanitized(_ inherited: [String: String]) -> [String: String] {
        // Opened from inside Claude Code, the config directory is that session's
        // choice, not the owner's. A value set for the whole login stays.
        let fromClaudeCode = inherited["CLAUDECODE"] != nil
        return inherited.filter { key, _ in
            if terminalIdentity.contains(key) || key.hasPrefix("CLAUDE_CODE_") { return false }
            if fromClaudeCode && key == "CLAUDE_CONFIG_DIR" { return false }
            return true
        }
    }
}
