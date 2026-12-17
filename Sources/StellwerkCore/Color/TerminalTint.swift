import Foundation

/// The terminal background of a grouped session: the base mixed with the group colour at a small strength.
public enum TerminalTint {
    /// The largest step at which every terminal colour keeps its contrast on every tint (ContrastTests).
    public static let safeStrength = 0.11
    /// Above `safeStrength` the user accepts weaker contrast (Settings warns).
    public static let maxStrength = 0.5
    public static let defaultStrength = 0.06

    /// Compared in whole percent, the slider's step, so 0.11 from a slider is not above 0.11.
    public static func exceedsSafeStrength(_ strength: Double) -> Bool {
        (clamp(strength) * 100).rounded() > (safeStrength * 100).rounded()
    }

    public static func clamp(_ strength: Double) -> Double {
        strength.isNaN ? defaultStrength : min(max(strength, 0), maxStrength)
    }

    public static func background(base: UInt32, tint: UInt32?, strength: Double) -> UInt32 {
        let strength = clamp(strength)
        guard let tint, strength > 0 else { return base }
        return Contrast.mix(base, tint, amount: strength)
    }
}
