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
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            if entry.billing == "api" {
                                Text(String(localized: "mac.quota.billing.api", bundle: .interface).uppercased())
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.16), in: Capsule())
                            }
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
                            let groups = windowGroups(entry.windows)
                            let showHeaders = groups.filter { $0.id != "credits" }.count > 1
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(groups, id: \.id) { group in
                                    VStack(alignment: .leading, spacing: 6) {
                                        if showHeaders, let heading = group.title {
                                            Text(heading)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                        }
                                        ForEach(group.windows) { window in
                                            windowRow(window, insideGroup: showHeaders && group.title != nil)
                                        }
                                    }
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

    private func windowGroups(_ windows: [AgentQuotaWindow]) -> [(id: String, title: String?, windows: [AgentQuotaWindow])] {
        var order: [String] = []
        var grouped: [String: (title: String?, windows: [AgentQuotaWindow])] = [:]
        for window in windows {
            let key: String
            let title: String?
            if window.scope == "credits" {
                key = "credits"
                title = nil
            } else if let model = window.model, !model.isEmpty {
                key = "model:\(model.lowercased())"
                title = localizedPoolName(model)
            } else {
                key = "overall"
                title = String(localized: "mac.quota.group.overall", bundle: .interface)
            }
            if grouped[key] == nil {
                order.append(key)
                grouped[key] = (title, [])
            }
            grouped[key]?.windows.append(window)
        }
        return order.compactMap { key in
            guard let item = grouped[key] else { return nil }
            return (id: key, title: item.title, windows: item.windows)
        }
    }

    @ViewBuilder
    private func windowRow(_ window: AgentQuotaWindow, insideGroup: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(localizedWindowLabel(window, insideGroup: insideGroup))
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

    private func localizedPoolName(_ model: String) -> String {
        let lower = model.lowercased()
        if lower == "3p" || lower == "third-party" {
            return String(localized: "mac.quota.pool.thirdParty", bundle: .interface)
        }
        return model
    }

    private func sourceLabel(for source: String) -> String {
        switch source {
        case "statusline": return String(localized: "mac.quota.source.statusline", bundle: .interface)
        case "app_server": return String(localized: "mac.quota.source.appServer", bundle: .interface)
        case "transcript": return String(localized: "mac.quota.source.transcript", bundle: .interface)
        case "screen": return String(localized: "mac.quota.source.screen", bundle: .interface)
        default: return String(localized: "mac.quota.source.unavailable", bundle: .interface)
        }
    }

    private func emptyMessage(for entry: AgentQuotaEntry) -> String {
        if entry.billing == "api" {
            return String(localized: "mac.quota.apiNote", bundle: .interface)
        }
        if supportsHook(entry.agent) {
            if entry.statuslineInstalled == true {
                return String(localized: "mac.quota.waiting", bundle: .interface)
            }
            return String(localized: "mac.quota.hookHint", bundle: .interface)
        }
        return String(localized: "mac.quota.codexEmpty", bundle: .interface)
    }

    private func localizedWindowLabel(_ window: AgentQuotaWindow, insideGroup: Bool) -> String {
        if window.scope == "credits" {
            return String(localized: "mac.quota.window.credits", bundle: .interface)
        }
        if insideGroup || window.model == nil {
            if window.scope == "five_hour" {
                return String(localized: "mac.quota.window.fiveHour", bundle: .interface)
            }
            if window.scope == "weekly" {
                return String(localized: "mac.quota.window.weekly", bundle: .interface)
            }
        }
        if let model = window.model {
            let pool = localizedPoolName(model)
            if window.scope == "five_hour" { return "\(pool) 5h" }
            if window.scope == "weekly" { return "\(pool) 7d" }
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
        guard let date, date.timeIntervalSince1970 > 86_400 else { return nil }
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
