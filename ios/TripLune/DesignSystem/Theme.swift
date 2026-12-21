import SwiftUI

/// TripLune's visual language, "Modern Travel Journal": warm paper and ink, one terracotta accent, atlas-blue routes,
/// New York serif for editorial titles, SF Pro for interface text, big photography, and Liquid Glass only on navigation
/// and controls that float over imagery or maps (never on reading surfaces). Tokens and contrast: docs/DESIGN_SYSTEM.md.
nonisolated enum Lune {
    // MARK: Colors (asset catalog, light/dark/high-contrast)
    static let accent = Color.accentColor                 // terracotta for text, links, selection
    static let accentFill = Color("LuneAccentFill")        // fill under white labels (primary actions)
    static let coral = Color("LuneCoral")                  // warm highlight (text-safe)
    static let lagoon = Color("LuneLagoon")                // sea, transport
    static let gold = Color("LuneGold")                    // ochre
    static let sage = Color("LuneSage")
    static let moon = Color("LuneMoon")                    // fill only (brand glyphs, highlights)
    static let sand = Color("LuneSand")                    // fill only (chips, tape)
    static let atlas = Color("LuneAtlas")                  // route lines, information
    static let ink = Color("LuneInk")
    static let secondaryText = Color("LuneSecondaryText")
    static let surface = Color("LuneSurface")              // cards and reading surfaces
    static let inset = Color("LuneInset")                  // grouped fields, section headers
    static let hairline = Color("LuneHairline")
    static let background = Color("LuneBackground")        // paper
    static let success = Color("LuneSuccess")
    static let warning = Color("LuneWarning")
    static let danger = Color("LuneDanger")
    static let info = Color("LuneInfo")

    /// Placeholder when a destination has no photo: dusk over the sea (atlas blue → terracotta → sand), not violet.
    static let dusk = LinearGradient(
        colors: [Color(red: 0.12, green: 0.23, blue: 0.37), Color(red: 0.64, green: 0.27, blue: 0.16), Color(red: 0.89, green: 0.83, blue: 0.74)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let night = LinearGradient(
        colors: [Color(red: 0.07, green: 0.09, blue: 0.12), Color(red: 0.12, green: 0.23, blue: 0.37)],
        startPoint: .top, endPoint: .bottom)
    /// Black veil under text on photos: 0.65 at the text keeps white text ≥ 7:1 even on a white photo.
    static let imageScrim = LinearGradient(
        colors: [.clear, .black.opacity(0.18), .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)

    // MARK: Metrics
    enum Space {
        static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32
    }
    enum Radius {
        static let s: CGFloat = 10, m: CGFloat = 16, l: CGFloat = 22, xl: CGFloat = 28
    }

    /// Accent per trip: same hue every time, at a lightness that keeps white text ≥ 4.5:1 on it and the colour itself
    /// ≥ 4.5:1 as text on paper (deep, slightly muted tones — inks rather than neon).
    static func tripColor(hue: Double) -> Color { DestinationTheme.fromHue(hue).accentFill }
}

extension Font {
    /// Editorial display (New York). Used for destinations, trip titles and chapter headings.
    static func display(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
    static let luneTitle = Font.system(.largeTitle, design: .serif).weight(.semibold)
    static let luneTitle2 = Font.system(.title2, design: .serif).weight(.semibold)
    static let luneTitle3 = Font.system(.title3, design: .serif).weight(.semibold)
    static let luneHeadline = Font.system(.headline)
    /// Small uppercase label above a section ("NEXT UP", "DAY 3").
    static let luneEyebrow = Font.system(.caption, weight: .semibold).width(.expanded)
}

extension View {
    /// Standard content card: solid paper surface, hairline edge and a soft, low shadow (like a print on a table).
    func luneCard(padding: CGFloat = Lune.Space.l, radius: CGFloat = Lune.Radius.l) -> some View {
        self.padding(padding)
            .background(Lune.surface, in: .rect(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Lune.hairline.opacity(0.6), lineWidth: 0.5))
            .shadow(color: Color(red: 0.24, green: 0.18, blue: 0.10).opacity(0.07), radius: 10, y: 3)
    }

    /// Floating control over imagery/maps: Liquid Glass.
    func luneGlass(radius: CGFloat = Lune.Radius.m, interactive: Bool = false) -> some View {
        self.glassEffect(interactive ? .regular.interactive() : .regular, in: .rect(cornerRadius: radius, style: .continuous))
    }

    func luneScreenBackground() -> some View {
        self.background(Lune.background.ignoresSafeArea())
    }

    /// Small uppercase label with tracking, used above section titles.
    func luneEyebrow(_ color: Color = Lune.accent) -> some View {
        self.font(.luneEyebrow).textCase(.uppercase).tracking(0.8).foregroundStyle(color)
    }
}

/// Primary call to action.
struct LunePrimaryButtonStyle: ButtonStyle {
    var tint: Color = Lune.accentFill
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(.white)
            .background(tint, in: .capsule)
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5).padding(1))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == LunePrimaryButtonStyle {
    static var lunePrimary: LunePrimaryButtonStyle { LunePrimaryButtonStyle() }
    static func lunePrimary(_ tint: Color) -> LunePrimaryButtonStyle { LunePrimaryButtonStyle(tint: tint) }
}

/// Subtle press feedback for tappable cards.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

/// Compact solid button for actions inside content cards (replaces glass there: glass is for floating controls).
struct LuneProminentButtonStyle: ButtonStyle {
    var tint: Color = Lune.accentFill
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1).minimumScaleFactor(0.75)  // long provider names shrink rather than wrap
            .padding(.horizontal, 14).padding(.vertical, 9)
            .frame(minHeight: 40)
            .foregroundStyle(.white)
            .background(tint.opacity(isEnabled ? 1 : 0.45), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

/// Quiet bordered button for secondary actions inside cards: ink label on sand.
struct LuneQuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1).minimumScaleFactor(0.75)  // long provider names shrink rather than wrap
            .padding(.horizontal, 14).padding(.vertical, 9)
            .frame(minHeight: 40)
            .foregroundStyle(Lune.ink)
            .background(Lune.sand.opacity(configuration.isPressed ? 0.9 : 0.6), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == LuneProminentButtonStyle {
    static var luneProminent: LuneProminentButtonStyle { LuneProminentButtonStyle() }
    static func luneProminent(_ tint: Color) -> LuneProminentButtonStyle { LuneProminentButtonStyle(tint: tint) }
}

extension ButtonStyle where Self == LuneQuietButtonStyle {
    static var luneQuiet: LuneQuietButtonStyle { LuneQuietButtonStyle() }
}

enum Plural {
    /// Plain-string plurals (inflection markup only works in Text/AttributedString, not String(localized:)).
    static func nights(_ n: Int) -> String { n == 1 ? String(localized: "1 night") : String(localized: "\(n) nights") }
    static func days(_ n: Int) -> String { n == 1 ? String(localized: "1 day") : String(localized: "\(n) days") }
    static func items(_ n: Int) -> String { n == 1 ? String(localized: "1 item") : String(localized: "\(n) items") }
    static func pricesFound(_ n: Int) -> String { n == 1 ? String(localized: "1 price found") : String(localized: "\(n) prices found") }
}
