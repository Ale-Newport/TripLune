import SwiftUI

// MARK: - Brand glyph

/// TripLune's mark: a crescent moon with a dashed route leaving it. Drawn, not an image, so it scales and tints.
struct LuneMark: View {
    var size: CGFloat = 44
    var moon: Color = Lune.moon
    var route: Color = Lune.accent

    var body: some View {
        ZStack {
            Crescent()
                .fill(moon)
                .frame(width: size * 0.78, height: size * 0.78)
                .offset(x: -size * 0.08, y: -size * 0.06)
            RouteArc()
                .stroke(route, style: StrokeStyle(lineWidth: max(1.5, size * 0.05), lineCap: .round, dash: [size * 0.07, size * 0.07]))
                .frame(width: size, height: size * 0.6)
                .offset(y: size * 0.22)
            Circle().fill(route).frame(width: size * 0.12, height: size * 0.12).offset(x: size * 0.44, y: size * 0.08)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    nonisolated struct Crescent: Shape {
        func path(in rect: CGRect) -> Path {
            var outer = Path(ellipseIn: rect)
            let cut = Path(ellipseIn: rect.offsetBy(dx: rect.width * 0.32, dy: -rect.height * 0.12))
            outer = outer.subtracting(cut)
            return outer
        }
    }

    nonisolated struct RouteArc: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.minX + rect.width * 0.05, y: rect.maxY * 0.75))
            p.addCurve(to: CGPoint(x: rect.maxX * 0.94, y: rect.minY + rect.height * 0.12),
                       control1: CGPoint(x: rect.width * 0.35, y: rect.maxY * 1.05),
                       control2: CGPoint(x: rect.width * 0.62, y: rect.minY - rect.height * 0.1))
            return p
        }
    }
}

// MARK: - Route divider

/// The atlas route line used as a section divider: dashed, with a stop at each end.
struct RouteDivider: View {
    var color: Color = Lune.hairline
    var body: some View {
        HStack(spacing: 6) {
            Circle().strokeBorder(color, lineWidth: 1.2).frame(width: 7, height: 7)
            Line().stroke(color, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [3, 5])).frame(height: 1.2)
            Circle().fill(color).frame(width: 7, height: 7)
        }
        .accessibilityHidden(true)
    }

    nonisolated struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path(); p.move(to: CGPoint(x: rect.minX, y: rect.midY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)); return p
        }
    }
}

