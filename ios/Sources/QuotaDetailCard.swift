import SwiftUI
import TermRemoteCore

/// Full breakdown card of passively collected remaining quota and reset times for one Mac.
struct QuotaDetailCard: View {
    let hostName: String?
    let snapshot: AgentQuotaSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                if let hostName {
                    Label(hostName, systemImage: "laptopcomputer")
                        .font(.headline)
                } else {
                    Text(String(localized: "quota.title"))
                        .font(.headline)
                }
                Spacer(minLength: 8)
                Text(snapshot.collectedAt, style: .time)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(Array(snapshot.agents.enumerated()), id: \.element.agent) { index, entry in
                if index > 0 {
                    Divider()
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(displayName(for: entry.agent))
                            .font(.subheadline.weight(.semibold))
                        if let tier = entry.planTier, !tier.isEmpty {
                            Text(tier.uppercased())
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.06), in: Capsule())
                        }
                        Spacer(minLength: 4)
                        if let updated = entry.updatedAt {
                            Text(updated, format: .relative(presentation: .named))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if entry.windows.isEmpty {
                        Text(emptyMessage(for: entry))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(entry.windows) { window in
                                windowRow(window)
                            }
                        }
                    }
                }
            }
        }
        .modifier(FloatingSurface())
    }

    @ViewBuilder
    private func windowRow(_ window: AgentQuotaWindow) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(localizedWindowLabel(window))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let remaining = window.remainingPercent {
                    Text(String(format: String(localized: "quota.remaining_percent"), Int(remaining.rounded())))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(statusColor(for: remaining))
                } else if let amount = window.remainingAmount {
                    Text(formatAmount(amount))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            if let remaining = window.remainingPercent {
                GeometryReader { proxy in
                    let fraction = max(0, min(1, remaining / 100.0))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.black.opacity(0.07))
                        Capsule()
                            .fill(statusColor(for: remaining))
                            .frame(width: max(4, proxy.size.width * fraction))
                    }
                }
                .frame(height: 5)
            }

            if let reset = resetDescription(for: window.resetsAt) {
                Text(reset)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func displayName(for agent: String) -> String {
        switch agent {
        case "claude": return "Claude Code"
        case "antigravity": return "Antigravity"
        case "codex": return "Codex"
        default: return agent.capitalized
        }
    }

    private func localizedWindowLabel(_ window: AgentQuotaWindow) -> String {
        if window.scope == "five_hour", window.model == nil {
            return String(localized: "quota.window.five_hour")
        }
        if window.scope == "weekly", window.model == nil {
            return String(localized: "quota.window.weekly")
        }
        if window.scope == "credits" {
            return String(localized: "quota.window.credits")
        }
        return window.label
    }

    private func emptyMessage(for entry: AgentQuotaEntry) -> String {
        if entry.agent == "claude" || entry.agent == "antigravity" {
            if entry.statuslineInstalled == true {
                return String(localized: "quota.waiting")
            }
            return String(localized: "quota.setup_hint")
        }
        return String(localized: "quota.codex_empty")
    }

    private func statusColor(for remainingPercent: Double) -> Color {
        if remainingPercent > 50 { return .green }
        if remainingPercent >= 20 { return .orange }
        return .red
    }

    private func formatAmount(_ amount: Double) -> String {
        amount >= 100 ? String(format: "%.0f", amount) : String(format: "%.1f", amount)
    }

    private func resetDescription(for date: Date?) -> String? {
        guard let date else { return nil }
        let now = Date()
        let timeStr = Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
        if date <= now {
            return String(format: String(localized: "quota.resets_at"), timeStr)
        }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.maximumUnitCount = 2
        formatter.unitsStyle = .abbreviated
        if let countdown = formatter.string(from: now, to: date) {
            return String(format: String(localized: "quota.resets_at_countdown"), timeStr, countdown)
        }
        return String(format: String(localized: "quota.resets_at"), timeStr)
    }
}
