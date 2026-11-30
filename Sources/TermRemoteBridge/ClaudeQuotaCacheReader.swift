import Foundation
import TermRemoteCore

/// Passively reads Claude Code's non-secret local plan tier and cached usage utilization
/// from `~/.claude.json` (`oauthAccount` tier labels and `cachedUsageUtilization.utilization`).
///
/// Never reads credentials, tokens, emails, or account identifiers.
public struct ClaudeQuotaCacheReader: Sendable {
    private static let maxFileBytes = 8 * 1_048_576
    private let configFile: URL

    public init(home: URL, configFile: URL? = nil) {
        self.configFile = (configFile ?? home.appendingPathComponent(".claude.json"))
            .resolvingSymlinksInPath().standardizedFileURL
    }

    public struct Snapshot: Sendable {
        public let planTier: String?
        public let updatedAt: Date?
        public let windows: [AgentQuotaWindow]
    }

    public func read() -> Snapshot? {
        guard let values = try? configFile.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= Self.maxFileBytes,
              let data = try? Data(contentsOf: configFile),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }

        let planTier = extractPlanTier(from: root["oauthAccount"] as? [String: Any])
        guard let cached = root["cachedUsageUtilization"] as? [String: Any],
              let utilization = cached["utilization"] as? [String: Any] else {
            return planTier != nil ? Snapshot(planTier: planTier, updatedAt: nil, windows: []) : nil
        }

        let updatedAt: Date? = number(cached["fetchedAtMs"]).flatMap { ms in
            guard ms > 1_000_000_000_000 else { return nil }
            return Date(timeIntervalSince1970: ms / 1000.0)
        }

        var byID: [String: AgentQuotaWindow] = [:]

