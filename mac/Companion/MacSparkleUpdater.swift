import AppKit
import Foundation
import Observation
import Sparkle

/// Wraps Sparkle 2 (`SPUStandardUpdaterController`) for automatic and manual in-place delta/full updates.
@MainActor @Observable final class MacSparkleUpdater: NSObject, SPUUpdaterDelegate {
    private(set) var canCheckForUpdates = false
    private(set) var lastUpdateCheckDate: Date?
    var automaticallyChecksForUpdates: Bool = true {
        didSet {
            guard !syncing else { return }
            controller?.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }
    var automaticallyDownloadsUpdates: Bool = false {
        didSet {
            guard !syncing else { return }
            controller?.updater.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates
        }
    }

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var syncing = false
    @ObservationIgnored private var started = false
    @ObservationIgnored private let prepareForRelaunch: @MainActor () async -> Void

    init(prepareForRelaunch: @escaping @MainActor () async -> Void) {
        self.prepareForRelaunch = prepareForRelaunch
        super.init()
        let standard = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        controller = standard
        syncFromUpdater(standard.updater)
        observations = [
            standard.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                let value = updater.canCheckForUpdates
                Task { @MainActor [weak self] in self?.canCheckForUpdates = value }
            },
            standard.updater.observe(\.automaticallyChecksForUpdates, options: [.new]) { [weak self] updater, _ in
                let value = updater.automaticallyChecksForUpdates
                Task { @MainActor [weak self] in self?.syncProperty { $0.automaticallyChecksForUpdates = value } }
            },
            standard.updater.observe(\.automaticallyDownloadsUpdates, options: [.new]) { [weak self] updater, _ in
                let value = updater.automaticallyDownloadsUpdates
                Task { @MainActor [weak self] in self?.syncProperty { $0.automaticallyDownloadsUpdates = value } }
            },
            standard.updater.observe(\.lastUpdateCheckDate, options: [.initial, .new]) { [weak self] updater, _ in
                let date = updater.lastUpdateCheckDate
                Task { @MainActor [weak self] in self?.lastUpdateCheckDate = date }
            }
        ]
    }

    func start() {
        guard !started, let controller else { return }
        started = true
        controller.startUpdater()
        syncFromUpdater(controller.updater)
    }

    func checkForUpdates() {
        guard let controller else { return }
        if !started { start() }
        // Menu-bar (`LSUIElement`) apps need activation so Sparkle's update sheet comes to the front.
        NSApplication.shared.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    nonisolated func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        Task { @MainActor [weak self] in
            await self?.prepareForRelaunch()
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        let date = updater.lastUpdateCheckDate
        Task { @MainActor [weak self] in
            self?.lastUpdateCheckDate = date
        }
    }

    private func syncFromUpdater(_ updater: SPUUpdater) {
        syncProperty { model in
            model.canCheckForUpdates = updater.canCheckForUpdates
            model.automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
            model.automaticallyDownloadsUpdates = updater.automaticallyDownloadsUpdates
            model.lastUpdateCheckDate = updater.lastUpdateCheckDate
        }
    }

    private func syncProperty(_ update: (MacSparkleUpdater) -> Void) {
        syncing = true
        update(self)
        syncing = false
    }
}
