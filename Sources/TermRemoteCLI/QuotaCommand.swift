import Foundation
import TermRemoteCore
import TermRemoteBridge

/// Prints the current passively collected quota snapshot for Claude Code, Antigravity, and Codex.
struct QuotaCommand {
    func run(options: CLIOptions, state: BridgeState) async throws {
        let home = options.value("home").map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
        let service = AgentQuotaService(stateDirectory: state.directory, home: home, codexAppServer: CodexAppServerQuotaReader())
        let snapshot = await service.snapshot(forceRefresh: true)
        if options.value("format") == "json" {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            print(String(decoding: try encoder.encode(snapshot), as: UTF8.self))
            return
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        for entry in snapshot.agents {
            let tier = entry.planTier.map { " (\($0))" } ?? ""
            print("\(entry.agent)\(tier) [\(entry.source)]")
            if entry.windows.isEmpty {
                if entry.statuslineInstalled == false {
                    print("  not configured — run `term-remote hooks install --agent \(entry.agent)`")
                } else {
                    print("  no quota data observed yet")
                }
                continue
            }
            for window in entry.windows {
                var parts: [String] = []
                if let remaining = window.remainingPercent {
                    parts.append("\(Int(remaining.rounded()))% remaining")
                } else if let amount = window.remainingAmount {
                    parts.append("\(amount) credits")
                }
                if let resetsAt = window.resetsAt {
                    parts.append("resets \(formatter.string(from: resetsAt))")
                }
                print("  \(window.label): \(parts.joined(separator: " · "))")
            }
        }
    }
}
