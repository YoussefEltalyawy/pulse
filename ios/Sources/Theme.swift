import SwiftUI

extension Color {
    /// "#rrggbb" to a colour.
    init(hex: String) {
        var h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if h.count != 6 { h = Theme.pulseHex }
        let n = UInt32(h, radix: 16) ?? UInt32(Theme.pulseHex, radix: 16) ?? 0x00c7d9
        self.init(red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
    }
    /// A colour back to "#rrggbb".
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

private func adaptive(dark: UIColor, light: UIColor) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
}

/// Colours from the web app. Backgrounds and text follow the theme (Settings → Appearance); the accent follows the chosen colour.
enum Theme {
    /// Brighter version of the requested #008994, readable on dark backgrounds.
    static let pulseHex = "00c7d9"
    static let pulse = Color(hex: pulseHex)
    static let bg = adaptive(dark: UIColor(red: 12 / 255, green: 12 / 255, blue: 15 / 255, alpha: 1),
                             light: UIColor(red: 244 / 255, green: 241 / 255, blue: 236 / 255, alpha: 1))
    /// Cards and tiles: see-through so the backdrop glows through them, like frosted glass.
    static let placeholder = Color.primary.opacity(0.07)
    static let surface = adaptive(dark: UIColor(white: 1, alpha: 0.075), light: UIColor(white: 0, alpha: 0.045))
    static let muted = adaptive(dark: UIColor(white: 1, alpha: 0.6), light: UIColor(white: 0, alpha: 0.55))
    /// The tint set at the top of the app, so a change in Settings shows straight away.
    static var accent: Color { Color.accentColor }
}

let accentChoices: [(name: String, hex: String)] = [
    ("Pulse", "#00c7d9"), ("Deep Teal", "#008994"), ("Ice", "#80f2ff"), ("Periwinkle", "#7c8cff"),
    ("Mint", "#2dd4a7"), ("Rose", "#ff5c8a"), ("Violet", "#a78bfa"), ("Amber", "#f5c542"),
]

/// "1 song" or "5 songs".
func songsLabel(_ n: Int) -> String { n == 1 ? "1 song" : "\(n) songs" }

@MainActor
func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
    UIImpactFeedbackGenerator(style: style).impactOccurred()
}
