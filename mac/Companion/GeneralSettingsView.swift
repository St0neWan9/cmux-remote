import SwiftUI

/// General launch and automatic Sparkle update behavior.
struct GeneralSettingsView: View {
    @Bindable var launch: MacLaunchPreferences
    @Bindable var updater: MacSparkleUpdater

    var body: some View {
        MacPreferencePage {
            MacPreferenceRow(title: String(localized: "mac.general.launchAtLogin", bundle: .interface)) {
                Toggle(String(localized: "mac.general.enabled", bundle: .interface), isOn: Binding(
                    get: { launch.launchAtLogin },
                    set: { launch.setLaunchAtLogin($0) }))
                    .labelsHidden().toggleStyle(.checkbox)
                MacPreferenceNote(text: String(localized: "mac.general.launchAtLogin.hint", bundle: .interface))
                if launch.launchFailed {
                    MacPreferenceNote(text: String(localized: "mac.error.launchService", bundle: .interface))
                }
            }
            MacPreferenceRow(title: String(localized: "mac.general.silentLaunch", bundle: .interface)) {
                Toggle(String(localized: "mac.general.enabled", bundle: .interface), isOn: $launch.silentLaunch)
                    .labelsHidden().toggleStyle(.checkbox)
                MacPreferenceNote(text: String(localized: "mac.general.silentLaunch.hint", bundle: .interface))
            }
            MacPreferenceRow(title: String(localized: "mac.update.title", bundle: .interface), topAligned: true) {
                Toggle(String(localized: "mac.update.autoCheck", bundle: .interface), isOn: $updater.automaticallyChecksForUpdates)
                    .toggleStyle(.checkbox)
                Toggle(String(localized: "mac.update.autoInstall", bundle: .interface), isOn: $updater.automaticallyDownloadsUpdates)
                    .toggleStyle(.checkbox)
                    .disabled(!updater.automaticallyChecksForUpdates)
                MacPreferenceNote(text: String(localized: "mac.update.autoCheck.hint", bundle: .interface))
                HStack(spacing: 8) {
                    Button(String(localized: "mac.update.checkNow", bundle: .interface)) {
                        updater.checkForUpdates()
                    }
                    .controlSize(.small)
                    .disabled(!updater.canCheckForUpdates)
                    .fixedSize()
                    if let checked = updater.lastUpdateCheckDate {
                        Text(String(format: String(localized: "mac.update.lastChecked", bundle: .interface),
                                    checked.formatted(date: .abbreviated, time: .shortened)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
