import AppKit
import SwiftUI

enum PreflightTheme {
    static let canvas = adaptive(light: 0xFAF3E9, dark: 0x241B17)
    static let surface = adaptive(light: 0xFFF8EF, dark: 0x382A23)
    static let ink = adaptive(light: 0x35251E, dark: 0xFAE9DD)
    static let accent = adaptive(light: 0xA6482F, dark: 0xF0A080)
    static let highlight = adaptive(light: 0xD97757, dark: 0xA95135)
    static let action = adaptive(light: 0xAC4932, dark: 0xB65135)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}
