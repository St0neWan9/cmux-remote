import Foundation

/// Visual cursor style reported by `libghostty-vt`.
public enum GhosttyCursorShape: UInt8, Sendable, Equatable, Hashable {
    case bar = 0
    case block = 1
    case underline = 2
    case blockHollow = 3
}
