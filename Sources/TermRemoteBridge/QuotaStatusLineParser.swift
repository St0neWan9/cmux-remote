import Foundation
import TermRemoteCore

/// Pure parser turning Claude Code and Antigravity official `statusLine` stdin payloads
/// (plus Claude's passive terminal warning banner) into sanitized ``AgentQuotaEntry`` snapshots.
public struct QuotaStatusLineParser: Sendable {
    public init() {}

    /// Parses a Claude Code or Antigravity `statusLine` JSON payload, returning `nil` when no quota fields are present.
    public func parseStatusLine(agent: String, data: Data, now: Date = Date()) -> AgentQuotaEntry? {
        guard data.count <= 262_144,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        switch agent {
        case "claude":
            return parseClaudeStatusLine(root, now: now)
        case "antigravity":
            return parseAntigravityStatusLine(root, now: now)
        default:
            return nil
        }
    }

    /// Parses Claude Code's `rate_limits` object (`five_hour`, `seven_day`, and any optional per-model weekly caps).
    private func parseClaudeStatusLine(_ root: [String: Any], now: Date) -> AgentQuotaEntry? {
        guard let limits = root["rate_limits"] as? [String: Any], !limits.isEmpty else { return nil }
        var windows: [AgentQuotaWindow] = []
        let orderedKeys = ["five_hour", "seven_day", "seven_day_sonnet", "seven_day_opus"]
        let extraKeys = limits.keys.filter { !orderedKeys.contains($0) }.sorted()

        for key in orderedKeys + extraKeys {
            guard let bucket = limits[key] as? [String: Any] else { continue }
            guard let used = number(bucket["used_percentage"]) ?? number(bucket["utilization"]) else { continue }
            let clampedUsed = min(100, max(0, used))
            let remaining = min(100, max(0, 100 - clampedUsed))
            let resetsAt = parseDate(bucket["resets_at"])
            let (scope, label, model, minutes) = classifyClaudeBucket(key)
            windows.append(AgentQuotaWindow(
                id: "claude:\(key)",
                label: label,
                scope: scope,
                model: model,
                windowMinutes: minutes,
                remainingPercent: remaining,
                usedPercent: clampedUsed,
                resetsAt: resetsAt
            ))
        }
        guard !windows.isEmpty else { return nil }
        return AgentQuotaEntry(
            agent: "claude",
            planTier: nil,
            source: "statusline",
            updatedAt: now,
            windows: windows,
            statuslineInstalled: true
        )
    }

