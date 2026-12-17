import Foundation

/// WCAG 2.x contrast of 0xRRGGBB colours, plus the colour arithmetic built on it.
public enum Contrast {
    /// sRGB channels in 0...1.
    public static func components(_ rgb: UInt32) -> [Double] {
        [(rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF].map { Double($0) / 255 }
    }

    public static func luminance(_ components: [Double]) -> Double {
        let linear = components.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    public static func luminance(_ rgb: UInt32) -> Double {
        luminance(components(rgb))
    }

    /// Composites the foreground over its background per sRGB channel before linearization.
    public static func ratio(foreground: UInt32, opacity: Double = 1, background: UInt32) -> Double {
        let top = components(foreground)
        let bottom = components(background)
        let blended = zip(top, bottom).map { opacity * $0 + (1 - opacity) * $1 }
        let a = luminance(blended)
        let b = luminance(bottom)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// `amount` 0 is `base`, 1 is `tint`; rounded to the nearest channel value.
    public static func mix(_ base: UInt32, _ tint: UInt32, amount: Double) -> UInt32 {
        let t = amount.isNaN ? 0 : min(max(amount, 0), 1)
        let channels = zip(components(base), components(tint)).map { b, c in
            UInt32(((b + (c - b) * t) * 255).rounded())
        }
        return pack(channels)
    }

    /// The colour itself when it reaches `minimum` on every background, otherwise its HSL lightness raised in
    /// steps of 0.01 (hue and saturation kept) until it does; white at worst.
    public static func lightened(_ rgb: UInt32, toReach minimum: Double, against backgrounds: [UInt32]) -> UInt32 {
        let rgb = rgb & 0xFFFFFF
        func reaches(_ candidate: UInt32) -> Bool {
            backgrounds.allSatisfy { ratio(foreground: candidate, background: $0) >= minimum }
        }
        if reaches(rgb) { return rgb }
        let (hue, saturation, lightness) = hsl(rgb)
        var step = 1
        while lightness + Double(step) * 0.01 < 1 {
            let candidate = fromHSL(hue, saturation, lightness + Double(step) * 0.01)
            if reaches(candidate) { return candidate }
            step += 1
        }
        return 0xFFFFFF
    }

    /// Hue in 0..<360, saturation and lightness in 0...1.
    static func hsl(_ rgb: UInt32) -> (Double, Double, Double) {
        let c = components(rgb)
        let high = c.max()!, low = c.min()!
        let lightness = (high + low) / 2
        let delta = high - low
        guard delta > 0 else { return (0, 0, lightness) }
        let saturation = delta / (1 - abs(2 * lightness - 1))
        let hue: Double
        if high == c[0] {
            hue = 60 * ((c[1] - c[2]) / delta).truncatingRemainder(dividingBy: 6)
        } else if high == c[1] {
            hue = 60 * ((c[2] - c[0]) / delta + 2)
        } else {
            hue = 60 * ((c[0] - c[1]) / delta + 4)
        }
        return (hue < 0 ? hue + 360 : hue, saturation, lightness)
    }

    static func fromHSL(_ hue: Double, _ saturation: Double, _ lightness: Double) -> UInt32 {
        let chroma = (1 - abs(2 * lightness - 1)) * saturation
        let x = chroma * (1 - abs((hue / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = lightness - chroma / 2
        let (r, g, b): (Double, Double, Double) = switch hue {
        case ..<60: (chroma, x, 0)
        case ..<120: (x, chroma, 0)
        case ..<180: (0, chroma, x)
        case ..<240: (0, x, chroma)
        case ..<300: (x, 0, chroma)
        default: (chroma, 0, x)
        }
        return pack([r, g, b].map { UInt32((min(max($0 + m, 0), 1) * 255).rounded()) })
    }

    private static func pack(_ channels: [UInt32]) -> UInt32 {
        (channels[0] << 16) | (channels[1] << 8) | channels[2]
    }
}
