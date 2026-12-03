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

    public init(hex: UInt32) {
        self.r = UInt8((hex >> 16) & 0xFF)
        self.g = UInt8((hex >> 8) & 0xFF)
        self.b = UInt8(hex & 0xFF)
    }

    /// WCAG 2.1 relative luminance in `[0, 1]`.
    public var relativeLuminance: Double {
        func linear(_ channel: UInt8) -> Double {
            let s = Double(channel) / 255.0
            return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// WCAG 2.1 contrast ratio against `other` in `[1, 21]`.
    public func contrastRatio(against other: GhosttyRGB) -> Double {
        let l1 = max(relativeLuminance, other.relativeLuminance)
        let l2 = min(relativeLuminance, other.relativeLuminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }

    /// Preserves hue and saturation while adjusting lightness so TrueColor foregrounds
    /// designed for dark terminals stay legible on light themes (and vice versa).
    public func adjustedForContrast(against background: GhosttyRGB, minimumRatio: Double) -> GhosttyRGB {
        guard minimumRatio > 1.0, contrastRatio(against: background) < minimumRatio else { return self }
        let (h, s, l) = toHSL()
        let bgLight = background.relativeLuminance >= 0.45

        // First try mirroring lightness around 0.5 (keeps light-on-dark hierarchy intact on light themes).
        let mirrored = Self.fromHSL(h: h, s: s, l: 1.0 - l)
        if mirrored.contrastRatio(against: background) >= minimumRatio {
            return mirrored
        }

        // Binary-search lightness toward black (on light bg) or white (on dark bg) to reach minimum contrast.
        var low = bgLight ? 0.0 : l
        var high = bgLight ? l : 1.0
        var best = bgLight ? Self.fromHSL(h: h, s: s, l: 0.05) : Self.fromHSL(h: h, s: s, l: 0.95)
        for _ in 0..<8 {
            let mid = (low + high) * 0.5
            let candidate = Self.fromHSL(h: h, s: s, l: mid)
            if candidate.contrastRatio(against: background) >= minimumRatio {
                best = candidate
                if bgLight { low = mid } else { high = mid }
            } else {
                if bgLight { high = mid } else { low = mid }
            }
        }
        return best
    }

    /// Blends `self` toward `other` by `amount` in `[0, 1]`.
    public func blended(toward other: GhosttyRGB, amount: Double) -> GhosttyRGB {
        let t = min(max(amount, 0.0), 1.0)
        let nr = Double(r) + (Double(other.r) - Double(r)) * t
        let ng = Double(g) + (Double(other.g) - Double(g)) * t
        let nb = Double(b) + (Double(other.b) - Double(b)) * t
        return GhosttyRGB(
            r: UInt8(clamping: Int(nr.rounded())),
            g: UInt8(clamping: Int(ng.rounded())),
            b: UInt8(clamping: Int(nb.rounded()))
        )
    }

    private func toHSL() -> (Double, Double, Double) {
        let rf = Double(r) / 255.0
        let gf = Double(g) / 255.0
        let bf = Double(b) / 255.0
        let maxC = max(rf, max(gf, bf))
        let minC = min(rf, min(gf, bf))
        let l = (maxC + minC) * 0.5
        let delta = maxC - minC
        guard delta > 0.0001 else { return (0.0, 0.0, l) }
        let s = l > 0.5 ? delta / (2.0 - maxC - minC) : delta / (maxC + minC)
        var h: Double
        if maxC == rf {
            h = (gf - bf) / delta + (gf < bf ? 6.0 : 0.0)
        } else if maxC == gf {
            h = (bf - rf) / delta + 2.0
        } else {
            h = (rf - gf) / delta + 4.0
        }
        h /= 6.0
        return (h, s, l)
    }

    private static func fromHSL(h: Double, s: Double, l: Double) -> GhosttyRGB {
        guard s > 0.0001 else {
            let v = UInt8(clamping: Int((l * 255.0).rounded()))
            return GhosttyRGB(r: v, g: v, b: v)
        }
        let q = l < 0.5 ? l * (1.0 + s) : l + s - l * s
        let p = 2.0 * l - q
        func channel(_ tIn: Double) -> UInt8 {
            var t = tIn
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            let v: Double
            if t < 1.0 / 6.0 { v = p + (q - p) * 6.0 * t }
            else if t < 0.5 { v = q }
            else if t < 2.0 / 3.0 { v = p + (q - p) * (2.0 / 3.0 - t) * 6.0 }
            else { v = p }
            return UInt8(clamping: Int((v * 255.0).rounded()))
        }
        return GhosttyRGB(r: channel(h + 1.0 / 3.0), g: channel(h), b: channel(h - 1.0 / 3.0))
    }

    public static let defaultForeground = GhosttyRGB(r: 0xE6, g: 0xE8, b: 0xEE)
    public static let defaultBackground = GhosttyRGB(r: 0x14, g: 0x16, b: 0x1B)
    public static let defaultCursor = GhosttyRGB(r: 0x8B, g: 0xB4, b: 0xFF)
}
