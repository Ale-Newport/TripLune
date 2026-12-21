# Live test results

Results against **real services** (no fakes). Run with `cd backend && uv run pytest -m live -q -rs` locally (reads
`backend/.env`) or from GitHub → Actions → "Live provider tests". Simulated and sandbox results are listed separately
at the end so they are never mistaken for live coverage.

## 21 December 2026 — local Mac, phase-2 branch

`uv run pytest -m live -q -rs` → **10 passed** in 31 s (9 call real services; the airports test reads a bundled dataset).

| Test | Service | Result |
|---|---|---|
| `test_open_meteo_forecast_and_climate` | Open-Meteo | Passed |
| `test_frankfurter_rates` | Frankfurter (ECB rates) | Passed |
| `test_geocoding_cities_and_places` | Open-Meteo geocoding (cities) + Photon/OpenStreetMap (places) | Passed |
| `test_overpass_sights_and_indoor` | Overpass (OpenStreetMap), Wikipedia geosearch if Overpass is down | Passed |
| `test_wikipedia_summary_with_commons_attribution` | Wikipedia / Wikimedia Commons | Passed |
| `test_govuk_travel_advice` | GOV.UK FCDO | Passed |
| `test_transitous_london_paris_and_japan` | Transitous (MOTIS) | Passed |
| `test_airports_dataset` | OurAirports dataset (bundled file, no network call) | Passed |
| `test_xotelo_live_hotel_rates` | Xotelo (Tripadvisor rates) | Passed |
| `test_ignav_live_fares_and_sellers` | Ignav (fares + sellers) | Passed |

## Real end-to-end runs through the app

| Run | What happened | Evidence |
|---|---|---|
| iPhone simulator → local API → real providers: "3 days in Rome from London in March for two under 900 euros" | Research job ran in the background; plan arrived with an airport comparison (Luton → Fiumicino €165, cheapest; Stansted → Ciampino €173, 32 min to Rome), hotels, transfers and proposals; "Create this trip" worked | `docs/screenshots/after/13-research-active.png`, `14-plan-end.png`, `15-plan-01…08.png` |
| API → real providers, the brief's own example (Spanish, manual mode, no AI): Barcelona → Zürich + 2 ski days in Laax, 18–21 Feb 2027, 2 people, < €1,500 | **First run (before the fix): wrong plan** — the parser read one night on 21 Feb and lost Laax. Fixed in `fa5413a`. **Second run:** Zürich 18–19 Feb (1 night) and Laax 19–21 Feb (2 nights); Vueling BCN→ZRH **€84 for two** and Swiss ZRH→BCN **€137 for two** (Ignav, price checked); Fred Hotel Zürich **€129** (Xotelo, taxes may be extra); real Zürich → Laax bus timetable (Transitous, fare not available). Verified subtotal **€350 of €1,500**; four proposals (cheapest €304 … least travel time €637). **Not priced:** Laax accommodation (Xotelo has no Tripadvisor entry for Laax; only Booking.com/Airbnb links), ski passes, lessons and rental (no authorised source), airport transfers | Job JSON not committed (contains live prices only); see `docs/PHASE_2_FINAL_REPORT.md` |
| Earlier phase: London → Lisbon for two, €600 | Flight TAP €313 + hotel €230 = **€543 verified/reported**; transfer listed apart as an estimate (previous report summed it to €559; the budget no longer adds estimates) | `docs/PRICE_VERIFICATION.md` |

## Ignav quota

TripLune has counted **12** requests since the counter was added this phase (Rome screenshot run, two
Switzerland runs); it does not include earlier requests or the live tests, which use an in-memory counter. Estimated
total use so far: **about 25–30 of the 1,000 free requests**. Identical searches within 15 minutes reuse the cached result; 50 requests are kept for price
re-checks; one research job may spend at most 12.

## Not live (for transparency)

| Area | How it is tested | Why not live |
|---|---|---|
| Duffel search, refresh and test-mode orders | Simulated Duffel responses (respx) incl. idempotency, timeouts, refusals | No Duffel test token |
| LiteAPI hotel booking | Not exercised | No sandbox key (or permission to use the vendor's shared key) |
| Viator activities | Simulated responses | No key |
| OpenAI (AI mode) | Simulated tool loop | No API key |
| Live-price reading in the in-app browser | Synthetic fixture page in a UI test | Real sites need a per-site terms review before automated reading |
| R2 storage | SigV4 checked against AWS's published example; request flow simulated | No bucket yet |
| Push, Wallet, Siri, widgets, Live Activities on a device | Built; not run on a physical iPhone | Needs the Apple Developer account and a device |
| Checkout review screen with a real re-checked offer | The screenshot test tries to open "Book…" after creating the trip; the button was not reached in this run, so there is no capture | Retry with `scripts/export_screenshots.sh` |
