import Foundation
import Observation
import TermRemoteGhostty

/// Persists the user's preferred terminal mirror color theme, font size, and mobile reflow layout mode.
@MainActor @Observable
final class TerminalThemeStore {
    private static let themeKey = "cmux.terminal.mirror.theme"
    private static let fontSizeKey = "cmux.terminal.mirror.font_size"
    private static let reflowKey = "cmux.terminal.mirror.reflow"

    static let fontSizePresets: [Double] = [12, 14, 16, 18]
    static let defaultFontSize: Double = 14

    private let defaults: UserDefaults

    var theme: GhosttyTerminalTheme {
        didSet {
            guard theme.id != oldValue.id else { return }
            defaults.set(theme.id, forKey: Self.themeKey)
        }
    }

    var fontSize: Double {
        didSet {
            let clamped = min(max(fontSize, 10), 22)
            if clamped != fontSize {
                fontSize = clamped
                return
            }
            guard fontSize != oldValue else { return }
            defaults.set(fontSize, forKey: Self.fontSizeKey)
        }
    }

    /// When true, wide desktop frames (e.g., 120–236 cols from Claude Code / Antigravity)
    /// are reflowed to the phone's comfortable column width at 1:1 readable font size.
    var reflowEnabled: Bool {
        didSet {
            guard reflowEnabled != oldValue else { return }
            defaults.set(reflowEnabled, forKey: Self.reflowKey)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let savedID = defaults.string(forKey: Self.themeKey),
           let preset = GhosttyTerminalTheme.preset(id: savedID) {
            self.theme = preset
        } else {
            self.theme = .defaultTheme
        }
        let savedSize = defaults.double(forKey: Self.fontSizeKey)
        self.fontSize = (10...22).contains(savedSize) ? savedSize : Self.defaultFontSize
        if defaults.object(forKey: Self.reflowKey) != nil {
            self.reflowEnabled = defaults.bool(forKey: Self.reflowKey)
        } else {
            self.reflowEnabled = true
        }
    }
}