/// Editorial section title: small eyebrow, serif headline, optional trailing action.
struct JournalHeader: View {
    var eyebrow: LocalizedStringKey? = nil
    let title: LocalizedStringKey
    var action: (title: LocalizedStringKey, run: () -> Void)? = nil

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                if let eyebrow { Text(eyebrow).luneEyebrow() }
                Text(title).font(.luneTitle2).foregroundStyle(Lune.ink)
            }
            Spacer()
            if let action {
                Button(action: action.run) { Text(action.title).font(.subheadline.weight(.semibold)) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Destination themes

/// A destination tints the paper slightly and swaps the accent and route colours; ink and reading surfaces never
/// change. Curated themes for a few countries, a contrast-safe colour from the trip's hue for everything else.
/// Contrast is checked in TripLuneTests/DesignSystemTests.swift.
nonisolated struct DestinationTheme: Equatable, Sendable {
    let name: String
    let accentLight: RGB, accentDark: RGB     // text on paper; light value also fills under white labels
    let supportLight: RGB, supportDark: RGB   // fills with ink text
    let routeLight: RGB, routeDark: RGB

    nonisolated struct RGB: Equatable, Sendable {
        let r: Double, g: Double, b: Double
        init(_ hex: UInt32) { r = Double((hex >> 16) & 0xFF) / 255; g = Double((hex >> 8) & 0xFF) / 255; b = Double(hex & 0xFF) / 255 }
        init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }
        var color: Color { Color(red: r, green: g, blue: b) }
        /// WCAG 2.x relative luminance.
        var luminance: Double {
            func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
        }
        func contrast(with other: RGB) -> Double {
            let a = luminance, b = other.luminance
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
    }

    static let paperLight = RGB(0xF7F2E8), paperDark = RGB(0x12161E), ink = RGB(0x1C2534), white = RGB(0xFFFFFF)

    static let curated: [String: DestinationTheme] = [
        "CH": .init(name: "Alpine", accentLight: RGB(0x2F5D4A), accentDark: RGB(0x8CC7A8), supportLight: RGB(0xCFE1EA),
                    supportDark: RGB(0x2A3D47), routeLight: RGB(0x2B6A94), routeDark: RGB(0x8EC3E6)),
        "IT": .init(name: "Terracotta", accentLight: RGB(0xA8432A), accentDark: RGB(0xEE9878), supportLight: RGB(0xBCC294),
                    supportDark: RGB(0x3A3B26), routeLight: RGB(0x55652B), routeDark: RGB(0xC7CF97)),
        "JP": .init(name: "Washi", accentLight: RGB(0xB23A33), accentDark: RGB(0xEE8C80), supportLight: RGB(0xD9CBB0),
                    supportDark: RGB(0x3A342B), routeLight: RGB(0x2D4467), routeDark: RGB(0x9DB2D6)),
        "GR": .init(name: "Aegean", accentLight: RGB(0x155A93), accentDark: RGB(0x8DBDEB), supportLight: RGB(0xBFD9EC),
                    supportDark: RGB(0x22354A), routeLight: RGB(0x155A93), routeDark: RGB(0x8DBDEB)),
        "MA": .init(name: "Clay", accentLight: RGB(0xA3401E), accentDark: RGB(0xEE9466), supportLight: RGB(0xE3B061),
                    supportDark: RGB(0x4A3A20), routeLight: RGB(0x1D625D), routeDark: RGB(0x7CC4BB)),
        "PT": .init(name: "Azulejo", accentLight: RGB(0x1E4F8A), accentDark: RGB(0x93B8E8), supportLight: RGB(0xE6D9C2),
                    supportDark: RGB(0x2C3646), routeLight: RGB(0xA44628), routeDark: RGB(0xEE916C)),
        "ES": .init(name: "Saffron", accentLight: RGB(0xA13A22), accentDark: RGB(0xF0977A), supportLight: RGB(0xEBCB8B),
                    supportDark: RGB(0x4A3A20), routeLight: RGB(0x835600), routeDark: RGB(0xE6B35A)),
        "FR": .init(name: "Bistro", accentLight: RGB(0x7A2E3B), accentDark: RGB(0xE59AA6), supportLight: RGB(0xDCD3C0),
                    supportDark: RGB(0x3A2F33), routeLight: RGB(0x1F3A5F), routeDark: RGB(0x9CBBE0)),
    ]

    /// Base journal theme (terracotta), used when nothing better is known.
    static let journal = DestinationTheme(name: "Journal", accentLight: RGB(0xA44628), accentDark: RGB(0xEE916C),
                                          supportLight: RGB(0xE3D4BC), supportDark: RGB(0x3B3328),
                                          routeLight: RGB(0x1F3A5F), routeDark: RGB(0x9CBBE0))

    static func forTrip(countryCode: String?, hue: Double) -> DestinationTheme {
        if let code = countryCode?.uppercased(), let theme = curated[code] { return theme }
        return fromHue(hue)
    }

    /// Fixed lightness per role (deep accent, light support), darkened or lightened until every pair passes.
    static func fromHue(_ hue: Double) -> DestinationTheme {
        func hsb(_ h: Double, _ s: Double, _ v: Double) -> RGB {
            let i = Int(h * 6) % 6, f = h * 6 - floor(h * 6)
            let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
            switch i {
            case 0: return RGB(r: v, g: t, b: p); case 1: return RGB(r: q, g: v, b: p); case 2: return RGB(r: p, g: v, b: t)
            case 3: return RGB(r: p, g: q, b: v); case 4: return RGB(r: t, g: p, b: v); default: return RGB(r: v, g: p, b: q)
            }
        }
        let h = hue - floor(hue)
        // Moderate saturation keeps generated themes pigment-like (dusty, printed) rather than neon.
        var v = 0.58, accent = hsb(h, 0.50, v)
        while (accent.contrast(with: white) < 4.6 || accent.contrast(with: paperLight) < 4.6) && v > 0.2 { v -= 0.02; accent = hsb(h, 0.50, v) }
        var vd = 0.80, accentDark = hsb(h, 0.36, vd)
        while accentDark.contrast(with: paperDark) < 7 && vd < 1 { vd += 0.02; accentDark = hsb(h, 0.36, min(vd, 1)) }
        return DestinationTheme(name: "Hue", accentLight: accent, accentDark: accentDark,
                                supportLight: hsb(h, 0.18, 0.90), supportDark: hsb(h, 0.30, 0.28),
                                routeLight: accent, routeDark: accentDark)
    }

    func accent(_ scheme: ColorScheme) -> Color { (scheme == .dark ? accentDark : accentLight).color }
    /// Fill under white labels (always the deep accent).
    var accentFill: Color { accentLight.color }
    func support(_ scheme: ColorScheme) -> Color { (scheme == .dark ? supportDark : supportLight).color }
    func route(_ scheme: ColorScheme) -> Color { (scheme == .dark ? routeDark : routeLight).color }
}

extension Trip {
    /// The trip's destination theme (first stop's country, else its own hue).
    var theme: DestinationTheme {
        DestinationTheme.forTrip(countryCode: stops.filter { !$0.isRemoved }.min { $0.position < $1.position }?.countryCode, hue: themeHue)
    }
}
