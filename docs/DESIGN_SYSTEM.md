# TripLune design system — "Modern Travel Journal"

A travel journal, a destination magazine and an illustrated atlas, built with native iOS 26 components. Research,
references and every contrast calculation: [research/DESIGN_RESEARCH.md](research/DESIGN_RESEARCH.md).
Code: `ios/TripLune/DesignSystem/` (`Theme.swift`, `Journal.swift`, `Components.swift`) and the colour sets in
`ios/TripLune/Assets.xcassets`. Contrast tests: `ios/TripLuneTests/DesignSystemTests.swift`.

## Principles

1. **Paper and ink.** Warm ivory paper, deep blue-black ink, one terracotta accent. No violet gradients, no neon.
2. **Editorial type.** New York (serif) for destinations, trip titles, chapter headings and big numbers; SF Pro for
   everything you read quickly or tap. Dynamic Type everywhere.
3. **Glass is for controls.** Liquid Glass only on navigation (tab bar, toolbars), the trip section switcher and
   controls that float over maps, photos or web pages. Reading surfaces, prices, bookings and AI components are solid
   paper.
4. **Routes, not decoration.** The dashed atlas route is the recurring graphic: section dividers, the brand mark,
   empty states.
5. **Readable first.** Every text colour pair is ≥ 4.5:1 (tested); categories and statuses always carry a symbol,
   never colour alone; Reduce Motion and Reduce Transparency respected.

## Colour tokens

| Token (`Lune.`) | Role | Light | Dark |
|---|---|---|---|
| `background` | Paper (screen) | `#F7F2E8` | `#12161E` |
| `surface` | Cards, reading surfaces | `#FFFCF5` | `#1B2029` |
| `inset` | Grouped fields, section headers | `#EFE7D8` | `#0D1016` |
| `sand` | Chips, tape (fill only) | `#E3D4BC` | `#3B3328` |
| `hairline` | Card edges, dividers | `#D6C8B0` | `#343B47` |
| `ink` | Primary text | `#1C2534` | `#F3EDE2` |
| `secondaryText` | Metadata | `#575349` | `#BCB4A6` |
| `accent` (AccentColor) | Links, selection, accent text | `#A44628` | `#EE916C` |
| `accentFill` | Primary-button fill under white labels | `#A44628` | `#B4532F` |
| `atlas` | Route lines, information | `#1F3A5F` | `#9CBBE0` |
| `coral` | Warm highlight (text-safe) | `#B4532F` | `#F09D84` |
| `lagoon` | Sea, transport | `#1D625D` | `#7CC4BB` |
| `gold` / `warning` | Ochre: estimates, check this | `#835600` | `#E6B35A` |
| `success` | Confirmed, price checked | `#4A6528` | `#A9C47F` |
| `info` | Reported price, neutral notice | `#24507E` | `#9CBBE0` |
| `danger` | Cancelled, expired, errors | `#A3352A` | `#F2907F` |
| `sage`, `moon` | Supporting fills, brand glyph | `#52662C` / `#EDE3C8` | `#B5C78E` / `#EFE4C6` |

The accent is split in dark mode: no single terracotta reads as text on the night paper *and* carries a white label.
High-contrast variants exist for `accent`, `accentFill` and `secondaryText`.

System colours that failed contrast as text (`.orange`, `.red`, `.blue`, `.teal`, `.indigo`, the old coral, lagoon and
gold) were replaced app-wide by these tokens.

## Price evidence colours

| Evidence | Colour | Symbol |
|---|---|---|
| Booked, price confirmed, available, price checked | `success` | seal / shield / bolt |
| Reported price, seen on the provider's page | `info` | clock / eye |
| Planning estimate | `warning` | function |
| Expired, unavailable | `danger` | hourglass / xmark |
| No price | secondary | question mark |

## Category tiles

White symbol on a solid fill (no gradient, which would lighten the top): flight `info`, stay `sage`, transport
`lagoon`, activity `coral`, restaurant plum `#7A3B5C`, nightlife `atlas`, shopping `gold`, other `secondaryText`.
All ≥ 4.5:1 with white (tested).

## Destination themes

`DestinationTheme` tints a trip without touching ink or reading surfaces: it swaps the accent, a supporting fill and
the route colour.

- Curated: Switzerland (alpine green, glacier blue), Italy (terracotta, olive), Japan (soft red, indigo), Greece
  (Aegean blue), Morocco (clay, saffron, zellige), Portugal (azulejo blue, terracotta route), Spain (saffron, brick),
  France (wine, slate).
- Any other destination: a colour from the trip's hue at moderate saturation (dusty, like printed pigment), darkened
  or lightened until every pair passes. The test walks all 360 hues.
- Used for the trip's section switcher, map tint, trip cards and share cards.

## Typography

| Role | Font |
|---|---|
| Display (`Font.display(_:)`) | New York, semibold |
| `luneTitle`, `luneTitle2`, `luneTitle3` | New York, largeTitle / title2 / title3, semibold |
| Eyebrow (`luneEyebrow`) | SF Pro caption, semibold, expanded, uppercase, tracked, accent colour |
| Body, labels, numbers in tables | SF Pro (system text styles) |

## Components

- `luneCard()` — solid surface, 0.5 pt hairline edge, low warm shadow.
- `.lunePrimary` — full-width capsule, `accentFill`, white label; one per screen.
- `.luneProminent` — compact solid button for actions inside cards (replaces glass there).
- `.luneQuiet` — ink on sand for secondary actions in cards.
- `LuneMark` — crescent moon with a dashed route (drawn, scalable); `RouteDivider` — dashed route with two stops;
  `JournalHeader` — eyebrow + serif title.
- `EvidenceBadge`, `StatusBadge`, `Pill` — colour + symbol + text, 14 % tint in light mode.

## Where glass stays

Tab bar and toolbars (system), `TripSectionSwitcher`, map controls and day chips, controls over photos in Memories,
the live-price browser's floating bar and onboarding controls over the night sky. Everything inside assistant answers, offers, budgets, bookings and checkout is solid.

## Screens

Before/after screenshots: `docs/screenshots/before/` and `docs/screenshots/after/`, produced by
`scripts/export_screenshots.sh <set> <simulator-udid>` (UI test `ScreenshotTests`, demo data, English, light mode
plus one dark-mode Home).
