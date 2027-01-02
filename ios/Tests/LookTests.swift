import Testing
import SwiftUI
import UIKit
@testable import Pulse

/// Pulse's own theme must stay exactly as it was, and choosing a theme must change the colours and be remembered.
@MainActor @Suite(.serialized) struct LookTests {
    private func rgba(_ c: Color, _ style: UIUserInterfaceStyle) -> [Int] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map { Int(($0 * 255).rounded()) } + [Int((a * 1000).rounded())]
    }

    @Test func pulseKeepsItsColours() {
        let p = Theme.palette(talyo: false)
        #expect(rgba(p.bg, .dark) == [12, 12, 15, 1000])
        #expect(rgba(p.bg, .light) == [244, 241, 236, 1000])
        #expect(rgba(p.surface, .dark) == [255, 255, 255, 75])
        #expect(rgba(p.muted, .light) == [0, 0, 0, 550])
    }

    @Test func choosingAThemeIsRemembered() {
        let before = UserDefaults.standard.string(forKey: Look.key)
        defer { Look.shared.choose(talyo: false); UserDefaults.standard.set(before, forKey: Look.key) }
        Look.shared.choose(talyo: true)
        #expect(UserDefaults.standard.string(forKey: Look.key) == "talyo")
        #expect(rgba(Theme.bg, .dark) == [10, 17, 18, 1000])
        #expect(UINavigationBar.appearance().largeTitleTextAttributes?[.font] != nil)
        Look.shared.choose(talyo: false)
        #expect(rgba(Theme.bg, .dark) == [12, 12, 15, 1000])
        #expect(UINavigationBar.appearance().largeTitleTextAttributes == nil)
    }
}
