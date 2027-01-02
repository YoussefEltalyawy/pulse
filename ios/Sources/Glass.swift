import SwiftUI
import CoreText

// The Liquid Glass look, in one place. On iOS 26 these use the system glass; on older systems they fall back to
// blurred materials so the app still looks the same family.

/// The backdrop of every screen: the theme colour with a soft glow of the accent, edge to edge (under the bars too).
struct AmbientBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            Theme.bg
            RadialGradient(colors: [Theme.accent.opacity(Look.talyo ? 0.06 : scheme == .dark ? 0.10 : 0.07), .clear],
                           center: UnitPoint(x: 0.1, y: -0.05), startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Theme.accent.opacity(scheme == .dark ? 0.04 : 0.03), .clear],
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
            .overlay(shape.strokeBorder(Color.primary.opacity(Look.talyo ? 0 : 0.08), lineWidth: 0.6))
            .litEdge(shape)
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
                    .foregroundStyle(Theme.ink)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassCapsule(interactive: true)
        }
    }
}

// MARK: - navigation

extension EnvironmentValues {
    /// The current tab's navigation path. Grid and shelf tiles push through it: several NavigationLinks in one
    /// list row all fire together when the row is tapped, which pushed a stack of pages at once.
    @Entry var navPath: Binding<NavigationPath>? = nil
}

/// A tile that opens a page. Use instead of NavigationLink inside grids and shelves.
struct PushLink<V: Hashable, Label: View>: View {
    @Environment(\.navPath) private var path
    let value: V
    @ViewBuilder let label: () -> Label
    var body: some View {
        if let path {
            Button { tap(); path.wrappedValue.append(value) } label: { label() }.buttonStyle(.plain)
        } else {
            NavigationLink(value: value) { label() }.buttonStyle(.plain)
        }
    }
}

// MARK: - Arabic text

extension String {
    var isArabic: Bool {
        unicodeScalars.contains { s in
            let v = s.value
            return (0x0600...0x06FF).contains(v) || (0x0750...0x077F).contains(v) || (0x08A0...0x08FF).contains(v)
                || (0xFB50...0xFDFF).contains(v) || (0xFE70...0xFEFF).contains(v)
        }
    }
}

enum ArabicFont {
    /// Registers the Thmanyah faces bundled in Fonts/ (fetched at build time; the app falls back to the system font without them).
    static func register() {
        for u in Bundle.main.urls(forResourcesWithExtension: "otf", subdirectory: "Fonts") ?? [] {
            CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil)
        }
    }

    static func name(_ w: Font.Weight) -> String {
        switch w {
        case .ultraLight, .thin, .light: return "thmanyahsans-Light"
        case .medium: return "thmanyahsans-Medium"
        case .semibold, .bold: return "thmanyahsans-Bold"
        case .heavy, .black: return "thmanyahsans-Black"
        default: return "thmanyahsans-Regular"
        }
    }

    static func uiStyle(_ s: Font.TextStyle) -> UIFont.TextStyle {
        switch s {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .callout: return .callout
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        default: return .body
        }
    }
}

extension Font {
    /// The system font, or Thmanyah Sans when the text is Arabic.
    static func ar(_ text: String, _ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font {
        guard text.isArabic else { return .system(style, weight: weight) }
        let size = UIFont.preferredFont(forTextStyle: ArabicFont.uiStyle(style)).pointSize
        return .custom(ArabicFont.name(weight), size: size, relativeTo: style)
    }

    /// The name at the top of an album, artist or playlist page: a serif in Talyo's theme.
    static func pageTitle(_ text: String) -> Font {
        Look.talyo ? (text.isArabic ? .ar(text, .title2, .bold) : .system(.title2, design: .serif, weight: .semibold)) : .title2.bold()
    }
}
