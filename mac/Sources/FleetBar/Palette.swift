import AppKit
import FleetCore
import SwiftUI

enum Palette {
    private static func adaptive(_ light: Int, _ dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
    }

    static let surface = Color(nsColor: adaptive(0xFCFCFD, 0x222326))
    static let track = Color(nsColor: adaptive(0xE2E3E7, 0x393A3F))
    static let cpu = Color(nsColor: adaptive(0x006BC4, 0x38A6FF))
    static let ram = Color(nsColor: adaptive(0x6046C3, 0x9785FF))
    static let temperature = Color(nsColor: adaptive(0x007874, 0x54C9C4))
    static let download = Color(nsColor: adaptive(0x00689C, 0x57C7FF))
    static let upload = Color(nsColor: adaptive(0x6444B2, 0xB5A2FF))

    // Separate foreground and fill shades keep small digits legible.
    static func foreground(_ level: ReadingLevel) -> NSColor {
        switch level {
        case .elevated: adaptive(0x795300, 0xFFD05C)
        case .high: adaptive(0x994200, 0xFF9F50)
        case .critical: adaptive(0xB4162E, 0xFF686F)
        case .normal: .labelColor
        case .missing: .secondaryLabelColor
        }
    }

    static func text(_ level: ReadingLevel, normal: Color = .primary) -> Color {
        level == .normal ? normal : Color(nsColor: foreground(level))
    }

    static func fill(_ level: ReadingLevel, normal: Color) -> Color {
        switch level {
        case .elevated: Color(nsColor: adaptive(0x936500, 0xFFCA40))
        case .high: Color(nsColor: adaptive(0xB04A00, 0xFF9235))
        case .critical: Color(nsColor: adaptive(0xCC1634, 0xFF535D))
        case .normal: normal
        case .missing: .secondary
        }
    }
}
