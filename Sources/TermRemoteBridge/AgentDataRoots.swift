import Foundation

/// The agent data directories the Bridge reads conversations from.
///
/// `~/.claude` is always a Claude root. `CLAUDE_CONFIG_DIR` in the Bridge's own
/// environment adds a directory; it does not replace the default. The Bridge
/// once inherited `CLAUDE_CONFIG_DIR=~/.claudegw` from the Claude Code session
/// that relaunched it, treated that as the only Claude root, and dropped every
/// conversation recorded under `~/.claude` from the phone.
public struct AgentDataRoots: Sendable, Equatable {
    /// The directory the Bridge's own Claude lookups start from: the configured
    /// directory when one is set, otherwise `~/.claude`.
    public let claude: URL
    /// Every Claude root a transcript may live under, `~/.claude` first.
    public let claudeRoots: [URL]
    public let codex: URL
    public let antigravity: URL

    public init(environment: [String: String], home: URL) {
        let defaultClaude = home.appendingPathComponent(".claude")
        let configured = Self.directory(environment["CLAUDE_CONFIG_DIR"])
        claude = configured ?? defaultClaude
        var roots = [defaultClaude]
        if let configured,
           configured.standardizedFileURL.path != defaultClaude.standardizedFileURL.path {
            roots.append(configured)
        }
        claudeRoots = roots
        codex = Self.directory(environment["CODEX_HOME"]) ?? home.appendingPathComponent(".codex")
        antigravity = Self.directory(environment["ANTIGRAVITY_APP_DATA_DIR"])
            ?? home.appendingPathComponent(".gemini/antigravity-cli")
    }

    /// Every root a conversation transcript may be read from.
    public var transcriptRoots: [URL] { claudeRoots + [codex, antigravity] }

    /// Only an absolute path names a directory; an empty or relative value is ignored.
    private static func directory(_ raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.hasPrefix("/"), !raw.contains("\u{0}") else { return nil }
        return URL(fileURLWithPath: raw)
    }
}