    /// Parses Antigravity's `quota` bucket map and `plan_tier` from its `statusLine` JSON payload.
    private func parseAntigravityStatusLine(_ root: [String: Any], now: Date) -> AgentQuotaEntry? {
        guard let quota = root["quota"] as? [String: Any], !quota.isEmpty else { return nil }
        var windows: [AgentQuotaWindow] = []
        for key in quota.keys.sorted() {
            guard let bucket = quota[key] as? [String: Any] else { continue }
            let disabled = bucket["disabled"] as? Bool
            let fraction = number(bucket["remaining_fraction"])
            let remainingAmount = number(bucket["remaining_amount"])
            guard fraction != nil || remainingAmount != nil else { continue }
            let remainingPercent = fraction.map { min(100, max(0, $0 * 100)) }
            let usedPercent = remainingPercent.map { min(100, max(0, 100 - $0)) }
            let resetsAt: Date? = parseDate(bucket["reset_time"])
                ?? number(bucket["reset_in_seconds"]).map { seconds in
                    now.addingTimeInterval(max(0, seconds))
                }
            let (scope, label, model, minutes) = classifyAntigravityBucket(key, resetInSeconds: number(bucket["reset_in_seconds"]))
            windows.append(AgentQuotaWindow(
                id: "antigravity:\(key)",
                label: label,
                scope: scope,
                model: model,
                windowMinutes: minutes,
                remainingPercent: remainingPercent,
                usedPercent: usedPercent,
                remainingAmount: remainingAmount,
                resetsAt: resetsAt,
                disabled: disabled
            ))
        }
        guard !windows.isEmpty else { return nil }
        windows.sort(by: Self.windowOrder)
        let tier = (root["plan_tier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return AgentQuotaEntry(
            agent: "antigravity",
            planTier: tier?.isEmpty == false ? String(tier!.prefix(64)) : nil,
            source: "statusline",
            updatedAt: now,
            windows: windows,
            statuslineInstalled: true
        )
    }

    /// Passively extracts Claude Code's built-in warning banner when visible on screen, e.g.
    /// `You've used 90% of your 5-hour limit · resets 12:40am (Asia/Tokyo)`.
    public func parseClaudeScreenBanner(lines: [String], now: Date = Date(), timeZone: TimeZone = .current) -> AgentQuotaEntry? {
        for raw in lines.suffix(24).reversed() {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.lowercased().contains("you've used"), line.contains("%") else { continue }
            guard let pctMatch = Self.firstCapture(#"used\s+(\d+(?:\.\d+)?)%\s+of\s+your\s+([A-Za-z0-9\- ]+?)\s+limit"#, in: line),
                  pctMatch.count >= 2,
                  let used = Double(pctMatch[0]) else { continue }
            let kindRaw = pctMatch[1].lowercased()
            let scope: String
            let label: String
            let minutes: Int?
            if kindRaw.contains("5-hour") || kindRaw.contains("5 hour") || kindRaw.contains("session") {
                scope = "five_hour"; label = "5h"; minutes = 300
            } else if kindRaw.contains("week") || kindRaw.contains("7-day") || kindRaw.contains("7 day") {
                scope = "weekly"; label = "7d"; minutes = 10_080
            } else {
                scope = "other"; label = pctMatch[1]; minutes = nil
            }
            let resetsAt = parseBannerResetTime(in: line, now: now, timeZone: timeZone)
            let clampedUsed = min(100, max(0, used))
            let window = AgentQuotaWindow(
                id: "claude:screen:\(scope)",
                label: label,
                scope: scope,
                windowMinutes: minutes,
                remainingPercent: min(100, max(0, 100 - clampedUsed)),
                usedPercent: clampedUsed,
                resetsAt: resetsAt
            )
            return AgentQuotaEntry(
                agent: "claude",
                planTier: nil,
                source: "screen",
                updatedAt: now,
                windows: [window],
                statuslineInstalled: nil
            )
        }
        return nil
    }

    private func classifyClaudeBucket(_ key: String) -> (scope: String, label: String, model: String?, minutes: Int?) {
        switch key {
        case "five_hour": return ("five_hour", "5h", nil, 300)
        case "seven_day": return ("weekly", "7d", nil, 10_080)
        case "seven_day_sonnet": return ("model", "Sonnet 7d", "Sonnet", 10_080)
        case "seven_day_opus": return ("model", "Opus 7d", "Opus", 10_080)
        default:
            let lower = key.lowercased()
            if lower.contains("five_hour") || lower.contains("5h") { return ("five_hour", key, nil, 300) }
            if lower.contains("seven_day") || lower.contains("week") {
                let model = lower
                    .replacingOccurrences(of: "seven_day_", with: "")
                    .replacingOccurrences(of: "weekly_", with: "")
                let displayModel = model == lower || model.isEmpty ? nil : model.capitalized
                return (displayModel != nil ? "model" : "weekly", displayModel.map { "\($0) 7d" } ?? "7d", displayModel, 10_080)
            }
            return ("other", key, nil, nil)
        }
    }

    private func classifyAntigravityBucket(_ key: String, resetInSeconds: Double?) -> (scope: String, label: String, model: String?, minutes: Int?) {
        let lower = key.lowercased()
        let isWeekly = lower.contains("week") || lower.contains("7d") || lower.contains("seven")
        let isFiveHour = lower.contains("5h") || lower.contains("5-hour") || lower.contains("five_hour") || lower.contains("five-hour") || lower.contains("session")
        let isCredit = lower.contains("credit")

        let cleanedModel = key
            .replacingOccurrences(of: #"(?i)[-_]?(weekly|week|7d|five[-_]?hour|5[-_]?h(?:our)?|session|quota|limit)$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let model: String? = cleanedModel.isEmpty ? nil : Self.titleCaseModel(cleanedModel)

        if isCredit {
            return ("credits", model ?? "Credits", model, nil)
        }
        if isFiveHour {
            return ("five_hour", model.map { "\($0) 5h" } ?? "5h", model, 300)
        }
        if isWeekly {
            return ("weekly", model.map { "\($0) 7d" } ?? "7d", model, 10_080)
        }
        if let seconds = resetInSeconds, seconds > 0 {
            if seconds <= 18_600 {
                return ("five_hour", model.map { "\($0) 5h" } ?? key, model, 300)
            }
            if seconds >= 86_400 {
                return ("weekly", model.map { "\($0) 7d" } ?? key, model, 10_080)
            }
        }
        return (model != nil ? "model" : "other", model ?? key, model, nil)
    }

    private static func titleCaseModel(_ raw: String) -> String {
        raw.split(separator: " ").map { word in
            let s = String(word)
            if ["gpt", "ai", "pro"].contains(s.lowercased()) { return s.uppercased() }
            return s.prefix(1).uppercased() + s.dropFirst()
        }.joined(separator: " ")
    }

    static func windowOrder(_ lhs: AgentQuotaWindow, _ rhs: AgentQuotaWindow) -> Bool {
        let rank: (String) -> Int = { scope in
            switch scope {
            case "five_hour": return 0
            case "weekly": return 1
            case "model": return 2
            case "credits": return 3
            default: return 4
            }
        }
        let l = rank(lhs.scope), r = rank(rhs.scope)
        if l != r { return l < r }
        return lhs.id < rhs.id
    }

    private func number(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private func parseDate(_ raw: Any?) -> Date? {
        if let seconds = number(raw), seconds > 1_000_000_000 {
            return Date(timeIntervalSince1970: seconds)
        }
        guard let text = raw as? String, !text.isEmpty else { return nil }
        if let withFrac = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            return withFrac
        }
        return try? Date(text, strategy: .iso8601)
    }

    /// Parses `"resets 12:40am"` or `"resets 3pm"` from Claude's inline warning banner into the next matching local date.
    private func parseBannerResetTime(in line: String, now: Date, timeZone: TimeZone) -> Date? {
        guard let parts = Self.firstCapture(#"resets\s+(\d{1,2})(?::(\d{2}))?\s*(am|pm)"#, in: line.lowercased()),
              parts.count >= 3,
              var hour = Int(parts[0]), (1...12).contains(hour) else { return nil }
        let minute = Int(parts[1]) ?? 0
        guard (0...59).contains(minute) else { return nil }
        let meridiem = parts[2]
        if meridiem == "am" { if hour == 12 { hour = 0 } }
        else { if hour != 12 { hour += 12 } }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var comps = calendar.dateComponents([.year, .month, .day], from: now)
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        guard let candidate = calendar.date(from: comps) else { return nil }
        if candidate > now { return candidate }
        return calendar.date(byAdding: .day, value: 1, to: candidate)
    }

    private static func firstCapture(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<match.numberOfRanges).map { idx in
            let r = match.range(at: idx)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }
}
