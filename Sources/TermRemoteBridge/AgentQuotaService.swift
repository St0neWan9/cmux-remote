import Foundation
import TermRemoteCore

/// Aggregates passive quota status for Claude Code, Antigravity, and Codex without ever
/// contacting a provider API or touching credentials.
public actor AgentQuotaService {
    public static let statusLineMarker = "# term-remote-quota"

    private let spool: QuotaSpool
    private let codex: CodexQuotaReader
    private let stateDirectory: URL
    private let home: URL
    private let executablePath: String?
    private let parser = QuotaStatusLineParser()
    private let installer = QuotaStatusLineInstaller()
    private var claudeScreenEntry: AgentQuotaEntry?
    private var cachedCodex: (entry: AgentQuotaEntry, at: Date)?
    private let codexCacheTTL: TimeInterval

    public init(stateDirectory: URL, home: URL, codexRoot: URL? = nil, codexCacheTTL: TimeInterval = 15, executablePath: String? = nil) {
        self.stateDirectory = stateDirectory.resolvingSymlinksInPath().standardizedFileURL
        self.spool = QuotaSpool(directory: stateDirectory.appendingPathComponent("quota", isDirectory: true))
        self.codex = CodexQuotaReader(home: home, codexRoot: codexRoot)
        self.home = home.resolvingSymlinksInPath().standardizedFileURL
        self.codexCacheTTL = codexCacheTTL
        self.executablePath = executablePath
    }

    /// Explicitly installs passive `statusLine` quota hooks for the requested agents (or all supported agents).
    public func installStatusLine(agents: [String]? = nil) throws -> AgentQuotaSnapshot {
        guard let executablePath, !executablePath.isEmpty else {
            throw BridgeError("quota_unavailable", "Helper executable path is unavailable.", status: 500)
        }
        let targets = agents ?? QuotaStatusLineInstaller.supportedAgents
        for agent in targets where QuotaStatusLineInstaller.supportedAgents.contains(agent) {
            _ = try installer.install(agent: agent, home: home, executable: executablePath, statePath: stateDirectory.path)
        }
        return snapshot()
    }

    /// Reversibly removes passive `statusLine` quota hooks for the requested agents (or all supported agents).
    public func removeStatusLine(agents: [String]? = nil) throws -> AgentQuotaSnapshot {
        let targets = agents ?? QuotaStatusLineInstaller.supportedAgents
        for agent in targets where QuotaStatusLineInstaller.supportedAgents.contains(agent) {
            _ = try installer.remove(agent: agent, home: home)
        }
        return snapshot()
    }

    /// Passively observes Claude Code's terminal screen for inline quota warning banners.
    public func observeClaudeScreen(lines: [String], now: Date = Date()) {
        if let parsed = parser.parseClaudeScreenBanner(lines: lines, now: now) {
            claudeScreenEntry = parsed
        }
    }

    /// Returns a fresh host-wide quota snapshot across Claude Code, Antigravity, and Codex.
    public func snapshot(now: Date = Date()) -> AgentQuotaSnapshot {
        let claude = claudeEntry()
        let antigravity = antigravityEntry()
        let codexEntry = currentCodexEntry(now: now)
        return AgentQuotaSnapshot(agents: [claude, antigravity, codexEntry], collectedAt: now)
    }

    private func claudeEntry() -> AgentQuotaEntry {
        let installed = isStatusLineInstalled(at: home.appendingPathComponent(".claude/settings.json"))
        let spooled = spool.read(agent: "claude")
        let screen = claudeScreenEntry
        let chosen: AgentQuotaEntry?
        switch (spooled, screen) {
        case (let a?, let b?):
            chosen = (a.updatedAt ?? .distantPast) >= (b.updatedAt ?? .distantPast) ? a : b
        case (let a?, nil): chosen = a
        case (nil, let b?): chosen = b
        case (nil, nil): chosen = nil
        }
        if let chosen {
            return AgentQuotaEntry(
                agent: "claude",
                planTier: chosen.planTier,
                source: chosen.source,
                updatedAt: chosen.updatedAt,
                windows: chosen.windows,
                statuslineInstalled: installed
            )
        }
        return AgentQuotaEntry(
            agent: "claude",
            planTier: nil,
            source: "unavailable",
            updatedAt: nil,
            windows: [],
            statuslineInstalled: installed
        )
    }

    private func antigravityEntry() -> AgentQuotaEntry {
        let installed = isStatusLineInstalled(at: home.appendingPathComponent(".gemini/antigravity-cli/settings.json"))
        if let spooled = spool.read(agent: "antigravity") {
            return AgentQuotaEntry(
                agent: "antigravity",
                planTier: spooled.planTier,
                source: spooled.source,
                updatedAt: spooled.updatedAt,
                windows: spooled.windows,
                statuslineInstalled: installed
            )
        }
        return AgentQuotaEntry(
            agent: "antigravity",
            planTier: nil,
            source: "unavailable",
            updatedAt: nil,
            windows: [],
            statuslineInstalled: installed
        )
    }

    private func currentCodexEntry(now: Date) -> AgentQuotaEntry {
        if let cached = cachedCodex, now.timeIntervalSince(cached.at) < codexCacheTTL {
            return cached.entry
        }
        let fresh = codex.read()
        cachedCodex = (fresh, now)
        return fresh
    }

    private func isStatusLineInstalled(at settingsFile: URL) -> Bool {
        guard let values = try? settingsFile.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size <= 1_048_576,
              let text = try? String(contentsOf: settingsFile, encoding: .utf8) else { return false }
        return text.contains(Self.statusLineMarker)
    }
}
