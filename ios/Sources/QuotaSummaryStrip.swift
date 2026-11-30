import SwiftUI
import TermRemoteCore

/// Compact horizontal strip of remaining-quota chips shown above the session list when quota data exists.
struct QuotaSummaryStrip: View {
    let snapshots: [(hostID: String, hostName: String, snapshot: AgentQuotaSnapshot)]
    let multipleHosts: Bool
    let openDetail: () -> Void

    private var chips: [(id: String, title: String, summary: String, lowestPercent: Double?)] {
        var result: [(id: String, title: String, summary: String, lowestPercent: Double?)] = []
        for item in snapshots {
            for entry in item.snapshot.agents where !entry.windows.isEmpty {
                let parts = entry.windows.prefix(2).compactMap { window -> String? in
                    if let remaining = window.remainingPercent {
                        return "\(shortTag(window)) \(Int(remaining.rounded()))%"
                    }
                    if let amount = window.remainingAmount {
                        return "\(shortTag(window)) \(Int(amount.rounded()))"
                    }
                    return nil
                }
                guard !parts.isEmpty else { continue }
                let lowest = entry.windows.compactMap(\.remainingPercent).min()
                let agentName = shortAgentName(entry.agent)
                let title = multipleHosts ? "\(item.hostName) · \(agentName)" : agentName
                result.append((id: "\(item.hostID):\(entry.agent)", title: title, summary: parts.joined(separator: " · "), lowestPercent: lowest))
            }
        }
        return result
    }

    var body: some View {
        let items = chips
        if !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(items, id: \.id) { chip in
                        Button(action: openDetail) {
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(dotColor(for: chip.lowestPercent))
                                    .frame(width: 7, height: 7)
                                Text(chip.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(chip.summary)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.white, in: Capsule())
                            .overlay(Capsule().stroke(MobileDesign.outline, lineWidth: 1))
                            .shadow(color: MobileDesign.shadow, radius: 10, y: 3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("quota.chip." + chip.id)
                    }
                }
                .padding(.horizontal, MobileDesign.pageInset)
                .padding(.vertical, 12)
            }
            .padding(.horizontal, -MobileDesign.pageInset)
            .padding(.vertical, -12)
        }
    }

    private func shortAgentName(_ agent: String) -> String {
        switch agent {
        case "claude": return "Claude"
        case "antigravity": return "Antigravity"
        case "codex": return "Codex"
        default: return agent.capitalized
        }
    }

    private func shortTag(_ window: AgentQuotaWindow) -> String {
        let duration: String
        switch window.scope {
        case "five_hour": duration = "5h"
        case "weekly": duration = "7d"
        case "credits": return String(localized: "quota.window.credits")
        default: return window.model ?? window.label
        }
        if let model = window.model, !model.isEmpty {
            let lower = model.lowercased()
            let pool = (lower == "3p" || lower == "third-party")
                ? String(localized: "quota.pool.third_party")
                : model
            return "\(pool) \(duration)"
        }
        return duration
    }

    private func dotColor(for remainingPercent: Double?) -> Color {
        guard let remainingPercent else { return .secondary }
        if remainingPercent > 50 { return .green }
        if remainingPercent >= 20 { return .orange }
        return .red
    }
}
