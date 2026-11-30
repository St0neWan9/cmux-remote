import Foundation
import Darwin
import TermRemoteCore

/// Queries the official local `codex app-server` JSON-RPC endpoint (`account/rateLimits/read`)
/// for real-time Codex quota without reading any credentials or calling provider APIs directly.
public struct CodexAppServerQuotaReader: Sendable {
    public typealias Query = @Sendable () async -> Data?

    private static let maxOutputBytes = 262_144
    private static let timeoutSeconds: TimeInterval = 6

    private let query: Query

    public init(executable: String? = nil, query: Query? = nil) {
        if let query {
            self.query = query
        } else {
            self.query = {
                await Self.runQuery(explicitExecutable: executable)
            }
        }
    }

    public func read(now: Date = Date()) async -> AgentQuotaEntry? {
        guard let data = await query() else { return nil }
        return parse(data: data, now: now)
    }

    /// Parses the JSON-RPC response from `account/rateLimits/read` into an ``AgentQuotaEntry``.
    public func parse(data: Data, now: Date = Date()) -> AgentQuotaEntry? {
        guard data.count <= Self.maxOutputBytes,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let result = root["result"] as? [String: Any] else {
            return nil
        }

        var entriesByID: [String: [String: Any]] = [:]
        if let byID = result["rateLimitsByLimitId"] as? [String: Any] {
            for (key, value) in byID {
                if let dict = value as? [String: Any] {
                    entriesByID[key] = dict
                }
            }
        }
        if entriesByID.isEmpty, let single = result["rateLimits"] as? [String: Any] {
            let id = (single["limitId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "codex"
            entriesByID[id] = single
        }
        guard !entriesByID.isEmpty else { return nil }

        var windows: [AgentQuotaWindow] = []
        var planTier: String?
        var addedCredits = false

        for limitID in entriesByID.keys.sorted(by: { lhs, rhs in
            if lhs == "codex" { return true }
            if rhs == "codex" { return false }
            return lhs < rhs
        }) {
            guard let item = entriesByID[limitID] else { continue }
            if planTier == nil, let rawPlan = item["planType"] as? String, !rawPlan.isEmpty {
                planTier = rawPlan.capitalized
            }
            let limitName = (item["limitName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let modelLabel: String? = (limitID == "codex" && (limitName == nil || limitName?.isEmpty == true))
                ? nil
                : (limitName?.isEmpty == false ? limitName : limitID)

            for slot in ["primary", "secondary"] {
                guard let bucket = item[slot] as? [String: Any],
                      let used = number(bucket["usedPercent"]) ?? number(bucket["used_percent"]) else { continue }
                let clampedUsed = min(100, max(0, used))
                let remaining = min(100, max(0, 100 - clampedUsed))
                let minutes = (bucket["windowDurationMins"] as? NSNumber)?.intValue
                    ?? (bucket["window_minutes"] as? NSNumber)?.intValue
                let resetsAt = (number(bucket["resetsAt"]) ?? number(bucket["resets_at"]))
                    .flatMap { $0 > 86_400 ? Date(timeIntervalSince1970: $0) : nil }
                let (scope, tag) = classifyWindow(minutes: minutes, slot: slot)
                let label = modelLabel.map { "\($0) \(tag)" } ?? tag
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

            if !addedCredits, let credits = item["credits"] as? [String: Any],
               credits["hasCredits"] as? Bool == true || credits["has_credits"] as? Bool == true,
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

        guard !windows.isEmpty else { return nil }
        windows.sort(by: QuotaStatusLineParser.windowOrder)
        return AgentQuotaEntry(
            agent: "codex",
            planTier: planTier,
            source: "app_server",
            updatedAt: now,
            windows: windows
        )
    }

    private func classifyWindow(minutes: Int?, slot: String) -> (scope: String, tag: String) {
        if let minutes {
            if minutes <= 360 { return ("five_hour", "\(max(1, minutes / 60))h") }
            if minutes >= 1_440 { return ("weekly", "\(max(1, minutes / 1_440))d") }
            return ("other", "\(minutes)m")
        }
        return (slot == "primary" ? "five_hour" : "weekly", slot == "primary" ? "5h" : "7d")
    }

    private func number(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func resolveExecutable(explicit: String?) -> String? {
        let fm = FileManager.default
        if let explicit, fm.isExecutableFile(atPath: explicit) { return explicit }
        let envPath = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = envPath.map { "\($0)/codex" } + [
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "\(home)/.local/bin/codex"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private static func runQuery(explicitExecutable: String?) async -> Data? {
        guard let codexPath = resolveExecutable(explicit: explicitExecutable) else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let result = runQueryBlocking(codexPath: codexPath)
                continuation.resume(returning: result)
            }
        }
    }

    private static func runQueryBlocking(codexPath: String) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: codexPath)
        process.arguments = ["app-server"]
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        defer {
            if process.isRunning {
                process.terminate()
                let stopDeadline = Date().addingTimeInterval(0.5)
                while process.isRunning && Date() < stopDeadline {
                    Thread.sleep(forTimeInterval: 0.02)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
        }

        let requests = """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"term-remote","version":"0.1"}}}
        {"jsonrpc":"2.0","method":"initialized","params":{}}
        {"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}
        """ + "\n"
        do {
            try stdinPipe.fileHandleForWriting.write(contentsOf: Data(requests.utf8))
        } catch {
            return nil
        }

        let fd = stdoutPipe.fileHandleForReading.fileDescriptor
        var buffer = Data()
        let deadline = Date().addingTimeInterval(Self.timeoutSeconds)

        while Date() < deadline && buffer.count < Self.maxOutputBytes {
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let remainingMs = max(50, Int32(min(250, deadline.timeIntervalSinceNow * 1000)))
            let ready = Darwin.poll(&pfd, 1, remainingMs)
            if ready > 0 && (pfd.revents & Int16(POLLIN)) != 0 {
                var chunk = [UInt8](repeating: 0, count: 8192)
                let n = Darwin.read(fd, &chunk, chunk.count)
                if n <= 0 { break }
                buffer.append(contentsOf: chunk[0..<n])
                if let match = extractResponse(id: 2, from: buffer) {
                    return match
                }
            } else if ready == 0 {
                if !process.isRunning { break }
            } else {
                break
            }
        }
        return extractResponse(id: 2, from: buffer)
    }

    private static func extractResponse(id targetID: Int, from buffer: Data) -> Data? {
        guard let text = String(data: buffer, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let lineData = trimmed.data(using: .utf8),
                  let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                  let id = obj["id"] as? Int, id == targetID,
                  obj["result"] != nil else { continue }
            return lineData
        }
        return nil
    }
}
