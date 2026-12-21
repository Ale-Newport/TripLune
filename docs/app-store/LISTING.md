# App Store listing (draft)

Drafts for App Store Connect. Nothing has been submitted. Screenshots: `docs/app-store/screenshots/` (6.3" iPhone,
1206 × 2622). App Store Connect also requires a 6.9" set (see "Pending").

## Name and subtitle

- **Name:** TripLune
- **Subtitle (EN, ≤ 30):** Your travel agent and journal
- **Subtitle (ES, ≤ 30):** Tu agente y diario de viaje

## Promotional text (EN, ≤ 170)

Ask for a trip in your own words. TripLune researches real flights, stays and transport, shows where every price
comes from, and keeps your plans, tickets and memories in one place.

## Description (EN)

TripLune plans trips the way a good travel agent would — and shows its work.

**Ask, and it researches.** "Three days in Rome from London in March for two under €900." TripLune compares nearby
airports, real fares and hotel rates, works out how to get from the airport to your hotel, and builds a day-by-day
plan with several proposals: cheapest, best value, most comfortable, least time travelling.

**Prices you can trust.** Every price says where it came from and when it was checked. Taxes that may be extra and
items without a price are listed separately — TripLune never invents a number or adds guesses to your total.

**Book with confidence.** Prices are checked again before you confirm, you approve the exact amount, and a booking is
never made twice. Where a provider sells on its own site, TripLune opens the exact offer for you.

**Everything for the trip.** Day plans, maps, calendars, documents that work offline, shared trips, money and
balances, travel advice, currency, phrases and a Today view that shows what's next.

**Memories.** Turn your photos into a route map, a journal and a recap video. Private unless you choose to share.

## Description (ES)

TripLune planifica viajes como lo haría un buen agente de viajes, y enseña de dónde sale cada dato.

**Pide y investiga.** «Tres días en Roma desde Londres en marzo para dos por menos de 900 €». TripLune compara
aeropuertos cercanos, tarifas reales y precios de hoteles, calcula cómo llegar del aeropuerto al hotel y crea un plan
día a día con varias propuestas: la más barata, la mejor relación calidad-precio, la más cómoda y la de menos tiempo
de viaje.

**Precios fiables.** Cada precio indica su fuente y cuándo se comprobó. Los impuestos que pueden faltar y lo que no
tiene precio se muestran aparte: TripLune nunca inventa una cifra ni suma estimaciones a tu total.

**Reserva con tranquilidad.** El precio se vuelve a comprobar antes de confirmar, apruebas el importe exacto y una
reserva nunca se hace dos veces. Si el proveedor vende en su web, TripLune abre esa oferta exacta.

**Todo el viaje.** Planes por día, mapas, calendarios, documentos sin conexión, viajes compartidos, gastos y saldos,
avisos oficiales, divisas, frases y una vista «Hoy» con lo siguiente.

**Recuerdos.** Convierte tus fotos en un mapa de la ruta, un diario y un vídeo resumen. Privados salvo que decidas
compartirlos.

## Keywords (EN, ≤ 100)

travel planner,itinerary,trip,flights,hotels,travel agent,journal,budget,offline,map

## Category

Travel (primary), Navigation (secondary)

## Age rating

4+ (no user-generated public content; sharing is private links).

## Support and privacy

- **Support URL:** set `TRIPLUNE_CONTACT_URL` to the page you choose (e.g. a GitHub Pages site or a simple contact
  page); the same URL is sent as the app's contact in provider requests.
- **Privacy policy URL:** publish `docs/app-store/PRIVACY_POLICY.md` (for example via GitHub Pages) and use its URL.
- **App Privacy answers** (from `ios/TripLune/PrivacyInfo.xcprivacy`): email address, coarse location and user content
  (trips, documents, photos you choose to upload), linked to the account, not used for tracking.

## Review notes (draft)

TripLune uses a demo account for review: sign in with the development handle provided in App Review notes, or use
the app without an account (trips are stored on the device). Bookings in this build use provider test modes or open
the provider's own site; no real purchase is possible inside the app.

## Pending

- 6.9" screenshots (iPhone Pro Max size) — run `scripts/export_screenshots.sh` on an existing Pro Max simulator.
- Support and privacy URLs (need a public page).
- Review account and review notes once the hosted backend exists.
