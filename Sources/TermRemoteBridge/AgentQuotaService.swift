import Foundation
import TermRemoteCore

/// Aggregates passive quota status for Claude Code, Antigravity, and Codex without ever
/// contacting a provider API or touching credentials.
public actor AgentQuotaService {
    public static let statusLineMarker = "# term-remote-quota"

    private let spool: QuotaSpool
    private let codex: CodexQuotaReader
    private let codexAppServer: CodexAppServerQuotaReader?
    private let claudeCache: ClaudeQuotaCacheReader
    private let stateDirectory: URL
    private let home: URL
    private let executablePath: String?
    private let parser = QuotaStatusLineParser()
    private let installer = QuotaStatusLineInstaller()
    private let merger = QuotaWindowMerger()
    private var claudeScreenEntry: AgentQuotaEntry?
    private var cachedCodex: (entry: AgentQuotaEntry, at: Date)?
    private var lastLiveCodex: (entry: AgentQuotaEntry, at: Date)?
    private var cachedClaudeFile: (snapshot: ClaudeQuotaCacheReader.Snapshot?, at: Date)?
    private let cacheTTL: TimeInterval
    private let codexLiveTTL: TimeInterval

    public init(stateDirectory: URL, home: URL, codexRoot: URL? = nil, claudeConfigFile: URL? = nil, codexAppServer: CodexAppServerQuotaReader? = nil, codexCacheTTL: TimeInterval = 15, codexLiveTTL: TimeInterval = 120, executablePath: String? = nil) {
        self.stateDirectory = stateDirectory.resolvingSymlinksInPath().standardizedFileURL
        self.spool = QuotaSpool(directory: stateDirectory.appendingPathComponent("quota", isDirectory: true))
        self.codex = CodexQuotaReader(home: home, codexRoot: codexRoot)
        self.codexAppServer = codexAppServer
        self.claudeCache = ClaudeQuotaCacheReader(home: home, configFile: claudeConfigFile)
        self.home = home.resolvingSymlinksInPath().standardizedFileURL
        self.cacheTTL = codexCacheTTL
        self.codexLiveTTL = codexLiveTTL
        self.executablePath = executablePath
    }

    /// Explicitly installs passive `statusLine` quota hooks for the requested agents (or all supported agents).
    public func installStatusLine(agents: [String]? = nil) async throws -> AgentQuotaSnapshot {
        guard let executablePath, !executablePath.isEmpty else {
            throw BridgeError("quota_unavailable", "Helper executable path is unavailable.", status: 500)
        }
        let targets = agents ?? QuotaStatusLineInstaller.supportedAgents
        for agent in targets where QuotaStatusLineInstaller.supportedAgents.contains(agent) {
            _ = try installer.install(agent: agent, home: home, executable: executablePath, statePath: stateDirectory.path)
        }
        return await snapshot()
    }

    /// Reversibly removes passive `statusLine` quota hooks for the requested agents (or all supported agents).
    public func removeStatusLine(agents: [String]? = nil) async throws -> AgentQuotaSnapshot {
        let targets = agents ?? QuotaStatusLineInstaller.supportedAgents
        for agent in targets where QuotaStatusLineInstaller.supportedAgents.contains(agent) {
            _ = try installer.remove(agent: agent, home: home)
        }
        return await snapshot()
    }

    /// Passively observes Claude Code's terminal screen for inline quota warning banners.
    public func observeClaudeScreen(lines: [String], now: Date = Date()) {
        if let parsed = parser.parseClaudeScreenBanner(lines: lines, now: now) {
            claudeScreenEntry = parsed
        }
    }

    /// Returns a host-wide quota snapshot across Claude Code, Antigravity, and Codex.
    public func snapshot(now: Date = Date(), forceRefresh: Bool = false) async -> AgentQuotaSnapshot {
        let claude = claudeEntry(now: now, forceRefresh: forceRefresh)
        let antigravity = antigravityEntry(now: now)
        let codexEntry = await currentCodexEntry(now: now, forceRefresh: forceRefresh)
        return AgentQuotaSnapshot(agents: [claude, antigravity, codexEntry], collectedAt: now)
    }

    private func claudeEntry(now: Date, forceRefresh: Bool) -> AgentQuotaEntry {
        let installed = isStatusLineInstalled(at: home.appendingPathComponent(".claude/settings.json"))
        let spooled = spool.read(agent: "claude")
        let spooledMeta = spool.readMeta(agent: "claude")
        let screen = claudeScreenEntry
        let cached = currentClaudeCache(now: now, forceRefresh: forceRefresh)
        let spoolLeads = spooled != nil && (spooled?.updatedAt ?? .distantPast) >= (cached?.updatedAt ?? .distantPast)
        // If the newest statusLine tick is an API session, its empty window list is the answer for
        // this session, so the account-level subscription snapshot must not be merged back in.
        let apiLeads = spoolLeads && spooled?.billing == "api"
        let planTier = apiLeads ? nil : (spooled?.planTier ?? cached?.planTier)

        // Merge baseline cached utilization (plan tier + 5h/7d + Fable/scoped limits) with live
        // statusLine & screen ticks. `~/.claude.json` (`cachedUsageUtilization.fetchedAtMs`) is a
        // direct server-side API fetch (e.g. from `/usage`), so when it is strictly newer than the
        // last time a spooled window actually changed, it supersedes older high-water readings
        // (such as after applying a Claude quota reset card). Conversely, a verified live reset in
        // the spool (`windowResetAt`) supersedes an older pre-reset `~/.claude.json`.
        var merged: [String: (window: AgentQuotaWindow, updatedAt: Date)] = [:]
        let cachedStamp = cached?.updatedAt ?? .distantPast
        if let cached, !apiLeads {
            for w in cached.windows {
                let key = merger.canonicalKey(for: w, agent: "claude")
                merged[key] = (w, cachedStamp)
            }
        }
        var freshStatusLineKeys = Set<String>()
        var cacheSupersededSpool = false
        if let spooled {
            let entryStamp = spooled.updatedAt ?? .distantPast
            let isFreshSpool = now.timeIntervalSince(entryStamp) < 600
            for w in spooled.windows {
                let key = merger.canonicalKey(for: w, agent: "claude")
                if isFreshSpool { freshStatusLineKeys.insert(key) }
                let windowChangedStamp = spooledMeta?.windowChangedAt[key] ?? entryStamp
                let windowResetAt = spooledMeta?.windowResetAt[key]
                if let existing = merged[key] {
                    let existingExpired = existing.window.resetsAt.map { $0 <= now && $0.timeIntervalSince1970 > 86_400 } ?? false
                    let incomingActive = w.resetsAt.map { $0 > now } ?? false
                    let existingActive = existing.window.resetsAt.map { $0 > now } ?? false
                    let incomingExpired = w.resetsAt.map { $0 <= now && $0.timeIntervalSince1970 > 86_400 } ?? false

                    if cached != nil && !apiLeads && cachedStamp > windowChangedStamp.addingTimeInterval(5) && !(incomingActive && existingExpired) {
                        // Direct `/usage` fetch is strictly fresher than when this spooled bucket last changed.
                        merged[key] = existing
                        cacheSupersededSpool = true
                    } else if let windowResetAt, windowResetAt > cachedStamp, !(existingActive && incomingExpired) {
                        // Verified live downward reset in statusLine supersedes older `~/.claude.json`.
                        merged[key] = (w, windowChangedStamp)
                    } else {
                        merged[key] = merger.choose(existing: existing.window, existingUpdatedAt: existing.updatedAt,
                                                    incoming: w, incomingUpdatedAt: windowChangedStamp, now: now)
                    }
                } else {
                    merged[key] = (w, windowChangedStamp)
                }
            }
        }
        if let screen, !apiLeads {
            let stamp = screen.updatedAt ?? .distantPast
            for w in screen.windows {
                let key = merger.canonicalKey(for: w, agent: "claude")
                // Structured statusLine JSON carries exact percentages and epoch reset timestamps.
                // A terminal banner only carries 12-hour clock text and can linger in scrollback across
                // turns, so when fresh statusLine data exists for this bucket, never let a stale banner
                // override it.
                if freshStatusLineKeys.contains(key) { continue }
                if let existing = merged[key] {
                    merged[key] = merger.choose(existing: existing.window, existingUpdatedAt: existing.updatedAt,
                                                incoming: w, incomingUpdatedAt: stamp, now: now)
                } else {
                    merged[key] = (w, stamp)
                }
            }
        }

        // If a rolling window's reset timestamp has already passed (`resetsAt <= now`), it has reset to 100% remaining.
        let windows = merged.values.map { item -> AgentQuotaWindow in
            let w = item.window
            if let resetsAt = w.resetsAt, resetsAt <= now, w.remainingPercent != nil {
                return AgentQuotaWindow(
                    id: w.id,
                    label: w.label,
                    scope: w.scope,
                    model: w.model,
                    windowMinutes: w.windowMinutes,
                    remainingPercent: 100,
                    usedPercent: 0,
                    remainingAmount: w.remainingAmount,
                    resetsAt: nil,
                    disabled: w.disabled
                )
            }
            return w
        }.sorted(by: QuotaStatusLineParser.windowOrder)

        let source: String
        let newestUpdate: Date?
        if cacheSupersededSpool, let cached {
            source = spooled?.source ?? "transcript"
            newestUpdate = max(spooled?.updatedAt ?? .distantPast, cached.updatedAt ?? .distantPast)
        } else if let spooled, (spooled.updatedAt ?? .distantPast) >= (cached?.updatedAt ?? .distantPast) {
            source = spooled.source
            newestUpdate = spooled.updatedAt
        } else if let screen, !apiLeads, freshStatusLineKeys.isEmpty,
                  (screen.updatedAt ?? .distantPast) >= (cached?.updatedAt ?? .distantPast) {
            source = screen.source
            newestUpdate = screen.updatedAt
        } else if let cached, !cached.windows.isEmpty {
            source = "transcript"
            newestUpdate = cached.updatedAt
        } else {
            source = "unavailable"
            newestUpdate = nil
        }

        return AgentQuotaEntry(
            agent: "claude",
            planTier: planTier,
            source: source,
            updatedAt: newestUpdate,
            windows: windows,
            statuslineInstalled: installed,
            billing: spoolLeads ? spooled?.billing : nil
        )
    }

    private func antigravityEntry(now: Date) -> AgentQuotaEntry {
        let installed = isStatusLineInstalled(at: home.appendingPathComponent(".gemini/antigravity-cli/settings.json"))
        if let spooled = spool.read(agent: "antigravity") {
            let normalized = spooled.windows.map { sanitizeAntigravityWindow($0, now: now) }
                .sorted(by: QuotaStatusLineParser.windowOrder)
            return AgentQuotaEntry(
                agent: "antigravity",
                planTier: spooled.planTier,
                source: spooled.source,
                updatedAt: spooled.updatedAt,
                windows: normalized,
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

    private func sanitizeAntigravityWindow(_ window: AgentQuotaWindow, now: Date) -> AgentQuotaWindow {
        let model: String? = window.model.map { m in
            m.lowercased() == "3p" ? "Third-Party" : m
        }
        let label: String
        if window.label.lowercased().hasPrefix("3p ") {
            label = "Third-Party " + window.label.dropFirst(3)
        } else if window.label.lowercased() == "3p" {
            label = "Third-Party"
        } else {
            label = window.label
        }
        let validReset = window.resetsAt.flatMap { $0.timeIntervalSince1970 > 86_400 ? $0 : nil }
        if let validReset, validReset <= now, window.remainingPercent != nil {
            return AgentQuotaWindow(
                id: window.id,
                label: label,
                scope: window.scope,
                model: model,
                windowMinutes: window.windowMinutes,
                remainingPercent: 100,
                usedPercent: 0,
                remainingAmount: window.remainingAmount,
                resetsAt: nil,
                disabled: window.disabled
            )
        }
        return AgentQuotaWindow(
            id: window.id,
            label: label,
            scope: window.scope,
            model: model,
            windowMinutes: window.windowMinutes,
            remainingPercent: window.remainingPercent,
            usedPercent: window.usedPercent,
            remainingAmount: window.remainingAmount,
            resetsAt: validReset,
            disabled: window.disabled
        )
    }

    private func currentClaudeCache(now: Date, forceRefresh: Bool) -> ClaudeQuotaCacheReader.Snapshot? {
        if !forceRefresh, let cached = cachedClaudeFile, now.timeIntervalSince(cached.at) < cacheTTL {
            return cached.snapshot
        }
        let fresh = claudeCache.read()
        cachedClaudeFile = (fresh, now)
        return fresh
    }

    private func currentCodexEntry(now: Date, forceRefresh: Bool) async -> AgentQuotaEntry {
        if !forceRefresh, let cached = cachedCodex {
            let ttl = cached.entry.source == "app_server" ? codexLiveTTL : cacheTTL
            if now.timeIntervalSince(cached.at) < ttl {
                return cached.entry
            }
        }
        if let codexAppServer, let live = await codexAppServer.read(now: now) {
            lastLiveCodex = (live, now)
            cachedCodex = (live, now)
            return live
        }
        let raw = codex.read(now: now)
        // If `codex app-server` transiently timed out, merge with the recent live reading instead of
        // letting older transcript files (often with expired reset timestamps) flip Codex back to 100%.
        let base: AgentQuotaEntry
        if let recentLive = lastLiveCodex, now.timeIntervalSince(recentLive.at) < 900 {
            base = raw.windows.isEmpty ? recentLive.entry : merger.merge(existing: recentLive.entry, incoming: raw, now: now)
        } else {
            base = raw
        }
        let normalizedWindows = base.windows.map { w -> AgentQuotaWindow in
            if let resetsAt = w.resetsAt, resetsAt <= now, w.remainingPercent != nil {
                return AgentQuotaWindow(
                    id: w.id,
                    label: w.label,
                    scope: w.scope,
                    model: w.model,
                    windowMinutes: w.windowMinutes,
                    remainingPercent: 100,
                    usedPercent: 0,
                    remainingAmount: w.remainingAmount,
                    resetsAt: nil,
                    disabled: w.disabled
                )
            }
            return w
        }.sorted(by: QuotaStatusLineParser.windowOrder)
        let fresh = AgentQuotaEntry(
            agent: base.agent,
            planTier: base.planTier,
            source: base.source,
            updatedAt: base.updatedAt,
            windows: normalizedWindows,
            statuslineInstalled: base.statuslineInstalled
        )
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
