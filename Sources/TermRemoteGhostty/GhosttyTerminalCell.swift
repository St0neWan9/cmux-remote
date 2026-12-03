import Foundation

/// A single rendered terminal cell snapshot produced by `libghostty-vt`.
public struct GhosttyTerminalCell: Sendable, Equatable {
    public let text: String
    /// Cell display width in columns: 1 for narrow, 2 for wide (CJK/emoji), 0 for wide spacer tails.
    public let width: UInt8
    public let foreground: GhosttyRGB
    public let background: GhosttyRGB
    public let hasExplicitBackground: Bool
    public let underlineColor: GhosttyRGB?
    public let isBold: Bool
    public let isItalic: Bool
    public let isFaint: Bool
    public let isInverse: Bool
    public let isInvisible: Bool
    public let isStrikethrough: Bool
    public let isOverline: Bool
    /// Raw `GhosttySgrUnderline` value: 0 none, 1 single, 2 double, 3 curly, 4 dotted, 5 dashed.
    public let underlineStyle: UInt8

    public init(
        text: String,
        width: UInt8,
        foreground: GhosttyRGB,
        background: GhosttyRGB,
        hasExplicitBackground: Bool,
        underlineColor: GhosttyRGB? = nil,
        isBold: Bool = false,
        isItalic: Bool = false,
        isFaint: Bool = false,
        isInverse: Bool = false,
        isInvisible: Bool = false,
        isStrikethrough: Bool = false,
        isOverline: Bool = false,
        underlineStyle: UInt8 = 0
    ) {
        self.text = text
        self.width = width
        self.foreground = foreground
        self.background = background
        self.hasExplicitBackground = hasExplicitBackground
        self.underlineColor = underlineColor
        self.isBold = isBold
        self.isItalic = isItalic
        self.isFaint = isFaint
        self.isInverse = isInverse
        self.isInvisible = isInvisible
        self.isStrikethrough = isStrikethrough
        self.isOverline = isOverline
        self.underlineStyle = underlineStyle
    }
}
