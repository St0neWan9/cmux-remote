import Foundation
import GhosttyVt

/// Modifier bitmask matching `GhosttyMods` for `libghostty-vt` key encoding.
public struct GhosttyKeyModifiers: OptionSet, Sendable, Hashable {
    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    public static let shift = GhosttyKeyModifiers(rawValue: UInt16(GHOSTTY_MODS_SHIFT))
    public static let control = GhosttyKeyModifiers(rawValue: UInt16(GHOSTTY_MODS_CTRL))
    public static let alt = GhosttyKeyModifiers(rawValue: UInt16(GHOSTTY_MODS_ALT))
    public static let superKey = GhosttyKeyModifiers(rawValue: UInt16(GHOSTTY_MODS_SUPER))
    public static let capsLock = GhosttyKeyModifiers(rawValue: UInt16(GHOSTTY_MODS_CAPS_LOCK))
}
