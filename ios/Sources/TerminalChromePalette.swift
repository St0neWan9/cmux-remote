import SwiftUI
import TermRemoteGhostty

/// Derives cohesive light or dark terminal mirror chrome (header, dock, IME bar, PC keyboard)
/// directly from a `GhosttyTerminalTheme`, keeping brand blue accents from `DESIGN.md`.
struct TerminalChromePalette {
    let theme: GhosttyTerminalTheme

    var isDark: Bool { theme.isDark }
    var colorScheme: ColorScheme { theme.isDark ? .dark : .light }

    var terminalSurface: Color { Self.color(theme.background) }

    var headerBackground: Color {
        let base = theme.isDark
            ? theme.background.blended(toward: GhosttyRGB(hex: 0xFFFFFF), amount: 0.04)
            : theme.background
        return Self.color(base).opacity(0.985)
    }

    var dockSurface: Color {
        let rgb = theme.isDark
            ? theme.background.blended(toward: GhosttyRGB(hex: 0xFFFFFF), amount: 0.05)
            : theme.background.blended(toward: GhosttyRGB(hex: 0x000000), amount: 0.045)
        return Self.color(rgb)
    }

    var imeBarSurface: Color {
        let rgb = theme.isDark
            ? theme.background.blended(toward: GhosttyRGB(hex: 0xFFFFFF), amount: 0.03)
            : theme.background.blended(toward: GhosttyRGB(hex: 0x000000), amount: 0.025)
        return Self.color(rgb)
    }

    var pillSurface: Color {
        let rgb = theme.isDark
            ? theme.background.blended(toward: GhosttyRGB(hex: 0xFFFFFF), amount: 0.11)
            : theme.background.blended(toward: GhosttyRGB(hex: 0x000000), amount: 0.09)
        return Self.color(rgb)
    }

    var keyboardPanel: Color {
        let rgb = theme.isDark
            ? theme.background.blended(toward: GhosttyRGB(hex: 0xFFFFFF), amount: 0.025)
            : theme.background.blended(toward: GhosttyRGB(hex: 0x000000), amount: 0.075)
        return Self.color(rgb)
    }

    var keyFill: Color {
        let rgb = theme.isDark
            ? theme.background.blended(toward: GhosttyRGB(hex: 0xFFFFFF), amount: 0.13)
            : GhosttyRGB(hex: 0xFFFFFF)
        return Self.color(rgb)
    }

    var specialKeyFill: Color {
        let rgb = theme.isDark
            ? theme.background.blended(toward: GhosttyRGB(hex: 0xFFFFFF), amount: 0.08)
            : theme.background.blended(toward: GhosttyRGB(hex: 0x000000), amount: 0.13)
        return Self.color(rgb)
    }

    var keyBorder: Color {
        theme.isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.12)
    }

    var dividerHairline: Color {
        theme.isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.10)
    }

    var primaryInk: Color {
        theme.isDark ? Color(red: 0xF1 / 255.0, green: 0xF2 / 255.0, blue: 0xED / 255.0)
                     : Color(red: 0x22 / 255.0, green: 0x25 / 255.0, blue: 0x20 / 255.0)
    }

    var secondaryInk: Color {
        theme.isDark ? Color(red: 0xB8 / 255.0, green: 0xBC / 255.0, blue: 0xB0 / 255.0)
                     : Color(red: 0x68 / 255.0, green: 0x6E / 255.0, blue: 0x63 / 255.0)
    }

    var brandBlue: Color { Color(red: 0x25 / 255.0, green: 0x63 / 255.0, blue: 0xEB / 255.0) }

    var softBlue: Color {
        theme.isDark ? Color(red: 0x20 / 255.0, green: 0x3C / 255.0, blue: 0x67 / 255.0)
                     : Color(red: 0xDB / 255.0, green: 0xEA / 255.0, blue: 0xFE / 255.0)
    }

    var accentInk: Color {
        theme.isDark ? Color(red: 0x8B / 255.0, green: 0xB4 / 255.0, blue: 0xFF / 255.0)
                     : Color(red: 0x1D / 255.0, green: 0x4E / 255.0, blue: 0xD8 / 255.0)
    }

    var revealPillBackground: Color {
        let rgb = theme.isDark
            ? theme.background.blended(toward: GhosttyRGB(hex: 0xFFFFFF), amount: 0.14)
            : theme.background.blended(toward: GhosttyRGB(hex: 0x000000), amount: 0.10)
        return Self.color(rgb).opacity(0.88)
    }

    static func color(_ rgb: GhosttyRGB) -> Color {
        Color(red: Double(rgb.r) / 255.0, green: Double(rgb.g) / 255.0, blue: Double(rgb.b) / 255.0)
    }
}
