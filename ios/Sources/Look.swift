import SwiftUI
import Observation

/// The app's two themes: Pulse's own, and Talyo's. A theme changes colours, the edge of cards and the lettering of titles,
/// never where things are. Reading it in a view's body is enough to follow a change made in Settings.
@Observable
final class Look: @unchecked Sendable {              // only changed on the main thread, from Settings
    static let shared = Look()
    static var talyo: Bool { shared.talyo }
    static let key = "look"

    private(set) var talyo = UserDefaults.standard.string(forKey: Look.key) == "talyo"
    /// The accent as text. On Talyo's light canvas the plain accent is too pale to read.
    private(set) var ink: Color?

    @MainActor func choose(talyo on: Bool) {
        UserDefaults.standard.set(on ? "talyo" : "pulse", forKey: Self.key)
        withAnimation(.easeInOut(duration: 0.35)) { talyo = on }
        dressTitles()
    }

    /// hex: the accent chosen in Settings, or "art" when it follows the cover.
    @MainActor func follow(accent hex: String) {
        ink = hex == "art" ? nil : adaptive(dark: UIColor(Color(hex: hex)), light: UIColor(Color(hex: hex)).mixed(with: UIColor(red: 0, green: 40 / 255, blue: 44 / 255, alpha: 1), 0.48))
    }

    /// The large title at the top of a page is UIKit's, so it is dressed there: a serif in Talyo's theme.
    @MainActor func dressTitles(launching: Bool = false) {
        var dress: [NSAttributedString.Key: Any]?
        if talyo {
            let size = UIFont.preferredFont(forTextStyle: .largeTitle).pointSize
            let plain = UIFont.systemFont(ofSize: size, weight: .semibold)
            dress = [.font: plain.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? plain, .foregroundColor: UIColor(Theme.text)]
        }
        UINavigationBar.appearance().largeTitleTextAttributes = dress
        if launching { return }                           // nothing is on screen yet, and there is no UIApplication to ask
        func bars(_ v: UIView) { if let b = v as? UINavigationBar { b.largeTitleTextAttributes = dress }; v.subviews.forEach(bars) }
        for s in UIApplication.shared.connectedScenes { (s as? UIWindowScene)?.windows.forEach(bars) }
    }
}

private extension UIColor {
    func mixed(with o: UIColor, _ part: CGFloat) -> UIColor {
        var a = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0)), b = a
        getRed(&a.0, green: &a.1, blue: &a.2, alpha: &a.3)
        o.getRed(&b.0, green: &b.1, blue: &b.2, alpha: &b.3)
        return UIColor(red: a.0 + (b.0 - a.0) * part, green: a.1 + (b.1 - a.1) * part, blue: a.2 + (b.2 - a.2) * part, alpha: 1)
    }
}

/// Talyo's glass edge: a fine line that catches the light at two opposite corners.
struct LitEdge<S: InsettableShape>: View {
    let shape: S
    var body: some View {
        shape.strokeBorder(LinearGradient(stops: [.init(color: Theme.edgeLit, location: 0), .init(color: Theme.edge, location: 0.36),
                                                  .init(color: Theme.edge, location: 0.68), .init(color: Theme.edgeLow, location: 1)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            .allowsHitTesting(false)
    }
}

extension View {
    /// The fill of a card or tile, with the lit edge in Talyo's theme.
    func surface<S: InsettableShape>(in shape: S) -> some View {
        background { shape.fill(Theme.surface).shadow(color: Theme.lift, radius: 5, y: 2) }.litEdge(shape)
    }
    func litEdge<S: InsettableShape>(_ shape: S) -> some View { overlay { if Look.talyo { LitEdge(shape: shape) } } }
}

/// The two themes side by side in Settings, each drawn in its own colours.
struct LookPicker: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 12) {
            choice("Pulse", talyo: false)
            choice("Talyo's", talyo: true)
        }
        .padding(.vertical, 6)
    }

    private func choice(_ name: String, talyo: Bool) -> some View {
        let on = Look.talyo == talyo, card = RoundedRectangle(cornerRadius: 14, style: .continuous), c = Theme.palette(talyo: talyo)
        return Button { tap(); Look.shared.choose(talyo: talyo) } label: {
            VStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Good evening").font(.system(size: 13, weight: talyo ? .semibold : .bold, design: talyo ? .serif : .default)).foregroundStyle(c.text)
                    HStack(spacing: 7) {
                        ForEach(0..<2, id: \.self) { i in
                            let tile = RoundedRectangle(cornerRadius: 7, style: .continuous)
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 3).fill(i == 0 ? Theme.accent : c.muted.opacity(0.5)).frame(width: 14, height: 14)
                                Capsule().fill(c.muted.opacity(0.6)).frame(height: 4)
                            }
                            .padding(6)
                            .background(c.surface, in: tile)
                            .overlay { if talyo { LitEdge(shape: tile) } }
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(c.bg, in: card)
                .overlay(card.strokeBorder(on ? Theme.accent : Color.primary.opacity(0.12), lineWidth: on ? 2 : 1))
                Text(name).font(.subheadline.weight(on ? .semibold : .regular)).foregroundStyle(on ? Theme.text : Theme.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name) theme")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(talyo ? "look-talyo" : "look-pulse")
    }
}
