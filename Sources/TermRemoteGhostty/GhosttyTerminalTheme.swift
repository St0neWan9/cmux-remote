import Foundation

/// Curated light and dark terminal color themes applied directly to `libghostty-vt`
/// (default foreground, background, cursor, and the 16-color ANSI palette).
public struct GhosttyTerminalTheme: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let displayName: String
    public let isDark: Bool
    public let foreground: GhosttyRGB
    public let background: GhosttyRGB
    public let cursor: GhosttyRGB
    /// Exactly 16 ANSI colors (indices 0–7 normal, 8–15 bright).
    public let ansiPalette: [GhosttyRGB]

    public init(
        id: String,
        displayName: String,
        isDark: Bool,
        foreground: GhosttyRGB,
        background: GhosttyRGB,
        cursor: GhosttyRGB,
        ansiPalette: [GhosttyRGB]
    ) {
        self.id = id
        self.displayName = displayName
        self.isDark = isDark
        self.foreground = foreground
        self.background = background
        self.cursor = cursor
        self.ansiPalette = ansiPalette
    }

    public static let defaultTheme = ghosttyDark

    public static let darkPresets: [GhosttyTerminalTheme] = [
        ghosttyDark,
        tokyoNight,
        catppuccinMocha,
        dracula
    ]

    public static let lightPresets: [GhosttyTerminalTheme] = [
        paperLight,
        catppuccinLatte,
        githubLight,
        solarizedLight
    ]

    public static let allPresets: [GhosttyTerminalTheme] = darkPresets + lightPresets

    public static func preset(id: String) -> GhosttyTerminalTheme? {
        allPresets.first { $0.id == id }
    }

    // MARK: - Dark Themes

    public static let ghosttyDark = GhosttyTerminalTheme(
        id: "ghostty-dark",
        displayName: "Ghostty Dark",
        isDark: true,
        foreground: GhosttyRGB(hex: 0xE6E8EE),
        background: GhosttyRGB(hex: 0x14161B),
        cursor: GhosttyRGB(hex: 0x8BB4FF),
        ansiPalette: [
            GhosttyRGB(hex: 0x21242B), GhosttyRGB(hex: 0xF28B82), GhosttyRGB(hex: 0x81C995), GhosttyRGB(hex: 0xFDD663),
            GhosttyRGB(hex: 0x8AB4F8), GhosttyRGB(hex: 0xC58AF9), GhosttyRGB(hex: 0x78D9EC), GhosttyRGB(hex: 0xD8DCE4),
            GhosttyRGB(hex: 0x5F6368), GhosttyRGB(hex: 0xF6AEA9), GhosttyRGB(hex: 0xA8DAB5), GhosttyRGB(hex: 0xFDE293),
            GhosttyRGB(hex: 0xAECBFA), GhosttyRGB(hex: 0xD7AEFB), GhosttyRGB(hex: 0xA1E4F2), GhosttyRGB(hex: 0xFFFFFF)
        ]
    )

    public static let tokyoNight = GhosttyTerminalTheme(
        id: "tokyo-night",
        displayName: "Tokyo Night",
        isDark: true,
        foreground: GhosttyRGB(hex: 0xC0CAF5),
        background: GhosttyRGB(hex: 0x1A1B26),
        cursor: GhosttyRGB(hex: 0x7AA2F7),
        ansiPalette: [
            GhosttyRGB(hex: 0x15161E), GhosttyRGB(hex: 0xF7768E), GhosttyRGB(hex: 0x9ECE6A), GhosttyRGB(hex: 0xE0AF68),
            GhosttyRGB(hex: 0x7AA2F7), GhosttyRGB(hex: 0xBB9AF7), GhosttyRGB(hex: 0x7DCFFF), GhosttyRGB(hex: 0xA9B1D6),
            GhosttyRGB(hex: 0x414868), GhosttyRGB(hex: 0xF7768E), GhosttyRGB(hex: 0x9ECE6A), GhosttyRGB(hex: 0xE0AF68),
            GhosttyRGB(hex: 0x7AA2F7), GhosttyRGB(hex: 0xBB9AF7), GhosttyRGB(hex: 0x7DCFFF), GhosttyRGB(hex: 0xC0CAF5)
        ]
    )

    public static let catppuccinMocha = GhosttyTerminalTheme(
        id: "catppuccin-mocha",
        displayName: "Catppuccin Mocha",
        isDark: true,
        foreground: GhosttyRGB(hex: 0xCDD6F4),
        background: GhosttyRGB(hex: 0x1E1E2E),
        cursor: GhosttyRGB(hex: 0xF5E0DC),
        ansiPalette: [
            GhosttyRGB(hex: 0x45475A), GhosttyRGB(hex: 0xF38BA8), GhosttyRGB(hex: 0xA6E3A1), GhosttyRGB(hex: 0xF9E2AF),
            GhosttyRGB(hex: 0x89B4FA), GhosttyRGB(hex: 0xF5C2E7), GhosttyRGB(hex: 0x94E2D5), GhosttyRGB(hex: 0xBAC2DE),
            GhosttyRGB(hex: 0x585B70), GhosttyRGB(hex: 0xF38BA8), GhosttyRGB(hex: 0xA6E3A1), GhosttyRGB(hex: 0xF9E2AF),
            GhosttyRGB(hex: 0x89B4FA), GhosttyRGB(hex: 0xF5C2E7), GhosttyRGB(hex: 0x94E2D5), GhosttyRGB(hex: 0xA6ADC8)
        ]
    )

    public static let dracula = GhosttyTerminalTheme(
        id: "dracula",
        displayName: "Dracula",
        isDark: true,
        foreground: GhosttyRGB(hex: 0xF8F8F2),
        background: GhosttyRGB(hex: 0x282A36),
        cursor: GhosttyRGB(hex: 0xBD93F9),
        ansiPalette: [
            GhosttyRGB(hex: 0x21222C), GhosttyRGB(hex: 0xFF5555), GhosttyRGB(hex: 0x50FA7B), GhosttyRGB(hex: 0xF1FA8C),
            GhosttyRGB(hex: 0xBD93F9), GhosttyRGB(hex: 0xFF79C6), GhosttyRGB(hex: 0x8BE9FD), GhosttyRGB(hex: 0xF8F8F2),
            GhosttyRGB(hex: 0x6272A4), GhosttyRGB(hex: 0xFF6E6E), GhosttyRGB(hex: 0x69FF94), GhosttyRGB(hex: 0xFFFFA5),
            GhosttyRGB(hex: 0xD6ACFF), GhosttyRGB(hex: 0xFF92DF), GhosttyRGB(hex: 0xA4FFFF), GhosttyRGB(hex: 0xFFFFFF)
        ]
    )

    // MARK: - Light Themes

    /// Warm neutral paper palette aligned with root `DESIGN.md` tokens (`#FAF9F6` / `#222520` / `#2563EB`).
    public static let paperLight = GhosttyTerminalTheme(
        id: "paper-light",
        displayName: "Paper Light",
        isDark: false,
        foreground: GhosttyRGB(hex: 0x222520),
        background: GhosttyRGB(hex: 0xFAF9F6),
        cursor: GhosttyRGB(hex: 0x2563EB),
        ansiPalette: [
            GhosttyRGB(hex: 0x222520), GhosttyRGB(hex: 0xC62828), GhosttyRGB(hex: 0x1E7E34), GhosttyRGB(hex: 0x9A6700),
            GhosttyRGB(hex: 0x2563EB), GhosttyRGB(hex: 0x7C3AED), GhosttyRGB(hex: 0x0E7490), GhosttyRGB(hex: 0x686E63),
            GhosttyRGB(hex: 0x575D53), GhosttyRGB(hex: 0xDC2626), GhosttyRGB(hex: 0x16A34A), GhosttyRGB(hex: 0xB45309),
            GhosttyRGB(hex: 0x1D4ED8), GhosttyRGB(hex: 0x6D28D9), GhosttyRGB(hex: 0x0891B2), GhosttyRGB(hex: 0x111310)
        ]
    )

    public static let catppuccinLatte = GhosttyTerminalTheme(
        id: "catppuccin-latte",
        displayName: "Catppuccin Latte",
        isDark: false,
        foreground: GhosttyRGB(hex: 0x4C4F69),
        background: GhosttyRGB(hex: 0xEFF1F5),
        cursor: GhosttyRGB(hex: 0xDC8A78),
        ansiPalette: [
            GhosttyRGB(hex: 0x5C5F77), GhosttyRGB(hex: 0xD20F39), GhosttyRGB(hex: 0x40A02B), GhosttyRGB(hex: 0xDF8E1D),
            GhosttyRGB(hex: 0x1E66F5), GhosttyRGB(hex: 0xEA76CB), GhosttyRGB(hex: 0x179299), GhosttyRGB(hex: 0xACB0BE),
            GhosttyRGB(hex: 0x6C6F85), GhosttyRGB(hex: 0xD20F39), GhosttyRGB(hex: 0x40A02B), GhosttyRGB(hex: 0xDF8E1D),
            GhosttyRGB(hex: 0x1E66F5), GhosttyRGB(hex: 0xEA76CB), GhosttyRGB(hex: 0x179299), GhosttyRGB(hex: 0xBCC0CC)
        ]
    )

    public static let githubLight = GhosttyTerminalTheme(
        id: "github-light",
        displayName: "GitHub Light",
        isDark: false,
        foreground: GhosttyRGB(hex: 0x1F2328),
        background: GhosttyRGB(hex: 0xFFFFFF),
        cursor: GhosttyRGB(hex: 0x0969DA),
        ansiPalette: [
            GhosttyRGB(hex: 0x24292F), GhosttyRGB(hex: 0xCF222E), GhosttyRGB(hex: 0x116329), GhosttyRGB(hex: 0x4D2D00),
            GhosttyRGB(hex: 0x0969DA), GhosttyRGB(hex: 0x8250DF), GhosttyRGB(hex: 0x1B7C83), GhosttyRGB(hex: 0x6E7781),
            GhosttyRGB(hex: 0x57606A), GhosttyRGB(hex: 0xA40E26), GhosttyRGB(hex: 0x1A7F37), GhosttyRGB(hex: 0x633C01),
            GhosttyRGB(hex: 0x218BFF), GhosttyRGB(hex: 0xA475F9), GhosttyRGB(hex: 0x3192AA), GhosttyRGB(hex: 0x8C959F)
        ]
    )

    public static let solarizedLight = GhosttyTerminalTheme(
        id: "solarized-light",
        displayName: "Solarized Light",
        isDark: false,
        foreground: GhosttyRGB(hex: 0x657B83),
        background: GhosttyRGB(hex: 0xFDF6E3),
        cursor: GhosttyRGB(hex: 0x268BD2),
        ansiPalette: [
            GhosttyRGB(hex: 0x073642), GhosttyRGB(hex: 0xDC322F), GhosttyRGB(hex: 0x859900), GhosttyRGB(hex: 0xB58900),
            GhosttyRGB(hex: 0x268BD2), GhosttyRGB(hex: 0xD33682), GhosttyRGB(hex: 0x2AA198), GhosttyRGB(hex: 0xEEE8D5),
            GhosttyRGB(hex: 0x002B36), GhosttyRGB(hex: 0xCB4B16), GhosttyRGB(hex: 0x586E75), GhosttyRGB(hex: 0x657B83),
            GhosttyRGB(hex: 0x839496), GhosttyRGB(hex: 0x6C71C4), GhosttyRGB(hex: 0x93A1A1), GhosttyRGB(hex: 0xFDF6E3)
        ]
    )
}
