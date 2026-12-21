import Testing
@testable import TripLune

/// Contrast of the journal palette and destination themes (WCAG 2.x). Text needs 4.5:1; route lines 3:1.
struct DesignSystemTests {
    typealias RGB = DestinationTheme.RGB

    @Test func basePaletteTextPairsPass() {
        let paper = RGB(0xF7F2E8), surface = RGB(0xFFFCF5), inset = RGB(0xEFE7D8)
        let paperDark = RGB(0x12161E), surfaceDark = RGB(0x1B2029)
        for (fg, bg) in [(RGB(0x1C2534), paper), (RGB(0x575349), paper), (RGB(0x575349), inset), (RGB(0xA44628), paper),
                         (RGB(0xA44628), inset), (RGB(0x835600), paper), (RGB(0xA3352A), paper), (RGB(0x4A6528), paper),
                         (RGB(0x24507E), paper), (RGB(0x1D625D), surface), (RGB(0xB4532F), surface)] {
            #expect(fg.contrast(with: bg) >= 4.5, "light \(fg) on \(bg)")
        }
        for (fg, bg) in [(RGB(0xF3EDE2), paperDark), (RGB(0xBCB4A6), surfaceDark), (RGB(0xEE916C), paperDark),
                         (RGB(0xE6B35A), surfaceDark), (RGB(0xF2907F), surfaceDark), (RGB(0xA9C47F), surfaceDark),
                         (RGB(0x9CBBE0), surfaceDark), (RGB(0x7CC4BB), surfaceDark), (RGB(0xF09D84), surfaceDark)] {
            #expect(fg.contrast(with: bg) >= 4.5, "dark \(fg) on \(bg)")
        }
        // White labels on primary-button fills (light and dark).
        #expect(RGB(0xFFFFFF).contrast(with: RGB(0xA44628)) >= 4.5)
        #expect(RGB(0xFFFFFF).contrast(with: RGB(0xB4532F)) >= 4.5)
    }

    @Test func categoryTilesKeepWhiteSymbolsReadable() {
        for hex: UInt32 in [0x24507E, 0x52662C, 0x1D625D, 0xB4532F, 0x7A3B5C, 0x1F3A5F, 0x835600, 0x575349] {
            #expect(RGB(0xFFFFFF).contrast(with: RGB(hex)) >= 4.5, "tile \(String(hex, radix: 16))")
        }
    }

    @Test(arguments: ["CH", "IT", "JP", "GR", "MA", "PT", "ES", "FR"])
    func curatedThemesPass(code: String) throws {
        let theme = try #require(DestinationTheme.curated[code])
        check(theme)
    }

    @Test func everyHueProducesAReadableTheme() {
        for step in 0..<360 { check(DestinationTheme.fromHue(Double(step) / 360)) }
    }

    private func check(_ t: DestinationTheme) {
        #expect(t.accentLight.contrast(with: DestinationTheme.paperLight) >= 4.5, "\(t.name) accent on paper")
        #expect(DestinationTheme.white.contrast(with: t.accentLight) >= 4.5, "\(t.name) white on accent")
        #expect(t.accentDark.contrast(with: DestinationTheme.paperDark) >= 4.5, "\(t.name) dark accent")
        #expect(DestinationTheme.ink.contrast(with: t.supportLight) >= 4.5, "\(t.name) ink on support")
        #expect(t.routeLight.contrast(with: DestinationTheme.paperLight) >= 3, "\(t.name) route")
        #expect(t.routeDark.contrast(with: DestinationTheme.paperDark) >= 3, "\(t.name) dark route")
    }
}
