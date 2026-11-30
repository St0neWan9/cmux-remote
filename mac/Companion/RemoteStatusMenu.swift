import AppKit
import TermRemoteCore

/// Native menus share the same settings window and owner-side model actions.
@MainActor final class RemoteStatusMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu(title: String(localized: "mac.title", bundle: .interface))
    private let model: MacAppModel
    private let openSettings: () -> Void
    private let languageChanged: () -> Void
    init(model: MacAppModel, openSettings: @escaping () -> Void, languageChanged: @escaping () -> Void) {
        self.model = model; self.openSettings = openSettings; self.languageChanged = languageChanged
        super.init(); menu.delegate = self; menu.autoenablesItems = false
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let status = NSMenuItem(title: String(localized: model.sharing.isSharing ? "mac.share.running" : "mac.share.stopped", bundle: .interface), action: nil, keyEquivalent: "")
        status.isEnabled = false; menu.addItem(status)
        if !model.sharing.pending.isEmpty {
            let pending = NSMenuItem(title: String(format: String(localized: "mac.menu.pending", bundle: .interface), model.sharing.pending.count), action: #selector(showPending), keyEquivalent: "")
            pending.target = self; menu.addItem(pending)
        }
        addQuotaItems(to: menu)
        menu.addItem(.separator())
        let settings = NSMenuItem(title: String(localized: "mac.menu.settings", bundle: .interface), action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self; menu.addItem(settings)
        let checkUpdates = NSMenuItem(title: String(localized: "mac.menu.checkUpdates", bundle: .interface), action: #selector(checkForUpdates), keyEquivalent: "")
        checkUpdates.target = self; checkUpdates.isEnabled = model.updater.canCheckForUpdates; menu.addItem(checkUpdates)
        let language = NSMenuItem(title: String(localized: "mac.menu.language", bundle: .interface), action: nil, keyEquivalent: "")
        let choices = NSMenu(title: language.title)
        for option in MacInterfaceLanguage.allCases {
            let choice = NSMenuItem(title: option.displayName, action: #selector(chooseLanguage(_:)), keyEquivalent: "")
            choice.target = self; choice.representedObject = option.rawValue; choice.state = option == model.language ? .on : .off
            choices.addItem(choice)
        }
        language.submenu = choices; menu.addItem(language)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: String(localized: "mac.menu.quit", bundle: .interface), action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self; menu.addItem(quit)
    }
    @objc private func showSettings() { openSettings() }
    @objc private func showPending() { model.section = "devices"; openSettings() }
    @objc private func showQuota() { model.section = "quota"; openSettings() }
    @objc private func checkForUpdates() { model.updater.checkForUpdates() }
    private func addQuotaItems(to menu: NSMenu) {
        let active = (model.sharing.quota?.agents ?? []).filter { !$0.windows.isEmpty }
        menu.addItem(.separator())
        if active.isEmpty {
            let item = NSMenuItem(title: String(localized: "mac.menu.quota", bundle: .interface), action: #selector(showQuota), keyEquivalent: "")
            item.target = self; menu.addItem(item)
            return
        }
        for entry in active {
            let parts = entry.windows.prefix(3).compactMap { window -> String? in
                guard let remaining = window.remainingPercent else { return nil }
                let duration: String
                switch window.scope {
                case "five_hour": duration = "5h"
                case "weekly": duration = "7d"
                default: duration = window.label
                }
                let tag: String
                if let model = window.model, !model.isEmpty {
                    let pool = (model.lowercased() == "3p" || model.lowercased() == "third-party")
                        ? String(localized: "mac.quota.pool.thirdParty", bundle: .interface)
                        : model
                    tag = "\(pool) \(duration)"
                } else {
                    tag = duration
                }
                return "\(tag) \(Int(remaining.rounded()))%"
            }
            guard !parts.isEmpty else { continue }
            let name = entry.agent == "claude" ? "Claude" : (entry.agent == "antigravity" ? "Antigravity" : "Codex")
            let item = NSMenuItem(title: "\(name) · " + parts.joined(separator: " · "), action: #selector(showQuota), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
    }
    @objc private func chooseLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let language = MacInterfaceLanguage(rawValue: raw), language != model.language else { return }
        model.language = language; languageChanged()
    }
    @objc private func quitApp() { NSApplication.shared.terminate(nil) }
}
