import SwiftUI

// The Liquid Glass look, in one place. On iOS 26 these use the system glass; on older systems they fall back to
// blurred materials so the app still looks the same family.

/// The backdrop of every screen: the theme colour with a soft glow of the accent, edge to edge (under the bars too).
struct AmbientBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            Theme.bg
            RadialGradient(colors: [Theme.accent.opacity(scheme == .dark ? 0.20 : 0.14), .clear],
                           center: UnitPoint(x: 0.1, y: -0.05), startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Theme.accent.opacity(scheme == .dark ? 0.08 : 0.06), .clear],
                           center: UnitPoint(x: 1, y: 1), startRadius: 0, endRadius: 600)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

extension View {
    /// The shared backdrop, full-bleed. Use instead of a plain colour so no screen ever shows bars at its edges.
    func pulseBackground() -> some View {
        self.frame(maxWidth: .infinity, maxHeight: .infinity).background { AmbientBackground() }
    }

    /// A frosted content card: translucent fill and a hairline edge.
    func frostedCard(radius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6))
    }

    /// Liquid Glass in a shape (controls, floating bars, chips).
    @ViewBuilder
    func glass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(Self.glassStyle(tint: tint, interactive: interactive), in: shape)
        } else {
            self.legacyGlass(in: shape, tint: tint)
        }
        #else
        self.legacyGlass(in: shape, tint: tint)
        #endif
    }

    func glassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        glass(in: Capsule(), tint: tint, interactive: interactive)
    }

    func glassCircle(tint: Color? = nil, interactive: Bool = true) -> some View {
        glass(in: Circle(), tint: tint, interactive: interactive)
    }

    func glassRounded(_ radius: CGFloat = 22, tint: Color? = nil, interactive: Bool = false) -> some View {
        glass(in: RoundedRectangle(cornerRadius: radius, style: .continuous), tint: tint, interactive: interactive)
    }

    /// System glass buttons on iOS 26, bordered ones before.
    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        }
        #else
        if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        #endif
    }

    private func legacyGlass<S: Shape>(in shape: S, tint: Color?) -> some View {
        self
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let t = tint { shape.fill(t.opacity(0.55)) }
                }
            }
            .overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 0.6))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    fileprivate static func glassStyle(tint: Color?, interactive: Bool) -> Glass {
        var g = Glass.regular
        if let t = tint { g = g.tint(t) }
        if interactive { g = g.interactive() }
        return g
    }
    #endif
}

/// A big round glass control (Now Playing, page headers).
struct GlassIconButton: View {
    let symbol: String
    var size: CGFloat = 44
    var tint: Color? = nil
    var color: Color? = nil
    var label: String = ""
    let action: () -> Void
    var body: some View {
        Button { tap(); action() } label: {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(color ?? (tint == nil ? Color.primary : Color.black))
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassCircle(tint: tint)
        .accessibilityLabel(label)
    }
}

/// The two wide buttons on album / playlist / mix pages: Play and Shuffle.
struct PlayShuffleBar: View {
    let play: () -> Void
    let shuffle: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Button { tap(.medium); play() } label: {
                Label("Play", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity).frame(height: 48)
                    .foregroundStyle(Color.black)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassCapsule(tint: Theme.accent, interactive: true)
            Button { tap(.medium); shuffle() } label: {
                Label("Shuffle", systemImage: "shuffle").font(.headline).frame(maxWidth: .infinity).frame(height: 48)
                    .foregroundStyle(Theme.accent)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassCapsule(interactive: true)
        }
    }
}
