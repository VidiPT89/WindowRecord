import AppKit
import SwiftUI

/// A colour for each appearance, with a stronger pair for people who ask the system for more contrast.
struct Shade {
    typealias Ink = (hex: UInt32, alpha: Double)
    let light: Ink, dark: Ink, strongLight: Ink, strongDark: Ink

    func color(isDark: Bool, isStrong: Bool) -> NSColor {
        let ink = isDark ? (isStrong ? strongDark : dark) : (isStrong ? strongLight : light)
        return NSColor(hex: ink.hex, alpha: ink.alpha)
    }
}

extension Color {
    /// Changes with the appearance of the window it is drawn in.
    init(_ shade: Shade) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            shade.color(isDark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua, isStrong: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
        })
    }

    init(light: UInt32, dark: UInt32) { self.init(Shade(light: (light, 1), dark: (dark, 1), strongLight: (light, 1), strongDark: (dark, 1))) }

    init(hex: UInt32, alpha: Double = 1) { self.init(nsColor: NSColor(hex: hex, alpha: alpha)) }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(srgbRed: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
    }
}

/// Every colour, size, space and duration of the app.
enum Tokens {
    enum Palette {
        static let background = Color(light: 0xF6F4F1, dark: 0x0F0E13)
        static let surface = Color(light: 0xFFFFFF, dark: 0x1A1920)
        static let raised = Color(light: 0xFFFFFF, dark: 0x24222B)
        static let well = Color(light: 0xEDE9E4, dark: 0x131218)
        static let text = Color(light: 0x17151C, dark: 0xF5F3F0)
        static let secondaryShade = Shade(light: (0x56525F, 1), dark: (0xB1ACBA, 1), strongLight: (0x2B2832, 1), strongDark: (0xE4E0EA, 1))
        static let secondary = Color(secondaryShade)
        static let stroke = Color(Shade(light: (0x17151C, 0.1), dark: (0xFFFFFF, 0.1), strongLight: (0x17151C, 0.6), strongDark: (0xFFFFFF, 0.6)))
        /// Only for recording and for the brand.
        static let record = Color(light: 0xD93A2B, dark: 0xFF5A47)
        static let amber = Color(light: 0xA86200, dark: 0xFFB04A)
        static let lens = Color(light: 0x2F62D9, dark: 0x7FA2FF)
        static let success = Color(light: 0x0E8060, dark: 0x45D6A5)
        static let onAccent = Color(light: 0xFFFFFF, dark: 0x17151C)
        /// The opening, the overlays and the floating bar are dark in both modes.
        static let night = Color(hex: 0x0F0E13)
        /// What floats over a picture: solid for people who ask the system for less transparency.
        static func veil(_ opacity: Double) -> Color {
            NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? night : night.opacity(opacity)
        }
        static let nightRaised = Color(hex: 0x24222B)
        static let paper = Color(hex: 0xF5F3F0)
        static let paperSoft = Color(hex: 0xB1ACBA)
        static let nightRecord = Color(hex: 0xFF5A47)
        static let nightAmber = Color(hex: 0xFFB04A)
        static let nightLens = Color(hex: 0x7FA2FF)
        static let nightSuccess = Color(hex: 0x45D6A5)
    }

    enum Space {
        static let xxs: CGFloat = 2, xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16
        static let xl: CGFloat = 24, xxl: CGFloat = 32, xxxl: CGFloat = 48
    }

    enum Radius {
        static let small: CGFloat = 6, medium: CGFloat = 10, large: CGFloat = 16, huge: CGFloat = 24
    }

    enum Size {
        static let windowMin = CGSize(width: 980, height: 640)
        static let windowIdeal = CGSize(width: 1240, height: 800)
        static let sidebar: CGFloat = 210
        static let modeCard: CGFloat = 176
        static let recordButton: CGFloat = 52
        static let thumbnail = CGSize(width: 240, height: 150)
        static let inspector: CGFloat = 300
        static let track: CGFloat = 30
        static let clipTrack: CGFloat = 54
        static let trackLabel: CGFloat = 30
        static let settings = CGSize(width: 680, height: 560)
        static let sheet: CGFloat = 520
        static let bar = CGSize(width: 520, height: 60)
        static let pill = CGSize(width: 116, height: 40)
        static let menuPanel: CGFloat = 384
        static let logo: CGFloat = 96
    }

    enum Typography {
        static let display = Font.system(size: 28, weight: .bold, design: .rounded)
        static let title = Font.system(size: 20, weight: .bold, design: .rounded)
        static let headline = Font.system(size: 15, weight: .semibold, design: .rounded)
        static let body = Font.system(size: 13)
        static let strong = Font.system(size: 13, weight: .semibold)
        static let caption = Font.system(size: 11)
        static let captionStrong = Font.system(size: 11, weight: .semibold)
        static let clock = Font.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit()
        static let countdown = Font.system(size: 190, weight: .bold, design: .rounded).monospacedDigit()
        static let splashName = Font.system(size: 46, weight: .bold, design: .rounded)
        static let splashCredit = Font.system(size: 15, weight: .medium, design: .rounded)
        static let splashLink = Font.system(size: 13, weight: .regular, design: .rounded)
    }

    enum Motion {
        static let quick = Animation.easeOut(duration: 0.16)
        static let ease = Animation.easeInOut(duration: 0.26)
        static let spring = Animation.spring(response: 0.34, dampingFraction: 0.82)
        static let elastic = Animation.spring(response: 0.36, dampingFraction: 0.66)
        static let hero = Animation.spring(response: 0.42, dampingFraction: 0.88)
        static let splash = 3.1
        static let reducedSplash = 1.2
        static let pillDelay = 4.0

        /// A plain fade when Reduce Motion is on.
        static func adaptive(_ animation: Animation, _ reduceMotion: Bool) -> Animation { reduceMotion ? .easeInOut(duration: 0.2) : animation }
    }
}
