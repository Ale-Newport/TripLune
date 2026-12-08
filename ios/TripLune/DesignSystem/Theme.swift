import SwiftUI

/// TripLune's visual language: dusk violet + coral + lagoon on calm neutrals, rounded display type, big imagery and
/// Liquid Glass surfaces used for controls that float over content (never for decoration on top of text).
nonisolated enum Lune {
    // MARK: Colors
    static let accent = Color.accentColor
    static let coral = Color("LuneCoral")
    static let lagoon = Color("LuneLagoon")
    static let gold = Color("LuneGold")
    static let ink = Color("LuneInk")
    static let surface = Color("LuneSurface")
    static let background = Color("LuneBackground")

    static let dusk = LinearGradient(
        colors: [Color(red: 0.13, green: 0.10, blue: 0.33), Color(red: 0.42, green: 0.36, blue: 0.91), Color(red: 1.0, green: 0.48, blue: 0.35)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    static let night = LinearGradient(
        colors: [Color(red: 0.08, green: 0.07, blue: 0.20), Color(red: 0.24, green: 0.19, blue: 0.55)],
        startPoint: .top, endPoint: .bottom)
    static let imageScrim = LinearGradient(
        colors: [.clear, .black.opacity(0.15), .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)

    // MARK: Metrics
    enum Space {
        static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32
    }
    enum Radius {
        static let s: CGFloat = 10, m: CGFloat = 16, l: CGFloat = 24, xl: CGFloat = 32
    }

    /// Deterministic accent per trip so each trip has its own colour across cards, widgets and share cards.
    static func tripColor(hue: Double) -> Color { Color(hue: hue, saturation: 0.62, brightness: 0.86) }
}

extension Font {
    static func display(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
    static let luneTitle = Font.system(.largeTitle, design: .rounded).weight(.bold)
    static let luneTitle2 = Font.system(.title2, design: .rounded).weight(.bold)
    static let luneTitle3 = Font.system(.title3, design: .rounded).weight(.semibold)
    static let luneHeadline = Font.system(.headline, design: .rounded)
}

extension View {
    /// Standard content card: solid, adaptive surface with a soft shadow (readable in light and dark mode).
    func luneCard(padding: CGFloat = Lune.Space.l, radius: CGFloat = Lune.Radius.l) -> some View {
        self.padding(padding)
            .background(Lune.surface, in: .rect(cornerRadius: radius, style: .continuous))
            .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
    }

    /// Floating control over imagery/maps: Liquid Glass.
    func luneGlass(radius: CGFloat = Lune.Radius.m, interactive: Bool = false) -> some View {
        self.glassEffect(interactive ? .regular.interactive() : .regular, in: .rect(cornerRadius: radius, style: .continuous))
    }

    func luneScreenBackground() -> some View {
        self.background(Lune.background.ignoresSafeArea())
    }
}

/// Primary call to action.
struct LunePrimaryButtonStyle: ButtonStyle {
    var tint: Color = Lune.accent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(.white)
            .background(tint.gradient, in: .capsule)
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

enum Plural {
    /// Plain-string plurals (inflection markup only works in Text/AttributedString, not String(localized:)).
    static func nights(_ n: Int) -> String { n == 1 ? String(localized: "1 night") : String(localized: "\(n) nights") }
    static func days(_ n: Int) -> String { n == 1 ? String(localized: "1 day") : String(localized: "\(n) days") }
    static func items(_ n: Int) -> String { n == 1 ? String(localized: "1 item") : String(localized: "\(n) items") }
    static func pricesFound(_ n: Int) -> String { n == 1 ? String(localized: "1 price found") : String(localized: "\(n) prices found") }
}
