import Foundation

/// An immutable rendered frame captured from `GhosttyRenderState`.
public struct GhosttyTerminalFrame: Sendable, Equatable {
    public let columns: Int
    public let rows: Int
    public let defaultForeground: GhosttyRGB
    public let defaultBackground: GhosttyRGB
    public let cursorColor: GhosttyRGB?
    public let cursorVisible: Bool
    public let cursorX: Int?
    public let cursorY: Int?
    public let cursorShape: GhosttyCursorShape
    public let cursorWideTail: Bool
    /// Row-major grid of `rows` rows, each containing up to `columns` cells.
    public let grid: [[GhosttyTerminalCell]]
    public let isAlternateScreen: Bool
    public let bracketedPaste: Bool

    public init(
        columns: Int,
        rows: Int,
        defaultForeground: GhosttyRGB,
        defaultBackground: GhosttyRGB,
        cursorColor: GhosttyRGB?,
        cursorVisible: Bool,
        cursorX: Int?,
        cursorY: Int?,
        cursorShape: GhosttyCursorShape,
        cursorWideTail: Bool,
        grid: [[GhosttyTerminalCell]],
        isAlternateScreen: Bool,
        bracketedPaste: Bool
    ) {
        self.columns = columns
        self.rows = rows
        self.defaultForeground = defaultForeground
        self.defaultBackground = defaultBackground
        self.cursorColor = cursorColor
        self.cursorVisible = cursorVisible
        self.cursorX = cursorX
        self.cursorY = cursorY
        self.cursorShape = cursorShape
        self.cursorWideTail = cursorWideTail
        self.grid = grid
        self.isAlternateScreen = isAlternateScreen
        self.bracketedPaste = bracketedPaste
    }

    /// Extracts plain visible text for testing, accessibility, and copy actions.
    public var plainText: String {
        grid.map { row in
            var line = ""
            for cell in row where cell.width > 0 {
                line += cell.text.isEmpty ? " " : cell.text
            }
            while line.last == " " { line.removeLast() }
            return line
        }.joined(separator: "\n")
    }
}
