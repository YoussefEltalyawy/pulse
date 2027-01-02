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

func adaptive(dark: UIColor, light: UIColor) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
}

/// Colours from the web app. Backgrounds and text follow the theme (Settings → Appearance); the accent follows the chosen colour.
enum Theme {
    /// Brighter version of the requested #008994, readable on dark backgrounds.
    static let pulseHex = "00c7d9"
    static let pulse = Color(hex: pulseHex)
    /// The colours that differ between the two themes.
    struct Palette { let bg, surface, muted, text: Color }
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> UIColor { UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: a) }
    private static let pulsePalette = Palette(
        bg: adaptive(dark: rgb(12, 12, 15), light: rgb(244, 241, 236)),
        surface: adaptive(dark: UIColor(white: 1, alpha: 0.075), light: UIColor(white: 0, alpha: 0.045)),
        muted: adaptive(dark: UIColor(white: 1, alpha: 0.6), light: UIColor(white: 0, alpha: 0.55)),
        text: Color.primary)
    /// Warm cream on a near-black touched by the accent; by day, dark teal ink on cream paper.
    private static let talyoPalette = Palette(
        bg: adaptive(dark: rgb(10, 17, 18), light: rgb(231, 230, 222)),
        surface: adaptive(dark: rgb(255, 255, 250, 0.05), light: rgb(246, 245, 238)),
        muted: adaptive(dark: rgb(240, 238, 222, 0.64), light: rgb(16, 38, 40, 0.68)),
        text: adaptive(dark: rgb(240, 238, 222), light: rgb(16, 38, 40)))
    static func palette(talyo: Bool) -> Palette { talyo ? talyoPalette : pulsePalette }
    private static var now: Palette { palette(talyo: Look.talyo) }

    static var bg: Color { now.bg }
    static let placeholder = Color.primary.opacity(0.07)
    /// Cards and tiles: see-through so the backdrop glows through them, like frosted glass.
    static var surface: Color { now.surface }
    static var muted: Color { now.muted }
    static var text: Color { now.text }
    /// The accent as text.
    static var ink: Color { Look.talyo ? Look.shared.ink ?? accent : accent }

    // the edge of Talyo's cards: lit at the top left, a little less at the bottom right, hardly there in between
    static let edgeLit = adaptive(dark: rgb(255, 255, 250, 0.18), light: rgb(255, 255, 252))
    static let edge = adaptive(dark: rgb(255, 255, 250, 0.055), light: rgb(255, 255, 252, 0.8))
    static let edgeLow = adaptive(dark: rgb(255, 255, 250, 0.15), light: rgb(255, 255, 252))
    /// Paper cards lift off the page by day.
    private static let paperShadow = adaptive(dark: .clear, light: rgb(16, 38, 40, 0.13))
    static var lift: Color { Look.talyo ? paperShadow : .clear }
    /// A solid fill where a card must not be see-through.
    static let talyoSolid = adaptive(dark: rgb(21, 33, 35), light: rgb(246, 245, 238))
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
