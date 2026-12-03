import Foundation

/// An 8-bit RGB color extracted from `libghostty-vt`.
public struct GhosttyRGB: Sendable, Equatable, Hashable {
    public let r: UInt8
    public let g: UInt8
    public let b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    public static let defaultForeground = GhosttyRGB(r: 0xE6, g: 0xEB, b: 0xF2)
    public static let defaultBackground = GhosttyRGB(r: 0x14, g: 0x16, b: 0x1B)
    public static let defaultCursor = GhosttyRGB(r: 0x60, g: 0xA5, b: 0xFA)
}
