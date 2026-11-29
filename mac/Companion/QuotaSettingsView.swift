import SwiftUI
import TermRemoteCore
import TermRemoteMac

/// Displays passively collected remaining quota and reset times for Claude Code, Antigravity, and Codex.
struct QuotaSettingsView: View {
    @Bindable var model: MacSharingModel

    var body: some View {
        MacPreferencePage {
            MacPreferenceRow(title: String(localized: "mac.quota.overview", bundle: .interface), topAligned: true) {
                HStack(spacing: 8) {
                    Button(String(localized: "mac.refresh", bundle: .interface)) {
                        Task { await model.refreshQuota() }
                    }
                    .controlSize(.small)
                    .disabled(model.busy)
                    .fixedSize()
                    if let updated = model.quota?.collectedAt {
                        Text(String(format: String(localized: "mac.quota.updated", bundle: .interface),
                                    updated.formatted(date: .omitted, time: .shortened)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if model.busy { ProgressView().controlSize(.small) }
                }
                MacPreferenceNote(text: String(localized: "mac.quota.note", bundle: .interface))
                if let code = model.errorCode {
                    Label(MacErrorPresentation.message(code), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ForEach(entries, id: \.agent) { entry in
                MacPreferenceRow(title: displayName(for: entry.agent), topAligned: true) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            if let tier = entry.planTier, !tier.isEmpty {
                                Text(tier.uppercased())
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                            }
                            Text(sourceLabel(for: entry.source))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let updated = entry.updatedAt {
                                Text("·")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                Text(updated, style: .relative)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            if supportsHook(entry.agent) {
                                if entry.statuslineInstalled == true {
                                    Button(String(localized: "mac.quota.hook.remove", bundle: .interface)) {
                                        Task { await model.removeQuotaHook(agent: entry.agent) }
                                    }
                                    .controlSize(.small)
                                    .disabled(model.busy)
                                } else {
                                    Button(String(localized: "mac.quota.hook.enable", bundle: .interface)) {
                                        Task { await model.installQuotaHook(agent: entry.agent) }
                                    }
                                    .controlSize(.small)
                                    .disabled(model.busy)
                                }
                            }
                        }

                        if entry.windows.isEmpty {
                            MacPreferenceNote(text: emptyMessage(for: entry))
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(entry.windows) { window in
                                    windowRow(window)
                                }
                            }
                        }
                    }
                }
            }
        }
        .task { await model.refreshQuota() }
    }

    private var entries: [AgentQuotaEntry] {
        if let agents = model.quota?.agents, !agents.isEmpty {
            return agents
        }
        return [
            AgentQuotaEntry(agent: "claude", source: "unavailable", windows: [], statuslineInstalled: false),
            AgentQuotaEntry(agent: "antigravity", source: "unavailable", windows: [], statuslineInstalled: false),
            AgentQuotaEntry(agent: "codex", source: "unavailable", windows: [], statuslineInstalled: nil)
        ]
    }

    @ViewBuilder
    private func windowRow(_ window: AgentQuotaWindow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(localizedWindowLabel(window))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let remaining = window.remainingPercent {
                    Text(String(format: String(localized: "mac.quota.remainingPercent", bundle: .interface),
                                Int(remaining.rounded())))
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
                            .fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(statusColor(for: remaining))
                            .frame(width: max(4, proxy.size.width * fraction))
                    }
                }
                .frame(height: 5)
            }

            if let resetText = resetDescription(for: window.resetsAt) {
                Text(resetText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func supportsHook(_ agent: String) -> Bool {
        agent == "claude" || agent == "antigravity"
    }

    private func displayName(for agent: String) -> String {
        switch agent {
        case "claude": return "Claude Code"
        case "antigravity": return "Antigravity"
        case "codex": return "Codex"
        default: return agent
        }
    }

    private func sourceLabel(for source: String) -> String {
        switch source {
        case "statusline": return String(localized: "mac.quota.source.statusline", bundle: .interface)
        case "transcript": return String(localized: "mac.quota.source.transcript", bundle: .interface)
        case "screen": return String(localized: "mac.quota.source.screen", bundle: .interface)
        default: return String(localized: "mac.quota.source.unavailable", bundle: .interface)
        }
    }

    private func emptyMessage(for entry: AgentQuotaEntry) -> String {
        if supportsHook(entry.agent) {
            if entry.statuslineInstalled == true {
                return String(localized: "mac.quota.waiting", bundle: .interface)
            }
            return String(localized: "mac.quota.hookHint", bundle: .interface)
        }
        return String(localized: "mac.quota.codexEmpty", bundle: .interface)
    }

    private func localizedWindowLabel(_ window: AgentQuotaWindow) -> String {
        if window.scope == "five_hour", window.model == nil {
            return String(localized: "mac.quota.window.fiveHour", bundle: .interface)
        }
        if window.scope == "weekly", window.model == nil {
            return String(localized: "mac.quota.window.weekly", bundle: .interface)
        }
        if window.scope == "credits" {
            return String(localized: "mac.quota.window.credits", bundle: .interface)
        }
        return window.label
    }

    private func statusColor(for remainingPercent: Double) -> Color {
        if remainingPercent > 50 { return .green }
        if remainingPercent >= 20 { return .orange }
        return .red
    }

    private func formatAmount(_ amount: Double) -> String {
        if amount >= 100 {
            return String(format: "%.0f", amount)
        }
        return String(format: "%.1f", amount)
    }

    private func resetDescription(for date: Date?) -> String? {
        guard let date else { return nil }
        let now = Date()
        let timeStr: String
        if Calendar.current.isDateInToday(date) {
            timeStr = date.formatted(date: .omitted, time: .shortened)
        } else {
            timeStr = date.formatted(date: .abbreviated, time: .shortened)
        }
        if date <= now {
            return String(format: String(localized: "mac.quota.resetsAt", bundle: .interface), timeStr)
        }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.maximumUnitCount = 2
        formatter.unitsStyle = .abbreviated
        if let countdown = formatter.string(from: now, to: date) {
            return String(format: String(localized: "mac.quota.resetsAtCountdown", bundle: .interface), timeStr, countdown)
        }
        return String(format: String(localized: "mac.quota.resetsAt", bundle: .interface), timeStr)
    }
}
