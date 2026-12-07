import AppKit
import SwiftUI

/// Colours of the design canvas (docs/design/Main.dc.html).
enum Theme {
    static let background = Color(hex: 0x0F1115)
    static let sidebar = Color(hex: 0x161A21)
    static let surface = Color(hex: 0x1D222B)
    static let hover = Color(hex: 0x262C37)
    static let selectedRow = Color(hex: 0x232A36)
    static let border = Color(hex: 0x2A303B)
    static let separator = Color(hex: 0x3A4250)
    static let text = Color(hex: 0xE6E8EC)
    static let secondaryText = Color(hex: 0x9AA3B2)
    static let labelText = Color(hex: 0xC5CBD6)
    static let accent = Color(hex: 0x7DB3FF)
    static let waiting = Color(hex: 0xF5A623)
    static let done = Color(hex: 0x6FCF97)
    static let error = Color(hex: 0xFF8A80)
    static let errorBorder = Color(hex: 0x5A3431)
    static let warningBackground = Color(hex: 0x1B1810)
    static let warningBorder = Color(hex: 0x5A4A1E)
    static let infoBackground = Color(hex: 0x14202F)
    static let infoBorder = Color(hex: 0x2F4A6B)

    static let backgroundNS = NSColor(hex: 0x0F1115)
    static let textNS = NSColor(hex: 0xE6E8EC)
    static let accentNS = NSColor(hex: 0x7DB3FF)
}

extension Color {
    init(hex: UInt32) {
        self.init(nsColor: NSColor(hex: hex))
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: 1
        )
    }
}
