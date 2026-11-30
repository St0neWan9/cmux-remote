import SwiftUI

/// The app's own page: running build, manual Sparkle update check, and repository links.
struct AboutSettingsView: View {
    @Bindable var updater: MacSparkleUpdater

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
    private let website = URL(string: "https://cmux-remote.trenta.dev")!
    private let source = URL(string: "https://github.com/St0neWan9/cmux-remote")!

    var body: some View {
        MacPreferencePage {
            MacPreferenceRow(title: String(localized: "mac.title", bundle: .interface)) {
                Text(verbatim: "Term Remote \(version)")
                    .textSelection(.enabled)
                    .accessibilityIdentifier("mac.about.version")
                MacPreferenceNote(text: String(localized: "mac.about.note", bundle: .interface))
            }
            MacPreferenceRow(title: String(localized: "mac.update.title", bundle: .interface), topAligned: true) {
                HStack(spacing: 8) {
                    Button(String(localized: "mac.update.checkNow", bundle: .interface)) {
                        updater.checkForUpdates()
                    }
                    .controlSize(.small)
                    .disabled(!updater.canCheckForUpdates)
                    .fixedSize()
                    .accessibilityIdentifier("mac.update.checkNow")
                    if let checked = updater.lastUpdateCheckDate {
                        Text(String(format: String(localized: "mac.update.lastChecked", bundle: .interface),
                                    checked.formatted(date: .abbreviated, time: .shortened)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                MacPreferenceNote(text: String(localized: "mac.update.deltaHint", bundle: .interface))
            }
            MacPreferenceRow(title: String(localized: "mac.about.website", bundle: .interface)) {
                Link("cmux-remote.trenta.dev", destination: website)
                    .accessibilityIdentifier("mac.about.website")
            }
            MacPreferenceRow(title: String(localized: "mac.about.source", bundle: .interface)) {
                Link("github.com/St0neWan9/cmux-remote", destination: source)
                    .accessibilityIdentifier("mac.about.source")
            }
        }
    }
}
