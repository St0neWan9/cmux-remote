import Foundation
import TermRemoteCore

/// Passively reads Codex CLI's own recorded `rate_limits` snapshots from `~/.codex/sessions/*/*/*/*.jsonl`.
///
/// Bounded to the newest session files and tail bytes so quota reads stay fast and never block the Bridge.
public struct CodexQuotaReader: Sendable {
    private static let maxFiles = 20
    private static let maxTailBytes = 262_144
    private let codexRoot: URL

    public init(home: URL, codexRoot: URL? = nil) {
        self.codexRoot = (codexRoot ?? home.appendingPathComponent(".codex", isDirectory: true))
            .resolvingSymlinksInPath().standardizedFileURL
    }

    public func read() -> AgentQuotaEntry {
        let sessionsRoot = codexRoot.appendingPathComponent("sessions", isDirectory: true)
        let files = newestSessionFiles(under: sessionsRoot, limit: Self.maxFiles)
        var latestByLimit: [String: (timestamp: Date, payload: [String: Any])] = [:]

        for file in files {
            for line in tailLines(of: file, maxBytes: Self.maxTailBytes) {
                guard line.contains("\"rate_limits\"") else { continue }
                guard let data = line.data(using: .utf8),
                      let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let payload = root["payload"] as? [String: Any],
                      let limits = payload["rate_limits"] as? [String: Any] else { continue }
                let limitID = (limits["limit_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "codex"
                let stamp = parseISO(root["timestamp"] as? String)
                    ?? ((try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
                if let previous = latestByLimit[limitID], previous.timestamp >= stamp { continue }
                latestByLimit[limitID] = (stamp, limits)
            }
        }

        guard !latestByLimit.isEmpty else {
            return AgentQuotaEntry(agent: "codex", planTier: nil, source: "unavailable", updatedAt: nil, windows: [])
        }

        var windows: [AgentQuotaWindow] = []
        var newestUpdate: Date?
        var planTier: String?
        var addedCredits = false

        for limitID in latestByLimit.keys.sorted(by: { lhs, rhs in
            if lhs == "codex" { return true }
            if rhs == "codex" { return false }
            return lhs < rhs
        }) {
            guard let item = latestByLimit[limitID] else { continue }
            if newestUpdate == nil || item.timestamp > newestUpdate! { newestUpdate = item.timestamp }
            if planTier == nil, let rawPlan = item.payload["plan_type"] as? String, !rawPlan.isEmpty {
                planTier = rawPlan.capitalized
            }
            let limitName = (item.payload["limit_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let modelLabel: String? = (limitID == "codex" && (limitName == nil || limitName?.isEmpty == true))
                ? nil
                : (limitName?.isEmpty == false ? limitName : limitID)

            for slot in ["primary", "secondary"] {
                guard let bucket = item.payload[slot] as? [String: Any],
                      let used = number(bucket["used_percent"]) else { continue }
                let clampedUsed = min(100, max(0, used))
                let remaining = min(100, max(0, 100 - clampedUsed))
                let minutes = (bucket["window_minutes"] as? NSNumber)?.intValue
                let resetsAt = number(bucket["resets_at"]).map { Date(timeIntervalSince1970: $0) }
                let (scope, windowTag) = classifyWindow(minutes: minutes, slot: slot, model: modelLabel)
                let label = modelLabel.map { "\($0) \(windowTag)" } ?? windowTag
                windows.append(AgentQuotaWindow(
                    id: "codex:\(limitID):\(slot)",
                    label: label,
                    scope: scope,
                    model: modelLabel,
                    windowMinutes: minutes,
                    remainingPercent: remaining,
                    usedPercent: clampedUsed,
                    resetsAt: resetsAt
                ))
            }

            if !addedCredits, let credits = item.payload["credits"] as? [String: Any],
               credits["has_credits"] as? Bool == true,
               credits["unlimited"] as? Bool != true,
               let balance = number(credits["balance"]), balance >= 0 {
                addedCredits = true
                windows.append(AgentQuotaWindow(
                    id: "codex:credits",
                    label: "Credits",
                    scope: "credits",
                    remainingAmount: balance
                ))
            }
        }

        windows.sort(by: QuotaStatusLineParser.windowOrder)
        return AgentQuotaEntry(
            agent: "codex",
            planTier: planTier,
            source: "transcript",
            updatedAt: newestUpdate,
            windows: windows
        )
    }

    private func classifyWindow(minutes: Int?, slot: String, model: String?) -> (scope: String, tag: String) {
        if let minutes {
            if minutes <= 360 {
                return (model != nil ? "model" : "five_hour", "\(max(1, minutes / 60))h")
            }
            if minutes >= 1_440 {
                let days = max(1, minutes / 1_440)
                return (model != nil ? "model" : "weekly", "\(days)d")
            }
            return (model != nil ? "model" : "other", "\(minutes)m")
        }
        return (model != nil ? "model" : (slot == "primary" ? "five_hour" : "weekly"), slot == "primary" ? "5h" : "7d")
    }

    private func newestSessionFiles(under root: URL, limit: Int) -> [URL] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        var candidates: [(url: URL, modified: Date)] = []
        let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        var scanned = 0
        while let item = enumerator.nextObject() as? URL {
            scanned += 1
            if scanned > 4_096 { break }
            guard item.pathExtension == "jsonl" else { continue }
            guard let values = try? item.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let resolved = item.resolvingSymlinksInPath().standardizedFileURL
            guard resolved.path.hasPrefix(canonicalRoot) else { continue }
            candidates.append((resolved, values.contentModificationDate ?? .distantPast))
        }
        candidates.sort { $0.modified > $1.modified }
        return candidates.prefix(limit).map(\.url)
    }

    private func tailLines(of file: URL, maxBytes: Int) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end > 0 else { return [] }
        let start = end > UInt64(maxBytes) ? end - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return [] }
        var text = String(decoding: data, as: UTF8.self)
        if start > 0, let firstNewline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: firstNewline)...])
        }
        return text.components(separatedBy: "\n")
    }

    private func number(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private func parseISO(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        if let withFrac = try? Date(raw, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            return withFrac
        }
        return try? Date(raw, strategy: .iso8601)
    }
}