        // Prefer structured `limits` array (contains session 5h, weekly_all 7d, and scoped model limits like Fable).
        if let limits = utilization["limits"] as? [[String: Any]] {
            for item in limits {
                guard let used = number(item["percent"]) else { continue }
                let clampedUsed = min(100, max(0, used))
                let remaining = min(100, max(0, 100 - clampedUsed))
                let resetsAt = parseDate(item["resets_at"])
                let kind = (item["kind"] as? String)?.lowercased() ?? ""
                let group = (item["group"] as? String)?.lowercased() ?? ""
                let scopeObj = item["scope"] as? [String: Any]
                let modelObj = scopeObj?["model"] as? [String: Any]
                let rawModel = (modelObj?["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let model = rawModel?.isEmpty == false ? rawModel : nil
                let rawSurface = (scopeObj?["surface"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let surface = rawSurface?.isEmpty == false ? rawSurface : nil

                let isSession = kind.contains("session") || group == "session"
                let isWeekly = kind.contains("week") || group == "weekly"

                let id: String
                let scope: String
                let label: String
                let minutes: Int?
                let resolvedModel = model ?? surface?.capitalized

                if let resolvedModel {
                    let slug = resolvedModel.lowercased().replacingOccurrences(of: " ", with: "_")
                    if isSession {
                        id = "claude:five_hour_\(slug)"
                        scope = "five_hour"
                        label = "\(resolvedModel) 5h"
                        minutes = 300
                    } else if isWeekly {
                        id = "claude:seven_day_\(slug)"
                        scope = "weekly"
                        label = "\(resolvedModel) 7d"
                        minutes = 10_080
                    } else {
                        id = "claude:scoped_\(slug)"
                        scope = "model"
                        label = resolvedModel
                        minutes = nil
                    }
                } else if isSession {
                    id = "claude:five_hour"
                    scope = "five_hour"
                    label = "5h"
                    minutes = 300
                } else if isWeekly {
                    id = "claude:seven_day"
                    scope = "weekly"
                    label = "7d"
                    minutes = 10_080
                } else {
                    continue
                }

                byID[id] = AgentQuotaWindow(
                    id: id,
                    label: label,
                    scope: scope,
                    model: resolvedModel,
                    windowMinutes: minutes,
                    remainingPercent: remaining,
                    usedPercent: clampedUsed,
                    resetsAt: resetsAt
                )
            }
        }

        // Fill in any top-level utilization buckets not already captured from `limits`.
        let fallbackKeys: [(key: String, id: String, scope: String, label: String, model: String?, minutes: Int)] = [
            ("five_hour", "claude:five_hour", "five_hour", "5h", nil, 300),
            ("seven_day", "claude:seven_day", "weekly", "7d", nil, 10_080),
            ("seven_day_sonnet", "claude:seven_day_sonnet", "weekly", "Sonnet 7d", "Sonnet", 10_080),
            ("seven_day_opus", "claude:seven_day_opus", "weekly", "Opus 7d", "Opus", 10_080)
        ]
        for spec in fallbackKeys where byID[spec.id] == nil {
            guard let bucket = utilization[spec.key] as? [String: Any],
                  let used = number(bucket["utilization"]) ?? number(bucket["used_percentage"]) else { continue }
            let clampedUsed = min(100, max(0, used))
            let remaining = min(100, max(0, 100 - clampedUsed))
            byID[spec.id] = AgentQuotaWindow(
                id: spec.id,
                label: spec.label,
                scope: spec.scope,
                model: spec.model,
                windowMinutes: spec.minutes,
                remainingPercent: remaining,
                usedPercent: clampedUsed,
                resetsAt: parseDate(bucket["resets_at"])
            )
        }

        // Extra usage credits when explicitly enabled on the account.
        if let extra = utilization["extra_usage"] as? [String: Any],
           extra["is_enabled"] as? Bool == true {
            if let used = number(extra["utilization"]) {
                let clampedUsed = min(100, max(0, used))
                byID["claude:extra_usage"] = AgentQuotaWindow(
                    id: "claude:extra_usage",
                    label: "Extra Usage",
                    scope: "credits",
                    remainingPercent: min(100, max(0, 100 - clampedUsed)),
                    usedPercent: clampedUsed
                )
            } else if let limit = number(extra["monthly_limit"]), let usedCredits = number(extra["used_credits"]), limit > 0 {
                let remainingAmount = max(0, limit - usedCredits)
                let remainingPct = min(100, max(0, (remainingAmount / limit) * 100))
                byID["claude:extra_usage"] = AgentQuotaWindow(
                    id: "claude:extra_usage",
                    label: "Extra Usage",
                    scope: "credits",
                    remainingPercent: remainingPct,
                    usedPercent: 100 - remainingPct,
                    remainingAmount: remainingAmount
                )
            }
        }

        let windows = byID.values.sorted(by: QuotaStatusLineParser.windowOrder)
        return Snapshot(planTier: planTier, updatedAt: updatedAt, windows: windows)
    }

    private func extractPlanTier(from account: [String: Any]?) -> String? {
        guard let account else { return nil }
        let candidates = [
            account["organizationRateLimitTier"] as? String,
            account["userRateLimitTier"] as? String,
            account["seatTier"] as? String,
            account["organizationType"] as? String
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        for raw in candidates {
            if let formatted = Self.formatPlanTier(raw) {
                return formatted
            }
        }
        return nil
    }

    public static func formatPlanTier(_ raw: String) -> String? {
        let lower = raw.lowercased()
        if lower.contains("max_20x") || lower.contains("max 20x") { return "Max 20x" }
        if lower.contains("max_5x") || lower.contains("max 5x") { return "Max 5x" }
        if lower.contains("ultra") { return "Ultra" }
        if lower.contains("max") { return "Max" }
        if lower.contains("pro") { return "Pro" }
        if lower.contains("enterprise") { return "Enterprise" }
        if lower.contains("team") { return "Team" }
        return nil
    }

    private func number(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private func parseDate(_ raw: Any?) -> Date? {
        if let seconds = number(raw), seconds > 86_400 {
            return Date(timeIntervalSince1970: seconds)
        }
        guard let text = raw as? String, !text.isEmpty else { return nil }
        let parsed: Date?
        if let withFrac = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            parsed = withFrac
        } else {
            parsed = try? Date(text, strategy: .iso8601)
        }
        guard let parsed, parsed.timeIntervalSince1970 > 86_400 else { return nil }
        return parsed
    }
}
