import AppKit
import StellwerkCore
import SwiftUI

/// Colours of the design canvas (docs/design/Main.dc.html).
enum Theme {
    /// The hex values; ContrastTests measure these.
    enum Hex {
        static let background: UInt32 = 0x0F1115
        static let sidebar: UInt32 = 0x161A21
        static let surface: UInt32 = 0x1D222B
        static let hover: UInt32 = 0x262C37
        static let selectedRow: UInt32 = 0x232A36
        static let border: UInt32 = 0x2A303B
        static let inputBorder: UInt32 = 0x5B6880
        static let separator: UInt32 = 0x3A4250
        static let text: UInt32 = 0xE6E8EC
        static let secondaryText: UInt32 = 0x9AA3B2
        static let labelText: UInt32 = 0xC5CBD6
        static let accent: UInt32 = 0x7DB3FF
        static let waiting: UInt32 = 0xF5A623
        static let done: UInt32 = 0x6FCF97
        static let ended: UInt32 = 0xB39DDB
        static let error: UInt32 = 0xFF8A80
        static let errorBorder: UInt32 = 0x5A3431
        static let warningBackground: UInt32 = 0x1B1810
        static let warningBorder: UInt32 = 0x5A4A1E
        static let infoBackground: UInt32 = 0x14202F
        static let infoBorder: UInt32 = 0x2F4A6B
    }

    static let background = Color(hex: Hex.background)
    static let sidebar = Color(hex: Hex.sidebar)
    static let surface = Color(hex: Hex.surface)
    static let hover = Color(hex: Hex.hover)
    static let selectedRow = Color(hex: Hex.selectedRow)
    static let border = Color(hex: Hex.border)
    static let inputBorder = Color(hex: Hex.inputBorder)
    static let separator = Color(hex: Hex.separator)
    static let text = Color(hex: Hex.text)
    static let secondaryText = Color(hex: Hex.secondaryText)
    static let labelText = Color(hex: Hex.labelText)
    static let accent = Color(hex: Hex.accent)
    static let waiting = Color(hex: Hex.waiting)
    static let done = Color(hex: Hex.done)
    static let ended = Color(hex: Hex.ended)
    static let error = Color(hex: Hex.error)
    static let errorBorder = Color(hex: Hex.errorBorder)
    static let warningBackground = Color(hex: Hex.warningBackground)
    static let warningBorder = Color(hex: Hex.warningBorder)
    static let infoBackground = Color(hex: Hex.infoBackground)
    static let infoBorder = Color(hex: Hex.infoBorder)
    /// Keyboard focus of sidebar rows and group headers.
    static let focusRingOpacity = 0.6
    static let focusRing = accent.opacity(focusRingOpacity)

    static let backgroundNS = NSColor(hex: Hex.background)
    static let textNS = NSColor(hex: Hex.text)
    static let accentNS = NSColor(hex: Hex.accent)

    /// A group colour as dots, headers and the terminal tint show it: lightened until it reaches 3:1 on every
    /// surface it is drawn on. Palette entries already do and stay as they are.
    static func groupDisplay(_ color: GroupColor) -> UInt32 {
        Contrast.lightened(
            color.rgb, toReach: 3.0, against: [Hex.background, Hex.sidebar, Hex.surface, Hex.selectedRow, Hex.hover]
        )
    }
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
